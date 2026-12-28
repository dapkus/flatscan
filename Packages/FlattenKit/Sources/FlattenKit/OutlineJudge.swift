import Foundation

// The outline by one score (docs/STOCKTAKE.md section 4, stage 1; docs/STAGES.md, "The outline by one score").
//
// Proposers put candidate outlines into one pool. A candidate is four corners and the
// name of what proposed it, nothing else: the line search's quads, the outline the first
// search chose, and later a mask's outline all look the same here. The judge measures
// every candidate with the same evidence, read from the picture and the depth alone
// (`OutlineScene.evidence`), and gives each one number (`OutlineEvidence.score`). The
// best score less the best score of a different outline is the margin.
//
// Who chooses. The rules of the line search choose the outline, and the judge's number goes into
// the record, with one kind of outline excepted: a spread. Where the outline the judge puts first
// has a gutter (`OutlineEvidence.isASpread`: a valley in the heights along a line across its
// middle) and is another outline than the rules', the judge's is the search's outline
// (`findPageOutline`, the switch `judge-spread`). The rules take one page of an open book for the
// page, or none: the gutter is the straightest line in the picture, the fore-edge beyond the
// other page is a fan of page edges the colour of paper, and the gutter's depth is to them a
// step between two things. On the dev scans the judge's choice is no worse than the rules' on
// every scan of this kind (docs/STAGES.md, section 6).
//
// And where the rules are not sure. Where they find no page, or their outline's confidence is under
// `PageEdgeLimits.rulesSure`, the judge weighs everything the search formed (each attempt's outlines, the
// rules' own choice, the outlines of every edge direction, the paper's four corners, the first search's
// outline) and its first is the search's outline (the switch `weigh-pool`). It does not take an outline the
// rules turned down for a step in height inside it. The rules used to return at the first of these with
// their best guess or with nothing, and a better outline they had formed was never weighed against it.

// MARK: - What is measured

/// How far to either side of a straight side an edge pixel still counts as on it, mm.
/// Real paper is never quite straight.
private let sideWanderMM = Double(SideSay.wanderMM)
/// An edge pixel belongs to a side when its direction is within this of the side's, radians
/// (the line search's own limit when it traces a line).
private let edgeAlongSideRad = 0.35
/// The corners are left out of every measure along a side by this much, mm.
private let cornerSkipMM = 4.0
/// Colours are read this far inside and outside a side, mm, and further out again for the
/// wider look at what lies beyond.
private let rimInsetMM = 5.0
private let beyondFarMM = 12.0
/// Colours are read every this many mm along a side.
private let rimStepMM = 5.0
/// Neighbouring cells of the height map that differ by more than this are a step, m.
private let heightStepM = 0.006
/// How far past a corner the side that ends there is followed, to see whether it runs on
/// as an edge beyond the side that meets it, mm.
private let runOnMM = 25.0

// The side of a sheet (the side model). A sheet that lies flat has straight sides that meet
// square. One that does not (a curled end, a fold standing up, a crumpled sheet, the arch of
// an open book) has sides that bow, kink or curl between their corners in the picture, and
// corners that are not square there. What says which is the height map: along a flat side the
// heights are a straight line. So each side is measured as the path of edge pixels between
// its two corners that may leave the straight line by `sideBowMM`, which is nothing where the
// heights are a straight line, and every measure across the side (the edge under it, the
// colours inside and beyond it, the step in height) is taken along that path. A side that may
// bow by so much may also be turned by so much in the picture, and a corner is held to a
// right angle only beyond the turn of its two sides.

/// A side may leave the line between its corners by this many mm for each mm that the
/// heights just inside it leave a straight line, and by `mostBowMM` at most.
private let bowPerOffFlatMM = 2.0
private let mostBowMM = 30.0
/// A bowed side is followed as a path that moves at most one pixel sideways for every this
/// many along the line: an edge at a steeper slope does not count as along the side (`edgeAlongSideRad`).
private let pathAlongPerAcross = 3

// The gutter of a spread (the model of the kind of thing outlined). An open book or a sheet
// folded in two is two halves of one paper that meet along a gutter: a straight step or
// valley in the heights that runs across the outline between two opposite sides, near the
// middle. It is part of the thing outlined, so the steps along it are measured apart from
// the other steps inside: a step anywhere else is the end of a sheet, or a second thing.

/// The steps of a gutter lie within a band this wide across the outline, mm (the valley of
/// a thick book is some 20 to 30 mm wide in the height map).
private let gutterBandMM = 30.0
/// The middle line of that band lies within this share of the outline's width of its
/// middle: the two halves are about alike.
private let gutterOffMiddleShare = 0.1
/// The band is tried at places this share of its own width apart.
private let gutterTryStepShare = 0.25
// The gutter of a thick book is seldom a step from one cell of the height map to the next: its pages
// arch down into it, and the heights show a valley. So the gutter is also looked for as a valley: a
// line across the outline, within `gutterOffMiddleShare` of its middle, along which the lowest
// height in the band lies below the paper to both sides of it.
/// The bottom of a gutter lies at least this far below the paper to either side of it, mm.
private let gutterValleyDeepMM = 3.0
/// The paper to either side of a gutter is read between these distances from its line, mm.
private let gutterShoulderMM = 20.0...40.0
/// The head and tail of a gutter are left out by this much, mm: the valley runs out at the ends of a book.
private let gutterEndSkipMM = 10.0
/// For a side of the outline as a gutter (`sideAtAGutter`), the valley's bottom is the height this share of
/// the band about the side lies below, not the lowest: one side is one line, with no choice among lines.
private let sideGutterBottomQuantile = 0.25
/// And the lower of the two shoulders rises at least this share of what the higher one does.
private let sideGutterEvenShoulders = 0.5
/// An outline is a spread when a valley runs along this share or more of a line across its middle.
private let spreadGutterShare = 0.75

