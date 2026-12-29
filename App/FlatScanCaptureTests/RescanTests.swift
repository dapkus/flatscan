// "Rescan": a new scan takes a page's place, and results of the old scan that
// come late change nothing.

import UIKit
import XCTest
@testable import FlatScanCapture

final class RescanTests: LibraryTestCase {
    private var session: DocumentSession!
    private var id = ""

    override func setUpWithError() throws {
        try super.setUpWithError()
        for capture in ["a", "b", "c"] { try makeCapture(capture, title: "Old words of \(capture)") }
        session = openedAgain()
        id = try scannedDocument(session, ["a", "b", "c"])
    }

    override func tearDownWithError() throws {
        session = nil
        try super.tearDownWithError()
    }

    private func page(_ capture: String) throws -> DocumentPage {
        try XCTUnwrap(session.document(id)?.pages.first { $0.capture == capture })
    }

    func testARescanTakesThePagesPlaceAndKeepsTheRest() throws {
        for capture in ["a", "b", "c"] { finishMaking(session, capture, verdict: "retake", mark: "poor") }
        let old = try target(session, id, "b")
        session.setLook(.greyscale, for: old)
        let around = [try page("a"), try page("c")]

        session.rescanTarget = old
        let ref = session.addPage(capture: "b2", timeLimit: false)
        XCTAssertEqual(ref.id, id)
        XCTAssertEqual(ref.page, 1)
        XCTAssertEqual(ref.replaces, "b")
        XCTAssertNil(session.rescanTarget)
        assertPages(session, id, ["a", "b2", "c"])

        let new = try page("b2")
        XCTAssertEqual(new.id, old.pageID)
        XCTAssertEqual(new.replaced, ["b"])
        XCTAssertEqual(new.state, .waiting)
        XCTAssertNil(new.verdict)
        XCTAssertNil(new.mark)
        XCTAssertEqual(new.look, "greyscale")
        XCTAssertEqual([try page("a"), try page("c")], around)
        XCTAssertEqual(openedAgain().document(id)?.pages, session.document(id)?.pages)

        // The scan after it is an ordinary one.
        _ = session.addPage(capture: "d", timeLimit: false)
        assertPages(session, id, ["a", "b2", "c", "d"])
    }

    /// The old scan was still being flattened when the page was scanned again.
    func testALateResultOfTheOldScanChangesNothing() throws {
        session.rescanTarget = try target(session, id, "b")
        _ = session.addPage(capture: "b2", timeLimit: false)
        let waiting = try XCTUnwrap(session.document(id))
        session.pageFlattened(capture: "b", verdict: "retake", succeeded: true, mark: "poor", markReason: "Late.")
        XCTAssertEqual(session.document(id), waiting)

        try makeCapture("b2", title: "New words")
        finishMaking(session, "b2")
        let made = try XCTUnwrap(session.document(id))
        XCTAssertEqual(try page("b2").state, .done)
        let thumb = DocumentStore.thumbnailURL(documentID: id, capture: "b2")
        let picture = try Data(contentsOf: thumb)
        session.pageFlattened(capture: "b", verdict: "retake", succeeded: true, mark: "poor", markReason: "Late.")
        session.pageFlattened(capture: "b", verdict: nil, succeeded: false)
        letRun(0.2)
        XCTAssertEqual(session.document(id), made)
        XCTAssertEqual(try Data(contentsOf: thumb), picture)
        XCTAssertEqual(TextReader.load(captureFolder: try page("b2").folder)?.lines.first?.text, "New words")
        XCTAssertEqual(openedAgain().document(id)?.pages, made.pages)
    }

    /// The old first page's text was still being read for a name.
    func testALateNameFromTheOldScanIsNotTaken() throws {
        let name = try XCTUnwrap(session.document(id)).name
        let before = session.thumbGeneration
        session.pageFlattened(capture: "a", verdict: "good", succeeded: true, mark: "fine")
        // The reading's answer comes over the main queue, so not before this.
        session.rescanTarget = try target(session, id, "a")
        _ = session.addPage(capture: "a2", timeLimit: false)
        waitUntil("the old reading") { session.thumbGeneration > before }
        XCTAssertEqual(session.document(id)?.name, name)
    }

    func testACancelledRescanLeavesThePage() throws {
        let pages = try XCTUnwrap(session.document(id)).pages
        session.rescanTarget = try target(session, id, "b")
        session.rescanTarget = nil
        XCTAssertEqual(session.document(id)?.pages, pages)
        _ = session.addPage(capture: "d", timeLimit: false)
        assertPages(session, id, ["a", "b", "c", "d"])
    }

    /// The new scan could not be flattened: the page says so, the old scan is
    /// still named and on disk, and the next scan replaces nothing.
    func testAFailedReplacementKeepsTheOldScan() throws {
        session.rescanTarget = try target(session, id, "b")
        try makeCapture("b2", made: false)
        _ = session.addPage(capture: "b2", timeLimit: false)
        session.pageFlattened(capture: "b2", verdict: nil, succeeded: false)
        XCTAssertEqual(try page("b2").state, .failed)
        XCTAssertEqual(try page("b2").flag.level, .poor)
        XCTAssertEqual(try page("b2").replaced, ["b"])
        XCTAssertNotNil(savedPicture(DocumentStore.captureFolder("b")))
        _ = session.addPage(capture: "d", timeLimit: false)
        assertPages(session, id, ["a", "b2", "c", "d"])
    }

    func testARescanOfADeletedPageJoinsTheEnd() throws {
        let gone = try target(session, id, "b")
        session.deletePage(gone)
        session.rescanTarget = gone
        XCTAssertNil(session.addPage(capture: "d", timeLimit: false).replaces)
        assertPages(session, id, ["a", "c", "d"])
    }

    /// An open book is two pages of one scan: both come, and a rescan replaces both.
    func testABooksTwoPagesComeAndGoTogether() throws {
        let folder = DocumentStore.captureFolder("b")
        try makePage(in: folder, summary: UIScreensSample.spreadSummaryJSON)
        for half in 0..<2 { try makePage(in: SpreadFiles.pageFolder(folder, page: half)) }
        finishMaking(session, "b")
        assertPages(session, id, ["a", "b", "b", "c"])
        XCTAssertEqual(session.document(id)?.pages.map(\.spreadPage), [nil, 0, 1, nil])
        XCTAssertEqual(Set(session.document(id)?.pages.map(\.id) ?? []).count, 4)

        let right = try XCTUnwrap(session.document(id)?.pages[2])
        session.rescanTarget = PageTarget(documentID: id, pageID: right.id)
        _ = session.addPage(capture: "b2", timeLimit: false)
        assertPages(session, id, ["a", "b2", "c"])
        XCTAssertNil(try page("b2").spreadPage)
    }
}
