// Where captures live on disk, and the list shown in the UI.

import Foundation

struct CaptureInfo: Identifiable, Hashable {
    var name: String
    var url: URL
    var depthFrameCount: Int?
    var stillCount: Int?
    var notes: String
    /// False when the folder has no readable capture.json (interrupted capture).
    var complete: Bool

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
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Captures", isDirectory: true)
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
               let manifest = try? JSONDecoder().decode(CaptureManifest.self, from: data) {
                info.depthFrameCount = manifest.depthFrames.count
                info.stillCount = manifest.stills.count
                info.notes = manifest.notes
                info.complete = true
            }
            dated.append((values.creationDate ?? .distantPast, info))
        }
        return dated.sorted { $0.0 > $1.0 }.map { $0.1 }
    }

    static func delete(_ info: CaptureInfo) {
        try? FileManager.default.removeItem(at: info.url)
    }
}
