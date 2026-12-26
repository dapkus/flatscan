import XCTest
@testable import FlattenKit

/// What the tone of a finished picture's paper says (PaperTone.swift), on drawn pictures of 200 by 250 mm at 4 pixels to
/// the millimetre.
final class PaperToneTests: XCTestCase {
    private let mmPerPixel = 0.25
    private let widthMM = 200.0, heightMM = 250.0

    /// `colour` takes a place in mm. Lines of print where `print` says.
    private func picture(print: (Double, Double) -> Bool = { x, y in x > 30 && x < 170 && y > 30 && y < 220 },
                         _ colour: (Double, Double) -> (Double, Double, Double)) -> RGB8Image {
        var image = RGB8Image(width: Int(widthMM / mmPerPixel), height: Int(heightMM / mmPerPixel))
        for y in 0..<image.height { for x in 0..<image.width {
            let xm = Double(x) * mmPerPixel, ym = Double(y) * mmPerPixel
            var c = colour(xm, ym)
            if print(xm, ym), y % 24 < 8, (x / 5) % 3 != 0 { c = (50, 50, 50) }
            // Grain, so that no colour of the paper repeats along the border as the paint's does.
            func u(_ v: Double, _ grain: Int) -> UInt8 { UInt8(max(0, min(255, v + Double(grain)))) }
            image.setPixel(x, y, (u(c.0, (x * 7 + y * 13) % 11 - 5), u(c.1, (x * 3 + y * 5) % 9 - 4), u(c.2, (x + 3 * y) % 7 - 3)))
        } }
        return image
    }

    private func summary(_ tone: PaperToneReport?) -> FlattenSummary {
        var s = FlattenSummary(stillIndex: 0, stillFile: "a.jpg", dpi: 300, widthPixels: 10, heightPixels: 10,
                               widthMM: 1, heightMM: 1, panelCount: 1, creases: [], residualRmsMM: 0.5,
                               poseMode: .tracked, stillPoseTracked: true, framesUsed: 31, frameCount: 31,
                               timings: FlattenTimings(), warnings: [], notes: [])
        s.pageFound = true; s.pageConfidence = 1; s.medianPageDistanceM = 0.33
        s.paperTone = tone
        return s
    }

    func testAPageOfOnePaperSaysNothing() throws {
        let r = paperTone(picture { _, _ in (235, 233, 228) }, mmPerPixel: mmPerPixel)
        XCTAssertGreaterThan(try XCTUnwrap(r.sides), 0.95)
        XCTAssertLessThan(try XCTUnwrap(r.dark), 0.01)
        XCTAssertTrue(summary(r).evidence.isEmpty)
    }

    func testASheetLyingOnTheThingTheOutlineTookIsMarked() throws {
        let r = paperTone(picture(print: { x, y in x > 40 && x < 160 && y > 90 && y < 200 }) { x, y in
            x > 25 && x < 175 && y > 80 && y < 215 ? (235, 233, 228) : (140, 130, 120)
        }, mmPerPixel: mmPerPixel)
        XCTAssertLessThan(try XCTUnwrap(r.sides), EvidenceLimits.sidesLight)
        let s = summary(r)
        XCTAssertTrue(s.evidence.map(\.name).contains("dark-sides"))
        XCTAssertEqual(s.verdict.grade, .check)
        XCTAssertEqual(s.pageMark.reason, PageMarkReason.notOnlyPage)
    }

    func testAPrintedBandAndAPictureToTheRimAreNotSomethingRoundThePage() throws {
        let r = paperTone(picture { x, y in y < 30 ? (40, 80, 160) : x > 120 && y > 180 ? (120, 90, 70) : (235, 233, 228) }, mmPerPixel: mmPerPixel)
        XCTAssertGreaterThan(try XCTUnwrap(r.sides), 0.95)
        XCTAssertFalse(summary(r).evidence.map(\.name).contains("dark-sides"))
    }

    func testTheGutterSideOfAPageIsNotRead() throws {
        // Dark at the top, the bottom and the right, where the gutter is.
        let image = picture { x, y in x > 180 || y < 14 || y > 236 ? (120, 118, 115) : (235, 233, 228) }
        XCTAssertLessThan(try XCTUnwrap(paperAtSides(image, mmPerPixel: mmPerPixel)), EvidenceLimits.sidesLight)
        XCTAssertGreaterThan(try XCTUnwrap(paperAtSides(image, mmPerPixel: mmPerPixel, gutter: gutterSide(page: 0, alongX: true))), 0.95)
    }

    func testAPanelLeftDarkIsUnevenToneAndAnotherColourIsNot() throws {
        func panel(_ c: (Double, Double, Double)) -> PaperToneReport {
            paperTone(picture { _, y in y > 160 ? c : (130, 190, 235) }, mmPerPixel: mmPerPixel)
        }
        let shade = panel((130 * 0.7, 190 * 0.7, 235 * 0.7))
        XCTAssertGreaterThan(try XCTUnwrap(shade.dark), EvidenceLimits.darkPaperShare)
        XCTAssertEqual(summary(shade).evidence.map(\.name).filter { $0 == "uneven-tone" }, ["uneven-tone"])
        XCTAssertLessThan(try XCTUnwrap(panel((130 * 0.92, 190 * 0.92, 235 * 0.92)).dark), 0.01)
        XCTAssertLessThan(try XCTUnwrap(panel((190, 120, 90)).dark), 0.01)
    }

    func testASpreadIsReadPageByPage() throws {
        let even = picture { _, _ in (235, 233, 228) }
        let shaded = picture { _, y in y > 150 ? (165, 163, 160) : (235, 233, 228) }
        let r = paperTone(even, mmPerPixel: mmPerPixel, pages: [even, shaded])
        XCTAssertGreaterThan(try XCTUnwrap(r.dark), EvidenceLimits.darkPaperShare)
        XCTAssertEqual(try XCTUnwrap(paperTone(even, mmPerPixel: mmPerPixel, pages: [even, even]).dark), 0, accuracy: 0.01)
    }

    func testTheKeyIsOptionalInSavedFilesAndOnlyAFoundPageIsMarked() throws {
        var s = summary(nil)
        XCTAssertNil(try JSONDecoder().decode(FlattenSummary.self, from: JSONEncoder().encode(s)).paperTone)
        s.paperTone = PaperToneReport(sides: 0.5, dark: 0.4)
        XCTAssertEqual(try JSONDecoder().decode(FlattenSummary.self, from: JSONEncoder().encode(s)).paperTone, s.paperTone)
        s.pageFound = false
        XCTAssertEqual(s.evidence.map(\.name), ["no-page"])
    }
}
