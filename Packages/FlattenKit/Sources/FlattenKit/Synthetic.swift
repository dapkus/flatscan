import Foundation

// A virtual folded sheet seen by a virtual LiDAR phone. Used by the tests and by
// `flatscan-analyze --synthetic`. World coordinates are the sheet's own: x across the
// creases, y along them, z up toward the camera, origin at the sheet's centre.

public struct SheetSpec: Equatable {
    /// Paper length across the creases, meters (US Letter long side by default).
    public var length = 0.2794
    /// Paper width along the creases, meters.
    public var width = 0.2159
    /// Crease positions, meters of paper from the s = 0 edge, ascending.
    public var creasePositions: [Double] = []
    /// Signed fold at each crease, degrees from flat. Positive folds toward the camera
    /// side (+z): a valley as the camera sees it.
    public var foldAnglesDeg: [Double] = []
    /// Stretches of paper that curve: over each, the sheet turns evenly by `turnDeg`
    /// (an arc of a circle), toward the camera side when positive. They may overlap
    /// each other and may meet creases. None: flat panels only.
    public var bends: [Bend] = []
    /// Length of the straight pieces a bend is drawn with, meters.
    public var bendStep = 0.002

    public struct Bend: Equatable {
        public var from: Double, to: Double, turnDeg: Double
        public init(from: Double, to: Double, turnDeg: Double) { self.from = from; self.to = to; self.turnDeg = turnDeg }
    }

    public init() {}

    /// A sheet rolled evenly across its whole length into an arc of the given radius
    /// (positive: the ends rise toward the camera).
    public static func rolled(radius: Double, length: Double = 0.2794, width: Double = 0.2159) -> SheetSpec {
        var s = SheetSpec(); s.length = length; s.width = width
        s.bends = [Bend(from: 0, to: length, turnDeg: length / radius * 180 / Double.pi)]
        return s
    }
    /// Flat in the middle, both ends curling up over `curl` meters of paper by `turnDeg`.
    public static func curledEnds(curl: Double, turnDeg: Double) -> SheetSpec {
        var s = SheetSpec()
        s.bends = [Bend(from: 0, to: curl, turnDeg: turnDeg), Bend(from: s.length - curl, to: s.length, turnDeg: turnDeg)]
        return s
    }
    /// One half curving up, the other down.
    public static func sCurve(turnDeg: Double) -> SheetSpec {
        var s = SheetSpec()
        s.bends = [Bend(from: 0, to: s.length / 2, turnDeg: turnDeg), Bend(from: s.length / 2, to: s.length, turnDeg: -turnDeg)]
        return s
    }
    /// A book's page: it leaves the spine (s = 0) steeply and levels out, most of the
    /// turn in the first few centimetres.
    public static func bookPage(turnDeg: Double) -> SheetSpec {
        var s = SheetSpec()
        s.bends = [Bend(from: 0, to: 0.04, turnDeg: -0.6 * turnDeg), Bend(from: 0.04, to: 0.12, turnDeg: -0.3 * turnDeg),
                   Bend(from: 0.12, to: s.length, turnDeg: -0.1 * turnDeg)]
        return s
    }
    /// A letter's fold as paper keeps it: a sharp ridge (or valley) of `ridgeDeg` at
    /// each crease, with the paper rolling back to level over `flank` meters on each
    /// side, so the panels away from the creases lie nearly flat.
    public static func puckered(ridgeDeg: [Double], flank: Double) -> SheetSpec {
        var s = SheetSpec.letter(foldAnglesDeg: ridgeDeg)
        for (c, a) in zip(s.creasePositions, ridgeDeg) {
            s.bends.append(Bend(from: c - flank, to: c, turnDeg: -a / 2))
            s.bends.append(Bend(from: c, to: c + flank, turnDeg: -a / 2))
        }
        return s
    }
    /// US Letter folded into equal panels, one fold angle per crease.
    public static func letter(foldAnglesDeg: [Double]) -> SheetSpec {
        var s = SheetSpec()
        let n = foldAnglesDeg.count + 1
        s.creasePositions = (1..<n).map { s.length * Double($0) / Double(n) }
        s.foldAnglesDeg = foldAnglesDeg
        return s
    }
}

public struct FoldedSheet {
    public let spec: SheetSpec
    public let offset: Vec3
    /// Profile vertices in the x–z plane and the paper distance s at each.
    public let px: [Double]
    public let pz: [Double]
    public let ps: [Double]
    private let ux: [Double]
    private let uz: [Double]
    /// Segments in runs of `blockSize`, each with the box (in x and z) that holds it, so a
    /// ray can pass over the runs it cannot hit. A curved sheet has over a hundred segments.
    private static let blockSize = 8
    private let boxes: [(x0: Double, x1: Double, z0: Double, z1: Double)]

    public init(_ spec: SheetSpec, offset: Vec3 = .zero) {
        precondition(spec.creasePositions.count == spec.foldAnglesDeg.count)
        self.spec = spec
        self.offset = offset
        // Vertices: the ends, the creases, and steps along every bend.
        var cuts = [0.0] + spec.creasePositions + [spec.length]
        for b in spec.bends where b.to > b.from {
            let n = max(1, Int(((b.to - b.from) / max(1e-4, spec.bendStep)).rounded(.up)))
            for i in 0...n { cuts.append(b.from + (b.to - b.from) * Double(i) / Double(n)) }
        }
        cuts = cuts.filter { $0 >= 0 && $0 <= spec.length }.sorted()
        var s: [Double] = []
        for c in cuts where s.isEmpty || c - s[s.count - 1] > 1e-9 { s.append(c) }
        func headingAt(_ at: Double) -> Double {
            var h = 0.0
            for (c, a) in zip(spec.creasePositions, spec.foldAnglesDeg) where c < at { h += a }
            for b in spec.bends where b.to > b.from {
                h += b.turnDeg * min(1, max(0, (at - b.from) / (b.to - b.from)))
            }
            return h * Double.pi / 180
        }
        var x = [0.0], z = [0.0]
        for k in 0..<(s.count - 1) {
            let ds = s[k + 1] - s[k]
            let heading = headingAt(0.5 * (s[k] + s[k + 1]))
            x.append(x[k] + ds * Maths.cos(heading)); z.append(z[k] + ds * Maths.sin(heading))
        }
        // Level the sheet (both ends at the same height) and centre it.
        let tilt = Maths.atan2(z[z.count - 1], x[x.count - 1])
        let c = Maths.cos(-tilt), sn = Maths.sin(-tilt)
        var rx = [Double](), rz = [Double]()
        for k in 0..<x.count { rx.append(x[k] * c - z[k] * sn); rz.append(x[k] * sn + z[k] * c) }
        let mid = 0.5 * (rx[0] + rx[rx.count - 1])
        px = rx.map { $0 - mid }
        pz = rz
        ps = s
        var ux = [Double](), uz = [Double]()
        for k in 0..<(s.count - 1) {
            let len = s[k + 1] - s[k]
            ux.append((rx[k + 1] - rx[k]) / len); uz.append((rz[k + 1] - rz[k]) / len)
        }
        self.ux = ux; self.uz = uz
        var boxes: [(x0: Double, x1: Double, z0: Double, z1: Double)] = []
        var k = 0
        while k < s.count - 1 {
            let e = min(s.count - 1, k + FoldedSheet.blockSize)
            let xs = rx[k...e].map { $0 - mid }, zs = rz[k...e]
            boxes.append((xs.min()!, xs.max()!, zs.min()!, zs.max()!))
            k = e
        }
        self.boxes = boxes
    }

