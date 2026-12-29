// Simulated captures, for the simulator only (Debug builds): with the launch
// argument `-simCapture <script>` the app runs a made-up scanning session in
// place of the camera, so that whole scans can run without a phone. The
// scripts and the drawing are FlattenKit's (SimCapture.swift), tested there;
// this file turns them into pixel buffers, about 30 frames a second, and hands
// them to ARKitRecorder, which treats them as it treats ARKit's frames. Photos
// are drawn on request at 1920 × 1440.
//
// Nothing here is built for a phone, nor in a Release build: TestFlight's app
// has no way to fake a scan.

#if DEBUG && targetEnvironment(simulator)
import CoreImage
import CoreVideo
import FlattenKit
import Foundation
import SwiftUI
import UIKit
import simd

final class SimCapturePlayer: StillSource {
    static let argument = "-simCapture"

    /// The app was launched to play a simulated session.
    static var isAsked: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    /// The script named after -simCapture, if the app was launched with one.
    static func fromLaunchArguments() -> SimCapturePlayer? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let at = arguments.firstIndex(of: argument), at + 1 < arguments.count else { return nil }
        let scripts = SimScript.all + [emptyTable]
        guard let script = scripts.first(where: { $0.name == arguments[at + 1] }) else {
            NSLog("SimCapture: no script named %@; known: %@", arguments[at + 1],
                  scripts.map(\.name).joined(separator: ", "))
            return nil
        }
        return SimCapturePlayer(script: script)
    }

    /// The camera held over a table with no page on it: a scan started here never
    /// becomes good, so it can be ended by hand, or runs out of time.
    private static let emptyTable = SimScript(name: "empty-table", segments: [
        SimSegment("no page", duration: .infinity, from: .over(x: 0.55, y: 0, height: 0.30), page: nil),
    ])

    /// Before the model reads its settings: Scan mode with "Start by itself"
    /// on, no question about sharing scans, and no document open, so the
    /// session's scans start one of their own. The simulator's documents and
    /// captures from earlier runs are deleted first, so each session starts
    /// from an empty library (simulator only; a phone never gets here).
    static func prepareIfAsked() {
        guard isAsked else { return }
        let fm = FileManager.default
        try? fm.removeItem(at: DocumentStore.root)
        try? fm.removeItem(at: CaptureLibrary.capturesRoot)
        CaptureLibrary.ensureRoot()
        SimSettings.clear()
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: TestSheets.Key.shareScans)
        defaults.set(ScanMode.auto.rawValue, forKey: "scanMode")
        defaults.set(true, forKey: "autoStart")
        defaults.removeObject(forKey: "currentDocument")
    }

    private let scene = SimScene()
    private let stills = DispatchQueue(label: "com.flatscan.capture.simstills", qos: .userInitiated)

    // Guarded by `lock`.
    private let lock = NSLock()
    private var timeline: SimTimeline
    private var scansEnded = 0
    private var running = false
    private var lastTick: TimeInterval?
    /// The camera's own clock, which every frame and photo is stamped with. It
    /// starts at the phone's (seconds since it was started) and goes on with the
    /// frames, by no more than `longestStep` for each. A phone's camera gives 30
    /// frames a second whatever else runs; this one, on CI's busy Macs, at
    /// times gave under 8, and a scan needs 30 with depth inside its 4 s: it ran
    /// out of time with nothing wrong in the app. On this clock a slow machine plays
    /// the same session slowly.
    private var clock = ProcessInfo.processInfo.systemUptime
    private static let longestStep: TimeInterval = 1.0 / 15
    /// The clock waits for the page finder, which on a phone answers within a frame or
    /// three, once it has had a picture for this long: else a slow machine would see
    /// a moment of a second or less only once, or not at all. For no longer than
    /// `finderPatience` on the machine's own clock.
    private static let finderLag: TimeInterval = 0.1
    private static let finderPatience: TimeInterval = 3
    private var heldSince: TimeInterval?
    /// Frames a second at the most: 30, or fewer with `-simFrameRate`, to stand
    /// for a slow machine in a test.
    private let frameRate: Double
    /// With `-simBadPhotos YES` every photo comes with a focal length that is not a
    /// number, as ARKit has given.
    private let badPhotos = UserDefaults.standard.bool(forKey: "simBadPhotos")
    private var inFlight = false
    private var deliver: ((SourceFrame, @escaping () -> Void) -> Void)?
    private var thread: Thread?

    // The player's thread only: the last pictures drawn, reused while the
    // camera has not moved. A buffer once handed on is never written again.
    private var drawnKey = ""
    private var image: CVPixelBuffer?
    private var depth: CVPixelBuffer?
    private var confidence: CVPixelBuffer?
    private var drawnCount: UInt64 = 0
    private var lastPreview: TimeInterval = 0
    private var previewKey = ""

    init(script: SimScript) {
        timeline = SimTimeline(script)
        let asked = UserDefaults.standard.double(forKey: "simFrameRate")
        frameRate = asked > 0 ? min(30, asked) : 30
    }

    /// Starts or resumes the session. `deliver` is called on the player's
    /// thread with each frame; it calls the closure it is given once it has
    /// dealt with the frame. A frame is not offered while the last is in hand.
    func start(deliver: @escaping (SourceFrame, @escaping () -> Void) -> Void) {
        lock.lock()
        self.deliver = deliver
        running = true
        lastTick = nil
        let begin = thread == nil
        if begin {
            let thread = Thread { [weak self] in self?.loop() }
            thread.name = "SimCapturePlayer"
            thread.qualityOfService = .userInitiated
            self.thread = thread
        }
        let thread = self.thread
        let name = timeline.script.name
        lock.unlock()
        if begin { thread?.start() }
        NSLog("SimCapture: playing %@", name)
    }

    /// Holds the session where it is; `start` goes on from there.
    func pause() {
        lock.lock()
        running = false
        lastTick = nil
        lock.unlock()
    }

    /// The recorder finished a scan. Any queue.
    func scanEnded() {
        lock.lock()
        scansEnded += 1
        let count = scansEnded
        lock.unlock()
        NSLog("SimCapture: scan %d ended", count)
    }

    // MARK: Frames

    private func loop() {
        while true {
            let started = ProcessInfo.processInfo.systemUptime
            tick(now: started)
            let wait = 1 / frameRate - (ProcessInfo.processInfo.systemUptime - started)
            Thread.sleep(forTimeInterval: max(0.005, wait))
        }
    }

    private func tick(now: TimeInterval) {
        lock.lock()
        guard running, !inFlight, let deliver else {
            lock.unlock()
            return
        }
        if let asked = SimCaptureFeed.finderAskedAt, clock - asked >= Self.finderLag,
           now - (heldSince ?? now) < Self.finderPatience {
            heldSince = heldSince ?? now
            lastTick = now
            lock.unlock()
            return
        }
        heldSince = nil
        let seconds = lastTick.map { min(now - $0, Self.longestStep) } ?? 1.0 / 30
        lastTick = now
        clock += seconds
        let time = clock
        let before = timeline.moment.name
        timeline.advance(by: seconds, scansEnded: scansEnded)
        let moment = timeline.moment
        inFlight = true
        lock.unlock()
        SimCaptureFeed.cameraTime = time
        if moment.name != before {
            NSLog("SimCapture: %@", moment.name)
            SimSignal.post(.moment, moment.name)
        }

        drawIfMoved(moment)
        guard let image else {
            finishedFrame()
            return
        }
        let pose = moment.view.pose * SimCapture.tremor(at: time)
        let frame = SourceFrame(timestamp: time,
                                capturedImage: image,
                                depthMap: depth,
                                confidenceMap: confidence,
                                intrinsics: Self.matrix(SimCapture.videoIntrinsics),
                                imageResolution: CGSize(width: SimCapture.videoWidth, height: SimCapture.videoHeight),
                                transform: Self.matrix(SimCapture.arkitTransform(pose)),
                                tracking: .normal,
                                exposureDuration: SimCapture.exposureSeconds,
                                ambientIntensity: 1000,
                                ambientColorTemperature: 5000,
                                toView: { turn in turn.pictureToView })
        deliver(frame) { [weak self] in self?.finishedFrame() }
        publishPreview(moment, image: image, at: now)
    }

    private func finishedFrame() {
        lock.lock()
        inFlight = false
        lock.unlock()
    }

    /// Draws the picture again if the scene or the camera's place has changed
    /// (by more than half a millimetre), and the depth every frame: its noise
    /// differs from reading to reading, as a sensor's does, or the flattener
    /// would take the readings for one and stack nothing.
    private func drawIfMoved(_ moment: SimMoment) {
        let key = Self.key(moment)
        let pose = moment.view.pose
        if key != drawnKey || image == nil {
            image = Self.makeYCbCr(width: SimCapture.videoWidth, height: SimCapture.videoHeight) { luma, lumaStride, chroma, chromaStride in
                scene.renderYCbCr(moment, pose: pose, intrinsics: SimCapture.videoIntrinsics,
                                  width: SimCapture.videoWidth, height: SimCapture.videoHeight,
                                  luma: luma, lumaStride: lumaStride, chroma: chroma, chromaStride: chromaStride)
            }
        }
        drawnCount += 1
        let meters = scene.renderDepth(moment, pose: pose, intrinsics: SimCapture.depthIntrinsics,
                                       width: SimCapture.depthWidth, height: SimCapture.depthHeight, seed: drawnCount)
        depth = Self.makeDepth(meters)
        // LiDAR's confidence: high wherever there is a reading.
        confidence = Self.makeConfidence(meters)
        drawnKey = key
    }

    private static func key(_ moment: SimMoment) -> String {
        let v = moment.view
        func mm(_ x: Double) -> Int { Int((x * 2000).rounded()) }
        return "\(moment.page ?? -1) \(moment.thing) \(moment.hand) \(mm(v.eye.x)) \(mm(v.eye.y)) \(mm(v.eye.z)) "
            + "\(mm(v.target.x)) \(mm(v.target.y)) \(Int((v.rollDeg * 100).rounded()))"
    }

    // MARK: Photos

    func captureStill(_ completion: @escaping (SourceStill?, Error?) -> Void) {
        lock.lock()
        let now = clock
        let moment = timeline.moment
        lock.unlock()
        let pose = moment.view.pose * SimCapture.tremor(at: now)
        let scene = self.scene
        let badPhotos = self.badPhotos
        stills.async {
            let buffer = Self.makeYCbCr(width: SimCapture.stillWidth, height: SimCapture.stillHeight) { luma, lumaStride, chroma, chromaStride in
                scene.renderYCbCr(moment, pose: pose, intrinsics: SimCapture.stillIntrinsics,
                                  width: SimCapture.stillWidth, height: SimCapture.stillHeight,
                                  luma: luma, lumaStride: lumaStride, chroma: chroma, chromaStride: chromaStride)
            }
            guard let buffer else {
                completion(nil, NSError(domain: "SimCapture", code: 1,
                                        userInfo: [NSLocalizedDescriptionKey: "the simulated photo could not be made"]))
                return
            }
            var intrinsics = Self.matrix(SimCapture.stillIntrinsics)
            if badPhotos { intrinsics.columns.0.x = .nan }
            completion(SourceStill(pixelBuffer: buffer,
                                   timestamp: now,
                                   intrinsics: intrinsics,
                                   imageResolution: CGSize(width: SimCapture.stillWidth, height: SimCapture.stillHeight),
                                   transform: Self.matrix(SimCapture.arkitTransform(pose)),
                                   trackingState: "normal",
                                   exposureDuration: SimCapture.exposureSeconds,
                                   iso: 100,
                                   exposureOffset: 0), nil)
        }
    }

    // MARK: The screen

    private static let ciContext = CIContext()

    /// A few times a second, and only when the picture changed: the picture
    /// for the camera view, and the name of the script's moment.
    private func publishPreview(_ moment: SimMoment, image: CVPixelBuffer, at time: TimeInterval) {
        // Drawn again when the screen turns, though the camera has not moved.
        let turn = ViewOrientation.current
        let key = drawnKey + moment.name + turn.rawValue
        guard key != previewKey, time - lastPreview >= 0.2 || time < lastPreview else { return }
        lastPreview = time
        previewKey = key
        // The picture turned the way the screen stands, as the camera view
        // shows it (ViewOrientation.pictureToView).
        let turned: CGImagePropertyOrientation
        switch turn {
        case .portrait: turned = .right
        case .landscapeRight: turned = .up
        case .landscapeLeft: turned = .down
        }
        let upright = CIImage(cvPixelBuffer: image).oriented(turned)
        guard let cgImage = Self.ciContext.createCGImage(upright, from: upright.extent) else { return }
        let picture = UIImage(cgImage: cgImage)
        let name = moment.name
        DispatchQueue.main.async {
            SimCaptureFeed.shared.picture = picture
            SimCaptureFeed.shared.moment = name
            SimCaptureFeed.note(.moment, name)
        }
    }

    // MARK: Buffers

    static func matrix(_ k: Intrinsics) -> simd_float3x3 {
        simd_float3x3(columns: (SIMD3<Float>(Float(k.fx), 0, 0),
                                SIMD3<Float>(0, Float(k.fy), 0),
                                SIMD3<Float>(Float(k.cx), Float(k.cy), 1)))
    }

    static func matrix(_ m: Mat4) -> simd_float4x4 {
        let r = m.r
        return simd_float4x4(columns: (SIMD4<Float>(Float(r.m00), Float(r.m10), Float(r.m20), 0),
                                       SIMD4<Float>(Float(r.m01), Float(r.m11), Float(r.m21), 0),
                                       SIMD4<Float>(Float(r.m02), Float(r.m12), Float(r.m22), 0),
                                       SIMD4<Float>(Float(m.t.x), Float(m.t.y), Float(m.t.z), 1)))
    }

    private static let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]

    private static func makeBuffer(width: Int, height: Int, format: OSType) -> CVPixelBuffer? {
        var created: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, format,
                                         attributes as CFDictionary, &created)
        return status == kCVReturnSuccess ? created : nil
    }

    /// A camera picture: full-range two-plane YCbCr 4:2:0, BT.601, as the
    /// back camera gives it.
    static func makeYCbCr(width: Int, height: Int,
                          draw: (UnsafeMutablePointer<UInt8>, Int, UnsafeMutablePointer<UInt8>, Int) -> Void) -> CVPixelBuffer? {
        guard let buffer = makeBuffer(width: width, height: height,
                                      format: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else { return nil }
        draw(luma.assumingMemoryBound(to: UInt8.self), CVPixelBufferGetBytesPerRowOfPlane(buffer, 0),
             chroma.assumingMemoryBound(to: UInt8.self), CVPixelBufferGetBytesPerRowOfPlane(buffer, 1))
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_601_4, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        return buffer
    }

    static func makeDepth(_ meters: [Float]) -> CVPixelBuffer? {
        let width = SimCapture.depthWidth, height = SimCapture.depthHeight
        guard meters.count == width * height,
              let buffer = makeBuffer(width: width, height: height, format: kCVPixelFormatType_DepthFloat32) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        meters.withUnsafeBytes { source in
            for row in 0..<height {
                memcpy(base + row * stride, source.baseAddress! + row * width * 4, width * 4)
            }
        }
        return buffer
    }

    static func makeConfidence(_ meters: [Float]) -> CVPixelBuffer? {
        let width = SimCapture.depthWidth, height = SimCapture.depthHeight
        guard meters.count == width * height,
              let buffer = makeBuffer(width: width, height: height, format: kCVPixelFormatType_OneComponent8) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for row in 0..<height {
            for column in 0..<width {
                base[row * stride + column] = meters[row * width + column] > 0 ? 2 : 0
            }
        }
        return buffer
    }
}

