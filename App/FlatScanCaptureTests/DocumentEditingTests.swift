// Documents and pages as the person changes them. After each change the
// documents are read from disk again, as after a relaunch, and must agree with
// the screen.

import UIKit
import XCTest
@testable import FlatScanCapture

final class DocumentEditingTests: LibraryTestCase {
    // MARK: Adding

    func testScansJoinTheOpenDocumentInOrder() throws {
        let session = openedAgain()
        XCTAssertEqual(session.addPage(capture: "a", timeLimit: false).page, 0)
        let ref = session.addPage(capture: "b", timeLimit: true)
        XCTAssertEqual(ref.page, 1)
        XCTAssertNil(ref.replaces)
        XCTAssertEqual(session.documents.count, 1)
        assertPages(session, ref.id, ["a", "b"])
        XCTAssertEqual(session.document(ref.id)?.pages.map(\.state), [.waiting, .waiting])
        XCTAssertEqual(session.document(ref.id)?.pages.map(\.timeLimit), [false, true])
        XCTAssertNil(session.problem)

        // Done: the next scan starts another document.
        session.finish()
        let next = session.addPage(capture: "c", timeLimit: false)
        XCTAssertNotEqual(next.id, ref.id)
        assertPages(session, ref.id, ["a", "b"])
        assertPages(session, next.id, ["c"])
    }

    func testTheOpenDocumentIsStillOpenAfterARelaunch() throws {
        let session = openedAgain()
        let id = try scannedDocument(session, ["a"])
        let again = openedAgain()
        XCTAssertEqual(again.currentID, id)
        XCTAssertEqual(again.addPage(capture: "b", timeLimit: false).id, id)
        assertPages(again, id, ["a", "b"])

        again.finish()
        XCTAssertNil(openedAgain().currentID)
    }

    func testPagesInsertedAfterAPageKeepTheirOrder() throws {
        let session = openedAgain()
        let id = try scannedDocument(session, ["a", "b", "c"])
        session.addPages(to: id, after: try target(session, id, "a").pageID)
        XCTAssertEqual(session.insertWords, "Adding after page 1")
        XCTAssertEqual(session.addPage(capture: "x", timeLimit: false).page, 1)
        XCTAssertEqual(session.addPage(capture: "y", timeLimit: false).page, 2)
        assertPages(session, id, ["a", "x", "y", "b", "c"])

        session.addAtEnd()
        _ = session.addPage(capture: "z", timeLimit: false)
        assertPages(session, id, ["a", "x", "y", "b", "c", "z"])
    }

    func testPagesInsertedBeforeAPage() throws {
        let session = openedAgain()
        let id = try scannedDocument(session, ["a", "b"])
        session.addPages(to: id, before: try target(session, id, "b").pageID)
        _ = session.addPage(capture: "x", timeLimit: false)
        assertPages(session, id, ["a", "x", "b"])

        session.addPages(to: id, before: try target(session, id, "a").pageID)
        XCTAssertEqual(session.insertWords, "Adding at the start")
        _ = session.addPage(capture: "first", timeLimit: false)
        _ = session.addPage(capture: "second", timeLimit: false)
        assertPages(session, id, ["first", "second", "a", "x", "b"])
    }

    /// The page the next scan was to follow is deleted while pages are still being made.
    func testInsertingAfterADeletedPageGoesToTheEnd() throws {
        for capture in ["a", "b", "c"] { try makeCapture(capture) }
        let session = openedAgain()
        let id = try scannedDocument(session, ["a", "b", "c"])
        let gone = try target(session, id, "b")
        session.addPages(to: id, after: gone.pageID)
        session.deletePage(gone)
        finishMaking(session, "a")
        session.pageFlattened(capture: "b", verdict: "good", succeeded: true)
        _ = session.addPage(capture: "x", timeLimit: false)
        assertPages(session, id, ["a", "c", "x"])
    }

    // MARK: Order

