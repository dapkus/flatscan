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
// In the app the reading order comes from FlattenKit; the command-line reader
// (tools/app_reader) is built with ReadingOrder.swift beside this file instead.
#if canImport(FlattenKit)
import FlattenKit
#endif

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
    /// Which reading of the picture this line was kept from: 0 the first, at
    /// full size; 1 the second, at nine tenths; 2 the second look at a block
    /// of small print; 3 a line the readings skipped, read back from its own
    /// strip. Absent in files from version 1.
    var pass: Int?
    /// The line's own four corners where Vision gave them: x then y of the
    /// top left, top right, bottom right and bottom left, in fractions of
    /// the turned picture from its top left. A slanted line's box is tall;
    /// its corners follow the slant. Absent before version 4.
    var corners: [Double]?
    /// For a reading by Apple's document reader: the block of `blocks` the
    /// line belongs to. Absent for our own reader.
    var block: Int?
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

/// One reading of one picture, before readings are merged.
struct TextPass: Codable {
    var source: String
    /// The picture's size as read: 1 as stored, 0.9 shrunk to nine tenths.
    var scale: Double
    var lines: Int
    var words: Int
    var meanConfidence: Double
    var seconds: Double
    /// Lines of the merged text that are this reading's. Zero for the plain
    /// picture, whose lines are never merged in.
    var linesKept: Int
}

/// One block of small print that was cut out and read again by itself.
struct SmallPrintBlock: Codable {
    /// The piece of the page that was read again, margin included.
    var box: TextBox
    /// Small lines of the first text that made the block.
    var linesBefore: Int
    /// Lines the second look gave.
    var linesRead: Int
    var seconds: Double
}

/// The second look at small print. Vision shrinks a big page before it reads
/// it, so print a few points high is lost on a full page though the same
/// print reads well when its block is handed over alone.
struct SmallPrintLook: Codable {
    /// Dots per inch the page was taken to have.
    var dpi: Double
    /// A line under this many pixels high counts as small.
    var smallLinePixels: Double
    /// Small lines in the text before the second look.
    var smallLines: Int
    /// Blocks found, and those read again (the rest fell to the limits).
    var blocksFound: Int
    var blocks: [SmallPrintBlock]
    /// Lines of the final text that came from the second look.
    var linesKept: Int
    var seconds: Double
}

/// The search for lines the readings skipped. Vision now and then skips a
/// whole clean line, and reading the same picture again does not bring it
/// back; reading the line's own strip does.
struct MissingLinesLook: Codable {
    /// The line height the search worked with, in pixels of the page.
    var lineHeightPixels: Double
    /// The search ran on a grey copy this many times the page's size.
    var workScale: Double
    /// Rows of uncovered, letter-like ink found, and those read (the rest
    /// fell to the limits).
    var rowsFound: Int
    var rowsRead: Int
    /// Rows read a second time, larger, because the first gave nothing.
    var retries: Int
    /// Readings turned away: already in the text, or not like text.
    var turnedAway: Int
    /// The lines added. They are in `lines` too, with `pass` 3.
    var added: [TextLine]
    var seconds: Double
}

/// How well the page read at one quarter turn, in the quick look that picks
/// the way up.
struct TurnScore: Codable {
    var turnsClockwise: Int
    var words: Int
    var meanConfidence: Double
    /// Share of the words whose line runs left to right. Near 0 on a page
    /// that is upside down, if Vision reads it anyway.
    var leftToRightShare: Double
    /// Share of the words whose line runs across the page, not up or down it.
    var wideShare: Double
    /// Words, weighted by confidence and by the two shares. Highest wins,
    /// but a turn must beat "no turn" by a clear margin.
    var score: Double
}

/// What `ocr.json` holds.
struct TextReading: Codable {
    var version = 4
    var engine = "Apple Vision VNRecognizeTextRequest, accurate, language correction on; readings at two sizes merged line by line; blocks of small print read again alone; skipped lines read back from their own strips"
    var revision: Int
    /// The merged text's count for the flattened picture. Its lines follow.
    /// `seconds` covers everything: the quick look, both readings, the merge.
    var totals: TextTotals
    /// Counts for other pictures of the same page, to compare: the plain one.
    var others: [TextTotals]
    /// Lines in reading order. Boxes are fractions of the picture after it is
    /// turned `totals.turnsClockwise` quarter turns clockwise.
    var lines: [TextLine]
    /// Each reading on its own. Absent in files from version 1.
    var passes: [TextPass]?
    /// The quick look at each quarter turn. Absent when it was not made.
    var orientation: [TurnScore]?
    /// Lines the plain picture gave where the flattened one has none. They
    /// are a count of what flattening may have lost, not part of the text:
    /// the two pictures are warped differently, so their boxes do not agree.
    var plainOnly: [TextLine]?
    /// The second look at small print. Absent before version 3, and when the
    /// page had no small print or there was no time.
    var smallPrint: SmallPrintLook?
    /// The search for skipped lines. Absent before version 4, and when no
    /// uncovered print was found or there was no time.
    var missingLines: MissingLinesLook?
    /// Degrees clockwise the stored pictures were turned after they were
    /// made, to stand the page the way its print reads (or by hand). The
    /// boxes here fit the pictures as they now are. Absent: never turned.
    var turnedBy: Int?
    /// "apple" when Apple's document reader made `lines` (in its own order)
    /// and `blocks`; "hybrid" when Apple's structure holds our characters
    /// (`HybridReading`). Absent: our own reader.
    var reader: String?
    /// Apple's document reader's blocks, as `TextLayout` writes them.
    var blocks: [StoredBlock]?
    /// The developer's trial of both readers (setting "Auto"): how far
    /// they agreed and which was kept.
    var readerTrial: ReaderTrial?

    /// True when the lines and blocks are in Apple's document reader's order.
    var isApple: Bool { reader == "apple" || reader == "hybrid" }

