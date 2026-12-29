import Foundation
import XCTest
@testable import FlattenKit

/// A simulated scan, written as the app's recorder writes it (capture-format
/// intrinsics at the video's size, ARKit's pose turned to the format's), then
/// flattened as the app flattens it: the page must come out whole, the size of
/// the paper, and not marked for a new scan.
final class SimFlattenTests: XCTestCase {
    func testASimulatedCaptureFlattensToAUsablePage() throws {
        let scene = SimScene()
        for page in 0..<2 {
            try flattens(scene: scene, page: page)
        }
        // The lighter preset a simulated session flattens with in the app
        // (Flattener.swift): no fine net.
        try flattens(scene: scene, page: 0, fineNet: false)
    }

    /// The open book the app scans in the simulator (`SimScript.openBook`), with the lighter preset it flattens
    /// with there: a spread, cut at its gutter into two pages the size of the book's.
    func testASimulatedBookIsCutInTwoAtItsGutter() throws {
        let scene = SimScene()
        let moment = SimMoment(segment: 3, name: "open book", view: SimScript.overBook, page: 0, hand: false, thing: .book)
        var capture = SimCapture.recorded(scene: scene, moment: moment, frames: 12, start: 3)
        capture.manifest.paper = nil
        let r = try flatten(capture, fineNet: false, paper: nil)
        let s = r.summary
        let spread = try XCTUnwrap(s.spread, "no line to be a gutter")
        print("sim book: \(s.plainWords)\n  mark \(s.pageMark)\n  page \(String(describing: s.pageWidthMM)) x \(String(describing: s.pageHeightMM))\n  "
            + "picture \(s.widthPixels) x \(s.heightPixels), \(s.widthMM) x \(s.heightMM) mm\n  spread \(spread.why); axis \(spread.axis), gutter \(spread.gutter) of \(spread.extent)\n  evidence \(spread.evidence)")
        XCTAssertEqual(s.pageFound, true)
        XCTAssertTrue(spread.split, spread.why)
        // The two pages, each measured across the gutter and along it.
        let whole = spread.axis == "x" ? s.widthMM : s.heightMM, along = spread.axis == "x" ? s.heightMM : s.widthMM
        XCTAssertEqual(along, 190, accuracy: 6)
        XCTAssertEqual(whole, 260, accuracy: 10)
        XCTAssertEqual(spread.gutterShare * whole, whole / 2, accuracy: 3, "the cut is at the gutter")
        // Far from a close call: a small change to the drawing or the rules is not to turn it over.
        XCTAssertGreaterThan(spread.score, SpreadLimits.splitScore + 2)
        let pages = cutSpreadPages(r.flattened, spread)
        XCTAssertEqual(pages.count, 2)
        XCTAssertNotEqual(s.pageMark.mark, PageMark.poor, s.pageMark.reason)
    }

    private func flatten(_ capture: SimRecordedCapture, fineNet: Bool, paper: (Double, Double)?) throws -> FlattenResult {
        var options = FlattenOptions.app
        options.dpi = 100
        options.sheetMesh = fineNet
        if let paper { options.mesh.paper = paper }
        // On disk, as the recorder writes it (depth in 0.05 mm steps) and as
        // the app's Flattener and flatscan-analyze read it.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("flattenkit-sim-\(UInt32.random(in: 0...UInt32.max))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var manifest = capture.manifest
        manifest.depthEncoding = .uint16TwentiethMillimeter
        for frame in manifest.depthFrames {
            try writeDepthFile(try XCTUnwrap(capture.depth[frame.index]), to: folder.appendingPathComponent(frame.depthFile),
                               encoding: manifest.depthEncoding)
            try Data(capture.confidence).write(to: folder.appendingPathComponent(try XCTUnwrap(frame.confidenceFile)))
        }
        try manifest.encoded().write(to: folder.appendingPathComponent("capture.json"))
        return try flattenCapture(folder: folder, still: capture.still, stillIndex: 0, options: options)
    }

    private func flattens(scene: SimScene, page: Int, fineNet: Bool = true) throws {
        let moment = SimMoment(segment: 2, name: "page \(page + 1)", view: SimScript.overPage, page: page, hand: false)
        let capture = SimCapture.recorded(scene: scene, moment: moment, frames: 12, start: 3)
        let r = try flatten(capture, fineNet: fineNet, paper: (0.2159, 0.2794))
        let s = r.summary
        print("sim flatten, page \(page + 1): \(s.plainWords)\n  mark \(s.pageMark)\n  verdict \(s.verdict)\n  warnings \(s.warnings)\n  notes \(s.notes)\n  page \(String(describing: s.pageWidthMM)) x \(String(describing: s.pageHeightMM)) found \(String(describing: s.pageFound)) conf \(String(describing: s.pageConfidence)) corners off \(String(describing: s.capture?.cornersOffPhoto)) frames \(s.framesUsed)/\(s.frameCount) \(s.poseMode)")
        XCTAssertNotEqual(s.pageMark.mark, PageMark.poor, s.pageMark.reason)
        XCTAssertEqual(s.pageMark.mark, PageMark.fine, s.pageMark.reason)
        XCTAssertEqual(s.pageFound, true)
        XCTAssertEqual(s.capture?.cornersOffPhoto, 0)
        XCTAssertGreaterThan(s.framesUsed, 1, "the readings must stack")
        XCTAssertEqual(s.poseMode, .tracked)
        // The depth agrees with the intrinsics and the distance: the page
        // measures a Letter sheet (in the sensor's picture it lies on its side).
        let sides = [try XCTUnwrap(s.pageWidthMM), try XCTUnwrap(s.pageHeightMM)].sorted()
        XCTAssertEqual(sides[0], 215.9, accuracy: 5)
        XCTAssertEqual(sides[1], 279.4, accuracy: 5)
        XCTAssertEqual(try XCTUnwrap(s.medianPageDistanceM), 0.27, accuracy: 0.02)
        XCTAssertLessThan(s.residualRmsMM, 2)
    }
}
