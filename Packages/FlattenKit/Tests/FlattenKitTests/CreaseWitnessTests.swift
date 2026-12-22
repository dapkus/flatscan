import Foundation
import XCTest
@testable import FlattenKit

/// The witnesses that place a crease and size it: the kinks of straight things that
/// cross it, the photo across it, and depth read through its blur. These tests make
/// each witness's input from a crease they know (a set crease line with bent flanks)
/// and ask for it back; and give them a flat sheet, where they must find nothing.
final class CreaseWitnessTests: XCTestCase {
    private struct Dice {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        /// About normal, sigma 1.
        mutating func bell() -> Double { (0..<12).reduce(-6.0) { s, _ in s + next() } }
    }

    /// The paper's height across a crease at `at`: panels that turn by `turn` (slope),
    /// and the crease standing `height` off them with flanks bent over `reach`.
    private func paper(_ x: Double, at: Double, turn: Double, height: Double, reach: Double, power: Int) -> Double {
        0.002 + 0.05 * x + turn * max(0, x - at) + height * creaseShape(x - at, reach: reach, power: power)
    }

    /// The depth sensor's reading of it: smoothed over `blur` (sigma), a millimetre a bin.
    private func depthProfile(at: Double, turn: Double, height: Double, reach: Double, power: Int, blur: Double,
                              noise: Double, dice: inout Dice) -> (xs: [Double], hs: [Double], ws: [Double]) {
        var xs: [Double] = [], hs: [Double] = [], ws: [Double] = []
        for b in -70..<70 {
            let x = (Double(b) + 0.5) * 0.001
            var num = 0.0, den = 0.0
            for k in -90...90 {
                let e = Double(k) / 90 * 3 * blur
                let g = exp(-0.5 * (e / blur) * (e / blur))
                num += g * paper(x + e, at: at, turn: turn, height: height, reach: reach, power: power); den += g
            }
            xs.append(x); hs.append(num / den + noise * dice.bell()); ws.append(40)
        }
        return (xs, hs, ws)
    }

    /// The traced points of straight things across a crease: each its own straight
    /// line, moved across itself by the paper's height through its lever.
    private func kinks(at: Double, tilt: Double, height: (Double) -> Double, reach: Double, power: Int,
                       lines: [(t: Double, lever: Double, sigma: Double)], dice: inout Dice) -> [KinkSample] {
        var out: [KinkSample] = []
        for (g, line) in lines.enumerated() {
            var s = -0.070
            while s <= 0.070 {
                let e = height(line.t) * creaseShape(s - at - tilt * line.t, reach: reach, power: power)
                let own = 0.0004 * Double(g + 1) + 0.01 * Double(g - 1) * s
                out.append(KinkSample(s: s, t: line.t, off: own - line.lever * e + line.sigma * dice.bell(),
                                      lever: line.lever, sigma: line.sigma, guide: g))
                s += 0.002
            }
        }
        return out
    }

    /// A band of the photo across a crease: paper of one brightness with rows of print,
    /// and nothing of the crease in it (light from overhead, or from all round).
    private func plainStrip(dice: inout Dice) -> CreaseStrip {
        let nx = 330, ny = 200
        var lum = [Float](repeating: 0, count: nx * ny)
        for y in 0..<ny { for x in 0..<nx {
            let ink = (y % 25) < 3 && ((x / 9 + y / 25) % 3 != 0)
            lum[y * nx + x] = Float((ink ? 60 : 205) + 2 * dice.bell())
        } }
        return CreaseStrip(s0: -0.033, ds: 0.0002, t0: -0.1, dt: 0.001, nx: nx, ny: ny, lum: lum)
    }

