import XCTest
import Foundation
@testable import FlattenKit

/// The live outline judged in the world (LiveOutline): synthetic cameras look
/// at synthetic pages, depth is rendered by casting each depth pixel's ray at
/// the surface, and the candidates are four corners in the picture.
final class LiveOutlineTests: XCTestCase {
    // A LiDAR depth raster and a lens of about 67° across, as on an iPhone.
    static let width = 256
    static let height = 192
    static let lens = Intrinsics(fx: 193, fy: 193, cx: 127.5, cy: 95.5)

    /// A sheet in front of the camera (at the origin, +z forward, +y down):
    /// its centre `distance` away, tipped `tiltDegrees` about the picture's
    /// across axis and turned `turnDegrees` about the view axis. `lift(x, y)`
    /// raises the sheet off its plane toward the camera (x, y in metres from
    /// its centre); the table around it is the plane itself.
    struct Scene {
        var frame: PlaneFrame
        var halfWidth: Double
        var halfHeight: Double
        var lift: (Double, Double) -> Double

        init(width: Double, height: Double, distance: Double = 0.32, tiltDegrees: Double = 0,
             turnDegrees: Double = 0, lift: @escaping (Double, Double) -> Double = { _, _ in 0 }) {
            let tilt = Mat3.rotation(axis: Vec3(1, 0, 0), angle: tiltDegrees * .pi / 180)
            let turn = Mat3.rotation(axis: Vec3(0, 0, 1), angle: turnDegrees * .pi / 180)
            let turned = turn * tilt
            let normal = turned * Vec3(0, 0, -1)
            frame = PlaneFrame(origin: Vec3(0, 0, distance), e1: turned * Vec3(1, 0, 0),
                               e2: turned * Vec3(0, 1, 0), n: normal)
            halfWidth = width / 2
            halfHeight = height / 2
            self.lift = lift
        }

        func height(_ x: Double, _ y: Double) -> Double {
            abs(x) <= halfWidth && abs(y) <= halfHeight ? lift(x, y) : 0
        }

        func world(_ x: Double, _ y: Double) -> Vec3 {
            frame.toWorld(Vec3(x, y, height(x, y)))
        }

        /// A point on the sheet (metres from its centre) in the picture, 0…1.
        func picture(_ x: Double, _ y: Double) -> Vec2 {
            let p = LiveOutlineTests.lens.project(world(x, y))!
            return Vec2((p.x + 0.5) / Double(LiveOutlineTests.width), (p.y + 0.5) / Double(LiveOutlineTests.height))
        }

        /// The sheet's corners (or a part's, given as a share of the half
        /// sizes from -1 to 1) in the picture.
        func corners(left: Double = -1, right: Double = 1, top: Double = -1, bottom: Double = 1) -> [Vec2] {
            [picture(left * halfWidth, top * halfHeight), picture(right * halfWidth, top * halfHeight),
             picture(right * halfWidth, bottom * halfHeight), picture(left * halfWidth, bottom * halfHeight)]
        }

        /// Depth along the camera axis for every depth pixel.
        func depth() -> [Float] {
            var out = [Float](repeating: 0, count: LiveOutlineTests.width * LiveOutlineTests.height)
            for v in 0..<LiveOutlineTests.height {
                for u in 0..<LiveOutlineTests.width {
                    let ray = LiveOutlineTests.lens.ray(u: Double(u), v: Double(v))
                    out[v * LiveOutlineTests.width + u] = Float(hit(ray))
                }
            }
            return out
        }

        /// Where a ray (z = 1) meets the surface, as z.
        private func hit(_ ray: Vec3) -> Double {
            func gap(_ t: Double) -> Double {
                let local = frame.toLocal(ray * t)
                return local.z - height(local.x, local.y)
            }
            var near = 0.05, far = 3.0
            for _ in 0..<50 {
                let mid = (near + far) / 2
                if gap(mid) > 0 { near = mid } else { far = mid }
            }
            return (near + far) / 2
        }

        func camera(withDepth: Bool = true) -> LiveOutline.Camera {
            LiveOutline.Camera(intrinsics: LiveOutlineTests.lens, width: LiveOutlineTests.width,
                               height: LiveOutlineTests.height, depth: withDepth ? depth() : nil)
        }
    }

