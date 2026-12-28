import XCTest
import FlattenKit

/// The guided sweep's pure parts: which way to slide, where the camera is on the
/// page's plane, which photos to keep, and when a rescan asks for it.
final class GuidedSweepTests: XCTestCase {
    private let DW = 256, DH = 192
    private let f = 190.0

    /// A page 0.33 m from the camera filling the middle of the view, its height above
    /// the plane given in mm by `height(u, v)` with (u, v) in depth pixels from the
    /// middle. Optional tilt (mm of depth per pixel across x) and noise (mm, RMS).
    private func grid(tilt: Double = 0, noiseMM: Double = 0, seed: UInt64 = 3,
                      height: (Double, Double) -> Double) -> SheetDepth {
        var rng = SeededRNG(seed: seed)
        var m = [Float](repeating: 0, count: DW * DH)
        for y in 0..<DH {
            for x in 0..<DW {
                let u = Double(x) - Double(DW) / 2, v = Double(y) - Double(DH) / 2
                var mm = 330 + tilt * u - height(u, v)    // raised paper is nearer the camera
                mm += noiseMM * rng.gaussian()
                m[y * DW + x] = Float(mm / 1000)
            }
        }
        return SheetDepth(width: DW, height: DH, meters: m, confidence: nil,
                          fx: f, fy: f, cx: Double(DW) / 2, cy: Double(DH) / 2)
    }

    /// A tent along a line through the middle at `creaseDeg` in the picture: 8 mm
    /// high at the crease, falling to 0 over 70 pixels each side.
    private func tent(_ creaseDeg: Double, peakMM: Double = 8) -> (Double, Double) -> Double {
        let a = creaseDeg * .pi / 180
        return { u, v in
            let across = -u * sin(a) + v * cos(a)       // distance from the crease line
            return peakMM * max(0, 1 - abs(across) / 70)
        }
    }

    private func degrees(_ r: Double) -> Double { r * 180 / .pi }

    /// The undirected difference of two angles, degrees in [0, 90].
    private func lineGap(_ a: Double, _ b: Double) -> Double {
        let d = abs(SweepPlan.halfTurn(a - b))
        return degrees(min(d, .pi - d))
    }

    func testSlidesAcrossOneCrease() {
        for creaseDeg in [0.0, 30.0, 90.0, 125.0] {
            let depth = grid(tilt: 0.05, noiseMM: 0.7, height: tent(creaseDeg))
            let choice = SweepPlan.chooseDirection(depth: depth, page: nil, verdict: .bent, longSideImageRadians: nil)
            XCTAssertEqual(choice.reason, .acrossCrease, "crease at \(creaseDeg)")
            // At right angles to the crease.
            XCTAssertLessThan(lineGap(choice.imageRadians, (creaseDeg + 90) * .pi / 180), 6, "crease at \(creaseDeg)")
            XCTAssertGreaterThan(choice.relief?.reliefMM ?? 0, 1.5)
        }
    }

    func testPageDirectionIsFromTheLongSide() {
        // The crease runs along the picture's x; the page's long side lies at 30 degrees.
        let depth = grid(noiseMM: 0.5, height: tent(0))
        let long = 30.0 * .pi / 180
        let choice = SweepPlan.chooseDirection(depth: depth, page: nil, verdict: nil, longSideImageRadians: long)
        XCTAssertEqual(choice.reason, .acrossCrease)
        XCTAssertLessThan(lineGap(choice.imageRadians, .pi / 2), 6)
        XCTAssertLessThan(lineGap(choice.pageRadians, .pi / 2 - long), 6)
        let d = choice.pageDirection
        XCTAssertEqual(d.x * d.x + d.y * d.y, 1, accuracy: 1e-9)
    }

    func testCrossingFoldsGoDiagonal() {
        let a = tent(0), b = tent(90)
        let depth = grid(noiseMM: 0.5) { u, v in a(u, v) + b(u, v) }
        let choice = SweepPlan.chooseDirection(depth: depth, page: nil, verdict: .bent, longSideImageRadians: 0)
        XCTAssertEqual(choice.reason, .crossingFolds)
        XCTAssertEqual(degrees(choice.pageRadians), 45, accuracy: 1e-9)
    }

