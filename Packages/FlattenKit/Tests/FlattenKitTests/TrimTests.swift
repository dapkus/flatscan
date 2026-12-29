import XCTest
@testable import FlattenKit

/// The trim of the flattened picture: it follows the paper's edge where a side is not
/// straight, never cuts print that runs to the edge, and makes the picture a named
/// paper's exact size.
final class TrimTests: XCTestCase {
    private let ppm = 150 / 0.0254
    private let wood: (UInt8, UInt8, UInt8) = (150, 105, 60)
    private let paper: (UInt8, UInt8, UInt8) = (235, 235, 232)

    private func mm(_ v: Double) -> Int { Int((v * ppm / 1000).rounded()) }

    /// A wooden table with a sheet on it. The sheet's box is (x0, y0, x1, y1) in pixels;
    /// right of `kinkX` its top edge lies `kink` pixels lower (a kink at a crease).
    private func scene(width: Int, height: Int, box: (Int, Int, Int, Int), kinkX: Int, kink: Int,
                       band: (UInt8, UInt8, UInt8)? = nil, bandWidth: Int = 0) -> RGB8Image {
        var im = RGB8Image(width: width, height: height, fill: wood)
        var seed: UInt64 = 7
        func noise() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % 9) - 4 }
        for y in 0..<height {
            for x in 0..<width {
                let top = box.1 + (x >= kinkX ? kink : 0)
                let inPage = x >= box.0 && x < box.2 && y >= top && y < box.3
                var c = inPage ? paper : wood
                if inPage, let b = band, x < box.0 + bandWidth { c = b }
                let n = noise()
                im.setPixel(x, y, (UInt8(max(0, min(255, Int(c.0) + n))), UInt8(max(0, min(255, Int(c.1) + n))),
                                   UInt8(max(0, min(255, Int(c.2) + n)))))
            }
        }
        return im
    }

    private func isWood(_ c: (UInt8, UInt8, UInt8)) -> Bool {
        abs(Int(c.0) - 150) < 25 && abs(Int(c.1) - 105) < 25 && abs(Int(c.2) - 60) < 25
    }

    func testTrimFollowsASideThatKinksAtACrease() throws {
        let m = mm(10)
        let w = mm(120) + 2 * m, h = mm(90) + 2 * m
        let box = (m, m, w - m, h - m)
        let kink = mm(2.5)
        let image = scene(width: w, height: h, box: box, kinkX: w / 2, kink: kink)
        // The outline: straight, its top side half-way between the two levels.
        let top = Double(box.1) + Double(kink) / 2
        let quad = [Vec2(Double(box.0), top), Vec2(Double(box.2), top), Vec2(Double(box.2), Double(box.3)), Vec2(Double(box.0), Double(box.3))]

        func leftover(follow: Bool) throws -> (wood: Int, lost: Int) {
            var o = TrimOptions()
            if !follow { o.minValidShare = 2 }
            var im = image
            let trim = try XCTUnwrap(findPageTrim(im, page: quad, pixelsPerMeter: ppm, options: o))
            _ = paintOutside(&im, trim: trim)
            var woodLeft = 0, lost = 0
            for y in 0..<h {
                for x in 0..<w {
                    let c = im.pixel(x, y)
                    if isWood(c) { woodLeft += 1 }
                    let t = box.1 + (x >= w / 2 ? kink : 0)
                    // Paper more than half a millimetre inside its true edge must stay.
                    let e = mm(0.6)
                    if x >= box.0 + e, x < box.2 - e, y >= t + e, y < box.3 - e, abs(x - w / 2) > mm(4), c == (255, 255, 255) { lost += 1 }
                }
            }
            return (woodLeft, lost)
        }
        let straight = try leftover(follow: false)
        let followed = try leftover(follow: true)
        // Straight sides leave the sliver of table above the lower half (and cut the
        // upper half's paper); following the edge leaves next to none of either.
        XCTAssertGreaterThan(straight.wood, mm(50) * mm(1), "the straight trim should leave table: \(straight)")
        XCTAssertLessThan(followed.wood, mm(8) * mm(1), "table left: \(followed)")
        XCTAssertEqual(followed.lost, 0, "paper painted over")
        XCTAssertGreaterThan(straight.lost, 0)
    }

    func testPrintThatRunsToTheEdgeIsKept() throws {
        // Room for the outline (set outside the paper below) and the reach beyond it.
        let m = mm(13)
        let w = mm(120) + 2 * m, h = mm(90) + 2 * m
        let box = (m, m, w - m, h - m)
        let band: (UInt8, UInt8, UInt8) = (30, 60, 140)
        let bandWidth = mm(15)
        var im = scene(width: w, height: h, box: box, kinkX: w, kink: 0, band: band, bandWidth: bandWidth)
        // The outline sits a millimetre and a half outside the paper on the band's side.
        let off = Double(mm(1.5))
        let quad = [Vec2(Double(box.0) - off, Double(box.1)), Vec2(Double(box.2), Double(box.1)),
                    Vec2(Double(box.2), Double(box.3)), Vec2(Double(box.0) - off, Double(box.3))]
        let trim = try XCTUnwrap(findPageTrim(im, page: quad, pixelsPerMeter: ppm))
        _ = paintOutside(&im, trim: trim)
        var kept = 0, total = 0, woodLeft = 0
        for y in (box.1 + mm(1))..<(box.3 - mm(1)) {
            for x in 0..<(box.0 + bandWidth) {
                let c = im.pixel(x, y)
                if isWood(c) { woodLeft += 1 }
                guard x >= box.0 + mm(0.6) else { continue }
                total += 1
                if abs(Int(c.2) - 140) < 25 && Int(c.0) < 70 { kept += 1 }
            }
        }
        XCTAssertEqual(kept, total, "the band was cut")
        XCTAssertLessThan(woodLeft, (box.3 - box.1) * 2, "table left beside the band")
    }

    func testAPageAmongOtherThingsKeepsItsStraightSides() throws {
        // No one plain surface outside: stripes of several colours. Nothing is followed.
        let m = mm(10)
        let w = mm(120) + 2 * m, h = mm(90) + 2 * m
        var im = RGB8Image(width: w, height: h)
        let colours: [(UInt8, UInt8, UInt8)] = [(200, 40, 40), (40, 160, 60), (240, 220, 60), (60, 60, 200), (120, 120, 120)]
        for y in 0..<h {
            for x in 0..<w {
                let inPage = x >= m && x < w - m && y >= m && y < h - m
                im.setPixel(x, y, inPage ? paper : colours[((x / mm(7)) + (y / mm(5))) % colours.count])
            }
        }
        let quad = [Vec2(Double(m) + 3, Double(m) + 3), Vec2(Double(w - m) - 3, Double(m) + 3),
                    Vec2(Double(w - m) - 3, Double(h - m) - 3), Vec2(Double(m) + 3, Double(h - m) - 3)]
        let trim = try XCTUnwrap(findPageTrim(im, page: quad, pixelsPerMeter: ppm))
        for s in trim.sides { XCTAssertEqual(s.offsets.max(), 0); XCTAssertEqual(s.offsets.min(), 0) }
    }

    func testASkewedPageIsMadeATrueRectangle() throws {
        // A Letter page whose unfolded outline came out a little off square: the right
        // side 4% longer than the left, the top leaning. A ruled line runs across it.
        let margin = 0.012
        let q = [Vec2(0, 0.004), Vec2(0.2794, -0.002), Vec2(0.2794, 0.2159 + 0.0026), Vec2(0, 0.2159 - 0.002)]
        let w = Int(((0.2794 + 2 * margin) * ppm).rounded()), h = Int(((0.2159 + 2 * margin) * ppm).rounded())
        func make() -> (RGB8Image, FlattenLayout) {
            var im = RGB8Image(width: w, height: h, fill: wood)
            let layout = FlattenLayout(bounds: FlatBounds(sMin: -margin, sMax: 0.2794 + margin, tMin: -margin, tMax: 0.2159 + margin),
                                       pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: w, height: h)
            // The line from a third of the way down the left side to a third down the right.
            let a = Vec2(q[0].x + (q[3].x - q[0].x) / 3, q[0].y + (q[3].y - q[0].y) / 3)
            let b = Vec2(q[1].x + (q[2].x - q[1].x) / 3, q[1].y + (q[2].y - q[1].y) / 3)
            for y in 0..<h {
                for x in 0..<w {
                    let f = layout.flat(x: Double(x), y: Double(y))
                    var inside = true
                    for k in 0..<4 {
                        let c = q[k], d = q[(k + 1) % 4]
                        if (d.x - c.x) * (f.t - c.y) - (d.y - c.y) * (f.s - c.x) < 0 { inside = false }
                    }
                    guard inside else { continue }
                    let lineT = a.y + (b.y - a.y) * (f.s - a.x) / (b.x - a.x)
                    im.setPixel(x, y, abs(f.t - lineT) < 0.0006 && f.s > 0.01 && f.s < 0.27 ? (20, 20, 20) : paper)
                }
            }
            return (im, layout)
        }
        var (image, layout) = make()
        let done = finishPagePicture(&image, layout: &layout, corners: q, creaseS: [],
                                     trimOptions: TrimOptions(), shading: nil,
                                     paper: (short: 0.2159, long: 0.2794))
        let sq = try XCTUnwrap(done.squared)
        XCTAssertEqual(sq.angle, 1.5, accuracy: 0.6)
        XCTAssertEqual(sq.sides, 4, accuracy: 1)
        XCTAssertEqual(image.width, 1650)
        XCTAssertEqual(Double(image.height), 1275, accuracy: 3)
        // Paper reaches all four corners of the picture: none is table or painted white.
        func isPaper(_ c: (UInt8, UInt8, UInt8)) -> Bool { abs(Int(c.0) - 235) < 8 && abs(Int(c.2) - 232) < 8 }
        for (x, y) in [(5, 5), (1644, 5), (1644, 1269), (5, 1269)] {
            XCTAssertTrue(isPaper(image.pixel(x, y)), "corner (\(x), \(y)) is \(image.pixel(x, y))")
        }
        // The layout follows the warp: the sheet's corners are the picture's.
        let c0 = layout.pixel(s: q[0].x, t: q[0].y), c2 = layout.pixel(s: q[2].x, t: q[2].y)
        XCTAssertEqual(c0.x, -0.5, accuracy: 3); XCTAssertEqual(c0.y, -0.5, accuracy: 3)
        XCTAssertEqual(c2.x, 1649.5, accuracy: 3); XCTAssertEqual(c2.y, 1274.5, accuracy: 3)
        let back = layout.flat(x: c2.x, y: c2.y)
        XCTAssertEqual(back.s, q[2].x, accuracy: 1e-6); XCTAssertEqual(back.t, q[2].y, accuracy: 1e-6)
        // The ruled line is still straight, and now level: a third of the way down.
        func lineY(_ x: Int) -> Double {
            var sum = 0.0, n = 0.0
            for y in 0..<image.height where image.pixel(x, y).0 < 120 { sum += Double(y); n += 1 }
            return n > 0 ? sum / n : -1
        }
        let l = lineY(200), m = lineY(825), r = lineY(1450)
        XCTAssertGreaterThan(l, 0)
        XCTAssertEqual(m, (l + r) / 2, accuracy: 1.0, "the line bent")
        XCTAssertEqual(l, r, accuracy: 3, "the line is not level")
        XCTAssertEqual(m, 1275 / 3, accuracy: 6)

        // Switched off, the page keeps its skew: a corner of the picture is not paper.
        var (plain, l2) = make()
        let off = finishPagePicture(&plain, layout: &l2, corners: q, creaseS: [],
                                    trimOptions: TrimOptions(), shading: nil,
                                    paper: (short: 0.2159, long: 0.2794), square: false)
        XCTAssertNil(off.squared)
        XCTAssertNil(l2.warp)
        // What lies outside the skewed page is given the paper's own colour, flat: a
        // corner of the picture has none of the paper's grain.
        func grain(_ x: Int, _ y: Int) -> Int {
            var lo = 255, hi = 0
            for yy in (y - 3)...(y + 3) { for xx in (x - 3)...(x + 3) { let v = Int(plain.pixel(xx, yy).1); lo = min(lo, v); hi = max(hi, v) } }
            return hi - lo
        }
        let flatCorners = [(5, 5), (plain.width - 6, 5), (plain.width - 6, plain.height - 6), (5, plain.height - 6)]
            .filter { grain($0.0, $0.1) == 0 }.count
        XCTAssertGreaterThan(flatCorners, 0)
    }

    /// A strip of paper (a till receipt) torn off at a slant: three sides are a rectangle's, the fourth is a ragged
    /// tear `slant` across the strip's width. Rules are printed square across it. Returns the finished picture's
    /// report, its layout, and how far each rule's two ends are apart along the strip, in pixels.
    private func tornStrip(slant: Double, paper size: (short: Double, long: Double)? = nil) throws
        -> (done: PageFinish, layout: FlattenLayout, image: RGB8Image, ruleLean: [Double]) {
        let length = 0.170, wide = 0.080, margin = 0.020
        let rules = [0.030, 0.090, 0.135, 0.150]
        func end(_ t: Double) -> Double {
            // The tear: a slant, with teeth of 0.8 mm every 6 mm.
            let tooth = abs((t / 0.006).truncatingRemainder(dividingBy: 1) - 0.5) * 2
            return length - slant + slant * t / wide + 0.0008 * (tooth - 0.5)
        }
        let q = [Vec2(0, 0), Vec2(length - slant, 0), Vec2(length, wide), Vec2(0, wide)]
        let w = Int(((length + 2 * margin) * ppm).rounded()), h = Int(((wide + 2 * margin) * ppm).rounded())
        var image = RGB8Image(width: w, height: h, fill: wood)
        var layout = FlattenLayout(bounds: FlatBounds(sMin: -margin, sMax: length + margin, tMin: -margin, tMax: wide + margin),
                                   pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                let f = layout.flat(x: Double(x), y: Double(y))
                guard f.s >= 0, f.t >= 0, f.t <= wide, f.s <= end(f.t) else { continue }
                let ruled = f.t > 0.008 && f.t < wide - 0.008 && rules.contains { abs(f.s - $0) < 0.0004 }
                image.setPixel(x, y, ruled ? (20, 20, 20) : paper)
            }
        }
        let done = finishPagePicture(&image, layout: &layout, corners: q, creaseS: [],
                                     trimOptions: TrimOptions(), shading: nil, paper: size,
                                     straighten: EdgeStraightenOptions())
        // Each rule where it crosses the picture a little inside either long side.
        var lean: [Double] = []
        for s in rules {
            var ends: [Double] = []
            for t in [0.014, wide - 0.014] {
                let at = layout.pixel(s: s, t: t)
                let y = Int(at.y.rounded())
                var sum = 0.0, n = 0.0
                for x in max(0, Int(at.x) - 40)...min(image.width - 1, Int(at.x) + 40) where image.pixel(x, y).0 < 120 { sum += Double(x); n += 1 }
                ends.append(try XCTUnwrap(n > 0 ? sum / n : nil, "the rule at \(s) is not in the picture"))
            }
            lean.append(ends[1] - ends[0])
        }
        return (done, layout, image, lean)
    }

    /// Scan 20261229-000011, a till receipt torn off at a slant: the tear was taken for the fourth side of a
    /// rectangle, 8.7 degrees off, and squaring the page by it turned the print toward the tear, by more the nearer
    /// (the page "like an open book"). A tear is not a side of the rectangle: the print must come out as square to
    /// the strip as it was printed, and no paper may be cut.
    func testATornEndDoesNotTurnThePrint() throws {
        // 12 mm of slant across 80 mm is 8.5 degrees.
        let r = try tornStrip(slant: 0.012)
        XCTAssertNotNil(r.done.squared, "the strip was not squared at all")
        XCTAssertEqual(r.done.sidesNotOfTheRectangle.filter { $0 }.count, 1)
        // Half a millimetre over the 52 mm between the two places is half a degree.
        for (k, lean) in r.ruleLean.enumerated() {
            XCTAssertLessThan(abs(lean), 0.0005 * ppm, "rule \(k) leans \(lean / ppm * 1000) mm across the strip")
        }
        // The tip of the tear is in the picture.
        let tip = r.layout.pixel(s: 0.1695, t: 0.079)
        XCTAssertTrue(tip.x > 0 && tip.x < Double(r.image.width) - 1 && tip.y > 0 && tip.y < Double(r.image.height) - 1,
                      "the tip of the tear was cut off: \(tip)")
        // The blank beside the tear is the tear's, and is not counted as a page cut short.
        // (The strip runs along x, its torn end at the picture's right. This paper is the paint's own colour, so the
        // paint is not read from the picture here.)
        XCTAssertEqual(r.done.pictureSidesNotOfTheRectangle, [false, false, false, true])
        let paint = EdgePaintReport(share: 0.08, sides: [0, 0.002, 0.008, 0.07])
        XCTAssertEqual(paint.leavingOut(r.done.pictureSidesNotOfTheRectangle).share, 0.01, accuracy: 1e-9)
        XCTAssertEqual(paint.leavingOut([]).share, 0.08)
    }

    /// A sheet the size of a common paper has all four of its sides: none was torn off, and a side that leans is the
    /// unrolling's fault. It is squared by all four, as before.
    func testASheetOfAPapersSizeKeepsItsFourSides() throws {
        let r = try tornStrip(slant: 0.012, paper: (short: 0.080, long: 0.164))
        let sq = try XCTUnwrap(r.done.squared)
        XCTAssertEqual(sq.angle, 8.5, accuracy: 0.7)
        XCTAssertFalse(r.done.sidesNotOfTheRectangle.contains(true))
        XCTAssertFalse(r.done.pictureSidesNotOfTheRectangle.contains(true))
    }

    /// The other side of it: an end that is off by what the unrolling leaves (1.4 degrees here, 2 mm across the
    /// strip) is still a side of the rectangle, and the page is squared by all four.
    func testAnEndALittleOffSquareIsStillSquared() throws {
        let r = try tornStrip(slant: 0.002)
        let sq = try XCTUnwrap(r.done.squared)
        XCTAssertEqual(sq.angle, 1.4, accuracy: 0.5)
        XCTAssertFalse(r.done.sidesNotOfTheRectangle.contains(true))
        // Squared by its end, the last rule turns with it a little: that is what squaring does.
        XCTAssertLessThan(abs(r.ruleLean[0]), 0.0005 * ppm)
    }

    /// A corner that curls up shows in the flattened picture as paper bowing out past the
    /// outline's straight side. It carries print, so it must stay in the picture.
    func testACurledCornerWithPrintIsKept() throws {
        let pw = 0.2794, ph = 0.2159, margin = 0.035
        let w = Int(((pw + 2 * margin) * ppm).rounded()), h = Int(((ph + 2 * margin) * ppm).rounded())
        let x0 = Int((margin * ppm).rounded()), y0 = x0
        let x1 = x0 + Int((pw * ppm).rounded()), y1 = y0 + Int((ph * ppm).rounded())
        var image = scene(width: w, height: h, box: (x0, y0, x1, y1), kinkX: w, kink: 0)
        // The bulge: past the left side, growing from nothing at mid-height to 20 mm at
        // the bottom corner.
        let yMid = (y0 + y1) / 2
        func bulge(_ y: Int) -> Int { y < yMid || y >= y1 ? 0 : mm(20) * (y - yMid) / (y1 - yMid) }
        for y in yMid..<y1 { for x in (x0 - bulge(y))..<x0 { image.setPixel(x, y, paper) } }
        // Print on it: short dark bars, as words are.
        var ink = 0
        var y = yMid + mm(30)
        while y + mm(2) < y1 - mm(3) {
            let left = x0 - bulge(y) + mm(3)
            for yy in y..<(y + mm(1.5)) { for x in left..<(x0 - mm(1)) where (x / mm(4)) % 2 == 0 { image.setPixel(x, yy, (25, 25, 25)); ink += 1 } }
            y += mm(5)
        }
        XCTAssertGreaterThan(ink, 2000)
        var layout = FlattenLayout(bounds: FlatBounds(sMin: -margin, sMax: pw + margin, tMin: -margin, tMax: ph + margin),
                                   pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: w, height: h)
        let corners = [Vec2(0, 0), Vec2(pw, 0), Vec2(pw, ph), Vec2(0, ph)]
        let done = finishPagePicture(&image, layout: &layout, corners: corners, creaseS: [],
                                     trimOptions: TrimOptions(), shading: nil,
                                     paper: (short: 0.2159, long: 0.2794))
        XCTAssertEqual(done.overhangSides, 1)
        XCTAssertEqual(done.overhangMost, 0.020, accuracy: 0.004)
        // The page itself keeps the paper's size; the picture is wider by the bulge.
        XCTAssertEqual(Double(image.height), 1275, accuracy: 3)
        XCTAssertEqual(Double(image.width), 1650 + 0.020 * ppm, accuracy: 0.004 * ppm)
        var dark = 0, woodLeft = 0
        for y in 0..<image.height {
            for x in 0..<image.width {
                let c = image.pixel(x, y)
                if Int(c.0) < 90 && Int(c.1) < 90 && Int(c.2) < 90 { dark += 1 }
                if isWood(c) { woodLeft += 1 }
            }
        }
        XCTAssertGreaterThan(Double(dark), 0.9 * Double(ink), "print on the curled corner was cut")
        XCTAssertLessThan(woodLeft, 2 * (image.width + image.height), "table was let in")

        // Switched off, the corner is cut as before (the test would not see a fix otherwise).
        var o = TrimOptions(); o.followOverhang = false
        var again = scene(width: w, height: h, box: (x0, y0, x1, y1), kinkX: w, kink: 0)
        for y in yMid..<y1 { for x in (x0 - bulge(y))..<x0 { again.setPixel(x, y, paper) } }
        var l2 = FlattenLayout(bounds: FlatBounds(sMin: -margin, sMax: pw + margin, tMin: -margin, tMax: ph + margin),
                               pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: w, height: h)
        let off = finishPagePicture(&again, layout: &l2, corners: corners, creaseS: [],
                                    trimOptions: o, shading: nil, paper: (short: 0.2159, long: 0.2794))
        XCTAssertEqual(off.overhangSides, 0)
        XCTAssertEqual(again.width, 1650)
    }

    /// A light page of 100 × 80 mm on a dark table, 6 pixels a millimetre, with something past its right side: at
    /// each height `y`, millimetres down the page, it stands `out(y)` millimetres out, in the given colour. Gives the most
    /// of it that the trim keeps as the page running on, millimetres.
    private func overhangKept(_ colour: (UInt8, UInt8, UInt8), out: (Double) -> Double) throws -> Double {
        let page: (UInt8, UInt8, UInt8) = (225, 228, 235), table: (UInt8, UInt8, UInt8) = (40, 44, 50)
        var image = RGB8Image(width: 1080, height: 960, fill: table)
        for y in 240..<720 {
            for x in 240..<840 { image.setPixel(x, y, page) }
            let far = 840 + Int(6 * out(Double(y - 240) / 6))
            for x in 840..<max(840, far) { image.setPixel(x, y, colour) }
        }
        let quad = [Vec2(240, 240), Vec2(840, 240), Vec2(840, 720), Vec2(240, 720)]
        let trim = try XCTUnwrap(findPageTrim(image, page: quad, pixelsPerMeter: 6000))
        return trim.sides.flatMap { s in zip(s.overhang, s.offsets).map { ($0 - $1) / 6 } }.max() ?? 0
    }

    /// A card printed to its rim, on a dark glossy table with a band of glare beside one side: the glare is as
    /// bright as the print and is not the table's colour, but it is another colour than the card's.
    func testATableInAnotherLightIsNotPaperRunningOn() throws {
        XCTAssertEqual(try overhangKept((135, 140, 148)) { $0 < 30 ? 30 : 0 }, 0, "the glare was kept as paper")
        // In the card's own colour the same band, leaving the side by degrees, is the card.
        XCTAssertEqual(try overhangKept((225, 228, 235)) { max(0, 20 - $0 / 2) }, 20, accuracy: 2)
    }

    /// Something light that lies at a corner of the page and stands far out at once: not the page's colour, so not the page.
    func testAGreyThingAtACornerIsNotFollowed() throws {
        XCTAssertEqual(try overhangKept((150, 152, 158)) { $0 > 70 ? 30 : 0 }, 0)
    }

    /// Another sheet of the same paper beside the page begins at once; the page bowing out leaves its side by degrees.
    func testAnotherSheetBesideThePageIsNotFollowed() throws {
        let paper: (UInt8, UInt8, UInt8) = (225, 228, 235)
        XCTAssertEqual(try overhangKept(paper) { $0 > 25 && $0 < 60 ? 25 : 0 }, 0)
        XCTAssertEqual(try overhangKept(paper) { max(0, 15 - abs($0 - 40) / 2) }, 15, accuracy: 2)
    }

    /// The two measures are one score: each may be half-way to its limit, not both beyond it together.
    func testColourAndAbruptnessAreOneScore() {
        func runsOn(_ levels: Double, _ meters: Double) -> Bool { OverhangEvidence(colourStep: levels, leavesAt: meters).sheetRunsOn }
        XCTAssertTrue(runsOn(12, 0))
        XCTAssertTrue(runsOn(0, 0.005))
        XCTAssertFalse(runsOn(12, 0.005))
        XCTAssertTrue(runsOn(8, 0.004))
        XCTAssertFalse(runsOn(27, 0))
        XCTAssertFalse(runsOn(0, 0.010))
    }

    func testPictureIsMadeThePapersExactSize() throws {
        // A Letter page that measured 3% big, lying wide, with table round it.
        let pw = 0.2794 * 1.03, ph = 0.2159 * 1.03, margin = 0.010
        let w = Int(((pw + 2 * margin) * ppm).rounded()), h = Int(((ph + 2 * margin) * ppm).rounded())
        let x0 = Int((margin * ppm).rounded()), y0 = x0
        let x1 = x0 + Int((pw * ppm).rounded()), y1 = y0 + Int((ph * ppm).rounded())
        var image = scene(width: w, height: h, box: (x0, y0, x1, y1), kinkX: w, kink: 0)
        var layout = FlattenLayout(bounds: FlatBounds(sMin: -margin, sMax: pw + margin, tMin: -margin, tMax: ph + margin),
                                   pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: w, height: h)
        let corners = [Vec2(0, 0), Vec2(pw, 0), Vec2(pw, ph), Vec2(0, ph)]
        let done = finishPagePicture(&image, layout: &layout, corners: corners, creaseS: [],
                                     trimOptions: TrimOptions(), shading: nil,
                                     paper: (short: 0.2159, long: 0.2794))
        XCTAssertEqual(image.width, 1650)
        XCTAssertEqual(Double(image.height), 1275, accuracy: 3)
        XCTAssertEqual(layout.width, 1650)
        XCTAssertEqual(layout.height, 1275)
        let f = try XCTUnwrap(done.scale)
        XCTAssertEqual(f.x, 1 / 1.03, accuracy: 0.004)
        XCTAssertEqual(f.y, 1 / 1.03, accuracy: 0.004)
        // The layout still says where the sheet's corners are in the picture, and back.
        let a = layout.pixel(s: 0, t: 0), b = layout.pixel(s: pw, t: ph)
        XCTAssertEqual(a.x, -0.5, accuracy: 2.5); XCTAssertEqual(a.y, -0.5, accuracy: 2.5)
        XCTAssertEqual(b.x, 1649.5, accuracy: 2.5); XCTAssertEqual(b.y, 1274.5, accuracy: 2.5)
        let back = layout.flat(x: b.x, y: b.y)
        XCTAssertEqual(back.s, pw, accuracy: 1e-9); XCTAssertEqual(back.t, ph, accuracy: 1e-9)
        // No table in it.
        var woodLeft = 0
        for y in 0..<image.height { for x in 0..<image.width where isWood(image.pixel(x, y)) { woodLeft += 1 } }
        XCTAssertLessThan(woodLeft, 2 * (image.width + image.height))

        // Without a paper named, the picture is the page as measured.
        var again = scene(width: w, height: h, box: (x0, y0, x1, y1), kinkX: w, kink: 0)
        var l2 = FlattenLayout(bounds: FlatBounds(sMin: -margin, sMax: pw + margin, tMin: -margin, tMax: ph + margin),
                               pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: w, height: h)
        let plain = finishPagePicture(&again, layout: &l2, corners: corners, creaseS: [],
                                      trimOptions: TrimOptions(), shading: nil, paper: nil)
        XCTAssertNil(plain.scale)
        XCTAssertEqual(Double(again.width), pw * ppm, accuracy: 6)
        XCTAssertEqual(Double(again.height), ph * ppm, accuracy: 6)
    }

    func testFlattenedPageIsExactLetter() throws {
        var cfg = SyntheticConfig()
        cfg.sheet = .letter(foldAnglesDeg: [])
        cfg.scene = .desk()
        cfg.tiltDeg = 12; cfg.distance = 0.40; cfg.seed = 1
        cfg.frameCount = 6; cfg.noiseSigma = 0.003
        cfg.stillWidth = 1008; cfg.stillHeight = 756
        let cap = makeSyntheticCapture(cfg)
        var options = FlattenOptions()
        options.dpi = 100
        let maps = cap.depthMaps
        let r = try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), stillIndex: 0,
                                   options: options, depth: { maps[$0.index] })
        let s = r.summary
        XCTAssertEqual(s.paperShape, "Letter")
        XCTAssertEqual([s.widthPixels, s.heightPixels].sorted(), [850, 1100])
        XCTAssertEqual([s.widthMM, s.heightMM].sorted()[0], 215.9, accuracy: 0.01)
        XCTAssertEqual([s.widthMM, s.heightMM].sorted()[1], 279.4, accuracy: 0.01)
        XCTAssertEqual(r.flattened.width, s.widthPixels)
        XCTAssertEqual(r.layout.width, s.widthPixels)
        let f = try XCTUnwrap(s.scaledToPaper)
        XCTAssertEqual(f.count, 2)
        for v in f { XCTAssertEqual(v, 1, accuracy: 0.03) }
        XCTAssertTrue(s.plainWords.contains("picture made Letter size") || s.paperSize == "Letter", s.plainWords)
        let turned = s.turnedClockwise()
        XCTAssertEqual(turned.scaledToPaper, [f[1], f[0]])

        options.scaleToPaper = false
        let u = try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), stillIndex: 0,
                                   options: options, depth: { maps[$0.index] })
        XCTAssertNil(u.summary.scaledToPaper)
        XCTAssertEqual(u.layout.xScale, 1)
    }
}