    static let letterWidth = 0.2159
    static let letterHeight = 0.2794

    // MARK: The owner's case: square in the picture is not square in the world

    func testTiltedRectangleBeatsAShapeThatLooksSquarerInThePicture() {
        let scene = Scene(width: Self.letterWidth, height: Self.letterHeight, tiltDegrees: 35)
        let camera = scene.camera()
        let truth = scene.corners()
        // A shape square in the picture, over the page's bounding box: a
        // trapezoid in the world, on the same flat surface.
        let xs = truth.map(\.x), ys = truth.map(\.y)
        let box = [Vec2(xs.min()!, ys.min()!), Vec2(xs.max()!, ys.min()!),
                   Vec2(xs.max()!, ys.max()!), Vec2(xs.min()!, ys.max()!)]
        let pictureTruth = LiveOutline.judge(truth, camera: LiveOutline.Camera(
            intrinsics: Self.lens, width: Self.width, height: Self.height))
        let pictureBox = LiveOutline.judge(box, camera: LiveOutline.Camera(
            intrinsics: Self.lens, width: Self.width, height: Self.height))
        // In the picture alone, the box is the squarer of the two.
        XCTAssertLessThan(pictureBox.worstCornerDegrees, pictureTruth.worstCornerDegrees)

        let choice = LiveOutline.choose([box, truth], camera: camera, shown: nil)
        XCTAssertEqual(choice.chosen, 1)
        let page = choice.judged[1], skew = choice.judged[0]
        XCTAssertEqual(page.source, .depthPlane)
        XCTAssertLessThan(page.worstCornerDegrees, 2)
        XCTAssertGreaterThan(page.worstSideRatio, 0.97)
        XCTAssertEqual(page.shortestSideMeters, Self.letterWidth, accuracy: 0.004)
        XCTAssertEqual(page.longestSideMeters, Self.letterHeight, accuracy: 0.004)
        XCTAssertGreaterThan(page.shape, 0.95)
        // In the world the box is a trapezoid: its far side is the longer.
        XCTAssertGreaterThan(skew.worstCornerDegrees, 10)
        XCTAssertLessThan(skew.worstSideRatio, 0.75)
        // Not absurd, so not refused outright; it loses to the page.
        XCTAssertLessThan(skew.shape, 0.85 * page.shape)
    }

    func testMildlyCurledLetterStillPasses() {
        // Both long edges curl up 1.5 cm, the page seen 10° off straight down.
        let half = Self.letterWidth / 2
        let scene = Scene(width: Self.letterWidth, height: Self.letterHeight, tiltDegrees: 10, turnDegrees: 8) { x, _ in
            0.015 * (x / half) * (x / half)
        }
        let judged = LiveOutline.judge(scene.corners(), camera: scene.camera())
        XCTAssertNil(judged.fault)
        XCTAssertEqual(judged.source, .depthPlane)
        XCTAssertTrue(judged.acceptable, "\(judged)")
        XCTAssertGreaterThan(judged.shape, 0.7)
    }

    // MARK: A prior, not a gate

    /// Points on the scene's surface (metres from its centre) in the picture.
    func shape(_ scene: Scene, _ points: [(Double, Double)]) -> [Vec2] {
        points.map { scene.picture($0.0, $0.1) }
    }

