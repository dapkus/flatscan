// A whole scanning session in the simulator, with no camera: the app is
// launched with -simCapture two-pages (SimCapturePlayer.swift), which plays a
// made-up session through the recorder's own code: the camera over an empty
// table, then coming closer over page 1 and held still; page 1 turned in
// place to page 2. "Start by itself" is on; nothing here taps the shutter.
//
// Checked: the instruction says "Point at the page" with no page in view, says
// "Hold still to scan" only shortly before a scan starts, and says the page
// was scanned after it; each scan starts by itself; the second only once the
// page has changed; both pages land in the strip and are flattened; the
// document opens from Documents and its PDF can be saved. Screenshots and the
// screen's controls go to the test result, as in the screen tour.
//
// The timing checks use the app's own record of the screen (moment, cue,
// pages, scan running, each change with its time), read once at the end. While
// the session runs the test does not ask the app anything: each question is
// answered by the app's main thread, and on a slow machine held it up for tens
// of seconds. The app tells the test how far it is (SimSignal, SimSignals).

import UIKit
import XCTest

final class SimCaptureUITests: XCTestCase {
    private var app: XCUIApplication!
    private var shotNumber = 0
    private var log: [String] = []
    private var started = Date()

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        // The next test starts upright.
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    /// The phone held sideways: the camera view is the picture turned that
    /// way, 4:3 wide; the outline drawn on it is the page finder's, turned
    /// the same way, sideways and upright; and turning the phone back and
    /// forth while page 1 is found and scanned neither loses the scan nor
    /// stops the camera: page 1 still lands by itself.
    ///
    /// Judged from the app's own record and outline log, read at the end:
    /// the test's own readings of the screen stall for half a minute at a
    /// time on CI's machine.
    func testOnePageScansSideways() {
        app = XCUIApplication()
        app.launchArguments = ["-simCapture", "two-pages"]
        let signals = SimSignals(["moment.coming-closer", "cue.hold-still-to-scan", "pages.1",
                                  "view.portrait", "view.landscaperight"])
        app.launch()
        started = Date()
        XCUIDevice.shared.orientation = .landscapeLeft

        let camera = app.descendants(matching: .any).matching(identifier: "simCamera").firstMatch
        guard camera.waitForExistence(timeout: 40) else {
            XCTFail("The simulated camera never showed a picture")
            shot("side-no-camera")
            finish()
            return
        }
        // The picture's own shape, turned: 4:3 wide, once the turn is over.
        let sidewaysFrame = settledFrame(of: camera, shape: 4.0 / 3.0)
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, window.height, "The app did not turn sideways (\(window))")
        XCTAssertEqual(sidewaysFrame.width / max(1, sidewaysFrame.height), 4.0 / 3.0, accuracy: 0.03,
                       "The camera view sideways is \(sidewaysFrame), not 4:3")
        shot("side-camera")

        let recordElement = app.descendants(matching: .any).matching(identifier: "simRecord").firstMatch
        func recorded() -> [Recorded] {
            Self.parseRecord(recordElement.exists ? (recordElement.value as? String ?? "") : "")
        }

        // Turn the phone upright and back while the camera comes closer, so
        // that page 1 is found sideways, and leave it so for a second from
        // "Hold still to scan": the outline is checked as drawn then. The
        // scan starts within that second and takes one to four, so the turns
        // after it, a second between them until page 1 lands, fall while it runs.
        var sideways = true
        var turns = 0
        let end = Date().addingTimeInterval(150)
        func turn() {
            sideways.toggle()
            turns += 1
            note(String(format: "%6.1f s  turning %@", seconds(), sideways ? "sideways" : "upright"))
            let view = sideways ? "view.landscaperight" : "view.portrait"
            let before = signals.counts[view, default: 0]
            XCUIDevice.shared.orientation = sideways ? .landscapeLeft : .portrait
            // Until the app says it stands so: a turn asked for while the
            // last is under way is one the system may never confirm, which
            // fails the test (1 run in 20 on CI).
            let limit = Date().addingTimeInterval(20)
            while signals.counts[view, default: 0] == before, Date() < limit { signals.wait(0.1) }
        }
        signals.wait(for: "moment.coming-closer", until: end)
        if signals.heard("moment.coming-closer") {
            turn()
            signals.wait(1)
            turn()
        }
        signals.wait(for: "cue.hold-still-to-scan", until: end)
        signals.wait(1)
        while Date() < end, signals.heard("cue.hold-still-to-scan"), !signals.heard("pages.1") {
            turn()
            signals.wait(for: "pages.1", until: Date().addingTimeInterval(1))
        }
        // Wait a little for a scan under way to land.
        signals.wait(for: "pages.1", until: Date().addingTimeInterval(30))
        shot("side-page-1")