    public var panelCount: Int { ps.count - 1 }

    /// World point at paper coordinates (s across the creases, t along them).
    public func point(s: Double, t: Double) -> Vec3 {
        var k = 0
        while k < panelCount - 1 && s >= ps[k + 1] { k += 1 }
        let ds = s - ps[k]
        return Vec3(px[k] + ds * ux[k], t - 0.5 * spec.width, pz[k] + ds * uz[k]) + offset
    }

    /// First hit of a ray with the sheet.
    @inline(__always)
    public func intersect(origin: Vec3, direction v: Vec3) -> (lambda: Double, s: Double, t: Double)? {
        let q = origin - offset
        var bestL = Double.infinity, bestS = 0.0, bestT = 0.0
        var skip = 0
        let few = panelCount <= FoldedSheet.blockSize
        for k in 0..<panelCount {
            if !few && k % FoldedSheet.blockSize == 0 {
                // Does the ray, seen along the creases, pass through this run's box?
                let b = boxes[k / FoldedSheet.blockSize]
                var lo = 0.0, hi = bestL, miss = false
                if abs(v.x) > 1e-14 {
                    let a = (b.x0 - q.x) / v.x, c = (b.x1 - q.x) / v.x
                    lo = max(lo, min(a, c)); hi = min(hi, max(a, c))
                } else if q.x < b.x0 || q.x > b.x1 { miss = true }
                if abs(v.z) > 1e-14 {
                    let a = (b.z0 - q.z) / v.z, c = (b.z1 - q.z) / v.z
                    lo = max(lo, min(a, c)); hi = min(hi, max(a, c))
                } else if q.z < b.z0 || q.z > b.z1 { miss = true }
                if miss || lo > hi + 1e-12 { skip = k + FoldedSheet.blockSize }
            }
            if k < skip { continue }
            let det = ux[k] * v.z - uz[k] * v.x
            if abs(det) < 1e-14 { continue }
            let ea = px[k] - q.x, eb = pz[k] - q.z
            let lambda = (ux[k] * eb - uz[k] * ea) / det
            if lambda <= 0 || lambda >= bestL { continue }
            let mu = (v.x * eb - v.z * ea) / det
            if mu < 0 || mu > ps[k + 1] - ps[k] { continue }
            let y = q.y + lambda * v.y
            if abs(y) > 0.5 * spec.width { continue }
            bestL = lambda; bestS = ps[k] + mu; bestT = y + 0.5 * spec.width
        }
        return bestL.isFinite ? (bestL, bestS, bestT) : nil
    }

    /// End points of each true crease line in world coordinates.
    public var creaseLines: [(Vec3, Vec3)] {
        spec.creasePositions.map { (point(s: $0, t: 0), point(s: $0, t: spec.width)) }
    }
}

/// What is printed on the sheet: a 10 mm grid plus rows of dashes standing in for text.
/// Text rows run along the creases, as lines of a letter folded in thirds do.
public enum SheetPattern {
    public static let gridSpacing = 0.010
    public static let lineHalfWidth = 0.0008

    /// Ink density 0…1 at paper coordinates.
    public static func ink(s: Double, t: Double) -> Double {
        let g = gridSpacing
        let ds = abs(s - (s / g).rounded() * g), dt = abs(t - (t / g).rounded() * g)
        var ink = max(0, 1 - min(ds, dt) / lineHalfWidth)
        // "Text": dashes centred between grid lines, running along t.
        let row = (s / g).rounded(.down)
        let off = abs(s - (row + 0.5) * g)
        if off < 0.0009 {
            let word = Int((t / 0.004).rounded(.down))
            var hsh = UInt64(bitPattern: Int64(word &* 7919 &+ Int(row) &* 104_729))
            hsh = (hsh ^ (hsh >> 13)) &* 0x9E37_79B9_7F4A_7C15
            if (hsh >> 40) % 4 != 0 { ink = max(ink, 0.8 * (1 - off / 0.0009)) }
        }
        return ink
    }
}

public struct SyntheticConfig {
    public var sheet = SheetSpec.letter(foldAnglesDeg: [30, -30])
    // Camera, in the capture format's terms.
    public var referenceWidth = 1920
    public var referenceHeight = 1440
    public var fx = 1450.0
    public var fy = 1450.0
    public var cx = 960.0
    public var cy = 720.0
    public var depthWidth = 256
    public var depthHeight = 192
    /// Camera distance from the sheet centre, meters.
    public var distance = 0.35
    /// Tilt of the viewing direction away from straight-down, and the compass direction
    /// of that tilt in the sheet plane, degrees.
    public var tiltDeg = 10.0
    public var tiltAzimuthDeg = 35.0
    /// Rotation of the image about the viewing direction. 0 puts the long side of the
    /// sheet along image x.
    public var rollDeg = 4.0
    /// Flat surface this far behind the sheet centre (a desk), or nil for empty space
    /// (depth 0 = no reading).
    public var backgroundDistance: Double? = nil

    // Burst.
    public var frameCount = 60
    public var framesPerSecond = 60.0
    /// Hand shake: per-frame camera jitter around the nominal pose.
    public var shakeTranslationSigma = 0.002
    public var shakeRotationSigmaDeg = 0.3
    /// Tracking error: the pose written to capture.json differs from the true pose by
    /// this much (independent per frame) plus a steady drift.
    public var poseErrorTranslationSigma = 0.0
    public var poseErrorRotationSigmaDeg = 0.0
    public var poseDriftPerFrame = Vec3.zero
    /// The phone moved on purpose: the camera circles its nominal position in the sheet's
    /// plane at this radius, meters, `sweepTurns` times over the burst, without turning.
    /// 0: held still (hand shake only).
    public var sweepRadius = 0.0
    public var sweepTurns = 1.0
    /// Depth error that follows the viewpoint, as real fill-in between projected dots
    /// does: a smooth pattern across the image, of this size (meters) when the camera is
    /// one `sweepRadius` from its nominal position, and reversed on the opposite side.
    public var viewBias = 0.0

    // Depth noise.
    public var noiseSigma = 0.003
    /// 0 = independent per pixel. Larger values blur the noise field over about this
    /// many pixels (then rescale to `noiseSigma`), mimicking a depth map upsampled from
    /// a sparse dot pattern.
    public var noiseCorrelationRadius = 0
    /// 0 = the depth map is as sharp as the paper. Larger values smooth each depth map
    /// over about this many pixels before the noise goes on (a box blur of this radius,
    /// twice), as the sensor does when it fills a map in from a few hundred true dots:
    /// a sharp crease comes out rounded. Only the sheet's own pixels are smoothed, with
    /// each other; where paper meets table is another matter.
    public var depthSmoothingRadius = 0
    /// Depth error that is the same in every frame: offset plus a part proportional to
    /// distance from 0.35 m.
    public var biasOffset = 0.0
    public var biasPerMeter = 0.0
    public var dropoutRate = 0.0

    // The page moving during the burst.
    /// From this frame on the sheet is lifted by `moveLift` and each fold opens by
    /// `moveFoldDeltaDeg`. Nil: the page holds still.
    public var moveAtFrame: Int? = nil
    public var moveLift = 0.0
    public var moveFoldDeltaDeg = 0.0

    // Still photo.
    public var stillWidth = 1008
    public var stillHeight = 756
    /// The depth frame whose pose the still shares; nil for no still.
    public var stillFrame: Int? = 0
    /// Depth frames at which further photos are taken (as stills 1, 2, …), for testing
    /// what parallax between photos tells. Needs `stillFrame`.
    public var extraStillFrames: [Int] = []

