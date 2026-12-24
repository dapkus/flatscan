import XCTest
@testable import FlattenKit

/// The rules that say a page was not captured well: each on its numbers alone, then
/// together in the verdict.
final class ScanQualityTests: XCTestCase {
    func testASharpPhotoRaisesNothing() {
        XCTAssertNil(sharpnessConcern(edgeWidthPixels: 1.6, motionBlurPixels: 1))
        XCTAssertNil(sharpnessConcern(edgeWidthPixels: 2.4, motionBlurPixels: nil))
        // A measured photo is judged by the measure, whatever the motion says.
        XCTAssertNil(sharpnessConcern(edgeWidthPixels: 2.0, motionBlurPixels: 9))
        XCTAssertNil(sharpnessConcern(edgeWidthPixels: nil, motionBlurPixels: nil))
        XCTAssertNil(sharpnessConcern(edgeWidthPixels: nil, motionBlurPixels: 3))
    }

    func testASoftPhotoIsToBeCheckedAndABlurredOneRetaken() {
        let soft = sharpnessConcern(edgeWidthPixels: 2.7, motionBlurPixels: 1)
        XCTAssertEqual(soft?.grade, .check)
        XCTAssertEqual(soft?.reason, "the photo is a little soft; look at the small print")
        let blurred = sharpnessConcern(edgeWidthPixels: 3.4, motionBlurPixels: 1)
        XCTAssertEqual(blurred?.grade, .retake)
        XCTAssertEqual(blurred?.reason, "the photo is blurred; hold the phone still and scan again")
        // No measure: the phone's motion is all there is to go by.
        let moving = sharpnessConcern(edgeWidthPixels: nil, motionBlurPixels: 6)
        XCTAssertEqual(moving?.grade, .check)
    }

    func testOnlyCornersOutsideThePhotoOrOnItsBorderCount() {
        // A page well inside a 4032 × 3024 photo.
        let inside: [[Double]] = [[600, 300], [3400, 320], [3380, 2700], [620, 2690]]
        XCTAssertEqual(cornersOffPhoto(inside, photoWidth: 4032, photoHeight: 3024), 0)
        // Tightly framed: one corner 20 pixels from the left side, one 5 from the
        // bottom. A good scan; nothing is cut off.
        var tight = inside
        tight[0] = [20, 300]; tight[2] = [3380, 3019]
        XCTAssertEqual(cornersOffPhoto(tight, photoWidth: 4032, photoHeight: 3024), 0)
        // On the border, within 2 pixels: the page runs on past it.
        var onBorder = inside
        onBorder[1] = [4031, 320]
        XCTAssertEqual(cornersOffPhoto(onBorder, photoWidth: 4032, photoHeight: 3024), 1)
        // Two corners below the bottom of the photo, one only just.
        var cut = inside
        cut[2] = [3380, 3200]; cut[3] = [620, 3030]
        XCTAssertEqual(cornersOffPhoto(cut, photoWidth: 4032, photoHeight: 3024), 2)
        XCTAssertEqual(cornersOffPhoto(inside, photoWidth: 0, photoHeight: 0), 0)
    }

    func testAPageOffThePhotoIsRetaken() {
        XCTAssertNil(pageInViewConcern(cornersOffPhoto: 0))
        XCTAssertNil(pageInViewConcern(cornersOffPhoto: nil))
        let off = pageInViewConcern(cornersOffPhoto: 2)
        XCTAssertEqual(off?.grade, .retake)
        XCTAssertEqual(off?.reason, "the whole page is not in view; move back and scan again")
    }