/// What the judge measured of one candidate outline. Sides go round with the corners:
/// side `i` runs from corner `i` to corner `i + 1`.
struct OutlineEvidence: Codable, Equatable {
    /// For each side: the share of its length that lies on an edge of the photo, followed
    /// as the side's path (the straight line where the side may not bow).
    var edgeShare: [Double]
    /// For each side: the share of what lies just outside it that is the colour of the
    /// paper just inside the rim, and the same a little further out. Inside and outside are
    /// to either side of the side's path.
    var paperBeyond: [Double]
    var paperBeyondFar: [Double]
    /// For each side: the step in height going outward across it, mm (positive: down, the
    /// page stands above what is outside). Nil where depth does not reach both sides.
    var stepDownMM: [Double?]
    /// The share of the inside of the rim that is one colour, the paper's.
    var rimOneColour: Double
    /// The length of the steps in height inside, as a share of the outline's perimeter.
    var stepsInside: Double
    /// The part of `stepsInside` that lies along a gutter: in the one band across the outline,
    /// near its middle, that holds the most steps more than the strips beside it (0 when none lie there).
    var stepsAtAGutter: Double = 0
    /// How far the worst corner is from a right angle, degrees.
    var offSquareDeg: Double
    /// The two side lengths (means of opposite sides), mm.
    var sidesMM: [Double]
    /// For each other proposer, the overlap of this outline with that proposer's own best
    /// (area shared over area covered by either); empty when there is no other proposer.
    var agreement: [Double] = []
    /// For each side: how far the two sides that meet it run on past it as edges of the
    /// photo, the lesser of the two shares of `runOnMM` beyond the corner that lie on an edge
    /// along the meeting side's own line. A sheet cut short at a line (a band, a spine, a
    /// fold, print) has its other sides running on; a true corner has none.
    var sidesRunOn: [Double] = [0, 0, 0, 0]
    /// The brightness of the paper inside the rim and of what lies just outside it (middle
    /// values; 0 when nothing was seen), grey levels.
    var paperLight: Double = 0
    var beyondLight: Double = 0
    /// How much the outline holds a smaller, lighter sheet lying on what this outline's rim
    /// is: the best such candidate in the pool, by the share of its sides on edges and of
    /// its outside that is not its paper (0 to 1; 0 when the pool holds none). Set by the pool.
    var holdsASheet: Double = 0
    /// For each side: how far it may bow from the line between its corners, mm (0 where the
    /// heights along it are a straight line, or are not known).
    var sideBowMM: [Double] = [0, 0, 0, 0]
    /// How far the worst corner is from a right angle beyond what the bow of its two sides
    /// may turn them, degrees.
    var offSquareBeyondBowDeg: Double = 0
    /// The share of a line across the outline, near its middle, that lies along the bottom of a
    /// valley in the heights: the gutter of an open book (0 where there is none, or no depth).
    var gutterValley: Double = 0
    /// For each side: the share of it that lies along the bottom of a valley in the heights, the surface
    /// standing above it to both sides, and alike (`sideGutterEvenShoulders`): the side is a gutter, and
    /// what is outlined is one half of a spread. 0 where the surface only falls away beyond the side, as
    /// at the end of a sheet, and at a thick book's fore-edge, where the table stands little above the
    /// foot of the edge and the page far above it.
    var sideAtAGutter: [Double] = [0, 0, 0, 0]
    /// For each side: the share of what the photo shows of it that says nothing: no edge lies there for 5 mm or more, and
    /// what lies just outside it is off the photo. (`edgeShare` counts such a place as no edge.) 1 for a side the photo shows nothing of.
    var sideUnseen: [Double] = [0, 0, 0, 0]

    /// Whether the outline is a spread: two halves of one paper that meet along a gutter.
    var isASpread: Bool { gutterValley >= spreadGutterShare }
}

/// One side of an outline: where it starts, its direction, the direction toward the inside, its length (pixels).
struct OutlineSide { var a: Vec2; var ux: Double; var uy: Double; var nx: Double; var ny: Double; var len: Double }

/// What is measured of one side by itself.
struct SideMeasure {
    /// How far the side may bow from the line between its corners, mm.
    var bowMM: Double
    /// The share of its length on an edge of the photo, followed as its path.
    var edgeShare = 0.0
    /// The share of its length where no edge lies and what lies just outside is off the photo.
    var unseenShare = 0.0
    /// How far the path lies inside the line at each pixel along it from the corner skip on; empty for the line itself.
    var path: [Int16] = []
    /// The colours just inside the path, every `rimStepMM` along it, and just outside and further outside at the same places.
    var inner: [(Float, Float, Float)] = []
    var outerNear: [(Float, Float, Float)?] = []
    var outerFar: [(Float, Float, Float)?] = []
    /// The step in height going outward across the path, mm; nil where depth does not reach both sides.
    var stepDownMM: Double? = nil
    /// The share of the side that lies along the bottom of a valley in the heights, with the surface
    /// standing above it to both sides (0 with no depth, or where depth does not reach both).
    var gutterShare = 0.0

    func offset(_ t: Double, skip: Double) -> Double {
        guard !path.isEmpty else { return 0 }
        return Double(path[max(0, min(path.count - 1, Int((t - skip).rounded())))])
    }
}

/// A side as the key of its measure: every number the measure is made from.
struct SideKey: Hashable { var ax, ay, ux, uy, nx, ny, len: Double }

/// The sides measured so far in one scene. Outlines are measured from several threads at once.
final class SideMeasures {
    private var made: [SideKey: SideMeasure] = [:]
    private let lock = NSLock()
    func find(_ key: SideKey) -> SideMeasure? {
        lock.lock(); defer { lock.unlock() }
        return made[key]
    }
    func keep(_ measure: SideMeasure, for key: SideKey) {
        lock.lock(); defer { lock.unlock() }
        made[key] = measure
    }
}

/// The picture and the depth a search looks at, made once and read by every measurement.
struct OutlineScene {
    let width: Int
    let height: Int
    let pixelsPerMM: Double
    /// Pixels that show the photo and are not next to its rim.
    let usable: [Bool]
    /// The photo, blurred a little: red, green, blue per pixel.
    let colour: [Float]
    /// The direction of the edge at each edge pixel, radians; NaN elsewhere.
    let edgeAngle: [Float]
    let heights: HeightMap?
    /// The regions of one paper in the picture (OutlineProposers.swift); nil in a scene made without them.
    var regions: RegionGrid? = nil
    /// Each side measured in this scene, kept so that outlines sharing a side measure it once.
    let sideMeasures = SideMeasures()

    private func colourAt(_ p: Vec2) -> (Float, Float, Float)? {
        let x = Int(p.x.rounded()), y = Int(p.y.rounded())
        guard x >= 0, y >= 0, x < width, y < height, usable[y * width + x] else { return nil }
        let i = (y * width + x) * 3
        return (colour[i], colour[i + 1], colour[i + 2])
    }

