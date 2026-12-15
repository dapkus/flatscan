// How crumpled the sheet looks, measured on a few frames of a scan and written
// into the capture (`sheetCondition`). Recorded only: no cue, nothing on the
// screen, and it does not change when a scan ends.
//
// The measure is FlattenKit's SheetCondition: the shading of the blank paper
// in the small preview picture, and the depth map's distance from one plane.
// It runs on its own low-priority queue, one frame at a time; a frame offered
// while one is being measured is skipped. Only the preview's pixel buffer and
// copies of the depth bytes are kept for that long, never the ARFrame.

import CoreVideo
import Foundation
import FlattenKit

final class SheetWatch {
    /// Frames are measured at most this often, and at most this many in a scan.
    private static let interval: TimeInterval = 0.1
    private static let maxFrames = 10
    /// The recorded verdict is that of the median of the last this many frames.
    private static let medianFrames = 5

    private let work = DispatchQueue(label: "com.flatscan.capture.sheetwatch", qos: .utility)
    private let lock = NSLock()

    // Guarded by `lock`.
    private var busy = false
    private var submitted = 0
    private var lastSubmit: TimeInterval = -1
    private var generation = 0
    private var tracker = SheetConditionTracker(capacity: SheetWatch.medianFrames)

    /// Starts afresh for a new scan; a frame still being measured is dropped.
    func reset() {
        lock.lock()
        generation += 1
        submitted = 0
        lastSubmit = -1
        tracker = SheetConditionTracker(capacity: Self.medianFrames)
        lock.unlock()
    }

    /// True when a frame offered now would be measured.
    func wantsFrame(at timestamp: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !busy && submitted < Self.maxFrames
            && (lastSubmit < 0 || timestamp - lastSubmit >= Self.interval || timestamp < lastSubmit)
    }

    /// `preview`: the frame's small BGRA picture. `depth`: Float32 metres,
    /// `confidence`: one byte a pixel, both `depthWidth` x `depthHeight`.
    /// `intrinsics`: 3x3 row-major for a `referenceWidth` x `referenceHeight` picture.
    func submit(preview: CVPixelBuffer, depth: Data, confidence: Data?, depthWidth: Int, depthHeight: Int,
                intrinsics: [Double], referenceWidth: Int, referenceHeight: Int, timestamp: TimeInterval) {
        lock.lock()
        guard !busy, submitted < Self.maxFrames else { lock.unlock(); return }
        busy = true
        submitted += 1
        lastSubmit = timestamp
        let mine = generation
        lock.unlock()

        work.async { [weak self] in
            let reading = Self.measure(preview: preview, depth: depth, confidence: confidence,
                                       depthWidth: depthWidth, depthHeight: depthHeight, intrinsics: intrinsics,
                                       referenceWidth: referenceWidth, referenceHeight: referenceHeight)
            guard let self else { return }
            self.lock.lock()
            self.busy = false
            if mine == self.generation, let reading { self.tracker.add(reading) }
            self.lock.unlock()
        }
    }

    /// What has been measured in this scan so far; nil before any frame was.
    func record() -> SheetConditionRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard let m = tracker.median else { return nil }
        return SheetConditionRecord(share: m.share, off: m.off, rms1: m.rms1MM, verdict: m.verdict.rawValue,
                                    frames: tracker.frames, medianOf: tracker.recent.count)
    }

    private static func measure(preview: CVPixelBuffer, depth: Data, confidence: Data?, depthWidth: Int,
                                depthHeight: Int, intrinsics: [Double], referenceWidth: Int,
                                referenceHeight: Int) -> SheetConditionReading? {
        let n = depthWidth * depthHeight
        guard n > 0, depth.count == n * MemoryLayout<Float>.size, intrinsics.count == 9,
              referenceWidth > 0, referenceHeight > 0,
              let luma = grey(preview) else { return nil }
        var meters = [Float](repeating: 0, count: n)
        _ = meters.withUnsafeMutableBufferPointer { depth.copyBytes(to: $0) }
        var conf: [UInt8]?
        if let confidence, confidence.count == n { conf = [UInt8](confidence) }
        let map = SheetDepth(width: depthWidth, height: depthHeight, meters: meters, confidence: conf,
                             intrinsics: intrinsics, referenceWidth: referenceWidth,
                             referenceHeight: referenceHeight)
        return SheetCondition.measure(luma: luma, depth: map)
    }

    /// Grey of a 32BGRA picture, weighted as OpenCV weights it (the measure was
    /// tuned on previews read that way).
    private static func grey(_ buffer: CVPixelBuffer) -> SheetLuma? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              !CVPixelBufferIsPlanar(buffer) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        guard width > 0, height > 0, stride >= width * 4 else { return nil }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var values = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            let row = bytes + y * stride
            for x in 0..<width {
                let b = Int(row[4 * x]), g = Int(row[4 * x + 1]), r = Int(row[4 * x + 2])
                values[y * width + x] = Float((r * 4899 + g * 9617 + b * 1868 + 8192) >> 14)
            }
        }
        return SheetLuma(width: width, height: height, values: values)
    }
}
