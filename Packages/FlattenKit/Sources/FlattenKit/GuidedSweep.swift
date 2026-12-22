import Foundation

// The guided sweep: once the page photo is taken, a short slide of the phone across
// the page records a few more photos from well-separated places, so that a later step
// can read the paper's height from how far the print shifts between them (parallax).
// Nothing here flattens, and the flattener does not use the sweep yet. These are the
// capture screen's pure parts:
//
//   - `SweepPlan.chooseDirection`: which way to slide. Parallax shows height along the
//     direction of motion, so the slide should run across the folds: across the depth
//     map's one clear crease or bend if there is one; diagonally when the relief has
//     no one direction (folds both ways) or the sheet looked crumpled; along the
//     page's long side when nothing is clear.
//   - `SweepPageFrame`: where the camera is, in millimetres on the page's plane.
//   - `SweepStillPicker`: which photos to keep: far enough apart, sharp, a few.
//   - `SweepAsk`: whether a rescan of a page asks for the sweep.
//
// Generic depth arithmetic only: nothing here knows what is printed on the page or
// how a test sheet is laid out.

public struct SweepTuning: Equatable {
    /// Direction: the page's relief (RMS height from one plane, after smoothing) must
    /// be at least this for a crease to count; below it the slide runs along the
    /// long side.
    public var minReliefMM = 1.5
    /// One direction is clear when the height gradients' coherence is at least this
    /// (0: every way alike, 1: all one way).
    public var minCoherence = 0.45
    /// Depth points farther than this from the plane are left out of the fit.
    public var maxPlaneDistanceMM = 40.0
    /// The height map is smoothed over this many depth pixels each way.
    public var smoothRadius = 2

    /// Photos: none kept nearer than this to another kept one (on the page's plane).
    public var minSpacingMM = 15.0
    /// When the slide ends short of the baseline, one closing photo is asked for if
    /// the phone has gone at least this much past the farthest kept photo (from the
    /// page photo), and it is kept if at least this far from every other: the far
    /// end of the slide is always among the photos.
    public var farEndGainMM = 6.0
    /// Below this baseline the sweep showed next to no parallax; the screen asks
    /// for a little more slide while there is time.
    public var shortBaselineMM = 15.0
    /// From this far into the sweep, a baseline still under `shortBaselineMM` asks
    /// for more.
    public var furtherAfterSeconds = 1.2
    /// A photo is asked for once the phone is this far from every kept one; a little
    /// more than the spacing, as the phone goes on moving while the photo comes.
    public var requestSpacingMM = 18.0
    /// The sweep has done its work when its kept photos span this much.
    public var targetBaselineMM = 50.0
    /// Kept photos, the page photo included: at least, and at most.
    public var minStills = 3
    public var maxStills = 5

    /// The sweep ends after this long whatever happened.
    public var maxSeconds = 4.0
    /// It ends sooner if by this time the phone has not moved `minMoveMM`.
    public var stillSeconds = 2.0
    public var minMoveMM = 5.0
    /// It ends if motion tracking is lost for this long.
    public var trackingLostSeconds = 1.0

    public init() {}
}

/// Why the slide runs the way it does.
public enum SweepReason: String, Codable, Equatable, CaseIterable {
    /// One clear crease or bend: across it.
    case acrossCrease
    /// Relief with no one direction, as folds both ways give: diagonally.
    case crossingFolds
    /// The sheet looked crumpled: diagonally.
    case crumpled
    /// Nothing clear: along the page's long side.
    case longSide
}

/// The page's relief as the depth map shows it.
public struct SweepRelief: Equatable {
    /// The fitted plane's normal, camera space (x right, y down, z forward), unit.
    public var normal: Vec3
    /// RMS height of the smoothed surface from the plane, mm.
    public var reliefMM: Double
    /// How much the height gradients agree in direction, 0...1.
    public var coherence: Double
    /// The gradients' main direction in the depth map's pixels (x right, y down),
    /// radians in [0, pi). A crease runs at right angles to it.
    public var gradientImageRadians: Double
    /// Depth points the plane was fitted to.
    public var points: Int
}

