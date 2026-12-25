// The live outline's log, kept while the camera runs and handed to the capture
// as liveoutline.json when a scan ends (FlattenKit's LiveOutlineLog). The page
// finder adds one reading a few times a second on its own queue; the recorder
// notes the instruction and the auto-start state on its delegate queue. A lock
// keeps the two apart. Numbers and corners only: no pixels, nothing read from
// the page.
//
// Cheap: a reading is a few dozen numbers per shape Vision offered, built from
// what LiveOutline already worked out; nothing is measured again. What it
// costs is timed and kept with each reading (`us`), so the phone reports it.

import CoreGraphics
import FlattenKit
import Foundation
import simd

final class OutlineLogBook {
    private let lock = NSLock()
    // Guarded by `lock`.
    private var recorder = LiveOutlineLog.Recorder(keepSeconds: 10, maxScanReads: 60,
                                                   edgeMargin: ScanTuning.outlineEdgeMargin)

    /// One reading of the finder. `found`: the shapes Vision offered, nil when it
    /// failed. `shown`: the outline on the screen after it, if any; `extent`: how much
    /// of the view it spans, as the rules are told. `camera`: where the camera was (its
    /// camera-to-world matrix). Finder's queue.
    func addReading(found: [PageFinder.Shape]?, choice: LiveOutline.Choice?, showing: Bool,
                    shown: PageOutline?, part: Bool, extent: Double, rectanglesOnly: Bool,
                    camera: simd_float4x4, at time: TimeInterval) {
        let began = DispatchTime.now().uptimeNanoseconds
        var candidates: [LiveOutlineLog.Candidate] = []
        var why = "failed"
        if let found, let choice {
            candidates = LiveOutlineLog.candidates(choice, requests: found.map(\.request),
                                                   confidences: found.map(\.confidence))
            why = LiveOutlineLog.why(choice, showing: showing)
        }
        let corners = shown.map { outline in
            outline.corners.map { Vec2(Double($0.x), Double($0.y)) }
        }
        var read = LiveOutlineLog.Read(t: time, o: ViewOrientation.current.rawValue,
                                       req: rectanglesOnly ? "rect" : "doc+rect",
                                       cands: candidates, pick: choice?.chosen, why: why,
                                       shown: corners.map(LiveOutlineLog.flat), edge: shown?.touchesEdge)
        if shown != nil, part { read.part = true }
        if shown != nil { read.extent = LiveOutlineLog.round(extent, 10000) }
        // Row by row: the turn, then the position.
        let c = camera.columns
        read.cam = LiveOutlineLog.pose(rows: [c.0.x, c.1.x, c.2.x, c.3.x, c.0.y, c.1.y, c.2.y, c.3.y,
                                              c.0.z, c.1.z, c.2.z, c.3.z].map(Double.init))
        let spent = DispatchTime.now().uptimeNanoseconds &- began
        read.us = Int(spent / 1000)
        lock.lock()
        recorder.add(read)
        lock.unlock()
    }

    /// The instruction on the screen. Recorder's queue.
    func hint(_ text: String?, at time: TimeInterval) {
        lock.lock()
        recorder.hint(text, at: time)
        lock.unlock()
    }

    /// "off", "armed", "waiting" (for a new page) or "fired". Recorder's queue.
    func auto(_ state: String, at time: TimeInterval) {
        lock.lock()
        recorder.auto(state, at: time)
        lock.unlock()
    }

    func scanStarted(at time: TimeInterval) {
        lock.lock()
        recorder.scanStarted(at: time)
        lock.unlock()
    }

    /// The scan ended: the log since ten seconds before it, or nil when no
    /// scan was started. `shown`: the outline held on the screen.
    func scanEnded(at time: TimeInterval, how: String, shown: [CGPoint]?) -> LiveOutlineLog.File? {
        let corners = shown.map { points in LiveOutlineLog.flat(points.map { Vec2(Double($0.x), Double($0.y)) }) }
        lock.lock()
        defer { lock.unlock() }
        return recorder.scanEnded(at: time, how: how, shown: corners)
    }
}
