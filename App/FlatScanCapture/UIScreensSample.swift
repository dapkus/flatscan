// For the UI tests only (App/FlatScanCaptureUITests): with the launch
// argument -uiScreens, the app starts with one small made-up document of two
// pages and an open book's two pages, so the library, document, page and text
// screens have something to show. The page picture is drawn here (a white page with grey bars for
// lines); the text is invented. Built for the simulator in Debug only:
// nothing here is in an app on a phone.

#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit

enum UIScreensSample {
    static let argument = "-uiScreens"
    static let documentID = "ui-screens-sample"
    static let documentName = "Sample letter"
    static let captures = ["ui-screens-sample-1", "ui-screens-sample-2"]
    /// An open book's spread, cut at its gutter: the document's pages 3 and 4.
    static let spreadCapture = "ui-screens-sample-spread"

    /// The app was launched for the screen tour. The scan screen then also
    /// shows the sign of sharing (as after a shared scan), which the tour's
    /// simulator, with no upload key, would otherwise never show.
    static var isAsked: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    /// With -uiScreensSplitting as well, the book is page 2 of the document and
    /// starts whole. Once the UI test asks (`splitAsk`), each swipe of the pager
    /// splits or joins it, a moment after the finger starts, as if the flattener
    /// had just made it. The last one splits.
    static let splittingArgument = "-uiScreensSplitting"
    private static var isSplitting: Bool { ProcessInfo.processInfo.arguments.contains(splittingArgument) }
    private static let splitAsk = "com.dapkus.flatscan.sim.ask.split"
    private static let splitDone = "com.dapkus.flatscan.sim.split.done"
    /// Odd, so that the last one splits.
    private static let splitRounds = 25
    /// Seconds from a swipe's start to the change, in turn: under the finger,
    /// and while the page slides on after it.
    private static let splitDelays: [TimeInterval] = [0, 0.08, 0.16, 0.24, 0.32]
    private static var splitRound = 0
    private static weak var model: AppModel?
    private static let swipeWatch = SwipeWatch()

    private final class SwipeWatch: NSObject {
        @objc func panned(_ pan: UIPanGestureRecognizer) {
            if pan.state == .began { UIScreensSample.swipeBegan() }
        }
    }