/// Which way to slide.
public struct SweepDirectionChoice: Equatable {
    public var reason: SweepReason
    /// The slide's direction from the page's long side, towards its short side
    /// turned a quarter turn as the picture turns (x to y, y down), radians in [0, pi).
    public var pageRadians: Double
    /// The same in the depth map's (and the camera picture's) own pixels.
    public var imageRadians: Double
    /// The page's long side in the picture, radians in [0, pi). The picture's x axis
    /// when the page's outline was not known.
    public var longSideImageRadians: Double
    /// The measured relief, when the depth map gave one.
    public var relief: SweepRelief?
    /// Turned a quarter turn from the choice (by hand, for comparing along and across).
    public var turned = false

    /// Unit vector in page coordinates: x along the long side, y along the short side.
    public var pageDirection: Vec2 { Vec2(Maths.cos(pageRadians), Maths.sin(pageRadians)) }

    /// The same choice a quarter turn round.
    public func turnedQuarter() -> SweepDirectionChoice {
        var t = self
        t.pageRadians = SweepPlan.halfTurn(pageRadians + .pi / 2)
        t.imageRadians = SweepPlan.halfTurn(imageRadians + .pi / 2)
        t.turned.toggle()
        return t
    }
}

public enum SweepPlan {
    /// An angle as an undirected line: radians in [0, pi).
    public static func halfTurn(_ a: Double) -> Double {
        guard a.isFinite else { return 0 }
        var r = a.truncatingRemainder(dividingBy: .pi)
        if r < 0 { r += .pi }
        if r >= .pi - 1e-12 { r = 0 }
        return r
    }

    /// A direction with its sign chosen the same way every time: x >= 0, and y > 0
    /// when x is 0. A slide one way shows what the slide the other way shows.
    public static func undirected(_ v: Vec2) -> Vec2 {
        let l = (v.x * v.x + v.y * v.y).squareRoot()
        guard l > 0 else { return Vec2(1, 0) }
        var u = Vec2(v.x / l, v.y / l)
        if u.x < -1e-12 || (abs(u.x) <= 1e-12 && u.y < 0) { u = Vec2(-u.x, -u.y) }
        return u
    }

