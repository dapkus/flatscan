import XCTest
import Foundation
@testable import FlattenKit

/// The live outline's log (LiveOutlineLog): what is kept of a reading, the
/// window kept before a scan, the file read back, and the summary made of it.
final class LiveOutlineLogTests: XCTestCase {
    typealias Log = LiveOutlineLog

    /// An open book's spread and its two pages, seen from above.
    func spreadScene() -> LiveOutlineTests.Scene {
        LiveOutlineTests.Scene(width: 0.30, height: 0.23, distance: 0.36)
    }

    func read(_ t: Double, _ choice: LiveOutline.Choice, shown: [Vec2]?, showing: Bool = true) -> Log.Read {
        let requests = choice.judged.indices.map { $0 == 0 ? "doc" : "rect" }
        let shownFlat = shown.map(Log.flat)
        let edge = shownFlat.map { LiveOutlineSummary.margin($0) < 0.02 }
        return Log.Read(t: t, o: "portrait", req: "doc+rect",
                        cands: Log.candidates(choice, requests: requests, confidences: [0.9, 0.8, 0.7]),
                        pick: choice.chosen, why: Log.why(choice, showing: showing && shown != nil),
                        shown: shownFlat, edge: edge, us: 40)
    }

    func testACandidateKeepsItsWorldFactsAndScoreTerms() {
        let scene = spreadScene()
        let spread = scene.corners()
        let leftPage = scene.corners(right: 0)
        let choice = LiveOutline.choose([spread, leftPage], camera: scene.camera(), shown: nil)
        XCTAssertEqual(choice.chosen, 0)
        let cands = Log.candidates(choice, requests: ["doc", "rect"], confidences: [0.93])
        XCTAssertEqual(cands.count, 2)
        let first = cands[0]
        XCTAssertEqual(first.r, "doc")
        XCTAssertEqual(first.c, 0.93)
        XCTAssertEqual(first.q.count, 8)
        XCTAssertEqual(first.lift, "plane")
        XCTAssertEqual(first.ang?.count, 4)
        // The corners in the camera's frame, to the millimetre: the longest
        // side between the first two is the logged `long`.
        let w = first.w ?? []
        XCTAssertEqual(w.count, 12)
        if w.count == 12 {
            let top = (Vec3(w[3], w[4], w[5]) - Vec3(w[0], w[1], w[2])).length
            let side = (Vec3(w[6], w[7], w[8]) - Vec3(w[3], w[4], w[5])).length
            XCTAssertEqual(max(top, side), first.long ?? 0, accuracy: 0.002)
            XCTAssertGreaterThan(w[2], 0.2)
        }
        XCTAssertEqual(first.long ?? 0, 0.30, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(first.shape ?? 0, 0.3)
        XCTAssertNotNil(first.score)
        XCTAssertEqual(first.move, 1)
        // The page is half the spread: it loses a quarter on size.
        XCTAssertEqual(choice.sizeFactors[1], 0.75, accuracy: 0.03)
        XCTAssertEqual((cands[1].area ?? 0) / (first.area ?? 1), 0.5, accuracy: 0.03)
        XCTAssertNil(cands[1].c)
        // The spread won: on its shape, or (were the page squarer) on its size.
        let why = Log.why(choice, showing: true)
        XCTAssertTrue(["bestShape", "bigger"].contains(why), why)
    }

    func testTheCameraPoseIsKeptRowByRow() {
        let rows: [Double] = [1, 0, 0, 0.123456, 0, 0.7071068, -0.7071068, -0.2, 0, 0.7071068, 0.7071068, 1.5]
        XCTAssertEqual(Log.pose(rows: rows), [1, 0, 0, 0.1235, 0, 0.70711, -0.70711, -0.2, 0, 0.70711, 0.70711, 1.5])
        XCTAssertNil(Log.pose(rows: [1, 2, 3]))
        XCTAssertNil(Log.pose(rows: rows.dropLast() + [Double.nan]))
    }

    func testARefusedCandidateSaysWhy() {
        let sliver = [Vec2(0.1, 0.1), Vec2(0.9, 0.1), Vec2(0.9, 0.11), Vec2(0.1, 0.11)]
        let choice = LiveOutline.choose([sliver], camera: spreadScene().camera(withDepth: false), shown: nil)
        let cands = Log.candidates(choice, requests: ["rect"], confidences: [])
        XCTAssertNotNil(cands[0].fault)
        XCTAssertNil(cands[0].shape)
        XCTAssertNil(cands[0].w)
        XCTAssertEqual(Log.why(choice, showing: false), "noneAcceptable")
        XCTAssertEqual(Log.why(choice, showing: true), "linger")
        let empty = LiveOutline.choose([], camera: spreadScene().camera(withDepth: false), shown: nil)
        XCTAssertEqual(Log.why(empty, showing: false), "noCandidates")
    }

    func testTheRecorderKeepsTenSecondsBeforeTheScanAndTheScan() {
        var recorder = Log.Recorder(keepSeconds: 10, maxScanReads: 5, edgeMargin: 0.02)
        let empty = LiveOutline.Choice(judged: [], scores: [], chosen: nil, corners: nil)
        recorder.hint("Point at the page", at: 0)
        recorder.auto("armed", at: 0)
        for step in 0..<100 {
            recorder.add(read(Double(step) / 5, empty, shown: nil, showing: false))
        }
        // 20 s of readings: only the last 10 s stay.
        XCTAssertLessThanOrEqual(recorder.count, 51)
        recorder.hint("Hold still to scan", at: 19.5)
        recorder.hint("Hold still to scan", at: 19.6)
        recorder.auto("fired", at: 19.8)
        recorder.scanStarted(at: 20)
        for step in 0..<8 {
            recorder.add(read(20 + Double(step) * 0.2, empty, shown: nil, showing: false))
        }
        let file = recorder.scanEnded(at: 22, how: "good", shown: [0.1, 0.1, 0.9, 0.1, 0.9, 0.9, 0.1, 0.9])
        XCTAssertNotNil(file)
        guard let file else { return }
        XCTAssertEqual(file.dropped, 3)
        XCTAssertEqual(file.reads.first?.t ?? 0, -10, accuracy: 0.001)
        XCTAssertEqual(file.reads.last?.t ?? 0, 0.8, accuracy: 0.001)
        // The hint and auto state standing when the window opened, then the changes.
        let hints = file.events.filter { $0.kind == "hint" }.map(\.text)
        XCTAssertEqual(hints, ["Point at the page", "Hold still to scan"])
        XCTAssertEqual(file.events.filter { $0.kind == "auto" }.map(\.text), ["armed", "fired"])
        XCTAssertEqual(file.events.last?.kind, "end")
        // Read back the same.
        let data = try? Log.encode(file)
        XCTAssertNotNil(data)
        XCTAssertEqual(try data.map(Log.decode), file)
        // Afresh for the next scan.
        XCTAssertEqual(recorder.count, 0)
        XCTAssertNil(recorder.scanEnded(at: 23, how: "good", shown: nil))
    }

    /// A long scan with six candidates at every reading (more than Vision ever
    /// offers: one document shape and at most five rectangles) stays under 260 KB.
    func testAFullLogIsSmall() throws {
        let scene = spreadScene()
        let camera = scene.camera()
        let shapes = [scene.corners(), scene.corners(right: 0), scene.corners(left: 0),
                      scene.corners(left: -0.5, right: 0.5), scene.corners(top: 0),
                      [Vec2(0.1, 0.1), Vec2(0.9, 0.1), Vec2(0.9, 0.11), Vec2(0.1, 0.11)]]
        let choice = LiveOutline.choose(shapes, camera: camera, shown: nil)
        var recorder = Log.Recorder(edgeMargin: 0.02)
        let started = Date()
        for step in 0..<60 {
            recorder.add(read(Double(step) / 6, choice, shown: choice.corners))
            recorder.hint(step % 7 == 0 ? "Hold still to scan" : "Move closer", at: Double(step) / 6)
        }
        recorder.scanStarted(at: 10)
        for step in 0..<200 {
            recorder.add(read(10 + Double(step) / 6, choice, shown: choice.corners))
        }
        let perRead = Date().timeIntervalSince(started) / 260
        let file = try XCTUnwrap(recorder.scanEnded(at: 40, how: "good", shown: choice.corners.map(Log.flat)))
        let data = try Log.encode(file)
        XCTAssertEqual(file.reads.count, 60 + 60)
        XCTAssertLessThan(data.count, 260_000, "\(data.count) bytes")
        print("liveoutline.json, 120 readings of 6 candidates: \(data.count) bytes; "
              + String(format: "%.0f µs a reading to keep (this machine)", perRead * 1e6))
    }

    func testTheSummary() {
        let scene = spreadScene()
        let camera = scene.camera()
        let spread = scene.corners()
        let page = scene.corners(right: 0)
        var reads: [Log.Read] = []
        var t = -2.0
        // The spread, steady for a second.
        for _ in 0..<6 {
            let choice = LiveOutline.choose([spread, page], camera: camera, shown: spread)
            reads.append(read(t, choice, shown: spread))
            t += 0.17
        }
        // One page alone.
        for _ in 0..<3 {
            let choice = LiveOutline.choose([page], camera: camera, shown: nil)
            reads.append(read(t, choice, shown: page))
            t += 0.17
        }
        // Nothing passed.
        let sliver = [Vec2(0.1, 0.1), Vec2(0.9, 0.1), Vec2(0.9, 0.11), Vec2(0.1, 0.11)]
        let refused = LiveOutline.choose([sliver], camera: camera, shown: nil)
        reads.append(read(t, refused, shown: nil, showing: false))
        t += 0.17
        let empty = LiveOutline.choose([], camera: camera, shown: nil)
        reads.append(read(t, empty, shown: nil, showing: false))
        // A whole-page hint with the outline well inside the picture, and one
        // with a corner at the edge.
        let atEdge = [Vec2(0.005, 0.2), Vec2(0.8, 0.2), Vec2(0.8, 0.8), Vec2(0.005, 0.8)]
        reads.append(Log.Read(t: 0.5, o: "portrait", req: "rect", cands: [], pick: nil, why: "linger",
                              shown: Log.flat(atEdge), edge: true))
        let events = [Log.Event(t: -1.5, kind: "hint", text: LiveOutlineSummary.wholePageHint),
                      Log.Event(t: -1.2, kind: "hint", text: "Hold still to scan"),
                      Log.Event(t: 0.45, kind: "hint", text: LiveOutlineSummary.wholePageHint),
                      Log.Event(t: 0.7, kind: "auto", text: "fired"),
                      Log.Event(t: 0.9, kind: "end", text: "good", shown: Log.flat(spread))]
        let file = Log.File(edgeMargin: 0.02, reads: reads, events: events, dropped: 0)
        let summary = LiveOutlineSummary.make(file, edgeShare: 0.03)
        XCTAssertEqual(summary.reads, 12)
        XCTAssertEqual(summary.counts[.spread], 6)
        XCTAssertEqual(summary.counts[.page], 3)
        XCTAssertEqual(summary.counts[.refused], 1)
        XCTAssertEqual(summary.counts[.nothing], 1)
        XCTAssertEqual(summary.counts[.linger], 1)
        XCTAssertEqual(summary.longestSteadySeconds, 0.85, accuracy: 0.001)
        XCTAssertEqual(summary.hints.map(\.text), [LiveOutlineSummary.wholePageHint, "Hold still to scan"])
        XCTAssertEqual(summary.hints.first?.count, 2)
        XCTAssertEqual(summary.wholePageHints.count, 2)
        XCTAssertEqual(summary.wholePageHints[0].nearEdge, false)
        XCTAssertEqual(summary.wholePageHints[1].nearEdge, true)
        XCTAssertEqual(summary.autoFired, 1)
        XCTAssertEqual(summary.endedBy, "good")
        let text = summary.text(name: "test")
        XCTAssertTrue(text.contains("spread 50%"), text)
        XCTAssertTrue(text.contains("NO corner within 3% of the edge"), text)
    }
}