    func testCrumpledGoesDiagonal() {
        let depth = grid(noiseMM: 0.5, height: tent(0))
        let choice = SweepPlan.chooseDirection(depth: depth, page: nil, verdict: .crumpled, longSideImageRadians: 0.2)
        XCTAssertEqual(choice.reason, .crumpled)
        XCTAssertEqual(degrees(choice.pageRadians), 45, accuracy: 1e-9)
        XCTAssertEqual(choice.imageRadians, 0.2 + .pi / 4, accuracy: 1e-9)
    }

    func testFlatPageGoesAlongTheLongSide() {
        let depth = grid(tilt: 0.2, noiseMM: 0.8) { _, _ in 0 }
        let long = 100.0 * .pi / 180
        let choice = SweepPlan.chooseDirection(depth: depth, page: nil, verdict: .flat, longSideImageRadians: long)
        XCTAssertEqual(choice.reason, .longSide)
        XCTAssertEqual(choice.pageRadians, 0, accuracy: 1e-12)
        XCTAssertEqual(choice.imageRadians, long, accuracy: 1e-12)
        XCTAssertLessThan(choice.relief?.reliefMM ?? 99, 1.5)
        // The plane's tilt is taken out, not read as relief: its normal leans along x.
        let n = choice.relief!.normal
        XCTAssertGreaterThan(abs(n.x), 0.1)
    }

    func testNoDepthGoesAlongTheLongSide() {
        let choice = SweepPlan.chooseDirection(depth: nil, page: nil, verdict: nil, longSideImageRadians: nil)
        XCTAssertEqual(choice.reason, .longSide)
        XCTAssertEqual(choice.pageDirection, Vec2(1, 0))
        let turned = choice.turnedQuarter()
        XCTAssertTrue(turned.turned)
        XCTAssertEqual(degrees(turned.pageRadians), 90, accuracy: 1e-9)
    }

    func testPageMaskLeavesTheTableOut() {
        // The page is a raised block in the middle; round it, the table 3 cm lower.
        // Inside the page there is one crease along y. The table's step must not
        // count as relief.
        let crease = tent(90)
        let depth = grid(noiseMM: 0.4) { u, v in
            abs(u) < 90 && abs(v) < 65 ? 30 + crease(u, v) : 0
        }
        var inside = [Bool](repeating: false, count: DW * DH)
        for y in 0..<DH { for x in 0..<DW {
            let u = Double(x) - Double(DW) / 2, v = Double(y) - Double(DH) / 2
            inside[y * DW + x] = abs(u) < 90 && abs(v) < 65
        } }
        let page = SheetPageMask(width: DW, height: DH, inside: inside)
        let choice = SweepPlan.chooseDirection(depth: depth, page: page, verdict: nil, longSideImageRadians: 0)
        XCTAssertEqual(choice.reason, .acrossCrease)
        XCTAssertLessThan(lineGap(choice.pageRadians, 0), 6)
    }

    func testLongSideOfAnOutline() {
        // 200 by 100, turned 20 degrees, corners in order round it.
        let a = 20.0 * .pi / 180
        let ca = cos(a), sa = sin(a)
        let raw: [(Double, Double)] = [(-100, -50), (100, -50), (100, 50), (-100, 50)]
        var pts: [Vec2] = []
        for p in raw {
            let x: Double = p.0 * ca - p.1 * sa
            let y: Double = p.0 * sa + p.1 * ca
            pts.append(Vec2(x, y))
        }
        XCTAssertEqual(degrees(SweepPlan.longSideRadians(corners: pts)!), 20, accuracy: 1e-6)
        // Starting from a short side gives the same line.
        let shifted = Array(pts[1...]) + [pts[0]]
        XCTAssertEqual(degrees(SweepPlan.longSideRadians(corners: shifted)!), 20, accuracy: 1e-6)
        XCTAssertNil(SweepPlan.longSideRadians(corners: Array(pts.prefix(3))))
    }

