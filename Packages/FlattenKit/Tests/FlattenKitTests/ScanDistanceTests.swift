import XCTest
import FlattenKit

/// The scan screen's distance rules (App/FlatScanCapture/ScanJudge.swift passes its
/// ScanTuning values; the same numbers are used here).
final class ScanDistanceTests: XCTestCase {
    private let near: Float = 0.25
    private let clear: Float = 0.27
    private func watch() -> ApproachWatch { ApproachWatch(windowSeconds: 0.5, maxFallMeters: 0.008) }

    /// Idle readings arrive about ten times a second.
    private let step = 0.1

    /// Feeds distances one per `step`, from `start`; returns `approaching` after each.
    private func feed(_ w: inout ApproachWatch, _ meters: [Float], start: Double = 0) -> [Bool] {
        meters.enumerated().map { i, m in
            w.add(time: start + Double(i) * step, meters: m)
            return w.approaching
        }
    }

    /// The recorder's "Start by itself" (ARKitRecorder.considerAutoStart): ready
    /// for 0.6 s, and not approaching at that moment. Approaching does not restart
    /// the hold. Returns the time it would start, or nil.
    private func autoStartTime(_ meters: [Float], ready: (Float) -> Bool = { _ in true }) -> Double? {
        var w = watch()
        var since: Double?
        for (i, m) in meters.enumerated() {
            let t = Double(i) * step
            w.add(time: t, meters: m)
            guard ready(m) else { since = nil; continue }
            guard let s = since else { since = t; continue }
            if t - s >= 0.6 - 1e-9, !w.approaching { return t }
        }
        return nil
    }

    func testSteadyPhoneStartsAsBefore() {
        // Held at 27 cm, a couple of millimetres of depth noise.
        let noise: [Float] = [0, 0.002, -0.001, 0.002, -0.002, 0.001, 0, -0.001, 0.002, 0]
        let meters = (0..<20).map { 0.27 + noise[$0 % noise.count] }
        var w = watch()
        XCTAssertFalse(feed(&w, meters).contains(true))
        // Ready from the first reading: starts 0.6 s in, as without the watch.
        let t = try? XCTUnwrap(autoStartTime(meters))
        XCTAssertEqual(t ?? -1, 0.6, accuracy: 1e-6)
    }

    func testApproachingPhoneDelaysAutoStart() {
        // Capture 095100's shape: "Move closer" beyond 28 cm, the hand comes in at
        // 2 cm/s (slow enough to read "steady"), the page is acceptable from 28 cm,
        // and the hand carries on to 24 cm before it stops.
        var meters: [Float] = []
        var d: Float = 0.33
        while d > 0.24 { meters.append(d); d -= 0.002 }
        let stopIndex = meters.count
        meters += Array(repeating: 0.24, count: 15)
        var w = watch()
        let flags = feed(&w, meters)
        // Approaching through the slide, once the window has filled.
        XCTAssertTrue(flags[5..<stopIndex].allSatisfy { $0 })
        // Settled within the window after the hand stops.
        XCTAssertFalse(flags[stopIndex + 5])

        // Ready as soon as the page is under 28 cm: without the watch the scan
        // would start 0.6 s later, at about 26.8 cm, still moving in.
        let ready: (Float) -> Bool = { $0 <= 0.28 }
        let firstReady = meters.firstIndex(where: ready)!
        let start = try? XCTUnwrap(autoStartTime(meters, ready: ready))
        XCTAssertNotNil(start)
        XCTAssertGreaterThan(start ?? 0, Double(stopIndex) * step,
                             "must not start while the phone is still coming closer")
        XCTAssertGreaterThan(start ?? 0, Double(firstReady) * step + 0.6)
        // ... and starts promptly once it settles: within the window.
        XCTAssertLessThanOrEqual(start ?? .infinity, Double(stopIndex) * step + 0.5 + 1e-9)
    }

    func testSlowDriftAndNoiseDoNotHoldBackTheStart() {
        // 1 cm/s of drift with a millimetre of noise: under the 8 mm in 0.5 s.
        let noise: [Float] = [0.001, -0.001, 0.0005, -0.0005, 0]
        let meters = (0..<20).map { 0.30 - Float($0) * 0.001 + noise[$0 % noise.count] }
        var w = watch()
        XCTAssertFalse(feed(&w, meters).contains(true))
        XCTAssertEqual(autoStartTime(meters) ?? -1, 0.6, accuracy: 1e-6)
    }

