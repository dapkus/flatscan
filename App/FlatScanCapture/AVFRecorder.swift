// AVFoundation mode: the LiDAR depth camera with AVCapturePhotoOutput. Each
// photo carries its own depth map and calibration, and becomes one depthFrame
// entry and one still entry with the same index. There is no pose.

import AVFoundation
import CoreImage
import Foundation
import ImageIO

final class AVFRecorder: NSObject, AVCapturePhotoCaptureDelegate, AVCaptureDepthDataOutputDelegate {
    static var isSupported: Bool {
        AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back) != nil
    }

    let session = AVCaptureSession()

    /// Called on the main queue.
    var onStatus: ((LiveStatus) -> Void)?
    /// Called on the main queue with the number of photos received so far.
    var onProgress: ((Int) -> Void)?

    /// Serial queue for session configuration and all capture state.
    private let sessionQueue = DispatchQueue(label: "com.flatscan.capture.avf.session", qos: .userInitiated)
    private let depthQueue = DispatchQueue(label: "com.flatscan.capture.avf.depth", qos: .utility)

    private let photoOutput = AVCapturePhotoOutput()
    private let depthOutput = AVCaptureDepthDataOutput()
    private let uprightMetadata = SensorOrientationCustomizer()

    // Touched only on `sessionQueue`.
    private var configured = false
    private var wantsRunning = false
    private var device: AVCaptureDevice?
    private var configurationSummary = ""
    private var lastError: String?
    private var job: Job?
    private var runtimeErrorObserver: NSObjectProtocol?

    // Touched only on `depthQueue`.
    private var lastStatusTime: Double = 0

    private final class Job {
        let writer: CaptureWriter
        let completion: (CaptureResult) -> Void
        /// AVCapturePhotoSettings.uniqueID → index in the burst.
        var indexByID: [Int64: Int] = [:]
        var outstanding = 0
        var received = 0
        var finished = false

        init(writer: CaptureWriter, completion: @escaping (CaptureResult) -> Void) {
            self.writer = writer
            self.completion = completion
        }
    }

    /// One photo, reduced to plain values in the capture format's conventions.
    private struct PhotoPayload {
        var jpeg: Data
        var imageWidth: Int
        var imageHeight: Int
        var timestamp: Double
        var depth: RasterCopy
        var intrinsics: [Double]
        var referenceWidth: Int
        var referenceHeight: Int
        var lensDistortionLookup: [Float]?
        var inverseLensDistortionLookup: [Float]?
        var lensDistortionCenter: [Double]
        var depthFiltered: Bool
        var depthAccuracy: String
        var depthQuality: String
    }

    // MARK: Session control

    func start() {
        sessionQueue.async { self.wantsRunning = true }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            sessionQueue.async { self.startOnQueue() }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                self.sessionQueue.async {
                    if granted {
                        self.startOnQueue()
                    } else {
                        self.lastError = "Camera access was denied"
                        self.publishStatus(center: nil, streamSize: nil)
                    }
                }
            }
        default:
            sessionQueue.async {
                self.lastError = "Camera access is denied. Allow it in Settings."
                self.publishStatus(center: nil, streamSize: nil)
            }
        }
    }

    /// `completion` runs on the session queue once the camera is released.
    func stop(completion: (() -> Void)? = nil) {
        sessionQueue.async {
            self.wantsRunning = false
            if let job = self.job {
                job.writer.addWarning("session stopped during the capture")
                self.finish(job)
            }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            completion?()
        }
    }

    private func startOnQueue() {
        guard wantsRunning else { return }
        if !configured {
            do {
                try configure()
                configured = true
                lastError = nil
            } catch {
                // Leave the session empty so a later start can try again.
                session.beginConfiguration()
                session.inputs.forEach { session.removeInput($0) }
                session.outputs.forEach { session.removeOutput($0) }
                session.commitConfiguration()
                lastError = error.localizedDescription
                publishStatus(center: nil, streamSize: nil)
                return
            }
        }
        if !session.isRunning {
            session.startRunning()
        }
        publishStatus(center: nil, streamSize: nil)
    }

    private struct SetupError: LocalizedError {
        var text: String
        var errorDescription: String? { text }
    }

    private struct FormatChoice {
        var format: AVCaptureDevice.Format
        var depthFormat: AVCaptureDevice.Format
        var depthArea: Int
        var depthTypeRank: Int
        var photoDimensions: CMVideoDimensions
        var photoArea: Int
        var videoArea: Int
        var binned: Bool

        /// Depth resolution first, then photo resolution.
        func isBetter(than other: FormatChoice) -> Bool {
            if depthArea != other.depthArea { return depthArea > other.depthArea }
            if photoArea != other.photoArea { return photoArea > other.photoArea }
            if binned != other.binned { return !binned }
            if depthTypeRank != other.depthTypeRank { return depthTypeRank > other.depthTypeRank }
            return videoArea > other.videoArea
        }
    }

    private static func area(_ d: CMVideoDimensions) -> Int { Int(d.width) * Int(d.height) }

    /// Float32 depth needs no conversion; the rest are converted on arrival.
    private static func depthTypeRank(_ format: AVCaptureDevice.Format) -> Int {
        switch CMFormatDescriptionGetMediaSubType(format.formatDescription) {
        case kCVPixelFormatType_DepthFloat32: return 3
        case kCVPixelFormatType_DepthFloat16: return 2
        case kCVPixelFormatType_DisparityFloat32: return 1
        default: return 0
        }
    }

    private static func bestFormat(for device: AVCaptureDevice) -> FormatChoice? {
        var best: FormatChoice?
        for format in device.formats {
            var bestDepth: AVCaptureDevice.Format?
            for candidate in format.supportedDepthDataFormats {
                guard let current = bestDepth else {
                    bestDepth = candidate
                    continue
                }
                let candidateArea = area(CMVideoFormatDescriptionGetDimensions(candidate.formatDescription))
                let currentArea = area(CMVideoFormatDescriptionGetDimensions(current.formatDescription))
                if candidateArea > currentArea
                    || (candidateArea == currentArea && depthTypeRank(candidate) > depthTypeRank(current)) {
                    bestDepth = candidate
                }
            }
            guard let depthFormat = bestDepth else { continue }

            var bestPhoto: CMVideoDimensions?
            for dimensions in format.supportedMaxPhotoDimensions {
                if let current = bestPhoto {
                    if area(dimensions) > area(current) { bestPhoto = dimensions }
                } else {
                    bestPhoto = dimensions
                }
            }
            guard let photoDimensions = bestPhoto else { continue }

            let choice = FormatChoice(
                format: format,
                depthFormat: depthFormat,
                depthArea: area(CMVideoFormatDescriptionGetDimensions(depthFormat.formatDescription)),
                depthTypeRank: depthTypeRank(depthFormat),
                photoDimensions: photoDimensions,
                photoArea: area(photoDimensions),
                videoArea: area(CMVideoFormatDescriptionGetDimensions(format.formatDescription)),
                binned: format.isVideoBinned)
            if let current = best {
                if choice.isBetter(than: current) { best = choice }
            } else {
                best = choice
            }
        }
        return best
    }

    private func configure() throws {
        guard let device = AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back) else {
            throw SetupError(text: "This device has no LiDAR depth camera")
        }
        guard let choice = Self.bestFormat(for: device) else {
            throw SetupError(text: "The LiDAR camera offers no format with depth")
        }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // The device's active format is chosen by hand below.
        session.sessionPreset = .inputPriority

        try device.lockForConfiguration()
        device.activeFormat = choice.format
        device.activeDepthDataFormat = choice.depthFormat
        device.unlockForConfiguration()

        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else {
            throw SetupError(text: "Cannot add the LiDAR camera to the session")
        }
        session.addInput(input)

        guard session.canAddOutput(photoOutput) else {
            throw SetupError(text: "Cannot add the photo output")
        }
        session.addOutput(photoOutput)
        photoOutput.maxPhotoDimensions = choice.photoDimensions
        photoOutput.maxPhotoQualityPrioritization = .quality
        guard photoOutput.isDepthDataDeliverySupported else {
            throw SetupError(text: "Depth delivery is not supported for photos in this configuration")
        }
        photoOutput.isDepthDataDeliveryEnabled = true

        // Leave the photo in the sensor's native (landscape) orientation.
        if let connection = photoOutput.connection(with: .video),
           connection.isVideoRotationAngleSupported(0) {
            connection.videoRotationAngle = 0
        }

        // Streaming depth feeds the live distance readout only.
        if session.canAddOutput(depthOutput) {
            session.addOutput(depthOutput)
            depthOutput.isFilteringEnabled = false
            depthOutput.alwaysDiscardsLateDepthData = true
            depthOutput.setDelegate(self, callbackQueue: depthQueue)
        }

        self.device = device
        let video = CMVideoFormatDescriptionGetDimensions(choice.format.formatDescription)
        let depth = CMVideoFormatDescriptionGetDimensions(choice.depthFormat.formatDescription)
        configurationSummary = "photo \(choice.photoDimensions.width)x\(choice.photoDimensions.height), "
            + "video \(video.width)x\(video.height), stream depth \(depth.width)x\(depth.height)"

        if runtimeErrorObserver == nil {
            runtimeErrorObserver = NotificationCenter.default.addObserver(
                forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
            ) { [weak self] note in
                let text = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription
                    ?? "capture session runtime error"
                self?.sessionQueue.async {
                    self?.lastError = text
                    self?.publishStatus(center: nil, streamSize: nil)
                }
            }
        }
    }

    // MARK: Capture

    /// Takes `count` photos in quick succession into `writer`, then calls
    /// `completion` (on an arbitrary queue) once capture.json is written.
    func capturePhotos(count: Int, writer: CaptureWriter,
                       completion: @escaping (CaptureResult) -> Void) {
        sessionQueue.async {
            guard self.configured, self.session.isRunning, self.job == nil else {
                writer.addWarning(self.job != nil ? "a capture was already running" : "camera session was not running")
                writer.finish(completion: completion)
                return
            }
            let job = Job(writer: writer, completion: completion)
            self.job = job
            for index in 0..<max(1, count) {
                let settings = self.makeSettings()
                job.indexByID[settings.uniqueID] = index
                job.outstanding += 1
                self.photoOutput.capturePhoto(with: settings, delegate: self)
            }
            self.sessionQueue.asyncAfter(deadline: .now() + 20) {
                guard !job.finished else { return }
                job.writer.addWarning("capture timed out waiting for photos")
                self.finish(job)
            }
        }
    }

    private func makeSettings() -> AVCapturePhotoSettings {
        let settings: AVCapturePhotoSettings
        if photoOutput.availablePhotoCodecTypes.contains(.jpeg) {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        } else {
            // Transcoded to JPEG on arrival.
            settings = AVCapturePhotoSettings()
        }
        settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
        settings.photoQualityPrioritization = .balanced
        settings.flashMode = .off
        settings.isDepthDataDeliveryEnabled = true
        // Raw depth: no smoothing, no hole filling.
        settings.isDepthDataFiltered = false
        // Depth goes to depth_NNNN.bin, not into the JPEG.
        settings.embedsDepthDataInPhoto = false
        return settings
    }

    private func finish(_ job: Job) {
        guard !job.finished else { return }
        job.finished = true
        if self.job === job { self.job = nil }
        job.writer.finish(completion: job.completion)
    }

    // MARK: AVCapturePhotoCaptureDelegate

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        var payload: PhotoPayload?
        var problem: String?
        if let error {
            problem = error.localizedDescription
        } else {
            do {
                payload = try makePayload(from: photo)
            } catch {
                problem = error.localizedDescription
            }
        }
        let finalPayload = payload
        let finalProblem = problem
        sessionQueue.async {
            guard let job = self.job, !job.finished, let index = job.indexByID[id] else { return }
            job.received += 1
            let received = job.received
            let onProgress = self.onProgress
            DispatchQueue.main.async { onProgress?(received) }

            guard let payload = finalPayload else {
                job.writer.addWarning("photo \(index): \(finalProblem ?? "unknown error"); dropped")
                return
            }
            var frame = DepthFrameRecord(
                index: index,
                timestamp: payload.timestamp,
                depthWidth: payload.depth.width,
                depthHeight: payload.depth.height,
                intrinsics: payload.intrinsics,
                intrinsicsReferenceWidth: payload.referenceWidth,
                intrinsicsReferenceHeight: payload.referenceHeight,
                cameraToWorld: nil,
                trackingState: "none")
            frame.depthFiltered = payload.depthFiltered
            frame.depthAccuracy = payload.depthAccuracy
            frame.depthQuality = payload.depthQuality
            job.writer.addDepthFrame(frame, depth: payload.depth.data, confidence: nil, preview: nil)

            var still = StillRecord(
                index: index,
                timestamp: payload.timestamp,
                imageWidth: payload.imageWidth,
                imageHeight: payload.imageHeight,
                intrinsics: payload.intrinsics,
                intrinsicsReferenceWidth: payload.referenceWidth,
                intrinsicsReferenceHeight: payload.referenceHeight,
                cameraToWorld: nil,
                lensDistortionLookup: payload.lensDistortionLookup,
                lensDistortionCenter: payload.lensDistortionCenter)
            still.inverseLensDistortionLookup = payload.inverseLensDistortionLookup
            let jpeg = payload.jpeg
            job.writer.addStill(still) { jpeg }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        let id = resolvedSettings.uniqueID
        let errorText = error?.localizedDescription
        sessionQueue.async {
            guard let job = self.job, !job.finished, let index = job.indexByID[id] else { return }
            if let errorText {
                job.writer.addWarning("photo \(index) capture error: \(errorText)")
            }
            job.outstanding -= 1
            if job.outstanding <= 0 {
                self.finish(job)
            }
        }
    }

    private func makePayload(from photo: AVCapturePhoto) throws -> PhotoPayload {
        guard let deliveredDepth = photo.depthData else {
            throw SetupError(text: "no depth data delivered")
        }
        // Depth in meters as Float32, converting from Float16 or disparity.
        let depthData = deliveredDepth.depthDataType == kCVPixelFormatType_DepthFloat32
            ? deliveredDepth
            : deliveredDepth.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        guard let depth = PixelBufferTools.copyDepthFloat32(depthData.depthDataMap) else {
            throw SetupError(text: "depth map could not be read as DepthFloat32")
        }
        guard let calibration = depthData.cameraCalibrationData ?? deliveredDepth.cameraCalibrationData else {
            throw SetupError(text: "no camera calibration delivered with the depth data")
        }

        // JPEG bytes with pixels as the sensor produced them and the
        // orientation tag forced to "up", so no reader rotates the image.
        guard var jpeg = photo.fileDataRepresentation(with: uprightMetadata) else {
            throw SetupError(text: "photo has no file representation")
        }
        if !PixelBufferTools.isJPEG(jpeg) {
            guard let image = CIImage(data: jpeg),
                  let transcoded = PixelBufferTools.jpegData(image, quality: 0.95) else {
                throw SetupError(text: "photo could not be converted to JPEG")
            }
            jpeg = transcoded
        }
        let resolved = photo.resolvedSettings.photoDimensions
        let size = PixelBufferTools.imageSize(ofEncoded: jpeg)
            ?? (width: Int(resolved.width), height: Int(resolved.height))

        let reference = calibration.intrinsicMatrixReferenceDimensions
        let center = calibration.lensDistortionCenter

        let accuracy: String
        switch depthData.depthDataAccuracy {
        case .absolute: accuracy = "absolute"
        case .relative: accuracy = "relative"
        @unknown default: accuracy = "unknown"
        }
        let quality: String
        switch depthData.depthDataQuality {
        case .high: quality = "high"
        case .low: quality = "low"
        @unknown default: quality = "unknown"
        }

        return PhotoPayload(
            jpeg: jpeg,
            imageWidth: size.width,
            imageHeight: size.height,
            timestamp: photo.timestamp.seconds,
            depth: depth,
            intrinsics: Geometry.rowMajor(calibration.intrinsicMatrix),
            referenceWidth: Int(reference.width.rounded()),
            referenceHeight: Int(reference.height.rounded()),
            lensDistortionLookup: Self.floats(calibration.lensDistortionLookupTable),
            inverseLensDistortionLookup: Self.floats(calibration.inverseLensDistortionLookupTable),
            lensDistortionCenter: [Double(center.x), Double(center.y)],
            depthFiltered: depthData.isDepthDataFiltered,
            depthAccuracy: accuracy,
            depthQuality: quality)
    }

    private static func floats(_ data: Data?) -> [Float]? {
        guard let data, data.count >= MemoryLayout<Float32>.size else { return nil }
        let count = data.count / MemoryLayout<Float32>.size
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Float] in
            (0..<count).map { raw.loadUnaligned(fromByteOffset: $0 * MemoryLayout<Float32>.size, as: Float32.self) }
        }
    }

    // MARK: AVCaptureDepthDataOutputDelegate (live readout only)

    func depthDataOutput(_ output: AVCaptureDepthDataOutput,
                         didOutput depthData: AVDepthData,
                         timestamp: CMTime,
                         connection: AVCaptureConnection) {
        let now = timestamp.seconds
        guard now - lastStatusTime >= 0.2 || now < lastStatusTime else { return }
        lastStatusTime = now
        let converted = depthData.depthDataType == kCVPixelFormatType_DepthFloat32
            ? depthData
            : depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        let map = converted.depthDataMap
        let center = PixelBufferTools.centerDepthMeters(map)
        let size = "\(CVPixelBufferGetWidth(map))x\(CVPixelBufferGetHeight(map))"
        sessionQueue.async {
            self.publishStatus(center: center, streamSize: size)
        }
    }

    // MARK: Helpers

    /// Session queue.
    private func publishStatus(center: Float?, streamSize: String?) {
        var status = LiveStatus(source: .avfoundation)
        status.running = session.isRunning
        status.tracking = "none"
        status.depthAvailable = streamSize != nil
        status.depthSize = streamSize ?? "-"
        status.centerDepthMeters = center
        status.detail = configurationSummary
        status.message = lastError
        let onStatus = self.onStatus
        DispatchQueue.main.async { onStatus?(status) }
    }
}

/// Rewrites the photo's orientation tag to "up". The pixels are left exactly
/// as the sensor delivered them; only the tag that would ask a viewer to
/// rotate them is neutralised.
private final class SensorOrientationCustomizer: NSObject, AVCapturePhotoFileDataRepresentationCustomizer {
    func replacementMetadata(for photo: AVCapturePhoto) -> [String: Any]? {
        var metadata = photo.metadata
        metadata[kCGImagePropertyOrientation as String] = 1
        if var tiff = metadata[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            metadata[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        return metadata
    }
}
