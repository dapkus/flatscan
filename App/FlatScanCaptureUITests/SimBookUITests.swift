// Simulated sessions (-simCapture, SimCapturePlayer.swift) that are not one sheet
// after another: an open book, a hand that passes over a page, and the phone swung
// away and back. "Start by itself" is on; nothing here presses the shutter. The
// scripts are the kit's (SimCapture.swift), which plays them through the scan rules
// alone; here the app's recorder, Vision and the flattener take part.

import XCTest

final class SimBookUITests: AppUITestCase {
    /// An open book scans itself, whole, and is saved as its two pages. As the camera
    /// arrives, the left page is seen alone for a second: no scan may start on it.
    func testAnOpenBookScansItselfAsTwoPages() throws {
        let signals = SimSignals(["moment.one-page-covered", "moment.open-book", "scanning.yes", "pages.1", "pages.2", "pages.3",
                                  "flattened", "files.save-2-jpg", "files.closed"])
        launch(["-simCapture", "open-book"], shots: "book")
        expect("the book is over half covered", within: 90) { signals.heard("moment.one-page-covered") }
        shot("one-page")
        expect("a scan starts by itself", within: 90) { signals.heard("scanning.yes") }
        shot("scanning")
        let freeAt = signals.names.firstIndex(of: "moment.open-book"), scanAt = signals.names.firstIndex(of: "scanning.yes")
        XCTAssertNotNil(freeAt, "A scan started on one page of the book, while the other was covered")
        if let freeAt, let scanAt {
            XCTAssertLessThan(freeAt, scanAt, "A scan started on one page of the book, while the other was covered")
        }
        expect("the scan is kept") { signals.heard("pages.1") }
        expect("the scan is made into a page", within: 240) { signals.heard("flattened") }
        expect("the book is cut in two pages") { signals.heard("pages.2") }
        expect("Done counts 2 pages") { buttons("Done, 2 pages").firstMatch.exists }
        shot("two-pages")

        tap(buttons("Done, 2 pages"), "Done")
        expect("Done shows the document") { app.navigationBars["Document"].exists }
        for number in [1, 2] { checkBookPage(number) }
        scroll(to: buttons("Save JPEGs…"), "Save JPEGs…")
        tap(buttons("Save JPEGs…"), "Save JPEGs…")
        expect("two pictures are saved") { signals.heard("files.save-2-jpg") }
        closeFilesSheet(signals)
        XCTAssertEqual(signals.counts["scanning.yes"], 1, "The book was scanned more than once")
        XCTAssertFalse(signals.heard("pages.3"), "The book became more than two pages")

        // Opened again (without -simCapture, which would empty the library).
        app.terminate()
        launch([], shots: "book-again")
        openLibrary()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '2 pages' AND NOT (label BEGINSWITH 'Done')"))
        tap(row, "the book's document")
        expect("the document opens") { app.navigationBars["Document"].exists }
        for number in [1, 2] {
            expect("page \(number) is there after a new launch") { pressable(buttons(starting: "Page \(number),")) != nil }
        }
        shot("pages")
    }

    private func openTry(_ number: Int, of count: Int) {
        tap(buttons(starting: "Page \(number),"), "Page \(number)")
        expect("page \(number) opens") { app.staticTexts["Page \(number) of \(count)"].exists }
    }

    /// TRIAL: pages opened one after the other, and what becomes of each press.
    private func trialRounds(_ count: Int, _ signals: SimSignals) {
        var said: [String] = []
        for round in 0..<16 {
            let number = round % 2 + 1
            let opened = { self.app.staticTexts["Page \(number) of \(count)"].exists }
            let heard = { "heard \(signals.counts["page-pressed", default: 0]) closed \(signals.counts["page-closed", default: 0])" }
            tap(buttons(starting: "Page \(number),"), "Page \(number)")
            if !comes(within: 6, opened) {
                said.append("round \(round) press 1 lost, \(heard())")
                pressable(buttons(starting: "Page \(number),"))?.tap()
                if !comes(within: 6, opened) {
                    said.append("press 2 lost, \(heard())")
                    let other = 3 - number
                    pressable(buttons(starting: "Page \(other),"))?.tap()
                    let otherOpens = comes(within: 6) { self.app.staticTexts["Page \(other) of \(count)"].exists }
                    said.append("other page \(otherOpens ? "opens" : "lost"), \(heard())")
                    if !otherOpens { break }
                }
            }
            let done = app.buttons.matching(identifier: "resultDoneButton")
            tap(done, "Done")
            expect("closes") { !done.firstMatch.exists }
        }
        XCTAssertEqual(said, [], "TRIAL")
    }

