// A second reader, on trial beside our own: Apple Vision's document reader
// (RecognizeDocumentsRequest, iOS 26), which gives its own paragraphs, lists
// and tables. This file only calls Vision and copies what it gave into
// FlattenKit's plain `DocumentReading` structs; turning those into blocks and
// lines is FlattenKit's (`DocumentReading.layout`), tested on Linux.
//
// Off unless chosen: the developer setting under Manual mode, or the
// evaluation's `--reader apple|auto`. Our own reader stays the default.
//
// The reader sees pixels only, as our own does.

import Foundation
import Vision
import ImageIO
import CoreGraphics
#if canImport(FlattenKit)
import FlattenKit
#endif

/// Which reader reads the page.
enum TextReaderChoice: String, CaseIterable, Identifiable {
    /// Vision's line reader, ordered and laid out by FlattenKit. The default.
    case ours
    /// Apple's document reader, where the phone has it (iOS 26); else ours.
    case apple
    /// Both; Apple's kept only where the two read the same characters
    /// (`ReaderChoice`). Untuned.
    case auto
    /// Apple's structure with our characters (`HybridReading`). Untuned.
    case hybrid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ours: return "Ours"
        case .apple: return "Apple"
        case .auto: return "Auto"
        case .hybrid: return "Hybrid"
        }
    }

    static let key = "textReader"

    /// The choice in force. Only Manual mode's setting counts: in Scan mode
    /// the page is always read by our own reader.
    static var current: TextReaderChoice {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: "scanMode") == "manual" else { return .ours }
        return TextReaderChoice(rawValue: defaults.string(forKey: key) ?? "") ?? .ours
    }

    /// True where the phone has Apple's document reader.
    static var appleAvailable: Bool {
        if #available(iOS 26.0, macCatalyst 26.0, *) { return true }
        return false
    }
}

enum AppleDocumentReader {
    struct Reading {
        var result: DocumentReading.Result
        /// What the request gave, before it was laid out.
        var pages: [DocumentReading.Page]
        var seconds: Double
        var turns: Int
    }

    /// Reads one picture with Apple's document reader, `turns` quarter turns
    /// clockwise (as our reader picks them). Blocks; call it off the main
    /// thread. Nil before iOS 26, or if the picture cannot be read.
    static func read(pictureAt url: URL, turns: Int) -> Reading? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return read(image, turns: turns)
    }

    static func read(_ image: CGImage, turns: Int) -> Reading? {
        guard #available(iOS 26.0, macCatalyst 26.0, *) else { return nil }
        let started = ProcessInfo.processInfo.systemUptime
        guard let pages = recognise(image, turns: turns) else { return nil }
        let result = DocumentReading.layout(pages, isWord: TextReader.wordTest())
        return Reading(result: result, pages: pages, seconds: ProcessInfo.processInfo.systemUptime - started,
                       turns: PageTurnGeometry.quarter(turns))
    }

    /// Apple's structure with our reader's characters, from our lines (in
    /// the same turned picture).
    static func hybrid(_ reading: Reading, ours: [TextLine]) -> HybridReading.Result {
        HybridReading.combine(document: reading.pages, ours: ours.map { line in
            DocumentReading.Line(text: line.text,
                                 box: DocumentReading.Box(x: line.box.x, y: line.box.y,
                                                          width: line.box.width, height: line.box.height),
                                 confidence: line.confidence)
        }, isWord: TextReader.wordTest())
    }

    /// The reading as `TextLine`s in reading order, for `ocr.json` and the
    /// evaluation. Boxes are fractions of the turned picture, as ours are.
    static func textLines(_ result: DocumentReading.Result) -> [TextLine] {
        result.lines.map { line in
            let box = line.box ?? DocumentReading.Box(x: 0, y: 0, width: 0, height: 0)
            return TextLine(text: line.text, confidence: line.confidence ?? 1,
                            box: TextBox(x: box.x, y: box.y, width: box.width, height: box.height),
                            pass: nil, corners: nil, block: line.block)
        }
    }

    // MARK: Vision

    @available(iOS 26.0, macCatalyst 26.0, *)
    private final class Holder: @unchecked Sendable {
        var observations: [DocumentObservation]?
    }

    /// Runs the request and copies what it gave. The request is async; the
    /// reader is not, so this waits for it.
    @available(iOS 26.0, macCatalyst 26.0, *)
    private static func recognise(_ image: CGImage, turns: Int) -> [DocumentReading.Page]? {
        var setUp = RecognizeDocumentsRequest()
        setUp.textRecognitionOptions.useLanguageCorrection = true
        setUp.textRecognitionOptions.automaticallyDetectLanguage = true
        let request = setUp
        let orientation = TextReader.orientation(turnsClockwise: turns)
        let holder = Holder()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            holder.observations = try? await request.perform(on: image, orientation: orientation)
            done.signal()
        }
        done.wait()
        guard let observations = holder.observations else { return nil }
        return observations.map { page($0.document) }
    }

    @available(iOS 26.0, macCatalyst 26.0, *)
    private static func page(_ document: DocumentObservation.Container) -> DocumentReading.Page {
        DocumentReading.Page(
            lines: lines(document.text),
            title: document.title.map { lines($0) },
            paragraphs: document.paragraphs.map { lines($0) },
            lists: document.lists.map { list in
                DocumentReading.List(items: list.items.map { item in
                    DocumentReading.ListItem(marker: item.markerString,
                                             ordered: item.markerType.map(ordered),
                                             lines: lines(item.content.text))
                })
            },
            tables: document.tables.map { table in
                DocumentReading.Table(rows: table.rows.map { row in
                    row.map { cell in
                        DocumentReading.Cell(rows: cell.rowRange, columns: cell.columnRange,
                                             lines: lines(cell.content.text))
                    }
                })
            })
    }

    @available(iOS 26.0, macCatalyst 26.0, *)
    private static func ordered(_ marker: DocumentObservation.Container.List.Marker) -> Bool {
        switch marker {
        case .bullet, .hyphen: return false
        default: return true
        }
    }

    @available(iOS 26.0, macCatalyst 26.0, *)
    private static func lines(_ text: DocumentObservation.Container.Text) -> [DocumentReading.Line] {
        text.lines.compactMap { observation in
            let candidate = observation.topCandidates(1).first
            let string = (candidate?.string ?? observation.transcript)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !string.isEmpty else { return nil }
            // Vision measures from the bottom left; we keep the top left.
            let rect = observation.boundingBox.cgRect
            return DocumentReading.Line(
                text: string,
                box: DocumentReading.Box(x: Double(rect.minX), y: Double(1 - rect.maxY),
                                         width: Double(rect.width), height: Double(rect.height)),
                confidence: Double(candidate?.confidence ?? observation.confidence),
                id: observation.uuid.uuidString)
        }
    }
}
