import XCTest
@testable import FlattenKit

final class UploadQueueTests: XCTestCase {
    typealias Q = UploadQueue

    func item(_ name: String, stage: Q.Stage = .made, sent: Q.Sent = .never, now: String = "p1",
              done: Bool = true, trimmed: Bool = false) -> Q.Item {
        Q.Item(name: name, complete: done, stage: stage, sent: sent, now: now, trimmed: trimmed)
    }

    func testSendsEveryMadeCaptureNotYetUploaded() {
        let items = [item("a"), item("b", sent: .fingerprint("p1")), item("c")]
        XCTAssertEqual(Q.toSend(items, busy: []), ["a", "c"])
    }

    func testLeavesOutOnesInFlightOrWaiting() {
        let items = [item("a"), item("b"), item("c")]
        XCTAssertEqual(Q.toSend(items, busy: ["b"]), ["a", "c"])
    }

    func testLeavesOutIncompleteCaptures() {
        XCTAssertEqual(Q.toSend([item("a", done: false), item("b")], busy: []), ["b"])
    }

    func testEachNameOnce() {
        XCTAssertEqual(Q.toSend([item("a"), item("a")], busy: []), ["a"])
    }

    func testNothingToSend() {
        XCTAssertEqual(Q.toSend([], busy: []), [])
        XCTAssertEqual(Q.toSend([item("a", sent: .fingerprint("p1"))], busy: []), [])
    }

    /// The 0.26 fault: a page saved but not yet made was swept up raw.
    func testAPageWaitingOrBeingMadeIsNeverSent() {
        XCTAssertEqual(Q.toSend([item("p3", stage: .waiting)], busy: []), [])
        // Not even to bring an old upload up to date.
        XCTAssertFalse(Q.wantsSending(item("p3", stage: .waiting, sent: .fingerprint("old"))))
    }

    /// A page whose flattening failed, or that no one asked to flatten, is
    /// still shared as it is: raw scans of failures are worth having.
    func testAFailedOrUnflattenedCaptureIsSentAsItIs() {
        XCTAssertEqual(Q.toSend([item("f", stage: .unmade, now: "capture.json:1:2")], busy: []), ["f"])
    }

    func testNewerResultsAreSentAgain() {
        // "Process again", or the text read after the upload.
        XCTAssertTrue(Q.wantsSending(item("a", sent: .fingerprint("p1"), now: "p2")))
        XCTAssertFalse(Q.wantsSending(item("a", sent: .fingerprint("p2"), now: "p2")))
    }

    func testATrimmedCaptureIsNotSentAgain() {
        // S3's copy has the frames the phone has since removed: it is kept.
        XCTAssertFalse(Q.wantsSending(item("a", sent: .fingerprint("p1"), now: "p2", trimmed: true)))
        // Never sent at all: what is left is still sent.
        XCTAssertTrue(Q.wantsSending(item("a", stage: .unmade, trimmed: true)))
    }

    func testAnOlderEmptyMarkStands() {
        XCTAssertFalse(Q.wantsSending(item("a", sent: .unknown, now: "p2")))
    }

    func testTheMarkReadBack() {
        XCTAssertEqual(Q.sent(markText: nil), .never)
        XCTAssertEqual(Q.sent(markText: ""), .unknown)
        XCTAssertEqual(Q.sent(markText: "capture.json:1:2\n"), .fingerprint("capture.json:1:2"))
    }

    func testFingerprintNamesWhatIsThere() {
        let facts: [String: (size: Int64, modified: Double)] = [
            "capture.json": (100, 10.0004), "flatten.json": (20, 12.5)]
        let print = Q.fingerprint { facts[$0] }
        XCTAssertEqual(print, "capture.json:100:10000 flatten.json:20:12500")
        // A result written later changes it.
        var later = facts
        later["ocr.json"] = (5, 13)
        XCTAssertNotEqual(Q.fingerprint { later[$0] }, print)
    }
}
