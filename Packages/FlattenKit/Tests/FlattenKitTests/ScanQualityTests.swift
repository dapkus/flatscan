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

    func testCornersAreCountedAgainstThePhotosBorder() {
        // A page well inside a 4032 × 3024 photo.
        let inside: [[Double]] = [[600, 300], [3400, 320], [3380, 2700], [620, 2690]]
        XCTAssertTrue(cornersAgainstBorder(inside, photoWidth: 4032, photoHeight: 3024) == (0, 0))
        // One corner 20 pixels from the left side (under 1% of the width).
        var touching = inside
        touching[0] = [20, 300]
        XCTAssertTrue(cornersAgainstBorder(touching, photoWidth: 4032, photoHeight: 3024) == (1, 0))
        // Two corners below the bottom of the photo.
        var cut = inside
        cut[2] = [3380, 3200]; cut[3] = [620, 3150]
        XCTAssertTrue(cornersAgainstBorder(cut, photoWidth: 4032, photoHeight: 3024) == (0, 2))
        // Just over the border counts as at it, not beyond.
        var edge = inside
        edge[1] = [4040, 320]
        XCTAssertTrue(cornersAgainstBorder(edge, photoWidth: 4032, photoHeight: 3024) == (1, 0))
        XCTAssertTrue(cornersAgainstBorder(inside, photoWidth: 0, photoHeight: 0) == (0, 0))
    }

    func testAPageOffThePhotoIsRetakenAndOneAtItsEdgeChecked() {
        XCTAssertNil(pageInViewConcern(cornersAtBorder: 0, cornersOffPhoto: 0))
        XCTAssertNil(pageInViewConcern(cornersAtBorder: nil, cornersOffPhoto: nil))
        let at = pageInViewConcern(cornersAtBorder: 1, cornersOffPhoto: 0)
        XCTAssertEqual(at?.grade, .check)
        XCTAssertEqual(at?.reason, "the page touches the edge of the photo; see that nothing is cut off")
        let off = pageInViewConcern(cornersAtBorder: 1, cornersOffPhoto: 2)
        XCTAssertEqual(off?.grade, .retake)
        XCTAssertEqual(off?.reason, "the whole page is not in view; move back and scan again")
    }

    /// The readings of the fourteen pages of 2026-12-14 (see ScanQualityLimits).
    func testHardLightIsToldFromOrdinaryLightOnBentPaper() {
        // Flat and folded pages.
        XCTAssertNil(lightConcern(shadedShare: 0.05, strongPercent: 0.8, blownShare: 0))
        XCTAssertNil(lightConcern(shadedShare: 0.16, strongPercent: 1.3, blownShare: 0.01))
        // Crumpled, in ordinary light.
        XCTAssertNil(lightConcern(shadedShare: 0.63, strongPercent: 4.3, blownShare: 0.01))
        // Crumpled, in hard side light.
        let hard = lightConcern(shadedShare: 0.72, strongPercent: 6.0, blownShare: 0.01)
        XCTAssertEqual(hard?.grade, .check)
        XCTAssertEqual(hard?.reason, "hard side light left shadows on the creases; try softer light, or turn the page")
        // Strong shading on a small part of a flat page is not it.
        XCTAssertNil(lightConcern(shadedShare: 0.1, strongPercent: 7, blownShare: nil))
        XCTAssertNil(lightConcern(shadedShare: nil, strongPercent: nil, blownShare: nil))
    }

    func testGlareIsToldByTheBlownShareOfThePage() {
        XCTAssertNil(lightConcern(shadedShare: nil, strongPercent: nil, blownShare: 0.03))
        let glare = lightConcern(shadedShare: 0.1, strongPercent: 1, blownShare: 0.12)
        XCTAssertEqual(glare?.grade, .check)
        XCTAssertEqual(glare?.reason, "glare has washed out part of the page; tilt the phone or soften the light")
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

    func testTheVerdictNamesHardLightAndWrinkles() {
        var s = summary()
        s.wrinkles = WrinkleReport(score: 0.72, typicalPercent: 2.0, strongPercent: 6.0, blankShare: 0.4, likely: false)
        XCTAssertEqual(s.verdict.grade, .check)
        XCTAssertTrue(s.verdict.reason.contains("hard side light"), s.verdict.reason)
        // With the page not found the shading is the table's as much as the paper's.
        s.pageFound = false
        XCTAssertFalse(s.captureConcerns.contains { $0.reason.contains("light") })
        s.pageFound = true

        s.wrinkles = WrinkleReport(score: 0.6, typicalPercent: 1.3, strongPercent: 4.0, blankShare: 0.4, likely: true)
        XCTAssertEqual(s.verdict.grade, .check)
        XCTAssertEqual(s.verdict.reason, "wrinkles are left and some print is bent; press the page flatter and scan again")
        // A picture ironed since is not the one the report read.
        s.ironing = IroningReport(ran: true, kept: true, reason: "")
        XCTAssertEqual(s.verdict.grade, .good)
    }

    func testAnOlderDoubtStillComesBeforeACheckOfTheLight() {
        var s = summary()
        s.wrinkles = WrinkleReport(score: 0.72, typicalPercent: 2.0, strongPercent: 6.0, blankShare: 0.4, likely: false)
        s.pageConfidence = 0.6
        XCTAssertEqual(s.verdict.reason, "the page's outline is doubtful")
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
