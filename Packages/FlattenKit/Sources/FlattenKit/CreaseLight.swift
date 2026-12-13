import Foundation

// Creases from the light on the paper, used in the fold fit.
//
// Depth places a shallow crease only roughly (its place is uncertain by about the depth
// noise divided by the tangent of the fold: over a centimetre at 2°), and misses one
// that is nearly flat. The photo shows the same crease sharply: each panel faces the
// light at its own angle, so the brightness of bare paper jumps at the crease, along a
// straight line right across the page (see Shading.swift, which finds these jumps).
//
//   1. Fit the folds to depth alone, as before.
//   2. Unfold the photo with that fit, at low resolution, and look for the jumps.
//   3. Fit again with the creases where the light puts them: a crease depth found is
//      moved to the jump near it; a jump right across the page that depth has no crease
//      for becomes one; a crease depth found that is nearly flat and has no jump is
//      dropped. Direction and places are then fixed, and depth gives only the fold at
//      each, which may come out near 0° (a crease pressed flat: harmless to unfold).
//   4. Keep the second fit only if depth agrees with it about as well as with the
//      first. A line of print taken for a crease in the wrong place makes depth
//      disagree, and the first fit stands. A crease added on the light's word alone
//      must also bend in depth, by a degree at least, or it is taken out again.
//
// What it came to (26 real captures, December 2026): it is off by default
// (`FlattenOptions.creasesFromLight`).
//   - Where the second fit was kept (10 captures) the unfolded picture moved by 0.02 to
//     0.39 mm (root mean square; 1.2 mm at most) and the page's outline came out no
//     squarer. A crease of a few degrees put two or three centimetres off changes the
//     sheet's height by a millimetre or so, and the picture by a fraction of that.
//   - Steep folds are placed better by depth: moving them to a jump made the fit to
//     depth worse every time (hence `steepFoldDeg`).
//   - The jumps are many (the edges of blocks of print and of shadows are jumps too), and
//     picking the creases among them is not reliable: some creases went to the true fold
//     (154144, 154245), some to a line beside it (154236).
// The knots depth alone places on a nearly flat letter are often 2 to 4 cm from the true
// folds, because the depth map shows a smooth sag, not kinks; they are the best corners
// for a polyline through that sag, and should not be read as where the paper was folded.

public struct CreaseLightOptions {
    /// Resolution of the unfolded photo the jumps are looked for in, pixels per inch.
    public var dpi = 100.0
    /// A crease found by depth alone, flatter than this and with no jump in brightness,
    /// is dropped. Degrees from flat.
    public var unseenMinFoldDeg = 3.0
    /// A crease found by depth, steeper than this, stays where depth put it: depth
    /// places a steep fold to a millimetre or two, better than the light does.
    public var steepFoldDeg = 8.0
    /// The second fit is kept when its error is at most the first's times one plus
    /// this, plus `rmsSlackMeters`.
    public var rmsSlack = 0.10
    public var rmsSlackMeters = 0.00010
    /// The light proposes, depth confirms: a crease taken from a jump that depth had no
    /// crease for stays only if depth then gives it a fold of at least this, degrees.
    /// The edge of a band of print is a jump too, but the paper does not bend there.
    public var confirmFoldDeg = 1.0
    public init() {}
}

/// One crease as the photo shows it, or as the model has it when the photo shows nothing.
struct PhotoCrease {
    /// Two points on the crease, on the sheet, far apart.
    var a: Vec3
    var b: Vec3
    /// The model's crease this stands for (0-based), or nil for one the model lacks.
    var given: Int?
    /// Size of the jump in the paper's brightness (log of the ratio). 0: none found.
    var step: Double
    /// The jump ran right across the page.
    var allAcross: Bool
}

