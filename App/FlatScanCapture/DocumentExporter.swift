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
    /// says what each leaves out, and how many had nothing to share.
    /// `completion` runs on the main queue.
    static func makePDFs(of documents: [ScanDocument], completion: @escaping (ExportResult) -> Void) {
        queue.async {
            var all = ExportResult()
            var empty = 0
            var notes: [String] = []
            for (index, document) in documents.enumerated() {
                // Only the first clears the last export's files.
                let one = makeNow(.pdf, document: document, clearingOld: index == 0)
                if one.urls.isEmpty {
                    empty += 1
                } else if let note = one.note {
                    notes.append("“\(document.name)”: \(note)")
                }
                all.urls += one.urls
            }
            if empty > 0 {
                notes.append(empty == 1 ? "1 document has no flattened page yet and was left out."
                                        : "\(empty) documents have no flattened page yet and were left out.")
            }
            if !notes.isEmpty { all.note = notes.joined(separator: " ") }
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

        // The pages that have a picture to save, with their place: the one
        // each is shown as (ShownPicture.swift).
        var ready: [Entry] = []
        var leftOut: [Int] = []
        for (index, page) in document.pages.enumerated() {
            // A page of a cut spread has its own folder: each such page is a page here.
            let capture = page.folder
            let owed = TextReader.load(captureFolder: capture)?.totals.turnsClockwise ?? 0
            if let shown = ShownPicture.find(in: capture, choice: page.choice, turnsOwed: owed) {
                ready.append(Entry(number: index + 1, folder: capture, look: document.pageLook(page), shown: shown))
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
        func picture(_ entry: Entry) -> URL {
            guard entry.look != .original, !entry.shown.isPhoto else { return entry.shown.url }
            if let made = LookStore.pictureURL(captureFolder: entry.folder, look: entry.look,
                                               file: entry.shown.url.lastPathComponent) { return made }
            withoutLook.append(entry.number)
            return entry.shown.url
        }
        switch kind {
        case .pdf:
            let target = folder.appendingPathComponent(base + ".pdf")
            let pages = ready.map { entry in
                SearchablePDF.Page(number: entry.number, picture: picture(entry), turns: entry.shown.turns,
                                   reading: entry.shown.carriesText ? TextReader.load(captureFolder: entry.folder) : nil,
                                   sizeUnknown: entry.shown.isPhoto)
            }
            let written = SearchablePDF.writeDocument(pages: pages, to: target)
            if written.written > 0 {
                result.urls = [target]
                missing = written.failed
                let bare = ready.filter { !$0.shown.carriesText }.map { String($0.number) }
                if !bare.isEmpty {
                    let list = bare.joined(separator: ", ")
                    let words = bare.count == 1
                        ? "Page \(list) is saved as Plain or Photo, so its text cannot be searched."
                        : "Pages \(list) are saved as Plain or Photo, so their text cannot be searched."
                    result.note = [result.note, words].compactMap { $0 }.joined(separator: " ")
                }
            } else {
                result.note = "The PDF could not be made."
            }
        case .jpegs:
            var failed: [Int] = []
            for entry in ready {
                let name = ready.count == 1 && document.pages.count == 1
                    ? base + ".jpg" : String(format: "%@-%02d.jpg", base, entry.number)
                let target = folder.appendingPathComponent(name)
                let source = picture(entry)
                let done = autoreleasepool { () -> Bool in
                    if entry.shown.isPhoto, copyPhoto(source, turnsClockwise: entry.shown.turns, to: target) { return true }
                    return writeJPEG(from: source, turnsClockwise: entry.shown.turns, to: target)
                }
                if done { result.urls.append(target) } else { failed.append(entry.number) }
            }
            if result.urls.isEmpty { result.note = "The pictures could not be made." } else { missing = failed }
        case .pngs:
            var failed: [Int] = []
            for entry in ready {
                let name = ready.count == 1 && document.pages.count == 1
                    ? base + ".png" : String(format: "%@-%02d.png", base, entry.number)
                let target = folder.appendingPathComponent(name)
                let source = picture(entry)
                // One page decoded and encoded at a time.
                let done = autoreleasepool { writePNG(from: source, turnsClockwise: entry.shown.turns, to: target) }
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

    /// A page to save.
    private struct Entry {
        var number: Int
        var folder: URL
        var look: ScanLook
        var shown: ShownPicture
    }

    /// The photo as taken, its picture data copied as it is, with the way up
    /// marked beside it. False if the system cannot do that.
    private static func copyPhoto(_ source: URL, turnsClockwise: Int, to target: URL) -> Bool {
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        let way = orientations[PageTurnGeometry.quarter(turnsClockwise)].rawValue
        let options: [CFString: Any] = [kCGImageDestinationOrientation: NSNumber(value: way)]
        return CGImageDestinationCopyImageSource(destination, imageSource, options as CFDictionary, nil)
    }

    /// The page's picture, standing the way its text read. An upright page is
    /// copied as it is; a turned one is written again with the turn marked.
    private static func writeJPEG(from source: URL, turnsClockwise: Int, to target: URL) -> Bool {
        let turns = ((turnsClockwise % 4) + 4) % 4
        if turns == 0 {
            // A damaged picture is copied as readily as a good one.
            guard Flattener.pixelSize(of: source) != nil,
                  (try? FileManager.default.copyItem(at: source, to: target)) != nil else { return false }
            nameResolutionUnit(in: target)
            return true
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
        guard CGImageDestinationFinalize(destination) else { return false }
        nameResolutionUnit(in: target)
        return true
    }

    /// A JPEG says its resolution in two places, and programs differ in which they
    /// read. ImageIO writes both, but in the first (the JFIF header) leaves out that
    /// the number is to the inch, so that it counts as none. That one byte is set
    /// here, where the number is the one the second place (Exif) gives.
    private static func nameResolutionUnit(in file: URL) {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let dpi = (properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue,
              var data = try? Data(contentsOf: file), data.count > 18,
              data.starts(with: [0xFF, 0xD8, 0xFF, 0xE0]), data[6..<11].elementsEqual([0x4A, 0x46, 0x49, 0x46, 0]),
              data[13] == 0 else { return }
        let across = Int(data[14]) << 8 | Int(data[15]), down = Int(data[16]) << 8 | Int(data[17])
        guard across == down, abs(Double(across) - dpi) < 0.5 else { return }
        data[13] = 1
        try? data.write(to: file, options: .atomic)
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
