import Foundation

// Page looks: what a finished page is shown and saved as. A look is a view computed
// from the flattened picture ("Original"), which is always kept, so it can be changed
// or undone at any time. Nothing here changes how a page is flattened.
//
//   Original       the flattened picture, untouched (the identity).
//   Clean colour   the paper is brought to white and the ink and colour are kept.
//   Greyscale      Clean colour, in grey. Colour is not simply dropped: a pixel is made
//                  a little darker the more coloured it is, so a yellow highlight or a
//                  light-blue stamp, as bright as the paper in plain luminance, stays
//                  visible.
//   Black & white  for text: every pixel is set against the paper round it (not one
//                  threshold for the page), so faint strokes stay and thin ones are kept.
//                  Where a page has photos, blocks of colour or highlighter (areas wider
//                  than a stroke, neither paper nor solid ink), those areas are shown in
//                  grey instead of being cut into black and white, with a soft blend at
//                  their edge. Solid black areas stay black.
//
// Clean colour, step by step:
//   1. A grid of cells about 2 mm across. In each, for each channel, a high percentile:
//      the paper, not the strokes on it.
//   2. Close the grid (running maximum, then minimum) over a few millimetres, so print
//      narrower than that (text, rules, a highlighter band) is filled from the paper
//      beside it. What is still far darker than the paper further round (a photo, a
//      block of colour) is filled from that paper too, so it is not divided away.
//   3. Divide each pixel by the paper at its place. White paper under a tinted light is
//      divided channel by channel, which takes the cast out; coloured paper is divided
//      by its brightness only, so it keeps its colour.
//   4. A tone curve: paper goes to 255, and below it the curve is steeper than one
//      (t^gamma with gamma > 1 over paper-relative levels), so faint ink gains contrast
//      against the paper rather than losing it. Nothing is clipped below paper white.
//
// Never erasing faint ink is the rule all of this follows: no step clips below the
// paper's own level, and the black-and-white threshold sits a few noise widths under
// the paper, not at a fixed share of it.

public enum PageLook: String, CaseIterable, Codable, Sendable {
    case original
    case clean
    case greyscale
    case blackAndWhite
}

public struct PageLookOptions {
    /// Side of a paper cell, meters.
    public var cell = 0.002
    /// The level of bare paper in a cell: this fraction of its pixels are darker.
    public var percentile = 0.9
    /// Print narrower than this is filled over when the paper is found, meters.
    public var kernel = 0.008
    /// How far round a cell the paper is looked for when the cell is a picture, meters.
    public var wide = 0.04
    /// A cell whose paper is darker than this share of the paper round it is a picture
    /// or a block of colour, not shadow, and is not divided away.
    public var contentShare = 0.7
    /// The steepness of the curve below paper white (1: a plain stretch).
    public var gamma = 1.25
    /// The most a pixel is scaled up by.
    public var maxGain = 2.5
    /// Paper whose channels differ from its brightness by more than this is coloured
    /// paper and keeps its colour.
    public var neutralPaper = 0.2
    /// Greyscale: how much darker a pixel is made for its colour (share of max − min).
    public var greyChroma = 0.25
    /// Black & white: the threshold lies this many noise widths under the paper ...
    public var noiseWidths = 3.0
    /// ... and at least this share of the paper's level under it.
    public var minDrop = 0.05
    /// Black & white: below the threshold, ink darkens to black over this share of the
    /// paper's level, so a stroke's edge is smooth and a faint stroke reads grey.
    public var ramp = 0.16
    /// Black & white: a stroke is narrower than this; darker-than-paper areas wider than
    /// it are pictures or colour and are left in grey, meters.
    public var strokeWidth = 0.002
    /// Black & white: areas darker than this share of the paper are solid ink.
    public var solidInk = 0.45
    public init() {}
}

public struct PageLookReport: Codable, Equatable {
    public var look: String
    /// The paper was found and evened (Clean, Greyscale, Black & white).
    public var paperFound = false
    /// White paper under a tinted light: the cast was taken out.
    public var castRemoved = false
    /// Black & white: share of the page left in grey (photos, colour, highlighter).
    public var greyShare = 0.0
    /// Black & white: lone dots of one or two pixels taken out as noise.
    public var specksRemoved = 0
    public var seconds = 0.0