    /// Measures one side of an outline: how far it may bow, its path of edge pixels, the colours to
    /// either side of the path, and the step in height across it. All of it depends on the
    /// side alone, and outlines of one search share most of their sides, so each side is
    /// measured once for a scene (`sideMeasures`).
    private func measure(_ s: OutlineSide) -> SideMeasure {
        let mm = pixelsPerMM
        let skip = cornerSkipMM * mm
        let depthReach = max(6.0, 9 * mm)
        // How far the side may bow: by how far the heights just inside it leave a straight line.
        var bow = 0.0
        if let hm = heights {
            flat: do {
                var ts: [Double] = [], hs: [Double] = []
                var total = 0
                var t = depthReach
                while t <= s.len - depthReach {
                    total += 1
                    if let h = hm.height(x: s.a.x + s.ux * t + s.nx * depthReach, y: s.a.y + s.uy * t + s.ny * depthReach) {
                        ts.append(t); hs.append(h * 1000)
                    }
                    t += Double(hm.cell)
                }
                guard hs.count >= 4, hs.count * 2 >= total else { break flat }
                let n = Double(hs.count)
                let mt = ts.reduce(0, +) / n, mh = hs.reduce(0, +) / n
                var stt = 0.0, sth = 0.0
                for k in ts.indices { stt += (ts[k] - mt) * (ts[k] - mt); sth += (ts[k] - mt) * (hs[k] - mh) }
                let slope = stt > 0 ? sth / stt : 0
                var offFlat = 0.0
                for k in ts.indices { offFlat = max(offFlat, abs(hs[k] - mh - slope * (ts[k] - mt))) }
                bow = min(mostBowMM, bowPerOffFlatMM * offFlat)
            }
        }

        var out = SideMeasure(bowMM: bow)
        // The rim: the side as the path of edge pixels between its corners, and the colours to either side of it.
        let wander = max(1, Int((sideWanderMM * mm).rounded()))
        do {
            let normalAngle = Maths.atan2(s.ny, s.nx)
            let reach = Int((bow * mm).rounded())
            let count = s.len - skip >= skip ? Int(s.len - 2 * skip) + 1 : 0
            guard count > 0 else { return SideMeasure(bowMM: bow) }
            // Edge pixels along the side, at each pixel along it and each offset across it.
            let across = 2 * (reach + wander) + 1
            var isEdge = [Bool](repeating: false, count: count * across)
            var seenAt = [Bool](repeating: false, count: count)
            var seen = 0
            for k in 0..<count {
                let t = skip + Double(k)
                let px = s.a.x + s.ux * t, py = s.a.y + s.uy * t
                let x = Int(px.rounded()), y = Int(py.rounded())
                guard x >= 0, y >= 0, x < width, y < height, usable[y * width + x] else { continue }
                seenAt[k] = true; seen += 1
                for o in -(reach + wander)...(reach + wander) {
                    let qx = Int((px + s.nx * Double(o)).rounded()), qy = Int((py + s.ny * Double(o)).rounded())
                    guard qx >= 0, qy >= 0, qx < width, qy < height else { continue }
                    let a = edgeAngle[qy * width + qx]
                    if !a.isNaN && abs(angleBetweenLines(Double(a), normalAngle)) < edgeAlongSideRad { isEdge[k * across + o + reach + wander] = true }
                }
            }
            // For each step of the path and each offset: how many of the step's pixels have an edge pixel within the wander.
            let states = 2 * reach + 1
            let steps = (count + pathAlongPerAcross - 1) / pathAlongPerAcross
            var onEdge = [Int32](repeating: 0, count: steps * states)
            for k in 0..<count where seenAt[k] {
                let row = k * across, g = (k / pathAlongPerAcross) * states
                var within = 0
                for d in 0..<(2 * wander) where isEdge[row + d] { within += 1 }
                for i in 0..<states {
                    if isEdge[row + i + 2 * wander] { within += 1 }
                    if within > 0 { onEdge[g + i] += 1 }
                    if isEdge[row + i] { within -= 1 }
                }
            }
            var hits = 0
            if reach == 0 {
                for g in 0..<steps { hits += Int(onEdge[g]) }
            } else {
                // The path with the most edge pixels under it that starts and ends on the line.
                let never = -1 << 30
                var best = [Int](repeating: never, count: states), next = best
                var from = [Int8](repeating: 0, count: steps * states)
                best[reach] = 0
                for g in 0..<steps {
                    let room = min(g, steps - 1 - g)          // it must be back on the line at the end
                    for o in -reach...reach {
                        next[o + reach] = never
                        guard abs(o) <= room else { continue }
                        var prior = never
                        var step: Int8 = 0
                        // (Of equal paths the one nearer the line: a straight side stays the line.)
                        let toLine = o > 0 ? -1 : (o < 0 ? 1 : 0)
                        for turn in 0..<3 {
                            let d = turn == 0 ? toLine : (turn == 1 ? (toLine == 0 ? -1 : 0) : (toLine == 0 ? 1 : -toLine))
                            let p = o + d
                            guard abs(p) <= reach, best[p + reach] > prior else { continue }
                            prior = best[p + reach]; step = Int8(d)
                        }
                        guard prior > never else { continue }
                        next[o + reach] = prior + Int(onEdge[g * states + o + reach]); from[g * states + o + reach] = step
                    }
                    swap(&best, &next)
                }
                hits = max(0, best[reach])
                var path = [Int16](repeating: 0, count: count)
                var o = 0
                for g in stride(from: steps - 1, through: 0, by: -1) {
                    for k in (g * pathAlongPerAcross)..<min(count, (g + 1) * pathAlongPerAcross) { path[k] = Int16(o) }
                    o += Int(from[g * states + o + reach])
                }
                if path.contains(where: { $0 != 0 }) { out.path = path }
            }
            out.edgeShare = seen > 0 ? Double(hits) / Double(seen) : 0
            // Where the photo ends just outside the side, no edge is no word against it: over a stretch, that is, as long as
            // the places the outside is read at are apart. A pixel or two without an edge is a gap like any other.
            var unseen = 0, run = 0
            func endRun() { if Double(run) >= rimStepMM * mm { unseen += run }; run = 0 }
            for k in 0..<count {
                guard seenAt[k] else { continue }
                let o = out.path.isEmpty ? 0 : Int(out.path[k])
                let t = skip + Double(k), off = Double(o) - rimInsetMM * mm
                let row = k * across + o + reach
                let edge = (row...(row + 2 * wander)).contains { isEdge[$0] }
                if !edge, colourAt(Vec2(s.a.x + s.ux * t + s.nx * off, s.a.y + s.uy * t + s.ny * off)) == nil { run += 1 } else { endRun() }
            }
            endRun()
            out.unseenShare = seen > 0 ? Double(unseen) / Double(seen) : 1
            var t = skip
            while t <= s.len - skip {
                let o = out.offset(t, skip: skip)
                let p = Vec2(s.a.x + s.ux * t + s.nx * o, s.a.y + s.uy * t + s.ny * o)
                let d = rimInsetMM * mm, far = beyondFarMM * mm
                if let ci = colourAt(Vec2(p.x + s.nx * d, p.y + s.ny * d)) {
                    out.inner.append(ci)
                    out.outerNear.append(colourAt(Vec2(p.x - s.nx * d, p.y - s.ny * d)))
                    out.outerFar.append(colourAt(Vec2(p.x - s.nx * far, p.y - s.ny * far)))
                }
                t += rimStepMM * mm
            }
        }
        // The step in height across the side.
        if let hm = heights {
            let d = depthReach
            do {
                var steps: [Double] = []
                var total = 0
                var t = 2 * d
                while t <= s.len - 2 * d {
                    total += 1
                    let o = out.offset(t, skip: skip)
                    let px = s.a.x + s.ux * t + s.nx * o, py = s.a.y + s.uy * t + s.ny * o
                    // Two heights on each side, carried to the line: a step shows, the slope
                    // of a panel folded up or down beyond a crease does not.
                    if let hi = hm.height(x: px + s.nx * d, y: py + s.ny * d), let hi2 = hm.height(x: px + s.nx * 2 * d, y: py + s.ny * 2 * d),
                       let ho = hm.height(x: px - s.nx * d, y: py - s.ny * d), let ho2 = hm.height(x: px - s.nx * 2 * d, y: py - s.ny * 2 * d) {
                        steps.append((2 * hi - hi2) - (2 * ho - ho2))
                    }
                    t += Double(hm.cell)
                }
                if total > 0, steps.count * 2 >= total { out.stepDownMM = median(steps) * 1000 }
            }
            // The side as a gutter: the bottom of a valley, the surface rising again beyond it.
            var shoulder: [Double] = []
            out.gutterShare = valleyShare(from: s.a, to: Vec2(s.a.x + s.ux * s.len, s.a.y + s.uy * s.len), heights: hm, shoulder: &shoulder,
                                          bottomQuantile: sideGutterBottomQuantile, evenShoulders: sideGutterEvenShoulders)
        }
        return out
    }

