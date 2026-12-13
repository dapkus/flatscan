import Foundation

// One flexible model of the sheet, as a fine pass. A prototype, off by default.
//
// The quick pass (outline, flat panels or a smooth curve) models a page that bends one
// way only. This pass lays a net over the paper: a node every few millimetres, each with
// a fixed place on the flat sheet and a free place in space.
//
//   · Paper does not stretch: every string of the net (the sides and both diagonals of
//     each square) keeps its length.
//   · Paper resists bending a little: second differences are held small, with a loss
//     that lets a sharp crease through wherever the depth asks for one.
//   · The depth readings pull each part of the net onto the measured surface, along the
//     surface's normal.
//   · The net starts as the quick pass's surface and reaches some way beyond its
//     outline. Depth readings out there that the photo shows as paper, and that join on
//     to the page without a jump in depth, are taken in: a curled edge that the outline
//     stopped short of is pulled in with the rest.
//   · When the net has settled, the paper's four sides are looked for again in the flat
//     picture it gives, where a lifted edge now lies where it belongs.
//
// Laying the net flat is then nothing: each node already knows where it is on the sheet.
// The photo is painted on through the nodes' places in space.
//
// What it does not do: it has no term for straight print (lines and rules), and the
// photo tells paper from table by colour alone, so on a table the colour of the paper it
// keeps the quick pass's outline.

public struct SheetMeshOptions {
    /// Distance between nodes, meters.
    public var spacing = 0.006
    /// How far beyond the quick pass's outline the sheet may be found, meters.
    public var growMargin = 0.06
    /// Depth readings this many depth pixels or fewer from the rim of the paper found
    /// beyond the outline are left out: at a lifted edge the sensor mixes paper and table.
    public var rim = 3
    /// Look for paper beyond the outline at all.
    public var grow = true
    /// One depth point's error along the normal, meters. Larger than the scatter of the
    /// stacked points, because their errors are not independent: the sensor's error is
    /// smooth over a centimetre or so, and a net that trusted each point would follow it.
    /// (Tried on real pages: 0.5 mm bent printed lines more than the quick pass does;
    /// 4 mm lost sharp shapes.)
    public var dataSigma = 0.0015
    /// A depth point further off than this pulls with a constant force, not a growing one.
    public var dataHuber = 0.002
    /// How much a string of the net may change length, meters.
    public var stretchSigma = 0.00004
    /// How large a second difference between neighbouring nodes is ordinary, meters.
    public var bendSigma = 0.0005
    /// Second differences beyond this many sigmas cost in proportion, not by the square:
    /// a crease is cheap, a wobble is not.
    public var bendHuber = 1.5
    /// Bending is this much freer (in sigma) at the creases the quick pass found.
    public var creaseFreedom = 8.0
    /// How far a node may sit from where it began, meters: only to hold still what
    /// nothing else holds.
    public var anchorSigma = 0.03
    /// Rounds of "match the depth points to the net, then move the net".
    public var iterations = 40
    /// Steps of the linear solver in each round.
    public var solverSteps = 120
    /// No node moves further than this in one round, meters.
    public var maxStep = 0.004
    /// Each round holds every node to about this far from where it stood, meters, as
    /// strongly as one firm measurement would: nodes that the depth says nothing about
    /// then follow their neighbours instead of running ahead.
    public var roundReach = 0.002
    /// Stop when no node moved more than this, meters.
    public var tolerance = 0.00003
    /// The strings start this many times slacker and tighten round by round: a net
    /// that may stretch a little at first finds its place sooner.
    public var slackAtStart = 1.0
    /// Rounds over which the strings tighten.
    public var tightenRounds = 10
    /// Print each round's progress.
    public var verbose = false
    /// A side of the page moves to where the paper's edge is seen in the flat picture
    /// only when that is at least this far from the quick pass's side, meters.
    public var sideHysteresis = 0.003
    public init() {}
}

/// What the fine pass did, for `flatten.json`.
public struct SheetMeshSummary: Codable, Equatable {
    public var nodes: Int
    public var spacingMM: Double
    public var rounds: Int
    /// Depth points from the stack, and those taken in beyond the outline.
    public var points: Int
    public var grownPoints: Int
    /// RMS distance of the depth points from the net along its normal, before (the quick
    /// pass's surface) and after.
    public var startRmsMM: Double
    public var residualRmsMM: Double
    /// The same for the points beyond the outline alone.
    public var grownStartRmsMM: Double?
    public var grownResidualRmsMM: Double?
    /// Largest change in length of any string of the net, percent.
    public var worstStretchPercent: Double
    /// How far nodes on the page moved from the quick pass's surface: RMS and most.
    public var movedRmsMM: Double
    public var movedMaxMM: Double
    /// How far the picture's content moves for it, in millimetres on the page: where a
    /// node on the page is seen in the photo, before and after.
    public var pictureShiftRmsMM: Double
    public var pictureShiftMaxMM: Double
    /// How far each side of the page moved outward (inward when negative), mm, in the
    /// order low s′, high s′, low t′, high t′. Zero for a side left as it was.
    public var sidesMovedMM: [Double]
    public var seconds: Double
}

/// The net: nodes on a square grid in the flat sheet's turned coordinates
/// (s′ = s·cos + t·sin, t′ = −s·sin + t·cos, as in `FlattenLayout.rotation`).
public struct SheetMesh: Equatable {
    public var s0: Double
    public var t0: Double
    public var spacing: Double
    public var nx: Int
    public var ny: Int
    public var rotation: Double
    /// World positions, row by row: node (i, j) is at `nodes[j * nx + i]`.
    public var nodes: [Vec3]
    private var cr: Double
    private var sr: Double

    public init(s0: Double, t0: Double, spacing: Double, nx: Int, ny: Int, rotation: Double, nodes: [Vec3]) {
        precondition(nx >= 2 && ny >= 2 && nodes.count == nx * ny)
        self.s0 = s0; self.t0 = t0; self.spacing = spacing; self.nx = nx; self.ny = ny
        self.rotation = rotation; self.nodes = nodes
        cr = cos(rotation); sr = sin(rotation)
    }

