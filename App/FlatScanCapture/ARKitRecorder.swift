// ARKit mode: world tracking with scene depth. A burst records every ARFrame's
// depth, confidence, intrinsics and pose, a small preview of the video frame,
// and one or more high-resolution stills (see StillsMode).
//
// ARFrames are never kept: the delegate copies the small depth buffers, renders
// a small preview, and returns. Files are written by CaptureWriter's queue.
//
// Stills are the camera's full picture (4032x3024 on current phones): the
// session runs the video format ARKit recommends for high-resolution frames
// and each still's size is written as the buffer's own. Each is measured for
// sharpness on a side queue before the burst sees it.

import ARKit
import AVFoundation
import FlattenKit
import Foundation

final class ARKitRecorder: NSObject, ARSessionDelegate {
    static let previewWidth = 640
    /// A further still is requested whenever this long has passed in a burst.
    private static let stillInterval: TimeInterval = 0.5
    /// During a sweep, depth is recorded from one video frame in this many (about
    /// ten a second), so that four seconds of sliding do not add 40 MB.
    private static let sweepFrameStride = 6
    private static let previewQuality: CGFloat = 0.6
    /// JPEG quality of the photos. 0.9 keeps fine print's edges; a photo is
    /// then roughly half as large again as at 0.8 (about 5 MB, not 3.6).
    private static let stillQuality: CGFloat = 0.9

    static var isSupported: Bool {
        ARWorldTrackingConfiguration.isSupported
            && ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    }

    let session = ARSession()

    /// Called on the main queue.
    var onStatus: ((LiveStatus) -> Void)?
    /// Called on the main queue with the number of depth frames taken so far.
    var onProgress: ((Int) -> Void)?
    /// Called on the main queue, a few times a second, with the live checks:
    /// before a scan as they are this instant, during one as the scan's own.
    var onScan: ((ScanSnapshot) -> Void)?
    /// Called on the main queue when a burst that carried a judge ends, with
    /// how it ended ("good", "timeLimit", "user", "fixedBurst", "interrupted")
    /// whether the scan was one that ends itself, and the names of what was
    /// still missing.
    var onScanEnded: ((String, Bool, [String]) -> Void)?
    /// Called on the main queue when "start by itself" is on and the page has
    /// been seen, whole and still, for long enough. The receiver starts the
    /// scan, or calls `rearmAutoStart()` if it cannot.
    var onAutoStart: (() -> Void)?

    /// Serial queue for ARSession delegate calls and all burst state.
    private let queue = DispatchQueue(label: "com.flatscan.capture.arkit", qos: .userInteractive)

    // Touched only on the main thread. session.run and session.pause are
    // both called there, so they cannot overtake one another.
    private var runningOnMain = false
    private var smoothedOnMain = false
    private var highResolutionFormatOnMain = true

    // Touched only on `queue`.
    private var useSmoothedDepth = false
    private var running = false
    private var videoFormatDescription = ""
    private var lastStatusTime: TimeInterval = 0
    private var lastError: String?
    private var burst: Burst?
    private var nextBurstID = 0
    private var motionTracker = MotionTracker()
    private var idleFrameCount = 0
    private var lastScanPublish: TimeInterval = 0
    private var lastScanSnapshot: ScanSnapshot?
    private var autoStartEnabled = false
    /// False from the end of a scan until the page has been out of view for a
    /// second, so that one page is not scanned over and over.
    private var autoArmed = true
    private var idleSteadySince: TimeInterval?
    private var pageLostSince: TimeInterval?
    private var focusPageLostSince: TimeInterval?
    /// Width of the last photo, pixels; 0 until one has arrived.
    private var photoWidth = 0

    /// Finds the page's outline for the screen. Safe from any thread.
    private let pageFinder = PageFinder()
    /// Measures the live picture's sharpness. Safe from any thread.
    private let focusWatch = FocusWatch()
    /// Measures how crumpled the sheet looks on a few frames of each burst.
    /// Safe from any thread; recorded only.
    private let sheetWatch = SheetWatch()
    /// Photos are measured here, off the delegate queue.
    private let measureQueue = DispatchQueue(label: "com.flatscan.capture.stillmeasure", qos: .userInitiated)
    /// The camera ARKit runs, for the lens's state. Set once per run.
    private var cameraDevice: AVCaptureDevice?
    /// Before a scan: since when "Move closer" has stood for the page's size
    /// in pixels.
    private var coarseSince: TimeInterval?
    /// "Move back a little" stood on the last reading.
    private var nearLatched = false
    /// Before a scan: the page's distance over the last moment, so "Start by
    /// itself" waits while the phone is still coming closer.
    private var approachWatch = ApproachWatch(windowSeconds: ScanTuning.settleWindowSeconds,
                                              maxFallMeters: ScanTuning.settleFallMeters)
    /// Before a scan: keeps "Move closer" and "Move back a little" from flipping.
    private var idleCueHold = ScanTuning.cueHold()