    /// A page that is honestly not a rectangle in the world, as a bowed book
    /// page or a trimmed sheet: corners of 75° and 105°. It is shown.
    func testAModeratelyOffSquarePageIsAcceptedAndShown() {
        let scene = Scene(width: 0.4, height: 0.4, tiltDegrees: 4)
        let camera = scene.camera()
        let height = 0.23
        let slant = height * tan(15 * Double.pi / 180)
        // One slanted side (two square corners, one 75°, one 105°).
        let oneSide = shape(scene, [(-0.15 + slant, -height / 2), (0.15, -height / 2), (0.15, height / 2), (-0.15, height / 2)])
        // Both sides slanted (75°, 75°, 105°, 105°).
        let both = shape(scene, [(-0.15 + slant, -height / 2), (0.15 - slant, -height / 2), (0.15, height / 2), (-0.15, height / 2)])
        for (name, corners) in [("one side", oneSide), ("both sides", both)] {
            let judged = LiveOutline.judge(corners, camera: camera)
            XCTAssertNil(judged.fault, name)
            XCTAssertEqual(judged.worstCornerDegrees, 15, accuracy: 1, name)
            XCTAssertTrue(judged.acceptable, "\(name): \(judged)")
            var tracker = LiveOutlineTracker(lingerSeconds: 0.45, freshSeconds: 0.8)
            let choice = tracker.offer([corners], camera: camera, at: 0)
            XCTAssertEqual(choice.chosen, 0, name)
            XCTAssertTrue(tracker.showing(at: 0), name)
        }
        XCTAssertGreaterThan(LiveOutline.judge(oneSide, camera: camera).shape, 0.75)
    }

    /// The owner's oddity: extremely acute corners while the phone was held
    /// nearly parallel to the page. Such a shape is no page and is refused,
    /// though it passes every check in the picture.
    func testAnExtremeAngleShapeIsRefusedWhenTheCameraIsNearlyParallel() {
        let scene = Scene(width: 0.5, height: 0.5, tiltDegrees: 3)
        let camera = scene.camera()
        // A parallelogram 30 by 8 cm with corners of 40° and 140°.
        let lean = 0.08 * cos(40 * Double.pi / 180)
        let rise = 0.08 * sin(40 * Double.pi / 180)
        let corners = shape(scene, [(-0.15, -rise / 2), (0.15, -rise / 2), (0.15 + lean, rise / 2), (-0.15 + lean, rise / 2)])
        let judged = LiveOutline.judge(corners, camera: camera)
        XCTAssertNil(judged.fault, "passes in the picture")
        XCTAssertEqual(judged.worstCornerDegrees, 50, accuracy: 2)
        XCTAssertFalse(judged.acceptable, "\(judged)")
        // Beside a modestly off-square real page, the page is chosen.
        let slant = 0.2 * tan(10 * Double.pi / 180)
        let page = shape(scene, [(-0.1 + slant, -0.1), (0.1, -0.1), (0.1, 0.1), (-0.1, 0.1)])
        XCTAssertEqual(LiveOutline.choose([corners, page], camera: camera, shown: corners).chosen, 1)
    }

    func testDiagonalSliverFails() {
        let scene = Scene(width: Self.letterWidth, height: Self.letterHeight)
        let page = scene.corners()
        // From the page's top-left to its bottom-right, a finger wide.
        let a = page[0], c = page[2]
        let across = Vec2(-(c.y - a.y), c.x - a.x)
        let length = hypot(across.x, across.y)
        let step = Vec2(across.x / length * 0.02, across.y / length * 0.02)
        let sliver = [Vec2(a.x - step.x, a.y - step.y), Vec2(a.x + step.x, a.y + step.y),
                      Vec2(c.x + step.x, c.y + step.y), Vec2(c.x - step.x, c.y - step.y)]
        let judged = LiveOutline.judge(sliver, camera: scene.camera())
        XCTAssertFalse(judged.acceptable, "\(judged)")
        let choice = LiveOutline.choose([sliver], camera: scene.camera(), shown: nil)
        XCTAssertNil(choice.chosen)
    }

    // MARK: Open books (the owner's 0.22 recording)

    /// An open book 30 × 23 cm, its pages rising 2.5 cm from the gutter and
    /// falling to 0.5 cm at the outer edges, seen in landscape a little tipped.
    func bookScene(distance: Double = 0.34) -> Scene {
        let pageWidth = 0.15
        return Scene(width: 2 * pageWidth, height: 0.23, distance: distance, tiltDegrees: 8, turnDegrees: 3) { x, _ in
            let along = abs(x) / pageWidth
            return 0.025 * sin(.pi * min(1, along) * 0.8) + 0.005 * along
        }
    }