    func testWidePageIsNotAskedToComeCloser() {
        func closer(area: Float, extent: Float, meters: Float?) -> Bool {
            ScanDistance.asksCloserForArea(areaShare: area, extentShare: extent, meters: meters,
                                           minAreaShare: 0.30, roomShare: 0.80, beyondMeters: 0.30)
        }
        // A small page with room around it, 35 cm away: come closer.
        XCTAssertTrue(closer(area: 0.2, extent: 0.5, meters: 0.35))
        XCTAssertTrue(closer(area: 0.2, extent: 0, meters: 0.35), "extent unknown: as before")
        // A wide, short page already spanning the view: closer would cut it off.
        XCTAssertFalse(closer(area: 0.25, extent: 0.9, meters: 0.35))
        // Big enough, or already near: no.
        XCTAssertFalse(closer(area: 0.35, extent: 0.5, meters: 0.35))
        XCTAssertFalse(closer(area: 0.2, extent: 0.5, meters: 0.29))
    }

    func testOppositeDistanceCuesDoNotFlipAtOnce() {
        var hold = OppositeCueHold(first: "Move closer", second: "Move back a little", flipSeconds: 0.4)
        XCTAssertEqual(hold.update("Move closer", time: 0), "Move closer")
        // A blip of the opposite cue is not shown.
        XCTAssertEqual(hold.update("Move back a little", time: 0.1), "Move closer")
        XCTAssertEqual(hold.update("Move closer", time: 0.2), "Move closer")
        // Standing 0.4 s, it is.
        XCTAssertEqual(hold.update("Move back a little", time: 0.3), "Move closer")
        XCTAssertEqual(hold.update("Move back a little", time: 0.5), "Move closer")
        XCTAssertEqual(hold.update("Move back a little", time: 0.75), "Move back a little")
        // Any other change shows at once.
        XCTAssertEqual(hold.update("Hold still", time: 0.8), "Hold still")
        XCTAssertEqual(hold.update("Move closer", time: 0.9), "Move closer")
        XCTAssertEqual(hold.update(nil, time: 1.0), nil)
    }

    func testMovingAwayOrLosingDepthIsNotApproaching() {
        var w = watch()
        XCTAssertFalse(feed(&w, (0..<10).map { 0.25 + Float($0) * 0.003 }).contains(true))
        w.reset()
        _ = feed(&w, [0.32, 0.30, 0.28, 0.26])
        XCTAssertTrue(w.approaching)
        w.add(time: 0.4, meters: nil)
        XCTAssertFalse(w.approaching, "no distance: start afresh")
        // A clock that went backwards starts afresh too.
        _ = feed(&w, [0.32, 0.30, 0.28], start: 1.0)
        XCTAssertTrue(w.approaching)
        w.add(time: 0.5, meters: 0.27)
        XCTAssertFalse(w.approaching)
    }

    func testNearCueBlocksGood() {
        // The stills of capture 095100: 25.7, 23.9, 24.0 cm.
        var latched = false
        var blocked: [Bool] = []
        for m: Float in [0.257, 0.239, 0.240, 0.245, 0.262] {
            latched = ScanDistance.tooNear(m, latched: latched, near: near, clear: clear)
            blocked.append(!ScanDistance.mayEndGood(checksDone: true, tooNear: latched))
        }
        // 25.7 is fine; from 23.9 the cue stands, and it still stands at 26.2
        // (under the 27 cm it clears at).
        XCTAssertEqual(blocked, [false, true, true, true, true])
        // Checks not done: never good, near or not.
        XCTAssertFalse(ScanDistance.mayEndGood(checksDone: false, tooNear: false))
    }

    func testMovingBackOutAllowsGood() {
        var latched = ScanDistance.tooNear(0.24, latched: false, near: near, clear: clear)
        XCTAssertTrue(latched)
        latched = ScanDistance.tooNear(0.272, latched: latched, near: near, clear: clear)
        XCTAssertFalse(latched)
        XCTAssertTrue(ScanDistance.mayEndGood(checksDone: true, tooNear: latched))
        // Not latched: anything from 25 cm is fine.
        XCTAssertFalse(ScanDistance.tooNear(0.25, latched: false, near: near, clear: clear))
    }
}