    /// The measure of a side, made once for the scene.
    private func measured(_ s: OutlineSide) -> SideMeasure {
        let key = SideKey(ax: s.a.x, ay: s.a.y, ux: s.ux, uy: s.uy, nx: s.nx, ny: s.ny, len: s.len)
        if let known = sideMeasures.find(key) { return known }
        let made = measure(s)
        sideMeasures.keep(made, for: key)
        return made
    }

    /// The share of the line from `p` to `q` that lies along the bottom of a valley in the heights.
    /// The bottom is the lowest height in the band about the line; with `bottomQuantile`, the height that
    /// share of the band lies below (the lowest of many noisy readings lies under a flat table too).
    /// With `evenShoulders`, the lower shoulder must also rise that share of what the higher one does: the two
    /// pages of a book stand alike above their gutter; the table beyond a thick book's fore-edge does not
    /// stand as high above the foot of that edge as the page does.
    private func valleyShare(from p: Vec2, to q: Vec2, heights hm: HeightMap, shoulder: inout [Double],
                             bottomQuantile: Double? = nil, evenShoulders: Double? = nil) -> Double {
        let mm = pixelsPerMM, c = Double(hm.cell)
        let dx = q.x - p.x, dy = q.y - p.y
        let len = max(1e-9, (dx * dx + dy * dy).squareRoot())
        let ux = dx / len, uy = dy / len
        let halfBand = 0.5 * gutterBandMM * mm
        let deep = gutterValleyDeepMM / 1000
        var stations = 0, inAValley = 0
        var t = gutterEndSkipMM * mm
        while t <= len - gutterEndSkipMM * mm {
            stations += 1
            let x = p.x + ux * t, y = p.y + uy * t
            t += 2 * c
            // The valley's bottom: the lowest height in the band about the line.
            var bottom = Double.infinity
            var o = -halfBand
            shoulder.removeAll(keepingCapacity: true)
            while o <= halfBand {
                if let h = hm.height(x: x - uy * o, y: y + ux * o) {
                    bottom = min(bottom, h)
                    if bottomQuantile != nil { shoulder.append(h) }
                }
                o += c
            }
            guard bottom.isFinite else { continue }
            if let share = bottomQuantile {
                shoulder.sort()
                bottom = shoulder[min(shoulder.count - 1, Int(share * Double(shoulder.count)))]
            }
            // The paper to either side: the middle height of each shoulder. Both must stand above the bottom.
            var lower = Double.infinity, higher = -Double.infinity
            for side in [-1.0, 1.0] {
                shoulder.removeAll(keepingCapacity: true)
                var o = gutterShoulderMM.lowerBound * mm
                while o <= gutterShoulderMM.upperBound * mm {
                    if let h = hm.height(x: x - uy * o * side, y: y + ux * o * side) { shoulder.append(h) }
                    o += c
                }
                guard !shoulder.isEmpty else { lower = -Double.infinity; break }
                shoulder.sort()
                lower = min(lower, shoulder[shoulder.count / 2])
                higher = max(higher, shoulder[shoulder.count / 2])
            }
            if let even = evenShoulders, lower - bottom < even * (higher - bottom) { continue }
            if lower - bottom >= deep { inAValley += 1 }
        }
        return stations > 0 ? Double(inAValley) / Double(stations) : 0
    }

    /// How much of a gutter the outline `ring` has: the most of any line across it, from one side to the
    /// opposite one and within `gutterOffMiddleShare` of the middle, that lies in a valley of the heights.
    private func gutterValley(ring: [Vec2]) -> Double {
        guard let hm = heights else { return 0 }
        var most = 0.0
        var shoulder: [Double] = []
        for pair in 0..<2 {
            // The gutter would run from side `pair` to the side opposite it.
            let a0 = ring[pair], a1 = ring[pair + 1], b0 = ring[(pair + 3) % 4], b1 = ring[pair + 2]
            let ax = a1.x - a0.x, ay = a1.y - a0.y, bx = b1.x - b0.x, by = b1.y - b0.y
            let width = 0.5 * ((ax * ax + ay * ay).squareRoot() + (bx * bx + by * by).squareRoot())
            // The bottom is looked for across the whole band, so lines half a band apart leave no gap.
            let tryStep = 0.5 * gutterBandMM * pixelsPerMM / max(1, width)
            var off = 0.0
            while off <= gutterOffMiddleShare {
                for way in (off == 0 ? [1.0] : [-1.0, 1.0]) {
                    let m = 0.5 + way * off
                    let p = Vec2(a0.x + ax * m, a0.y + ay * m), q = Vec2(b0.x + bx * m, b0.y + by * m)
                    most = max(most, valleyShare(from: p, to: q, heights: hm, shoulder: &shoulder))
                }
                off += tryStep
            }
        }
        return most
    }

    /// Measures one outline. `ring` is its four corners in pixels of the picture, going round.
    func evidence(ring: [Vec2]) -> OutlineEvidence { examine(ring: ring).evidence }

