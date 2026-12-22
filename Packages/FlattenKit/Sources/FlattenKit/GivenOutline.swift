import Foundation

// An outline of the page given by the person: four corners in pixels of the stored photo
// (sensor orientation, never turned). It has the last word (docs/STAGES.md, stage 1): the
// page search is not run, no rule doubts it, and its corners stay where they were put.

/// The share of the photo's width and height a given corner may lie outside it: a finger
/// at the photo's rim.
private let givenOutsideShare: Double = 0.02
/// The smallest share of the photo a given outline may cover.
private let givenLeastArea: Double = 0.005
/// The shortest side of a given outline, as a share of the photo's short side.
private let givenShortestSide: Double = 0.04
/// The narrowest and widest corner of a given outline as the photo shows it, degrees.
private let givenCornerRange: ClosedRange<Double> = 15...165
/// Depth readings that must lie inside a given outline for its own plane to be fitted.
private let givenLeastReadings: Int = 200

/// How far inside a given side the trim may still look for the paper's edge, meters.
let givenReachIn: Double = 0.004

/// Checks and helpers for an outline given by hand. Pure; the app's screen and
/// `flattenCapture` ask the same rules.
public enum GivenOutline {
    /// What is wrong with an outline.
    public enum Problem: String, Equatable {
        case notFourCorners, outsideThePhoto, crossed, tooSmall, tooNarrow

        /// In plain words, for the screen.
        public var sentence: String {
            switch self {
            case .notFourCorners: return "An outline needs four corners."
            case .outsideThePhoto: return "A corner is outside the photo."
            case .crossed: return "The edges cross. Put each corner on its own corner of the page."
            case .tooSmall: return "The outline is too small."
            case .tooNarrow: return "Two edges are nearly in line. Move a corner outward."
            }
        }
    }

