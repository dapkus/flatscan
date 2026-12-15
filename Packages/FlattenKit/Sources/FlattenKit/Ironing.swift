import Foundation

// Ironing: a last, optional step for crumpled pages. A small trained model (run by the
// app, not here) looks at the flattened picture and answers with a coarse grid that
// says, for each place in a straightened picture, where in the picture it was given
// that place is. This file holds everything around the model that is plain arithmetic:
// the white border the model needs, the picture made ready as numbers, the grid put to
// use, and the rule that decides whether the ironed picture is kept.
//
// The steps copy the way the model was measured, so the numbers found there hold here:
//   1. a white border of 4% of the longer side on every side;
//   2. a wide picture is turned a quarter turn counter-clockwise to stand upright;
//   3. it is shrunk to 488 x 712 (bilinear, pixel centres) for the model;
//   4. the model's 31 x 45 grid (x then y, each -1...1) is stretched to the bordered
//      picture's size (bilinear, corners on corners) and the picture is read through
//      it (bilinear, corners on corners, black beyond the edge);
//   5. the result is turned back and shrunk to the size of the picture given.

public enum Ironing {
    /// The model's fixed input size and grid size.
    public static let inputWidth = 488, inputHeight = 712
    public static let gridWidth = 31, gridHeight = 45
    /// The border, as a share of the picture's longer side.
    public static let borderFraction = 0.04
    /// The ironed picture is kept only if its lines of print disagree about their
    /// direction less than this share of what ours do, and both show this many lines.
    /// The share was chosen on about ninety captures of our own: with it the model was
    /// used on a third of the creased and crumpled sheets with a known layout and made
    /// none of them worse, and on one ordinary document in seven. A first guess.
    public static let keepSpreadShare = 0.6
    public static let keepMinLines = 12

    /// What the model is given, and what is needed to use its answer.
    public struct Prepared {
        /// The picture with its white border, as given (not turned).
        public var bordered: RGB8Image
        /// True when the picture is wider than tall and was turned for the model.
        public var turned: Bool
        /// 3 x 712 x 488 numbers, 0...1: all red, then all green, then all blue.
        public var floats: [Float]
    }

    /// A white border of `fraction` of the longer side on all four sides.
    public static func addWhiteBorder(_ image: RGB8Image, fraction: Double = borderFraction) -> RGB8Image {
        let b = Int(fraction * Double(max(image.width, image.height)))
        guard b > 0 else { return image }
        var out = RGB8Image(width: image.width + 2 * b, height: image.height + 2 * b, fill: (255, 255, 255))
        let w = image.width
        out.pixels.withUnsafeMutableBufferPointer { dst in
            image.pixels.withUnsafeBufferPointer { src in
                for y in 0..<image.height {
                    let d = ((y + b) * (w + 2 * b) + b) * 3, s = y * w * 3
                    for k in 0..<(w * 3) { dst[d + k] = src[s + k] }
                }
            }
        }
        return out
    }

    /// The picture with `border` pixels taken off every side: undoes `addWhiteBorder`.
    public static func removeBorder(_ image: RGB8Image, border b: Int) -> RGB8Image {
        let w = image.width - 2 * b, h = image.height - 2 * b
        guard b > 0, w > 0, h > 0 else { return image }
        var out = RGB8Image(width: w, height: h)
        out.pixels.withUnsafeMutableBufferPointer { dst in
            image.pixels.withUnsafeBufferPointer { src in
                for y in 0..<h {
                    let s = ((y + b) * image.width + b) * 3, d = y * w * 3
                    for k in 0..<(w * 3) { dst[d + k] = src[s + k] }
                }
            }
        }
        return out
    }