/// The last of the table along the trimmed edge, and what lies outside the paper.
final class TrimRimTests: XCTestCase {
    private let ppm = 150 / 0.0254
    private func mm(_ v: Double) -> Int { Int((v * ppm / 1000).rounded()) }

    /// A sheet on wood whose bottom edge sags 2 mm in the middle third, with soft edges
    /// (two pixels part table, part paper), and a line of black print 1 mm from the top.
    private func scene() -> (image: RGB8Image, quad: [Vec2], box: (Int, Int, Int, Int)) {
        let m = mm(10), w = mm(120) + 2 * m, h = mm(90) + 2 * m
        let box = (m, m, w - m, h - m)
        var im = RGB8Image(width: w, height: h, fill: (150, 105, 60))
        for y in 0..<h {
            for x in 0..<w {
                let sag = x > w / 3 && x < 2 * w / 3 ? mm(2) : 0
                // How far inside the page, pixels (negative outside).
                let inside = Double(min(x - box.0, box.2 - 1 - x, y - box.1, box.3 - sag - 1 - y))
                let f = max(0, min(1, (inside + 1.5) / 3))
                var c = (150 + (235 - 150) * f, 105 + (235 - 105) * f, 60 + (232 - 60) * f)
                if y >= box.1 + mm(1), y < box.1 + mm(2), x > box.0 + mm(10), x < box.2 - mm(10) { c = (30, 30, 30) }
                im.setPixel(x, y, (UInt8(c.0), UInt8(c.1), UInt8(c.2)))
            }
        }
        let q = [Vec2(Double(box.0), Double(box.1)), Vec2(Double(box.2), Double(box.1)),
                 Vec2(Double(box.2), Double(box.3)), Vec2(Double(box.0), Double(box.3))]
        return (im, q, box)
    }

