// The app stopped in the middle of things, and opened again; and scans whose files are
// missing or damaged. A page is not lost, not doubled, and not shown as done when it is not.
//
// The flattener itself runs here, on small drawn photos and with the simulator's light
// settings (Flattener.flattenNow); a stand-in for it is used where only its answer matters.

import UIKit
import XCTest
@testable import FlatScanCapture

final class RecoveryTests: UploadTestCase {
    private var unfinishedMark: String { FlattenFiles.unfinished }

    private func pages(_ id: String) -> [DocumentPage] { openedAgain().document(id)?.pages ?? [] }

    /// The app's documents are those it finds with its own defaults: the document is there,
    /// whatever `openedAgain` was given.
    private func page(_ model: AppModel, _ capture: String,
                      file: StaticString = #filePath, line: UInt = #line) throws -> DocumentPage {
        let all = model.documents.documents.flatMap(\.pages).filter { $0.capture == capture }
        XCTAssertEqual(all.count, 1, "pages of \(capture)", file: file, line: line)
        return try XCTUnwrap(all.first, file: file, line: line)
    }

    // MARK: Stopped

    /// Stopped after the scan: its page is made at the next launch, once, in its place, and
    /// a launch after that finds nothing to do.
    func testStoppedAfterTheScan() throws {
        share(false)
        let captures = ["a", "b", "c"]
        try scan("a")
        try scan("b", made: false)
        try scan("c", made: false)
        let id = try scannedDocument(openedAgain(), captures)

        let first = launched()
        XCTAssertEqual(try page(first, "a").state, .done)
        XCTAssertEqual(try page(first, "a").verdict, "good")
        XCTAssertNotNil(try page(first, "a").mark)
        XCTAssertEqual(try page(first, "b").state, .waiting)
        waitUntil("the flattener") { beingMade.count == 1 }
        try finishPage(DocumentStore.captureFolder("b"))
        finishFlattening("b", made: true)
        waitUntil("the next") { beingMade.map(\.folder.lastPathComponent) == ["c"] }

        // Stopped again while c is made: b is not made again.
        beingMade.removeAll()
        let second = launched()
        XCTAssertEqual(beingMade.map(\.folder.lastPathComponent), ["c"])
        XCTAssertFalse(second.isBeingMade("b"))
        try finishPage(DocumentStore.captureFolder("c"))
        finishFlattening("c", made: true)
        XCTAssertEqual(pages(id).map(\.state), [.done, .done, .done])

        let third = launched()
        letRun(0.1)
        XCTAssertEqual(beingMade.count, 0)
        XCTAssertEqual(third.documents.document(id)?.pages.map(\.capture), captures)
        for capture in captures { assertWhole(DocumentStore.captureFolder(capture)) }
    }

    /// Stopped once the page was whole, before the document knew: it is done, with its mark,
    /// and is not made twice.
    func testStoppedBeforeTheDocumentKnew() throws {
        share(false)
        try scan("a")
        let id = try scannedDocument(openedAgain(), ["a"])
        XCTAssertEqual(pages(id).map(\.state), [.waiting])
        let model = launched()
        letRun(0.1)
        XCTAssertEqual(beingMade.count, 0)
        XCTAssertEqual(pages(id).map(\.state), [.done])
        XCTAssertEqual(pages(id).first?.verdict, "good")
        XCTAssertEqual(pages(id).first?.mark, Flattener.savedMark(in: DocumentStore.captureFolder("a"))?.mark)
        XCTAssertFalse(model.isBeingMade("a"))
    }

    /// Part of a page is no page: a picture without its numbers, one that does not open, or
    /// one whose making did not get to its end, whether it was the first or "Process again".
    func testPartOfAPageIsNotShownAsDone() throws {
        share(false)
        let names = ["whole", "no-numbers", "cut-short", "empty", "stopped", "again"]
        let folders = try names.enumerated().map { try scan($1, minutes: Double($0)) }
        let session = openedAgain()
        let id = try scannedDocument(session, names)
        finishMaking(session, "again")
        let fm = FileManager.default
        try fm.removeItem(at: folders[1].appendingPathComponent(FlattenFiles.summary))
        try Data([0xFF, 0xD8, 0xFF, 0xE0, 0]).write(to: folders[2].appendingPathComponent(FlattenFiles.flattened))
        try Data().write(to: folders[3].appendingPathComponent(FlattenFiles.flattened))
        for folder in folders[4...5] {
            XCTAssertTrue(fm.createFile(atPath: folder.appendingPathComponent(unfinishedMark).path, contents: nil))
        }

        _ = launched()
        let found = pages(id)
        XCTAssertEqual(found.map(\.capture), names)
        XCTAssertEqual(found.map(\.state), [.done] + Array(repeating: .waiting, count: 5))
        XCTAssertEqual(found.map(\.verdict), ["good", nil, nil, nil, nil, nil])
        for name in names.dropFirst() { finishFlattening(name, made: true) }
        XCTAssertEqual(beingMade.count, 0, "one was made twice")
        XCTAssertEqual(pages(id).map(\.state), Array(repeating: .done, count: 6))
    }

