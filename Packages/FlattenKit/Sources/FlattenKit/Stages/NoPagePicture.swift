import Foundation

/// Straightening the photo as a whole leaves its rim uneven, and the picture is the
/// largest rectangle inside it. When that keeps less than this share of the photo, the
/// photo itself is shown: what was cut off might have been the page.
private let leastKeptShare: Double = 0.85
/// Places tried along the picture for each side of that rectangle.
private let rectangleSteps: Int = 80

/// What is shown when the page's edges were looked for and not found (docs/STAGES.md,
/// stage 5b): the photo, straightened through the one plane of what lies in the middle of
/// the view and cut to a clean rectangle; or, where that would lose too much of it, the
/// photo as it was taken. Never a warped photo with grey round it. `kind` is what
/// `flatten.json` calls it: "plain" or "photo".
struct NoPagePicture {
    var image: RGB8Image
    var layout: FlattenLayout
    var model: FoldModel
    var dpi: Double
    var turn: Double
    var shown: FlatBounds
    var kind: String
    /// The share of the photo the straightened picture keeps, nil when it could not be laid
    /// on the plane at all.
    var kept: Double?
}

func noPagePicture(plane model: FoldModel, photo: RGB8Image, intrinsics k: Intrinsics, worldToCamera w2c: Mat4,
                   options: FlattenOptions, runLog: inout RunLog) -> NoPagePicture {
    let c2w = w2c.inverseRigid
    let w = Double(photo.width), h = Double(photo.height)
    /// Where a pixel of the photo lies on the plane; nil when it looks past it.
    func onPlane(_ u: Double, _ v: Double) -> Vec2? {
        guard let hit = model.intersect(rayOrigin: c2w.t, direction: c2w.r * k.ray(u: u, v: v)),
              hit.lambda > 0 else { return nil }
        return Vec2(hit.s, hit.t)
    }

    // The picture keeps the way the photo was held: its rows run along the photo's.
    let step = w / 20
    var turn = 0.0
    if let a = onPlane(w / 2 - step, h / 2), let b = onPlane(w / 2 + step, h / 2) {
        let angle = Maths.atan2(b.y - a.y, b.x - a.x)
        turn = angle - (angle / (Double.pi / 2)).rounded() * (Double.pi / 2)
    }
    let c = Maths.cos(turn), sn = Maths.sin(turn)
    func turned(_ p: Vec2) -> Vec2 { Vec2(p.x * c + p.y * sn, -p.x * sn + p.y * c) }

    let rim = [Vec2(0, 0), Vec2(w - 1, 0), Vec2(w - 1, h - 1), Vec2(0, h - 1)]
    let corners = rim.compactMap { onPlane($0.x, $0.y) }.map(turned)
    var kept: Double?
    if corners.count == 4, let toPhoto = homography(from: corners, to: rim),
       let box = largestBox(inside: corners, toPhoto: toPhoto) {
        kept = box.area / (w * h)
        if box.area >= leastKeptShare * w * h {
            var dpi = options.dpi
            func laidOut() -> FlattenLayout {
                makeFlattenLayout(model: model, bounds: box.bounds, dpi: dpi, intrinsics: k, worldToCamera: w2c, rotation: turn)
            }
            var layout = laidOut()
            if layout.width * layout.height > options.maxOutputPixels {
                let share = Double(options.maxOutputPixels) / Double(layout.width * layout.height)
                dpi = max(10, (dpi * share.squareRoot()).rounded(.down))
                layout = laidOut()
            }
            let image = flattenImage(model: model, layout: layout, still: photo, intrinsics: k, worldToCamera: w2c,
                                     background: options.background)
            runLog.edgeLog.append(String(format: "no page: the photo straightened, %.0f %% of it kept", box.area / (w * h) * 100))
            return NoPagePicture(image: image, layout: layout, model: model, dpi: dpi, turn: turn, shown: box.bounds,
                                 kind: "plain", kept: kept)
        }
    }

    // The photo as it is. Its layout is that of the plane at the photo's middle: right
    // there, and only roughly toward the rim.
    var perMeter = options.dpi / 0.0254
    var centre = Vec2(0, 0)
    if let a = onPlane(w / 2 - step, h / 2), let b = onPlane(w / 2 + step, h / 2), let m = onPlane(w / 2, h / 2) {
        let apart = ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
        if apart > 1e-6 { perMeter = 2 * step / apart }
        centre = turned(m)
    }
    let small = FlatBounds(sMin: centre.x - 0.01, sMax: centre.x + 0.01, tMin: centre.y - 0.01, tMax: centre.y + 0.01)
    var layout = makeFlattenLayout(model: model, bounds: small, dpi: perMeter * 0.0254, intrinsics: k, worldToCamera: w2c, rotation: turn)
    let halfS = (layout.sAlongX ? w : h) / perMeter / 2, halfT = (layout.sAlongX ? h : w) / perMeter / 2
    layout.bounds = FlatBounds(sMin: centre.x - halfS, sMax: centre.x + halfS, tMin: centre.y - halfT, tMax: centre.y + halfT)
    layout.width = photo.width
    layout.height = photo.height
    runLog.edgeLog.append(kept.map { String(format: "no page: straightened, only %.0f %% of the photo would be kept; the photo is shown as it is", $0 * 100) }
                          ?? "no page: the photo cannot be laid on the surface; it is shown as it is")
    return NoPagePicture(image: photo, layout: layout, model: model, dpi: (perMeter * 0.0254).rounded(), turn: turn,
                         shown: layout.bounds, kind: "photo", kept: kept)
}

