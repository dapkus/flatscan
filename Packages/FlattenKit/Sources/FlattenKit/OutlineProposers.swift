import Foundation

// Proposers of outlines that are not the four-line search (docs/STAGES.md, section 6).
//
// The line search proposes four straight lines that meet near right angles. A sheet whose
// sides are not straight in the search's picture has no such outline: a letter with a
// curled end, a sheet folded in thirds whose ends stand off the table, a crumpled sheet,
// the far side of an open book. Its true outline is the four corners joined, and the paper
// between two corners bows inside that line. The proposer here finds the region that is
// one paper about an outline already in the pool, and gives the four corners of that
// region as a new candidate. It decides nothing: the judge measures its outline like any other.

/// The region is found on a grid of cells this wide, mm.
private let regionCellMM = 3.0
/// A cell's colour is that of its pixel this share of the way up the cell's pixels by
/// brightness: the paper shows between the print on it.
private let cellPaperShare = 0.75
/// How many of the pool's outlines each seed a region, best first by the one score, each a different outline.
private let regionSeedCount = 4
/// A region is proposed when the square of its area has a side of at least this, mm, and it
/// covers no more than this share of the picture (more is the table, not a sheet).
private let regionLeastSideMM = 50.0
private let regionMostOfThePictureShare = 0.7
/// The paper's colour is read in a band this far inside the outline's sides, mm.
private let rimBand = 2.0...12.0
/// The paper's colour is rounded to this many grey levels.
private let paperColourStep = 8.0
/// Two regions that overlap by this share or more are one region, found from two seeds.
private let sameRegionOverlap = 0.98

/// The search's picture on a coarse grid, each cell by the colour of its paper, and the
/// regions of one paper in it. Made once for a search.
final class RegionGrid {
    let cell: Int
    let nx: Int
    let ny: Int
    let pixelsPerMM: Double
    /// Red, green, blue per cell; `seen` is false where the cell shows too little of the photo.
    private let colour: [Float]
    private let seen: [Bool]
    private let seenCount: Int
    /// The cells joined into regions for one paper colour: each cell's region (−1 for none),
    /// and for each region the cells at the two ends of each of its rows.
    private struct Joined {
        var region: [Int32]
        var rows: [[(j: Int32, first: Int32, last: Int32)]]
        var sizes: [Int32]
    }
    private var joined: [Int: Joined] = [:]

    init(scene: OutlineScene) {
        let cell = max(1, Int((regionCellMM * scene.pixelsPerMM).rounded()))
        let nx = scene.width / cell, ny = scene.height / cell
        var colour = [Float](repeating: 0, count: max(0, nx * ny) * 3)
        var seen = [Bool](repeating: false, count: max(0, nx * ny))
        var lights: [(Float, Int)] = []
        for j in 0..<ny {
            for i in 0..<nx {
                lights.removeAll(keepingCapacity: true)
                for y in (j * cell)..<((j + 1) * cell) {
                    for x in (i * cell)..<((i + 1) * cell) where scene.usable[y * scene.width + x] {
                        let p = (y * scene.width + x) * 3
                        lights.append((PaperModel.light((scene.colour[p], scene.colour[p + 1], scene.colour[p + 2])), p))
                    }
                }
                guard lights.count * 2 >= cell * cell else { continue }
                lights.sort { $0.0 < $1.0 }
                let p = lights[min(lights.count - 1, Int(cellPaperShare * Double(lights.count)))].1
                let q = (j * nx + i) * 3
                colour[q] = scene.colour[p]; colour[q + 1] = scene.colour[p + 1]; colour[q + 2] = scene.colour[p + 2]
                seen[j * nx + i] = true
            }
        }
        self.cell = cell; self.nx = nx; self.ny = ny; pixelsPerMM = scene.pixelsPerMM
        self.colour = colour; self.seen = seen
        seenCount = seen.filter { $0 }.count
    }

    private func at(_ k: Int) -> (Float, Float, Float) { (colour[k * 3], colour[k * 3 + 1], colour[k * 3 + 2]) }

