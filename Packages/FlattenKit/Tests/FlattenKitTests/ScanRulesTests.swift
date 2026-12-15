import XCTest
@testable import FlattenKit

/// The scan rules (ScanRules.swift) on made-up readings: "Start by itself", the cues
/// before a scan, and the trace a scan writes for replay.
final class ScanRulesTests: XCTestCase {
    let tuning = ScanRuleTuning()

    /// One reading as the recorder makes it, the near latch carried as it carries it.
    /// A phone held still (about 1 px of smear), a page of 40 % of the view.
    func reading(_ t: Double, meters: Float, outline: Bool = true, latched: inout Bool,
                 degPerS: Float = 0.8, mmPerS: Float = 3) -> FrameReading {
        latched = ScanRules.tooNear(meters, latched: latched, tuning: tuning)
        return FrameReading(
            timestamp: t, trackingNormal: true, exposure: 0.009, focalVideoPixels: 1395,
            motion: MotionSample(timestamp: t, angularDegreesPerSecond: degPerS, translationMMPerSecond: mmPerS),
            depth: DepthReading(validShare: 1, medianMeters: meters, planeResidualMM: 1),
            light: LightReading(meanLuma: 128, blownShare: 0),
            outline: outline ? OutlineReading(found: true, areaShare: 0.4, touchesEdge: false, extentShare: 0.7)
                : OutlineReading(found: false, areaShare: 0, touchesEdge: false),
            nearLatched: latched)
    }

    /// Feeds idle readings ten a second; returns the time of the start, if any, and
    /// the cues shown.
    func idleRun(_ idle: inout ScanIdle, from start: Double = 0, count: Int,
                 meters: (Int) -> Float, outline: (Int) -> Bool = { _ in true },
                 latched: inout Bool) -> (start: Double?, cues: [String]) {
        var cues: [String] = []
        for i in 0..<count {
            let t = start + Double(i) * 0.1
            let r = reading(t, meters: meters(i), outline: outline(i), latched: &latched)
            let out = idle.update(r, pageSeen: r.outline?.found == true)
            if let cue = out.screen.cue, cues.last != cue { cues.append(cue) }
            if out.start { return (t, cues) }
        }
        return (nil, cues)
    }

    func testSteadyPageStartsByItself() {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        var latched = false
        let out = idleRun(&idle, count: 20, meters: { _ in 0.27 }, latched: &latched)
        XCTAssertEqual(out.start ?? -1, 0.6, accuracy: 1e-6)
        XCTAssertEqual(out.cues, ["Hold still to scan"])
        // Off: never, and the cue asks for a tap.
        var off = ScanIdle(tuning: tuning)
        let none = idleRun(&off, count: 20, meters: { _ in 0.27 }, latched: &latched)
        XCTAssertNil(none.start)
        XCTAssertEqual(none.cues, ["Hold still, then tap"])
    }

    /// Question (a), 100213's shape: a dip under 25 cm before the tap says "Move back
    /// a little", and at 25.2 cm it still stands (it clears beyond 27 cm). Too near
    /// is not "page found", so nothing starts by itself; the person taps, and the
    /// scan begins with the cue standing (the recorder carries the latch into it).
    func testNearLatchHoldsBackTheStartAndCarriesIntoTheScan() {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        var latched = false
        let out = idleRun(&idle, count: 30, meters: { $0 < 3 ? 0.249 : 0.252 }, latched: &latched)
        XCTAssertNil(out.start)
        XCTAssertEqual(out.cues, ["Move back a little"])
        XCTAssertTrue(latched)

        let run = ScanRun(options: ScanOptions(), tuning: tuning)
        let first = run.update(reading(3.0, meters: 0.252, latched: &latched), position: .zero)
        XCTAssertEqual(first.screen.cue, "Move back a little")
        XCTAssertFalse(first.screen.met.contains(.page))

        // Back past 27 cm, the cue clears, and the page starts by itself.
        var idle2 = ScanIdle(tuning: tuning)
        idle2.setAutoStart(true)
        var latched2 = true
        let back = idleRun(&idle2, count: 30, meters: { $0 < 3 ? 0.252 : 0.272 }, latched: &latched2)
        XCTAssertEqual(back.cues, ["Move back a little", "Hold still to scan"])
        XCTAssertNotNil(back.start)
    }

    /// Question (a): after a scan the same page does not start again by itself until
    /// Vision has lost it for a second. A booklet whose page is turned in view, or a
    /// page put straight back after a retake, keeps it disarmed: a press is needed.
    func testAfterAScanThePageMustLeaveTheViewForASecond() {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        idle.scanEnded()
        var latched = false
        let stays = idleRun(&idle, count: 50, meters: { _ in 0.27 }, latched: &latched)
        XCTAssertNil(stays.start, "disarmed while the page stays in view")
        XCTAssertEqual(stays.cues, ["Hold still to scan"], "the cue still promises a start")

        // Out of view for 0.5 s: not enough.
        let brief = idleRun(&idle, from: 5, count: 30, meters: { _ in 0.27 },
                            outline: { $0 < 6 ? false : true }, latched: &latched)
        XCTAssertNil(brief.start)
        // For a second: re-armed, and the page starts by itself 0.6 s after it is back.
        let gone = idleRun(&idle, from: 8, count: 30, meters: { _ in 0.27 },
                           outline: { $0 < 11 ? false : true }, latched: &latched)
        // (0.6 s after the first reading back, or the next, as the clock rounds.)
        let start = gone.start ?? -1
        XCTAssertTrue(start >= 8 + 1.1 + 0.6 - 1e-6 && start <= 8 + 1.1 + 0.7 + 1e-6, "\(start)")
    }

