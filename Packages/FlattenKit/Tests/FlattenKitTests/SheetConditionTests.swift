import XCTest
import FlattenKit

/// Synthetic frames: a light page on a dark desk, 640x480 picture, 256x192 depth.
final class SheetConditionTests: XCTestCase {
    private let W = 640, H = 480, DW = 256, DH = 192
    private let focal = 200.0

    private enum Shade { case even, fold, facets }
    private enum Relief { case flat, tent }

    /// Page centred, turned by `turnDeg`, 300x240 picture pixels, ruled with print
    /// lines along its own edges. Returns the picture and the page's corners.
    private func picture(turnDeg: Double, shade: Shade, seed: UInt64 = 1) -> (SheetLuma, [(x: Double, y: Double)]) {
        let a = turnDeg * .pi / 180, ca = cos(a), sa = sin(a)
        let cx = Double(W) / 2, cy = Double(H) / 2, hw = 150.0, hh = 120.0
        var rng = SeededRNG(seed: seed)
        let seeds: [(Double, Double, Float)] = (0..<160).map { _ in
            (rng.uniform() * 2 * hw - hw, rng.uniform() * 2 * hh - hh, Float(0.72 + 0.28 * rng.uniform()))
        }
        var v = [Float](repeating: 0, count: W * H)
        for y in 0..<H {
            for x in 0..<W {
                let dx = Double(x) - cx, dy = Double(y) - cy
                let u = dx * ca + dy * sa, w = -dx * sa + dy * ca
                guard abs(u) < hw, abs(w) < hh else { v[y * W + x] = 55; continue }
                var light: Float = 225 + Float(u / hw) * 6        // a little light falloff along the page
                switch shade {
                case .even: break
                case .fold:                                       // one crease across the middle
                    if u >= 0 { light *= 0.8 }
                case .facets:                                     // crumpled: facets facing every way
                    var best = Double.infinity, f: Float = 1
                    for s in seeds {
                        let d = (u - s.0) * (u - s.0) + (w - s.1) * (w - s.1)
                        if d < best { best = d; f = s.2 }
                    }
                    light *= f
                }
                // Print: a dark line every 12 pixels, 2 thick, inside a margin.
                let ink = abs(u) < hw - 25 && abs(w) < hh - 20 && (w + hh).truncatingRemainder(dividingBy: 12) < 2
                v[y * W + x] = ink ? light * 0.25 : light
            }
        }
        let corners = [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh)].map { p in
            (x: cx + p.0 * ca - p.1 * sa, y: cy + p.0 * sa + p.1 * ca)
        }
        return (SheetLuma(width: W, height: H, values: v), corners)
    }

    /// Depth of the same view: desk at 0.36 m, the page above it at 0.35 m, flat or
    /// raised in a tent along its crease (the crease runs across the page at u = 0).
    private func depth(turnDeg: Double, relief: Relief) -> SheetDepth {
        let a = turnDeg * .pi / 180, ca = cos(a), sa = sin(a)
        let s = Double(W) / Double(DW)
        var m = [Float](repeating: 0, count: DW * DH)
        for y in 0..<DH {
            for x in 0..<DW {
                let dx = Double(x) * s - Double(W) / 2, dy = Double(y) * s - Double(H) / 2
                let u = dx * ca + dy * sa, w = -dx * sa + dy * ca
                var z = 0.36
                if abs(u) < 150, abs(w) < 120 {
                    z = 0.35
                    if relief == .tent { z -= 0.025 * (1 - abs(u) / 150) }
                }
                m[y * DW + x] = Float(z)
            }
        }
        return SheetDepth(width: DW, height: DH, meters: m, confidence: [UInt8](repeating: 2, count: DW * DH),
                          fx: focal, fy: focal, cx: Double(DW) / 2, cy: Double(DH) / 2)
    }

    func testFlatPageWithPrintIsFlat() throws {
        for turn in [0.0, 17.0] {
            let (luma, _) = picture(turnDeg: turn, shade: .even)
            let r = try XCTUnwrap(SheetCondition.measure(luma: luma, depth: depth(turnDeg: turn, relief: .flat)))
            XCTAssertEqual(r.verdict, .flat, "turned \(turn): \(r)")
            XCTAssertLessThan(r.off, 0.0029)
            XCTAssertLessThan(try XCTUnwrap(r.rms1MM), 1)
        }
    }

    func testOneStraightFoldIsBentNotCrumpled() throws {
        for turn in [0.0, 25.0] {
            let (luma, _) = picture(turnDeg: turn, shade: .fold)
            let r = try XCTUnwrap(SheetCondition.measure(luma: luma, depth: depth(turnDeg: turn, relief: .tent)))
            XCTAssertEqual(r.verdict, .bent, "turned \(turn): \(r)")
            XCTAssertLessThan(r.share, 0.2, "the fold's shade edge runs with the page")
            XCTAssertGreaterThan(try XCTUnwrap(r.rms1MM), 3.5)
        }
    }

    func testRandomFacetsAreCrumpled() throws {
        for (turn, seed) in [(0.0, UInt64(3)), (33.0, UInt64(4))] {
            let (luma, _) = picture(turnDeg: turn, shade: .facets, seed: seed)
            let r = try XCTUnwrap(SheetCondition.measure(luma: luma, depth: depth(turnDeg: turn, relief: .flat)))
            XCTAssertEqual(r.verdict, .crumpled, "turned \(turn): \(r)")
            XCTAssertGreaterThan(r.share, 0.5)
        }
    }

    func testPageFromQuadWithoutDepth() throws {
        let (crumpled, quad) = picture(turnDeg: 10, shade: .facets, seed: 5)
        let page = SheetPageMask(quad: quad, width: W, height: H)
        var axis = page.axisRadians.truncatingRemainder(dividingBy: .pi / 2)
        if axis < 0 { axis += .pi / 2 }
        XCTAssertEqual(axis * 180 / .pi, 10, accuracy: 1.5)
        let r = try XCTUnwrap(SheetCondition.measure(luma: crumpled, depth: nil, page: page))
        XCTAssertNil(r.rms1MM)
        XCTAssertEqual(r.verdict, .crumpled)
        let (flat, _) = picture(turnDeg: 10, shade: .even)
        XCTAssertEqual(SheetCondition.measure(luma: flat, depth: nil, page: page)?.verdict, .flat)
    }

    func testSmallerPictureGivesTheSameVerdicts() throws {
        // The same frames at 320x240: sizes scale with the width.
        func half(_ l: SheetLuma) -> SheetLuma {
            var v = [Float](repeating: 0, count: 320 * 240)
            for y in 0..<240 { for x in 0..<320 {
                let i = 2 * y * 640 + 2 * x
                v[y * 320 + x] = (l.values[i] + l.values[i + 1] + l.values[i + 640] + l.values[i + 641]) / 4
            } }
            return SheetLuma(width: 320, height: 240, values: v)
        }
        let cases: [(Shade, Relief, SheetVerdict)] = [(.even, .flat, .flat), (.fold, .tent, .bent), (.facets, .flat, .crumpled)]
        for (shade, relief, want) in cases {
            let (luma, _) = picture(turnDeg: 8, shade: shade, seed: 6)
            let r = SheetCondition.measure(luma: half(luma), depth: depth(turnDeg: 8, relief: relief))
            XCTAssertEqual(r?.verdict, want, "\(shade): \(String(describing: r))")
        }
    }

    func testTimePerFrame() throws {
        let (luma, _) = picture(turnDeg: 8, shade: .facets, seed: 7)
        var small = [Float](repeating: 0, count: 320 * 240)
        for y in 0..<240 { for x in 0..<320 { small[y * 320 + x] = luma.values[2 * y * 640 + 2 * x] } }
        let d = depth(turnDeg: 8, relief: .flat)
        for l in [luma, SheetLuma(width: 320, height: 240, values: small)] {
            _ = SheetCondition.measure(luma: l, depth: d)
            // Thread CPU time: the test machine may be busy with other work.
            func cpuMS() -> Double {
                var t = timespec()
                clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
                return Double(t.tv_sec) * 1000 + Double(t.tv_nsec) / 1e6
            }
            var t = cpuMS()
            if l.width == 640 {
                var a = [Float](repeating: 1, count: 320 * 240), b = a
                for _ in 0..<100 { a.withUnsafeMutableBufferPointer { ap in b.withUnsafeBufferPointer { bp in for i in 0..<ap.count { ap[i] = ap[i] * 0.5 + bp[i] } } } }
                print("calibration: \((cpuMS() - t) / 100) ms per 320x240 pass", a[7])
                t = cpuMS()
            }
            for _ in 0..<10 { XCTAssertNotNil(SheetCondition.measure(luma: l, depth: d)) }
            print("SheetCondition \(l.width)x\(l.height): \(String(format: "%.1f", (cpuMS() - t) / 10)) ms CPU per frame")
            t = cpuMS()
            let page = try XCTUnwrap(SheetCondition.findPage(depth: d, luma: l))
            let tPage = cpuMS() - t; t = cpuMS()
            _ = SheetCondition.shading(luma: l, page: page)
            let tShade = cpuMS() - t; t = cpuMS()
            _ = SheetCondition.planeRMSMM(depth: d, page: page)
            print(String(format: "  page %.1f shading %.1f plane %.1f ms", tPage, tShade, cpuMS() - t))
        }
    }

    func testNoPageNoReading() {
        let blank = SheetLuma(width: W, height: H, values: [Float](repeating: 40, count: W * H))
        let d = SheetDepth(width: DW, height: DH, meters: [Float](repeating: 0, count: DW * DH), confidence: nil,
                           fx: focal, fy: focal, cx: 128, cy: 96)
        XCTAssertNil(SheetCondition.measure(luma: blank, depth: d))
    }

    func testTrackerTakesTheMedianAndHoldsCrumpledOnASmallDip() {
        func r(_ share: Double, _ off: Double, _ rms: Double) -> SheetConditionReading {
            SheetConditionReading(share: share, off: off, rms1MM: rms,
                                  verdict: SheetCondition.verdict(share: share, off: off, rms1MM: rms))
        }
        var t = SheetConditionTracker(capacity: 5)
        XCTAssertNil(t.median)
        XCTAssertEqual(t.add(r(0.55, 0.004, 2)), .crumpled)
        // One odd frame does not move a median of three.
        t.add(r(0.10, 0.001, 9))
        XCTAssertEqual(t.add(r(0.52, 0.0035, 2)), .crumpled)
        XCTAssertEqual(t.median?.share ?? 0, 0.52, accuracy: 1e-12)
        // A dip under the entry thresholds but above the keep thresholds: stays.
        var u = SheetConditionTracker(capacity: 1)
        u.add(r(0.50, 0.0031, 2))
        XCTAssertEqual(u.add(r(0.45, 0.0027, 2)), .crumpled)
        XCTAssertEqual(u.add(r(0.43, 0.0027, 5)), .bent)
        XCTAssertEqual(u.add(r(0.45, 0.0027, 2)), .flat, "re-entry needs the full thresholds")
        XCTAssertEqual(u.frames, 4)
    }
}