    func testReordering() throws {
        XCTFail("TRIAL")
        let session = openedAgain()
        let id = try scannedDocument(session, ["a", "b", "c", "d"])
        let ids = Dictionary(uniqueKeysWithValues: try XCTUnwrap(session.document(id)).pages.map { ($0.capture, $0.id) })

        session.movePage(try target(session, id, "b"), by: 1)
        assertPages(session, id, ["a", "c", "b", "d"])
        session.movePage(try target(session, id, "a"), by: -1)
        assertPages(session, id, ["a", "c", "b", "d"])
        session.movePage(try target(session, id, "d"), toStart: true)
        assertPages(session, id, ["d", "a", "c", "b"])
        session.movePage(try target(session, id, "d"), toStart: false)
        assertPages(session, id, ["a", "c", "b", "d"])
        // The list's own drag: the last page to second place.
        session.movePages(in: id, from: IndexSet(integer: 3), to: 1)
        assertPages(session, id, ["a", "d", "c", "b"])

        // Moved, not made anew: what points at a page still finds it.
        for page in try XCTUnwrap(openedAgain().document(id)).pages { XCTAssertEqual(page.id, ids[page.capture]) }
    }

    // MARK: Names

    func testRenameIsKeptAndTheTextNoLongerNamesTheDocument() throws {
        try makeCapture("a", title: "Garden club notes")
        let session = openedAgain()
        let id = try scannedDocument(session, ["a"])
        session.rename(id, to: "  Letters to Ada \n")
        XCTAssertEqual(session.document(id)?.name, "Letters to Ada")
        finishMaking(session, "a")
        session.rename(id, to: "   ")
        XCTAssertEqual(session.document(id)?.name, "Letters to Ada")
        XCTAssertEqual(openedAgain().document(id)?.name, "Letters to Ada")
    }

    func testAFirstPagesTextNamesTheDocument() throws {
        try makeCapture("a", title: "Garden club notes")
        try makeCapture("b", title: "Seed list for spring")
        let session = openedAgain()
        let id = try scannedDocument(session, ["a", "b"])
        finishMaking(session, "b")
        XCTAssertNotEqual(session.document(id)?.name, "Seed list for spring")
        finishMaking(session, "a")
        XCTAssertEqual(session.document(id)?.name, "Garden club notes")
        XCTAssertEqual(openedAgain().document(id)?.name, "Garden club notes")

        session.movePage(try target(session, id, "b"), toStart: true)
        waitUntil("the new first page's name") { session.document(id)?.name == "Seed list for spring" }
    }

    // MARK: Turning

    func testRotatingAPageTurnsItsPictureNumbersTextAndThumbnail() throws {
        let folder = try makeCapture("a", title: "Garden club notes")
        try makeCapture("b")
        let session = openedAgain()
        let id = try scannedDocument(session, ["a", "b"])
        finishMaking(session, "a")
        finishMaking(session, "b")
        XCTAssertTrue(try isDark(savedPicture(folder), x: 0.1, y: 0.1))

        var steps = 0
        let watch = NotificationCenter.default.addObserver(forName: PageTurn.didChange, object: nil, queue: .main) { note in
            if (note.object as? String) == "a" { steps += 1 }
        }
        defer { NotificationCenter.default.removeObserver(watch) }
        let thumbs = session.thumbGeneration
        session.turnPage(try target(session, id, "a"), clockwise: true)
        // Turned, then read again the new way up.
        waitUntil("the turn", seconds: 60) { steps == 2 && session.thumbGeneration >= thumbs + 2 }

        let picture = try XCTUnwrap(savedPicture(folder)?.cgImage)
        XCTAssertEqual([picture.width, picture.height], [160, 120])
        XCTAssertTrue(try isDark(savedPicture(folder), x: 0.9, y: 0.1))
        XCTAssertFalse(try isDark(savedPicture(folder), x: 0.1, y: 0.1))
        XCTAssertEqual(Flattener.savedFacts(in: folder)?.turns, 1)
        XCTAssertEqual(TextReader.load(captureFolder: folder)?.turnedBy, 90)
        let thumb = DocumentStore.thumbnail(documentID: id, capture: "a")
        XCTAssertTrue(try isDark(thumb, x: 0.9, y: 0.1))
        XCTAssertFalse(try isDark(thumb, x: 0.1, y: 0.1))
        // The other page is as it was.
        XCTAssertTrue(try isDark(savedPicture(DocumentStore.captureFolder("b")), x: 0.1, y: 0.1))
        XCTAssertNil(session.problem)
    }

    // MARK: Looks

