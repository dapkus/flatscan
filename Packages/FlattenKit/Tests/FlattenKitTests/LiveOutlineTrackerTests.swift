import XCTest
import Foundation
@testable import FlattenKit

/// The live outline over time (LiveOutlineTracker) and a log played again
/// through it (LiveOutlineReplay). The shapes here are given already judged:
/// corners in the picture, a world area, all of them passing.
final class LiveOutlineTrackerTests: XCTestCase {
    typealias Log = LiveOutlineLog

    static func box(_ left: Double, _ top: Double, _ right: Double, _ bottom: Double) -> [Vec2] {
        [Vec2(left, top), Vec2(right, top), Vec2(right, bottom), Vec2(left, bottom)]
    }

    /// A shape that passed, `area` m² in the world.
    static func passed(_ corners: [Vec2], area: Double, shape: Double = 1) -> LiveOutline.Judged {
        var item = LiveOutline.Judged(corners: corners)
        item.shape = shape
        item.areaSquareMeters = area
        item.acceptable = true
        return item
    }

    // An open book: the spread, its two pages (the right one standing a little
    // above the spread's own outline, as Vision's rectangle finder puts it),
    // and a sheet lying elsewhere on the table.
    static let spread = box(0.20, 0.25, 0.85, 0.90)
    static let leftPage = box(0.19, 0.27, 0.52, 0.90)
    static let rightPage = box(0.53, 0.20, 0.87, 0.90)
    static let elsewhere = box(0.05, 0.05, 0.45, 0.40)
    static let spreadArea = 0.070
    static let pageArea = 0.040

    func testAShapeElsewhereSeenOnceIsNotFollowedAndSeenTwiceIs() {
        var tracker = LiveOutlineTracker()
        tracker.offer(judged: [Self.passed(Self.spread, area: Self.spreadArea)], at: 0)
        // Once: the spread stands, though it was not offered.
        let once = tracker.offer(judged: [Self.passed(Self.elsewhere, area: 0.06)], at: 0.17)
        XCTAssertTrue(once.rivalSeen)
        XCTAssertNil(once.chosen)
        XCTAssertTrue(tracker.showing(at: 0.17))
        XCTAssertEqual(tracker.shown, Self.spread)
        XCTAssertEqual(Log.why(once, showing: true), "rival")
        // The spread again, and the better of the two: the other shape starts over.
        let back = tracker.offer(judged: [Self.passed(Self.spread, area: Self.spreadArea),
                                          Self.passed(Self.elsewhere, area: 0.06)], at: 0.33)
        XCTAssertEqual(back.chosen, 0)
        XCTAssertFalse(back.rivalSeen)
        XCTAssertTrue(tracker.offer(judged: [Self.passed(Self.elsewhere, area: 0.06)], at: 0.5).rivalSeen)
        XCTAssertEqual(tracker.shown, Self.spread)
        // Twice running: it is where the page is now.
        let twice = tracker.offer(judged: [Self.passed(Self.elsewhere, area: 0.06)], at: 0.67)
        XCTAssertEqual(twice.chosen, 0)
        XCTAssertFalse(twice.rivalSeen)
        XCTAssertLessThan(LiveOutline.largestCornerMove(LiveOutline.aligned(tracker.shown!, to: Self.elsewhere), Self.elsewhere), 1e-9)
    }

    /// With no outline standing, the first shape that passes is shown at once.
    func testTheFirstShapeIsTakenAtOnce() {
        var tracker = LiveOutlineTracker()
        XCTAssertEqual(tracker.offer(judged: [Self.passed(Self.elsewhere, area: 0.06)], at: 0).chosen, 0)
        XCTAssertEqual(tracker.shown, Self.elsewhere)
        // And again once the outline has lapsed.
        tracker.offer(judged: [], at: 0.17)
        tracker.offer(judged: [], at: 0.5)
        XCTAssertFalse(tracker.showing(at: 0.5))
        XCTAssertEqual(tracker.offer(judged: [Self.passed(Self.spread, area: Self.spreadArea)], at: 0.67).chosen, 0)
        XCTAssertEqual(tracker.shown, Self.spread)
    }