    public var plainWords: String {
        var s = "look \(look)"
        if look == PageLook.original.rawValue { return s + ": the flattened picture as it is" }
        s += paperFound ? "; paper evened to white" : "; too little paper found, the light was left as it is"
        if castRemoved { s += ", colour cast taken out" }
        if look == PageLook.blackAndWhite.rawValue {
            s += "; \(Int((greyShare * 100).rounded()))% of the page kept in grey; \(specksRemoved) specks removed"
        }
        return s + "; \(seconds) s"
    }
}

/// The page in the look asked for. `pixelsPerMeter` is the picture's resolution (300 DPI
/// is about 11 811). Original returns the picture unchanged.
public func applyPageLook(_ look: PageLook, to image: RGB8Image, pixelsPerMeter: Double,
                          options: PageLookOptions = PageLookOptions()) -> (image: RGB8Image, report: PageLookReport) {
    let start = ProcessInfo.processInfo.systemUptime
    var report = PageLookReport(look: look.rawValue)
    func done(_ out: RGB8Image) -> (image: RGB8Image, report: PageLookReport) {
        report.seconds = ((ProcessInfo.processInfo.systemUptime - start) * 1000).rounded() / 1000
        return (out, report)
    }
    guard look != .original, image.width > 2, image.height > 2 else { return done(image) }
    let ppm = pixelsPerMeter > 0 ? pixelsPerMeter : 300 / 0.0254

    var out = image
    let clean = cleanColour(&out, pixelsPerMeter: ppm, options: options)
    report.paperFound = clean.paperFound
    report.castRemoved = clean.castRemoved
    if look == .clean { return done(out) }

    let grey = greyLevels(out, chroma: options.greyChroma)
    if look == .greyscale { return done(greyImage(grey, width: out.width, height: out.height)) }

    let bw = blackAndWhite(grey, width: out.width, height: out.height, pixelsPerMeter: ppm, options: options)
    report.greyShare = bw.greyShare
    report.specksRemoved = bw.specks
    return done(greyImage(bw.levels, width: out.width, height: out.height))
}

// MARK: Clean colour

/// Paper levels on a grid: per cell a high percentile of each channel.
private struct LookGrid {
    var gw: Int, gh: Int, cell: Int
    var v: [[Double]]   // three channels, gw × gh
    func lum(_ i: Int) -> Double { 0.299 * v[0][i] + 0.587 * v[1][i] + 0.114 * v[2][i] }
}

private func lookPaperGrid(_ image: RGB8Image, cell: Int, percentile: Double) -> LookGrid {
    let w = image.width, h = image.height
    let gw = (w + cell - 1) / cell, gh = (h + cell - 1) / cell
    var v = [[Double]](repeating: [Double](repeating: 0, count: gw * gh), count: 3)
    var hist = [Int](repeating: 0, count: 3 * 256)
    image.pixels.withUnsafeBufferPointer { p in
        for gy in 0..<gh { for gx in 0..<gw {
            for k in 0..<(3 * 256) { hist[k] = 0 }
            var n = 0
            for y in (gy * cell)..<min(h, gy * cell + cell) {
                var i = (y * w + gx * cell) * 3
                for _ in (gx * cell)..<min(w, gx * cell + cell) {
                    hist[Int(p[i])] += 1; hist[256 + Int(p[i + 1])] += 1; hist[512 + Int(p[i + 2])] += 1
                    i += 3; n += 1
                }
            }
            let want = max(1, Int((Double(n) * (1 - percentile)).rounded(.up)))
            for c in 0..<3 {
                var seen = 0, k = 255
                while k > 0 { seen += hist[c * 256 + k]; if seen >= want { break }; k -= 1 }
                v[c][gy * gw + gx] = Double(k)
            }
        } }
    }
    return LookGrid(gw: gw, gh: gh, cell: cell, v: v)
}

