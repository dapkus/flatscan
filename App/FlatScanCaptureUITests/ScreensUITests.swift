// A tour of the app's screens in the simulator, at the default text size and
// at a large one. Each screen is attached to the test result as a screenshot
// (CI's app-screens job saves them). A few checks catch labels that wrap or
// buttons that cannot be pressed, as "Done" once broke as "Don" / "e".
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

    override func setUp() {
        super.setUp()
        // A failed check still lets the tour go on and take its screenshots.
        continueAfterFailure = true
    }

    func testScreensDefaultText() {
        tour(sizeName: "default", category: nil, textStyleCategory: .large)
    }

    func testScreensLargeText() {
        tour(sizeName: "axl", category: "UICTContentSizeCategoryAccessibilityXL",
             textStyleCategory: .accessibilityExtraLarge)
    }

    // MARK: The tour

    private func tour(sizeName: String, category: String?, textStyleCategory: UIContentSizeCategory) {
        self.sizeName = sizeName
        shotNumber = 0
        app = XCUIApplication()
        app.launchArguments = ["-uiScreens", "YES"]
        if let category {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", category]
        }
        app.launch()

        // The scan screen, once the launch picture has gone.
        let documentsButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Documents'")).firstMatch
        XCTAssertTrue(documentsButton.waitForExistence(timeout: 20), "The Documents button is missing")
        waitUntilHittable(documentsButton, timeout: 10)
        pause(1)
        let bodyLine = UIFont.preferredFont(forTextStyle: .body,
                                            compatibleWith: UITraitCollection(preferredContentSizeCategory: textStyleCategory)).lineHeight
        checkScanScreen(bodyLine: bodyLine, documentsButton: documentsButton)
        shot("scan")

        // Manual mode, then back.
        let manual = app.buttons["Manual"].firstMatch
        if manual.exists {
            manual.tap()
            pause(1)
            shot("manual")
            app.buttons["Scan"].firstMatch.tap()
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
            app.swipeUp()
            pause(1)
            shot("settings-more")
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
        guard row.waitForExistence(timeout: 5) else {
            XCTFail("The sample document is not in the library")
            return
        }
        row.tap()
        // The document's screen must open: a row that only turns grey once
        // passed here unnoticed, and nothing after it was reached.
        let documentBar = app.navigationBars["Document"]
        let opened = documentBar.waitForExistence(timeout: 5)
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
        if pages.firstMatch.waitForExistence(timeout: 5) {
            tapFirstHittable(pages, what: "the document's Page 1")
            pause(2)
            shot("page")
            let lookMenu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Look of this page'")).firstMatch
            if lookMenu.exists {
                lookMenu.tap()
                pause(1)
                shot("page-look-menu")
                // Close the menu without choosing.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
                pause(1)
            } else {
                XCTFail("No look menu on the page")
            }
            tapFirstHittable(app.buttons.matching(labelled("Text")), what: "the Text tab")
            pause(1.5)
            shot("page-text")
            XCTAssertTrue(app.buttons.matching(labelled("Text")).allElementsBoundByIndex.contains { $0.isSelected },
                          "The Text tab did not open (\(sizeName) text)")
            tapFirstHittable(app.navigationBars.buttons.matching(labelled("Done")), what: "the page's Done")
            pause(1.5)
            XCTAssertTrue(documentBar.waitForExistence(timeout: 5),
                          "The page's Done did not go back to the Document screen (\(sizeName) text)")
        } else {
            XCTFail("No Page 1 in the document")
        }

        // The rest of the document: the look choices and the Save section.
        for step in 1...3 {
            app.swipeUp()
            pause(1)
            shot("document-more-\(step)")
        }
        let savePDF = app.buttons["Save PDF…"].firstMatch
        if savePDF.exists, savePDF.isHittable {
            savePDF.tap()
            // The PDF is made first ("Making the PDF…"), then the system's
            // save picker opens. It runs in another process and is slow to
            // come up in the simulator. It always has "Save"; "Cancel" or
            // "Close" depends on the system version.
            let save = app.buttons.matching(labelled("Save")).firstMatch
            let closers = ["Cancel", "Close"].map { app.buttons.matching(labelled($0)).firstMatch }
            let end = Date().addingTimeInterval(30)
            var found = false
            while Date() < end, !found {
                found = save.exists || closers.contains { $0.exists && $0.isHittable }
                if !found { pause(0.5) }
            }
            pause(1)
            shot("save-pdf")
            if found {
                closeSavePicker(save: save, closers: closers)
            } else {
                XCTFail("Save PDF… did not open the save picker (\(sizeName) text). On screen: \(onScreen())")
            }
            pause(1)
        } else {
            XCTFail("Save PDF… is not on screen")
        }
        app.terminate()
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
    }

    private func assertOneLine(_ element: XCUIElement, _ name: String, bodyLine: CGFloat, padding: CGFloat) {
        guard element.exists else { return }
        let height = element.frame.height
        let most = bodyLine * 1.6 + padding
        XCTAssertLessThanOrEqual(height, most,
                                 "\(name) is \(height) pt high, more than one line (\(most) pt) at \(sizeName) text: wrapped?")
    }

    // MARK: Helpers

    private func labelled(_ label: String) -> NSPredicate {
        NSPredicate(format: "label == %@", label)
    }

    /// Leaves the save picker without saving: Cancel or Close where there is
    /// one, else the back button beside Save, else a swipe down.
    private func closeSavePicker(save: XCUIElement, closers: [XCUIElement]) {
        for _ in 0..<4 {
            if !save.exists && !closers.contains(where: { $0.exists }) { return }
            if let closer = closers.first(where: { $0.exists && $0.isHittable }) {
                closer.tap()
            } else if let back = app.navigationBars.containing(labelled("Save")).buttons.allElementsBoundByIndex
                .first(where: { $0.exists && $0.isHittable && $0.label != "Save" }) {
                back.tap()
            } else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
                    .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            }
            pause(1.5)
        }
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

    /// Taps the first match that can be pressed: a pager keeps pages off
    /// screen, each with its own buttons.
    private func tapFirstHittable(_ query: XCUIElementQuery, what: String) {
        for element in query.allElementsBoundByIndex where element.exists && element.isHittable {
            element.tap()
            return
        }
        XCTFail("Could not tap \(what)")
    }
}