    private final class Burst {
        let id: Int
        let writer: CaptureWriter
        let duration: TimeInterval
        let stillsMode: StillsMode
        let completion: (CaptureResult) -> Void
        var startTime: TimeInterval?
        var nextDepthIndex = 0
        var nextStillIndex = 0
        var recording = true
        var stillInFlight = false
        var lastStillRequest: TimeInterval = 0
        var finalStillRequested = false
        var finished = false
        /// Watches the checks. Nil if the caller gave no scan options.
        var judge: ScanJudge?
        var stillsRequested = 0
        var endRequestedByUser = false
        var endedBy: String?
        var videoWidth = 0
        /// ARKit's light estimate on each recorded frame (delegate queue only).
        var lightIntensities: [Double] = []
        var lightTemperatures: [Double] = []
        /// The guided sweep (SweepGuide.swift): asked for, turned by hand, the one
        /// running, and its record once it ended or could not begin.
        var sweepAsked = false
        var sweepTurned = false
        var sweep: SweepRun?
        var sweepRecord: SweepRecord?
        /// How the scan itself ended when its sweep began; written when the sweep ends.
        var sweepScanEndedBy = "good"
        /// The judge's last snapshot when the sweep began, shown under the arrow.
        var sweepBaseSnapshot = ScanSnapshot()
        /// The photo in flight was asked for by the sweep.
        var stillIsForSweep = false
        /// Video frames seen during the sweep; depth is kept from one in `sweepFrameStride`.
        var sweepFrames = 0
        /// Each kept photo's pose (ARKit's), by index.
        var stillPoses: [Int: simd_float4x4] = [:]
        /// The latest depth map, kept only when a sweep is asked for.
        var lastDepth: SweepDepthSample?

        init(id: Int, writer: CaptureWriter, duration: TimeInterval, stillsMode: StillsMode,
             completion: @escaping (CaptureResult) -> Void) {
            self.id = id
            self.writer = writer
            self.duration = duration
            self.stillsMode = stillsMode
            self.completion = completion
        }
    }

    /// Everything kept from a high-resolution frame. Holds the pixel buffer,
    /// not the ARFrame.
    private struct StillPayload {
        var pixelBuffer: CVPixelBuffer
        var timestamp: TimeInterval
        var intrinsics: simd_float3x3
        var imageResolution: CGSize
        var transform: simd_float4x4
        var trackingState: String
        var exposureDuration: TimeInterval
        var iso: Double?
        var exposureOffset: Double?
        var lensPosition: Double?
        var sharpness: SharpnessReading?
    }

    override init() {
        super.init()
        session.delegate = self
        session.delegateQueue = queue
    }

    // MARK: Session control

    /// Main thread. Also used to apply a changed smoothing toggle.
    func start(smoothedDepth: Bool) {
        #if targetEnvironment(simulator)
        // No camera in the simulator: no session is run. The screen shows a
        // placeholder (ContentView.preview).
        return
        #else
        smoothedOnMain = smoothedDepth
        highResolutionFormatOnMain = true
        runOnMain()
        #endif
    }

    /// Main thread.
    func stop() {
        runningOnMain = false
        session.pause()
        queue.async {
            self.running = false
            if let burst = self.burst {
                burst.writer.addWarning("session stopped during the burst")
                self.finish(burst)
            }
        }
    }

    /// Any thread. Off: no outline is looked for or drawn, and the page check
    /// falls back to depth alone.
    func setOutlineEnabled(_ value: Bool) {
        pageFinder.setEnabled(value)
    }

    /// Any thread.
    func setAutoStart(_ value: Bool) {
        queue.async {
            self.autoStartEnabled = value
            self.autoArmed = true
            self.idleSteadySince = nil
            self.pageLostSince = nil
        }
    }

    /// Any thread. The receiver of `onAutoStart` could not start a scan.
    func rearmAutoStart() {
        queue.async {
            self.autoArmed = true
            self.idleSteadySince = nil
        }
    }

    private func runOnMain() {
        guard Self.isSupported else {
            queue.async {
                self.lastError = "ARKit scene depth is not supported on this device"
                self.publishStatus(tracking: "-", depthSize: nil, center: nil)
            }
            return
        }
        let configuration = ARWorldTrackingConfiguration()
        // Raw depth is what gets recorded. The smoothed variant is only
        // requested when the toggle is on.
        configuration.frameSemantics = smoothedOnMain ? [.sceneDepth, .smoothedSceneDepth] : [.sceneDepth]
        configuration.planeDetection = []
        configuration.environmentTexturing = .none
        // Light is recorded with each scan (LightRecord); nothing reads it yet.
        configuration.isLightEstimationEnabled = true
        // The default, said out loud: a page at 25 cm needs the lens to focus.
        configuration.isAutoFocusEnabled = true
        let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera
        if highResolutionFormatOnMain,
           let format = ARWorldTrackingConfiguration.recommendedVideoFormatForHighResolutionFrameCapturing {
            configuration.videoFormat = format
        }
        let format = configuration.videoFormat
        let description = "\(Int(format.imageResolution.width))x\(Int(format.imageResolution.height))@\(format.framesPerSecond)"
        let smoothed = smoothedOnMain
        let reset = !runningOnMain
        runningOnMain = true
        queue.sync {
            self.useSmoothedDepth = smoothed
            self.running = true
            self.videoFormatDescription = description
            self.lastError = nil
            self.cameraDevice = device
        }
        session.run(configuration, options: reset ? [.resetTracking, .removeExistingAnchors] : [])
    }