    /// The dev books: Vision offers the spread at some readings and only its
    /// pages at others, one page standing past the spread's outline. The
    /// spread stays.
    func testTheSpreadStandsWhileOnlyItsPagesAreOffered() {
        var tracker = LiveOutlineTracker()
        let pages = [Self.passed(Self.rightPage, area: Self.pageArea), Self.passed(Self.leftPage, area: Self.pageArea)]
        tracker.offer(judged: [Self.passed(Self.spread, area: Self.spreadArea)] + pages, at: 0)
        var time = 0.0
        for _ in 0..<5 {
            time += 0.17
            let choice = tracker.offer(judged: pages, at: time)
            XCTAssertTrue(choice.keptOuter, "t \(time)")
            XCTAssertNil(choice.chosen)
            XCTAssertEqual(Log.why(choice, showing: true), "insidePage")
            XCTAssertEqual(tracker.shown, Self.spread)
        }
        // Long after the spread itself was last seen, a page is what there is.
        time = 2.0
        tracker.offer(judged: pages, at: time - 0.34)
        tracker.offer(judged: pages, at: time - 0.17)
        tracker.offer(judged: pages, at: time)
        XCTAssertTrue(tracker.showing(at: time))
        XCTAssertLessThan(abs(LiveOutline.signedArea(tracker.shown!)), 0.3)
    }

    /// 121334: the phone drew back, so the spread lay inside its own earlier
    /// outline, smaller in the picture and as large as ever in the world. That
    /// is the page moved, not something on it: it is followed, not held off.
    func testThePageSeenFromFartherIsFollowed() {
        var tracker = LiveOutlineTracker()
        tracker.offer(judged: [Self.passed(Self.box(0.05, 0.05, 0.95, 0.95), area: Self.spreadArea)], at: 0)
        let farther = Self.box(0.22, 0.22, 0.78, 0.78)
        let first = tracker.offer(judged: [Self.passed(farther, area: Self.spreadArea)], at: 0.17)
        XCTAssertFalse(first.keptOuter)
        XCTAssertTrue(first.rivalSeen)
        let second = tracker.offer(judged: [Self.passed(farther, area: Self.spreadArea)], at: 0.33)
        XCTAssertEqual(second.chosen, 0)
        XCTAssertEqual(tracker.shown, farther)
        // The same picture with a small world area is a photo on the page.
        var other = LiveOutlineTracker()
        other.offer(judged: [Self.passed(Self.box(0.05, 0.05, 0.95, 0.95), area: Self.spreadArea)], at: 0)
        XCTAssertTrue(other.offer(judged: [Self.passed(farther, area: 0.02)], at: 0.17).keptOuter)
    }

    /// The outline seen again a little off: the outline shown goes part of the
    /// way (`followShare`), the outline followed all of it.
    func testTheOutlineShownMovesPartOfTheWay() {
        var tracker = LiveOutlineTracker()
        tracker.offer(judged: [Self.passed(Self.spread, area: Self.spreadArea)], at: 0)
        let moved = Self.spread.map { Vec2($0.x + 0.05, $0.y) }
        tracker.offer(judged: [Self.passed(moved, area: Self.spreadArea)], at: 0.17)
        XCTAssertEqual(tracker.chosen, moved)
        let share = LiveOutline.Tuning().followShare
        XCTAssertEqual(tracker.shown![0].x, Self.spread[0].x + 0.05 * share, accuracy: 1e-12)
        XCTAssertEqual(tracker.shown![0].y, Self.spread[0].y, accuracy: 1e-12)
    }

    /// A larger shape round the page followed (the spread coming into view
    /// round one page) takes over at its second reading.
    func testTheSpreadTakesOverFromItsPage() {
        var tracker = LiveOutlineTracker()
        let page = Self.passed(Self.leftPage, area: Self.pageArea)
        let spread = Self.passed(Self.spread, area: Self.spreadArea)
        tracker.offer(judged: [page], at: 0)
        XCTAssertEqual(tracker.offer(judged: [page, spread], at: 0.17).chosen, 0)
        XCTAssertEqual(tracker.offer(judged: [page, spread], at: 0.33).chosen, 1)
        XCTAssertEqual(tracker.shown, Self.spread)
    }

