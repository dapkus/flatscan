// Presses the buttons that the tours (ScreensUITests) only look at, each checked by
// what it brings about: a count, a label, a state, the files handed to the system's
// sheet. Scans are of the simulated camera (-simCapture) with "Start by itself" off;
// the documents are the sample's (-uiScreens). Every test launches the app afresh,
// with an empty library and a new phone's settings.
//
// Not here, as a simulator has none of it: the flashlight's lamp, a printer, and what
// other programs do with a file that is shared or saved.

import UIKit
import XCTest

final class ButtonsUITests: AppUITestCase {
    // MARK: Scanning by hand

    /// The camera is too near the page, so no scan becomes good. One is ended by
    /// hand and is a page at once, with no question.
    func testShutterAndEndScan() {
        let signals = SimSignals(["scanning.yes", "pages.1"])
        // Two pictures a second: the scan's 4 s, by the camera's clock, last 30, so
        // that End scan is pressed in time on a slow machine too.
        launch(["-simCapture", "too-near", "-autoStart", "NO", "-simFrameRate", "2"], shots: "shutter")
        waitForCamera()

        startScan(signals)
        tap(buttons("End scan"), "End scan")
        expect("the scan ended by hand is page 1") { signals.heard("pages.1") }
        XCTAssertFalse(buttons("Retake").firstMatch.exists, "The scan ran out of time before End scan was pressed")
        expect("Done counts 1 page") { buttons("Done, 1 page").firstMatch.exists }
        shot("ended-by-hand")
    }

    /// A scan runs out of time and Retake drops it. One runs out of time and Keep
    /// makes it a page. Both stay in Captures.
    func testRetakeAndKeep() {
        let signals = SimSignals(["scanning.yes", "pages.1", "pages.2"])
        launch(["-simCapture", "too-near", "-autoStart", "NO"], shots: "time")
        waitForCamera()

        startScan(signals)
        expect("Retake and Keep are offered when time runs out") {
            pressable(buttons("Retake")) != nil && pressable(buttons("Keep")) != nil
        }
        shot("out-of-time")
        tap(buttons("Retake"), "Retake")
        expect("Retake goes back to the camera") {
            !buttons("Retake").firstMatch.exists && pressable(buttons("Shutter")) != nil
        }

        startScan(signals)
        expect("Keep is offered") { pressable(buttons("Keep")) != nil }
        XCTAssertFalse(signals.heard("pages.1"), "The scan that Retake dropped became a page")
        tap(buttons("Keep"), "Keep")
        expect("the kept scan is page 1") { signals.heard("pages.1") }
        expect("Done counts 1 page") { buttons("Done, 1 page").firstMatch.exists }

        tap(buttons("Manual"), "Manual")
        expect("both scans are in Captures") { buttons("Captures (2)").firstMatch.exists }
        XCTAssertFalse(signals.heard("pages.2"), "Two scans, one of them dropped, made two pages")
    }

    /// The flashlight's button changes its state (there is no lamp behind it here).
    /// Rescan replaces the page: two scans, still one page. Done shows the document,
    /// and its Add page puts the next scan on the end.
    func testFlashlightRescanAndAddPage() {
        let signals = SimSignals(["scanning.yes", "moment.page-1", "moment.page-2", "pages.1", "pages.2", "flattened"])
        launch(["-simCapture", "two-pages", "-autoStart", "NO"], shots: "rescan")
        waitForCamera()

        let torch = app.buttons.matching(identifier: "torchButton")
        XCTAssertEqual(torch.firstMatch.value as? String, "Off", "The flashlight starts off")
        tap(torch, "Flashlight")
        expect("the flashlight is on") { torch.firstMatch.value as? String == "On" }
        tap(torch, "Flashlight")
        expect("the flashlight is off again") { torch.firstMatch.value as? String == "Off" }

        expect("the camera is over page 1") { signals.heard("moment.page-1") }
        startScan(signals)
        expect("page 1 is scanned") { signals.heard("pages.1") }
        expect("page 1 is made", within: 180) { signals.heard("flattened") }
        expect("the page on the table is turned") { signals.heard("moment.page-2") }

        tap(buttons(starting: "Page 1,"), "Page 1 in the strip")
        expect("the page opens") { app.staticTexts["Page 1 of 1"].exists }
        tap(buttons("Rescan"), "Rescan")
        let replaces = app.staticTexts["The next scan replaces page 1."]
        expect("the camera says which page is replaced") { replaces.exists && pressable(buttons("Shutter")) != nil }
        shot("rescan-asked")
        startScan(signals)
        expect("the scan has replaced the page") { !replaces.exists }
        expect("the new page is made", within: 180) { signals.counts["flattened", default: 0] >= 2 }
        XCTAssertTrue(buttons("Done, 1 page").firstMatch.exists, "Not one page after a rescan. On screen: \(onScreen())")
        XCTAssertFalse(signals.heard("pages.2"), "The rescan added a page")

        tap(buttons("Done, 1 page"), "Done")
        expect("Done shows the document") { app.navigationBars["Document"].exists }
        tap(buttons("Add page"), "Add page")
        expect("Add page goes back to the camera") {
            !app.navigationBars["Document"].exists && pressable(buttons("Done, 1 page")) != nil
        }
        startScan(signals)
        expect("the scan is page 2 of the same document") { signals.heard("pages.2") }
        expect("Done counts 2 pages") { buttons("Done, 2 pages").firstMatch.exists }
        XCTAssertTrue(buttons("Documents (1)").firstMatch.exists, "Add page started another document. On screen: \(onScreen())")
        tap(buttons("Manual"), "Manual")
        expect("all three scans are in Captures") { buttons("Captures (3)").firstMatch.exists }
    }

