// Zips a capture folder and copies the zip to a folder the user chose with
// the system folder picker (for example one in iCloud Drive). The choice is
// remembered as a bookmark in UserDefaults; no entitlement is involved.

import Foundation

struct CaptureExportOutcome {
    var zipName: String
    var byteCount: Int64
}

enum CaptureExportError: Error, LocalizedError {
    case zipNotProduced
    case notWritten

    var errorDescription: String? {
        switch self {
        case .zipNotProduced: return "the zip file could not be made"
        case .notWritten: return "the zip file could not be written to the folder"
        }
    }
}

/// What the stored bookmark resolved to at launch.
enum CopyDestinationState {
    case notSet
    case resolved(URL)
    /// A bookmark was stored but no longer resolves; it has been cleared.
    case lost
}

enum CaptureExporter {
    private static let bookmarkKey = "copyDestinationBookmark"
    private static let queue = DispatchQueue(label: "flatscan.capture.export", qos: .utility)

    // MARK: Destination bookmark

    /// Stores a bookmark for a folder that came from the folder picker.
    static func saveBookmark(for folder: URL) throws {
        let accessing = folder.startAccessingSecurityScopedResource()
        defer {
            if accessing { folder.stopAccessingSecurityScopedResource() }
        }
        let data = try folder.bookmarkData(options: [],
                                           includingResourceValuesForKeys: nil,
                                           relativeTo: nil)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    static func clearBookmark() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    /// Resolves the stored bookmark. A stale bookmark is renewed when that is
    /// possible; one that does not resolve is cleared.
    static func loadDestination() -> CopyDestinationState {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else {
            return .notSet
        }
        var stale = false
        let folder: URL
        do {
            folder = try URL(resolvingBookmarkData: data,
                             options: [],
                             relativeTo: nil,
                             bookmarkDataIsStale: &stale)
        } catch {
            clearBookmark()
            return .lost
        }
        if stale {
            // Keeps the old bookmark if a new one cannot be made.
            try? saveBookmark(for: folder)
        }
        return .resolved(folder)
    }

    // MARK: Zip

    /// Makes `<capture folder name>.zip` in `directory` and returns its URL.
    /// Blocks; call it off the main thread.
    static func makeZip(of captureFolder: URL, in directory: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent(captureFolder.lastPathComponent + ".zip")
        if fm.fileExists(atPath: target.path) {
            try fm.removeItem(at: target)
        }

        var coordinationError: NSError?
        var copyError: Error?
        var produced = false
        let coordinator = NSFileCoordinator(filePresenter: nil)
        // Reading a folder "for uploading" hands over a temporary zip of it,
        // which exists only until the block returns.
        coordinator.coordinate(readingItemAt: captureFolder,
                               options: [.forUploading],
                               error: &coordinationError) { zippedURL in
            do {
                try fm.copyItem(at: zippedURL, to: target)
                produced = true
            } catch {
                copyError = error
            }
        }
        if let coordinationError {
            throw coordinationError
        }
        if let copyError {
            throw copyError
        }
        guard produced else {
            throw CaptureExportError.zipNotProduced
        }
        return target
    }

    private static func fileSize(_ url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: Copy to the chosen folder

    /// Zips the capture and writes the zip into `destinationFolder`, replacing
    /// a file of the same name. `completion` runs on the main queue.
    static func copyZip(of captureFolder: URL,
                        to destinationFolder: URL,
                        completion: @escaping (Result<CaptureExportOutcome, Error>) -> Void) {
        queue.async {
            let result: Result<CaptureExportOutcome, Error>
            do {
                result = .success(try copyZipNow(of: captureFolder, to: destinationFolder))
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private static func copyZipNow(of captureFolder: URL,
                                   to destinationFolder: URL) throws -> CaptureExportOutcome {
        let fm = FileManager.default
        let accessing = destinationFolder.startAccessingSecurityScopedResource()
        defer {
            if accessing { destinationFolder.stopAccessingSecurityScopedResource() }
        }

        let workFolder = fm.temporaryDirectory
            .appendingPathComponent("FlatScanExport", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: workFolder) }
        let zipURL = try makeZip(of: captureFolder, in: workFolder)
        let byteCount = fileSize(zipURL)

        let destinationURL = destinationFolder.appendingPathComponent(zipURL.lastPathComponent)
        var coordinationError: NSError?
        var writeError: Error?
        var written = false
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: destinationURL,
                               options: .forReplacing,
                               error: &coordinationError) { writeURL in
            do {
                if fm.fileExists(atPath: writeURL.path) {
                    try fm.removeItem(at: writeURL)
                }
                try fm.copyItem(at: zipURL, to: writeURL)
                written = true
            } catch {
                writeError = error
            }
        }
        if let coordinationError {
            throw coordinationError
        }
        if let writeError {
            throw writeError
        }
        guard written else {
            throw CaptureExportError.notWritten
        }
        return CaptureExportOutcome(zipName: zipURL.lastPathComponent, byteCount: byteCount)
    }

    // MARK: Share

    /// Zips the capture into the temporary directory for the share sheet.
    /// Zips from earlier shares are removed first. `completion` runs on the
    /// main queue.
    static func makeShareZip(of captureFolder: URL,
                             completion: @escaping (Result<URL, Error>) -> Void) {
        queue.async {
            let fm = FileManager.default
            let shareFolder = fm.temporaryDirectory
                .appendingPathComponent("FlatScanShare", isDirectory: true)
            try? fm.removeItem(at: shareFolder)
            let result: Result<URL, Error>
            do {
                result = .success(try makeZip(of: captureFolder, in: shareFolder))
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
