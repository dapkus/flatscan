// A document's files to save or share: one searchable PDF, a JPEG or PNG per
// page, or the text of every page, plain or as Markdown. Made in the temporary folder, one page in
// memory at a time.

import Foundation
import UIKit
import ImageIO
import UniformTypeIdentifiers

enum ExportKind {
    case pdf, jpegs, pngs, text, markdown
}

struct ExportResult {
    var urls: [URL] = []
    /// A plain sentence about pages left out, or why nothing was made.
    var note: String?
}

enum DocumentExporter {
    private static let queue = DispatchQueue(label: "flatscan.export", qos: .userInitiated)

    /// Makes the files. `completion` runs on the main queue.
    static func make(_ kind: ExportKind, document: ScanDocument,
                     completion: @escaping (ExportResult) -> Void) {
        queue.async {
            let result = makeNow(kind, document: document)
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Makes one PDF for each document, for sharing several at once. The note
    /// says how many had nothing to share. `completion` runs on the main queue.
    static func makePDFs(of documents: [ScanDocument], completion: @escaping (ExportResult) -> Void) {
        queue.async {
            var all = ExportResult()
            var empty = 0
            for (index, document) in documents.enumerated() {
                // Only the first clears the last export's files.
                let one = makeNow(.pdf, document: document, clearingOld: index == 0)
                if one.urls.isEmpty { empty += 1 }
                all.urls += one.urls
            }
            if empty > 0 {
                all.note = empty == 1 ? "1 document has no flattened page yet and was left out."
                                      : "\(empty) documents have no flattened page yet and were left out."
            }
            DispatchQueue.main.async { completion(all) }
        }
    }

    /// A name that is safe as a file name anywhere.
    static func fileName(_ name: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = name.components(separatedBy: banned).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? "Scan" : String(cleaned.prefix(80))
    }

    private static func makeNow(_ kind: ExportKind, document: ScanDocument, clearingOld: Bool = true) -> ExportResult {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FlatScanExport", isDirectory: true)
        if clearingOld { try? fm.removeItem(at: root) }
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return ExportResult(note: "The files could not be made. The phone may be out of space.")
        }
        let base = fileName(document.name)

        // The pages that have a flattened picture, with their place.
        var ready: [(number: Int, folder: URL, look: ScanLook)] = []
        var leftOut: [Int] = []
        for (index, page) in document.pages.enumerated() {
            let capture = DocumentStore.captureFolder(page.capture)
            if fm.fileExists(atPath: capture.appendingPathComponent(FlattenFiles.flattened).path) {
                ready.append((index + 1, capture, document.pageLook(page)))
            } else {
                leftOut.append(index + 1)
            }
        }
        var result = ExportResult()
        if !leftOut.isEmpty {
            let list = leftOut.map(String.init).joined(separator: ", ")
            result.note = leftOut.count == 1
                ? "Page \(list) has no flattened picture and was left out."
                : "Pages \(list) have no flattened picture and were left out."
        }
        guard !ready.isEmpty else {
            result.note = "No page has a flattened picture yet, so there is nothing to save."
            return result
        }

        // Each page's picture in its look. A look that cannot be made leaves
        // the page as flattened, and says so.
        var withoutLook: [Int] = []
        // Pages whose picture could not be read, when others were made.
        var missing: [Int] = []
        func picture(_ entry: (number: Int, folder: URL, look: ScanLook)) -> URL {
            let flattened = entry.folder.appendingPathComponent(FlattenFiles.flattened)
            guard entry.look != .original else { return flattened }
            if let shown = LookStore.pictureURL(captureFolder: entry.folder, look: entry.look) { return shown }
            withoutLook.append(entry.number)
            return flattened
        }
        switch kind {
        case .pdf:
            let target = folder.appendingPathComponent(base + ".pdf")
            let pages = ready.map { entry in
                (number: entry.number,
                 picture: picture(entry),
                 reading: TextReader.load(captureFolder: entry.folder))
            }
            let written = SearchablePDF.writeDocument(pages: pages, to: target)
            if written.written > 0 {
                result.urls = [target]
                missing = written.failed
            } else {
                result.note = "The PDF could not be made."
            }
        case .jpegs:
            var failed: [Int] = []
            for entry in ready {
                let name = ready.count == 1 && document.pages.count == 1
                    ? base + ".jpg" : String(format: "%@-%02d.jpg", base, entry.number)
                let target = folder.appendingPathComponent(name)
                let turns = TextReader.load(captureFolder: entry.folder)?.totals.turnsClockwise ?? 0
                let source = picture(entry)
                let done = autoreleasepool { writeJPEG(from: source, turnsClockwise: turns, to: target) }
                if done { result.urls.append(target) } else { failed.append(entry.number) }
            }
            if result.urls.isEmpty { result.note = "The pictures could not be made." } else { missing = failed }
        case .pngs:
            var failed: [Int] = []
            for entry in ready {
                let name = ready.count == 1 && document.pages.count == 1
                    ? base + ".png" : String(format: "%@-%02d.png", base, entry.number)
                let target = folder.appendingPathComponent(name)
                let turns = TextReader.load(captureFolder: entry.folder)?.totals.turnsClockwise ?? 0
                let source = picture(entry)
                // One page decoded and encoded at a time.
                let done = autoreleasepool { writePNG(from: source, turnsClockwise: turns, to: target) }
                if done { result.urls.append(target) } else { failed.append(entry.number) }
            }
            if result.urls.isEmpty { result.note = "The pictures could not be made." } else { missing = failed }
        case .text, .markdown:
            // Plain text is the page's lines as read, in reading order
            // (column by column, page by page). The page's shape
            // (paragraphs, lists, tables) is carried only by the Markdown
            // file, until it is checked against the app's own reader on
            // real pages.
            let asMarkdown = kind == .markdown
            var parts: [String] = []
            var noText: [Int] = []
            for entry in ready {
                let reading = TextReader.load(captureFolder: entry.folder)
                let text = ((asMarkdown ? reading?.markdown : reading?.plainText) ?? "")
                    .trimmingCharacters(in: .newlines)
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { noText.append(entry.number) }
                if document.pages.count > 1 {
                    parts.append((asMarkdown ? "<!-- Page \(entry.number) -->\n\n" : "--- Page \(entry.number) ---\n\n") + text)
                } else {
                    parts.append(text)
                }
            }
            let whole = parts.joined(separator: "\n\n") + "\n"
            if noText.count == ready.count {
                result.note = "No text was read from these pages."
                return result
            }
            if !noText.isEmpty {
                let list = noText.map(String.init).joined(separator: ", ")
                let words = noText.count == 1 ? "Page \(list) had no text." : "Pages \(list) had no text."
                result.note = [result.note, words].compactMap { $0 }.joined(separator: " ")
            }
            let target = folder.appendingPathComponent(base + (asMarkdown ? ".md" : ".txt"))
            if (try? Data(whole.utf8).write(to: target, options: .atomic)) != nil {
                result.urls = [target]
            } else {
                result.note = "The text could not be saved."
            }
        }
        if !missing.isEmpty {
            let list = missing.map(String.init).joined(separator: ", ")
            let words = missing.count == 1 ? "Page \(list) could not be made and is missing from the export."
                                           : "Pages \(list) could not be made and are missing from the export."
            result.note = [result.note, words].compactMap { $0 }.joined(separator: " ")
        }
        if !withoutLook.isEmpty {
            let list = withoutLook.map(String.init).joined(separator: ", ")
            let words = withoutLook.count == 1 ? "Page \(list) was saved without its look."
                                               : "Pages \(list) were saved without their looks."
            result.note = [result.note, words].compactMap { $0 }.joined(separator: " ")
        }
        return result
    }

    /// The page's picture, standing the way its text read. An upright page is
    /// copied as it is; a turned one is written again with the turn marked.
    private static func writeJPEG(from source: URL, turnsClockwise: Int, to target: URL) -> Bool {
        let turns = ((turnsClockwise % 4) + 4) % 4
        if turns == 0 {
            return (try? FileManager.default.copyItem(at: source, to: target)) != nil
        }
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: orientations[turns].rawValue,
            kCGImageDestinationLossyCompressionQuality: 0.92,
        ]
        CGImageDestinationAddImageFromSource(destination, imageSource, 0, properties as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }

    /// The page's picture as a PNG, lossless, standing the way its text read
    /// (the pixels are turned, since PNG viewers do not all honour a turn mark).
    /// A grey look (Greyscale, Black & white) is written as one grey channel.
    /// The pixel size is kept, and so is the resolution when the picture has one.
    private static func writePNG(from source: URL, turnsClockwise: Int, to target: URL) -> Bool {
        let turns = ((turnsClockwise % 4) + 4) % 4
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil),
              let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        var out: [CFString: Any] = [:]
        if let dpi = properties?[kCGImagePropertyDPIWidth] {
            out[kCGImagePropertyDPIWidth] = dpi
            out[kCGImagePropertyDPIHeight] = properties?[kCGImagePropertyDPIHeight] ?? dpi
        }
        var picture = image
        if turns != 0 {
            let odd = turns % 2 == 1
            let width = odd ? image.height : image.width
            let height = odd ? image.width : image.height
            let grey = image.colorSpace?.model == .monochrome
            let space: CGColorSpace
            if grey {
                space = image.colorSpace ?? CGColorSpaceCreateDeviceGray()
            } else if let own = image.colorSpace, own.model == .rgb {
                space = own
            } else {
                space = CGColorSpaceCreateDeviceRGB()
            }
            let info = grey ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: space, bitmapInfo: info) else { return false }
            context.interpolationQuality = .none
            // As PageTurn does: turn the other way about the middle.
            context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
            context.rotate(by: -CGFloat(turns) * .pi / 2)
            context.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                                           width: CGFloat(image.width), height: CGFloat(image.height)))
            guard let turned = context.makeImage() else { return false }
            picture = turned
        }
        CGImageDestinationAddImage(destination, picture, out as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }
}