    private func tableLike(_ c: (UInt8, UInt8, UInt8)) -> Bool {
        Int(c.0) - Int(c.2) > 25 && Int(c.0) < 225
    }

    func testNoTableIsLeftAlongTheEdgeAndPrintStays() throws {
        let s = scene()
        var im = s.image
        let trim = try XCTUnwrap(findPageTrim(im, page: s.quad, pixelsPerMeter: ppm))
        var plain = im
        _ = paintOutside(&plain, trim: trim)
        cleanRim(&im, trim: trim, pixelsPerMeter: ppm)
        _ = paintOutside(&im, trim: trim, fill: (235, 235, 232))
        func count(_ p: RGB8Image) -> Int {
            var n = 0
            for y in 0..<p.height { for x in 0..<p.width where tableLike(p.pixel(x, y)) { n += 1 } }
            return n
        }
        XCTAssertGreaterThan(count(plain), 20)   // the soft edge leaves a rim without it
        XCTAssertEqual(count(im), 0)
        // The line of print a millimetre from the edge is whole.
        var ink = 0
        for y in (s.box.1 + mm(1))..<(s.box.1 + mm(2)) {
            for x in (s.box.0 + mm(10) + 1)..<(s.box.2 - mm(10)) where im.pixel(x, y).0 < 60 { ink += 1 }
        }
        XCTAssertEqual(ink, (mm(2) - mm(1)) * (s.box.2 - s.box.0 - 2 * mm(10) - 1))
    }

    func testOutsideThePaperTakesThePapersWhite() throws {
        let s = scene()
        var im = s.image
        let margin = Double(mm(10)) / ppm
        var layout = FlattenLayout(bounds: FlatBounds(sMin: -margin, sMax: Double(im.width) / ppm - margin,
                                                      tMin: -margin, tMax: Double(im.height) / ppm - margin),
                                   pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: im.width, height: im.height)
        let corners = s.quad.map { Vec2($0.x / ppm - margin, $0.y / ppm - margin) }
        _ = finishPagePicture(&im, layout: &layout, corners: corners, creaseS: [], trimOptions: TrimOptions(),
                              shading: nil, paper: nil, square: false)
        // Under the sag the picture holds no paper: it is the paper's colour, not white or wood.
        let c = im.pixel(im.width / 2, im.height - 2)
        XCTAssertEqual(Double(c.0), 235, accuracy: 6)
        XCTAssertEqual(Double(c.2), 232, accuracy: 6)
    }
}