    func testBookSpreadIsPreferredToOnePageAndTheTriangleIsRefused() {
        let book = bookScene()
        let camera = book.camera()
        let spread = book.corners()
        let rightPage = book.corners(left: 0)
        // The diagonal triangle across the left page: top-outer corner, the
        // gutter's top, the gutter's foot, and a fourth corner on the diagonal.
        let topOuter = book.picture(-book.halfWidth, -book.halfHeight)
        let gutterTop = book.picture(0, -book.halfHeight)
        let gutterFoot = book.picture(0, book.halfHeight)
        let onDiagonal = Vec2((topOuter.x + gutterFoot.x) / 2, (topOuter.y + gutterFoot.y) / 2)
        let triangle = [topOuter, gutterTop, gutterFoot, onDiagonal]

        let choice = LiveOutline.choose([triangle, rightPage, spread], camera: camera, shown: nil)
        XCTAssertNotNil(choice.judged[0].fault)
        XCTAssertFalse(choice.judged[0].acceptable)
        XCTAssertTrue(choice.judged[1].acceptable, "\(choice.judged[1])")
        XCTAssertTrue(choice.judged[2].acceptable, "\(choice.judged[2])")
        XCTAssertEqual(choice.chosen, 2)

        // Showing the right page, the spread coming into view takes over.
        let fromPage = LiveOutline.choose([rightPage, spread], camera: camera, shown: rightPage)
        XCTAssertEqual(fromPage.chosen, 1)
    }

    func testTheSpreadStaysChosenFrameAfterFrame() {
        let book = bookScene()
        let camera = book.camera()
        var tracker = LiveOutlineTracker(lingerSeconds: 0.45, freshSeconds: 0.8)
        var rng = SeededRNG(seed: 7)
        var moves: [Double] = []
        for frame in 0..<30 {
            // Vision's corners wobble by up to half a percent of the picture.
            func wobble(_ corners: [Vec2]) -> [Vec2] {
                corners.map { Vec2($0.x + (rng.uniform() - 0.5) * 0.01, $0.y + (rng.uniform() - 0.5) * 0.01) }
            }
            // The order Vision lists the three in changes; the triangle comes and goes.
            var candidates = [wobble(book.corners(left: 0)), wobble(book.corners())]
            if frame % 3 == 0 { candidates.reverse() }
            if frame % 2 == 0 {
                let a = book.picture(-book.halfWidth, -book.halfHeight)
                let b = book.picture(0, -book.halfHeight), c = book.picture(0, book.halfHeight)
                candidates.insert([a, b, c, Vec2((a.x + c.x) / 2, (a.y + c.y) / 2)], at: 0)
            }
            let before = tracker.chosen
            let choice = tracker.offer(candidates, camera: camera, at: Double(frame) * 0.16)
            if let before, let now = tracker.chosen {
                moves.append(LiveOutline.largestCornerMove(now, before))
            }
            // Always the whole spread: its left edge is in the left part of the picture.
            XCTAssertNotNil(choice.corners)
            XCTAssertLessThan(choice.corners!.map(\.x).min()!, 0.35, "frame \(frame)")
        }
        XCTAssertLessThan(moves.max() ?? 1, 0.03)
    }

    func testTheRightPageAloneIsShownWhenItIsAllThereIs() {
        let book = bookScene()
        let choice = LiveOutline.choose([book.corners(left: 0)], camera: book.camera(), shown: nil)
        XCTAssertEqual(choice.chosen, 0)
    }

    // MARK: Degenerate shapes