    /// The same, with the outline's sides and the colour of its paper.
    func examine(ring: [Vec2]) -> (evidence: OutlineEvidence, sides: [OutlineSide], paper: (Float, Float, Float)) {
        precondition(ring.count == 4)
        let mm = pixelsPerMM
        var mid = Vec2(0, 0)
        for c in ring { mid.x += c.x / 4; mid.y += c.y / 4 }
        typealias Side = OutlineSide
        var sides: [Side] = []
        for i in 0..<4 {
            let a = ring[i], b = ring[(i + 1) % 4]
            let len = max(1e-9, ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot())
            let ux = (b.x - a.x) / len, uy = (b.y - a.y) / len
            var nx = -uy, ny = ux                         // toward the inside
            if nx * (mid.x - a.x) + ny * (mid.y - a.y) < 0 { nx = -nx; ny = -ny }
            sides.append(Side(a: a, ux: ux, uy: uy, nx: nx, ny: ny, len: len))
        }
        func inside(_ p: Vec2, margin: Double) -> Bool {
            for s in sides where s.nx * (p.x - s.a.x) + s.ny * (p.y - s.a.y) < margin { return false }
            return true
        }
        let skip = cornerSkipMM * mm

        // Each side by itself: how far it may bow, its path, the colours to either side, the step across it.
        let measures = sides.map { measured($0) }
        let bow = measures.map { $0.bowMM }
        let edgeShare = measures.map { $0.edgeShare }
        var inner: [(Float, Float, Float)] = [], innerSide: [Int] = []
        var outerNear: [(Float, Float, Float)?] = [], outerFar: [(Float, Float, Float)?] = []
        for (si, m) in measures.enumerated() {
            inner += m.inner
            innerSide += [Int](repeating: si, count: m.inner.count)
            outerNear += m.outerNear
            outerFar += m.outerFar
        }
        let wander = max(1, Int((sideWanderMM * mm).rounded()))
        // The paper's colour: the middle colour of the inside of the rim.
        var paper: (Float, Float, Float) = (0, 0, 0)
        if !inner.isEmpty {
            let r = inner.map { $0.0 }.sorted(), g = inner.map { $0.1 }.sorted(), b = inner.map { $0.2 }.sorted()
            paper = (r[r.count / 2], g[g.count / 2], b[b.count / 2])
        }
        let paperLight = max(PaperModel.outlineLightFloor, PaperModel.light(paper))
        func isPaper(_ c: (Float, Float, Float)) -> Bool { PaperModel.outlineSameLightPaper(c, paper: paper, lm: paperLight) }
        var same = 0
        var samples = [Int](repeating: 0, count: 4), nearPaper = [Int](repeating: 0, count: 4), farPaper = [Int](repeating: 0, count: 4)
        for i in inner.indices {
            let s = innerSide[i]
            samples[s] += 1
            if isPaper(inner[i]) { same += 1 }
            // Where the outside is off the photo nothing is known about it: not held against the side.
            if let o = outerNear[i], isPaper(o) { nearPaper[s] += 1 }
            if let o = outerFar[i], isPaper(o) { farPaper[s] += 1 }
        }
        let paperBeyond = (0..<4).map { samples[$0] > 0 ? Double(nearPaper[$0]) / Double(samples[$0]) : 0 }
        // The sheet going on past a side: the sides that meet it running on as edges.
        func onEdge(_ px: Double, _ py: Double, normalAngle: Double) -> Bool? {
            let x = Int(px.rounded()), y = Int(py.rounded())
            guard x >= 0, y >= 0, x < width, y < height, usable[y * width + x] else { return nil }
            for o in -wander...wander {
                let qx = Int((px + Maths.cos(normalAngle) * Double(o)).rounded()), qy = Int((py + Maths.sin(normalAngle) * Double(o)).rounded())
                guard qx >= 0, qy >= 0, qx < width, qy < height else { continue }
                let a = edgeAngle[qy * width + qx]
                if !a.isNaN && abs(angleBetweenLines(Double(a), normalAngle)) < edgeAlongSideRad { return true }
            }
            return false
        }
        func runsOn(from corner: Vec2, along s: Side) -> Double {
            // `s` is a side that ends at `corner`, followed on past it.
            var seen = 0, hits = 0
            var t = skip
            while t <= runOnMM * mm {
                if let hit = onEdge(corner.x + s.ux * t, corner.y + s.uy * t, normalAngle: Maths.atan2(s.ny, s.nx)) {
                    seen += 1
                    if hit { hits += 1 }
                }
                t += 1
            }
            return seen > 0 ? Double(hits) / Double(seen) : 0
        }
        var sidesRunOn = [Double](repeating: 0, count: 4)
        for i in 0..<4 {
            let before = sides[(i + 3) % 4], after = sides[(i + 1) % 4]
            var back = after
            back.ux = -after.ux; back.uy = -after.uy
            sidesRunOn[i] = min(runsOn(from: ring[i], along: before), runsOn(from: ring[(i + 1) % 4], along: back))
        }
        let outsideLights = (outerNear.compactMap { $0 }).map { PaperModel.light($0) }.sorted()
        let paperBeyondFar = (0..<4).map { samples[$0] > 0 ? Double(farPaper[$0]) / Double(samples[$0]) : 0 }

        var x0 = Double.infinity, x1 = -Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
        for c in ring { x0 = min(x0, c.x); x1 = max(x1, c.x); y0 = min(y0, c.y); y1 = max(y1, c.y) }

        // Depth: the step across each side, and the steps inside.
        let stepDown = measures.map { $0.stepDownMM }
        var stepLength = 0.0, gutterLength = 0.0
        if let hm = heights {
            let c = Double(hm.cell)
            let i0 = max(0, Int(x0 / c)), i1 = min(hm.nx - 2, Int(x1 / c)), j0 = max(0, Int(y0 / c)), j1 = min(hm.ny - 2, Int(y1 / c))
            if i0 <= i1, j0 <= j1 {
                var stepAt: [Vec2] = []
                let limit = Float(heightStepM)
                for j in j0...j1 {
                    for i in i0...i1 where inside(Vec2((Double(i) + 0.5) * c, (Double(j) + 0.5) * c), margin: 6 * mm) {
                        let h = hm.smooth[j * hm.nx + i]
                        if abs(hm.smooth[j * hm.nx + i + 1] - h) > limit || abs(hm.smooth[(j + 1) * hm.nx + i] - h) > limit {
                            stepAt.append(Vec2((Double(i) + 0.5) * c, (Double(j) + 0.5) * c))
                        }
                    }
                }
                stepLength = Double(stepAt.count) * c
                // The steps of a gutter: those in the band across the outline, near its middle, that holds the most
                // more than the strips beside it do. A gutter lies along its band, with nothing beside it; a step
                // that crosses the band (the end of a sheet, seen from the other pair of sides) fills the strips too.
                var most = 0
                for pair in 0..<2 where !stepAt.isEmpty {
                    // The gutter would lie between these two opposite sides, and run from one of the other two to the other.
                    let near = sides[pair + 1], far = sides[(pair + 3) % 4]
                    let width = 0.5 * (sides[pair].len + sides[pair + 2].len)
                    // Where each step lies between the two sides, as a share of the way from one to the other.
                    var across: [Double] = []
                    for p in stepAt {
                        let fromNear = near.nx * (p.x - near.a.x) + near.ny * (p.y - near.a.y)
                        let fromFar = far.nx * (p.x - far.a.x) + far.ny * (p.y - far.a.y)
                        across.append(fromNear / max(1e-9, fromNear + fromFar))
                    }
                    across.sort()
                    /// How many of the steps lie below `limit` across the outline.
                    func below(_ limit: Double) -> Int {
                        var lo = 0, hi = across.count
                        while lo < hi {
                            let mid = (lo + hi) / 2
                            if across[mid] < limit { lo = mid + 1 } else { hi = mid }
                        }
                        return lo
                    }
                    let band = gutterBandMM * mm / max(1, width)
                    var middle = 0.5 - gutterOffMiddleShare
                    while middle <= 0.5 + gutterOffMiddleShare {
                        let inBand = below(middle + band / 2) - below(middle - band / 2)
                        let inBandAndBeside = below(middle + band) - below(middle - band)
                        let beside = inBandAndBeside - inBand
                        most = max(most, inBand - beside)
                        middle += gutterTryStepShare * band
                    }
                }
                gutterLength = Double(most) * c
            }
        }

        // Shape.
        var offSquare = 0.0, offSquareBeyondBow = 0.0
        // A side that may bow by so much may be turned by so much in the picture.
        let turn = (0..<4).map { Maths.atan(bow[$0] * mm / sides[$0].len) * 180 / Double.pi }
        for i in 0..<4 {
            let s = sides[i], p = sides[(i + 3) % 4]
            let cosine = abs(s.ux * p.ux + s.uy * p.uy)
            let off = Maths.asin(min(1, cosine)) * 180 / Double.pi
            offSquare = max(offSquare, off)
            offSquareBeyondBow = max(offSquareBeyondBow, off - turn[i] - turn[(i + 3) % 4])
        }
        let sideA = 0.5 * (sides[0].len + sides[2].len) / mm, sideB = 0.5 * (sides[1].len + sides[3].len) / mm
        let perimeter = sides.reduce(0) { $0 + $1.len }
        let evidence = OutlineEvidence(
            edgeShare: edgeShare, paperBeyond: paperBeyond, paperBeyondFar: paperBeyondFar, stepDownMM: stepDown,
            rimOneColour: inner.isEmpty ? 0 : Double(same) / Double(inner.count),
            stepsInside: stepLength / max(1, perimeter), stepsAtAGutter: gutterLength / max(1, perimeter),
            offSquareDeg: offSquare, sidesMM: [sideA, sideB],
            sidesRunOn: sidesRunOn,
            paperLight: inner.isEmpty ? 0 : Double(PaperModel.light(paper)),
            beyondLight: outsideLights.isEmpty ? 0 : Double(outsideLights[outsideLights.count / 2]),
            sideBowMM: bow, offSquareBeyondBowDeg: offSquareBeyondBow, gutterValley: gutterValley(ring: ring),
            sideAtAGutter: measures.map { $0.gutterShare }, sideUnseen: measures.map { $0.unseenShare })
        return (evidence, sides, paper)
    }
}