/// Tells the UI test, from outside the app's screen, what the session has come
/// to: a Darwin notification named "com.dapkus.flatscan.sim.pages.2". A test
/// that asks the app what is on screen makes the app's main thread answer; one
/// that waits for these leaves the session alone while it runs.
enum SimSignal {
    static func post(_ field: SimField, _ value: String) {
        let words = value.lowercased().split { !($0.isLetter || $0.isNumber) }.joined(separator: "-")
        guard !words.isEmpty else { return }
        say("\(field).\(words)")
    }

    static func say(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName("com.dapkus.flatscan.sim.\(name)" as CFString),
                                             nil, nil, true)
    }
}

/// Settings that a test changes and the app remembers.
enum SimSettings {
    /// Back to what a new phone has, so that no UI test finds what another left.
    static func clear() {
        for key in ["showDetails", "showOutline", "paper", "manualEndWhenGood", "flattenAfterCapture", "finePass",
                    TestSheets.Key.tester, TestSheets.Key.paper, TestSheets.Key.barAcross, TestSheets.Key.barDown,
                    TestSheets.Key.done] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

/// The files a system sheet came up with. The sheet is another program's, whose
/// controls do not always show themselves to a test on CI, so the app says how
/// many files that hold something it handed over, and of what kind
/// ("files.save-4-jpg"), and takes the sheet down when the test asks (`closeAsk`).
private struct SimFiles: ViewModifier {
    let urls: [URL]
    let use: String
    @Environment(\.dismiss) private var dismiss

    private static let closeAsk = "com.dapkus.flatscan.sim.ask.close"
    private static let close = Notification.Name("FlatScanSimCloseSheet")
    private static let listening: Void = CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            DispatchQueue.main.async { NotificationCenter.default.post(name: SimFiles.close, object: nil) }
        }, closeAsk as CFString, nil, .deliverImmediately)

