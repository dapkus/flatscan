// Where captures live on disk, and the list shown in the UI.

import FlattenKit
import Foundation

struct CaptureInfo: Identifiable, Hashable {
    var name: String
    var url: URL
    var depthFrameCount: Int?
    var stillCount: Int?
    var notes: String
    /// False when the folder has no readable capture.json (interrupted capture).
    var complete: Bool
    /// True once the capture's zip has reached S3.
    var uploaded = false
    /// What was sent (see UploadQueue), and the result files as they are now.
    var sent: UploadQueue.Sent = .never
    var fingerprint = ""
    /// The page was made (flattened.jpg is there).
    var made = false
    /// Its raw frames were removed to save space.
    var trimmed = false

    var id: String { name }
}

/// A capture whose flattened result is to be shown.
struct FlattenTarget: Identifiable {
    let folder: URL
    var id: String { folder.path }
}

enum CaptureLibrary {
    /// `Documents/Captures/` — visible in the Files app and in Finder.
    static var capturesRoot: URL {
        AppFolders.documents.appendingPathComponent("Captures", isDirectory: true)
    }

    static func ensureRoot() {
        try? FileManager.default.createDirectory(at: capturesRoot, withIntermediateDirectories: true)
    }

    /// Newest first.
    static func list() -> [CaptureInfo] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .creationDateKey]
        guard let entries = try? fm.contentsOfDirectory(at: capturesRoot,
                                                        includingPropertiesForKeys: keys,
                                                        options: [.skipsHiddenFiles]) else {
            return []
        }
        var dated: [(Date, CaptureInfo)] = []
        for url in entries {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isDirectory == true else { continue }
            var info = CaptureInfo(name: url.lastPathComponent, url: url,
                                   depthFrameCount: nil, stillCount: nil,
                                   notes: "", complete: false)
            let manifestURL = url.appendingPathComponent(CaptureFormat.manifestFileName)
            if let data = try? Data(contentsOf: manifestURL),
               let manifest = try? CaptureFormat.manifestDecoder().decode(CaptureManifest.self, from: data) {
                info.depthFrameCount = manifest.depthFrames.count
                // Only the photos the flattener can use (it leaves out any whose
                // calibration is not all numbers).
                info.stillCount = manifest.stills.filter {
                    CaptureFormat.unusableCameraReason(intrinsics: $0.intrinsics, cameraToWorld: $0.cameraToWorld) == nil
                }.count
                info.notes = manifest.notes
                info.complete = true
            }
            info.sent = sentMark(url)
            info.uploaded = info.sent != .never
            info.fingerprint = fingerprint(url)
            info.made = fm.fileExists(atPath: url.appendingPathComponent("flattened.jpg").path)
            info.trimmed = Storage.isTrimmed(url)
            dated.append((values.creationDate ?? .distantPast, info))
        }
        return dated.sorted { $0.0 > $1.0 }.map { $0.1 }
    }

    /// An empty file left in a capture's folder once S3 has taken its zip.
    private static let uploadedMarker = ".uploaded"

    /// Marks the capture as on S3, with what was sent: the fingerprint of its
    /// result files when it was zipped (UploadQueue.fingerprint).
    static func markUploaded(_ folder: URL, fingerprint: String) {
        FileManager.default.createFile(atPath: folder.appendingPathComponent(uploadedMarker).path,
                                       contents: Data(fingerprint.utf8))
    }

    /// What the uploaded mark says was sent. An empty mark (0.26 and before)
    /// is `.unknown`.
    static func sentMark(_ folder: URL) -> UploadQueue.Sent {
        let url = folder.appendingPathComponent(uploadedMarker)
        guard FileManager.default.fileExists(atPath: url.path) else { return .never }
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        return UploadQueue.sent(markText: text)
    }

    /// The sizes and times of the capture's result files, as UploadQueue
    /// compares them. A few file attributes; no file is read.
    static func fingerprint(_ folder: URL) -> String {
        let fm = FileManager.default
        return UploadQueue.fingerprint { name in
            guard let attributes = try? fm.attributesOfItem(atPath: folder.appendingPathComponent(name).path),
                  let size = (attributes[.size] as? NSNumber)?.int64Value,
                  let date = attributes[.modificationDate] as? Date else { return nil }
            return (size, date.timeIntervalSince1970)
        }
    }

    static func isUploaded(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(uploadedMarker).path)
    }

    /// S3 has the capture, and nothing newer is still to be sent: its page was not made
    /// again, turned or read again since. Until then the raw part stays: a capture sent
    /// again replaces what S3 holds, frames and all.
    static func isSettledOnS3(_ folder: URL) -> Bool {
        let item = UploadQueue.Item(name: folder.lastPathComponent, complete: true, stage: .made,
                                    sent: sentMark(folder), now: fingerprint(folder), trimmed: Storage.isTrimmed(folder))
        return isUploaded(folder) && !UploadQueue.wantsSending(item)
    }

    /// Deletes every capture that S3 has, except `keeping`. Returns how many went.
    @discardableResult
    static func deleteUploaded(keeping: URL? = nil) -> Int {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: capturesRoot, includingPropertiesForKeys: nil) else {
            return 0
        }
        // A capture that is (or, with a document that cannot be read, may be)
        // a page of a kept document stays: the document is made of its
        // pictures and text.
        let pages = DocumentStore.pagesInUse()
        var count = 0
        for url in entries where isSettledOnS3(url) && url.lastPathComponent != keeping?.lastPathComponent
            && !pages.mayBePage(url.lastPathComponent) {
            if (try? fm.removeItem(at: url)) != nil { count += 1 }
        }
        return count
    }

    /// Writes what the person chose after a scan that ran out of time
    /// ("retake" or "keep") into the capture's `scan` block. Blocking; call it
    /// off the main thread, before the capture is zipped. A capture.json that
    /// cannot be read back is left as it is.
    static func recordScanChoice(_ choice: String, in folder: URL) {
        let url = folder.appendingPathComponent(CaptureFormat.manifestFileName)
        guard let data = try? Data(contentsOf: url),
              var manifest = try? CaptureFormat.manifestDecoder().decode(CaptureManifest.self, from: data),
              manifest.scan != nil else { return }
        manifest.scan?.afterTimeLimit = choice
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        guard let out = try? encoder.encode(manifest) else { return }
        try? out.write(to: url, options: .atomic)
    }

    /// Writes which document a capture is a page of into its capture.json.
    /// Blocking; call it off the main thread, before the capture is flattened
    /// and zipped. A capture.json that cannot be read back is left as it is.
    static func recordDocument(_ ref: CaptureDocumentRef, in folder: URL) {
        let url = folder.appendingPathComponent(CaptureFormat.manifestFileName)
        guard let data = try? Data(contentsOf: url),
              var manifest = try? CaptureFormat.manifestDecoder().decode(CaptureManifest.self, from: data) else { return }
        manifest.document = ref
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        guard let out = try? encoder.encode(manifest) else { return }
        try? out.write(to: url, options: .atomic)
    }

    /// Writes into capture.json that the capture has an outline drawn by hand,
    /// or (nil) that it no longer has. Blocking; call it off the main thread.
    /// A capture.json that cannot be read back is left as it is.
    static func recordUserOutline(_ record: UserOutlineRecord?, in folder: URL) {
        let url = folder.appendingPathComponent(CaptureFormat.manifestFileName)
        guard let data = try? Data(contentsOf: url),
              var manifest = try? CaptureFormat.manifestDecoder().decode(CaptureManifest.self, from: data) else { return }
        manifest.userOutline = record
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        guard let out = try? encoder.encode(manifest) else { return }
        try? out.write(to: url, options: .atomic)
    }

    /// The capture's recorded sheetCondition verdict ("flat", "bent", "crumpled"),
    /// or nil when it has none. Blocking; reads capture.json.
    static func sheetVerdict(in folder: URL) -> String? {
        struct Only: Decodable {
            struct Sheet: Decodable { var verdict: String? }
            var sheetCondition: Sheet?
        }
        let url = folder.appendingPathComponent(CaptureFormat.manifestFileName)
        guard let data = try? Data(contentsOf: url),
              let only = try? JSONDecoder().decode(Only.self, from: data) else { return nil }
        return only.sheetCondition?.verdict
    }

    static func delete(_ info: CaptureInfo) {
        try? FileManager.default.removeItem(at: info.url)
        // Looks made of its flattened picture (it may have been a page).
        LookStore.forget(capture: info.url.lastPathComponent)
    }
}
