import Foundation

// Limits named by cleanup row 16 (docs/STAGES.md). Each value is the literal that stood in the code, in the
// type the code gave it, and the code was not changed otherwise. The comment after a constant gives its unit or
// share where that is known; where there is none, unit, bin and source were not recorded. Grouped by the
// function that uses them; the header names the first.
// inkWindows
private let ppmFactor1: Double = 4
// fitShiftField
private let countLimit2: Int = 3
private let stepFactor3: Double = 100
private let stepFactor4: Double = 100
private let fitShiftFieldFactor5: Double = 100
private let fitShiftFieldFactor6: Double = 12
// fit
private let fitValue7: Double = 0.15
private let fitLimit8: Int = 4
// fitShiftField
private let fitShiftFieldValue9: Double = 3
private let fitShiftFieldLimit10: Int = 3
private let usedLimit11: Int = 3
private let oFactor12: Double = 3
private let oFactor13: Double = 3
private let weightFactor14: Double = 0.25
private let spreadOffset15: Double = 1e-9
// shifted
private let uLimit16: Double = 0.01
private let shiftedValue17: Double = 255
private let shiftedValue18: Double = 255
private let shiftedValue19: Double = 255
// polishLinesKeepingInk
private let widthLimit20: Int = 16
private let heightLimit21: Int = 16
// distance
private let lenLimit22: Double = 1e-9
// polishLinesKeepingInk
private let againLimit23: Double = 0.95

// Straightening by the print itself.
//
// The fold model sweeps one profile along the creases, so it cannot hold paper whose
// shape changes along a crease: a sag between folds, a dog-ear, a wrinkle. What is left
// shows in the flattened picture as lines of print that wobble by a millimetre or two,
// mostly near the creases. Print is laid down straight, so the wobble can be read off
// the picture: trace the long straight lines (text, rules), take each one's departure
// from its own straight line, spread those departures into a smooth, small field of
// shifts, and move the picture by it.
//
// The step is cautious. It uses only lines that are long and straight over most of
// their length, so a logo, a seal or handwriting gives no evidence. It trusts shifts
// near creases more than shifts elsewhere. It does nothing unless the shift found is
// worth making, and it undoes itself when the lines, traced again, are not straighter.

public struct LinePolishOptions {
    // MARK: Weights: limits and terms of a score or an energy (12)
    /// Shortest line of print that counts as evidence, mm.
    public var minLengthMM = 60.0
    /// No pixel is moved further than this, mm. A line that departs from straight by
    /// more than `maxDepartureMM` is not taken for straight print at all.
    public var maxShiftMM = 3.0
    public var maxDepartureMM = 4.0
    /// … nor is one whose departure is more than this over its whole length, RMS, mm.
    public var maxDepartureRmsMM = 1.2
    /// How far one reading's say reaches: along the line and across it, mm.
    public var reachAlongMM = 6.0
    public var reachAcrossMM = 10.0
    /// Within this distance of a crease the shifts are believed readily; further off,
    /// only where many lines agree.
    public var nearCreaseMM = 25.0
    public var doubtNear = 2.0
    public var doubtFar = 12.0
    /// The step is skipped when the largest shift is smaller than this, mm, …
    public var minPeakMM = 0.35
    /// … or the lines it rests on would not come out at least this much straighter, …
    public var minPredictedGain = 0.8
    /// … and undone when the bend measured afterwards is not below this share of before.
    public var keepBelow = 0.92
    // MARK: Method: a step size, a count or a grid of the arithmetic (1)
    /// A sharp wrinkle is not taken out in one go, the field being smooth: the step is
    /// repeated on its own result up to this many times, each time on the same terms.
    public var rounds = 3
    // MARK: Nested settings of the stages (not choices) (1)
    public var lines = LineScoreOptions()
    public init() {}
}

/// What the step did, for one direction of print.
public struct LinePolishPass: Codable, Equatable {
    /// True: the lines run along x and the picture was moved in y.
    public var linesRunAlongX = true
    public var linesUsed = 0
    public var peakShiftMM = 0.0
    /// RMS bend of all traced lines of this direction, mm, before and after.
    public var bendBefore = 0.0
    public var bendAfter = 0.0
    public var applied = false
    public var why = ""
}

