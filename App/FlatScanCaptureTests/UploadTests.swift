// Sending captures to S3, against a pretend server: signing, one send each, retries, what
// is said of a failure, what waits, and what the zip holds. The rule for which captures to
// send has its own tests in FlattenKit (UploadQueueTests); these test the app's use of it.

import XCTest
@testable import FlatScanCapture

final class UploadTests: UploadTestCase {
    // MARK: The request

    /// Amazon's own worked examples ("Signature Calculations for the Authorization Header",
    /// S3 API reference), with the key pair it publishes for them.
    func testTheSignatureIsAmazons() {
        let empty = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        func signed(_ method: String, _ path: String, query: [String: String] = [:], _ headers: [String: String]) -> String {
            SigV4.authorizationHeader(method: method, host: "examplebucket.s3.amazonaws.com", path: path, query: query,
                                      headers: headers, region: "us-east-1", accessKeyId: "AKIAIOSFODNN7EXAMPLE",
                                      secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
                                      date: Date(timeIntervalSince1970: 1_369_353_600))
        }
        let start = "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, SignedHeaders="
        XCTAssertEqual(signed("PUT", "/test$file.text", [
            "Date": "Fri, 24 May 2013 00:00:00 GMT", "x-amz-storage-class": "REDUCED_REDUNDANCY",
            "x-amz-content-sha256": "44ce7dd67c959e0d3524ffac1771dfbba87d2b6b4b4e99e42034a8b803f8b072",
        ]), start + "date;host;x-amz-content-sha256;x-amz-date;x-amz-storage-class, "
            + "Signature=98ad721746da40c64f1a55b78f14c238d841ea1380cd77a1b5971af0ece108bd")
        XCTAssertEqual(signed("GET", "/test.txt", ["Range": "bytes=0-9", "x-amz-content-sha256": empty]),
                       start + "host;range;x-amz-content-sha256;x-amz-date, "
                           + "Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41")
        XCTAssertEqual(signed("GET", "/", query: ["max-keys": "2", "prefix": "J"], ["x-amz-content-sha256": empty]),
                       start + "host;x-amz-content-sha256;x-amz-date, "
                           + "Signature=34b48302e7b5fa45bde8084f4b7868a86f0a534bc59db6670ed5711ef69dc6f7")
    }