/// The angle between two undirected lines, radians, in (−π/2, π/2].
private func angleBetweenLines(_ a: Double, _ b: Double) -> Double {
    var d = (a - b).truncatingRemainder(dividingBy: Double.pi)
    if d > Double.pi / 2 { d -= Double.pi } else if d <= -Double.pi / 2 { d += Double.pi }
    return d
}

// MARK: - The pool

/// One proposed outline.
struct OutlineCandidate: Codable {
    /// What proposed it: an attempt of the four-line search ("lines-straight", "lines-kinked",
    /// with the direction of its sides where that is not the commonest),
    /// "first-search" (the outline the search on the first plane chose), "paper-region" (the
    /// four corners of the paper one of the pool's best outlines lies on, OutlineProposers.swift),
    /// "chosen" (the outline the search took, with its sides placed: the rules', or the judge's own
    /// first where that is a spread, `OutlinePool.judgeChose`).
    var proposer: String
    /// For an outline made from another of the pool's (a paper-region): the proposer of that one.
    /// Its witnesses are that proposer's: the others' best outlines, never its own.
    var madeFrom: String?
    /// Corners in pixels of the search's picture, going round.
    var corners: [[Double]]
    var evidence: OutlineEvidence
    /// The judge's number.
    var score = 0.0
    /// Each term of the score times its weight, written for the choice and for the two
    /// candidates it is compared with; nil for the rest.
    var terms: [String: Double]?

    init(proposer: String, ring: [Vec2], evidence: OutlineEvidence) {
        self.proposer = proposer
        corners = ring.map { [$0.x, $0.y] }
        self.evidence = evidence
    }

    var ring: [Vec2] { corners.map { Vec2($0[0], $0[1]) } }

    mutating func writeTerms() {
        terms = Dictionary(uniqueKeysWithValues: evidence.terms.map { ($0.name, $0.value * $0.weight) })
    }
}

/// The pool of one search: every candidate from every proposer, and what the rules and
/// the judge each made of it.
public struct OutlinePool: Codable {
    /// Which search: 0 on the plane of the middle of the view, 1 on the outline's own plane.
    var round = 0
    var pixelsPerMM = 1.0
    var candidates: [OutlineCandidate] = []
    /// The outline chosen in this search (the rules', unless `judgeChose`), measured like any
    /// candidate; nil when none. `accepted` is whether the search was sure enough of it to give it as the page.
    var chosen: OutlineCandidate?
    var accepted = false
    /// True for the one search whose choice became the page's outline.
    var gaveTheOutline = false
    /// The judge's own best candidate (an index into `candidates`), and the best that is a
    /// different outline from the rules' choice.
    var best: Int?
    var bestOther: Int?
    /// The chosen outline's score less the best different candidate's: how far the choice
    /// is ahead by the one score, and negative when the judge would take another. Nil when
    /// nothing was chosen or there is no different candidate.
    var margin: Double?
    /// Where the search's picture lies in the photo, for scoring by script; nil in a test
    /// that builds a pool by hand.
    var photoMap: PhotoMap?
    /// The rules of the search that took another outline than the first choice, in the order
    /// they did (their names as `PageEdgeOptions.rules` has them), for the record.
    var rulesTaken: [String] = []
    /// True when the search's outline is the judge's own first choice, taken in place of the
    /// rules' because it is a spread (`chosen` is then that outline, and `margin` its lead).
    var judgeChose = false

    /// How many of the line search's outlines enter the pool from one attempt, best first
    /// by its own score, and how many of its small sheets' outlines.
    /// The proposer of the outline the search's rules chose, and of the outlines of every edge direction.
    static let rulesProposer = "rules"
    static let edgeProposer = "edges"
    static let mostFromLines = 400
    static let mostSmallFromLines = 100
    /// Two outlines that overlap by this share or more are the same outline, placed twice.
    static let sameOutlineOverlap = 0.9
    /// The judge's first outline and the rules' are one outline with its sides placed twice when they share
    /// this much of their area. The rules' is then the one taken: its sides are fitted to the edge pixels they
    /// follow, the pool's are the lines as found.
    static let samePlacingOverlap = 0.98

