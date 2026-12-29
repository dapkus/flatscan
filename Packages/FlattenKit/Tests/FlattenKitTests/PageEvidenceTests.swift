import XCTest
@testable import FlattenKit

/// The page's mark is made from evidence terms (PageEvidence.swift): each term alone, on
/// made-up input, and the terms together.
final class PageEvidenceTests: XCTestCase {
    private let paint: (UInt8, UInt8, UInt8) = (240, 240, 240)

    /// A picture of grey-white "paper" with fine texture, so that no colour of it repeats
    /// along the border, painted outside `inside`.
    private func picture(width: Int = 400, height: Int = 300, inside: (Int, Int) -> Bool) -> RGB8Image {
        var image = RGB8Image(width: width, height: height, fill: paint)
        for y in 0..<height {
            for x in 0..<width where inside(x, y) {
                let v = UInt8(200 + (x * 7 + y * 13) % 30)
                image.setPixel(x, y, (v, v, UInt8(190 + (x + y) % 9)))
            }
        }
        return image
    }

    private func summary() -> FlattenSummary {
        var s = FlattenSummary(stillIndex: 0, stillFile: "a.jpg", dpi: 300, widthPixels: 10, heightPixels: 10,
                               widthMM: 1, heightMM: 1, panelCount: 1, creases: [], residualRmsMM: 0.5,
                               poseMode: .tracked, stillPoseTracked: true, framesUsed: 31, frameCount: 31,
                               timings: FlattenTimings(), warnings: [], notes: [])
        s.pageFound = true; s.pageConfidence = 1; s.medianPageDistanceM = 0.33
        return s
    }

    // MARK: the paint measure

    func testAPageToTheBorderHasNoPaint() throws {
        let full = picture { _, _ in true }
        XCTAssertEqual(try XCTUnwrap(edgePaint(full)), EdgePaintReport(share: 0, sides: [0, 0, 0, 0]))
    }

    func testAnEvenStripOfPaintIsNotCounted() throws {
        // A straight-sided page with 10 pixels of paint all round it.
        let framed = picture { x, y in x >= 10 && x < 390 && y >= 10 && y < 290 }
        let r = try XCTUnwrap(edgePaint(framed))
        XCTAssertEqual(r, EdgePaintReport(share: 0, sides: [0, 0, 0, 0]))
        // A wide strip on one side only is still even.
        let band = picture { x, _ in x >= 60 }
        XCTAssertEqual(try XCTUnwrap(edgePaint(band)).share, 0)
    }

    func testAMissingCornerIsCounted() throws {
        // The top-right corner of the picture is paint, 100 across and 70 down: a page cut short there.
        let cut = picture { x, y in !(x >= 300 && y < 70) }
        let r = try XCTUnwrap(edgePaint(cut))
        // Seen from the top (100 places, 70 deep) and from the right (70 places, 100 deep).
        XCTAssertEqual(r.sides[0], 7000.0 / 120_000, accuracy: 0.001)
        XCTAssertEqual(r.sides[3], 7000.0 / 120_000, accuracy: 0.001)
        XCTAssertEqual(r.sides[1], 0, accuracy: 0.001)
        XCTAssertEqual(r.sides[2], 0, accuracy: 0.001)
        XCTAssertEqual(r.share, 14000.0 / 120_000, accuracy: 0.002)
        XCTAssertGreaterThan(r.share, EvidenceLimits.edgePaintShare)
    }

    func testASlantedSideIsCountedByHowFarItSlants() throws {
        // The left side runs at a slant: 0 pixels of paint at the top, `reach` at the bottom.
        func slanted(_ reach: Int) -> Double? {
            edgePaint(picture { x, y in x >= y * reach / 300 })?.share
        }
        let slight = try XCTUnwrap(slanted(6)), strong = try XCTUnwrap(slanted(60))
        XCTAssertLessThan(slight, EvidenceLimits.edgePaintShare / 3)
        XCTAssertGreaterThan(strong, EvidenceLimits.edgePaintShare)
        XCTAssertGreaterThan(strong, slight * 5)
    }

    func testARaggedSideIsCounted() throws {
        // Deep notches of paint along the bottom side, 40 pixels deep on a third of it.
        let ragged = picture { x, y in !(y >= 260 && (x / 20) % 3 == 0) }
        let r = try XCTUnwrap(edgePaint(ragged))
        XCTAssertEqual(r.sides[1], 40.0 * 140 / (400 * 300), accuracy: 0.01)
        XCTAssertGreaterThan(r.share, EvidenceLimits.edgePaintShare)
    }

