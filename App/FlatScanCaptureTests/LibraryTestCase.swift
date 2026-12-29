// What the app's unit tests share: a library in a temporary folder of each
// test's own, made-up captures to put in it, and waits for what the app does
// off the main thread. Every page here is drawn and every word invented.

import UIKit
import XCTest
@testable import FlatScanCapture

class LibraryTestCase: XCTestCase {
    private(set) var defaults: UserDefaults!
    private var suite = ""

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        // Without its host, the app itself would be running on the simulator's library.
        XCTAssertTrue(UnitTestHost.isAsked, "the tests must run in the empty host, not in the app")
        let own = UnitTestHost.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        // Left set after the test: work still under way then must not find the real library.
        AppFolders.testFolder = own
        CaptureLibrary.ensureRoot()
        suite = "FlatScanUnitTests-" + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        if let own = AppFolders.testFolder { try? FileManager.default.removeItem(at: own) }
        try super.tearDownWithError()
    }

    // MARK: Documents

    /// The documents as the app finds them: read from disk, as after a relaunch.
    func openedAgain() -> DocumentSession { DocumentSession(defaults: defaults) }

    /// A new document of these captures, scanned in order, none made yet.
    func scannedDocument(_ session: DocumentSession, _ captures: [String]) throws -> String {
        session.finish()
        for capture in captures { _ = session.addPage(capture: capture, timeLimit: false) }
        return try XCTUnwrap(session.currentID)
    }

    func target(_ session: DocumentSession, _ id: String, _ capture: String,
                file: StaticString = #filePath, line: UInt = #line) throws -> PageTarget {
        let page = try XCTUnwrap(session.document(id)?.pages.first { $0.capture == capture }, file: file, line: line)
        return PageTarget(documentID: id, pageID: page.id)
    }

    /// The document's captures in order, on screen and as saved: they must agree.
    func assertPages(_ session: DocumentSession, _ id: String, _ captures: [String],
                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(session.document(id)?.pages.map(\.capture), captures, "on screen", file: file, line: line)
        XCTAssertEqual(openedAgain().document(id)?.pages.map(\.capture), captures, "after opening again",
                       file: file, line: line)
    }

    /// Writes a manifest as it stands: one an older version, or a newer, would have left.
    func writeManifest(_ json: String, id: String) throws {
        let folder = DocumentStore.folder(for: id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: folder.appendingPathComponent(DocumentStore.manifestName))
    }

    // MARK: Captures

    /// A capture folder. `made`: with its flattened picture, its numbers and, given a
    /// `title`, its text, as the flattener leaves them.
    @discardableResult
    func makeCapture(_ name: String, made: Bool = true, title: String? = nil) throws -> URL {
        let folder = DocumentStore.captureFolder(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent(CaptureFormat.manifestFileName))
        if made { try makePage(in: folder, title: title) }
        return folder
    }

    /// The files of a page that has been made.
    func makePage(in folder: URL, title: String? = nil, summary: String = UIScreensSample.summaryJSON) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try drawPage(in: folder, blockAtRight: false)
        try Data(summary.utf8).write(to: folder.appendingPathComponent(FlattenFiles.summary))
        guard let title else { return }
        let lines = [title, "The quick brown fox jumps over the lazy dog."].enumerated().map { index, text in
            TextLine(text: text, confidence: 1,
                     box: TextBox(x: 0.1, y: 0.1 + Double(index) * 0.1, width: 0.5, height: 0.03), pass: 0, corners: nil)
        }
        let totals = TextTotals(source: FlattenFiles.flattened, lines: 2, words: 11, characters: 60,
                                meanConfidence: 1, lowConfidence: 1, seconds: 0.1, turnsClockwise: 0)
        let reading = TextReading(revision: 3, totals: totals, others: [], lines: lines)
        try JSONEncoder().encode(reading).write(to: folder.appendingPathComponent(TextFiles.ocr))
    }

    /// The page's picture: cream paper, taller than wide, with a black block in one top corner.
    func drawPage(in folder: URL, blockAtRight: Bool) throws {
        let size = CGSize(width: 120, height: 160)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.98, green: 0.86, blue: 0.62, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            context.fill(CGRect(x: blockAtRight ? 80 : 0, y: 0, width: 40, height: 40))
        }
        let data = try XCTUnwrap(picture.jpegData(compressionQuality: 0.95))
        try data.write(to: folder.appendingPathComponent(FlattenFiles.flattened), options: .atomic)
    }

    /// Whether the picture is dark at a place given in fractions from its top left.
    func isDark(_ image: UIImage?, x: Double, y: Double,
                file: StaticString = #filePath, line: UInt = #line) throws -> Bool {
        let picture = try XCTUnwrap(image?.cgImage, file: file, line: line)
        let width = picture.width, height = picture.height
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let column = Int(x * Double(width)), row = Int(y * Double(height))
        return pixels[row * context.bytesPerRow + column] < 100
    }

    func savedPicture(_ folder: URL) -> UIImage? {
        UIImage(contentsOfFile: folder.appendingPathComponent(FlattenFiles.flattened).path)
    }

    // MARK: Waiting

    /// Runs the main queue until `done`, and fails if that takes too long. It returns as soon as
    /// `done`, so the limit costs nothing when all is well: 60 s, since a slow hosted Mac ran the
    /// suite four times slower than usual and a 20 s wait for a thumbnail ran out (29 December).
    func waitUntil(_ what: String, seconds: TimeInterval = 60,
                   file: StaticString = #filePath, line: UInt = #line, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end {
                XCTFail("waited \(Int(seconds)) s for \(what)", file: file, line: line)
                return
            }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }

    /// Lets the main queue run for a while, for what should not happen to have its chance.
    func letRun(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }

    /// Tells the session a capture was flattened, and waits for the page's thumbnail
    /// and name, which are worked out off the main thread.
    func finishMaking(_ session: DocumentSession, _ capture: String, verdict: String = "good", mark: String = "fine",
                      file: StaticString = #filePath, line: UInt = #line) {
        let before = session.thumbGeneration
        session.pageFlattened(capture: capture, verdict: verdict, succeeded: true, mark: mark)
        waitUntil("the thumbnail of \(capture)", file: file, line: line) { session.thumbGeneration > before }
    }
}