    /// The cells whose middles lie inside the convex `ring` (pixels) by `margin` pixels.
    private func cells(inside ring: [Vec2], margin: Double) -> [Int] {
        var mid = Vec2(0, 0)
        for c in ring { mid.x += c.x / Double(ring.count); mid.y += c.y / Double(ring.count) }
        var sides: [(a: Vec2, nx: Double, ny: Double)] = []
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            let len = max(1e-9, ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot())
            var nx = -(b.y - a.y) / len, ny = (b.x - a.x) / len
            if nx * (mid.x - a.x) + ny * (mid.y - a.y) < 0 { nx = -nx; ny = -ny }
            sides.append((a, nx, ny))
        }
        var x0 = Double.infinity, x1 = -Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
        for c in ring { x0 = min(x0, c.x); x1 = max(x1, c.x); y0 = min(y0, c.y); y1 = max(y1, c.y) }
        let c = Double(cell)
        let i0 = max(0, Int(x0 / c)), i1 = min(nx - 1, Int(x1 / c)), j0 = max(0, Int(y0 / c)), j1 = min(ny - 1, Int(y1 / c))
        var out: [Int] = []
        guard i0 <= i1, j0 <= j1 else { return out }
        for j in j0...j1 {
            for i in i0...i1 {
                let px = (Double(i) + 0.5) * c, py = (Double(j) + 0.5) * c
                if sides.allSatisfy({ $0.nx * (px - $0.a.x) + $0.ny * (py - $0.a.y) >= margin }) { out.append(j * nx + i) }
            }
        }
        return out
    }

    /// The share of the convex `ring` (pixels) that is the paper `paper` in some light. What the photo does not show counts as none.
    func paperShare(inside ring: [Vec2], paper: (Float, Float, Float)) -> Double {
        var area = 0.0
        for i in ring.indices { let p = ring[i], q = ring[(i + 1) % ring.count]; area += (p.x * q.y - q.x * p.y) / 2 }
        guard area != 0 else { return 0 }
        let paperCells = cells(inside: ring, margin: 0).filter { seen[$0] && PaperModel.outlinePaperInAnyLight(at($0), paper: paper) }.count
        return min(1, Double(paperCells * cell * cell) / abs(area))
    }

    /// Every cell that could be the paper `paper` in some light, joined to its neighbours into
    /// regions: two cells that are both the paper in its own light, or that are no sudden
    /// change from one to the other (a shadow or a curl darkens paper slowly; its edge is sudden).
    private func join(paper: (Float, Float, Float)) -> Joined {
        let light = max(PaperModel.outlineLightFloor, PaperModel.light(paper))
        var any = [Bool](repeating: false, count: nx * ny), own = any
        for k in 0..<(nx * ny) where seen[k] {
            any[k] = PaperModel.outlinePaperInAnyLight(at(k), paper: paper)
            own[k] = any[k] && PaperModel.outlineSameLightPaper(at(k), paper: paper, lm: light)
        }
        var out = Joined(region: [Int32](repeating: -1, count: nx * ny), rows: [], sizes: [])
        var queue: [Int] = []
        for start in 0..<(nx * ny) where any[start] && out.region[start] < 0 {
            let id = Int32(out.rows.count)
            var first = [Int32](repeating: Int32.max, count: ny), last = [Int32](repeating: -1, count: ny)
            queue.removeAll(keepingCapacity: true)
            queue.append(start)
            out.region[start] = id
            var head = 0
            while head < queue.count {
                let k = queue[head]; head += 1
                let i = k % nx, j = k / nx, here = at(k)
                first[j] = min(first[j], Int32(i)); last[j] = max(last[j], Int32(i))
                for (di, dj) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let a = i + di, e = j + dj
                    guard a >= 0, e >= 0, a < nx, e < ny else { continue }
                    let n = e * nx + a
                    guard any[n], out.region[n] < 0,
                          (own[k] && own[n]) || PaperModel.outlineSameLightPaper(at(n), paper: here, lm: light) else { continue }
                    out.region[n] = id
                    queue.append(n)
                }
            }
            out.rows.append((0..<ny).filter { last[$0] >= 0 }.map { (Int32($0), first[$0], last[$0]) })
            out.sizes.append(Int32(queue.count))
        }
        return out
    }

    /// The hull, going round in pixels, of the one paper that the outline `ring` lies on: the
    /// cells inside the outline that are the colour of its rim's paper, in some light, and
    /// every region they belong to. Nil when there is no such paper of a page's size (or it
    /// is most of the picture: the table, not a sheet).
    func paperHull(about ring: [Vec2]) -> [Vec2]? {
        let mm = pixelsPerMM
        let within = cells(inside: ring, margin: rimBand.lowerBound * mm).filter { seen[$0] }
        // The paper's colour is read in a band along the inside of the rim, where a page has its margins.
        let deep = Set(cells(inside: ring, margin: rimBand.upperBound * mm))
        let band = within.filter { !deep.contains($0) }
        guard band.count >= 8 else { return nil }
        let r = band.map { colour[$0 * 3] }.sorted(), g = band.map { colour[$0 * 3 + 1] }.sorted(), b = band.map { colour[$0 * 3 + 2] }.sorted()
        // Its middle colour, rounded, so that outlines of one sheet share one colour and its regions are joined once.
        let step = Float(paperColourStep)
        let paper = ((r[r.count / 2] / step).rounded() * step, (g[g.count / 2] / step).rounded() * step, (b[b.count / 2] / step).rounded() * step)
        let key = (Int(paper.0) << 20) | (Int(paper.1) << 10) | Int(paper.2)
        if joined[key] == nil { joined[key] = join(paper: paper) }
        guard let all = joined[key] else { return nil }
        var mine = [Bool](repeating: false, count: all.rows.count)
        var ids: [Int] = []
        for k in within {
            let id = Int(all.region[k])
            if id >= 0, !mine[id] { mine[id] = true; ids.append(id) }
        }
        let count = ids.reduce(0) { $0 + Int(all.sizes[$1]) }
        let side = Double(count).squareRoot() * Double(cell) / mm
        guard side >= regionLeastSideMM, Double(count) <= regionMostOfThePictureShare * Double(seenCount) else { return nil }
        // The ends of each row of the region are all its hull can touch.
        var first = [Int32](repeating: Int32.max, count: ny), last = [Int32](repeating: -1, count: ny)
        for id in ids {
            for row in all.rows[id] {
                let j = Int(row.j)
                first[j] = min(first[j], row.first); last[j] = max(last[j], row.last)
            }
        }
        let c = Double(cell)
        var points: [Vec2] = []
        for j in 0..<ny where last[j] >= 0 {
            points.append(Vec2((Double(first[j]) + 0.5) * c, (Double(j) + 0.5) * c))
            if last[j] > first[j] { points.append(Vec2((Double(last[j]) + 0.5) * c, (Double(j) + 0.5) * c)) }
        }
        let hull = convexHull(points)
        return hull.count >= 3 ? hull : nil
    }
}