    /// A Manual scan goes to Captures with its depth and photos, and is flattened.
    /// Process again makes the page once more. The opened Details scroll under
    /// their own header, not over it (0.15). Share hands over the scan's zip.
    func testManualScanProcessAgainAndDetails() {
        let signals = SimSignals(["scanning.yes", "moment.page-1", "flattened", "files.share-1-zip", "files.closed"])
        // Large letters, short of the accessibility sizes, so that Details have to scroll.
        launch(["-simCapture", "two-pages", "-autoStart", "NO",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"], shots: "manual")
        waitForCamera()
        tap(buttons("Manual"), "Manual")
        expect("no capture yet") { buttons("Captures (0)").firstMatch.exists }
        expect("the camera is over page 1") { signals.heard("moment.page-1") }
        tap(buttons("Shutter"), "the shutter")
        expect("the scan is in Captures") { buttons("Captures (1)").firstMatch.exists }
        expect("the scan is flattened", within: 180) { signals.heard("flattened") }

        tap(buttons("Captures (1)"), "Captures")
        let holds = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[1-9][0-9]* depth, [1-9][0-9]* stills.*"))
        expect("the scan has depth and photos") { holds.firstMatch.exists }
        shot("captures")
        tap(buttons("Show flattened"), "Show flattened")
        tap(app.buttons.matching(identifier: "moreMenu"), "More")
        tap(buttons("Process again"), "Process again")
        expect("the page is made once more", within: 180) { signals.counts["flattened", default: 0] >= 2 }

        checkDetailsStayUnderTheirHeader()

        closePage(under: "Captures")
        tap(buttons("Share"), "Share, on the scan's row")
        expect("the share sheet has the scan's zip") { signals.heard("files.share-1-zip") }
        shot("share-zip")
        closeFilesSheet(signals)
    }

    /// The notes are scrolled up, and the strip that holds the word "Details" must
    /// look as it did before.
    private func checkDetailsStayUnderTheirHeader() {
        tap(buttons("Details"), "Details")
        let first = words(starting: "Flattened: the photo")
        expect("Details open") { first.exists }
        // The word itself: the button of that name takes in the notes too, once open.
        guard let header = pressable(app.staticTexts.matching(NSPredicate(format: "label == 'Details'"))) else {
            XCTFail("Details lost its header. On screen: \(onScreen())")
            return
        }
        settle(first)
        let strip = header.frame.insetBy(dx: 0, dy: 1)
        let top = first.frame.minY
        let before = pixels(in: strip)
        shot("details")
        let finger = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: strip.midX, dy: strip.maxY + 150))
        finger.press(forDuration: 0.05, thenDragTo: finger.withOffset(CGVector(dx: 0, dy: -140)))
        expect("the notes scroll") { first.frame.minY < top - 20 }
        settle(first)
        shot("details-scrolled")
        XCTAssertEqual(header.frame.minY, strip.minY - 1, accuracy: 1, "The header itself moved")
        let after = pixels(in: strip)
        XCTAssertGreaterThan(before.count, 1000, "The header was not in the picture")
        XCTAssertEqual(before.count, after.count)
        let changed = zip(before, after).filter { abs(Int($0) - Int($1)) > 40 }.count
        XCTAssertLessThanOrEqual(changed, before.count / 500, "The notes are drawn over the header of Details")
    }

