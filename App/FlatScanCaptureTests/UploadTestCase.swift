// What the upload and storage tests share: a pretend server in the network's place, a
// pretend flattener that finishes a page when told to, and made-up captures with their raw
// files. The keys here are invented; no test can reach the network or a real key
// (UnitTestHost.swift).

import UIKit
import XCTest
@testable import FlatScanCapture

/// Takes what the app sends, as S3 would, and answers as it is told. Main thread, but for `receive`.
final class PretendServer {
    enum Reply {
        case ok
        case refused(Int, String)
        case broken(URLError.Code)
        /// No answer until `answer`.
        case hold
    }

    struct Request {
        var url: URL
        var headers: [String: String]
        var body: Data
        fileprivate var done: S3Uploader.Answer?
        /// The capture whose zip this is.
        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    static let accessKeyId = "PRETEND-KEY-ID"
    static let secretKey = "pretend/secret+key"
    let bucket = "pretend-" + UUID().uuidString.lowercased()
    private(set) var requests: [Request] = []
    /// For the next requests, in turn; those after them are taken.
    var replies: [Reply] = []

    var config: S3Config {
        S3Config(bucket: bucket, region: "us-east-1", accessKeyId: Self.accessKeyId, secretKey: Self.secretKey)
    }
    var names: [String] { requests.map(\.name) }

    func receive(_ request: URLRequest, _ body: S3Uploader.Body, _ done: @escaping S3Uploader.Answer) {
        guard let url = request.url, url.host?.hasPrefix(bucket) == true else {
            // An earlier test's.
            done(nil, nil, S3UploadError.badAddress)
            return
        }
        let bytes: Data
        switch body {
        case .file(let file): bytes = (try? Data(contentsOf: file)) ?? Data()
        case .data(let data): bytes = data
        }
        DispatchQueue.main.async {
            self.requests.append(Request(url: url, headers: request.allHTTPHeaderFields ?? [:], body: bytes, done: done))
            let reply = self.replies.isEmpty ? Reply.ok : self.replies.removeFirst()
            self.give(reply, to: self.requests.count - 1)
        }
    }

    /// Answers the oldest request still held, or the oldest of that capture.
    func answer(_ reply: Reply, _ name: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        guard let index = requests.firstIndex(where: { $0.done != nil && (name == nil || $0.name == name) }) else {
            XCTFail("nothing waits for an answer", file: file, line: line)
            return
        }
        give(reply, to: index)
    }

    private func give(_ reply: Reply, to index: Int) {
        guard let done = requests[index].done else { return }
        switch reply {
        case .hold:
            return
        case .ok:
            done(Data(), response(200, index), nil)
        case .refused(let status, let code):
            let body = "<Error><Code>\(code)</Code><Message>Refused</Message>"
                + "<AWSAccessKeyId>\(Self.accessKeyId)</AWSAccessKeyId></Error>"
            done(Data(body.utf8), response(status, index), nil)
        case .broken(let code):
            done(nil, nil, URLError(code))
        }
        requests[index].done = nil
    }

    private func response(_ status: Int, _ index: Int) -> HTTPURLResponse? {
        HTTPURLResponse(url: requests[index].url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
    }
}

class UploadTestCase: LibraryTestCase {
    private(set) var server: PretendServer!
    /// The captures the pretend flattener has been handed and not finished, oldest first.
    private(set) var beingMade: [(folder: URL, done: (Result<FlattenReport, Error>) -> Void)] = []

    /// Every app launched in the test: none goes away before its work is done.
    private var apps: [AppModel] = []

    /// What the app keeps in the simulator's own settings: put back as it was after each test.
    private static let settings = [TestSheets.Key.shareScans, "autoFreeUp", "deleteAfterUpload", "flattenAfterCapture",
                                   "copyDestinationBookmark", "currentDocument", "finePass", "scanMode", "autoStart"]
    private var before: [String: Any] = [:]

