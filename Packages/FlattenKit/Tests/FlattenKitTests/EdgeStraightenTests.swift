import XCTest
@testable import FlattenKit

/// The straightening of the flattened page's sides: a wavy trimmed edge is moved onto
/// the picture's straight side, print further in than the shift's reach is not touched,
/// and a page the photo does not hold whole is left alone.
final class EdgeStraightenTests: XCTestCase {
    private let ppm = 150 / 0.0254
    private let wood: (UInt8, UInt8, UInt8) = (150, 105, 60)
    private let paper: (UInt8, UInt8, UInt8) = (235, 235, 232)
    private let grey: (UInt8, UInt8, UInt8) = (112, 112, 112)
    private let pw = 0.2794, ph = 0.2159, margin = 0.012

    /// A Letter sheet on a wooden table whose top edge waves by a millimetre either way
    /// (what a crumpled page's unfolding leaves). A ruled line runs across it 30 mm
    /// down. With `photoEndsBelow` the photo stops at the sheet's bottom side: beyond it
    /// the picture holds the colour of what no photo covers.
    private func wavyPage(photoEndsBelow: Bool = false) -> (RGB8Image, FlattenLayout, [Vec2]) {
        let w = Int(((pw + 2 * margin) * ppm).rounded()), h = Int(((ph + 2 * margin) * ppm).rounded())
        var im = RGB8Image(width: w, height: h, fill: wood)
        let layout = FlattenLayout(bounds: FlatBounds(sMin: -margin, sMax: pw + margin, tMin: -margin, tMax: ph + margin),
                                   pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                let f = layout.flat(x: Double(x), y: Double(y))
                if photoEndsBelow, f.t > ph { im.setPixel(x, y, grey); continue }
                let top = 0.001 * sin(2 * Double.pi * f.s / 0.08)
                guard f.s >= 0, f.s <= pw, f.t >= top, f.t <= ph else { continue }
                im.setPixel(x, y, abs(f.t - 0.030) < 0.0006 && f.s > 0.01 && f.s < 0.27 ? (20, 20, 20) : paper)
            }
        }
        return (im, layout, [Vec2(0, 0), Vec2(pw, 0), Vec2(pw, ph), Vec2(0, ph)])
    }

    private func finish(_ page: (RGB8Image, FlattenLayout, [Vec2]), straighten: EdgeStraightenOptions?) -> (RGB8Image, PageFinish) {
        var image = page.0, layout = page.1
        // The shift alone: the trim's own straight pieces off, and white painted outside
        // the paper so that the gaps show.
        var to = TrimOptions()
        to.straighten = false
        to.paperFill = false
        let done = finishPagePicture(&image, layout: &layout, corners: page.2, creaseS: [], follow: true,
                                     trimOptions: to, whiteOutside: true, shading: nil,
                                     paper: (short: 0.2159, long: 0.2794), straighten: straighten, background: grey)
        return (image, done)
    }

    /// Pixels painted white (no paper) in the strip just inside the picture's top side.
    private func whiteAlongTop(_ image: RGB8Image) -> Int {
        var n = 0
        for y in 0..<12 {
            for x in 100..<(image.width - 100) {
                let c = image.pixel(x, y)
                if c.0 > 250, c.1 > 250, c.2 > 250 { n += 1 }
            }
        }
        return n
    }

    func testItIsOnByDefaultAndCanBeTurnedOff() {
        XCTAssertTrue(FlattenOptions().straightenEdges)
        let (_, done) = finish(wavyPage(), straighten: nil)
        XCTAssertNil(done.straightened)
        XCTAssertNotNil(done.squared)
    }

    func testAWavySideIsMadeStraightAndPrintFurtherInIsNotMoved() throws {
        let page = wavyPage()
        let (plain, _) = finish(page, straighten: nil)
        // The fine wander alone: nothing further in than its reach moves.
        var fineOnly = EdgeStraightenOptions()
        fineOnly.broadMaxMove = 0
        let (straight, done) = finish(page, straighten: fineOnly)
        XCTAssertEqual(straight.width, plain.width)
        XCTAssertEqual(straight.height, plain.height)
        let r = try XCTUnwrap(done.straightened)
        XCTAssertTrue(r.applied, r.why)
        XCTAssertGreaterThanOrEqual(r.sides, 1)
        XCTAssertGreaterThan(r.wanderMM, 0.5)
        XCTAssertLessThan(r.leftMM, r.wanderMM / 2)
        XCTAssertLessThanOrEqual(r.peakMoveMM, 2.5 + 1e-6)
        // The gaps the wave left along the top side are filled with the page's own paper.
        let before = whiteAlongTop(plain), after = whiteAlongTop(straight)
        XCTAssertGreaterThan(before, 2000, "the test page's top side does not wave")
        XCTAssertLessThan(after, before / 4)
        // Further in than the shift reaches, the two pictures are the same pixel for
        // pixel: the ruled line 30 mm down has not moved.
        let inset = Int((0.016 * ppm).rounded())
        var differ = 0
        for y in inset..<(plain.height - inset) {
            for x in inset..<(plain.width - inset) where plain.pixel(x, y) != straight.pixel(x, y) { differ += 1 }
        }
        XCTAssertEqual(differ, 0)
        var ink = 0
        for y in inset..<(plain.height - inset) where straight.pixel(plain.width / 2, y).0 < 120 { ink += 1 }
        XCTAssertGreaterThan(ink, 3, "the ruled line is not in the part compared")
        // Nothing is made up: no pixel is darker than the paper where only paper was.
        for y in 0..<12 {
            for x in 100..<(straight.width - 100) {
                XCTAssertGreaterThan(Int(straight.pixel(x, y).0), 200, "(\(x), \(y)) is \(straight.pixel(x, y))")
            }
        }
        // With the broad wander carried in too (the default), the ruled line 30 mm down,
        // straight to begin with, stays straight (this wave is too fine to reach it; what
        // reaches it is the side's place as a whole, which moves the line as one) and
        // moves by well under a millimetre.
        let (full, fullDone) = finish(page, straighten: EdgeStraightenOptions())
        XCTAssertTrue(try XCTUnwrap(fullDone.straightened).applied)
        XCTAssertLessThan(whiteAlongTop(full), before / 4)
        func lineRow(_ im: RGB8Image, _ x: Int) -> Double {
            var sum = 0.0, wsum = 0.0
            for y in inset..<(im.height / 2) {
                let d = max(0, 200 - Double(im.pixel(x, y).0))
                sum += d * Double(y); wsum += d
            }
            return wsum > 0 ? sum / wsum : -1
        }
        let xs = Array(stride(from: Int(0.03 * ppm), to: Int(0.25 * ppm), by: 37))
        let was = xs.map { lineRow(plain, $0) }, now = xs.map { lineRow(full, $0) }
        let wander = { (rows: [Double]) in wanderAboutLine(xs.map(Double.init), rows).most }
        XCTAssertLessThanOrEqual(wander(now), wander(was) + 0.3)
        for (a, b) in zip(was, now) { XCTAssertEqual(a, b, accuracy: 0.0006 * ppm) }
    }

    /// An edge bowed by a few millimetres over the whole side is the paper's shape gone
    /// wrong over that span: the shift is carried well into the page and fades as a
    /// smooth field does, and the most it moves is the two limits together.
    func testABroadBowIsCarriedIntoThePage() {
        var o = EdgeStraightenOptions()
        o.broadMaxMove = 0.004
        let mm = ppm / 1000
        let length = 0.216 * ppm
        var wander: [(along: Double, depth: Double)] = []
        for j in 0...216 {
            let u = Double(j) * 0.001
            wander.append((u * ppm, 0.003 * sin(Double.pi * u / 0.216) * ppm))
        }
        let table = makeEdgeShiftTable(wander: wander, length: length, pixelsPerMeter: ppm, options: o)
        // The edge comes (almost) all the way: 3 mm is within the limits.
        XCTAssertEqual(table.shift(along: 108 * mm, depth: 0), 3 * mm, accuracy: 0.15 * mm)
        // 20 mm in, a print line along the side is still moved by a good part of it,
        // smoothly; past the broad reach by nothing.
        let at20 = table.shift(along: 108 * mm, depth: 20 * mm)
        XCTAssertGreaterThan(at20, 0.4 * mm)
        XCTAssertLessThan(at20, 2 * mm)
        XCTAssertEqual(table.shift(along: 108 * mm, depth: 60 * mm), 0)
        var fine = o
        fine.broadMaxMove = 0
        let old = makeEdgeShiftTable(wander: wander, length: length, pixelsPerMeter: ppm, options: fine)
        XCTAssertEqual(old.shift(along: 108 * mm, depth: 0), 2.5 * mm, accuracy: 0.05 * mm)
        XCTAssertEqual(old.shift(along: 108 * mm, depth: 20 * mm), 0)
        // A bow of 9 mm: no more than both limits together.
        let deep = wander.map { ($0.along, $0.depth * 3) }
        let capped = makeEdgeShiftTable(wander: deep, length: length, pixelsPerMeter: ppm, options: o)
        XCTAssertLessThanOrEqual(capped.shift(along: 108 * mm, depth: 0), (2.5 + 4) * mm + 1e-6)
        // Never folds, all the way in.
        for t in [table, capped] {
            for a in stride(from: 0.0, through: 216.0, by: 4) {
                var last = -Double.infinity
                for d in stride(from: 0.0, through: 60.0, by: 0.25) {
                    let from = d * mm + t.shift(along: a * mm, depth: d * mm)
                    XCTAssertGreaterThan(from, last, "folds at \(a) mm along, \(d) mm in")
                    last = from
                }
            }
        }
    }

    /// One speck of table or print at the edge no longer freezes the whole side: the
    /// side is moved, and across the held stretch the shift is carried from either side
    /// of it rather than held at nothing (which would bend the side there).
    func testASpeckIsCarriedAcrossNotHeld() throws {
        let m = Int((0.012 * ppm).rounded())
        let w = Int((0.2 * ppm).rounded()) + 2 * m, h = Int((0.15 * ppm).rounded()) + 2 * m
        let quad = [Vec2(Double(m), Double(m)), Vec2(Double(w - m), Double(m)),
                    Vec2(Double(w - m), Double(h - m)), Vec2(Double(m), Double(h - m))]
        let im = RGB8Image(width: w, height: h, fill: paper)
        var o = TrimOptions(); o.minValidShare = 2
        var trim = try XCTUnwrap(findPageTrim(im, page: quad, pixelsPerMeter: ppm, options: o))
        let n = trim.sides[0].offsets.count
        // The top side bows 2 mm into the page.
        trim.sides[0].offsets = (0..<n).map { -0.002 * ppm * sin(Double.pi * Double($0) / Double(n - 1)) }
        trim.sides[0].found = n
        var inside = trim.sides.map { [Bool](repeating: false, count: $0.offsets.count) }
        inside[0][n / 2] = true
        let identity = [1.0, 0, 0, 0, 1, 0, 0, 0, 1]
        let plan = planEdgeStraightening(trim: trim, toPicture: identity, corners: quad, pixelsPerMeter: ppm,
                                         tableInside: inside, options: EdgeStraightenOptions())
        XCTAssertTrue(plan.report.applied, plan.report.why)
        XCTAssertEqual(plan.report.heldStations, 2 * EdgeStraightenOptions().holdAround + 1)
        let field = try XCTUnwrap(plan.field)
        let mm = ppm / 1000
        // Mid-side, under the speck: moved as its neighbours are.
        let mid = field.topTable.shift(along: 100 * mm, depth: 0)
        let beside = field.topTable.shift(along: 90 * mm, depth: 0)
        XCTAssertGreaterThan(mid, 1.6 * mm)
        XCTAssertEqual(mid, beside, accuracy: 0.15 * mm)
        XCTAssertGreaterThan(plan.report.sideStraightMM[0], 1.0)
        XCTAssertLessThan(plan.report.sideStraightLeftMM[0], 0.3)
    }

    /// Print running along a side a little way in decides how far in the side's broad
    /// wander is carried: a rule that bows with the edge is straightened with it; a rule
    /// that is straight while the edge bows is left straight.
    func testPrintAlongTheSideHoldsTheShiftToIt() throws {
        let m = Int((0.012 * ppm).rounded())
        let w = Int((0.2 * ppm).rounded()) + 2 * m, h = Int((0.15 * ppm).rounded()) + 2 * m
        let quad = [Vec2(Double(m), Double(m)), Vec2(Double(w - m), Double(m)),
                    Vec2(Double(w - m), Double(h - m)), Vec2(Double(m), Double(h - m))]
        func bow(_ x: Int) -> Double { 0.003 * ppm * sin(Double.pi * Double(x - m) / Double(w - 2 * m)) }
        func run(follow: Double, at depth: Double = 0.012, broad: Bool = true) throws -> EdgeStraightenReport {
            var im = RGB8Image(width: w, height: h, fill: paper)
            for x in m..<(w - m) {
                let y0 = Double(m) + depth * ppm + follow * bow(x)
                for y in Int(y0 - 2)...Int(y0 + 2) { im.setPixel(x, y, (30, 30, 30)) }
            }
            var o = TrimOptions(); o.minValidShare = 2
            var trim = try XCTUnwrap(findPageTrim(im, page: quad, pixelsPerMeter: ppm, options: o))
            let side = trim.sides[0]
            trim.sides[0].offsets = (0..<side.offsets.count).map { j in
                -bow(Int((side.a.x + side.d.x * Double(j) * side.spacing).rounded()))
            }
            trim.sides[0].found = side.offsets.count
            let identity = [1.0, 0, 0, 0, 1, 0, 0, 0, 1]
            var so = EdgeStraightenOptions()
            if broad { so.broadMaxMove = 0.004 }
            return planEdgeStraightening(trim: trim, toPicture: identity, corners: quad, pixelsPerMeter: ppm,
                                         image: im, options: so).report
        }
        let follows = try run(follow: 0.8)
        XCTAssertTrue(follows.applied, follows.why)
        XCTAssertEqual(follows.printSides, 1)
        XCTAssertEqual(follows.printShortened + follows.printHeld, 0)
        XCTAssertLessThan(follows.printLeftMM, follows.printMM * 0.7)
        let straight = try run(follow: 0)
        XCTAssertEqual(straight.printSides, 1)
        XCTAssertEqual(straight.printShortened + straight.printHeld, 1)
        XCTAssertLessThanOrEqual(straight.printLeftMM, straight.printMM + 0.03)
        // The fine part alone (the default): a straight rule 6 mm in, where it still
        // reaches, holds the side; one 20 mm in is out of its way.
        let near = try run(follow: 0, at: 0.006, broad: false)
        XCTAssertEqual(near.printHeld, 1)
        XCTAssertFalse(near.applied)
        let far = try run(follow: 0, at: 0.02, broad: false)
        XCTAssertTrue(far.applied, far.why)
        XCTAssertEqual(far.printHeld, 0)
    }

    /// A darker band along the whole side just inside the edge (the paper's own rim, or
    /// its shadow on the table) moves with the edge as one and holds nothing; the same
    /// darkness at one place only still holds that place.
    func testABandAlongTheWholeSideHoldsNothing() throws {
        let m = Int((0.012 * ppm).rounded())
        let w = Int((0.2 * ppm).rounded()) + 2 * m, h = Int((0.15 * ppm).rounded()) + 2 * m
        var im = RGB8Image(width: w, height: h, fill: wood)
        let band = Int((0.001 * ppm).rounded())
        let blot = (Int((0.1 * ppm).rounded()) + m)..<(Int((0.11 * ppm).rounded()) + m)
        for y in m..<(h - m) {
            for x in m..<(w - m) {
                let shade = y < m + band || (blot.contains(x) && y > h - m - 3 * band)
                im.setPixel(x, y, shade ? (150, 150, 148) : paper)
            }
        }
        let quad = [Vec2(Double(m), Double(m)), Vec2(Double(w - m), Double(m)),
                    Vec2(Double(w - m), Double(h - m)), Vec2(Double(m), Double(h - m))]
        var o = TrimOptions(); o.minValidShare = 2
        let trim = try XCTUnwrap(findPageTrim(im, page: quad, pixelsPerMeter: ppm, options: o))
        let so = EdgeStraightenOptions()
        let strict = notPaperInsideEdge(im, trim: trim, look: so.tableLook * ppm, pixelsPerMeter: ppm)
        let banded = notPaperInsideEdge(im, trim: trim, look: so.tableLook * ppm, rim: so.rim * ppm, pixelsPerMeter: ppm)
        XCTAssertGreaterThan(strict[0].filter { $0 }.count, strict[0].count / 2)
        XCTAssertEqual(banded[0].filter { $0 }.count, 0)
        // The blot 3 mm deep on the bottom side is held either way.
        XCTAssertGreaterThan(banded[2].filter { $0 }.count, 6)
    }

    func testAPageThePhotoDoesNotHoldWholeIsLeftAlone() throws {
        let page = wavyPage(photoEndsBelow: true)
        let (plain, _) = finish(page, straighten: nil)
        let (same, done) = finish(page, straighten: EdgeStraightenOptions())
        let r = try XCTUnwrap(done.straightened)
        XCTAssertFalse(r.applied)
        XCTAssertTrue(r.why.contains("photo"), r.why)
        XCTAssertEqual(same, plain)
    }

    /// Table left just inside the trimmed edge (a notch the trim did not follow) is seen,
    /// and that stretch of the side is not moved: moving it would spread the table along
    /// the side. The rest of the page is measured and moved as before.
    func testTableJustInsideTheEdgeHoldsThatStretch() throws {
        let m = Int((0.012 * ppm).rounded())
        let w = Int((0.2 * ppm).rounded()) + 2 * m, h = Int((0.15 * ppm).rounded()) + 2 * m
        var im = RGB8Image(width: w, height: h, fill: wood)
        let notch = (Int((0.05 * ppm).rounded()) + m)..<(Int((0.07 * ppm).rounded()) + m)
        for y in m..<(h - m) {
            for x in m..<(w - m) {
                let inNotch = notch.contains(x) && y < m + Int((0.002 * ppm).rounded())
                // Print a millimetre inside the bottom edge, under the notch.
                let mark = notch.contains(x) && abs(y - (h - m - Int((0.001 * ppm).rounded()))) <= 2
                im.setPixel(x, y, inNotch ? wood : (mark ? (20, 20, 20) : paper))
            }
        }
        let quad = [Vec2(Double(m), Double(m)), Vec2(Double(w - m), Double(m)),
                    Vec2(Double(w - m), Double(h - m)), Vec2(Double(m), Double(h - m))]
        // The outline's straight sides, as when the trim sees no clear edge.
        var o = TrimOptions(); o.minValidShare = 2
        var trim = try XCTUnwrap(findPageTrim(im, page: quad, pixelsPerMeter: ppm, options: o))
        let inside = notPaperInsideEdge(im, trim: trim, look: 0.003 * ppm, pixelsPerMeter: ppm)
        let top = trim.sides[0]
        for (j, held) in inside[0].enumerated() {
            let x = top.a.x + top.d.x * Double(j) * top.spacing
            if x > Double(notch.lowerBound + 3), x < Double(notch.upperBound - 3) { XCTAssertTrue(held, "station at x \(x)") }
            if x < Double(notch.lowerBound - 10) || x > Double(notch.upperBound + 10) { XCTAssertFalse(held, "station at x \(x)") }
        }
        // Print running to the edge holds its stretch too.
        let bottom = trim.sides[2]
        for (j, held) in inside[2].enumerated() {
            let x = bottom.a.x + bottom.d.x * Double(j) * bottom.spacing
            if x > Double(notch.lowerBound + 3), x < Double(notch.upperBound - 3) { XCTAssertTrue(held, "bottom at x \(x)") }
        }
        // Nothing on a side with no table inside, away from its ends (there the next
        // side's edge is read).
        let right = inside[1]
        XCTAssertFalse(right[(right.count / 20)..<(right.count - right.count / 20)].contains(true))
        // A top side that waves by a millimetre: moved, unless table holds all of it.
        let n = top.offsets.count
        trim.sides[0].offsets = (0..<n).map { -0.001 * ppm * (1 + sin(Double($0) * 0.3)) / 2 }
        trim.sides[0].found = n
        let identity = [1.0, 0, 0, 0, 1, 0, 0, 0, 1]
        let free = planEdgeStraightening(trim: trim, toPicture: identity, corners: quad, pixelsPerMeter: ppm,
                                         options: EdgeStraightenOptions())
        var all = inside
        all[0] = [Bool](repeating: true, count: n)
        let held = planEdgeStraightening(trim: trim, toPicture: identity, corners: quad, pixelsPerMeter: ppm,
                                         tableInside: all, options: EdgeStraightenOptions())
        XCTAssertGreaterThan(free.report.sides, held.report.sides)
        XCTAssertEqual(free.report.outlineMM, held.report.outlineMM, accuracy: 1e-9)
        XCTAssertEqual(held.report.outlineLeftMM, held.report.outlineMM, accuracy: 1e-9)
        XCTAssertGreaterThan(held.report.heldStations, n / 2)
    }

    func testTheShiftIsLimitedFadesOutAndNeverFolds() {
        var o = EdgeStraightenOptions()
        o.broadMaxMove = 0
        // An edge that bows 6 mm into the page over 100 mm of a 250 mm side.
        let length = 0.25 * ppm
        var wander: [(along: Double, depth: Double)] = []
        for j in 0...250 {
            let u = Double(j) * 0.001
            let bow = u > 0.05 && u < 0.15 ? 0.006 * sin(Double.pi * (u - 0.05) / 0.1) : 0
            wander.append((u * ppm, bow * ppm))
        }
        let table = makeEdgeShiftTable(wander: wander, length: length, pixelsPerMeter: ppm, options: o)
        XCTAssertGreaterThan(table.cols, 200)
        let mm = ppm / 1000
        // At the edge: the limit, not the whole bow; none where the edge was straight.
        XCTAssertEqual(table.shift(along: 100 * mm, depth: 0), 2.5 * mm, accuracy: 0.05 * mm)
        XCTAssertEqual(table.shift(along: 220 * mm, depth: 0), 0, accuracy: 0.01 * mm)
        // Gone by the reach, and half-way there it is well under the edge's.
        XCTAssertEqual(table.shift(along: 100 * mm, depth: 14 * mm), 0)
        XCTAssertLessThan(table.shift(along: 100 * mm, depth: 6 * mm), 1.5 * mm)
        XCTAssertGreaterThan(table.shift(along: 100 * mm, depth: 6 * mm), 0.8 * mm)
        // Where a pixel is read from moves inwards with depth, everywhere along the side.
        for a in stride(from: 0.0, through: 250.0, by: 5) {
            var last = -Double.infinity
            for d in stride(from: 0.0, through: 16.0, by: 0.25) {
                let from = d * mm + table.shift(along: a * mm, depth: d * mm)
                XCTAssertGreaterThan(from, last, "folds at \(a) mm along, \(d) mm in")
                last = from
            }
        }
    }

    /// The whole pipeline on a synthetic Letter page: with the option on the picture is
    /// still the paper's size, and away from the sides it is the same picture.
    func testFlattenedPageKeepsItsSizeAndItsMiddle() throws {
        var cfg = SyntheticConfig()
        cfg.sheet = .letter(foldAnglesDeg: [])
        cfg.scene = .desk()
        cfg.tiltDeg = 12; cfg.distance = 0.40; cfg.seed = 1
        cfg.frameCount = 6; cfg.noiseSigma = 0.003
        cfg.stillWidth = 1008; cfg.stillHeight = 756
        let cap = makeSyntheticCapture(cfg)
        var options = FlattenOptions()
        options.dpi = 100
        options.polishLines = false
        options.straightenEdges = false
        let maps = cap.depthMaps
        let off = try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), stillIndex: 0,
                                     options: options, depth: { maps[$0.index] })
        XCTAssertNil(off.summary.edgeStraighten)
        options.straightenEdges = true
        let on = try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), stillIndex: 0,
                                    options: options, depth: { maps[$0.index] })
        let r = try XCTUnwrap(on.summary.edgeStraighten)
        XCTAssertLessThanOrEqual(r.peakMoveMM, 2.5 + 4 + 1e-6)
        XCTAssertEqual([on.summary.widthPixels, on.summary.heightPixels].sorted(), [850, 1100])
        XCTAssertEqual(on.flattened.width, off.flattened.width)
        XCTAssertEqual(on.flattened.height, off.flattened.height)
        XCTAssertEqual(on.layout, off.layout)
        let inset = Int((0.056 * 100 / 0.0254).rounded())
        var differ = 0
        for y in inset..<(off.flattened.height - inset) {
            for x in inset..<(off.flattened.width - inset) where off.flattened.pixel(x, y) != on.flattened.pixel(x, y) { differ += 1 }
        }
        XCTAssertEqual(differ, 0)
        // The summary still reads back.
        let data = try JSONEncoder().encode(on.summary)
        XCTAssertEqual(try JSONDecoder().decode(FlattenSummary.self, from: data).edgeStraighten, r)
    }
}