    func testShareInside() {
        let outer = Self.box(0, 0, 1, 1)
        XCTAssertEqual(LiveOutline.share(of: Self.box(0.2, 0.2, 0.4, 0.4), inside: outer), 1, accuracy: 1e-12)
        XCTAssertEqual(LiveOutline.share(of: Self.box(0.5, 0.5, 1.5, 1.0), inside: outer), 0.5, accuracy: 1e-12)
        XCTAssertEqual(LiveOutline.share(of: Self.box(2, 2, 3, 3), inside: outer), 0, accuracy: 1e-12)
        // Either way round the corners are listed.
        XCTAssertEqual(LiveOutline.share(of: Self.box(0.5, 0.5, 1.5, 1.0).reversed(), inside: outer.reversed()), 0.5, accuracy: 1e-12)
        XCTAssertEqual(LiveOutline.share(of: Self.rightPage, inside: Self.spread), 0.874, accuracy: 0.001)
    }

    // MARK: A log played again

    /// A log as the finder before 0.36 wrote it: each reading's best shape
    /// shown at once, the spread offered at every other reading.
    static func flickeringLog() -> Log.File {
        func candidate(_ corners: [Vec2], area: Double, score: Double?) -> Log.Candidate {
            var item = Log.Candidate(r: "rect", q: Log.flat(corners))
            item.shape = 1
            item.area = area
            item.score = score
            return item
        }
        var reads: [Log.Read] = []
        for index in 0..<24 {
            let t = -4 + Double(index) * 0.17
            var cands = [candidate(Self.rightPage, area: Self.pageArea, score: 0.6),
                         candidate(Self.leftPage, area: Self.pageArea, score: 0.6)]
            var pick = 0
            if index % 2 == 0 {
                cands.append(candidate(Self.spread, area: Self.spreadArea, score: 1))
                pick = 2
            }
            // One shape that did not pass, and one elsewhere seen once.
            var refused = Log.Candidate(r: "doc", q: Log.flat(Self.elsewhere))
            refused.shape = 0.1
            cands.append(refused)
            if index == 11 {
                cands = [candidate(Self.elsewhere, area: 0.06, score: 1)]
                pick = 0
            }
            reads.append(Log.Read(t: Log.round(t, 1000), o: "portrait", req: "doc+rect", cands: cands, pick: pick,
                                  why: "bestShape", shown: cands[pick].q, edge: false))
        }
        let events = [Log.Event(t: -4, kind: "auto", text: "armed"), Log.Event(t: 0, kind: "end", text: "good")]
        return Log.File(edgeMargin: 0.02, reads: reads, events: events, dropped: 0)
    }

    func testAFlickeringLogReplaysSteady() {
        let file = Self.flickeringLog()
        let before = LiveOutlineSummary.make(file)
        XCTAssertGreaterThan(before.jumps, 15)
        let again = LiveOutlineReplay.run(file)
        let after = LiveOutlineSummary.make(again)
        XCTAssertEqual(after.jumps, 0)
        XCTAssertEqual(after.steps, 0)
        XCTAssertEqual(again.reads.count, file.reads.count)
        XCTAssertEqual(again.events, file.events)
        for (read, old) in zip(again.reads, file.reads) {
            XCTAssertEqual(read.shown, Log.flat(Self.spread), "t \(read.t)")
            XCTAssertEqual(read.cands.map(\.q), old.cands.map(\.q))
            XCTAssertEqual(read.edge, false)
        }
        XCTAssertEqual(again.reads[1].why, "insidePage")
        XCTAssertEqual(again.reads[11].why, "rival")
        XCTAssertNil(again.reads[11].pick)
        // Played again, a replayed log comes out as it went in.
        XCTAssertEqual(LiveOutlineReplay.run(again), again)
    }

