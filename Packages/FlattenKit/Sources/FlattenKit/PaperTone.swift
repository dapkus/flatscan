import Foundation

// Two things a finished picture shows of a flattening that went wrong, read from the tone of its paper
// (docs/STAGES.md, section 7): the page's own paper does not reach the picture's sides, and part of the
// paper is much darker than the rest.

/// What the tone of a finished picture's paper says about it.
public struct PaperToneReport: Codable, Equatable {
    /// How light the picture is along its sides, as a share of its lightest paper: of its three darkest sides the
    /// lightest. A page's paper reaches its sides, or a picture printed to the rim leaves one or two of them light; where
    /// three sides are dark, the paper lies inside the picture and what is round it is something else. Of a spread, the
    /// darker page's, its gutter side left out. Nil when the picture is too small to say.
    public var sides: Double?
    /// The share of the picture that is bare paper of the page's own colour and much darker than its lightest paper
    /// (`PaperToneLimits.darkPaper`): a panel in shade, or a tone left in bands across the folds. Of a spread,
    /// the darker page's: on the whole picture one page's shade is lost in the other's light.
    public var dark: Double?

    public init(sides: Double?, dark: Double?) { self.sides = sides; self.dark = dark }
}

/// The measures' own numbers. The limits that mark a page are in `EvidenceLimits`.
enum PaperToneLimits {
    /// The sides are read this far in from the paint, mm, in pixels of about `sidePixelMM`.
    static let sideMM = 12.0
    static let sidePixelMM = 1.0
    /// The lightest paper is what this share of the picture does not reach.
    static let lightest = 0.9
    /// A side with fewer unpainted pixels than this says nothing and counts as light.
    static let sideLeast = 50
    /// The paper's tone is read in squares of this size, mm, in pixels of about `tonePixelMM`.
    static let squareMM = 5.0
    static let tonePixelMM = 0.33
    /// A square is bare when its lighter pixels differ from its middle one by less than this share of its tone.
    static let bareSpread = 0.06
    /// A square is the page's own paper when no colour of it is further than this from the paper's, each colour as a
    /// share of the mean of the three, so that shade does not count.
    static let ownColour = 0.1
    /// Paper is dark under this share of the lightest paper.
    static let darkPaper = 0.8
}

private func levels(_ v: [Double], _ share: Double) -> Double {
    v.sorted()[min(v.count - 1, Int(share * Double(v.count)))]
}

/// The mean of red, green and blue at each pixel of `small`, and which pixels are the paint, to within what
/// making it smaller does to the paint's colour.
private func tones(_ small: RGB8Image, paint: UInt32?) -> (light: [Double], painted: [Bool]) {
    let n = small.width * small.height
    var light = [Double](repeating: 0, count: n), painted = [Bool](repeating: false, count: n)
    let c = paint.map { (Int($0 >> 16 & 0xFF), Int($0 >> 8 & 0xFF), Int($0 & 0xFF)) }
    small.pixels.withUnsafeBufferPointer { p in
        for i in 0..<n {
            let r = Int(p[i * 3]), g = Int(p[i * 3 + 1]), b = Int(p[i * 3 + 2])
            light[i] = Double(r + g + b) / 3
            if let c { painted[i] = abs(r - c.0) <= 1 && abs(g - c.1) <= 1 && abs(b - c.2) <= 1 }
        }
    }
    return (light, painted)
}

/// `PaperToneReport.sides` of one page's picture. `gutter`: the side at a book's gutter (0 top, 1 bottom, 2 left, 3 right),
/// which is no side of the paper.
func paperAtSides(_ image: RGB8Image, mmPerPixel: Double, gutter: Int? = nil) -> Double? {
    typealias L = PaperToneLimits
    let f = max(1, Int((L.sidePixelMM / mmPerPixel).rounded()))
    let small = boxDownsample(image, factor: f)
    let w = small.width, h = small.height, k = max(1, Int(L.sideMM / (mmPerPixel * Double(f))))
    guard w > 3 * k, h > 3 * k else { return nil }
    let (light, painted) = tones(small, paint: borderPaint(image))
    let paper = light.indices.filter { !painted[$0] }.map { light[$0] }
    guard !paper.isEmpty else { return nil }
    let lightest = max(1, levels(paper, L.lightest))
    let strips: [(Range<Int>, Range<Int>)] = [(0..<w, 0..<k), (0..<w, (h - k)..<h), (0..<k, 0..<h), ((w - k)..<w, 0..<h)]
    var sides: [Double] = []
    for (s, strip) in strips.enumerated() where s != gutter {
        var v: [Double] = []
        for y in strip.1 { for x in strip.0 where !painted[y * w + x] { v.append(light[y * w + x]) } }
        sides.append(v.count >= L.sideLeast ? median(v) / lightest : 1)
    }
    return sides.sorted()[2]
}