    /// Question (a), 100333's shape: Vision outlined the page on 65 % of the scan's
    /// frames. "Start by itself" needs the outline on every reading for 0.6 s; one
    /// miss in every three readings means it never fires.
    func testFlickeringOutlineNeverStarts() {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        var latched = false
        let out = idleRun(&idle, count: 50, meters: { _ in 0.28 }, outline: { $0 % 3 != 2 }, latched: &latched)
        XCTAssertNil(out.start)
        // Missing one reading in eight is enough to allow it.
        var idle2 = ScanIdle(tuning: tuning)
        idle2.setAutoStart(true)
        XCTAssertNotNil(idleRun(&idle2, count: 50, meters: { _ in 0.28 }, outline: { $0 % 8 != 7 },
                                latched: &latched).start)
    }

    /// A phone moving in after "Move closer" (095100's shape) does not start until
    /// it settles (ApproachWatch); the start comes within half a second of stopping.
    func testApproachingPhoneWaitsToSettle() {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        var latched = false
        // 2 cm/s from 29 cm to 26 cm (steady enough to count as still), then held.
        let out = idleRun(&idle, count: 40, meters: { i in max(0.26, 0.29 - Float(i) * 0.002) }, latched: &latched)
        let stop = 15 * 0.1
        XCTAssertNotNil(out.start)
        XCTAssertGreaterThan(out.start ?? 0, stop)
        XCTAssertLessThanOrEqual(out.start ?? .infinity, stop + 0.5 + 1e-9)
    }

    // MARK: The trace

    /// A scan writes what it was fed; the trace, written and read back as JSON,
    /// replays to the same cues and ending.
    func testTraceReplaysTheScan() throws {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        var latched = false
        let before = idleRun(&idle, count: 12, meters: { _ in 0.27 }, latched: &latched)
        XCTAssertNotNil(before.start)

        // A scan: steady, a blurred photo then a sharp one, a moment too fast.
        func scan(_ run: ScanRun, readings: [FrameReading], notesAfter: [Int]) -> [ScanDecision] {
            var decisions: [ScanDecision] = []
            for (i, r) in readings.enumerated() {
                decisions.append(run.update(r, position: .zero).decision)
                for (k, row) in notesAfter.enumerated() where row == i {
                    _ = run.noteStill(index: k, timestamp: r.timestamp - 0.05, position: .zero,
                                      forward: SIMD3<Float>(0, 1, 0), exposure: 0.009, focalStillPixels: 2930,
                                      stillWidth: 4032, videoWidth: 1920, stillHeight: 3024,
                                      edgeWidth: k == 0 ? 3.4 : 1.8,
                                      motion: MotionSample(timestamp: r.timestamp, angularDegreesPerSecond: 1,
                                                           translationMMPerSecond: 4))
                }
                if decisions.last != .goOn { break }
            }
            return decisions
        }
        var readings: [FrameReading] = []
        for i in 0..<120 {
            let t = 10 + Double(i) / 60
            let fast = (20..<30).contains(i)
            readings.append(reading(t, meters: 0.27, latched: &latched, degPerS: fast ? 12 : 0.8,
                                    mmPerS: fast ? 40 : 3))
        }
        let run = ScanRun(options: ScanOptions(), tuning: tuning)
        run.setIdleTrace(idle.recent, autoStartOn: idle.autoStartEnabled)
        let decisions = scan(run, readings: readings, notesAfter: [5, 40])
        let summary = run.summary(endedBy: decisions.last == .good ? "good" : "timeLimit")
        let trace = try XCTUnwrap(summary.trace)
        XCTAssertEqual(trace.columns, ScanTrace.columns)
        XCTAssertEqual(trace.rows.count, decisions.count)
        XCTAssertEqual(trace.idle.count, 7, "the readings before the start")
        XCTAssertLessThan(trace.idle.last?[0] ?? 0, 0, "idle times are before the scan")
        XCTAssertEqual(trace.idleCues.map(\.text), ["Hold still to scan"])
        XCTAssertEqual(trace.stillRows, [5, 40])
        XCTAssertEqual(trace.autoStartOn, true)
        XCTAssertEqual(trace.idle.last?.last ?? nil, 1, "armed until the start")

        let data = try JSONEncoder().encode(trace)
        let back = try JSONDecoder().decode(ScanTrace.self, from: data)
        XCTAssertEqual(back, trace)
        // A fresh run fed the rows (and the same photos) says the same.
        let again = ScanRun(options: ScanOptions(), tuning: tuning)
        let replayed = scan(again, readings: back.rows.map { ScanTrace.reading($0, start: 10) },
                            notesAfter: back.stillRows)
        XCTAssertEqual(replayed, decisions)
        let summary2 = again.summary(endedBy: summary.endedBy)
        XCTAssertEqual(summary2.cues.map(\.text), summary.cues.map(\.text))
        for (a, b) in zip(summary2.cues, summary.cues) {
            XCTAssertEqual(a.seconds, b.seconds, accuracy: 1e-3)
        }
        XCTAssertEqual(summary2.missing, summary.missing)
        XCTAssertGreaterThan(summary.cues.count, 1)
    }

    /// Sharp: by the measured edge width when it is clear, else by the smear.
    func testSharpness() {
        XCTAssertTrue(ScanRules.isSharp(edgeWidth: 2.0, blur: 9, tuning: tuning))
        XCTAssertFalse(ScanRules.isSharp(edgeWidth: 3.2, blur: 0.5, tuning: tuning))
        XCTAssertTrue(ScanRules.isSharp(edgeWidth: 2.7, blur: 3.9, tuning: tuning))
        XCTAssertFalse(ScanRules.isSharp(edgeWidth: 2.7, blur: 4.1, tuning: tuning))
        XCTAssertFalse(ScanRules.isSharp(edgeWidth: nil, blur: nil, tuning: tuning))
    }
}