    /// The direction of a quadrilateral's longer pair of sides, radians in [0, pi),
    /// in whatever square-pixel units the corners are given. Corners in order round it.
    public static func longSideRadians(corners: [Vec2]) -> Double? {
        guard corners.count == 4 else { return nil }
        func sub(_ a: Vec2, _ b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
        func len(_ v: Vec2) -> Double { (v.x * v.x + v.y * v.y).squareRoot() }
        let e0 = sub(corners[1], corners[0]), e1 = sub(corners[2], corners[1])
        let e2 = sub(corners[3], corners[2]), e3 = sub(corners[0], corners[3])
        // Opposite sides run opposite ways round the outline: e0 with -e2, e1 with -e3.
        let a = Vec2(e0.x - e2.x, e0.y - e2.y), b = Vec2(e1.x - e3.x, e1.y - e3.y)
        let la = len(e0) + len(e2), lb = len(e1) + len(e3)
        let v = la >= lb ? a : b
        guard len(v) > 0 else { return nil }
        return halfTurn(Maths.atan2(v.y, v.x))
    }

    /// The page's relief from one depth map: a plane fitted to the page's depth
    /// points, the height of each from it, smoothed, and the direction its gradients
    /// share. `page`: where the page is (any size; it is resized to the depth map's);
    /// nil for the middle of the view. The edge of the region is left out, where the
    /// page meets the table. Nil when too few points are left.
    public static func relief(depth: SheetDepth, page: SheetPageMask? = nil,
                              tuning: SweepTuning = SweepTuning()) -> SweepRelief? {
        let w = depth.width, h = depth.height, n = w * h
        guard w >= 8, h >= 8, depth.meters.count == n, depth.fx > 0, depth.fy > 0 else { return nil }
        var region = [Bool](repeating: false, count: n)
        if let page, page.width > 0, page.height > 0 {
            for y in 0..<h {
                let py = min(page.height - 1, y * page.height / h)
                for x in 0..<w {
                    let px = min(page.width - 1, x * page.width / w)
                    region[y * w + x] = page.inside[py * page.width + px]
                }
            }
        } else {
            for y in (h / 5)..<(h - h / 5) { for x in (w / 5)..<(w - w / 5) { region[y * w + x] = true } }
        }
        region = erode(region, w, h, max(2, min(w, h) / 25))

        // Points in camera space, metres.
        var idx: [Int] = [], X: [Double] = [], Y: [Double] = [], Z: [Double] = []
        for i in 0..<n where region[i] {
            let d = Double(depth.meters[i])
            guard d.isFinite, d > 0 else { continue }
            if let c = depth.confidence, c[i] < 1 { continue }
            let u = Double(i % w), v = Double(i / w)
            idx.append(i); X.append((u - depth.cx) * d / depth.fx); Y.append((v - depth.cy) * d / depth.fy); Z.append(d)
        }
        guard idx.count >= 200 else { return nil }

        // Z = a X + b Y + c, twice: the second time without the points far from the first.
        var keep = [Bool](repeating: true, count: idx.count)
        var coef: [Double] = [0, 0, 0]
        for pass in 0..<2 {
            var m = [Double](repeating: 0, count: 9), r = [Double](repeating: 0, count: 3)
            var used = 0
            for k in 0..<idx.count where keep[k] {
                let row = [X[k], Y[k], 1.0]
                for i in 0..<3 {
                    r[i] += row[i] * Z[k]
                    for j in 0..<3 { m[i * 3 + j] += row[i] * row[j] }
                }
                used += 1
            }
            guard used >= 200, let s = solveLinearSystem(m, r, n: 3) else { return nil }
            coef = s
            if pass == 0 {
                let scale = 1 / (1 + coef[0] * coef[0] + coef[1] * coef[1]).squareRoot()
                for k in 0..<idx.count {
                    let res = (Z[k] - (coef[0] * X[k] + coef[1] * Y[k] + coef[2])) * scale * 1000
                    keep[k] = abs(res) <= tuning.maxPlaneDistanceMM
                }
            }
        }
        let a = coef[0], b = coef[1], c = coef[2]
        let scale = 1 / (1 + a * a + b * b).squareRoot()
        var height = [Double](repeating: 0, count: n)
        var valid = [Bool](repeating: false, count: n)
        var points = 0
        for k in 0..<idx.count where keep[k] {
            height[idx[k]] = (Z[k] - (a * X[k] + b * Y[k] + c)) * scale * 1000
            valid[idx[k]] = true
            points += 1
        }
        guard points >= 200 else { return nil }

        // Smoothed: the mean of the valid heights round each valid pixel.
        let r = max(0, tuning.smoothRadius)
        var smooth = [Double](repeating: 0, count: n)
        for y in 0..<h {
            for x in 0..<w where valid[y * w + x] {
                var sum = 0.0, cnt = 0
                for yy in max(0, y - r)...min(h - 1, y + r) {
                    for xx in max(0, x - r)...min(w - 1, x + r) where valid[yy * w + xx] {
                        sum += height[yy * w + xx]; cnt += 1
                    }
                }
                smooth[y * w + x] = sum / Double(cnt)
            }
        }
        var sumSq = 0.0, mean = 0.0
        for i in 0..<n where valid[i] { mean += smooth[i] }
        mean /= Double(points)
        for i in 0..<n where valid[i] { sumSq += (smooth[i] - mean) * (smooth[i] - mean) }
        let rms = (sumSq / Double(points)).squareRoot()

        // Structure tensor of the height gradients.
        var jxx = 0.0, jxy = 0.0, jyy = 0.0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                guard valid[i], valid[i - 1], valid[i + 1], valid[i - w], valid[i + w] else { continue }
                let gx = (smooth[i + 1] - smooth[i - 1]) / 2, gy = (smooth[i + w] - smooth[i - w]) / 2
                jxx += gx * gx; jxy += gx * gy; jyy += gy * gy
            }
        }
        let trace = jxx + jyy
        let coherence = trace > 0 ? (((jxx - jyy) * (jxx - jyy) + 4 * jxy * jxy).squareRoot() / trace) : 0
        let angle = halfTurn(0.5 * Maths.atan2(2 * jxy, jxx - jyy))
        let normal = Vec3(-a, -b, 1).normalized
        return SweepRelief(normal: normal, reliefMM: rms, coherence: min(1, max(0, coherence)),
                           gradientImageRadians: angle, points: points)
    }

    /// Which way to slide, from the relief (if the depth map gave one), the sheet's
    /// look while scanning (if measured), and the page's long side in the picture (nil
    /// when its outline was not seen: then the picture's x axis stands for it).
    public static func chooseDirection(relief: SweepRelief?, verdict: SheetVerdict?,
                                       longSideImageRadians: Double?,
                                       tuning: SweepTuning = SweepTuning()) -> SweepDirectionChoice {
        let long = halfTurn(longSideImageRadians ?? 0)
        func choice(_ reason: SweepReason, page: Double) -> SweepDirectionChoice {
            let p = halfTurn(page)
            return SweepDirectionChoice(reason: reason, pageRadians: p, imageRadians: halfTurn(long + p),
                                        longSideImageRadians: long, relief: relief)
        }
        if verdict == .crumpled { return choice(.crumpled, page: .pi / 4) }
        guard let relief, relief.reliefMM >= tuning.minReliefMM else { return choice(.longSide, page: 0) }
        if relief.coherence >= tuning.minCoherence {
            return choice(.acrossCrease, page: relief.gradientImageRadians - long)
        }
        return choice(.crossingFolds, page: .pi / 4)
    }

    /// Both steps from one depth map.
    public static func chooseDirection(depth: SheetDepth?, page: SheetPageMask?, verdict: SheetVerdict?,
                                       longSideImageRadians: Double?,
                                       tuning: SweepTuning = SweepTuning()) -> SweepDirectionChoice {
        let r = depth.flatMap { relief(depth: $0, page: page, tuning: tuning) }
        return chooseDirection(relief: r, verdict: verdict, longSideImageRadians: longSideImageRadians,
                               tuning: tuning)
    }

    private static func erode(_ m: [Bool], _ w: Int, _ h: Int, _ r: Int) -> [Bool] {
        guard r > 0 else { return m }
        var rows = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var ok = true
                for xx in (x - r)...(x + r) where xx < 0 || xx >= w || !m[y * w + xx] { ok = false; break }
                rows[y * w + x] = ok
            }
        }
        var out = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var ok = true
                for yy in (y - r)...(y + r) where yy < 0 || yy >= h || !rows[yy * w + x] { ok = false; break }
                out[y * w + x] = ok
            }
        }
        return out
    }
}

