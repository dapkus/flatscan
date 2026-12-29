import Foundation
import XCTest
@testable import FlattenKit

/// The simulated captures the app plays in the iOS simulator (SimCapture.swift):
/// the drawn scene is what the scripts say, and played through the scan rules
/// (ScanIdle) with the page outline taken from the truth, each script starts
/// the scans it is meant to and no others. The app's own run of them, with
/// Vision and the recorder, is the UI test in App/FlatScanCaptureUITests.
final class SimCaptureTests: XCTestCase {
    private let scene = SimScene()

    func testThePageStandsUprightAndWholeInThePortraitView() throws {
        let k = SimCapture.videoIntrinsics
        let pose = SimScript.overPage.pose
        let corners = try XCTUnwrap(scene.pageCorners(pose: pose, intrinsics: k))
        let view = corners.map { SimCapture.viewPoint(Vec2($0.x / Double(SimCapture.videoWidth),
                                                            $0.y / Double(SimCapture.videoHeight))) }
        // Top-left, top-right, bottom-right, bottom-left, as the page reads.
        XCTAssertLessThan(view[0].x, view[1].x)
        XCTAssertLessThan(view[3].x, view[2].x)
        XCTAssertLessThan(view[0].y, view[3].y)
        XCTAssertLessThan(view[1].y, view[2].y)
        for p in view {
            XCTAssertGreaterThan(p.x, 0.04); XCTAssertLessThan(p.x, 0.96)
            XCTAssertGreaterThan(p.y, 0.04); XCTAssertLessThan(p.y, 0.96)
        }
        // It fills most of the view: long side over 70 % of its height.
        let ys = view.map(\.y)
        XCTAssertGreaterThan(ys.max()! - ys.min()!, 0.7)
        // Away, the page is out of the picture.
        let away = try XCTUnwrap(scene.pageCorners(pose: SimScript.away.pose, intrinsics: k))
        let inside = away.filter { $0.x >= 0 && $0.x < Double(SimCapture.videoWidth) && $0.y >= 0 && $0.y < Double(SimCapture.videoHeight) }
        XCTAssertTrue(inside.isEmpty, "page corners in view from away: \(inside)")
    }

    func testThePictureShowsPaperPrintAndTable() throws {
        let k = SimCapture.videoIntrinsics
        let moment = SimTimeline(SimScript.twoPages).momentAt(segmentNamed: "page 1")
        let pose = moment.view.pose
        let luma = scene.renderLuma(moment, pose: pose, intrinsics: k,
                                    width: SimCapture.videoWidth, height: SimCapture.videoHeight)
        let w = SimCapture.videoWidth, h = SimCapture.videoHeight
        // The picture's corner is table; its middle is the page.
        XCTAssertLessThan(luma[2 * w + 2], 110)
        let middle = (h / 2 - 40..<h / 2 + 40).flatMap { v in (w / 2 - 40..<w / 2 + 40).map { luma[v * w + $0] } }
        XCTAssertGreaterThan(middle.max()!, 200, "paper")
        XCTAssertLessThan(middle.min()!, 80, "print")
        // Not blown out, by the app's light check.
        XCTAssertLessThan(luma.filter { $0 >= 250 }.count, luma.count / 100)
    }

    func testATurnedPageLooksDifferentAndTheSamePageDoesNot() throws {
        let k = SimCapture.videoIntrinsics
        let timeline = SimTimeline(SimScript.twoPages)
        let first = timeline.momentAt(segmentNamed: "page 1")
        let second = timeline.momentAt(segmentNamed: "page 2")
        func thumb(_ moment: SimMoment, at time: Double) throws -> [UInt8] {
            let pose = moment.view.pose * SimCapture.tremor(at: time)
            return try thumbnail(moment, pose: pose, intrinsics: k)
        }
        let a = try thumb(first, at: 0), a2 = try thumb(first, at: 0.37), b = try thumb(second, at: 0.5)
        let same = try XCTUnwrap(PagePicture.difference(a, a2))
        let turned = try XCTUnwrap(PagePicture.difference(a, b))
        let tuning = ScanRuleTuning()
        XCTAssertLessThan(same, tuning.rearmPictureDifference / 2, "the same page")
        XCTAssertGreaterThan(turned, tuning.rearmPictureDifference * 1.3, "a turned page")
    }