/// Looks in the photo, unfolded by `model`, for the jumps in brightness that mark
/// creases. Returns one entry for each crease of the model, in order, then those the
/// model lacks. Points are in the model's coordinates. Nil when the page is too small
/// to look in.
func creasesInPhoto(model: FoldModel, page: FlatPage, still: RGB8Image, intrinsics: Intrinsics,
                    worldToCamera: Mat4, dpi: Double, shading: ShadingOptions,
                    log: ((String) -> Void)? = nil) -> [PhotoCrease]? {
    let layout = makeFlattenLayout(model: model, bounds: page.bounds, dpi: dpi, margin: 0,
                                   intrinsics: intrinsics, worldToCamera: worldToCamera, rotation: page.rotation)
    guard layout.width > 40, layout.height > 40, page.corners.count == 4 else { return nil }
    let picture = flattenImage(model: model, layout: layout, still: still, intrinsics: intrinsics,
                               worldToCamera: worldToCamera, background: (0, 0, 0))
    func px(_ s: Double, _ t: Double) -> Vec2 { let p = layout.pixel(s: s, t: t); return Vec2(p.x, p.y) }
    let quad = page.corners.map { px($0.x, $0.y) }
    var area = 0.0
    for i in 0..<4 { area += quad[i].x * quad[(i + 1) % 4].y - quad[(i + 1) % 4].x * quad[i].y }
    guard abs(area) > 1 else { return nil }
    let wind = area > 0 ? 1.0 : -1.0
    var sides: [(a: Double, b: Double, c: Double)] = []
    for i in 0..<4 {
        let p = quad[i], q = quad[(i + 1) % 4]
        let dx = q.x - p.x, dy = q.y - p.y
        let len = (dx * dx + dy * dy).squareRoot()
        guard len > 0 else { return nil }
        let a = -dy / len * wind, b = dx / len * wind
        sides.append((a, b, -(a * p.x + b * p.y)))
    }
    var folds: [(a: Double, b: Double, c: Double)] = []
    for j in 1..<max(1, model.panelCount) {
        let p = px(model.arc[j], 0), q = px(model.arc[j], 0.1)
        let dx = q.x - p.x, dy = q.y - p.y
        let len = (dx * dx + dy * dy).squareRoot()
        guard len > 0 else { return nil }
        let a = -dy / len, b = dx / len
        folds.append((a, b, -(a * p.x + b * p.y)))
    }
    let found = creasesFromLight(picture, page: quad, sides: sides, folds: folds,
                                 pixelsPerMeter: layout.pixelsPerMeter, options: shading, note: log)
    guard found.folds.count == found.seen.count else { return nil }
    let cx = quad.map { $0.x }.reduce(0, +) / 4, cy = quad.map { $0.y }.reduce(0, +) / 4
    var out: [PhotoCrease] = []
    for (line, seen) in zip(found.folds, found.seen) {
        // Two points on the line, as far apart as the page is wide along it.
        let d = line.a * cx + line.b * cy + line.c
        let fx = cx - d * line.a, fy = cy - d * line.b
        let ux = -line.b, uy = line.a
        let along = quad.map { ($0.x - fx) * ux + ($0.y - fy) * uy }
        let half = 0.45 * (along.max()! - along.min()!)
        func onSheet(_ k: Double) -> Vec3 {
            let f = layout.flat(x: fx + k * ux, y: fy + k * uy)
            return model.surfacePoint(s: f.s, t: f.t)
        }
        out.append(PhotoCrease(a: onSheet(-half), b: onSheet(half), given: seen.given, step: seen.step,
                               allAcross: seen.allAcross))
    }
    // The model's creases first, in the model's order.
    return out.filter { $0.given != nil }.sorted { $0.given! < $1.given! } + out.filter { $0.given == nil }
}

/// What `refitWithLight` did.
struct LightRefit {
    /// The second fit, when it was made and kept. Nil: the first fit stands.
    var fit: FoldFitResult?
    var moved = 0, added = 0, dropped = 0
    var log: [String] = []
}

/// Step 3 and 4: fits again with the creases where the light puts them, and says
/// whether depth agrees. `creases` come from `creasesInPhoto`, in the coordinates of
/// `points`.
func refitWithLight(first: FoldFitResult, creases: [PhotoCrease], points: [Vec3], weights: [Double]?,
                    toward: Vec3?, fold: FoldFitOptions, options: CreaseLightOptions) -> LightRefit {
    var out = LightRefit()
    var lines: [(Vec3, Vec3)] = []
    // Which of them are there on the light's word alone.
    var addedLine: [Bool] = []
    var parts: [String] = []
    for c in creases {
        if let g = c.given, g < first.creases.count {
            let old = first.creases[g]
            let angle = abs(old.foldAngleDeg)
            if c.step > 0 && angle < options.steepFoldDeg {
                let shift = distance(from: old.midpoint, toLine: c.a, c.b)
                lines.append((c.a, c.b)); addedLine.append(false); out.moved += 1
                parts.append(String(format: "crease of %.1f° moved %.0f mm to a jump of %.0f%%", old.foldAngleDeg, shift * 1000, c.step * 100))
            } else if c.step > 0 || angle >= options.unseenMinFoldDeg {
                lines.append((old.end0, old.end1)); addedLine.append(false)
                parts.append(String(format: "crease of %.1f° left where depth put it", old.foldAngleDeg))
            } else {
                out.dropped += 1
                parts.append(String(format: "crease of %.1f° dropped: no jump in brightness there", old.foldAngleDeg))
            }
        } else if c.given == nil {
            lines.append((c.a, c.b)); addedLine.append(true); out.added += 1
            parts.append(String(format: "crease added at a jump of %.0f%%", c.step * 100))
        }
    }
    guard out.moved + out.added + out.dropped > 0 else {
        if !creases.isEmpty { out.log.append("creases by the light: " + parts.joined(separator: "; ") + "; nothing to change") }
        return out
    }
    func fitted(_ lines: [(Vec3, Vec3)]) -> FoldFitResult? {
        var opt = fold
        if lines.isEmpty { opt.forcePanels = 1 } else { opt.creaseLines = lines }
        return fitFoldModel(points: points, weights: weights, toward: toward, options: opt)
    }
    var fittedOnce = fitted(lines)
    // Added creases that depth does not bend at are taken out again, flattest first.
    while let fit = fittedOnce, fit.creases.count == lines.count, addedLine.contains(true) {
        // The fit has the creases in order across the page; so put the lines.
        let order = lines.indices.sorted {
            (0.5 * (lines[$0].0 + lines[$0].1) - fit.model.origin).dot(fit.model.profileAxis)
                < (0.5 * (lines[$1].0 + lines[$1].1) - fit.model.origin).dot(fit.model.profileAxis)
        }
        var flattest: (line: Int, angle: Double)?
        for (k, li) in order.enumerated() where addedLine[li] {
            let a = abs(fit.creases[k].foldAngleDeg)
            if a < options.confirmFoldDeg, flattest == nil || a < flattest!.angle { flattest = (li, a) }
        }
        guard let out0 = flattest else { break }
        lines.remove(at: out0.line); addedLine.remove(at: out0.line)
        out.added -= 1
        parts.append(String(format: "an added crease taken out again: depth bends only %.1f° there", out0.angle))
        guard out.moved + out.added + out.dropped > 0 else {
            out.log.append("creases by the light: " + parts.joined(separator: "; ") + "; nothing to change")
            return out
        }
        fittedOnce = fitted(lines)
    }
    guard let second = fittedOnce else {
        out.log.append("creases by the light: " + parts.joined(separator: "; ") + "; the second fit failed, the first stands")
        out.moved = 0; out.added = 0; out.dropped = 0
        return out
    }
    let limit = first.residuals.rms * (1 + options.rmsSlack) + options.rmsSlackMeters
    let angles = second.creases.map { String(format: "%.1f°", $0.foldAngleDeg) }.joined(separator: ", ")
    let verdict = String(format: "fit error %.2f mm before, %.2f mm after (folds now %@)",
                         first.residuals.rms * 1000, second.residuals.rms * 1000, angles.isEmpty ? "none" : angles)
    if second.residuals.rms <= limit {
        out.fit = second
        out.log.append("creases by the light: " + parts.joined(separator: "; ") + "; " + verdict + "; kept")
    } else {
        out.log.append("creases by the light: " + parts.joined(separator: "; ") + "; " + verdict + "; depth disagrees, the first fit stands")
        out.moved = 0; out.added = 0; out.dropped = 0
    }
    return out
}