    /// A quarter turn counter-clockwise: the right edge becomes the top.
    static func turnedCounterClockwise(_ image: RGB8Image) -> RGB8Image {
        let w = image.width, h = image.height
        var out = RGB8Image(width: h, height: w)
        out.pixels.withUnsafeMutableBufferPointer { dst in
            image.pixels.withUnsafeBufferPointer { src in
                for i in 0..<w {          // new row
                    for j in 0..<h {      // new column
                        let s = (j * w + (w - 1 - i)) * 3, d = (i * h + j) * 3
                        dst[d] = src[s]; dst[d + 1] = src[s + 1]; dst[d + 2] = src[s + 2]
                    }
                }
            }
        }
        return out
    }

    /// A quarter turn clockwise: undoes `turnedCounterClockwise`.
    static func turnedClockwise(_ image: RGB8Image) -> RGB8Image {
        let w = image.width, h = image.height
        var out = RGB8Image(width: h, height: w)
        out.pixels.withUnsafeMutableBufferPointer { dst in
            image.pixels.withUnsafeBufferPointer { src in
                for i in 0..<w {          // new row
                    for j in 0..<h {      // new column
                        let s = ((h - 1 - j) * w + i) * 3, d = (i * h + j) * 3
                        dst[d] = src[s]; dst[d + 1] = src[s + 1]; dst[d + 2] = src[s + 2]
                    }
                }
            }
        }
        return out
    }

    /// Adds the border, turns a wide picture upright and makes the model's input.
    public static func prepare(_ flattened: RGB8Image) -> Prepared {
        let bordered = addWhiteBorder(flattened)
        let made = modelInput(from: bordered)
        return Prepared(bordered: bordered, turned: made.turned, floats: made.floats)
    }

