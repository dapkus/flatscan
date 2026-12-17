import Foundation

// Limits named by cleanup row 16 (docs/STAGES.md). Each value is the literal that stood in the code, in the
// type the code gave it, and the code was not changed otherwise. The comment after a constant gives its unit or
// share where that is known; where there is none, unit, bin and source were not recorded. Grouped by the
// function that uses them; the header names the first.
// unroll
private let widthFactor1: Double = 20
private let turnMinRad: Double = 0.002  // rad; below this the picture is not turned
private let minDPI: Double = 10  // dpi
private let metresToCM: Double = 100  // metres to centimetres
private let cornerCount: Double = 4  // as Double: the mean of four corners
private let overhangCutStationsLimit: Int = 5  // stations

/// The photo unrolled (docs/STAGES.md, stage 4), before the trim: the picture with some
/// table round the page, and what it was made with. The trim, the clean and the summary
/// read these.
struct FlatPicture {
    var image: RGB8Image
    var layout: FlattenLayout
    var dpi: Double
    /// How the picture is turned against the sheet's axes, and the box of the sheet it shows.
    var turn: Double; var shown: FlatBounds
    /// The margin the page is cropped with (the picture itself is made with `workMargin`).
    var margin: Double
    /// The trim's options as this picture was made and is trimmed with: the caller's, with
    /// the one the sheet's flatness decides (`overhangEndsAtADarkerStep`) set.
    var trimOptions: TrimOptions
}