/// The convex hull of `points`, going round (Andrew's chain).
func convexHull(_ points: [Vec2]) -> [Vec2] {
    let p = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
    guard p.count >= 3 else { return p }
    func cross(_ o: Vec2, _ a: Vec2, _ b: Vec2) -> Double { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
    var hull: [Vec2] = []
    for q in p {
        while hull.count >= 2, cross(hull[hull.count - 2], hull[hull.count - 1], q) <= 0 { hull.removeLast() }
        hull.append(q)
    }
    let lower = hull.count + 1
    for q in p.reversed().dropFirst() {
        while hull.count >= lower, cross(hull[hull.count - 2], hull[hull.count - 1], q) <= 0 { hull.removeLast() }
        hull.append(q)
    }
    hull.removeLast()
    return hull
}

/// The four corners of a convex outline: its corners are taken away one at a time, each
/// time the one that takes the least area with it, until four are left. Nil for fewer than four.
func fourCorners(of hull: [Vec2]) -> [Vec2]? {
    var ring = hull
    guard ring.count >= 4 else { return nil }
    func lost(_ i: Int) -> Double {
        let a = ring[(i + ring.count - 1) % ring.count], b = ring[i], c = ring[(i + 1) % ring.count]
        return abs((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 2
    }
    while ring.count > 4 {
        var least = 0
        var area = Double.infinity
        for i in ring.indices { let v = lost(i); if v < area { area = v; least = i } }
        ring.remove(at: least)
    }
    return ring
}

extension OutlinePool {
    /// The name of the proposer below.
    static let paperRegionProposer = "paper-region"

    /// Adds, as candidates, the four corners of the paper that each of the pool's best outlines lies on.
    mutating func proposeRegions(scene: OutlineScene) {
        guard let grid = scene.regions, !candidates.isEmpty else { return }
        let scores = candidates.map { $0.evidence.score }
        let order = candidates.indices.sorted { scores[$0] > scores[$1] }
        var seeds: [(ring: [Vec2], proposer: String)] = []
        for i in order {
            let ring = candidates[i].ring
            if seeds.allSatisfy({ outlineOverlap($0.ring, ring) < OutlinePool.sameOutlineOverlap }) { seeds.append((ring, candidates[i].proposer)) }
            if seeds.count == regionSeedCount { break }
        }
        var made: [[Vec2]] = []
        for seed in seeds {
            guard let hull = grid.paperHull(about: seed.ring), let ring = fourCorners(of: hull),
                  made.allSatisfy({ outlineOverlap($0, ring) < sameRegionOverlap }) else { continue }
            made.append(ring)
            var candidate = OutlineCandidate(proposer: OutlinePool.paperRegionProposer, ring: ring, evidence: scene.evidence(ring: ring))
            candidate.madeFrom = seed.proposer
            candidates.append(candidate)
        }
    }
}
