// Freeing space on the phone: what goes, what stays, and what waits for S3 to have it.

import XCTest
@testable import FlatScanCapture

final class StorageTests: UploadTestCase {
    /// By hand, as "Free up space" does it, or the careful kind that runs after each upload.
    private func byHand(sharing: Bool = true, apply: Bool = true, except: Set<String> = []) -> Storage.Plan {
        apply ? Storage.freeUp(sharing: sharing, uploadedOnly: false, wholeCaptures: true, except: except)
              : Storage.plan(sharing: sharing, uploadedOnly: false, wholeCaptures: true, except: except)
    }

    private func bytes(_ folder: URL, _ names: Set<String>) throws -> Int64 {
        try names.reduce(0) { try $0 + Int64(Data(contentsOf: folder.appendingPathComponent($1)).count) }
    }

    private func isThere(_ folder: URL) -> Bool { FileManager.default.fileExists(atPath: folder.path) }

    // MARK: The rules

    func testWhatGoesAndWhatStays() throws {
        let newest = try newestSix()
        let page = try scan("page", minutes: 10, sent: true)
        let unmade = try scan("unmade", minutes: 11, made: false, sent: true)
        let loose = try scan("loose", minutes: 12, sent: true)
        let unsent = try scan("unsent", minutes: 13)
        let writing = try scan("writing", minutes: 14, made: false, sent: true)
        try FileManager.default.removeItem(at: writing.appendingPathComponent(CaptureFormat.manifestFileName))
        let session = openedAgain()
        _ = try scannedDocument(session, ["page", "unmade"])

        let plan = byHand(apply: false)
        XCTAssertEqual(plan.trimCount, 1)
        XCTAssertEqual(plan.trimBytes, try bytes(page, Self.raw))
        XCTAssertEqual(plan.deleteCount, 1)
        XCTAssertGreaterThanOrEqual(plan.deleteBytes, try bytes(loose, files(loose)))
        XCTAssertEqual(plan.waitingCount, 1)
        XCTAssertEqual(plan.waitingBytes, try bytes(unsent, Self.raw))
        XCTAssertEqual(plan.unreadableDocuments, 0)
        // Looking at it takes nothing.
        assertWhole(page)
        assertWhole(loose)

        XCTAssertEqual(byHand(), plan)
        // The page keeps its pictures, its text and the photo it was made from.
        assertTrimmed(page)
        XCTAssertFalse(isThere(loose))
        assertWhole(unsent)
        // A page not made needs its frames; a scan being written is let be.
        assertWhole(unmade, made: false)
        XCTAssertEqual(files(writing), Self.raw.union(Self.kept).subtracting(["capture.json"]))
        for folder in newest { assertWhole(folder) }
        XCTAssertTrue(byHand().isEmpty, "there was more to free the second time")
    }

    func testWithSharingOffNothingWaits() throws {
        try newestSix()
        let unsent = try scan("unsent", minutes: 10)
        let careful = Storage.freeUp(sharing: false, uploadedOnly: true, wholeCaptures: false)
        XCTAssertEqual(careful.trimCount, 0)
        assertWhole(unsent)
        XCTAssertEqual(byHand(sharing: false).trimCount, 1)
        // Never sent, so never removed whole.
        assertTrimmed(unsent)
    }

    /// 0.9: pages in use could have gone. A document that cannot be read could hold any scan.
    func testNoPageInUseIsRemoved() throws {
        try newestSix()
        let page = try scan("page", minutes: 10, sent: true)
        let loose = try scan("loose", minutes: 11, made: false, sent: true)
        let session = openedAgain()
        let id = try scannedDocument(session, ["page"])
        try writeManifest("{ \"id\" : \"damaged\", \"pages\" : [", id: "damaged")

        let plan = byHand()
        XCTAssertEqual(plan.unreadableDocuments, 1)
        XCTAssertEqual(plan.deleteCount, 0)
        assertTrimmed(page)
        assertWhole(loose, made: false)
        XCTAssertEqual(CaptureLibrary.deleteUploaded(), 0)

        // Known again: what is no page goes, the page stays.
        session.deleteDocument("damaged")
        XCTAssertEqual(byHand().deleteCount, 1)
        XCTAssertFalse(isThere(loose))
        XCTAssertTrue(isThere(page))
        session.deleteDocument(id)
        XCTAssertEqual(byHand().deleteCount, 1)
        XCTAssertFalse(isThere(page))
    }

    func testThePhotoThatIsKept() throws {
        let folder = try scan("a", made: false)
        let names = ["image_0000.jpg", "image_0001.jpg", "image_0002.jpg", "depth_0000.bin"]
        XCTAssertEqual(Storage.photosToKeep(in: folder, names: names), ["image_0000.jpg"])
        try Data("{ \"bestStillIndex\" : 2 }".utf8).write(to: folder.appendingPathComponent(CaptureFormat.manifestFileName))
        XCTAssertEqual(Storage.photosToKeep(in: folder, names: names), ["image_0000.jpg", "image_0002.jpg"])
        try finishPage(folder)
        XCTAssertEqual(Storage.photosToKeep(in: folder, names: names), ["image_0001.jpg"])
        // The one the page names is not there: the others are not given up for it.
        XCTAssertEqual(Storage.photosToKeep(in: folder, names: ["image_0000.jpg", "image_0002.jpg"]),
                       ["image_0000.jpg", "image_0002.jpg"])
    }