    // MARK: Burst

    /// Records `duration` seconds of frames into `writer`, then calls
    /// `completion` (on an arbitrary queue) once capture.json is written.
    ///
    /// With `scan` options the checks are watched and written into the capture.
    /// If `scan.endWhenGood` is set the scan ends itself when they are met, or
    /// after `scan.maxSeconds`; `duration` and `stillsMode` are then not used.
    /// Otherwise the burst is the fixed one, exactly as without options.
    func captureBurst(writer: CaptureWriter, duration: TimeInterval, stillsMode: StillsMode,
                      scan: ScanOptions? = nil,
                      completion: @escaping (CaptureResult) -> Void) {
        let endsItself = scan?.endWhenGood ?? false
        let duration = endsItself ? (scan?.maxSeconds ?? duration) : duration
        queue.async {
            guard self.running, self.burst == nil else {
                writer.addWarning(self.running ? "a burst was already running" : "ARKit session was not running")
                writer.finish(completion: completion)
                return
            }
            self.nextBurstID += 1
            let burst = Burst(id: self.nextBurstID, writer: writer, duration: duration,
                              stillsMode: stillsMode, completion: completion)
            if let scan {
                burst.judge = ScanJudge(options: scan)
                burst.sweepAsked = scan.sweep
                burst.sweepTurned = scan.sweepTurned
            }
            self.burst = burst
            self.sheetWatch.reset()

            // If frames stop arriving, do not leave the UI waiting forever.
            let sweepRoom = burst.sweepAsked ? SweepRun.maxSeconds + 2 : 0
            self.queue.asyncAfter(deadline: .now() + duration + 4 + sweepRoom) {
                guard !burst.finished else { return }
                burst.writer.addWarning("burst timed out waiting for frames or stills")
                self.finish(burst)
            }
        }
    }

    /// Ends a scan that ends itself before it is good. Main thread or any other.
    /// Does nothing for a fixed burst.
    func endBurstEarly() {
        queue.async {
            guard let burst = self.burst, burst.recording,
                  burst.judge?.options.endWhenGood == true else { return }
            burst.endRequestedByUser = true
        }
    }

    private func finish(_ burst: Burst) {
        guard !burst.finished else { return }
        burst.finished = true
        burst.recording = false
        if self.burst === burst { self.burst = nil }
        // What has been measured by now; a frame still being measured is left out.
        if let sheet = sheetWatch.record() {
            burst.writer.setSheetCondition(sheet)
        }
        if let light = LightRecord.summarize(intensities: burst.lightIntensities,
                                             temperatures: burst.lightTemperatures) {
            burst.writer.setLight(light)
        }
        if burst.sweepAsked {
            // A photo that came after the sweep ended may have joined it: the run's
            // own record is the latest word.
            let record = burst.sweep?.record() ?? burst.sweepRecord ?? SweepGuide.notStartedRecord("scanNotGood")
            burst.writer.setSweep(record)
        }
        if let judge = burst.judge {
            // Every scan is kept, good or not, with what the checks saw.
            let record = judge.makeRecord(endedBy: burst.endedBy ?? "interrupted")
            burst.writer.setScan(record)
            let endsItself = judge.options.endWhenGood
            if endsItself, record.endedBy != "good", !record.missing.isEmpty {
                let names = record.missing.map { ScanCheck.title(forMissing: $0) }
                let why: String
                switch record.endedBy {
                case "timeLimit": why = "at the time limit"
                case "user": why = "early, by hand"
                default: why = "early"
                }
                burst.writer.addWarning("The scan ended \(why) without: \(names.joined(separator: ", ")).")
            }
            let endedBy = record.endedBy
            let missing = record.missing
            let onScanEnded = self.onScanEnded
            DispatchQueue.main.async { onScanEnded?(endedBy, endsItself, missing) }
            // The same page is not scanned again by itself.
            autoArmed = false
            idleSteadySince = nil
            pageLostSince = nil
            // Let the live reading show again at once.
            lastScanPublish = 0
        }
        burst.writer.finish(completion: burst.completion)
    }

    private func requestStill(for burst: Burst, at time: TimeInterval) {
        burst.stillInFlight = true
        burst.lastStillRequest = time
        burst.stillsRequested += 1
        // Where the page is now, for measuring the photo's sharpness on it.
        let corners = pageFinder.current(at: time).reading?.imageCorners ?? []
        let lensPosition = cameraDevice.map { Double($0.lensPosition) }
        let measureQueue = self.measureQueue
        session.captureHighResolutionFrame { [weak self] frame, error in
            guard let self else { return }
            var payload: StillPayload?
            if let frame {
                let camera = frame.camera
                payload = StillPayload(
                    pixelBuffer: frame.capturedImage,
                    timestamp: frame.timestamp,
                    intrinsics: camera.intrinsics,
                    imageResolution: camera.imageResolution,
                    transform: camera.transform,
                    trackingState: Self.trackingName(camera.trackingState).state,
                    exposureDuration: camera.exposureDuration,
                    iso: Self.isoSpeed(frame.exifData),
                    exposureOffset: Double(camera.exposureOffset),
                    lensPosition: lensPosition,
                    sharpness: nil)
            }
            let errorText = error?.localizedDescription
            let arrived = payload
            // Measure the photo off the delegate queue, then hand it over.
            measureQueue.async {
                var finalPayload = arrived
                if let buffer = arrived?.pixelBuffer {
                    finalPayload?.sharpness = ScanMeasure.sharpness(buffer, corners: corners)
                }
                let measured = finalPayload
                self.queue.async {
                    self.stillArrived(burst, payload: measured, errorText: errorText)
                }
            }
        }
    }

