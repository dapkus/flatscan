import XCTest
@testable import FlattenKit

final class PaperShapeTests: XCTestCase {
    /// Sizes the analyser read off real Letter pages when the depth scale was off.
    func testLetterReadTooBigIsStillShapedLikeLetter() {
        for (s, l) in [(0.2290, 0.2931), (0.2252, 0.2850), (0.2239, 0.2784), (0.2151, 0.2696), (0.2159, 0.2794)] {
            XCTAssertEqual(paperSizeByShape(s, l)?.name, "Letter", "\(s) x \(l)")
            XCTAssertEqual(paperSizeByShape(l, s)?.name, "Letter", "\(l) x \(s)")
        }
    }

    func testOtherPapersKeepTheirNames() {
        XCTAssertEqual(paperSizeByShape(0.214, 0.303)?.name, "A4")
        XCTAssertEqual(paperSizeByShape(0.220, 0.362)?.name, "Legal")
    }

    func testNoNameWhenNothingFitsOrTwoDo() {
        XCTAssertNil(paperSizeByShape(0.212, 0.288), "between Letter and A4")
        XCTAssertNil(paperSizeByShape(0.2241, 0.2595), "too square")
        XCTAssertNil(paperSizeByShape(0.180, 0.233), "Letter's shape, far too small")
        XCTAssertNil(paperSizeByShape(0, 0.2))
    }

    /// A paper is told by its shape and by reading about as large as its size does.
    func testFourSidesNameThePaperThatReadsItsSize() {
        for (s, l) in [(0.2214, 0.2852), (0.2228, 0.2846), (0.2216, 0.2817), (0.2138, 0.2748), (0.2205, 0.2904)] {
            XCTAssertEqual(paperNamedBySides(l, s)?.name, "Letter", "\(s) x \(l)")
        }
        XCTAssertEqual(paperNamedBySides(0.2143, 0.3035)?.name, "A4")
        // A curled Letter page measures narrow: A4's shape, but 4 % small, which no sheet reads.
        for (s, l) in [(0.2027, 0.2851), (0.2044, 0.2853)] {
            XCTAssertEqual(paperSizeByShape(s, l)?.name, "A4")
            XCTAssertNil(paperNamedBySides(s, l), "\(s) x \(l)")
        }
        XCTAssertNil(paperNamedBySides(0.187, 0.297))
    }

    /// The stretch to a paper the sides named: the two ways may disagree by what the sides leave unsure, no more.
    func testAStretchMayBeUnevenByWhatTheSidesLeaveOpen() {
        let letter = (short: 0.2159, long: 0.2794)
        XCTAssertFalse(paperSnap(across: 0.975, down: 0.958, paper: letter, most: 0.05).snap)
        XCTAssertTrue(paperSnap(across: 0.975, down: 0.958, paper: letter, most: 0.05, sidesDiffer: 0.013).snap)
        XCTAssertFalse(paperSnap(across: 1.027, down: 1.003, paper: letter, sidesDiffer: 0.010).snap)
        let half = (short: 0.1397, long: 0.2159)
        XCTAssertFalse(paperSnap(across: 0.985, down: 0.970, paper: half, sidesDiffer: 0.03).snap)
    }

    func testWordsNameTheShapeWhenTheSizeIsOff() throws {
        let mode = FlattenPoseMode.tracked
        var s = FlattenSummary(stillIndex: 0, stillFile: "a.jpg", dpi: 300, widthPixels: 10, heightPixels: 10,
                               widthMM: 1, heightMM: 1, panelCount: 1, creases: [], residualRmsMM: 0.5,
                               poseMode: mode, stillPoseTracked: true, framesUsed: 1, frameCount: 1,
                               timings: FlattenTimings(), warnings: [], notes: [])
        s.pageFound = true; s.pageWidthMM = 229; s.pageHeightMM = 293
        s.paperShape = "Letter"; s.paperShapeMM = [215.9, 279.4]
        XCTAssertTrue(s.plainWords.contains("229 × 293 mm, shaped like Letter (216 × 279 mm)"), s.plainWords)
        s.paperSize = "Letter"
        XCTAssertTrue(s.plainWords.contains("mm (Letter)"), s.plainWords)
    }

    func testVerdictSaysMoveOnLookOrRetake() {
        var s = FlattenSummary(stillIndex: 0, stillFile: "a.jpg", dpi: 300, widthPixels: 10, heightPixels: 10,
                               widthMM: 1, heightMM: 1, panelCount: 1, creases: [], residualRmsMM: 0.5,
                               poseMode: .tracked, stillPoseTracked: true, framesUsed: 31, frameCount: 31,
                               timings: FlattenTimings(), warnings: [], notes: [])
        s.pageFound = true; s.pageConfidence = 1; s.medianPageDistanceM = 0.33
        XCTAssertEqual(s.verdict.grade, .good)
        // Since 0.31 the mark is made from evidence terms (PageEvidence.swift). A low
        // outline confidence and a warning are told in Details and do not mark the page:
        // on the dev scans they did not go with the marks made by eye.
        s.pageConfidence = 0.6
        XCTAssertEqual(s.verdict.grade, .good)
        s.pageConfidence = 1; s.warnings = ["The page seems to go on beyond the outline found. More."]
        XCTAssertEqual(s.verdict.grade, .good)
        XCTAssertEqual(s.doubts, ["The page seems to go on beyond the outline found. More."])
        s.warnings = []; s.framesUsed = 1
        XCTAssertEqual(s.verdict.grade, .check)
        s.framesUsed = 31; s.pageFound = false
        XCTAssertEqual(s.verdict.grade, .retake)
        s.pageFound = true; s.medianPageDistanceM = 0.15
        XCTAssertEqual(s.verdict.grade, .retake)
        XCTAssertTrue(s.verdict.reason.contains("too close"), s.verdict.reason)
    }
}