public struct LinePolishReport: Codable, Equatable {
    public var passes: [LinePolishPass] = []
    public var applied: Bool { passes.contains { $0.applied } }
    public var peakShiftMM: Double { passes.filter { $0.applied }.map { $0.peakShiftMM }.max() ?? 0 }
}

/// A field of shifts across the lines, on a coarse grid; mm throughout.
struct ShiftField {
    var alongX = true
    var cell = 4.0
    var nAlong = 0, nAcross = 0
    var values: [Double] = []
    var peak: Double { values.reduce(0) { Swift.max($0, abs($1)) } }

    /// The shift at a place, mm (`along` the lines, `across` them), bilinear.
    func at(along: Double, across: Double) -> Double {
        guard nAlong > 1, nAcross > 1 else { return 0 }
        let fa = Swift.min(Double(nAlong - 1), Swift.max(0, along / cell)), fc = Swift.min(Double(nAcross - 1), Swift.max(0, across / cell))
        let a0 = Swift.min(nAlong - 2, Int(fa)), c0 = Swift.min(nAcross - 2, Int(fc))
        let ta = fa - Double(a0), tc = fc - Double(c0)
        let i = c0 * nAlong + a0
        return (values[i] * (1 - ta) + values[i + 1] * ta) * (1 - tc) + (values[i + nAlong] * (1 - ta) + values[i + nAlong + 1] * ta) * tc
    }
}

/// Ink in a picture: pixels darker than a share of the light around them.
///
/// `acrossShade`: also darker than the light a little way off on every side. Where the
/// light steps (a fold between a lit panel and a shaded one), the shaded paper beside
/// the step is darker than the light around it taken together, and reads as a band of
/// ink that cuts every line of print in two; it is not darker than its own side.
func inkMap(_ image: RGB8Image, mmPerPixel: Double, darkShare: Double, acrossShade: Bool = false) -> [Bool] {
    let light = LightMap(image)
    let w = light.width, h = light.height
    let (window, cell) = inkWindows(mmPerPixel: mmPerPixel)
    let gw = (w + cell - 1) / cell, gh = (h + cell - 1) / cell
    var local = [Double](repeating: 0, count: gw * gh)
    // Each cell, and then each pixel, alone: the rows run in bands at once (Flatten.swift).
    local.withUnsafeMutableBufferPointer { local in
        concurrentBands(gh, minBand: 1) { cellRows in
            for gy in cellRows { for gx in 0..<gw {
                let x = min(w - 1, gx * cell + cell / 2), y = min(h - 1, gy * cell + cell / 2)
                var v = light.mean(x: x, y: y, radius: window)
                if acrossShade {
                    for (dx, dy) in [(-window, 0), (window, 0), (0, -window), (0, window)] where x + dx >= 0 && x + dx < w && y + dy >= 0 && y + dy < h {
                        v = min(v, light.mean(x: x + dx, y: y + dy, radius: window))
                    }
                }
                local[gy * gw + gx] = v
            } }
        }
    }
    var ink = [Bool](repeating: false, count: w * h)
    ink.withUnsafeMutableBufferPointer { ink in
        light.lum.withUnsafeBufferPointer { lum in
            concurrentBands(h) { rows in
                for y in rows { for x in 0..<w where lum[y * w + x] < darkShare * local[(y / cell) * gw + x / cell] {
                    ink[y * w + x] = true
                } }
            }
        }
    }
    return ink
}

/// The two sizes, in pixels, through which `inkMap` reads `mmPerPixel`: the half-width
/// of the light's window (4 mm) and the cell it is sampled on (half a millimetre). Two
/// scales with the same pair give the same ink map.
func inkWindows(mmPerPixel: Double) -> (window: Int, cell: Int) {
    let ppm = 1 / mmPerPixel
    return (max(3, Int((ppmFactor1 * ppm).rounded())), max(1, Int(ppm / 2)))
}

/// An ink map (`inkMap`, not across shade) and what it was found with, so that a later
/// step reading the same picture need not find it again.
struct FoundInk {
    var ink: [Bool]
    var width: Int, height: Int
    var window: Int, cell: Int
    var darkShare: Double

    /// Whether this is the map `inkMap` would give for a picture `w` × `h` at this
    /// scale and share (the picture itself being the same is the caller's to know).
    func fits(width w: Int, height h: Int, mmPerPixel: Double, darkShare d: Double) -> Bool {
        let k = inkWindows(mmPerPixel: mmPerPixel)
        return w == width && h == height && k.window == window && k.cell == cell && d == darkShare
    }
}

