// Documents on disk: one folder per document under Application Support,
// holding `document.json` and a small thumbnail per page. The pages' pictures
// and text stay in their capture folders.

import Foundation
import UIKit
import ImageIO

enum DocumentStore {
    static let manifestName = "document.json"

    /// `Application Support/Documents/`. Not shown in the Files app.
    static var root: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Documents", isDirectory: true)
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
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                        options: [.skipsHiddenFiles]) else { return [] }
        var documents: [ScanDocument] = []
        for url in entries {
            guard let data = try? Data(contentsOf: url.appendingPathComponent(manifestName)),
                  let document = try? decoder().decode(ScanDocument.self, from: data) else { continue }
            documents.append(document)
        }
        return documents.sorted { $0.created > $1.created }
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
    static func delete(_ id: String) {
        try? FileManager.default.removeItem(at: folder(for: id))
    }

    /// Folder names of the captures that are pages of saved documents now.
    /// Read from disk, so it is right on any thread.
    static func captureNamesInUse() -> Set<String> {
        var names = Set<String>()
        for document in loadAll() {
            for page in document.pages { names.insert(page.capture) }
        }
        return names
    }

    // MARK: Thumbnails

    static func thumbnailURL(documentID: String, capture: String) -> URL {
        folder(for: documentID).appendingPathComponent("thumb-" + capture + ".jpg")
    }

    /// Makes a small picture of a page from its flattened picture (or, failing
    /// that, its first preview or photo) and saves it. `turnsClockwise` stands
    /// the page the way its text read. Blocking; call it off the main thread.
    @discardableResult
    static func makeThumbnail(documentID: String, capture: String, turnsClockwise: Int) -> Bool {
        let captureURL = captureFolder(capture)
        var source: CGImageSource?
        var turns = turnsClockwise
        let flattened = captureURL.appendingPathComponent(FlattenFiles.flattened)
        if FileManager.default.fileExists(atPath: flattened.path) {
            source = CGImageSourceCreateWithURL(flattened as CFURL, nil)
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
        let url = thumbnailURL(documentID: documentID, capture: capture)
        try? FileManager.default.createDirectory(at: folder(for: documentID), withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    static func thumbnail(documentID: String, capture: String) -> UIImage? {
        UIImage(contentsOfFile: thumbnailURL(documentID: documentID, capture: capture).path)
    }
}