    /// (c) A crease with bent flanks, read through the sensor's blur with its noise,
    /// comes back in its place (to a millimetre) and its height.
    func testBlurredCreaseIsRecoveredInPlaceAndHeight() throws {
        let o = CreaseWitnessOptions()
        var worstPlace = 0.0, worstHeight = 0.0
        for (n, truth) in [(at: 0.0037, turn: 0.36, height: -0.004, reach: 0.018),
                           (at: -0.0062, turn: -0.5, height: 0.005, reach: 0.027),
                           (at: 0.0111, turn: 0.2, height: -0.0035, reach: 0.018)].enumerated() {
            var dice = Dice(state: UInt64(11 + n))
            let d = depthProfile(at: truth.at, turn: truth.turn, height: truth.height, reach: truth.reach, power: 1,
                                 blur: o.depthBlur, noise: 0.0001, dice: &dice)
            let fit = try XCTUnwrap(fitBlurredCrease(xs: d.xs, hs: d.hs, ws: d.ws, near: 0, band: o.band, window: o.window,
                                                     blur: o.depthBlur, options: o))
            print(String(format: "blurred crease %d: place off %.2f mm, height %.2f mm (true %.2f), reach %.0f mm, sigma %.2f mm",
                         n, (fit.at - truth.at) * 1000, fit.height * 1000, truth.height * 1000, fit.reach * 1000, fit.sigma * 1000))
            worstPlace = max(worstPlace, abs(fit.at - truth.at))
            worstHeight = max(worstHeight, abs(fit.height - truth.height))
            XCTAssertLessThan(fit.sse, 0.5 * fit.sseHinge, "the flanks explain what panels alone do not")
        }
        XCTAssertLessThan(worstPlace, 0.001)
        XCTAssertLessThan(worstHeight, 0.001)
    }

    /// (a) With no shading at all, the crease is still placed: by the kinks of the
    /// page's sides and a line of print, with depth to say roughly where to look.
    func testCreaseIsFoundWithNoShadingFromKinksAndDepth() throws {
        let o = CreaseWitnessOptions()
        var dice = Dice(state: 5)
        let at = 0.0068, tilt = 0.03
        // Depth sees the turn, rounded, and nothing of the 4 mm the crease stands below it.
        let d = depthProfile(at: at, turn: 0.4, height: 0, reach: 0.02, power: 1, blur: o.depthBlur, noise: 0.0003, dice: &dice)
        let depth = try XCTUnwrap(fitBlurredCrease(xs: d.xs, hs: d.hs, ws: d.ws, near: 0, band: o.band, window: o.window,
                                                   blur: o.depthBlur, shape: false, options: o))
        let strip = plainStrip(dice: &dice)
        XCTAssertNil(shadeWitness(strip, options: o), "no shading step in a photo that has none")
        XCTAssertNil(lineWitness(strip, options: o), "no crease line in a photo that has none")
        let samples = kinks(at: at, tilt: tilt, height: { -0.004 + 0.005 * $0 }, reach: 0.027, power: 1,
                            lines: [(-0.1, 0.35, o.sideSigma), (0.1, -0.3, o.sideSigma), (0.02, 0.25, o.printSigma)], dice: &dice)
        let fit = try XCTUnwrap(fitKinks(samples: samples, near: [0], lo: -o.window, hi: o.window, options: o)[0])
        print(String(format: "no shading: kinks place the crease %.2f mm off, slant %.3f (true %.3f), height %.2f to %.2f mm (true -4.5 to -3.5), reach %.0f mm, %.0f%% of the bend; depth alone %.2f mm off",
                     (fit.at + fit.tilt * (0 - fit.tMid) - at) * 1000, fit.tilt, tilt, fit.heightAt(t: -0.1) * 1000, fit.heightAt(t: 0.1) * 1000,
                     fit.reach * 1000, fit.gain * 100, (depth.at - at) * 1000))
        XCTAssertGreaterThanOrEqual(fit.gain, o.kinkGain)
        let verdict = settleCrease(depth: 0, votes: [("kink", fit.at + fit.tilt * (0 - fit.tMid), max(fit.sigma, 0.001)), ("depth", depth.at, max(0.003, depth.sigma))], options: o)
        XCTAssertEqual(verdict.by, ["kink"])
        XCTAssertLessThan(abs(verdict.at - at), 0.001)
        XCTAssertLessThan(abs(fit.tilt - tilt), 0.02)
        XCTAssertLessThan(abs(fit.heightAt(t: -0.1) + 0.0045), 0.001)
        XCTAssertLessThan(abs(fit.heightAt(t: 0.1) + 0.0035), 0.001)
        XCTAssertLessThan(abs(depth.at - at), 0.004, "depth's turn is the rough place")
    }