    /// Nil when the four corners, taken in order round the page, make an outline that can
    /// be flattened: inside the photo, not crossed, not dented, not tiny.
    public static func problem(corners: [Vec2], photoWidth: Int, photoHeight: Int) -> Problem? {
        guard corners.count == 4, corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return .notFourCorners }
        let w = Double(photoWidth), h = Double(photoHeight)
        guard w > 0, h > 0 else { return .outsideThePhoto }
        let ox = w * givenOutsideShare, oy = h * givenOutsideShare
        for c in corners where c.x < -ox || c.x > w + ox || c.y < -oy || c.y > h + oy { return .outsideThePhoto }
        // Round the page every turn goes the same way; a crossed or dented outline has one
        // that does not.
        var turns: [Double] = []
        var angles: [Double] = []
        var shortest = Double.infinity
        for i in 0..<4 {
            let a = corners[(i + 3) % 4], b = corners[i], c = corners[(i + 1) % 4]
            let ux = b.x - a.x, uy = b.y - a.y, vx = c.x - b.x, vy = c.y - b.y
            let lu = (ux * ux + uy * uy).squareRoot(), lv = (vx * vx + vy * vy).squareRoot()
            shortest = min(shortest, lu)
            guard lu > 0, lv > 0 else { return .tooSmall }
            turns.append(ux * vy - uy * vx)
            let cosine = -(ux * vx + uy * vy) / (lu * lv)
            angles.append(Maths.acos(max(-1, min(1, cosine))) * 180 / Double.pi)
        }
        if shortest < givenShortestSide * min(w, h) { return .tooSmall }
        guard turns.allSatisfy({ $0 > 0 }) || turns.allSatisfy({ $0 < 0 }) else { return .crossed }
        if area(corners) < givenLeastArea * w * h { return .tooSmall }
        guard angles.allSatisfy({ givenCornerRange.contains($0) }) else { return .tooNarrow }
        return nil
    }

    /// What the screen starts from when no outline was found: the photo's rectangle, set
    /// in from its rim by `share` of each side.
    public static func inset(photoWidth: Int, photoHeight: Int, share: Double = 0.15) -> [Vec2] {
        let w = Double(photoWidth), h = Double(photoHeight)
        let x = w * share, y = h * share
        return [Vec2(x, y), Vec2(w - x, y), Vec2(w - x, h - y), Vec2(x, h - y)]
    }

    static func area(_ c: [Vec2]) -> Double {
        var sum = 0.0
        for i in c.indices {
            let a = c[i], b = c[(i + 1) % c.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }
}

/// The page as the given outline has it: the depth readings that lie inside it, the plane
/// of those readings, and its corners on that plane. It stands where the page search
/// would (`findPage`). When too few readings lie inside, the plane and the region are
/// those of the middle of the view, as when no outline is known. Nil when there is no
/// surface there either.
func pageInside(given corners: [Vec2], reading: LoadedFrame, confidence: [UInt8]?, options: FlattenOptions,
                intrinsics k: Intrinsics, cameraToWorld pose: Mat4, stillToWorld: Mat4,
                log: inout [String]) -> (coarse: CoarsePage, region: PageRegion)? {
    let rec = reading.rec
    let width = rec.depthWidth, height = rec.depthHeight
    let near = options.analysis.region
    let k0 = rec.depthIntrinsics(pixelCenterOffset: options.analysis.pixelCenterOffset)
    let toStill = stillToWorld.inverseRigid * pose

    // The sides as lines, positive inside.
    let mid = Vec2(corners.reduce(0) { $0 + $1.x } / 4, corners.reduce(0) { $0 + $1.y } / 4)
    var sides: [(nx: Double, ny: Double, d: Double)] = []
    for i in 0..<4 {
        let a = corners[i], b = corners[(i + 1) % 4]
        let dx = b.x - a.x, dy = b.y - a.y
        let length = max(1e-9, (dx * dx + dy * dy).squareRoot())
        var nx = -dy / length, ny = dx / length
        if nx * (mid.x - a.x) + ny * (mid.y - a.y) < 0 { nx = -nx; ny = -ny }
        sides.append((nx, ny, nx * a.x + ny * a.y))
    }

    var inside: [(pixel: Int, point: Vec3)] = []
    for i in 0..<(width * height) {
        let d = reading.depth[i]
        guard isValidDepth(d), Double(d) >= PageRegionLimits.minDepth, Double(d) <= PageRegionLimits.maxDepth else { continue }
        if let c = confidence, c.count == width * height, c[i] < near.minConfidence { continue }
        let p = k0.lift(u: Double(i % width), v: Double(i / width), depth: Double(d))
        let q = toStill.transformPoint(p)
        guard let uv = k.project(q) else { continue }
        // Clear of the sides, where the sensor mixes the page with what lies beside it.
        let clear = PageEdgeLimits.shrink * k.fx / q.z
        if sides.allSatisfy({ $0.nx * uv.x + $0.ny * uv.y - $0.d >= clear }) { inside.append((i, p)) }
    }

    var region: PageRegion?
    if inside.count >= givenLeastReadings {
        var rng = SeededRNG(seed: options.analysis.seed)
        let points = inside.map(\.point)
        if var plane = fitPlaneRANSAC(points, threshold: PageRegionLimits.ransacThreshold, iterations: PageRegionLimits.ransacIterations, rng: &rng)?.plane {
            for _ in 0..<2 {
                guard let p = fitPlane(points.filter { abs(plane.signedDistance($0)) <= PageRegionLimits.band }) else { break }
                plane = p
            }
            if plane.normal.z > 0 { plane = plane.flipped }   // face the camera
            var mask = [Bool](repeating: false, count: width * height)
            var count = 0
            for one in inside where abs(plane.signedDistance(one.point)) <= PageEdgeLimits.reliefBand {
                mask[one.pixel] = true
                count += 1
            }
            if count >= givenLeastReadings {
                region = PageRegion(width: width, height: height, mask: mask, count: count, plane: plane, usedROI: false)
            }
        }
    }
    if region == nil {
        log.append("the given outline holds too few depth readings (\(inside.count)); the surface is that of the middle of the view")
        region = findPageRegion(depth: reading.depth, confidence: confidence, width: width, height: height,
                                intrinsics: k0, roi: nil, options: near, seed: options.analysis.seed)
    }
    guard let found = region else { return nil }

    // The corners on that plane, in the world, for whoever reads the outline there. Where
    // they lie on the sheet itself is worked out once the folds are known (`judgeGiven`).
    let normal = pose.transformDirection(found.plane.normal)
    let onPlane = pose.transformPoint(found.plane.normal * (-found.plane.d))
    let eye = stillToWorld.t
    var world: [Vec3] = []
    for c in corners {
        let ray = stillToWorld.r * k.ray(u: c.x, v: c.y)
        let down = ray.dot(normal)
        guard abs(down) > 1e-9 else { return nil }
        let along = (onPlane - eye).dot(normal) / down
        guard along > 0 else { return nil }
        world.append(eye + ray * along)
    }
    log.append("the outline was given; the page search was not run (\(found.count) depth readings inside it)")
    let coarse = CoarsePage(cornersPixel: corners, cornersPlane: [], cornersWorld: world, confidence: 1,
                            coverage: [], depthConfirmed: 0, score: 0)
    return (coarse, found)
}

/// The given outline on the unfolded sheet: each corner's ray followed to the sheet. No
/// side is looked for again and no rule lowers its confidence.
func judgeGiven(_ corners: [Vec2], coarse: CoarsePage, model: FoldModel, worldToCamera w2c: Mat4,
                intrinsics k: Intrinsics, edgeSeconds: Double, log: inout [String]) -> PageJudgement {
    let c2w = w2c.inverseRigid
    var flat: [Vec2] = []
    for (i, c) in corners.enumerated() {
        if let hit = model.intersect(rayOrigin: c2w.t, direction: c2w.r * k.ray(u: c.x, v: c.y)) {
            flat.append(Vec2(hit.s, hit.t))
        } else {
            let u = model.unfold(coarse.cornersWorld[i])
            flat.append(Vec2(u.s, u.t))
        }
    }
    // Every side stands as it was given: none is "placed roughly".
    let page = flatPage(corners: flat, refinedSides: 4)
    log.append(String(format: "given outline unfolded: %.0f × %.0f mm, corners off square by %.2f°, opposite sides differ by %.2f%%",
                      page.lengthAlongS * 1000, page.lengthAlongT * 1000, page.worstAngleDeg, page.sideMismatch * 100))
    return PageJudgement(flat: page, confidence: 1, rawConfidence: 1, holds: true, cuts: [], edgeSeconds: edgeSeconds)
}