    func body(content: Content) -> some View {
        content
            .onAppear {
                _ = Self.listening
                let made = urls.filter { ((try? Data(contentsOf: $0))?.count ?? 0) > 0 }
                SimSignal.say("files.\(use)-\(made.count)-\(made.first?.pathExtension ?? "none")")
            }
            .onReceive(NotificationCenter.default.publisher(for: Self.close)) { _ in dismiss() }
            .onDisappear { SimSignal.say("files.closed") }
    }
}

/// What the camera view shows while a simulated session plays.
final class SimCaptureFeed: ObservableObject {
    static let shared = SimCaptureFeed()
    @Published var picture: UIImage?
    /// The script's moment ("page 1", "page 1 scanned", …): the UI test reads it.
    @Published var moment = ""
    /// What the page finder last answered (corners in the sensor's picture),
    /// for the UI test's log.
    @Published var finder = ""
    /// What the flattener last said of a page, for the same log.
    @Published var flatten = ""
    private static var lastOutline = ""
    private static var outlineLines: [String] = []
    private static var lastOutlineNote: TimeInterval = 0
    private static var lastFinderNote: TimeInterval = 0
    private static let clockLock = NSLock()
    private static var clock = ProcessInfo.processInfo.systemUptime

    /// The camera's clock (SimCapturePlayer.clock), which the record is timed
    /// by: the app's own limits run on it too. Any thread.
    static var cameraTime: TimeInterval {
        get {
            clockLock.lock()
            defer { clockLock.unlock() }
            return clock
        }
        set {
            clockLock.lock()
            clock = newValue
            clockLock.unlock()
        }
    }