    /// (b) A flat sheet: straight things that are straight, a photo with print and no
    /// crease, depth with no turn. No witness speaks, and nothing is placed or raised.
    func testFlatSheetInventsNoCrease() throws {
        let o = CreaseWitnessOptions()
        for seed in 0..<6 {
            var dice = Dice(state: UInt64(100 + seed))
            let samples = kinks(at: 0, tilt: 0, height: { _ in 0 }, reach: 0.02, power: 1,
                                lines: [(-0.1, 0.35, o.sideSigma), (0.1, -0.3, o.sideSigma), (0.02, 0.25, o.printSigma)], dice: &dice)
            var votes: [(witness: String, at: Double, sigma: Double)] = [("depth", 0, 0.008)]
            if let f = fitKinks(samples: samples, near: [0], lo: -o.window, hi: o.window, options: o)[0] {
                let a = f.heightAt(t: -0.1), b = f.heightAt(t: 0.1)
                let believed = f.gain >= o.kinkGain && a * b > 0 && max(abs(a), abs(b)) >= o.minHeight
                XCTAssertFalse(believed, String(format: "seed %d: a crease of %.2f mm read into straight lines (%.0f%% of their bend)", seed, f.height * 1000, f.gain * 100))
                if believed { votes.append(("kink", f.at, f.sigma)) }
            }
            let strip = plainStrip(dice: &dice)
            if let v = shadeWitness(strip, options: o) { XCTFail("seed \(seed): a shading step of \(v.vote.strength) on flat paper"); votes.append(("shade", v.vote.at, v.vote.sigma)) }
            if let v = lineWitness(strip, options: o) { XCTFail("seed \(seed): a crease line (\(v.vote.strength)× noise) on flat paper"); votes.append(("line", v.vote.at, v.vote.sigma)) }
            let verdict = settleCrease(depth: 0, votes: votes, options: o)
            XCTAssertTrue(verdict.by.isEmpty)
            XCTAssertEqual(verdict.at, 0)
        }
    }

    /// Two confident witnesses that disagree, and no third: neither is believed.
    func testWitnessesThatDisagreeChangeNothing() {
        let o = CreaseWitnessOptions()
        let split = settleCrease(depth: 0.1, votes: [("kink", 0.092, 0.001), ("shade", 0.108, 0.001), ("depth", 0.1, 0.003)], options: o)
        XCTAssertTrue(split.by.isEmpty)
        XCTAssertEqual(split.at, 0.1)
        let agreed = settleCrease(depth: 0.1, votes: [("kink", 0.092, 0.001), ("shade", 0.0935, 0.001), ("line", 0.108, 0.0005), ("depth", 0.1, 0.003)], options: o)
        XCTAssertEqual(Set(agreed.by), ["kink", "shade"])
        XCTAssertEqual(agreed.at, 0.09275, accuracy: 0.0005)
    }

