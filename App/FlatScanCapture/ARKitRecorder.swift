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
//
// Frames and photos are read as SourceFrame and SourceStill (FrameSource.swift).
// On a phone they come from the ARSession. In a debug build in the simulator,
// launched with -simCapture, a player makes them up instead
// (SimCapturePlayer.swift) and hands them to the same code.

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
    /// The phone's raw motion readings for the running scan, written beside the
    /// capture. Started and stopped on `queue`; it guards its own numbers.
    private let motionLog = MotionLog()
    private var idleFrameCount = 0
    /// The newest frame's time, for the live outline log's end of scan.
    private var lastFrameTime: TimeInterval = 0
    private var lastScanPublish: TimeInterval = 0
    private var lastScanSnapshot: ScanSnapshot?
    /// Before a scan: the live reading and "Start by itself" (FlattenKit's rules).
    private var idle = ScanIdle(tuning: ScanTuning.rules)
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
    /// Where photos come from: the ARSession, or the simulated-capture player.
    /// Set on the main thread before the session runs.
    private var stillSource: StillSource!
    #if DEBUG && targetEnvironment(simulator)
    /// The simulated session, when the app was launched with -simCapture.
    private var simPlayer: SimCapturePlayer?
    #endif
    /// Photos are measured here, off the delegate queue.
    private let measureQueue = DispatchQueue(label: "com.flatscan.capture.stillmeasure", qos: .userInitiated)
    /// The battery and the heat, for each capture. The model opens and closes it.
    let power = PowerWatch()
    /// The camera ARKit runs, for the lens's state. Set once per run.
    private var cameraDevice: AVCaptureDevice?
    /// "Move back a little" stood on the last reading.
    private var nearLatched = false

    // The flashlight. Written on `queue` unless noted.
    /// Main thread only: whether a torch can be switched from here. True with a
    /// torch on the camera ARKit runs, or in a simulated Debug session.
    private(set) var torchAvailable = false
    /// Called on the main queue with whether a torch can be switched and
    /// whether it is on, when either changes (or fails to change as asked).
    var onTorch: ((_ available: Bool, _ on: Bool) -> Void)?
    private var torchOn = false
    /// A simulated session has no device: the torch is a state only.
    private var torchSimulated = false
    private var torchPresent = false
    /// The person switched it off by hand: no more offers this session.
    private var torchDeclined = false
    private var torchWatch = TorchOfferWatch(patienceSeconds: ScanTuning.torchOfferPatienceSeconds)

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
        /// Photos that came back with numbers that cannot be used (see
        /// `CaptureFormat.unusableCameraReason`) and could not be mended from the
        /// video: not written, asked for again.
        var unusableStills = 0
        /// The first of those is asked for again at once, and does not count
        /// against the photos the scan may ask for.
        var retryStill = false
        /// The cameras of the last moments' video frames, to mend a photo from.
        var video: [FlattenKit.CameraReading] = []
        /// Longer than any photo takes to arrive and be measured.
        static let videoSeconds: TimeInterval = 5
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
        /// See `StillRecord.cameraFrom`.
        var cameraFrom: String?
        var trackingState: String
        var exposureDuration: TimeInterval
        var iso: Double?
        var exposureOffset: Double?
        var lensPosition: Double?
        var sharpness: SharpnessReading?
        /// The torch when the photo was asked for: nil with no torch.
        var torchOn: Bool?
        var torchLevel: Double?
    }

    override init() {
        super.init()
        pageFinder.onSearch = { [power] cpu, wall in power.searched(cpuSeconds: cpu, wallSeconds: wall) }
        session.delegate = self
        session.delegateQueue = queue
        stillSource = ARKitStillSource(session: session)
    }

    // MARK: Session control

    /// Main thread. Also used to apply a changed smoothing toggle.
    func start(smoothedDepth: Bool) {
        queue.async {
            self.torchDeclined = false
            self.torchWatch.reset()
        }
        #if targetEnvironment(simulator)
        // No camera in the simulator: no session is run. The screen shows a
        // placeholder (ContentView.preview), or with -simCapture the
        // simulated session's pictures.
        #if DEBUG
        torchAvailable = true
        onTorch?(true, false)
        queue.sync { self.torchSimulated = true; self.torchPresent = true }
        startSimulated()
        #endif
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
        // The torch never stays lit when the session pauses.
        setTorch(false, byHand: false)
        session.pause()
        #if DEBUG && targetEnvironment(simulator)
        simPlayer?.pause()
        #endif
        power.cameraStopped()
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
            self.idle.setAutoStart(value)
        }
    }

    /// Any thread. The receiver of `onAutoStart` could not start a scan.
    func rearmAutoStart() {
        queue.async {
            self.idle.rearm()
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
        torchAvailable = device?.hasTorch == true
        onTorch?(torchAvailable, false)
        queue.sync {
            self.torchPresent = device?.hasTorch == true
            self.useSmoothedDepth = smoothed
            self.running = true
            self.videoFormatDescription = description
            self.lastError = nil
            self.cameraDevice = device
        }
        session.run(configuration, options: reset ? [.resetTracking, .removeExistingAnchors] : [])
        power.setVideo(width: Int(format.imageResolution.width), height: Int(format.imageResolution.height),
                       fps: format.framesPerSecond)
        power.cameraStarted()
    }

    // MARK: Torch

    /// Any thread. Turns the torch on or off. `byHand`: the person did it; an
    /// off by hand stops the offers for this session. The state it ends in
    /// goes to `onTorch`.
    func setTorch(_ on: Bool, byHand: Bool) {
        queue.async {
            if byHand, !on { self.torchDeclined = true }
            self.applyTorch(on)
        }
    }

    /// `queue`. Locks the camera ARKit runs, sets the torch, unlocks. A
    /// simulated session has no camera: the state is all there is.
    private func applyTorch(_ wanted: Bool) {
        var now = wanted && torchPresent
        if torchSimulated {
            // Nothing to drive.
        } else if let device = cameraDevice, device.hasTorch {
            if device.torchMode != (now ? AVCaptureDevice.TorchMode.on : .off) {
                do {
                    try device.lockForConfiguration()
                    defer { device.unlockForConfiguration() }
                    if now {
                        try device.setTorchModeOn(level: ScanTuning.torchLevel)
                    } else {
                        device.torchMode = .off
                    }
                } catch {
                    now = false
                }
            }
        } else {
            now = false
        }
        torchOn = now
        if !now { torchWatch.reset() }
        let available = torchPresent
        let onTorch = self.onTorch
        DispatchQueue.main.async { onTorch?(available, now) }
    }

    /// `queue`. The scan screen with the flashlight offered, when it is time:
    /// the light has been too dark for the patience, the torch is there and
    /// off, and the person has not switched it off by hand.
    private func withTorchOffer(_ snapshot: ScanSnapshot, at time: TimeInterval) -> ScanSnapshot {
        let eligible = torchPresent && !torchOn && !torchDeclined
        guard torchWatch.update(lowLight: snapshot.lowLight && eligible, time: time) else { return snapshot }
        var screen = ScanScreen()
        screen.cue = snapshot.cue
        screen = ScanRules.offeringTorch(screen)
        var offered = snapshot
        offered.cue = screen.cue
        offered.torchOffer = true
        return offered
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
                burst.judge?.setIdleTrace(self.idle)
                burst.sweepAsked = scan.sweep
                burst.sweepTurned = scan.sweepTurned
            }
            self.burst = burst
            self.power.scanBegan()
            self.sheetWatch.reset()
            // Stopped in finish(), which every end of a scan reaches (done, session
            // stopped, timed out).
            self.motionLog.start()

            // If frames stop arriving, do not leave the UI waiting forever.
            let sweepRoom = burst.sweepAsked ? SweepRun.maxSeconds + 2 : 0
            #if DEBUG && targetEnvironment(simulator)
            // The simulated camera's clock goes at the machine's pace (SimCapturePlayer.clock).
            let slack: TimeInterval = self.simPlayer == nil ? 0 : 22
            #else
            let slack: TimeInterval = 0
            #endif
            self.queue.asyncAfter(deadline: .now() + duration + 4 + sweepRoom + slack) {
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
        // The live outline's last moments, with the outline the screen holds.
        let held = pageFinder.current(at: lastFrameTime).outline?.corners
        if let log = pageFinder.log.scanEnded(at: lastFrameTime, how: burst.endedBy ?? "interrupted", shown: held) {
            burst.writer.setLiveOutline(reads: log.reads.count, dropped: log.dropped) {
                try? LiveOutlineLog.encode(log)
            }
        }
        // Always stopped here, so the motion manager never outlives its scan.
        burst.writer.setMotion(motionLog.stop())
        if let record = power.record() { burst.writer.setPower(record) }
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
            idle.scanEnded()
            #if DEBUG && targetEnvironment(simulator)
            simPlayer?.scanEnded()
            #endif
            // Let the live reading show again at once.
            lastScanPublish = 0
        }
        burst.writer.finish(completion: burst.completion)
    }

    private func requestStill(for burst: Burst, at time: TimeInterval) {
        burst.stillInFlight = true
        burst.retryStill = false
        burst.lastStillRequest = time
        burst.stillsRequested += 1
        // Where the page is now, for measuring the photo's sharpness on it.
        let corners = pageFinder.current(at: time).reading?.imageCorners ?? []
        let lensPosition = cameraDevice.map { Double($0.lensPosition) }
        let torchOn: Bool? = torchPresent ? self.torchOn : nil
        let torchLevel: Double? = self.torchOn ? Double(ScanTuning.torchLevel) : nil
        power.photoAsked(torchOn: torchOn, torchLevel: torchLevel)
        let measureQueue = self.measureQueue
        stillSource.captureStill { [weak self] still, error in
            guard let self else { return }
            var payload: StillPayload?
            if let still {
                payload = StillPayload(
                    pixelBuffer: still.pixelBuffer,
                    timestamp: still.timestamp,
                    intrinsics: still.intrinsics,
                    imageResolution: still.imageResolution,
                    transform: still.transform,
                    trackingState: still.trackingState,
                    exposureDuration: still.exposureDuration,
                    iso: still.iso,
                    exposureOffset: still.exposureOffset,
                    lensPosition: lensPosition,
                    sharpness: nil,
                    torchOn: torchOn,
                    torchLevel: torchLevel)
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

    private func stillArrived(_ burst: Burst, payload arrived: StillPayload?, errorText arrivedError: String?) {
        guard !burst.finished else { return }
        burst.stillInFlight = false
        let forSweep = burst.stillIsForSweep
        burst.stillIsForSweep = false

        // A photo whose calibration is not all numbers takes it from the video
        // frame nearest in time. One that still cannot be used (a bad pose is never
        // mended) is a failed photo: not written, and asked for again as one that failed is.
        var payload = arrived.map { mended($0, in: burst) }
        var errorText = arrivedError
        if let given = payload, let reason = Self.unusableStillReason(given) {
            payload = nil
            burst.unusableStills += 1
            burst.retryStill = burst.unusableStills == 1 && !forSweep
            errorText = "\(reason) (unusable photo \(burst.unusableStills))"
        }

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
                record.cameraFrom = payload.cameraFrom
                record.trackingState = payload.trackingState
                record.exposureDuration = payload.exposureDuration
                record.iso = payload.iso
                record.exposureOffset = payload.exposureOffset
                record.lensPosition = payload.lensPosition
                record.torchOn = payload.torchOn
                record.torchLevel = payload.torchLevel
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
        if burst.retryStill, burst.nextStillIndex == 0 {
            // The scan is over and has no photo: the one that failed is asked for again.
            burst.finalStillRequested = true
            requestStill(for: burst, at: burst.lastStillRequest)
        } else if burst.finalStillRequested || burst.stillsMode == .first {
            finish(burst)
        } else {
            burst.finalStillRequested = true
            requestStill(for: burst, at: burst.lastStillRequest)
        }
    }

    /// The photo as it came when its camera numbers are sound, or cannot be mended;
    /// with a bad lens and a sound pose, the lens is taken from the video where it can
    /// be (FlattenKit's StillCamera). What was wrong goes into the capture either way. Delegate queue.
    private func mended(_ payload: StillPayload, in burst: Burst) -> StillPayload {
        let given = Self.cameraReading(timestamp: payload.timestamp, intrinsics: payload.intrinsics,
                                       resolution: payload.imageResolution, transform: payload.transform,
                                       tracking: payload.trackingState)
        guard !given.lensSound || !given.poseSound else { return payload }
        let outcome = FlattenKit.StillCamera.mend(given, from: burst.video)
        burst.writer.addStillFault(FlattenKit.StillCamera.fault(
            given, request: burst.stillsRequested, scanStart: burst.startTime,
            trackingState: payload.trackingState, outcome: outcome, video: burst.video,
            lastPhotoPose: burst.stillPoses.max { $0.key < $1.key }.map { Geometry.rowMajor($0.value) }))
        guard case .success(let made) = outcome else { return payload }
        var out = payload
        out.intrinsics = Geometry.matrix3(rowMajor: made.intrinsics)
        out.cameraFrom = "lens"
        return out
    }

    private static func cameraReading(timestamp: TimeInterval, intrinsics: simd_float3x3, resolution: CGSize,
                                      transform: simd_float4x4, tracking: String) -> FlattenKit.CameraReading {
        FlattenKit.CameraReading(timestamp: timestamp, intrinsics: Geometry.rowMajor(intrinsics),
                                 width: Double(resolution.width), height: Double(resolution.height),
                                 pose: Geometry.rowMajor(transform), trackingNormal: tracking == "normal")
    }

    /// Why a photo cannot be written, or nil when it can.
    private static func unusableStillReason(_ payload: StillPayload) -> String? {
        let width = CVPixelBufferGetWidth(payload.pixelBuffer)
        let height = CVPixelBufferGetHeight(payload.pixelBuffer)
        if width <= 0 || height <= 0 {
            return "the photo has no pixels"
        }
        if !(payload.imageResolution.width > 0) || !(payload.imageResolution.height > 0) {
            return "the photo's calibration has no size"
        }
        let intrinsics = Geometry.rowMajor(payload.intrinsics)
        let pose = Geometry.cameraToWorldRowMajor(arkitTransform: payload.transform)
        return CaptureFormat.unusableCameraReason(intrinsics: intrinsics, cameraToWorld: pose)
    }

    // MARK: Guided sweep

    /// The scan is about to end as `endedBy` ("good", or "fixedBurst"). If it asked
    /// for a sweep and one can begin, it begins and the scan goes on recording.
    /// Returns whether it began. Delegate queue.
    private func beginSweepIfAsked(_ burst: Burst, frame: SourceFrame, endedBy: String) -> Bool {
        guard burst.sweepAsked, burst.sweep == nil, burst.sweepRecord == nil else { return false }
        guard let judge = burst.judge, judge.hasSharpPhoto, let anchor = judge.bestStillIndex,
              let anchorPose = burst.stillPoses[anchor] else {
            burst.sweepRecord = SweepGuide.notStartedRecord("noPhoto")
            return false
        }
        guard frame.tracking.state == "normal" else {
            burst.sweepRecord = SweepGuide.notStartedRecord("tracking")
            return false
        }
        let run = SweepRun(startTime: frame.timestamp, anchorIndex: anchor, anchorTransform: anchorPose,
                           cameraTransform: frame.transform, depth: burst.lastDepth,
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
    private func updateSweep(_ burst: Burst, _ sweep: SweepRun, frame: SourceFrame, trackingNormal: Bool) {
        let step = sweep.update(time: frame.timestamp, transform: frame.transform,
                                trackingNormal: trackingNormal, endRequested: burst.endRequestedByUser)
        if let end = step.end {
            endSweep(burst, end, closingFrom: trackingNormal ? frame.transform : nil)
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
        let turn = ViewOrientation.current
        let toView = frame.toView(turn)
        setOutline(page.outline, on: &snapshot, toView: toView, turn: turn)
        var center: CGPoint?
        if let corners = snapshot.outline?.corners, corners.count == 4 {
            center = CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
        }
        snapshot.sweep = SweepCue(viewRadians: sweep.arrowViewRadians(toView: toView, viewport: turn.viewport),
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
        receive(SourceFrame(frame, smoothedDepth: useSmoothedDepth))
    }

    /// One camera frame, from ARKit or the simulated session. Delegate queue.
    private func receive(_ frame: SourceFrame) {
        let tracking = frame.tracking
        lastFrameTime = frame.timestamp

        if frame.timestamp - lastStatusTime >= 0.2 || frame.timestamp < lastStatusTime {
            lastStatusTime = frame.timestamp
            var size: String?
            var center: Float?
            if let map = frame.depthMap {
                size = "\(CVPixelBufferGetWidth(map))x\(CVPixelBufferGetHeight(map))"
                center = PixelBufferTools.centerDepthMeters(map)
            }
            publishStatus(tracking: tracking.display, depthSize: size, center: center)
        }

        motionTracker.update(timestamp: frame.timestamp, transform: frame.transform)
        if let burst {
            burst.video.append(Self.cameraReading(timestamp: frame.timestamp, intrinsics: frame.intrinsics,
                                                  resolution: frame.imageResolution, transform: frame.transform,
                                                  tracking: tracking.state))
            if let first = burst.video.first, frame.timestamp - first.timestamp > Burst.videoSeconds {
                burst.video.removeFirst()
            }
        }

        // The page's outline, a few times a second. Only the pixel buffer is
        // handed on, and only when the finder is free.
        if pageFinder.wantsFrame(at: frame.timestamp) {
            pageFinder.submit(frame.capturedImage, depthMap: frame.depthMap, confidenceMap: frame.confidenceMap,
                              intrinsics: frame.intrinsics, imageResolution: frame.imageResolution,
                              cameraToWorld: frame.transform, timestamp: frame.timestamp)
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
                let reading = makeReading(frame: frame,
                                          trackingNormal: tracking.state == "normal", outline: page.reading)
                // The cue, and whether to start by itself (ScanIdle: "Move closer"
                // for the page's pixels stands only so long, the two distance cues
                // do not flip at once, and no start while the phone approaches).
                let outcome = idle.update(reading, pageSeen: page.reading?.found == true)
                pageFinder.log.auto(autoStartState(started: outcome.start), at: frame.timestamp)
                var snapshot = ScanSnapshot(outcome.screen)
                setOutline(page.outline, on: &snapshot, frame: frame)
                publishScan(snapshot, at: frame.timestamp)
                if outcome.start {
                    let onAutoStart = self.onAutoStart
                    DispatchQueue.main.async { onAutoStart?() }
                }
            }
            return
        }

        let start: TimeInterval
        if let known = burst.startTime {
            start = known
        } else {
            start = frame.timestamp
            burst.startTime = start
            pageFinder.log.scanStarted(at: start)
            requestStill(for: burst, at: start)
        }

        if let depthMap = frame.depthMap {
            var keepDepth = true
            if burst.sweep != nil {
                burst.sweepFrames += 1
                keepDepth = burst.sweepFrames % Self.sweepFrameStride == 1
            }
            if keepDepth {
                record(frame: frame, depthMap: depthMap, tracking: tracking, into: burst)
            }
        }

        // The sweep has the scan from here until it ends.
        if let sweep = burst.sweep {
            updateSweep(burst, sweep, frame: frame, trackingNormal: tracking.state == "normal")
            return
        }

        if let judge = burst.judge {
            burst.videoWidth = Int(frame.imageResolution.width.rounded())
            idle.scanFrame()
            let page = pageFinder.current(at: frame.timestamp)
            let reading = makeReading(frame: frame,
                                      trackingNormal: tracking.state == "normal", outline: page.reading)
            let outcome = judge.update(reading, cameraTransform: frame.transform)
            var snapshot = outcome.snapshot
            setOutline(page.outline, on: &snapshot, frame: frame)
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
                          judge.wantsStill(count: burst.stillsRequested - min(1, burst.unusableStills),
                                           sinceLast: burst.retryStill ? .infinity
                                               : frame.timestamp - burst.lastStillRequest) {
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
        } else if !burst.stillInFlight,
                  burst.retryStill || (burst.stillsMode == .all
                      && frame.timestamp - burst.lastStillRequest >= Self.stillInterval),
                  burst.duration - elapsed > 0.15 {
            requestStill(for: burst, at: frame.timestamp)
        }
    }

    private func record(frame: SourceFrame, depthMap: CVPixelBuffer,
                        tracking: TrackingNames,
                        into burst: Burst) {
        guard let depth = PixelBufferTools.copyDepthFloat32(depthMap) else {
            burst.writer.addWarning("frame at \(frame.timestamp): depth map was not DepthFloat32; skipped")
            return
        }
        var confidence: Data?
        if let map = frame.confidenceMap,
           let copy = PixelBufferTools.copyUInt8(map),
           copy.width == depth.width, copy.height == depth.height {
            confidence = copy.data
        }
        let previewBuffer = PixelBufferTools.downscaledBGRA(frame.capturedImage, targetWidth: Self.previewWidth)

        // A frame whose calibration or pose is not all numbers is not written.
        let frameIntrinsics = Geometry.rowMajor(frame.intrinsics)
        let framePose = Geometry.cameraToWorldRowMajor(arkitTransform: frame.transform)
        if let reason = CaptureFormat.unusableCameraReason(intrinsics: frameIntrinsics, cameraToWorld: framePose) {
            burst.writer.addWarning("frame at \(frame.timestamp): \(reason); skipped")
            return
        }

        let index = burst.nextDepthIndex
        burst.nextDepthIndex += 1
        var record = DepthFrameRecord(
            index: index,
            timestamp: frame.timestamp,
            depthWidth: depth.width,
            depthHeight: depth.height,
            intrinsics: frameIntrinsics,
            intrinsicsReferenceWidth: Int(frame.imageResolution.width.rounded()),
            intrinsicsReferenceHeight: Int(frame.imageResolution.height.rounded()),
            cameraToWorld: framePose,
            trackingState: tracking.state)
        record.trackingStateReason = tracking.reason
        record.exposureDuration = frame.exposureDuration
        if burst.sweepAsked {
            burst.lastDepth = SweepDepthSample(depth: depth.data, confidence: confidence,
                                               width: depth.width, height: depth.height,
                                               intrinsics: record.intrinsics,
                                               referenceWidth: record.intrinsicsReferenceWidth,
                                               referenceHeight: record.intrinsicsReferenceHeight)
        }
        if let intensity = frame.ambientIntensity, let temperature = frame.ambientColorTemperature {
            burst.lightIntensities.append(intensity)
            burst.lightTemperatures.append(temperature)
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
        power.cameraStopped()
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

    func sessionInterruptionEnded(_ session: ARSession) {
        if running { power.cameraStarted() }
    }

    func sessionWasInterrupted(_ session: ARSession) {
        power.cameraStopped()
        if let burst {
            burst.writer.addWarning("session was interrupted during the burst")
            finish(burst)
        }
    }

    // MARK: Helpers

    /// "Start by itself" as the live outline log keeps it.
    private func autoStartState(started: Bool) -> String {
        if !idle.autoStartEnabled { return "off" }
        if started { return "fired" }
        return idle.autoArmed ? "armed" : "waiting"
    }

    /// Delegate queue. Samples the frame's depth and brightness; a few thousand
    /// pixels in all.
    private func makeReading(frame: SourceFrame, trackingNormal: Bool,
                             outline: OutlineReading?) -> FrameReading {
        var reading = FrameReading(
            timestamp: frame.timestamp,
            trackingNormal: trackingNormal,
            exposure: frame.exposureDuration,
            focalVideoPixels: frame.intrinsics.columns.0.x,
            motion: motionTracker.now,
            depth: frame.depthMap.flatMap { ScanMeasure.depth($0, confidence: frame.confidenceMap) },
            light: ScanMeasure.light(frame.capturedImage),
            outline: outline)
        // The photo's width over the video's, once a photo has shown it.
        if photoWidth > 0, frame.imageResolution.width > 0 {
            reading.stillScale = Float(photoWidth) / Float(frame.imageResolution.width)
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

    /// The page finder's outline (in the picture as the sensor delivers it)
    /// put into the camera view as the screen stands now, and which way that is.
    private func setOutline(_ outline: PageOutline?, on snapshot: inout ScanSnapshot, frame: SourceFrame) {
        let turn = ViewOrientation.current
        setOutline(outline, on: &snapshot, toView: frame.toView(turn), turn: turn)
    }

    private func setOutline(_ outline: PageOutline?, on snapshot: inout ScanSnapshot,
                            toView: CGAffineTransform, turn: ViewOrientation) {
        snapshot.view = turn
        guard var shown = outline else {
            snapshot.outline = nil
            return
        }
        shown.corners = shown.corners.map { $0.applying(toView) }
        snapshot.outline = shown
    }

    /// Delegate queue. Sends a snapshot to the screen if it changed, at most
    /// about fifteen times a second.
    private func publishScan(_ unoffered: ScanSnapshot, at time: TimeInterval) {
        let snapshot = withTorchOffer(unoffered, at: time)
        // The instruction, for the live outline log (kept only when it changes).
        pageFinder.log.hint(snapshot.cue, at: time)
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
}

#if DEBUG && targetEnvironment(simulator)
extension ARKitRecorder {
    /// Main thread. Launched with `-simCapture <script>`: plays the simulated
    /// session in place of the camera. Its frames go through `receive`, its
    /// photos through `requestStill`, as ARKit's do. Stopping holds the
    /// session where it is; starting again goes on from there.
    fileprivate func startSimulated() {
        if simPlayer == nil {
            guard let player = SimCapturePlayer.fromLaunchArguments() else { return }
            simPlayer = player
        }
        guard let player = simPlayer else { return }
        queue.sync {
            self.useSmoothedDepth = false
            self.running = true
            self.videoFormatDescription = "\(SimCapture.videoWidth)x\(SimCapture.videoHeight)@30 simulated"
            self.lastError = nil
            self.cameraDevice = nil
        }
        power.setVideo(width: SimCapture.videoWidth, height: SimCapture.videoHeight, fps: 30)
        power.cameraStarted()
        stillSource = player
        let queue = self.queue
        player.start { [weak self] frame, done in
            queue.async {
                self?.receive(frame)
                done()
            }
        }
    }
}
#endif