    /// The model's input from a picture (already bordered): turned upright if wide,
    /// shrunk to 488 x 712 by bilinear sampling at pixel centres, as numbers 0...1,
    /// one colour after another.
    public static func modelInput(from image: RGB8Image) -> (floats: [Float], turned: Bool) {
        let turned = image.width > image.height
        let p = turned ? turnedCounterClockwise(image) : image
        let W = inputWidth, H = inputHeight, plane = W * H
        var out = [Float](repeating: 0, count: 3 * plane)
        let sx = Double(p.width) / Double(W), sy = Double(p.height) / Double(H)
        // Columns: the two source pixels and the weight of the second.
        var x0 = [Int](repeating: 0, count: W), x1 = x0
        var ax = [Float](repeating: 0, count: W)
        for x in 0..<W {
            let f = Swift.max(0, (Double(x) + 0.5) * sx - 0.5)
            let i = Swift.min(p.width - 1, Int(f))
            x0[x] = i; x1[x] = Swift.min(p.width - 1, i + 1); ax[x] = Float(f - Double(i))
            if i >= p.width - 1 { ax[x] = 0 }
        }
        p.pixels.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for y in 0..<H {
                    let f = Swift.max(0, (Double(y) + 0.5) * sy - 0.5)
                    let j = Swift.min(p.height - 1, Int(f)), j1 = Swift.min(p.height - 1, j + 1)
                    let b = j >= p.height - 1 ? Float(0) : Float(f - Double(j))
                    let r0 = j * p.width * 3, r1 = j1 * p.width * 3
                    for x in 0..<W {
                        let a = ax[x], c00 = r0 + x0[x] * 3, c10 = r0 + x1[x] * 3, c01 = r1 + x0[x] * 3, c11 = r1 + x1[x] * 3
                        for c in 0..<3 {
                            let top = Float(src[c00 + c]) * (1 - a) + Float(src[c10 + c]) * a
                            let bot = Float(src[c01 + c]) * (1 - a) + Float(src[c11 + c]) * a
                            dst[c * plane + y * W + x] = (top * (1 - b) + bot * b) / 255
                        }
                    }
                }
            }
        }
        return (out, turned)
    }

    /// Reads `image` (bordered, not turned) through the model's grid and gives the
    /// straightened picture at `outputWidth` x `outputHeight`.
    /// `grid` is 2 x 45 x 31 numbers: all x (-1 left ... 1 right), then all y (-1 top
    /// ... 1 bottom), row by row, for the picture standing upright (turned if `turned`).
    public static func applyGrid(_ grid: [Float], to image: RGB8Image, turned: Bool,
                                 outputWidth: Int, outputHeight: Int) -> RGB8Image? {
        let gw = gridWidth, gh = gridHeight
        guard grid.count == 2 * gw * gh, image.width >= 2, image.height >= 2,
              outputWidth > 0, outputHeight > 0 else { return nil }
        let p = turned ? turnedCounterClockwise(image) : image
        let w = p.width, h = p.height
        var out = RGB8Image(width: w, height: h)
        // Where each output column and row falls in the grid (corners on corners).
        var cx0 = [Int](repeating: 0, count: w), cax = [Float](repeating: 0, count: w)
        for x in 0..<w {
            let f = Double(x) * Double(gw - 1) / Double(w - 1)
            let i = Swift.min(gw - 2, Int(f))
            cx0[x] = i; cax[x] = Float(f - Double(i))
        }
        let halfW = Float(w - 1) / 2, halfH = Float(h - 1) / 2
        grid.withUnsafeBufferPointer { g in
            p.pixels.withUnsafeBufferPointer { src in
                out.pixels.withUnsafeMutableBufferPointer { dst in
                    for y in 0..<h {
                        let f = Double(y) * Double(gh - 1) / Double(h - 1)
                        let j = Swift.min(gh - 2, Int(f))
                        let b = Float(f - Double(j))
                        let row0 = j * gw, row1 = (j + 1) * gw, yPlane = gw * gh
                        for x in 0..<w {
                            let i = cx0[x], a = cax[x]
                            let gx = (g[row0 + i] * (1 - a) + g[row0 + i + 1] * a) * (1 - b)
                                   + (g[row1 + i] * (1 - a) + g[row1 + i + 1] * a) * b
                            let gy = (g[yPlane + row0 + i] * (1 - a) + g[yPlane + row0 + i + 1] * a) * (1 - b)
                                   + (g[yPlane + row1 + i] * (1 - a) + g[yPlane + row1 + i + 1] * a) * b
                            // To source pixels, corners on corners; black beyond the edge.
                            let u = (gx + 1) * halfW, v = (gy + 1) * halfH
                            guard u.isFinite, v.isFinite, u > -1, v > -1, u < Float(w), v < Float(h) else { continue }
                            let u0 = Int(u.rounded(.down)), v0 = Int(v.rounded(.down))
                            let fu = u - Float(u0), fv = v - Float(v0)
                            var r = Float(0), gg = Float(0), bb = Float(0)
                            let x1 = u0 + 1, y1 = v0 + 1
                            let inX0 = u0 >= 0 && u0 < w, inX1 = x1 >= 0 && x1 < w
                            let inY0 = v0 >= 0 && v0 < h, inY1 = y1 >= 0 && y1 < h
                            if inX0 && inY0 {
                                let s = (v0 * w + u0) * 3, wt = (1 - fu) * (1 - fv)
                                r += Float(src[s]) * wt; gg += Float(src[s + 1]) * wt; bb += Float(src[s + 2]) * wt
                            }
                            if inX1 && inY0 {
                                let s = (v0 * w + x1) * 3, wt = fu * (1 - fv)
                                r += Float(src[s]) * wt; gg += Float(src[s + 1]) * wt; bb += Float(src[s + 2]) * wt
                            }
                            if inX0 && inY1 {
                                let s = (y1 * w + u0) * 3, wt = (1 - fu) * fv
                                r += Float(src[s]) * wt; gg += Float(src[s + 1]) * wt; bb += Float(src[s + 2]) * wt
                            }
                            if inX1 && inY1 {
                                let s = (y1 * w + x1) * 3, wt = fu * fv
                                r += Float(src[s]) * wt; gg += Float(src[s + 1]) * wt; bb += Float(src[s + 2]) * wt
                            }
                            let d = (y * w + x) * 3
                            // Whole numbers by cutting off, as the measured runs did.
                            dst[d] = UInt8(Swift.max(0, Swift.min(255, r)))
                            dst[d + 1] = UInt8(Swift.max(0, Swift.min(255, gg)))
                            dst[d + 2] = UInt8(Swift.max(0, Swift.min(255, bb)))
                        }
                    }
                }
            }
        }
        let upright = turned ? turnedClockwise(out) : out
        return resizedByArea(upright, width: outputWidth, height: outputHeight)
    }

    /// Resizes by averaging the source pixels each new pixel covers (part pixels by
    /// their share). When a side grows, that side is read bilinearly instead.
    public static func resizedByArea(_ image: RGB8Image, width W: Int, height H: Int) -> RGB8Image {
        if W == image.width && H == image.height { return image }
        // One side at a time: weights for each output place.
        func taps(_ n: Int, _ m: Int) -> [[(Int, Float)]] {
            var all: [[(Int, Float)]] = []
            all.reserveCapacity(m)
            let scale = Double(n) / Double(m)
            for o in 0..<m {
                var t: [(Int, Float)] = []
                if scale > 1 {
                    let a = Double(o) * scale, b = Double(o + 1) * scale
                    var i = Int(a)
                    while i < n && Double(i) < b {
                        let cover = Swift.min(b, Double(i + 1)) - Swift.max(a, Double(i))
                        if cover > 1e-9 { t.append((i, Float(cover / scale))) }
                        i += 1
                    }
                } else {
                    let f = Swift.max(0, (Double(o) + 0.5) * scale - 0.5)
                    let i = Swift.min(n - 1, Int(f)), i1 = Swift.min(n - 1, i + 1)
                    let a = i >= n - 1 ? 0 : Float(f - Double(i))
                    t.append((i, 1 - a))
                    if a > 0 { t.append((i1, a)) }
                }
                all.append(t)
            }
            return all
        }
        let tx = taps(image.width, W), ty = taps(image.height, H)
        // Across first, kept as numbers; then down.
        var mid = [Float](repeating: 0, count: W * image.height * 3)
        image.pixels.withUnsafeBufferPointer { src in
            mid.withUnsafeMutableBufferPointer { dst in
                for y in 0..<image.height {
                    let row = y * image.width * 3
                    for x in 0..<W {
                        var r = Float(0), g = Float(0), b = Float(0)
                        for (i, wt) in tx[x] {
                            r += Float(src[row + i * 3]) * wt; g += Float(src[row + i * 3 + 1]) * wt; b += Float(src[row + i * 3 + 2]) * wt
                        }
                        let d = (y * W + x) * 3
                        dst[d] = r; dst[d + 1] = g; dst[d + 2] = b
                    }
                }
            }
        }
        var out = RGB8Image(width: W, height: H)
        mid.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                for y in 0..<H {
                    for x in 0..<W {
                        var r = Float(0), g = Float(0), b = Float(0)
                        for (j, wt) in ty[y] {
                            let s = (j * W + x) * 3
                            r += src[s] * wt; g += src[s + 1] * wt; b += src[s + 2] * wt
                        }
                        let d = (y * W + x) * 3
                        dst[d] = UInt8(Swift.max(0, Swift.min(255, r.rounded())))
                        dst[d + 1] = UInt8(Swift.max(0, Swift.min(255, g.rounded())))
                        dst[d + 2] = UInt8(Swift.max(0, Swift.min(255, b.rounded())))
                    }
                }
            }
        }
        return out
    }

    /// A grid that changes nothing: for tests, and a check of the conventions.
    public static func identityGrid() -> [Float] {
        let gw = gridWidth, gh = gridHeight
        var g = [Float](repeating: 0, count: 2 * gw * gh)
        for j in 0..<gh {
            for i in 0..<gw {
                g[j * gw + i] = -1 + 2 * Float(i) / Float(gw - 1)
                g[gw * gh + j * gw + i] = -1 + 2 * Float(j) / Float(gh - 1)
            }
        }
        return g
    }

    /// Whether the ironed picture should replace ours, and why.
    public struct Verdict: Codable, Equatable {
        public var keep: Bool
        public var why: String
        /// Spread of the directions of the lines of print, degrees; nil when no lines.
        public var oursSpread: Double?
        public var ironedSpread: Double?
        public var oursLines: Int
        public var ironedLines: Int
    }

    /// Keeps the ironed picture only when both pictures show enough lines of print and
    /// the ironed one's lines agree on their direction clearly better. The page judges
    /// for itself: nothing is known of what is printed on it.
    public static func shouldKeepIroned(ours: RGB8Image, ironed: RGB8Image, mmPerPixel: Double) -> Verdict {
        let a = scoreLines(ours, mmPerPixel: mmPerPixel), b = scoreLines(ironed, mmPerPixel: mmPerPixel)
        var v = Verdict(keep: false, why: "", oursSpread: a.linesMeasured > 0 ? a.angleSpreadDeg : nil,
                        ironedSpread: b.linesMeasured > 0 ? b.angleSpreadDeg : nil,
                        oursLines: a.linesMeasured, ironedLines: b.linesMeasured)
        if a.linesMeasured < keepMinLines || b.linesMeasured < keepMinLines {
            v.why = "too few lines of print to judge (\(a.linesMeasured) before, \(b.linesMeasured) after; \(keepMinLines) are needed)"
        } else if b.angleSpreadDeg < keepSpreadShare * a.angleSpreadDeg {
            v.keep = true
            v.why = String(format: "the print's tilt spread fell from %.2f° to %.2f°", a.angleSpreadDeg, b.angleSpreadDeg)
        } else {
            v.why = String(format: "the print was no straighter (tilt spread %.2f° before, %.2f° after)", a.angleSpreadDeg, b.angleSpreadDeg)
        }
        return v
    }

    /// The whole step after the model has answered: reads `prepared` through `grid`,
    /// gives the picture at the size of `flattened`, and judges it.
    public static func finish(flattened: RGB8Image, prepared: Prepared, grid: [Float],
                              mmPerPixel: Double) -> (ironed: RGB8Image, verdict: Verdict)? {
        guard let ironed = applyGrid(grid, to: prepared.bordered, turned: prepared.turned,
                                     outputWidth: flattened.width, outputHeight: flattened.height) else { return nil }
        return (ironed, shouldKeepIroned(ours: flattened, ironed: ironed, mmPerPixel: mmPerPixel))
    }
}