/// Unrolls the photo onto the flat sheet: chooses the picture's box, turn and DPI, makes
/// it through the net or the fold model, and makes it again with more room where paper
/// runs past it. `trimOptions` is what the trim probe is run with. Moved whole out of
/// `flattenOnce` (as far as the end of the second unrolling; the trim itself, and what
/// follows it, stay there for now).
func unroll(model: FoldModel, fit: FoldFitResult, cells: (points: [Vec3], weights: [Double]?), page: FlatPage?,
            net: SheetMeshFit?, worldToCamera w2c: Mat4, intrinsics k: Intrinsics, image: RGB8Image,
            trimOptions: TrimOptions, options: FlattenOptions, runLog: inout RunLog) -> FlatPicture {
    runLog.stage("flattening the photo")
    var dpi = options.dpi
    // With the page found the picture is the page and a little more, turned so its sides
    // run along the picture's. Otherwise it is the fitted region and a wider margin.
    var shown = page?.bounds ?? fit.bounds
    let margin = page != nil ? options.edges.cropMargin : options.margin
    // With the page found the picture is first made with some table round it, in which
    // the paper's edge is looked for; it is cropped afterwards (Trim.swift).
    let workMargin = page != nil ? max(margin, options.trim.workMargin) : margin
    var turn = page?.rotation ?? 0
    if page == nil {
        // No page outline: the fitted region's own axes follow its creases, which may lie
        // any way round (and mean nothing when the region takes in the desk). Keep the
        // picture the way the photo is: turn it so that the photo's horizontal, laid on
        // the sheet, runs along the picture's rows or columns, whichever is nearer.
        let sc = 0.5 * (fit.bounds.sMin + fit.bounds.sMax), tc = 0.5 * (fit.bounds.tMin + fit.bounds.tMax)
        let c2w = w2c.inverseRigid
        func onSheet(_ u: Double, _ v: Double) -> (s: Double, t: Double)? {
            model.intersect(rayOrigin: c2w.t, direction: c2w.r * k.ray(u: u, v: v)).map { ($0.s, $0.t) }
        }
        let d = Double(image.width) / widthFactor1
        if let p0 = k.project(w2c.transformPoint(model.surfacePoint(s: sc, t: tc))),
           let a = onSheet(p0.x - d, p0.y), let b = onSheet(p0.x + d, p0.y) {
            var angle = atan2(b.t - a.t, b.s - a.s)
            angle -= (angle / (Double.pi / 2)).rounded() * (Double.pi / 2)
            if abs(angle) > turnMinRad {
                // The region's box in the turned coordinates.
                let ca = cos(angle), sa = sin(angle)
                var box = FlatBounds(sMin: .infinity, sMax: -.infinity, tMin: .infinity, tMax: -.infinity)
                for p in cells.points {
                    let f = fit.model.unfold(p)
                    guard f.s >= fit.bounds.sMin, f.s <= fit.bounds.sMax, f.t >= fit.bounds.tMin, f.t <= fit.bounds.tMax else { continue }
                    let fs = f.s * ca + f.t * sa, ft = -f.s * sa + f.t * ca
                    box.sMin = min(box.sMin, fs); box.sMax = max(box.sMax, fs)
                    box.tMin = min(box.tMin, ft); box.tMax = max(box.tMax, ft)
                }
                if box.sMin < box.sMax, box.tMin < box.tMax {
                    turn = angle
                    shown = box
                }
            }
        }
    }
    var layout = makeFlattenLayout(model: model, bounds: shown, dpi: dpi, margin: workMargin,
                                   intrinsics: k, worldToCamera: w2c, rotation: turn)
    if layout.width * layout.height > options.maxOutputPixels {
        dpi = (dpi * (Double(options.maxOutputPixels) / Double(layout.width * layout.height)).squareRoot()).rounded(.down)
        dpi = max(minDPI, dpi)
        layout = makeFlattenLayout(model: model, bounds: shown, dpi: dpi, margin: workMargin,
                                   intrinsics: k, worldToCamera: w2c, rotation: turn)
        runLog.notes.append(String(format: "The region is large (%.0f × %.0f cm), so the picture was made at %.0f DPI instead of %.0f.",
                            shown.length * metresToCM, shown.width * metresToCM, dpi, options.dpi))
    }
    var flattened = net.map {
        flattenImageInBands(mesh: $0.mesh, layout: layout, still: image, intrinsics: k, worldToCamera: w2c, background: options.background)
    } ?? flattenImage(model: model, layout: layout, still: image, intrinsics: k, worldToCamera: w2c,
                      background: options.background)
    // A curled-up corner or a lifted edge can bow out past the outline further than the
    // table shown round it. Where the paper is still paper at the picture's end, the
    // picture is made again with more room on that side (Trim.swift follows it there).
    if let fp = page, options.trim.followOverhang {
        let q = fp.corners.map { c -> Vec2 in let p = layout.pixel(s: c.x, t: c.y); return Vec2(p.x, p.y) }
        if let probe = findPageTrim(flattened, page: q, pixelsPerMeter: layout.pixelsPerMeter, options: trimOptions) {
            let cr = cos(turn), sr = sin(turn)
            let turned = fp.corners.map { Vec2($0.x * cr + $0.y * sr, -$0.x * sr + $0.y * cr) }
            let mid = Vec2(turned.reduce(0) { $0 + $1.x } / cornerCount, turned.reduce(0) { $0 + $1.y } / cornerCount)
            var wider = shown
            var sidesCut = 0
            let more = options.trim.overhangReach
            for (i, side) in probe.sides.enumerated() where side.overhangCut >= overhangCutStationsLimit {
                let a = turned[i], b = turned[(i + 1) % 4]
                let dx = (a.x + b.x) / 2 - mid.x, dy = (a.y + b.y) / 2 - mid.y
                if abs(dx) >= abs(dy) {
                    if dx >= 0 { wider.sMax = shown.sMax + more } else { wider.sMin = shown.sMin - more }
                } else {
                    if dy >= 0 { wider.tMax = shown.tMax + more } else { wider.tMin = shown.tMin - more }
                }
                sidesCut += 1
            }
            if sidesCut > 0 {
                shown = wider
                layout = makeFlattenLayout(model: model, bounds: shown, dpi: dpi, margin: workMargin,
                                           intrinsics: k, worldToCamera: w2c, rotation: turn)
                flattened = net.map {
                    flattenImageInBands(mesh: $0.mesh, layout: layout, still: image, intrinsics: k, worldToCamera: w2c, background: options.background)
                } ?? flattenImage(model: model, layout: layout, still: image, intrinsics: k, worldToCamera: w2c,
                                  background: options.background)
                runLog.edgeLog.append("trim: the paper runs past the picture on \(sidesCut) side\(sidesCut == 1 ? "" : "s") (a curled or lifted edge); the picture was made again with \(Int(more * 1000)) mm more room there")
            }
        }
    }
    return FlatPicture(image: flattened, layout: layout, dpi: dpi, turn: turn, shown: shown, margin: margin, trimOptions: trimOptions)
}