    func testTheRequestSaysWhereAndNeverTheSecret() throws {
        let request = try XCTUnwrap(S3Uploader.putRequest(key: "captures/a b.zip", contentType: "application/zip",
                                                          config: server.config, date: Date(timeIntervalSince1970: 0)))
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.absoluteString,
                       "https://\(server.bucket).s3.us-east-1.amazonaws.com/captures/a%20b.zip")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-amz-date"), "19700101T000000Z")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/zip")
        for (name, value) in request.allHTTPHeaderFields ?? [:] {
            XCTAssertFalse(value.contains(PretendServer.secretKey), name)
        }
        for bucket in ["", "two words", "elsewhere.example/"] {
            var config = server.config
            config.bucket = bucket
            XCTAssertNil(S3Uploader.putRequest(key: "a", contentType: "a", config: config), "“\(bucket)”")
        }
    }

    func testWhatIsWorthAnotherTry() {
        XCTAssertEqual(S3Uploader.retryDelays, [2, 6, 15])
        func rejected(_ status: Int, _ code: String? = nil) -> S3UploadError {
            .rejected(status: status, code: code, message: nil)
        }
        for failure in [rejected(500), rejected(503, "SlowDown"), rejected(408), rejected(429),
                        rejected(400, "RequestTimeout"), S3UploadError.noResponse] {
            XCTAssertTrue(S3Uploader.isWorthRetrying(failure), "\(failure)")
        }
        for failure in [rejected(403, "AccessDenied"), rejected(404, "NoSuchBucket"), rejected(301), S3UploadError.badAddress] {
            XCTAssertFalse(S3Uploader.isWorthRetrying(failure), "\(failure)")
        }
        for code in [URLError.Code.timedOut, .networkConnectionLost, .notConnectedToInternet] {
            XCTAssertTrue(S3Uploader.isWorthRetrying(URLError(code)), "\(code)")
        }
        for code in [URLError.Code.cancelled, .badURL] {
            XCTAssertFalse(S3Uploader.isWorthRetrying(URLError(code)), "\(code)")
        }
    }

    // MARK: One capture

    func testACaptureIsSentOnceAndMarkedOnlyWhenItArrived() throws {
        let folder = try scan("a")
        server.replies = [.hold]
        let model = launched()
        waitUntil("the upload") { server.requests.count == 1 }
        XCTAssertEqual(server.requests[0].url.path, "/captures/a.zip")
        XCTAssertFalse(CaptureLibrary.isUploaded(folder), "marked before it arrived")
        XCTAssertEqual(model.captures.map(\.uploaded), [false])
        XCTAssertEqual(model.sharingSign?.spoken, "Sharing scans")
        // Asked for again while it is on its way.
        model.uploadPending()
        letRun(0.3)
        XCTAssertEqual(server.requests.count, 1)

        server.answer(.ok)
        waitUntil("the mark") { CaptureLibrary.isUploaded(folder) }
        XCTAssertEqual(model.captures.map(\.uploaded), [true])
        XCTAssertEqual(model.sharingSign?.spoken, "Scans shared")
        XCTAssertFalse(model.uploadsFailed)

        // Not again, now or at the next launch.
        model.uploadPending()
        _ = launched()
        letRun(0.4)
        XCTAssertEqual(server.names, ["a"])
        XCTAssertEqual(files(temporary("FlatScanExport")), [], "a zip was left behind")
    }

    func testADroppedConnectionIsTriedAgain() throws {
        let folder = try scan("a")
        server.replies = [.refused(500, "InternalError"), .broken(.networkConnectionLost), .hold]
        let model = launched()
        waitUntil("the third try") { server.requests.count == 3 }
        XCTAssertEqual(model.uploadStatus, "Uploading a to S3… (try 3 of 4)")
        XCTAssertFalse(model.uploadsFailed)
        XCTAssertEqual(Set(server.requests.map(\.body)).count, 1)
        XCTAssertTrue(server.requests.allSatisfy { $0.headers["Authorization"]?.contains("Signature=") == true })
        server.answer(.ok)
        waitUntil("the mark") { CaptureLibrary.isUploaded(folder) }
        XCTAssertFalse(model.uploadStatusIsError)
    }

    /// A time-out, a refusal and a cancelled send: the scan stays whole on the phone, is not
    /// marked, and that is said. The next launch sends it.
    func testAFailedCaptureStaysAndIsSentAtTheNextLaunch() throws {
        try newestSix()
        let folder = try scan("a", minutes: 60)
        server.replies = Array(repeating: .broken(.timedOut), count: 4)
        let model = launched()
        func assertFailed(after count: Int, _ line: UInt = #line) {
            waitUntil("the failure", line: line) { model.uploadsFailed }
            letRun(0.2)
            XCTAssertEqual(server.requests.count, count, line: line)
            XCTAssertFalse(CaptureLibrary.isUploaded(folder), line: line)
            XCTAssertTrue(model.uploadStatus?.hasPrefix("Not shared yet:") == true, model.uploadStatus ?? "", line: line)
            XCTAssertTrue(model.uploadStatusIsError, line: line)
            XCTAssertNil(model.sharingSign, line: line)
            assertWhole(folder, line: line)
        }
        assertFailed(after: 4)

        server.replies = [.refused(403, "AccessDenied")]
        model.uploadPending()
        assertFailed(after: 5)
        let reason = try XCTUnwrap(model.uploadFailureReason)
        XCTAssertTrue(reason.contains("403 AccessDenied"), reason)
        XCTAssertFalse(reason.contains(PretendServer.accessKeyId), reason)

        server.replies = [.broken(.cancelled)]
        model.uploadPending()
        assertFailed(after: 6)

        let again = launched()
        waitUntil("the mark") { CaptureLibrary.isUploaded(folder) }
        XCTAssertEqual(server.requests.count, 7)
        XCTAssertFalse(again.uploadsFailed)
    }

    /// Another scan arriving does not clear the failure of the first; Retry sends the first alone.
    func testRetrySendsTheOneThatFailed() throws {
        let a = try scan("a", minutes: 1)
        server.replies = [.refused(403, "AccessDenied")]
        let model = launched()
        waitUntil("the failure") { model.uploadsFailed }

        let b = try scan("b", made: false)
        model.flatten(captureFolder: b, copyAfter: true)
        try finishPage(b)
        finishFlattening("b", made: true)
        waitUntil("the second") { CaptureLibrary.isUploaded(b) }
        XCTAssertFalse(CaptureLibrary.isUploaded(a))
        XCTAssertEqual(model.failedUploads, ["a"])
        XCTAssertNotNil(model.uploadFailureReason)

        model.uploadPending()
        model.uploadPending()
        waitUntil("the first") { CaptureLibrary.isUploaded(a) }
        letRun(0.3)
        XCTAssertEqual(server.names, ["a", "b", "a"])
        XCTAssertFalse(model.uploadsFailed)
        XCTAssertNil(model.uploadFailureReason)
    }

    func testACopyInTheChosenFolderDoesNotHideAFailedUpload() throws {
        let model = launched()
        let chosen = try XCTUnwrap(AppFolders.testFolder).appendingPathComponent("Chosen", isDirectory: true)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        model.setCopyFolder(chosen)
        let folder = try scan("a")
        server.replies = [.refused(403, "AccessDenied")]
        model.flatten(captureFolder: folder, copyAfter: true)
        finishFlattening("a", made: true)
        waitUntil("both ends") { model.uploadsFailed && model.copyStatus?.hasPrefix("Copied to Chosen") == true }
        XCTAssertEqual(files(chosen), ["a.zip"])
        XCTAssertFalse(CaptureLibrary.isUploaded(folder))
        XCTAssertTrue(model.uploadStatusIsError)
    }

    // MARK: Out of the app and back

    /// The time iOS gives an app that left the screen ran out before the answer.
    func testAnAnswerThatComesAfterTheAppWasPaused() throws {
        let folder = try scan("a")
        server.replies = [.hold]
        let model = launched()
        waitUntil("the upload") { server.requests.count == 1 }
        model.uploadRanOutOfTime("a")
        XCTAssertEqual(model.failedUploads, ["a"])
        XCTAssertEqual(model.uploadStatus, "Not shared yet: the app was paused before it finished. Will try again.")
        XCTAssertFalse(CaptureLibrary.isUploaded(folder))
        // Back in the app: the send is still under way, and is not doubled.
        model.uploadPending()
        letRun(0.3)
        XCTAssertEqual(server.requests.count, 1)
        server.answer(.broken(.networkConnectionLost))
        waitUntil("the mark") { CaptureLibrary.isUploaded(folder) }
        XCTAssertEqual(server.requests.count, 2)
        XCTAssertFalse(model.uploadsFailed)
        XCTAssertFalse(model.uploadStatusIsError)
    }

    /// The app is killed mid-send: nothing says it arrived, so it goes again.
    func testAnAppKilledMidSendSendsAgain() throws {
        let folder = try scan("a")
        server.replies = [.hold, .hold]
        let killed = launched()
        waitUntil("the upload") { server.requests.count == 1 }
        let model = launched()
        waitUntil("the second launch's upload") { server.requests.count == 2 }
        XCTAssertEqual(server.names, ["a", "a"])
        XCTAssertFalse(CaptureLibrary.isUploaded(folder))
        server.answer(.ok)
        server.answer(.ok)
        waitUntil("the mark") { CaptureLibrary.isUploaded(folder) && model.sharedThisSession == 1 }
        XCTAssertFalse(killed.uploadsFailed || model.uploadsFailed)
        XCTAssertEqual(files(temporary("FlatScanExport")), [], "a zip was left behind")
    }

    // MARK: What waits

    /// The fault of 0.26: a page still to be made was sent raw, marked as sent, and never
    /// sent with its page; and older scans were passed over.
    func testAPageIsSentOnlyOnceItIsMadeAndOlderScansAreNotPassedOver() throws {
        let page = try scan("page", made: false)
        let failing = try scan("failing", minutes: 1, made: false)
        try scan("old", minutes: 600)
        _ = try scannedDocument(openedAgain(), ["page", "failing"])
        let model = launched()
        waitUntil("the old scan") { model.sharedThisSession == 1 }
        model.uploadPending()
        letRun(0.3)
        XCTAssertEqual(server.names, ["old"], "a page not made yet was sent")

        try finishPage(page)
        finishFlattening("page", made: true)
        waitUntil("the page") { CaptureLibrary.isUploaded(page) }
        XCTAssertEqual(server.names, ["old", "page"])
        let sent = try unzipped(server.requests[1].body)
        XCTAssertNotNil(sent["page/" + FlattenFiles.flattened], "\(sent.keys.sorted())")

        // One that cannot be made is given up on, and goes as it is.
        finishFlattening("failing", made: false)
        waitUntil("the raw scan") { CaptureLibrary.isUploaded(failing) }
        letRun(0.3)
        XCTAssertEqual(server.names, ["old", "page", "failing"])
    }

    func testSharingSwitchedOffSendsNothingAndSaysSo() throws {
        share(false)
        try scan("old", minutes: 5)
        let model = launched()
        let folder = try scan("a")
        model.flatten(captureFolder: folder, copyAfter: true)
        finishFlattening("a", made: true)
        model.uploadPending()
        letRun(0.4)
        XCTAssertEqual(server.requests.count, 0)
        XCTAssertEqual(model.uploadStatus, "Not shared: sharing is off (Settings)")
        XCTAssertTrue(model.uploadStatusIsQuiet)
        XCTAssertFalse(model.uploadsFailed)
        XCTAssertNil(model.sharingSign)

        // Switched on: all that was made meanwhile goes, newest first.
        share(true)
        model.uploadPending()
        waitUntil("both") { model.sharedThisSession == 2 }
        XCTAssertEqual(server.names, ["a", "old"])
    }

    /// A failure is not said to be tried again once nothing will be.
    func testSharingSwitchedOffAfterAFailure() throws {
        try scan("a")
        server.replies = [.refused(403, "AccessDenied")]
        let model = launched()
        waitUntil("the failure") { model.uploadsFailed }
        share(false)
        XCTAssertFalse(model.uploadsFailed, "“retry” is offered with sharing off")
        model.uploadPending()
        letRun(0.3)
        XCTAssertEqual(server.requests.count, 1)
        share(true)
        XCTAssertTrue(model.uploadsFailed)
    }

    /// A bucket typed in on the phone is used in place of the built-in one; switched off, neither is.
    func testTheBucketTypedInOnThePhone() throws {
        try scan("a")
        var own = S3Settings()
        own.bucket = " \(server.bucket)-own "
        own.accessKeyId = "OWN"
        share(false)
        let model = launched()
        XCTAssertTrue(model.saveS3(own, secretKey: "own-secret"))
        share(true)
        model.uploadPending()
        letRun(0.3)
        XCTAssertEqual(server.requests.count, 0)
        XCTAssertEqual(model.s3Summary, "Off")

        share(false)
        own.enabled = true
        XCTAssertTrue(model.saveS3(own, secretKey: ""))
        model.uploadPending()
        waitUntil("the upload") { model.sharedThisSession == 1 }
        XCTAssertEqual(server.requests[0].url.host, "\(server.bucket)-own.s3.us-east-1.amazonaws.com")
    }

    /// One at a time, newest first, and the count is of the queue: a page scanned meanwhile
    /// is sent beside it.
    func testTwoQueued() throws {
        try scan("a", minutes: 1)
        try scan("b", minutes: 2)
        server.replies = [.hold, .hold, .hold]
        let model = launched()
        waitUntil("the first") { server.requests.count == 1 }
        letRun(0.3)
        XCTAssertEqual(server.names, ["a"])
        XCTAssertEqual(model.uploadStatus, "Sharing 1 of 2…")

        let c = try scan("c")
        model.flatten(captureFolder: c, copyAfter: true)
        finishFlattening("c", made: true)
        waitUntil("the new page") { server.requests.count == 2 }
        server.answer(.ok, "c")
        waitUntil("its mark") { CaptureLibrary.isUploaded(c) }

        server.answer(.ok, "a")
        waitUntil("the second") { server.requests.count == 3 }
        XCTAssertEqual(server.names, ["a", "c", "b"])
        XCTAssertEqual(model.uploadStatus, "Sharing 2 of 2…")
        server.answer(.ok, "b")
        waitUntil("the end") { model.sharedThisSession == 3 }
        XCTAssertEqual(model.uploadStatus, "Shared 2 scans")
        XCTAssertEqual(model.captures.map(\.uploaded), [true, true, true])
    }

    /// "Process again", a turn or an edge moved: the page is newer than what S3 has.
    func testAPageMadeAgainIsSentAgain() throws {
        let folder = try scan("a")
        let model = launched()
        waitUntil("the first") { model.sharedThisSession == 1 }
        model.flatten(captureFolder: folder, copyAfter: false)
        try finishPage(folder, blockAtRight: true)
        finishFlattening("a", made: true)
        waitUntil("the second") { model.sharedThisSession == 2 }
        letRun(0.3)
        XCTAssertEqual(server.names, ["a", "a"])
        let name = "a/" + FlattenFiles.flattened
        let sent = try server.requests.map { try XCTUnwrap(unzipped($0.body)[name]) }
        XCTAssertNotEqual(sent[0], sent[1])
        XCTAssertEqual(sent[1], try Data(contentsOf: folder.appendingPathComponent(FlattenFiles.flattened)))
    }

    /// A scan deleted while it waits, while it is being sent, or after it failed holds up
    /// nothing and is not said to be waiting.
    func testADeletedScanIsNotWaitedFor() throws {
        for (minutes, name) in ["a", "b", "c", "d"].enumerated() { try scan(name, minutes: Double(minutes)) }
        server.replies = [.hold]
        let model = launched()
        waitUntil("the first") { server.requests.count == 1 }
        for name in ["a", "b"] { model.delete(try XCTUnwrap(model.captures.first { $0.name == name })) }
        server.replies = [.refused(403, "AccessDenied")]
        server.answer(.broken(.cancelled), "a")
        waitUntil("the failure of the next") { model.uploadsFailed }
        XCTAssertEqual(server.names, ["a", "c"])
        XCTAssertEqual(model.failedUploads, ["c"])
        model.delete(try XCTUnwrap(model.captures.first { $0.name == "c" }))
        XCTAssertFalse(model.uploadsFailed)
        model.uploadPending()
        waitUntil("the last") { model.sharedThisSession == 1 }
        XCTAssertEqual(server.names, ["a", "c", "d"])
    }

    // MARK: The zip

    /// The zip sent, and the one shared by hand, hold the scan's files as they are, and
    /// nothing else: no key, no bucket.
    func testWhatTheZipHolds() throws {
        let folder = try scan("a")
        let model = launched()
        waitUntil("the upload") { model.sharedThisSession == 1 }
        var shared: URL?
        CaptureExporter.makeShareZip(of: folder) { shared = try? $0.get() }
        waitUntil("the zip to share") { shared != nil }
        let byHand = try XCTUnwrap(shared)
        XCTAssertEqual(byHand.lastPathComponent, "a.zip")

        for zip in [server.requests[0].body, try Data(contentsOf: byHand)] {
            let held = try unzipped(zip)
            let marks = held.keys.filter { $0.hasPrefix("a/.") }
            XCTAssertTrue(Set(marks).isSubset(of: ["a/.uploaded"]), "\(marks)")
            XCTAssertEqual(Set(held.keys).subtracting(marks),
                           Set(Self.raw.union(Self.kept).union(Self.results).map { "a/" + $0 }))
            for name in files(folder) {
                XCTAssertEqual(held["a/" + name], try Data(contentsOf: folder.appendingPathComponent(name)), name)
            }
            let secrets = [PretendServer.secretKey, PretendServer.accessKeyId, server.bucket]
            for (name, bytes) in held.merging(["the zip": zip], uniquingKeysWith: { first, _ in first }) {
                for secret in secrets { XCTAssertNil(bytes.range(of: Data(secret.utf8)), "\(secret) in \(name)") }
            }
        }
    }

    /// "Test upload" in Settings.
    func testTheTestUpload() {
        share(false)
        let model = launched()
        var said: [String] = []
        model.testS3Upload { text, isError in said.append("\(isError) \(text)") }
        waitUntil("the answer") { said.count == 1 }
        XCTAssertEqual(server.requests[0].body, Data("FlatScan test upload\n".utf8))
        XCTAssertEqual(said, ["false Test upload worked: \(server.requests[0].url.path.dropFirst())"])
        server.replies = [.refused(403, "SignatureDoesNotMatch")]
        model.testS3Upload { text, isError in said.append("\(isError) \(text)") }
        waitUntil("the refusal") { said.count == 2 }
        XCTAssertTrue(said[1].hasPrefix("true Test failed: ") && said[1].contains("check the secret access key"), said[1])
    }
}