/// A running maximum (or minimum) over a square of the given radius, separably.
private func lookRunningExtreme(_ a: [Double], _ gw: Int, _ gh: Int, radius r: Int, maximum: Bool) -> [Double] {
    guard r > 0 else { return a }
    var mid = a
    for y in 0..<gh { for x in 0..<gw {
        var m = a[y * gw + x]
        for k in max(0, x - r)...min(gw - 1, x + r) {
            let q = a[y * gw + k]
            m = maximum ? max(m, q) : min(m, q)
        }
        mid[y * gw + x] = m
    } }
    var out = mid
    for y in 0..<gh { for x in 0..<gw {
        var m = mid[y * gw + x]
        for k in max(0, y - r)...min(gh - 1, y + r) {
            let q = mid[k * gw + x]
            m = maximum ? max(m, q) : min(m, q)
        }
        out[y * gw + x] = m
    } }
    return out
}

/// The mean over a square of the given radius.
private func lookRunningMean(_ a: [Double], _ gw: Int, _ gh: Int, radius r: Int) -> [Double] {
    guard r > 0 else { return a }
    var sum = [Double](repeating: 0, count: (gw + 1) * (gh + 1))
    for y in 0..<gh {
        var rs = 0.0
        for x in 0..<gw {
            rs += a[y * gw + x]
            sum[(y + 1) * (gw + 1) + x + 1] = sum[y * (gw + 1) + x + 1] + rs
        }
    }
    var out = a
    for y in 0..<gh { for x in 0..<gw {
        let x0 = max(0, x - r), x1 = min(gw, x + r + 1), y0 = max(0, y - r), y1 = min(gh, y + r + 1)
        let s = sum[y1 * (gw + 1) + x1] - sum[y0 * (gw + 1) + x1] - sum[y1 * (gw + 1) + x0] + sum[y0 * (gw + 1) + x0]
        out[y * gw + x] = s / Double((x1 - x0) * (y1 - y0))
    } }
    return out
}

/// Bilinear weights of a pixel's place on a grid of cells of `cell` pixels.
@inline(__always)
private func gridPlace(_ p: Int, cell: Int, count: Int) -> (Int, Int, Double) {
    let f = (Double(p) + 0.5) / Double(cell) - 0.5
    let a = max(0, min(count - 1, Int(f.rounded(.down))))
    let b = min(count - 1, a + 1)
    return (a, b, max(0, min(1, f - Double(a))))
}