/// Lines of print of one direction in a picture.
func tracePrint(_ image: RGB8Image, mmPerPixel: Double, alongX: Bool, options: LineScoreOptions) -> [TextLine] {
    tracePrint(ink: inkMap(image, mmPerPixel: mmPerPixel, darkShare: options.darkShare), w: image.width, h: image.height,
               mmPerPixel: mmPerPixel, alongX: alongX, options: options)
}

/// As above, from the picture's ink (`inkMap`), `w` by `h`.
func tracePrint(ink: [Bool], w: Int, h: Int, mmPerPixel: Double, alongX: Bool, options: LineScoreOptions) -> [TextLine] {
    if alongX { return traceLines(ink: ink, w: w, h: h, mmPerPixel: mmPerPixel, options: options) }
    var turned = [Bool](repeating: false, count: w * h)
    for y in 0..<h { for x in 0..<w where ink[y * w + x] { turned[x * h + y] = true } }
    return traceLines(ink: turned, w: h, h: w, mmPerPixel: mmPerPixel, options: options)
}

/// RMS departure of traced lines from their own straight lines, mm: the line score's
/// `rms`, for one direction.
func bendRMS(_ lines: [TextLine]) -> Double {
    var all = 0.0, n = 0.0
    for l in lines {
        let c = Double(l.along.count)
        let mx = l.along.reduce(0, +) / c, my = l.across.reduce(0, +) / c
        var sxx = 0.0, sxy = 0.0
        for i in 0..<l.along.count { sxx += (l.along[i] - mx) * (l.along[i] - mx); sxy += (l.along[i] - mx) * (l.across[i] - my) }
        let slope = sxx > 0 ? sxy / sxx : 0
        for i in 0..<l.along.count { let d = l.across[i] - my - slope * (l.along[i] - mx); all += d * d }
        n += c
    }
    return n > 0 ? (all / n).squareRoot() : 0
}