    /// "Process again" on a book, stopped after its two old pages were taken away: the
    /// spread is made once more, and is two pages again.
    func testStoppedWhileABookIsMadeAgain() throws {
        share(false)
        let book = try scan("book")
        try scan("after")
        try Data(UIScreensSample.spreadSummaryJSON.utf8).write(to: book.appendingPathComponent(FlattenFiles.summary))
        func cut() throws {
            for half in 0..<2 { try makePage(in: SpreadFiles.pageFolder(book, page: half)) }
        }
        try cut()
        let session = openedAgain()
        let id = try scannedDocument(session, ["book", "after"])
        finishMaking(session, "book")
        finishMaking(session, "after")
        XCTAssertEqual(pages(id).map(\.spreadPage), [0, 1, nil])

        SpreadFiles.removePages(book)
        XCTAssertTrue(FileManager.default.createFile(atPath: book.appendingPathComponent(unfinishedMark).path, contents: nil))
        _ = launched()
        XCTAssertEqual(pages(id).map(\.state), [.waiting, .waiting, .done])
        try cut()
        try FileManager.default.removeItem(at: book.appendingPathComponent(unfinishedMark))
        finishFlattening("book", made: true)
        XCTAssertEqual(beingMade.count, 0, "the book was made twice")
        XCTAssertEqual(pages(id).map(\.spreadPage), [0, 1, nil])
        XCTAssertEqual(pages(id).map(\.state), [.done, .done, .done])
    }

    /// The scan itself is gone, or never got its capture.json: that is said of the page. A
    /// page that cannot be made again but is there stays.
    func testAScanThatIsGoneIsSaid() throws {
        share(false)
        let fm = FileManager.default
        for name in ["gone", "no-manifest"] { try scan(name, made: false) }
        for name in ["kept", "trimmed"] { try scan(name) }
        let id = try scannedDocument(openedAgain(), ["gone", "no-manifest", "kept", "trimmed"])
        try fm.removeItem(at: DocumentStore.captureFolder("gone"))
        for name in ["no-manifest", "kept"] {
            try fm.removeItem(at: DocumentStore.captureFolder(name).appendingPathComponent(CaptureFormat.manifestFileName))
        }
        let trimmed = DocumentStore.captureFolder("trimmed")
        XCTAssertTrue(fm.createFile(atPath: trimmed.appendingPathComponent(".raw-trimmed").path, contents: nil))
        try fm.removeItem(at: trimmed.appendingPathComponent(FlattenFiles.summary))
        _ = launched()
        letRun(0.1)
        XCTAssertEqual(beingMade.count, 0)
        XCTAssertEqual(pages(id).map(\.state), [.failed, .failed, .done, .done])
        XCTAssertEqual(pages(id)[0].flag.level, .poor)
    }

    /// The frames of a page whose making was cut short are still needed.
    func testFreeingSpaceSparesAnUnfinishedPage() throws {
        try newestSix()
        let folder = try scan("a", minutes: 60, sent: true)
        let mark = folder.appendingPathComponent(unfinishedMark)
        _ = try scannedDocument(openedAgain(), ["a"])
        XCTAssertTrue(FileManager.default.createFile(atPath: mark.path, contents: nil))
        XCTAssertEqual(Storage.freeUp(sharing: false, uploadedOnly: false, wholeCaptures: true).trimCount, 0)
        assertWhole(folder)
        try FileManager.default.removeItem(at: mark)
        XCTAssertEqual(Storage.freeUp(sharing: false, uploadedOnly: false, wholeCaptures: true).trimCount, 1)
    }

    // MARK: The flattener itself