    func testAPhotoWithNoPaintGivesNothingAndATinyPictureNil() throws {
        // No colour repeats along the border often enough to be paint.
        var photo = RGB8Image(width: 300, height: 300)
        for y in 0..<300 { for x in 0..<300 { photo.setPixel(x, y, (UInt8(x % 251), UInt8(y % 241), UInt8((x + y) % 239))) } }
        XCTAssertEqual(try XCTUnwrap(edgePaint(photo)).share, 0)
        XCTAssertNil(edgePaint(RGB8Image(width: 8, height: 8, fill: paint)))
    }

    func testPaperOfThePaintsOwnColourSaysNothing() {
        // A drawn page: flat paper of the paint's colour with a few lines of "print". The
        // paint would seem to run in as far as the first line.
        var drawn = RGB8Image(width: 400, height: 300, fill: paint)
        for y in stride(from: 60, to: 240, by: 20) { for x in 60..<340 { drawn.setPixel(x, y, (20, 20, 20)) } }
        XCTAssertNil(edgePaint(drawn))
    }

    // MARK: the terms

    func testNoTermsMeansGood() {
        let s = summary()
        XCTAssertTrue(s.evidence.isEmpty)
        XCTAssertNil(s.decidingTerm)
        XCTAssertEqual(s.verdict.grade, .good)
        XCTAssertEqual(s.pageMark.mark, .fine)
        XCTAssertTrue(s.doubts.isEmpty)
    }

    func testTheEdgePaintTermMarksThePage() {
        var s = summary()
        s.edgePaint = EdgePaintReport(share: EvidenceLimits.edgePaintShare - 0.005, sides: [0, 0, 0, 0])
        XCTAssertEqual(s.verdict.grade, .good)
        s.edgePaint = EdgePaintReport(share: 0.12, sides: [0.12, 0, 0, 0])
        XCTAssertEqual(s.evidence.map(\.name), ["edge-paint"])
        XCTAssertEqual(s.verdict.grade, .check)
        XCTAssertEqual(s.verdict.reason, "the page's edge is ragged or cut short; see that nothing is missing")
        XCTAssertEqual(s.pageMark.mark, .look)
        XCTAssertEqual(s.pageMark.reason, PageMarkReason.edgeRagged)
        XCTAssertTrue(s.doubts.first?.contains("12%") == true, s.doubts.first ?? "")
        // Moving the phone would not find the edge: no slow sweep is asked for this.
        XCTAssertTrue(PageMarkReason.photoFaults.contains(PageMarkReason.edgeRagged))
        // With no page the picture is the photo: nothing was painted, whatever an old number says.
        s.pageFound = false
        XCTAssertEqual(s.evidence.map(\.name), ["no-page"])
    }

    /// A strip torn off at a slant (scan 20261229-000011), the tear at the picture's right with teeth in it. Read as it
    /// stands the tear is a page cut short. Told that the right side is not a side of the page's rectangle, nothing
    /// is counted for it: not by that side, not by the two beside it across its strip, and not as steps.
    func testTheBlankBesideATornEndIsNotAPageCutShort() throws {
        // 200 by 150 mm. The tear runs from 60 px in at the top to 10 at the bottom, with teeth 6 px deep.
        let torn = picture { x, y in x < 400 - 10 - (300 - y) / 6 - ((y / 12) % 2 == 0 ? 0 : 6) }
        let asItStands = try XCTUnwrap(edgePaint(torn, mmPerPixel: 0.5))
        XCTAssertGreaterThan(asItStands.share, EvidenceLimits.edgePaintShare)
        XCTAssertGreaterThan(try XCTUnwrap(asItStands.steps), 0)
        let known = try XCTUnwrap(edgePaint(torn, mmPerPixel: 0.5, notOfTheRectangle: [false, false, false, true]))
        XCTAssertEqual(known.share, 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(known.steps), 0)
        // The other sides are still read: a corner missing at the left is counted as before.
        let both = picture { x, y in x < 400 - 10 - (300 - y) / 6 && !(x < 100 && y < 80) }
        let seen = try XCTUnwrap(edgePaint(both, notOfTheRectangle: [false, false, false, true]))
        XCTAssertEqual(seen.sides[3], 0)
        XCTAssertGreaterThan(seen.share, EvidenceLimits.edgePaintShare)
    }

    func testAnEdgeTornIntoSpikesIsSteppedAndASlantIsNot() throws {
        func steps(_ inside: (Int, Int) -> Bool) throws -> Double {
            try XCTUnwrap(try XCTUnwrap(edgePaint(picture(inside: inside), mmPerPixel: 0.5)).steps)
        }
        // 200 by 150 mm. Spikes 4 mm deep and 10 mm wide along the head; a slanted head; one notch 30 mm deep; an even strip.
        let spiked = try steps { x, y in y >= ((x / 20) % 2 == 0 ? 4 : 12) }
        XCTAssertEqual(spiked, 19 * 2 / 0.636, accuracy: 0.2)       // the 19 steps clear of the corners, 2 mm of each counted, over 636 mm
        XCTAssertEqual(try steps { x, y in y >= 4 + x / 40 }, 0)
        XCTAssertLessThan(try steps { x, y in y >= 10 && !(y < 70 && x > 180 && x < 220) }, EvidenceLimits.edgeSteps / 2)
        XCTAssertEqual(try steps { _, y in y >= 10 }, 0)
        XCTAssertNil(try XCTUnwrap(edgePaint(picture { _, y in y >= 10 })).steps)
    }