    /// The text in reading order, one line of print to a line: column by
    /// column, page by page, with a blank line between them. Pieces on one
    /// row of a column are joined on one line.
    var plainText: String {
        if isApple {
            // The reader's own order; a blank line between its blocks.
            var out: [[TextLine]] = []
            for line in lines {
                if let last = out.last?.last, last.block == line.block {
                    out[out.count - 1].append(line)
                } else {
                    out.append([line])
                }
            }
            return out.map { $0.map { $0.text }.joined(separator: "\n") }.joined(separator: "\n\n")
        }
        return TextReader.regions(lines).map { region in
            region.map { row in row.map { $0.text }.joined(separator: "   ") }.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    /// The lines in reading order. Readings saved before the order was
    /// worked out by columns have their lines across the page.
    var orderedLines: [TextLine] {
        isApple ? lines : TextReader.regions(lines).flatMap { $0 }.flatMap { $0 }
    }

    /// One sentence for the result screen.
    var plainWords: String {
        guard totals.words > 0 else { return "Text: none could be read." }
        var words = String(format: "Text: %d words read, confidence %.2f", totals.words, totals.meanConfidence)
        if let passes, passes.count > 1, passes[1].linesKept > 0 {
            words += String(format: "; a second reading gave %d of %d lines", passes[1].linesKept, totals.lines)
        }
        if let smallPrint, smallPrint.linesKept > 0 {
            words += String(format: "; a closer look at small print gave %d", smallPrint.linesKept)
        }
        if let missingLines, !missingLines.added.isEmpty {
            words += String(format: "; %d skipped lines read back", missingLines.added.count)
        }
        if let other = others.first {
            words += String(format: " (%@: %d words, %.2f", other.source, other.words, other.meanConfidence)
            if let plainOnly, !plainOnly.isEmpty {
                words += String(format: ", %d lines found only there", plainOnly.count)
            }
            words += ")"
        }
        return words + "."
    }

    /// True when much of the text may be wrong.
    var isDoubtful: Bool {
        totals.words > 0 && (totals.meanConfidence < 0.6 || totals.lowConfidence < 0.35)
    }
}

enum TextReader {
    // Untuned guesses, kept in one place.

    /// The second reading's size. Vision drops whole legible lines at random,
    /// and which lines it drops changes with the picture's size.
    private static let secondScale = 0.9
    /// Longest side of the picture used for the quick look at the four turns.
    private static let quickSide = 1600.0
    /// A turn must score this many times "no turn" to be chosen.
    private static let turnMargin = 1.15
    /// A turn is taken only on this many words that read that way.
    private static let minTurnWords = 6
    /// Two boxes are the same line when they overlap this much (area shared
    /// over area covered).
    private static let sameLineOverlap = 0.4
    /// A line found by only one extra reading is kept at this confidence.
    private static let loneLineConfidence = 0.3
    /// A line with a different cut replaces the pieces it covers only when it
    /// scores this many times their sum.
    private static let recutMargin = 1.1
    /// Seconds that must be left for the second reading, and for the plain one.
    private static let secondReadingNeeds = 12.0
    private static let plainReadingNeeds = 10.0
    /// Seconds that must be left for Apple's document reader, when chosen.
    private static let appleReadingNeeds = 10.0

    // The second look at small print.

    /// A line under this height is small: 30 pixels at 300 dots per inch,
    /// a tenth of an inch, box and all. About 6 point print and under.
    private static let smallLineInches = 0.1
    /// No more blocks than this are read again, the fullest first.
    private static let smallBlocksMost = 6
    /// The second look stops starting new blocks after this many seconds.
    private static let smallPrintBudget = 6.0
    /// Seconds of the caller's time that must be left to begin it.
    private static let smallPrintNeeds = 6.0
    /// A block this much of the page is the page: reading it alone gains nothing.
    private static let smallBlockAreaMost = 0.6
    /// Lines join a block when no further apart than this many line heights:
    /// up and down, and side to side.
    private static let blockGapLinesDown = 1.0
    private static let blockGapLinesAcross = 3.0

    /// The search for skipped lines works on a grey copy in which a line is
    /// about this many pixels high.
    private static let recoveryLineHeight = 12.0
    /// At most this many rows are read back, and none is begun after this
    /// many seconds.
    private static let recoveryRowsMost = 12
    private static let recoveryBudget = 3.0
    /// The search is skipped with less than this much of the caller's time left.
    private static let recoveryNeeds = 4.0
    /// A reading is kept when its middle lies in the row, give or take this
    /// much of a line height.
    private static let recoverySlack = 0.3
    /// A row that gives nothing is read once more at this size.
    private static let recoveryRetryScale = 1.5

    struct PictureReading {
        var totals: TextTotals
        var lines: [TextLine]
        var revision: Int
        var passes: [TextPass]
        var orientation: [TurnScore]?
        var smallPrint: SmallPrintLook?
        var missingLines: MissingLinesLook?
    }

    /// Reads one picture file. Blocks; call it off the main thread. Nil if
    /// the picture cannot be read at all.
    ///
    /// First a quick look at each quarter turn picks the way up, unless
    /// `turns` names it. Then the picture is read with care at full size and,
    /// when `secondReading` allows, again at nine tenths; the two readings are
    /// merged line by line. Last, when `smallPrintLook` allows, each block of
    /// small print is cut out and read again alone.
    static func read(pictureAt url: URL, turns fixedTurns: Int? = nil,
                     secondReading: () -> Bool = { true },
                     smallPrintLook: () -> Bool = { true },
                     lineRecovery: () -> Bool = { true }) -> PictureReading? {
        let started = ProcessInfo.processInfo.systemUptime
        let name = url.lastPathComponent
        var result: PictureReading?
        autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }

            var turns = ((fixedTurns ?? 0) % 4 + 4) % 4
            var scores: [TurnScore]?
            if fixedTurns == nil {
                let quick = pickTurns(image)
                turns = quick.turns
                scores = quick.scores.isEmpty ? nil : quick.scores
            }

            let firstStarted = ProcessInfo.processInfo.systemUptime
            guard var first = recognise(image, turnsClockwise: turns, careful: true) else { return }
            if fixedTurns == nil {
                // The careful reading says which way each line runs. If most
                // of the print runs the wrong way, the quick look chose
                // badly: turn the rest of the way and read once more.
                let owed = turnsOwed(first.lines, image: image, turnsClockwise: turns)
                if owed != 0, let again = recognise(image, turnsClockwise: turns + owed, careful: true),
                   turnsOwed(again.lines, image: image, turnsClockwise: turns + owed) == 0 {
                    turns = PageTurnGeometry.quarter(turns + owed)
                    first = again
                }
            }
            let firstSeconds = ProcessInfo.processInfo.systemUptime - firstStarted
            var passes = [makePass(first.lines, source: name, scale: 1, seconds: firstSeconds)]
            var merged = first.lines.map { line -> TextLine in
                var kept = line
                kept.pass = 0
                return kept
            }

            if secondReading() {
                // The small copy lives only inside this pool.
                autoreleasepool {
                    let secondStarted = ProcessInfo.processInfo.systemUptime
                    guard let small = scaled(image, by: secondScale),
                          let second = recognise(small, turnsClockwise: turns, careful: true) else { return }
                    let secondSeconds = ProcessInfo.processInfo.systemUptime - secondStarted
                    passes.append(makePass(second.lines, source: name, scale: secondScale, seconds: secondSeconds))
                    merged = merge(merged, with: second.lines, pass: 1)
                }
            }
            var look: SmallPrintLook?
            if smallPrintLook() {
                let dpi = dotsPerInch(source, image: image)
                let result = readSmallPrint(image, turnsClockwise: turns, lines: merged, dpi: dpi,
                                            goOn: smallPrintLook)
                merged = result.lines
                look = result.look
            }
            var recovery: MissingLinesLook?
            if lineRecovery() {
                let result = recoverLines(image, turnsClockwise: turns, lines: merged, goOn: lineRecovery)
                merged = result.lines
                recovery = result.look
            }
            for index in passes.indices {
                passes[index].linesKept = merged.filter { ($0.pass ?? 0) == index }.count
            }

            let ordered = regions(TextTidy.withoutStrayScripts(merged)).flatMap { $0 }.flatMap { $0 }
            let seconds = ProcessInfo.processInfo.systemUptime - started
            let totals = makeTotals(ordered, source: name, seconds: seconds, turns: turns)
            result = PictureReading(totals: totals, lines: ordered, revision: first.revision,
                                    passes: passes, orientation: scores, smallPrint: look,
                                    missingLines: recovery)
        }
        return result
    }

