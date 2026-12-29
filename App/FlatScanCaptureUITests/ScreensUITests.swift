// A tour of the app's screens in the simulator, at the default text size and
// at a large one. Each screen is attached to the test result as a screenshot
// (CI's app-screens job saves them). A few checks catch labels that wrap,
// shrink or are cut to "…", controls that overlap or cannot be pressed, as
// "Done" once broke as "Don" / "e" and later as a bare "…".
//
// The app is launched with -uiScreens, which gives it a sample document (see
// UIScreensSample.swift). The simulator has no camera: the picture is a
// placeholder.

import UIKit
import XCTest

final class ScreensUITests: XCTestCase {
    private var app: XCUIApplication!
    private var sizeName = ""
    private var shotNumber = 0
    private var textCategory: UIContentSizeCategory = .large
    /// How long a screen or control that must come may take to. Nothing here
    /// checks the app's speed: a wait ends as soon as the thing is there, and
    /// CI's machine has held the simulator up for tens of seconds.
    private let patience: TimeInterval = 30
    /// The tour at an accessibility text size.
    private var largeText: Bool { textCategory.isAccessibilityCategory }

    override func setUp() {
        super.setUp()
        // A failed check still lets the tour go on and take its screenshots.
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        // The next test starts upright.
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    func testScreensDefaultText() {
        tour(sizeName: "default", category: nil, textStyleCategory: .large)
    }

    func testScreensLargeText() {
        tour(sizeName: "axl", category: "UICTContentSizeCategoryAccessibilityXL",
             textStyleCategory: .accessibilityExtraLarge)
    }

    func testScreensLandscapeDefaultText() {
        landscapeTour(sizeName: "land", category: nil, textStyleCategory: .large)
    }

    func testScreensLandscapeLargeText() {
        landscapeTour(sizeName: "land-axl", category: "UICTContentSizeCategoryAccessibilityXL",
                      textStyleCategory: .accessibilityExtraLarge)
    }

    /// A book is cut into its two pages (and joined, and cut again, many times)
    /// while the page screen is open and being swiped. On 0.35 and 0.36 the app
    /// stopped: each page had a navigation bar of its own, and a page put in
    /// mid-swipe left one bar with another's title.
    func testPagesSplitWhileSwiping() {
        sizeName = "splitting"
        let signals = SimSignals(["split.done"])
        app = XCUIApplication()
        app.launchArguments = ["-uiScreens", "YES", "-uiScreensSplitting", "YES"]
        app.launch()
        let documentsButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Documents'")).firstMatch
        waitUntilHittable(documentsButton, timeout: patience)
        pause(1)
        // The scan screen's strip opens the page screen.
        tapFirstHittable(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page 2'")), what: "Page 2 in the strip")
        guard app.staticTexts["Page 2 of 3"].waitForExistence(timeout: patience) else {
            XCTFail("The book is not page 2 of 3 before it is cut. On screen: \(onScreen())")
            return
        }
        pause(1)

        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName("com.dapkus.flatscan.sim.ask.split" as CFString), nil, nil, true)
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5))
        pause(0.5)
        // The app changes the book once in each swipe, 25 times in all.
        let end = Date().addingTimeInterval(240)
        var swipes = 0
        while !signals.heard("split.done"), Date() < end {
            // Two on, two back, so that every page is passed.
            let onward = swipes % 4 < 2
            (onward ? right : left).press(forDuration: 0.01, thenDragTo: onward ? left : right,
                                          withVelocity: .fast, thenHoldForDuration: 0)
            swipes += 1
            guard app.state == .runningForeground else {
                XCTFail("The app stopped at swipe \(swipes), while the book was being cut into its pages")
                return
            }
            signals.wait(0.05)
        }
        print("Swipes while the book was cut and joined: \(swipes)")
        XCTAssertTrue(signals.heard("split.done"), "The book was not cut and joined to the end")
        XCTAssertGreaterThanOrEqual(swipes, 25, "Too few swipes to try the page screen")
        pause(2)
        shot("after")