    func testPageFrameMeasuresOnThePlane() {
        // Camera looking straight down (capture convention: z forward = world -z),
        // at 0.3 m; the page's long side along the picture's x.
        let r = Mat3(1, 0, 0, 0, -1, 0, 0, 0, -1)
        let pose = Mat4(r: r, t: Vec3(0, 0, 0.3))
        let frame = SweepPageFrame(cameraToWorld: pose, normalCamera: Vec3(0, 0, 1),
                                   longSideImageRadians: 0, origin: Vec3(0, 0, 0.3))
        // Moving 20 mm along world x and 7 mm up: 20 mm along the long side.
        let p = frame.point(Vec3(0.020, 0, 0.307))
        XCTAssertEqual(p.x, 20, accuracy: 1e-9)
        XCTAssertEqual(p.y, 0, accuracy: 1e-9)
        // Picture y (down) is world -y here.
        let q = frame.point(Vec3(0, -0.010, 0.3))
        XCTAssertEqual(q.y, 10, accuracy: 1e-9)
    }

    func testPickerSpacingBaselineAndCount() {
        var picker = SweepStillPicker()
        XCTAssertFalse(picker.wantsStill(at: Vec2(10, 0)))
        XCTAssertTrue(picker.wantsStill(at: Vec2(19, 0)))
        // A blurred photo is not kept.
        XCTAssertFalse(picker.offer(Vec2(19, 0), sharp: false))
        XCTAssertTrue(picker.offer(Vec2(19, 0), sharp: true))
        // Too near the last one.
        XCTAssertFalse(picker.offer(Vec2(30, 0), sharp: true))
        XCTAssertEqual(picker.progress(live: Vec2(30, 0)), 0.6, accuracy: 1e-9)
        XCTAssertTrue(picker.offer(Vec2(38, 0), sharp: true))
        XCTAssertFalse(picker.reached)
        XCTAssertLessThan(picker.progress(live: Vec2(52, 0)), 1)
        XCTAssertTrue(picker.offer(Vec2(57, 0), sharp: true))
        XCTAssertTrue(picker.reached)
        XCTAssertEqual(picker.count, 4)
        XCTAssertEqual(picker.baselineMM, 57, accuracy: 1e-9)
        XCTAssertEqual(picker.progress(live: Vec2(57, 0)), 1)
        XCTAssertFalse(picker.wantsStill(at: Vec2(80, 0)))
        XCTAssertEqual(picker.movedDirection, Vec2(1, 0))
    }

    func testPickerNeedsThreePhotosAndStopsAtFive() {
        var picker = SweepStillPicker()
        XCTAssertTrue(picker.offer(Vec2(0, 60), sharp: true))
        XCTAssertFalse(picker.reached, "two photos are not enough, however far apart")
        var tuning = SweepTuning()
        tuning.targetBaselineMM = 500
        var capped = SweepStillPicker(tuning: tuning)
        for k in 1...6 { capped.offer(Vec2(Double(k) * 20, 0), sharp: true) }
        XCTAssertEqual(capped.count, 5)
        XCTAssertTrue(capped.full)
        XCTAssertFalse(capped.reached)
        // Moving the other way gives the same undirected line.
        var back = SweepStillPicker()
        back.offer(Vec2(-20, -20), sharp: true)
        let d = back.movedDirection!
        XCTAssertGreaterThan(d.x, 0)
        XCTAssertEqual(d.x, d.y, accuracy: 1e-9)
    }

    func testRescanAsksOnlyForBentCrumpledOrPoorFlattening() {
        XCTAssertTrue(SweepAsk.wanted(sheetVerdict: "crumpled", flattenFailed: false, mark: "fine", markReason: nil, verdict: "good"))
        XCTAssertTrue(SweepAsk.wanted(sheetVerdict: "bent", flattenFailed: false, mark: "fine", markReason: nil, verdict: "good"))
        XCTAssertFalse(SweepAsk.wanted(sheetVerdict: "flat", flattenFailed: false, mark: "fine", markReason: "", verdict: "good"))
        XCTAssertTrue(SweepAsk.wanted(sheetVerdict: nil, flattenFailed: true, mark: nil, markReason: nil, verdict: nil))
        // A poor flattening asks; a fault of the photo does not.
        XCTAssertTrue(SweepAsk.wanted(sheetVerdict: "flat", flattenFailed: false, mark: "look",
                                      markReason: "The phone or the page moved, so the page may not be quite flat.", verdict: "check"))
        XCTAssertFalse(SweepAsk.wanted(sheetVerdict: "flat", flattenFailed: false, mark: "poor",
                                       markReason: PageMarkReason.blurred, verdict: "retake"))
        XCTAssertFalse(SweepAsk.wanted(sheetVerdict: nil, flattenFailed: false, mark: "poor",
                                       markReason: PageMarkReason.outsidePhoto, verdict: "retake"))
        // Pages made before marks: the old verdict.
        XCTAssertTrue(SweepAsk.wanted(sheetVerdict: nil, flattenFailed: false, mark: nil, markReason: nil, verdict: "check"))
        XCTAssertFalse(SweepAsk.wanted(sheetVerdict: nil, flattenFailed: false, mark: nil, markReason: nil, verdict: "good"))
    }