    func testDepthIsTheTableAtTheCamerasDistance() {
        let k = SimCapture.depthIntrinsics
        let moment = SimTimeline(SimScript.twoPages).momentAt(segmentNamed: "page 1")
        let depth = scene.renderDepth(moment, pose: moment.view.pose, intrinsics: k,
                                      width: SimCapture.depthWidth, height: SimCapture.depthHeight, seed: 3)
        let middle = depth[(SimCapture.depthHeight / 2) * SimCapture.depthWidth + SimCapture.depthWidth / 2]
        XCTAssertEqual(Double(middle), 0.27, accuracy: 0.01)
        XCTAssertFalse(depth.contains { $0 <= 0 || !$0.isFinite })
    }

    func testTheTimelineHoldsUntilTheScansAreDone() {
        var timeline = SimTimeline(SimScript.twoPages)
        XCTAssertEqual(timeline.moment.name, "no page")
        timeline.advance(by: 6 + 2.8 + 10, scansEnded: 0)
        XCTAssertEqual(timeline.moment.name, "page 1", "waits for the first scan")
        timeline.advance(by: 0.1, scansEnded: 1)
        XCTAssertEqual(timeline.moment.name, "page 1 scanned")
        timeline.advance(by: 4.8, scansEnded: 1)
        XCTAssertEqual(timeline.moment.name, "page 1 scanned")
        timeline.advance(by: 0.2, scansEnded: 1)
        XCTAssertEqual(timeline.moment.name, "page 2")
        XCTAssertEqual(timeline.moment.page, 1)
        timeline.advance(by: 100, scansEnded: 1)
        XCTAssertEqual(timeline.moment.name, "page 2")
        timeline.advance(by: 0.1, scansEnded: 2)
        timeline.advance(by: 1000, scansEnded: 2)
        XCTAssertEqual(timeline.moment.name, "page 2 scanned")
        XCTAssertEqual(SimScript.named("two-pages"), SimScript.twoPages)
        XCTAssertNil(SimScript.named("no such script"))
    }

    func testTheARKitTransformGivesBackThePose() {
        let pose = SimScript.overPage.pose
        let arkit = SimCapture.arkitTransform(pose)
        // The capture format's cameraToWorld, as the app writes it.
        let written = arkit * Mat4(r: Mat3(1, 0, 0, 0, -1, 0, 0, 0, -1), t: .zero)
        // In ARKit's world (y up) the camera is 27 cm above the table and looks down.
        XCTAssertEqual(written.t.y, 0.27, accuracy: 1e-9)
        XCTAssertLessThan(written.r.column2.y, -0.99)
    }

    // MARK: The scripts through the scan rules

    func testTwoPagesStartsOneScanPerPageAndNoneInBetween() throws {
        let run = try play(SimScript.twoPages, seconds: 40)
        XCTAssertEqual(run.starts.map(\.segment), ["page 1", "page 2"], "\(run.starts)")
        XCTAssertTrue(run.cues(in: "no page").contains("Point at the page"), "\(run.cues(in: "no page"))")
        XCTAssertTrue(run.cues(in: "page 1 scanned").allSatisfy { $0 == ScanIdle.scannedCue },
                      "\(run.cues(in: "page 1 scanned"))")
        // "Hold still to scan" only shortly before a start.
        for said in run.cueLog where said.cue == "Hold still to scan" {
            let next = run.starts.first { $0.time >= said.time }
            XCTAssertNotNil(next, "\"Hold still to scan\" at \(said.time) s and no start after it")
            if let next { XCTAssertLessThan(next.time - said.time, 1.5) }
        }
    }