    override func setUpWithError() throws {
        try super.setUpWithError()
        for key in Self.settings {
            before[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        let server = PretendServer()
        self.server = server
        S3Uploader.pretendServer = S3Uploader.PretendServer(pause: 0.01) { server.receive($0, $1, $2) }
        S3Settings.pretendKeys = S3Settings.PretendKeys(builtIn: server.config)
        FlattenQueue.pretendFlattener = { [weak self] folder, _, done in self?.beingMade.append((folder, done)) }
        Storage.cleanTemp()
        share(true)
    }

    override func tearDownWithError() throws {
        S3Uploader.pretendServer = UnitTestHost.noServer
        S3Settings.pretendKeys = S3Settings.PretendKeys()
        FlattenQueue.pretendFlattener = nil
        beingMade = []
        apps = []
        for key in Self.settings {
            if let old = before[key] {
                UserDefaults.standard.set(old, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        for name in Storage.tempFolderNames { try? FileManager.default.removeItem(at: temporary(name)) }
        try super.tearDownWithError()
    }

    /// The person's yes or no to sharing scans.
    func share(_ yes: Bool) { UserDefaults.standard.set(yes, forKey: TestSheets.Key.shareScans) }

    func temporary(_ name: String) -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(name) }

    /// The app as it starts: it goes on with unfinished pages, then sends what S3 lacks.
    func launched() -> AppModel {
        let model = AppModel()
        apps.append(model)
        letRun(0.05)
        return model
    }

    /// The flattener ends its work on the capture: the page is there, or it failed.
    func finishFlattening(_ name: String, made: Bool, file: StaticString = #filePath, line: UInt = #line) {
        waitUntil("the flattener to be given \(name)", file: file, line: line) {
            beingMade.contains { $0.folder.lastPathComponent == name }
        }
        guard let at = beingMade.firstIndex(where: { $0.folder.lastPathComponent == name }) else { return }
        let job = beingMade.remove(at: at)
        job.done(made ? .success(FlattenReport(headline: "", verdict: "good", details: [], warnings: [], notes: [],
                                               stillFile: "image_0001.jpg"))
                      : .failure(FlattenerError.noStill))
    }

    // MARK: Captures with their raw files

    /// What goes once a page is made and sent, and what never goes of itself.
    static let raw: Set = ["depth_0000.bin", "depth_0001.bin", "conf_0000.bin", "preview_0000.jpg", "image_0000.jpg"]
    static let kept: Set = ["capture.json", "image_0001.jpg", "motion.bin"]
    static let results: Set = [FlattenFiles.flattened, FlattenFiles.plain, FlattenFiles.summary, TextFiles.ocr]

    /// A capture as the recorder writes it, `minutes` old; `made`: with its page, made from
    /// the second photo.
    @discardableResult
    func scan(_ name: String, minutes: Double = 0, made: Bool = true, sent: Bool = false) throws -> URL {
        let folder = DocumentStore.captureFolder(name)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var manifest = CaptureManifest(formatVersion: CaptureFormat.version, source: .arkit, label: nil, notes: "",
                                       createdAt: "2026-12-29T08:00:00Z", deviceModel: "none", systemVersion: "none",
                                       depthFrames: [], stills: [])
        manifest.depthEncoding = CaptureFormat.depthEncoding
        try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent(CaptureFormat.manifestFileName))
        for (index, file) in Self.raw.union(["image_0001.jpg", "motion.bin"]).sorted().enumerated() {
            // Bytes that tell the files apart.
            try Data((0..<(1000 + index)).map { UInt8(truncatingIfNeeded: $0 &* (index + 3)) })
                .write(to: folder.appendingPathComponent(file))
        }
        if made { try finishPage(folder) }
        try fm.setAttributes([.creationDate: Date().addingTimeInterval(-60 * minutes)], ofItemAtPath: folder.path)
        if sent { markSent(folder) }
        return folder
    }

    func finishPage(_ folder: URL, blockAtRight: Bool = false) throws {
        try makePage(in: folder, title: "Garden club notes",
                     summary: UIScreensSample.summaryJSON.replacingOccurrences(of: "image_0000.jpg", with: "image_0001.jpg"))
        if blockAtRight { try drawPage(in: folder, blockAtRight: true) }
        try Data(contentsOf: folder.appendingPathComponent(FlattenFiles.flattened))
            .write(to: folder.appendingPathComponent(FlattenFiles.plain))
    }

    func markSent(_ folder: URL) {
        CaptureLibrary.markUploaded(folder, fingerprint: CaptureLibrary.fingerprint(folder))
    }

    /// The six newest scans, which keep their raw files whatever else happens.
    @discardableResult
    func newestSix() throws -> [URL] {
        try (1...Storage.keepNewestRaw).map { try scan("new\($0)", minutes: Double($0) / 10, sent: true) }
    }

    /// The files in a folder, without the app's own marks.
    func files(_ folder: URL) -> Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") })
    }

    func assertWhole(_ folder: URL, made: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(files(folder), Self.raw.union(Self.kept).union(made ? Self.results : []),
                       folder.lastPathComponent, file: file, line: line)
        XCTAssertFalse(Storage.isTrimmed(folder), folder.lastPathComponent, file: file, line: line)
    }

    func assertTrimmed(_ folder: URL, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(files(folder), Self.kept.union(Self.results), folder.lastPathComponent, file: file, line: line)
        XCTAssertTrue(Storage.isTrimmed(folder), folder.lastPathComponent, file: file, line: line)
    }
}

// MARK: Opening a zip

/// The files in a zip and what they hold, read from its own table of contents: not by the
/// system's code that made it.
func unzipped(_ zip: Data, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Data] {
    let bytes = [UInt8](zip)
    func number(_ at: Int, _ count: Int) throws -> Int {
        guard at >= 0, at + count <= bytes.count else { throw ZipFault.cutShort }
        return (0..<count).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
    }
    // The end record: the last place its four letters stand.
    var end = bytes.count - 22
    while end >= 0, try number(end, 4) != 0x0605_4b50 { end -= 1 }
    guard end >= 0 else { throw ZipFault.noTable }
    var at = try number(end + 16, 4)
    var found: [String: Data] = [:]
    for _ in 0..<(try number(end + 10, 2)) {
        guard try number(at, 4) == 0x0201_4b50 else { throw ZipFault.noTable }
        let method = try number(at + 10, 2), packed = try number(at + 20, 4), size = try number(at + 24, 4)
        let nameLength = try number(at + 28, 2)
        let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
        let local = try number(at + 42, 4)
        let start = local + 30 + (try number(local + 26, 2)) + (try number(local + 28, 2))
        guard start + packed <= bytes.count else { throw ZipFault.cutShort }
        if !name.hasSuffix("/") {
            let part = Data(bytes[start..<(start + packed)])
            let whole = method == 0 || size == 0 ? part : try (part as NSData).decompressed(using: .zlib) as Data
            XCTAssertEqual(whole.count, size, name, file: file, line: line)
            XCTAssertNil(found[name], "\(name) twice", file: file, line: line)
            found[name] = whole
        }
        at += 46 + nameLength + (try number(at + 30, 2)) + (try number(at + 32, 2))
    }
    return found
}

enum ZipFault: Error {
    case cutShort
    case noTable
}
