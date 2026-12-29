// A saving or sharing started while pages are still being made waits for them.

import PDFKit
import XCTest
@testable import FlatScanCapture

final class ExportRunTests: ExportTestCase {
    private var session: DocumentSession!
    private let job = ExportRun()
    private var results: [ExportResult] = []
    /// What the flattener has in hand, as `AppModel.isBeingMade` tells it.
    private var inTheMaking: Set<String> = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        session = openedAgain()
    }

    override func tearDownWithError() throws {
        job.cancel()
        session = nil
        try super.tearDownWithError()
    }

    private func start(_ id: String, _ kind: ExportKind = .pdf) {
        job.start([id], in: session, beingMade: { self.inTheMaking.contains($0) }, making: "Making",
                  make: { DocumentExporter.make(kind, document: $0[0], completion: $1) }) { self.results.append($0) }
    }

    /// The one answer of the run, and that nothing is said to be going on after it.
    private func answer(file: StaticString = #filePath, line: UInt = #line) throws -> ExportResult {
        waitUntil("the files", seconds: 60, file: file, line: line) { !results.isEmpty }
        XCTAssertEqual(results.count, 1, file: file, line: line)
        XCTAssertNil(job.progress, file: file, line: line)
        return results[0]
    }

    /// "a" is done; "b" is waiting, with the picture the flattener saves first: not read, on its side.
    private func onePageLeft() throws -> String {
        try makePage("a", lines: Self.notes)
        let half = try makePage("b")
        XCTAssertTrue(PageTurn.turnFile(half.appendingPathComponent(FlattenFiles.flattened), quarterTurnsClockwise: 3))
        let id = try scannedDocument(session, ["a", "b"])
        session.rename(id, to: "Papers")
        finishMaking(session, "a")
        return id
    }

    func testAnExportWaitsForAPageStillBeingMadeAndHasItWhole() throws {
        let id = try onePageLeft()
        start(id)
        XCTAssertEqual(job.progress, "Finishing 1 page…")
        letRun(0.5)
        XCTAssertEqual(results.count, 0, "it did not wait")
        XCTAssertEqual(job.progress, "Finishing 1 page…")

        try makePage("b", width: 220, lines: Self.leftColumn)
        finishMaking(session, "b")
        let result = try answer()
        XCTAssertNil(result.note)
        let pdf = try XCTUnwrap(PDFDocument(url: onlyFile(result, named: "Papers.pdf")))
        XCTAssertEqual(pdf.pageCount, 2)
        let second = try XCTUnwrap(pdf.page(at: 1))
        try assertPage(second, width: 396, height: 504)
        try assertText(second, Self.leftColumn)
    }

    func testNothingToWaitForIsMadeAtOnce() throws {
        let id = try onePageLeft()
        session.deletePage(try target(session, id, "b"))
        start(id)
        XCTAssertEqual(job.progress, "Making")
        _ = try onlyFile(answer(), named: "Papers.pdf")
    }

    /// Several documents: every page of each is waited for, and counted.
    func testSharingSeveralWaitsForAll() throws {
        let first = try onePageLeft()
        let second = try scannedDocument(session, ["c"])
        session.rename(second, to: "Letter")
        try makePage("c", lines: Self.notes)
        job.start([first, second], in: session, beingMade: { _ in false }, making: "Making",
                  make: DocumentExporter.makePDFs) { self.results.append($0) }
        XCTAssertEqual(job.progress, "Finishing 2 pages…")
        finishMaking(session, "c")
        waitUntil("the count") { job.progress == "Finishing 1 page…" }
        try makePage("b", lines: Self.notes)
        finishMaking(session, "b")
        let result = try answer()
        XCTAssertNil(result.note)
        XCTAssertEqual(result.urls.map { PDFDocument(url: $0)?.pageCount }, [2, 1])
    }

    /// A page that cannot be made does not hold up the others, and is named.
    func testAPageThatFailsIsLeftOutAndSaid() throws {
        let id = try onePageLeft()
        try FileManager.default.removeItem(at: DocumentStore.captureFolder("b").appendingPathComponent(FlattenFiles.flattened))
        start(id, .jpegs)
        XCTAssertEqual(job.progress, "Finishing 1 page…")
        session.pageFlattened(capture: "b", verdict: nil, succeeded: false)
        let result = try answer()
        _ = try onlyFile(result, named: "Papers-01.jpg")
        XCTAssertEqual(result.note, "Page 2 has no flattened picture and was left out.")
    }

    func testCancelStopsTheWaitAndTheExport() throws {
        let id = try onePageLeft()
        start(id)
        job.cancel()
        XCTAssertNil(job.progress)
        try makePage("b", lines: Self.notes)
        finishMaking(session, "b")
        letRun(0.5)
        XCTAssertEqual(results.count, 0)

        // Cancelled while the file is being made: it is not offered either.
        start(id)
        XCTAssertEqual(job.progress, "Making")
        job.cancel()
        letRun(0.5)
        XCTAssertEqual(results.count, 0)

        // The next one is as any other.
        start(id)
        _ = try onlyFile(answer(), named: "Papers.pdf")
    }

    /// "Adjust edges" or "Process again": the page stands as done, with its old picture.
    func testAPageBeingMadeAgainIsWaitedFor() throws {
        let id = try onePageLeft()
        try makePage("b", lines: Self.notes)
        finishMaking(session, "b")
        inTheMaking = ["b"]
        start(id, .jpegs)
        letRun(0.3)
        XCTAssertEqual(results.count, 0)
        XCTAssertEqual(job.progress, "Finishing 1 page…")
        try makePage("b", width: 230)
        inTheMaking = []
        finishMaking(session, "b")
        XCTAssertEqual(try answer().urls.map { try opened($0).width }, [200, 230])
    }

    /// The document is saved as it stands at the end of the wait, under the name its first page gives it.
    func testChangesDuringTheWaitCount() throws {
        try makePage("a", width: 210)
        for capture in ["b", "c"] { try makePage(capture, lines: Self.notes) }
        let id = try scannedDocument(session, ["a", "b", "c"])
        finishMaking(session, "a")
        start(id, .jpegs)
        session.movePage(try target(session, id, "a"), toStart: false)
        session.pageFlattened(capture: "b", verdict: "good", succeeded: true, mark: "fine")
        // The last page waited for is taken out.
        session.deletePage(try target(session, id, "c"))
        let result = try answer()
        XCTAssertEqual(result.urls.map(\.lastPathComponent), ["Garden club notes-01.jpg", "Garden club notes-02.jpg"])
        XCTAssertEqual(try result.urls.map { try opened($0).width }, [200, 210])
    }

    func testDeletingTheDocumentEndsTheWait() throws {
        let id = try onePageLeft()
        start(id)
        session.deleteDocument(id)
        waitUntil("the end") { job.progress == nil }
        letRun(0.3)
        XCTAssertEqual(results.count, 0)
    }

    /// The app itself: a page left over from the last launch is made, or here fails (its
    /// scan is empty), and the export goes on.
    func testTheAppsOwnFlattenerEndsTheWait() throws {
        let id = try onePageLeft()
        try FileManager.default.removeItem(at: DocumentStore.captureFolder("b").appendingPathComponent(FlattenFiles.flattened))
        let model = AppModel()
        job.start([id], in: model.documents, beingMade: model.isBeingMade, making: "Making",
                  make: { DocumentExporter.make(.pdf, document: $0[0], completion: $1) }) { self.results.append($0) }
        XCTAssertEqual(job.progress, "Finishing 1 page…")
        XCTAssertEqual(try answer().note, "Page 2 has no flattened picture and was left out.")

        // Made again, a page counts as unfinished from the moment it is asked for.
        model.flatten(captureFolder: DocumentStore.captureFolder("b"), copyAfter: false)
        XCTAssertTrue(model.isBeingMade("b"))
        waitUntil("the flattener") { !model.isBeingMade("b") }
    }
}
