// A bound spread: two pages of a book (or an opened booklet) flattened as one picture.
// Whether a flattened picture is one, where its gutter runs, and the two pages cut from
// it. Measured properties only: the paper's shape (one sharp valley the whole height,
// near the middle, and no other sharp fold) and the picture (a clear band at the valley
// with no print across it, lines of print that run up to it from both sides rather
// than along it). Nothing here knows any book or any test sheet. When in doubt the
// answer is "one page".
//
// The two pages of a spread are the same width. Where one half of the picture is
// clearly wider than the other (the outline took in a strip of the cover or a jacket
// flap on one side), that half is cut at a full-height edge near the other's width,
// when there is one and what lies past it is not the page's paper.
//
// The decision is additive: the flattened picture is never changed. The app keeps the
// whole spread and saves the two pages beside it.

import Foundation

public struct SpreadOptions: Equatable {
    /// Look for a spread at all.
    public var enabled = true
    /// The gutter is looked for this far across the picture, as shares of its width.
    public var searchFrom = 0.35
    public var searchTo = 0.65
    /// The valley's sharpness is measured against the paper this far to each side, mm.
    public var kinkReachMM = 25.0
    /// Least sharpness of the valley: how far it lies below the mean of the paper
    /// `kinkReachMM` to each side, mm.
    public var minValleyMM = 4.0
    /// Share of the bands along the gutter that must show the same valley.
    public var minFullHeight = 0.7
    /// How far the valley may wander between bands, mm.
    public var bandSlackMM = 15.0
    /// Another fold elsewhere as sharp as this share of the valley: not a book.
    public var maxOtherFold = 0.5
    /// The clear band is looked for this far either side of the valley, mm (depth
    /// places a gutter to a couple of centimetres).
    public var corridorReachMM = 30.0
    /// Least clear band, mm, at the gutter: no print across it.
    public var minCorridorMM = 6.0
    /// Ink across the gutter, as a share of the pages' print, at most.
    public var maxCorridorInk = 0.15
    /// The decision needs this confidence to split.
    public var minConfidence = 0.5
    /// Most taken off each inner edge as gutter shadow, mm, and the least kept between
    /// the cut and the nearest print.
    public var shadowTrimMM = 3.0
    public var inkSafetyMM = 1.5
    /// Equal widths: one half wider than the other by more than this, mm, is looked at
    /// for its true outer edge, from this much short of the other's width outward.
    public var widthSlackMM = 6.0
    public var edgeShortMM = 8.0
    /// An edge: this share of the rows step in colour by `edgeStep` levels.
    public var edgeRows = 0.6
    public var edgeStep = 18.0
    /// What lies past the edge differs from the page's paper by this many levels.
    public var edgeToneStep = 20.0
    /// Fill in the profiles below (for tuning).
    public var debug = false
    public init() {}

    /// Sets one option by name, for the analyser. False when there is no such name.
    public mutating func set(_ name: String, _ v: Double) -> Bool {
        switch name {
        case "from": searchFrom = v
        case "to": searchTo = v
        case "reach": kinkReachMM = v
        case "valley": minValleyMM = v
        case "height": minFullHeight = v
        case "slack": bandSlackMM = v
        case "other": maxOtherFold = v
        case "corridorreach": corridorReachMM = v
        case "corridor": minCorridorMM = v
        case "ink": maxCorridorInk = v
        case "confidence": minConfidence = v
        case "trim": shadowTrimMM = v
        case "safety": inkSafetyMM = v
        case "widthslack": widthSlackMM = v
        case "edgeshort": edgeShortMM = v
        case "edgerows": edgeRows = v
        case "edgestep": edgeStep = v
        case "edgetone": edgeToneStep = v
        case "debug": debug = v != 0
        default: return false
        }
        return true
    }
}

/// What was found, in the coordinates of the picture it was measured on (turned with
/// the picture by `turnedClockwise`).
public struct SpreadReport: Codable, Equatable {
    /// True: cut the picture in two at the gutter.
    public var split: Bool
    /// 0 to 1: how sure the evidence makes it a bound spread.
    public var confidence: Double
    /// "x": the gutter runs down the picture (the cut is a column); "y": across it.
    public var axis: String
    /// The gutter, pixels from the picture's low side along `axis`, and as a share of
    /// the picture's extent that way.
    public var gutterPixel: Double
    public var gutterShare: Double
    /// The same in millimetres from that side, and the picture's extent that way, mm.
    public var gutterMM: Double
    public var extentMM: Double
    /// Where depth alone put the gutter, mm from the same side.
    public var valleyAtMM: Double
    /// The first page is pixels [firstStart, firstEnd) along the axis, the second
    /// [secondStart, secondEnd). The inner ends leave the gutter's shadow out; the outer
    /// ends are the picture's own unless a true page edge was found inside them.
    public var firstStart: Int
    public var firstEnd: Int
    public var secondStart: Int
    public var secondEnd: Int
    /// The picture's size along the axis, pixels.
    public var extent: Int
    /// Each page's size, mm: across (along the axis), then along the gutter.
    public var firstMM: [Double]
    public var secondMM: [Double]
    /// How much was taken off each page's outer side as not page (equal widths), mm.
    public var outerTrimMM: [Double]
    /// The evidence, as measured.
    public var valleyDepthMM: Double
    public var fullHeightShare: Double
    public var otherFoldMM: Double
    public var corridorMM: Double
    public var corridorInk: Double
    public var linesAcross: [String]
    public var gutterDarker: Double
    /// Plain words: why it split or why not.
    public var reasons: [String]
    /// For tuning only (nil unless asked): the paper's height across the sheet, mm
    /// every 2 mm, and the share of ink in each column of cells.
    public var debugHeights: [Double]? = nil
    public var debugInk: [Double]? = nil