private func distance(from p: Vec3, toLine a: Vec3, _ b: Vec3) -> Double {
    let d = b - a
    let len2 = d.dot(d)
    guard len2 > 0 else { return (p - a).dot(p - a).squareRoot() }
    let q = a + d * ((p - a).dot(d) / len2)
    return (p - q).dot(p - q).squareRoot()
}

/// How far apart two fits put the same points of the photo once unfolded: for a grid of
/// points over the page, the place each has on the first sheet and the place its line of
/// sight has on the second, compared after the best turn and shift. Meters.
func unfoldingChange(from first: FoldModel, to second: FoldModel, page: [Vec2], eye: Vec3) -> (rms: Double, max: Double)? {
    guard page.count == 4 else { return nil }
    var a: [Vec2] = [], b: [Vec2] = []
    let n = 14
    for i in 0...n {
        for j in 0...n {
            let u = Double(i) / Double(n), v = Double(j) / Double(n)
            let top = Vec2(page[0].x + (page[1].x - page[0].x) * u, page[0].y + (page[1].y - page[0].y) * u)
            let bottom = Vec2(page[3].x + (page[2].x - page[3].x) * u, page[3].y + (page[2].y - page[3].y) * u)
            let p = Vec2(top.x + (bottom.x - top.x) * v, top.y + (bottom.y - top.y) * v)
            let world = first.surfacePoint(s: p.x, t: p.y)
            guard let hit = second.intersect(rayOrigin: eye, direction: world - eye) else { continue }
            a.append(p); b.append(Vec2(hit.s, hit.t))
        }
    }
    guard a.count >= 20 else { return nil }
    let m = Double(a.count)
    let ca = Vec2(a.map { $0.x }.reduce(0, +) / m, a.map { $0.y }.reduce(0, +) / m)
    let cb = Vec2(b.map { $0.x }.reduce(0, +) / m, b.map { $0.y }.reduce(0, +) / m)
    var sxx = 0.0, sxy = 0.0
    for i in a.indices {
        let ax = a[i].x - ca.x, ay = a[i].y - ca.y, bx = b[i].x - cb.x, by = b[i].y - cb.y
        sxx += ax * bx + ay * by; sxy += ax * by - ay * bx
    }
    let angle = atan2(sxy, sxx), c = cos(angle), sn = sin(angle)
    var sum = 0.0, worst = 0.0
    for i in a.indices {
        let ax = a[i].x - ca.x, ay = a[i].y - ca.y
        let dx = (ax * c - ay * sn) - (b[i].x - cb.x), dy = (ax * sn + ay * c) - (b[i].y - cb.y)
        let d2 = dx * dx + dy * dy
        sum += d2; worst = max(worst, d2)
    }
    return ((sum / m).squareRoot(), worst.squareRoot())
}
