// Reads the print on a flattened page with Apple Vision, saves what it read
// beside the pictures, and makes a PDF whose text can be searched.
//
// The reader sees pixels only. It is given no word about what the capture is:
// not its name, its tag or its remarks.

import Foundation
import Vision
import UIKit
import ImageIO
import CoreGraphics
import CoreText

/// Files the reader adds to a capture folder.
enum TextFiles {
    static let ocr = "ocr.json"
    static let text = "text.txt"
}

/// A rectangle in fractions of the picture's width and height, measured from
/// the top left corner.
struct TextBox: Codable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

struct TextLine: Codable {
    var text: String
    /// Vision's confidence in this line, 0 to 1. It comes in coarse steps.
    var confidence: Double
    var box: TextBox
}

/// The count for one picture.
struct TextTotals: Codable {
    /// File name of the picture that was read.
    var source: String
    var lines: Int
    var words: Int
    var characters: Int
    /// Mean of the lines' confidence, each line weighted by its words.
    var meanConfidence: Double
    /// The confidence that nine lines in ten reach or beat.
    var lowConfidence: Double
    var seconds: Double
    /// Quarter turns clockwise given to the picture before it read best.
    var turnsClockwise: Int
}

/// What `ocr.json` holds.
struct TextReading: Codable {
    var version = 1
    var engine = "Apple Vision VNRecognizeTextRequest, accurate, language correction on"
    var revision: Int
    /// The flattened picture's count. Its lines follow.
    var totals: TextTotals
    /// Counts for other pictures of the same page, to compare: the plain one.
    var others: [TextTotals]
    /// Lines in reading order. Boxes are fractions of the picture after it is
    /// turned `totals.turnsClockwise` quarter turns clockwise.
    var lines: [TextLine]

    /// The text in reading order. Pieces on one row are joined on one line.
    var plainText: String {
        TextReader.rows(lines).map { row in
            row.map { $0.text }.joined(separator: "   ")
        }.joined(separator: "\n")
    }

    /// One sentence for the result screen.
    var plainWords: String {
        guard totals.words > 0 else { return "Text: none could be read." }
        var words = String(format: "Text: %d words read, confidence %.2f", totals.words, totals.meanConfidence)
        if let other = others.first {
            words += String(format: " (%@: %d words, %.2f)", other.source, other.words, other.meanConfidence)
        }
        return words + "."
    }

    /// True when much of the text may be wrong.
    var isDoubtful: Bool {
        totals.words > 0 && (totals.meanConfidence < 0.6 || totals.lowConfidence < 0.35)
    }
}

enum TextReader {
    /// Reads one picture file. Blocks; call it off the main thread. Nil if
    /// the picture cannot be read at all.
    ///
    /// The picture is read as stored. If little comes of that, the three other
    /// quarter turns are tried, for a page shot sideways or upside down, and
    /// the best is kept.
    static func read(pictureAt url: URL) -> (totals: TextTotals, lines: [TextLine], revision: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let started = ProcessInfo.processInfo.systemUptime
        guard var best = recognise(image, turnsClockwise: 0) else { return nil }
        var bestTurns = 0
        if isPoor(best.lines) {
            for turns in 1...3 {
                guard let other = recognise(image, turnsClockwise: turns) else { continue }
                if score(other.lines) > score(best.lines) * 1.2 {
                    best = other
                    bestTurns = turns
                }
            }
        }
        let ordered = rows(best.lines).flatMap { $0 }
        let seconds = ProcessInfo.processInfo.systemUptime - started
        let totals = makeTotals(ordered, source: url.lastPathComponent, seconds: seconds, turns: bestTurns)
        return (totals, ordered, best.revision)
    }