    /// A real run, on a drawn sheet. While it writes, the folder is copied: that is what a
    /// stopped app leaves, and a new launch makes it again. At its end the page is whole.
    func testARunStoppedWhileWriting() throws {
        let folder = try drawnScan("a")
        let left = DocumentStore.captureFolder("left")
        var answer: Result<FlattenReport, Error>?
        var stages: [String] = []
        Flattener.run(captureFolder: folder, progress: { stage in
            stages.append(stage)
            if stage == "reading the text" { try? FileManager.default.copyItem(at: folder, to: left) }
        }, completion: { answer = $0 })
        waitUntil("the page", seconds: 200) { answer != nil }
        _ = try XCTUnwrap(answer).get()
        XCTAssertTrue(Flattener.hasWholeResult(in: folder), "\(files(folder)), \(stages)")
        XCTAssertFalse(Flattener.isUnfinished(folder))

        XCTAssertTrue(FileManager.default.fileExists(atPath: left.appendingPathComponent(FlattenFiles.flattened).path),
                      "\(files(left)), \(stages)")
        XCTAssertTrue(Flattener.isUnfinished(left), "nothing says that the page is part made")
        let id = try scannedDocument(openedAgain(), ["a", "left"])
        XCTAssertEqual(openedAgain().resume().map(\.lastPathComponent), ["left"])
        XCTAssertEqual(pages(id).map(\.state), [.done, .waiting])
    }