/// The upright box inside a convex quadrilateral that covers the most of the photo.
/// `toPhoto` maps the quadrilateral's coordinates to the photo's pixels; `area` is in those.
private func largestBox(inside quad: [Vec2], toPhoto: [Double]) -> (bounds: FlatBounds, area: Double)? {
    /// The quadrilateral's lower and upper end on the line x.
    func span(_ x: Double) -> (low: Double, high: Double)? {
        var low = Double.infinity, high = -Double.infinity
        for i in 0..<4 {
            let a = quad[i], b = quad[(i + 1) % 4]
            guard min(a.x, b.x) <= x, x <= max(a.x, b.x) else { continue }
            let f = abs(b.x - a.x) < 1e-12 ? 0 : (x - a.x) / (b.x - a.x)
            let y = a.y + (b.y - a.y) * f
            low = min(low, y); high = max(high, y)
            if abs(b.x - a.x) < 1e-12 { low = min(low, b.y); high = max(high, b.y) }
        }
        return low < high ? (low, high) : nil
    }
    let xs = quad.map(\.x)
    guard let x0 = xs.min(), let x1 = xs.max(), x1 > x0 else { return nil }
    let grid = (0...rectangleSteps).map { x0 + (x1 - x0) * Double($0) / Double(rectangleSteps) }
    let spans = grid.map(span)
    var best: (bounds: FlatBounds, area: Double)?
    for i in 0..<rectangleSteps {
        guard let a = spans[i] else { continue }
        for j in (i + 1)...rectangleSteps {
            // The quadrilateral is convex: between two lines it reaches at least as far as
            // the nearer of its ends on them.
            guard let b = spans[j] else { continue }
            let low = max(a.low, b.low), high = min(a.high, b.high)
            guard low < high else { continue }
            let ring = [Vec2(grid[i], low), Vec2(grid[j], low), Vec2(grid[j], high), Vec2(grid[i], high)]
            let shown = ring.map { p -> Vec2 in
                let q = applyHomography(toPhoto, p.x, p.y)
                return Vec2(q.0, q.1)
            }
            let area = GivenOutline.area(shown)
            if area > (best?.area ?? 0) {
                best = (FlatBounds(sMin: grid[i], sMax: grid[j], tMin: low, tMax: high), area)
            }
        }
    }
    return best
}
