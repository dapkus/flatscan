// How much room the app takes and how much the phone has left, and the
// housekeeping that gives room back.
//
// A scan is heavy while it is raw: every depth frame of the burst (depth,
// confidence and a small preview, about 190 KB a frame at 60 frames a
// second) and up to five 12-megapixel photos at about 5 MB each. That is
// 20 to 75 MB a scan. A finished page needs far less: its flattened and
// plain pictures, its text, and the one photo it was made from. So once a
// scan's zip has reached the test storage, its raw part can go:
//
//   kept      capture.json, the photo the page was made from, flattened.jpg,
//             plain.jpg, flatten.json, ocr.json, text.txt,
//             outline_user.json, markers
//   removed   depth_*.bin, conf_*.bin, preview_*.jpg, the other photos
//
// The untouched photo of every page is always kept. A trimmed scan cannot
// be flattened again; `.raw-trimmed` in its folder says so.
//
// Everything here stays inside the app's own container (Documents, tmp).
// All of it blocks: call it off the main thread unless noted.

import Foundation

enum Storage {
    /// Under this much free room a scan is refused: one scan can need 75 MB,
    /// and the phone itself needs room to work.
    static let refuseBelowBytes: Int64 = 150 * 1_048_576
    /// Under this much the person is warned, and the scan goes ahead.
    static let warnBelowBytes: Int64 = 500 * 1_048_576
    /// The newest scans keep their raw part whatever else happens, so the
    /// last few pages can still be flattened again.
    static let keepNewestRaw = 6

    static let trimmedMarker = ".raw-trimmed"

    // MARK: Room