    /// Reads the flattened picture of a capture, and the plain one beside it
    /// when there is time, and saves `ocr.json` and `text.txt` in the folder.
    /// Blocks. Returns nil, and leaves no files, if the flattened picture
    /// cannot be read, or if `stillWanted` says no once the reading is done
    /// (the job was given up, and the folder may be being zipped).
    ///
    /// `secondsLeft` says how much of the caller's time remains. The second
    /// reading and the plain picture are each skipped when too little is left.
    @discardableResult
    static func readAndSave(captureFolder: URL, flattened: String, plain: String?,
                            turns: Int? = nil,
                            secondsLeft: () -> Double = { .infinity },
                            stillWanted: () -> Bool = { true }) -> TextReading? {
        let fm = FileManager.default
        let ocrURL = captureFolder.appendingPathComponent(TextFiles.ocr)
        let textURL = captureFolder.appendingPathComponent(TextFiles.text)
        // Text from an earlier run must not outlive its picture.
        try? fm.removeItem(at: ocrURL)
        try? fm.removeItem(at: textURL)

        guard let main = read(pictureAt: captureFolder.appendingPathComponent(flattened), turns: turns,
                              secondReading: { secondsLeft() > secondReadingNeeds && stillWanted() },
                              smallPrintLook: { secondsLeft() > smallPrintNeeds && stillWanted() },
                              lineRecovery: { secondsLeft() > recoveryNeeds && stillWanted() }) else {
            return nil
        }
        // Apple's document reader, when the developer chose it (Manual mode
        // only), the same way up as ours read the page.
        let choice = TextReaderChoice.current
        var apple: AppleDocumentReader.Reading?
        var trial: ReaderTrial?
        if choice != .ours, TextReaderChoice.appleAvailable, secondsLeft() > appleReadingNeeds, stillWanted() {
            apple = AppleDocumentReader.read(pictureAt: captureFolder.appendingPathComponent(flattened),
                                             turns: main.totals.turnsClockwise)
        }
        var useApple = false
        var hybrid: HybridReading.Result?
        if let apple, choice == .hybrid {
            let made = AppleDocumentReader.hybrid(apple, ours: main.lines)
            hybrid = made
            let c = made.counts
            trial = ReaderTrial(choice: choice.rawValue, kept: "hybrid", agreement: nil, appleSeconds: apple.seconds,
                                appleOnly: [], oursOnly: [], appleOnlyFigures: [],
                                hybrid: [c.documentLines, c.oursForDocument, c.oursAdded, c.oursUnassigned,
                                         c.oursUnused, c.figures])
        } else if let apple {
            let verdict = ReaderChoice.pick(ours: main.lines.map { $0.text },
                                            document: apple.result.lines.map { $0.text })
            useApple = choice == .apple || verdict.useDocumentReader
            trial = ReaderTrial(choice: choice.rawValue, kept: useApple ? "apple" : "ours",
                                agreement: verdict.agreement, appleSeconds: apple.seconds,
                                appleOnly: verdict.documentOnly, oursOnly: verdict.oursOnly,
                                appleOnlyFigures: verdict.documentOnlyFigures)
        } else if choice != .ours {
            trial = ReaderTrial(choice: choice.rawValue, kept: "ours", agreement: nil, appleSeconds: nil,
                                appleOnly: [], oursOnly: [], appleOnlyFigures: [])
        }
        var others: [TextTotals] = []
        var passes = main.passes
        var plainOnly: [TextLine]?
        if let plain, secondsLeft() > plainReadingNeeds, stillWanted() {
            let plainURL = captureFolder.appendingPathComponent(plain)
            // One reading, the same way up as the flattened picture.
            if fm.fileExists(atPath: plainURL.path),
               let other = read(pictureAt: plainURL, turns: main.totals.turnsClockwise,
                                secondReading: { false }, smallPrintLook: { false },
                                lineRecovery: { false }) {
                others.append(other.totals)
                passes.append(contentsOf: other.passes.map { pass -> TextPass in
                    var counted = pass
                    counted.linesKept = 0
                    return counted
                })
                plainOnly = other.lines.filter { line in
                    line.confidence >= loneLineConfidence && !main.lines.contains { shared(line.box, $0.box) > 0 }
                }
            }
        }
        guard stillWanted() else { return nil }
        var reading = TextReading(revision: main.revision, totals: main.totals, others: others,
                                  lines: main.lines, passes: passes, orientation: main.orientation,
                                  plainOnly: plainOnly, smallPrint: main.smallPrint,
                                  missingLines: main.missingLines)
        reading.readerTrial = trial
        if let hybrid, let apple {
            let lines = AppleDocumentReader.textLines(hybrid.reading)
            reading.engine = "Apple Vision RecognizeDocumentsRequest's structure with VNRecognizeTextRequest's lines (developer trial, HybridReading)"
            reading.lines = lines
            reading.totals = makeTotals(lines, source: main.totals.source,
                                        seconds: main.totals.seconds + apple.seconds,
                                        turns: main.totals.turnsClockwise)
            reading.reader = "hybrid"
            reading.blocks = hybrid.reading.document.blocks.map(StoredBlock.init)
        } else if useApple, let apple {
            let lines = AppleDocumentReader.textLines(apple.result)
            reading.engine = "Apple Vision RecognizeDocumentsRequest (developer trial), lines and blocks in its own order; the way up from our reader"
            reading.lines = lines
            reading.totals = makeTotals(lines, source: main.totals.source,
                                        seconds: main.totals.seconds + apple.seconds,
                                        turns: main.totals.turnsClockwise)
            reading.reader = "apple"
            reading.blocks = apple.result.document.blocks.map(StoredBlock.init)
            reading.smallPrint = nil
            reading.missingLines = nil
        }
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

    static func orientation(turnsClockwise: Int) -> CGImagePropertyOrientation {
        switch ((turnsClockwise % 4) + 4) % 4 {
        case 1: return .right
        case 2: return .down
        case 3: return .left
        default: return .up
        }
    }

    /// One line as Vision gave it, with the way its print runs.
    private struct Seen {
        var line: TextLine
        /// From the line's first letter to its last, in pixels of the turned
        /// picture, x rightward and y downward. Nil when Vision gave no corners.
        var run: (dx: Double, dy: Double)?
    }

    /// `careful` is the reading whose words are kept: accurate, with language
    /// correction. Otherwise the quick kind, for comparing turns. Nothing is
    /// set that would make Vision skip small print.
    private static func recogniseSeen(_ image: CGImage, turnsClockwise: Int,
                                      careful: Bool) -> (seen: [Seen], revision: Int)? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = careful ? .accurate : .fast
        request.usesLanguageCorrection = careful
        if careful {
            request.automaticallyDetectsLanguage = true
        }
        let handler = VNImageRequestHandler(cgImage: image,
                                            orientation: orientation(turnsClockwise: turnsClockwise),
                                            options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        let odd = ((turnsClockwise % 2) + 2) % 2 == 1
        let turnedWidth = Double(odd ? image.height : image.width)
        let turnedHeight = Double(odd ? image.width : image.height)
        var seen: [Seen] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let string = candidate.string
            let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            // Vision measures from the bottom left; we keep the top left.
            let box = observation.boundingBox
            var line = TextLine(text: text,
                                confidence: Double(candidate.confidence),
                                box: TextBox(x: Double(box.minX), y: Double(1 - box.maxY),
                                             width: Double(box.width), height: Double(box.height)),
                                pass: nil)
            var run: (dx: Double, dy: Double)?
            if let corners = try? candidate.boundingBox(for: string.startIndex..<string.endIndex) {
                // Vision's y runs upward; ours runs downward.
                line.corners = [corners.topLeft, corners.topRight, corners.bottomRight, corners.bottomLeft]
                    .flatMap { [Double($0.x), 1 - Double($0.y)] }
                let dx = Double(corners.topRight.x - corners.topLeft.x) * turnedWidth
                // Vision's y runs upward; ours runs downward.
                let dy = -Double(corners.topRight.y - corners.topLeft.y) * turnedHeight
                run = (dx, dy)
            }
            seen.append(Seen(line: line, run: run))
        }
        return (seen, request.revision)
    }