    /// Files missing, empty, cut short or not what they should be, and numbers that are no
    /// numbers: each is a said failure, and no page is left that looks made.
    func testBadScansFailAndSayWhy() throws {
        func text(_ folder: URL, _ change: (String) -> String) throws {
            let url = folder.appendingPathComponent(CaptureFormat.manifestFileName)
            let old = try String(contentsOf: url, encoding: .utf8)
            let new = change(old)
            XCTAssertNotEqual(old, new)
            try Data(new.utf8).write(to: url)
        }
        func cut(_ folder: URL, _ name: String, to share: Double) throws {
            let url = folder.appendingPathComponent(name)
            let data = try Data(contentsOf: url)
            try data.prefix(Int(Double(data.count) * share)).write(to: url)
        }
        let photo = "image_0000.jpg", depth = "depth_0000.bin", manifest = CaptureFormat.manifestFileName
        let remove = { (folder: URL, name: String) in
            try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        let cases: [(String, String, (URL) throws -> Void)] = [
            ("no photo file", "could not read \(photo)", { try remove($0, photo) }),
            ("empty photo", "could not read \(photo)", { try cut($0, photo, to: 0) }),
            ("photo cut short", "could not read \(photo)", { try cut($0, photo, to: 0.6) }),
            ("photo without its last bytes", "could not read \(photo)", { try cut($0, photo, to: 0.995) }),
            ("no photo at all", "the capture has no photo", { _ in }),
            ("photo with bad numbers", "scan the page again", { _ in }),
            ("no depth file", "cannot read", { try remove($0, depth) }),
            ("empty depth", "expected", { try cut($0, depth, to: 0) }),
            ("depth cut short", "expected", { try cut($0, depth, to: 0.5) }),
            ("no depth at all", "no depth readings", { _ in }),
            ("depth that read nothing", "", { folder in
                let url = folder.appendingPathComponent(depth)
                try Data(count: try Data(contentsOf: url).count).write(to: url)
            }),
            ("no capture.json", "capture.json not found", { try remove($0, manifest) }),
            ("capture.json cut short", "capture.json", { try cut($0, manifest, to: 0.5) }),
            ("empty capture.json", "capture.json", { try cut($0, manifest, to: 0) }),
        ]
        for (name, words, spoil) in cases {
            let folder = try drawnScan(name, stills: name == "no photo at all" ? 0 : 1,
                                       depths: name == "no depth at all" ? 0 : 1,
                                       focal: name == "photo with bad numbers" ? .nan : 700)
            try spoil(folder)
            var answers: [Result<FlattenReport, Error>] = []
            Flattener.run(captureFolder: folder, progress: { _ in }, completion: { answers.append($0) })
            waitUntil(name, seconds: 60) { !answers.isEmpty }
            letRun(0.05)
            XCTAssertEqual(answers.count, 1, name)
            guard case .failure(let error) = answers[0] else {
                XCTFail("\(name): a page was made")
                continue
            }
            XCTAssertFalse(error.localizedDescription.isEmpty, name)
            if !words.isEmpty {
                XCTAssertTrue(error.localizedDescription.contains(words), "\(name): \(error.localizedDescription)")
            }
            XCTAssertFalse(Flattener.hasResult(in: folder), name)
        }
    }

    // MARK: After a failure

    /// A page that could not be made is marked so, and stays so at the next launch. It can
    /// be processed again, or scanned again in the same place.
    func testAFailedPageCanBeMadeOrScannedAgain() throws {
        share(false)
        for name in ["a", "b", "c"] { try scan(name, made: false) }
        let id = try scannedDocument(openedAgain(), ["a", "b", "c"])
        let model = launched()
        for name in ["a", "b", "c"] { finishFlattening(name, made: false) }
        XCTAssertTrue(model.flattenStatusIsError)
        XCTAssertTrue(model.flattenStatus?.contains("the capture has no photo") == true, model.flattenStatus ?? "")
        XCTAssertEqual(pages(id).map(\.state), [.failed, .failed, .failed])
        XCTAssertEqual(pages(id).map(\.flag.level), [.poor, .poor, .poor])

        let again = launched()
        letRun(0.1)
        XCTAssertEqual(beingMade.count, 0, "a page that failed is tried at every launch")
        let first = DocumentStore.captureFolder("a")
        again.flatten(captureFolder: first, copyAfter: false)
        try finishPage(first)
        finishFlattening("a", made: true)
        XCTAssertEqual(pages(id).map(\.state), [.done, .failed, .failed])

        again.documents.rescanTarget = try target(again.documents, id, "b")
        try scan("b2", made: false)
        _ = again.documents.addPage(capture: "b2", timeLimit: false)
        XCTAssertEqual(pages(id).map(\.capture), ["a", "b2", "c"])
        XCTAssertEqual(pages(id).map(\.state), [.done, .waiting, .failed])
        again.flatten(captureFolder: DocumentStore.captureFolder("b2"), copyAfter: false)
        try finishPage(DocumentStore.captureFolder("b2"))
        finishFlattening("b2", made: true)
        XCTAssertEqual(pages(id).map(\.state), [.done, .done, .failed])
        // The scan it replaced is not thrown away.
        XCTAssertTrue(FileManager.default.fileExists(atPath: DocumentStore.captureFolder("b").path))
    }

    // MARK: Writing a scan

    /// The phone fills up, or the folder cannot be written: the writer counts what it lost
    /// and does not name files that are not there.
    func testAScanThatCannotBeWritten() throws {
        let writer = try CaptureWriter(root: CaptureLibrary.capturesRoot, source: .arkit, label: nil, notes: "",
                                       deviceModel: "none", systemVersion: "none", settings: nil)
        writer.addDepthFrame(Self.depthFrame(), depth: Self.depth(0.35), confidence: nil, preview: nil)
        writer.addStill(Self.still(focal: 700)) { nil }
        writer.addStill(Self.still(focal: 700)) {
            // From here on nothing can be written.
            try? FileManager.default.removeItem(at: writer.folderURL)
            return Data([1])
        }
        writer.addDepthFrame(Self.depthFrame(), depth: Self.depth(0.35), confidence: nil, preview: nil)
        var ended: CaptureResult?
        writer.finish { result in DispatchQueue.main.async { ended = result } }
        waitUntil("the writer") { ended != nil }
        let result = try XCTUnwrap(ended)
        XCTAssertEqual(result.depthFrameCount, 1)
        XCTAssertEqual(result.stillCount, 0)
        XCTAssertEqual(result.writeFailures, 2)
        XCTAssertNotNil(result.error)
        XCTAssertFalse(result.outOfSpace)
        XCTAssertEqual(result.warnings.count, 3, "\(result.warnings)")
    }

    func testAFullPhoneIsKnownAsSuch() {
        func fault(_ domain: String, _ code: Int, under: Error? = nil) -> NSError {
            NSError(domain: domain, code: code, userInfo: under.map { [NSUnderlyingErrorKey: $0] } ?? [:])
        }
        let full = fault(NSPOSIXErrorDomain, Int(ENOSPC))
        XCTAssertTrue(Storage.isOutOfSpace(full))
        XCTAssertTrue(Storage.isOutOfSpace(fault(NSPOSIXErrorDomain, Int(EDQUOT))))
        XCTAssertTrue(Storage.isOutOfSpace(fault(NSCocoaErrorDomain, NSFileWriteOutOfSpaceError)))
        XCTAssertTrue(Storage.isOutOfSpace(fault(NSCocoaErrorDomain, NSFileWriteUnknownError, under: full)))
        XCTAssertFalse(Storage.isOutOfSpace(fault(NSCocoaErrorDomain, NSFileWriteNoPermissionError)))
        XCTAssertFalse(Storage.isOutOfSpace(fault(NSPOSIXErrorDomain, Int(EACCES))))
    }

    /// The recorder asks this of every photo and depth reading before it keeps one (0.19).
    func testBadCameraNumbersAreRefused() {
        let good: [Double] = [700, 0, 400, 0, 700, 300, 0, 0, 1]
        let still: [Double] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
        func reason(_ at: Int? = nil, _ value: Double = 0, pose: [Double]? = nil) -> String? {
            var numbers = good
            if let at { numbers[at] = value }
            return CaptureFormat.unusableCameraReason(intrinsics: numbers, cameraToWorld: pose)
        }
        XCTAssertNil(reason())
        XCTAssertNil(reason(pose: still))
        XCTAssertEqual(reason(0, .nan), "its calibration is not all numbers")
        XCTAssertEqual(reason(5, .infinity), "its calibration is not all numbers")
        XCTAssertEqual(reason(4, 0), "its focal length is not positive")
        XCTAssertEqual(reason(0, -700), "its focal length is not positive")
        XCTAssertEqual(reason(pose: Array(repeating: .nan, count: 16)), "its pose is not all numbers")
        XCTAssertNotNil(CaptureFormat.unusableCameraReason(intrinsics: [], cameraToWorld: nil))
    }

    // MARK: A drawn scan the flattener can use

    private static let photoSize = CGSize(width: 800, height: 600)
    private static let depthSize = (width: 64, height: 48)

    private static func lens(_ focal: Double) -> [Double] { [focal, 0, 400, 0, focal, 300, 0, 0, 1] }
    private static let pose: [Double] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]

