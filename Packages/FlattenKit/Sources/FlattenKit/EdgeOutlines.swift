import Foundation

// The straight-edge proposer: a source of outlines for the judge beside the page search's own
// (`findPageOutline`, the switch `pool-edges`). Its one source of evidence is the photo's edges. It reads the
// edge pixels of the picture once, finds the directions they run in, and for each direction puts up the
// four-sided outlines whose sides are best covered by edge pixels: every direction, always, where the page
// search looks along another direction only when the commonest gives it no page. It ranks by edge cover alone
// and chooses nothing: the judge (OutlineJudge.swift) weighs every outline it puts up beside the others.
// The sensing is the page search's own: `readEdges` is the one reading of the picture's edges, made once for a
// search, and the page search, its looks along other directions, this proposer and the judge's scene all use it.
//
// A side follows the edge pixels a little to either side of its line (a folded page's sides are not quite
// straight in the picture), and is then laid along the pixels it followed.

/// How many outlines the proposer puts up along one direction, best covered first, each really different from
/// the others (a corner `distinctMM` or more away), and how many small sheets' outlines beside them.
private let mostOutlines = 300
private let mostSmallOutlines = 80
private let distinctMM = 3.0
/// A corner may be this far from square, degrees.
private let mostOffSquareDeg = 9.0

private struct LineCandidate {
    var family: Int
    var nx: Double, ny: Double
    var rho: Double
    var votes: Float
    var tMin = 0
    /// Offset of the traced path from the line at each step along it, pixels.
    var offset: [Int8] = []
    /// Number of covered steps before each step (one longer than `offset`): along the
    /// traced path, and along the straight line itself.
    var cum: [Int32] = []
    var cumStraight: [Int32] = []

    func point(t: Double, offset o: Double = 0) -> Vec2 {
        Vec2((rho + o) * nx - t * ny, (rho + o) * ny + t * nx)
    }
}

@inline(__always) private func angleDiff180(_ a: Double, _ b: Double) -> Double {
    var d = (a - b).truncatingRemainder(dividingBy: Double.pi)
    if d > Double.pi / 2 { d -= Double.pi } else if d <= -Double.pi / 2 { d += Double.pi }
    return d
}

/// The picture's edges, read once: what every direction's search and the judge's scene look at.
struct EdgePicture {
    var scene: OutlineScene
    var edges: [(x: Int, y: Int, a: Double)]
    /// The directions the edges run in (radians, modulo a quarter turn), the commonest first, three others at most.
    var directions: [Double]
    /// What was read, for the log.
    var note: String
}

