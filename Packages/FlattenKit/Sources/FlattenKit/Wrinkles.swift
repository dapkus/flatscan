import Foundation

// Are fine wrinkles left in a flattened page?
//
// Depth cannot see wrinkles (it blurs at about 8 mm), but the photo can: crumpled paper
// is shaded in patches a few millimetres across, lighter on the faces turned to the
// light and darker on those turned away. A flat or cleanly folded page is evenly lit
// between its folds. So this looks at blank paper only, compares the light in a small
// window with the light around it, and reports how much of the blank paper stands off
// its surroundings.
//
// Shading alone is not enough. Real mail is often shaded like that with its print lying
// straight: print showing through from the back, tinted panels, a receipt handled but
// flattened well. So wrinkles are called likely only when the paper is shaded so AND
// the lines of print are still bent (LineScore.swift): both must hold.
//
// It reads the picture and nothing else: no depth, no knowledge of what is printed.
// It only reports; nothing in flattening acts on it.

public struct WrinkleOptions {
    // MARK: Weights: limits and terms of a score or an energy (10)
    /// A block's paper level is this quantile of its pixels' light, so thin strokes of
    /// print do not darken it.
    public var paperQuantile = 0.8
    /// A block darker than this share of the paper around it is ink, not paper.
    public var paperLevel = 0.8
    /// A block whose own pixels differ by more than this share of its level holds print.
    public var inkContrast = 0.15
    /// A block whose colour differs from the page's by more than this (0–255) is not
    /// plain paper.
    public var colourSpan = 30.0
    /// Shading counts as standing off its surroundings beyond this, percent.
    public var offPercent = 1.0
    /// Wrinkles are likely when this share of the blank paper stands off, and the
    /// lines of print (at least `minLines` of them) are off straight by this much over
    /// all, millimetres RMS, and by this much on the median line. The median keeps one
    /// badly bent line on an otherwise straight page from counting.
    public var likelyShare = 0.2
    public var minLines = 12
    public var likelyBendMM = 0.35
    public var likelyMedianBendMM = 0.12
    /// Fewer usable blocks than this and nothing is said.
    public var minBlocks = 200
    // MARK: Method: a step size, a count or a grid of the arithmetic (3)
    /// Side of the blocks the picture is read in, metres.
    public var block = 0.001
    /// Half-widths of the small and the large window, metres: shading finer than the
    /// small one is noise, broader than the large one is the room's light.
    public var small = 0.0015
    public var large = 0.008
    public init() {}
}

public struct WrinkleReport: Codable, Equatable {
    /// Share of the blank paper whose light stands more than `offPercent` off the light
    /// around it. About 0.02–0.06 on flat and folded pages, 0.25 and up on crumpled ones.
    public var score: Double
    /// How far the light stands off, percent: the middle value, and the 90th percentile.
    public var typicalPercent: Double
    public var strongPercent: Double
    /// Share of the picture that was blank paper and could be read.
    public var blankShare: Double
    /// The lines of print, when they were measured (only when the shading passed):
    /// how many, and how far off straight, millimetres RMS over all and on the median line.
    public var linesMeasured: Int? = nil
    public var printBendMM: Double? = nil
    public var printMedianBendMM: Double? = nil
    /// Whether fine wrinkles are likely left in the picture: shaded and bent both.
    public var likely: Bool
}

/// The gate itself, on numbers alone: the share of blank paper shaded off its
/// surroundings, and the lines of print (count, bend RMS and median-line bend, mm).
public func wrinklesLikely(shadedShare: Double, lines: Int, bendMM: Double, medianBendMM: Double,
                           options o: WrinkleOptions = WrinkleOptions()) -> Bool {
    shadedShare >= o.likelyShare && lines >= o.minLines
        && bendMM >= o.likelyBendMM && medianBendMM >= o.likelyMedianBendMM
}

/// Shading and print together: `shadingRoughness`, then, only if the shading passes,
/// the lines of print. Nil when too little blank paper can be read.
public func wrinkleSignal(_ image: RGB8Image, mmPerPixel: Double,
                          background: (UInt8, UInt8, UInt8) = (255, 255, 255),
                          options o: WrinkleOptions = WrinkleOptions()) -> WrinkleReport? {
    wrinkleSignal(image, mmPerPixel: mmPerPixel, background: background, ink: nil, options: o)
}