    func testALoggedCandidateAsTheTrackerTakesIt() {
        var passed = Log.Candidate(r: "doc", q: Log.flat(Self.spread))
        passed.shape = 0.9
        passed.area = 0.07
        passed.score = 0.72
        let judged = LiveOutlineReplay.judged(passed)
        XCTAssertTrue(judged.acceptable)
        XCTAssertEqual(judged.shape, 0.9)
        XCTAssertEqual(judged.areaSquareMeters, 0.07)
        XCTAssertEqual(judged.corners, Self.spread)
        var failed = passed
        failed.score = nil
        failed.shape = 0.1
        XCTAssertFalse(LiveOutlineReplay.judged(failed).acceptable)
        var faulty = Log.Candidate(r: "doc", q: Log.flat(Self.spread))
        faulty.fault = "corners run together"
        XCTAssertFalse(LiveOutlineReplay.judged(faulty).acceptable)
    }

    /// The scan's own rules fed recorded readings with an outline from a log:
    /// a page held still and outlined throughout starts by itself after the
    /// hold; with no outline in the log it does not.
    func testStartByItselfWithAnOutlineFromALog() {
        var row = [Double?](repeating: nil, count: ScanTrace.columns.count)
        func set(_ name: String, _ value: Double) { row[ScanTrace.columns.firstIndex(of: name)!] = value }
        set("meters", 0.32); set("validShare", 0.98); set("residualMM", 1.5)
        set("degPerS", 0.5); set("mmPerS", 2); set("exposure", 0.008); set("focal", 1380)
        set("stillScale", 2.1); set("luma", 150); set("blown", 0); set("soft", 0); set("near", 0)
        set("tracking", 1); set("coarseSeconds", 0); set("armed", 1)
        let page = Self.box(0.15, 0.1, 0.85, 0.9)
        var rows: [[Double?]] = []
        var reads: [Log.Read] = []
        for index in 0..<40 {
            let t = -4 + Double(index) * 0.1
            set("t", t)
            rows.append(row)
        }
        for index in 0..<24 {
            reads.append(Log.Read(t: -4 + Double(index) * 0.17, o: "portrait", req: "doc+rect", cands: [], pick: nil,
                                  why: "only", shown: Log.flat(page), edge: false))
        }
        let outlined = Log.File(edgeMargin: 0.02, reads: reads, events: [], dropped: 0)
        let start = LiveOutlineReplay.start(idle: rows, log: outlined)
        XCTAssertNotNil(start.seconds)
        XCTAssertEqual(start.seconds ?? 0, -4 + 0.1 + ScanRuleTuning().autoStartSeconds, accuracy: 0.31)
        XCTAssertEqual(start.pageUnmet, 0)

        var bare = outlined
        for index in bare.reads.indices {
            bare.reads[index].shown = nil
            bare.reads[index].why = "noCandidates"
        }
        let none = LiveOutlineReplay.start(idle: rows, log: bare)
        XCTAssertNil(none.seconds)
        XCTAssertEqual(none.pageUnmet, none.rows)

        let reading = LiveOutlineReplay.reading(shown: Log.flat(page), edgeMargin: 0.02)
        XCTAssertTrue(reading.found)
        XCTAssertEqual(reading.areaShare, 0.56, accuracy: 1e-6)
        XCTAssertEqual(reading.extentShare, 0.8, accuracy: 1e-6)
        XCTAssertFalse(reading.touchesEdge)
        XCTAssertTrue(LiveOutlineReplay.reading(shown: Log.flat(Self.box(0.01, 0.1, 0.85, 0.9)), edgeMargin: 0.02).touchesEdge)
    }

    func testReplayCostPerReadingIsSmall() {
        let file = Self.flickeringLog()
        let rounds = 200
        let began = Date()
        for _ in 0..<rounds { _ = LiveOutlineReplay.run(file) }
        let perRead = Date().timeIntervalSince(began) / Double(rounds * file.reads.count)
        print(String(format: "the tracker, a reading of 3 or 4 shapes already judged: %.1f µs (this machine)", perRead * 1e6))
        XCTAssertLessThan(perRead, 0.001)
    }
}