    func testDegenerateShapesAreRefusedInThePicture() {
        let square = [Vec2(0.2, 0.2), Vec2(0.8, 0.2), Vec2(0.8, 0.8), Vec2(0.2, 0.8)]
        XCTAssertNil(LiveOutline.pictureFault(square))
        // Two corners on top of each other: a triangle.
        XCTAssertNotNil(LiveOutline.pictureFault([Vec2(0.2, 0.2), Vec2(0.8, 0.2), Vec2(0.8, 0.8), Vec2(0.805, 0.8)]))
        // A corner nearly straight: drawn, it reads as a triangle.
        XCTAssertNotNil(LiveOutline.pictureFault([Vec2(0.2, 0.2), Vec2(0.8, 0.2), Vec2(0.5, 0.52), Vec2(0.2, 0.8)]))
        // Bent inward (a dart).
        XCTAssertNotNil(LiveOutline.pictureFault([Vec2(0.2, 0.2), Vec2(0.8, 0.2), Vec2(0.4, 0.4), Vec2(0.2, 0.8)]))
        // Sides crossing (a bow tie).
        XCTAssertNotNil(LiveOutline.pictureFault([Vec2(0.2, 0.2), Vec2(0.8, 0.8), Vec2(0.8, 0.2), Vec2(0.2, 0.8)]))
        // A corner far past the picture's edge.
        XCTAssertNotNil(LiveOutline.pictureFault([Vec2(0.2, 0.2), Vec2(1.3, 0.2), Vec2(0.8, 0.8), Vec2(0.2, 0.8)]))
        // Convex but filling little of its enclosing rectangle: a kite pinched
        // to a near-triangle.
        let kite = [Vec2(0.2, 0.2), Vec2(0.8, 0.25), Vec2(0.3, 0.32), Vec2(0.25, 0.8)]
        XCTAssertLessThan(LiveOutline.fillOfEnclosingRectangle(kite), 0.6)
        XCTAssertNotNil(LiveOutline.pictureFault(kite))
        XCTAssertNotNil(LiveOutline.pictureFault([Vec2(0.2, 0.2), Vec2(0.8, 0.2), Vec2(0.8, 0.8)]))
    }

    func testCornersListedFromAnotherStartAreMatchedToTheShownOutline() {
        let shown = [Vec2(0.2, 0.2), Vec2(0.8, 0.2), Vec2(0.8, 0.8), Vec2(0.2, 0.8)]
        let listed = [Vec2(0.81, 0.79), Vec2(0.21, 0.8), Vec2(0.2, 0.21), Vec2(0.79, 0.2)]
        let turned = LiveOutline.aligned(listed, to: shown)
        XCTAssertLessThan(LiveOutline.largestCornerMove(turned, shown), 0.02)
    }

    // MARK: Without depth

    func testWithoutDepthThePictureShapeIsJudged() {
        let scene = Scene(width: Self.letterWidth, height: Self.letterHeight)
        let camera = scene.camera(withDepth: false)
        let page = LiveOutline.judge(scene.corners(), camera: camera)
        XCTAssertEqual(page.source, .pictureOnly)
        XCTAssertTrue(page.acceptable)
        let leaning = [Vec2(0.2, 0.3), Vec2(0.7, 0.3), Vec2(0.85, 0.5), Vec2(0.35, 0.5)]
        XCTAssertFalse(LiveOutline.judge(leaning, camera: camera).acceptable)
    }

    func testTooLargeForPaperIsNotAPage() {
        // A table top a metre and a half across.
        let table = Scene(width: 1.5, height: 0.9, distance: 1.2)
        let judged = LiveOutline.judge(table.corners(), camera: table.camera())
        XCTAssertGreaterThan(judged.longestSideMeters, 1.0)
        XCTAssertFalse(judged.acceptable)
    }

    func testAShapeOverTwoSurfacesIsNotFlat() {
        // A box 15 cm tall standing on the left half of the view: the shape's
        // inside is half box top, half table.
        let scene = Scene(width: 0.2, height: 0.5, distance: 0.4) { _, _ in 0.15 }
        var shifted = scene
        shifted.frame.origin = Vec3(-0.1, 0, 0.4)
        let camera = shifted.camera()
        let corners = [Vec2(0.25, 0.2), Vec2(0.75, 0.2), Vec2(0.75, 0.8), Vec2(0.25, 0.8)]
        let judged = LiveOutline.judge(corners, camera: camera)
        XCTAssertFalse(judged.acceptable, "\(judged)")
    }

    // MARK: Over time, and what the hints see

    func testLastGoodOutlineLingersThenNone() {
        let scene = Scene(width: Self.letterWidth, height: Self.letterHeight)
        let camera = scene.camera()
        let wild = [Vec2(0.1, 0.1), Vec2(0.9, 0.3), Vec2(0.85, 0.35), Vec2(0.12, 0.15)]
        var tracker = LiveOutlineTracker(lingerSeconds: 0.45, freshSeconds: 0.8)
        tracker.offer([scene.corners()], camera: camera, at: 0)
        XCTAssertTrue(tracker.showing(at: 0))
        tracker.offer([wild], camera: camera, at: 0.16)
        tracker.offer([wild], camera: camera, at: 0.32)
        XCTAssertTrue(tracker.showing(at: 0.32))
        tracker.offer([wild], camera: camera, at: 0.48)
        XCTAssertFalse(tracker.showing(at: 0.48))
        XCTAssertTrue(tracker.answered(at: 0.48))
    }