    /// The photo's border is read: an outline past it with only table there is not a cut page.
    func testOnlyAPageSeenOnThePhotosBorderRunsOffIt() throws {
        // Table everywhere, and paper with some print inside `page`, drawn as seen.
        func photo(_ page: [Vec2]) -> RGB8Image {
            var im = RGB8Image(width: 800, height: 600)
            for y in 0..<600 { for x in 0..<800 {
                var inside = true
                for i in page.indices {
                    let a = page[i], b = page[(i + 1) % page.count]
                    if (b.x - a.x) * (Double(y) - a.y) - (b.y - a.y) * (Double(x) - a.x) < 0 { inside = false }
                }
                let ink = inside && y % 24 < 6 && (x / 7) % 3 == 0
                let grain = UInt8((x * 7 + y * 13) % 11)
                im.setPixel(x, y, inside ? (ink ? (60, 60, 60) : (225 + grain, 222 + grain, 215 + grain)) : (110 + grain, 80 + grain, 55 + grain))
            } }
            return im
        }
        let table = [Vec2(100, 80), Vec2(700, 90), Vec2(775, 540), Vec2(90, 550)]
        // The page is whole; its outline is drawn past the photo at one corner, 30 pixels out.
        let past: [[Double]] = [[100, 80], [740, 90], [830, 540], [90, 550]]
        XCTAssertEqual(cornersOffPhoto(past, photoWidth: 800, photoHeight: 600), 1)
        XCTAssertEqual(pageOnPhotoBorder(photo(table), outline: past, mmPerPixel: 0.4), 0)
        XCTAssertNil(pageInViewConcern(cornersOffPhoto: 1, pageOnBorderMM: 0))
        // An outline inside the photo is not looked at.
        XCTAssertEqual(pageOnPhotoBorder(photo(table), outline: table.map { [$0.x, $0.y] }, mmPerPixel: 0.4), 0)
        // The same outline, and the paper fills it: it runs off the photo from
        // y = 370 (where it passes the middle of the outermost blocks) to 540.
        let cut = photo(past.map { Vec2($0[0], $0[1]) })
        let shown = pageOnPhotoBorder(cut, outline: past, mmPerPixel: 0.4)
        XCTAssertEqual(shown, 170 * 0.4, accuracy: 4)
        let off = try XCTUnwrap(pageInViewConcern(cornersOffPhoto: 1, pageOnBorderMM: shown))
        XCTAssertEqual(off.grade, .retake)
        XCTAssertEqual(off.reason, "the whole page is not in view; move back and scan again")
        // Paper all over the photo: nothing else is seen along its border, so all of it is the page's.
        let all: [[Double]] = [[-50, -50], [850, -50], [850, 650], [-50, 650]]
        XCTAssertGreaterThan(pageOnPhotoBorder(photo(all.map { Vec2($0[0], $0[1]) }), outline: all, mmPerPixel: 0.4), 1000)
        // Nonsense is not a cut.
        XCTAssertEqual(pageOnPhotoBorder(cut, outline: [], mmPerPixel: 0.4), 0)
        XCTAssertEqual(pageOnPhotoBorder(cut, outline: past, mmPerPixel: 0), 0)
    }

    /// The readings of the fourteen pages of 2026-12-14 (see ScanQualityLimits).
    func testHardLightIsToldFromOrdinaryLightOnBentPaper() {
        // Flat and folded pages.
        XCTAssertNil(lightConcern(shadedShare: 0.05, strongPercent: 0.8))
        XCTAssertNil(lightConcern(shadedShare: 0.16, strongPercent: 1.3))
        // Crumpled, in ordinary light.
        XCTAssertNil(lightConcern(shadedShare: 0.63, strongPercent: 4.3))
        // Crumpled, in hard side light: told, but only as advice.
        let hard = lightConcern(shadedShare: 0.72, strongPercent: 6.0)
        XCTAssertEqual(hard?.grade, .check)
        XCTAssertEqual(hard?.advisory, true)
        XCTAssertEqual(hard?.reason, "hard side light left shadows on the creases; try softer light, or turn the page")
        // Strong shading on a small part of a flat page is not it.
        XCTAssertNil(lightConcern(shadedShare: 0.1, strongPercent: 7))
        XCTAssertNil(lightConcern(shadedShare: nil, strongPercent: nil))
    }