/// `PaperToneReport.dark` of a finished picture.
func darkPaper(_ image: RGB8Image, mmPerPixel: Double) -> Double? {
    typealias L = PaperToneLimits
    let f = max(1, Int((L.tonePixelMM / mmPerPixel).rounded()))
    let small = boxDownsample(image, factor: f)
    let k = max(2, Int(L.squareMM / (mmPerPixel * Double(f))))
    let w = small.width / k, h = small.height / k
    guard w >= 4, h >= 4 else { return nil }
    let (light, painted) = tones(small, paint: borderPaint(image))
    struct Square { var tone: Double, colour: [Double] }
    // Each row of squares is read alone: the rows run in bands at once.
    var rows = [(bare: [Square], seen: Int)](repeating: ([], 0), count: h)
    small.pixels.withUnsafeBufferPointer { p in light.withUnsafeBufferPointer { light in painted.withUnsafeBufferPointer { painted in
        rows.withUnsafeMutableBufferPointer { out in
            concurrentBands(h, minBand: 2) { band in
                var v = [Double](repeating: 0, count: k * k), one = v
                for j in band { for i in 0..<w {
                    var n = 0, paint = 0
                    for y in (j * k)..<((j + 1) * k) { for x in (i * k)..<((i + 1) * k) {
                        let q = y * small.width + x
                        v[n] = light[q]; n += 1
                        if painted[q] { paint += 1 }
                    } }
                    if 2 * paint > n { continue }
                    out[j].seen += 1
                    v.sort()
                    func level(_ share: Double) -> Double { v[min(n - 1, Int(share * Double(n)))] }
                    let tone = level(0.75)
                    guard level(0.95) - level(0.5) < L.bareSpread * max(1, tone) else { continue }
                    let colour = (0..<3).map { c -> Double in
                        n = 0
                        for y in (j * k)..<((j + 1) * k) { for x in (i * k)..<((i + 1) * k) {
                            one[n] = Double(p[(y * small.width + x) * 3 + c]); n += 1
                        } }
                        return median(one)
                    }
                    out[j].bare.append(Square(tone: tone, colour: colour))
                } }
            }
        }
    } } }
    let bare = rows.flatMap(\.bare), seen = rows.reduce(0) { $0 + $1.seen }
    guard seen > 0 else { return nil }
    guard bare.count >= L.sideLeast else { return 0 }
    let tones = bare.map(\.tone), lightest = levels(tones, L.lightest), light3 = levels(tones, 0.75)
    let own = bare.filter { $0.tone >= light3 }
    let paper = (0..<3).map { c in median(own.map { $0.colour[c] }) }
    let dark = bare.filter { $0.tone < L.darkPaper * lightest && hueApart($0.colour, paper) < L.ownColour }.count
    return Double(dark) / Double(seen)
}

/// The most any of red, green and blue differs between two colours, each as a share of its colour's mean, so that
/// the same paper in light and in shade is the same colour.
func hueApart(_ a: [Double], _ b: [Double]) -> Double {
    let ma = max(1, a.reduce(0, +) / 3), mb = max(1, b.reduce(0, +) / 3)
    return zip(a, b).map { abs($0 / ma - $1 / mb) }.max() ?? 0
}

/// The report of a picture. `pages`: the pages cut from it when it is a spread, in their order; `alongX`: they lie side by side.
func paperTone(_ image: RGB8Image, mmPerPixel: Double, pages: [RGB8Image] = [], alongX: Bool = true) -> PaperToneReport {
    func r3(_ v: Double?) -> Double? { v.map { ($0 * 1000).rounded() / 1000 } }
    let sides = pages.isEmpty ? paperAtSides(image, mmPerPixel: mmPerPixel)
        : pages.enumerated().compactMap { paperAtSides($1, mmPerPixel: mmPerPixel, gutter: gutterSide(page: $0, alongX: alongX)) }.min()
    let dark = pages.isEmpty ? darkPaper(image, mmPerPixel: mmPerPixel) : pages.compactMap { darkPaper($0, mmPerPixel: mmPerPixel) }.max()
    return PaperToneReport(sides: r3(sides), dark: r3(dark))
}

/// Which side of a spread's page (0 or 1) lies at the gutter, as `paperAtSides` counts them.
func gutterSide(page: Int, alongX: Bool) -> Int { alongX ? (page == 0 ? 3 : 2) : (page == 0 ? 1 : 0) }
