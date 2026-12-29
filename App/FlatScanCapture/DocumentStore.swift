// Documents on disk: one folder per document under Application Support,
// holding `document.json` and a small thumbnail per page. The pages' pictures
// and text stay in their capture folders.

import Foundation
import UIKit
import ImageIO

/// Which captures are pages of documents, as far as can be told. Housekeeping
/// asks `mayBePage` before removing anything a page needs.
struct PagesInUse {
    /// Captures named as pages by the documents that could be read.
    var names: Set<String>
    /// Documents whose manifest could not be read. Their pages are unknown.
    var unreadableDocuments: Int

    /// True if the capture is, or could be, a page of a document. While any
    /// document cannot be read, every capture could be one of its pages.
    func mayBePage(_ capture: String) -> Bool {
        unreadableDocuments > 0 || names.contains(capture)
    }
}

enum DocumentStore {
    static let manifestName = "document.json"

    /// `Application Support/Documents/`. Not shown in the Files app.
    static var root: URL {
        AppFolders.support.appendingPathComponent("Documents", isDirectory: true)
    }

    static func folder(for id: String) -> URL {
        root.appendingPathComponent(id, isDirectory: true)
    }

    static func captureFolder(_ name: String) -> URL {
        CaptureLibrary.capturesRoot.appendingPathComponent(name, isDirectory: true)
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Every saved document, newest first. A folder whose manifest cannot be
    /// read is skipped, not deleted.
    static func loadAll() -> [ScanDocument] {
        readAll().documents
    }

    /// Folders whose manifest is there but cannot be read: damaged, or
    /// written by a newer build. Their pages are unknown.
    static func unreadableFolders() -> [String] {
        readAll().unreadable
    }

    private static func readAll() -> (documents: [ScanDocument], unreadable: [String]) {
        let fm = FileManager.default
        // No documents folder yet means nothing is saved. A folder that is
        // there but cannot be listed means unknown: count it as one
        // unreadable document so no capture is taken for unused.
        guard fm.fileExists(atPath: root.path) else { return ([], []) }
        guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                        options: [.skipsHiddenFiles]) else {
            return ([], [root.lastPathComponent])
        }
        var documents: [ScanDocument] = []
        var unreadable: [String] = []
        for url in entries {
            let manifest = url.appendingPathComponent(manifestName)
            guard let data = try? Data(contentsOf: manifest),
                  let document = try? decoder().decode(ScanDocument.self, from: data) else {
                if fm.fileExists(atPath: manifest.path) { unreadable.append(url.lastPathComponent) }
                continue
            }
            documents.append(document)
        }
        return (documents.sorted { $0.created > $1.created }, unreadable.sorted())
    }

    /// Writes the document's manifest. Returns false if it could not.
    @discardableResult
    static func save(_ document: ScanDocument) -> Bool {
        let fm = FileManager.default
        let folder = folder(for: document.id)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try encoder().encode(document).write(to: folder.appendingPathComponent(manifestName), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Removes the document's manifest and thumbnails. Its captures are left.
    /// Returns false if the manifest is still there: the document would be
    /// back at the next launch.
    @discardableResult
    static func delete(_ id: String) -> Bool {
        let fm = FileManager.default
        try? fm.removeItem(at: folder(for: id))
        return !fm.fileExists(atPath: folder(for: id).appendingPathComponent(manifestName).path)
    }

    /// The captures that are pages of saved documents now. Read from disk,
    /// so it is right on any thread.
    static func pagesInUse() -> PagesInUse {
        let all = readAll()
        var names = Set<String>()
        for document in all.documents {
            for page in document.pages { names.insert(page.capture) }
        }
        return PagesInUse(names: names, unreadableDocuments: all.unreadable.count)
    }

    // MARK: Thumbnails

    static func thumbnailURL(documentID: String, capture: String) -> URL {
        folder(for: documentID).appendingPathComponent("thumb-" + capture + ".jpg")
    }

    /// Makes a small picture of a page from the picture it is shown as (or, failing
    /// that, its first preview or photo) and saves it. `turnsClockwise` stands
    /// the page the way its text read. Blocking; call it off the main thread.
    @discardableResult
    static func makeThumbnail(documentID: String, capture: String, turnsClockwise: Int,
                              choice: PictureChoice = .flattened) -> Bool {
        makeThumbnail(documentID: documentID, key: capture, folder: captureFolder(capture),
                      turnsClockwise: turnsClockwise, choice: choice)
    }

    /// The same for a page whose pictures are in `folder` (one page of a cut
    /// spread has its own), kept under `key` (`DocumentPage.thumbKey`).
    @discardableResult
    static func makeThumbnail(documentID: String, key: String, folder captureURL: URL, turnsClockwise: Int,
                              choice: PictureChoice = .flattened) -> Bool {
        var source: CGImageSource?
        var turns = turnsClockwise
        if let shown = ShownPicture.find(in: captureURL, choice: choice, turnsOwed: turnsClockwise) {
            source = CGImageSourceCreateWithURL(shown.url as CFURL, nil)
            turns = shown.turns
        } else {
            // No flattened page: the photo as taken, which needs a quarter turn.
            let fm = FileManager.default
            let names = ((try? fm.contentsOfDirectory(atPath: captureURL.path)) ?? []).sorted()
            if let name = names.first(where: { $0.hasPrefix("preview_") }) ?? names.first(where: { $0.hasPrefix("image_") }) {
                source = CGImageSourceCreateWithURL(captureURL.appendingPathComponent(name) as CFURL, nil)
                turns = 1
            }
        }
        guard let source else { return false }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 320,
            kCGImageSourceCreateThumbnailWithTransform: false,
        ]
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return false }
        let orientations: [UIImage.Orientation] = [.up, .right, .down, .left]
        let turned = UIImage(cgImage: small, scale: 1, orientation: orientations[((turns % 4) + 4) % 4])
        // Draw it, so the turn is in the pixels and any reader shows it right.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let drawn = UIGraphicsImageRenderer(size: turned.size, format: format).image { _ in
            turned.draw(in: CGRect(origin: .zero, size: turned.size))
        }
        guard let data = drawn.jpegData(compressionQuality: 0.7) else { return false }
        let url = thumbnailURL(documentID: documentID, capture: key)
        try? FileManager.default.createDirectory(at: folder(for: documentID), withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    static func thumbnail(documentID: String, capture: String) -> UIImage? {
        UIImage(contentsOfFile: thumbnailURL(documentID: documentID, capture: capture).path)
    }
}
