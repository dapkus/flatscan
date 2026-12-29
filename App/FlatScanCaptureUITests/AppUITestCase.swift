// What the tests that press buttons share: launching the app, finding what can be
// pressed, scrolling to it, and waiting for what a press must bring about.

import UIKit
import XCTest

class AppUITestCase: XCTestCase {
    var app: XCUIApplication!
    /// How long anything that must come may take. A wait ends as soon as it is there:
    /// CI's machine has held the simulator up for tens of seconds.
    let patience: TimeInterval = 60
    /// The screenshots' first word.
    private var shotName = ""
    private var shotNumber = 0

    override func setUp() {
        super.setUp()
        // Each step stands on the one before it.
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        if (testRun?.failureCount ?? 0) > 0, app != nil { shot("failed") }
        app?.terminate()
        super.tearDown()
    }

    /// `shots`: the first word of the screenshots' names.
    func launch(_ arguments: [String], shots: String) {
        shotName = shots
        app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
    }

    // MARK: Finding

    func buttons(_ label: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label == %@", label))
    }

    func buttons(starting words: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", words))
    }

    func words(starting words: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
    }

    func words(containing words: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    /// The first match that can be pressed now. Its place is looked at first: asking
    /// whether something scrolled off screen can be pressed can fail a test by itself.
    func pressable(_ query: XCUIElementQuery) -> XCUIElement? {
        let window = app.windows.firstMatch.frame
        return query.allElementsBoundByIndex.first { element in
            guard element.exists else { return false }
            let frame = element.frame
            return !frame.isEmpty && window.contains(CGPoint(x: frame.midX, y: frame.midY)) && element.isHittable
        }
    }

    // MARK: Waiting and pressing

    /// Lets the run loop go on, by which the app's signals come.
    func pause(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if !RunLoop.current.run(mode: .default, before: end) { Thread.sleep(forTimeInterval: 0.05) }
        }
    }

    @discardableResult
    func comes(within seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while true {
            if condition() { return true }
            if Date() >= end { return false }
            pause(0.2)
        }
    }

    /// Fails the test if `condition` does not come true.
    func expect(_ what: String, within seconds: TimeInterval? = nil, file: StaticString = #filePath, line: UInt = #line,
                _ condition: () -> Bool) {
        if comes(within: seconds ?? patience, condition) { return }
        XCTFail("Not so: \(what). On screen: \(onScreen())", file: file, line: line)
    }

    /// Until it stands still.
    func settle(_ element: XCUIElement) {
        var last = element.frame
        comes(within: 10) {
            pause(0.3)
            defer { last = element.frame }
            return element.frame == last
        }
    }

    func tap(_ query: XCUIElementQuery, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        var found: XCUIElement?
        comes(within: patience) {
            found = pressable(query)
            return found?.isEnabled == true
        }
        guard let found, found.isEnabled else {
            XCTFail("\(what) cannot be pressed. On screen: \(onScreen())", file: file, line: line)
            return
        }
        found.tap()
    }

    /// A finger drawn slowly over the screen, from and to these shares of its height, and
    /// held at the end: what is under it moves as far and no farther, where a swipe
    /// flings it past what is looked for.
    func drag(from: CGFloat, to: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)),
                   withVelocity: .default, thenHoldForDuration: 0.2)
    }

    /// The first match that can be pressed and whose middle is below the navigation bar.
    /// A row that has slid behind the bar still counts as one to press, but a hold there
    /// opened no menu.
    func inTheClear(_ query: XCUIElementQuery) -> XCUIElement? {
        guard let found = pressable(query) else { return nil }
        let half = app.windows.firstMatch.frame.midY
        let bars = app.navigationBars.allElementsBoundByIndex.filter(\.exists).map(\.frame.maxY).filter { $0 < half }
        return found.frame.midY > (bars.max() ?? 0) ? found : nil
    }

    /// Holds a finger on something that has a menu. Five seconds: on CI's machine the menu
    /// took 0.9 to 2.2 s to come, and when the app stood still for most of a hold of 1.2 s
    /// it took the hold for a tap and opened the page. Holding on past the menu does nothing.
    func hold(_ query: XCUIElementQuery, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        var found: XCUIElement?
        comes(within: patience) {
            found = inTheClear(query)
            return found != nil
        }
        guard let found else {
            XCTFail("\(what) cannot be held. On screen: \(onScreen())", file: file, line: line)
            return
        }
        settle(found)
        found.press(forDuration: 5)
    }

    /// Scrolls on (or `back`) until something of the query is in the clear. How far one
    /// drag carries the list differs from machine to machine, by 95 points seen: scroll
    /// to the very thing that is to be pressed or read, not to its neighbour.
    func scroll(to query: XCUIElementQuery, _ what: String, back: Bool = false,
                file: StaticString = #filePath, line: UInt = #line) {
        for _ in 1...15 {
            if comes(within: 1, { inTheClear(query) != nil }) { return }
            // From above where the keyboard may be.
            drag(from: back ? 0.3 : 0.6, to: back ? 0.6 : 0.25)
        }
        if comes(within: 5, { inTheClear(query) != nil }) { return }
        XCTFail("Could not scroll to \(what). On screen: \(onScreen())", file: file, line: line)
    }

    // MARK: The app's screens

    /// From the scan screen to a document's own.
    func openDocument(_ name: String) {
        openLibrary()
        tap(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", name)), "the row of \(name)")
        expect("the document's screen opens") { app.navigationBars["Document"].exists }
    }

    func openLibrary() {
        let library = app.navigationBars["Documents"]
        tap(buttons(starting: "Documents ("), "Documents")
        // The tap was lost now and then on CI's machine (ScreensUITests): once more.
        if !comes(within: 10, { library.exists }) {
            print("Documents did not open; pressing it once more")
            if let again = pressable(buttons(starting: "Documents (")) { again.tap() }
        }
        expect("Documents opens") { library.exists }
    }

    /// Done, on a page's own screen, and the page is gone: a tap while it still slides away is lost.
    func closePage(under bar: String) {
        let done = app.buttons.matching(identifier: "resultDoneButton")
        tap(done, "the page's Done")
        expect("the page closes") { !done.firstMatch.exists && app.navigationBars[bar].exists }
        settle(app.navigationBars[bar])
    }

    /// Asks the app to take down the system sheet that is up (SimFiles in SimCapturePlayer.swift).
    func closeFilesSheet(_ signals: SimSignals) {
        let before = signals.counts["files.closed", default: 0]
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName("com.dapkus.flatscan.sim.ask.close" as CFString), nil, nil, true)
        expect("the sheet with the files goes away") { signals.counts["files.closed", default: 0] > before }
    }

    // MARK: Records

    /// What can be pressed or read on screen, for a failure's message.
    func onScreen() -> String {
        guard app.state == .runningForeground else { return "(the app is not running)" }
        let window = app.windows.firstMatch.frame
        let elements = app.buttons.allElementsBoundByIndex + app.staticTexts.allElementsBoundByIndex
        return elements.filter { $0.exists && !$0.label.isEmpty && window.intersects($0.frame) }
            .prefix(60).map(\.label).joined(separator: " | ")
    }

    func shot(_ name: String) {
        shotNumber += 1
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = String(format: "%@-%02d-%@", shotName, shotNumber, name)
        attachment.lifetime = .keepAlways
        add(attachment)
        // As text too: CI prints it, for reading a run without the pictures.
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = attachment.name! + "-tree"
        tree.lifetime = .keepAlways
        add(tree)
    }
}