/// `wrinkleSignal`, with the ink map of this very picture when one was found before
/// (by the line polish); it is used only if it is the one the lines would be read from.
func wrinkleSignal(_ image: RGB8Image, mmPerPixel: Double, background: (UInt8, UInt8, UInt8),
                   ink: FoundInk?, options o: WrinkleOptions) -> WrinkleReport? {
    guard var report = shadingRoughness(image, mmPerPixel: mmPerPixel, background: background, options: o) else { return nil }
    guard report.score >= o.likelyShare else { return report }
    let lineOptions = LineScoreOptions()
    let lines = ink.flatMap { found in
        found.fits(width: image.width, height: image.height, mmPerPixel: mmPerPixel, darkShare: lineOptions.darkShare)
            ? scoreLines(ink: found.ink, w: image.width, h: image.height, mmPerPixel: mmPerPixel, options: lineOptions) : nil
    } ?? scoreLines(image, mmPerPixel: mmPerPixel, options: lineOptions)
    func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
    report.linesMeasured = lines.linesMeasured
    report.printBendMM = r3(lines.rms)
    report.printMedianBendMM = r3(lines.medianLineRms)
    report.likely = wrinklesLikely(shadedShare: report.score, lines: lines.linesMeasured, bendMM: lines.rms,
                                   medianBendMM: lines.medianLineRms, options: o)
    return report
}

/// Sum of `a` (row-major, `w` × `h`) over the square of half-width `r` round each cell,
/// cut off at the borders.
func boxSum(_ a: [Double], _ w: Int, _ h: Int, _ r: Int) -> [Double] {
    var integ = [Double](repeating: 0, count: (w + 1) * (h + 1))
    for y in 0..<h {
        var row = 0.0
        for x in 0..<w {
            row += a[y * w + x]
            integ[(y + 1) * (w + 1) + x + 1] = integ[y * (w + 1) + x + 1] + row
        }
    }
    var out = [Double](repeating: 0, count: w * h)
    for y in 0..<h {
        let y0 = max(0, y - r), y1 = min(h, y + r + 1)
        for x in 0..<w {
            let x0 = max(0, x - r), x1 = min(w, x + r + 1)
            out[y * w + x] = integ[y1 * (w + 1) + x1] - integ[y0 * (w + 1) + x1] - integ[y1 * (w + 1) + x0] + integ[y0 * (w + 1) + x0]
        }
    }
    return out
}