    /// Reads the flattened picture of a capture, and the plain one beside it
    /// when `comparePlain` is set, and saves `ocr.json` and `text.txt` in the
    /// folder. Blocks. Returns nil, and leaves no files, if the flattened
    /// picture cannot be read, or if `stillWanted` says no once the reading is
    /// done (the job was given up, and the folder may be being zipped).
    @discardableResult
    static func readAndSave(captureFolder: URL, flattened: String, plain: String?,
                            comparePlain: Bool,
                            stillWanted: () -> Bool = { true }) -> TextReading? {
        let fm = FileManager.default
        let ocrURL = captureFolder.appendingPathComponent(TextFiles.ocr)
        let textURL = captureFolder.appendingPathComponent(TextFiles.text)
        // Text from an earlier run must not outlive its picture.
        try? fm.removeItem(at: ocrURL)
        try? fm.removeItem(at: textURL)

        guard let main = read(pictureAt: captureFolder.appendingPathComponent(flattened)) else { return nil }
        var others: [TextTotals] = []
        if comparePlain, let plain {
            let plainURL = captureFolder.appendingPathComponent(plain)
            if fm.fileExists(atPath: plainURL.path), let other = read(pictureAt: plainURL) {
                others.append(other.totals)
            }
        }
        guard stillWanted() else { return nil }
        let reading = TextReading(revision: main.revision, totals: main.totals, others: others, lines: main.lines)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(reading).write(to: ocrURL, options: .atomic)
            try Data(reading.plainText.utf8).write(to: textURL, options: .atomic)
        } catch {
            try? fm.removeItem(at: ocrURL)
            try? fm.removeItem(at: textURL)
            return nil
        }
        return reading
    }

    /// The saved reading of a capture, if there is one.
    static func load(captureFolder: URL) -> TextReading? {
        guard let data = try? Data(contentsOf: captureFolder.appendingPathComponent(TextFiles.ocr)) else {
            return nil
        }
        return try? JSONDecoder().decode(TextReading.self, from: data)
    }

    // MARK: Vision

    private static func orientation(turnsClockwise: Int) -> CGImagePropertyOrientation {
        switch ((turnsClockwise % 4) + 4) % 4 {
        case 1: return .right
        case 2: return .down
        case 3: return .left
        default: return .up
        }
    }

    private static func recognise(_ image: CGImage, turnsClockwise: Int) -> (lines: [TextLine], revision: Int)? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let handler = VNImageRequestHandler(cgImage: image,
                                            orientation: orientation(turnsClockwise: turnsClockwise),
                                            options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        var lines: [TextLine] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            // Vision measures from the bottom left; we keep the top left.
            let box = observation.boundingBox
            lines.append(TextLine(text: text,
                                  confidence: Double(candidate.confidence),
                                  box: TextBox(x: Double(box.minX), y: Double(1 - box.maxY),
                                               width: Double(box.width), height: Double(box.height))))
        }
        return (lines, request.revision)
    }

    // MARK: Counting

    private static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).count
    }

    /// Words weighted by confidence: more words, read more surely, is better.
    private static func score(_ lines: [TextLine]) -> Double {
        lines.reduce(0) { $0 + Double(wordCount($1.text)) * $1.confidence }
    }

    private static func isPoor(_ lines: [TextLine]) -> Bool {
        let words = lines.reduce(0) { $0 + wordCount($1.text) }
        if words < 5 { return true }
        return score(lines) / Double(words) < 0.4
    }

    private static func makeTotals(_ lines: [TextLine], source: String, seconds: Double, turns: Int) -> TextTotals {
        var words = 0
        var characters = 0
        var weighted = 0.0
        for line in lines {
            let count = wordCount(line.text)
            words += count
            characters += line.text.count
            weighted += Double(count) * line.confidence
        }
        let sorted = lines.map { $0.confidence }.sorted()
        let low = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, sorted.count / 10)]
        return TextTotals(source: source, lines: lines.count, words: words, characters: characters,
                          meanConfidence: words > 0 ? weighted / Double(words) : 0,
                          lowConfidence: low, seconds: seconds, turnsClockwise: turns)
    }

    /// Lines gathered into rows, top to bottom, each row left to right. Two
    /// lines share a row when their middles lie within half a line's height,
    /// as an item and its price do on a receipt.
    static func rows(_ lines: [TextLine]) -> [[TextLine]] {
        let sorted = lines.sorted { ($0.box.y + $0.box.height / 2) < ($1.box.y + $1.box.height / 2) }
        var rows: [[TextLine]] = []
        var rowMiddle = 0.0
        for line in sorted {
            let middle = line.box.y + line.box.height / 2
            if var last = rows.last, let first = last.first,
               abs(middle - rowMiddle) < 0.5 * min(first.box.height, line.box.height) {
                last.append(line)
                rows[rows.count - 1] = last
            } else {
                rows.append([line])
                rowMiddle = middle
            }
        }
        return rows.map { row in row.sorted { $0.box.x < $1.box.x } }
    }
}