    /// The surface at turned flat coordinates. Beyond the net it carries on straight.
    @inline(__always)
    public func pointTurned(_ sp: Double, _ tp: Double) -> Vec3 {
        let fx = (sp - s0) / spacing, fy = (tp - t0) / spacing
        let i = max(0, min(nx - 2, Int(fx.rounded(.down)))), j = max(0, min(ny - 2, Int(fy.rounded(.down))))
        let a = fx - Double(i), b = fy - Double(j)
        return nodes.withUnsafeBufferPointer { p -> Vec3 in
            let k = j * nx + i
            let p00 = p[k], p10 = p[k + 1], p01 = p[k + nx], p11 = p[k + nx + 1]
            let w00 = (1 - a) * (1 - b), w10 = a * (1 - b), w01 = (1 - a) * b, w11 = a * b
            return Vec3(w00 * p00.x + w10 * p10.x + w01 * p01.x + w11 * p11.x,
                        w00 * p00.y + w10 * p10.y + w01 * p01.y + w11 * p11.y,
                        w00 * p00.z + w10 * p10.z + w01 * p01.z + w11 * p11.z)
        }
    }

    /// The surface at the flat sheet's own coordinates (s, t), as `FoldModel.surfacePoint`.
    @inline(__always)
    public func point(s: Double, t: Double) -> Vec3 {
        pointTurned(s * cr + t * sr, -s * sr + t * cr)
    }

    public func turned(_ s: Double, _ t: Double) -> (sp: Double, tp: Double) { (s * cr + t * sr, -s * sr + t * cr) }
    public func unturned(_ sp: Double, _ tp: Double) -> (s: Double, t: Double) { (sp * cr - tp * sr, sp * sr + tp * cr) }

    /// The quick pass's surface sampled on a grid that covers `bounds` (turned
    /// coordinates) and `margin` more on every side.
    public init(model: FoldModel, bounds: FlatBounds, rotation: Double, spacing h: Double, margin: Double) {
        let s0 = bounds.sMin - margin, t0 = bounds.tMin - margin
        let nx = max(2, Int(((bounds.length + 2 * margin) / h).rounded(.up)) + 1)
        let ny = max(2, Int(((bounds.width + 2 * margin) / h).rounded(.up)) + 1)
        let c = cos(rotation), sn = sin(rotation)
        var nodes: [Vec3] = []
        nodes.reserveCapacity(nx * ny)
        for j in 0..<ny {
            for i in 0..<nx {
                let sp = s0 + Double(i) * h, tp = t0 + Double(j) * h
                nodes.append(model.surfacePoint(s: sp * c - tp * sn, t: sp * sn + tp * c))
            }
        }
        self.init(s0: s0, t0: t0, spacing: h, nx: nx, ny: ny, rotation: rotation, nodes: nodes)
    }
}

// MARK: - Least squares

/// Rows of a sparse least-squares problem: minimise |J·x + r|² + damping·|x|².
struct SparseRows {
    var rowStart: [Int32] = [0]
    var col: [Int32] = []
    var val: [Double] = []
    var rhs: [Double] = []

    mutating func reserve(rows: Int, entries: Int) {
        rowStart.reserveCapacity(rows + 1); rhs.reserveCapacity(rows)
        col.reserveCapacity(entries); val.reserveCapacity(entries)
    }
    @inline(__always) mutating func put(_ c: Int, _ v: Double) { col.append(Int32(c)); val.append(v) }
    @inline(__always) mutating func end(_ r: Double) { rhs.append(r); rowStart.append(Int32(col.count)) }
    var rows: Int { rhs.count }

