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
//   · The photo then shapes the net (the second half of the pass). Depth says how far
//     the paper is, not how it slides along itself; print does. Long straight lines of
//     print and rules are traced in the flat picture the net gives, and each traced
//     point is remembered as a sight line from the camera. Wherever the net goes, the
//     place a sight line meets it must lie on one straight line of the flat sheet with
//     the other points of its row; rows are parallel, and columns square to them. The
//     paper's own sides, seen in the photo, are held the same way to a rectangle, and
//     to the paper's shape when the caller names the paper.
//
// What it does not do: the photo tells paper from table by colour alone, so on a table
// the colour of the paper it keeps the quick pass's outline and has no sides to hold.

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

    // The photo's say.
    /// Hold traced lines of print straight in the flat sheet.
    public var lines = true
    /// Hold the paper's sides, as the photo shows them, to a rectangle.
    public var sides = true
    /// How far a traced point of print may sit off its line, meters.
    public var lineSigma = 0.00015
    public var lineHuber = 0.0006
    /// The same for a point on the paper's edge, when the sides are only held to a
    /// rectangle: loosely, for the edge is seen to a millimetre and the net beyond the
    /// outline has little else to hold it.
    public var sideSigma = 0.001
    public var sideHuber = 0.001
    /// The paper's size, when the caller knows it (the user said, not the outline's
    /// shape: on the curled pages this is for, the shape names the wrong paper as often
    /// as the right one). Opposite sides are then held that shape apart, firmly.
    public var paper: (short: Double, long: Double)? = nil
    public var namedSideSigma = 0.0005
    public var namedSideHuber = 0.002
    /// The share of the difference the sides' places give up each round is pull / (1 + pull).
    public var sizePull = 3.0
    /// A shape further than this share from the paper's is not pulled at all.
    public var sizeReach = 0.06
    /// Pixel of the picture the print is traced in, meters.
    public var linePixel = 0.0002
    /// Shortest line of print that counts, meters.
    public var lineMinLength = 0.06
    /// Rounds of settling on depth alone before the photo is asked, of settling with the
    /// photo's lines, and how many times the lines are traced.
    public var depthRounds = 20
    public var photoRounds = 20
    public var traces = 1
    /// Depth points within reach of traced print count this much (1: as elsewhere).
    public var depthNearPrint = 0.4
    /// With one depth reading only, a depth point's error is taken this many times larger.
    public var singleReadingSigma = 3.0
    public var singleReading = false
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
    /// Lines of print the photo gave, and points on them; nil when the photo was not asked.
    public var printLines: Int? = nil
    public var printPoints: Int? = nil
    /// RMS distance of those points from their straight lines in the flat sheet, mm:
    /// on the net settled by depth alone, and at the end.
    public var printStartRmsMM: Double? = nil
    public var printEndRmsMM: Double? = nil
    /// Sides of the paper the photo gave, and the same two figures for their points.
    public var sidesSeen: Int? = nil
    public var sideStartRmsMM: Double? = nil
    public var sideEndRmsMM: Double? = nil
    /// Distance between opposite sides as the photo's edge points put it, mm (along s′,
    /// then along t′; 0 where a pair was not seen): on the depth-only net, and at the end.
    public var sideGapStartMM: [Double]? = nil
    public var sideGapEndMM: [Double]? = nil
    /// The paper's size the sides were pulled to, mm (along s′, along t′), when it has one.
    public var paperMM: [Double]? = nil
    /// How far the net stands toward the camera from the depth points beyond the outline,
    /// on average, mm: after depth alone, and at the end. Positive at the end: the photo
    /// put the paper nearer the camera than the depth read it.
    public var grownNetAboveStartMM: Double? = nil
    public var grownNetAboveEndMM: Double? = nil
    /// Seconds of the whole spent on the photo's part.
    public var photoSeconds: Double? = nil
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