    /// Free room on the phone as the system would give it to a save the
    /// person asked for, or nil if it cannot be told. Cheap enough for the
    /// main thread.
    static func freeBytes() -> Int64? {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        if let values = try? documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            return important
        }
        if let values = try? documents.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
           let plain = values.volumeAvailableCapacity {
            return Int64(plain)
        }
        return nil
    }

    /// True for an error that means the disk is full.
    static func isOutOfSpace(_ error: Error) -> Bool {
        var next: NSError? = error as NSError
        var depth = 0
        while let current = next, depth < 4 {
            if current.domain == NSCocoaErrorDomain, current.code == NSFileWriteOutOfSpaceError { return true }
            if current.domain == NSPOSIXErrorDomain, current.code == Int(ENOSPC) || current.code == Int(EDQUOT) {
                return true
            }
            next = current.userInfo[NSUnderlyingErrorKey] as? NSError
            depth += 1
        }
        return false
    }

    // MARK: What the app holds

    struct Usage: Equatable {
        /// Everything under Documents/Captures.
        var capturesBytes: Int64 = 0
        /// The raw part of all scans (see the top of the file).
        var rawBytes: Int64 = 0
        /// Saved documents: their lists and small pictures.
        var documentsBytes: Int64 = 0
        /// Our leftovers under tmp.
        var tempBytes: Int64 = 0
        var captureCount = 0
        var freeBytes: Int64?

        var totalBytes: Int64 { capturesBytes + documentsBytes + tempBytes }
    }

    /// What "Free up space" would remove.
    struct Plan: Equatable {
        /// Scans whose raw part would go, and how much that is.
        var trimCount = 0
        var trimBytes: Int64 = 0
        /// Uploaded scans that are no page of a document, removed whole.
        var deleteCount = 0
        var deleteBytes: Int64 = 0
        /// Scans not yet uploaded while sharing is on: left alone.
        var waitingCount = 0
        var waitingBytes: Int64 = 0
        /// Documents that could not be read. While there are any, no scan is
        /// removed whole and no unflattened scan is trimmed: any could be
        /// one of their pages.
        var unreadableDocuments = 0

        var totalBytes: Int64 { trimBytes + deleteBytes }
        var isEmpty: Bool { totalBytes <= 0 }
    }

    static func usage() -> Usage {
        var usage = Usage()
        let fm = FileManager.default
        for folder in captureFolders() {
            usage.captureCount += 1
            let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            let keep = photosToKeep(in: folder, names: names)
            for name in names {
                let size = fileSize(folder.appendingPathComponent(name))
                usage.capturesBytes += size
                if isRaw(name, keeping: keep) { usage.rawBytes += size }
            }
        }
        usage.documentsBytes = folderSize(DocumentStore.root)
        usage.tempBytes = tempFolders().reduce(0) { $0 + folderSize($1) }
        usage.freeBytes = freeBytes()
        return usage
    }

    // MARK: Housekeeping

    /// Works out what can go.
    /// - Parameters:
    ///   - sharing: scans are being uploaded. Then a scan keeps its raw part
    ///     until its zip has arrived; without sharing nothing waits for it.
    ///   - uploadedOnly: the careful, automatic kind: only what the test
    ///     storage already has.
    ///   - wholeCaptures: also remove uploaded scans that are no page of a
    ///     document.
    ///   - except: scans to leave alone, by folder name: those waiting for
    ///     the flattener.
    static func plan(sharing: Bool, uploadedOnly: Bool, wholeCaptures: Bool, except: Set<String> = []) -> Plan {
        build(sharing: sharing, uploadedOnly: uploadedOnly, wholeCaptures: wholeCaptures, except: except, apply: false)
    }

    /// Does what `plan` describes and returns what went.
    @discardableResult
    static func freeUp(sharing: Bool, uploadedOnly: Bool, wholeCaptures: Bool, except: Set<String> = []) -> Plan {
        build(sharing: sharing, uploadedOnly: uploadedOnly, wholeCaptures: wholeCaptures, except: except, apply: true)
    }

    private static func build(sharing: Bool, uploadedOnly: Bool, wholeCaptures: Bool,
                              except: Set<String>, apply: Bool) -> Plan {
        var plan = Plan()
        let fm = FileManager.default
        let pages = DocumentStore.pagesInUse()
        plan.unreadableDocuments = pages.unreadableDocuments
        let folders = captureFolders()
        let newest = Set(folders.sorted { stamp($0) > stamp($1) }.prefix(keepNewestRaw).map { $0.lastPathComponent })
        for folder in folders {
            let name = folder.lastPathComponent
            if newest.contains(name) || except.contains(name) { continue }
            // A scan still being written has no capture.json yet: leave it.
            guard fm.fileExists(atPath: folder.appendingPathComponent(CaptureFormat.manifestFileName).path) else {
                continue
            }
            let uploaded = CaptureLibrary.isSettledOnS3(folder)
            let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            if wholeCaptures, uploaded, !pages.mayBePage(name) {
                let size = names.reduce(Int64(0)) { $0 + fileSize(folder.appendingPathComponent($1)) }
                plan.deleteCount += 1
                plan.deleteBytes += size
                if apply { try? fm.removeItem(at: folder) }
                continue
            }
            // A page not yet made still needs its frames.
            if pages.mayBePage(name), !names.contains("flattened.jpg") { continue }
            // So does one whose making was cut short.
            if Flattener.isUnfinished(folder) { continue }
            let keep = photosToKeep(in: folder, names: names)
            let raw = names.filter { isRaw($0, keeping: keep) }
            guard !raw.isEmpty else { continue }
            let size = raw.reduce(Int64(0)) { $0 + fileSize(folder.appendingPathComponent($1)) }
            if !uploaded, sharing || uploadedOnly {
                plan.waitingCount += 1
                plan.waitingBytes += size
                continue
            }
            plan.trimCount += 1
            plan.trimBytes += size
            if apply {
                // The marker as early as can be, so a scan half trimmed is not
                // flattened. On a full disk it can be made only once one file
                // has gone.
                let marker = folder.appendingPathComponent(trimmedMarker).path
                var marked = fm.createFile(atPath: marker, contents: nil)
                for file in raw {
                    try? fm.removeItem(at: folder.appendingPathComponent(file))
                    if !marked { marked = fm.createFile(atPath: marker, contents: nil) }
                }
            }
        }
        // tmp is cleaned at launch only: an upload may be using it now.
        return plan
    }

    static func isTrimmed(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(trimmedMarker).path)
    }

    /// Removes what earlier runs left under tmp: zips whose upload was cut
    /// short, exported files that were shared long ago. Only at launch, when
    /// nothing of ours is using them.
    @discardableResult
    static func cleanTemp() -> Int64 {
        let fm = FileManager.default
        var freed: Int64 = 0
        for folder in tempFolders() {
            freed += folderSize(folder)
            try? fm.removeItem(at: folder)
        }
        return freed
    }

    // MARK: Pieces

    /// "1.2 GB", "340 MB".
    static func text(_ bytes: Int64) -> String {
        let megabytes = Double(max(0, bytes)) / 1_048_576
        if megabytes >= 1000 { return String(format: "%.1f GB", megabytes / 1024) }
        if megabytes >= 10 { return String(format: "%.0f MB", megabytes) }
        return String(format: "%.1f MB", megabytes)
    }

    /// True for the files of a scan that a finished page does not need.
    static func isRaw(_ name: String, keeping photos: Set<String>) -> Bool {
        if name.hasPrefix("depth_") && name.hasSuffix(".bin") { return true }
        if name.hasPrefix("conf_") && name.hasSuffix(".bin") { return true }
        if name.hasPrefix("preview_") && name.hasSuffix(".jpg") { return true }
        if name.hasPrefix("image_") && name.hasSuffix(".jpg") { return !photos.contains(name) }
        return false
    }

    /// The photos that are never removed: the one the page was made from, as
    /// flatten.json names it. With no flatten.json: the one the scan marked
    /// as best, and the first, which is what the result screen falls back on.
    static func photosToKeep(in folder: URL, names: [String]) -> Set<String> {
        let photos = names.filter { $0.hasPrefix("image_") && $0.hasSuffix(".jpg") }.sorted()
        guard photos.count > 1 else { return Set(photos) }
        if let used = json(folder.appendingPathComponent("flatten.json"))?["stillFile"] as? String,
           photos.contains(used) {
            return [used]
        }
        var keep: Set<String> = [photos[0]]
        // Read loosely: capture.json's shape may be older or newer than this build's.
        let manifest = json(folder.appendingPathComponent(CaptureFormat.manifestFileName))
        let best = (manifest?["bestStillIndex"] as? Int)
            ?? ((manifest?["scan"] as? [String: Any])?["bestStillIndex"] as? Int)
        if let best {
            let name = CaptureFormat.imageFileName(best)
            if photos.contains(name) { keep.insert(name) }
        }
        return keep
    }

    private static func json(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func captureFolders() -> [URL] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: CaptureLibrary.capturesRoot,
                                                        includingPropertiesForKeys: [.isDirectoryKey],
                                                        options: [.skipsHiddenFiles]) else { return [] }
        return entries.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    private static func stamp(_ folder: URL) -> Date {
        (try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }

    /// Folders under tmp that only this app makes.
    private static func tempFolders() -> [URL] {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory
        return tempFolderNames.map { temp.appendingPathComponent($0, isDirectory: true) }
            .filter { fm.fileExists(atPath: $0.path) }
    }

    /// The names the exporters use. Kept here so that one place knows them.
    static let tempFolderNames = ["FlatScanExport", "FlatScanShare", "FlatScanPDF"]

    private static func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true else { return 0 }
        return Int64(values?.fileSize ?? 0)
    }

    private static func folderSize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let file as URL in walker { total += fileSize(file) }
        return total
    }
}