// MARK: Searchable PDF

enum SearchablePDF {
    /// One page: the picture, with the text that was read laid over it unseen,
    /// each line in its place, so the PDF can be searched and its text copied.
    /// The page is turned the way the text read best. Blocks. Nil if the
    /// picture cannot be read.
    static func make(pictureAt url: URL, reading: TextReading?) -> Data? {
        guard let data = try? Data(contentsOf: url),
              let provider = CGDataProvider(data: data as CFData) else { return nil }
        // Made straight from the JPEG's bytes, so the PDF carries the picture
        // as it is and does not pack it again.
        var cgImage = CGImage(jpegDataProviderSource: provider, decode: nil,
                              shouldInterpolate: true, intent: .defaultIntent)
        if cgImage == nil, let source = CGImageSourceCreateWithData(data as CFData, nil) {
            cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let cgImage, cgImage.width > 0, cgImage.height > 0 else { return nil }

        let turns = ((reading?.totals.turnsClockwise ?? 0) % 4 + 4) % 4
        let orientations: [UIImage.Orientation] = [.up, .right, .down, .left]
        let image = UIImage(cgImage: cgImage, scale: 1, orientation: orientations[turns])

        // The page at its true size when the file says its resolution; else
        // 8.5 inches on the short side.
        var dpi = 0.0
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let value = properties[kCGImagePropertyDPIWidth] as? NSNumber {
            dpi = value.doubleValue
        }
        let pixels = image.size
        if dpi < 30 {
            dpi = Double(min(pixels.width, pixels.height)) / 8.5
        }
        let page = CGRect(x: 0, y: 0,
                          width: Double(pixels.width) / dpi * 72,
                          height: Double(pixels.height) / dpi * 72)
        guard page.width > 1, page.height > 1 else { return nil }

        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { context in
            context.beginPage()
            image.draw(in: page)
            guard let reading else { return }
            let cg = context.cgContext
            for line in reading.lines {
                draw(line, on: page, in: cg)
            }
        }
    }

    /// Writes the PDF to the temporary directory for the share sheet.
    /// `completion` runs on the main queue.
    static func makeShareFile(captureFolder: URL, picture: String,
                              completion: @escaping (URL?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let reading = TextReader.load(captureFolder: captureFolder)
            var result: URL?
            if let data = make(pictureAt: captureFolder.appendingPathComponent(picture), reading: reading) {
                let folder = FileManager.default.temporaryDirectory
                    .appendingPathComponent("FlatScanPDF", isDirectory: true)
                try? FileManager.default.removeItem(at: folder)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let target = folder.appendingPathComponent(captureFolder.lastPathComponent + ".pdf")
                if (try? data.write(to: target, options: .atomic)) != nil {
                    result = target
                }
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// One line of unseen text, stretched to the width of its box. The page's
    /// origin is its top left, y downward, as UIKit sets a PDF page up.
    private static func draw(_ line: TextLine, on page: CGRect, in cg: CGContext) {
        let box = CGRect(x: line.box.x * page.width, y: line.box.y * page.height,
                         width: line.box.width * page.width, height: line.box.height * page.height)
        guard box.width > 0.5, box.height > 0.5 else { return }
        let size = max(1, box.height * 0.8)
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributed = NSAttributedString(string: line.text,
                                            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let typeset = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(typeset, &ascent, &descent, &leading))
        guard width > 0.1 else { return }

        cg.saveGState()
        // Text is drawn y upward: flip about the baseline, which sits a
        // descender's depth above the bottom of the box.
        cg.translateBy(x: box.minX, y: box.maxY - min(descent, box.height * 0.25))
        cg.scaleBy(x: box.width / width, y: -1)
        cg.textMatrix = .identity
        cg.textPosition = .zero
        cg.setTextDrawingMode(.invisible)
        CTLineDraw(typeset, cg)
        cg.restoreGState()
    }
}