    func testGlareIsToldByAHotSpot() {
        XCTAssertNil(glareConcern(spotShare: nil))
        XCTAssertNil(glareConcern(spotShare: 0))
        XCTAssertNil(glareConcern(spotShare: 0.005))
        let glare = glareConcern(spotShare: 0.05)
        XCTAssertEqual(glare?.grade, .check)
        XCTAssertEqual(glare?.advisory, false)
        XCTAssertEqual(glare?.reason, "glare has washed out part of the page; tilt the phone or soften the light")
    }

    /// A grey table with a page on it, the page `paper` with rows of dark print.
    private func page(_ paper: (UInt8, UInt8, UInt8)) -> RGB8Image {
        var photo = RGB8Image(width: 400, height: 300, fill: (90, 90, 90))
        for y in 50..<250 {
            for x in 100..<300 {
                let print = y % 12 < 2 && x % 7 < 4
                photo.setPixel(x, y, print ? (30, 30, 30) : paper)
            }
        }
        return photo
    }
    private let pageCorners: [[Double]] = [[100, 50], [299, 50], [299, 249], [100, 249]]

    func testEvenlyBrightWhitePaperIsNotGlare() throws {
        // Blown out nearly all over: clean white paper in good light.
        let white = page((254, 254, 254))
        XCTAssertGreaterThan(try XCTUnwrap(blownShare(of: white, corners: pageCorners)), 0.5)
        XCTAssertEqual(try XCTUnwrap(glareSpot(of: white, corners: pageCorners)), 0)
        // Bright paper blown in patches, the rest just under the blown level.
        var patchy = page((246, 246, 244))
        for y in 50..<250 where (y / 25) % 2 == 0 {
            for x in 100..<300 where (x / 25) % 2 == 0 && !(y % 12 < 2 && x % 7 < 4) {
                patchy.setPixel(x, y, (252, 252, 252))
            }
        }
        XCTAssertEqual(try XCTUnwrap(glareSpot(of: patchy, corners: pageCorners)), 0)
        var s = summary()
        s.capture = CaptureQualityReport()
        s.capture?.blownShare = blownShare(of: white, corners: pageCorners)
        s.capture?.glareSpotShare = glareSpot(of: white, corners: pageCorners)
        XCTAssertEqual(s.verdict.grade, .good)
        XCTAssertEqual(s.pageMark.mark, .fine)
    }

    func testOneHotSpotIsGlare() throws {
        // Ordinary paper with one blown disc, about 7% of the page.
        var photo = page((215, 212, 205))
        for y in 50..<250 {
            for x in 100..<300 where (x - 160) * (x - 160) + (y - 110) * (y - 110) < 30 * 30 {
                photo.setPixel(x, y, (255, 255, 255))
            }
        }
        let spot = try XCTUnwrap(glareSpot(of: photo, corners: pageCorners))
        XCTAssertEqual(spot, 0.07, accuracy: 0.03)
        var s = summary()
        s.capture = CaptureQualityReport()
        s.capture?.glareSpotShare = spot
        XCTAssertEqual(s.verdict.grade, .check)
        XCTAssertTrue(s.verdict.reason.hasPrefix("glare"), s.verdict.reason)
        XCTAssertEqual(s.pageMark.mark, .look)
        XCTAssertEqual(s.pageMark.reason, "Glare has washed out part of the page.")
        // The same paper with no spot: nothing.
        XCTAssertEqual(try XCTUnwrap(glareSpot(of: page((215, 212, 205)), corners: pageCorners)), 0)
    }

