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
        // Long after Vision's spread was last seen, the two pages side by side are still
        // the open book: the outline round both is followed (before 0.38 one page was taken).
        time = 2.0
        tracker.offer(judged: pages, at: time - 0.34)
        tracker.offer(judged: pages, at: time - 0.17)
        let late = tracker.offer(judged: pages, at: time)
        XCTAssertTrue(tracker.showing(at: time))
        XCTAssertEqual(late.chosen, 2)
        XCTAssertEqual(late.judged[2].unionOf, [0, 1])
        XCTAssertGreaterThan(abs(LiveOutline.signedArea(tracker.shown!)), 0.4)
        XCTAssertFalse(tracker.partOfLarger(at: time))
        // One page alone, long after: a page is what there is.
        let onePage = [Self.passed(Self.leftPage, area: Self.pageArea)]
        for step in 1...12 { tracker.offer(judged: onePage, at: time + 0.17 * Double(step)) }
        XCTAssertTrue(tracker.showing(at: time + 0.17 * 12))
        XCTAssertLessThan(abs(LiveOutline.signedArea(tracker.shown!)), 0.3)
    }

    // A thick open book as Vision's two finders draw it (121354's shape): one at the page
    // block, a corner cut off, and one at the covers. One outline, two drawings of it.
    static let block = [Vec2(0.20, 0.18), Vec2(0.85, 0.18), Vec2(0.88, 0.92), Vec2(0.11, 0.92)]
    static let covers = [Vec2(0.14, 0.17), Vec2(0.88, 0.17), Vec2(0.95, 0.94), Vec2(0.06, 0.94)]
    /// Metres to the picture's width, so both drawings are at one distance.
    static func seen(_ corners: [Vec2], metersPerPicture: Double) -> LiveOutline.Judged {
        passed(corners, area: abs(LiveOutline.signedArea(corners)) * metersPerPicture * metersPerPicture)
    }

    /// The room left to come closer is the whole book's, whichever drawing is followed.
    func testTheSpanIsTheWidestDrawingsOfTheOutlineFollowed() {
        var tracker = LiveOutlineTracker()
        let block = Self.seen(Self.block, metersPerPicture: 0.38)
        let covers = Self.seen(Self.covers, metersPerPicture: 0.38)
        XCTAssertEqual(tracker.extentShare(at: 0), 0)
        tracker.offer(judged: [block], at: 0)
        XCTAssertEqual(tracker.extentShare(at: 0), 0.77, accuracy: 1e-9)
        // The block stays the outline shown; the span is the covers'.
        tracker.offer(judged: [block, covers], at: 0.17)
        XCTAssertEqual(tracker.shown, Self.block)
        XCTAssertEqual(tracker.extentShare(at: 0.17), 0.89, accuracy: 1e-9)
        // Vision leaves the covers out of a few readings: still the same book.
        for step in 2...8 { tracker.offer(judged: [block], at: 0.17 * Double(step)) }
        XCTAssertEqual(tracker.extentShare(at: 0.17 * 8), 0.89, accuracy: 1e-9)
        // Not for ever.
        for step in 9...11 { tracker.offer(judged: [block], at: 0.17 * Double(step)) }
        XCTAssertEqual(tracker.extentShare(at: 0.17 * 11), 0.77, accuracy: 1e-9)
    }

    /// The covers were seen, then the phone drew back: the book is smaller in the view, and
    /// the span with it, so "Move closer" is not held off by what was seen from nearer.
    func testTheSpanShrinksAsThePhoneDrawsBack() {
        var tracker = LiveOutlineTracker()
        tracker.offer(judged: [Self.seen(Self.block, metersPerPicture: 0.38),
                               Self.seen(Self.covers, metersPerPicture: 0.38)], at: 0)
        func shrunk(_ corners: [Vec2], _ by: Double) -> [Vec2] {
            corners.map { Vec2(0.5 + ($0.x - 0.5) * by, 0.5 + ($0.y - 0.5) * by) }
        }
        var time = 0.0
        for by in [0.95, 0.9, 0.85, 0.8, 0.8, 0.8, 0.8] {
            time += 0.17
            tracker.offer(judged: [Self.seen(shrunk(Self.block, by), metersPerPicture: 0.38 / by)], at: time)
        }
        XCTAssertEqual(tracker.extentShare(at: time), 0.89 * 0.8, accuracy: 0.002)
    }

    /// A larger thing under the sheet (a desk mat, a laptop) is another shape, not a drawing of
    /// the sheet: the sheet still has room. Nor does a book put down in another's place inherit
    /// its span.
    func testTheSpanIsNotThatOfAnotherShape() {
        var tracker = LiveOutlineTracker()
        let sheet = Self.seen(Self.box(0.30, 0.30, 0.70, 0.70), metersPerPicture: 0.5)
        let mat = Self.seen(Self.box(0.05, 0.10, 0.95, 0.90), metersPerPicture: 0.5)
        tracker.offer(judged: [sheet], at: 0)
        var weakMat = mat
        weakMat.shape = 0.35
        tracker.offer(judged: [sheet, weakMat], at: 0.17)
        XCTAssertEqual(tracker.extentShare(at: 0.17), 0.40, accuracy: 1e-9)
        tracker.offer(judged: [mat], at: 0.34)
        tracker.offer(judged: [mat], at: 0.51)
        XCTAssertEqual(tracker.extentShare(at: 0.51), 0.90, accuracy: 1e-9)
        tracker.offer(judged: [sheet], at: 2.5)
        XCTAssertEqual(tracker.extentShare(at: 2.5), 0.40, accuracy: 1e-9)
    }

    /// 121354's last moments: 31.6 cm, 9.2 photo pixels to the millimeter, the page block 0.77
    /// of the view and the covers 0.89. "Move closer" would push the book off the view.
    func testNoMoveCloserForABookWhoseCoversFillTheView() {
        var tracker = LiveOutlineTracker()
        let block = Self.seen(Self.block, metersPerPicture: 0.38)
        func cue(at time: Double) -> String? {
            var reading = FrameReading(timestamp: time, trackingNormal: true, exposure: 0.008, focalVideoPixels: 1385,
                                       motion: nil, depth: ScanDepthReading(validShare: 0.98, medianMeters: 0.316,
                                                                            planeResidualMM: 4),
                                       light: nil, outline: nil, stillScale: 2.1)
            reading.outline = LiveOutlineReplay.reading(shown: tracker.shown.map(Log.flat), edgeMargin: 0.02,
                                                        extent: tracker.extentShare(at: time))
            return ScanRules.pageState(reading, tuning: ScanRuleTuning()).cue
        }
        tracker.offer(judged: [block], at: 0)
        XCTAssertEqual(cue(at: 0), "Move closer")
        tracker.offer(judged: [block, Self.seen(Self.covers, metersPerPicture: 0.38)], at: 0.17)
        XCTAssertNil(cue(at: 0.17))
        tracker.offer(judged: [block], at: 0.34)
        XCTAssertNil(cue(at: 0.34))
    }

    /// What the scan screen says of the tracker's outline: a phone held still over a page `meters` off.
    private static func cue(_ tracker: LiveOutlineTracker, at time: Double, meters: Float) -> String? {
        var reading = FrameReading(timestamp: time, trackingNormal: true, exposure: 0.008, focalVideoPixels: 1385,
                                   motion: nil,
                                   depth: ScanDepthReading(validShare: 0.98, medianMeters: meters, planeResidualMM: 4),
                                   light: nil, outline: nil, stillScale: 2.1)
        reading.outline = LiveOutlineReplay.reading(shown: tracker.shown.map(Log.flat), edgeMargin: 0.02,
                                                    part: tracker.partOfLarger(at: time),
                                                    extent: tracker.extentShare(at: time))
        return ScanRules.pageState(reading, tuning: ScanRuleTuning()).cue
    }

    /// 213002: the book moved in the view, its covers were on offer for one reading while the old
    /// outline still stood, then the page block was taken as a new outline. What the covers showed
    /// a moment before still holds: no "Move closer" from the one narrow drawing.
    func testANewOutlineKeepsTheDrawingsOfItSeenJustBefore() {
        var tracker = LiveOutlineTracker()
        let before = Self.seen(Self.box(0.03, 0.02, 0.70, 0.70), metersPerPicture: 0.38)
        let block = Self.seen(Self.block, metersPerPicture: 0.38)
        let covers = Self.seen(Self.covers, metersPerPicture: 0.38)
        tracker.offer(judged: [before], at: 0)
        XCTAssertTrue(tracker.offer(judged: [covers], at: 0.17).rivalSeen)
        XCTAssertEqual(tracker.offer(judged: [block], at: 0.34).chosen, 0)
        XCTAssertEqual(tracker.shown, Self.block)
        XCTAssertEqual(tracker.extentShare(at: 0.34), 0.89, accuracy: 1e-9)
        XCTAssertNil(Self.cue(tracker, at: 0.34, meters: 0.316))
        // Not for ever, as for an outline followed all along.
        for step in 3...11 { tracker.offer(judged: [block], at: 0.17 * Double(step)) }
        XCTAssertEqual(tracker.extentShare(at: 0.17 * 11), 0.77, accuracy: 1e-9)
    }

    /// 212942: the spread was outlined, then one page of it for a few readings. The room left is
    /// the book's, not the page's.
    func testOnePageOfASpreadSeenLatelyHasTheSpreadsSpan() {
        var tracker = LiveOutlineTracker()
        let spread = Self.seen(Self.box(0.08, 0.25, 0.92, 0.85), metersPerPicture: 0.4)
        let page = Self.seen(Self.box(0.08, 0.25, 0.49, 0.85), metersPerPicture: 0.4)
        tracker.offer(judged: [spread], at: 0)
        for time in [0.17, 0.34, 0.51] { tracker.offer(judged: [], at: time) }
        tracker.offer(judged: [page], at: 0.68)
        XCTAssertEqual(tracker.shown, page.corners)
        XCTAssertTrue(tracker.partOfLarger(at: 0.68))
        XCTAssertEqual(tracker.extentShare(at: 0.68), 0.84, accuracy: 1e-9)
        XCTAssertNil(Self.cue(tracker, at: 0.68, meters: 0.345))
        // The page stays what there is: then it is small in the view, and there is room.
        for step in 5...11 { tracker.offer(judged: [page], at: 0.17 * Double(step)) }
        XCTAssertEqual(tracker.extentShare(at: 0.17 * 11), 0.60, accuracy: 1e-9)
        XCTAssertEqual(Self.cue(tracker, at: 0.17 * 11, meters: 0.345), "Move closer")
    }

    /// The outline round two pages that Vision's own spread kept from being followed was seen all
    /// the same: a page taken next is part of it.
    func testAMadeSpreadNotFollowedStillCountsAsTheLargerShape() {
        var tracker = LiveOutlineTracker()
        let pages = [Self.passed(Self.leftPage, area: Self.pageArea), Self.passed(Self.rightPage, area: Self.pageArea)]
        // The spread was seen lower in the view, so the page does not lie on it; only the made one holds it.
        let lower = Self.passed(Self.box(0.20, 0.36, 0.85, 0.99), area: Self.spreadArea)
        tracker.offer(judged: [lower], at: 0)
        tracker.offer(judged: pages, at: 0.17)
        XCTAssertEqual(tracker.shown, lower.corners)
        for time in [0.34, 0.51, 0.68] { tracker.offer(judged: [], at: time) }
        tracker.offer(judged: [pages[0]], at: 0.85)
        XCTAssertEqual(tracker.shown, Self.leftPage)
        XCTAssertTrue(tracker.partOfLarger(at: 0.85))
    }

    /// "Move closer" is said at once where it is true: a small sheet far off, seen for the first time
    /// or in another place, and one page of an open book whose spread is itself small in the view.
    func testMoveCloserIsStillSaidOfAPageSmallAndFar() {
        let sheet = Self.seen(Self.box(0.32, 0.30, 0.68, 0.70), metersPerPicture: 0.6)
        var tracker = LiveOutlineTracker()
        tracker.offer(judged: [sheet], at: 0)
        XCTAssertEqual(Self.cue(tracker, at: 0, meters: 0.5), "Move closer")
        // The phone drew back fast from a view the sheet filled: said by the first reading that takes it.
        var back = LiveOutlineTracker()
        back.offer(judged: [Self.seen(Self.box(0.05, 0.05, 0.95, 0.95), metersPerPicture: 0.24)], at: 0)
        XCTAssertNil(Self.cue(back, at: 0, meters: 0.29))
        var said: Double?
        for step in 1...6 where said == nil {
            let time = 0.17 * Double(step)
            back.offer(judged: [sheet], at: time)
            if Self.cue(back, at: time, meters: 0.5) == "Move closer" { said = time }
        }
        XCTAssertLessThanOrEqual(said ?? 99, 1.0)
        // A small book far off: its page is part of the spread, and the spread has room too.
        var book = LiveOutlineTracker()
        book.offer(judged: [Self.seen(Self.box(0.22, 0.30, 0.78, 0.70), metersPerPicture: 0.6)], at: 0)
        for time in [0.17, 0.34, 0.51] { book.offer(judged: [], at: time) }
        book.offer(judged: [Self.seen(Self.box(0.22, 0.30, 0.49, 0.70), metersPerPicture: 0.6)], at: 0.68)
        XCTAssertTrue(book.partOfLarger(at: 0.68))
        XCTAssertEqual(Self.cue(book, at: 0.68, meters: 0.5), "Move closer")
    }

    /// `instructions` feeds every reading, from while the recorded scan waited for a new page too.
    func testTheInstructionsOfAReplayTakeInTheWaitForANewPage() {
        var row = [Double?](repeating: nil, count: ScanTrace.columns.count)
        func set(_ name: String, _ value: Double) { row[ScanTrace.columns.firstIndex(of: name)!] = value }
        set("meters", 0.5); set("validShare", 0.98); set("residualMM", 1.5); set("exposure", 0.008)
        set("focal", 1380); set("stillScale", 2.1); set("tracking", 1); set("armed", 0)
        var rows: [[Double?]] = []
        for index in 0..<10 {
            set("t", -1 + Double(index) * 0.1)
            rows.append(row)
        }
        let small = Log.Read(t: -1.1, o: "portrait", req: "doc+rect", cands: [], pick: nil, why: "only",
                             shown: Log.flat(Self.box(0.3, 0.3, 0.7, 0.7)), edge: false)
        var wide = small
        wide.t = -0.6
        wide.extent = 0.9
        let log = Log.File(edgeMargin: 0.02, reads: [small, wide], events: [], dropped: 0)
        XCTAssertEqual(LiveOutlineReplay.start(idle: rows, log: log).rows, 0)
        let cues = LiveOutlineReplay.instructions(idle: rows, log: log)
        XCTAssertEqual(cues.first?.text, "Move closer")
        XCTAssertEqual(cues.first?.t ?? 0, -1, accuracy: 1e-9)
        XCTAssertEqual(cues.count, 2)
        XCTAssertNotEqual(cues.last?.text, "Move closer")
        XCTAssertEqual(cues.last?.t ?? 0, -0.5, accuracy: 0.11)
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
            // Vision's shapes as they were logged; after them, where the two pages were
            // offered without their spread, the outline round both (made here, never picked
            // while Vision's own spread is the outline followed and passed lately).
            XCTAssertEqual(read.cands.filter { $0.r != "union" }.map(\.q), old.cands.map(\.q))
            XCTAssertNotEqual(read.pick.map { read.cands[$0].r }, "union", "t \(read.t)")
            XCTAssertEqual(read.edge, false)
        }
        XCTAssertEqual(again.reads[1].cands.last?.r, "union")
        XCTAssertEqual(again.reads[1].cands.last?.of, [0, 1])
        XCTAssertFalse(again.reads[0].cands.contains { $0.r == "union" }, "Vision gave the spread itself")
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

    // MARK: The two pages of an open book

    /// 160135: Vision gave each page of the open book and never the spread.
    /// The outline round the two is put up as one more shape and is the one
    /// followed, from the first reading; with one page missing at a reading
    /// it stands.
    func testTwoPagesSideBySideGiveTheSpread() {
        let left = Self.passed(Self.leftPage, area: Self.pageArea)
        let right = Self.passed(Self.rightPage, area: Self.pageArea, shape: 0.9)
        let made = LiveOutline.spreads(among: [left, right])
        XCTAssertEqual(made.count, 1)
        let round = Self.box(0.19, 0.20, 0.87, 0.90)
        // The four outer corners (the two pages' own, so the top is the line between them).
        let want = [Vec2(0.19, 0.27), Vec2(0.87, 0.20), Vec2(0.87, 0.90), Vec2(0.19, 0.90)]
        XCTAssertLessThan(LiveOutline.largestCornerMove(LiveOutline.aligned(made[0].corners, to: want), want), 1e-9)
        XCTAssertGreaterThan(LiveOutline.share(of: made[0].corners, inside: round), 0.999)
        XCTAssertEqual(made[0].areaSquareMeters, 2 * Self.pageArea, accuracy: 1e-12)
        XCTAssertEqual(made[0].shape, 0.9)
        XCTAssertEqual(made[0].unionOf, [0, 1])
        XCTAssertTrue(made[0].acceptable)

        var tracker = LiveOutlineTracker()
        let first = tracker.offer(judged: [left, right], at: 0)
        XCTAssertEqual(first.judged.count, 3)
        XCTAssertEqual(first.chosen, 2, "the outline round both pages, the larger, is the one taken")
        XCTAssertEqual(Log.candidates(first, requests: ["rect", "rect"], confidences: [1, 1]).map(\.r), ["rect", "rect", "union"])
        XCTAssertEqual(Log.candidates(first, requests: ["rect", "rect"], confidences: [1, 1])[2].of, [0, 1])
        // One page alone at the next readings: something on the outline followed, which stands.
        let alone = tracker.offer(judged: [left], at: 0.17)
        XCTAssertTrue(alone.keptOuter)
        XCTAssertFalse(tracker.partOfLarger(at: 0.17))
        XCTAssertGreaterThan(abs(LiveOutline.signedArea(tracker.shown!)), 0.4)
    }

    /// What is no open book gives no such shape: two shapes apart, a sheet
    /// beside a card (unlike in size), one shape on another, and two pages
    /// whose spread Vision offered itself.
    func testNoSpreadFromShapesThatAreNotTwoPages() {
        let left = Self.passed(Self.leftPage, area: Self.pageArea)
        let right = Self.passed(Self.rightPage, area: Self.pageArea)
        let apart = Self.passed(Self.box(0.66, 0.20, 0.97, 0.90), area: Self.pageArea)
        XCTAssertTrue(LiveOutline.spreads(among: [left, apart]).isEmpty, "a gap between them")
        let card = Self.passed(Self.rightPage, area: 0.5 * Self.pageArea)
        XCTAssertTrue(LiveOutline.spreads(among: [left, card]).isEmpty, "unlike in size in the world")
        let onIt = Self.passed(Self.box(0.19, 0.27, 0.52, 0.80), area: 0.9 * Self.pageArea)
        XCTAssertTrue(LiveOutline.spreads(among: [left, onIt]).isEmpty, "one lies on the other")
        let whole = Self.passed(Self.spread, area: Self.spreadArea)
        XCTAssertTrue(LiveOutline.spreads(among: [left, right, whole]).isEmpty, "Vision's own spread holds both")
        var refused = right
        refused.acceptable = false
        XCTAssertTrue(LiveOutline.spreads(among: [left, refused]).isEmpty, "a shape that did not pass is no page")
        XCTAssertTrue(LiveOutline.spreads(among: [left]).isEmpty)
        // A single sheet, offered twice a little apart (Vision's two finders): no growth.
        let again = Self.passed(Self.leftPage.map { Vec2($0.x + 0.01, $0.y + 0.01) }, area: Self.pageArea)
        XCTAssertTrue(LiveOutline.spreads(among: [left, again]).isEmpty)
    }

    /// Of two drawings of the one outline followed (a book's page block and
    /// its covers, a few percent of the picture apart) the nearer is taken,
    /// reading after reading: the larger is not preferred between them, so
    /// the outline does not hop as the second comes and goes.
    func testTwoDrawingsOfOneOutlineDoNotTradePlaces() {
        var tracker = LiveOutlineTracker()
        let block = Self.passed(Self.spread, area: Self.spreadArea)
        let covers = Self.passed(Self.box(0.16, 0.21, 0.89, 0.94), area: 1.25 * Self.spreadArea)
        tracker.offer(judged: [block], at: 0)
        var time = 0.0
        for index in 0..<8 {
            time += 0.17
            let choice = tracker.offer(judged: index % 2 == 0 ? [block, covers] : [block], at: time)
            XCTAssertEqual(choice.chosen, 0, "t \(time)")
            XCTAssertEqual(tracker.shown, Self.spread)
            XCTAssertFalse(tracker.partOfLarger(at: time), "a page block inside its covers is no page of a spread")
        }
    }

    /// The outline followed is part of a larger shape of the last moments:
    /// the spread was followed, was lost for a moment, and one page was taken;
    /// or one page is followed and the spread is a reading's best, not yet
    /// followed. Not once the spread is long gone.
    func testOnePageWithTheSpreadSeenLatelyIsPartOfLarger() {
        let page = Self.passed(Self.leftPage, area: Self.pageArea)
        let spread = Self.passed(Self.spread, area: Self.spreadArea)
        var tracker = LiveOutlineTracker()
        tracker.offer(judged: [spread], at: 0)
        XCTAssertFalse(tracker.partOfLarger(at: 0))
        tracker.offer(judged: [], at: 0.17)
        tracker.offer(judged: [], at: 0.33)
        tracker.offer(judged: [], at: 0.5)
        XCTAssertFalse(tracker.showing(at: 0.5))
        XCTAssertEqual(tracker.offer(judged: [page], at: 0.67).chosen, 0)
        XCTAssertTrue(tracker.partOfLarger(at: 0.67), "the spread was outlined 0.67 s ago")
        tracker.offer(judged: [page], at: 1.0)
        XCTAssertTrue(tracker.partOfLarger(at: 1.0))
        tracker.offer(judged: [page], at: 1.4)
        tracker.offer(judged: [page], at: 1.6)
        XCTAssertFalse(tracker.partOfLarger(at: 1.6), "1.5 s on, the page is what there is")

        var other = LiveOutlineTracker()
        other.offer(judged: [page], at: 0)
        XCTAssertFalse(other.partOfLarger(at: 0))
        let seen = other.offer(judged: [page, spread], at: 0.17)
        XCTAssertTrue(seen.rivalSeen)
        XCTAssertTrue(other.partOfLarger(at: 0.17), "the spread is on offer and not yet followed")
        other.offer(judged: [page, spread], at: 0.33)
        XCTAssertFalse(other.partOfLarger(at: 0.33), "the spread is the outline followed now")
    }

    /// "Start by itself" does not start after the short hold on an outline
    /// that is part of a larger shape of the last moments, and the hold
    /// starts over once it is not: with the flag on a reading in the middle of the hold, the scan
    /// starts a hold's length after that reading and not before.
    func testNoStartByItselfOnPartOfALargerShape() {
        func reading(_ time: Double, part: Bool) -> FrameReading {
            FrameReading(timestamp: time, trackingNormal: true, exposure: 0.008, focalVideoPixels: 1380,
                         motion: MotionSample(timestamp: time, angularDegreesPerSecond: 0.5, translationMMPerSecond: 2),
                         depth: ScanDepthReading(validShare: 0.98, medianMeters: 0.32, planeResidualMM: 1.5),
                         light: LightReading(meanLuma: 150, blownShare: 0),
                         outline: OutlineReading(found: true, areaShare: 0.56, touchesEdge: false, extentShare: 0.8,
                                                 partOfLarger: part),
                         stillScale: 2.1, softFocus: false, resolutionCueSeconds: 0, nearLatched: false)
        }
        func started(partAt: ClosedRange<Double>?) -> (time: Double?, cues: Set<String>) {
            var idle = ScanIdle(tuning: ScanRuleTuning())
            idle.setAutoStart(true)
            var cues: Set<String> = []
            for index in 0..<40 {
                let time = Double(index) * 0.1
                let part = partAt?.contains(time) ?? false
                let out = idle.update(reading(time, part: part), pageSeen: true)
                if part { cues.insert(out.screen.cue ?? "") }
                if out.start { return (time, cues) }
            }
            return (nil, cues)
        }
        let hold = ScanRuleTuning().autoStartSeconds
        let plain = started(partAt: nil)
        XCTAssertEqual(plain.time ?? -1, hold, accuracy: 0.11)
        let late = started(partAt: 0.25...0.95)
        XCTAssertEqual(late.time ?? -1, 1.0 + hold, accuracy: 0.11, "the hold starts over when the outline has settled")
        XCTAssertEqual(late.cues, ["Hold still"], "no start is promised meanwhile")
        // An outline that stays part of a larger shape is still scanned, by the patient start.
        XCTAssertEqual(started(partAt: 0...10).time ?? -1, ScanRuleTuning().autoStartFallbackSeconds, accuracy: 0.11)
        // The record of the wait names it, and the trace keeps it.
        var idle = ScanIdle(tuning: ScanRuleTuning())
        idle.setAutoStart(true)
        _ = idle.update(reading(0, part: true), pageSeen: true)
        _ = idle.update(reading(0.1, part: true), pageSeen: true)
        XCTAssertEqual(idle.wait.unmetSeconds["settling"] ?? 0, 0.1, accuracy: 1e-9)
        let rows = ScanTrace(start: 0, idle: idle.recent, scan: ScanTrace.Recorder(limit: 1), stillRows: [], autoStartOn: true).idle
        XCTAssertTrue(ScanTrace.reading(rows[0]).outline?.partOfLarger == true)
        XCTAssertFalse(ScanTrace.reading(Array(rows[0].dropLast())).outline?.partOfLarger == true, "a row from before the column")
    }

    /// A replayed log played again is itself: the outlines round two pages
    /// are taken out and made again, not doubled.
    func testAReplayOfAReplayIsTheSame() {
        var reads: [Log.Read] = []
        func candidate(_ corners: [Vec2], area: Double) -> Log.Candidate {
            var item = Log.Candidate(r: "rect", q: Log.flat(corners))
            item.area = area
            item.shape = 1
            item.score = 1
            return item
        }
        for index in 0..<12 {
            var cands = [candidate(Self.leftPage, area: Self.pageArea)]
            if index % 3 != 2 { cands.append(candidate(Self.rightPage, area: Self.pageArea)) }
            reads.append(Log.Read(t: Double(index) * 0.17, o: "portrait", req: "doc+rect", cands: cands, pick: 0,
                                  why: "only", shown: Log.flat(Self.leftPage), edge: false))
        }
        let file = Log.File(edgeMargin: 0.02, reads: reads, events: [], dropped: 0)
        let once = LiveOutlineReplay.run(file)
        XCTAssertEqual(once.reads[0].cands.map(\.r), ["rect", "rect", "union"])
        XCTAssertEqual(once.reads[0].pick, 2)
        XCTAssertEqual(once.reads[2].cands.count, 1)
        XCTAssertEqual(once.reads[2].why, "insidePage")
        for read in once.reads {
            XCTAssertGreaterThan(abs(LiveOutline.signedArea(LiveOutlineSummary.points(read.shown ?? []))), 0.4, "t \(read.t): the spread is shown")
            XCTAssertNil(read.part)
        }
        XCTAssertEqual(LiveOutlineReplay.run(once), once)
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