/// The page's plane in world space, for measuring where the camera is over it.
/// x runs along the page's long side, y along its short side (the long side turned a
/// quarter turn as the picture turns), both in the plane; millimetres from `origin`.
public struct SweepPageFrame: Equatable {
    public var origin: Vec3
    public var normal: Vec3
    public var axisX: Vec3
    public var axisY: Vec3

    /// `cameraToWorld`: the pose of the camera that saw the page (capture convention:
    /// x right, y down, z forward). `normalCamera`: the page's normal in that camera's
    /// space, or nil to take the line of sight. `longSideImageRadians`: the page's long
    /// side in its picture. `origin`: the point distances are measured from, world.
    public init(cameraToWorld: Mat4, normalCamera: Vec3?, longSideImageRadians: Double, origin: Vec3) {
        var nc = (normalCamera ?? Vec3(0, 0, 1)).normalized
        if nc.length < 0.5 { nc = Vec3(0, 0, 1) }
        let lx = Vec3(Maths.cos(longSideImageRadians), Maths.sin(longSideImageRadians), 0)
        let ly = Vec3(-Maths.sin(longSideImageRadians), Maths.cos(longSideImageRadians), 0)
        var px = lx - nc * lx.dot(nc)
        if px.length < 1e-6 { px = anyPerpendicular(to: nc) }
        px = px.normalized
        var py = ly - nc * ly.dot(nc)
        py = py - px * py.dot(px)
        if py.length < 1e-6 { py = nc.cross(px) }
        py = py.normalized
        let r = cameraToWorld.r
        self.origin = origin
        self.normal = (r * nc).normalized
        self.axisX = (r * px).normalized
        self.axisY = (r * py).normalized
    }

    /// Where a world point lies on the page's plane, mm from the origin.
    public func point(_ world: Vec3) -> Vec2 {
        let d = world - origin
        return Vec2(d.dot(axisX) * 1000, d.dot(axisY) * 1000)
    }
}

/// Chooses the sweep's photos: each far enough from the others on the page's plane and
/// sharp, a few in all, until they span the baseline. The page photo is the first.
public struct SweepStillPicker: Equatable {
    public let tuning: SweepTuning
    /// The kept photos' places on the page's plane, mm; the page photo first.
    public private(set) var positions: [Vec2]

    public init(anchor: Vec2 = Vec2(0, 0), tuning: SweepTuning = SweepTuning()) {
        self.tuning = tuning
        self.positions = [anchor]
    }