    /// The same after the picture is turned a quarter turn clockwise (as
    /// `RGB8Image.rotatedClockwise`): a column becomes a row; a row becomes a column
    /// counted from the other side, so the two pages change places.
    public func turnedClockwise() -> SpreadReport {
        var r = self
        if axis == "x" {
            r.axis = "y"
        } else {
            r.axis = "x"
            r.gutterPixel = Double(extent) - gutterPixel
            r.gutterShare = 1 - gutterShare
            r.gutterMM = ((extentMM - gutterMM) * 10).rounded() / 10
            r.valleyAtMM = ((extentMM - valleyAtMM) * 10).rounded() / 10
            r.firstStart = extent - secondEnd
            r.firstEnd = extent - secondStart
            r.secondStart = extent - firstEnd
            r.secondEnd = extent - firstStart
            r.firstMM = secondMM
            r.secondMM = firstMM
            r.outerTrimMM = outerTrimMM.reversed()
            r.linesAcross = linesAcross.reversed()
        }
        return r
    }

    /// Split, and the gutter runs down the picture as it stands: a left page and a right.
    public var splitsSideBySide: Bool { split && axis == "x" }
}

/// One page of a spread, as a part of the whole picture.
public struct SpreadPart: Equatable {
    /// 0: the first (left, or top), 1: the second.
    public var index: Int
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int
}

extension SpreadReport {
    /// The two pages as rectangles of a picture of this size (the picture the report
    /// is in the coordinates of). Empty when not split. The two never overlap and
    /// neither takes in the gutter line.
    public func parts(width: Int, height: Int) -> [SpreadPart] {
        guard split, extent == (axis == "x" ? width : height) else { return [] }
        let a0 = max(0, min(firstStart, extent - 2))
        let a1 = max(a0 + 1, min(firstEnd, extent - 1))
        let b0 = max(a1, min(secondStart, extent - 1))
        let b1 = max(b0 + 1, min(secondEnd, extent))
        if axis == "x" {
            return [SpreadPart(index: 0, x: a0, y: 0, width: a1 - a0, height: height),
                    SpreadPart(index: 1, x: b0, y: 0, width: b1 - b0, height: height)]
        }
        return [SpreadPart(index: 0, x: 0, y: a0, width: width, height: a1 - a0),
                SpreadPart(index: 1, x: 0, y: b0, width: width, height: b1 - b0)]
    }
}

/// The two pages of a split spread, first then second. Empty when not split.
public func splitSpread(_ picture: RGB8Image, _ report: SpreadReport) -> [RGB8Image] {
    eachSpreadPage(picture, report) { $1 }
}

/// Hands each page of a split spread to `handle` on its own, first then second, and
/// returns what it gave. This is the one way the app reads a spread's text: each page
/// is cut out before it is read, so no line of one page can be joined to a line of the
/// other. Nothing is called when the picture is not split.
public func eachSpreadPage<T>(_ picture: RGB8Image, _ report: SpreadReport,
                              _ handle: (Int, RGB8Image) throws -> T) rethrows -> [T] {
    var out: [T] = []
    for part in report.parts(width: picture.width, height: picture.height) {
        out.append(try handle(part.index, picture.cropped(x: part.x, y: part.y, width: part.width, height: part.height)))
    }
    return out
}