    /// The photo's two witnesses each find what they are for: a step in the paper's
    /// brightness across the crease, and the crease's own fine line.
    func testPhotoWitnessesFindAShadingStepAndACreaseLine() throws {
        let o = CreaseWitnessOptions()
        var dice = Dice(state: 9)
        var strip = plainStrip(dice: &dice)
        let at = 0.0046
        for y in 0..<strip.ny { for x in 0..<strip.nx where strip.s(Double(x)) > at { strip.lum[y * strip.nx + x] *= 0.96 } }
        let shade = try XCTUnwrap(shadeWitness(strip, options: o))
        print(String(format: "shading step of %.1f%% found %.2f mm off", shade.vote.strength * 100, (shade.vote.at - at) * 1000))
        XCTAssertLessThan(abs(shade.vote.at - at), 0.001)

        var lined = plainStrip(dice: &dice)
        for y in 0..<lined.ny { for x in 0..<lined.nx where abs(lined.s(Double(x)) - at) <= 0.0002 && lined.lum[y * lined.nx + x] > 150 { lined.lum[y * lined.nx + x] -= 14 } }
        let line = try XCTUnwrap(lineWitness(lined, options: o))
        print(String(format: "crease line found %.2f mm off (%.0f× noise)", (line.vote.at - at) * 1000, line.vote.strength))
        XCTAssertLessThan(abs(line.vote.at - at), 0.0006)
    }

    /// The depth profile's bins are kept in a dictionary, whose order of iteration Swift
    /// changes from run to run. The points handed to the fit must not follow it: the fit
    /// sums them, and a sum of the same numbers in another order is other bits. Here the
    /// same bins, in two dictionaries filled in different orders, give the same points in
    /// order of place and the same fit to the last bit.
    func testDepthFitIsTheSameBitsHoweverTheBinsWereFilled() throws {
        let o = CreaseWitnessOptions()
        var dice = Dice(state: 21)
        var heights: [(bin: Int, values: [Double])] = []
        for b in -70..<70 {
            let x = (Double(b) + 0.5) * 0.001
            let n = 3 + (b + 70) % 5
            heights.append((b, (0..<n).map { _ in
                paper(x, at: 0.0037, turn: 0.36, height: -0.004, reach: 0.018, power: 1) + 0.0003 * dice.bell()
            }))
        }
        var inOrder: [Int: [Double]] = [:]
        for h in heights { inOrder[h.bin] = h.values }
        // The same bins put in another order into a table of another size.
        var shuffled: [Int: [Double]] = [:]
        shuffled.reserveCapacity(5000)
        var rest = heights
        while !rest.isEmpty {
            let h = rest.remove(at: Int(dice.next() * Double(rest.count)))
            shuffled[h.bin] = h.values
        }
        XCTAssertEqual(inOrder, shuffled)

        let a = depthPoints(bins: inOrder, near: 0.002, window: o.window, turn: 0.1)
        let b = depthPoints(bins: shuffled, near: 0.002, window: o.window, turn: 0.1)
        XCTAssertGreaterThanOrEqual(a.xs.count, 100)
        XCTAssertEqual(a.xs, a.xs.sorted(), "points come in order of place")
        XCTAssertEqual(a.xs, b.xs)
        XCTAssertEqual(a.hs, b.hs)
        XCTAssertEqual(a.ws, b.ws)
        for shape in [false, true] {
            let fa = try XCTUnwrap(fitBlurredCrease(xs: a.xs, hs: a.hs, ws: a.ws, near: 0.002, band: o.band, window: o.window,
                                                    blur: o.depthBlur, shape: shape, options: o))
            let fb = try XCTUnwrap(fitBlurredCrease(xs: b.xs, hs: b.hs, ws: b.ws, near: 0.002, band: o.band, window: o.window,
                                                    blur: o.depthBlur, shape: shape, options: o))
            for (name, x, y) in [("at", fa.at, fb.at), ("turn", fa.turn, fb.turn), ("height", fa.height, fb.height),
                                 ("sse", fa.sse, fb.sse), ("sseHinge", fa.sseHinge, fb.sseHinge), ("sigma", fa.sigma, fb.sigma)] {
                XCTAssertEqual(x.bitPattern, y.bitPattern, "\(name) with shape \(shape): \(x) and \(y)")
            }
        }
    }
}