    /// Waits for the test's asking. Main thread; does nothing without the argument.
    static func listenForSplitting(_ model: AppModel) {
        guard isAsked, isSplitting else { return }
        Self.model = model
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            DispatchQueue.main.async { UIScreensSample.watchPager() }
        }, splitAsk as CFString, nil, .deliverImmediately)
    }

    /// With -uiScreensUnfinished as well, the document gets a last page that is still being
    /// made, until the UI test asks (`finishAsk`) for it to be done.
    static let unfinishedArgument = "-uiScreensUnfinished"
    private static let unfinishedCapture = "ui-screens-sample-unfinished"
    private static let finishAsk = "com.dapkus.flatscan.sim.ask.finish"

    /// Main thread, once the model has looked for unfinished pages; does nothing without the argument.
    static func listenForFinishing(_ model: AppModel) {
        guard isAsked, ProcessInfo.processInfo.arguments.contains(unfinishedArgument) else { return }
        Self.model = model
        // Its files are there already: only the document does not know.
        let folder = DocumentStore.captureFolder(unfinishedCapture)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.copyItem(at: DocumentStore.captureFolder(captures[0]), to: folder)
        _ = model.documents.addPage(capture: unfinishedCapture, timeLimit: false)
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            DispatchQueue.main.async { UIScreensSample.model?.simPageMade(capture: UIScreensSample.unfinishedCapture) }
        }, finishAsk as CFString, nil, .deliverImmediately)
    }

    /// With -uiScreensMore as well: a second document, of one page "worth a look", and six old scans
    /// that are no page of any, each with 2 MB of depth. The newest six scans are
    /// always kept whole, and the documents' four are newer, so "Free up space" has
    /// four of the old ones to trim.
    static let moreArgument = "-uiScreensMore"
    private static let moreName = "Second letter"

    private static func seedMore() {
        let fm = FileManager.default
        let capture = "ui-screens-sample-second"
        try? fm.copyItem(at: DocumentStore.captureFolder(captures[0]), to: DocumentStore.captureFolder(capture))
        let page = DocumentPage(id: "second-page-1", capture: capture, state: .done, verdict: "good", mark: "look")
        DocumentStore.save(ScanDocument(id: "ui-screens-second", name: moreName, nameIsDefault: false,
                                        created: Date().addingTimeInterval(-3600), pages: [page]))
        for number in 1...6 {
            let folder = DocumentStore.captureFolder("ui-screens-old-\(number)")
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? Data("{}".utf8).write(to: folder.appendingPathComponent(CaptureFormat.manifestFileName))
            try? Data(count: 2 * 1_048_576).write(to: folder.appendingPathComponent("depth_0000.bin"))
            try? fm.setAttributes([.creationDate: Date().addingTimeInterval(-86_400 * Double(number))],
                                  ofItemAtPath: folder.path)
        }
    }

    /// Hears the swipes of the page screen on top: SwiftUI's pager is a
    /// collection view. If it ever is not, no swipe is heard and the test fails.
    private static func watchPager() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                var top = window.rootViewController
                while let next = top?.presentedViewController { top = next }
                if let view = top?.view { watch(view) }
            }
        }
    }

    private static func watch(_ view: UIView) {
        if let pager = view as? UICollectionView {
            pager.panGestureRecognizer.addTarget(swipeWatch, action: #selector(SwipeWatch.panned(_:)))
        }
        view.subviews.forEach(watch)
    }

    private static func swipeBegan() {
        guard splitRound < splitRounds else { return }
        let round = splitRound
        splitRound += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + splitDelays[round % splitDelays.count]) {
            SpreadFiles.setJoined(round % 2 == 1, in: DocumentStore.captureFolder(spreadCapture))
            model?.simPageMade(capture: spreadCapture)
            guard round == splitRounds - 1 else { return }
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                 CFNotificationName(splitDone as CFString), nil, nil, true)
        }
    }

    /// Writes the sample document and makes it the open one, if the app was
    /// launched with -uiScreens. The simulator's documents, scans and settings from
    /// earlier launches go first: no test finds what another left.
    static func seedIfAsked() {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return }
        let fm = FileManager.default
        let defaults = UserDefaults.standard
        SimSettings.clear()
        // No question about sharing scans over the screens, and Scan mode first.
        defaults.set(false, forKey: TestSheets.Key.shareScans)
        defaults.set(ScanMode.auto.rawValue, forKey: "scanMode")

        try? fm.removeItem(at: DocumentStore.root)
        try? fm.removeItem(at: CaptureLibrary.capturesRoot)
        CaptureLibrary.ensureRoot()
        let jpeg = pageImage().jpegData(compressionQuality: 0.85)
        var pages: [DocumentPage] = []
        for (index, capture) in captures.enumerated() {
            let folder = DocumentStore.captureFolder(capture)
            try? fm.removeItem(at: folder)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? jpeg?.write(to: folder.appendingPathComponent(FlattenFiles.flattened))
            try? jpeg?.write(to: folder.appendingPathComponent(FlattenFiles.plain))
            PageShapeFile.writeSample(in: folder)
            // The result screen shows the text only beside a flatten summary.
            try? Data(summaryJSON.utf8).write(to: folder.appendingPathComponent(FlattenFiles.summary))
            if let data = try? JSONEncoder().encode(reading(page: index + 1)) {
                try? data.write(to: folder.appendingPathComponent(TextFiles.ocr))
            }
            pages.append(DocumentPage(id: "sample-page-\(index + 1)", capture: capture,
                                      state: .done, verdict: "good", mark: "fine"))
        }
        // The spread: the whole picture in the capture folder, each page in its own.
        let spread = DocumentStore.captureFolder(spreadCapture)
        try? fm.removeItem(at: spread)
        try? fm.createDirectory(at: spread, withIntermediateDirectories: true)
        try? spreadImage().jpegData(compressionQuality: 0.85)?.write(to: spread.appendingPathComponent(FlattenFiles.flattened))
        try? Data(spreadSummaryJSON.utf8).write(to: spread.appendingPathComponent(FlattenFiles.summary))
        // Its photo and shape, which its two pages show too.
        try? spreadImage().jpegData(compressionQuality: 0.85)?.write(to: spread.appendingPathComponent("image_000.jpg"))
        PageShapeFile.writeSample(in: spread)
        // The whole spread's own text, as the flattener reads it before the cut.
        if let data = try? JSONEncoder().encode(reading(page: 3)) {
            try? data.write(to: spread.appendingPathComponent(TextFiles.ocr))
        }
        for half in 0..<2 {
            let folder = SpreadFiles.pageFolder(spread, page: half)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? jpeg?.write(to: folder.appendingPathComponent(FlattenFiles.flattened))
            try? Data(summaryJSON.utf8).write(to: folder.appendingPathComponent(FlattenFiles.summary))
            if let data = try? JSONEncoder().encode(reading(page: 3 + half)) {
                try? data.write(to: folder.appendingPathComponent(TextFiles.ocr))
            }
            // The second page has a look of its own, which Join and Split must keep.
            pages.append(DocumentPage(id: "sample-page-\(3 + half)", capture: spreadCapture,
                                      state: .done, verdict: "good", mark: "fine",
                                      look: half == 1 ? ScanLook.greyscale.rawValue : nil, spreadPage: half))
        }
        if isSplitting {
            SpreadFiles.setJoined(true, in: spread)
            pages.removeAll { $0.capture == spreadCapture }
            pages.insert(DocumentPage(id: "sample-page-3", capture: spreadCapture,
                                      state: .done, verdict: "good", mark: "fine"), at: 1)
        }
        let document = ScanDocument(id: documentID, name: documentName, nameIsDefault: false,
                                    created: Date(), pages: pages)
        DocumentStore.save(document)
        for page in pages {
            DocumentStore.makeThumbnail(documentID: documentID, key: page.thumbKey, folder: page.folder, turnsClockwise: 0)
        }
        if ProcessInfo.processInfo.arguments.contains(moreArgument) { seedMore() }
        // The open document, so the scan screen shows its strip and Done.
        defaults.set(documentID, forKey: "currentDocument")
    }

    /// A Letter page at 150 dpi: white, with grey bars where lines of print go.
    static func pageImage() -> UIImage {
        let size = CGSize(width: 1275, height: 1650)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.55, alpha: 1).setFill()
            // A heading, then paragraphs of lines of varied length.
            context.fill(CGRect(x: 150, y: 180, width: 520, height: 34))
            var y = 290.0
            let widths: [Double] = [960, 940, 975, 900, 610]
            for paragraph in 0..<5 {
                for (line, width) in widths.enumerated() {
                    let shorter = Double((paragraph * 37 + line * 53) % 120)
                    context.fill(CGRect(x: 150, y: y, width: width - shorter, height: 16))
                    y += 34
                }
                y += 34
            }
        }
    }

    /// Two such pages side by side: a book's spread, with a grey gutter.
    static func spreadImage() -> UIImage {
        let page = pageImage()
        let size = CGSize(width: page.size.width * 2, height: page.size.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            page.draw(at: .zero)
            page.draw(at: CGPoint(x: page.size.width, y: 0))
            UIColor(white: 0.8, alpha: 1).setFill()
            context.fill(CGRect(x: page.size.width - 10, y: 0, width: 20, height: size.height))
        }
    }

    /// The whole spread's numbers, with where it is cut (FlattenKit's `SpreadReport`).
    static let spreadSummaryJSON = summaryJSON
        .replacingOccurrences(of: "\"widthPixels\": 1275", with: "\"widthPixels\": 2550")
        .replacingOccurrences(of: "\"widthMM\": 215.9", with: "\"widthMM\": 431.8")
        .replacingOccurrences(of: "\"pageFound\": true,", with: """
          "pageFound": true,
          "spread": {
            "split": true, "axis": "x", "extent": 2550, "gutter": [1275, 1275],
            "score": 17.5, "source": "line", "why": "a sample",
            "evidence": {
              "valley": 1, "valleyMM": 12, "line": 1, "lineEnds": 1, "margin": 1,
              "printBoth": 1, "printCrosses": 0, "printAlong": 0.1
            }
          },
        """)

    private static let lines = [
        "Sample letter",
        "This page is drawn by the app for its screen tests.",
        "It holds no real scan and no real text.",
        "The quick brown fox jumps over the lazy dog.",
        "Pack my box with five dozen liquor jugs.",
    ]

    private static func reading(page: Int) -> TextReading {
        let text = lines + ["Page \(page)"]
        let textLines = text.enumerated().map { index, line in
            TextLine(text: line, confidence: 1,
                     box: TextBox(x: 0.12, y: 0.11 + Double(index) * 0.06, width: 0.75, height: 0.02),
                     pass: 0, corners: nil)
        }
        let words = text.reduce(0) { $0 + $1.split(separator: " ").count }
        let characters = text.reduce(0) { $0 + $1.count }
        let totals = TextTotals(source: FlattenFiles.flattened, lines: text.count, words: words,
                                characters: characters, meanConfidence: 1, lowConfidence: 1,
                                seconds: 0.1, turnsClockwise: 0)
        return TextReading(revision: 3, totals: totals, others: [], lines: textLines)
    }

    /// The fields `flatten.json` must have, for a flat page that came out well.
    static let summaryJSON = """
    {
      "version": 1,
      "quarterTurnsClockwise": 0,
      "stillIndex": 0,
      "stillFile": "image_0000.jpg",
      "dpi": 150.0,
      "widthPixels": 1275,
      "heightPixels": 1650,
      "widthMM": 215.9,
      "heightMM": 279.4,
      "panelCount": 1,
      "creases": [],
      "residualRmsMM": 0.4,
      "poseMode": "tracked",
      "stillPoseTracked": true,
      "framesUsed": 30,
      "frameCount": 30,
      "timings": {
        "load": 0.1, "region": 0.1, "points": 0.1, "align": 0.1,
        "fit": 0.1, "flatten": 0.1, "plain": 0.1, "total": 0.7
      },
      "warnings": [],
      "notes": [],
      "pageFound": true,
      "pageConfidence": 0.95
    }
    """
}
#endif