    /// Hints and the automatic start act on the reading the finder gives; it
    /// says "found" only for an outline that passed. A stream of poor shapes
    /// neither coaches nor starts; the page itself then starts the scan.
    func testPoorOutlinesNeitherCoachNorStart() {
        let scene = Scene(width: Self.letterWidth, height: Self.letterHeight)
        let camera = scene.camera()
        let a = scene.picture(-scene.halfWidth, -scene.halfHeight)
        let c = scene.picture(0, scene.halfHeight)
        let triangle = [a, scene.picture(0, -scene.halfHeight), c, Vec2((a.x + c.x) / 2, (a.y + c.y) / 2)]
        // A parallelogram leaning 45° in the picture, the phone held level
        // above the table: 45° corners in the world too.
        let leaning = [Vec2(0.2, 0.3), Vec2(0.7, 0.3), Vec2(0.85, 0.5), Vec2(0.35, 0.5)]
        var tracker = LiveOutlineTracker(lingerSeconds: 0.45, freshSeconds: 0.8)
        var idle = ScanIdle(tuning: ScanRuleTuning())
        idle.setAutoStart(true)
        let coaching = ["Hold still to scan", "Hold still, then tap", "Move closer", "Move back a little",
                        "Now move a little to the side"]
        var started: Double?
        for i in 0..<120 {
            let t = Double(i) * 0.1
            let good = i >= 60
            if i % 2 == 0 {
                tracker.offer(good ? [triangle, scene.corners()] : [triangle, leaning], camera: camera, at: t)
            }
            var reading = FrameReading(
                timestamp: t, trackingNormal: true, exposure: 0.009, focalVideoPixels: 1395,
                motion: MotionSample(timestamp: t, angularDegreesPerSecond: 0.8, translationMMPerSecond: 3),
                depth: ScanDepthReading(validShare: 1, medianMeters: 0.32, planeResidualMM: 1),
                light: LightReading(meanLuma: 128, blownShare: 0))
            let showing = tracker.showing(at: t)
            if tracker.answered(at: t) {
                reading.outline = showing
                    ? OutlineReading(found: true, areaShare: 0.4, touchesEdge: false, extentShare: 0.7,
                                     imageCorners: (tracker.chosen ?? []).map { CGPoint(x: $0.x, y: $0.y) })
                    : OutlineReading(found: false, areaShare: 0, touchesEdge: false)
            }
            let out = idle.update(reading, pageSeen: showing)
            if !good {
                XCTAssertFalse(showing, "t \(t)")
                XCTAssertFalse(out.start, "t \(t)")
                if let cue = out.screen.cue { XCTAssertFalse(coaching.contains(cue), "t \(t): \(cue)") }
            }
            if out.start { started = t; break }
        }
        XCTAssertNotNil(started)
        XCTAssertGreaterThanOrEqual(started ?? 0, 6)
    }

