// Documents on disk: those older versions saved, those that cannot be read, and
// a disk that refuses. The manifests below are written by hand after what each
// version wrote (App/FlatScanCapture/DocumentModel.swift in the git history).

import XCTest
@testable import FlatScanCapture

final class DocumentStorageTests: LibraryTestCase {
    // MARK: Documents saved by older versions

    /// 14 December: the first documents. No marks, looks, pictures or book pages.
    private let first = """
    {
      "created" : "2026-12-14T10:20:30Z",
      "id" : "old",
      "name" : "Scan 2026-12-14 10.20",
      "nameIsDefault" : true,
      "pages" : [
        { "capture" : "a", "id" : "p1", "replaced" : [], "state" : "done", "timeLimit" : false, "verdict" : "good" },
        { "capture" : "b2", "id" : "p2", "replaced" : ["b"], "state" : "done", "timeLimit" : false, "verdict" : "check" },
        { "capture" : "c", "id" : "p3", "replaced" : [], "state" : "done", "timeLimit" : true, "verdict" : "good" },
        { "capture" : "d", "id" : "p4", "replaced" : [], "state" : "failed", "timeLimit" : false },
        { "capture" : "e", "id" : "p5", "replaced" : [], "state" : "waiting", "timeLimit" : false }
      ]
    }
    """

    func testTheFirstDocumentsOpen() throws {
        try writeManifest(first, id: "old")
        let session = openedAgain()
        let document = try XCTUnwrap(session.document("old"))
        XCTAssertEqual(document.name, "Scan 2026-12-14 10.20")
        XCTAssertTrue(document.nameIsDefault)
        XCTAssertEqual(document.created, ISO8601DateFormatter().date(from: "2026-12-14T10:20:30Z"))
        XCTAssertEqual(document.pages.map(\.id), ["p1", "p2", "p3", "p4", "p5"])
        XCTAssertEqual(document.pages[1].replaced, ["b"])
        // With no mark saved, the verdict and the time limit stand in.
        XCTAssertEqual(document.pages.map { $0.flag.level }, [.none, .look, .look, .poor, .none])
        XCTAssertEqual(document.pages.map { document.pageLook($0) }, Array(repeating: .original, count: 5))
        XCTAssertEqual(document.pages.map(\.choice), Array(repeating: .flattened, count: 5))
        XCTAssertEqual(document.pages[0].folder, DocumentStore.captureFolder("a"))
        XCTAssertEqual(DocumentStore.unreadableFolders(), [])

        // Changed and saved by this version, nothing of it is lost.
        session.rename("old", to: "Renamed")
        XCTAssertEqual(openedAgain().document("old")?.pages, document.pages)
    }

    /// At launch: a made page gets its mark from its saved numbers, a page made
    /// just before the app closed is done, one not made is made, and one whose scan
    /// is gone says so.
    func testTheFirstDocumentsPagesAreCaughtUpAtLaunch() throws {
        try writeManifest(first, id: "old")
        try makeCapture("a")
        try makeCapture("e", made: false)
        let expected = try XCTUnwrap(Flattener.savedMark(in: DocumentStore.captureFolder("a"))?.mark)
        XCTAssertEqual(openedAgain().resume().map(\.lastPathComponent), ["e"])
        XCTAssertEqual(openedAgain().document("old")?.pages.map(\.mark), [expected, nil, nil, nil, nil])

        try makePage(in: DocumentStore.captureFolder("e"))
        XCTAssertEqual(openedAgain().resume(), [])
        XCTAssertEqual(openedAgain().document("old")?.pages[4].state, .done)
        XCTAssertEqual(openedAgain().document("old")?.pages[4].mark, expected)

        try writeManifest(first, id: "old")
        try FileManager.default.removeItem(at: DocumentStore.captureFolder("e"))
        XCTAssertEqual(openedAgain().resume(), [])
        XCTAssertEqual(openedAgain().document("old")?.pages[4].state, .failed)
    }

    /// 15 December: marks, then looks. 22 December (0.29): the picture chosen.
    func testDocumentsWithMarksLooksAndPicturesOpen() throws {
        try writeManifest("""
        {
          "created" : "2026-12-22T08:00:00Z", "id" : "old", "look" : "clean", "name" : "Seed list", "nameIsDefault" : false,
          "pages" : [
            { "capture" : "a", "id" : "p1", "mark" : "poor", "markReason" : "Part of the page is outside the photo.",
              "replaced" : [], "state" : "done", "timeLimit" : false, "verdict" : "retake" },
            { "capture" : "b", "id" : "p2", "look" : "blackAndWhite", "mark" : "fine", "replaced" : [],
              "state" : "done", "timeLimit" : false, "verdict" : "good" },
            { "capture" : "c", "id" : "p3", "mark" : "fine", "picture" : "photo", "replaced" : [],
              "state" : "done", "timeLimit" : false, "verdict" : "good" }
          ]
        }
        """, id: "old")
        let document = try XCTUnwrap(openedAgain().document("old"))
        XCTAssertEqual(document.pages[0].flag.level, .poor)
        XCTAssertEqual(document.pages[0].flag.reason, "Part of the page is outside the photo.")
        XCTAssertEqual(document.pages.map { document.pageLook($0) }, [.clean, .blackAndWhite, .original])
        XCTAssertEqual(document.pages.map(\.choice), [.flattened, .flattened, .photo])
    }