        // Whole again: one bar, whose title follows the page on screen.
        let bars = app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Page '"))
        for _ in 0..<4 {
            guard let back = hittableNow(app.buttons.matching(labelled("Previous page"))), back.isEnabled else { break }
            back.tap()
            pause(1)
        }
        for number in 1...4 {
            XCTAssertTrue(app.staticTexts["Page \(number) of 4"].waitForExistence(timeout: patience),
                          "The title does not say page \(number) of 4. On screen: \(onScreen())")
            XCTAssertEqual(bars.count, 1, "The page screen has \(bars.count) navigation bars on page \(number)")
            if number < 4 {
                tapFirstHittable(app.buttons.matching(labelled("Next page")), what: "Next page")
                pause(1)
            }
        }
        tapFirstHittable(app.navigationBars.buttons.matching(labelled("Done")), what: "the page's Done")
        waitUntilHittable(documentsButton, timeout: patience)
        XCTAssertTrue(documentsButton.isHittable, "Done did not close the page screen")
        app.terminate()
    }

    /// Saving a document with a page still being made says so and waits. Cancel ends the
    /// wait. Files that are ready while a page is open are offered once it has closed.
    /// The sample's last page is finished when the test asks (UIScreensSample.swift).
    func testSavingWaitsForAnUnfinishedPage() {
        sizeName = "waiting"
        shotNumber = 0
        app = XCUIApplication()
        app.launchArguments = ["-uiScreens", "YES", "-uiScreensUnfinished", "YES"]
        app.launch()
        defer { app.terminate() }
        let documentsButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Documents'")).firstMatch
        waitUntilHittable(documentsButton, timeout: patience)
        pause(1)
        documentsButton.tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Sample letter'")).firstMatch
        if !row.waitForExistence(timeout: 10), documentsButton.isHittable { documentsButton.tap() }
        guard row.waitForExistence(timeout: patience) else {
            XCTFail("The sample document is not in the library. On screen: \(onScreen())")
            return
        }
        row.tap()
        let documentBar = app.navigationBars["Document"]
        guard documentBar.waitForExistence(timeout: patience) else {
            XCTFail("The document did not open. On screen: \(onScreen())")
            return
        }

        // To the end of the screen, where all of Save stands.
        let savePDF = app.buttons["Save PDF…"].firstMatch
        let last = app.buttons["Delete document"].firstMatch
        for _ in 1...8 {
            if last.exists, last.isHittable { break }
            app.swipeUp()
            pause(1)
        }
        XCTAssertTrue(app.staticTexts["1 page is still being made. Saving or sharing waits for it."].exists,
                      "Nothing says that a page is unfinished. On screen: \(onScreen())")

        let finishing = app.staticTexts["Finishing 1 page…"]
        let cancel = app.buttons["Cancel export"].firstMatch
        waitUntilHittable(savePDF, timeout: patience)
        savePDF.tap()
        XCTAssertTrue(finishing.waitForExistence(timeout: patience), "\"Finishing 1 page…\" never showed. On screen: \(onScreen())")
        shot("finishing")
        XCTAssertFalse(savePDF.isEnabled, "Save PDF can be pressed again during the wait")
        assertOnScreen(finishing, "Finishing 1 page…")
        guard cancel.exists, cancel.isHittable else {
            XCTFail("No Cancel beside \"Finishing 1 page…\". On screen: \(onScreen())")
            return
        }
        assertApart(finishing, cancel, "Finishing 1 page…", "Cancel")
        cancel.tap()
        waitUntil(patience) { !finishing.exists && savePDF.isEnabled }
        XCTAssertFalse(finishing.exists, "Cancel did not end the wait")
        XCTAssertTrue(savePDF.isEnabled, "Save PDF stays off after Cancel")
        shot("cancelled")

        // Again, and a page is opened during the wait.
        savePDF.tap()
        XCTAssertTrue(finishing.waitForExistence(timeout: patience), "\"Finishing 1 page…\" did not show again")
        let pages = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page 1,'"))
        for _ in 1...8 {
            if hittableNow(pages) != nil { break }
            app.swipeDown()
            pause(1)
        }
        tapFirstHittable(pages, what: "the document's Page 1")
        let pageTitle = app.staticTexts["Page 1 of 5"]
        XCTAssertTrue(pageTitle.waitForExistence(timeout: patience), "Page 1 did not open. On screen: \(onScreen())")

        // The system's save picker, or the sheet it comes in: its controls have not always
        // shown themselves to a test on CI (see openSavePicker).
        let window = app.windows.firstMatch.frame.width
        func pickerIsUp() -> Bool {
            if app.buttons.matching(labelled("Save")).firstMatch.exists { return true }
            return documentBar.exists && documentBar.frame.width < window - 8
        }
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName("com.dapkus.flatscan.sim.ask.finish" as CFString), nil, nil, true)
        // The PDF of five drawn pages takes a second or two.
        pause(10)
        shot("ready-under-a-page")
        XCTAssertTrue(pageTitle.exists && pageTitle.isHittable, "The open page went away when the files were ready")
        XCTAssertFalse(app.buttons.matching(labelled("Save")).firstMatch.exists, "The save picker came up over the open page")
        tapFirstHittable(app.navigationBars.buttons.matching(labelled("Done")), what: "the page's Done")
        waitUntil(60, pickerIsUp)
        pause(1)
        shot("offered")
        XCTAssertTrue(pickerIsUp(), "The files were not offered once the page had closed. On screen: \(onScreen())")
    }

    private func waitUntil(_ seconds: TimeInterval, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { pause(0.5) }
    }

    // MARK: The tour sideways

    /// The phone held sideways: the scan screen (the picture beside a column
    /// of controls), Manual mode, Documents, the sample document and its
    /// first page, with the scan screen's checks and the page's.
    private func landscapeTour(sizeName: String, category: String?, textStyleCategory: UIContentSizeCategory) {
        self.sizeName = sizeName
        textCategory = textStyleCategory
        shotNumber = 0
        app = XCUIApplication()
        app.launchArguments = ["-uiScreens", "YES"]
        if let category {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", category]
        }
        app.launch()
        // Turned to its left, the phone stands as the interface's landscape right.
        XCUIDevice.shared.orientation = .landscapeLeft

        let documentsButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Documents'")).firstMatch
        XCTAssertTrue(documentsButton.waitForExistence(timeout: patience), "The Documents button is missing")
        waitUntilHittable(documentsButton, timeout: patience)
        pause(2)
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, window.height, "The app did not turn sideways (\(window))")
        let bodyLine = UIFont.preferredFont(forTextStyle: .body,
                                            compatibleWith: UITraitCollection(preferredContentSizeCategory: textStyleCategory)).lineHeight
        checkScanScreen(bodyLine: bodyLine, documentsButton: documentsButton)
        checkSidewaysColumn(window: window, documentsButton: documentsButton)
        shot("scan")

        // Manual mode, then back.
        let manual = app.buttons["Manual"].firstMatch
        if manual.exists, manual.isHittable {
            let shutterInScan = app.buttons["Shutter"].firstMatch.frame
            manual.tap()
            pause(1)
            shot("manual")
            checkManualMode(shutterInScan: shutterInScan)
            let captures = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Captures'")).firstMatch
            checkLibraryButton(captures, word: "Captures")
            app.buttons["Scan"].firstMatch.tap()
            // Captures gives way to Documents.
            waitUntilHittable(documentsButton, timeout: patience)
            pause(1)
        } else {
            XCTFail("No Manual segment that can be pressed (\(sizeName) text)")
        }

        // Documents, and the sample document in it.
        documentsButton.tap()
        pause(1.5)
        shot("library")
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Sample letter'")).firstMatch
        if !row.waitForExistence(timeout: 10), documentsButton.exists, documentsButton.isHittable {
            // The tap was lost once on CI's slow machine, the sheet never
            // opening: once more.
            documentsButton.tap()
        }
        guard row.waitForExistence(timeout: patience) else {
            XCTFail("The sample document is not in the library (\(sizeName) text)")
            app.terminate()
            return
        }
        assertOnScreen(row, "The sample document's row")
        row.tap()
        let documentBar = app.navigationBars["Document"]
        let opened = documentBar.waitForExistence(timeout: patience)
        pause(1)
        shot("document")
        guard opened else {
            XCTFail("The document did not open from Documents (\(sizeName) text)")
            app.terminate()
            return
        }

        // A result: the document's first page.
        let pages = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page 1'"))
        guard pages.firstMatch.waitForExistence(timeout: patience) else {
            XCTFail("No Page 1 in the document (\(sizeName) text)")
            app.terminate()
            return
        }
        tapFirstHittable(pages, what: "the document's Page 1")
        pause(2)
        shot("page")
        var footer: [(XCUIElement, String)] = []
        for word in ["Rescan", "Delete"] {
            if let button = firstHittable(app.buttons.matching(labelled(word))) {
                assertOneLine(button, word, bodyLine: bodyLine, padding: 16)
                assertFullWidth(button, words: word, style: .body, word)
                assertOnScreen(button, word)
                footer.append((button, word))
            } else {
                XCTFail("The page's \(word) cannot be pressed (\(sizeName) text)")
            }
        }
        if footer.count == 2 {
            assertApart(footer[0].0, footer[1].0, footer[0].1, footer[1].1)
        }
        let rotate = app.buttons["rotateButton"].firstMatch
        let pageDone = app.buttons["resultDoneButton"].firstMatch
        XCTAssertTrue(rotate.exists && pageDone.exists, "No Rotate or Done on the page screen (\(sizeName) text)")
        if rotate.exists, pageDone.exists {
            assertApart(rotate, pageDone, "Rotate", "Done")
            assertOnScreen(rotate, "Rotate")
            assertOnScreen(pageDone, "Done")
        }
        // The picture gets the width: the picture choice sits in a column
        // beside it, on the trailing side, not above it.
        let choice = app.descendants(matching: .any).matching(identifier: "pictureChoice").firstMatch
        if choice.exists {
            let width = app.windows.firstMatch.frame.width
            XCTAssertGreaterThan(choice.frame.minX, width * 0.45,
                                 "The picture choice is not beside the picture (\(choice.frame)) at \(sizeName) text")
            assertOnScreen(choice, "The picture choice")
        } else {
            XCTFail("No picture choice on the page (\(sizeName) text)")
        }
        checkSidewaysChoices()
        checkSidewaysDetails()
        tapFirstHittable(app.navigationBars.buttons.matching(labelled("Done")), what: "the page's Done")
        pause(1.5)
        XCTAssertTrue(documentBar.waitForExistence(timeout: patience),
                      "The page's Done did not go back to the Document screen (\(sizeName) text)")
        shot("document-again")
        app.terminate()
    }

    /// Sideways, each picture's name can be read in full and pressed. At the
    /// accessibility sizes they are a menu's items.
    private func checkSidewaysChoices() {
        let words = ["Flattened", "Plain", "Photo"]
        if largeText {
            let menu = app.buttons.matching(NSPredicate(format: "identifier == 'pictureChoice' OR label == 'Picture'")).firstMatch
            guard menu.waitForExistence(timeout: patience) else {
                XCTFail("No picture menu sideways (\(sizeName) text)")
                return
            }
            menu.tap()
            pause(1)
            shot("page-picture-menu")
        }
        // The segments' own font, which does not grow with the text size.
        let font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        for word in words {
            let found = firstHittable(app.buttons.matching(labelled(word)))
            guard let found else {
                XCTFail("\(word) cannot be pressed sideways (\(sizeName) text)")
                continue
            }
            if !largeText {
                let needed = (word as NSString).size(withAttributes: [.font: font]).width
                XCTAssertGreaterThanOrEqual(found.frame.width, needed + 4,
                                            "\(word) has \(found.frame.width) pt, needs \(needed): cut to \"…\"?")
            }
        }
        if largeText {
            // Out of the menu, the page left as it was.
            tapFirstHittable(app.buttons.matching(labelled("Flattened")), what: "Flattened")
            pause(1)
            return
        }
        // Text is in the second row: only it is marked, then only Flattened.
        let text = app.buttons.matching(labelled("Text")).firstMatch
        let flattened = app.buttons.matching(labelled("Flattened")).firstMatch
        tapFirstHittable(app.buttons.matching(labelled("Text")), what: "the Text tab")
        pause(1)
        XCTAssertTrue(text.isSelected, "Text is not marked sideways")
        XCTAssertFalse(flattened.isSelected, "Flattened stays marked beside Text")
        shot("page-text")
        tapFirstHittable(app.buttons.matching(labelled("Flattened")), what: "Flattened")
        pause(1)
        XCTAssertTrue(flattened.isSelected, "Flattened is not marked again")
        XCTAssertFalse(text.isSelected, "Text stays marked beside Flattened")
    }

    /// Sideways, the opened Details scroll to their last line, clear of the
    /// buttons under the page.
    private func checkSidewaysDetails() {
        let choice = app.descendants(matching: .any).matching(identifier: "pictureChoice").firstMatch
        let rescan = firstHittable(app.buttons.matching(labelled("Rescan")))
        guard choice.exists, let rescan else {
            XCTFail("No picture choice or Rescan to find Details by (\(sizeName) text)")
            return
        }
        let window = app.windows.firstMatch.frame
        // A drag in the column's margin, clear of the controls in it.
        let across = choice.frame.minX - 8
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: across, dy: window.height * 0.7))
        let to = origin.withOffset(CGVector(dx: across, dy: window.height * 0.3))
        let bottom = rescan.frame.minY
        let last = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Picture: '")).firstMatch
        // Asking whether something scrolled off screen can be pressed fails
        // the test by itself ("Activation point invalid"): its place first.
        let top = app.buttons["rotateButton"].firstMatch.frame.maxY
        let shown = CGRect(x: 0, y: top, width: window.width, height: bottom + 1 - top)
        func inView(_ element: XCUIElement) -> Bool {
            guard element.exists else { return false }
            let frame = element.frame
            return shown.contains(CGPoint(x: frame.midX, y: frame.midY)) && element.isHittable
        }
        for _ in 1...10 {
            if inView(last), last.frame.maxY <= bottom { break }
            // The header is looked for only while the Details are shut: open,
            // it scrolls away under the bar.
            if !last.exists, let header = app.buttons.matching(labelled("Details")).allElementsBoundByIndex.last(where: inView) {
                header.tap()
            } else {
                from.press(forDuration: 0.05, thenDragTo: to)
            }
            pause(1)
        }
        shot("page-details")
        XCTAssertTrue(inView(last), "Details' last line cannot be reached sideways (\(sizeName) text)")
        if last.exists {
            XCTAssertLessThanOrEqual(last.frame.maxY, bottom + 1,
                                     "Details' last line runs under the page's buttons (\(last.frame)) at \(sizeName) text")
        }
    }

    /// Sideways, the controls stand in a column on the trailing side, the
    /// picture's buttons in its corners on the leading side, none over another.
    private func checkSidewaysColumn(window: CGRect, documentsButton: XCUIElement) {
        let shutter = app.buttons.matching(NSPredicate(format: "label == 'Shutter' OR label == 'End scan'")).firstMatch
        let done = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Done'")).firstMatch
        let gear = app.buttons["Settings"].firstMatch
        let scan = app.buttons["Scan"].firstMatch
        let manual = app.buttons["Manual"].firstMatch
        let torch = app.buttons["Flashlight"].firstMatch
        let details = app.buttons["Details"].firstMatch
        let cue = app.descendants(matching: .any).matching(identifier: "scanCue").firstMatch
        let column: [(XCUIElement, String)] = [(shutter, "the shutter"), (documentsButton, "Documents"), (done, "Done"),
                                               (gear, "Settings"), (scan, "Scan"), (manual, "Manual")]
        let picture: [(XCUIElement, String)] = [(torch, "the Flashlight"), (details, "Details"), (cue, "the instruction")]
        for (element, name) in column {
            XCTAssertTrue(element.exists, "\(name) is missing sideways (\(sizeName) text)")
            guard element.exists else { continue }
            assertOnScreen(element, name)
            XCTAssertGreaterThan(element.frame.midX, window.width * 0.55,
                                 "\(name) is not in the column on the trailing side (\(element.frame)) at \(sizeName) text")
        }
        for (element, name) in picture where element.exists {
            assertOnScreen(element, name)
            XCTAssertLessThan(element.frame.midX, window.width * 0.6,
                              "\(name) is not on the picture (\(element.frame)) at \(sizeName) text")
            for (other, otherName) in column {
                assertApart(element, other, name, otherName)
            }
        }
        assertApart(torch, details, "The Flashlight", "Details")
        assertApart(torch, cue, "The Flashlight", "the instruction")
        assertApart(gear, shutter, "Settings", "the shutter")
        assertApart(scan, documentsButton, "Scan", "Documents")
        assertApart(manual, documentsButton, "Manual", "Documents")
        // The shutter in the middle of the column, across and up and down.
        if shutter.exists, scan.exists {
            XCTAssertLessThan(abs(shutter.frame.midY - window.midY), window.height * 0.2,
                              "The shutter is not in the middle of the column (\(shutter.frame)) at \(sizeName) text")
        }
    }

    // MARK: The tour

    private func tour(sizeName: String, category: String?, textStyleCategory: UIContentSizeCategory) {
        self.sizeName = sizeName
        textCategory = textStyleCategory
        shotNumber = 0
        app = XCUIApplication()
        app.launchArguments = ["-uiScreens", "YES"]
        if let category {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", category]
        }
        app.launch()

        // The scan screen, once the launch picture has gone.
        let documentsButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Documents'")).firstMatch
        XCTAssertTrue(documentsButton.waitForExistence(timeout: patience), "The Documents button is missing")
        waitUntilHittable(documentsButton, timeout: patience)
        pause(1)
        let bodyLine = UIFont.preferredFont(forTextStyle: .body,
                                            compatibleWith: UITraitCollection(preferredContentSizeCategory: textStyleCategory)).lineHeight
        checkScanScreen(bodyLine: bodyLine, documentsButton: documentsButton)
        shot("scan")

        // Manual mode, then back.
        let manual = app.buttons["Manual"].firstMatch
        if manual.exists {
            let shutterInScan = app.buttons["Shutter"].firstMatch.frame
            manual.tap()
            pause(1)
            shot("manual")
            checkManualMode(shutterInScan: shutterInScan)
            let captures = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Captures'")).firstMatch
            checkLibraryButton(captures, word: "Captures")
            app.buttons["Scan"].firstMatch.tap()
            // Captures gives way to Documents.
            waitUntilHittable(documentsButton, timeout: patience)
            pause(1)
        } else {
            XCTFail("No Manual segment")
        }

        // Settings.
        let settings = app.buttons["Settings"].firstMatch
        if settings.exists {
            settings.tap()
            pause(1.5)
            shot("settings")
            checkSettings()
            shot("settings-foot")
            tapFirstHittable(app.navigationBars["Settings"].buttons.matching(labelled("Done")), what: "Settings' Done")
            pause(1)
        } else {
            XCTFail("No Settings button")
        }

        // The library, and the sample document in it.
        documentsButton.tap()
        pause(1.5)
        shot("library")
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Sample letter'")).firstMatch
        if !row.waitForExistence(timeout: 10), documentsButton.exists, documentsButton.isHittable {
            // The tap was lost once on CI's slow machine, the sheet never
            // opening: once more.
            documentsButton.tap()
        }
        guard row.waitForExistence(timeout: patience) else {
            XCTFail("The sample document is not in the library")
            return
        }
        row.tap()
        // The document's screen must open: a row that only turns grey once
        // passed here unnoticed, and nothing after it was reached.
        let documentBar = app.navigationBars["Document"]
        let opened = documentBar.waitForExistence(timeout: patience)
        pause(1)
        shot("document")
        guard opened else {
            XCTFail("Tapping the document's row in Documents did not open the Document screen (\(sizeName) text)")
            app.terminate()
            return
        }

        // A page, its look menu, its text.
        // The scan screen's strip, under the sheet, has a "Page 1" too: take
        // the document's row, the one that can be pressed.
        let pages = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page 1'"))
        if pages.firstMatch.waitForExistence(timeout: patience) {
            tapFirstHittable(pages, what: "the document's Page 1")
            pause(2)
            shot("page")
            // The footer's buttons: whole words on one line ("Res-/can" broke
            // over two lines at large text).
            for word in ["Rescan", "Delete"] {
                if let button = firstHittable(app.buttons.matching(labelled(word))) {
                    assertOneLine(button, word, bodyLine: bodyLine, padding: 16)
                    assertFullWidth(button, words: word, style: .body, word)
                    assertOnScreen(button, word)
                } else {
                    XCTFail("The page's \(word) cannot be pressed (\(sizeName) text)")
                }
            }
            let lookMenu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Look of this page'")).firstMatch
            if lookMenu.exists {
                lookMenu.tap()
                pause(1)
                shot("page-look-menu")
                // Close the menu without choosing: a tap in the bar, on the
                // empty stretch before Rotate. The tap can reach what lies
                // under it, and lower down that is the picture choice.
                let rotateFrame = app.buttons["rotateButton"].firstMatch.frame
                let middle = app.windows.firstMatch.frame.midX
                app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: middle, dy: rotateFrame.midY)).tap()
                pause(1)
            } else {
                XCTFail("No look menu on the page")
            }
            checkPictureChoice(pages: pages, documentBar: documentBar)
            // At accessibility sizes the tabs are a menu (segments do not
            // grow with the text): open it, then choose Text.
            let pictureQuery = NSPredicate(format: "identifier == 'pictureChoice' OR label == 'Picture'")
            let pictureMenu = app.buttons.matching(pictureQuery).firstMatch
            if largeText {
                XCTAssertTrue(pictureMenu.exists, "The picture choice is not a menu at \(sizeName) text")
                if pictureMenu.exists {
                    XCTAssertTrue(spoken(pictureMenu).contains("Flattened"),
                                  "The picture menu reads \"\(spoken(pictureMenu))\" (\(sizeName) text)")
                    pictureMenu.tap()
                    pause(1)
                }
            }
            tapFirstHittable(app.buttons.matching(labelled("Text")), what: "the Text tab")
            pause(1.5)
            shot("page-text")
            // Copy, Share and PDF: words when they fit, else symbols alone,
            // never words cut to "C…".
            for word in ["Copy", "Share", "PDF"] {
                if let button = firstHittable(app.buttons.matching(labelled(word))) {
                    assertOnScreen(button, word)
                    if !largeText {
                        assertFullWidth(button, words: word, style: .callout, word)
                    }
                } else {
                    XCTFail("The Text tab's \(word) cannot be pressed (\(sizeName) text)")
                }
            }
            let textOpen = largeText
                ? spoken(app.buttons.matching(pictureQuery).firstMatch).contains("Text")
                : app.buttons.matching(labelled("Text")).allElementsBoundByIndex.contains { $0.isSelected }
            XCTAssertTrue(textOpen, "The Text tab did not open (\(sizeName) text)")
            // The Shape tab: the sample page has a saved shape.
            if largeText { pictureMenu.tap(); pause(1) }
            tapFirstHittable(app.buttons.matching(labelled("Shape")), what: "the Shape tab")
            pause(1.5)
            shot("page-shape")
            let shapeView = app.descendants(matching: .any).matching(identifier: "shapeView").firstMatch
            XCTAssertTrue(shapeView.waitForExistence(timeout: patience), "The Shape view did not open (\(sizeName) text)")
            XCTAssertEqual(shapeView.label, "3D shape of the page")
            let surfaceSwitch = app.buttons.matching(NSPredicate(format: "label == 'Printed' OR label == 'Sheet' OR identifier == 'shapeSurface'")).firstMatch
            XCTAssertTrue(surfaceSwitch.exists, "No Blank/Printed switch on the Shape view (\(sizeName) text)")
            // Rotate and Done are two buttons, side by side, not one capsule. (The bar reports 36 pt high frames for its buttons; the bar gives them its own padding.)
            let rotate = app.buttons["rotateButton"].firstMatch
            let pageDone = app.buttons["resultDoneButton"].firstMatch
            XCTAssertTrue(rotate.exists, "No Rotate button on the page screen (\(sizeName) text)")
            XCTAssertTrue(pageDone.exists, "No Done button on the page screen (\(sizeName) text)")
            if rotate.exists, pageDone.exists {
                XCTAssertEqual(rotate.label, "Rotate")
                XCTAssertFalse(rotate.frame.intersects(pageDone.frame),
                               "Rotate and Done overlap (\(sizeName) text)")
                XCTAssertGreaterThanOrEqual(rotate.frame.height, 34, "Rotate is too small to press")
                XCTAssertGreaterThanOrEqual(pageDone.frame.height, 34, "Done is too small to press")
            }
            tapFirstHittable(app.navigationBars.buttons.matching(labelled("Done")), what: "the page's Done")
            pause(1.5)
            XCTAssertTrue(documentBar.waitForExistence(timeout: patience),
                          "The page's Done did not go back to the Document screen (\(sizeName) text)")
        } else {
            XCTFail("No Page 1 in the document")
        }
        checkBookPages()

        // The rest of the document: the look choices and the Save section.
        for step in 1...3 {
            app.swipeUp()
            pause(1)
            shot("document-more-\(step)")
        }
        let savePDF = app.buttons["Save PDF…"].firstMatch
        if savePDF.exists, savePDF.isHittable {
            // The PDF is made first ("Making the PDF…"), then the system's
            // save picker opens. It runs in another process and is slow to
            // come up in the simulator. It shows "Save", and "Cancel" or a
            // close button; iOS 27 shows only a back arrow and "Save".
            let save = app.buttons.matching(labelled("Save")).firstMatch
            let closers = ["Cancel", "Close"].map { app.buttons.matching(labelled($0)).firstMatch }
            let open = openSavePicker(app, savePDF: savePDF, seconds: 40) {
                save.exists || closers.contains { $0.exists && $0.isHittable }
            }
            pause(1)
            shot("save-pdf")
            if !open {
                XCTFail("Save PDF… did not open the save picker (\(sizeName) text). On screen: \(onScreen())")
            }
            // Out without saving: Cancel or Close, else swipe the sheet down
            // (the back arrow only goes up a folder).
            if let closer = closers.first(where: { $0.exists && $0.isHittable }) {
                closer.tap()
            } else if open {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
                    .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
            }
            pause(1.5)
            if open {
                // Another process's sheet: it goes in its own time.
                let gone = Date().addingTimeInterval(patience)
                while save.exists, save.isHittable, Date() < gone { pause(0.5) }
                XCTAssertFalse(save.exists && save.isHittable,
                               "The save picker did not close (\(sizeName) text)")
            }
        } else {
            XCTFail("Save PDF… is not on screen")
        }
        app.terminate()
    }

    /// Which picture the page is saved as: choosing Plain says so in a line,
    /// the choice is still there when the page is opened again, and choosing
    /// Flattened takes the line away.
    private func checkPictureChoice(pages: XCUIElementQuery, documentBar: XCUIElement) {
        let note = app.descendants(matching: .any).matching(identifier: "pictureChoiceNote").firstMatch
        XCTAssertFalse(note.exists, "A flattened page says it is saved as another picture (\(sizeName) text)")
        choosePicture("Plain")
        XCTAssertTrue(note.waitForExistence(timeout: patience),
                      "Choosing Plain does not say the page is saved so (\(sizeName) text)")
        if note.exists {
            XCTAssertTrue(note.label.contains("saved and shared as Plain"), "The line reads \"\(note.label)\"")
            assertOnScreen(note, "The line on the picture choice")
        }
        shot("page-plain")
        // Closed and opened again.
        tapFirstHittable(app.navigationBars.buttons.matching(labelled("Done")), what: "the page's Done")
        pause(1.5)
        XCTAssertTrue(documentBar.waitForExistence(timeout: patience),
                      "The page's Done did not go back to the Document screen (\(sizeName) text)")
        tapFirstHittable(pages, what: "the document's Page 1")
        XCTAssertTrue(note.waitForExistence(timeout: patience), "The page forgot it is saved as Plain (\(sizeName) text)")
        choosePicture("Flattened")
        let end = Date().addingTimeInterval(patience)
        while note.exists, Date() < end { pause(0.5) }
        XCTAssertFalse(note.exists, "Choosing Flattened again did not take (\(sizeName) text)")
    }

    /// Chooses a picture: a segment, or at accessibility sizes a menu's item.
    private func choosePicture(_ word: String) {
        if largeText {
            let menu = app.buttons.matching(NSPredicate(format: "identifier == 'pictureChoice' OR label == 'Picture'")).firstMatch
            guard menu.waitForExistence(timeout: patience) else {
                XCTFail("No picture menu to choose \(word) from (\(sizeName) text)")
                return
            }
            menu.tap()
            pause(1)
        }
        tapFirstHittable(app.buttons.matching(labelled(word)), what: word)
        pause(1)
    }

    /// The checks that would have caught "Don" / "e": the key controls are
    /// there, can be pressed, and are one line high.
    private func checkScanScreen(bodyLine: CGFloat, documentsButton: XCUIElement) {
        let done = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Done'")).firstMatch
        let scan = app.buttons["Scan"].firstMatch
        let manual = app.buttons["Manual"].firstMatch
        for (element, name) in [(done, "Done"), (documentsButton, "Documents"), (scan, "Scan"), (manual, "Manual")] {
            XCTAssertTrue(element.exists, "\(name) is missing (\(sizeName) text)")
            XCTAssertTrue(element.exists && element.isHittable, "\(name) cannot be pressed (\(sizeName) text)")
        }
        // One line of body text, plus the button's own padding. Two lines
        // are well over this.
        assertOneLine(documentsButton, "Documents", bodyLine: bodyLine, padding: 0)
        assertOneLine(done, "Done", bodyLine: bodyLine, padding: 16)
        assertOneLine(scan, "Scan", bodyLine: bodyLine, padding: 14)
        assertOneLine(manual, "Manual", bodyLine: bodyLine, padding: 14)

        // The bottom row: whole words (or, at accessibility sizes, a symbol
        // with the words as its label), on screen, not over each other.
        checkLibraryButton(documentsButton, word: "Documents")
        XCTAssertTrue(done.label.hasPrefix("Done, "), "Done's label is \"\(done.label)\" (\(sizeName) text)")
        if !largeText {
            assertFullWidth(done, words: "Done", style: .body, "Done")
        }
        let shutter = app.buttons.matching(NSPredicate(format: "label == 'Shutter' OR label == 'End scan'")).firstMatch
        let gear = app.buttons["Settings"].firstMatch
        assertOnScreen(done, "Done")
        assertOnScreen(gear, "Settings")
        assertApart(done, shutter, "Done", "the shutter")
        assertApart(done, gear, "Done", "Settings")
        assertApart(documentsButton, done, "Documents", "Done")

        // The sign of sharing under Documents (the sample shows it as after a
        // shared scan): there, on screen, clear of Documents and the shutter.
        let sign = app.descendants(matching: .any).matching(identifier: "sharingSign").firstMatch
        if sign.waitForExistence(timeout: patience) {
            XCTAssertEqual(sign.label, "Scans shared", "The sharing sign's label (\(sizeName) text)")
            assertOnScreen(sign, "The sharing sign")
            assertApart(sign, documentsButton, "The sharing sign", "Documents")
            assertApart(sign, shutter, "The sharing sign", "the shutter")
        } else {
            XCTFail("The sharing sign is missing under Documents (\(sizeName) text)")
        }

        // The flashlight button: shown in the simulated session (a state with
        // no light behind it), small enough not to cover the Details button.
        let torch = app.buttons["Flashlight"].firstMatch
        XCTAssertTrue(torch.waitForExistence(timeout: patience), "The Flashlight button is missing (\(sizeName) text)")
        XCTAssertTrue(torch.exists && torch.isHittable, "The Flashlight button cannot be pressed (\(sizeName) text)")
        XCTAssertEqual(torch.value as? String, "Off", "The flashlight starts off (\(sizeName) text)")

        // The instruction lies under the Details button, not over it, and
        // leaves most of the picture clear.
        let cue = app.descendants(matching: .any).matching(identifier: "scanCue").firstMatch
        let details = app.buttons["Details"].firstMatch
        if cue.waitForExistence(timeout: patience), details.exists {
            assertApart(cue, details, "The instruction", "Details")
            let screenHeight = app.windows.firstMatch.frame.height
            XCTAssertLessThanOrEqual(cue.frame.height, screenHeight * 0.25,
                                     "The instruction is \(cue.frame.height) pt high, over a quarter of the screen (\(sizeName) text)")
        } else {
            XCTFail("The instruction or the Details button is missing (\(sizeName) text)")
        }
    }

    /// "Documents (1)" or "Captures (2)": the whole words in its label, on
    /// screen, clear of the shutter, and at the default size drawn at full
    /// width (not shrunk, not cut to "Docume…").
    private func checkLibraryButton(_ button: XCUIElement, word: String) {
        guard button.waitForExistence(timeout: patience) else {
            XCTFail("\(word) is missing (\(sizeName) text)")
            return
        }
        XCTAssertTrue(button.isHittable, "\(word) cannot be pressed (\(sizeName) text)")
        let label = button.label
        XCTAssertNotNil(label.range(of: "^\(word) \\(\\d+\\)$", options: .regularExpression),
                        "\(word)'s label is \"\(label)\", not the whole words (\(sizeName) text)")
        assertOnScreen(button, word)
        let shutter = app.buttons.matching(NSPredicate(format: "label == 'Shutter' OR label == 'End scan'")).firstMatch
        assertApart(button, shutter, word, "the shutter")
        if !largeText {
            assertFullWidth(button, words: label, style: .body, word)
        }
    }

    /// Settings: full height at accessibility sizes; its rows whole and on
    /// screen; scrolled to the foot, where the version line is.
    private func checkSettings() {
        let window = app.windows.firstMatch.frame
        let bar = app.navigationBars["Settings"]
        guard bar.waitForExistence(timeout: patience) else {
            XCTFail("Settings did not open (\(sizeName) text)")
            return
        }
        if largeText {
            XCTAssertLessThan(bar.frame.minY, window.height * 0.3,
                              "Settings opened at half height; at accessibility sizes most rows are cut off")
        }
        let version = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Version '")).firstMatch
        let form = app.collectionViews.firstMatch
        for _ in 0..<6 {
            if version.exists, version.isHittable, window.contains(version.frame) { break }
            (form.exists ? form : app).swipeUp()
            pause(1)
        }
        XCTAssertTrue(version.exists && window.contains(version.frame),
                      "The version line at the foot of Settings is not on screen (\(sizeName) text)")

        let storage = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'FlatScan holds'")).firstMatch
        let freeUp = app.buttons["Free up space…"].firstMatch
        if storage.exists, freeUp.exists {
            assertOnScreen(storage, "The storage figures")
            assertOnScreen(freeUp, "Free up space…")
            XCTAssertTrue(freeUp.isHittable, "Free up space… cannot be pressed (\(sizeName) text)")
            assertApart(storage, freeUp, "The storage figures", "Free up space…")
            assertFullWidth(storage, words: storage.label, style: .callout, "The storage figures")
            assertFullWidth(freeUp, words: "Free up space…", style: .callout, "Free up space…")
        } else {
            XCTFail("The Storage row is missing (\(sizeName) text)")
        }
        let printSheets = app.buttons["Print and scan…"].firstMatch
        XCTAssertTrue(printSheets.exists, "Test sheets' Print and scan… is missing (\(sizeName) text)")
        if printSheets.exists, printSheets.isHittable {
            assertFullWidth(printSheets, words: "Print and scan…", style: .callout, "Print and scan…")
        }
    }

    /// Words given less room than they need at full size were shrunk or cut
    /// to "…". Wrapping is fine: the room is the width times the lines the
    /// frame is high enough for.
    private func assertFullWidth(_ element: XCUIElement, words: String, style: UIFont.TextStyle, _ name: String) {
        guard element.exists else { return }
        let font = UIFont.preferredFont(forTextStyle: style,
                                        compatibleWith: UITraitCollection(preferredContentSizeCategory: textCategory))
        let frame = element.frame
        let lines = max(1, Int((frame.height + 2) / font.lineHeight))
        let needed = (words as NSString).size(withAttributes: [.font: font]).width
        XCTAssertGreaterThanOrEqual(frame.width * CGFloat(lines), needed * 0.95,
                                    "\(name) has \(lines) line(s) of \(frame.width) pt, its words need \(needed) pt at \(sizeName) text: shrunk or cut?")
    }

    /// What VoiceOver reads: the label and the value.
    private func spoken(_ element: XCUIElement) -> String {
        guard element.exists else { return "" }
        return "\(element.label) \(element.value as? String ?? "")"
    }

    private func assertOnScreen(_ element: XCUIElement, _ name: String) {
        guard element.exists else { return }
        let window = app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1)
        XCTAssertTrue(window.contains(element.frame),
                      "\(name) is partly off screen (\(element.frame)) at \(sizeName) text")
    }

    private func assertApart(_ first: XCUIElement, _ second: XCUIElement, _ firstName: String, _ secondName: String) {
        guard first.exists, second.exists else { return }
        // A point of touching is allowed; any more is an overlap.
        let overlap = first.frame.intersection(second.frame)
        XCTAssertTrue(overlap.isNull || overlap.width <= 1 || overlap.height <= 1,
                      "\(firstName) overlaps \(secondName) at \(sizeName) text (\(first.frame), \(second.frame))")
    }

    private func assertOneLine(_ element: XCUIElement, _ name: String, bodyLine: CGFloat, padding: CGFloat) {
        guard element.exists else { return }
        let height = element.frame.height
        let most = bodyLine * 1.6 + padding
        XCTAssertLessThanOrEqual(height, most,
                                 "\(name) is \(height) pt high, more than one line (\(most) pt) at \(sizeName) text: wrapped?")
    }

    /// The sample's open book, cut into two pages (pages 3 and 4): each is a
    /// page of the document, "Join pages" shows the two as one page, and
    /// "Split pages" brings the two back.
    private func checkBookPages() {
        let third = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page 3'"))
        guard third.firstMatch.waitForExistence(timeout: patience) else {
            XCTFail("No Page 3 (the sample book's first page) in the document (\(sizeName) text)")
            return
        }
        if !third.allElementsBoundByIndex.contains(where: { $0.exists && $0.isHittable }) {
            // At the large text sizes the row may be under the fold.
            app.swipeUp()
            pause(1)
        }
        tapFirstHittable(third, what: "the document's Page 3")
        pause(2)
        shot("book-page")
        XCTAssertTrue(app.staticTexts["Page 3 of 4"].waitForExistence(timeout: patience),
                      "The book's first page is not page 3 of 4 (\(sizeName) text)")
        // At the accessibility sizes the choices are a menu: left to the default size.
        if !largeText {
            checkWholeBookViews()
        }
        if let join = firstHittable(app.buttons.matching(identifier: "joinPages")) {
            join.tap()
            pause(2)
            shot("book-joined")
            XCTAssertTrue(app.staticTexts["Page 3 of 3"].waitForExistence(timeout: patience),
                          "Join pages did not make the book's two pages one (\(sizeName) text)")
            if let split = firstHittable(app.buttons.matching(identifier: "splitPages")) {
                split.tap()
                pause(2)
                XCTAssertTrue(app.staticTexts["Page 3 of 4"].waitForExistence(timeout: patience),
                              "Split pages did not bring the book's two pages back (\(sizeName) text)")
                XCTAssertNotNil(firstHittable(app.buttons.matching(identifier: "joinPages")),
                                "No Join pages after Split pages (\(sizeName) text)")
                checkBookPageLooksAndDelete()
            } else {
                XCTFail("No Split pages on a joined spread (\(sizeName) text)")
            }
        } else {
            XCTFail("No Join pages on a page of a cut spread (\(sizeName) text)")
        }
        tapFirstHittable(app.navigationBars.buttons.matching(labelled("Done")), what: "the book page's Done")
        pause(1.5)
    }

    /// A page of the book offers the photo and the shape of both pages, to
    /// look at only: a line says whose they are, nothing says the page is now
    /// saved as the photo, and Rotate has nothing to turn.
    private func checkWholeBookViews() {
        XCTAssertNotNil(firstHittable(app.buttons.matching(labelled("Shape"))),
                        "No Shape on a book page (\(sizeName) text)")
        tapFirstHittable(app.buttons.matching(labelled("Photo")), what: "Photo, on a book page")
        XCTAssertTrue(app.staticTexts["The photo of both pages."].waitForExistence(timeout: patience),
                      "The book page's Photo does not say it is of both pages (\(sizeName) text)")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "pictureChoiceNote").firstMatch.exists,
                       "Looking at the photo changed what the book page is saved as (\(sizeName) text)")
        XCTAssertFalse(app.buttons["rotateButton"].firstMatch.isEnabled,
                       "Rotate can be pressed on the photo of both pages (\(sizeName) text)")
        shot("book-photo")
        tapFirstHittable(app.buttons.matching(labelled("Flattened")), what: "Flattened, on the book page")
        pause(1)
    }

    /// After Join and Split: the book's second page still has the look of its
    /// own that the sample gave it (Greyscale) and the first has not taken it.
    /// Then the second page is deleted: the first is a page of its own, with
    /// no "Join pages" (there is nothing to join).
    private func checkBookPageLooksAndDelete() {
        let greyLook = app.buttons.matching(labelled("Look of this page: Greyscale"))
        XCTAssertNil(hittableNow(greyLook),
                     "The book's first page took the second page's look after Join and Split (\(sizeName) text)")
        tapFirstHittable(app.buttons.matching(labelled("Next page")), what: "Next page, to the book's second page")
        XCTAssertTrue(app.staticTexts["Page 4 of 4"].waitForExistence(timeout: patience),
                      "Next page did not show page 4 of 4 (\(sizeName) text)")
        pause(1.5)
        shot("book-second-page")
        XCTAssertNotNil(firstHittable(greyLook),
                        "The book's second page lost its own look (Greyscale) after Join and Split (\(sizeName) text). On screen: \(onScreen())")
        tapFirstHittable(app.buttons.matching(labelled("Delete")), what: "Delete, on the book's second page")
        tapFirstHittable(app.buttons.matching(labelled("Delete page")), what: "Delete page, to confirm")
        XCTAssertTrue(app.staticTexts["Page 3 of 3"].waitForExistence(timeout: patience),
                      "Deleting the book's second page did not leave page 3 of 3 (\(sizeName) text)")
        pause(1.5)
        shot("book-one-page-left")
        XCTAssertFalse(app.buttons.matching(identifier: "joinPages").allElementsBoundByIndex.contains { $0.exists && $0.isHittable },
                       "Join pages is offered on a book page whose other page was deleted (\(sizeName) text)")
        XCTAssertFalse(app.buttons.matching(identifier: "splitPages").allElementsBoundByIndex.contains { $0.exists && $0.isHittable },
                       "Split pages is offered on a book page whose other page was deleted (\(sizeName) text)")
    }

    /// A match that can be pressed now, without waiting for one.
    private func hittableNow(_ query: XCUIElementQuery) -> XCUIElement? {
        query.allElementsBoundByIndex.first { $0.exists && $0.isHittable }
    }

    // MARK: Helpers

    private func labelled(_ label: String) -> NSPredicate {
        NSPredicate(format: "label == %@", label)
    }

    /// The labels of the buttons and texts on screen, for a failure message.
    private func onScreen() -> String {
        let elements = app.buttons.allElementsBoundByIndex + app.staticTexts.allElementsBoundByIndex
        let labels = elements.filter { $0.exists && $0.isHittable && !$0.label.isEmpty }.map(\.label)
        return labels.prefix(40).joined(separator: " | ")
    }

    private func shot(_ name: String) {
        shotNumber += 1
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = String(format: "%@-%02d-%@", sizeName, shotNumber, name)
        attachment.lifetime = .keepAlways
        add(attachment)
        // What the screen holds, as text: CI prints it, for reading a run
        // without the pictures.
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = attachment.name! + "-tree"
        tree.lifetime = .keepAlways
        add(tree)
    }

    private func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if element.exists && element.isHittable { return }
            pause(0.25)
        }
    }

    /// The first match that can be pressed, once there is one: what a tap
    /// brings up is drawn, and text laid out, after it. Nil if none comes.
    private func firstHittable(_ query: XCUIElementQuery) -> XCUIElement? {
        let end = Date().addingTimeInterval(patience)
        while true {
            if let found = query.allElementsBoundByIndex.first(where: { $0.exists && $0.isHittable }) { return found }
            if Date() >= end { return nil }
            pause(0.5)
        }
    }

    /// Taps the first match that can be pressed: a pager keeps pages off
    /// screen, each with its own buttons.
    private func tapFirstHittable(_ query: XCUIElementQuery, what: String) {
        guard let element = firstHittable(query) else {
            XCTFail("Could not tap \(what)")
            return
        }
        element.tap()
    }

    /// Manual mode hides "Start by itself" (it starts nothing there), and the
    /// shutter, upright, stays at the height it stood at in Scan mode.
    private func checkManualMode(shutterInScan: CGRect) {
        let autoStart = app.switches["Start by itself when the page is still"].firstMatch
        XCTAssertFalse(autoStart.exists, "\"Start by itself\" shows in Manual mode (\(sizeName) text)")
        // Upright only: sideways, Done comes and goes in the shutter's own column.
        let window = app.windows.firstMatch.frame
        guard window.height > window.width else { return }
        let shutter = app.buttons["Shutter"].firstMatch.frame
        XCTAssertEqual(shutter.midY, shutterInScan.midY, accuracy: 1,
                       "The shutter moved when the mode changed: \(shutterInScan) to \(shutter) (\(sizeName) text)")
    }
}