    public var seed: UInt64 = 1
    /// What the sheet lies on or hangs in front of. Nil: nothing (a grey photo background
    /// and no depth there, or the bare plane of `backgroundDistance`).
    public var scene: SyntheticScene? = nil
    /// A sheet bent in more than one direction, in place of `sheet` (whose length and
    /// width are then ignored). It does not move during the burst.
    public var surface: SurfaceSheet? = nil
    public init() {}
}

public struct SyntheticCapture {
    public var config: SyntheticConfig
    public var manifest: CaptureManifest
    public var depthMaps: [[Float]]
    /// Where the camera really was (capture.json holds the reported pose).
    public var truePoses: [Mat4]
    public var reportedPoses: [Mat4]
    public var still: RGB8Image?
    public var stillTruePose: Mat4?
    public var stillIntrinsics: Intrinsics?
    /// The sheet as it was at the start of the burst.
    public var sheet: FoldedSheet
    /// The sheet when it is a `SyntheticConfig.surface`; `sheet` is then a flat one of
    /// the same size.
    public var surface: SurfaceSheet? = nil
    /// The photos taken at `SyntheticConfig.extraStillFrames`: stills 1, 2, … of the manifest.
    public var extraStills: [RGB8Image] = []

    public var depthIntrinsics: Intrinsics { manifest.depthFrames[0].depthIntrinsics }

    /// Where the sheet's four corners truly are in the still photo, pixels, going round:
    /// (s, t) = (0, 0), (length, 0), (length, width), (0, width).
    public var trueCornersInStill: [Vec2]? {
        guard let pose = stillTruePose, let k = stillIntrinsics else { return nil }
        let w2c = pose.inverseRigid
        let l = sheet.spec.length, w = sheet.spec.width
        var out: [Vec2] = []
        for (a, b) in [(0.0, 0.0), (l, 0.0), (l, w), (0.0, w)] {
            guard let uv = k.project(w2c.transformPoint(surface?.point(a, b) ?? sheet.point(s: a, t: b))) else { return nil }
            out.append(Vec2(uv.x, uv.y))
        }
        return out
    }
    /// Meters of paper one still-photo pixel covers at the sheet's middle.
    public var stillMetersPerPixel: Double? {
        guard let pose = stillTruePose, let k = stillIntrinsics else { return nil }
        return pose.inverseRigid.transformPoint(sheet.point(s: sheet.spec.length / 2, t: sheet.spec.width / 2)).z / k.fx
    }

    /// Writes a capture folder in the documented format. The still is written as PPM
    /// unless `encodeStill` supplies another encoding (e.g. JPEG on Apple platforms)
    /// under `stillFileName`. Depth is written as Float32 (format v1) unless
    /// `depthEncoding` says otherwise; the integer encoding makes the folder format v2.
    public func write(to folder: URL, stillFileName: String = "image_0000.ppm",
                      encodeStill: ((RGB8Image) -> Data?)? = nil,
                      depthEncoding: DepthEncoding = .float32) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var m = manifest
        m.depthEncoding = depthEncoding
        if depthEncoding != .float32 { m.formatVersion = max(m.formatVersion, 2) }
        for (i, f) in m.depthFrames.enumerated() {
            try writeDepthFile(depthMaps[i], to: folder.appendingPathComponent(f.depthFile),
                               encoding: depthEncoding)
        }
        if let img = still, !m.stills.isEmpty {
            if let encoded = encodeStill?(img) {
                m.stills[0].imageFile = stillFileName
                try encoded.write(to: folder.appendingPathComponent(stillFileName))
            } else {
                m.stills[0].imageFile = "image_0000.ppm"
                try img.ppmData().write(to: folder.appendingPathComponent("image_0000.ppm"))
            }
        }
        try m.encoded().write(to: folder.appendingPathComponent("capture.json"))
    }
}

/// Camera-to-world for a camera at `eye` looking at `target`, image x following
/// `rightHint` as nearly as it can.
public func lookAt(eye: Vec3, target: Vec3, rightHint: Vec3) -> Mat4 {
    let z = (target - eye).normalized
    let y = z.cross(rightHint).normalized
    let x = y.cross(z)
    return Mat4(r: Mat3(columns: x, y, z), t: eye)
}

/// Noise-free z-depth map of the sheet (and optional background plane at z = −distance).
public func renderDepth(sheet: FoldedSheet, cameraToWorld pose: Mat4, intrinsics k: Intrinsics,
                        width: Int, height: Int, backgroundDistance: Double? = nil,
                        sheetPresent: Bool = true) -> [Float] {
    var out = [Float](repeating: 0, count: width * height)
    for v in 0..<height {
        for u in 0..<width {
            let dir = pose.r * k.ray(u: Double(u), v: Double(v))
            if sheetPresent, let hit = sheet.intersect(origin: pose.t, direction: dir) {
                out[v * width + u] = Float(hit.lambda)
            } else if let bd = backgroundDistance, dir.z < -1e-9 {
                let l = (-bd - pose.t.z) / dir.z
                if l > 0 { out[v * width + u] = Float(l) }
            }
        }
    }
    return out
}

/// Photo of the printed sheet on a grey background.
public func renderPhoto(sheet: FoldedSheet, cameraToWorld pose: Mat4, intrinsics k: Intrinsics,
                        width: Int, height: Int) -> RGB8Image {
    var img = RGB8Image(width: width, height: height, fill: (96, 96, 100))
    img.pixels.withUnsafeMutableBufferPointer { dst in
        for v in 0..<height {
            for u in 0..<width {
                let dir = pose.r * k.ray(u: Double(u), v: Double(v))
                guard let hit = sheet.intersect(origin: pose.t, direction: dir) else { continue }
                let ink = SheetPattern.ink(s: hit.s, t: hit.t)
                let lum = UInt8(max(0, min(255, (238 - 208 * ink).rounded())))
                let i = (v * width + u) * 3
                dst[i] = lum; dst[i + 1] = lum; dst[i + 2] = lum
            }
        }
    }
    return img
}

// MARK: - Scenes: a page on a desk, a page on a notice board

/// What the sheet lies on (a desk) or hangs in front of (a notice board), for testing
/// page edge finding. The surface is a plane under the sheet's lowest point.
public struct SyntheticScene {
    public enum Kind { case desk, board }
    public var kind = Kind.desk
    /// Gap between the sheet's lowest point and the surface, meters. A flat sheet on a
    /// desk has none; a flyer pinned over others stands a few millimetres off.
    public var standoff = 0.0
    /// Other rectangles on the surface: sheets of paper of several colours with print
    /// on them, at slight angles, some partly behind the page.
    public var otherSheets = 0
    /// False: the surface and the other sheets, and no page at all.
    public var pagePresent = true
    /// White border around the print, meters.
    public var printMargin = 0.012
    /// Paper colour, 0…255.
    public var paper: (Double, Double, Double) = (228, 226, 220)
    /// Panels tilted from the light come out darker or lighter, as a folded page's do.
    public var shading = true
    /// If set, each panel's brightness as given (1 for a panel lying flat in the light),
    /// whatever its tilt: real light is seldom overhead, and a crease pressed nearly
    /// flat can still show as a clear step in brightness.
    public var panelBrightness: [Double]? = nil
    /// If set, what is printed on the page in place of the stock pattern: ink 0…1 at a
    /// point of the paper (s along its length, t along its width, meters).
    public var ink: ((_ s: Double, _ t: Double) -> Double)? = nil
    public init() {}

