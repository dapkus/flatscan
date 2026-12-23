import Foundation
import XCTest
@testable import FlattenKit

/// Outlines that went wrong on real mail: a sheet with a band of colour along one side
/// (a booklet's spine), a small sheet lying on a larger dark thing, and a small sheet on a
/// table whose grain runs another way. Each scene is drawn here; none is a capture.
final class OutlineRealMailTests: XCTestCase {
    private typealias RGB = (Float, Float, Float)
    private let desk: RGB = (150, 110, 70)

    /// A picture at one pixel a millimetre; `colour(x, y)` gives each pixel.
    private func picture(w: Int = 420, h: Int = 360, noise: Float = 3, colour: (Int, Int) -> RGB) -> RectifiedPhoto {
        var rgb = [Float](repeating: 0, count: w * h * 3)
        var rng = SeededRNG(seed: 11)
        for y in 0..<h {
            for x in 0..<w {
                let c = colour(x, y)
                let n = Float(rng.uniform() - 0.5) * noise
                let i = (y * w + x) * 3
                rgb[i] = c.0 + n; rgb[i + 1] = c.1 + n; rgb[i + 2] = c.2 + n
            }
        }
        // The middle of the view is pixel (210, 180).
        return RectifiedPhoto(width: w, height: h, pixelsPerMeter: 1000, x0: -0.21, y0: -0.18,
                              origin: Vec3(0, 0, 0), ex: Vec3(1, 0, 0), ey: Vec3(0, 1, 0), normal: Vec3(0, 0, -1),
                              eye: Vec3(0, 0, -0.4), rgb: rgb, valid: [Bool](repeating: true, count: w * h))
    }
    private func heights(w: Int = 420, h: Int = 360, _ height: (Int, Int) -> Double) -> HeightMap {
        let cell = 4, nx = w / cell + 1, ny = h / cell + 1
        var mean = [Float](repeating: 0, count: nx * ny)
        for j in 0..<ny { for i in 0..<nx { mean[j * nx + i] = Float(height(i * cell + cell / 2, j * cell + cell / 2)) } }
        return HeightMap(cell: cell, nx: nx, ny: ny, mean: mean, smooth: mean, px: [], py: [], above: [])
    }
    private func miss(_ found: [Vec2], _ want: [Vec2]) -> Double {
        want.map { p in found.map { hypot($0.x - p.x, $0.y - p.y) }.min()! }.max()!
    }
    private func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Vec2] {
        [Vec2(x0, y0), Vec2(x1, y0), Vec2(x1, y1), Vec2(x0, y1)]
    }

    /// A white cover with a dark blue band down one side, lying flat: the white part alone
    /// has the cleaner rim, but the band is part of the sheet.
    func testTheSheetCarriesOnAcrossABandOfColour() throws {
        let sheet = { (x: Int, y: Int) in x >= 100 && x < 290 && y >= 80 && y < 270 }
        let rect = picture { (x: Int, y: Int) -> RGB in
            guard sheet(x, y) else { return self.desk }
            if x < 124 { return (30, 50, 120) }                                  // the band
            if y >= 120 && y < 123 && x >= 140 && x < 270 { return (40, 40, 40) }   // a line of print
            return (236, 236, 232)
        }
        let hm = heights { (x: Int, y: Int) -> Double in sheet(x, y) ? 0.001 : 0 }
        let s = findPageOutline(rect: rect, heights: hm, options: PageEdgeOptions(), wantDebug: false)
        let page = try XCTUnwrap(s.page, "no outline: \(s.log)")
        XCTAssertLessThan(miss(page.cornersPixel, box(100, 80, 290, 270)), 4, "the band was left out: \(s.log)")

        var off = PageEdgeOptions()
        off.carriesOnPastABand = false
        let before = findPageOutline(rect: rect, heights: hm, options: off, wantDebug: false)
        let cut = try XCTUnwrap(before.page)
        XCTAssertLessThan(miss(cut.cornersPixel, box(124, 80, 290, 270)), 4, "without the rule the outline stops at the band")
    }

    /// The same white sheet with a blue card lying against its side, standing well off
    /// the table: the surface steps at the line, so the card is not part of the sheet.
    func testAThingStandingBesideTheSheetIsNotTakenIn() throws {
        let sheet = { (x: Int, y: Int) in x >= 124 && x < 290 && y >= 80 && y < 270 }
        let card = { (x: Int, y: Int) in x >= 100 && x < 124 && y >= 80 && y < 270 }
        let rect = picture { (x: Int, y: Int) -> RGB in
            if card(x, y) { return (30, 50, 120) }
            return sheet(x, y) ? (236, 236, 232) : self.desk
        }
        let hm = heights { (x: Int, y: Int) -> Double in
            if card(x, y) { return 0.012 }
            return sheet(x, y) ? 0.001 : 0
        }
        let s = findPageOutline(rect: rect, heights: hm, options: PageEdgeOptions(), wantDebug: false)
        let page = try XCTUnwrap(s.page, "no outline: \(s.log)")
        XCTAssertLessThan(miss(page.cornersPixel, box(124, 80, 290, 270)), 4, "the card was taken in: \(s.log)")
    }

    /// A light note on a dark envelope, both flat on the table: the envelope has the
    /// cleaner rim and is the larger, but the note, in the middle of the view, is the page.
    func testALightSheetOnALargerDarkThingIsThePage() throws {
        let envelope = { (x: Int, y: Int) in x >= 60 && x < 330 && y >= 110 && y < 230 }
        let note = { (x: Int, y: Int) in x >= 140 && x < 275 && y >= 148 && y < 214 }
        let rect = picture { (x: Int, y: Int) -> RGB in
            if note(x, y) {
                let printed = (x / 9 + y / 7) % 5 == 0
                let ink: RGB = (200, 120, 110), paper: RGB = (228, 205, 196)
                return printed ? ink : paper
            }
            let green: RGB = (35, 62, 48)
            return envelope(x, y) ? green : self.desk
        }
        let hm = heights { (x: Int, y: Int) -> Double in envelope(x, y) ? 0.004 : 0 }
        let s = findPageOutline(rect: rect, heights: hm, options: PageEdgeOptions(), wantDebug: false)
        let page = try XCTUnwrap(s.page, "no outline: \(s.log)")
        XCTAssertLessThan(miss(page.cornersPixel, box(140, 148, 275, 214)), 4, "not the note: \(s.log)")

        var off = PageEdgeOptions()
        off.sheetOnALargerThing = false
        let before = findPageOutline(rect: rect, heights: hm, options: off, wantDebug: false)
        let large = try XCTUnwrap(before.page)
        XCTAssertLessThan(miss(large.cornersPixel, box(60, 110, 330, 230)), 4, "without the rule the envelope is taken")
    }

    /// A dark block of print on a white page is the other way about: the page stands.
    func testABlockOfPrintOnAPageIsNotThePage() throws {
        let sheet = { (x: Int, y: Int) in x >= 60 && x < 330 && y >= 70 && y < 290 }
        let block = { (x: Int, y: Int) in x >= 140 && x < 275 && y >= 148 && y < 214 }
        let rect = picture { (x: Int, y: Int) -> RGB in
            if block(x, y) { return (35, 62, 48) }
            return sheet(x, y) ? (236, 236, 232) : self.desk
        }
        let hm = heights { (x: Int, y: Int) -> Double in sheet(x, y) ? 0.001 : 0 }
        let s = findPageOutline(rect: rect, heights: hm, options: PageEdgeOptions(), wantDebug: false)
        let page = try XCTUnwrap(s.page, "no outline: \(s.log)")
        XCTAssertLessThan(miss(page.cornersPixel, box(60, 70, 330, 290)), 4, "not the page: \(s.log)")
    }

    /// A small card square to the picture on a table whose grain runs 20° off: most of
    /// the picture's edges are the grain's, and no page lies along them.
    func testASmallSheetOnATableWithAGrainIsFound() throws {
        let card = { (x: Int, y: Int) in x >= 125 && x < 295 && y >= 120 && y < 240 }
        let c = cos(20 * Double.pi / 180), sn = sin(20 * Double.pi / 180)
        let rect = picture { (x: Int, y: Int) -> RGB in
            if card(x, y) { return (236, 236, 232) }
            // Thin dark lines along the grain, far apart.
            let d: Double = Double(x) * sn + Double(y) * c + 1000
            let dark: RGB = (70, 48, 28)
            return Int(d) % 70 < 2 ? dark : self.desk
        }
        let hm = heights { (x: Int, y: Int) -> Double in card(x, y) ? 0.001 : 0 }
        let s = findPageOutline(rect: rect, heights: hm, options: PageEdgeOptions(), wantDebug: false)
        let page = try XCTUnwrap(s.page, "no outline: \(s.log)")
        XCTAssertLessThan(miss(page.cornersPixel, box(125, 120, 295, 240)), 4, "not the card: \(s.log)")

        var off = PageEdgeOptions()
        off.triesOtherDirections = false
        // (The outlines of every edge direction are weighed too, and find the card by themselves: off as well.)
        off.without = ["pool-edges"]
        let before = findPageOutline(rect: rect, heights: hm, options: off, wantDebug: false)
        if let other = before.page {
            XCTAssertGreaterThan(miss(other.cornersPixel, box(125, 120, 295, 240)), 10, "the grain's direction alone finds the card: \(before.log)")
        }
        XCTAssertTrue(s.log.contains { $0.contains("no page along the commonest edge direction") }, "\(s.log)")
    }

    /// Something bound down its middle, lying open with one half standing 20 mm above
    /// the other at the binding: one thing, though the surface steps there.
    func testAStepDownTheMiddleDoesNotMakeTwoThings() throws {
        let sheet = { (x: Int, y: Int) in x >= 60 && x < 360 && y >= 80 && y < 280 }
        let rect = picture { (x: Int, y: Int) -> RGB in
            guard sheet(x, y) else { return self.desk }
            if x >= 209 && x < 211 { return (120, 120, 120) }                      // the binding
            if y >= 120 && y < 123 && (x - 60) % 150 >= 30 && (x - 60) % 150 < 130 { return (40, 40, 40) }
            return (236, 236, 232)
        }
        let hm = heights { (x: Int, y: Int) -> Double in
            guard sheet(x, y) else { return 0 }
            return x < 210 ? 0.010 : 0.030
        }
        let s = findPageOutline(rect: rect, heights: hm, options: PageEdgeOptions(), wantDebug: false)
        let page = try XCTUnwrap(s.page, "no outline: \(s.log)")
        XCTAssertLessThan(miss(page.cornersPixel, box(60, 80, 360, 280)), 5, "one half was left out: \(s.log)")

        var off = PageEdgeOptions()
        off.boundDownTheMiddle = false
        let before = findPageOutline(rect: rect, heights: hm, options: off, wantDebug: false)
        // Without the rule the whole outline is turned down as two things (other rules may
        // still put it together from its halves; on real books they do not).
        XCTAssertFalse(s.log.contains { $0.contains("step in height inside") }, "\(s.log)")
        XCTAssertTrue(before.log.contains { $0.contains("step in height inside") }, "\(before.log)")
    }

    /// The same step a quarter of the way across is the edge of a second thing: the
    /// outline does not take both.
    func testAStepOffTheMiddleStillMakesTwoThings() throws {
        let sheet = { (x: Int, y: Int) in x >= 60 && x < 360 && y >= 80 && y < 280 }
        let rect = picture { (x: Int, y: Int) -> RGB in
            guard sheet(x, y) else { return self.desk }
            if x >= 129 && x < 131 { return (120, 120, 120) }
            return (236, 236, 232)
        }
        let hm = heights { (x: Int, y: Int) -> Double in
            guard sheet(x, y) else { return 0 }
            return x < 130 ? 0.030 : 0.010
        }
        let s = findPageOutline(rect: rect, heights: hm, options: PageEdgeOptions(), wantDebug: false)
        if let page = s.page {
            XCTAssertGreaterThan(miss(page.cornersPixel, box(60, 80, 360, 280)), 50, "two things were taken as one: \(s.log)")
        }
    }

    /// A bowed sheet with a hand on its lower edge: the hand stands off the paper, but
    /// steps in one small patch divide nothing.
    func testAHandOnTheEdgeDoesNotLoseThePage() throws {
        let sheet = { (x: Int, y: Int) in x >= 60 && x < 360 && y >= 80 && y < 280 }
        let hand = { (x: Int, y: Int) in x >= 190 && x < 230 && y >= 250 && y < 330 }
        let rect = picture { (x: Int, y: Int) -> RGB in
            if hand(x, y) { return (205, 160, 130) }
            return sheet(x, y) ? (236, 236, 232) : self.desk
        }
        let hm = heights { (x: Int, y: Int) -> Double in
            if hand(x, y) { return 0.060 }
            guard sheet(x, y) else { return 0 }
            let u = Double(x - 210) / 150
            return 0.002 + 0.030 * u * u
        }
        let s = findPageOutline(rect: rect, heights: hm, options: PageEdgeOptions(), wantDebug: false)
        let page = try XCTUnwrap(s.page, "no outline: \(s.log)")
        XCTAssertLessThan(miss(page.cornersPixel, box(60, 80, 360, 280)), 6, "the page was not found whole: \(s.log)")
    }
}