private func cleanColour(_ image: inout RGB8Image, pixelsPerMeter ppm: Double,
                         options: PageLookOptions) -> (paperFound: Bool, castRemoved: Bool) {
    let w = image.width, h = image.height
    let cell = max(2, Int((options.cell * ppm).rounded()))
    let grid = lookPaperGrid(image, cell: cell, percentile: options.percentile)
    let gw = grid.gw, gh = grid.gh, count = gw * gh

    // Close: print narrower than the kernel is filled from the paper beside it.
    let r = max(1, Int((options.kernel / 2 * ppm / Double(cell)).rounded(.up)))
    var back = (0..<3).map { c in
        lookRunningExtreme(lookRunningExtreme(grid.v[c], gw, gh, radius: r, maximum: true),
                           gw, gh, radius: r, maximum: false)
    }
    func lumOf(_ b: [[Double]], _ i: Int) -> Double { 0.299 * b[0][i] + 0.587 * b[1][i] + 0.114 * b[2][i] }

    // Pictures and blocks of colour: far darker than the paper round them. Their paper
    // is taken from round them, so they are not divided away.
    let rw = max(r + 1, Int((options.wide / 2 * ppm / Double(cell)).rounded(.up)))
    let around = (0..<3).map { c in
        lookRunningMean(lookRunningExtreme(back[c], gw, gh, radius: rw, maximum: true), gw, gh, radius: rw)
    }
    var paperCells = 0
    for i in 0..<count {
        let l = lumOf(back, i), la = lumOf(around, i)
        if l < options.contentShare * la {
            for c in 0..<3 { back[c][i] = around[c][i] }
        } else {
            paperCells += 1
        }
    }
    back = back.map { lookRunningMean($0, gw, gh, radius: 1) }

    // The paper must be there, and light enough to be paper.
    var levels = (0..<count).map { lumOf(back, $0) }
    levels.sort()
    let sheetLevel = levels[min(count - 1, Int(Double(count) * 0.9))]
    guard paperCells * 4 >= count, sheetLevel >= 100 else { return (false, false) }

    // The sheet's colour: the middle of the brightest paper.
    var sheet = [0.0, 0.0, 0.0]
    let bright = (0..<count).filter { lumOf(back, $0) >= levels[count / 2] }
    for c in 0..<3 {
        let s = bright.map { back[c][$0] }.sorted()
        sheet[c] = s.isEmpty ? sheetLevel : s[s.count / 2]
    }
    let sheetLum = 0.299 * sheet[0] + 0.587 * sheet[1] + 0.114 * sheet[2]
    let neutral = sheetLum > 0 && sheet.allSatisfy { abs($0 / sheetLum - 1) <= options.neutralPaper }

    // The tone curve over paper-relative level t, by table.
    let steps = 2048
    let curve = (0...steps).map { k -> Double in 255 * pow(Double(k) / Double(steps), options.gamma) }
    let floorLevel = 255 / options.maxGain

    image.pixels.withUnsafeMutableBufferPointer { px in
        for y in 0..<h {
            let (y0, y1, ty) = gridPlace(y, cell: cell, count: gh)
            for x in 0..<w {
                let (x0, x1, tx) = gridPlace(x, cell: cell, count: gw)
                let w00 = (1 - tx) * (1 - ty), w10 = tx * (1 - ty), w01 = (1 - tx) * ty, w11 = tx * ty
                let i00 = y0 * gw + x0, i10 = y0 * gw + x1, i01 = y1 * gw + x0, i11 = y1 * gw + x1
                let b0 = w00 * back[0][i00] + w10 * back[0][i10] + w01 * back[0][i01] + w11 * back[0][i11]
                let b1 = w00 * back[1][i00] + w10 * back[1][i10] + w01 * back[1][i01] + w11 * back[1][i11]
                let b2 = w00 * back[2][i00] + w10 * back[2][i10] + w01 * back[2][i01] + w11 * back[2][i11]
                let i = (y * w + x) * 3
                if neutral {
                    // Each channel by its own paper: the cast goes too.
                    px[i] = toned(px[i], max(floorLevel, b0), curve, steps)
                    px[i + 1] = toned(px[i + 1], max(floorLevel, b1), curve, steps)
                    px[i + 2] = toned(px[i + 2], max(floorLevel, b2), curve, steps)
                } else {
                    // Coloured paper keeps its colour: every channel by its brightness.
                    let bl = max(floorLevel, 0.299 * b0 + 0.587 * b1 + 0.114 * b2)
                    px[i] = toned(px[i], bl, curve, steps)
                    px[i + 1] = toned(px[i + 1], bl, curve, steps)
                    px[i + 2] = toned(px[i + 2], bl, curve, steps)
                }
            }
        }
    }
    return (true, neutral && sheet.contains { abs($0 / sheetLum - 1) > 0.02 })
}

@inline(__always)
private func toned(_ v: UInt8, _ paper: Double, _ curve: [Double], _ steps: Int) -> UInt8 {
    let t = Double(v) / paper
    if t >= 1 { return 255 }
    return UInt8(max(0, min(255, curve[Int(t * Double(steps))].rounded())))
}

// MARK: Greyscale

/// Grey levels: luminance, made darker by a share of the colour's strength, so colour
/// as bright as the paper does not vanish.
private func greyLevels(_ image: RGB8Image, chroma: Double) -> [UInt8] {
    let n = image.width * image.height
    var g = [UInt8](repeating: 0, count: n)
    image.pixels.withUnsafeBufferPointer { p in
        for k in 0..<n {
            let r = Double(p[k * 3]), gg = Double(p[k * 3 + 1]), b = Double(p[k * 3 + 2])
            let l = 0.299 * r + 0.587 * gg + 0.114 * b
            let c = max(r, gg, b) - min(r, gg, b)
            g[k] = UInt8(max(0, min(255, (l - chroma * c).rounded())))
        }
    }
    return g
}