    func testBlownShareIsReadInsideThePageOnly() throws {
        // A grey table with a paper-white page on it; a quarter of the page is blown.
        var photo = RGB8Image(width: 400, height: 300, fill: (90, 90, 90))
        for y in 50..<250 {
            for x in 100..<300 {
                let blown = x < 200 && y < 150
                photo.setPixel(x, y, blown ? (255, 255, 255) : (225, 222, 215))
            }
        }
        let page: [[Double]] = [[100, 50], [299, 50], [299, 249], [100, 249]]
        let share = try XCTUnwrap(blownShare(of: photo, corners: page))
        XCTAssertEqual(share, 0.25, accuracy: 0.02)
        // The same page with a blown table round it reads the same.
        var bright = photo
        for y in 0..<300 {
            for x in 0..<400 where !(50..<250).contains(y) || !(100..<300).contains(x) {
                bright.setPixel(x, y, (255, 255, 255))
            }
        }
        XCTAssertEqual(try XCTUnwrap(blownShare(of: bright, corners: page)), 0.25, accuracy: 0.02)
        // Too small an outline, or not four corners: nothing is said.
        XCTAssertNil(blownShare(of: photo, corners: [[10, 10], [20, 10], [20, 20], [10, 20]]))
        XCTAssertNil(blownShare(of: photo, corners: [[10, 10], [20, 10], [20, 20]]))
    }

    private func summary() -> FlattenSummary {
        var s = FlattenSummary(stillIndex: 0, stillFile: "a.jpg", dpi: 300, widthPixels: 10, heightPixels: 10,
                               widthMM: 1, heightMM: 1, panelCount: 1, creases: [], residualRmsMM: 0.5,
                               poseMode: .tracked, stillPoseTracked: true, framesUsed: 31, frameCount: 31,
                               timings: FlattenTimings(), warnings: [], notes: [])
        s.pageFound = true; s.pageConfidence = 1; s.medianPageDistanceM = 0.33
        return s
    }

    func testTheVerdictNamesHowThePageWasShot() {
        var s = summary()
        s.capture = CaptureQualityReport()
        XCTAssertEqual(s.verdict.grade, .good)
        XCTAssertTrue(s.captureConcerns.isEmpty)

        s.capture?.photoEdgeWidthPixels = 2.8
        XCTAssertEqual(s.verdict.grade, .check)
        XCTAssertEqual(s.verdict.reason, "the photo is a little soft; look at the small print")

        // A page off the photo is worse than a soft one, and is named first.
        s.capture?.cornersOffPhoto = 1
        XCTAssertEqual(s.verdict.grade, .retake)
        XCTAssertEqual(s.verdict.reason, "the whole page is not in view; move back and scan again")
        XCTAssertEqual(s.captureConcerns.count, 2)

        s.capture = CaptureQualityReport()
        s.capture?.photoEdgeWidthPixels = 3.3
        XCTAssertEqual(s.verdict.grade, .retake)
        XCTAssertTrue(s.verdict.reason.contains("blurred"), s.verdict.reason)
    }

    /// Hard light and wrinkles are told among the warnings but, tuned on fourteen
    /// pages, they are advice only: the verdict stays good and the page is not marked.
    func testHardLightAndWrinklesAreAdviceOnly() {
        var s = summary()
        s.wrinkles = WrinkleReport(score: 0.72, typicalPercent: 2.0, strongPercent: 6.0, blankShare: 0.4, likely: false)
        XCTAssertEqual(s.verdict.grade, .good)
        XCTAssertEqual(s.pageMark.mark, .fine)
        XCTAssertTrue(s.captureConcerns.contains { $0.reason.contains("hard side light") && $0.advisory })
        // With the page not found the shading is the table's as much as the paper's.
        s.pageFound = false
        XCTAssertFalse(s.captureConcerns.contains { $0.reason.contains("light") })
        s.pageFound = true

        s.wrinkles = WrinkleReport(score: 0.6, typicalPercent: 1.3, strongPercent: 4.0, blankShare: 0.4, likely: true)
        XCTAssertEqual(s.verdict.grade, .good)
        XCTAssertEqual(s.captureConcerns.first?.reason, "wrinkles are left and some print is bent; press the page flatter and scan again")
        // Advice comes after a real doubt.
        s.capture = CaptureQualityReport()
        s.capture?.photoEdgeWidthPixels = 2.8
        XCTAssertEqual(s.verdict.reason, "the photo is a little soft; look at the small print")
        XCTAssertEqual(s.captureConcerns.last?.advisory, true)
        s.capture = nil
    }