/// Reads the edges of the rectified photo. Nil, with the reason in `log`, when there is too little to look at.
func readEdges(rect: RectifiedPhoto, heights: HeightMap?, log: inout [String]) -> EdgePicture? {
    let w = rect.width, h = rect.height, n = w * h
    let scale = rect.pixelsPerMeter / 1000        // pixels per millimetre
    let centre = rect.pixel(Vec2(0, 0))
    let cx = centre.x, cy = centre.y

    // Usable pixels: valid, and not next to the rim of the photo.
    var ok = rect.valid
    for _ in 0..<2 {
        var next = ok
        for y in 0..<h {
            for x in 0..<w where ok[y * w + x] {
                if x == 0 || y == 0 || x == w - 1 || y == h - 1
                    || !ok[y * w + x - 1] || !ok[y * w + x + 1] || !ok[(y - 1) * w + x] || !ok[(y + 1) * w + x] {
                    next[y * w + x] = false
                }
            }
        }
        ok = next
    }

    // Blur a little (3×3), then colour gradients (Sobel on each channel, joined as the
    // largest eigenvector of their structure tensor: Di Zenzo).
    // Each pixel of both passes is worked out alone: the rows run in bands at once.
    var blur = [Float](repeating: 0, count: n * 3)
    if h > 2 {
        rect.rgb.withUnsafeBufferPointer { src in
            blur.withUnsafeMutableBufferPointer { dst in
                concurrentBands(h - 2, minBand: 8) { band in
                    for y in (band.lowerBound + 1)..<(band.upperBound + 1) {
                        for x in 1..<(w - 1) {
                            let i = (y * w + x) * 3
                            for c in 0..<3 {
                                let up = i - w * 3 + c, here = i + c, down = i + w * 3 + c
                                let a: Float = src[up - 3] + src[up + 3] + src[down - 3] + src[down + 3]
                                let b: Float = src[up] + src[down] + src[here - 3] + src[here + 3]
                                dst[here] = (a + 2 * b + 4 * src[here]) / 16
                            }
                        }
                    }
                }
            }
        }
    }
    var mag = [Float](repeating: 0, count: n)
    var ang = [Float](repeating: 0, count: n)
    if h > 4 {
        blur.withUnsafeBufferPointer { b in
            ok.withUnsafeBufferPointer { ok in
                mag.withUnsafeMutableBufferPointer { mag in
                    ang.withUnsafeMutableBufferPointer { ang in
                        concurrentBands(h - 4, minBand: 8) { band in
                            for y in (band.lowerBound + 2)..<(band.upperBound + 2) {
                                for x in 2..<(w - 2) where ok[y * w + x] {
                                    let i = (y * w + x) * 3
                                    var gxx: Float = 0, gyy: Float = 0, gxy: Float = 0
                                    for c in 0..<3 {
                                        let up = i - w * 3 + c, here = i + c, down = i + w * 3 + c
                                        let tl: Float = b[up - 3], tc: Float = b[up], tr: Float = b[up + 3]
                                        let ml: Float = b[here - 3], mr: Float = b[here + 3]
                                        let bl: Float = b[down - 3], bc: Float = b[down], br: Float = b[down + 3]
                                        let right: Float = tr + 2 * mr + br, left: Float = tl + 2 * ml + bl
                                        let lower: Float = bl + 2 * bc + br, upper: Float = tl + 2 * tc + tr
                                        let gx: Float = (right - left) / 8
                                        let gy: Float = (lower - upper) / 8
                                        gxx += gx * gx; gyy += gy * gy; gxy += gx * gy
                                    }
                                    let d = ((gxx - gyy) * (gxx - gyy) + 4 * gxy * gxy).squareRoot()
                                    mag[y * w + x] = (0.5 * (gxx + gyy + d)).squareRoot()
                                    ang[y * w + x] = 0.5 * Maths.atan2f(2 * gxy, gxx - gyy)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    // Threshold from the picture itself: a multiple of the median gradient.
    var sampleMags: [Float] = []
    var i = 0
    while i < n { if ok[i] { sampleMags.append(mag[i]) }; i += 7 }
    guard sampleMags.count > 200 else { log.append("too little of the photo falls on the plane"); return nil }
    sampleMags.sort()
    let medianMag = sampleMags[sampleMags.count / 2]
    let threshold = max(1.5, 2.0 * medianMag)

    // Edge pixels: gradient above the threshold and largest along its own direction.
    var edgeAngle = [Float](repeating: .nan, count: n)
    var edges: [(x: Int, y: Int, a: Double)] = []
    for y in 2..<(h - 2) {
        for x in 2..<(w - 2) {
            let m = mag[y * w + x]
            guard m >= threshold else { continue }
            let a = ang[y * w + x]
            let dx = Int((Maths.cosf(a)).rounded()), dy = Int((Maths.sinf(a)).rounded())
            guard m >= mag[(y + dy) * w + x + dx], m > mag[(y - dy) * w + x - dx] else { continue }
            edgeAngle[y * w + x] = a
            edges.append((x, y, Double(a)))
        }
    }
    let note = "rectified \(w)x\(h) at \(scale) px/mm; \(edges.count) edge pixels; gradient threshold \(threshold)"
    guard edges.count >= 100 else { log += [note, "hardly any edges in the photo"]; return nil }

    // The page's direction: the commonest edge direction, taken modulo a quarter turn
    // and counted more near the centre.
    let rad = Double.pi / 180
    var hist = [Double](repeating: 0, count: 180)
    let sigma = 100 * scale
    for e in edges {
        let d2 = (Double(e.x) - cx) * (Double(e.x) - cx) + (Double(e.y) - cy) * (Double(e.y) - cy)
        var a = e.a.truncatingRemainder(dividingBy: Double.pi / 2)
        if a < 0 { a += Double.pi / 2 }
        hist[min(179, Int(a / rad * 2))] += Maths.exp(-d2 / (2 * sigma * sigma)) + 0.15
    }
    var bestBin = 0
    var bestVal = -1.0
    for b in 0..<180 {
        var s = 0.0
        for d in -3...3 { s += hist[(b + d + 180) % 180] }
        if s > bestVal { bestVal = s; bestBin = b }
    }
    var num = 0.0, den = 0.0
    for d in -4...4 { let v = hist[(bestBin + d + 180) % 180]; num += v * Double(d); den += v }
    var theta0 = (Double(bestBin) + 0.5 + (den > 0 ? num / den : 0)) / 2 * rad
    if theta0 > Double.pi / 4 { theta0 -= Double.pi / 2 }
    // Other directions the picture's edges run in, most edges first. A small page on a table with a grain, or
    // beside larger things, is not what most of the edges belong to.
    var directions = [theta0]
    do {
        var sums = [Double](repeating: 0, count: 180)
        for b in 0..<180 { for d in -3...3 { sums[b] += hist[(b + d + 180) % 180] } }
        func apart(_ a: Int, _ b: Int) -> Int { let d = abs(a - b) % 180; return min(d, 180 - d) }
        var taken = [bestBin]
        while directions.count < 4 {
            var top = -1.0, at = -1
            for b in 0..<180 where sums[b] > top && taken.allSatisfy({ apart($0, b) >= 20 })
                && sums[b] >= sums[(b + 179) % 180] && sums[b] >= sums[(b + 1) % 180] { top = sums[b]; at = b }
            guard at >= 0, top >= 0.15 * bestVal else { break }
            taken.append(at)
            var n2 = 0.0, d2 = 0.0
            for d in -4...4 { let v = hist[(at + d + 180) % 180]; n2 += v * Double(d); d2 += v }
            var t = (Double(at) + 0.5 + (d2 > 0 ? n2 / d2 : 0)) / 2 * rad
            if t > Double.pi / 4 { t -= Double.pi / 2 }
            directions.append(t)
        }
    }
    var scene = OutlineScene(width: w, height: h, pixelsPerMM: scale, usable: ok, colour: blur,
                             edgeAngle: edgeAngle, heights: heights)
    scene.regions = RegionGrid(scene: scene)
    return EdgePicture(scene: scene, edges: edges, directions: directions, note: note)
}

/// The outlines whose sides run along `theta0` and a quarter turn on from it, best covered by edge pixels first:
/// corners in pixels of the picture, going round. `smallSide` is the shortest side an outline may have, meters;
/// outlines with a side under `PageEdgeLimits.minSide` are the small sheets', and are returned apart.
func edgeOutlines(_ picture: EdgePicture, rect: RectifiedPhoto, direction theta0: Double, smallSide: Double,
                  log: inout [String], debugLines: inout [[(Double, Double, Double, Int, [Int8])]]) -> (full: [[Vec2]], small: [[Vec2]]) {
    let verbose = ProcessInfo.processInfo.environment["FLATSCAN_EDGE_VERBOSE"] != nil
    let w = rect.width, h = rect.height
    let scale = rect.pixelsPerMeter / 1000
    let centre = rect.pixel(Vec2(0, 0))
    let cx = centre.x, cy = centre.y
    let rad = Double.pi / 180
    let edges = picture.edges, edgeAngle = picture.scene.edgeAngle
    // How far a side may wander from its line, pixels; an edge within `wave` of the line is on it (real paper
    // is never quite straight).
    let wave = max(1, Int((2 * scale).rounded()))
    let reach = max(wave, Int((PageEdgeLimits.kinkTolerance * rect.pixelsPerMeter).rounded()))

    // Hough transform, two families of lines: normals near theta0 and a quarter turn on.
    let spread = 8.0, stepDeg = 0.5
    let nAngles = Int(2 * spread / stepDeg) + 1
    let diag = Int((Double(w * w + h * h)).squareRoot().rounded(.up)) + 2
    let nRho = 2 * diag + 1
    var acc = [Float](repeating: 0, count: 2 * nAngles * nRho)
    var cosT = [Double](repeating: 0, count: 2 * nAngles), sinT = cosT
    for f in 0..<2 {
        for j in 0..<nAngles {
            let a = theta0 + Double(f) * Double.pi / 2 + (Double(j) * stepDeg - spread) * rad
            cosT[f * nAngles + j] = Maths.cos(a); sinT[f * nAngles + j] = Maths.sin(a)
        }
    }
    let voteTol = 10.0
    for e in edges {
        let x = Double(e.x) - cx, y = Double(e.y) - cy
        for f in 0..<2 {
            let diff = angleDiff180(e.a, theta0 + Double(f) * Double.pi / 2) / rad
            guard abs(diff) <= spread + voteTol else { continue }
            let j0 = max(0, Int(((diff - voteTol + spread) / stepDeg).rounded(.up)))
            let j1 = min(nAngles - 1, Int(((diff + voteTol + spread) / stepDeg).rounded(.down)))
            guard j0 <= j1 else { continue }
            for j in j0...j1 {
                let q = f * nAngles + j
                let r = Int((x * cosT[q] + y * sinT[q]).rounded()) + diag
                acc[q * nRho + r] += 1
            }
        }
    }
    // Peaks, strongest first; near-duplicates of a stronger line are dropped.
    struct Peak { var v: Float; var q: Int; var r: Int }
    var peaks: [Peak] = []
    let minVotes = Float(max(12, 20 * scale))
    for q in 0..<(2 * nAngles) {
        let base = q * nRho
        for r in 2..<(nRho - 2) {
            let v = acc[base + r - 1] + acc[base + r] + acc[base + r + 1]
            guard v >= minVotes, acc[base + r] >= acc[base + r - 1], acc[base + r] >= acc[base + r + 1] else { continue }
            peaks.append(Peak(v: v, q: q, r: r))
        }
    }
    peaks.sort { $0.v > $1.v }
    let minHalf = 12 * scale
    var groups = [[LineCandidate]](repeating: [], count: 4)
    let span = 60 * scale
    for p in peaks {
        let f = p.q / nAngles
        let rho = Double(p.r - diag)
        guard abs(rho) >= minHalf else { continue }
        let g = f * 2 + (rho > 0 ? 1 : 0)
        guard groups[g].count < PageEdgeLimits.candidatesPerSide else { continue }
        let cand = LineCandidate(family: f, nx: cosT[p.q], ny: sinT[p.q], rho: rho, votes: p.v)
        let a = cand.point(t: -span), b = cand.point(t: span)
        var duplicate = false
        for o in groups[g] {
            if abs(a.x * o.nx + a.y * o.ny - o.rho) < 4.5 && abs(b.x * o.nx + b.y * o.ny - o.rho) < 4.5 { duplicate = true; break }
        }
        if !duplicate { groups[g].append(cand) }
    }
    log.append(String(format: "page direction %.1f°; line candidates %d/%d/%d/%d", theta0 / rad,
                             groups[0].count, groups[1].count, groups[2].count, groups[3].count))
    // Trace each candidate: follow the edge pixels near the line, and note the colours
    // on either side.
    // Real paper is never quite straight: an edge within this of the line is on it.
    func tracePath(_ c: inout LineCandidate) {
        var tMin = Int.max, tMax = Int.min
        for t in -diag...diag {
            let p = c.point(t: Double(t))
            let x = Int((p.x + cx).rounded()), y = Int((p.y + cy).rounded())
            if x >= 2 && y >= 2 && x < w - 2 && y < h - 2 { tMin = min(tMin, t); tMax = max(tMax, t) }
        }
        guard tMin <= tMax else { return }
        let len = tMax - tMin + 1
        let no = 2 * reach + 1
        let lineAngle = Maths.atan2(c.ny, c.nx)
        // hit[t][o]: an edge pixel of the right direction at offset o − reach.
        var hit = [Bool](repeating: false, count: len * (no + 2))
        for ti in 0..<len {
            for oi in 0..<(no + 2) {
                let p = c.point(t: Double(tMin + ti), offset: Double(oi - reach - 1))
                let x = Int((p.x + cx).rounded()), y = Int((p.y + cy).rounded())
                guard x >= 0, y >= 0, x < w, y < h else { continue }
                let a = edgeAngle[y * w + x]
                if !a.isNaN && abs(angleDiff180(Double(a), lineAngle)) < 0.35 { hit[ti * (no + 2) + oi] = true }
            }
        }
        @inline(__always) func covered(_ ti: Int, _ oi: Int) -> Bool {
            let b = ti * (no + 2) + oi
            return hit[b] || hit[b + 1] || hit[b + 2]
        }
        // Blocks of a few steps share one offset; the offset may change by one pixel
        // from block to block, at a price. Best path by dynamic programming.
        let block = 5
        let nb = (len + block - 1) / block
        var best = [Float](repeating: 0, count: nb * no)
        var from = [Int8](repeating: 0, count: nb * no)
        let shiftCost: Float = 1.5
        for b in 0..<nb {
            for oi in 0..<no {
                var reward: Float = 0
                for ti in (b * block)..<min(len, (b + 1) * block) where covered(ti, oi) { reward += 1 }
                reward -= 0.04 * Float(abs(oi - reach))
                if b > 0 {
                    var top = best[(b - 1) * no + oi]
                    var arg: Int8 = 0
                    if oi > 0, best[(b - 1) * no + oi - 1] - shiftCost > top { top = best[(b - 1) * no + oi - 1] - shiftCost; arg = -1 }
                    if oi < no - 1, best[(b - 1) * no + oi + 1] - shiftCost > top { top = best[(b - 1) * no + oi + 1] - shiftCost; arg = 1 }
                    reward += top
                    from[b * no + oi] = arg
                }
                best[b * no + oi] = reward
            }
        }
        var oi = reach
        var top = -Float.infinity
        for o in 0..<no where best[(nb - 1) * no + o] > top { top = best[(nb - 1) * no + o]; oi = o }
        var blockOffset = [Int](repeating: 0, count: nb)
        var b = nb - 1
        while b >= 0 {
            blockOffset[b] = oi
            oi += Int(from[b * no + oi])
            b -= 1
        }
        c.tMin = tMin
        c.offset = [Int8](repeating: 0, count: len)
        c.cum = [Int32](repeating: 0, count: len + 1)
        c.cumStraight = [Int32](repeating: 0, count: len + 1)
        for ti in 0..<len {
            let o = blockOffset[ti / block]
            c.offset[ti] = Int8(o - reach)
            c.cum[ti + 1] = c.cum[ti] + (covered(ti, o) ? 1 : 0)
            var onLine = false
            for q in max(0, reach - wave)...min(no - 1, reach + wave) where covered(ti, q) { onLine = true; break }
            c.cumStraight[ti + 1] = c.cumStraight[ti] + (onLine ? 1 : 0)
        }
    }
    // Each candidate is traced alone: they run in bands at once.
    for g in 0..<4 {
        groups[g].withUnsafeMutableBufferPointer { cands in
            concurrentBands(cands.count, minBand: 2) { range in
                for q in range { tracePath(&cands[q]) }
            }
        }
    }
    for g in 0..<4 { groups[g].removeAll { $0.offset.isEmpty } }
    // Two candidates that ended up following the same edge pixels are one edge: keep the
    // one that covers more.
    func samePath(_ a: LineCandidate, as b: LineCandidate) -> Bool {
        var on = 0, total = 0
        var ti = 0
        while ti < a.offset.count {
            defer { ti += 6 }
            guard a.cum[ti + 1] > a.cum[ti] else { continue }
            total += 1
            let p = a.point(t: Double(a.tMin + ti), offset: Double(a.offset[ti]))
            let tb = Int((-p.x * b.ny + p.y * b.nx).rounded()) - b.tMin
            guard tb >= 0, tb < b.offset.count else { continue }
            if abs(p.x * b.nx + p.y * b.ny - b.rho - Double(b.offset[tb])) <= 1.6 { on += 1 }
        }
        return total > 0 && Double(on) >= 0.7 * Double(total)
    }
    for g in 0..<4 {
        let byCover = groups[g].sorted { ($0.cumStraight.last ?? 0) > ($1.cumStraight.last ?? 0) }
        var keep: [LineCandidate] = []
        for c in byCover where !keep.contains(where: { samePath(c, as: $0) }) { keep.append(c) }
        groups[g] = keep
    }
    debugLines = groups.map { $0.map { ($0.nx, $0.ny, $0.rho, $0.tMin, $0.offset) } }
    if verbose {
        for g in 0..<4 {
            log.append("  DBG group \(g): " + groups[g].map { String(format: "%.0f(%d/%d)", $0.rho, $0.cumStraight.last ?? 0, $0.offset.count) }.joined(separator: " "))
        }
    }
    guard groups.allSatisfy({ !$0.isEmpty }) else {
        log.append("no line on at least one side of the centre")
        return ([], [])
    }

    // Every choice of one line per side.
    func intersect(_ a: LineCandidate, _ b: LineCandidate) -> Vec2? {
        let det = a.nx * b.ny - a.ny * b.nx
        guard abs(det) > 0.2 else { return nil }
        return Vec2((a.rho * b.ny - b.rho * a.ny) / det, (b.rho * a.nx - a.rho * b.nx) / det)
    }
    @inline(__always) func along(_ l: LineCandidate, _ p: Vec2) -> Double { -p.x * l.ny + p.y * l.nx }
    let cornerSkip = Int((4 * scale).rounded())
    let kinkWeight = 0.85
    /// Share of the side between t0 and t1 on line `l` that has edge pixels.
    func coverage(_ l: LineCandidate, _ ta: Double, _ tb: Double) -> Double {
        let lo = Int(min(ta, tb).rounded()) + cornerSkip, hi = Int(max(ta, tb).rounded()) - cornerSkip
        guard hi > lo else { return 0 }
        let a = max(lo, l.tMin) - l.tMin, b = min(hi, l.tMin + l.offset.count - 1) - l.tMin
        guard b > a else { return 0 }
        // A straight side counts in full. A side that has to be followed round kinks (a
        // folded page) counts for less, so that a flat page gets straight sides.
        let straight = Double(l.cumStraight[b + 1] - l.cumStraight[a]), path = Double(l.cum[b + 1] - l.cum[a])
        return max(straight, kinkWeight * path) / Double(hi - lo + 1)
    }
    let fullPx = PageEdgeLimits.minSide * rect.pixelsPerMeter, maxPx = PageEdgeLimits.maxSide * rect.pixelsPerMeter
    let minPx = min(PageEdgeLimits.minSide, smallSide) * rect.pixelsPerMeter
    // The four coverages are kept as plain numbers, so that a quad holds nothing on
    // the heap: there may be hundreds of thousands of them to sort.
    struct Quad {
        var a0: Int; var a1: Int; var b0: Int; var b1: Int; var quick: Double
        var c0: Double, c1: Double, c2: Double, c3: Double
        /// A side shorter than `minSide`: a small sheet's outline.
        var small = false
        var cov: [Double] { [c0, c1, c2, c3] }
    }
    var quads: [Quad] = []
    let A0 = groups[0], A1 = groups[1], B0 = groups[2], B1 = groups[3]
    // Corner tables: every family-0 line against every family-1 line.
    func corners(_ a: [LineCandidate], _ b: [LineCandidate]) -> [Vec2?] {
        var out: [Vec2?] = []
        for la in a { for lb in b { out.append(intersect(la, lb)) } }
        return out
    }
    let c00 = corners(A0, B0), c10 = corners(A1, B0), c01 = corners(A0, B1), c11 = corners(A1, B1)
    // Each pair of family-0 lines is worked out alone, so the pairs run in bands at
    // once; their quads are joined in the pairs' order, the order of the loops as before.
    let pairs = A0.count * A1.count
    var quadsOfPair = [[Quad]](repeating: [], count: pairs)
    quadsOfPair.withUnsafeMutableBufferPointer { out in
        concurrentBands(pairs, minBand: 4) { range in
            for pair in range {
                let ia0 = pair / A1.count, ia1 = pair % A1.count
                let la0 = A0[ia0], la1 = A1[ia1]
                var found: [Quad] = []
                for ib0 in B0.indices {
                    guard let p00 = c00[ia0 * B0.count + ib0], let p10 = c10[ia1 * B0.count + ib0] else { continue }
                    let lb0 = B0[ib0]
                    let lenB0 = abs(along(lb0, p10) - along(lb0, p00))
                    guard lenB0 >= minPx, lenB0 <= maxPx else { continue }
                    let covB0 = coverage(lb0, along(lb0, p00), along(lb0, p10))
                    for ib1 in B1.indices {
                        guard let p01 = c01[ia0 * B1.count + ib1], let p11 = c11[ia1 * B1.count + ib1] else { continue }
                        let lb1 = B1[ib1]
                        let lenA0 = abs(along(la0, p01) - along(la0, p00))
                        let lenA1 = abs(along(la1, p11) - along(la1, p10))
                        let lenB1 = abs(along(lb1, p11) - along(lb1, p01))
                        guard lenA0 >= minPx, lenA0 <= maxPx, lenA1 >= minPx, lenA1 <= maxPx,
                              lenB1 >= minPx, lenB1 <= maxPx else { continue }
                        let cov0 = coverage(la0, along(la0, p00), along(la0, p01))
                        let cov1 = coverage(la1, along(la1, p10), along(la1, p11))
                        let cov3 = coverage(lb1, along(lb1, p01), along(lb1, p11))
                        // (The least of the four as Array.min() finds it: none is NaN.)
                        var least = cov0
                        if cov1 < least { least = cov1 }
                        if covB0 < least { least = covB0 }
                        if cov3 < least { least = cov3 }
                        let quick = 0.5 * (cov0 + cov1 + covB0 + cov3) / 4 + 0.5 * least
                        guard quick > 0.25 else { continue }
                        let small = lenB0 < fullPx || lenA0 < fullPx || lenA1 < fullPx || lenB1 < fullPx
                        found.append(Quad(a0: ia0, a1: ia1, b0: ib0, b1: ib1, quick: quick,
                                          c0: cov0, c1: cov1, c2: covB0, c3: cov3, small: small))
                    }
                }
                out[pair] = found
            }
        }
    }
    for q in quadsOfPair { quads.append(contentsOf: q) }
    guard !quads.isEmpty else { log.append("no four lines make a page-sized outline"); return ([], []) }
    // The 3000 best, best first, as a stable sort of them all would leave them: the
    // 3000th best value is found first, and only the quads above it (and as many of
    // those equal to it as are needed, the earliest first) are sorted.
    func best(_ quads: [Quad], keep: Int) -> [Quad] {
        var quads = quads
        if quads.count > keep {
            var values = quads.map(\.quick)
            values.sort(by: >)
            let cut = values[keep - 1]
            var equalLeft = keep - values.prefix(keep).filter { $0 > cut }.count
            var kept: [Quad] = []
            kept.reserveCapacity(keep)
            for q in quads {
                if q.quick > cut {
                    kept.append(q)
                } else if q.quick == cut && equalLeft > 0 {
                    kept.append(q); equalLeft -= 1
                }
            }
            quads = kept
        }
        quads.sort { $0.quick > $1.quick }
        return quads
    }
    // Small sheets' outlines are many (every box of print is one): the best of them
    // are kept beside the others, not in place of any.
    quads = best(quads.filter { !$0.small }, keep: 3000) + best(quads.filter { $0.small }, keep: 1500)
    guard !quads.isEmpty else { log.append("no four lines make a page-sized outline"); return ([], []) }


    // Each outline's sides are laid along the edge pixels they followed, and the corners taken again.
    func outline(_ q: Quad) -> [Vec2]? {
        var lines = [A0[q.a0], A1[q.a1], B0[q.b0], B1[q.b1]]
        guard let c00 = intersect(lines[0], lines[2]), let c10 = intersect(lines[1], lines[2]),
              let c11 = intersect(lines[1], lines[3]), let c01 = intersect(lines[0], lines[3]) else { return nil }
        let ends: [(Vec2, Vec2)] = [(c00, c01), (c10, c11), (c00, c10), (c01, c11)]
        for s in 0..<4 {
            let l = lines[s]
            let ta = along(l, ends[s].0), tb = along(l, ends[s].1)
            var pts: [Vec2] = []
            var t = Int(min(ta, tb).rounded()) + cornerSkip
            while t <= Int(max(ta, tb).rounded()) - cornerSkip {
                let ti = t - l.tMin
                if ti >= 0, ti < l.offset.count, l.cum[ti + 1] > l.cum[ti] {
                    pts.append(l.point(t: Double(t), offset: Double(l.offset[ti])))
                }
                t += 1
            }
            guard pts.count >= 20 else { continue }
            // Mostly on the line already? Then the rest are other things the path strayed to. Only a kinked
            // side uses every point.
            let nearBy: Double = Double(wave) + 0.5
            let near = pts.filter { (p: Vec2) -> Bool in abs(p.x * l.nx + p.y * l.ny - l.rho) <= nearBy }
            if Double(near.count) >= 0.6 * Double(pts.count) { pts = near }
            var mx = 0.0, my = 0.0
            for p in pts { mx += p.x; my += p.y }
            mx /= Double(pts.count); my /= Double(pts.count)
            var sxx = 0.0, sxy = 0.0, syy = 0.0
            for p in pts { sxx += (p.x - mx) * (p.x - mx); sxy += (p.x - mx) * (p.y - my); syy += (p.y - my) * (p.y - my) }
            let dirAngle = 0.5 * Maths.atan2(2 * sxy, sxx - syy)
            var nx = -Maths.sin(dirAngle), ny = Maths.cos(dirAngle)
            if nx * l.nx + ny * l.ny < 0 { nx = -nx; ny = -ny }
            guard nx * l.nx + ny * l.ny > 0.97 else { continue }
            lines[s].nx = nx; lines[s].ny = ny; lines[s].rho = mx * nx + my * ny
        }
        guard let p00 = intersect(lines[0], lines[2]), let p10 = intersect(lines[1], lines[2]),
              let p11 = intersect(lines[1], lines[3]), let p01 = intersect(lines[0], lines[3]) else { return nil }
        let ring = [p00, p10, p11, p01]
        // Square enough, and round the middle of the view.
        var inside = true
        for i in 0..<4 {
            let a = ring[i], b = ring[(i + 1) % 4], c = ring[(i + 2) % 4]
            let ux: Double = b.x - a.x, uy: Double = b.y - a.y
            let vx: Double = c.x - b.x, vy: Double = c.y - b.y
            let lu: Double = (ux * ux + uy * uy).squareRoot()
            let lv: Double = (vx * vx + vy * vy).squareRoot()
            guard lu > 1, lv > 1 else { return nil }
            let cosine: Double = (ux * vx + uy * vy) / (lu * lv)
            let off: Double = abs(Maths.asin(max(-1.0, min(1.0, cosine)))) / rad
            guard off <= mostOffSquareDeg else { return nil }
            let toMiddle: Double = uy * a.x - ux * a.y
            let turn: Double = ux * vy - uy * vx
            if toMiddle * turn < 0 { inside = false }
        }
        guard inside else { return nil }
        return ring.map { Vec2($0.x + cx, $0.y + cy) }
    }
    func distinct(_ quads: [Quad], most: Int) -> [[Vec2]] {
        var rings: [[Vec2]] = []
        let apart = distinctMM * scale
        for q in quads {
            guard let r = outline(q) else { continue }
            let isNew = rings.allSatisfy { o in (0..<4).contains { abs(o[$0].x - r[$0].x) + abs(o[$0].y - r[$0].y) > apart } }
            if isNew { rings.append(r) }
            if rings.count == most { break }
        }
        return rings
    }
    let full = distinct(best(quads.filter { !$0.small }, keep: 3000), most: mostOutlines)
    let small = distinct(best(quads.filter { $0.small }, keep: 1500), most: mostSmallOutlines)
    log.append(String(format: "  along %.1f°: %d outlines from the edges, %d of small sheets", theta0 / rad, full.count, small.count))
    return (full, small)
}