    func testTheSteppedEdgeTermMarksOnceAndOldFilesHaveNone() throws {
        var s = summary()
        s.edgePaint = EdgePaintReport(share: 0.01, sides: [0.01, 0, 0, 0], steps: EvidenceLimits.edgeSteps - 1)
        XCTAssertEqual(s.verdict.grade, .good)
        s.edgePaint?.steps = EvidenceLimits.edgeSteps
        XCTAssertEqual(s.evidence.map(\.name), ["stepped-edge"])
        XCTAssertEqual(s.pageMark.reason, PageMarkReason.edgeRagged)
        s.edgePaint?.share = 0.1
        XCTAssertEqual(s.evidence.map(\.name), ["edge-paint"])
        let old = Data(#"{"share": 0.01, "sides": [0.01, 0, 0, 0]}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(EdgePaintReport.self, from: old).steps)
    }

    /// An outline that leads the next different one by little is marked to check; one given by hand is not,
    /// and neither is a page with no outline.
    func testAnOutlineThatLeadsByLittleMarksThePage() {
        var s = summary()
        s.outlineMargin = EvidenceLimits.outlineLead + 0.01
        XCTAssertEqual(s.verdict.grade, .good)
        s.outlineMargin = EvidenceLimits.outlineLead - 0.01
        XCTAssertEqual(s.evidence.map(\.name), ["outline-close"])
        XCTAssertEqual(s.verdict.grade, .check)
        XCTAssertEqual(s.pageMark.mark, .look)
        XCTAssertEqual(s.pageMark.reason, PageMarkReason.edgesUncertain)
        XCTAssertTrue(PageMarkReason.photoFaults.contains(PageMarkReason.edgesUncertain))
        s.outlineSource = "given"
        XCTAssertEqual(s.verdict.grade, .good)
        s.outlineSource = nil
        s.pageFound = false
        XCTAssertEqual(s.evidence.map(\.name), ["no-page"])
    }

    /// An outline that leaves more page beyond a side, as at a book's gutter, is marked to check, however sure the
    /// search was of it; one given by hand is not, nor is one with next to nothing beyond.
    func testAPageLeftBeyondTheGutterMarksThePage() {
        var s = summary()
        s.pageBeyond = EvidenceLimits.pageBeyondShare - 0.01
        XCTAssertEqual(s.verdict.grade, .good)
        s.pageBeyond = EvidenceLimits.pageBeyondShare
        s.pageConfidence = 1
        s.outlineJudgeChose = false
        XCTAssertEqual(s.evidence.map(\.name), ["page-beyond"])
        XCTAssertEqual(s.verdict.grade, .check)
        XCTAssertEqual(s.pageMark.reason, PageMarkReason.pageBeyond)
        XCTAssertTrue(PageMarkReason.photoFaults.contains(PageMarkReason.pageBeyond))
        s.outlineSource = "given"
        XCTAssertEqual(s.verdict.grade, .good)
        s.outlineSource = nil
        s.pageFound = false
        XCTAssertEqual(s.evidence.map(\.name), ["no-page"])
    }

    /// The judge's lead counts only where the judge chose the outline; a file that does not say who chose counts it.
    func testAThinLeadCountsOnlyWhereTheJudgeChose() {
        var s = summary()
        s.outlineMargin = EvidenceLimits.outlineLead - 0.01
        XCTAssertNil(s.outlineJudgeChose)
        XCTAssertEqual(s.evidence.map(\.name), ["outline-close"])
        s.outlineJudgeChose = true
        XCTAssertEqual(s.evidence.map(\.name), ["outline-close"])
        s.outlineJudgeChose = false
        XCTAssertEqual(s.evidence.map(\.name), [])
        XCTAssertEqual(s.verdict.grade, .good)
        // Another fault of the page still marks it.
        s.edgePaint = EdgePaintReport(share: 0.12, sides: [0.12, 0, 0, 0])
        XCTAssertEqual(s.evidence.map(\.name), ["edge-paint"])
        XCTAssertEqual(s.verdict.grade, .check)
    }

    func testFewAgreeingReadingsMarkThePage() {
        var s = summary()
        // Most of a burst left out, but six or more agree round the photo: told by its warning only.
        s.frameCount = 121; s.framesUsed = 30
        s.warnings = ["The depth readings disagree with each other: the page or the phone moved during the capture. Only the 30 readings nearest the photo were used."]
        XCTAssertEqual(s.verdict.grade, .good)
        XCTAssertEqual(s.doubts, s.warnings)
        // Fewer than six: the page or the phone was moving at the moment of the photo.
        s.framesUsed = 5
        s.warnings = ["The depth readings disagree with each other: the page or the phone moved during the capture. Only the 5 readings nearest the photo were used."]
        XCTAssertEqual(s.evidence.map(\.name), ["few-readings"])
        XCTAssertEqual(s.verdict.grade, .check)
        XCTAssertEqual(s.verdict.reason, "the phone or the page moved, so 5 depth readings were used")
        XCTAssertEqual(s.pageMark.reason, PageMarkReason.moved)
        // The term's sentence is the warning itself, said once.
        XCTAssertEqual(s.doubts, s.warnings)
        XCTAssertFalse(PageMarkReason.photoFaults.contains(PageMarkReason.moved))
        // A capture of a few readings was never a burst to cut down.
        s.frameCount = 5; s.framesUsed = 1; s.warnings = []
        XCTAssertEqual(s.verdict.grade, .good)
    }

    func testWarningsAndCutsAreToldAndDoNotMark() {
        var s = summary()
        s.pageConfidence = 0.5
        s.confidenceCuts = [ConfidenceCut(rule: "check-rectangle", factor: 0.8, measured: [])]
        s.warnings = ["The page outline is not a clean rectangle once unfolded (corners off square by up to 4°). An edge may be wrong.",
                      "3 of 49 depth readings did not fit the others and were left out.",
                      "The measured distance to the page jumped between readings (300 to 340 mm): the depth is unreliable here, or something moved."]
        XCTAssertEqual(s.verdict.grade, .good)
        XCTAssertEqual(s.pageMark.mark, .fine)
        XCTAssertEqual(s.doubts, s.warnings)
    }

    func testRetakeComesBeforeCheckAndToldComesLast() {
        var s = summary()
        s.edgePaint = EdgePaintReport(share: 0.2, sides: [0.2, 0, 0, 0])
        s.wrinkles = WrinkleReport(score: 0.6, typicalPercent: 1.3, strongPercent: 4.0, blankShare: 0.4, likely: true)
        s.capture = CaptureQualityReport()
        s.capture?.photoEdgeWidthPixels = 2.8
        XCTAssertEqual(s.evidence.map(\.name), ["edge-paint", "soft", "wrinkles"])
        XCTAssertEqual(s.evidence.map(\.role), [.check, .check, .told])
        XCTAssertEqual(s.verdict.grade, .check)
        XCTAssertEqual(s.decidingTerm?.name, "edge-paint")
        s.capture?.photoEdgeWidthPixels = 3.4
        XCTAssertEqual(s.evidence.first?.name, "blurred")
        XCTAssertEqual(s.verdict.grade, .retake)
        XCTAssertEqual(s.pageMark.mark, .poor)
        XCTAssertEqual(s.doubts.count, 3)
        // Too close and off the photo: the verdict names the distance, the mark the clear fault.
        s.capture?.photoEdgeWidthPixels = nil
        s.capture?.cornersOffPhoto = 1
        s.medianPageDistanceM = 0.2
        XCTAssertTrue(s.verdict.reason.contains("too close"), s.verdict.reason)
        XCTAssertEqual(s.pageMark.reason, PageMarkReason.outsidePhoto)
    }

    func testAdviceIsNamedForWhatItIs() {
        var s = summary()
        s.wrinkles = WrinkleReport(score: 0.72, typicalPercent: 2.0, strongPercent: 6.0, blankShare: 0.4, likely: true)
        // "Try softer light" is hard light, not a soft photo.
        XCTAssertEqual(s.evidence.map(\.name), ["hard-light", "wrinkles"])
        XCTAssertEqual(s.evidence.map(\.role), [.told, .told])
        XCTAssertEqual(s.verdict.grade, .good)
        XCTAssertEqual(s.doubts.count, 2)
    }

    func testTheNewKeyIsOptionalInSavedFiles() throws {
        var s = summary()
        let old = try JSONEncoder().encode(s)
        XCTAssertNil(try JSONDecoder().decode(FlattenSummary.self, from: old).edgePaint)
        s.edgePaint = EdgePaintReport(share: 0.0412, sides: [0.04, 0, 0.0012, 0])
        let back = try JSONDecoder().decode(FlattenSummary.self, from: try JSONEncoder().encode(s))
        XCTAssertEqual(back.edgePaint, s.edgePaint)
    }
}