    /// A photo or a table printed on the page is a rectangle too. Found
    /// alone in a frame (Vision missed the page's own edge), it does not
    /// replace the page's outline while the page itself passed lately.
    func testSomethingOnThePageDoesNotReplaceIt() {
        let scene = Scene(width: Self.letterWidth, height: Self.letterHeight, tiltDegrees: 5)
        let camera = scene.camera()
        let page = scene.corners()
        let photo = shape(scene, [(0.02, 0.06), (0.08, 0.06), (0.08, 0.11), (0.02, 0.11)])
        let table = shape(scene, [(-0.08, -0.06), (0.08, -0.06), (0.08, 0.02), (-0.08, 0.02)])
        var tracker = LiveOutlineTracker(lingerSeconds: 0.45, freshSeconds: 0.8)
        XCTAssertEqual(tracker.offer([photo, page, table], camera: camera, at: 0).chosen, 1)
        var time = 0.0
        while time < 1.4 {
            time += 0.16
            let choice = tracker.offer(Int(time * 10) % 2 == 0 ? [photo] : [table, photo], camera: camera, at: time)
            XCTAssertTrue(choice.keptOuter, "t \(time)")
            XCTAssertTrue(tracker.showing(at: time))
            XCTAssertLessThan(LiveOutline.largestCornerMove(tracker.chosen!, page), 1e-9)
        }
        // The page seen again starts the hold afresh.
        XCTAssertFalse(tracker.offer([page, photo], camera: camera, at: time + 0.16).keptOuter)
        // Long after the page itself was last seen, what is found is shown.
        let later = time + 0.16 + 1.6
        tracker.offer([photo], camera: camera, at: later - 0.3)
        let choice = tracker.offer([photo], camera: camera, at: later)
        XCTAssertFalse(choice.keptOuter)
        XCTAssertLessThan(LiveOutline.largestCornerMove(tracker.chosen!, LiveOutline.aligned(photo, to: tracker.chosen!)), 1e-9)
    }

    // MARK: The simulated session

    /// The app's simulated session (UI tour) draws a Letter page and renders
    /// its depth with the same lens: its page must pass, or the tour's scan
    /// screen would show no outline.
    func testTheSimulatedPagePasses() throws {
        let scene = SimScene()
        var timeline = SimTimeline(SimScript.twoPages)
        var steps = 0
        while timeline.moment.name != "page 1", steps < 100 {
            timeline.advance(by: 0.5, scansEnded: 99)
            steps += 1
        }
        let moment = timeline.moment
        let pose = moment.view.pose
        let depth = scene.renderDepth(moment, pose: pose, intrinsics: SimCapture.depthIntrinsics,
                                      width: SimCapture.depthWidth, height: SimCapture.depthHeight, seed: 3)
        let pixels = try XCTUnwrap(scene.pageCorners(pose: pose, intrinsics: SimCapture.videoIntrinsics))
        let videoWidth = Double(SimCapture.videoWidth)
        let videoHeight = Double(SimCapture.videoHeight)
        let corners: [Vec2] = pixels.map { (p: Vec2) -> Vec2 in
            let x: Double = (p.x + 0.5) / videoWidth
            let y: Double = (p.y + 0.5) / videoHeight
            return Vec2(x, y)
        }
        let camera = LiveOutline.Camera(intrinsics: SimCapture.depthIntrinsics, width: SimCapture.depthWidth,
                                        height: SimCapture.depthHeight, depth: depth)
        let judged = LiveOutline.judge(corners, camera: camera)
        XCTAssertEqual(judged.source, LiveOutline.Source.depthPlane)
        XCTAssertTrue(judged.acceptable, "\(judged)")
        XCTAssertEqual(judged.longestSideMeters, SimCapture.pageLength, accuracy: 0.01)
    }

    // MARK: Cost

    func testCostPerFrameIsSmall() {
        let book = bookScene()
        let camera = book.camera()
        let candidates = [book.corners(), book.corners(left: 0), book.corners(right: 0),
                          [Vec2(0.1, 0.1), Vec2(0.9, 0.1), Vec2(0.9, 0.9), Vec2(0.1, 0.9)],
                          [Vec2(0.3, 0.2), Vec2(0.9, 0.25), Vec2(0.7, 0.8), Vec2(0.25, 0.6)],
                          [Vec2(0.2, 0.3), Vec2(0.6, 0.3), Vec2(0.6, 0.7), Vec2(0.2, 0.7)]]
        let rounds = 200
        let start = Date()
        var chosen = 0
        for _ in 0..<rounds {
            if LiveOutline.choose(candidates, camera: camera, shown: candidates[0]).chosen != nil { chosen += 1 }
        }
        let perFrame = Date().timeIntervalSince(start) / Double(rounds) * 1000
        print("LiveOutline: \(String(format: "%.3f", perFrame)) ms per frame for six candidates")
        XCTAssertEqual(chosen, rounds)
        XCTAssertLessThan(perFrame, 20)
    }
}
