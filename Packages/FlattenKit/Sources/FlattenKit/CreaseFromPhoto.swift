import Foundation

// Where the sheet folds, as the photo shows it.
//
// The quick pass places a crease by depth alone. Depth readings are blurred over about a centimeter, so a fold is known
// to turn by so much, and only roughly where. The net may bend freely only within a node (6 mm) of the crease it is
// given: a crease 2 to 6 mm off makes the net bend beside the fold, and the paper between the two places lies on the
// wrong panel. Seen from the camera that strip is steeper or flatter than the net has it, and a row of print there is
// drawn too tall or too low.
//
// The photo knows better. Two panels face the light differently, so the paper's brightness steps along the fold itself.
// The step is the same evidence the light evening uses (`creasesFromLight`); here it is asked for as soon as
// the net's four sides have named the paper. Then the thing is one sheet, and its creases are its own folds. The gutter
// of an open book is not one: two leaves curl down to each other there, and the light steps where one shades the other.

enum CreaseFromPhotoLimits {
    // MARK: Sensor facts: measured once
    /// How far the quick pass's crease lies from the light's step, one sigma, meters: 2.7 mm RMS over the 14 folds of
    /// 15 degrees and more that show one on the dev set's sheets of a known paper (2.4 to 2.9 with each document left
    /// out). The furthest is 5.6 mm off; the next step seen, 12 mm off, is another line.
    static let creasePlaceSigma = 0.0027
    // MARK: Weights: limits and terms of a score or an energy
    /// A step further than this many sigmas from the crease is another thing.
    static let placeSigmas = 3.0
    // MARK: Method: a step size, a count or a grid of the arithmetic
    /// Pixel of the picture the light is read in, meters.
    static let pixel = 0.0005
    /// The step is placed in this many strips along the fold.
    static let strips = 12
    /// `creasesFromLight` compares four bins of 1.5 mm either side of a place, so the step may lie this far from where it
    /// says, meters.
    static let stepWithin = 0.006
    /// The paper on either side is read from this much more beyond that, meters.
    static let sideWidth = 0.004
}

/// How far from the line `f` the paper's light really steps, pixels along its normal: `creasesFromLight` says that it
/// steps and about where, in bins of 1.5 mm. In each strip along the line the step goes where it leaves least of the
/// paper's level unexplained; the answer is the strips' middle one. Nil when fewer than half of them show a step.
func placeOfTheStep(_ image: RGB8Image, along f: (a: Double, b: Double, c: Double), page: [Vec2],
                    pixelsPerMeter ppm: Double) -> Double? {
    let near = Int((CreaseFromPhotoLimits.stepWithin * ppm).rounded()), strips = CreaseFromPhotoLimits.strips
    let half = near + Int((CreaseFromPhotoLimits.sideWidth * ppm).rounded())
    guard half - near >= 2, page.count == 4 else { return nil }
    let us = page.map { f.a * $0.y - f.b * $0.x }
    let lo = us.min()! + ShadingLimits.keepOff * ppm, hi = us.max()! - ShadingLimits.keepOff * ppm
    guard hi - lo > Double(4 * strips) else { return nil }
    func middle(_ v: [Double]) -> Double { let q = v.sorted(); return q[q.count / 2] }
    var places: [Double] = []
    for k in 0..<strips {
        let from = lo + (hi - lo) * Double(k) / Double(strips), to = lo + (hi - lo) * Double(k + 1) / Double(strips)
        // The paper's level at each distance from the line: print is darker.
        var level: [Double] = []
        for d in -half...half {
            var v: [Double] = []
            var u = from
            while u < to {
                // The place `d` off the line and `u` along it.
                let x = f.a * (Double(d) - f.c) - f.b * u, y = f.b * (Double(d) - f.c) + f.a * u
                let xi = Int(x.rounded()), yi = Int(y.rounded())
                if xi >= 0, yi >= 0, xi < image.width, yi < image.height {
                    let p = image.pixel(xi, yi)
                    v.append(luma(Double(p.0), Double(p.1), Double(p.2)))
                }
                u += 1
            }
            guard v.count >= 8 else { break }
            v.sort()
            level.append(v[min(v.count - 1, Int(Double(v.count) * ShadingLimits.percentile))])
        }
        guard level.count == 2 * half + 1 else { continue }
        let l = middle(Array(level[0..<(half - near)])), r = middle(Array(level[(half + near + 1)...]))
        guard abs(Maths.log(max(1, r) / max(1, l))) >= ShadingLimits.creaseStep else { continue }
        var best = 0.0, least = Double.infinity
        for at in (half - near)...(half + near) {
            // The step lies between two places: before `at` it is the one side's paper, from it on the other's.
            var off = 0.0
            for i in level.indices { off += abs(level[i] - (i < at ? l : r)) }
            if off < least { least = off; best = Double(at - half) - 0.5 }
        }
        places.append(best)
    }
    return 2 * places.count >= strips ? middle(places) : nil
}