    public static func desk(otherSheets: Int = 2) -> SyntheticScene {
        var s = SyntheticScene(); s.kind = .desk; s.otherSheets = otherSheets; return s
    }
    public static func board(otherSheets: Int = 12, standoff: Double = 0.006) -> SyntheticScene {
        var s = SyntheticScene(); s.kind = .board; s.otherSheets = otherSheets; s.standoff = standoff; return s
    }
}

/// Smooth noise in 0…1 from a hash of the lattice points around (x, y).
private func valueNoise(_ x: Double, _ y: Double, seed: UInt64) -> Double {
    func h(_ i: Int, _ j: Int) -> Double {
        var v = UInt64(bitPattern: Int64(i &* 73_856_093 ^ j &* 19_349_663)) &+ seed &* 0x9E37_79B9_7F4A_7C15
        v = (v ^ (v >> 31)) &* 0xBF58_476D_1CE4_E5B9
        v = (v ^ (v >> 29)) &* 0x94D0_49BB_1331_11EB
        return Double((v >> 40) & 0xFFFF) / 65535
    }
    let fx = x.rounded(.down), fy = y.rounded(.down)
    let i = Int(fx), j = Int(fy)
    var ax = x - fx, ay = y - fy
    ax = ax * ax * (3 - 2 * ax); ay = ay * ay * (3 - 2 * ay)
    return (h(i, j) * (1 - ax) + h(i + 1, j) * ax) * (1 - ay) + (h(i, j + 1) * (1 - ax) + h(i + 1, j + 1) * ax) * ay
}

/// One of the other sheets on the surface.
private struct OtherSheet {
    var cx: Double, cy: Double, halfW: Double, halfH: Double, cosA: Double, sinA: Double
    var colour: (Double, Double, Double)
    var ink: (Double, Double, Double)
    var rowSpacing: Double
}

private func otherSheets(for scene: SyntheticScene, seed: UInt64) -> [OtherSheet] {
    var rng = SeededRNG(seed: seed &* 2_654_435_761 &+ 17)
    let colours: [(Double, Double, Double)] = [(232, 230, 224), (236, 204, 60), (226, 150, 170), (120, 160, 210),
                                               (70, 60, 110), (232, 230, 224), (150, 200, 140), (40, 40, 44)]
    var out: [OtherSheet] = []
    for _ in 0..<scene.otherSheets {
        let c = colours[Int(rng.uniform() * Double(colours.count)) % colours.count]
        let lum = 0.3 * c.0 + 0.6 * c.1 + 0.1 * c.2
        let angle = (rng.uniform() - 0.5) * 14 * Double.pi / 180
        var cx = (rng.uniform() - 0.5) * 0.62, cy = (rng.uniform() - 0.5) * 0.48
        // A desk keeps its other things off the middle, where the page lies.
        if scene.kind == .desk {
            let side = rng.uniform() < 0.5 ? -1.0 : 1.0
            cx = side * (0.17 + rng.uniform() * 0.12)
        }
        out.append(OtherSheet(cx: cx, cy: cy,
                              halfW: 0.035 + rng.uniform() * 0.08, halfH: 0.035 + rng.uniform() * 0.08,
                              cosA: Maths.cos(angle), sinA: Maths.sin(angle), colour: c,
                              ink: lum > 120 ? (40, 40, 50) : (235, 235, 225),
                              rowSpacing: 0.006 + rng.uniform() * 0.012))
    }
    return out
}

/// Photo of the sheet in its scene.
public func renderScenePhoto(sheet: FoldedSheet, scene: SyntheticScene, surfaceZ: Double, seed: UInt64,
                             cameraToWorld pose: Mat4, intrinsics k: Intrinsics, width: Int, height: Int) -> RGB8Image {
    var img = RGB8Image(width: width, height: height, fill: (20, 20, 22))
    let others = otherSheets(for: scene, seed: seed)
    let light = Vec3(0.25, 0.18, 1).normalized
    // Brightness of each panel, 1 for one lying flat.
    var panelLight = [Double](repeating: 1, count: sheet.panelCount)
    if scene.shading {
        for j in 0..<sheet.panelCount {
            let len = sheet.ps[j + 1] - sheet.ps[j]
            let ux = (sheet.px[j + 1] - sheet.px[j]) / len, uz = (sheet.pz[j + 1] - sheet.pz[j]) / len
            let n = Vec3(-uz, 0, ux)
            panelLight[j] = max(0.55, min(1.12, n.dot(light) / light.z))
        }
    }
    if let given = scene.panelBrightness, given.count == sheet.panelCount { panelLight = given }
    func surface(_ x: Double, _ y: Double) -> (Double, Double, Double) {
        // The topmost other sheet, if any.
        for o in others.reversed() {
            let dx = x - o.cx, dy = y - o.cy
            let a = dx * o.cosA + dy * o.sinA, b = -dx * o.sinA + dy * o.cosA
            guard abs(a) <= o.halfW, abs(b) <= o.halfH else { continue }
            // Rows of print, clear of a margin.
            if abs(a) < o.halfW - 0.008, abs(b) < o.halfH - 0.008 {
                let row = (b / o.rowSpacing).rounded()
                if abs(b - row * o.rowSpacing) < 0.0009, valueNoise(a * 180, row * 7.3, seed: seed) > 0.3 { return o.ink }
            }
            return o.colour
        }
        switch scene.kind {
        case .desk:
            // Wood: long grain along x, darker streaks.
            let grain = valueNoise(x * 14, y * 420, seed: seed), streak = valueNoise(x * 5, y * 60, seed: seed &+ 5)
            let f = 0.78 + 0.22 * grain - 0.18 * max(0, streak - 0.6)
            return (150 * f, 112 * f, 72 * f)
        case .board:
            // Cork: fine speckle.
            let a = valueNoise(x * 700, y * 700, seed: seed), b = valueNoise(x * 90, y * 90, seed: seed &+ 9)
            let f = 0.74 + 0.2 * a + 0.12 * b
            return (176 * f, 136 * f, 92 * f)
        }
    }
    let m = scene.printMargin, len = sheet.spec.length, wid = sheet.spec.width
    img.pixels.withUnsafeMutableBufferPointer { dst in
        for v in 0..<height {
            for u in 0..<width {
                let dir = pose.r * k.ray(u: Double(u), v: Double(v))
                var c: (Double, Double, Double)
                if scene.pagePresent, let hit = sheet.intersect(origin: pose.t, direction: dir) {
                    let printed = hit.s >= m && hit.s <= len - m && hit.t >= m && hit.t <= wid - m
                    let ink = printed ? (scene.ink ?? SheetPattern.ink)(hit.s, hit.t) : 0
                    var j = 0
                    while j < sheet.panelCount - 1 && hit.s >= sheet.ps[j + 1] { j += 1 }
                    let f = panelLight[j] * (1 - 0.87 * ink)
                    c = (scene.paper.0 * f, scene.paper.1 * f, scene.paper.2 * f)
                } else if dir.z < -1e-9 {
                    let l = (surfaceZ - pose.t.z) / dir.z
                    guard l > 0 else { continue }
                    c = surface(pose.t.x + l * dir.x, pose.t.y + l * dir.y)
                } else { continue }
                let i = (v * width + u) * 3
                dst[i] = UInt8(max(0, min(255, c.0.rounded())))
                dst[i + 1] = UInt8(max(0, min(255, c.1.rounded())))
                dst[i + 2] = UInt8(max(0, min(255, c.2.rounded())))
            }
        }
    }
    return img
}