    func testThePageMarkIsRedOnlyForClearFaults() {
        var s = summary()
        XCTAssertEqual(s.pageMark.mark, .fine)
        XCTAssertEqual(s.pageMark.reason, "")
        s.capture = CaptureQualityReport()
        s.capture?.cornersOffPhoto = 1
        XCTAssertEqual(s.pageMark.mark, .poor)
        XCTAssertEqual(s.pageMark.reason, "Part of the page is outside the photo.")
        s.capture = CaptureQualityReport()
        s.capture?.photoEdgeWidthPixels = 3.4
        XCTAssertEqual(s.pageMark.mark, .poor)
        XCTAssertEqual(s.pageMark.reason, "The photo is blurred.")
        // A soft photo, a doubtful outline, a page not found: worth a look, not red.
        s.capture?.photoEdgeWidthPixels = 2.7
        XCTAssertEqual(s.pageMark.mark, .look)
        XCTAssertEqual(s.pageMark.reason, "The photo is a little soft; small print may not read.")
        // A doubtful outline alone no longer marks the page (0.31): its cuts are told.
        s.capture = nil
        s.pageConfidence = 0.5
        XCTAssertEqual(s.pageMark.mark, .fine)
        s.pageConfidence = 1
        s.pageFound = false
        XCTAssertEqual(s.verdict.grade, .retake)
        XCTAssertEqual(s.pageMark.mark, .look)
        // An older file, written before any of this, still gives a mark.
        s.pageFound = nil
        XCTAssertEqual(s.pageMark.mark, .fine)
    }

    /// Before 0.31 a doubtful outline came before glare in the verdict. It is no longer a
    /// term of the mark, so glare decides.
    func testADoubtfulOutlineDoesNotHideGlare() {
        var s = summary()
        s.capture = CaptureQualityReport()
        s.capture?.glareSpotShare = 0.05
        s.pageConfidence = 0.6
        XCTAssertEqual(s.verdict.grade, .check)
        XCTAssertTrue(s.verdict.reason.hasPrefix("glare"), s.verdict.reason)
    }

    func testAStillsOwnNotesAreReadFromTheCapture() throws {
        let json = """
        {"index": 0, "timestamp": 1.5, "imageFile": "still_000.jpg", "imageWidth": 4032, "imageHeight": 3024,
         "intrinsics": [3000, 0, 2016, 0, 3000, 1512, 0, 0, 1],
         "intrinsicsReferenceWidth": 4032, "intrinsicsReferenceHeight": 3024,
         "sharpness": {"method": "edgeWidth8", "edgeWidthPixels": 2.75, "edges": 5000},
         "motion": {"angularDegreesPerSecond": 1, "translationMMPerSecond": 12, "blurPixels": 1.5}}
        """
        let still = try JSONDecoder().decode(StillRecord.self, from: Data(json.utf8))
        XCTAssertEqual(still.sharpness?.edgeWidthPixels, 2.75)
        XCTAssertEqual(still.motion?.blurPixels, 1.5)
        // A capture without them reads as before.
        let plain = """
        {"index": 0, "timestamp": 1.5, "imageFile": "still_000.jpg", "imageWidth": 4032, "imageHeight": 3024,
         "intrinsics": [3000, 0, 2016, 0, 3000, 1512, 0, 0, 1],
         "intrinsicsReferenceWidth": 4032, "intrinsicsReferenceHeight": 3024}
        """
        let old = try JSONDecoder().decode(StillRecord.self, from: Data(plain.utf8))
        XCTAssertNil(old.sharpness)
        XCTAssertNil(old.motion)
    }
}
