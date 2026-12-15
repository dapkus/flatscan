import XCTest
@testable import FlattenKit
@testable import FlattenEval

final class TargetScoreTests: XCTestCase {
    private let dpi = 150.0
    private var mm: Double { 25.4 / dpi }

    /// The target as a picture, each point of the picture showing the page at `source(point)`
    /// (millimetres): the way to bend, shear or stretch it by a known amount.
    private func picture(source: (Vec2) -> Vec2 = { $0 }) -> RGB8Image {
        let ppm = dpi / 25.4
        let w = Int((TargetGeometry.pageWidth * ppm).rounded()), h = Int((TargetGeometry.pageHeight * ppm).rounded())
        var img = RGB8Image(width: w, height: h, fill: (240, 240, 240))
        for y in 0..<h {
            for x in 0..<w {
                var a = 0.0
                for (sx, sy) in [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)] {
                    let p = source(Vec2((Double(x) + sx) / ppm, (Double(y) + sy) / ppm))
                    a += TargetGeometry.ink(x: p.x, y: p.y, soft: 0.5 / ppm)
                }
                let v = UInt8((240 - 212 * a / 4).rounded())
                img.setPixel(x, y, (v, v, v))
            }
        }
        return img
    }

    func testGeometryMatchesThePrintedTarget() {
        XCTAssertEqual(TargetGeometry.firstX, 17.95, accuracy: 1e-9)
        XCTAssertEqual(TargetGeometry.firstY, 19.7, accuracy: 1e-9)
        XCTAssertEqual(TargetGeometry.dot(9, 12).x - TargetGeometry.dot(0, 0).x, 180, accuracy: 1e-9)
        XCTAssertEqual(TargetGeometry.dot(9, 12).y - TargetGeometry.dot(0, 0).y, 240, accuracy: 1e-9)
    }

    func testPerfectPictureScoresNearZero() throws {
        let s = try XCTUnwrap(scoreTarget(picture(), mmPerPixel: mm))
        print("SCORE perfect: \(s.plainWords)")
        XCTAssertEqual(s.dotsFound, 130)
        XCTAssertEqual(s.quarterTurns, 0)
        XCTAssertTrue(s.orientationCertain)
        XCTAssertLessThan(s.absolute.max, 0.1)
        XCTAssertLessThan(s.similarity.max, 0.1)
        XCTAssertLessThan(s.homography.max, 0.1)
        XCTAssertEqual(s.scale, 1, accuracy: 0.0005)
        XCTAssertLessThan(s.rowStraightness.rms, 0.03)
        XCTAssertLessThan(s.columnStraightness.rms, 0.03)
        XCTAssertLessThan(abs(s.spacingAcross.worstStretchPercent), 0.5)
        XCTAssertLessThan(abs(s.spacingDown.worstSqueezePercent), 0.5)
        XCTAssertEqual(s.dots.first.map { [$0.i, $0.j] }, [0, 0])
    }

    func testOrientationIsRecoveredForAllFourTurns() throws {
        var img = picture()
        for turn in 0..<4 {
            let s = try XCTUnwrap(scoreTarget(img, mmPerPixel: mm), "turn \(turn)")
            XCTAssertEqual(s.quarterTurns, turn)
            XCTAssertTrue(s.orientationCertain, "turn \(turn)")
            XCTAssertEqual(s.dotsFound, 130)
            XCTAssertLessThan(s.absolute.max, 0.1, "turn \(turn)")
            // The ringed dot is (0, 0) wherever it lies in the picture.
            let ring = try XCTUnwrap(s.dots.first { $0.i == 0 && $0.j == 0 })
            let left = ring.x < Double(img.width) / 2, top = ring.y < Double(img.height) / 2
            XCTAssertEqual([left, top], [[true, true], [false, true], [false, false], [true, false]][turn], "turn \(turn)")
            img = img.rotatedClockwise()
        }
    }

    func testASheetPrintedSmallScoresAsWellOnceItsPrintScaleIsGiven() throws {
        // The printer shrank the sheet to 95% about the page's middle; the paper and the
        // picture's scale are true.
        let mid = Vec2(TargetGeometry.pageWidth / 2, TargetGeometry.pageHeight / 2)
        let small = picture { p in Vec2(mid.x + (p.x - mid.x) / 0.95, mid.y + (p.y - mid.y) / 0.95) }
        var o = TargetScoreOptions()
        o.printScale = 0.95
        let given = try XCTUnwrap(scoreTarget(small, mmPerPixel: mm, options: o))
        let truth = try XCTUnwrap(scoreTarget(picture(), mmPerPixel: mm))
        print("SCORE print 0.95, told: \(given.plainWords)")
        XCTAssertEqual(given.dotsFound, 130)
        XCTAssertEqual(given.quarterTurns, 0)
        XCTAssertEqual(given.scale, 1, accuracy: 0.001)
        XCTAssertEqual(given.printScale, 0.95)
        XCTAssertEqual(given.sizeAgainstTrueSheet, 0.95, accuracy: 0.001)
        XCTAssertLessThan(given.absolute.max, truth.absolute.max + 0.1)
        XCTAssertLessThan(given.similarity.max, truth.similarity.max + 0.1)
        XCTAssertLessThan(given.homography.max, truth.homography.max + 0.1)
        XCTAssertLessThan(given.rowStraightness.rms, 0.04)
        XCTAssertLessThan(abs(given.spacingAcross.worstStretchPercent), 0.7)
        // Lengths are real millimetres: the dots are 19 mm apart on this sheet.
        XCTAssertEqual(given.spacingAcross.mean, 19.0, accuracy: 0.05)
        XCTAssertEqual(given.mmPerPixel, mm)

        // Not told, the same picture reads 5% too small, and the scorer says what the
        // print scale would be.
        let untold = try XCTUnwrap(scoreTarget(small, mmPerPixel: mm))
        XCTAssertEqual(untold.scale, 0.95, accuracy: 0.001)
        XCTAssertEqual(untold.sizeAgainstTrueSheet, 0.95, accuracy: 0.001)
        XCTAssertGreaterThan(untold.absolute.max, 5)
        XCTAssertTrue(untold.plainWords.contains("--print-scale"))
    }

    func testUniformScaleIsReportedAsScale() throws {
        // The picture says each pixel is 3% bigger than it is: everything reads 3% too big.
        let s = try XCTUnwrap(scoreTarget(picture(), mmPerPixel: mm * 1.03))
        XCTAssertEqual(s.scale, 1.03, accuracy: 0.001)
        XCTAssertLessThan(s.similarity.max, 0.1)
        XCTAssertLessThan(s.homography.max, 0.1)
        // The far corner dots are 150 mm from the middle: 3% of that is 4.5 mm.
        XCTAssertEqual(s.absolute.max, 4.5, accuracy: 0.2)
        XCTAssertEqual(s.spacingAcross.mean, 20.6, accuracy: 0.05)
        XCTAssertEqual(s.spacingDown.mean, 20.6, accuracy: 0.05)
    }

    func testShearShowsAfterSimilarityAndNotAfterHomography() throws {
        // The top of the page slid 2 mm to the right of the bottom.
        let h = TargetGeometry.pageHeight
        let s = try XCTUnwrap(scoreTarget(picture { Vec2($0.x + 2 * ($0.y / h - 0.5), $0.y) }, mmPerPixel: mm))
        print("SCORE shear: \(s.plainWords)")
        XCTAssertEqual(s.dotsFound, 130)
        XCTAssertGreaterThan(s.similarity.max, 0.5)
        XCTAssertLessThan(s.similarity.max, 1.2)
        XCTAssertEqual(s.absolute.max, 2 * 120 / h, accuracy: 0.15)
        XCTAssertLessThan(s.homography.max, 0.1)
        XCTAssertLessThan(s.rowStraightness.rms, 0.03)
        XCTAssertLessThan(s.columnStraightness.rms, 0.03)
    }

    func testLocalBumpShowsAfterHomographyAndInSpacing() throws {
        // Round dot (4, 6) the page is pushed 1.5 mm to the right, fading over 15 mm.
        let c = TargetGeometry.dot(4, 6)
        let s = try XCTUnwrap(scoreTarget(picture { p in
            let d2 = (p.x - c.x) * (p.x - c.x) + (p.y - c.y) * (p.y - c.y)
            return Vec2(p.x - 1.5 * exp(-d2 / (2 * 15 * 15)), p.y)
        }, mmPerPixel: mm))
        print("SCORE bump: \(s.plainWords)")
        XCTAssertEqual(s.dotsFound, 130)
        XCTAssertEqual(s.homography.max, 1.5, accuracy: 0.3)
        XCTAssertLessThan(s.homography.median, 0.25)
        let worst = try XCTUnwrap(s.dots.max { hypot($0.residualX, $0.residualY) < hypot($1.residualX, $1.residualY) })
        XCTAssertEqual([worst.i, worst.j], [4, 6])
        XCTAssertGreaterThan(worst.residualX, 1.0)
        // The gap before the dot opens and the gap after it closes, by about 0.9 mm of 20.
        XCTAssertEqual(s.spacingAcross.worstStretchPercent, 4.4, accuracy: 1.0)
        XCTAssertEqual(s.spacingAcross.worstStretchAt, [3, 6])
        XCTAssertEqual(s.spacingAcross.worstSqueezePercent, -4.4, accuracy: 1.0)
        XCTAssertEqual(s.spacingAcross.worstSqueezeAt, [4, 6])
        // The push is along the rows: they stay straight, and column 4 does not.
        XCTAssertLessThan(s.rowStraightness.rms, 0.03)
        XCTAssertEqual(s.columnStraightness.worstLine, 4)
        XCTAssertGreaterThan(s.columnStraightness.worstLineRms, 0.2)
    }

    func testMissingDotsShadowBlurAndNoiseAreTolerated() throws {
        var img = picture()
        let ppm = dpi / 25.4
        // Twelve dots gone (a corner one among them), under white patches.
        let gone = [(0, 12), (1, 12), (5, 5), (6, 5), (2, 9), (9, 3), (9, 4), (3, 0), (7, 7), (7, 8), (0, 6), (4, 11)]
        for (i, j) in gone {
            let c = TargetGeometry.dot(i, j)
            for y in Int((c.y - 3) * ppm)...Int((c.y + 3) * ppm) { for x in Int((c.x - 3) * ppm)...Int((c.x + 3) * ppm) {
                img.setPixel(x, y, (240, 240, 240))
            } }
        }
        // Uneven light, a hard-edged shadow across one corner, blur and noise.
        var rng = SeededRNG(seed: 5)
        var out = img
        for y in 0..<img.height {
            for x in 0..<img.width {
                var v = 0.0
                for dy in -1...1 { for dx in -1...1 {
                    v += Double(img.pixel(min(img.width - 1, max(0, x + dx)), min(img.height - 1, max(0, y + dy))).0)
                } }
                v /= 9
                v *= 0.65 + 0.35 * Double(x) / Double(img.width)
                if x + y < 700 { v *= 0.6 }
                v += rng.gaussian() * 4
                let b = UInt8(max(0, min(255, v.rounded())))
                out.setPixel(x, y, (b, b, b))
            }
        }
        let s = try XCTUnwrap(scoreTarget(out, mmPerPixel: mm))
        print("SCORE rough: \(s.plainWords)")
        XCTAssertGreaterThanOrEqual(s.dotsFound, 112)
        XCTAssertLessThanOrEqual(s.dotsFound, 118)
        XCTAssertEqual(s.quarterTurns, 0)
        XCTAssertLessThan(s.absolute.max, 0.25)
        XCTAssertLessThan(s.homography.rms, 0.1)
        for d in s.dots { XCTAssertFalse(gone.contains { $0.0 == d.i && $0.1 == d.j }, "dot \(d.i),\(d.j) was painted out") }
    }

    func testAPictureWithoutTheTargetGivesNoScore() {
        var img = RGB8Image(width: 600, height: 800, fill: (230, 230, 230))
        for y in stride(from: 40, to: 760, by: 22) { for x in 60..<540 where (x / 9 + y) % 4 != 0 {
            img.setPixel(x, y, (30, 30, 30)); img.setPixel(x, y + 1, (30, 30, 30))
        } }
        XCTAssertNil(scoreTarget(img, mmPerPixel: mm))
    }

    func testPhotoOnlyRectifierTakesCornersToCorners() throws {
        let img = picture()
        // The page as a photo would show it: smaller, shifted, in perspective.
        let quad = [[80.0, 60.0], [1150.0, 90.0], [1210.0, 1560.0], [40.0, 1500.0]]
        let w = Double(img.width), h = Double(img.height)
        let toPhoto = try XCTUnwrap(Projective.fit(
            from: [Vec2(-0.5, -0.5), Vec2(w - 0.5, -0.5), Vec2(w - 0.5, h - 0.5), Vec2(-0.5, h - 0.5)],
            to: quad.map { Vec2($0[0], $0[1]) }))
        let back = try XCTUnwrap(Projective.fit(from: quad.map { Vec2($0[0], $0[1]) },
                                                to: [Vec2(-0.5, -0.5), Vec2(w - 0.5, -0.5), Vec2(w - 0.5, h - 0.5), Vec2(-0.5, h - 0.5)]))
        var photo = RGB8Image(width: 1280, height: 1640, fill: (90, 90, 90))
        for y in 0..<photo.height { for x in 0..<photo.width {
            let p = back.apply(Vec2(Double(x), Double(y)))
            if let c = img.sample(x: p.x, y: p.y) { let v = UInt8(c.0.rounded()); photo.setPixel(x, y, (v, v, v)) }
        } }
        _ = toPhoto
        let flat = try XCTUnwrap(photoOnlyRectified(still: photo, corners: quad, widthMM: TargetGeometry.pageWidth,
                                                    heightMM: TargetGeometry.pageHeight, dpi: dpi))
        XCTAssertEqual(flat.width, img.width)
        let s = try XCTUnwrap(scoreTarget(flat, mmPerPixel: mm))
        XCTAssertEqual(s.dotsFound, 130)
        XCTAssertLessThan(s.absolute.max, 0.15)
    }

    // MARK: through the whole flattener

    /// A synthetic capture of the target on a desk, folded as given, scored three ways.
    private func threeWays(folds: [Double], tilt: Double = 10) throws -> [String: TargetScore] {
        var cfg = SyntheticConfig()
        cfg.sheet = .letter(foldAnglesDeg: folds)
        var scene = SyntheticScene.desk(otherSheets: 0)
        scene.printMargin = 0
        scene.ink = { s, t in TargetGeometry.ink(x: t * 1000, y: s * 1000, soft: 0.3) }
        cfg.scene = scene
        cfg.tiltDeg = tilt; cfg.distance = 0.42; cfg.seed = 3
        cfg.frameCount = 6; cfg.noiseSigma = 0.003
        cfg.stillWidth = 1512; cfg.stillHeight = 1134
        let cap = try makeSyntheticCapture(cfg)
        var options = FlattenOptions()
        options.dpi = 120
        let maps = cap.depthMaps
        let still = try XCTUnwrap(cap.still)
        let r = try flattenCapture(manifest: cap.manifest, still: still, stillIndex: 0, options: options,
                                   depth: { maps[$0.index] })
        var out: [String: TargetScore] = [:]
        for p in scoringPictures(result: r, still: still, manifest: cap.manifest, stillIndex: 0, options: options) {
            let l = scoreLines(p.image, mmPerPixel: p.mmPerPixel)
            print(String(format: "SCORE3 folds %@ %@: lines %d bend %.3f max %.2f spread %.3f° margin %d lines %.2f rms %.2f max", "\(folds)",
                         p.name.padding(toLength: 10, withPad: " ", startingAt: 0), l.linesMeasured, l.rms, l.max, l.angleSpreadDeg,
                         l.marginLines, l.marginRms, l.marginMax))
            if let s = scoreTarget(p.image, mmPerPixel: p.mmPerPixel, pageFillsPicture: p.pageFills) {
                out[p.name] = s
                print(String(format: "SCORE3 folds %@ %@: dots %d abs %.2f sim %.2f (scale %.4f) homog %.2f/%.2f rows %.2f cols %.2f turn %d%@",
                             "\(folds)", p.name.padding(toLength: 10, withPad: " ", startingAt: 0), s.dotsFound,
                             s.absolute.rms, s.similarity.rms, s.scale, s.homography.rms, s.homography.max,
                             s.rowStraightness.rms, s.columnStraightness.rms, s.quarterTurns, s.orientationCertain ? "" : "?"))
            } else {
                print("SCORE3 folds \(folds) \(p.name): no score")
            }
        }
        return out
    }

    func testFlatSheetThroughTheFlattener() throws {
        let s = try threeWays(folds: [])
        let f = try XCTUnwrap(s["flattened"]), photo = try XCTUnwrap(s["photo-only"])
        XCTAssertEqual(f.dotsFound, 130)
        XCTAssertTrue(f.orientationCertain)
        XCTAssertLessThan(f.absolute.rms, 0.5)
        XCTAssertLessThan(f.homography.rms, 0.1)
        // A flat page needs no depth: the photo alone does as well, after a flat-page fit.
        XCTAssertLessThan(photo.homography.rms, 0.1)
    }

    func testGentleFoldThroughTheFlattener() throws {
        let s = try threeWays(folds: [4, -4])
        let f = try XCTUnwrap(s["flattened"]), photo = try XCTUnwrap(s["photo-only"]), plain = try XCTUnwrap(s["plain"])
        XCTAssertEqual(f.dotsFound, 130)
        XCTAssertLessThan(f.absolute.rms, 0.5)
        XCTAssertLessThan(f.homography.rms, 0.1)
        // What a 4° fold costs a scanner with no depth: a fifth of a millimetre.
        XCTAssertGreaterThan(photo.homography.rms, 0.15)
        XCTAssertGreaterThan(plain.homography.rms, 0.15)
    }

    func testHardFoldThroughTheFlattener() throws {
        let s = try threeWays(folds: [30, -30])
        let f = try XCTUnwrap(s["flattened"]), photo = try XCTUnwrap(s["photo-only"])
        XCTAssertEqual(f.dotsFound, 130)
        XCTAssertLessThan(f.absolute.rms, 0.6)
        XCTAssertLessThan(f.homography.rms, 0.2)
        XCTAssertGreaterThan(photo.homography.rms, 1)
        XCTAssertGreaterThan(photo.columnStraightness.rms + photo.rowStraightness.rms, 0.8)
    }

    func testVeryHardFoldThroughTheFlattener() throws {
        let s = try threeWays(folds: [60, -60])
        let f = try XCTUnwrap(s["flattened"]), photo = try XCTUnwrap(s["photo-only"])
        XCTAssertEqual(f.dotsFound, 130)
        XCTAssertLessThan(f.absolute.rms, 0.6)
        XCTAssertLessThan(f.homography.rms, 0.2)
        XCTAssertGreaterThan(photo.homography.rms, 3)
    }
}