    func testAHandOverTheScannedPageStartsNoScan() throws {
        let run = try play(SimScript.handOver, seconds: 20)
        XCTAssertEqual(run.starts.map(\.segment), ["page 1"], "\(run.starts)")
    }

    func testSwingingAwayAndBackScansThePageAgain() throws {
        let run = try play(SimScript.swingAway, seconds: 30)
        XCTAssertEqual(run.starts.map(\.segment), ["page 1", "page 1 again"], "\(run.starts)")
    }

    // MARK: The open book

    func testTheOpenBookDipsAndIsDarkAtItsGutter() throws {
        let moment = SimTimeline(SimScript.openBook).momentAt(segmentNamed: "open book")
        let pose = moment.view.pose
        let k = SimCapture.videoIntrinsics, w = SimCapture.videoWidth, h = SimCapture.videoHeight
        let corners = try XCTUnwrap(scene.bookCorners(pose: pose, intrinsics: k))
        let view = corners.map { SimCapture.viewPoint(Vec2($0.x / Double(w), $0.y / Double(h))) }
        for p in view {
            XCTAssertGreaterThan(p.x, 0.04); XCTAssertLessThan(p.x, 0.96)
            XCTAssertGreaterThan(p.y, 0.04); XCTAssertLessThan(p.y, 0.96)
        }
        let luma = scene.renderLuma(moment, pose: pose, intrinsics: k, width: w, height: h)
        /// Bare paper (between the heading and the text, 26 mm from the top) at x.
        func light(_ x: Double) throws -> Double {
            let p = try XCTUnwrap(k.project(pose.inverseRigid.transformPoint(Vec3(x, SimCapture.bookPageLength / 2 - 0.0045, SimCapture.bookHeight(x)))))
            return Double(luma[Int(p.y) * w + Int(p.x)])
        }
        XCTAssertGreaterThan(try light(-0.003) - light(0.002), 40, "the light steps down at the gutter")
        XCTAssertGreaterThan(try light(0.05), 200, "the right page is light again farther out")
        let kd = SimCapture.depthIntrinsics
        let depth = scene.renderDepth(moment, pose: pose, intrinsics: kd, width: SimCapture.depthWidth, height: SimCapture.depthHeight, seed: 5)
        func paper(_ x: Double) throws -> Double {
            // The mean along the page: a reading's own noise is a millimetre or so.
            let zs = try (-20...20).map { j -> Double in
                let y = Double(j) * 0.004
                let p = try XCTUnwrap(kd.project(pose.inverseRigid.transformPoint(Vec3(x, y, SimCapture.bookHeight(x)))))
                let u = Int(p.x.rounded()), v = Int(p.y.rounded())
                let ray = Vec3((Double(u) - kd.cx) / kd.fx, (Double(v) - kd.cy) / kd.fy, 1) * Double(depth[v * SimCapture.depthWidth + u])
                return pose.transformPoint(ray).z
            }
            return zs.reduce(0, +) / Double(zs.count)
        }
        XCTAssertGreaterThan(try min(paper(-0.025), paper(0.025)) - paper(0), 0.005, "the paper dips at the gutter")
    }

    /// The left page alone is seen for a second, the whole book just before it.
    /// The scan waits for the book. Told nothing of the book, the rules would
    /// have scanned that one page: the script does put the wait to the test.
    func testAnOpenBookIsScannedWholeAndNotOneOfItsPages() throws {
        let run = try play(SimScript.openBook, seconds: 20, finder: BookFinder(scene: scene))
        XCTAssertEqual(run.starts.map(\.segment), ["open book"], "\(run.starts)")
        let without = try play(SimScript.openBook, seconds: 20, finder: BookFinder(scene: scene, saysPart: false))
        XCTAssertEqual(without.starts.first?.segment, "one page covered", "\(without.starts)")
    }