/// Decides whether `picture` (a finished flattened page) is a bound spread.
/// `surface` gives the paper's place in space at flat coordinates (s, t) as `layout`
/// uses them; `camera` is the camera's position in the same space, so a valley is told
/// from a ridge. `background` is the colour painted where there is no paper.
public func findSpread(picture image: RGB8Image, layout: FlattenLayout, surface: (Double, Double) -> Vec3,
                       camera: Vec3, background: (UInt8, UInt8, UInt8) = (112, 112, 112),
                       options: SpreadOptions = SpreadOptions()) -> SpreadReport? {
    guard options.enabled, image.width >= 40, image.height >= 40 else { return nil }
    let W = image.width, H = image.height
    let mmX = 1000 / (layout.pixelsPerMeter * layout.xScale)
    let mmY = 1000 / (layout.pixelsPerMeter * layout.yScale)
    // The gutter cuts the long side: each page of a spread is taller than wide.
    let alongX = Double(W) * mmX >= Double(H) * mmY
    let extent = alongX ? W : H, length = alongX ? H : W
    let mmAcross = alongX ? mmX : mmY, mmAlong = alongX ? mmY : mmX
    let widthMM = Double(extent) * mmAcross, heightMM = Double(length) * mmAlong
    guard widthMM >= 120, heightMM >= 80 else { return nil }
    func r1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
    func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

    var report = SpreadReport(split: false, confidence: 0, axis: alongX ? "x" : "y",
                              gutterPixel: Double(extent) / 2, gutterShare: 0.5, gutterMM: r1(widthMM / 2),
                              extentMM: r1(widthMM), valleyAtMM: r1(widthMM / 2),
                              firstStart: 0, firstEnd: extent / 2, secondStart: extent / 2, secondEnd: extent,
                              extent: extent,
                              firstMM: [r1(widthMM / 2), r1(heightMM)], secondMM: [r1(widthMM / 2), r1(heightMM)],
                              outerTrimMM: [0, 0],
                              valleyDepthMM: 0, fullHeightShare: 0, otherFoldMM: 0, corridorMM: 0,
                              corridorInk: 1, linesAcross: [], gutterDarker: 0, reasons: [])
    let picture = SpreadPicture(image, background: background, alongX: alongX,
                                cell: max(1, Int((0.5 / min(mmX, mmY)).rounded())))
    let pxPerCell = Double(picture.cell)
    let cellMM = mmAcross * pxPerCell

    // MARK: the paper's shape
    let stepMM = 2.0
    let cols = max(8, Int(widthMM / stepMM))
    let bands = 16
    var points: [Vec3] = []
    var grid = [Vec3](repeating: .zero, count: cols * bands)
    var onPaper = [Bool](repeating: true, count: cols * bands)
    for b in 0..<bands {
        // The middle 90% along the gutter: the ends of a book's pages fan.
        let along = (0.05 + 0.9 * (Double(b) + 0.5) / Double(bands)) * Double(length)
        for c in 0..<cols {
            let across = (Double(c) + 0.5) / Double(cols) * Double(extent)
            let (px, py) = alongX ? (across, along) : (along, across)
            let (s, t) = layout.flat(x: px, y: py)
            let p = surface(s, t)
            grid[b * cols + c] = p
            onPaper[b * cols + c] = picture.isPaper(pixelAcross: Int(across), along: Int(along))
            if onPaper[b * cols + c] { points.append(p) }
        }
    }
    guard var plane = fitPlane(points) else { return nil }
    if plane.signedDistance(camera) < 0 { plane = plane.flipped }
    // Millimetres toward the camera.
    let h = (0..<(cols * bands)).map { onPaper[$0] ? plane.signedDistance(grid[$0]) * 1000 : .nan }
    func band(_ b: Int) -> [Double] { Array(h[(b * cols)..<((b + 1) * cols)]) }
    let profile = (0..<cols).map { c -> Double in
        let v = (0..<bands).map { h[$0 * cols + c] }.filter { !$0.isNaN }
        return v.count >= bands / 2 ? median(v) : .nan
    }
    if options.debug { report.debugHeights = profile.map { $0.isNaN ? -999 : r1($0) } }
    let reach = max(2, Int((options.kinkReachMM / stepMM).rounded()))
    // How far the paper at c lies below the mean of the paper `reach` to each side.
    func kink(_ p: [Double], _ c: Int) -> Double {
        guard c - reach >= 0, c + reach < p.count else { return .nan }
        let a = p[c - reach], m = p[c], b = p[c + reach]
        guard !a.isNaN, !m.isNaN, !b.isNaN else { return .nan }
        return 0.5 * (a + b) - m
    }
    let from = max(reach, Int(options.searchFrom * Double(cols)))
    let to = min(cols - 1 - reach, Int(options.searchTo * Double(cols)))
    var best = -1, depth = 0.0
    if from <= to {
        for c in from...to {
            let k = kink(profile, c)
            if !k.isNaN, k > depth { depth = k; best = c }
        }
    }
    report.valleyDepthMM = r1(depth)
    guard best >= 0, depth > 0 else {
        report.reasons = ["no valley near the middle of the sheet"]
        return report
    }
    // The same valley in each band along it.
    let slack = max(1, Int(options.bandSlackMM / stepMM))
    var bandAt: [Double] = []
    for b in 0..<bands {
        let row = band(b)
        var m = -1, mv = 0.0
        for k in max(0, best - slack)...min(cols - 1, best + slack) {
            let v = kink(row, k)
            if !v.isNaN, v > mv { mv = v; m = k }
        }
        if m >= 0, mv >= 0.4 * depth { bandAt.append(Double(m)) }
    }
    let fullHeight = Double(bandAt.count) / Double(bands)
    report.fullHeightShare = (fullHeight * 100).rounded() / 100
    // Any other sharp fold, valley or ridge, on the sheet away from its ends.
    var other = 0.0
    let away = Int((40 / stepMM).rounded())
    for c in Int(0.15 * Double(cols))..<Int(0.85 * Double(cols)) where abs(c - best) > away {
        let k = kink(profile, c)
        if !k.isNaN { other = max(other, abs(k)) }
    }
    report.otherFoldMM = r1(other)
    let valleyCol = bandAt.isEmpty ? Double(best) : median(bandAt)
    let valley = (valleyCol + 0.5) / Double(cols) * Double(extent)
    report.valleyAtMM = r1(valley * mmAcross)

    // MARK: the picture: the clear band nearest the valley, and the gutter in it
    let printLevel = picture.printLevel()
    let quiet = max(0.004, 0.1 * printLevel)
    if options.debug { report.debugInk = (0..<picture.n).map { r3(picture.inkShare(cell: $0)) } }
    let reachCells = Int(options.corridorReachMM / cellMM)
    let vCell = Int(valley / pxPerCell)
    // Runs of quiet columns that reach to within `corridorReachMM` of the valley.
    var runs: [(Int, Int)] = []
    var a = max(0, vCell - reachCells)
    while a <= min(picture.n - 1, vCell + reachCells) {
        if picture.inkShare(cell: a) <= quiet {
            var lo = a, hi = a
            while lo > 0, picture.inkShare(cell: lo - 1) <= quiet { lo -= 1 }
            while hi < picture.n - 1, picture.inkShare(cell: hi + 1) <= quiet { hi += 1 }
            runs.append((lo, hi))
            a = hi + 1
        } else {
            a += 1
        }
    }
    let minCells = Int(options.minCorridorMM / cellMM)
    func dist(_ r: (Int, Int)) -> Int { r.0 <= vCell && vCell <= r.1 ? 0 : min(abs(r.0 - vCell), abs(r.1 - vCell)) }
    // The long enough run nearest the valley (the wider of two as near); else the widest.
    let wide = runs.filter { $0.1 - $0.0 + 1 >= minCells }
    let chosen = wide.min { x, y in dist(x) != dist(y) ? dist(x) < dist(y) : (x.1 - x.0) > (y.1 - y.0) }
        ?? runs.max { ($0.1 - $0.0) < ($1.1 - $1.0) }
    var gutterCell = Double(vCell)
    var corridor = 0.0
    var corridorLo = vCell, corridorHi = vCell
    if let (lo, hi) = chosen {
        corridorLo = lo; corridorHi = hi
        corridor = Double(hi - lo + 1) * cellMM
        // In the band: where the two pages meet, the sharpest narrow dip or step in the
        // paper's brightness, a few millimetres in from the band's sides.
        let inset = max(1, Int(2 / cellMM))
        if hi - lo > 2 * inset {
            gutterCell = Double(picture.meetingLine(from: lo + inset, to: hi - inset, mmPerCell: cellMM) ?? (lo + hi) / 2)
        } else {
            gutterCell = Double(lo + hi) / 2
        }
    }
    let gutter = (gutterCell + 0.5) * pxPerCell
    report.gutterPixel = r1(gutter)
    report.gutterShare = r3(gutter / Double(extent))
    report.gutterMM = r1(gutter * mmAcross)
    report.corridorMM = r1(corridor)
    // Ink across the gutter itself, against the pages' print.
    let g = Int(gutterCell)
    let half = max(1, Int(3 / cellMM))
    var across = 0.0
    for k in max(0, g - half)...min(picture.n - 1, g + half) { across += picture.inkShare(cell: k) }
    across /= Double(2 * half + 1)
    let corridorInk = printLevel > 0 ? across / printLevel : 1
    report.corridorInk = r3(corridorInk)
    let sides = [picture.lineDirection(from: 0, to: corridorLo), picture.lineDirection(from: corridorHi + 1, to: picture.n)]
    report.linesAcross = sides
    report.gutterDarker = r3(picture.darkening(at: g, mmPerCell: cellMM))

    // MARK: the decision
    func soft(_ v: Double, _ a: Double, _ b: Double) -> Double { max(0, min(1, (v - a) / (b - a))) }
    let shapeScore = soft(depth, options.minValleyMM * 0.75, options.minValleyMM * 1.5)
    let heightScore = soft(fullHeight, options.minFullHeight - 0.1, options.minFullHeight + 0.1)
    let singleScore = 1 - soft(other / max(depth, 1e-6), options.maxOtherFold * 0.8, options.maxOtherFold * 1.2)
    let clearScore = (1 - soft(corridorInk, options.maxCorridorInk * 0.6, options.maxCorridorInk))
        * soft(corridor, options.minCorridorMM * 0.7, options.minCorridorMM)
    // Lines along the fold on either side: a sheet folded between its lines. Lines
    // across it on at least one side: a book. Neither (pictures, or too little print):
    // the paper's shape and the clear band carry it, with less confidence.
    let linesScore = sides.contains("along") ? 0 : (sides.contains("across") ? 1 : 0.7)
    var score = shapeScore * heightScore * singleScore * clearScore * linesScore
    var reasons: [String] = []
    if depth < options.minValleyMM { reasons.append(String(format: "the valley is %.1f mm deep, under %.1f", depth, options.minValleyMM)) }
    if fullHeight < options.minFullHeight { reasons.append(String(format: "the valley runs along %.0f%% of the sheet", fullHeight * 100)) }
    if singleScore < 0.5 { reasons.append(String(format: "another fold of %.1f mm", other)) }
    if corridorInk > options.maxCorridorInk { reasons.append("print runs across the gutter") }
    if corridor < options.minCorridorMM { reasons.append(String(format: "no clear band at the valley (%.1f mm)", corridor)) }
    if sides.contains("along") { reasons.append("lines of print run along the fold") }
    if picture.paperShare(from: 0, to: g) < 0.6 || picture.paperShare(from: g, to: picture.n) < 0.6 {
        reasons.append("one side is mostly not paper")
        score = 0
    }
    report.confidence = (score * 100).rounded() / 100
    guard score >= options.minConfidence else {
        report.reasons = reasons.isEmpty ? ["the evidence is too weak"] : reasons
        return report
    }

    // MARK: the cut: some of the gutter's shadow off each inner edge, never print.
    let trimCells = options.shadowTrimMM / cellMM
    let safeCells = options.inkSafetyMM / cellMM
    let firstEndCell = min(gutterCell, max(Double(corridorLo) + safeCells, gutterCell - trimCells))
    let secondStartCell = max(gutterCell + 1, min(Double(corridorHi) - safeCells, gutterCell + trimCells))
    report.firstEnd = max(1, Int((firstEndCell * pxPerCell).rounded()))
    report.secondStart = min(extent - 1, max(report.firstEnd + 1, Int((secondStartCell * pxPerCell).rounded())))

    // MARK: equal widths: a true outer edge on the wider side
    report.firstStart = picture.paperStart() * picture.cell
    report.secondEnd = min(extent, (picture.paperEnd() + 1) * picture.cell)
    let wFirst = Double(report.firstEnd - report.firstStart) * mmAcross
    let wSecond = Double(report.secondEnd - report.secondStart) * mmAcross
    if abs(wFirst - wSecond) > options.widthSlackMM {
        let firstWider = wFirst > wSecond
        let narrow = min(wFirst, wSecond), wideW = max(wFirst, wSecond)
        // Distances from the inner cut, in cells, outward.
        let inner = firstWider ? report.firstEnd / picture.cell : report.secondStart / picture.cell
        let near = Int((narrow - options.edgeShortMM) / cellMM), far = Int((wideW - 3) / cellMM)
        if near > 0, near < far,
           let edge = picture.outerEdge(inner: inner, outward: firstWider ? -1 : 1, near: near, far: far,
                                        aim: Int(narrow / cellMM), mmPerCell: cellMM, options: options) {
            let at = inner + (firstWider ? -edge : edge)
            if firstWider {
                let start = max(report.firstStart, at * picture.cell)
                report.outerTrimMM[0] = r1(Double(start - report.firstStart) * mmAcross)
                report.firstStart = start
            } else {
                let end = min(report.secondEnd, (at + 1) * picture.cell)
                report.outerTrimMM[1] = r1(Double(report.secondEnd - end) * mmAcross)
                report.secondEnd = end
            }
        }
    }
    report.firstMM = [r1(Double(report.firstEnd - report.firstStart) * mmAcross), r1(heightMM)]
    report.secondMM = [r1(Double(report.secondEnd - report.secondStart) * mmAcross), r1(heightMM)]
    report.split = true
    report.reasons = [String(format: "a valley %.1f mm sharp along %.0f%% of the sheet; a clear band of %.0f mm with no print across it; the gutter at %.0f%% across",
                             depth, fullHeight * 100, corridor, report.gutterShare * 100)]
    if report.outerTrimMM.contains(where: { $0 > 0 }) {
        report.reasons.append(String(format: "past a true page edge, not page: %.0f and %.0f mm taken off the outer sides",
                                     report.outerTrimMM[0], report.outerTrimMM[1]))
    }
    return report
}