    private func stillArrived(_ burst: Burst, payload: StillPayload?, errorText: String?) {
        guard !burst.finished else { return }
        burst.stillInFlight = false
        let forSweep = burst.stillIsForSweep
        burst.stillIsForSweep = false

        if let payload {
            let buffer = payload.pixelBuffer
            // The intrinsics belong to `imageResolution`; the buffer is normally
            // that size, but scale the focal length if not.
            let stillWidth = CVPixelBufferGetWidth(buffer)
            var focal = payload.intrinsics.columns.0.x
            if payload.imageResolution.width > 0 {
                focal *= Float(stillWidth) / Float(payload.imageResolution.width)
            }
            // A photo of the sweep is kept only if sharp and far enough from the
            // others; one that is not is dropped, not written.
            var sweepOffset: [Double]?
            var sweepDistance: Double?
            var sweepMotion: StillMotionRecord?
            var keep = true
            if forSweep, let sweep = burst.sweep {
                let motion = motionTracker.around(payload.timestamp)
                var blur: Float?
                if let motion {
                    let pixels = MotionTracker.blurPixels(motion, exposure: payload.exposureDuration,
                                                          focalVideoPixels: focal, stillScale: 1,
                                                          distanceMeters: burst.judge?.distanceMeters ?? ScanTuning.defaultDistanceMeters)
                    if pixels.isFinite {
                        blur = pixels
                        sweepMotion = StillMotionRecord(angularDegreesPerSecond: Double(motion.angularDegreesPerSecond),
                                                        translationMMPerSecond: Double(motion.translationMMPerSecond),
                                                        blurPixels: Double(pixels))
                    }
                }
                let sharp = payload.trackingState == "normal"
                    && SweepGuide.isSharp(edgeWidth: payload.sharpness?.edgeWidthPixels, blur: blur)
                let offered = sweep.offer(transform: payload.transform, sharp: sharp)
                keep = offered.kept
                sweepOffset = offered.offsetMM
                sweepDistance = offered.distanceMM
            }

            if keep {
                let index = burst.nextStillIndex
                burst.nextStillIndex += 1
                var record = StillRecord(
                    index: index,
                    timestamp: payload.timestamp,
                    imageWidth: stillWidth,
                    imageHeight: CVPixelBufferGetHeight(buffer),
                    intrinsics: Geometry.rowMajor(payload.intrinsics),
                    intrinsicsReferenceWidth: Int(payload.imageResolution.width.rounded()),
                    intrinsicsReferenceHeight: Int(payload.imageResolution.height.rounded()),
                    cameraToWorld: Geometry.cameraToWorldRowMajor(arkitTransform: payload.transform))
                record.trackingState = payload.trackingState
                record.exposureDuration = payload.exposureDuration
                record.iso = payload.iso
                record.exposureOffset = payload.exposureOffset
                record.lensPosition = payload.lensPosition
                if let sharpness = payload.sharpness {
                    record.sharpness = StillSharpnessRecord(
                        method: ScanMeasure.sharpnessMethod,
                        edgeWidthPixels: Double(sharpness.edgeWidthPixels),
                        across: sharpness.across.map { Double($0) },
                        down: sharpness.down.map { Double($0) },
                        edges: sharpness.edges)
                }
                if forSweep, let sweep = burst.sweep {
                    // Not shown to the judge: the page photo stays the one the
                    // page is made from.
                    sweep.kept(index: index)
                    record.motion = sweepMotion
                    record.sweepOffsetMM = sweepOffset?.map { ($0 * 10).rounded() / 10 }
                    record.sweepDistanceMM = sweepDistance.map { ($0 * 10).rounded() / 10 }
                    if let start = burst.startTime { record.scanSeconds = payload.timestamp - start }
                } else if let judge = burst.judge {
                    photoWidth = stillWidth
                    let note = judge.noteStill(index: index,
                                               timestamp: payload.timestamp,
                                               transform: payload.transform,
                                               exposure: payload.exposureDuration,
                                               focalStillPixels: focal,
                                               stillWidth: stillWidth,
                                               videoWidth: burst.videoWidth,
                                               stillHeight: CVPixelBufferGetHeight(buffer),
                                               sharpness: payload.sharpness,
                                               motion: motionTracker.around(payload.timestamp))
                    record.motion = note.motion
                    record.scanSeconds = note.seconds
                    record.checksMet = note.checks
                    record.distanceMeters = note.distanceMeters
                    record.pixelsPerMM = note.pixelsPerMM
                }
                burst.stillPoses[index] = payload.transform
                let quality = Self.stillQuality
                burst.writer.addStill(record) {
                    PixelBufferTools.jpegData(buffer, quality: quality)
                }
            }
        } else {
            burst.writer.addWarning("high-resolution still failed: \(errorText ?? "no frame")")
        }

        // The sweep may have what it wanted with this photo.
        if burst.recording, let sweep = burst.sweep, let done = sweep.done {
            endSweep(burst, done)
            return
        }
        guard !burst.recording else { return }
        if burst.finalStillRequested || burst.stillsMode == .first {
            finish(burst)
        } else {
            burst.finalStillRequested = true
            requestStill(for: burst, at: burst.lastStillRequest)
        }
    }