public func makeSyntheticCapture(_ cfg: SyntheticConfig) -> SyntheticCapture {
    var rng = SeededRNG(seed: cfg.seed)
    var flatSpec = SheetSpec()
    if let f = cfg.surface { flatSpec.length = f.length; flatSpec.width = f.width }
    let sheet = FoldedSheet(cfg.surface == nil ? cfg.sheet : flatSpec)
    // A scene puts its surface under the sheet's lowest point.
    let surfaceZ = cfg.scene.map { (sheet.pz.min() ?? 0) - $0.standoff }
    let backgroundDistance = surfaceZ.map { -$0 } ?? cfg.backgroundDistance
    let pageShown = cfg.scene?.pagePresent ?? true
    let sheetPresent = pageShown && cfg.surface == nil
    var movedSpec = cfg.sheet
    movedSpec.foldAnglesDeg = movedSpec.foldAnglesDeg.map { $0 - ($0 >= 0 ? 1 : -1) * cfg.moveFoldDeltaDeg }
    let movedSheet = FoldedSheet(movedSpec, offset: Vec3(0, 0, cfg.moveLift))

    let ref = Intrinsics(fx: cfg.fx, fy: cfg.fy, cx: cfg.cx, cy: cfg.cy)
    let kd = ref.scaled(fromWidth: Double(cfg.referenceWidth), height: Double(cfg.referenceHeight),
                        toWidth: Double(cfg.depthWidth), height: Double(cfg.depthHeight))
    let rad = Double.pi / 180
    let az = cfg.tiltAzimuthDeg * rad
    let eyeDir = Mat3.rotation(axis: Vec3(Maths.cos(az), Maths.sin(az), 0), angle: cfg.tiltDeg * rad) * Vec3(0, 0, 1)
    let nominal = lookAt(eye: eyeDir * cfg.distance, target: .zero,
                         rightHint: Vec3(Maths.cos(cfg.rollDeg * rad), Maths.sin(cfg.rollDeg * rad), 0))

    func gaussVec(_ sigma: Double) -> Vec3 {
        Vec3(rng.gaussian() * sigma, rng.gaussian() * sigma, rng.gaussian() * sigma)
    }

    var truePoses: [Mat4] = [], reported: [Mat4] = [], maps: [[Float]] = [], records: [DepthFrameRecord] = []
    let n = cfg.depthWidth * cfg.depthHeight
    for i in 0..<cfg.frameCount {
        let shakeR = Mat3.rotation(gaussVec(cfg.shakeRotationSigmaDeg * rad))
        let phase = 2 * Double.pi * cfg.sweepTurns * Double(i) / Double(max(1, cfg.frameCount))
        let sweep = Vec3(Maths.cos(phase), Maths.sin(phase), 0) * cfg.sweepRadius
        let truePose = Mat4(r: nominal.r * shakeR, t: nominal.t + sweep + gaussVec(cfg.shakeTranslationSigma))
        let errR = Mat3.rotation(gaussVec(cfg.poseErrorRotationSigmaDeg * rad))
        let rep = Mat4(r: truePose.r * errR,
                       t: truePose.t + gaussVec(cfg.poseErrorTranslationSigma) + cfg.poseDriftPerFrame * Double(i))
        let moved = cfg.moveAtFrame.map { i >= $0 } ?? false
        var depth = renderDepth(sheet: moved ? movedSheet : sheet, cameraToWorld: truePose, intrinsics: kd,
                                width: cfg.depthWidth, height: cfg.depthHeight,
                                backgroundDistance: backgroundDistance, sheetPresent: sheetPresent)
        if let f = cfg.surface, pageShown {
            let seen = renderSurface(f, cameraToWorld: truePose, intrinsics: kd, width: cfg.depthWidth, height: cfg.depthHeight)
            for j in 0..<n where seen.z[j] > 0 { depth[j] = seen.z[j] }
        }
        if cfg.depthSmoothingRadius > 0, pageShown {
            // Which pixels show the sheet: with a table behind it, depth alone cannot say.
            var onSheet = [Bool](repeating: false, count: n)
            if let f = cfg.surface {
                let seen = renderSurface(f, cameraToWorld: truePose, intrinsics: kd, width: cfg.depthWidth, height: cfg.depthHeight)
                for j in 0..<n { onSheet[j] = seen.z[j] > 0 }
            } else if backgroundDistance != nil {
                let alone = renderDepth(sheet: moved ? movedSheet : sheet, cameraToWorld: truePose, intrinsics: kd,
                                        width: cfg.depthWidth, height: cfg.depthHeight)
                for j in 0..<n { onSheet[j] = alone[j] > 0 }
            } else {
                for j in 0..<n { onSheet[j] = depth[j] > 0 }
            }
            depth = smoothedDepth(depth, among: onSheet, width: cfg.depthWidth, height: cfg.depthHeight,
                                  radius: cfg.depthSmoothingRadius)
        }
        // Noise field.
        var noise = [Double](repeating: 0, count: n)
        for j in 0..<n { noise[j] = rng.gaussian() }
        if cfg.noiseCorrelationRadius > 0 {
            noise = boxBlur(noise, width: cfg.depthWidth, height: cfg.depthHeight, radius: cfg.noiseCorrelationRadius)
            noise = boxBlur(noise, width: cfg.depthWidth, height: cfg.depthHeight, radius: cfg.noiseCorrelationRadius)
            var ss = 0.0
            for j in 0..<n { ss += noise[j] * noise[j] }
            let scale = 1 / max(1e-12, (ss / Double(n)).squareRoot())
            for j in 0..<n { noise[j] *= scale }
        }
        for j in 0..<n where depth[j] > 0 {
            if cfg.dropoutRate > 0 && rng.uniform() < cfg.dropoutRate { depth[j] = 0; continue }
            let d = Double(depth[j])
            var view = 0.0
            if cfg.viewBias != 0 && cfg.sweepRadius > 0 {
                let u = Double(j % cfg.depthWidth) / Double(cfg.depthWidth)
                let v = Double(j / cfg.depthWidth) / Double(cfg.depthHeight)
                view = cfg.viewBias * (Maths.cos(phase) * Maths.cos(2 * Double.pi * u) + Maths.sin(phase) * Maths.cos(2 * Double.pi * v))
            }
            depth[j] = Float(d + noise[j] * cfg.noiseSigma + cfg.biasOffset + cfg.biasPerMeter * (d - 0.35) + view)
        }
        truePoses.append(truePose); reported.append(rep); maps.append(depth)
        records.append(DepthFrameRecord(
            index: i, timestamp: 1000 + Double(i) / cfg.framesPerSecond,
            depthFile: String(format: "depth_%04d.bin", i), confidenceFile: nil, previewFile: nil,
            depthWidth: cfg.depthWidth, depthHeight: cfg.depthHeight, intrinsics: ref.rowMajor,
            intrinsicsReferenceWidth: cfg.referenceWidth, intrinsicsReferenceHeight: cfg.referenceHeight,
            cameraToWorld: rep.rowMajor, trackingState: "normal"))
    }

    var still: RGB8Image?
    var stills: [StillRecord] = []
    var stillPose: Mat4?
    var stillK: Intrinsics?
    let ks = ref.scaled(fromWidth: Double(cfg.referenceWidth), height: Double(cfg.referenceHeight),
                        toWidth: Double(cfg.stillWidth), height: Double(cfg.stillHeight))
    /// The photo taken at depth frame `sf`.
    func shoot(_ sf: Int) -> RGB8Image {
        let moved = cfg.moveAtFrame.map { sf >= $0 } ?? false
        if let f = cfg.surface {
            // The table (or grey) without the page, then the sheet drawn over it.
            var scene = cfg.scene ?? SyntheticScene()
            let shown = scene.pagePresent
            scene.pagePresent = false
            var img = cfg.scene != nil
                ? renderScenePhoto(sheet: sheet, scene: scene, surfaceZ: surfaceZ ?? 0, seed: cfg.seed,
                                   cameraToWorld: truePoses[sf], intrinsics: ks, width: cfg.stillWidth, height: cfg.stillHeight)
                : RGB8Image(width: cfg.stillWidth, height: cfg.stillHeight, fill: (96, 96, 100))
            if shown {
                let seen = renderSurface(f, cameraToWorld: truePoses[sf], intrinsics: ks, width: cfg.stillWidth, height: cfg.stillHeight)
                let m = scene.printMargin
                for j in 0..<(cfg.stillWidth * cfg.stillHeight) where seen.z[j] > 0 {
                    let s = Double(seen.s[j]), t = Double(seen.t[j])
                    let printed = s >= m && s <= f.length - m && t >= m && t <= f.width - m
                    let ink = printed ? (scene.ink ?? SheetPattern.ink)(s, t) : 0
                    let light = (scene.shading ? Double(seen.light[j]) : 1) * (1 - 0.87 * ink)
                    img.pixels[j * 3] = UInt8(max(0, min(255, (scene.paper.0 * light).rounded())))
                    img.pixels[j * 3 + 1] = UInt8(max(0, min(255, (scene.paper.1 * light).rounded())))
                    img.pixels[j * 3 + 2] = UInt8(max(0, min(255, (scene.paper.2 * light).rounded())))
                }
            }
            return img
        } else if let scene = cfg.scene, let z = surfaceZ {
            return renderScenePhoto(sheet: moved ? movedSheet : sheet, scene: scene, surfaceZ: z, seed: cfg.seed,
                                    cameraToWorld: truePoses[sf], intrinsics: ks,
                                    width: cfg.stillWidth, height: cfg.stillHeight)
        } else {
            return renderPhoto(sheet: moved ? movedSheet : sheet, cameraToWorld: truePoses[sf], intrinsics: ks,
                               width: cfg.stillWidth, height: cfg.stillHeight)
        }
    }
    func record(_ index: Int, _ sf: Int) -> StillRecord {
        StillRecord(index: index, timestamp: records[sf].timestamp, imageFile: String(format: "image_%04d.ppm", index),
                    imageWidth: cfg.stillWidth, imageHeight: cfg.stillHeight,
                    intrinsics: ks.rowMajor, intrinsicsReferenceWidth: cfg.stillWidth,
                    intrinsicsReferenceHeight: cfg.stillHeight,
                    cameraToWorld: reported[sf].rowMajor)
    }
    var extraStills: [RGB8Image] = []
    if let sf = cfg.stillFrame, sf < cfg.frameCount {
        still = shoot(sf)
        stillPose = truePoses[sf]
        stillK = ks
        stills.append(record(0, sf))
        // More photos of the same burst, for what parallax between photos can tell.
        for sf in cfg.extraStillFrames where sf >= 0 && sf < cfg.frameCount {
            extraStills.append(shoot(sf))
            stills.append(record(stills.count, sf))
        }
    }
    let manifest = CaptureManifest(source: "arkit", label: "synthetic",
                                   notes: "Generated by FlattenKit; not a real capture.",
                                   createdAt: "2026-01-01T00:00:00Z", deviceModel: "synthetic",
                                   systemVersion: "0", depthFrames: records, stills: stills)
    return SyntheticCapture(config: cfg, manifest: manifest, depthMaps: maps, truePoses: truePoses,
                            reportedPoses: reported, still: still, stillTruePose: stillPose,
                            stillIntrinsics: stillK, sheet: sheet, surface: cfg.surface, extraStills: extraStills)
}