/// The creases of the quick pass (`creaseS`, places along s) moved to where the paper's light steps right across the
/// page, for those that show such a step within the crease's own error.
func creasesWhereLightSteps(_ creaseS: [Double], foldDeg: [Double], mesh: SheetMesh, page: FlatPage, still: RGB8Image,
                            intrinsics k: Intrinsics, worldToCamera w2c: Mat4, log: inout [String]) -> [Double] {
    guard !creaseS.isEmpty, page.corners.count == 4 else { return creaseS }
    let ppm = 1 / CreaseFromPhotoLimits.pixel, b = page.bounds
    let w = Int(b.length * ppm), h = Int(b.width * ppm)
    guard w > 100, h > 100, w * h < 4_000_000 else { return creaseS }
    let layout = FlattenLayout(bounds: b, pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: w, height: h,
                               rotation: mesh.rotation)
    let picture = flattenImage(mesh: mesh, layout: layout, still: still, intrinsics: k, worldToCamera: w2c)
    func px(_ s: Double, _ t: Double) -> Vec2 { let p = layout.pixel(s: s, t: t); return Vec2(p.x, p.y) }
    let quad = page.corners.map { px($0.x, $0.y) }
    var area = 0.0
    for i in 0..<4 { let p = quad[i], q = quad[(i + 1) % 4]; area += p.x * q.y - q.x * p.y }
    func line(_ p: Vec2, _ q: Vec2, _ way: Double) -> (a: Double, b: Double, c: Double)? {
        let dx = q.x - p.x, dy = q.y - p.y, len = (dx * dx + dy * dy).squareRoot()
        guard len > 0 else { return nil }
        let a = -dy / len * way, b = dx / len * way
        return (a, b, -(a * p.x + b * p.y))
    }
    let sides = (0..<4).compactMap { line(quad[$0], quad[($0 + 1) % 4], area > 0 ? 1 : -1) }
    let mid = page.corners.reduce(0) { $0 + $1.y } / 4
    let folds = creaseS.compactMap { line(px($0, mid - 0.05), px($0, mid + 0.05), 1) }
    guard abs(area) > 1, sides.count == 4, folds.count == creaseS.count else { return creaseS }
    let reach = CreaseFromPhotoLimits.placeSigmas * CreaseFromPhotoLimits.creasePlaceSigma
    let found = creasesFromLight(picture, page: quad, sides: sides, folds: folds, pixelsPerMeter: ppm, within: reach)
    var out = creaseS
    let cx = quad.reduce(0) { $0 + $1.x } / 4, cy = quad.reduce(0) { $0 + $1.y } / 4
    for (f, seen) in zip(found.folds, found.seen) {
        guard let i = seen.given, i < creaseS.count, seen.allAcross, seen.step >= ShadingLimits.newCreaseStep else { continue }
        guard let more = placeOfTheStep(picture, along: f, page: quad, pixelsPerMeter: ppm) else { continue }
        let d = f.a * cx + f.b * cy + f.c - more
        let at = layout.flat(x: cx - d * f.a, y: cy - d * f.b).s
        guard abs(at - creaseS[i]) <= reach else { continue }
        out[i] = at
        log.append(String(format: "mesh: the fold of %.0f° at %.1f mm: the paper's light steps by %.0f %% %.1f mm from there: the net bends where it steps",
                          foldDeg[i], (creaseS[i]) * 1000, seen.step * 100, (out[i] - creaseS[i]) * 1000))
    }
    return out
}