    // MARK: Guided sweep

    /// The scan is about to end as `endedBy` ("good", or "fixedBurst"). If it asked
    /// for a sweep and one can begin, it begins and the scan goes on recording.
    /// Returns whether it began. Delegate queue.
    private func beginSweepIfAsked(_ burst: Burst, frame: ARFrame, endedBy: String) -> Bool {
        guard burst.sweepAsked, burst.sweep == nil, burst.sweepRecord == nil else { return false }
        guard let judge = burst.judge, judge.hasSharpPhoto, let anchor = judge.bestStillIndex,
              let anchorPose = burst.stillPoses[anchor] else {
            burst.sweepRecord = SweepGuide.notStartedRecord("noPhoto")
            return false
        }
        guard case .normal = frame.camera.trackingState else {
            burst.sweepRecord = SweepGuide.notStartedRecord("tracking")
            return false
        }
        let run = SweepRun(startTime: frame.timestamp, anchorIndex: anchor, anchorTransform: anchorPose,
                           cameraTransform: frame.camera.transform, depth: burst.lastDepth,
                           imageCorners: judge.pageImageCorners, verdict: sheetWatch.record()?.verdict,
                           turned: burst.sweepTurned)
        burst.sweep = run
        burst.sweepScanEndedBy = endedBy
        burst.sweepBaseSnapshot = lastScanSnapshot ?? ScanSnapshot()
        // No closing photo of a fixed burst: the sweep takes its own.
        burst.finalStillRequested = true
        updateSweep(burst, run, frame: frame, trackingNormal: true)
        return true
    }

    /// One video frame of a running sweep. Delegate queue.
    private func updateSweep(_ burst: Burst, _ sweep: SweepRun, frame: ARFrame, trackingNormal: Bool) {
        let step = sweep.update(time: frame.timestamp, transform: frame.camera.transform,
                                trackingNormal: trackingNormal, endRequested: burst.endRequestedByUser)
        if let end = step.end {
            endSweep(burst, end, closingFrom: trackingNormal ? frame.camera.transform : nil)
            return
        }
        if step.wantStill, !burst.stillInFlight {
            sweep.lastRequest = frame.timestamp
            burst.stillIsForSweep = true
            requestStill(for: burst, at: frame.timestamp)
        }
        let page = pageFinder.current(at: frame.timestamp)
        var snapshot = burst.sweepBaseSnapshot
        snapshot.scanning = true
        snapshot.cue = step.text
        snapshot.cueSymbol = nil
        snapshot.holding = false
        snapshot.outline = page.outline
        var center: CGPoint?
        if let corners = page.outline?.corners, corners.count == 4 {
            center = CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
        }
        snapshot.sweep = SweepCue(viewRadians: sweep.arrowViewRadians,
                                  progress: (step.progress * 50).rounded() / 50, text: step.text,
                                  center: center)
        publishScan(snapshot, at: frame.timestamp)
    }

    /// Ends a running sweep, and with it the scan, keeping every photo it kept.
    /// `closingFrom`: the camera's pose as the slide ends, when tracking is sound.
    /// If the slide stopped short and the phone has gone well past the farthest kept
    /// photo, one closing photo is taken there first, so that the far end of the
    /// slide is among the photos.
    private func endSweep(_ burst: Burst, _ reason: String, closingFrom pose: simd_float4x4? = nil) {
        guard let sweep = burst.sweep, burst.recording else { return }
        sweep.end(reason)
        if let pose, !burst.stillInFlight, reason != "reached", reason != "full",
           sweep.wantsClosingStill(pose) {
            sweep.closing = true
            burst.stillIsForSweep = true
            requestStill(for: burst, at: burst.lastStillRequest)
        }
        burst.recording = false
        burst.endedBy = burst.sweepScanEndedBy
        burst.finalStillRequested = true
        if !burst.stillInFlight {
            finish(burst)
        }
        // Otherwise stillArrived() finishes.
    }

    // MARK: ARSessionDelegate

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let depthData = useSmoothedDepth ? frame.smoothedSceneDepth : frame.sceneDepth
        let tracking = Self.trackingName(frame.camera.trackingState)

        if frame.timestamp - lastStatusTime >= 0.2 || frame.timestamp < lastStatusTime {
            lastStatusTime = frame.timestamp
            var size: String?
            var center: Float?
            if let map = depthData?.depthMap {
                size = "\(CVPixelBufferGetWidth(map))x\(CVPixelBufferGetHeight(map))"
                center = PixelBufferTools.centerDepthMeters(map)
            }
            publishStatus(tracking: tracking.display, depthSize: size, center: center)
        }