/// What the ironing step did, as written to `flatten.json` under `ironing`. Absent
/// when the step was switched off.
public struct IroningReport: Codable, Equatable {
    /// The model gave an answer and its picture was judged.
    public var ran: Bool
    /// The model's picture replaced ours.
    public var kept: Bool
    /// Spread of the directions of the lines of print, degrees: ours, then the model's.
    public var oursSpreadDeg: Double? = nil
    public var ironedSpreadDeg: Double? = nil
    /// Lines of print measured in each.
    public var oursLines: Int? = nil
    public var ironedLines: Int? = nil
    /// Why it was kept or not, or why it could not run.
    public var reason: String
    /// The model's own run time, loading left out.
    public var modelSeconds: Double? = nil
    /// The whole step: border, model (and loading it), resampling and judging.
    public var totalSeconds: Double? = nil

    public init(ran: Bool, kept: Bool, reason: String) {
        self.ran = ran; self.kept = kept; self.reason = reason
    }

    public init(_ verdict: Ironing.Verdict) {
        ran = true; kept = verdict.keep; reason = verdict.why
        oursSpreadDeg = verdict.oursSpread; ironedSpreadDeg = verdict.ironedSpread
        oursLines = verdict.oursLines; ironedLines = verdict.ironedLines
    }

    /// One line for the screen.
    public var plainWords: String {
        if kept, let a = oursSpreadDeg, let b = ironedSpreadDeg {
            return String(format: "Wrinkles ironed by the model (print tilt %.2f° → %.2f°).", a, b)
        }
        return "Model's version not used: \(reason)."
    }
}