    private static func distance(_ a: Vec2, _ b: Vec2) -> Double {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    /// Distance to the nearest kept photo, mm.
    public func nearestMM(_ p: Vec2) -> Double {
        positions.map { Self.distance($0, p) }.min() ?? .infinity
    }

    public var count: Int { positions.count }
    public var full: Bool { positions.count >= tuning.maxStills }

    /// The largest distance between two kept photos, mm.
    public var baselineMM: Double {
        var best = 0.0
        for i in positions.indices { for j in positions.indices where j > i {
            best = max(best, Self.distance(positions[i], positions[j]))
        } }
        return best
    }

    /// Enough photos, spread far enough.
    public var reached: Bool { positions.count >= tuning.minStills && baselineMM >= tuning.targetBaselineMM }

    /// Whether to ask for a photo with the phone here.
    public func wantsStill(at p: Vec2) -> Bool {
        !full && !reached && nearestMM(p) >= tuning.requestSpacingMM
    }

    /// A photo taken here arrived. Kept if sharp and far enough from the others.
    @discardableResult
    public mutating func offer(_ p: Vec2, sharp: Bool) -> Bool {
        guard sharp, !full, !reached, nearestMM(p) >= tuning.minSpacingMM else { return false }
        positions.append(p)
        return true
    }

    /// The farthest kept photo's distance from the page photo, mm.
    public var farthestMM: Double {
        guard let first = positions.first else { return 0 }
        return positions.map { Self.distance(first, $0) }.max() ?? 0
    }

    /// Distance of a place from the page photo, mm.
    public func fromAnchorMM(_ p: Vec2) -> Double {
        guard let first = positions.first else { return 0 }
        return Self.distance(first, p)
    }

    /// The slide is ending with the phone here: whether a closing photo would add
    /// the far end of the slide (farther from the page photo than any kept one).
    public func wantsFarEnd(at p: Vec2) -> Bool {
        !full && !reached && fromAnchorMM(p) >= farthestMM + tuning.farEndGainMM
            && nearestMM(p) >= tuning.farEndGainMM
    }

    /// The closing photo arrived: kept if sharp, not full, and it adds the far end.
    @discardableResult
    public mutating func offerFarEnd(_ p: Vec2, sharp: Bool) -> Bool {
        guard sharp, !full, fromAnchorMM(p) > farthestMM, nearestMM(p) >= tuning.farEndGainMM else { return false }
        positions.append(p)
        return true
    }

    /// For the progress bar, 0...1: how far the slide has come towards the baseline,
    /// with the phone here. Full only once the photos have it.
    public func progress(live: Vec2) -> Double {
        if reached { return 1 }
        let span = max(baselineMM, positions.map { Self.distance($0, live) }.max() ?? 0)
        return min(0.95, max(0, span / tuning.targetBaselineMM))
    }

    /// The way the kept photos run, from the page photo to the one farthest from it,
    /// as an undirected unit vector; nil while there is only the page photo.
    public var movedDirection: Vec2? {
        guard let first = positions.first, positions.count >= 2,
              let far = positions.dropFirst().max(by: { Self.distance(first, $0) < Self.distance(first, $1) }),
              Self.distance(first, far) > 0 else { return nil }
        return SweepPlan.undirected(Vec2(far.x - first.x, far.y - first.y))
    }
}

/// Whether a rescan asks for the sweep. Never on a first scan; on a rescan only when
/// the page's sheet looked bent or crumpled while it was scanned, or its flattening
/// came out poor (failed, or marked for a reason that is not a fault of the photo).
public enum SweepAsk {
    /// `sheetVerdict`: the scan's recorded verdict ("flat", "bent", "crumpled").
    /// `flattenFailed`: the page could not be flattened. `mark`, `markReason`: the
    /// page's mark ("fine", "look", "poor") and its sentence. `verdict`: the older
    /// verdict ("good", "check", "retake"), for pages made before marks existed.
    public static func wanted(sheetVerdict: String?, flattenFailed: Bool, mark: String?,
                              markReason: String?, verdict: String?) -> Bool {
        if sheetVerdict == SheetVerdict.crumpled.rawValue || sheetVerdict == SheetVerdict.bent.rawValue { return true }
        if flattenFailed { return true }
        switch mark {
        case "poor", "look":
            // Pages scanned before 0.29 have the older sentence saved.
            return !PageMarkReason.photoFaults.contains(markReason ?? "") && markReason != PageMarkReason.edgesNotFoundBefore
        case "fine":
            return false
        default:
            return verdict == "check" || verdict == "retake"
        }
    }
}