        motionTracker.update(timestamp: frame.timestamp, transform: frame.camera.transform)

        // The page's outline, a few times a second. Only the pixel buffer is
        // handed on, and only when the finder is free.
        if pageFinder.wantsFrame(at: frame.timestamp) {
            // The camera view is upright and 3:4, the shape of the picture
            // turned upright, so nothing is cropped.
            let toView = frame.displayTransform(for: .portrait, viewportSize: CGSize(width: 3, height: 4))
            pageFinder.submit(frame.capturedImage, timestamp: frame.timestamp, toView: toView)
        }

        // The live picture's sharpness, about five times a second, on its own
        // queue. A page out of view for a second starts the watch afresh.
        if focusWatch.wantsFrame(at: frame.timestamp) {
            let seen = pageFinder.current(at: frame.timestamp).reading
            if seen?.found == true {
                focusPageLostSince = nil
            } else if let lost = focusPageLostSince, frame.timestamp >= lost {
                if frame.timestamp - lost >= 1.0 { focusWatch.reset() }
            } else {
                focusPageLostSince = frame.timestamp
            }
            focusWatch.submit(frame.capturedImage, timestamp: frame.timestamp,
                              corners: seen?.imageCorners ?? [])
        }

        guard let burst, burst.recording else {
            // Not scanning: show the checks as they are now, about ten times a second.
            idleFrameCount += 1
            if self.burst == nil, idleFrameCount % 6 == 0 {
                let page = pageFinder.current(at: frame.timestamp)
                var reading = makeReading(frame: frame, depthData: depthData,
                                          trackingNormal: tracking.state == "normal", outline: page.reading)
                // "Move closer" for the page's size in pixels stands only so long.
                // While it stands it clears a little above the limit (the
                // time, being over zero, tells the judge it stands).
                if let since = coarseSince, frame.timestamp >= since {
                    reading.resolutionCueSeconds = max(0.001, frame.timestamp - since)
                }
                if ScanJudge.tooCoarse(reading) {
                    if coarseSince == nil || frame.timestamp < (coarseSince ?? 0) {
                        coarseSince = frame.timestamp
                        reading.resolutionCueSeconds = 0
                    }
                } else {
                    coarseSince = nil
                    reading.resolutionCueSeconds = 0
                }
                var snapshot = ScanJudge.idleSnapshot(reading, autoStart: autoStartEnabled)
                snapshot.cue = idleCueHold.update(snapshot.cue, time: frame.timestamp)
                snapshot.outline = page.outline
                publishScan(snapshot, at: frame.timestamp)
                approachWatch.add(time: frame.timestamp, meters: reading.depth?.medianMeters)
                considerAutoStart(snapshot, pageSeen: page.reading?.found == true,
                                  approaching: approachWatch.approaching, at: frame.timestamp)
            }
            return
        }

        let start: TimeInterval
        if let known = burst.startTime {
            start = known
        } else {
            start = frame.timestamp
            burst.startTime = start
            requestStill(for: burst, at: start)
        }

        if let depthData {
            var keepDepth = true
            if burst.sweep != nil {
                burst.sweepFrames += 1
                keepDepth = burst.sweepFrames % Self.sweepFrameStride == 1
            }
            if keepDepth {
                record(frame: frame, depthData: depthData, tracking: tracking, into: burst)
            }
        }

        // The sweep has the scan from here until it ends.
        if let sweep = burst.sweep {
            updateSweep(burst, sweep, frame: frame, trackingNormal: tracking.state == "normal")
            return
        }

        if let judge = burst.judge {
            burst.videoWidth = Int(frame.camera.imageResolution.width.rounded())
            coarseSince = nil
            approachWatch.reset()
            idleCueHold.reset()
            let page = pageFinder.current(at: frame.timestamp)
            let reading = makeReading(frame: frame, depthData: depthData,
                                      trackingNormal: tracking.state == "normal", outline: page.reading)
            let outcome = judge.update(reading, cameraTransform: frame.camera.transform)
            var snapshot = outcome.snapshot
            snapshot.outline = page.outline
            publishScan(snapshot, at: frame.timestamp)
            if judge.options.endWhenGood {
                var end: String?
                if burst.endRequestedByUser {
                    end = "user"
                } else {
                    switch outcome.decision {
                    case .good: end = "good"
                    case .timeLimit: end = "timeLimit"
                    case .goOn: end = nil
                    }
                }
                if let end {
                    // A good scan that asked for a sweep goes on into it.
                    if end == "good", beginSweepIfAsked(burst, frame: frame, endedBy: end) {
                        return
                    }
                    burst.recording = false
                    burst.endedBy = end
                    // No closing photo: the scan has the ones it wanted.
                    burst.finalStillRequested = true
                    if burst.nextDepthIndex == 0 {
                        burst.writer.addWarning("no frame in the burst carried depth")
                    }
                    if !burst.stillInFlight {
                        finish(burst)
                    }
                    // Otherwise stillArrived() finishes.
                } else if !burst.stillInFlight,
                          judge.wantsStill(count: burst.stillsRequested,
                                           sinceLast: frame.timestamp - burst.lastStillRequest) {
                    requestStill(for: burst, at: frame.timestamp)
                }
                return
            }
            // A fixed burst: the judge only watched. Carry on as before.
        }