    func testWhatTheAppHolds() throws {
        let a = try scan("a"), b = try scan("b", made: false)
        _ = try scannedDocument(openedAgain(), ["a"])
        try FileManager.default.createDirectory(at: temporary("FlatScanPDF"), withIntermediateDirectories: true)
        try Data(count: 500).write(to: temporary("FlatScanPDF").appendingPathComponent("left.pdf"))
        let usage = Storage.usage()
        XCTAssertEqual(usage.captureCount, 2)
        XCTAssertEqual(usage.capturesBytes, try bytes(a, files(a)) + bytes(b, files(b)))
        // With no page made, the first photo is the one kept.
        let rawOfB = Self.raw.subtracting(["image_0000.jpg"]).union(["image_0001.jpg"])
        XCTAssertEqual(usage.rawBytes, try bytes(a, Self.raw) + bytes(b, rawOfB))
        XCTAssertGreaterThan(usage.documentsBytes, 0)
        XCTAssertEqual(usage.tempBytes, 500)

        // Left from an earlier run: gone at the next launch.
        share(false)
        _ = launched()
        XCTAssertEqual(Storage.usage().tempBytes, 0)
    }

    // MARK: After an upload

    func testTheRawPartGoesOnlyOnceTheScanHasArrived() throws {
        try newestSix()
        let a = try scan("a", minutes: 60)
        server.replies = [.hold]
        let model = launched()
        waitUntil("the upload") { server.requests.count == 1 }
        model.freeUp(uploadedOnly: true, wholeCaptures: false)
        letRun(0.3)
        assertWhole(a)
        server.answer(.ok)
        waitUntil("the room") { Storage.isTrimmed(a) && files(a).count == Self.kept.union(Self.results).count }
        assertTrimmed(a)

        // With the switch off it stays.
        model.autoFreeUp = false
        let b = try scan("b", minutes: 61)
        model.uploadPending()
        waitUntil("the next") { model.sharedThisSession == 2 }
        letRun(0.3)
        assertWhole(b)
    }

    /// Two old scans made again are sent again, one after the other. The first one's arrival
    /// freed the second's frames before it was sent, so that S3's whole copy was replaced by
    /// one without them.
    func testAScanToBeSentAgainKeepsItsFrames() throws {
        try newestSix()
        let a = try scan("a", minutes: 60, sent: true), b = try scan("b", minutes: 61, sent: true)
        for folder in [a, b] { try finishPage(folder, blockAtRight: true) }
        let plan = byHand(apply: false)
        XCTAssertEqual(plan.trimCount + plan.deleteCount, 0)
        XCTAssertEqual(plan.waitingCount, 2)
        XCTAssertEqual(CaptureLibrary.deleteUploaded(), Storage.keepNewestRaw, "only those that arrived as they are")
        try newestSix()

        server.replies = [.hold, .hold]
        _ = launched()
        waitUntil("the first") { server.requests.count == 1 }
        server.answer(.ok)
        waitUntil("the second, and the first's room") { server.requests.count == 2 && Storage.isTrimmed(a) }
        letRun(0.3)
        XCTAssertEqual(server.names, ["a", "b"])
        assertWhole(b)
        XCTAssertNotNil(try unzipped(server.requests[1].body)["b/depth_0000.bin"])
        server.answer(.ok)
        waitUntil("the second's room") { Storage.isTrimmed(b) }
    }

    /// "Delete after upload": what arrived goes, but for pages and the newest scan.
    func testDeletingAfterAnUpload() throws {
        share(false)
        let newest = try scan("newest", minutes: 1)
        let page = try scan("page", minutes: 2, sent: true)
        let old = try scan("old", minutes: 3, sent: true)
        let unsent = try scan("unsent", minutes: 4)
        _ = try scannedDocument(openedAgain(), ["page"])
        let model = launched()
        // The page has its files: no more is to be made of it.
        XCTAssertEqual(beingMade.count, 0)
        model.deleteAfterUpload = true
        XCTAssertEqual(model.captures.map(\.name), ["newest", "page", "unsent"])
        XCTAssertFalse(isThere(old))

        share(true)
        model.uploadPending()
        waitUntil("both") { model.sharedThisSession == 2 }
        letRun(0.2)
        XCTAssertEqual(server.names, ["newest", "unsent"])
        XCTAssertFalse(isThere(unsent))
        XCTAssertTrue(isThere(newest), "the newest scan went")
        XCTAssertTrue(isThere(page))
    }

    // MARK: The flattener

    /// A scan the flattener has, or will have, keeps its frames; one without them is refused, and that is said.
    func testAScanBeingMadeAgainKeepsItsFrames() throws {
        try newestSix()
        let a = try scan("a", minutes: 60, sent: true)
        let model = launched()
        model.flatten(captureFolder: a, copyAfter: false)
        var plan: Storage.Plan?
        model.planFreeUp { plan = $0 }
        waitUntil("the plan") { plan != nil }
        XCTAssertEqual(plan?.isEmpty, true)
        var done: Storage.Plan?
        model.freeUp(uploadedOnly: false, wholeCaptures: true) { done = $0 }
        waitUntil("the end") { done != nil }
        XCTAssertEqual(done?.isEmpty, true)
        assertWhole(a)

        finishFlattening("a", made: true)
        _ = Storage.freeUp(sharing: true, uploadedOnly: true, wholeCaptures: false)
        assertTrimmed(a)
        var made: Bool?
        model.flatten(captureFolder: a, copyAfter: false) { made = $0 }
        XCTAssertEqual(made, false)
        XCTAssertEqual(beingMade.count, 0)
        XCTAssertTrue(model.trouble?.text.contains("removed to save space") == true)
        assertTrimmed(a)
    }
}