    func testALookIsKeptPerPageAndPerDocument() throws {
        let session = openedAgain()
        let id = try scannedDocument(session, ["a", "b"])
        func looks(_ session: DocumentSession) -> [ScanLook] {
            session.document(id).map { document in document.pages.map { document.pageLook($0) } } ?? []
        }
        session.setLook(.greyscale, for: try target(session, id, "a"))
        XCTAssertEqual(looks(session), [.greyscale, .original])
        XCTAssertEqual(looks(openedAgain()), [.greyscale, .original])

        // The document's look is every page's, and then a page may leave it again.
        session.setLook(.clean, documentID: id)
        XCTAssertEqual(looks(openedAgain()), [.clean, .clean])
        session.setLook(.original, for: try target(session, id, "b"))
        XCTAssertEqual(looks(session), [.clean, .original])
        XCTAssertEqual(looks(openedAgain()), [.clean, .original])
    }

    func testAPagesLookStaysWhenAnyPageIsMade() throws {
        for capture in ["a", "b"] { try makeCapture(capture) }
        let session = openedAgain()
        let id = try scannedDocument(session, ["a", "b"])
        session.setLook(.blackAndWhite, for: try target(session, id, "a"))
        finishMaking(session, "b")
        finishMaking(session, "a")
        for one in [session, openedAgain()] {
            XCTAssertEqual(one.document(id)?.pages.map(\.look), ["blackAndWhite", nil])
        }
    }

    // MARK: Deleting

    func testDeletingAPageLeavesTheOthersAndItsScan() throws {
        for capture in ["a", "b", "c"] { try makeCapture(capture) }
        let session = openedAgain()
        let id = try scannedDocument(session, ["a", "b", "c"])
        for capture in ["a", "b", "c"] { finishMaking(session, capture) }
        XCTAssertNotNil(DocumentStore.thumbnail(documentID: id, capture: "b"))

        let gone = try target(session, id, "b")
        session.rescanTarget = gone
        session.deletePage(gone)
        assertPages(session, id, ["a", "c"])
        XCTAssertNil(session.rescanTarget)
        XCTAssertNil(DocumentStore.thumbnail(documentID: id, capture: "b"))
        XCTAssertNotNil(DocumentStore.thumbnail(documentID: id, capture: "c"))
        XCTAssertNotNil(savedPicture(DocumentStore.captureFolder("b")), "the scan itself is kept")
    }

    func testDeletingADocumentLeavesTheOthers() throws {
        let session = openedAgain()
        let kept = try scannedDocument(session, ["a"])
        let gone = try scannedDocument(session, ["b", "c"])
        session.deleteDocument(gone)
        XCTAssertEqual(session.documents.map(\.id), [kept])
        XCTAssertNil(session.currentID)
        XCTAssertNil(session.problem)
        XCTAssertEqual(openedAgain().documents.map(\.id), [kept])
        // The next scan starts a document; it does not bring the old one back.
        XCTAssertNotEqual(session.addPage(capture: "d", timeLimit: false).id, gone)
        XCTAssertEqual(openedAgain().documents.count, 2)
    }

    // MARK: All of it, then a relaunch

    func testEverythingChangedIsThereAfterOpeningAgain() throws {
        for capture in ["a", "b", "c"] { try makeCapture(capture) }
        let session = openedAgain()
        let id = try scannedDocument(session, ["a", "b", "c"])
        finishMaking(session, "a")
        finishMaking(session, "b", verdict: "check", mark: "look")
        finishMaking(session, "c")
        session.rename(id, to: "Recipes")
        session.movePage(try target(session, id, "c"), toStart: true)
        session.setLook(.clean, documentID: id)
        session.setPicture(.photo, for: try target(session, id, "b"))
        session.deletePage(try target(session, id, "a"))

        let before = try XCTUnwrap(session.document(id))
        let after = try XCTUnwrap(openedAgain().document(id))
        XCTAssertEqual(after.pages, before.pages)
        XCTAssertEqual(after.pages.map(\.capture), ["c", "b"])
        XCTAssertEqual(after.pages.map(\.mark), ["fine", "look"])
        XCTAssertEqual(after.pages.map(\.choice), [.flattened, .photo])
        XCTAssertEqual(after.name, "Recipes")
        XCTAssertFalse(after.nameIsDefault)
        XCTAssertEqual(after.look, "clean")
        // The date is kept to the second.
        XCTAssertEqual(after.created.timeIntervalSince(before.created), 0, accuracy: 1)
    }
}
