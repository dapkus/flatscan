import Foundation

/// The paper's height over the cleaned picture is sampled on a grid this far apart, mm.
private let spreadHeightGridMM = 4.0

/// Looks for the gutter of an open book in the cleaned picture, and for the outer edge of each of its
/// pages (docs/STAGES.md, "Books as pages"; the models are in Spread.swift and PageOfBook.swift). Reads the picture
/// and the surface it was unrolled through, and the light of the photo from `unrolled`, the picture before it was cleaned; changes
/// nothing. Nil when the page was not found.
func splitSpread(_ cleaned: CleanPicture, unrolled: FlatPicture, surface: SheetSurface, model: FoldModel, runLog: inout RunLog) -> SpreadReport? {
    guard surface.page != nil else { return nil }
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
    let photo = unrolled.image, photoLayout = unrolled.layout
    /// The photo's light at a place of the finished picture: the same place of the sheet in the picture as it was unrolled.
    func photoLight(_ x: Double, _ y: Double, over n: Int) -> (Double, Double, Double) {
        let f = layout.flat(x: x, y: y), p = photoLayout.pixel(s: f.s, t: f.t)
        let x0 = Int((p.x - Double(n - 1) / 2).rounded()), y0 = Int((p.y - Double(n - 1) / 2).rounded())
        var sum = (0.0, 0.0, 0.0)
        for v in y0..<(y0 + n) { for u in x0..<(x0 + n) {
            let i = (max(0, min(photo.height - 1, v)) * photo.width + max(0, min(photo.width - 1, u))) * 3
            sum.0 += Double(photo.pixels[i]); sum.1 += Double(photo.pixels[i + 1]); sum.2 += Double(photo.pixels[i + 2])
        } }
        let count = Double(n * n)
        return (sum.0 / count, sum.1 / count, sum.2 / count)
    }
    guard var report = findSpread(picture, mmPerPixel: mmPerPixel, heights: grid, photoLight: photoLight) else { return nil }
    runLog.edgeLog.append(String(format: "spread: %@ (%.2f s)", report.why, RunLog.now() - t0))
    if report.split {
        let t1 = RunLog.now()
        let edges = findPageEdges(picture, mmPerPixel: mmPerPixel, spread: report)
        if edges.contains(where: { $0 != nil }) { report.pageEdges = edges }
        for (page, edge) in edges.enumerated() {
            runLog.edgeLog.append(edge.map {
                let a = median($0.at)
                return String(format: "page %d of the spread: its outer edge lies %.0f mm inside the outline, score %.2f", page + 1,
                              (page == 0 ? a : Double(report.extent) - a) * mmPerPixel, $0.score)
            } ?? "page \(page + 1) of the spread: no outer edge inside the outline")
        }
        runLog.edgeLog.append(String(format: "the pages' outer edges took %.2f s", RunLog.now() - t1))
    }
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