/// Reads a flattened picture's shading. `background` is the colour the picture was
/// filled with where there is no page; pure white counts too, since the table is
/// whitened when the page is trimmed. Only fill that reaches the picture's border is
/// taken for no page: bright paper has pure-white pixels of its own. `likely` is left
/// false. Nil when too little blank paper can be read.
public func shadingRoughness(_ image: RGB8Image, mmPerPixel: Double,
                          background: (UInt8, UInt8, UInt8) = (255, 255, 255),
                          options o: WrinkleOptions = WrinkleOptions()) -> WrinkleReport? {
    guard mmPerPixel > 0 else { return nil }
    let b = max(2, Int((o.block * 1000 / mmPerPixel).rounded()))
    let w = image.width / b, h = image.height / b
    guard w >= 8, h >= 8 else { return nil }
    let mmPerBlock = Double(b) * mmPerPixel
    let rl = max(2, Int((o.large * 1000 / mmPerBlock).rounded()))
    let rs = max(1, Int((o.small * 1000 / mmPerBlock).rounded()))
    let n = b * b
    let qTop = Int(o.paperQuantile * Double(n - 1)), qLow = Int(0.1 * Double(n - 1))

    var top = [Double](repeating: 0, count: w * h), low = top, chroma = top
    var onPage = [Bool](repeating: false, count: w * h)
    // Each block is read alone and written to its own place: the rows of blocks run
    // in bands at once, each band with its own scratch, the same bit for bit.
    image.pixels.withUnsafeBufferPointer { p in
        top.withUnsafeMutableBufferPointer { top in
            low.withUnsafeMutableBufferPointer { low in
                chroma.withUnsafeMutableBufferPointer { chroma in
                    onPage.withUnsafeMutableBufferPointer { onPage in
                        concurrentBands(h, minBand: 1) { rows in
                            var lum = [Double](repeating: 0, count: n)
                            for by in rows {
                                for bx in 0..<w {
                                    var k = 0, bg = 0
                                    var sr = 0.0, sg = 0.0, sb = 0.0
                                    for y in (by * b)..<(by * b + b) {
                                        var i = (y * image.width + bx * b) * 3
                                        for _ in 0..<b {
                                            let r = p[i], g = p[i + 1], bl = p[i + 2]
                                            if (r == background.0 && g == background.1 && bl == background.2) || (r == 255 && g == 255 && bl == 255) { bg += 1 }
                                            sr += Double(r); sg += Double(g); sb += Double(bl)
                                            lum[k] = luma(Double(r), Double(g), Double(bl))
                                            k += 1; i += 3
                                        }
                                    }
                                    lum.sort()
                                    let c = by * w + bx
                                    top[c] = lum[qTop]; low[c] = lum[qLow]
                                    chroma[c] = (max(sr, sg, sb) - min(sr, sg, sb)) / Double(n)
                                    onPage[c] = 2 * bg < n
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    // Fill counts as off the page only where it joins the border; fill-coloured blocks
    // inside the page are paper.
    var outside = [Bool](repeating: false, count: w * h)
    var stack: [Int] = []
    func seed(_ c: Int) { if !onPage[c] && !outside[c] { outside[c] = true; stack.append(c) } }
    for x in 0..<w { seed(x); seed((h - 1) * w + x) }
    for y in 0..<h { seed(y * w); seed(y * w + w - 1) }
    while let c = stack.popLast() {
        let x = c % w, y = c / w
        if x > 0 { seed(c - 1) }
        if x < w - 1 { seed(c + 1) }
        if y > 0 { seed(c - w) }
        if y < h - 1 { seed(c + w) }
    }
    for c in 0..<(w * h) { onPage[c] = !outside[c] }
    let pageCount = onPage.reduce(0) { $0 + ($1 ? 1 : 0) }
    guard pageCount >= o.minBlocks else { return nil }

    func mask(_ m: [Bool]) -> [Double] { m.map { $0 ? 1 : 0 } }
    // The paper's level round each block, and the page's own colour cast.
    let pageN = boxSum(mask(onPage), w, h, rl)
    let pageTop = boxSum(zip(top, onPage).map { $1 ? $0 : 0 }, w, h, rl)
    var casts: [Double] = []
    casts.reserveCapacity(pageCount)
    for c in 0..<(w * h) where onPage[c] { casts.append(chroma[c]) }
    casts.sort()
    let cast = casts[casts.count / 2]
    // Blocks with print in them, and one block round each; blocks at the page's rim.
    var inky = [Bool](repeating: false, count: w * h)
    for c in 0..<(w * h) { inky[c] = (top[c] - low[c]) > o.inkContrast * top[c] }
    let nearInk = boxSum(mask(inky), w, h, 1)
    let nearRim = boxSum(mask(onPage.map { !$0 }), w, h, 3)
    var paper = [Bool](repeating: false, count: w * h)
    for c in 0..<(w * h) {
        let level = pageTop[c] / max(pageN[c], 1)
        paper[c] = onPage[c] && PaperModel.wrinkleBlockIsPaper(top: top[c], level: level, chroma: chroma[c], cast: cast, options: o)
            && nearInk[c] < 0.5 && nearRim[c] < 0.5
    }
    // Light in the small window against light in the large one, over paper only.
    let paperMask = mask(paper)
    let logLight = zip(top, paper).map { $1 ? Maths.log(max($0, 1)) : 0 }
    let nS = boxSum(paperMask, w, h, rs), sS = boxSum(logLight, w, h, rs)
    let nL = boxSum(paperMask, w, h, rl), sL = boxSum(logLight, w, h, rl)
    let fullS = Double((2 * rs + 1) * (2 * rs + 1)), fullL = Double((2 * rl + 1) * (2 * rl + 1))
    var off: [Double] = []
    for c in 0..<(w * h) where paper[c] && nL[c] > 0.3 * fullL && nS[c] > 0.6 * fullS {
        off.append(abs(sS[c] / nS[c] - sL[c] / nL[c]) * 100)
    }
    guard off.count >= o.minBlocks else { return nil }
    off.sort()
    var above = 0
    for v in off where v > o.offPercent { above += 1 }
    let score = Double(above) / Double(off.count)
    func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
    return WrinkleReport(score: r3(score), typicalPercent: r3(off[off.count / 2]),
                         strongPercent: r3(off[Int(0.9 * Double(off.count - 1))]),
                         blankShare: r3(Double(off.count) / Double(w * h)),
                         likely: false)
}