    func testTrialSample() {
        let signals = SimSignals(["page-pressed", "page-closed"])
        launch(["-uiScreens", "YES"], shots: "trial")
        openDocument("Sample letter")
        trialRounds(4, signals)
    }

    func testTrialBook() {
        let signals = SimSignals(["page-pressed", "page-closed", "pages.2"])
        launch(["-simCapture", "open-book"], shots: "trial")
        expect("two pages", within: 300) { signals.heard("pages.2") }
        tap(buttons("Done, 2 pages"), "Done")
        trialRounds(2, signals)
    }

    /// The page is half the book: about 128 × 190 mm, whichever way it lies.
    private func checkBookPage(_ number: Int) {
        openTry(number, of: 2)
        let details = words(starting: "Picture: ")
        if !comes(within: 2, { details.exists }) { tap(buttons("Details"), "Details") }
        expect("Details give the picture's size") { details.exists }
        shot("page-\(number)")
        let said = details.label
        let sides = said.dropFirst("Picture: ".count).components(separatedBy: " mm").first?
            .components(separatedBy: " × ").compactMap { Double($0) }.sorted() ?? []
        XCTAssertEqual(sides.count, 2, said)
        if sides.count == 2 {
            XCTAssertEqual(sides[0], 130, accuracy: 10, "Page \(number) is not half the book: \(said)")
            XCTAssertEqual(sides[1], 190, accuracy: 10, "Page \(number) is not as tall as the book: \(said)")
        }
        closePage(under: "Document")
    }

    /// The page is scanned, then a hand passes over it. It is the same page: it is not
    /// scanned again.
    func testAHandOverTheScannedPageStartsNoScan() {
        let signals = SimSignals(["moment.hand-over-the-page", "moment.page-1-again", "scanning.yes", "pages.1", "pages.2"])
        launch(["-simCapture", "hand-over"], shots: "hand")
        expect("the page is scanned by itself", within: 120) { signals.heard("pages.1") }
        expect("a hand passes over the page") { signals.heard("moment.hand-over-the-page") }
        expect("the hand is gone") { signals.heard("moment.page-1-again") }
        // Nothing is to happen now, so there is nothing to wait for. A scan would have
        // started 0.6 s after the hand was gone, or after 3 s at the latest.
        let again = comes(within: 12) { signals.counts["scanning.yes", default: 0] > 1 }
        shot("after-the-hand")
        XCTAssertFalse(again, "The page was scanned again after a hand passed over it")
        XCTAssertFalse(signals.heard("pages.2"), "The page landed twice")
        XCTAssertTrue(buttons("Done, 1 page").firstMatch.exists, "Not one page. On screen: \(onScreen())")
        XCTAssertTrue(words(containing: "Scanned. Turn the page").exists, "The screen no longer says the page is scanned. On screen: \(onScreen())")
    }

    /// The page is scanned, and the phone swung away and back over it: that asks for the
    /// page again, and it is scanned a second time.
    func testSwingingThePhoneAwayAndBackScansAgain() {
        let signals = SimSignals(["moment.away", "moment.page-1-again", "scanning.yes", "pages.1", "pages.2", "pages.3"])
        launch(["-simCapture", "swing-away"], shots: "swing")
        expect("the page is scanned by itself", within: 120) { signals.heard("pages.1") }
        expect("the phone is swung away") { signals.heard("moment.away") }
        XCTAssertFalse(signals.heard("pages.2"), "The page was scanned again before the phone moved")
        expect("the page is scanned again", within: 120) { signals.heard("pages.2") }
        XCTAssertEqual(signals.counts["scanning.yes"], 2, "Not two scans")
        expect("Done counts 2 pages") { buttons("Done, 2 pages").firstMatch.exists }
        shot("scanned-again")
    }
}