    /// The screen's own record of the session: a line each time the moment,
    /// the instruction, the pages in the strip, whether a scan is running or
    /// which way up the screen stands changes, with the time, in the order
    /// the screen changed. The UI test
    /// checks this, not its own readings of the screen: on a slow machine
    /// (CI's) those stalled for half a minute while scans and flattening ran,
    /// and missed whole moments.
    @Published var record = ""
    private static var fields: [SimField: String] = [:]
    private static var recordStart: TimeInterval?

    /// Main queue.
    static func note(_ field: SimField, _ value: String) {
        guard SimCapturePlayer.isAsked, fields[field, default: ""] != value else { return }
        fields[field] = value
        // The moment is told by the player itself, as it changes.
        if field != .moment { SimSignal.post(field, value) }
        let now = cameraTime
        let start = recordStart ?? now
        recordStart = start
        let line = String(format: "%.2f", now - start) + "\t" + SimField.allCases.map { fields[$0, default: ""] }.joined(separator: "\t")
        shared.record += (shared.record.isEmpty ? "" : "\n") + line
    }

    /// The outline as drawn ("" when none), kept twice a second at most
    /// while the camera is over page 1, for the UI test: which way up the
    /// screen stood, its corners in the view, and the page finder's corners
    /// in the sensor's picture. Main queue.
    static func noteOutline(_ text: String) {
        guard lastOutline != text else { return }
        lastOutline = text
        keepOutline()
    }