    /// Conjugate gradients on the normal equations, with the diagonal as preconditioner.
    func solve(unknowns n: Int, damping: Double, steps: Int, tolerance: Double = 1e-6) -> [Double] {
        let m = rows
        var x = [Double](repeating: 0, count: n)
        guard m > 0, n > 0 else { return x }
        var diag = [Double](repeating: damping, count: n)
        var g = [Double](repeating: 0, count: n)          // −Jᵀr − (JᵀJ + λ)x: the residual of the normal equations
        rowStart.withUnsafeBufferPointer { rs in
            col.withUnsafeBufferPointer { cc in
                val.withUnsafeBufferPointer { vv in
                    for i in 0..<m {
                        let r = rhs[i]
                        for e in Int(rs[i])..<Int(rs[i + 1]) {
                            let c = Int(cc[e]), v = vv[e]
                            diag[c] += v * v
                            g[c] -= v * r
                        }
                    }
                }
            }
        }
        var z = [Double](repeating: 0, count: n)
        var p = [Double](repeating: 0, count: n)
        var ap = [Double](repeating: 0, count: n)
        var jp = [Double](repeating: 0, count: m)
        var gz = 0.0
        for c in 0..<n { z[c] = g[c] / diag[c]; p[c] = z[c]; gz += g[c] * z[c] }
        let start = gz
        guard start > 0 else { return x }
        for _ in 0..<steps {
            // ap = (JᵀJ + λ)·p
            rowStart.withUnsafeBufferPointer { rs in
                col.withUnsafeBufferPointer { cc in
                    val.withUnsafeBufferPointer { vv in
                        p.withUnsafeBufferPointer { pp in
                            jp.withUnsafeMutableBufferPointer { out in
                                for i in 0..<m {
                                    var acc = 0.0
                                    for e in Int(rs[i])..<Int(rs[i + 1]) { acc += vv[e] * pp[Int(cc[e])] }
                                    out[i] = acc
                                }
                            }
                            ap.withUnsafeMutableBufferPointer { out in
                                for c in 0..<n { out[c] = damping * pp[c] }
                                jp.withUnsafeBufferPointer { jj in
                                    for i in 0..<m {
                                        let a = jj[i]
                                        if a == 0 { continue }
                                        for e in Int(rs[i])..<Int(rs[i + 1]) { out[Int(cc[e])] += vv[e] * a }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            var pap = 0.0
            for c in 0..<n { pap += p[c] * ap[c] }
            guard pap > 0 else { break }
            let alpha = gz / pap
            var next = 0.0
            for c in 0..<n {
                x[c] += alpha * p[c]
                g[c] -= alpha * ap[c]
                z[c] = g[c] / diag[c]
                next += g[c] * z[c]
            }
            if next <= tolerance * tolerance * start { break }
            let beta = next / gz
            gz = next
            for c in 0..<n { p[c] = z[c] + beta * p[c] }
        }
        return x
    }
}

// MARK: - Settling the net on the depth points

/// One depth point and where on the net it belongs.
struct MeshDatum {
    var p: Vec3
    /// Relative weight (1 for an ordinary stacked point).
    var w: Double
    /// Its place on the flat sheet, turned coordinates. Moves as the net settles.
    var sp: Double
    var tp: Double
    /// True for a point taken in beyond the quick pass's outline.
    var grown: Bool
}

struct MeshRelaxReport {
    var rounds = 0
    var startRms = 0.0, endRms = 0.0
    var grownStartRms: Double?, grownEndRms: Double?
    var worstStretch = 0.0
}

/// Moves the nodes of `mesh` to fit `data` while keeping the net's strings their length.
/// `creaseLines` are lines on the flat sheet, in the model's own (s, t), each as a place
/// on s: the creases of the quick pass, across which bending is free.
func relaxSheetMesh(_ mesh: inout SheetMesh, data: inout [MeshDatum], creaseS: [Double],
                    options o: SheetMeshOptions) -> MeshRelaxReport {
    var report = MeshRelaxReport()
    let nx = mesh.nx, ny = mesh.ny, n = nx * ny, h = mesh.spacing
    let start = mesh.nodes
    let wStretchEnd = 1 / o.stretchSigma, wAnchor = 1 / o.anchorSigma
    let cr = cos(mesh.rotation), sr = sin(mesh.rotation)

    // How free each node is to bend: 1, or `creaseFreedom` within a node of a crease.
    var bendScale = [Double](repeating: 1, count: n)
    if !creaseS.isEmpty {
        for j in 0..<ny {
            for i in 0..<nx {
                let sp = mesh.s0 + Double(i) * h, tp = mesh.t0 + Double(j) * h
                let s = sp * cr - tp * sr
                for c in creaseS where abs(s - c) <= 1.0 * h { bendScale[j * nx + i] = o.creaseFreedom }
            }
        }
    }

    // The strings: right, down, and the two diagonals of each square.
    var strings: [(a: Int32, b: Int32, rest: Double)] = []
    strings.reserveCapacity(4 * n)
    for j in 0..<ny {
        for i in 0..<nx {
            let k = j * nx + i
            if i + 1 < nx { strings.append((Int32(k), Int32(k + 1), h)) }
            if j + 1 < ny { strings.append((Int32(k), Int32(k + nx), h)) }
            if i + 1 < nx, j + 1 < ny {
                strings.append((Int32(k), Int32(k + nx + 1), h * 2.0.squareRoot()))
                strings.append((Int32(k + 1), Int32(k + nx), h * 2.0.squareRoot()))
            }
        }
    }

    /// Where each datum sits on the net now: its square, its weights, the normal there,
    /// and its distance along that normal. Also slides the datum to the nearest place.
    struct Foot { var k: Int; var a: Double; var b: Double; var normal: Vec3; var e: Double }
    func feet(_ nodes: [Vec3], slide: Bool) -> [Foot] {
        var out: [Foot] = []
        out.reserveCapacity(data.count)
        let sMax = mesh.s0 + Double(nx - 1) * h, tMax = mesh.t0 + Double(ny - 1) * h
        for q in data.indices {
            var sp = data[q].sp, tp = data[q].tp
            var foot = Foot(k: 0, a: 0, b: 0, normal: Vec3(0, 0, 1), e: 0)
            for pass in 0..<(slide ? 3 : 1) {
                let fx = (sp - mesh.s0) / h, fy = (tp - mesh.t0) / h
                let i = max(0, min(nx - 2, Int(fx.rounded(.down)))), j = max(0, min(ny - 2, Int(fy.rounded(.down))))
                let a = max(0, min(1, fx - Double(i))), b = max(0, min(1, fy - Double(j)))
                let k = j * nx + i
                let p00 = nodes[k], p10 = nodes[k + 1], p01 = nodes[k + nx], p11 = nodes[k + nx + 1]
                let su = ((p10 - p00) * (1 - b) + (p11 - p01) * b) / h
                let sv = ((p01 - p00) * (1 - a) + (p11 - p10) * a) / h
                let on = p00 * ((1 - a) * (1 - b)) + p10 * (a * (1 - b)) + p01 * ((1 - a) * b) + p11 * (a * b)
                let d = data[q].p - on
                let nrm = su.cross(sv).normalized
                foot = Foot(k: k, a: a, b: b, normal: nrm, e: -d.dot(nrm))
                guard slide, pass < 2 else { break }
                // The nearest point on the surface: one Newton step along its tangents.
                let uu = su.dot(su), uv = su.dot(sv), vv = sv.dot(sv)
                let det = uu * vv - uv * uv
                guard det > 1e-9 else { break }
                let ru = su.dot(d), rv = sv.dot(d)
                var ds = (vv * ru - uv * rv) / det, dt = (uu * rv - uv * ru) / det
                let len = (ds * ds + dt * dt).squareRoot()
                if len > 1.5 * h { ds *= 1.5 * h / len; dt *= 1.5 * h / len }
                if len < 1e-5 { break }
                sp = max(mesh.s0, min(sMax, sp + ds)); tp = max(mesh.t0, min(tMax, tp + dt))
            }
            if slide { data[q].sp = sp; data[q].tp = tp }
            out.append(foot)
        }
        return out
    }
    func rms(_ f: [Foot], grown: Bool?) -> Double? {
        var ss = 0.0, w = 0.0
        for (q, x) in f.enumerated() where grown == nil || data[q].grown == grown! { ss += x.e * x.e; w += 1 }
        return w > 0 ? (ss / w).squareRoot() : nil
    }

    var nodes = mesh.nodes
    var foot = feet(nodes, slide: false)
    report.startRms = rms(foot, grown: nil) ?? 0
    report.grownStartRms = rms(foot, grown: true)

    let wData = 1 / o.dataSigma, wBend = 1 / o.bendSigma
    for round in 0..<o.iterations {
        report.rounds = round + 1
        let slack = pow(max(1, o.slackAtStart), max(0, 1 - Double(round) / Double(max(1, o.tightenRounds))))
        let wStretch = wStretchEnd / slack
        var rows = SparseRows()
        rows.reserve(rows: strings.count + 9 * n + 3 * n + data.count,
                     entries: 6 * strings.count + 30 * n + 3 * n + 12 * data.count)
        // Strings keep their length.
        for st in strings {
            let a = Int(st.a), b = Int(st.b)
            let d = nodes[b] - nodes[a]
            let len = max(1e-9, d.length)
            let u = d / len
            rows.put(3 * a, -wStretch * u.x); rows.put(3 * a + 1, -wStretch * u.y); rows.put(3 * a + 2, -wStretch * u.z)
            rows.put(3 * b, wStretch * u.x); rows.put(3 * b + 1, wStretch * u.y); rows.put(3 * b + 2, wStretch * u.z)
            rows.end(wStretch * (len - st.rest))
        }
        // Bending: second differences along the rows and the columns, and the twist of
        // each square. Each is three rows (x, y, z) sharing one weight.
        func bend(_ idx: [Int], _ coef: [Double], scale: Double) {
            var v = Vec3.zero
            for (k, c) in zip(idx, coef) { v += nodes[k] * c }
            let sigma = scale / wBend
            let size = v.length / sigma
            let w = (size > o.bendHuber ? (o.bendHuber / size).squareRoot() : 1) / sigma
            for axis in 0..<3 {
                for (k, c) in zip(idx, coef) { rows.put(3 * k + axis, w * c) }
                rows.end(w * (axis == 0 ? v.x : (axis == 1 ? v.y : v.z)))
            }
        }
        for j in 0..<ny {
            for i in 0..<nx {
                let k = j * nx + i
                if i > 0, i + 1 < nx { bend([k - 1, k, k + 1], [1, -2, 1], scale: bendScale[k]) }
                if j > 0, j + 1 < ny { bend([k - nx, k, k + nx], [1, -2, 1], scale: bendScale[k]) }
                if i + 1 < nx, j + 1 < ny {
                    bend([k, k + 1, k + nx, k + nx + 1], [1, -1, -1, 1],
                         scale: max(max(bendScale[k], bendScale[k + 1]), max(bendScale[k + nx], bendScale[k + nx + 1])))
                }
            }
        }
        // A weak hold on where each node began.
        for k in 0..<n {
            let d = nodes[k] - start[k]
            rows.put(3 * k, wAnchor); rows.end(wAnchor * d.x)
            rows.put(3 * k + 1, wAnchor); rows.end(wAnchor * d.y)
            rows.put(3 * k + 2, wAnchor); rows.end(wAnchor * d.z)
        }
        // Depth points, along the normal.
        for (q, f) in foot.enumerated() {
            let size = abs(f.e)
            let robust = size > o.dataHuber ? (o.dataHuber / size).squareRoot() : 1
            let w = wData * data[q].w.squareRoot() * robust
            let ws = [(1 - f.a) * (1 - f.b), f.a * (1 - f.b), (1 - f.a) * f.b, f.a * f.b]
            let ks = [f.k, f.k + 1, f.k + nx, f.k + nx + 1]
            for c in 0..<4 {
                rows.put(3 * ks[c], w * ws[c] * f.normal.x)
                rows.put(3 * ks[c] + 1, w * ws[c] * f.normal.y)
                rows.put(3 * ks[c] + 2, w * ws[c] * f.normal.z)
            }
            rows.end(w * f.e)
        }
        let step = rows.solve(unknowns: 3 * n, damping: 1 / (o.roundReach * o.roundReach), steps: o.solverSteps)
        var worst = 0.0, worstAt = 0
        for k in 0..<n {
            let d = (step[3 * k] * step[3 * k] + step[3 * k + 1] * step[3 * k + 1] + step[3 * k + 2] * step[3 * k + 2]).squareRoot()
            if d > worst { worst = d; worstAt = k }
        }
        let scale = worst > o.maxStep ? o.maxStep / worst : 1
        for k in 0..<n {
            nodes[k] = nodes[k] + Vec3(step[3 * k], step[3 * k + 1], step[3 * k + 2]) * scale
        }
        foot = feet(nodes, slide: true)
        if o.verbose {
            var st = 0.0, stAt = 0
            for q in strings {
                let e = abs((nodes[Int(q.b)] - nodes[Int(q.a)]).length / q.rest - 1)
                if e > st { st = e; stAt = Int(q.a) }
            }
            print(String(format: "  mesh round %d: step %.3f mm at node (%d, %d) (limited ×%.2f), data rms %.3f mm, worst stretch %.2f%% at (%d, %d) of %d × %d, slack %.1f",
                         round + 1, worst * 1000, worstAt % nx, worstAt / nx, scale, (rms(foot, grown: nil) ?? 0) * 1000,
                         st * 100, stAt % nx, stAt / nx, nx, ny, slack))
        }
        if worst * scale < o.tolerance && slack <= 1 { break }
    }
    mesh.nodes = nodes
    foot = feet(nodes, slide: false)
    report.endRms = rms(foot, grown: nil) ?? 0
    report.grownEndRms = rms(foot, grown: true)
    for st in strings {
        let len = (nodes[Int(st.b)] - nodes[Int(st.a)]).length
        report.worstStretch = max(report.worstStretch, abs(len / st.rest - 1))
    }
    return report
}

// MARK: - Paper as the photo shows it

/// Tells paper from what it lies on by colour, in a small copy of the photo in which
/// print has been wiped out (each pixel takes the brightest of its neighbourhood).
struct PaperLook {
    var small: RGB8Image
    var factor: Int
    var c1 = 0.0, c2 = 0.0, tol1 = 0.06, tol2 = 0.06, minLum = 0.0
    /// How far the wiping-out of print spreads bright paper over a darker table, meters
    /// on the page: an edge seen in this picture lies that much too far out.
    var spread = 0.0

    @inline(__always)
    static func features(_ c: (Double, Double, Double)) -> (lum: Double, c1: Double, c2: Double) {
        let l = max(1, (c.0 + c.1 + c.2) / 3)
        return (l, (c.0 - c.1) / l, (c.1 - c.2) / l)
    }

    /// `mmPerPixel`: what one photo pixel covers on the page.
    init(still: RGB8Image, mmPerPixel: Double) {
        factor = max(1, Int((1 / max(1e-6, mmPerPixel)).rounded(.down)))
        let shrunk = boxDownsample(still, factor: factor)
        // Brightest of a 5 × 5 neighbourhood (about 5 mm), rows then columns.
        let w = shrunk.width, h = shrunk.height, r = 2
        func lum(_ img: RGB8Image, _ x: Int, _ y: Int) -> Int {
            let i = (y * w + x) * 3
            return Int(img.pixels[i]) + Int(img.pixels[i + 1]) + Int(img.pixels[i + 2])
        }
        var pass = shrunk
        for y in 0..<h {
            for x in 0..<w {
                var bx = x, bl = -1
                for xx in max(0, x - r)...min(w - 1, x + r) { let l = lum(shrunk, xx, y); if l > bl { bl = l; bx = xx } }
                pass.setPixel(x, y, shrunk.pixel(bx, y))
            }
        }
        var out = pass
        for y in 0..<h {
            for x in 0..<w {
                var by = y, bl = -1
                for yy in max(0, y - r)...min(h - 1, y + r) { let l = lum(pass, x, yy); if l > bl { bl = l; by = yy } }
                out.setPixel(x, y, pass.pixel(x, by))
            }
        }
        small = out
        spread = Double(r * factor) * mmPerPixel / 1000
    }

    /// Colour at a pixel of the full photo; nil outside it.
    @inline(__always)
    func colour(_ u: Double, _ v: Double) -> (Double, Double, Double)? {
        let f = Double(factor)
        return small.sample(x: (u - (f - 1) / 2) / f, y: (v - (f - 1) / 2) / f)
    }

    /// Learns the paper's colour from samples known to be on the page.
    mutating func learn(_ samples: [(Double, Double, Double)]) -> Bool {
        guard samples.count >= 50 else { return false }
        let f = samples.map { PaperLook.features($0) }
        func med(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
        c1 = med(f.map { $0.c1 }); c2 = med(f.map { $0.c2 })
        let m1 = med(f.map { abs($0.c1 - c1) }), m2 = med(f.map { abs($0.c2 - c2) })
        tol1 = max(0.06, 5 * 1.48 * m1); tol2 = max(0.06, 5 * 1.48 * m2)
        let lums = f.map { $0.lum }.sorted()
        // Paper in shadow is still paper: allow well under the darkest tenth.
        minLum = 0.45 * lums[lums.count / 10]
        return true
    }

    @inline(__always)
    func isPaper(_ c: (Double, Double, Double)) -> Bool {
        let f = PaperLook.features(c)
        return f.lum >= minLum && abs(f.c1 - c1) <= tol1 && abs(f.c2 - c2) <= tol2
    }
}

/// Signed distance from `p` to the nearest side of a convex four-sided figure, positive inside.
private func insideDistance(_ p: Vec2, quad: [Vec2]) -> Double {
    var area = 0.0
    for i in 0..<4 { let a = quad[i], b = quad[(i + 1) % 4]; area += a.x * b.y - b.x * a.y }
    let sign = area >= 0 ? 1.0 : -1.0
    var best = Double.infinity
    for i in 0..<4 {
        let a = quad[i], b = quad[(i + 1) % 4]
        let dx = b.x - a.x, dy = b.y - a.y
        let len = max(1e-12, (dx * dx + dy * dy).squareRoot())
        best = min(best, sign * (dx * (p.y - a.y) - dy * (p.x - a.x)) / len)
    }
    return best
}

/// Depth readings beyond the outline that are paper in the photo and join on to the
/// page without a jump in depth. World coordinates.
func paperPointsBeyondOutline(model: FoldModel, page: FlatPage, reading: DepthReading, look: PaperLook,
                              intrinsics k: Intrinsics, worldToCamera w2c: Mat4, shrink: Double,
                              options o: SheetMeshOptions, log: inout [String]) -> [Vec3] {
    let w = reading.width, h = reading.height
    let c = cos(page.rotation), sn = sin(page.rotation)
    var world = [Vec3](repeating: .zero, count: w * h)
    // 0: not usable, 1: paper-coloured and within reach, 2: on the page already.
    var kind = [UInt8](repeating: 0, count: w * h)
    let b = page.bounds, g = o.growMargin
    var hSum = 0.0, hSq = 0.0
    for v in 0..<h {
        for u in 0..<w {
            let i = v * w + u
            let d = reading.depth[i]
            guard isValidDepth(d) else { continue }
            let p = reading.cameraToWorld.transformPoint(reading.intrinsics.lift(u: Double(u), v: Double(v), depth: Double(d)))
            world[i] = p
            let f = model.unfold(p)
            let sp = f.s * c + f.t * sn, tp = -f.s * sn + f.t * c
            guard sp > b.sMin - g, sp < b.sMax + g, tp > b.tMin - g, tp < b.tMax + g else { continue }
            if insideDistance(Vec2(f.s, f.t), quad: page.corners) >= shrink, abs(f.height) < 0.02 {
                kind[i] = 2; hSum += f.height; hSq += f.height * f.height
                continue
            }
            guard let uv = k.project(w2c.transformPoint(p)), let col = look.colour(uv.x, uv.y), look.isPaper(col) else { continue }
            kind[i] = 1
        }
    }
    // Spread out from the page through neighbours that are paper and close in space.
    var reached = [Bool](repeating: false, count: w * h)
    var queue: [Int] = []
    for i in 0..<(w * h) where kind[i] == 2 { reached[i] = true; queue.append(i) }
    let seeds = queue.count
    var head = 0
    while head < queue.count {
        let i = queue[head]; head += 1
        let u = i % w, v = i / w
        let reach = 2.5 * Double(reading.depth[i]) / reading.intrinsics.fx + 0.004
        for (du, dv) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            let uu = u + du, vv = v + dv
            guard uu >= 0, vv >= 0, uu < w, vv < h else { continue }
            let j = vv * w + uu
            guard kind[j] == 1, !reached[j], (world[j] - world[i]).length <= reach else { continue }
            reached[j] = true
            queue.append(j)
        }
    }
    // Leave out the rim: a reading at the paper's edge mixes paper and table.
    var keep = reached
    for _ in 0..<max(0, o.rim) {
        var next = keep
        for i in 0..<(w * h) where keep[i] {
            let u = i % w, v = i / w
            for (du, dv) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let uu = u + du, vv = v + dv
                guard uu >= 0, vv >= 0, uu < w, vv < h, keep[vv * w + uu] else { next[i] = false; break }
            }
        }
        keep = next
    }
    var out: [Vec3] = []
    for i in 0..<(w * h) where kind[i] == 1 && keep[i] { out.append(world[i]) }
    if seeds > 0 {
        log.append(String(format: "mesh: this one reading sits %.2f mm (mean) off the quick pass's surface on the page, %.2f mm RMS",
                          hSum / Double(seeds) * 1000, (hSq / Double(seeds)).squareRoot() * 1000))
    }
    log.append("mesh: \(seeds) depth readings on the page; \(out.count) more beyond the outline are paper in the photo and join on")
    return out
}

// MARK: - The paper's sides in the flat picture

/// Looks for the paper's four sides again in the flat sheet the net gives. Returns the
/// page with the sides that moved, and how far each moved outward.
func refitPageSides(mesh: SheetMesh, page: FlatPage, look: PaperLook, intrinsics k: Intrinsics, worldToCamera w2c: Mat4,
                    options o: SheetMeshOptions, log: inout [String]) -> (page: FlatPage, moved: [Double]) {
    let px = 0.001
    let sLo = mesh.s0, tLo = mesh.t0
    let gw = Int((Double(mesh.nx - 1) * mesh.spacing / px).rounded(.down)), gh = Int((Double(mesh.ny - 1) * mesh.spacing / px).rounded(.down))
    guard gw > 20, gh > 20 else { return (page, [0, 0, 0, 0]) }
    // 1: paper, 0: not, 2: outside the photo.
    var mask = [UInt8](repeating: 2, count: gw * gh)
    for y in 0..<gh {
        for x in 0..<gw {
            let p = mesh.pointTurned(sLo + (Double(x) + 0.5) * px, tLo + (Double(y) + 0.5) * px)
            guard let uv = k.project(w2c.transformPoint(p)), let col = look.colour(uv.x, uv.y) else { continue }
            mask[y * gw + x] = look.isPaper(col) ? 1 : 0
        }
    }
    let b = page.bounds
    let quadTurned = page.corners.map { p -> Vec2 in let q = mesh.turned(p.x, p.y); return Vec2(q.sp, q.tp) }
    var mid = Vec2(0, 0)
    for p in quadTurned { mid.x += p.x / 4; mid.y += p.y / 4 }
    // Each side of the quad as a line in turned coordinates: along t′ (an s-side) or along s′.
    struct Side { var alongT: Bool; var outward: Double; var at: Double; var slope: Double; var centre: Double }
    var sides: [Side] = []
    for i in 0..<4 {
        let a = quadTurned[i], c = quadTurned[(i + 1) % 4]
        let alongT = abs(c.y - a.y) > abs(c.x - a.x)
        if alongT {
            let centre = (a.y + c.y) / 2
            let slope = (c.x - a.x) / (c.y - a.y)
            let at = (a.x + c.x) / 2
            sides.append(Side(alongT: true, outward: at < mid.x ? -1 : 1, at: at, slope: slope, centre: centre))
        } else {
            let centre = (a.x + c.x) / 2
            let slope = (c.y - a.y) / (c.x - a.x)
            let at = (a.y + c.y) / 2
            sides.append(Side(alongT: false, outward: at < mid.y ? -1 : 1, at: at, slope: slope, centre: centre))
        }
    }
    func paper(_ sp: Double, _ tp: Double) -> UInt8 {
        let x = Int(((sp - sLo) / px).rounded(.down)), y = Int(((tp - tLo) / px).rounded(.down))
        guard x >= 0, y >= 0, x < gw, y < gh else { return 2 }
        return mask[y * gw + x]
    }
    var moved = [0.0, 0.0, 0.0, 0.0]
    var newSides = sides
    for (si, side) in sides.enumerated() {
        let lo = side.alongT ? b.tMin : b.sMin, hi = side.alongT ? b.tMax : b.sMax
        let span = hi - lo
        var along: [Double] = [], found: [Double] = []
        var stations = 0, open = 0
        var u = lo + 0.08 * span
        while u <= hi - 0.08 * span {
            defer { u += 0.002 }
            stations += 1
            let old = side.at + side.slope * (u - side.centre)
            // Start well inside, on paper; walk outward to the last paper before 3 mm of none.
            var q = old - side.outward * 0.015
            var tries = 0
            func at(_ q: Double) -> UInt8 { side.alongT ? paper(q, u) : paper(u, q) }
            while at(q) != 1 && tries < 12 { q -= side.outward * px; tries += 1 }
            guard at(q) == 1 else { continue }
            var last = q, gap = 0
            var ended = false
            while true {
                q += side.outward * px
                let m = at(q)
                if m == 2 { break }
                if m == 1 { last = q; gap = 0 } else { gap += 1; if gap >= 3 { ended = true; break } }
            }
            guard ended else { open += 1; continue }
            along.append(u)
            found.append(last + side.outward * (0.5 * px - look.spread))
        }
        let name = (side.alongT ? "s′" : "t′") + (side.outward < 0 ? " low" : " high")
        guard stations > 0, found.count >= max(8, stations / 2), open * 5 <= stations * 2 else {
            log.append("mesh: side \(name): the paper's edge was seen at \(found.count) of \(stations) stations (\(open) ran off the net); left as it was")
            continue
        }
        // A line through the stations: median slope of pairs half the side apart, then median offset.
        let half = found.count / 2
        var slopes: [Double] = []
        for i in 0..<(found.count - half) where along[i + half] - along[i] > 1e-6 {
            slopes.append((found[i + half] - found[i]) / (along[i + half] - along[i]))
        }
        slopes.sort()
        let slope = slopes.isEmpty ? side.slope : max(-0.08, min(0.08, slopes[slopes.count / 2]))
        var offs = zip(along, found).map { $1 - slope * ($0 - side.centre) }
        offs.sort()
        let at = offs[offs.count / 2]
        var dev = offs.map { abs($0 - at) }
        dev.sort()
        let mad = dev[dev.count / 2]
        let shiftA = (at + slope * (lo - side.centre)) - (side.at + side.slope * (lo - side.centre))
        let shiftB = (at + slope * (hi - side.centre)) - (side.at + side.slope * (hi - side.centre))
        let out = side.outward * (shiftA + shiftB) / 2
        guard mad <= 0.003 else {
            log.append(String(format: "mesh: side \(name): the edge seen is not straight (scatter %.1f mm); left as it was", mad * 1000))
            continue
        }
        // Only outward: taking table off a page that was cut too wide is the trim's work,
        // and a pale band of print near the edge would pass for the edge here.
        guard out >= o.sideHysteresis else {
            log.append(String(format: "mesh: side \(name): the paper's edge is seen %.1f mm %@ the outline; left as it was",
                              abs(out) * 1000, out >= 0 ? "beyond" : "inside"))
            continue
        }
        newSides[si].at = at; newSides[si].slope = slope
        moved[(side.alongT ? 0 : 2) + (side.outward < 0 ? 0 : 1)] = out
        log.append(String(format: "mesh: side \(name): moved %.1f mm %@ to the paper's edge (seen at %d of %d stations, scatter %.1f mm)",
                          abs(out) * 1000, out >= 0 ? "outward" : "inward", found.count, stations, mad * 1000))
    }
    guard moved.contains(where: { $0 != 0 }) else { return (page, moved) }
    // Corners again: corner i is where sides i − 1 and i meet.
    func meet(_ p: Side, _ q: Side) -> Vec2? {
        // An s-side: s′ = at + slope·(t′ − centre). A t-side: t′ = at + slope·(s′ − centre).
        guard p.alongT != q.alongT else { return nil }
        let s = p.alongT ? p : q, t = p.alongT ? q : p
        // s′ = s.at + s.slope·(t′ − s.centre), t′ = t.at + t.slope·(s′ − t.centre)
        let den = 1 - s.slope * t.slope
        guard abs(den) > 1e-6 else { return nil }
        let sp = (s.at + s.slope * (t.at - t.slope * t.centre - s.centre)) / den
        let tp = t.at + t.slope * (sp - t.centre)
        return Vec2(sp, tp)
    }
    var corners: [Vec2] = []
    for i in 0..<4 {
        guard let p = meet(newSides[(i + 3) % 4], newSides[i]) else { return (page, [0, 0, 0, 0]) }
        corners.append(p)
    }
    var out = page
    out.corners = corners.map { let q = mesh.unturned($0.x, $0.y); return Vec2(q.s, q.t) }
    var box = FlatBounds(sMin: .infinity, sMax: -.infinity, tMin: .infinity, tMax: -.infinity)
    for p in corners {
        box.sMin = min(box.sMin, p.x); box.sMax = max(box.sMax, p.x)
        box.tMin = min(box.tMin, p.y); box.tMax = max(box.tMax, p.y)
    }
    out.bounds = box
    func len(_ i: Int) -> Double { let a = corners[i], c = corners[(i + 1) % 4]; return ((c.x - a.x) * (c.x - a.x) + (c.y - a.y) * (c.y - a.y)).squareRoot() }
    var alongS: [Double] = [], alongT: [Double] = []
    for i in 0..<4 { if newSides[i].alongT { alongT.append(len(i)) } else { alongS.append(len(i)) } }
    if alongS.count == 2, alongT.count == 2 {
        out.lengthAlongS = (alongS[0] + alongS[1]) / 2
        out.lengthAlongT = (alongT[0] + alongT[1]) / 2
        out.sideMismatch = max(abs(alongS[0] - alongS[1]) / out.lengthAlongS, abs(alongT[0] - alongT[1]) / out.lengthAlongT)
    }
    var worst = 0.0
    for i in 0..<4 {
        let a = corners[(i + 3) % 4], p = corners[i], c = corners[(i + 1) % 4]
        let ux = a.x - p.x, uy = a.y - p.y, vx = c.x - p.x, vy = c.y - p.y
        let cosine = (ux * vx + uy * vy) / max(1e-12, (ux * ux + uy * uy).squareRoot() * (vx * vx + vy * vy).squareRoot())
        worst = max(worst, abs(acos(max(-1, min(1, cosine))) * 180 / Double.pi - 90))
    }
    out.worstAngleDeg = worst
    return (out, moved)
}

// MARK: - The whole fine pass

struct SheetMeshFit {
    var mesh: SheetMesh
    var page: FlatPage
    var summary: SheetMeshSummary
    var log: [String]
}

/// The fine pass. `model`, `points` and `reading` are in world coordinates; `points` are
/// the stacked depth points the quick pass fitted, `reading` one whole depth reading
/// placed consistently with them (for what lies beyond the outline).
func fitSheetMesh(model: FoldModel, page: FlatPage, points: [Vec3], weights: [Double]?, reading: DepthReading?,
                  still: RGB8Image, intrinsics k: Intrinsics, worldToCamera w2c: Mat4, shrink: Double,
                  options o: SheetMeshOptions) -> SheetMeshFit? {
    let t0 = ProcessInfo.processInfo.systemUptime
    var log: [String] = []
    guard points.count >= 200 else { return nil }
    let c = cos(page.rotation), sn = sin(page.rotation)

    // Paper's colour, learned inside the outline.
    var mid = Vec2(0, 0)
    for p in page.corners { mid.x += p.x / 4; mid.y += p.y / 4 }
    let centreCam = w2c.transformPoint(model.surfacePoint(s: mid.x, t: mid.y))
    let mmPerPixel = max(0.05, centreCam.z) / k.fx * 1000
    var look = PaperLook(still: still, mmPerPixel: mmPerPixel)
    var samples: [(Double, Double, Double)] = []
    let b = page.bounds
    var tp = b.tMin
    while tp <= b.tMax {
        var sp = b.sMin
        while sp <= b.sMax {
            let s = sp * c - tp * sn, t = sp * sn + tp * c
            if insideDistance(Vec2(s, t), quad: page.corners) >= 0.012,
               let uv = k.project(w2c.transformPoint(model.surfacePoint(s: s, t: t))), let col = look.colour(uv.x, uv.y) {
                samples.append(col)
            }
            sp += 0.004
        }
        tp += 0.004
    }
    var canGrow = o.grow && look.learn(samples)
    if canGrow {
        // Is what lies just outside the outline a different colour? If it mostly is
        // not, colour cannot tell this paper from this table.
        var outside = 0, alike = 0
        var tp = b.tMin - 0.012
        while tp <= b.tMax + 0.012 {
            var sp = b.sMin - 0.012
            while sp <= b.sMax + 0.012 {
                let s = sp * c - tp * sn, t = sp * sn + tp * c
                let d = insideDistance(Vec2(s, t), quad: page.corners)
                if d <= -0.006, d >= -0.012,
                   let uv = k.project(w2c.transformPoint(model.surfacePoint(s: s, t: t))), let col = look.colour(uv.x, uv.y) {
                    outside += 1
                    if look.isPaper(col) { alike += 1 }
                }
                sp += 0.003
            }
            tp += 0.003
        }
        if outside < 40 || alike * 2 > outside {
            canGrow = false
            log.append("mesh: what lies round the outline is the paper's colour at \(alike) of \(outside) places: colour cannot find the paper's edge here, so the outline stands")
        }
    }

    // Depth points: the stack, and paper beyond the outline.
    var data: [MeshDatum] = []
    var wMed = 1.0
    if let w = weights, !w.isEmpty { let s = w.sorted(); wMed = max(1e-9, s[s.count / 2]) }
    let stride = max(1, points.count / 40_000)
    var i = 0
    while i < points.count {
        let f = model.unfold(points[i])
        let w = weights.map { min(2, $0[i] / wMed) } ?? 1
        data.append(MeshDatum(p: points[i], w: w, sp: f.s * c + f.t * sn, tp: -f.s * sn + f.t * c, grown: false))
        i += stride
    }
    let stacked = data.count
    var margin = 0.012
    if canGrow, let r = reading {
        let more = paperPointsBeyondOutline(model: model, page: page, reading: r, look: look, intrinsics: k,
                                            worldToCamera: w2c, shrink: shrink, options: o, log: &log)
        for p in more {
            let f = model.unfold(p)
            data.append(MeshDatum(p: p, w: 0.5, sp: f.s * c + f.t * sn, tp: -f.s * sn + f.t * c, grown: true))
        }
        margin = o.growMargin
    }

    var mesh = SheetMesh(model: model, bounds: b, rotation: page.rotation, spacing: o.spacing, margin: margin)
    let before = mesh.nodes
    let creaseS = (1..<max(1, model.panelCount)).map { model.arc[$0] }
    let report = relaxSheetMesh(&mesh, data: &data, creaseS: creaseS, options: o)

    // How far the page's own nodes moved.
    var ss = 0.0, count = 0.0, most = 0.0
    var shiftSq = 0.0, shiftMost = 0.0
    for j in 0..<mesh.ny {
        for i in 0..<mesh.nx {
            let sp = mesh.s0 + Double(i) * mesh.spacing, tp = mesh.t0 + Double(j) * mesh.spacing
            let q = mesh.unturned(sp, tp)
            guard insideDistance(Vec2(q.s, q.t), quad: page.corners) >= 0 else { continue }
            let d = (mesh.nodes[j * mesh.nx + i] - before[j * mesh.nx + i]).length
            ss += d * d; count += 1; most = max(most, d)
            let ca = w2c.transformPoint(before[j * mesh.nx + i]), cb = w2c.transformPoint(mesh.nodes[j * mesh.nx + i])
            if let pa = k.project(ca), let pb = k.project(cb) {
                let shift = ((pa.x - pb.x) * (pa.x - pb.x) + (pa.y - pb.y) * (pa.y - pb.y)).squareRoot() * ca.z / k.fx
                shiftSq += shift * shift; shiftMost = max(shiftMost, shift)
            }
        }
    }
    log.append(String(format: "mesh: %d × %d nodes every %.0f mm; %d rounds; depth points sit %.2f mm from the net (%.2f mm from the quick pass's surface); strings changed length by %.2f%% at most; nodes on the page moved %.2f mm RMS, %.1f mm at most",
                      mesh.nx, mesh.ny, o.spacing * 1000, report.rounds, report.endRms * 1000, report.startRms * 1000,
                      report.worstStretch * 100, count > 0 ? (ss / count).squareRoot() * 1000 : 0, most * 1000))
    if let g0 = report.grownStartRms, let g1 = report.grownEndRms {
        log.append(String(format: "mesh: the points beyond the outline sit %.2f mm from the net (%.1f mm from the quick pass's surface carried on)", g1 * 1000, g0 * 1000))
    }

    var newPage = page
    var moved = [0.0, 0.0, 0.0, 0.0]
    if canGrow {
        let r = refitPageSides(mesh: mesh, page: page, look: look, intrinsics: k, worldToCamera: w2c, options: o, log: &log)
        newPage = r.page; moved = r.moved
    }
    func r2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    let summary = SheetMeshSummary(
        nodes: mesh.nx * mesh.ny, spacingMM: r2(o.spacing * 1000), rounds: report.rounds,
        points: stacked, grownPoints: data.count - stacked,
        startRmsMM: r2(report.startRms * 1000), residualRmsMM: r2(report.endRms * 1000),
        grownStartRmsMM: report.grownStartRms.map { r2($0 * 1000) }, grownResidualRmsMM: report.grownEndRms.map { r2($0 * 1000) },
        worstStretchPercent: r2(report.worstStretch * 100),
        movedRmsMM: r2(count > 0 ? (ss / count).squareRoot() * 1000 : 0), movedMaxMM: r2(most * 1000),
        pictureShiftRmsMM: r2(count > 0 ? (shiftSq / count).squareRoot() * 1000 : 0), pictureShiftMaxMM: r2(shiftMost * 1000),
        sidesMovedMM: moved.map { r2($0 * 1000) },
        seconds: ((ProcessInfo.processInfo.systemUptime - t0) * 1000).rounded() / 1000)
    return SheetMeshFit(mesh: mesh, page: newPage, summary: summary, log: log)
}

// MARK: - Painting the photo onto the flat sheet

/// As `flattenImage(model:…)`, through the net. The photo's place is worked out at the
/// corners of small squares of the picture and filled in between, which is exact enough
/// at a few pixels a square and several times faster.
public func flattenImage(mesh: SheetMesh, layout: FlattenLayout, still: RGB8Image,
                         intrinsics: Intrinsics, worldToCamera: Mat4,
                         background: (UInt8, UInt8, UInt8) = (255, 255, 255)) -> RGB8Image {
    var out = RGB8Image(width: layout.width, height: layout.height, fill: background)
    let step = 4
    let gx = (layout.width + step - 1) / step + 1, gy = (layout.height + step - 1) / step + 1
    var us = [Double](repeating: .nan, count: gx * gy), vs = us
    for j in 0..<gy {
        for i in 0..<gx {
            let f = layout.flat(x: Double(i * step), y: Double(j * step))
            let cam = worldToCamera.transformPoint(mesh.point(s: f.s, t: f.t))
            if let uv = intrinsics.project(cam) { us[j * gx + i] = uv.x; vs[j * gx + i] = uv.y }
        }
    }
    out.pixels.withUnsafeMutableBufferPointer { dst in
        for y in 0..<layout.height {
            let j = y / step
            let b = Double(y - j * step) / Double(step)
            for x in 0..<layout.width {
                let i = x / step
                let a = Double(x - i * step) / Double(step)
                let k = j * gx + i
                let u = (us[k] * (1 - a) + us[k + 1] * a) * (1 - b) + (us[k + gx] * (1 - a) + us[k + gx + 1] * a) * b
                let v = (vs[k] * (1 - a) + vs[k + 1] * a) * (1 - b) + (vs[k + gx] * (1 - a) + vs[k + gx + 1] * a) * b
                guard u.isFinite, v.isFinite, let c = still.sample(x: u, y: v) else { continue }
                let o = (y * layout.width + x) * 3
                dst[o] = UInt8(max(0, min(255, c.0.rounded())))
                dst[o + 1] = UInt8(max(0, min(255, c.1.rounded())))
                dst[o + 2] = UInt8(max(0, min(255, c.2.rounded())))
            }
        }
    }
    return out
}