/// `depth` with the pixels marked in `among` smoothed with each other: a box blur of
/// `radius`, twice, which is a tent 2 × `radius` + 1 pixels wide at half height. The
/// other pixels are left as they are and lend nothing.
func smoothedDepth(_ depth: [Float], among: [Bool], width: Int, height: Int, radius: Int) -> [Float] {
    var value = [Double](repeating: 0, count: depth.count)
    var cover = [Double](repeating: 0, count: depth.count)
    for i in depth.indices where among[i] && depth[i] > 0 { value[i] = Double(depth[i]); cover[i] = 1 }
    for _ in 0..<2 {
        value = boxBlur(value, width: width, height: height, radius: radius)
        cover = boxBlur(cover, width: width, height: height, radius: radius)
    }
    var out = depth
    for i in depth.indices where among[i] && depth[i] > 0 && cover[i] > 1e-9 { out[i] = Float(value[i] / cover[i]) }
    return out
}

func boxBlur(_ src: [Double], width: Int, height: Int, radius: Int) -> [Double] {
    var tmp = [Double](repeating: 0, count: src.count)
    var out = tmp
    let norm = 1 / Double(2 * radius + 1)
    for v in 0..<height {
        var acc = 0.0
        for u in -radius...radius { acc += src[v * width + min(width - 1, max(0, u))] }
        for u in 0..<width {
            tmp[v * width + u] = acc * norm
            acc += src[v * width + min(width - 1, u + radius + 1)] - src[v * width + max(0, u - radius)]
        }
    }
    for u in 0..<width {
        var acc = 0.0
        for v in -radius...radius { acc += tmp[min(height - 1, max(0, v)) * width + u] }
        for v in 0..<height {
            out[v * width + u] = acc * norm
            acc += tmp[min(height - 1, v + radius + 1) * width + u] - tmp[max(0, v - radius) * width + u]
        }
    }
    return out
}

// MARK: - Scoring a fit against the known sheet

public struct TruthComparison {
    public var panelCountCorrect = false
    /// Per true crease: largest distance from its two ends to the nearest fitted crease
    /// line, meters. Empty if the panel count is wrong.
    public var creasePositionErrors: [Double] = []
    /// Per true crease: fitted minus true fold angle, degrees.
    public var foldAngleErrorsDeg: [Double] = []
    /// Per panel between two creases: fitted minus true width, meters. Unlike the crease
    /// positions this does not depend on where the tracker thinks the world origin is.
    public var panelWidthErrors: [Double] = []
    /// Largest departure from straight of a printed line after flattening, meters
    /// (geometric: photo ray → fitted surface → unfold). Nil without a still.
    public var lineStraightness: Double?
    /// Largest relative error in the flattened length of those lines.
    public var lengthError: Double?
    public init() {}

    public var maxCreaseError: Double { creasePositionErrors.max() ?? 0 }
    public var maxAngleErrorDeg: Double { foldAngleErrorsDeg.map { abs($0) }.max() ?? 0 }
    public var maxPanelWidthError: Double { panelWidthErrors.map { abs($0) }.max() ?? 0 }
}

/// Distance from `p` to the infinite line through `a` with unit direction `d`.
public func distanceToLine(_ p: Vec3, point a: Vec3, direction d: Vec3) -> Double {
    let q = p - a
    return (q - d * q.dot(d)).length
}