/// A straight thing on the paper as the photo shows it: a line of print, a rule, or one
/// of the paper's sides. Each point is a sight line from the camera; where it meets the
/// net is the point's place on the flat sheet, which moves as the net does.
struct MeshGuide {
    enum Kind { case print, side }
    var kind: Kind
    /// True: it runs along s′ and so fixes t′. False: the other way.
    var alongS: Bool
    /// For a side: −1 the low one, +1 the high one.
    var outward = 0.0
    /// Unit directions of the sight lines, world.
    var rays: [Vec3]
    /// Where each meets the net, turned flat coordinates.
    var sp: [Double]
    var tp: [Double]
    /// Its straight line now: across = offset + slope · (along − mid).
    var offset = 0.0, slope = 0.0, mid = 0.0
}

struct MeshRelaxReport {
    var rounds = 0
    var startRms = 0.0, endRms = 0.0
    var grownStartRms: Double?, grownEndRms: Double?
    var worstStretch = 0.0
    var printStartRms: Double?, printEndRms: Double?
    var sideStartRms: Double?, sideEndRms: Double?
    /// Distance between opposite sides (along s′, along t′), 0 where not seen.
    var gapStart = [0.0, 0.0], gapEnd = [0.0, 0.0]
}

/// Moves the nodes of `mesh` to fit `data` while keeping the net's strings their length.
/// `creaseLines` are lines on the flat sheet, in the model's own (s, t), each as a place
/// on s: the creases of the quick pass, across which bending is free.
/// `guides` are the photo's straight things, seen from `eye`; `sideGap` is the distance
/// opposite sides should be apart (along s′, along t′) when the paper's size is known.
func relaxSheetMesh(_ mesh: inout SheetMesh, data: inout [MeshDatum], creaseS: [Double],
                    options o: SheetMeshOptions) -> MeshRelaxReport {
    var none: [MeshGuide] = []
    return relaxSheetMesh(&mesh, data: &data, creaseS: creaseS, guides: &none, eye: .zero, sideGap: nil, options: o)
}