    func testMarkReasonsAreThePageMarkSentences() {
        // Every photo-fault sentence is a sentence the page mark can give.
        // Nine since 0.31: the ragged or short edge (PageMarkReason.edgeRagged) joined them.
        // Ten since 0.47: a shadow across an open book (PageMarkReason.shadow).
        // Twelve since 0.50: something round the page, and paper of uneven tone (PaperTone.swift).
        // Thirteen since 0.52: more paper beyond a side (PageMarkReason.pageBeyond), which a sweep would not bring in.
        XCTAssertEqual(PageMarkReason.photoFaults.count, 13)
        for s in PageMarkReason.photoFaults { XCTAssertTrue(s.hasSuffix("."), s) }
    }
    func testManifestReadsTheSweepAndOldManifestsStillRead() throws {
        let old = #"{"formatVersion": 2, "source": "arkit", "depthEncoding": "uint16_0.05mm", "depthFrames": [], "stills": []}"#
        let a = try CaptureManifest.decode(from: Data(old.utf8))
        XCTAssertNil(a.sweep)
        let new = #"{"formatVersion": 2, "source": "arkit", "depthEncoding": "uint16_0.05mm", "depthFrames": [], "stills": [],"#
            + #" "sweep": {"asked": true, "baselineMM": 54.2, "direction": [0.7071, 0.7071], "stillCount": 4,"#
            + #" "reached": true, "reason": "crumpled", "anchorStillIndex": 1, "stillIndices": [1, 2, 3, 4],"#
            + #" "endedBy": "reached", "rejectedStills": 2, "unknownKey": 3}}"#
        let b = try CaptureManifest.decode(from: Data(new.utf8))
        XCTAssertEqual(b.sweep?.baselineMM, 54.2)
        XCTAssertEqual(b.sweep?.stillIndices, [1, 2, 3, 4])
        XCTAssertEqual(b.sweep?.reason, "crumpled")
        XCTAssertEqual(b.sweep?.reached, true)
        // A sweep that never began has no direction.
        let none = #"{"formatVersion": 2, "source": "arkit", "depthFrames": [], "stills": [],"#
            + #" "sweep": {"asked": true, "baselineMM": 0, "stillCount": 0, "reached": false, "endedBy": "notStarted"}}"#
        let c = try CaptureManifest.decode(from: Data(none.utf8))
        XCTAssertNil(c.sweep?.direction)
        XCTAssertEqual(c.sweep?.endedBy, "notStarted")
    }
    func testFarEndOfAShortSlideIsKept() {
        var picker = SweepStillPicker()
        picker.offer(Vec2(20, 0), sharp: true)
        // The phone stopped at 31 mm: too near the last photo for the spacing rule,
        // but it is the far end.
        XCTAssertFalse(picker.wantsStill(at: Vec2(31, 0)))
        XCTAssertTrue(picker.wantsFarEnd(at: Vec2(31, 0)))
        XCTAssertFalse(picker.wantsFarEnd(at: Vec2(24, 0)), "not far enough past the last photo")
        XCTAssertFalse(picker.offerFarEnd(Vec2(31, 0), sharp: false))
        XCTAssertTrue(picker.offerFarEnd(Vec2(31, 0), sharp: true))
        XCTAssertEqual(picker.farthestMM, 31, accuracy: 1e-9)
        XCTAssertEqual(picker.baselineMM, 31, accuracy: 1e-9)
        XCTAssertFalse(picker.reached)
        // A place nearer the page photo than the farthest adds nothing.
        XCTAssertFalse(picker.offerFarEnd(Vec2(-10, 0), sharp: true))
    }
}