    /// The app's finder on the open book: what Vision would offer, taken from the
    /// truth five times a second, through the outline tracker.
    private final class BookFinder {
        let scene: SimScene
        /// False: the reading does not say that the outline is part of a larger one.
        let saysPart: Bool
        private var tracker = LiveOutlineTracker()
        private var last = -1.0

        init(scene: SimScene, saysPart: Bool = true) {
            self.scene = scene
            self.saysPart = saysPart
        }

        func reading(_ moment: SimMoment, pose: Mat4, at time: Double) -> OutlineReading {
            let k = SimCapture.videoIntrinsics
            if time - last >= 0.19 {
                last = time
                var offered: [[Vec2]] = []
                if moment.thing == .book || moment.thing == .bookRightCovered,
                   let corners = scene.bookCorners(rightPage: moment.thing == .book, pose: pose, intrinsics: k) {
                    offered = [corners.map { Vec2($0.x / Double(SimCapture.videoWidth), $0.y / Double(SimCapture.videoHeight)) }]
                }
                let depth = scene.renderDepth(moment, pose: pose, intrinsics: SimCapture.depthIntrinsics,
                                              width: SimCapture.depthWidth, height: SimCapture.depthHeight, seed: 1)
                tracker.offer(offered, camera: LiveOutline.Camera(intrinsics: SimCapture.depthIntrinsics, width: SimCapture.depthWidth,
                                                                  height: SimCapture.depthHeight, depth: depth), at: time)
            }
            guard tracker.showing(at: time), let shown = tracker.shown else {
                return OutlineReading(found: false, areaShare: 0, touchesEdge: false)
            }
            let points = shown.map { CGPoint(x: $0.x, y: $0.y) }
            return OutlineReading(found: true, areaShare: Float(abs(PageQuad.area(points))),
                                  touchesEdge: shown.contains { $0.x < 0.02 || $0.y < 0.02 || $0.x > 0.98 || $0.y > 0.98 },
                                  extentShare: Float(tracker.extentShare(at: time)), imageCorners: points,
                                  partOfLarger: saysPart && tracker.partOfLarger(at: time))
        }
    }

    private struct Run {
        var starts: [(segment: String, time: Double)] = []
        var cueLog: [(time: Double, segment: String, cue: String)] = []
        func cues(in segment: String) -> [String] {
            cueLog.filter { $0.segment == segment }.map(\.cue)
        }
    }