    private static func recognise(_ image: CGImage, turnsClockwise: Int,
                                  careful: Bool) -> (lines: [TextLine], revision: Int)? {
        guard let result = recogniseSeen(image, turnsClockwise: turnsClockwise, careful: careful) else { return nil }
        return (result.seen.map { $0.line }, result.revision)
    }

    /// A copy of the picture at `factor` of its size. Nil if it cannot be drawn.
    private static func scaled(_ image: CGImage, by factor: Double) -> CGImage? {
        let width = Int((Double(image.width) * factor).rounded())
        let height = Int((Double(image.height) * factor).rounded())
        guard width > 8, height > 8,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    // MARK: Which way up

    /// A quick look at a small copy of the picture at each quarter turn.
    /// "No turn" is kept unless another turn reads clearly better. Vision
    /// can read print that is upside down, so words and confidence alone do
    /// not tell 0 from 180; the way each line runs does, when Vision says.
    static func pickTurns(_ image: CGImage) -> (turns: Int, scores: [TurnScore]) {
        var scores: [TurnScore] = []
        autoreleasepool {
            let longest = Double(max(image.width, image.height))
            let small = longest > quickSide ? (scaled(image, by: quickSide / longest) ?? image) : image
            for turns in 0...3 {
                guard let result = recogniseSeen(small, turnsClockwise: turns, careful: false) else { continue }
                let odd = turns % 2 == 1
                scores.append(turnScore(result.seen, turns: turns,
                                        width: Double(odd ? small.height : small.width),
                                        height: Double(odd ? small.width : small.height)))
            }
        }
        guard let upright = scores.first(where: { $0.turnsClockwise == 0 }) else {
            // The quick look failed at "no turn": take the best of the rest, if any.
            let best = scores.max { $0.score < $1.score }
            return (best?.turnsClockwise ?? 0, scores)
        }
        var chosen = upright
        for other in scores where other.turnsClockwise != 0 {
            // A turn needs print to stand on: a few stray marks read as
            // letters must not turn a page.
            if other.words >= minTurnWords, other.score > upright.score * turnMargin,
               other.score > chosen.score {
                chosen = other
            }
        }
        return (chosen.turnsClockwise, scores)
    }

    /// Lines of under three letters or digits are left out: marks and
    /// patterns read as a letter or two say nothing of which way is up.
    /// `width` and `height` are the turned picture's, in pixels.
    /// Quarter turns clockwise still owed to a reading, from the way its
    /// lines run by their corners. Zero unless a clear majority of enough
    /// words runs one wrong way.
    private static func turnsOwed(_ lines: [TextLine], image: CGImage, turnsClockwise: Int) -> Int {
        let odd = PageTurnGeometry.quarter(turnsClockwise) % 2 == 1
        let width = Double(odd ? image.height : image.width)
        let height = Double(odd ? image.width : image.height)
        var words: [PageTurnGeometry.Run: Int] = [:]
        for line in lines {
            guard let c = line.corners, c.count == 8 else { continue }
            let solid = line.text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count
            if solid < 3 { continue }
            // Top left to top right: the way the print runs.
            let run = PageTurnGeometry.run(dx: (c[2] - c[0]) * width, dy: (c[3] - c[1]) * height)
            words[run, default: 0] += wordCount(line.text)
        }
        return PageTurnGeometry.turnsOwed(words: words)
    }

    private static func turnScore(_ seen: [Seen], turns: Int, width: Double, height: Double) -> TurnScore {
        var words = 0
        var weighted = 0.0
        var leftToRight = 0.0
        var wide = 0.0
        for item in seen {
            let solid = item.line.text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count
            if solid < 3 { continue }
            // A line of several letters whose box stands taller than it is
            // wide runs up or down the page, whatever Vision says of it.
            let stands = solid >= 4 && item.line.box.height * height > 1.5 * item.line.box.width * width
            if stands {
                let count = wordCount(item.line.text)
                words += count
                weighted += Double(count) * item.line.confidence
                continue
            }
            let count = Double(wordCount(item.line.text))
            words += Int(count)
            weighted += count * item.line.confidence
            if let run = item.run {
                if run.dx > 0, abs(run.dx) > abs(run.dy) { leftToRight += count }
            } else {
                // No corners given: no evidence against.
                leftToRight += count
            }
            // Print that runs more across than up or down, either way round.
            // Low at a quarter turn off, if Vision reads the page at all.
            if let run = item.run {
                if abs(run.dx) >= abs(run.dy) { wide += count }
            } else {
                wide += count
            }
        }
        let total = Double(max(words, 1))
        let leftShare = leftToRight / total
        let wideShare = wide / total
        let score = weighted * (0.25 + 0.75 * leftShare) * (0.5 + 0.5 * wideShare)
        return TurnScore(turnsClockwise: turns, words: words,
                         meanConfidence: words > 0 ? weighted / Double(words) : 0,
                         leftToRightShare: leftShare, wideShare: wideShare, score: score)
    }

    // MARK: Merging two readings

    private static func area(_ box: TextBox) -> Double {
        max(0, box.width) * max(0, box.height)
    }

    /// Area the two boxes share, in fractions of the picture.
    private static func shared(_ a: TextBox, _ b: TextBox) -> Double {
        let width = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
        let height = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
        return width > 0 && height > 0 ? width * height : 0
    }

    /// Area shared over area covered.
    private static func overlap(_ a: TextBox, _ b: TextBox) -> Double {
        let both = shared(a, b)
        let covered = area(a) + area(b) - both
        return covered > 0 ? both / covered : 0
    }

    private static func lineScore(_ line: TextLine) -> Double {
        Double(wordCount(line.text)) * line.confidence
    }

    /// Adds a second reading to the lines kept so far. Boxes are fractions of
    /// the picture, so readings at different sizes compare directly.
    ///
    /// - The same line in both: the surer reading wins; equally sure, the longer.
    /// - A line only the second reading saw: kept, if Vision was not guessing.
    /// - A line cut differently (one reading joins what the other splits): the
    ///   second reading's cut replaces the pieces it covers only when it reads
    ///   clearly more; otherwise it is dropped, so nothing appears twice.
    private static func merge(_ kept: [TextLine], with second: [TextLine], pass: Int) -> [TextLine] {
        var lines = kept
        for candidate in second {
            var line = candidate
            line.pass = pass
            let lineArea = area(line.box)
            guard lineArea > 0 else { continue }

            var bestIndex = -1
            var bestOverlap = 0.0
            var touching: [Int] = []
            for index in lines.indices {
                let both = shared(line.box, lines[index].box)
                if both <= 0 { continue }
                let smaller = min(lineArea, area(lines[index].box))
                if smaller > 0, both / smaller >= 0.2 { touching.append(index) }
                let ratio = overlap(line.box, lines[index].box)
                if ratio > bestOverlap {
                    bestOverlap = ratio
                    bestIndex = index
                }
            }

            if bestIndex >= 0, bestOverlap >= sameLineOverlap, touching.count <= 1 {
                let old = lines[bestIndex]
                let surer = line.confidence > old.confidence + 0.01
                let asSure = abs(line.confidence - old.confidence) <= 0.01
                if surer || (asSure && line.text.count > old.text.count) {
                    lines[bestIndex] = line
                }
            } else if touching.isEmpty {
                if line.confidence >= loneLineConfidence {
                    lines.append(line)
                }
            } else {
                // A different cut of the same print.
                let covered = touching.allSatisfy { index in
                    let old = area(lines[index].box)
                    return old > 0 && shared(line.box, lines[index].box) / old >= 0.6
                }
                let oldScore = touching.reduce(0.0) { $0 + lineScore(lines[$1]) }
                if covered, lineScore(line) > oldScore * recutMargin {
                    for index in touching.sorted(by: >) {
                        lines.remove(at: index)
                    }
                    lines.append(line)
                }
            }
        }
        return lines
    }

    // MARK: A second look at small print

    /// Dots per inch of the page: what the file says, else as if the short
    /// side were 8.5 inches.
    private static func dotsPerInch(_ source: CGImageSource, image: CGImage) -> Double {
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let value = properties[kCGImagePropertyDPIWidth] as? NSNumber, value.doubleValue >= 30 {
            return value.doubleValue
        }
        return Double(min(image.width, image.height)) / 8.5
    }

    /// Small lines gathered into blocks. Pure: boxes in, boxes out.
    ///
    /// `lines` have boxes in fractions of a picture `width` by `height`
    /// pixels. A line under `smallPixels` high is small. Small lines that lie
    /// near each other make a block; each block is the box round its lines,
    /// widened by one line height on every side and kept inside the picture.
    /// Blocks come fullest first.
    static func smallPrintBlocks(_ lines: [TextLine], width: Double, height: Double,
                                 smallPixels: Double) -> [(box: TextBox, lines: Int)] {
        guard width > 0, height > 0 else { return [] }
        // Work in pixels, so "a line height" means the same both ways.
        struct Block {
            var minX: Double, minY: Double, maxX: Double, maxY: Double
            var lines: Int
            var lineHeight: Double
        }
        var blocks: [Block] = []
        for line in lines {
            let h = line.box.height * height
            let w = line.box.width * width
            guard h > 0, w > 0, h < smallPixels else { continue }
            let x = line.box.x * width
            let y = line.box.y * height
            blocks.append(Block(minX: x, minY: y, maxX: x + w, maxY: y + h, lines: 1, lineHeight: h))
        }
        func near(_ a: Block, _ b: Block) -> Bool {
            let line = max(a.lineHeight, b.lineHeight)
            let gapDown = max(a.minY, b.minY) - min(a.maxY, b.maxY)
            let gapAcross = max(a.minX, b.minX) - min(a.maxX, b.maxX)
            return gapDown <= blockGapLinesDown * line && gapAcross <= blockGapLinesAcross * line
        }
        // Join until nothing more joins. Few lines, so the plain way will do.
        var joined = true
        while joined {
            joined = false
            var index = 0
            while index < blocks.count {
                var other = index + 1
                while other < blocks.count {
                    if near(blocks[index], blocks[other]) {
                        let a = blocks[index], b = blocks[other]
                        blocks[index] = Block(minX: min(a.minX, b.minX), minY: min(a.minY, b.minY),
                                              maxX: max(a.maxX, b.maxX), maxY: max(a.maxY, b.maxY),
                                              lines: a.lines + b.lines,
                                              lineHeight: max(a.lineHeight, b.lineHeight))
                        blocks.remove(at: other)
                        joined = true
                    } else {
                        other += 1
                    }
                }
                index += 1
            }
        }
        return blocks.sorted { $0.lines > $1.lines }.map { block in
            let margin = block.lineHeight
            let minX = max(0, block.minX - margin), maxX = min(width, block.maxX + margin)
            let minY = max(0, block.minY - margin), maxY = min(height, block.maxY + margin)
            return (TextBox(x: minX / width, y: minY / height,
                            width: (maxX - minX) / width, height: (maxY - minY) / height), block.lines)
        }
    }

    /// Where a box of the turned picture lies in the picture as stored. Both
    /// boxes are fractions measured from the top left. Pure.
    ///
    /// The turned picture is the stored one turned `turnsClockwise` quarter
    /// turns clockwise: at one turn the stored top left lands top right.
    static func storedBox(ofTurned box: TextBox, turnsClockwise: Int) -> TextBox {
        switch ((turnsClockwise % 4) + 4) % 4 {
        case 1:
            // Turned (u, v) is stored (v, 1 − u).
            return TextBox(x: box.y, y: 1 - box.x - box.width, width: box.height, height: box.width)
        case 2:
            return TextBox(x: 1 - box.x - box.width, y: 1 - box.y - box.height,
                           width: box.width, height: box.height)
        case 3:
            // Turned (u, v) is stored (1 − v, u).
            return TextBox(x: 1 - box.y - box.height, y: box.x, width: box.height, height: box.width)
        default:
            return box
        }
    }

    /// A box given in fractions of a block, as a box of the whole picture.
    /// Both measured from the top left. Pure.
    static func pageBox(of box: TextBox, inBlock block: TextBox) -> TextBox {
        TextBox(x: block.x + box.x * block.width, y: block.y + box.y * block.height,
                width: box.width * block.width, height: box.height * block.height)
    }

    /// Corners given in fractions of a block, as corners of the whole picture.
    static func pageCorners(of corners: [Double]?, inBlock block: TextBox) -> [Double]? {
        guard let corners, corners.count == 8 else { return nil }
        return corners.enumerated().map { index, value in
            index % 2 == 0 ? block.x + value * block.width : block.y + value * block.height
        }
    }

    /// Cuts each block of small print out of the picture, reads it alone, and
    /// merges what it gives into `lines` by the same rules as a second
    /// reading: a line replaces the one it lies on only when Vision is surer
    /// of it. Nothing is taken away that is not replaced.
    ///
    /// The block is cut from the stored pixels and handed to Vision with the
    /// same turn, so its boxes come back as fractions of the turned block.
    private static func readSmallPrint(_ image: CGImage, turnsClockwise: Int, lines: [TextLine],
                                       dpi: Double, goOn: () -> Bool) -> (lines: [TextLine], look: SmallPrintLook?) {
        let started = ProcessInfo.processInfo.systemUptime
        let odd = ((turnsClockwise % 2) + 2) % 2 == 1
        let turnedWidth = Double(odd ? image.height : image.width)
        let turnedHeight = Double(odd ? image.width : image.height)
        let smallPixels = smallLineInches * dpi
        let found = smallPrintBlocks(lines, width: turnedWidth, height: turnedHeight, smallPixels: smallPixels)
        guard !found.isEmpty else { return (lines, nil) }
        let smallLines = found.reduce(0) { $0 + $1.lines }

        var merged = lines
        var done: [SmallPrintBlock] = []
        for block in found {
            if done.count >= smallBlocksMost { break }
            if ProcessInfo.processInfo.systemUptime - started > smallPrintBudget || !goOn() { break }
            if area(block.box) > smallBlockAreaMost { continue }
            autoreleasepool {
                let blockStarted = ProcessInfo.processInfo.systemUptime
                let stored = storedBox(ofTurned: block.box, turnsClockwise: turnsClockwise)
                // Whole pixels, a little outward, inside the picture.
                let left = max(0, (stored.x * Double(image.width)).rounded(.down))
                let top = max(0, (stored.y * Double(image.height)).rounded(.down))
                let right = min(Double(image.width), ((stored.x + stored.width) * Double(image.width)).rounded(.up))
                let bottom = min(Double(image.height), ((stored.y + stored.height) * Double(image.height)).rounded(.up))
                guard right - left >= 16, bottom - top >= 16,
                      let piece = image.cropping(to: CGRect(x: left, y: top, width: right - left, height: bottom - top)),
                      let read = recognise(piece, turnsClockwise: turnsClockwise, careful: true) else { return }
                // The block as it was really cut, back in the turned picture.
                let cutStored = TextBox(x: left / Double(image.width), y: top / Double(image.height),
                                        width: (right - left) / Double(image.width),
                                        height: (bottom - top) / Double(image.height))
                let cut = storedBox(ofTurned: cutStored, turnsClockwise: (4 - ((turnsClockwise % 4) + 4) % 4) % 4)
                var fresh: [TextLine] = []
                for line in read.lines {
                    // A line against the top or bottom of the cut may be half
                    // a line. Leave it, unless the cut ends at the page's edge.
                    let touchesTop = line.box.y < 0.01 && cut.y > 0.001
                    let touchesBottom = line.box.y + line.box.height > 0.99 && cut.y + cut.height < 0.999
                    if touchesTop || touchesBottom { continue }
                    var placed = line
                    placed.box = pageBox(of: line.box, inBlock: cut)
                    placed.corners = pageCorners(of: line.corners, inBlock: cut)
                    fresh.append(placed)
                }
                merged = merge(merged, with: fresh, pass: 2)
                done.append(SmallPrintBlock(box: cut, linesBefore: block.lines, linesRead: read.lines.count,
                                            seconds: ProcessInfo.processInfo.systemUptime - blockStarted))
            }
        }
        let look = SmallPrintLook(dpi: dpi, smallLinePixels: smallPixels, smallLines: smallLines,
                                  blocksFound: found.count, blocks: done,
                                  linesKept: merged.filter { $0.pass == 2 }.count,
                                  seconds: ProcessInfo.processInfo.systemUptime - started)
        return (merged, look)
    }

    // MARK: Lines the readings skipped

    /// A grey copy of the stored picture, `scale` of its size, top row first.
    private static func greyCopy(_ image: CGImage, scale: Double) -> (pixels: [UInt8], width: Int, height: Int)? {
        let width = Int((Double(image.width) * scale).rounded())
        let height = Int((Double(image.height) * scale).rounded())
        guard width > 8, height > 8 else { return nil }
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? (pixels, width, height) : nil
    }

    /// The piece with a border `pad` pixels wide all round, in the paper's
    /// own colour: the middle value of each of red, green and blue over the
    /// piece. A white border on grey paper made Vision read nothing.
    private static func padded(_ piece: CGImage, by pad: Int) -> CGImage? {
        // The colour, from a small copy.
        let sampleWidth = min(piece.width, 256)
        let sampleHeight = max(1, min(piece.height, Int((Double(piece.height) * Double(sampleWidth) / Double(piece.width)).rounded())))
        var sample = [UInt8](repeating: 255, count: sampleWidth * sampleHeight * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let sampled = sample.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: sampleWidth, height: sampleHeight,
                                          bitsPerComponent: 8, bytesPerRow: sampleWidth * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(piece, in: CGRect(x: 0, y: 0, width: sampleWidth, height: sampleHeight))
            return true
        }
        var paper: [CGFloat] = [1, 1, 1]
        if sampled {
            for channel in 0..<3 {
                var counts = [Int](repeating: 0, count: 256)
                for index in stride(from: channel, to: sample.count, by: 4) { counts[Int(sample[index])] += 1 }
                var seen = 0
                let half = sampleWidth * sampleHeight / 2
                for value in 0..<256 {
                    seen += counts[value]
                    if seen > half {
                        paper[channel] = CGFloat(value) / 255
                        break
                    }
                }
            }
        }
        let width = piece.width + 2 * pad
        let height = piece.height + 2 * pad
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(red: paper[0], green: paper[1], blue: paper[2], alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .none
        context.draw(piece, in: CGRect(x: pad, y: pad, width: piece.width, height: piece.height))
        return context.makeImage()
    }

    /// True for an English word, by the phone's own word list; by a rough
    /// rule when the phone has none.
    static func wordTest() -> (String) -> Bool {
        let checker = UITextChecker()
        let language = UITextChecker.availableLanguages.first { $0 == "en_US" }
            ?? UITextChecker.availableLanguages.first { $0.hasPrefix("en") }
        guard let language else { return LineRecovery.roughWord }
        return { word in
            let range = NSRange(location: 0, length: (word as NSString).length)
            let missed = checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0,
                                                       wrap: false, language: language)
            return missed.location == NSNotFound
        }
    }

    /// Looks for print that no line covers, reads each such row alone, and
    /// adds what is new. Nothing already in `lines` is changed or removed.
    ///
    /// The search is `LineRecovery`'s: ink that stands apart from the lines
    /// read, in letter-sized pieces on one baseline. Each row is cut across
    /// the whole column of print with a line height of margin, bordered in
    /// the paper's colour, and read; only readings whose middle lies in the
    /// row are kept. A reading joins the text when it is not there already
    /// and looks like text.
    private static func recoverLines(_ image: CGImage, turnsClockwise: Int, lines: [TextLine],
                                     goOn: () -> Bool) -> (lines: [TextLine], look: MissingLinesLook?) {
        let started = ProcessInfo.processInfo.systemUptime
        let odd = ((turnsClockwise % 2) + 2) % 2 == 1
        let turnedWidth = Double(odd ? image.height : image.width)
        let turnedHeight = Double(odd ? image.width : image.height)
        // Line height on the page: the low quarter of the heights of lines
        // that hold real text.
        let real = lines.filter { LineRecovery.lettersAndDigits($0.text) >= 3 }
        guard let fullHeight = LineRecovery.quartile(real.map { $0.box.height * turnedHeight }),
              fullHeight >= 6 else { return (lines, nil) }
        let scale = min(1, recoveryLineHeight / fullHeight)
        guard let stored = greyCopy(image, scale: scale) else { return (lines, nil) }
        let grey = LineRecovery.turned(stored.pixels, width: stored.width, height: stored.height,
                                       turnsClockwise: turnsClockwise)
        let w = Double(grey.width), h = Double(grey.height)
        let marks = lines.map { line -> LineRecovery.Mark in
            var corners: [LineRecovery.Point]?
            if let c = line.corners, c.count == 8 {
                corners = (0..<4).map { LineRecovery.Point(x: c[2 * $0] * w, y: c[2 * $0 + 1] * h) }
            }
            return LineRecovery.Mark(x: line.box.x * w, y: line.box.y * h,
                                     width: line.box.width * w, height: line.box.height * h, corners: corners)
        }
        guard let found = LineRecovery.find(grey: grey.pixels, width: grey.width, height: grey.height,
                                            marks: marks, heights: real.map { $0.box.height * h }),
              !found.rows.isEmpty else { return (lines, nil) }

        let isWord = wordTest()
        var already = LineRecovery.plain(lines.map { $0.text }.joined(separator: " "))
        var merged = lines
        var added: [TextLine] = []
        var rowsRead = 0, retries = 0, turnedAway = 0
        let lineHeight = found.lineHeight
        // The column of print, in fractions of the turned picture.
        let columnLeft = found.columnLeft / w
        let columnRight = found.columnRight / w
        for row in found.rows {
            if rowsRead >= recoveryRowsMost { break }
            if ProcessInfo.processInfo.systemUptime - started > recoveryBudget || !goOn() { break }
            autoreleasepool {
                // The strip, in the turned picture, then as stored pixels.
                let top = max(0, (row.y0 - lineHeight) / h)
                let bottom = min(1, (row.y1 + lineHeight) / h)
                let strip = TextBox(x: columnLeft, y: top, width: columnRight - columnLeft, height: bottom - top)
                let storedStrip = storedBox(ofTurned: strip, turnsClockwise: turnsClockwise)
                let left = max(0, (storedStrip.x * Double(image.width)).rounded(.down))
                let upper = max(0, (storedStrip.y * Double(image.height)).rounded(.down))
                let right = min(Double(image.width), ((storedStrip.x + storedStrip.width) * Double(image.width)).rounded(.up))
                let lower = min(Double(image.height), ((storedStrip.y + storedStrip.height) * Double(image.height)).rounded(.up))
                let pad = Int((lineHeight / scale).rounded())
                guard right - left >= 16, lower - upper >= 8,
                      let piece = image.cropping(to: CGRect(x: left, y: upper, width: right - left, height: lower - upper)),
                      let framed = padded(piece, by: pad) else { return }
                rowsRead += 1
                // The framed strip, back in the turned picture. It may reach
                // past the page's edge by the border.
                let cutStored = TextBox(x: (left - Double(pad)) / Double(image.width),
                                        y: (upper - Double(pad)) / Double(image.height),
                                        width: Double(framed.width) / Double(image.width),
                                        height: Double(framed.height) / Double(image.height))
                let cut = storedBox(ofTurned: cutStored, turnsClockwise: (4 - ((turnsClockwise % 4) + 4) % 4) % 4)
                let slack = recoverySlack * lineHeight / h
                let bandTop = row.y0 / h - slack
                let bandBottom = row.y1 / h + slack
                func inBand(_ read: [TextLine]) -> [TextLine] {
                    read.compactMap { line -> TextLine? in
                        var placed = line
                        placed.box = pageBox(of: line.box, inBlock: cut)
                        placed.corners = pageCorners(of: line.corners, inBlock: cut)
                        let middle = placed.box.y + placed.box.height / 2
                        return middle >= bandTop && middle <= bandBottom ? placed : nil
                    }
                }
                var kept = inBand(recognise(framed, turnsClockwise: turnsClockwise, careful: true)?.lines ?? [])
                if kept.isEmpty, let larger = scaled(framed, by: recoveryRetryScale) {
                    retries += 1
                    kept = inBand(recognise(larger, turnsClockwise: turnsClockwise, careful: true)?.lines ?? [])
                }
                for var line in kept {
                    guard LineRecovery.isNew(line.text, already: already, isWord: isWord) else {
                        turnedAway += 1
                        continue
                    }
                    line.pass = 3
                    // Keep the box on the page.
                    let x0 = max(0, line.box.x), y0 = max(0, line.box.y)
                    let x1 = min(1, line.box.x + line.box.width), y1 = min(1, line.box.y + line.box.height)
                    guard x1 > x0, y1 > y0 else { continue }
                    line.box = TextBox(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
                    merged.append(line)
                    added.append(line)
                    already += " " + LineRecovery.plain(line.text)
                }
            }
        }
        let look = MissingLinesLook(lineHeightPixels: fullHeight, workScale: scale, rowsFound: found.rows.count,
                                    rowsRead: rowsRead, retries: retries, turnedAway: turnedAway, added: added,
                                    seconds: ProcessInfo.processInfo.systemUptime - started)
        return (merged, look)
    }

    // MARK: Counting

    private static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).count
    }