        let elapsed = frame.timestamp - start
        // A fixed burst that asked for a sweep: it begins as soon as a sharp photo
        // is in hand and the scan's short minimum has passed.
        if burst.sweepAsked, burst.sweepRecord == nil, elapsed >= ScanTuning.minSeconds,
           burst.judge?.hasSharpPhoto == true,
           beginSweepIfAsked(burst, frame: frame, endedBy: "fixedBurst") {
            return
        }
        if elapsed >= burst.duration {
            if beginSweepIfAsked(burst, frame: frame, endedBy: "fixedBurst") {
                return
            }
            burst.recording = false
            burst.endedBy = "fixedBurst"
            if burst.nextDepthIndex == 0 {
                burst.writer.addWarning("no frame in the burst carried depth")
            }
            if !burst.stillInFlight {
                if burst.stillsMode == .first {
                    finish(burst)
                } else {
                    burst.finalStillRequested = true
                    requestStill(for: burst, at: frame.timestamp)
                }
            }
            // Otherwise stillArrived() asks for the final still, or finishes.
        } else if burst.stillsMode == .all,
                  !burst.stillInFlight,
                  frame.timestamp - burst.lastStillRequest >= Self.stillInterval,
                  burst.duration - elapsed > 0.15 {
            requestStill(for: burst, at: frame.timestamp)
        }
    }

    private func record(frame: ARFrame, depthData: ARDepthData,
                        tracking: (state: String, reason: String?, display: String),
                        into burst: Burst) {
        guard let depth = PixelBufferTools.copyDepthFloat32(depthData.depthMap) else {
            burst.writer.addWarning("frame at \(frame.timestamp): depth map was not DepthFloat32; skipped")
            return
        }
        var confidence: Data?
        if let map = depthData.confidenceMap,
           let copy = PixelBufferTools.copyUInt8(map),
           copy.width == depth.width, copy.height == depth.height {
            confidence = copy.data
        }
        let previewBuffer = PixelBufferTools.downscaledBGRA(frame.capturedImage, targetWidth: Self.previewWidth)

        let camera = frame.camera
        let index = burst.nextDepthIndex
        burst.nextDepthIndex += 1
        var record = DepthFrameRecord(
            index: index,
            timestamp: frame.timestamp,
            depthWidth: depth.width,
            depthHeight: depth.height,
            intrinsics: Geometry.rowMajor(camera.intrinsics),
            intrinsicsReferenceWidth: Int(camera.imageResolution.width.rounded()),
            intrinsicsReferenceHeight: Int(camera.imageResolution.height.rounded()),
            cameraToWorld: Geometry.cameraToWorldRowMajor(arkitTransform: camera.transform),
            trackingState: tracking.state)
        record.trackingStateReason = tracking.reason
        record.exposureDuration = camera.exposureDuration
        if burst.sweepAsked {
            burst.lastDepth = SweepDepthSample(depth: depth.data, confidence: confidence,
                                               width: depth.width, height: depth.height,
                                               intrinsics: record.intrinsics,
                                               referenceWidth: record.intrinsicsReferenceWidth,
                                               referenceHeight: record.intrinsicsReferenceHeight)
        }
        if let estimate = frame.lightEstimate {
            burst.lightIntensities.append(Double(estimate.ambientIntensity))
            burst.lightTemperatures.append(Double(estimate.ambientColorTemperature))
        }

        if let previewBuffer, sheetWatch.wantsFrame(at: frame.timestamp) {
            sheetWatch.submit(preview: previewBuffer, depth: depth.data, confidence: confidence,
                              depthWidth: depth.width, depthHeight: depth.height,
                              intrinsics: record.intrinsics,
                              referenceWidth: record.intrinsicsReferenceWidth,
                              referenceHeight: record.intrinsicsReferenceHeight,
                              timestamp: frame.timestamp)
        }

        var preview: (() -> Data?)?
        if let previewBuffer {
            let quality = Self.previewQuality
            preview = { PixelBufferTools.jpegData(previewBuffer, quality: quality) }
        }
        burst.writer.addDepthFrame(record, depth: depth.data, confidence: confidence, preview: preview)

        let count = burst.nextDepthIndex
        let onProgress = self.onProgress
        DispatchQueue.main.async { onProgress?(count) }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        running = false
        lastError = error.localizedDescription
        publishStatus(tracking: "-", depthSize: nil, center: nil)
        if let burst {
            burst.writer.addWarning("session failed: \(error.localizedDescription)")
            finish(burst)
        }
        DispatchQueue.main.async {
            // The high-resolution video format is the only optional part of
            // the configuration; try once more without it.
            guard self.runningOnMain, self.highResolutionFormatOnMain else { return }
            self.highResolutionFormatOnMain = false
            self.runningOnMain = false
            self.runOnMain()
        }
    }

    func sessionWasInterrupted(_ session: ARSession) {
        if let burst {
            burst.writer.addWarning("session was interrupted during the burst")
            finish(burst)
        }
    }

    // MARK: Helpers

    /// Delegate queue. Samples the frame's depth and brightness; a few thousand
    /// pixels in all.
    private func makeReading(frame: ARFrame, depthData: ARDepthData?, trackingNormal: Bool,
                             outline: OutlineReading?) -> FrameReading {
        var reading = FrameReading(
            timestamp: frame.timestamp,
            trackingNormal: trackingNormal,
            exposure: frame.camera.exposureDuration,
            focalVideoPixels: frame.camera.intrinsics.columns.0.x,
            motion: motionTracker.now,
            depth: depthData.flatMap { ScanMeasure.depth($0.depthMap, confidence: $0.confidenceMap) },
            light: ScanMeasure.light(frame.capturedImage),
            outline: outline)
        // The photo's width over the video's, once a photo has shown it.
        if photoWidth > 0, frame.camera.imageResolution.width > 0 {
            reading.stillScale = Float(photoWidth) / Float(frame.camera.imageResolution.width)
        }
        // Too near: once said, it stands until clearly beyond the limit.
        if let meters = reading.depth?.medianMeters {
            nearLatched = ScanJudge.tooNear(meters, latched: nearLatched)
        } else {
            nearLatched = false
        }
        reading.nearLatched = nearLatched
        let focus = focusWatch.current(at: frame.timestamp)
        reading.liveEdgeWidth = focus.width
        // Soft beside the best seen on this page, or the lens is moving.
        reading.softFocus = focus.soft || (cameraDevice?.isAdjustingFocus ?? false)
        return reading
    }

    /// ISO from an ARFrame's EXIF, if it carries one.
    private static func isoSpeed(_ exif: [String: Any]) -> Double? {
        if let list = exif["ISOSpeedRatings"] as? [NSNumber], let first = list.first {
            return first.doubleValue
        }
        return (exif["ISOSpeedRatings"] as? NSNumber)?.doubleValue
    }

    /// Delegate queue, before a scan. Starts one by itself when that is on and
    /// Vision has seen the page, whole and still, for long enough, and the phone
    /// is no longer coming closer (`approaching`: see ApproachWatch).
    private func considerAutoStart(_ snapshot: ScanSnapshot, pageSeen: Bool, approaching: Bool,
                                   at time: TimeInterval) {
        guard autoStartEnabled else {
            idleSteadySince = nil
            return
        }
        if !pageSeen {
            idleSteadySince = nil
            // Gone for a second: the next page may start by itself.
            if let lost = pageLostSince, time >= lost {
                if time - lost >= 1.0 { autoArmed = true }
            } else {
                pageLostSince = time
            }
            return
        }
        pageLostSince = nil
        let ready: Set<ScanCheck> = [.page, .steady, .depth]
        guard autoArmed, snapshot.met.isSuperset(of: ready) else {
            idleSteadySince = nil
            return
        }
        guard let since = idleSteadySince, time >= since else {
            idleSteadySince = time
            return
        }
        // Still coming closer: not yet. The hold is not restarted, so the scan
        // starts as soon as the distance settles (within settleWindowSeconds).
        if time - since >= ScanTuning.autoStartSeconds, !approaching {
            autoArmed = false
            idleSteadySince = nil
            let onAutoStart = self.onAutoStart
            DispatchQueue.main.async { onAutoStart?() }
        }
    }

    /// Delegate queue. Sends a snapshot to the screen if it changed, at most
    /// about fifteen times a second.
    private func publishScan(_ snapshot: ScanSnapshot, at time: TimeInterval) {
        guard snapshot != lastScanSnapshot else { return }
        guard time - lastScanPublish >= 0.066 || time < lastScanPublish else { return }
        lastScanPublish = time
        lastScanSnapshot = snapshot
        let onScan = self.onScan
        DispatchQueue.main.async { onScan?(snapshot) }
    }

    private func publishStatus(tracking: String, depthSize: String?, center: Float?) {
        var status = LiveStatus(source: .arkit)
        status.running = running
        status.tracking = tracking
        status.depthAvailable = depthSize != nil
        status.depthSize = depthSize ?? "-"
        status.centerDepthMeters = center
        status.detail = "video \(videoFormatDescription)" + (useSmoothedDepth ? ", smoothed depth" : ", raw depth")
        status.message = lastError
        let onStatus = self.onStatus
        DispatchQueue.main.async { onStatus?(status) }
    }

    private static func trackingName(_ state: ARCamera.TrackingState) -> (state: String, reason: String?, display: String) {
        switch state {
        case .normal:
            return ("normal", nil, "normal")
        case .notAvailable:
            return ("notAvailable", nil, "notAvailable")
        case .limited(let reason):
            let name: String
            switch reason {
            case .initializing: name = "initializing"
            case .excessiveMotion: name = "excessiveMotion"
            case .insufficientFeatures: name = "insufficientFeatures"
            case .relocalizing: name = "relocalizing"
            @unknown default: name = "unknown"
            }
            return ("limited", name, "limited (\(name))")
        }
    }
}
