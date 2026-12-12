import Foundation
import XCTest
import FlattenKit

/// Finding the page's edges: the photo and the depth map together give the page as a
/// quadrilateral, the fold fit uses the depth points inside it only, and the pictures are
/// cropped to it. Scenes are synthetic: a page on a wooden desk, and a page standing off
/// a notice board with other sheets around and partly behind it.
final class PageEdgeTests: XCTestCase {
    private func config(folds: [Double], scene: SyntheticScene?, tilt: Double, distance: Double = 0.42,
                        seed: UInt64 = 1) -> SyntheticConfig {
        var cfg = SyntheticConfig()
        cfg.sheet = .letter(foldAnglesDeg: folds)
        cfg.scene = scene
        cfg.tiltDeg = tilt; cfg.distance = distance; cfg.seed = seed
        cfg.frameCount = 6; cfg.noiseSigma = 0.003
        cfg.stillWidth = 1008; cfg.stillHeight = 756
        return cfg
    }

    private func flatten(_ cap: SyntheticCapture, _ adjust: (inout FlattenOptions) -> Void = { _ in }) throws -> FlattenResult {
        var options = FlattenOptions()
        options.dpi = 100
        adjust(&options)
        let maps = cap.depthMaps
        return try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), stillIndex: 0,
                                  options: options, depth: { maps[$0.index] })
    }

    /// Distance from each true corner to the nearest corner found, millimetres of paper.
    private func cornerErrorsMM(_ cap: SyntheticCapture, _ s: FlattenSummary,
                                file: StaticString = #filePath, line: UInt = #line) throws -> [Double] {
        let truth = try XCTUnwrap(cap.trueCornersInStill, file: file, line: line)
        let found = try XCTUnwrap(s.pageCorners, "no page corners", file: file, line: line)
        XCTAssertEqual(found.count, 4, file: file, line: line)
        let mmPerPixel = try XCTUnwrap(cap.stillMetersPerPixel) * 1000
        var taken = Set<Int>()
        var out: [Double] = []
        for t in truth {
            var best = Double.infinity, which = -1
            for (i, f) in found.enumerated() where !taken.contains(i) {
                let d = ((f[0] - t.x) * (f[0] - t.x) + (f[1] - t.y) * (f[1] - t.y)).squareRoot()
                if d < best { best = d; which = i }
            }
            taken.insert(which)
            out.append(best * mmPerPixel)
        }
        return out
    }

    /// The page found, at its true corners and true size, with the folds the sheet has.
    private func assertPageFound(_ cap: SyntheticCapture, _ r: FlattenResult, name: String,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let s = r.summary
        print("\(name): \(s.plainWords)")
        XCTAssertEqual(s.pageFound, true, file: file, line: line)
        XCTAssertFalse(s.warnings.contains { $0.contains("edges were not found") }, file: file, line: line)
        let errors = try cornerErrorsMM(cap, s, file: file, line: line)
        print("\(name): corners off by \(errors.map { String(format: "%.1f", $0) }) mm; confidence \(s.pageConfidence ?? -1)")
        XCTAssertLessThan(errors.max() ?? 99, 3.0, "corner error, mm", file: file, line: line)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(s.pageConfidence), 0.5, file: file, line: line)
        // Size: Letter, long side across the creases.
        let sides = [try XCTUnwrap(s.pageWidthMM), try XCTUnwrap(s.pageHeightMM)].sorted()
        XCTAssertEqual(sides[0], 215.9, accuracy: 2.5, file: file, line: line)
        XCTAssertEqual(sides[1], 279.4, accuracy: 2.5, file: file, line: line)
        // The pictures are the page and a small margin.
        XCTAssertEqual([s.widthMM, s.heightMM].max() ?? 0, 279.4 + 8, accuracy: 5, file: file, line: line)
        XCTAssertEqual([s.widthMM, s.heightMM].min() ?? 0, 215.9 + 8, accuracy: 5, file: file, line: line)
        // The folds are the sheet's own, measured from the page's edge.
        let spec = cap.sheet.spec
        XCTAssertEqual(s.panelCount, spec.foldAnglesDeg.count + 1, file: file, line: line)
        guard s.creases.count == spec.foldAnglesDeg.count else { return }
        let foundAngles = s.creases.map { abs($0.foldAngleDeg) }.sorted()
        let trueAngles = spec.foldAnglesDeg.map { abs($0) }.sorted()
        for (a, b) in zip(foundAngles, trueAngles) { XCTAssertEqual(a, b, accuracy: 1.5, file: file, line: line) }
        // Positions count from one end of the page or the other.
        let positions = s.creases.map { $0.positionMM }.sorted()
        let fromStart = spec.creasePositions.map { $0 * 1000 }.sorted()
        let fromEnd = spec.creasePositions.map { (spec.length - $0) * 1000 }.sorted()
        let offStart = zip(positions, fromStart).map { abs($0 - $1) }.max() ?? 0
        let offEnd = zip(positions, fromEnd).map { abs($0 - $1) }.max() ?? 0
        XCTAssertLessThan(min(offStart, offEnd), 3.0, "crease positions \(positions)", file: file, line: line)
        // The outline to draw has the corners and a point where each crease crosses a side.
        XCTAssertEqual(s.pageOutline?.count, 4 + 2 * spec.foldAnglesDeg.count, file: file, line: line)
    }

    func testFlatPageOnADeskIsOutlined() throws {
        let cap = makeSyntheticCapture(config(folds: [], scene: .desk(), tilt: 12, distance: 0.40))
        let r = try flatten(cap) { $0.wantEdgeDebug = true }
        try assertPageFound(cap, r, name: "desk, flat")
        XCTAssertEqual(r.summary.paperSize, "Letter")
        XCTAssertTrue(r.summary.plainWords.contains("page edges found"), r.summary.plainWords)
        XCTAssertTrue(r.summary.plainWords.contains("(Letter)"), r.summary.plainWords)
        XCTAssertTrue(r.summary.warnings.isEmpty, "\(r.summary.warnings)")
        XCTAssertNotNil(r.edgeDebug)
        XCTAssertFalse(r.edgeLog.isEmpty)
        XCTAssertNotNil(r.summary.timings.edges)

        // Without edge finding the same capture takes in the desk: that is what the
        // outline is for.
        let whole = try flatten(cap) { $0.findEdges = false }
        XCTAssertNil(whole.summary.pageFound)
        XCTAssertNil(whole.summary.pageCorners)
        XCTAssertTrue(whole.summary.notes.contains { $0.contains("depth alone") })
        XCTAssertGreaterThan(whole.summary.widthMM, 400)
        XCTAssertNil(whole.edgeDebug)

        // A rectangle given by hand is taken as the page; the edges are not looked for.
        let boxed = try flatten(cap) { $0.analysis.roi = PixelRect(x: 88, y: 60, width: 80, height: 70) }
        XCTAssertNil(boxed.summary.pageFound)
        XCTAssertFalse(boxed.summary.warnings.contains { $0.contains("edges were not found") })
        XCTAssertLessThan(boxed.summary.widthMM, 300)
    }

    func testFoldedPagesOnADeskAreOutlinedAndTheFoldsAreThePagesOwn() throws {
        // One fold, and a letter in thirds: seen from straight above the page's plane the
        // outline is a rectangle whatever the folds.
        let one = makeSyntheticCapture(config(folds: [20], scene: .desk(), tilt: 20, seed: 8))
        try assertPageFound(one, try flatten(one), name: "desk, one fold")

        let thirds = makeSyntheticCapture(config(folds: [25, -25], scene: .desk(), tilt: 15))
        let r = try flatten(thirds)
        try assertPageFound(thirds, r, name: "desk, thirds")
        XCTAssertLessThan(r.summary.creases[0].foldAngleDeg * r.summary.creases[1].foldAngleDeg, 0, "one valley, one mountain")
        XCTAssertEqual(r.summary.residualRmsMM, 3.0 / 6.0.squareRoot(), accuracy: 0.6)

        // On depth alone the desk is part of the "page" and the folds come out wrong.
        let whole = try flatten(thirds) { $0.findEdges = false }
        let wrong = whole.summary.creases.map { abs($0.foldAngleDeg) }
        print("desk, thirds, depth alone: \(whole.summary.plainWords)")
        XCTAssertFalse(wrong.count == 2 && wrong.allSatisfy { abs($0 - 25) < 3 }, "the desk should spoil the fit: \(wrong)")
    }

    func testThreeFoldsOnADesk() throws {
        let cap = makeSyntheticCapture(config(folds: [20, -30, 20], scene: .desk(), tilt: 10, distance: 0.44, seed: 9))
        try assertPageFound(cap, try flatten(cap), name: "desk, three folds")
    }

    /// A page with one side a few millimetres inside the rim of the photo is still
    /// outlined at its true corners. (This passes with or without the rule that what is
    /// off the photo is not held against a side; that rule is checked on the real capture
    /// trifold-arkit-20261211-201413 in the private captures repository.)
    func testPageWithASideAtTheRimOfThePhoto() throws {
        var cfg = config(folds: [], scene: .desk(), tilt: 5, distance: 0.33)
        cfg.rollDeg = 1
        cfg.cx = 960 - 321        // the page's left side a few millimetres inside the frame
        let cap = makeSyntheticCapture(cfg)
        let truth = try XCTUnwrap(cap.trueCornersInStill)
        let nearest = truth.map { $0.x }.min() ?? 0
        XCTAssertGreaterThan(nearest, 2, "the page must be whole in the photo")
        XCTAssertLessThan(nearest, 20, "the page's side must be near the rim, pixels")
        let r = try flatten(cap)
        try assertPageFound(cap, r, name: "desk, side at the rim")
    }

    func testPageOnACrowdedBoardIsOutlined() throws {
        // Twelve other sheets on the board, some partly behind the page.
        let flat = makeSyntheticCapture(config(folds: [], scene: .board(), tilt: 10))
        try assertPageFound(flat, try flatten(flat), name: "board, flat")

        let one = makeSyntheticCapture(config(folds: [12], scene: .board(), tilt: 14))
        try assertPageFound(one, try flatten(one), name: "board, one fold")

        let three = makeSyntheticCapture(config(folds: [15, -20, 15], scene: .board(), tilt: 12, seed: 3))
        try assertPageFound(three, try flatten(three), name: "board, three folds")
    }

    func testPageStandingWellOffTheBoard() throws {
        var scene = SyntheticScene.board()
        scene.standoff = 0.015
        let cap = makeSyntheticCapture(config(folds: [-15], scene: scene, tilt: 10, seed: 7))
        try assertPageFound(cap, try flatten(cap), name: "board, 15 mm off")
    }

    func testTrifoldWithNothingBehindItIsOutlined() throws {
        // The scene of the lean-path test: no desk, no depth beyond the sheet, a grid
        // printed to the very edge. A grid line must not be taken for the page's end.
        var cfg = config(folds: [30, -30], scene: nil, tilt: 18, distance: 0.35, seed: 71)
        cfg.frameCount = 8
        let cap = makeSyntheticCapture(cfg)
        try assertPageFound(cap, try flatten(cap), name: "thirds, nothing behind")
    }

    func testPageOnADeskWithoutTracking() throws {
        // As AVFoundation records: one depth map, no pose anywhere.
        var cfg = config(folds: [20], scene: .desk(), tilt: 14, seed: 5)
        cfg.frameCount = 1; cfg.noiseSigma = 0.0015
        let cap = makeSyntheticCapture(cfg)
        var m = cap.manifest
        m.source = "avfoundation"
        for i in m.depthFrames.indices { m.depthFrames[i].cameraToWorld = nil; m.depthFrames[i].trackingState = "none" }
        for i in m.stills.indices { m.stills[i].cameraToWorld = nil }
        var options = FlattenOptions()
        options.dpi = 100
        let maps = cap.depthMaps
        let r = try flattenCapture(manifest: m, still: try XCTUnwrap(cap.still), options: options, depth: { maps[$0.index] })
        XCTAssertEqual(r.summary.poseMode, .singleFrame)
        XCTAssertFalse(r.summary.stillPoseTracked)
        try assertPageFound(cap, r, name: "desk, no tracking")
    }

    func testNoPageFallsBackWithAWarning() throws {
        // A bare desk with two things off to the sides, and a board of other sheets with
        // none in the middle of the view worth the name: no outline is trusted, the whole
        // depth region is used as before, and the warning says so.
        var desk = SyntheticScene.desk()
        desk.pagePresent = false
        var board = SyntheticScene.board()
        board.pagePresent = false
        for (name, scene, seed) in [("empty desk", desk, UInt64(4)), ("empty board", board, UInt64(1))] {
            let cap = makeSyntheticCapture(config(folds: [], scene: scene, tilt: 10, seed: seed))
            let r = try flatten(cap) { $0.wantEdgeDebug = true }
            let s = r.summary
            print("\(name): \(s.plainWords)")
            XCTAssertEqual(s.pageFound, false, name)
            XCTAssertNil(s.pageCorners, name)
            XCTAssertNil(s.pageWidthMM, name)
            XCTAssertNil(s.paperSize, name)
            XCTAssertTrue(s.warnings.contains { $0.contains("edges were not found") }, "\(name): \(s.warnings)")
            XCTAssertTrue(s.plainWords.contains("page edges not found"), s.plainWords)
            XCTAssertFalse(s.notes.contains { $0.contains("depth alone") }, name)
            // Today's behaviour: everything near the plane, a large picture.
            XCTAssertGreaterThan(s.widthMM, 380, name)
            XCTAssertGreaterThan(r.flattened.width, 100)
            XCTAssertNotNil(r.edgeDebug, name)
        }
    }

    /// Direction of a line along the sheet (across the creases), degrees, as the photo
    /// shows it and as the flattened picture shows it.
    private func directions(_ cap: SyntheticCapture, _ r: FlattenResult) throws -> (photo: Double, picture: Double) {
        let a = cap.sheet.point(s: 0.05, t: 0.10), b = cap.sheet.point(s: 0.23, t: 0.10)
        let k = try XCTUnwrap(cap.stillIntrinsics), w2c = try XCTUnwrap(cap.stillTruePose).inverseRigid
        let pa = try XCTUnwrap(k.project(w2c.transformPoint(a))), pb = try XCTUnwrap(k.project(w2c.transformPoint(b)))
        let fa = r.model.unfold(a), fb = r.model.unfold(b)
        let qa = r.layout.pixel(s: fa.s, t: fa.t), qb = r.layout.pixel(s: fb.s, t: fb.t)
        let deg = 180 / Double.pi
        return (atan2(pb.y - pa.y, pb.x - pa.x) * deg, atan2(qb.y - qa.y, qb.x - qa.x) * deg)
    }
    private func turnBetween(_ a: Double, _ b: Double) -> Double {
        var d = (a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 } else if d < -180 { d += 360 }
        return abs(d)
    }

    func testPictureIsSquareToThePageWhenThePageIsFound() throws {
        // The phone held 25° askew over a folded page on a desk. The picture's sides are
        // the page's sides, the way up nearest to the photo's.
        var cfg = config(folds: [20], scene: .desk(), tilt: 12, distance: 0.46, seed: 8)
        cfg.rollDeg = 25
        let cap = makeSyntheticCapture(cfg)
        let r = try flatten(cap)
        try assertPageFound(cap, r, name: "desk, askew")
        let d = try directions(cap, r)
        print("askew, page found: the line runs at \(d.photo)° in the photo, \(d.picture)° in the picture")
        let offAxis = abs(d.picture - (d.picture / 90).rounded() * 90)
        XCTAssertLessThan(offAxis, 1.0, "the page's long side should run along the picture's rows or columns")
        XCTAssertLessThanOrEqual(turnBetween(d.photo, d.picture), 45.5, "the nearest way up to the photo's")
        XCTAssertGreaterThan(turnBetween(d.photo, d.picture), 15, "the photo was askew; the picture is not")
    }

    func testPictureKeepsThePhotosOrientationWhenNoPageIsFound() throws {
        // The same askew view with no edge finding (as when no outline is trusted): the
        // picture is turned no further than the photo is, whatever way the creases run.
        var cfg = config(folds: [30, -30], scene: nil, tilt: 6, distance: 0.40, seed: 21)
        cfg.rollDeg = 25
        let cap = makeSyntheticCapture(cfg)
        let r = try flatten(cap) { $0.findEdges = false }
        XCTAssertNil(r.summary.pageFound)
        XCTAssertEqual(r.summary.panelCount, 3)
        let d = try directions(cap, r)
        print("askew, no page: the line runs at \(d.photo)° in the photo, \(d.picture)° in the picture")
        XCTAssertLessThan(turnBetween(d.photo, d.picture), 3.0)
        // The plain picture is turned the same way.
        XCTAssertEqual(try XCTUnwrap(r.plainLayout).rotation, r.layout.rotation, accuracy: 0.05)
        XCTAssertGreaterThan(abs(r.layout.rotation), 0.2)

        // And on a desk with no page at all (edges looked for, none found).
        var desk = SyntheticScene.desk()
        desk.pagePresent = false
        var empty = config(folds: [], scene: desk, tilt: 8, seed: 4)
        empty.rollDeg = 25
        let bare = makeSyntheticCapture(empty)
        let rb = try flatten(bare)
        XCTAssertEqual(rb.summary.pageFound, false)
        let db = try directions(bare, rb)
        XCTAssertLessThan(turnBetween(db.photo, db.picture), 3.0)
    }

    func testSummaryWithAPageCodesAndTurns() throws {
        let cap = makeSyntheticCapture(config(folds: [20], scene: .desk(), tilt: 20, seed: 8))
        let s = try flatten(cap).summary
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(FlattenSummary.self, from: data), s)

        // A flatten.json written before edge finding has none of the page fields.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["pageFound", "pageWidthMM", "pageHeightMM", "pageConfidence", "paperSize", "pageCorners", "pageOutline"] {
            XCTAssertNotNil(object.removeValue(forKey: key), key)
        }
        var timings = try XCTUnwrap(object["timings"] as? [String: Any])
        XCTAssertNotNil(timings.removeValue(forKey: "edges"))
        object["timings"] = timings
        let old = try JSONDecoder().decode(FlattenSummary.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(old.pageFound)
        XCTAssertNil(old.pageCorners)
        XCTAssertNil(old.timings.edges)
        XCTAssertEqual(old.panelCount, s.panelCount)
        XCTAssertFalse(old.plainWords.contains("page edges"))

        // Turned upright: the sizes change places, the corners still start at the top left
        // of the picture as saved and still go clockwise.
        let turned = s.turnedClockwise()
        XCTAssertEqual(turned.pageWidthMM, s.pageHeightMM)
        XCTAssertEqual(turned.pageHeightMM, s.pageWidthMM)
        let c = try XCTUnwrap(s.pageCorners), t = try XCTUnwrap(turned.pageCorners)
        XCTAssertEqual(t, [c[3], c[0], c[1], c[2]])
        XCTAssertEqual(turned.pageOutline?.first, t[0])
        XCTAssertEqual(Set((turned.pageOutline ?? []).map { "\($0)" }), Set((s.pageOutline ?? []).map { "\($0)" }))
        XCTAssertEqual(turned.turnedClockwise().turnedClockwise().turnedClockwise().pageCorners, c)
    }

    func testPaperSizesAreNamedOnlyWhenClose() {
        XCTAssertEqual(nearestPaperSize(0.2794, 0.2159, tolerance: 0.004), "Letter")
        XCTAssertEqual(nearestPaperSize(0.2165, 0.2780, tolerance: 0.004), "Letter")
        XCTAssertEqual(nearestPaperSize(0.210, 0.297, tolerance: 0.004), "A4")
        XCTAssertEqual(nearestPaperSize(0.2955, 0.2112, tolerance: 0.004), "A4")
        XCTAssertNil(nearestPaperSize(0.2794, 0.2259, tolerance: 0.004))
        XCTAssertNil(nearestPaperSize(0.100, 0.100, tolerance: 0.004))
        // Half way between Letter and A4 across the short side, each is 3 mm off.
        XCTAssertNotNil(nearestPaperSize(0.213, 0.288, tolerance: 0.010))
    }
}