    /// One paper inside: a candidate lies wholly inside another by this much, mm, and covers
    /// between these shares of its area.
    static let nestedByMM = 6.0
    static let nestedAreaShare = 0.1...0.75
    /// A sheet lying on something: what lies just outside it is darker than this share of its
    /// paper's brightness (paper is lighter than what it is laid on).
    static let lyingOnDarkerShare = 0.85
    /// What lies outside the inner sheet is the outer outline's own paper when their
    /// brightnesses differ by less than this share of the outer one's.
    static let sameThingLightShare = 0.16

    static func couldBeASheetOnAThing(_ e: OutlineEvidence) -> Bool {
        e.paperLight > 0 && e.beyondLight > 0 && e.beyondLight < lyingOnDarkerShare * e.paperLight
    }
    /// How plainly an outline is a sheet with an edge all round and one other thing beyond:
    /// its least side on an edge times the share of its outside that is not its paper.
    static func sheetLyingOn(_ e: OutlineEvidence) -> Double {
        guard couldBeASheetOnAThing(e) else { return 0 }
        return (e.edgeShare.min() ?? 0) * (1 - (e.paperBeyond.max() ?? 1))
    }
    /// Whether `inner` lies inside the convex `outer` by `margin` pixels at every corner, and
    /// covers a share of its area in `areaShare`.
    static func nested(_ inner: [Vec2], in outer: [Vec2], by margin: Double, areaShare: ClosedRange<Double>) -> Bool {
        func area(_ r: [Vec2]) -> Double {
            var a = 0.0
            for i in r.indices { let p = r[i], q = r[(i + 1) % r.count]; a += p.x * q.y - q.x * p.y }
            return a / 2
        }
        let ao = area(outer), ai = abs(area(inner))
        guard abs(ao) > 0, areaShare.contains(ai / abs(ao)) else { return false }
        for c in inner {
            for i in outer.indices {
                let p = outer[i], q = outer[(i + 1) % outer.count]
                let len = max(1e-9, ((q.x - p.x) * (q.x - p.x) + (q.y - p.y) * (q.y - p.y)).squareRoot())
                // Distance inside the side, positive inward whichever way the ring winds.
                let d = ((q.x - p.x) * (c.y - p.y) - (q.y - p.y) * (c.x - p.x)) / len * (ao > 0 ? 1 : -1)
                if d < margin { return false }
            }
        }
        return true
    }

    /// A choice of the judge's is as sure as it gets when it is this far ahead of the best different
    /// outline: as far ahead as a choice marked "to check" is behind (`thinMarginLimit`).
    static let sureMargin = 0.10
    /// The judge's first outline, where it is the judge's to choose in place of `outline` (the
    /// rules' choice; nil when they have none): it is a spread, and another outline than that one.
    func spreadToTake(inPlaceOf outline: [Vec2]?) -> Int? {
        guard let i = best, candidates[i].evidence.isASpread else { return nil }
        let same: Double = outline.map { outlineOverlap($0, candidates[i].ring) } ?? 0
        return same < OutlinePool.sameOutlineOverlap ? i : nil
    }
    /// The confidence of an outline the judge chose, from how far it is ahead of the best different
    /// outline: `least` (the least a search accepts) with no lead, 1 from `sureMargin` on.
    static func confidence(margin: Double?, least: Double) -> Double {
        let lead = max(0, min(1, (margin ?? 0) / sureMargin))
        return least + (1 - least) * lead
    }

    /// Scores every candidate and the rules' choice, and takes the margin.
    mutating func judge(chosen evidence: OutlineEvidence?, ring: [Vec2]?, accepted: Bool) {
        self.accepted = accepted
        // One paper inside: a smaller, lighter sheet lying on what the rim is.
        let rings = candidates.map { $0.ring }
        let sheets = candidates.indices.filter { OutlinePool.couldBeASheetOnAThing(candidates[$0].evidence) }
        func holds(_ ring: [Vec2], _ e: OutlineEvidence) -> Double {
            var most = 0.0
            for j in sheets {
                let n = candidates[j].evidence
                let value = OutlinePool.sheetLyingOn(n)
                guard value > most, abs(n.beyondLight - e.paperLight) < OutlinePool.sameThingLightShare * e.paperLight,
                      OutlinePool.nested(rings[j], in: ring, by: OutlinePool.nestedByMM * pixelsPerMM, areaShare: OutlinePool.nestedAreaShare)
                else { continue }
                most = value
            }
            return most
        }
        for i in candidates.indices { candidates[i].evidence.holdsASheet = holds(rings[i], candidates[i].evidence) }
        // Agreement: each proposer's own best outline, by everything but agreement, is a
        // witness for the candidates of the others.
        for i in candidates.indices { candidates[i].evidence.agreement = []; candidates[i].score = candidates[i].evidence.score }
        // (A proposer that makes its outlines from the pool's own is no witness: it has seen nothing the others have not.)
        var witness: [String: Int] = [:]
        for (i, c) in candidates.enumerated() where c.proposer != OutlinePool.paperRegionProposer
            && c.score > (witness[c.proposer].map { candidates[$0].score } ?? -Double.infinity) {
            witness[c.proposer] = i
        }
        // (A dictionary's order changes from run to run: the witnesses are sorted by name below.)
        let witnesses = witness.sorted { $0.key < $1.key }.map { (proposer: $0.key, ring: candidates[$0.value].ring) }
        func agreement(of ring: [Vec2], from proposer: String) -> [Double] {
            witnesses.filter { $0.proposer != proposer }.map { outlineOverlap(ring, $0.ring) }
        }
        for i in candidates.indices {
            candidates[i].evidence.agreement = agreement(of: candidates[i].ring, from: candidates[i].madeFrom ?? candidates[i].proposer)
            candidates[i].score = candidates[i].evidence.score
        }
        best = candidates.indices.max { candidates[$0].score < candidates[$1].score }
        if let i = best { candidates[i].writeTerms() }
        guard var e = evidence, let ring = ring else { return }
        e.holdsASheet = holds(ring, e)
        // The choice is a candidate with its sides placed: it has the proposer of the candidate nearest it.
        let source = candidates.max { outlineOverlap($0.ring, ring) < outlineOverlap($1.ring, ring) }.map { $0.madeFrom ?? $0.proposer } ?? "chosen"
        e.agreement = agreement(of: ring, from: source)
        var c = OutlineCandidate(proposer: "chosen", ring: ring, evidence: e)
        c.score = e.score
        c.writeTerms()
        chosen = c
        let others = candidates.indices.filter { outlineOverlap(candidates[$0].ring, ring) < OutlinePool.sameOutlineOverlap }
        bestOther = others.max { candidates[$0].score < candidates[$1].score }
        margin = bestOther.map { c.score - candidates[$0].score }
        if let i = bestOther { candidates[i].writeTerms() }
    }
}

