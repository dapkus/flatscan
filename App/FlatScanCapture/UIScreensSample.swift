// For the UI tests only (App/FlatScanCaptureUITests): with the launch
// argument -uiScreens, the app starts with one small made-up document of two
// pages, so the library, document, page and text screens have something to
// show. The page picture is drawn here (a white page with grey bars for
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
    static let spreadCapture = "ui-screens-sample-spread"

    /// Writes the sample document and makes it the open one, if the app was
    /// launched with -uiScreens. Replaces the sample of an earlier launch.
    static func seedIfAsked() {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return }
        let fm = FileManager.default
        let defaults = UserDefaults.standard
        // No question about sharing scans over the screens, and Scan mode first.
        defaults.set(false, forKey: TestSheets.Key.shareScans)
        defaults.set(ScanMode.auto.rawValue, forKey: "scanMode")

        CaptureLibrary.ensureRoot()
        DocumentStore.delete(documentID)
        let jpeg = pageImage().jpegData(compressionQuality: 0.85)
        var pages: [DocumentPage] = []
        for (index, capture) in captures.enumerated() {
            let folder = DocumentStore.captureFolder(capture)
            try? fm.removeItem(at: folder)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? jpeg?.write(to: folder.appendingPathComponent(FlattenFiles.flattened))
            try? jpeg?.write(to: folder.appendingPathComponent(FlattenFiles.plain))
            // The result screen shows the text only beside a flatten summary.
            try? Data(summaryJSON.utf8).write(to: folder.appendingPathComponent(FlattenFiles.summary))
            if let data = try? JSONEncoder().encode(reading(page: index + 1)) {
                try? data.write(to: folder.appendingPathComponent(TextFiles.ocr))
            }
            pages.append(DocumentPage(id: "sample-page-\(index + 1)", capture: capture,
                                      state: .done, verdict: "good", mark: "fine"))
        }
        // An open book's spread, cut at its gutter into two pages: pages 3 and 4.
        let spread = DocumentStore.captureFolder(spreadCapture)
        try? fm.removeItem(at: spread)
        try? fm.createDirectory(at: spread, withIntermediateDirectories: true)
        try? spreadImage().jpegData(compressionQuality: 0.85)?.write(to: spread.appendingPathComponent(FlattenFiles.flattened))
        try? Data(spreadSummaryJSON.utf8).write(to: spread.appendingPathComponent(FlattenFiles.summary))
        for half in 0..<2 {
            let folder = SpreadFiles.pageFolder(spread, page: half)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? jpeg?.write(to: folder.appendingPathComponent(FlattenFiles.flattened))
            try? Data(summaryJSON.utf8).write(to: folder.appendingPathComponent(FlattenFiles.summary))
            if let data = try? JSONEncoder().encode(reading(page: 3 + half)) {
                try? data.write(to: folder.appendingPathComponent(TextFiles.ocr))
            }
            pages.append(DocumentPage(id: "sample-page-\(3 + half)", capture: spreadCapture,
                                      state: .done, verdict: "good", mark: "fine", spreadPage: half))
        }
        let document = ScanDocument(id: documentID, name: documentName, nameIsDefault: false,
                                    created: Date(), pages: pages)
        DocumentStore.save(document)
        for page in pages {
            DocumentStore.makeThumbnail(documentID: documentID, key: page.thumbKey, folder: page.folder, turnsClockwise: 0)
        }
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

    /// The whole spread's numbers, with where it was cut.
    private static let spreadSummaryJSON = summaryJSON
        .replacingOccurrences(of: "\"widthPixels\": 1275", with: "\"widthPixels\": 2550")
        .replacingOccurrences(of: "\"widthMM\": 215.9", with: "\"widthMM\": 431.8")
        .replacingOccurrences(of: "\"pageFound\": true,", with: """
          "pageFound": true,
          "spread": {
            "split": true, "confidence": 0.9, "axis": "x",
            "gutterPixel": 1275, "gutterShare": 0.5, "gutterMM": 215.9, "extentMM": 431.8,
            "firstEnd": 1265, "secondStart": 1285, "extent": 2550,
            "firstMM": [214.2, 279.4], "secondMM": [214.2, 279.4],
            "valleyDepthMM": 20, "fullHeightShare": 1, "otherFoldMM": 0,
            "corridorMM": 40, "corridorInk": 0, "linesAcross": ["across", "across"],
            "gutterDarker": 0.2, "reasons": ["a sample"]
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
    private static let summaryJSON = """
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