        let record = recorded()
        note("The app's record (seconds, moment, instruction, pages, scan running, screen):")
        for r in record {
            note(String(format: "%6.2f s  %@  |  %@  |  pages %d  |  %@  |  %@",
                        r.seconds, r.moment, r.cue, r.pages, r.scanning ? "scanning" : "", r.view))
        }
        XCTAssertFalse(record.isEmpty, "The app kept no record of the session")
        XCTAssertTrue(record.contains { $0.pages >= 1 }, "Page 1 did not scan by itself while the phone turned")
        XCTAssertGreaterThan(turns, 0, "The phone was never turned while the page was near")
        let views = Set(record.map(\.view).filter { !$0.isEmpty })
        XCTAssertTrue(views.contains("landscapeRight"), "The screen never stood sideways: \(views)")

        // Each scan the phone turned during went on to land a page; a turn
        // that lost the scan would leave the pages as they were.
        var turnedScans = 0
        var index = 0
        while index < record.count {
            guard record[index].scanning else { index += 1; continue }
            let pagesBefore = index > 0 ? record[index - 1].pages : 0
            var last = index
            var turned = false
            while last + 1 < record.count, record[last + 1].scanning {
                if record[last + 1].view != record[last].view { turned = true }
                last += 1
            }
            if turned {
                turnedScans += 1
                let landed = record[index...].prefix(last - index + 5).contains { $0.pages > pagesBefore }
                let startedAt = record[index].seconds
                XCTAssertTrue(landed, String(format: "The scan at %.1f s was turned and landed no page", startedAt))
            }
            index = last + 1
        }
        note("Scans the phone turned during: \(turnedScans)")

        // The outline as drawn, against the finder's corners turned as the
        // screen stood, while the camera is held over page 1.
        let logElement = app.descendants(matching: .any).matching(identifier: "simOutlineLog").firstMatch
        let lines = (logElement.exists ? (logElement.value as? String ?? "") : "").split(separator: "\n")
        var matched: [String: Int] = [:]
        var mismatched: [String] = []
        for line in lines {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 3, f[0] == "page 1", let check = Self.outlineMatches(drawn: f[1], finder: f[2]) else { continue }
            if check.matches {
                matched[check.turn, default: 0] += 1
            } else {
                mismatched.append("drawn \(f[1]), finder \(f[2])")
            }
        }
        note("Outline checks: matched \(matched), \(mismatched.count) did not, of \(lines.count) drawn")
        for line in mismatched.prefix(10) { note("Mismatch: \(line)") }
        let sidewaysMatched = matched.filter { $0.key != "portrait" }.values.reduce(0, +)
        XCTAssertGreaterThan(sidewaysMatched, 0, "The outline drawn sideways never matched the page finder's")
        let allMatched = matched.values.reduce(0, +)
        XCTAssertLessThanOrEqual(mismatched.count, max(2, allMatched / 4),
                                 "The drawn outline was not the page finder's, turned as the screen stands")