    /// 23 December (0.35): a book's two pages, and a book joined that remembers their looks.
    func testDocumentsWithBookPagesOpen() throws {
        try writeManifest("""
        {
          "created" : "2026-12-23T08:00:00Z", "id" : "old", "name" : "A book", "nameIsDefault" : false,
          "pages" : [
            { "capture" : "a", "id" : "p1", "mark" : "fine", "replaced" : [], "spreadPage" : 0,
              "state" : "done", "timeLimit" : false, "verdict" : "good" },
            { "capture" : "a", "id" : "p2", "look" : "greyscale", "mark" : "fine", "replaced" : [], "spreadPage" : 1,
              "state" : "done", "timeLimit" : false, "verdict" : "good" },
            { "capture" : "b", "id" : "p3", "mark" : "fine", "replaced" : [], "spreadLooks" : [null, "clean"],
              "state" : "done", "timeLimit" : false, "verdict" : "good" }
          ]
        }
        """, id: "old")
        let session = openedAgain()
        let document = try XCTUnwrap(session.document("old"))
        XCTAssertEqual(document.pages.map { $0.folder.lastPathComponent }, ["spread-page1", "spread-page2", "b"])
        XCTAssertEqual(document.pages.map(\.thumbKey), ["a-page1", "a-page2", "b"])
        XCTAssertEqual(document.pages[2].spreadLooks, [nil, "clean"])
        XCTAssertTrue(session.hasBothPages(of: "a", documentID: "old"))
        XCTAssertFalse(session.hasBothPages(of: "b", documentID: "old"))
        session.rename("old", to: "The same book")
        XCTAssertEqual(openedAgain().document("old")?.pages, document.pages)
    }

    // MARK: Documents that cannot be read

    /// A key this version does not know is passed over. A manifest it cannot make
    /// sense of is told of and left alone, and until it can be read no scan is
    /// taken for unused.
    func testNewerAndDamagedDocuments() throws {
        try writeManifest("""
        { "created" : "2027-01-02T08:00:00Z", "id" : "newer", "name" : "Newer", "nameIsDefault" : false, "colour" : "red",
          "pages" : [ { "capture" : "a", "id" : "p1", "replaced" : [], "state" : "done", "timeLimit" : false, "stars" : 5 } ] }
        """, id: "newer")
        XCTAssertEqual(openedAgain().documents.map(\.name), ["Newer"])
        XCTAssertFalse(DocumentStore.pagesInUse().mayBePage("somewhere-else"))

        let damaged = "{ \"id\" : \"damaged\", \"pages\" : ["
        try writeManifest(damaged, id: "damaged")
        XCTAssertEqual(openedAgain().documents.map(\.id), ["newer"])
        XCTAssertEqual(DocumentStore.unreadableFolders(), ["damaged"])
        XCTAssertTrue(DocumentStore.pagesInUse().mayBePage("somewhere-else"))
        let file = DocumentStore.folder(for: "damaged").appendingPathComponent(DocumentStore.manifestName)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), damaged)
    }

    // MARK: A disk that refuses

    /// Nothing in the document's folder can be written or removed, until the test ends or `unlock`.
    private func lock(_ id: String) throws {
        try setModes(id, folder: 0o555, manifest: 0o444)
        addTeardownBlock { [weak self] in try? self?.unlock(id) }
    }

    private func unlock(_ id: String) throws { try setModes(id, folder: 0o755, manifest: 0o644) }

    private func setModes(_ id: String, folder: Int, manifest: Int) throws {
        let fm = FileManager.default
        let url = DocumentStore.folder(for: id)
        try fm.setAttributes([.posixPermissions: manifest],
                             ofItemAtPath: url.appendingPathComponent(DocumentStore.manifestName).path)
        try fm.setAttributes([.posixPermissions: folder], ofItemAtPath: url.path)
    }

    func testAChangeThatCannotBeSavedIsToldAndTheSavedDocumentStaysGood() throws {
        let session = openedAgain()
        let id = try scannedDocument(session, ["a", "b"])
        session.rename(id, to: "Before")
        XCTAssertNil(session.problem)

        try lock(id)
        session.rename(id, to: "After")
        XCTAssertNotNil(session.problem)
        session.problem = nil
        _ = session.addPage(capture: "c", timeLimit: false)
        XCTAssertNotNil(session.problem)
        let saved = try XCTUnwrap(openedAgain().document(id))
        XCTAssertEqual(saved.name, "Before")
        XCTAssertEqual(saved.pages.map(\.capture), ["a", "b"])

        // Room again: the next change saves what the last ones could not.
        try unlock(id)
        session.problem = nil
        session.setLook(.clean, documentID: id)
        XCTAssertNil(session.problem)
        XCTAssertEqual(openedAgain().document(id)?.name, "After")
        assertPages(session, id, ["a", "b", "c"])
    }

    func testADocumentThatCannotBeDeletedStaysInTheListAndThatIsTold() throws {
        let session = openedAgain()
        let id = try scannedDocument(session, ["a"])
        try lock(id)
        session.deleteDocument(id)
        XCTAssertNotNil(session.problem)
        XCTAssertEqual(session.documents.map(\.id), [id])
        XCTAssertEqual(session.currentID, id)
        XCTAssertEqual(openedAgain().documents.map(\.id), [id])

        try unlock(id)
        session.problem = nil
        session.deleteDocument(id)
        XCTAssertNil(session.problem)
        XCTAssertEqual(session.documents, [])
        XCTAssertEqual(openedAgain().documents, [])
    }
}
