// The system folders the app keeps its things in, asked for in one place so that
// the unit tests (App/FlatScanCaptureTests) can put the whole library in a folder
// of their own. In the app they are always the system's.

import Foundation

enum AppFolders {
    #if DEBUG
    /// Set by the unit tests' host and by each test. Never by the app.
    static var testFolder: URL?
    #endif

    /// `Documents`: the captures. Shown in the Files app.
    static var documents: URL { folder(.documentDirectory, named: "Documents") }
    /// `Library/Application Support`: the documents' manifests and thumbnails.
    static var support: URL { folder(.applicationSupportDirectory, named: "Support") }
    /// `Library/Caches`: what can be made again.
    static var caches: URL { folder(.cachesDirectory, named: "Caches") }

    private static func folder(_ system: FileManager.SearchPathDirectory, named name: String) -> URL {
        #if DEBUG
        if let testFolder { return testFolder.appendingPathComponent(name, isDirectory: true) }
        #endif
        return FileManager.default.urls(for: system, in: .userDomainMask)[0]
    }
}