/// The field of shifts that straightens the lines, or nil with the reason there is none.
/// `creaseDistance` gives the distance in mm from a place (along, across) to the nearest
/// crease; nil when the page has none.
func fitShiftField(lines: [TextLine], alongX: Bool, alongSize: Double, acrossSize: Double,
                   creaseDistance: ((Double, Double) -> Double)?, options o: LinePolishOptions)
    -> (field: ShiftField?, used: Int, why: String) {
    let long = lines.filter { $0.along.last! - $0.along.first! >= o.minLengthMM - o.lines.stripMM }
    guard long.count >= countLimit2 else { return (nil, long.count, "too few long lines (\(long.count))") }

    // The slope the lines share: the middle one, by length.
    func freeSlope(_ l: TextLine) -> Double {
        let c = Double(l.along.count)
        let mx = l.along.reduce(0, +) / c, my = l.across.reduce(0, +) / c
        var sxx = 0.0, sxy = 0.0
        for i in 0..<l.along.count { sxx += (l.along[i] - mx) * (l.along[i] - mx); sxy += (l.along[i] - mx) * (l.across[i] - my) }
        return sxx > 0 ? sxy / sxx : 0
    }
    let slopes = long.map { (s: freeSlope($0), w: $0.along.last! - $0.along.first!) }.sorted { $0.s < $1.s }
    let half = slopes.reduce(0) { $0 + $1.w } / 2
    var run = 0.0, common = slopes[slopes.count / 2].s
    for s in slopes { run += s.w; if run >= half { common = s.s; break } }

    // A short line's own slope is tied to the common one; a long line's is its own.
    let step = o.lines.stepMM
    let tie = (stepFactor3 / step) * stepFactor4 * fitShiftFieldFactor5 / fitShiftFieldFactor6
    struct Fit { var mx = 0.0, a = 0.0, b = 0.0 }
    /// A straight line through the points, less the shifts already found; points near a
    /// crease and points far off the line count for less.
    func fit(_ l: TextLine, less field: ShiftField?) -> (fit: Fit, r: [Double]) {
        let n = l.along.count
        let y = (0..<n).map { l.across[$0] - (field?.at(along: l.along[$0], across: l.across[$0]) ?? 0) }
        var w = (0..<n).map { i -> Double in
            guard let d = creaseDistance?(l.along[i], l.across[i]) else { return 1 }
            return d < o.nearCreaseMM ? fitValue7 : 1
        }
        let base = w
        var f = Fit()
        for _ in 0..<fitLimit8 {
            let sw = w.reduce(0, +)
            let mx = zip(w, l.along).reduce(0) { $0 + $1.0 * $1.1 } / sw, my = zip(w, y).reduce(0) { $0 + $1.0 * $1.1 } / sw
            var sxx = 0.0, sxy = 0.0
            for i in 0..<n { sxx += w[i] * (l.along[i] - mx) * (l.along[i] - mx); sxy += w[i] * (l.along[i] - mx) * (y[i] - my) }
            let b = (sxy + tie * common) / (sxx + tie)
            f = Fit(mx: mx, a: my, b: b)
            for i in 0..<n {
                let r = y[i] - my - b * (l.along[i] - mx)
                w[i] = base[i] / (1 + (r / 0.5) * (r / 0.5))
            }
        }
        // Departures of the points as traced (shifts not taken off).
        return (f, (0..<n).map { l.across[$0] - f.a - f.b * (l.along[$0] - f.mx) })
    }
    func straightEnough(_ r: [Double]) -> Bool {
        var worst = 0.0, sq = 0.0
        for i in 0..<r.count {
            let a = r[Swift.max(0, i - 1)], c = r[Swift.min(r.count - 1, i + 1)]
            worst = Swift.max(worst, abs(Swift.max(Swift.min(a, r[i]), Swift.min(Swift.max(a, r[i]), c))))
            sq += r[i] * r[i]
        }
        return worst <= o.maxDepartureMM && (sq / Double(r.count)).squareRoot() <= o.maxDepartureRmsMM
    }

    var field = ShiftField(alongX: alongX)
    field.nAlong = Swift.max(2, Int((alongSize / field.cell).rounded(.up)) + 1)
    field.nAcross = Swift.max(2, Int((acrossSize / field.cell).rounded(.up)) + 1)
    let doubt = (0..<(field.nAlong * field.nAcross)).map { i -> Double in
        guard let d = creaseDistance?(Double(i % field.nAlong) * field.cell, Double(i / field.nAlong) * field.cell) else { return o.doubtFar }
        let t = Swift.min(1, Swift.max(0, (d - o.nearCreaseMM) / o.nearCreaseMM))
        return o.doubtNear + (o.doubtFar - o.doubtNear) * t * t * (fitShiftFieldValue9 - 2 * t)
    }

    var current: ShiftField? = nil
    var used = 0, before = 0.0, after = 0.0
    for _ in 0..<fitShiftFieldLimit10 {
        var sum = [Double](repeating: 0, count: field.values.isEmpty ? field.nAlong * field.nAcross : field.values.count)
        var weight = sum, top = sum, squares = sum
        var one = sum                      // this line's weight at each node
        used = 0
        var sq = 0.0, sqAfter = 0.0, count = 0.0
        var kept: [(l: TextLine, f: Fit, r: [Double])] = []
        for l in long {
            let (f, r) = fit(l, less: current)
            guard straightEnough(r) else { continue }
            kept.append((l, f, r)); used += 1
        }
        guard used >= usedLimit11 else { return (nil, used, "too few lines straight enough (\(used))") }
        let ra = oFactor12 * o.reachAlongMM, rc = oFactor13 * o.reachAcrossMM
        for k in kept {
            var touched: [Int] = []
            for i in 0..<k.r.count {
                let x = k.l.along[i], y = k.f.a + k.f.b * (x - k.f.mx)
                let a0 = Swift.max(0, Int(((x - ra) / field.cell).rounded(.up))), a1 = Swift.min(field.nAlong - 1, Int((x + ra) / field.cell))
                let c0 = Swift.max(0, Int(((y - rc) / field.cell).rounded(.up))), c1 = Swift.min(field.nAcross - 1, Int((y + rc) / field.cell))
                guard a0 <= a1, c0 <= c1 else { continue }
                for c in c0...c1 {
                    let dc = (Double(c) * field.cell - y) / o.reachAcrossMM
                    for a in a0...a1 {
                        let da = (Double(a) * field.cell - x) / o.reachAlongMM
                        let wgt = exp(-0.5 * (da * da + dc * dc))
                        let j = c * field.nAlong + a
                        if one[j] == 0 { touched.append(j) }
                        sum[j] += wgt * k.r[i]; squares[j] += wgt * k.r[i] * k.r[i]; weight[j] += wgt; one[j] += wgt
                    }
                }
            }
            for j in touched { top[j] = Swift.max(top[j], one[j]); one[j] = 0 }
        }
        var next = field
        next.values = (0..<sum.count).map { j -> Double in
            guard weight[j] > 0 else { return 0 }
            // One line alone proves nothing: it may be a curve in the print.
            let others = Swift.min(1, Swift.max(0, (weight[j] - top[j]) / (weightFactor14 * weight[j])))
            // Nor do lines that disagree: the shift is believed as far as the readings
            // round about tell the same tale.
            let mean = sum[j] / weight[j], spread = Swift.max(0, squares[j] / weight[j] - mean * mean)
            let agree = mean * mean / (mean * mean + spread + spreadOffset15)
            return Swift.min(o.maxShiftMM, Swift.max(-o.maxShiftMM, others * agree * sum[j] / (weight[j] + doubt[j])))
        }
        current = next
        for k in kept {
            for i in 0..<k.r.count {
                let u = next.at(along: k.l.along[i], across: k.l.across[i])
                sq += k.r[i] * k.r[i]; sqAfter += (k.r[i] - u) * (k.r[i] - u); count += 1
            }
        }
        before = (sq / count).squareRoot(); after = (sqAfter / count).squareRoot()
    }
    guard let found = current else { return (nil, used, "no field") }
    guard found.peak >= o.minPeakMM else {
        return (nil, used, String(format: "largest shift %.2f mm, too small to be worth making", found.peak))
    }
    guard after <= o.minPredictedGain * before else {
        return (nil, used, String(format: "the lines would be no straighter (%.2f mm to %.2f mm)", before, after))
    }
    return (found, used, "")
}