// MARK: - The one score

/// The judge's weights: what one unit of each term adds to an outline's score. Fitted by
/// script (`tools/outline_judge.py truth`) to the outlines marked by eye on the dev scans,
/// then rounded to a twentieth; few on purpose. A term is a share (0 to 1) unless its unit
/// is given.
enum OutlineWeight {
    /// The mean over the four sides of how well each is supported as an edge, and the worst side's.
    static let meanSideSupport = 0.90
    static let worstSideSupport = 0.10
    /// The inside of the rim is one colour.
    static let rimOneColour = 0.20
    /// What lies just outside the rim is not the paper's colour.
    static let outsideDiffers = 0.35
    /// The paper's colour goes on well beyond a side with no step down there: per side, as a share of the four.
    static let paperGoesOn = -0.10
    /// Steps in height inside that are not along a gutter; they count in full once they are
    /// `stepsInsideFull` of the perimeter long.
    static let stepsInside = -0.15
    static let stepsInsideFull = 0.1
    /// Per side across which the surface steps up going outward.
    static let sideStepsUp = -0.05
    /// Per degree that the worst corner is off square beyond `squareSlackDeg`.
    static let offSquare = -0.05
    static let squareSlackDeg = 1.5
    /// The outline's size: the square root of its area, as a share of `fullSizeMM`, 1 at most.
    static let size = 0.70
    static let fullSizeMM = 250.0
    /// The mean overlap with the other proposers' own best outlines.
    static let agreement = 0.30
    /// The sheet goes on past a side with no step down there: per side, as a share of the
    /// four, the sides that meet it running on as edges.
    static let sheetRunsOn = -0.25
    /// The outline holds a smaller, lighter sheet lying on what its rim is (`holdsASheet`).
    static let holdsASheet = -0.15
    /// A side of the outline is a gutter (`sideAtAGutter`, the most of the four sides): the outline is
    /// one page of an open book, and the sheet goes on beyond that side. (Version 0.38. On 160135 the
    /// page led the spread by 0.076; a page alone reads 1.0 here and the spread 0.06. Not fitted.)
    static let endsAtAGutter = -0.15

    /// A side counts as an edge by depth alone, at this support, when the surface steps
    /// down across it by `stepDownMM` or more; it steps up at `stepUpMM` the other way.
    static let supportByDepthAlone = 0.75
    static let stepDownMM = 3.0
    static let stepUpMM = 5.0
    /// How much of a side's support is taken away when all that lies just beyond it is paper.
    static let paperBeyondDiscount = 0.6
}

extension OutlineEvidence {
    /// The terms of the score: each one's name, its value from the evidence, and its weight.
    var terms: [(name: String, value: Double, weight: Double)] {
        typealias W = OutlineWeight
        var support: [Double] = [], told = 4.0
        var goesOn = 0.0, stepsUp = 0.0, runsOn = 0.0
        for i in 0..<4 {
            let step = stepDownMM[i] ?? 0
            let photo = edgeShare[i] * (1 - W.paperBeyondDiscount * paperBeyond[i])
            let down = step >= W.stepDownMM
            support.append(down ? max(photo, W.supportByDepthAlone) : photo)
            if !down {
                told -= sideUnseen[i]
                goesOn += paperBeyondFar[i] / 4
                runsOn += sidesRunOn[i] / 4
            }
            if step <= -W.stepUpMM { stepsUp += 1 }
        }
        // Where the photo ends at a side it says nothing of it: such a stretch counts as what is seen of the four sides does.
        let ofWhatIsSeen = told > 0 ? support.reduce(0, +) / told : 0
        for i in 0..<4 where (stepDownMM[i] ?? 0) < W.stepDownMM { support[i] += sideUnseen[i] * ofWhatIsSeen }
        return [
            ("meanSideSupport", support.reduce(0, +) / 4, W.meanSideSupport),
            ("worstSideSupport", support.min() ?? 0, W.worstSideSupport),
            ("rimOneColour", rimOneColour, W.rimOneColour),
            ("outsideDiffers", 1 - paperBeyond.reduce(0, +) / 4, W.outsideDiffers),
            ("paperGoesOn", goesOn, W.paperGoesOn),
            ("stepsInside", min(1, max(0, stepsInside - stepsAtAGutter) / W.stepsInsideFull), W.stepsInside),
            ("sideStepsUp", stepsUp, W.sideStepsUp),
            ("offSquare", max(0, offSquareBeyondBowDeg - W.squareSlackDeg), W.offSquare),
            ("size", min(1, (sidesMM[0] * sidesMM[1]).squareRoot() / W.fullSizeMM), W.size),
            ("agreement", agreement.isEmpty ? 0 : agreement.reduce(0, +) / Double(agreement.count), W.agreement),
            ("sheetRunsOn", runsOn, W.sheetRunsOn),
            ("holdsASheet", holdsASheet, W.holdsASheet),
            ("endsAtAGutter", sideAtAGutter.max() ?? 0, W.endsAtAGutter),
        ]
    }

    /// The judge's number for an outline: the sum of its terms, each times its weight.
    var score: Double { terms.reduce(0) { $0 + $1.value * $1.weight } }
}

/// Area shared by two convex outlines over the area covered by either.
func outlineOverlap(_ a: [Vec2], _ b: [Vec2]) -> Double {
    func area(_ r: [Vec2]) -> Double {
        var s = 0.0
        for i in r.indices { let p = r[i], q = r[(i + 1) % r.count]; s += p.x * q.y - q.x * p.y }
        return s / 2
    }
    guard a.count >= 3, b.count >= 3 else { return 0 }
    let areaA = abs(area(a)), areaB = abs(area(b))
    // Clip `a` by each side of `b` (Sutherland and Hodgman), with `b` wound so that its inside is on the left.
    let clip = area(b) >= 0 ? b : b.reversed()
    var out = a
    for i in clip.indices {
        let p = clip[i], q = clip[(i + 1) % clip.count]
        func side(_ v: Vec2) -> Double { (q.x - p.x) * (v.y - p.y) - (q.y - p.y) * (v.x - p.x) }
        let input = out
        out = []
        for j in input.indices {
            let cur = input[j], prev = input[(j + input.count - 1) % input.count]
            let dc = side(cur), dp = side(prev)
            if (dc >= 0) != (dp >= 0) {
                let t = dp / (dp - dc)
                out.append(Vec2(prev.x + (cur.x - prev.x) * t, prev.y + (cur.y - prev.y) * t))
            }
            if dc >= 0 { out.append(cur) }
        }
        if out.count < 3 { return 0 }
    }
    let shared = abs(area(out))
    let either = areaA + areaB - shared
    return either > 0 ? shared / either : 0
}