    /// Called when the outline changes and at each answer of the finder. With
    /// the first alone, an outline that then stood still, as it should over a
    /// page held still, was kept once or not at all: none sideways, in one run
    /// on CI of 35, and the test said it never matched.
    private static func keepOutline() {
        let text = lastOutline
        let now = ProcessInfo.processInfo.systemUptime
        guard !text.isEmpty, shared.moment == "page 1", now - lastOutlineNote >= 0.5 else { return }
        lastOutlineNote = now
        outlineLines.append(shared.moment + "\t" + text + "\t" + shared.finder)
        if outlineLines.count > 120 { outlineLines.removeFirst(outlineLines.count - 120) }
        // Its own small object, so that only its hidden text is redrawn.
        SimOutlineLog.shared.text = outlineLines.joined(separator: "\n")
    }

    private static var askedAt: TimeInterval?
    /// The camera's time of the picture that the page finder has in hand. Any thread.
    static var finderAskedAt: TimeInterval? {
        clockLock.lock()
        defer { clockLock.unlock() }
        return askedAt
    }

    /// The page finder took a picture. The recorder's queue.
    static func finderBegan(at time: TimeInterval) {
        clockLock.lock()
        askedAt = time
        clockLock.unlock()
    }

    /// From the page finder's queue; shown at most twice a second.
    static func noteFinder(rectangles: Bool, found: String) {
        clockLock.lock()
        askedAt = nil
        clockLock.unlock()
        let now = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async {
            guard now - lastFinderNote >= 0.5 else { return }
            lastFinderNote = now
            shared.finder = (rectangles ? "rectangles " : "document ") + found
            keepOutline()
        }
    }