// MARK: the picture, in cells

/// The flattened picture on a grid of cells about half a millimetre square, with the
/// axis across the gutter first (index a) and along it second (index b).
struct SpreadPicture {
    let n: Int           // cells across (along the axis)
    let m: Int           // cells along the gutter
    let cell: Int        // pixels per cell
    let ink: [Bool]      // n * m, index a * m + b
    let bright: [Double] // the mean of each pixel's brightest channel (blind to a colour cast)
    let rgb: [Double]    // mean colour, 3 per cell
    let valid: [Bool]    // not painted-out background
    let inkCols: [Double]

    init(_ picture: RGB8Image, background: (UInt8, UInt8, UInt8), alongX: Bool, cell: Int) {
        let W = picture.width, H = picture.height
        let nx = max(1, W / cell), ny = max(1, H / cell)
        var dark = [Double](repeating: 255, count: nx * ny), light = [Double](repeating: 0, count: nx * ny)
        var bright = [Double](repeating: 0, count: nx * ny), rgb = [Double](repeating: 0, count: nx * ny * 3)
        var valid = [Bool](repeating: true, count: nx * ny)
        picture.pixels.withUnsafeBufferPointer { p in
            for cy in 0..<ny {
                for cx in 0..<nx {
                    var lo = 255.0, hi = 0.0, mx = 0.0, sr = 0.0, sg = 0.0, sb = 0.0
                    var bg = 0
                    for y in (cy * cell)..<((cy + 1) * cell) {
                        var i = (y * W + cx * cell) * 3
                        for _ in 0..<cell {
                            let r = p[i], g = p[i + 1], b = p[i + 2]
                            if abs(Int(r) - Int(background.0)) <= 1 && abs(Int(g) - Int(background.1)) <= 1
                                && abs(Int(b) - Int(background.2)) <= 1 { bg += 1 }
                            let v = 0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)
                            lo = min(lo, v); hi = max(hi, v)
                            mx += Double(max(r, max(g, b)))
                            sr += Double(r); sg += Double(g); sb += Double(b)
                            i += 3
                        }
                    }
                    let k = cy * nx + cx, count = Double(cell * cell)
                    dark[k] = lo; light[k] = hi; bright[k] = mx / count
                    rgb[3 * k] = sr / count; rgb[3 * k + 1] = sg / count; rgb[3 * k + 2] = sb / count
                    if bg * 2 > cell * cell { valid[k] = false }
                }
            }
        }
        _ = H
        let n = alongX ? nx : ny, m = alongX ? ny : nx
        func at(_ a: Int, _ b: Int) -> Int { alongX ? b * nx + a : a * nx + b }
        // The paper about each cell: the brightest within about 6 mm along the gutter,
        // in the same column. The gutter's shadow is the same all along it, so it is not
        // taken for print; print lies in lines with paper between them along the gutter.
        let r = 12
        var ink = [Bool](repeating: false, count: n * m)
        var keep = [Bool](repeating: false, count: n * m)
        var br = [Double](repeating: 0, count: n * m), col = [Double](repeating: 0, count: n * m * 3)
        var lights = [Double](repeating: 0, count: m)
        for a in 0..<n {
            for b in 0..<m { lights[b] = valid[at(a, b)] ? light[at(a, b)] : 0 }
            for b in 0..<m {
                let k = at(a, b)
                keep[a * m + b] = valid[k]
                br[a * m + b] = bright[k]
                for c in 0..<3 { col[(a * m + b) * 3 + c] = rgb[3 * k + c] }
                guard valid[k] else { continue }
                var paper = 0.0
                for q in max(0, b - r)...min(m - 1, b + r) { paper = max(paper, lights[q]) }
                ink[a * m + b] = paper > 60 && dark[k] < 0.7 * paper && paper - dark[k] > 30
            }
        }
        var cols = [Double](repeating: 0, count: n)
        for a in 0..<n {
            var k = 0, v = 0
            for b in 0..<m where keep[a * m + b] { v += 1; if ink[a * m + b] { k += 1 } }
            cols[a] = v > m / 4 ? Double(k) / Double(v) : 0
        }
        self.n = n; self.m = m; self.cell = cell
        self.ink = ink; self.bright = br; self.rgb = col; self.valid = keep; self.inkCols = cols
    }

    func isPaper(pixelAcross: Int, along: Int) -> Bool {
        let a = pixelAcross / cell, b = along / cell
        guard a >= 0, a < n, b >= 0, b < m else { return false }
        return valid[a * m + b]
    }

    /// Share of the cells of column `a` that are ink.
    func inkShare(cell a: Int) -> Double { a >= 0 && a < n ? inkCols[a] : 0 }

    /// The ink share of the columns that hold print.
    func printLevel() -> Double {
        let shares = inkCols.filter { $0 > 0.01 }
        guard shares.count >= 8 else { return 0 }
        return median(shares)
    }

    func paperShare(from: Int, to: Int) -> Double {
        guard to > from else { return 0 }
        var yes = 0, all = 0
        for a in max(0, from)..<min(n, to) {
            for b in stride(from: 0, to: m, by: 4) { all += 1; if valid[a * m + b] { yes += 1 } }
        }
        return all > 0 ? Double(yes) / Double(all) : 0
    }

    /// The first and last columns that are mostly paper.
    func paperStart() -> Int { (0..<n).first { paperShare(from: $0, to: $0 + 1) > 0.5 } ?? 0 }
    func paperEnd() -> Int { (0..<n).last { paperShare(from: $0, to: $0 + 1) > 0.5 } ?? (n - 1) }

    /// The median brightness of a column's paper (print left out), over the middle 80%
    /// along the gutter.
    func columnBrightness(_ a: Int) -> Double? {
        guard a >= 0, a < n else { return nil }
        var v: [Double] = []
        let b0 = Int(0.1 * Double(m)), b1 = Int(0.9 * Double(m))
        for b in b0..<b1 {
            let k = a * m + b
            if valid[k] && !ink[k] { v.append(bright[k]) }
        }
        return v.count > m / 4 ? median(v) : nil
    }

    /// Where two pages meet in [from, to]: the column of the sharpest narrow dip in
    /// brightness, or of the sharpest step. Nil when neither stands out.
    func meetingLine(from: Int, to: Int, mmPerCell: Double) -> Int? {
        guard to > from else { return nil }
        let w = max(1, Int(1.5 / mmPerCell)), s = max(2, Int(3 / mmPerCell))
        let lo = max(0, from - s), hi = min(n - 1, to + s)
        var level = [Double?](repeating: nil, count: n)
        for a in lo...hi { level[a] = columnBrightness(a) }
        func lv(_ a: Int) -> Double? { a >= 0 && a < n ? level[a] : nil }
        var best: Int?, bestScore = 4.0
        for a in from...to {
            guard let c = lv(a) else { continue }
            var score = 0.0
            if let l = lv(a - w), let r = lv(a + w) { score = max(score, min(l, r) - c) }
            let ls = (1...s).compactMap { lv(a - $0) }, rs = (1...s).compactMap { lv(a + $0) }
            if !ls.isEmpty, !rs.isEmpty { score = max(score, 0.6 * abs(median(ls) - median(rs))) }
            if score > bestScore { bestScore = score; best = a }
        }
        return best
    }

    /// How much darker the paper is at the gutter than 10 to 25 mm to each side, as a
    /// share of the brighter side's level (0: not darker).
    func darkening(at g: Int, mmPerCell: Double) -> Double {
        let near = max(1, Int(1.5 / mmPerCell))
        let atG = (-near...near).compactMap { columnBrightness(g + $0) }.min()
        let sideL = stride(from: Int(10 / mmPerCell), through: Int(25 / mmPerCell), by: 2).compactMap { columnBrightness(g - $0) }
        let sideR = stride(from: Int(10 / mmPerCell), through: Int(25 / mmPerCell), by: 2).compactMap { columnBrightness(g + $0) }
        guard let atG, !sideL.isEmpty, !sideR.isEmpty else { return 0 }
        let side = max(median(sideL), median(sideR))
        return side > 0 ? max(0, (side - atG) / side) : 0
    }

    /// Which way lines of print run in columns [from, to): "across" (toward the gutter:
    /// the rows between lines are empty), "along" (parallel to the gutter), or "none".
    /// Measured in strips about 30 mm wide; the strips with print vote.
    func lineDirection(from: Int, to: Int) -> String {
        let a0 = max(0, from), a1 = min(n, to)
        let strip = 60
        guard a1 - a0 >= 16 else { return "none" }
        var across = 0, along = 0, voters = 0
        var s0 = a0
        while s0 < a1 {
            let s1 = min(a1, s0 + strip)
            defer { s0 = s1 }
            guard s1 - s0 >= 16 else { continue }
            var rowInk = [Int](repeating: 0, count: m), colInk = [Int](repeating: 0, count: s1 - s0)
            var total = 0
            for a in s0..<s1 {
                for b in 0..<m where ink[a * m + b] { rowInk[b] += 1; colInk[a - s0] += 1; total += 1 }
            }
            guard total >= 150 else { continue }
            // The block of print in the strip, and the share of empty lines each way.
            let rows = rowInk.indices.filter { rowInk[$0] > 0 }, cols = colInk.indices.filter { colInk[$0] > 0 }
            guard let r0 = rows.first, let r1 = rows.last, let c0 = cols.first, let c1 = cols.last,
                  r1 - r0 >= 16, c1 - c0 >= 8 else { continue }
            let rowsEmpty = Double((r0...r1).filter { rowInk[$0] == 0 }.count) / Double(r1 - r0 + 1)
            let colsEmpty = Double((c0...c1).filter { colInk[$0] == 0 }.count) / Double(c1 - c0 + 1)
            voters += 1
            if rowsEmpty >= 0.15 && rowsEmpty > 2 * colsEmpty + 0.05 { across += 1 }
            else if colsEmpty >= 0.15 && colsEmpty > 2 * rowsEmpty + 0.05 { along += 1 }
        }
        guard voters > 0 else { return "none" }
        if across * 2 > voters && across > along { return "across" }
        if along * 2 > voters && along > across { return "along" }
        return "none"
    }

    private func meanColour(_ a0: Int, _ a1: Int, row b: Int) -> (Double, Double, Double)? {
        var s = (0.0, 0.0, 0.0), k = 0
        let lo = max(0, min(a0, a1)), hi = min(n - 1, max(a0, a1))
        guard lo <= hi else { return nil }
        for a in lo...hi where valid[a * m + b] {
            let i = (a * m + b) * 3
            s.0 += rgb[i]; s.1 += rgb[i + 1]; s.2 += rgb[i + 2]; k += 1
        }
        guard k > 0 else { return nil }
        return (s.0 / Double(k), s.1 / Double(k), s.2 / Double(k))
    }

    private func distance(_ x: (Double, Double, Double), _ y: (Double, Double, Double)) -> Double {
        let d0: Double = x.0 - y.0, d1: Double = x.1 - y.1, d2: Double = x.2 - y.2
        let sum: Double = d0 * d0 + d1 * d1 + d2 * d2
        return sum.squareRoot()
    }

    /// A page's true outer edge: from column `inner`, going `outward` (+1 or -1), the
    /// distance in cells, between `near` and `far`, of a full-height edge (most rows
    /// step in colour there) past which the colour is not the page's paper, nearest
    /// `aim`. Nil when there is none, or when print lies just inside it.
    func outerEdge(inner: Int, outward: Int, near: Int, far: Int, aim: Int, mmPerCell: Double,
                   options: SpreadOptions) -> Int? {
        let side = max(2, Int(3 / mmPerCell)), gap = max(1, Int(0.5 / mmPerCell))
        let rows = Array(stride(from: Int(0.1 * Double(m)), to: Int(0.9 * Double(m)), by: 2))
        func col(_ d: Int) -> Int { inner + outward * d }
        var strength: [Int: Double] = [:]
        for d in near...far {
            let a = col(d)
            guard a - side >= 0, a + side < n else { continue }
            var stepped = 0, seen = 0
            for b in rows {
                guard let inside = meanColour(a - outward * gap, a - outward * (gap + side), row: b),
                      let outside = meanColour(a + outward * gap, a + outward * (gap + side), row: b) else { continue }
                seen += 1
                if distance(inside, outside) > options.edgeStep { stepped += 1 }
            }
            if seen > rows.count / 2 { strength[d] = Double(stepped) / Double(seen) }
        }
        let peaks = strength.keys.filter { d in
            let s = strength[d]!
            return s >= options.edgeRows && (strength[d - 1] ?? 0) <= s && (strength[d + 1] ?? 0) <= s
        }
        func med(_ cs: [(Double, Double, Double)]) -> (Double, Double, Double) {
            (median(cs.map { $0.0 }), median(cs.map { $0.1 }), median(cs.map { $0.2 }))
        }
        for d in peaks.sorted(by: { abs($0 - aim) != abs($1 - aim) ? abs($0 - aim) < abs($1 - aim) : $0 < $1 }) {
            let a = col(d)
            // The page's paper just inside, and what lies past the edge.
            var insideColours: [(Double, Double, Double)] = [], outsideColours: [(Double, Double, Double)] = []
            for b in rows {
                if let c = meanColour(a - outward * Int(3 / mmPerCell), a - outward * Int(12 / mmPerCell), row: b) { insideColours.append(c) }
                if let c = meanColour(a + outward * Int(2 / mmPerCell), a + outward * Int(8 / mmPerCell), row: b) { outsideColours.append(c) }
            }
            guard insideColours.count > rows.count / 2, outsideColours.count > rows.count / 2,
                  distance(med(insideColours), med(outsideColours)) > options.edgeToneStep else { continue }
            // No print just inside the edge: the page is not cut.
            let inside = (1...max(1, Int(2 / mmPerCell))).map { inkShare(cell: a - outward * $0) }
            guard (inside.max() ?? 0) < 0.05 else { continue }
            return d
        }
        return nil
    }
}
