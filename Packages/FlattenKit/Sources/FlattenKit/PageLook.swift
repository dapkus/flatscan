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
//   1. The paper and the light on it, from the one estimate (PaperLight.swift): the
//      level bare paper has at every place, followed into shadows and carried under
//      photos and blocks of colour, which are therefore not divided away.
//   2. Divide each pixel by the paper at its place. White paper under a tinted light is
//      divided channel by channel, which takes the cast out; coloured paper is divided
//      by its brightness only, so it keeps its colour.
//   3. A tone curve over paper-relative levels t (`tone`): the paper's middle level goes
//      to 255 and ink is deepened, but just under paper white the curve is no steeper than
//      the photo. A curve that is steeper there (t^1.4, until 0.41) deepens the paper's
//      grain and the relief of creases too, and print on it reads worse. No level comes
//      out lighter against white than it was against the paper, and nothing under the
//      paper's middle level is clipped.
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

/// Which recipe the looks are made by. Raise it whenever a look comes out differently from
/// the same picture: the app names the looks it keeps by it, so an old one is made again.
/// 2: the tone curve of 0.41.
public let pageLookRecipe = 2

enum PageLookLimits {
    /// White is set at the paper's middle level, but never lower than this share of
    /// its bright level.
    static let lowestWhite = 0.92
    /// The most a pixel is scaled up by.
    static let maxGain = 2.5
    /// Greyscale: how much darker a pixel is made for its colour (share of max − min).
    static let greyChroma = 0.25
    /// Black & white: the threshold lies this many noise widths under the paper ...
    static let noiseWidths = 3.0
    /// ... and at least this share of the paper's level under it.
    static let minDrop = 0.05
    /// Black & white: the steepness of the tone curve its page is evened with (t^gamma).
    /// Faint ink is deepened just under white; the grain deepened with it goes at the
    /// threshold, which Clean colour and Greyscale do not have.
    static let blackAndWhiteGamma = 1.4
    /// Black & white: under the threshold a pixel darkens in proportion to its depth
    /// under the paper, reaching black at this share of the paper's level. Print is
    /// deeper than that and comes out black, with smooth edges no wider than they were;
    /// a faint mark comes out grey, at least as plain against the white as it was. Making
    /// faint marks black too was tried: it blackens show-through from the back of the
    /// sheet and the paper's grain as well, which cannot be told from pencil.
    static let ramp = 0.55
    /// Black & white: a stroke is narrower than this; darker-than-paper areas wider than
    /// it are pictures or colour and are left in grey, meters.
    static let strokeWidth = 0.002
    /// Black & white: areas whose brightness is under this share of the paper's are
    /// solid ink (a dark colour, such as a teal banner, is brighter than this and stays
    /// grey, so dark print on it is kept).
    static let solidInk = 0.2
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
public func applyPageLook(_ look: PageLook, to image: RGB8Image, pixelsPerMeter: Double) -> (image: RGB8Image, report: PageLookReport) {
    let start = ProcessInfo.processInfo.systemUptime
    var report = PageLookReport(look: look.rawValue)
    func done(_ out: RGB8Image) -> (image: RGB8Image, report: PageLookReport) {
        report.seconds = ((ProcessInfo.processInfo.systemUptime - start) * 1000).rounded() / 1000
        return (out, report)
    }
    guard look != .original, image.width > 2, image.height > 2 else { return done(image) }
    let ppm = pixelsPerMeter > 0 ? pixelsPerMeter : 300 / 0.0254

    var out = image
    let clean = cleanColour(&out, pixelsPerMeter: ppm,
                            tone: look == .blackAndWhite ? { Maths.pow($0, PageLookLimits.blackAndWhiteGamma) } : tone)
    report.paperFound = clean.paperFound
    report.castRemoved = clean.castRemoved
    if look == .clean { return done(out) }

    let grey = greyLevels(out, chroma: PageLookLimits.greyChroma)
    if look == .greyscale { return done(greyImage(grey, width: out.width, height: out.height)) }

    let bw = blackAndWhite(grey, brightness: greyLevels(out, chroma: 0), width: out.width, height: out.height, pixelsPerMeter: ppm)
    report.greyShare = bw.greyShare
    report.specksRemoved = bw.specks
    return done(greyImage(bw.levels, width: out.width, height: out.height))
}

// MARK: Clean colour

private func cleanColour(_ image: inout RGB8Image, pixelsPerMeter ppm: Double, tone: (Double) -> Double) -> (paperFound: Bool, castRemoved: Bool) {
    let w = image.width, h = image.height
    let light = estimatePaperLight(image, pixelsPerMeter: ppm)
    // The paper must be there, and light enough to be paper.
    guard light.found else { return (false, false) }
    let gw = light.gridWidth, gh = light.gridHeight, cell = light.cell
    var back = light.level
    let sheet = light.sheet, sheetLum = light.sheetLuminance, neutral = light.neutral

    // The tone curve over paper-relative level t, by table.
    // White is set at the paper's middle level, not its bright end, so that the
    // paper's own grain goes to white too: a sample of the page divided by its paper,
    // and the median of what is near 1.
    var near = [Int](repeating: 0, count: 201)
    var nearCount = 0
    image.pixels.withUnsafeBufferPointer { px in
        for y in Swift.stride(from: 0, to: h, by: 3) {
            let (y0, y1, ty) = gridPlace(y, cell: cell, count: gh)
            for x in Swift.stride(from: 0, to: w, by: 3) {
                let (x0, x1, tx) = gridPlace(x, cell: cell, count: gw)
                let i00 = y0 * gw + x0, i10 = y0 * gw + x1, i01 = y1 * gw + x0, i11 = y1 * gw + x1
                var b = 0.0
                for (c, k) in [0.299, 0.587, 0.114].enumerated() {
                    b += k * ((back[c][i00] * (1 - tx) + back[c][i10] * tx) * (1 - ty)
                              + (back[c][i01] * (1 - tx) + back[c][i11] * tx) * ty)
                }
                guard b > 1 else { continue }
                let i = (y * w + x) * 3
                let t = (0.299 * Double(px[i]) + 0.587 * Double(px[i + 1]) + 0.114 * Double(px[i + 2])) / b
                guard t > 0.85, t < 1.05 else { continue }
                near[Int(((t - 0.85) * 1000).rounded())] += 1
                nearCount += 1
            }
        }
    }
    var knee = 1.0
    if nearCount > 100 {
        var seen = 0
        for k in 0..<near.count {
            seen += near[k]
            if seen * 2 >= nearCount { knee = 0.85 + Double(k) / 1000; break }
        }
    }
    knee = max(PageLookLimits.lowestWhite, min(1, knee))
    for c in 0..<3 { back[c] = back[c].map { $0 * knee } }

    let steps = 2048
    let curve = (0...steps).map { 255 * tone(Double($0) / Double(steps)) }
    let floorLevel = 255 / PageLookLimits.maxGain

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

/// Clean colour's and Greyscale's tone for a level `t` of the paper's (1: paper white, 0: black):
/// t − t(1 − t)². At paper white its slope is 1, so grain and faint ink keep the depth
/// they have; it is nowhere above t, so nothing gets fainter; half the paper's level goes
/// to three eighths, so print comes out darker.
func tone(_ t: Double) -> Double { t - t * (1 - t) * (1 - t) }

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

private func blackAndWhite(_ g: [UInt8], brightness lum: [UInt8], width w: Int, height h: Int, pixelsPerMeter ppm: Double) -> (levels: [UInt8], greyShare: Double, specks: Int) {
    let n = w * h
    // The paper round each place: a high percentile per 2 mm cell, closed. After Clean
    // colour it is near 255 almost everywhere; where the light could not be evened it
    // follows the light.
    let cell = max(2, Int((PaperLightLimits.cell * ppm).rounded()))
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
            let want = max(1, Int((Double(cnt) * (1 - PaperLightLimits.percentile)).rounded(.up)))
            var seen = 0, k = 255
            while k > 0 { seen += hist[k]; if seen >= want { break }; k -= 1 }
            paper[gy * gw + gx] = Double(k)
        } }
    }
    let r = max(1, Int((PaperLightLimits.kernel / 2 * ppm / Double(cell)).rounded(.up)))
    paper = gridRunningExtreme(gridRunningExtreme(paper, gw, gh, radius: r, maximum: true), gw, gh, radius: r, maximum: false)
    // A photo or a grey block is not paper: its paper is that round it, as in Clean colour.
    let rw = max(r + 1, Int((PaperLightLimits.wide / 2 * ppm / Double(cell)).rounded(.up)))
    let around = gridRunningMean(gridRunningExtreme(paper, gw, gh, radius: rw, maximum: true), gw, gh, radius: rw)
    for i in 0..<paper.count where paper[i] < PaperLightLimits.contentShare * around[i] { paper[i] = around[i] }
    paper = gridRunningMean(paper, gw, gh, radius: 1)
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
    let noiseDrop = medianDrop + PageLookLimits.noiseWidths * max(1, sigma)

    // Areas, not strokes: a fine grid of cell maxima, then a running maximum over a
    // stroke's half-width. Where even that stays under the threshold, the place is in
    // something wider than a stroke.
    let fine = max(1, Int((PageLookLimits.strokeWidth / 4 * ppm).rounded()))
    let fw = (w + fine - 1) / fine, fh = (h + fine - 1) / fine
    var fineMax = [Double](repeating: 0, count: fw * fh), lumMax = fineMax
    for y in 0..<h { for x in 0..<w {
        let k = (y / fine) * fw + x / fine
        let v = Double(g[y * w + x]), l = Double(lum[y * w + x])
        if v > fineMax[k] { fineMax[k] = v }
        if l > lumMax[k] { lumMax[k] = l }
    } }

    fineMax = gridRunningExtreme(fineMax, fw, fh, radius: 2, maximum: true)
    lumMax = gridRunningExtreme(lumMax, fw, fh, radius: 2, maximum: true)
    var area = [Double](repeating: 0, count: fw * fh)
    for fy in 0..<fh { for fx in 0..<fw {
        let x = min(w - 1, fx * fine + fine / 2), y = min(h - 1, fy * fine + fine / 2)
        let b = paperAt(x, y)
        let threshold = b - max(PageLookLimits.minDrop * b, noiseDrop)
        let m = fineMax[fy * fw + fx]
        // In an area, and not solid ink: left in grey.
        if m < threshold && lumMax[fy * fw + fx] >= PageLookLimits.solidInk * b { area[fy * fw + fx] = 1 }
    } }
    let smooth = max(1, Int((0.002 * ppm / Double(fine)).rounded()))
    // Grown back by the reach of the maximum (which ate into each area's edge), then
    // smoothed over a few millimetres: an area dotted with text stays one area.
    let share = gridRunningMean(gridRunningExtreme(area, fw, fh, radius: 4, maximum: true), fw, fh, radius: smooth)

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
            let drop = max(PageLookLimits.minDrop * b, noiseDrop)
            let threshold = b - drop
            let v = Double(g[k])
            let (fx0, fx1, ftx) = gridPlace(x, cell: fine, count: fw)
            if v < threshold {
                ink[k] = true
                let ramp = max(3 * drop, PageLookLimits.ramp * b)
                out[k] = UInt8(max(0, min(255, (255 * (1 - (b - v) / ramp)).rounded())))
            }
            let s = (share[fy0 * fw + fx0] * (1 - ftx) + share[fy0 * fw + fx1] * ftx) * (1 - fty)
                + (share[fy1 * fw + fx0] * (1 - ftx) + share[fy1 * fw + fx1] * ftx) * fty
            let wgt = max(0, min(1, (s - 0.2) / 0.2))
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