/// Largest perpendicular departure of 2D points from their total-least-squares line.
public func maxDeviationFromLine(_ pts: [Vec2]) -> Double {
    guard pts.count >= 3 else { return 0 }
    var mx = 0.0, my = 0.0
    for p in pts { mx += p.x; my += p.y }
    mx /= Double(pts.count); my /= Double(pts.count)
    var sxx = 0.0, sxy = 0.0, syy = 0.0
    for p in pts { sxx += (p.x - mx) * (p.x - mx); sxy += (p.x - mx) * (p.y - my); syy += (p.y - my) * (p.y - my) }
    let ang = 0.5 * Maths.atan2(2 * sxy, sxx - syy)
    let nx = -Maths.sin(ang), ny = Maths.cos(ang)
    var worst = 0.0
    for p in pts { worst = max(worst, abs((p.x - mx) * nx + (p.y - my) * ny)) }
    return worst
}

/// Compares a fit (in world coordinates) with the sheet that generated the data.
/// `stillPoseUsed` is the pose the pipeline believes the still was taken from;
/// `stillPoseTrue` is where it really was.
public func compareWithTruth(fit: FoldFitResult, sheet: FoldedSheet,
                             stillPoseTrue: Mat4? = nil, stillPoseUsed: Mat4? = nil) -> TruthComparison {
    var out = TruthComparison()
    let lines = sheet.creaseLines
    out.panelCountCorrect = fit.creases.count == lines.count
    if out.panelCountCorrect {
        for (i, line) in lines.enumerated() {
            let mid = (line.0 + line.1) * 0.5
            guard let c = fit.creases.min(by: {
                distanceToLine(mid, point: $0.midpoint, direction: $0.direction)
                    < distanceToLine(mid, point: $1.midpoint, direction: $1.direction)
            }) else { continue }
            out.creasePositionErrors.append(max(distanceToLine(line.0, point: c.midpoint, direction: c.direction),
                                                distanceToLine(line.1, point: c.midpoint, direction: c.direction)))
            out.foldAngleErrorsDeg.append(c.foldAngleDeg - sheet.spec.foldAnglesDeg[i])
        }
    }
    if out.panelCountCorrect && lines.count >= 2 {
        let fitted = fit.creases.map { $0.flatS }.sorted()
        let truth = sheet.spec.creasePositions
        for i in 0..<(lines.count - 1) {
            out.panelWidthErrors.append((fitted[i + 1] - fitted[i]) - (truth[i + 1] - truth[i]))
        }
    }
    if let pt = stillPoseTrue, let pu = stillPoseUsed {
        let inv = pt.inverseRigid
        var worst = 0.0, worstLen = 0.0
        let fr = [0.1, 0.3, 0.5, 0.7, 0.9]
        let samples = 60
        for family in 0..<2 {
            for f in fr {
                var flat: [Vec2] = []
                for j in 0...samples {
                    let u = 0.03 + 0.94 * Double(j) / Double(samples)
                    let p = family == 0
                        ? sheet.point(s: u * sheet.spec.length, t: f * sheet.spec.width)
                        : sheet.point(s: f * sheet.spec.length, t: u * sheet.spec.width)
                    let cam = inv.transformPoint(p)
                    let ray = Vec3(cam.x / cam.z, cam.y / cam.z, 1)
                    guard let hit = fit.model.intersect(rayOrigin: pu.t, direction: pu.r * ray) else { continue }
                    flat.append(Vec2(hit.s, hit.t))
                }
                guard flat.count == samples + 1 else { worst = .infinity; continue }
                worst = max(worst, maxDeviationFromLine(flat))
                let a = flat[0], b = flat[samples]
                let len = ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
                let trueLen = 0.94 * (family == 0 ? sheet.spec.length : sheet.spec.width)
                worstLen = max(worstLen, abs(len - trueLen) / trueLen)
            }
        }
        out.lineStraightness = worst
        out.lengthError = worstLen
    }
    return out
}

// MARK: - Sheets bent in more than one direction

/// A sheet as any surface: where each point of the paper is in the world. The paper
/// coordinates are those of `FoldedSheet` (s along the length, t along the width), and a
/// sheet lying flat has point(s, t) = (s − length/2, t − width/2, 0).
public struct SurfaceSheet {
    public var length: Double
    public var width: Double
    public var point: (_ s: Double, _ t: Double) -> Vec3
    public init(length: Double, width: Double, point: @escaping (_ s: Double, _ t: Double) -> Vec3) {
        self.length = length; self.width = width; self.point = point
    }
}

/// A sheet bent as a cone about one point of the paper: every straight line of the paper
/// through that point (the apex) stays straight, and the sheet bends from line to line.
/// This is what paper does when one corner lifts, or when a pucker opens out from a
/// point. Nothing stretches: the surface is apex + r·γ(θ), with γ a curve on the unit
/// sphere traced at unit speed, r and θ the paper's polar coordinates about the apex.
public struct ConeSheetSpec: Equatable {
    public var length = 0.2794
    public var width = 0.2159
    /// The apex, in paper coordinates. Put it on the sheet's edge or outside it.
    public var apex = Vec2(0.1397, 0)
    /// The direction (degrees, in the paper, from the s axis) at which the sheet lies on
    /// the table. The bending is worked out from here both ways round.
    public var flatAtDeg = 90.0
    /// Between two directions the sheet curls up at a steady rate: `curl` is how fast γ
    /// turns out of its own plane (0 is flat; 1 turns a radian for each radian of θ).
    public struct Bend: Equatable {
        public var fromDeg: Double, toDeg: Double, curl: Double
        public init(fromDeg: Double, toDeg: Double, curl: Double) { self.fromDeg = fromDeg; self.toDeg = toDeg; self.curl = curl }
    }
    public var bends: [Bend] = []
    /// A sharp crease along the line at `atDeg`, folding by `angleDeg` (upward when
    /// positive). Only on the side of `flatAtDeg` towards larger angles.
    public struct Kink: Equatable {
        public var atDeg: Double, angleDeg: Double
        public init(atDeg: Double, angleDeg: Double) { self.atDeg = atDeg; self.angleDeg = angleDeg }
    }
    public var kinks: [Kink] = []
    public init() {}

    /// One corner lifted: the sheet lies flat but for the corner at (length, 0), which
    /// curls up until its tip is `lift` above the table.
    public static func liftedCorner(lift: Double, sectorDeg: Double = 52) -> ConeSheetSpec {
        var spec = ConeSheetSpec()
        var lo = 0.0, hi = 3.0
        for _ in 0..<40 {
            let mid = 0.5 * (lo + hi)
            spec.bends = [Bend(fromDeg: 0, toDeg: sectorDeg, curl: mid)]
            if spec.surface().point(spec.length, 0).z < lift { lo = mid } else { hi = mid }
        }
        return spec
    }

    /// Two corners lifted, each about its own line: the sheet curls in two directions.
    public static func twoCorners(lift: Double, sectorDeg: Double = 42) -> ConeSheetSpec {
        var spec = liftedCorner(lift: lift, sectorDeg: sectorDeg)
        spec.bends.append(Bend(fromDeg: 180 - sectorDeg, toDeg: 180, curl: spec.bends[0].curl))
        return spec
    }