/// The picture moved by a field of shifts: every pixel takes the colour found the
/// shift away, across the lines.
func shifted(_ image: RGB8Image, by field: ShiftField, mmPerPixel: Double) -> RGB8Image {
    var out = image
    let w = image.width, h = image.height, ppm = 1 / mmPerPixel
    out.pixels.withUnsafeMutableBufferPointer { o in
        // Each row reads only `image` and writes only its own pixels: the rows run in
        // bands at once, the same bit for bit.
        concurrentBands(h) { rows in
            for y in rows {
                for x in 0..<w {
                    let xm = (Double(x) + 0.5) * mmPerPixel, ym = (Double(y) + 0.5) * mmPerPixel
                    let u = field.alongX ? field.at(along: xm, across: ym) : field.at(along: ym, across: xm)
                    guard abs(u) > uLimit16 else { continue }
                    let sx = field.alongX ? Double(x) : Double(x) + u * ppm
                    let sy = field.alongX ? Double(y) + u * ppm : Double(y)
                    let cx = Swift.min(Double(w - 1), Swift.max(0, sx)), cy = Swift.min(Double(h - 1), Swift.max(0, sy))
                    guard let c = image.sample(x: cx, y: cy) else { continue }
                    let i = (y * w + x) * 3
                    o[i] = UInt8(Swift.min(shiftedValue17, Swift.max(0, c.0.rounded())))
                    o[i + 1] = UInt8(Swift.min(shiftedValue18, Swift.max(0, c.1.rounded())))
                    o[i + 2] = UInt8(Swift.min(shiftedValue19, Swift.max(0, c.2.rounded())))
                }
            }
        }
    }
    return out
}

/// Straighten the print in a flattened picture by the print's own long lines. The
/// picture is left exactly as it was unless the lines come out measurably straighter.
/// `creases`: each crease as two points on it, pixels; empty for a page with none.
@discardableResult
public func polishLines(_ image: inout RGB8Image, mmPerPixel: Double, creases: [(Vec2, Vec2)] = [],
                        options: LinePolishOptions = LinePolishOptions()) -> LinePolishReport {
    polishLinesKeepingInk(&image, mmPerPixel: mmPerPixel, creases: creases, options: options).report
}