    private static func makePass(_ lines: [TextLine], source: String, scale: Double, seconds: Double) -> TextPass {
        var words = 0
        var weighted = 0.0
        for line in lines {
            let count = wordCount(line.text)
            words += count
            weighted += Double(count) * line.confidence
        }
        return TextPass(source: source, scale: scale, lines: lines.count, words: words,
                        meanConfidence: words > 0 ? weighted / Double(words) : 0,
                        seconds: seconds, linesKept: 0)
    }

    static func makeTotals(_ lines: [TextLine], source: String, seconds: Double, turns: Int) -> TextTotals {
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

    /// The lines in reading order (FlattenKit's `ReadingOrder`): each region
    /// (a column, a page of a spread, a side panel, or a stretch read straight
    /// across) in turn, and in each its rows, top to bottom, left to right.
    static func regions(_ lines: [TextLine]) -> [[[TextLine]]] {
        let placed = lines.map {
            ReadingOrder.Line(text: $0.text, x: $0.box.x, y: $0.box.y, width: $0.box.width, height: $0.box.height)
        }
        return ReadingOrder.regionRows(placed).map { region in
            region.map { row in row.map { lines[$0] } }
        }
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
        guard let prepared = prepare(pictureAt: url, reading: reading) else { return nil }
        let page = prepared.page
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { context in
            context.beginPage()
            prepared.image.draw(in: page)
            guard let reading else { return }
            let cg = context.cgContext
            for line in reading.orderedLines {
                draw(line, on: page, in: cg)
            }
        }
    }

    /// The picture, turned the way the text read best, and the page it fills
    /// at its true size, in points. Nil if the picture cannot be read.
    static func prepare(pictureAt url: URL, reading: TextReading?) -> (image: UIImage, page: CGRect)? {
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
        return (image, page)
    }

    /// Many pages in one PDF, each at its own true size with its own unseen
    /// text. Written straight to `target`, one page in memory at a time.
    /// Pages whose picture cannot be read are left out. Returns how many
    /// pages were written; zero if the file could not be made. Blocks.
    static func writeDocument(pages: [(picture: URL, reading: TextReading?)], to target: URL) -> Int {
        var written = 0
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        do {
            try renderer.writePDF(to: target) { context in
                for entry in pages {
                    autoreleasepool {
                        guard let prepared = prepare(pictureAt: entry.picture, reading: entry.reading) else { return }
                        let page = prepared.page
                        context.beginPage(withBounds: page, pageInfo: [:])
                        prepared.image.draw(in: page)
                        if let reading = entry.reading {
                            let cg = context.cgContext
                            for line in reading.orderedLines {
                                draw(line, on: page, in: cg)
                            }
                        }
                        written += 1
                    }
                }
            }
        } catch {
            return 0
        }
        if written == 0 { try? FileManager.default.removeItem(at: target) }
        return written
    }

    /// Writes the PDF to the temporary directory for the share sheet.
    /// `completion` runs on the main queue.
    /// A page of a document is drawn in its look (the text is still that
    /// read from the flattened picture; a look does not move anything).
    static func makeShareFile(captureFolder: URL, picture: String, look: ScanLook = .original,
                              completion: @escaping (URL?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let reading = TextReader.load(captureFolder: captureFolder)
            var result: URL?
            var pictureURL = captureFolder.appendingPathComponent(picture)
            if picture == FlattenFiles.flattened, look != .original,
               let shown = LookStore.pictureURL(captureFolder: captureFolder, look: look) {
                pictureURL = shown
            }
            if let data = make(pictureAt: pictureURL, reading: reading) {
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
        // No ligatures: an "fi" set as one glyph has no letters behind it in
        // the PDF, and "first" would be found and copied as "rst".
        let attributed = NSAttributedString(string: line.text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTLigatureAttributeName as String): 0,
        ])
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