    /// The flattener's last word on a page. Main queue.
    static func noteFlatten(_ said: String) {
        shared.flatten = said
        SimSignal.say("flattened")
        NSLog("SimCapture: flatten: %@", said)
    }
}

/// The outlines as drawn over page 1 ("moment\toutline\tfinder" a line, the
/// last 120), which the sideways UI test reads once at the end.
final class SimOutlineLog: ObservableObject {
    static let shared = SimOutlineLog()
    @Published var text = ""
}

private struct SimOutlineLogText: View {
    @ObservedObject private var log = SimOutlineLog.shared

    var body: some View {
        Text("outlines")
            .font(.system(size: 2))
            .opacity(0.02)
            .accessibilityLabel("Simulated session outlines")
            .accessibilityValue(log.text)
            .accessibilityIdentifier("simOutlineLog")
    }
}

/// The simulated camera's picture, in place of ARKit's view; the placeholder
/// when no session plays.
struct SimCameraView: View {
    @ObservedObject private var feed = SimCaptureFeed.shared

    var body: some View {
        if let picture = feed.picture {
            ZStack(alignment: .topLeading) {
                Image(uiImage: picture)
                    .resizable()
                    .accessibilityElement()
                    .accessibilityLabel("Simulated camera: \(feed.moment)")
                    .accessibilityValue(feed.finder + " | flatten: " + feed.flatten)
                    .accessibilityIdentifier("simCamera")
                // The record, for the UI test only: not to be seen.
                Text("record")
                    .font(.system(size: 2))
                    .opacity(0.02)
                    .accessibilityLabel("Simulated session record")
                    .accessibilityValue(feed.record)
                    .accessibilityIdentifier("simRecord")
                SimOutlineLogText()
            }
        } else {
            Text("Camera (simulator)")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.6))
        }
    }
}
#endif

#if DEBUG && targetEnvironment(simulator)
/// What the simulated session's record keeps (SimCaptureFeed.note).
enum SimField: CaseIterable {
    case moment, cue, pages, scanning, view
}

extension View {
    /// Notes a value the screen shows in the simulated session's record, and
    /// "" when the view goes. Does nothing outside a simulated session.
    func simNote(_ field: SimField, _ value: String) -> some View {
        onAppear { SimCaptureFeed.note(field, value) }
            .onChange(of: value) { _, new in SimCaptureFeed.note(field, new) }
            .onDisappear { SimCaptureFeed.note(field, "") }
    }

    /// Notes the outline as drawn, for the UI test; "" when it goes.
    func simOutline(_ corners: [CGPoint], _ turn: ViewOrientation) -> some View {
        let text = SimCaptureFeed.outlineText(corners, turn)
        return onAppear { SimCaptureFeed.noteOutline(text) }
            .onChange(of: text) { _, new in SimCaptureFeed.noteOutline(new) }
            .onDisappear { SimCaptureFeed.noteOutline("") }
    }

    /// On a system sheet: tells the UI test which files it was given (SimFiles).
    func simFiles(_ urls: [URL], _ use: String) -> some View { modifier(SimFiles(urls: urls, use: use)) }
}

extension SimCaptureFeed {
    /// "landscapeRight 0.31,0.22 0.70,0.21 …", rounded to hundredths.
    static func outlineText(_ corners: [CGPoint], _ turn: ViewOrientation) -> String {
        let points = corners.map { String(format: "%.2f,%.2f", Double($0.x), Double($0.y)) }
        return ([turn.rawValue] + points).joined(separator: " ")
    }
}
#else
import SwiftUI

enum SimField {
    case moment, cue, pages, scanning, view
}

extension View {
    /// Simulated sessions only (Debug simulator builds).
    func simNote(_ field: SimField, _ value: String) -> some View { self }

    /// Simulated sessions only (Debug simulator builds).
    func simOutline(_ corners: [CGPoint], _ turn: ViewOrientation) -> some View { self }

    /// Debug simulator builds only.
    func simFiles(_ urls: [URL], _ use: String) -> some View { self }
}
#endif