        // Upright at the end: the camera view stands 3:4 and still shows pictures.
        XCUIDevice.shared.orientation = .portrait
        let uprightFrame = settledFrame(of: camera, shape: 3.0 / 4.0)
        if camera.exists {
            XCTAssertEqual(uprightFrame.width / max(1, uprightFrame.height), 3.0 / 4.0, accuracy: 0.03,
                           "The camera view upright is \(uprightFrame), not 3:4")
        } else {
            XCTFail("The camera view went when the phone turned upright")
        }
        shot("side-then-upright")
        finish()
    }

    /// A machine that draws only 6 frames a second still scans the page: the
    /// scan's limits run on the camera's clock, which waits for the frames.
    /// By the machine's own clock 30 frames of depth take 5 s, the scan stops
    /// at 4 ("I could not measure the page"), and the page never lands. That
    /// is what failed testOnePageScansSideways now and then on CI.
    func testPageScansOnASlowMachine() {
        app = XCUIApplication()
        app.launchArguments = ["-simCapture", "two-pages", "-simFrameRate", "6"]
        let signals = SimSignals(["cue.hold-still-to-scan", "pages.1"])
        app.launch()
        started = Date()
        signals.wait(for: "pages.1", until: Date().addingTimeInterval(120))
        note(String(format: "%6.1f s  heard %@", seconds(), signals.names.joined(separator: ", ")))
        shot("slow-machine")
        XCTAssertTrue(signals.heard("cue.hold-still-to-scan"), "\"Hold still to scan\" was never said")
        XCTAssertTrue(signals.heard("pages.1"), "Page 1 did not scan by itself at 6 frames a second")
        finish()
    }

    /// Whether the outline as drawn ("landscapeRight x,y x,y x,y x,y", the
    /// view's 0…1) is the finder's corners ("rectangles x,y …", the sensor's
    /// picture 0…1) turned as named: each corner within 0.06 of one of the
    /// other's. Nil when either has no four corners.
    private static func outlineMatches(drawn: String, finder: String) -> (turn: String, matches: Bool)? {
        let drawnParts = drawn.split(separator: " ").map(String.init)
        guard drawnParts.count == 5 else { return nil }
        let turn = drawnParts[0]
        let finderParts = finder.split(separator: "|").first.map { $0.split(separator: " ").map(String.init) } ?? []
        guard finderParts.count == 5 else { return nil }
        func point(_ text: String) -> CGPoint? {
            let xy = text.split(separator: ",").compactMap { Double($0) }
            return xy.count == 2 ? CGPoint(x: xy[0], y: xy[1]) : nil
        }
        let inView = drawnParts.dropFirst().compactMap(point)
        let inPicture = finderParts.dropFirst().compactMap(point)
        guard inView.count == 4, inPicture.count == 4 else { return nil }
        // ARKit's displayTransform for a view of the picture's own shape.
        let expected: [CGPoint] = inPicture.map { p in
            switch turn {
            case "landscapeRight": return p
            case "landscapeLeft": return CGPoint(x: 1 - p.x, y: 1 - p.y)
            default: return CGPoint(x: 1 - p.y, y: p.x)
            }
        }
        let matches = expected.allSatisfy { e in
            inView.contains { abs($0.x - e.x) <= 0.06 && abs($0.y - e.y) <= 0.06 }
        }
        return (turn, matches)
    }

    /// One reading of the screen.
    private struct Seen {
        var seconds: Double
        var moment: String
        var cue: String
        var pages: Int
    }

    /// The record is written a value at a time: when a page lands, its line
    /// comes a drawing or so before the one that takes the instruction down
    /// (0 to 0.03 s in 13 sessions on CI). True for a line in between: the
    /// instruction was up before the page landed, and is gone within half a
    /// second of it. One that stays up longer is timed like any other.
    private static func isLeftOver(_ seen: [Seen], at index: Int) -> Bool {
        let cue = seen[index].cue
        var first = index
        while first > 0, seen[first - 1].cue == cue { first -= 1 }
        guard seen[first].pages < seen[index].pages,
              let landed = seen[first...index].first(where: { $0.pages == seen[index].pages }),
              let gone = seen[index...].first(where: { $0.cue != cue }) else { return false }
        return gone.seconds - landed.seconds <= 0.5
    }

    func testTwoPagesScanThemselves() {
        app = XCUIApplication()
        app.launchArguments = ["-simCapture", "two-pages"]
        // Each picture's name, by what the app says when it is due.
        let pictures = [
            "moment.coming-closer": "moment-coming-closer", "moment.page-1": "moment-page-1",
            "moment.page-1-scanned": "moment-page-1-scanned", "moment.page-2": "moment-page-2",
            "moment.page-2-scanned": "moment-page-2-scanned",
            "cue.point-at-the-page": "cue-point-at-the-page", "cue.hold-still-to-scan": "cue-hold-still-to-scan",
            "cue.scanned-turn-the-page-or-tap-to-scan-again": "cue-scanned",
        ]
        let signals = SimSignals(Array(pictures.keys) + ["pages.1", "pages.2"])
        app.launch()
        started = Date()

        let camera = app.descendants(matching: .any).matching(identifier: "simCamera").firstMatch
        guard camera.waitForExistence(timeout: 40) else {
            XCTFail("The simulated camera never showed a picture")
            shot("no-camera")
            finish()
            return
        }

        // Follow the session until page 2 has been scanned and a few seconds
        // more have passed with no further scan.
        var told = 0
        var secondAt: Double?
        let end = Date().addingTimeInterval(300)
        while Date() < end {
            signals.wait(0.2)
            for name in signals.names.dropFirst(told) {
                told += 1
                note(String(format: "%6.1f s  the app said %@", seconds(), name))
                // The picture only: the controls would have to be asked of the app.
                if let picture = pictures[name] { shot(picture, controls: false) }
            }
            let now = seconds()
            if signals.heard("pages.2"), secondAt == nil { secondAt = now }
            if let secondAt, now - secondAt > 8 { break }
            // Fail fast: the first page is due well within two minutes, the
            // second within two more.
            if now > 120, !signals.heard("pages.1") || now > 240 {
                note("Giving up at \(Int(now)) s: \(signals.names.last ?? "the app said nothing")")
                break
            }
        }
        shot("two-pages")

        // The checks read the app's own record of what the screen showed and
        // when (SimCaptureFeed.record).
        let recordElement = app.descendants(matching: .any).matching(identifier: "simRecord").firstMatch
        let recorded = Self.parseRecord(recordElement.exists ? (recordElement.value as? String ?? "") : "")
        XCTAssertFalse(recorded.isEmpty, "The app kept no record of the session")
        note("The app's record (seconds, moment, instruction, pages, scan running):")
        for r in recorded {
            note(String(format: "%6.2f s  %@  |  %@  |  pages %d  |  %@", r.seconds, r.moment, r.cue, r.pages, r.scanning ? "scanning" : ""))
        }
        let seen = recorded.map { Seen(seconds: $0.seconds, moment: $0.moment, cue: $0.cue, pages: $0.pages) }

        // The cues, in order.
        XCTAssertTrue(seen.contains { $0.moment == "no page" && $0.cue.contains("Point at the page") },
                      "\"Point at the page\" was never said with no page in view")
        XCTAssertTrue(seen.contains { $0.moment == "page 1 scanned" && $0.cue.contains("Scanned. Turn the page, or tap to scan again") },
                      "\"Scanned. Turn the page, or tap to scan again\" was never said after page 1")
        // "Hold still to scan" only shortly before a scan starts: a page
        // arrives within a few seconds of it (a scan takes one to four).
        for (index, reading) in seen.enumerated() where reading.cue.contains("Hold still to scan") {
            XCTAssertFalse(reading.moment == "no page" || reading.moment == "page 1 scanned",
                           "\"Hold still to scan\" during \"\(reading.moment)\"")
            // The words that brought the page just landed, not yet taken down:
            // they were timed against that page, not the next.
            if Self.isLeftOver(seen, at: index) { continue }
            let later = seen[index...].first { $0.pages > reading.pages }
            if let later {
                XCTAssertLessThan(later.seconds - reading.seconds, 9,
                                  "\"Hold still to scan\" at \(reading.seconds) s, the next page only at \(later.seconds) s")
            } else {
                XCTFail("\"Hold still to scan\" at \(reading.seconds) s and no scan after it")
            }
        }
        // The scans started by themselves, one per page, the second only
        // after the page was turned.
        let firstPage = seen.first { $0.pages >= 1 }
        let secondPage = seen.first { $0.pages >= 2 }
        let turned = seen.first { $0.moment == "page 2" }
        XCTAssertNotNil(firstPage, "Page 1 never landed in the strip")
        XCTAssertNotNil(secondPage, "Page 2 never landed in the strip")
        if let firstPage {
            XCTAssertTrue(["page 1", "page 1 scanned"].contains(firstPage.moment),
                          "Page 1 landed during \"\(firstPage.moment)\"")
        }
        if let secondPage {
            XCTAssertTrue(["page 2", "page 2 scanned"].contains(secondPage.moment),
                          "Page 2 landed during \"\(secondPage.moment)\"")
            if let turned { XCTAssertLessThanOrEqual(turned.seconds, secondPage.seconds) }
        }
        XCTAssertFalse(seen.contains { $0.moment == "page 1 scanned" && $0.pages >= 2 },
                       "A second scan started before the page was turned")
        XCTAssertEqual(seen.last?.pages, 2, "Not two pages at the end")
        note("A scan was seen running (End scan): \(recorded.contains { $0.scanning })")

        // Both pages flattened: neither is "being made" any more. The
        // simulated session flattens with a lighter preset, seconds a page
        // even in a debug build.
        let strip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page '"))
        let flattenEnd = Date().addingTimeInterval((seen.last?.pages ?? 0) == 2 ? 300 : 0)
        var making = true
        var labels: [String] = []
        var lastFlatten = ""
        while Date() < flattenEnd {
            labels = strip.allElementsBoundByIndex.filter(\.exists).map(\.label)
            let said = cameraValue(camera)
            if said != lastFlatten {
                lastFlatten = said
                note(String(format: "%6.1f s  %@  |  %@", seconds(), labels.joined(separator: " / "), said))
            }
            making = labels.count < 2 || labels.contains { $0.contains("being made") }
            if !making {
                note(String(format: "%6.1f s  flattened: %@", seconds(), labels.joined(separator: " / ")))
                break
            }
            pause(2)
        }
        XCTAssertFalse(making, "Pages not made in 300 s")
        // Made well: the simulated page is clean, so neither is marked for a
        // new scan (that would be a timeout or a refusal; the log says which).
        for label in labels where label.contains("needs a new scan") {
            XCTFail("\(label.prefix(40))")
        }
        shot("flattened")

        // The document, from Documents, and its PDF.
        let documents = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Documents'")).firstMatch
        guard documents.waitForExistence(timeout: 10), documents.isHittable else {
            XCTFail("No Documents button")
            finish()
            return
        }
        // On a slow runner a tap can be lost, and the library or the
        // document can open late: each step taps again until its screen shows.
        let documentBar = app.navigationBars["Document"]
        guard openDocument(documents, documentBar: documentBar, when: "after scanning") else {
            finish()
            return
        }
        pause(1.5)
        shot("document")
        for number in [1, 2] {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page \(number),'")).firstMatch.exists,
                          "No page \(number)")
        }
        // A page the app flattened itself offers its 3D shape (the screen tour
        // sees only the sample page, whose shape is written for it).
        checkShapeTab(when: "after flattening", everyTap: true)
        checkAdjustEdges()
        for _ in 1...3 {
            if app.buttons["Save PDF…"].firstMatch.isHittable { break }
            app.swipeUp()
            pause(1)
        }
        let savePDF = app.buttons["Save PDF…"].firstMatch
        if savePDF.exists, savePDF.isHittable {
            // The system's save picker: "Save", and "Cancel" or "Close" (or
            // only a back arrow, on iOS 27).
            let save = app.buttons.matching(NSPredicate(format: "label == 'Save'")).firstMatch
            let closers = ["Cancel", "Close"].map { app.buttons.matching(NSPredicate(format: "label == %@", $0)).firstMatch }
            let open = openSavePicker(app, savePDF: savePDF, seconds: 60) {
                save.exists || closers.contains { $0.exists && $0.isHittable }
            }
            pause(1)
            shot("save-pdf")
            XCTAssertTrue(open, "Save PDF… did not open the save picker")
            if let closer = closers.first(where: { $0.exists && $0.isHittable }) {
                closer.tap()
            } else if open {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
                    .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
            }
            pause(1.5)
        } else {
            XCTFail("No Save PDF…")
        }

        // Closed and opened again (without -simCapture, which would clear the
        // captures): the page still offers its shape.
        app.terminate()
        app.launchArguments = []
        app.launch()
        let documentsAgain = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Documents'")).firstMatch
        if documentsAgain.waitForExistence(timeout: 60) {
            if openDocument(documentsAgain, documentBar: documentBar, when: "after the app was opened again") {
                checkShapeTab(when: "after the app was opened again")
            }
        } else {
            XCTFail("No Documents button after the app was opened again")
        }
        finish()
    }

    func testProbeShape() {
        app = XCUIApplication()
        app.launchArguments = ["-simCapture", "two-pages"]
        let signals = SimSignals(["pages.1", "pages.2"])
        app.launch()
        started = Date()
        signals.wait(for: "pages.2", until: Date().addingTimeInterval(120))
        let strip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page '"))
        let end = Date().addingTimeInterval(120)
        while Date() < end {
            let labels = strip.allElementsBoundByIndex.filter(\.exists).map(\.label)
            if labels.count >= 2, !labels.contains(where: { $0.contains("being made") }) { break }
            pause(2)
        }
        let documents = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Documents'")).firstMatch
        _ = documents.waitForExistence(timeout: 10)
        guard openDocument(documents, documentBar: app.navigationBars["Document"], when: "after scanning") else { return }
        pause(1.5)
        checkShapeTab(when: "after flattening", everyTap: true)
        app.terminate()
    }

    /// Opens the session's document from the Documents button: taps the
    /// button until the library lists it, then the row until the Document
    /// screen shows. False, with the failure said, when it never does.
    private func openDocument(_ documents: XCUIElement, documentBar: XCUIElement, when: String) -> Bool {
        // The session's document, the only one (the library starts empty).
        // Not the camera screen's "Done, 2 pages", still there behind the
        // sheet: the row is the one that can be pressed.
        let rows = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS '2 pages' AND NOT (label BEGINSWITH 'Done')"))
        var row: XCUIElement?
        let rowEnd = Date().addingTimeInterval(60)
        var tapped = false
        while row == nil, Date() < rowEnd {
            if documents.exists, documents.isHittable { documents.tap(); tapped = true }
            pause(2)
            row = rows.allElementsBoundByIndex.first { $0.exists && $0.isHittable }
        }
        shot("library-" + when.replacingOccurrences(of: " ", with: "-"))
        guard let row else {
            XCTFail(tapped ? "Document not in Documents (\(when))" : "The Documents button could not be pressed (\(when))")
            return false
        }
        note("Opening \"\(row.label)\" (\(when))")
        let barEnd = Date().addingTimeInterval(30)
        while !documentBar.exists, Date() < barEnd {
            if row.exists, row.isHittable { row.tap() }
            _ = documentBar.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(documentBar.exists, "Document did not open (\(when))")
        return documentBar.exists
    }

    /// From the Document screen: opens page 1, checks it offers the Shape
    /// tab and that the tab shows the shape, and goes back. Each tap is
    /// repeated until its screen shows, for a slow runner.
    private func checkShapeTab(when: String, everyTap: Bool = false) {
        let shapeTab = app.buttons.matching(NSPredicate(format: "label == 'Shape'")).firstMatch
        guard openPageOne(when: when) else { return }
        // The page's pictures and shape load after it opens.
        XCTAssertTrue(shapeTab.waitForExistence(timeout: 30),
                      "A page the app flattened itself has no Shape tab (\(when))")
        if shapeTab.exists {
            let shapeView = app.descendants(matching: .any).matching(identifier: "shapeView").firstMatch
            let viewEnd = Date().addingTimeInterval(30)
            while !shapeView.exists, Date() < viewEnd {
                if shapeTab.isHittable { shapeTab.tap() }
                _ = shapeView.waitForExistence(timeout: 5)
            }
            XCTAssertTrue(shapeView.exists, "The Shape tab shows no shape (\(when))")
            pause(1)
            shot("page-shape-" + when.replacingOccurrences(of: " ", with: "-"))
            if everyTap { checkEveryTapTakes(shapeTab, shapeView) }
        }
        closePageOne(when: when)
    }

    /// Each choice in the row takes at the first tap, with the camera running
    /// under the page. The camera's readings once redrew the page many times a
    /// second, and near half the taps were lost (the row stayed as it was).
    /// Eight taps, so that such a fault cannot pass by luck.
    private func checkEveryTapTakes(_ shapeTab: XCUIElement, _ shapeView: XCUIElement) {
        let flattened = app.buttons.matching(NSPredicate(format: "label == 'Flattened'")).firstMatch
        var lost = 0
        for _ in 0..<4 {
            for (tab, shows) in [(flattened, false), (shapeTab, true)] {
                tab.tap()
                let end = Date().addingTimeInterval(6)
                while shapeView.exists != shows, Date() < end { pause(0.2) }
                if shapeView.exists != shows { lost += 1 }
            }
        }
        XCTAssertEqual(lost, 0, "Taps on the page's row of choices were lost (of 8)")
    }

    private func openPageOne(when: String) -> Bool {
        let pages = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page 1,'"))
        let pageDone = app.buttons["resultDoneButton"].firstMatch
        let openEnd = Date().addingTimeInterval(40)
        while !pageDone.exists, Date() < openEnd {
            pages.allElementsBoundByIndex.first { $0.isHittable }?.tap()
            _ = pageDone.waitForExistence(timeout: 5)
        }
        if !pageDone.exists { XCTFail("Page 1 did not open (\(when))") }
        return pageDone.exists
    }

    private func closePageOne(when: String) {
        let pageDone = app.buttons["resultDoneButton"].firstMatch
        let closeEnd = Date().addingTimeInterval(30)
        while pageDone.exists, Date() < closeEnd {
            if pageDone.isHittable { pageDone.tap() }
            pause(2)
        }
        XCTAssertFalse(pageDone.exists, "Page 1 did not close (\(when))")
    }

    // MARK: Adjust edges

    /// Page 1's outline moved by hand: the screen opens with four corners, a
    /// dragged corner moves, Done makes the page again inside the new outline
    /// (its details then say the edges were set by hand), and Reset goes back
    /// to the automatic one.
    private func checkAdjustEdges() {
        guard openPageOne(when: "to adjust its edges") else { return }
        // What the page says of itself is under Details.
        let details = app.descendants(matching: .any).matching(identifier: "detailsDisclosure").firstMatch
        let byHand = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'page edges set by hand'")).firstMatch
        let anyWords = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'fit error'")).firstMatch
        let detailsEnd = Date().addingTimeInterval(40)
        while !anyWords.exists, Date() < detailsEnd {
            let word = app.buttons.matching(NSPredicate(format: "label == 'Details'")).allElementsBoundByIndex.last { $0.isHittable }
            if let word { word.tap() } else if details.exists { details.tap() }
            _ = anyWords.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(anyWords.exists, "The page's Details did not open")
        XCTAssertFalse(byHand.exists, "The page says its edges were set by hand before they were")

        guard openEdges() else {
            closePageOne(when: "after its edges did not open")
            return
        }
        let corner = app.descendants(matching: .any).matching(identifier: "edgeCorner0").firstMatch
        let reset = app.buttons["edgesReset"].firstMatch
        for index in 0...3 {
            let one = app.descendants(matching: .any).matching(identifier: "edgeCorner\(index)").firstMatch
            XCTAssertTrue(one.exists, "No corner \(index) on Adjust edges")
        }
        XCTAssertFalse(reset.exists, "Reset is offered with nothing to go back from")
        shot("adjust-edges")

        // Sideways too: the corners and the buttons are all there.
        XCUIDevice.shared.orientation = .landscapeLeft
        pause(2)
        XCTAssertTrue(corner.exists, "No corner sideways")
        XCTAssertTrue(app.buttons["edgesDone"].firstMatch.isHittable, "Done cannot be pressed sideways")
        shot("adjust-edges-sideways")
        checkEdgesSideways()
        XCUIDevice.shared.orientation = .portrait
        pause(2)

        // The first corner, a little way toward the middle of the page.
        let before = corner.value as? String ?? ""
        let from = corner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let to = from.withOffset(CGVector(dx: 24, dy: 24))
        from.press(forDuration: 0.3, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.5)
        pause(1)
        let after = corner.value as? String ?? ""
        note("Corner 1 from \(before) to \(after)")
        XCTAssertNotEqual(before, after, "Dragging a corner did not move it")
        XCTAssertTrue(reset.exists, "No Reset after a corner was moved")
        shot("adjust-edges-moved")
        leaveEdges()
        XCTAssertTrue(waitFor(byHand, toExist: true, seconds: 300),
                      "The page was not made again inside the outline drawn")
        shot("page-edges-by-hand")

        // Back to the automatic outline.
        if openEdges() {
            XCTAssertTrue(reset.waitForExistence(timeout: 5), "No Reset for an outline drawn before")
            if reset.exists { reset.tap() }
            pause(1)
            XCTAssertFalse(reset.exists, "Reset did not put the automatic outline back")
            leaveEdges()
            XCTAssertTrue(waitFor(byHand, toExist: false, seconds: 300),
                          "The page was not made again with the automatic outline")
        }
        shot("page-edges-automatic")
        closePageOne(when: "after its edges were adjusted")
    }

    /// Sideways the photo is large, the corners sit on it where they say they
    /// are, and a dragged corner follows the finger. Left reset, as found.
    private func checkEdgesSideways() {
        let photo = app.descendants(matching: .any).matching(identifier: "edgesPhoto").firstMatch
        guard photo.exists else {
            XCTFail("No photo on Adjust edges sideways")
            return
        }
        let window = app.windows.firstMatch.frame
        let short = min(window.width, window.height)
        XCTAssertGreaterThanOrEqual(photo.frame.height, short * 0.6,
                                    "The photo sideways is small: \(photo.frame) in \(window)")
        XCTAssertTrue(app.buttons["edgesCancel"].firstMatch.isHittable, "Cancel cannot be pressed sideways")
        for index in 0...3 { checkCorner(index, on: photo.frame) }

        let corner = app.descendants(matching: .any).matching(identifier: "edgeCorner0").firstMatch
        let from = corner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let goal = CGPoint(x: corner.frame.midX + 24, y: corner.frame.midY + 24)
        let to = from.withOffset(CGVector(dx: 24, dy: 24))
        from.press(forDuration: 0.3, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.5)
        pause(1)
        XCTAssertEqual(corner.frame.midX, goal.x, accuracy: 8, "The corner did not follow the finger across")
        XCTAssertEqual(corner.frame.midY, goal.y, accuracy: 8, "The corner did not follow the finger down")
        checkCorner(0, on: photo.frame)
        shot("adjust-edges-sideways-moved")
        let reset = app.buttons["edgesReset"].firstMatch
        XCTAssertTrue(reset.exists && reset.isHittable, "No Reset sideways after a corner was moved")
        if reset.exists { reset.tap() }
        pause(1)
    }

    /// A corner stands at the share of the photo its value says.
    private func checkCorner(_ index: Int, on photo: CGRect) {
        let corner = app.descendants(matching: .any).matching(identifier: "edgeCorner\(index)").firstMatch
        let value = corner.value as? String ?? ""
        let shares = value.split { !$0.isNumber }.compactMap { Double($0) }
        guard shares.count == 2 else {
            XCTFail("Corner \(index) says \"\(value)\"")
            return
        }
        let x = photo.minX + photo.width * CGFloat(shares[0] / 100)
        let y = photo.minY + photo.height * CGFloat(shares[1] / 100)
        XCTAssertEqual(corner.frame.midX, x, accuracy: photo.width * 0.01 + 2, "Corner \(index) is off the photo across")
        XCTAssertEqual(corner.frame.midY, y, accuracy: photo.height * 0.01 + 2, "Corner \(index) is off the photo down")
    }

    private func openEdges() -> Bool {
        let adjust = app.buttons["adjustEdges"].firstMatch
        let done = app.buttons["edgesDone"].firstMatch
        let end = Date().addingTimeInterval(60)
        while !done.exists, Date() < end {
            if adjust.exists, adjust.isHittable { adjust.tap() }
            _ = done.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(done.exists, "Adjust edges did not open")
        return done.exists
    }

    private func leaveEdges() {
        let done = app.buttons["edgesDone"].firstMatch
        let end = Date().addingTimeInterval(30)
        while done.exists, Date() < end {
            if done.isHittable { done.tap() }
            pause(2)
        }
        XCTAssertFalse(done.exists, "Adjust edges did not close")
    }

    private func waitFor(_ element: XCUIElement, toExist wanted: Bool, seconds: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while element.exists != wanted, Date() < end { pause(1) }
        return element.exists == wanted
    }

    // MARK: Helpers

    private struct Recorded {
        var seconds: Double
        var moment: String
        var cue: String
        var pages: Int
        var scanning: Bool
        /// Which way up the screen stood ("portrait", "landscapeRight", …).
        var view: String
    }

    /// The app's record: a line per change,
    /// "seconds\tmoment\tcue\tpages\tscanning\tview".
    private static func parseRecord(_ text: String) -> [Recorded] {
        text.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 5, let seconds = Double(f[0]) else { return nil }
            return Recorded(seconds: seconds, moment: f[1], cue: f[2], pages: Int(f[3]) ?? 0,
                            scanning: f[4] == "yes", view: f.count > 5 ? f[5] : "")
        }
    }

    private func seconds() -> Double { Date().timeIntervalSince(started) }

    /// The simulated camera's value: what the page finder and the flattener
    /// last said.
    private func cameraValue(_ camera: XCUIElement) -> String {
        camera.exists ? (camera.value as? String ?? "") : ""
    }

    private func note(_ line: String) {
        log.append(line)
        print("SimCapture UI: \(line)")
    }

    /// The log of what the screen said, as an attachment (CI prints it).
    private func finish() {
        let attachment = XCTAttachment(string: log.joined(separator: "\n"))
        attachment.name = "sim-log"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.terminate()
    }

    /// The element's frame once it has the shape (width over height) a turn of
    /// the phone gives it, or as it is after ten seconds: read while the
    /// screen turns, it is somewhere between the two.
    private func settledFrame(of element: XCUIElement, shape: CGFloat) -> CGRect {
        let end = Date().addingTimeInterval(10)
        var frame = CGRect.zero
        repeat {
            pause(0.5)
            frame = element.exists ? element.frame : .zero
        } while abs(frame.width / max(1, frame.height) - shape) > 0.03 && Date() < end
        return frame
    }

    /// `controls`: with what the screen holds, which the app must be asked for.
    private func shot(_ name: String, controls: Bool = true) {
        shotNumber += 1
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = String(format: "sim-%02d-%@", shotNumber, name)
        attachment.lifetime = .keepAlways
        add(attachment)
        guard controls else { return }
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = attachment.name! + "-tree"
        tree.lifetime = .keepAlways
        add(tree)
    }

    private func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }
}