/// `polishLines`, also giving the ink map of the picture as it is left (nil when none was
/// found), for the wrinkle check that reads the same picture afterwards.
func polishLinesKeepingInk(_ image: inout RGB8Image, mmPerPixel: Double, creases: [(Vec2, Vec2)] = [],
                           options: LinePolishOptions = LinePolishOptions()) -> (report: LinePolishReport, ink: FoundInk?) {
    var report = LinePolishReport()
    guard mmPerPixel > 0, image.width > widthLimit20, image.height > heightLimit21 else { return (report, nil) }
    let lineOptions = options.lines
    let segs = creases.map { (a: Vec2($0.0.x * mmPerPixel, $0.0.y * mmPerPixel), b: Vec2($0.1.x * mmPerPixel, $0.1.y * mmPerPixel)) }
    func distance(_ x: Double, _ y: Double) -> Double {
        var best = Double.infinity
        for s in segs {
            let dx = s.b.x - s.a.x, dy = s.b.y - s.a.y
            let len = (dx * dx + dy * dy).squareRoot()
            guard len > lenLimit22 else { continue }
            best = Swift.min(best, abs((x - s.a.x) * dy - (y - s.a.y) * dx) / len)
        }
        return best
    }
    func length(_ l: [TextLine]) -> Double { l.reduce(0) { $0 + $1.along.last! - $1.along.first! + lineOptions.stripMM } }
    let widthMM = Double(image.width) * mmPerPixel, heightMM = Double(image.height) * mmPerPixel

    // The ink is found once for both directions, and the two are traced at once: each
    // reads the ink and nothing else.
    let ink = inkMap(image, mmPerPixel: mmPerPixel, darkShare: lineOptions.darkShare)
    let w = image.width, h = image.height
    let windows = inkWindows(mmPerPixel: mmPerPixel)
    var left = FoundInk(ink: ink, width: w, height: h, window: windows.window, cell: windows.cell,
                        darkShare: lineOptions.darkShare)
    var both: [[TextLine]] = [[], []]
    both.withUnsafeMutableBufferPointer { out in
        DispatchQueue.concurrentPerform(iterations: 2) { k in
            out[k] = tracePrint(ink: ink, w: w, h: h, mmPerPixel: mmPerPixel, alongX: k == 0, options: lineOptions)
        }
    }
    var traced: [Bool: [TextLine]] = [true: both[0], false: both[1]]
    // The direction with more print first.
    let order = length(traced[true]!) >= length(traced[false]!) ? [true, false] : [false, true]
    for alongX in order { for round in 0..<Swift.max(1, options.rounds) {
        let lines = traced[alongX]!
        var pass = LinePolishPass(linesRunAlongX: alongX)
        pass.bendBefore = bendRMS(lines); pass.bendAfter = pass.bendBefore
        let near: ((Double, Double) -> Double)? = segs.isEmpty ? nil : { along, across in
            alongX ? distance(along, across) : distance(across, along)
        }
        let found = fitShiftField(lines: lines, alongX: alongX, alongSize: alongX ? widthMM : heightMM,
                                  acrossSize: alongX ? heightMM : widthMM, creaseDistance: near, options: options)
        pass.linesUsed = found.used
        guard let field = found.field else {
            if round == 0 { pass.why = found.why; report.passes.append(pass) }
            break
        }
        pass.peakShiftMM = field.peak
        let moved = shifted(image, by: field, mmPerPixel: mmPerPixel)
        // The moved picture's ink, found once: if it is kept, the other direction is
        // traced again from the same ink.
        let movedInk = inkMap(moved, mmPerPixel: mmPerPixel, darkShare: lineOptions.darkShare)
        let again = tracePrint(ink: movedInk, w: w, h: h, mmPerPixel: mmPerPixel, alongX: alongX, options: lineOptions)
        let bend = bendRMS(again)
        // Fewer lines found afterwards means print was torn, whatever the bend says.
        if bend <= options.keepBelow * pass.bendBefore, length(again) >= againLimit23 * length(lines) {
            image = moved
            left.ink = movedInk
            pass.bendAfter = bend; pass.applied = true
            traced[alongX] = again
            if alongX == order[0] { traced[!alongX] = tracePrint(ink: movedInk, w: w, h: h, mmPerPixel: mmPerPixel, alongX: !alongX, options: lineOptions) }
            report.passes.append(pass)
        } else {
            if round == 0 {
                pass.why = String(format: "traced again, the lines were no straighter (%.2f mm against %.2f mm); undone", bend, pass.bendBefore)
                report.passes.append(pass)
            }
            break
        }
    } }
    return (report, left)
}
