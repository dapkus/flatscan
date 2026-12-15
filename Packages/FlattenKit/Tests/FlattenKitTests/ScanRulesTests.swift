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
            depth: ScanDepthReading(validShare: 1, medianMeters: meters, planeResidualMM: 1),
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
        XCTAssertEqual(stays.cues, ["Tap to scan"], "no start is promised (question (g))")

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

    /// Question (g): a book's page turned under a phone held over it. The spread
    /// never leaves the view, so before this the next page never started by itself
    /// and the screen said "Hold still to scan" until the person pressed. Now the
    /// hand and the turning page, which change the depth in the middle of the view
    /// by centimetres, re-arm it; and failing that, ten seconds do.
    func testPageTurnedUnderThePhoneStartsByItself() {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        idle.scanEnded()
        var latched = false
        // Held over the scanned spread 2 s, the page turned (the middle of the view
        // 2 cm nearer for half a second), then held over the next spread.
        let out = idleRun(&idle, count: 60, meters: { i in (20..<25).contains(i) ? 0.255 : 0.275 },
                          latched: &latched)
        // Re-armed 0.2 s into the turn; held 0.6 s, and no longer coming closer.
        let start = out.start ?? -1
        XCTAssertTrue(start >= 2.2 + 0.6 - 1e-6 && start <= 3.2, "\(start)")
        XCTAssertEqual(out.cues.first, "Tap to scan")
        XCTAssertEqual(out.cues.last, "Hold still to scan")
        XCTAssertEqual(idle.wait.started, "auto")
        XCTAssertGreaterThan(idle.wait.unmetSeconds["armed"] ?? 0, 2)

        // A wobble of a few millimetres is not a page turned; ten seconds are enough.
        var still = ScanIdle(tuning: tuning)
        still.setAutoStart(true)
        still.scanEnded()
        let held = idleRun(&still, count: 130, meters: { i in 0.275 + Float(i % 3) * 0.003 }, latched: &latched)
        XCTAssertEqual(held.start ?? -1, 10 + 0.6, accuracy: 0.11)
    }

    /// Question (a), 100333's shape, and (g): the outline flickering between the
    /// whole page, part of it (too small: "Move closer") and nothing (a crossed
    /// quad, dropped). A break of a reading or two, with the phone still, no longer
    /// starts the hold over; before, a miss in every three readings meant it never
    /// fired.
    func testFlickeringOutlineStillStarts() {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        var latched = false
        let out = idleRun(&idle, count: 50, meters: { _ in 0.28 }, outline: { $0 % 3 != 2 }, latched: &latched)
        XCTAssertEqual(out.start ?? -1, 0.6, accuracy: 0.11)

        // Whole, whole, part (a page of the spread), nothing, over and over.
        var flick = ScanIdle(tuning: tuning)
        flick.setAutoStart(true)
        var start: Double?
        for i in 0..<100 {
            let t = Double(i) * 0.1
            var r = reading(t, meters: 0.34, latched: &latched)
            switch i % 4 {
            case 2: r.outline = OutlineReading(found: true, areaShare: 0.2, touchesEdge: false, extentShare: 0.5)
            case 3: r.outline = OutlineReading(found: false, areaShare: 0, touchesEdge: false)
            default: r.outline = OutlineReading(found: true, areaShare: 0.6, touchesEdge: false, extentShare: 0.95)
            }
            if flick.update(r, pageSeen: r.outline?.found == true).start { start = t; break }
        }
        // Held from 0; the first whole-page reading from 0.6 on.
        XCTAssertEqual(start ?? -1, 0.8, accuracy: 1e-6)
    }

    /// Question (g), bounded: an outline that holds the whole page only a moment at
    /// a time (0.3 s whole, 0.6 s one page of the spread) never holds 0.6 s
    /// unbroken. With the phone still and a page outlined throughout, the scan
    /// starts after three seconds anyway, on a reading with the page check met;
    /// and the wait is recorded.
    func testLongFlickerStartsAfterThreeSecondsStill() {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        var latched = false
        var start: Double?
        var cues: [String] = []
        for i in 0..<100 {
            let t = Double(i) * 0.1
            var r = reading(t, meters: 0.34, latched: &latched)
            r.outline = i % 9 < 3
                ? OutlineReading(found: true, areaShare: 0.6, touchesEdge: false, extentShare: 0.95)
                : OutlineReading(found: true, areaShare: 0.2, touchesEdge: false, extentShare: 0.5)
            let out = idle.update(r, pageSeen: true)
            if let cue = out.screen.cue, cues.last != cue { cues.append(cue) }
            if out.start { start = t; break }
        }
        XCTAssertEqual(start ?? -1, 3.6, accuracy: 1e-6, "the first whole-page reading after 3 s")
        XCTAssertEqual(cues.first, "Hold still to scan")
        XCTAssertTrue(cues.contains("Move closer"))
        XCTAssertEqual(idle.wait.started, "fallback")
        XCTAssertEqual(idle.wait.seconds, 3.6, accuracy: 1e-6)
        XCTAssertEqual(idle.wait.unmetSeconds["page"] ?? 0, 2.4, accuracy: 0.11)
        XCTAssertNil(idle.wait.unmetSeconds["steady"])

        // The phone moving now and then resets the three seconds.
        var moving = ScanIdle(tuning: tuning)
        moving.setAutoStart(true)
        for i in 0..<100 {
            let t = Double(i) * 0.1
            var r = reading(t, meters: 0.34, latched: &latched, degPerS: i % 20 == 19 ? 30 : 0.8)
            r.outline = i % 9 < 3
                ? OutlineReading(found: true, areaShare: 0.6, touchesEdge: false, extentShare: 0.95)
                : OutlineReading(found: true, areaShare: 0.2, touchesEdge: false, extentShare: 0.5)
            XCTAssertFalse(moving.update(r, pageSeen: true).start, "\(t)")
        }
    }

    /// Question (g): "Hold still to scan" only while a start can come. With depth
    /// unmet (tracking limited), nothing starts, so the cue asks for a tap.
    func testHoldStillToScanOnlyWhenAStartCanCome() {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        var latched = false
        var cues: Set<String> = []
        for i in 0..<30 {
            var r = reading(Double(i) * 0.1, meters: 0.27, latched: &latched)
            r.trackingNormal = false
            let out = idle.update(r, pageSeen: true)
            XCTAssertFalse(out.start)
            cues.insert(out.screen.cue ?? "")
        }
        XCTAssertEqual(cues, ["Tap to scan"])
        XCTAssertEqual(idle.wait.unmetSeconds["depth"] ?? 0, 2.9, accuracy: 1e-6)
    }

    /// Question (h): no page found (a tiled floor at 70 cm): "Point at the page",
    /// not "Move closer". A distance cue only once Vision has outlined a page.
    func testNoPageNoDistanceCue() {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        var latched = false
        let far = idleRun(&idle, count: 30, meters: { _ in 0.7 }, outline: { _ in false }, latched: &latched)
        XCTAssertEqual(far.cues, ["Point at the page"])
        var near = ScanIdle(tuning: tuning)
        latched = false
        let close = idleRun(&near, count: 10, meters: { _ in 0.2 }, outline: { _ in false }, latched: &latched)
        XCTAssertEqual(close.cues, ["Point at the page"])
        // A flat surface at a sane distance still says to show the whole page.
        var flat = ScanIdle(tuning: tuning)
        latched = false
        XCTAssertEqual(idleRun(&flat, count: 10, meters: { _ in 0.35 }, outline: { _ in false },
                               latched: &latched).cues, ["Show the whole page"])
        // And with a page outlined, far is "Move closer".
        var page = ScanIdle(tuning: tuning)
        latched = false
        XCTAssertEqual(idleRun(&page, count: 10, meters: { _ in 0.7 }, latched: &latched).cues, ["Move closer"])
    }

    /// Question (g): Vision's corners for a page, before they are drawn or believed.
    func testCrossedOrCollapsedQuadIsNoPage() {
        let page = [CGPoint(x: 0.2, y: 0.1), CGPoint(x: 0.8, y: 0.15), CGPoint(x: 0.85, y: 0.9),
                    CGPoint(x: 0.15, y: 0.85)]
        XCTAssertTrue(PageQuad.isUsable(page))
        XCTAssertTrue(PageQuad.isUsable(page.reversed()), "either way round")
        // Two corners swapped: the sides cross (a bow tie, drawn with a diagonal).
        XCTAssertFalse(PageQuad.isUsable([page[0], page[1], page[3], page[2]]))
        // Two corners run together, or one fallen onto a side.
        XCTAssertFalse(PageQuad.isUsable([page[0], page[1], page[1], page[3]]))
        XCTAssertFalse(PageQuad.isUsable([page[0], CGPoint(x: 0.5, y: 0.125), page[1], page[3]]))
        // Concave (a corner pushed inside).
        XCTAssertFalse(PageQuad.isUsable([page[0], CGPoint(x: 0.5, y: 0.5), page[2], page[3]]))
        // Tiny, or not four corners, or not finite.
        XCTAssertFalse(PageQuad.isUsable(page.map { CGPoint(x: $0.x * 0.05, y: $0.y * 0.05) }))
        XCTAssertFalse(PageQuad.isUsable(Array(page.prefix(3))))
        XCTAssertFalse(PageQuad.isUsable([page[0], page[1], page[2], CGPoint(x: CGFloat.nan, y: 0)]))
        XCTAssertEqual(abs(PageQuad.area(page)), 0.4875, accuracy: 1e-9)
    }

    /// The wait is handed to the scan and written in its summary; a tap leaves
    /// `started` empty.
    func testWaitIsRecordedForATap() {
        var idle = ScanIdle(tuning: tuning)
        var latched = false
        _ = idleRun(&idle, count: 5, meters: { _ in 0.7 }, outline: { _ in false }, latched: &latched)
        _ = idleRun(&idle, from: 0.5, count: 15, meters: { _ in 0.27 }, latched: &latched)
        let run = ScanRun(options: ScanOptions(), tuning: tuning)
        run.setIdleTrace(idle.recent, autoStartOn: idle.autoStartEnabled, wait: idle.wait)
        _ = run.update(reading(2.0, meters: 0.27, latched: &latched), position: .zero)
        let wait = run.summary(endedBy: "kept").wait
        XCTAssertNotNil(wait)
        XCTAssertNil(wait?.started)
        XCTAssertEqual(wait?.seconds ?? -1, 1.4, accuracy: 1e-6)
        XCTAssertEqual(wait?.unmetSeconds, [:])
        let json = try? JSONEncoder().encode(wait)
        let back = json.flatMap { try? JSONDecoder().decode(ScanWait.self, from: $0) }
        XCTAssertEqual(back?.seconds, wait?.seconds)
        XCTAssertEqual(back.flatMap { try? JSONEncoder().encode($0) }, json)
    }

    /// A phone moving in after "Move closer" (095100's shape) does not start until
    /// it settles (ApproachWatch); the start comes within half a second of stopping.
    func testApproachingPhoneWaitsToSettle() {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        var latched = false
        // 3 cm/s from 30 cm to 26 cm, then held (the motion reads steady).
        let out = idleRun(&idle, count: 40, meters: { i in max(0.26, 0.30 - Float(i) * 0.003) }, latched: &latched)
        let stop = 13 * 0.1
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
