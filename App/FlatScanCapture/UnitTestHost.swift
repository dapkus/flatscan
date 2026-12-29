// What runs in place of the app while the unit tests (App/FlatScanCaptureTests)
// use it as their host: an empty screen. The app's own start would read the
// library, go on with unfinished pages and send waiting scans, under the tests
// and on whatever library the simulator holds. Debug builds for the simulator only.

#if DEBUG && targetEnvironment(simulator)
import SwiftUI

struct UnitTestHost: App {
    /// XCTest started this process to run a test bundle inside it. (The UI tests
    /// run in a process of their own: the app they start is the app.)
    nonisolated static var isAsked: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil
    }

    /// Where the tests keep everything, each in a folder of its own.
    nonisolated static let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("FlatScanUnitTests", isDirectory: true)

    init() {
        // Before any test runs, so that nothing can reach the real library.
        try? FileManager.default.removeItem(at: Self.folder)
        AppFolders.testFolder = Self.folder.appendingPathComponent("host", isDirectory: true)
        // Nor any real key, nor the network.
        S3Settings.pretendKeys = S3Settings.PretendKeys()
        S3Uploader.pretendServer = Self.noServer
    }

    /// Refuses everything, for good.
    nonisolated static var noServer: S3Uploader.PretendServer {
        S3Uploader.PretendServer(pause: 0) { _, _, answer in answer(nil, nil, S3UploadError.badAddress) }
    }

    var body: some Scene {
        WindowGroup { Color.clear }
    }
}
#endif