    /// The screen's brightness in a part of it, a byte a pixel.
    private func pixels(in part: CGRect) -> [UInt8] {
        let image = XCUIScreen.main.screenshot().image
        let area = CGRect(x: part.minX * image.scale, y: part.minY * image.scale,
                          width: part.width * image.scale, height: part.height * image.scale).integral
        guard let cut = image.cgImage?.cropping(to: area) else { return [] }
        var bytes = [UInt8](repeating: 0, count: cut.width * cut.height)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: cut.width, height: cut.height, bitsPerComponent: 8,
                                    bytesPerRow: cut.width, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(cut, in: CGRect(x: 0, y: 0, width: cut.width, height: cut.height))
        }
        return bytes
    }

    // MARK: A document

    /// Rotate turns the page for good: its sides change places. A page takes a look of
    /// its own, keeps it when it is moved, and loses it when the document is given one.
    /// Each other way to save or share hands over its files.
    func testRotateLooksMoveAndEverySave() {
        let saves = [("Save JPEGs…", "files.save-4-jpg"), ("Save PNGs…", "files.save-4-png"), ("Save text…", "files.save-1-txt"),
                     ("Save text as Markdown…", "files.save-1-md"), ("Share PDF…", "files.share-1-pdf")]
        let signals = SimSignals(saves.map { $0.1 } + ["files.closed"])
        launch(["-uiScreens", "YES"], shots: "document")
        openDocument("Sample letter")

        tap(buttons(starting: "Page 1,"), "Page 1")
        expect("the page opens") { app.staticTexts["Page 1 of 4"].exists }
        tap(buttons("Details"), "Details")
        expect("the page stands upright") { words(starting: "Picture: 216 × 279 mm").exists }
        let rotate = app.buttons.matching(identifier: "rotateButton")
        tap(rotate, "Rotate")
        expect("the page lies on its side") { words(starting: "Picture: 279 × 216 mm").exists }
        shot("rotated")

        tap(buttons("Look of this page: Original"), "the page's look")
        tap(buttons("Black & white"), "Black & white")
        expect("the page's look is Black & white") { pressable(buttons("Look of this page: Black & white")) != nil }
        expect("the page is shown in it") { words(starting: "Flattened, in the Black & white look.").exists }
        shot("page-look")
        closePage(under: "Document")

        // The sample's page 4 has a look of its own already.
        scroll(to: buttons("Greyscale"), "the document's looks")
        expect("the document names both pages") { words(containing: "Pages 1, 4 have looks of their own").exists }
        scroll(to: buttons(starting: "Page 1,"), "Page 1", back: true)
        pressable(buttons(starting: "Page 1,"))?.press(forDuration: 1.2)
        tap(buttons("Move down"), "Move down")
        scroll(to: buttons("Greyscale"), "the document's looks")
        expect("the page has moved, look and all") { words(containing: "Pages 2, 4 have looks of their own").exists }
        tap(buttons("Greyscale"), "Greyscale, for the document")
        expect("the document's look is Greyscale") { words(starting: "Greyscale: the clean page in grey.").exists }
        XCTAssertFalse(words(containing: "of their own").exists, "A page kept its own look when the document was given one")
        shot("document-look")

        for (label, files) in saves {
            scroll(to: buttons(label), label)
            tap(buttons(label), label)
            expect("\(label) hands over \(files)") { signals.heard(files) }
            shot(String(files.dropFirst("files.".count)))
            closeFilesSheet(signals)
        }
    }

    /// A new name is in the list of documents. "Add page after" says where the next
    /// page will go, and "Add at end" takes that back.
    func testRenameAndAddAfter() {
        launch(["-uiScreens", "YES"], shots: "rename")
        openDocument("Sample letter")
        let name = app.textFields["Document name"]
        expect("the name can be changed") { name.exists && name.isHittable }
        // At its end, past the last letter.
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + "Invoices\n")
        expect("the name is typed") { name.value as? String == "Invoices" }
        tap(app.navigationBars["Document"].buttons.matching(NSPredicate(format: "label == 'Documents' OR label == 'Back'")), "the way back")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Invoices'"))
        expect("the list has the new name") { pressable(row) != nil }
        shot("renamed")

        tap(row, "the renamed document")
        expect("it opens") { app.navigationBars["Document"].exists }
        expect("its pages are there") { pressable(buttons(starting: "Page 1,")) != nil }
        pressable(buttons(starting: "Page 1,"))?.press(forDuration: 1.2)
        tap(buttons("Add page after"), "Add page after")
        let after = app.staticTexts["Adding after page 1."]
        expect("the camera says where the page goes") { after.exists && pressable(buttons("Shutter")) != nil }
        shot("add-after")
        tap(buttons("Add at end"), "Add at end")
        expect("the next page goes to the end again") { !after.exists }
    }

    /// Two documents are ticked and shared, a PDF each; one is ticked and deleted.
    func testSelectShareAndDeleteDocuments() {
        let signals = SimSignals(["files.share-2-pdf", "files.closed"])
        launch(["-uiScreens", "YES", "-uiScreensMore", "YES"], shots: "select")
        openLibrary()
        tap(buttons("Select"), "Select")
        tap(buttons("Select all"), "Select all")
        expect("both are ticked") { app.navigationBars["2 selected"].exists }
        shot("all")
        tap(buttons("Share PDFs"), "Share PDFs")
        expect("the share sheet has two PDFs") { signals.heard("files.share-2-pdf") }
        closeFilesSheet(signals)
        tap(buttons("Select none"), "Select none")
        expect("none is ticked") { app.navigationBars["Documents"].exists }

        let second = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Second letter'"))
        tap(second, "the second document's row")
        expect("one is ticked") { app.navigationBars["1 selected"].exists }
        guard let delete = pressable(buttons("Delete")) else {
            XCTFail("Delete cannot be pressed. On screen: \(onScreen())")
            return
        }
        let bar = delete.frame
        delete.tap()
        expect("the app asks first") { app.staticTexts["Delete 1 document?"].exists }
        shot("ask")
        XCTAssertTrue(second.firstMatch.exists, "The document went before the question was answered")
        // The question's Delete, not the one under the list.
        var answer: XCUIElement?
        expect("the question has a Delete") {
            answer = buttons("Delete").allElementsBoundByIndex.first { $0.exists && $0.frame != bar && $0.isHittable }
            return answer != nil
        }
        answer?.tap()
        expect("the document is gone") { !second.firstMatch.exists }
        expect("the other is still there") {
            app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Sample letter'")).firstMatch.exists
        }
        tap(app.navigationBars["Documents"].buttons.matching(NSPredicate(format: "label == 'Done'")), "Done")
        expect("one document is left") { buttons("Documents (1)").firstMatch.exists }
    }

    // MARK: Settings

    /// Free up space says what it would remove, removes it, and has nothing more to
    /// do. Of the sample's ten scans the newest six are kept whole; four hold 2 MB each.
    func testFreeUpSpace() {
        launch(["-uiScreens", "YES", "-uiScreensMore", "YES"], shots: "storage")
        openSettings()
        let freeUp = buttons("Free up space…")
        scroll(to: freeUp, "Free up space…")
        /// "FlatScan holds 14 MB", without what is free on the machine.
        func holds() -> String {
            let line = words(starting: "FlatScan holds")
            return line.exists ? (line.label.components(separatedBy: " · ").first ?? "") : ""
        }
        let before = holds()
        XCTAssertFalse(before.isEmpty, "Nothing says how much the app holds")
        tap(freeUp, "Free up space…")
        let question = app.alerts["Free up space"]
        expect("it says what would go") {
            question.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "4 older scan(s): 8.0 MB")).firstMatch.exists
        }
        shot("ask")
        tap(question.buttons.matching(NSPredicate(format: "label == 'Remove 8.0 MB'")), "Remove 8.0 MB")
        expect("the app holds less") { !question.exists && !holds().isEmpty && holds() != before }
        shot("freed")
        tap(freeUp, "Free up space…, again")
        expect("there is nothing more to remove") {
            question.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "nothing it can safely remove")).firstMatch.exists
        }
        tap(question.buttons.matching(NSPredicate(format: "label == 'OK'")), "OK")
        expect("the alert closes") { !question.exists }
    }

    /// The Test sheets screen: the paper, the ruler's two readings, and Scan, which
    /// closes it and leaves the next scan's note. Print and Share are there; what they
    /// open is the system's.
    func testTestSheets() {
        launch(["-uiScreens", "YES"], shots: "sheets")
        openSettings()
        scroll(to: buttons("Print and scan…"), "Print and scan…")
        tap(buttons("Print and scan…"), "Print and scan…")
        let bar = app.navigationBars["Test sheets"]
        expect("the Test sheets screen opens") { bar.exists }
        shot("top")
        scroll(to: buttons("A4"), "the paper")
        tap(buttons("A4"), "A4")
        expect("A4 is chosen") { buttons("A4").firstMatch.isSelected }
        for label in ["Print the four sheets", "Share or save the PDF"] {
            scroll(to: buttons(label), label)
            XCTAssertTrue(pressable(buttons(label))?.isEnabled == true, "\(label) cannot be pressed")
        }
        func field(_ empty: String) -> XCUIElement {
            app.textFields.matching(NSPredicate(format: "placeholderValue == %@", empty)).firstMatch
        }
        // Both clear of where the keyboard comes up.
        for _ in 1...6 where !(field("200.0").exists && field("200.0").frame.maxY < app.windows.firstMatch.frame.height * 0.55) {
            drag(from: 0.6, to: 0.35)
        }
        for (empty, reading) in [("150.0", "150.2"), ("200.0", "199.8")] {
            expect("the field for \(empty) mm can be typed in") { field(empty).exists && field(empty).isHittable }
            field(empty).tap()
            field(empty).typeText(reading)
        }
        let ticks = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Looks right'"))
        expect("both readings look right") { ticks.count >= 2 }
        shot("measured")
        scroll(to: buttons("Scan sheet A, Flat"), "the first scan to make")
        tap(buttons("Scan sheet A, Flat"), "Scan this")
        expect("the screen closes") { !bar.exists }
        let note = app.textFields.matching(NSPredicate(format: "value BEGINSWITH 'sheet A; flat; bars 150.2/199.8; paper A4'")).firstMatch
        for _ in 1...12 where !note.exists { drag(from: 0.4, to: 0.8) }
        expect("the next scan's note says which sheet it is", within: 10) { note.exists }
        shot("note")
    }

    /// "Scan" and "Manual" take at every tap while the camera reads. The readings redrew
    /// the switch many times a second, and a redraw at the wrong moment put the old choice
    /// back. Sixteen taps, so that such a fault cannot pass by luck.
    func testScanAndManualTakeEveryTap() {
        launch(["-simCapture", "two-pages", "-autoStart", "NO"], shots: "mode")
        waitForCamera()
        // Each mode has its own button for what was scanned.
        let manual = buttons("Captures (0)").firstMatch
        var lost = 0
        for _ in 1...8 {
            for (mode, isManual) in [("Manual", true), ("Scan", false)] {
                tap(buttons(mode), mode)
                if !comes(within: 6, { manual.exists == isManual }) { lost += 1 }
            }
        }
        XCTAssertEqual(lost, 0, "Taps on Scan and Manual were lost (of 16)")
    }

    /// The row of a page "worth a look" opens the page wherever it is pressed. Beside
    /// the words, a press did nothing (the book's test found it).
    func testAMarkedPageOpensAllAlongItsRow() {
        launch(["-uiScreens", "YES", "-uiScreensMore", "YES"], shots: "marked")
        openDocument("Second letter")
        for along in [0.5, 0.9, 0.1] {
            var row: XCUIElement?
            expect("the page's row can be pressed") {
                row = pressable(buttons("Page 1, worth a look"))
                return row != nil
            }
            row?.coordinate(withNormalizedOffset: CGVector(dx: along, dy: 0.5)).tap()
            expect("the page opens, pressed at \(along) of its row") { app.staticTexts["Page 1 of 1"].exists }
            closePage(under: "Document")
        }
    }

    // MARK: Pieces

    private func openSettings() {
        tap(buttons("Settings"), "Settings")
        expect("Settings opens") { app.navigationBars["Settings"].exists }
    }

    /// Until the simulated camera shows a picture and the launch picture has gone.
    private func waitForCamera() {
        let camera = app.descendants(matching: .any).matching(identifier: "simCamera").firstMatch
        expect("the simulated camera shows a picture") { camera.exists && pressable(buttons("Shutter")) != nil }
    }

    /// Presses the shutter; a scan must start.
    private func startScan(_ signals: SimSignals) {
        let before = signals.counts["scanning.yes", default: 0]
        tap(buttons("Shutter"), "the shutter")
        expect("the shutter starts a scan") { signals.counts["scanning.yes", default: 0] > before }
    }
}
