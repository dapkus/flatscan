import XCTest
@testable import FlattenKit

final class UploadQueueTests: XCTestCase {
    func item(_ name: String, up: Bool = false, done: Bool = true) -> UploadQueue.Item {
        UploadQueue.Item(name: name, uploaded: up, complete: done)
    }

    func testSendsEveryCaptureNotYetUploaded() {
        let items = [item("a"), item("b", up: true), item("c")]
        XCTAssertEqual(UploadQueue.toSend(items, busy: []), ["a", "c"])
    }

    func testLeavesOutOnesInFlightOrWaiting() {
        let items = [item("a"), item("b"), item("c")]
        XCTAssertEqual(UploadQueue.toSend(items, busy: ["b"]), ["a", "c"])
    }

    func testLeavesOutIncompleteCaptures() {
        XCTAssertEqual(UploadQueue.toSend([item("a", done: false), item("b")], busy: []), ["b"])
    }

    func testEachNameOnce() {
        XCTAssertEqual(UploadQueue.toSend([item("a"), item("a")], busy: []), ["a"])
    }

    func testNothingToSend() {
        XCTAssertEqual(UploadQueue.toSend([], busy: []), [])
        XCTAssertEqual(UploadQueue.toSend([item("a", up: true)], busy: []), [])
    }
}