private func greyImage(_ g: [UInt8], width: Int, height: Int) -> RGB8Image {
    var px = [UInt8](repeating: 0, count: g.count * 3)
    for k in 0..<g.count { px[k * 3] = g[k]; px[k * 3 + 1] = g[k]; px[k * 3 + 2] = g[k] }
    return RGB8Image(width: width, height: height, pixels: px) ?? RGB8Image(width: width, height: height)
}

// MARK: Black & white

private func blackAndWhite(_ g: [UInt8], width w: Int, height h: Int, pixelsPerMeter ppm: Double,
                           options: PageLookOptions) -> (levels: [UInt8], greyShare: Double, specks: Int) {
    let n = w * h
    // The paper round each place: a high percentile per 2 mm cell, closed. After Clean
    // colour it is near 255 almost everywhere; where the light could not be evened it
    // follows the light.
    let cell = max(2, Int((options.cell * ppm).rounded()))
    let gw = (w + cell - 1) / cell, gh = (h + cell - 1) / cell
    var paper = [Double](repeating: 255, count: gw * gh)
    var hist = [Int](repeating: 0, count: 256)
    g.withUnsafeBufferPointer { p in
        for gy in 0..<gh { for gx in 0..<gw {
            for k in 0..<256 { hist[k] = 0 }
            var cnt = 0
            for y in (gy * cell)..<min(h, gy * cell + cell) {
                for x in (gx * cell)..<min(w, gx * cell + cell) { hist[Int(p[y * w + x])] += 1; cnt += 1 }
            }
            let want = max(1, Int((Double(cnt) * (1 - options.percentile)).rounded(.up)))
            var seen = 0, k = 255
            while k > 0 { seen += hist[k]; if seen >= want { break }; k -= 1 }
            paper[gy * gw + gx] = Double(k)
        } }
    }
    let r = max(1, Int((options.kernel / 2 * ppm / Double(cell)).rounded(.up)))
    paper = lookRunningExtreme(lookRunningExtreme(paper, gw, gh, radius: r, maximum: true), gw, gh, radius: r, maximum: false)
    paper = lookRunningMean(paper, gw, gh, radius: 1)
    for i in 0..<paper.count { paper[i] = max(paper[i], 60) }

    func paperAt(_ x: Int, _ y: Int) -> Double {
        let (x0, x1, tx) = gridPlace(x, cell: cell, count: gw)
        let (y0, y1, ty) = gridPlace(y, cell: cell, count: gh)
        return (paper[y0 * gw + x0] * (1 - tx) + paper[y0 * gw + x1] * tx) * (1 - ty)
            + (paper[y1 * gw + x0] * (1 - tx) + paper[y1 * gw + x1] * tx) * ty
    }

    // The paper's noise: how far bare paper falls under its level, from the pixels
    // within 10% of it (a median and a median absolute deviation, so print does not count).
    var drops = [Int](repeating: 0, count: 64)
    var dropCount = 0
    let stride = max(1, Int(Double(n / 400_000).squareRoot()))
    for y in Swift.stride(from: 0, to: h, by: stride) {
        for x in Swift.stride(from: 0, to: w, by: stride) {
            let b = paperAt(x, y)
            let d = b - Double(g[y * w + x])
            if d < 0.1 * b { drops[max(0, min(63, Int(d.rounded())))] += 1; dropCount += 1 }
        }
    }
    func quantile(_ hist: [Int], _ total: Int, _ q: Double) -> Double {
        var seen = 0
        for k in 0..<hist.count { seen += hist[k]; if Double(seen) >= q * Double(total) { return Double(k) } }
        return Double(hist.count - 1)
    }
    let medianDrop = dropCount > 0 ? quantile(drops, dropCount, 0.5) : 0
    var spread = [Int](repeating: 0, count: 64)
    for k in 0..<64 { spread[min(63, Int(abs(Double(k) - medianDrop)))] += drops[k] }
    let sigma = dropCount > 0 ? 1.4826 * quantile(spread, dropCount, 0.5) : 2
    let noiseDrop = medianDrop + options.noiseWidths * max(1, sigma)

    // Areas, not strokes: a fine grid of cell maxima, then a running maximum over a
    // stroke's half-width. Where even that stays under the threshold, the place is in
    // something wider than a stroke.
    let fine = max(1, Int((options.strokeWidth / 4 * ppm).rounded()))
    let fw = (w + fine - 1) / fine, fh = (h + fine - 1) / fine
    var fineMax = [Double](repeating: 0, count: fw * fh)
    for y in 0..<h { for x in 0..<w {
        let k = (y / fine) * fw + x / fine
        let v = Double(g[y * w + x])
        if v > fineMax[k] { fineMax[k] = v }
    } }
    fineMax = lookRunningExtreme(fineMax, fw, fh, radius: 2, maximum: true)
    var area = [Double](repeating: 0, count: fw * fh)
    for fy in 0..<fh { for fx in 0..<fw {
        let x = min(w - 1, fx * fine + fine / 2), y = min(h - 1, fy * fine + fine / 2)
        let b = paperAt(x, y)
        let threshold = b - max(options.minDrop * b, noiseDrop)
        let m = fineMax[fy * fw + fx]
        // In an area, and not solid ink: left in grey.
        if m < threshold && m >= options.solidInk * b { area[fy * fw + fx] = 1 }
    } }
    // Smoothed over a few millimetres: an area dotted with text stays one area.
    let smooth = max(1, Int((0.002 * ppm / Double(fine)).rounded()))
    let share = lookRunningMean(lookRunningExtreme(area, fw, fh, radius: 1, maximum: true), fw, fh, radius: smooth)

    // Threshold every pixel against its paper.
    var out = [UInt8](repeating: 255, count: n)
    var ink = [Bool](repeating: false, count: n)
    var greyWeight = [UInt8](repeating: 0, count: n)
    var greyPixels = 0
    for y in 0..<h {
        let (fy0, fy1, fty) = gridPlace(y, cell: fine, count: fh)
        for x in 0..<w {
            let k = y * w + x
            let b = paperAt(x, y)
            let drop = max(options.minDrop * b, noiseDrop)
            let threshold = b - drop
            let ramp = max(2 * drop, options.ramp * b)
            let v = Double(g[k])
            if v < threshold {
                ink[k] = true
                out[k] = UInt8(max(0, min(153, (153 * (v - (threshold - ramp)) / ramp).rounded())))
            }
            let (fx0, fx1, ftx) = gridPlace(x, cell: fine, count: fw)
            let s = (share[fy0 * fw + fx0] * (1 - ftx) + share[fy0 * fw + fx1] * ftx) * (1 - fty)
                + (share[fy1 * fw + fx0] * (1 - ftx) + share[fy1 * fw + fx1] * ftx) * fty
            let wgt = max(0, min(1, (s - 0.25) / 0.25))
            greyWeight[k] = UInt8((wgt * 255).rounded())
            if wgt > 0.5 { greyPixels += 1 }
        }
    }

    // Lone specks of one or two pixels are noise, not print: the smallest dot of print
    // at 300 DPI is several pixels.
    var specks = 0
    func neighbours(_ x: Int, _ y: Int) -> (count: Int, last: Int) {
        var c = 0, last = -1
        for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
            let xx = x + dx, yy = y + dy
            if xx >= 0, yy >= 0, xx < w, yy < h, ink[yy * w + xx] { c += 1; last = yy * w + xx }
        } }
        return (c, last)
    }
    var lone: [Int] = []
    for y in 0..<h { for x in 0..<w where ink[y * w + x] {
        let nb = neighbours(x, y)
        if nb.count == 0 {
            lone.append(y * w + x)
        } else if nb.count == 1 {
            let other = neighbours(nb.last % w, nb.last / w)
            if other.count == 1 { lone.append(y * w + x) }
        }
    } }
    for k in lone where greyWeight[k] < 128 { out[k] = 255; specks += 1 }

    // Areas wider than a stroke keep their grey; the blend is soft at their edge.
    for k in 0..<n where greyWeight[k] > 0 {
        let wgt = Double(greyWeight[k]) / 255
        out[k] = UInt8((Double(out[k]) * (1 - wgt) + Double(g[k]) * wgt).rounded())
    }
    return (out, Double(greyPixels) / Double(max(1, n)), specks)
}