    private static func depthFrame() -> DepthFrameRecord {
        DepthFrameRecord(index: 0, timestamp: 1, depthWidth: depthSize.width, depthHeight: depthSize.height,
                         intrinsics: lens(700), intrinsicsReferenceWidth: 800, intrinsicsReferenceHeight: 600,
                         cameraToWorld: pose, trackingState: "normal")
    }

    private static func still(focal: Double) -> StillRecord {
        StillRecord(index: 0, timestamp: 1, imageWidth: 800, imageHeight: 600, intrinsics: lens(focal),
                    intrinsicsReferenceWidth: 800, intrinsicsReferenceHeight: 600, cameraToWorld: pose)
    }

    private static func depth(_ meters: Float) -> Data {
        [Float](repeating: meters, count: depthSize.width * depthSize.height).withUnsafeBytes { Data($0) }
    }

    /// A pale sheet with dark lines on a dark table, 35 cm away, as the recorder writes it.
    private func drawnScan(_ name: String, stills: Int = 1, depths: Int = 1, focal: Double = 700) throws -> URL {
        let writer = try CaptureWriter(root: CaptureLibrary.capturesRoot, source: .arkit, label: nil, notes: "",
                                       deviceModel: "none", systemVersion: "none", settings: nil)
        if depths > 0 { writer.addDepthFrame(Self.depthFrame(), depth: Self.depth(0.35), confidence: nil, preview: nil) }
        if stills > 0 {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            format.preferredRange = .standard
            let jpeg = UIGraphicsImageRenderer(size: Self.photoSize, format: format).image { context in
                UIColor(white: 0.2, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: Self.photoSize))
                UIColor(white: 0.96, alpha: 1).setFill()
                context.fill(CGRect(x: 140, y: 90, width: 520, height: 390))
                UIColor(white: 0.15, alpha: 1).setFill()
                for line in 0..<9 {
                    context.fill(CGRect(x: 190, y: 140 + line * 32, width: 410 - (line % 3) * 60, height: 8))
                }
            }.jpegData(compressionQuality: 0.9)
            writer.addStill(Self.still(focal: focal)) { jpeg }
        }
        var ended: CaptureResult?
        writer.finish { result in DispatchQueue.main.async { ended = result } }
        waitUntil("the writer") { ended != nil }
        let result = try XCTUnwrap(ended)
        XCTAssertNil(result.error)
        XCTAssertEqual(result.warnings, [])
        let folder = DocumentStore.captureFolder(name)
        try FileManager.default.moveItem(at: result.folderURL, to: folder)
        return folder
    }
}