    /// A pucker that opens out from the middle of one edge: a ridge crease along the
    /// line at 90°, a valley crease `halfWidthDeg` to each side, flat beyond. The ridge
    /// stands higher the further from the apex.
    public static func pucker(valleyDeg: Double = 30, halfWidthDeg: Double = 12) -> ConeSheetSpec {
        var spec = ConeSheetSpec()
        spec.flatAtDeg = 45
        let b = valleyDeg * Double.pi / 180, f = halfWidthDeg * Double.pi / 180
        // The ridge's fold, from the triangle the three creases make on the unit sphere.
        let top = 2 * Maths.atan(1 / (Maths.tan(b) * Maths.cos(f)))
        spec.kinks = [Kink(atDeg: 90 - halfWidthDeg, angleDeg: valleyDeg),
                      Kink(atDeg: 90, angleDeg: -(180 - top * 180 / Double.pi)),
                      Kink(atDeg: 90 + halfWidthDeg, angleDeg: valleyDeg)]
        return spec
    }

    public func surface() -> SurfaceSheet {
        // γ at every hundredth of a degree from −180° to 180°.
        let step = 0.01, count = 36_001
        let h = step * Double.pi / 180
        var gamma = [Vec3](repeating: .zero, count: count)
        func index(_ deg: Double) -> Int { max(0, min(count - 1, Int(((deg + 180) / step).rounded()))) }
        let startIdx = index(flatAtDeg)
        let a0 = (Double(startIdx) * step - 180) * Double.pi / 180
        let g0 = Vec3(Maths.cos(a0), Maths.sin(a0), 0), t0 = Vec3(-Maths.sin(a0), Maths.cos(a0), 0)
        func curl(_ deg: Double) -> Double {
            var k = 0.0
            for b in bends where deg >= b.fromDeg && deg <= b.toDeg { k += b.curl }
            return k
        }
        func derivative(_ g: Vec3, _ t: Vec3, _ k: Double) -> (Vec3, Vec3) { (t, -g + g.cross(t) * k) }
        func advance(_ g: inout Vec3, _ t: inout Vec3, by d: Double, curl k: Double) {
            let (dg1, dt1) = derivative(g, t, k)
            let (dg2, dt2) = derivative(g + dg1 * (d / 2), t + dt1 * (d / 2), k)
            g = (g + dg2 * d).normalized
            t = t + dt2 * d
            t = (t - g * t.dot(g)).normalized
        }
        gamma[startIdx] = g0
        var g = g0, t = t0
        for i in (startIdx + 1)..<count {
            let deg = Double(i) * step - 180
            advance(&g, &t, by: h, curl: curl(deg - step / 2))
            for kink in kinks where index(kink.atDeg) == i {
                let a = kink.angleDeg * Double.pi / 180
                t = (t * Maths.cos(a) + g.cross(t) * Maths.sin(a)).normalized
            }
            gamma[i] = g
        }
        g = g0; t = t0
        for i in stride(from: startIdx - 1, through: 0, by: -1) {
            let deg = Double(i) * step - 180
            advance(&g, &t, by: -h, curl: curl(deg + step / 2))
            gamma[i] = g
        }
        let apex = self.apex, length = self.length, width = self.width
        let apexWorld = Vec3(apex.x - length / 2, apex.y - width / 2, 0)
        return SurfaceSheet(length: length, width: width) { s, t in
            let dx = s - apex.x, dy = t - apex.y
            let r = (dx * dx + dy * dy).squareRoot()
            guard r > 1e-12 else { return apexWorld }
            let f = (Maths.atan2(dy, dx) * 180 / Double.pi + 180) / step
            let i = max(0, min(count - 2, Int(f.rounded(.down))))
            let a = f - Double(i)
            return apexWorld + (gamma[i] * (1 - a) + gamma[i + 1] * a).normalized * r
        }
    }
}

/// What a camera sees of a `SurfaceSheet`: for each pixel the depth along the camera's
/// axis (0 where the sheet is not seen), the paper coordinates there, and how the light
/// falls on it (1 for paper lying flat). The sheet is drawn as small triangles.
public func renderSurface(_ sheet: SurfaceSheet, cameraToWorld pose: Mat4, intrinsics k: Intrinsics,
                          width: Int, height: Int, step: Double = 0.002)
    -> (z: [Float], s: [Float], t: [Float], light: [Float]) {
    let nx = max(2, Int((sheet.length / step).rounded(.up)) + 1), ny = max(2, Int((sheet.width / step).rounded(.up)) + 1)
    let w2c = pose.inverseRigid
    var cam = [Vec3](repeating: .zero, count: nx * ny)
    var world = cam
    for j in 0..<ny {
        for i in 0..<nx {
            let p = sheet.point(sheet.length * Double(i) / Double(nx - 1), sheet.width * Double(j) / Double(ny - 1))
            world[j * nx + i] = p
            cam[j * nx + i] = w2c.transformPoint(p)
        }
    }
    var z = [Float](repeating: 0, count: width * height)
    var os = z, ot = z, ol = z
    let sun = Vec3(0.25, 0.18, 1).normalized
    func draw(_ ia: Int, _ ib: Int, _ ic: Int) {
        let a = cam[ia], b = cam[ib], c = cam[ic]
        guard a.z > 1e-6, b.z > 1e-6, c.z > 1e-6 else { return }
        let ax = k.fx * a.x / a.z + k.cx, ay = k.fy * a.y / a.z + k.cy
        let bx = k.fx * b.x / b.z + k.cx, by = k.fy * b.y / b.z + k.cy
        let cx = k.fx * c.x / c.z + k.cx, cy = k.fy * c.y / c.z + k.cy
        let area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
        guard abs(area) > 1e-12 else { return }
        let x0 = max(0, Int(min(ax, min(bx, cx)).rounded(.up))), x1 = min(width - 1, Int(max(ax, max(bx, cx)).rounded(.down)))
        let y0 = max(0, Int(min(ay, min(by, cy)).rounded(.up))), y1 = min(height - 1, Int(max(ay, max(by, cy)).rounded(.down)))
        guard x0 <= x1, y0 <= y1 else { return }
        var n = (world[ib] - world[ia]).cross(world[ic] - world[ia]).normalized
        if n.z < 0 { n = -n }
        let light = Float(max(0.55, min(1.12, n.dot(sun) / sun.z)))
        func st(_ i: Int) -> (Double, Double) {
            (sheet.length * Double(i % nx) / Double(nx - 1), sheet.width * Double(i / nx) / Double(ny - 1))
        }
        let sa = st(ia), sb = st(ib), sc = st(ic)
        for y in y0...y1 {
            for x in x0...x1 {
                let px = Double(x), py = Double(y)
                let wa = ((bx - px) * (cy - py) - (by - py) * (cx - px)) / area
                let wb = ((cx - px) * (ay - py) - (cy - py) * (ax - px)) / area
                let wc = 1 - wa - wb
                guard wa >= -1e-9, wb >= -1e-9, wc >= -1e-9 else { continue }
                // Depth is linear in the picture as its reciprocal.
                let inv = wa / a.z + wb / b.z + wc / c.z
                let depth = Float(1 / inv)
                let o = y * width + x
                if z[o] > 0 && z[o] <= depth { continue }
                z[o] = depth
                os[o] = Float((wa / a.z * sa.0 + wb / b.z * sb.0 + wc / c.z * sc.0) / inv)
                ot[o] = Float((wa / a.z * sa.1 + wb / b.z * sb.1 + wc / c.z * sc.1) / inv)
                ol[o] = light
            }
        }
    }
    for j in 0..<(ny - 1) {
        for i in 0..<(nx - 1) {
            let q = j * nx + i
            draw(q, q + 1, q + nx + 1)
            draw(q, q + nx + 1, q + nx)
        }
    }
    return (z, os, ot, ol)
}
