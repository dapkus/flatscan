// Zips a capture folder and copies the zip to a folder the user chose with
// the system folder picker (for example one in iCloud Drive). The choice is
// remembered as a bookmark in UserDefaults; no entitlement is involved.
// The same zip can also be uploaded to S3; see S3Uploader.swift.

import Foundation

struct CaptureExportOutcome {
    var zipName: String
    var byteCount: Int64
    /// The capture's result files as they stood just before zipping
    /// (CaptureLibrary.fingerprint): what the uploaded mark records.
    var fingerprint = ""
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

    // MARK: Copy to the chosen folder, upload to S3

    /// Zips the capture and writes the zip into `destinationFolder`, replacing
    /// a file of the same name. `completion` runs on the main queue.
    static func copyZip(of captureFolder: URL,
                        to destinationFolder: URL,
                        completion: @escaping (Result<CaptureExportOutcome, Error>) -> Void) {
        deliverZip(of: captureFolder, copyTo: destinationFolder, uploadTo: nil,
                   copied: completion, uploaded: { _ in })
    }

    /// Zips the capture once, then writes the zip into `destinationFolder`
    /// and uploads it to S3 as `captures/<zip name>`, each only if given.
    /// `copied` and `uploaded` run on the main queue, each only if its
    /// destination was given. The two do not depend on each other.
    static func deliverZip(of captureFolder: URL,
                           copyTo destinationFolder: URL?,
                           uploadTo s3: S3Config?,
                           copied: @escaping (Result<CaptureExportOutcome, Error>) -> Void,
                           uploadRetrying: ((Int) -> Void)? = nil,
                           uploaded: @escaping (Result<CaptureExportOutcome, Error>) -> Void) {
        queue.async {
            let fm = FileManager.default
            let workFolder = fm.temporaryDirectory
                .appendingPathComponent("FlatScanExport", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            // Taken before the zip: a file changed while zipping then reads as
            // newer than what was sent, and is sent again later.
            let fingerprint = CaptureLibrary.fingerprint(captureFolder)
            let zipURL: URL
            do {
                zipURL = try makeZip(of: captureFolder, in: workFolder)
            } catch {
                try? fm.removeItem(at: workFolder)
                DispatchQueue.main.async {
                    if destinationFolder != nil { copied(.failure(error)) }
                    if s3 != nil { uploaded(.failure(error)) }
                }
                return
            }
            let outcome = CaptureExportOutcome(zipName: zipURL.lastPathComponent,
                                               byteCount: fileSize(zipURL), fingerprint: fingerprint)

            if let destinationFolder {
                let result: Result<CaptureExportOutcome, Error>
                do {
                    try write(zipURL, into: destinationFolder)
                    result = .success(outcome)
                } catch {
                    result = .failure(error)
                }
                DispatchQueue.main.async { copied(result) }
            }

            guard let s3 else {
                try? fm.removeItem(at: workFolder)
                return
            }
            // The zip has to stay until the upload ends.
            S3Uploader.upload(file: zipURL,
                              key: "captures/" + outcome.zipName,
                              contentType: "application/zip",
                              config: s3,
                              retrying: uploadRetrying) { error in
                try? fm.removeItem(at: workFolder)
                if let error {
                    uploaded(.failure(error))
                } else {
                    uploaded(.success(outcome))
                }
            }
        }
    }

    /// Writes the zip into the chosen folder, replacing a file of the same name.
    private static func write(_ zipURL: URL, into destinationFolder: URL) throws {
        let fm = FileManager.default
        let accessing = destinationFolder.startAccessingSecurityScopedResource()
        defer {
            if accessing { destinationFolder.stopAccessingSecurityScopedResource() }
        }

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