func relaxSheetMesh(_ mesh: inout SheetMesh, data: inout [MeshDatum], creaseS: [Double],
                    guides: inout [MeshGuide], eye: Vec3, sideGap: (s: Double, t: Double)?,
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

    // The photo's straight things.
    struct Cell { var k: Int; var a: Double; var b: Double; var on: Vec3; var su: Vec3; var sv: Vec3 }
    let sHigh = mesh.s0 + Double(nx - 1) * h, tHigh = mesh.t0 + Double(ny - 1) * h
    func cellAt(_ nodes: [Vec3], _ sp: Double, _ tp: Double) -> Cell {
        let fx = (sp - mesh.s0) / h, fy = (tp - mesh.t0) / h
        let i = max(0, min(nx - 2, Int(fx.rounded(.down)))), j = max(0, min(ny - 2, Int(fy.rounded(.down))))
        let a = max(0, min(1, fx - Double(i))), b = max(0, min(1, fy - Double(j)))
        let k = j * nx + i
        let p00 = nodes[k], p10 = nodes[k + 1], p01 = nodes[k + nx], p11 = nodes[k + nx + 1]
        return Cell(k: k, a: a, b: b,
                    on: p00 * ((1 - a) * (1 - b)) + p10 * (a * (1 - b)) + p01 * ((1 - a) * b) + p11 * (a * b),
                    su: ((p10 - p00) * (1 - b) + (p11 - p01) * b) / h,
                    sv: ((p01 - p00) * (1 - a) + (p11 - p10) * a) / h)
    }
    /// Where each sight line meets the net now.
    func place(_ nodes: [Vec3]) {
        for gi in guides.indices {
            for i in guides[gi].rays.indices {
                var sp = guides[gi].sp[i], tp = guides[gi].tp[i]
                let d = guides[gi].rays[i]
                for _ in 0..<4 {
                    let c = cellAt(nodes, sp, tp)
                    let r = c.on - eye
                    let pr = r - d * r.dot(d), pu = c.su - d * c.su.dot(d), pv = c.sv - d * c.sv.dot(d)
                    let uu = pu.dot(pu), uv = pu.dot(pv), vv = pv.dot(pv)
                    let det = uu * vv - uv * uv
                    guard det > 1e-9 else { break }
                    let ru = -pu.dot(pr), rv = -pv.dot(pr)
                    var ds = (vv * ru - uv * rv) / det, dt = (uu * rv - uv * ru) / det
                    let len = (ds * ds + dt * dt).squareRoot()
                    if len > 1.5 * h { ds *= 1.5 * h / len; dt *= 1.5 * h / len }
                    sp = max(mesh.s0, min(sHigh, sp + ds)); tp = max(mesh.t0, min(tHigh, tp + dt))
                    if len < 1e-6 { break }
                }
                guides[gi].sp[i] = sp; guides[gi].tp[i] = tp
            }
        }
    }
    func middle(_ v: [Double]) -> Double { let s = v.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
    /// Each guide's straight line: print shares one direction (rows; columns square to
    /// them), the sides another; opposite sides are held the paper's size apart.
    func straighten() {
        for kind in [MeshGuide.Kind.print, .side] {
            var slopes: [(s: Double, w: Double)] = []
            for g in guides where g.kind == kind && g.rays.count >= 2 {
                let along = g.alongS ? g.sp : g.tp, across = g.alongS ? g.tp : g.sp
                let c = Double(along.count)
                let mx = along.reduce(0, +) / c, my = across.reduce(0, +) / c
                var sxx = 0.0, sxy = 0.0
                for i in along.indices { sxx += (along[i] - mx) * (along[i] - mx); sxy += (along[i] - mx) * (across[i] - my) }
                guard sxx > 0 else { continue }
                slopes.append((g.alongS ? sxy / sxx : -sxy / sxx, sxx.squareRoot()))
            }
            slopes.sort { $0.s < $1.s }
            let half = slopes.reduce(0) { $0 + $1.w } / 2
            var run = 0.0, common = 0.0
            for q in slopes { run += q.w; if run >= half { common = q.s; break } }
            for gi in guides.indices where guides[gi].kind == kind {
                let g = guides[gi]
                let along = g.alongS ? g.sp : g.tp, across = g.alongS ? g.tp : g.sp
                let slope = g.alongS ? common : -common
                let mid = kind == .side ? 0 : along.reduce(0, +) / Double(max(1, along.count))
                guides[gi].slope = slope; guides[gi].mid = mid
                guides[gi].offset = middle(along.indices.map { across[$0] - slope * (along[$0] - mid) })
            }
        }
        // Opposite sides, the paper's size apart. Depth's scale is not sure to a few
        // percent, and the picture is brought to the paper's size at the end in any
        // case; so it is the paper's shape that is held, at the scale the net has, and
        // only when both pairs of sides are seen.
        var pairs: [(lo: Int, hi: Int, gap: Double, want: Double, slope: Double)] = []
        for alongS in [false, true] {
            guard let lo = guides.firstIndex(where: { $0.kind == .side && $0.alongS == alongS && $0.outward < 0 }),
                  let hi = guides.firstIndex(where: { $0.kind == .side && $0.alongS == alongS && $0.outward > 0 }) else { continue }
            let slope = guides[lo].slope
            let gapNow = (guides[hi].offset - guides[lo].offset) / (1 + slope * slope).squareRoot()
            // Sides along t′ are apart along s′.
            report.gapEnd[alongS ? 1 : 0] = gapNow
            if let want = sideGap.map({ alongS ? $0.t : $0.s }), want > 0, gapNow > 0 { pairs.append((lo, hi, gapNow, want, slope)) }
        }
        if pairs.count == 2 {
            let k = ((pairs[0].gap / pairs[0].want) * (pairs[1].gap / pairs[1].want)).squareRoot()
            for p in pairs where abs(p.gap / (p.want * k) - 1) <= o.sizeReach {
                let e = (p.want * k - p.gap) * (1 + p.slope * p.slope).squareRoot() * o.sizePull / (1 + o.sizePull)
                let n1 = Double(guides[p.lo].rays.count), n2 = Double(guides[p.hi].rays.count)
                guides[p.lo].offset -= e * n2 / (n1 + n2)
                guides[p.hi].offset += e * n1 / (n1 + n2)
            }
        }
    }
    func off(_ g: MeshGuide, _ i: Int) -> Double {
        g.alongS ? g.tp[i] - g.offset - g.slope * (g.sp[i] - g.mid) : g.sp[i] - g.offset - g.slope * (g.tp[i] - g.mid)
    }
    func guideRms(_ kind: MeshGuide.Kind) -> Double? {
        var ss = 0.0, c = 0.0
        for g in guides where g.kind == kind { for i in g.rays.indices { let r = off(g, i); ss += r * r; c += 1 } }
        return c > 0 ? (ss / c).squareRoot() : nil
    }

    var nodes = mesh.nodes
    var foot = feet(nodes, slide: false)
    report.startRms = rms(foot, grown: nil) ?? 0
    report.grownStartRms = rms(foot, grown: true)
    if !guides.isEmpty {
        place(nodes); straighten()
        report.printStartRms = guideRms(.print); report.sideStartRms = guideRms(.side)
        report.gapStart = report.gapEnd
    }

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
        // The photo's straight things: each sight line must meet the net on its line.
        // Moving the net by δ under a fixed sight line moves the meeting place on the
        // flat sheet by −(JᵀΠJ)⁻¹JᵀΠ·δ, J the net's two tangents and Π the projection
        // across the sight line.
        for g in guides {
            let sigma = g.kind == .print ? o.lineSigma : o.sideSigma, huber = g.kind == .print ? o.lineHuber : o.sideHuber
            for i in g.rays.indices {
                let c = cellAt(nodes, g.sp[i], g.tp[i]), d = g.rays[i]
                let pu = c.su - d * c.su.dot(d), pv = c.sv - d * c.sv.dot(d)
                let uu = pu.dot(pu), uv = pu.dot(pv), vv = pv.dot(pv)
                let det = uu * vv - uv * uv
                guard det > 1e-3 else { continue }          // a sight line that grazes the paper
                let n0 = g.alongS ? -g.slope : 1, n1 = g.alongS ? 1 : -g.slope
                let grad = pu * ((vv * n0 - uv * n1) / det) + pv * ((uu * n1 - uv * n0) / det)
                let r = off(g, i)
                let size = abs(r)
                let w = (size > huber ? (huber / size).squareRoot() : 1) / sigma
                let ws = [(1 - c.a) * (1 - c.b), c.a * (1 - c.b), (1 - c.a) * c.b, c.a * c.b]
                let ks = [c.k, c.k + 1, c.k + nx, c.k + nx + 1]
                for q in 0..<4 {
                    rows.put(3 * ks[q], -w * ws[q] * grad.x)
                    rows.put(3 * ks[q] + 1, -w * ws[q] * grad.y)
                    rows.put(3 * ks[q] + 2, -w * ws[q] * grad.z)
                }
                rows.end(w * r)
            }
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
        if !guides.isEmpty { place(nodes); straighten() }
        if o.verbose {
            var st = 0.0, stAt = 0
            for q in strings {
                let e = abs((nodes[Int(q.b)] - nodes[Int(q.a)]).length / q.rest - 1)
                if e > st { st = e; stAt = Int(q.a) }
            }
            print(String(format: "  mesh round %d: step %.3f mm at node (%d, %d) (limited ×%.2f), data rms %.3f mm, worst stretch %.2f%% at (%d, %d) of %d × %d, slack %.1f; print %.3f mm, sides %.3f mm, gaps %.1f × %.1f mm",
                         round + 1, worst * 1000, worstAt % nx, worstAt / nx, scale, (rms(foot, grown: nil) ?? 0) * 1000,
                         st * 100, stAt % nx, stAt / nx, nx, ny, slack,
                         (guideRms(.print) ?? 0) * 1000, (guideRms(.side) ?? 0) * 1000, report.gapEnd[0] * 1000, report.gapEnd[1] * 1000))
        }
        if worst * scale < o.tolerance && slack <= 1 { break }
    }
    mesh.nodes = nodes
    foot = feet(nodes, slide: false)
    report.endRms = rms(foot, grown: nil) ?? 0
    report.grownEndRms = rms(foot, grown: true)
    report.printEndRms = guideRms(.print); report.sideEndRms = guideRms(.side)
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

/// One side of the page in the net's turned coordinates, as a line along t′ (an s-side:
/// s′ = at + slope·(t′ − centre)) or along s′.
struct PageSide { var alongT: Bool; var outward: Double; var at: Double; var slope: Double; var centre: Double }

/// A side and where the paper's edge is seen along it: `found` across the side at each
/// place `along` it.
struct SideTrace {
    var side: PageSide
    var along: [Double] = [], found: [Double] = []
    var stations = 0, open = 0
    var lo = 0.0, hi = 0.0
    /// Seen at enough places to be believed.
    var seen: Bool { stations > 0 && found.count >= max(8, stations / 2) && open * 5 <= stations * 2 }
}

/// Walks outward from each side of the page, in the flat sheet the net gives, to where
/// the photo stops showing paper.
func tracePageSides(mesh: SheetMesh, page: FlatPage, look: PaperLook, intrinsics k: Intrinsics, worldToCamera w2c: Mat4) -> [SideTrace] {
    let px = 0.001
    let sLo = mesh.s0, tLo = mesh.t0
    let gw = Int((Double(mesh.nx - 1) * mesh.spacing / px).rounded(.down)), gh = Int((Double(mesh.ny - 1) * mesh.spacing / px).rounded(.down))
    guard gw > 20, gh > 20 else { return [] }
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
    var sides: [PageSide] = []
    for i in 0..<4 {
        let a = quadTurned[i], c = quadTurned[(i + 1) % 4]
        let alongT = abs(c.y - a.y) > abs(c.x - a.x)
        if alongT {
            let centre = (a.y + c.y) / 2
            let slope = (c.x - a.x) / (c.y - a.y)
            let at = (a.x + c.x) / 2
            sides.append(PageSide(alongT: true, outward: at < mid.x ? -1 : 1, at: at, slope: slope, centre: centre))
        } else {
            let centre = (a.x + c.x) / 2
            let slope = (c.y - a.y) / (c.x - a.x)
            let at = (a.y + c.y) / 2
            sides.append(PageSide(alongT: false, outward: at < mid.y ? -1 : 1, at: at, slope: slope, centre: centre))
        }
    }
    func paper(_ sp: Double, _ tp: Double) -> UInt8 {
        let x = Int(((sp - sLo) / px).rounded(.down)), y = Int(((tp - tLo) / px).rounded(.down))
        guard x >= 0, y >= 0, x < gw, y < gh else { return 2 }
        return mask[y * gw + x]
    }
    var out: [SideTrace] = []
    for side in sides {
        var tr = SideTrace(side: side)
        tr.lo = side.alongT ? b.tMin : b.sMin; tr.hi = side.alongT ? b.tMax : b.sMax
        let span = tr.hi - tr.lo
        var u = tr.lo + 0.08 * span
        while u <= tr.hi - 0.08 * span {
            defer { u += 0.002 }
            tr.stations += 1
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
            guard ended else { tr.open += 1; continue }
            tr.along.append(u)
            tr.found.append(last + side.outward * (0.5 * px - look.spread))
        }
        out.append(tr)
    }
    return out
}

/// Looks for the paper's four sides again in the flat sheet the net gives. Returns the
/// page with the sides that moved, and how far each moved outward.
func refitPageSides(mesh: SheetMesh, page: FlatPage, look: PaperLook, intrinsics k: Intrinsics, worldToCamera w2c: Mat4,
                    options o: SheetMeshOptions, log: inout [String]) -> (page: FlatPage, moved: [Double]) {
    let traces = tracePageSides(mesh: mesh, page: page, look: look, intrinsics: k, worldToCamera: w2c)
    guard traces.count == 4 else { return (page, [0, 0, 0, 0]) }
    let sides = traces.map { $0.side }
    typealias Side = PageSide
    var moved = [0.0, 0.0, 0.0, 0.0]
    var newSides = sides
    for (si, tr) in traces.enumerated() {
        let side = tr.side, along = tr.along, found = tr.found, stations = tr.stations, open = tr.open, lo = tr.lo, hi = tr.hi
        let name = (side.alongT ? "s′" : "t′") + (side.outward < 0 ? " low" : " high")
        guard tr.seen else {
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

// MARK: - Print as the photo shows it

/// Long straight lines of print and rules, traced in the flat picture the net gives over
/// `bounds` (turned coordinates), each point turned into a sight line from `eye`.
func printGuides(mesh: SheetMesh, bounds b: FlatBounds, still: RGB8Image, intrinsics k: Intrinsics, worldToCamera w2c: Mat4,
                 eye: Vec3, options o: SheetMeshOptions) -> [MeshGuide] {
    let ppm = 1 / o.linePixel
    let w = Int(b.length * ppm), hgt = Int(b.width * ppm)
    guard w > 100, hgt > 100, w * hgt < 16_000_000 else { return [] }
    let layout = FlattenLayout(bounds: b, pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: w, height: hgt,
                               rotation: mesh.rotation)
    let picture = flattenImage(mesh: mesh, layout: layout, still: still, intrinsics: k, worldToCamera: w2c)
    let lo = LineScoreOptions()
    let mm = o.linePixel * 1000
    var found: [(g: MeshGuide, slope: Double, length: Double)] = []
    for alongX in [true, false] {
        for l in tracePrint(picture, mmPerPixel: mm, alongX: alongX, options: lo) {
            let n = l.along.count
            guard n >= 6, l.along[n - 1] - l.along[0] >= o.lineMinLength * 1000 - lo.stripMM else { continue }
            // Straight enough over its whole length to be print and not a seal or a hand.
            let mx = l.along.reduce(0, +) / Double(n), my = l.across.reduce(0, +) / Double(n)
            var sxx = 0.0, sxy = 0.0
            for i in 0..<n { sxx += (l.along[i] - mx) * (l.along[i] - mx); sxy += (l.along[i] - mx) * (l.across[i] - my) }
            let slope = sxx > 0 ? sxy / sxx : 0
            let r = (0..<n).map { l.across[$0] - my - slope * (l.along[$0] - mx) }
            var worst = 0.0, sq = 0.0
            for i in 0..<n {
                let a = r[max(0, i - 1)], c = r[min(n - 1, i + 1)]
                worst = max(worst, abs(max(min(a, r[i]), min(max(a, r[i]), c))))
                sq += r[i] * r[i]
            }
            guard worst <= 4, (sq / Double(n)).squareRoot() <= 1.2 else { continue }
            // Not the paper's own edge against the table.
            let acrossSize = (alongX ? b.width : b.length) * 1000
            guard my >= 4, my <= acrossSize - 4 else { continue }
            var g = MeshGuide(kind: .print, alongS: alongX, rays: [], sp: [], tp: [])
            for i in 0..<n {
                let sp = b.sMin + (alongX ? l.along[i] : l.across[i]) / 1000, tp = b.tMin + (alongX ? l.across[i] : l.along[i]) / 1000
                let d = mesh.pointTurned(sp, tp) - eye
                guard d.length > 1e-6 else { continue }
                g.rays.append(d.normalized); g.sp.append(sp); g.tp.append(tp)
            }
            found.append((g, alongX ? slope : -slope, l.along[n - 1] - l.along[0]))
        }
    }
    // The direction the print shares; a line more than 1.5° off it is something else.
    let sorted = found.sorted { $0.slope < $1.slope }
    let half = sorted.reduce(0) { $0 + $1.length } / 2
    var run = 0.0, common = 0.0
    for q in sorted { run += q.length; if run >= half { common = q.slope; break } }
    return found.filter { abs($0.slope - common) <= 0.026 }.map { $0.g }
}

/// The paper's sides as the photo shows them on the net, as guides.
func sideGuides(mesh: SheetMesh, traces: [SideTrace], eye: Vec3) -> [MeshGuide] {
    var out: [MeshGuide] = []
    for tr in traces where tr.seen {
        // Stations far off the middle line are something else at the edge.
        let mid = tr.found.sorted()[tr.found.count / 2]
        var dev = tr.found.map { abs($0 - mid) }
        dev.sort()
        guard dev[dev.count / 2] <= 0.004 else { continue }
        var g = MeshGuide(kind: .side, alongS: !tr.side.alongT, outward: tr.side.outward, rays: [], sp: [], tp: [])
        for i in tr.along.indices where abs(tr.found[i] - mid) <= 0.012 {
            let sp = tr.side.alongT ? tr.found[i] : tr.along[i], tp = tr.side.alongT ? tr.along[i] : tr.found[i]
            let d = mesh.pointTurned(sp, tp) - eye
            guard d.length > 1e-6 else { continue }
            g.rays.append(d.normalized); g.sp.append(sp); g.tp.append(tp)
        }
        if g.rays.count >= 8 { out.append(g) }
    }
    return out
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
    /// How far the net stands toward the camera from the depth points beyond the outline, mean.
    func netAboveGrown() -> Double? {
        let eye = w2c.inverseRigid.t
        var sum = 0.0, count = 0.0
        for d in data where d.grown {
            let on = mesh.pointTurned(d.sp, d.tp)
            sum += (on - d.p).dot((eye - on).normalized); count += 1
        }
        return count > 0 ? sum / count : nil
    }
    var first = o
    if o.lines || (o.sides && canGrow) { first.iterations = min(o.iterations, o.depthRounds) }
    if o.singleReading { first.dataSigma *= o.singleReadingSigma; first.dataHuber *= o.singleReadingSigma }
    var report = relaxSheetMesh(&mesh, data: &data, creaseS: creaseS, options: first)

    let aboveStart = netAboveGrown()

    // The photo's say: print and the paper's sides, traced on the net depth alone gave.
    var guides: [MeshGuide] = []
    var photo: MeshRelaxReport?
    var paperGap: (s: Double, t: Double)?
    var photoSeconds = 0.0
    if o.lines || (o.sides && canGrow) {
        let tPhoto = ProcessInfo.processInfo.systemUptime
        let eye = w2c.inverseRigid.t
        for pass in 0..<max(1, o.traces) {
            var seenPage = page
            var traces: [SideTrace] = []
            if canGrow {
                var quiet: [String] = []
                seenPage = refitPageSides(mesh: mesh, page: page, look: look, intrinsics: k, worldToCamera: w2c, options: o, log: &quiet).page
                if o.sides { traces = tracePageSides(mesh: mesh, page: page, look: look, intrinsics: k, worldToCamera: w2c) }
            }
            guides = o.lines ? printGuides(mesh: mesh, bounds: seenPage.bounds, still: still, intrinsics: k, worldToCamera: w2c, eye: eye, options: o) : []
            let lines = guides.count
            guides += sideGuides(mesh: mesh, traces: traces, eye: eye)
            if pass == 0, let p = o.paper {
                paperGap = seenPage.lengthAlongS >= seenPage.lengthAlongT ? (p.long, p.short) : (p.short, p.long)
            }
            guard !guides.isEmpty else { break }
            // Depth gives way where print speaks.
            if o.depthNearPrint < 1, lines > 0 {
                let cell = 0.012
                var near = Set<Int>()
                for g in guides where g.kind == .print {
                    for i in g.rays.indices {
                        let x = Int((g.sp[i] / cell).rounded(.down)), y = Int((g.tp[i] / cell).rounded(.down))
                        for dy in -1...1 { for dx in -1...1 { near.insert((y + dy) * 100_000 + x + dx) } }
                    }
                }
                if pass == 0 {
                    for q in data.indices where near.contains(Int((data[q].tp / cell).rounded(.down)) * 100_000 + Int((data[q].sp / cell).rounded(.down))) {
                        data[q].w *= o.depthNearPrint
                    }
                }
            }
            var second = first
            if paperGap != nil { second.sideSigma = o.namedSideSigma; second.sideHuber = o.namedSideHuber }
            second.iterations = o.photoRounds
            second.slackAtStart = 1
            let r = relaxSheetMesh(&mesh, data: &data, creaseS: creaseS, guides: &guides, eye: eye, sideGap: paperGap, options: second)
            if photo == nil { photo = r } else {
                photo!.printEndRms = r.printEndRms; photo!.sideEndRms = r.sideEndRms; photo!.gapEnd = r.gapEnd
            }
            report.rounds += r.rounds
            report.endRms = r.endRms; report.grownEndRms = r.grownEndRms; report.worstStretch = r.worstStretch
        }
        photoSeconds = ProcessInfo.processInfo.systemUptime - tPhoto
        if let r = photo {
            let lines = guides.filter { $0.kind == .print }, sides = guides.filter { $0.kind == .side }
            if !lines.isEmpty {
                log.append(String(format: "mesh: %d lines of print traced in the photo (%d points): off straight by %.2f mm on the net depth gave, %.2f mm with the lines held",
                                  lines.count, lines.reduce(0) { $0 + $1.rays.count }, (r.printStartRms ?? 0) * 1000, (r.printEndRms ?? 0) * 1000))
            }
            if !sides.isEmpty {
                log.append(String(format: "mesh: %d sides of the paper seen in the photo: off a rectangle by %.2f mm, then %.2f mm; opposite sides %.1f × %.1f mm apart, then %.1f × %.1f mm%@",
                                  sides.count, (r.sideStartRms ?? 0) * 1000, (r.sideEndRms ?? 0) * 1000,
                                  r.gapStart[0] * 1000, r.gapStart[1] * 1000, r.gapEnd[0] * 1000, r.gapEnd[1] * 1000,
                                  paperGap.map { String(format: " (the paper is %.1f × %.1f mm)", $0.s * 1000, $0.t * 1000) } ?? ""))
            }
        }
    }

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
    var summary = SheetMeshSummary(
        nodes: mesh.nx * mesh.ny, spacingMM: r2(o.spacing * 1000), rounds: report.rounds,
        points: stacked, grownPoints: data.count - stacked,
        startRmsMM: r2(report.startRms * 1000), residualRmsMM: r2(report.endRms * 1000),
        grownStartRmsMM: report.grownStartRms.map { r2($0 * 1000) }, grownResidualRmsMM: report.grownEndRms.map { r2($0 * 1000) },
        worstStretchPercent: r2(report.worstStretch * 100),
        movedRmsMM: r2(count > 0 ? (ss / count).squareRoot() * 1000 : 0), movedMaxMM: r2(most * 1000),
        pictureShiftRmsMM: r2(count > 0 ? (shiftSq / count).squareRoot() * 1000 : 0), pictureShiftMaxMM: r2(shiftMost * 1000),
        sidesMovedMM: moved.map { r2($0 * 1000) },
        seconds: ((ProcessInfo.processInfo.systemUptime - t0) * 1000).rounded() / 1000)
    if let r = photo {
        let lines = guides.filter { $0.kind == .print }, sides = guides.filter { $0.kind == .side }
        summary.printLines = lines.count
        summary.printPoints = lines.reduce(0) { $0 + $1.rays.count }
        summary.printStartRmsMM = r.printStartRms.map { r2($0 * 1000) }
        summary.printEndRmsMM = r.printEndRms.map { r2($0 * 1000) }
        summary.sidesSeen = sides.count
        summary.sideStartRmsMM = r.sideStartRms.map { r2($0 * 1000) }
        summary.sideEndRmsMM = r.sideEndRms.map { r2($0 * 1000) }
        summary.sideGapStartMM = r.gapStart.map { r2($0 * 1000) }
        summary.sideGapEndMM = r.gapEnd.map { r2($0 * 1000) }
        summary.paperMM = paperGap.map { [r2($0.s * 1000), r2($0.t * 1000)] }
        summary.photoSeconds = (photoSeconds * 1000).rounded() / 1000
        summary.grownNetAboveStartMM = aboveStart.map { r2($0 * 1000) }
        summary.grownNetAboveEndMM = netAboveGrown().map { r2($0 * 1000) }
    } else if o.lines || o.sides {
        summary.printLines = 0; summary.printPoints = 0
    }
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