    /// Plays a script through ScanIdle at ten readings a second, as the
    /// recorder does, with the outline Vision would give taken from the truth.
    /// A scan, once started, runs 1.2 s and ends.
    private func play(_ script: SimScript, seconds: Double, finder: BookFinder? = nil) throws -> Run {
        var timeline = SimTimeline(script)
        var idle = ScanIdle(tuning: ScanRuleTuning())
        idle.setAutoStart(true)
        var run = Run()
        var scansEnded = 0
        var scanEndsAt: Double?
        var lastPose: Mat4?
        var thumbs: [String: [UInt8]] = [:]
        let k = SimCapture.videoIntrinsics
        let dt = 0.1
        var time = 0.0
        while time < seconds {
            if let end = scanEndsAt, time >= end {
                idle.scanEnded()
                scansEnded += 1
                scanEndsAt = nil
            }
            timeline.advance(by: dt, scansEnded: scansEnded)
            let moment = timeline.moment
            let pose = moment.view.pose * SimCapture.tremor(at: time)
            var motion: MotionSample?
            if let last = lastPose {
                let move = (pose.t - last.t).length / dt * 1000
                let turn = Mat3.angleBetween(pose.r, last.r) * 180 / Double.pi / dt
                motion = MotionSample(timestamp: time, angularDegreesPerSecond: Float(turn), translationMMPerSecond: Float(move))
            }
            lastPose = pose
            if scanEndsAt != nil {
                idle.scanFrame()
                time += dt
                continue
            }
            let depth = scene.renderDepth(moment, pose: pose, intrinsics: SimCapture.depthIntrinsics,
                                          width: 64, height: 48, seed: 1)
            let sorted = depth.sorted()
            var outline = OutlineReading(found: false, areaShare: 0, touchesEdge: false)
            if let finder {
                outline = finder.reading(moment, pose: moment.view.pose, at: time)
            } else if let corners = scene.pageCorners(pose: moment.view.pose, intrinsics: k), !moment.hand {
                let image = corners.map { Vec2($0.x / Double(SimCapture.videoWidth), $0.y / Double(SimCapture.videoHeight)) }
                let view = image.map(SimCapture.viewPoint)
                let inView = view.allSatisfy { $0.x >= 0 && $0.x <= 1 && $0.y >= 0 && $0.y <= 1 }
                if inView {
                    let xs = view.map(\.x), ys = view.map(\.y)
                    let key = "\(moment.page ?? -1) \(moment.view.eye)"
                    let thumb = try thumbs[key] ?? thumbnail(moment, pose: moment.view.pose, intrinsics: k)
                    thumbs[key] = thumb
                    let points = image.map { CGPoint(x: $0.x, y: $0.y) }
                    outline = OutlineReading(found: true,
                                             areaShare: Float(abs(PageQuad.area(view.map { CGPoint(x: $0.x, y: $0.y) }))),
                                             touchesEdge: view.contains { $0.x < 0.02 || $0.y < 0.02 || $0.x > 0.98 || $0.y > 0.98 },
                                             extentShare: Float(max(xs.max()! - xs.min()!, ys.max()! - ys.min()!)),
                                             imageCorners: points, thumb: thumb)
                }
            }
            let reading = FrameReading(timestamp: time, trackingNormal: true, exposure: SimCapture.exposureSeconds,
                                       focalVideoPixels: Float(k.fx), motion: motion,
                                       depth: ScanDepthReading(validShare: 1, medianMeters: sorted[sorted.count / 2],
                                                               planeResidualMM: 1),
                                       light: LightReading(meanLuma: 180, blownShare: 0), outline: outline,
                                       stillScale: Float(SimCapture.stillWidth) / Float(SimCapture.videoWidth))
            let outcome = idle.update(reading, pageSeen: outline.found)
            if let cue = outcome.screen.cue, run.cueLog.last?.cue != cue || run.cueLog.last?.segment != moment.name {
                run.cueLog.append((time, moment.name, cue))
            }
            if outcome.start {
                run.starts.append((moment.name, time))
                scanEndsAt = time + 1.2
            }
            time += dt
        }
        return run
    }

    private func thumbnail(_ moment: SimMoment, pose: Mat4, intrinsics k: Intrinsics) throws -> [UInt8] {
        let w = SimCapture.videoWidth, h = SimCapture.videoHeight
        let luma = scene.renderLuma(moment, pose: pose, intrinsics: k, width: w, height: h)
        let corners = try XCTUnwrap(scene.pageCorners(pose: pose, intrinsics: k))
        let points = corners.map { CGPoint(x: $0.x / Double(w), y: $0.y / Double(h)) }
        return PagePicture.sample(corners: points) { x, y in
            luma[min(h - 1, Int(y * Double(h - 1))) * w + min(w - 1, Int(x * Double(w - 1)))]
        }
    }
}

private extension SimTimeline {
    /// The moment at the start of the named segment.
    func momentAt(segmentNamed name: String) -> SimMoment {
        var timeline = SimTimeline(script)
        var guardCount = 0
        while timeline.moment.name != name, guardCount < 100 {
            timeline.advance(by: 0.5, scansEnded: 99)
            guardCount += 1
        }
        return timeline.moment
    }
}

private extension Mat3 {
    /// The angle of the rotation from b to a, radians.
    static func angleBetween(_ a: Mat3, _ b: Mat3) -> Double {
        let m = a * b.transposed
        let c = max(-1, min(1, (m.m00 + m.m11 + m.m22 - 1) / 2))
        return acos(c)
    }
}
