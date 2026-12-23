import Foundation

/// The paper's height over the cleaned picture is sampled on a grid this far apart, mm.
private let spreadHeightGridMM = 4.0

/// Looks for the gutter of an open book in the cleaned picture (docs/STAGES.md, "Books as pages";
/// the model is in Spread.swift). Reads the picture, the surface it was unrolled through and the
/// sharp folds of the depth fit; changes nothing. Nil when the page was not found.
func splitSpread(_ cleaned: CleanPicture, surface: SheetSurface, model: FoldModel, runLog: inout RunLog) -> SpreadReport? {
    guard let page = surface.page else { return nil }
    let t0 = RunLog.now()
    let picture = cleaned.picture.image, layout = cleaned.picture.layout
    let mmPerPixel = 1000 / (layout.pixelsPerMeter * (layout.xScale + layout.yScale) / 2)
    // The surface under each grid point, and one plane through them all.
    let cell = spreadHeightGridMM / mmPerPixel
    let columns = Int(Double(picture.width) / cell) + 1, rows = Int(Double(picture.height) / cell) + 1
    var points: [Vec3] = []
    points.reserveCapacity(columns * rows)
    for j in 0..<rows { for i in 0..<columns {
        let f = layout.flat(x: Double(i) * cell, y: Double(j) * cell)
        points.append(surface.net?.mesh.point(s: f.s, t: f.t) ?? model.surfacePoint(s: f.s, t: f.t))
    } }
    var grid: HeightGrid?
    if let plane = fitPlane(points) {
        let eye = surface.stillWorldToCamera.inverseRigid.t
        let sign = plane.signedDistance(eye) >= 0 ? 1000.0 : -1000.0
        grid = HeightGrid(cell: cell, columns: columns, rows: rows, heightsMM: points.map { sign * plane.signedDistance($0) })
    }
    // Each sharp fold as two points on it in the picture.
    let mid = page.corners.reduce(0) { $0 + $1.y } / Double(max(1, page.corners.count))
    let creases = model.creaseVertices.map { v -> (Vec2, Vec2) in
        let a = layout.pixel(s: model.vertexArc[v], t: mid - 0.05), b = layout.pixel(s: model.vertexArc[v], t: mid + 0.05)
        return (Vec2(a.x, a.y), Vec2(b.x, b.y))
    }
    guard let report = findSpread(picture, mmPerPixel: mmPerPixel, heights: grid, creases: creases) else { return nil }
    runLog.edgeLog.append(String(format: "spread: %@ (%.2f s)", report.why, RunLog.now() - t0))
    return report
}

/// The two pages of a spread with their numbers, cut from `picture`, which is the picture `summary`
/// describes (the same way up: the app cuts the picture as it saved it, after its turns). In the
/// picture's own order: left then right, or top then bottom. Empty when `summary.spread` is nil, which
/// is every picture that was left whole.
public func spreadPages(of picture: RGB8Image, summary: FlattenSummary) -> [SpreadPage] {
    guard let spread = summary.spread else { return [] }
    return cutSpread(picture, spread).enumerated().map {
        SpreadPage(image: $1.page, summary: summary.pageOfSpread($0, image: $1.page, strip: $1.strip))
    }
}
