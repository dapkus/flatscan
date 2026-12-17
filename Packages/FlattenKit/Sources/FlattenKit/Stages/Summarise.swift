import Foundation

// Limits named by cleanup row 16 (docs/STAGES.md). Each value is the literal that stood in the code, in the
// type the code gave it, and the code was not changed otherwise. The comment after a constant gives its unit or
// share where that is known; where there is none, unit, bin and source were not recorded. Grouped by the
// function that uses them; the header names the first.
// summarise
private let metresToTenthMM: Double = 1e4  // metres to tenths of a millimetre
private let tenthMMPerMM: Double = 10  // tenths of a millimetre in a millimetre
private let sideCount: Int = 4  // sides of a page
private let cornerCount: Int = 4  // corners of a page
// inPhoto
private let roundTo1Place: Double = 10  // rounds a figure to tenths
// r3
private let roundTo3Places: Double = 1000  // rounds a figure to thousandths
// summarise
private let metresToMM: Double = 1000  // metres to millimetres
private let roundTo2Places: Double = 100  // rounds a figure to hundredths
private let roundTo4Places: Double = 1e4  // rounds a figure to ten-thousandths

/// Everything the summary and the verdict say, from the stages' records (docs/STAGES.md,
/// stage 8): the page's size, corners and outline in the photo, the folds, the timings
/// (rounded here), the capture's quality and the wrinkle report. Moved whole out of
/// `flattenOnce`; it still appends the last notes to `runLog`, in the same place.
func summarise(manifest: CaptureManifest, still: StillRecord, image: RGB8Image, k: Intrinsics, model: FoldModel,
               stack: DepthStack, outline: PageOutline, judgement: PageJudgement, surface: SheetSurface,
               picture clean: CleanPicture, plain: PlainPicture, options: FlattenOptions, runLog: inout RunLog) -> FlattenSummary {
    let fit = surface.fit
    let plane = surface.plane
    let mode = surface.poseMode
    let pageConfidence = judgement.confidence
    let edgeTime = judgement.edgeSeconds
    let n = surface.framesUsed
    let w2c = surface.stillWorldToCamera
    let flatPage = surface.page
    let sheet = surface.net
    let parallaxReport = surface.parallax
    let verdict = stack.depthVerdict
    let borrowStillPose = stack.stillPoseBorrowed
    let pageLookedFor = outline.lookedFor
    let flattened = clean.picture.image
    let layout = clean.picture.layout
    let dpi = clean.picture.dpi, turn = clean.picture.turn, shown = clean.picture.shown
    let scaledToPaper = clean.scaledToPaper, squared = clean.squared
    let linePolish = clean.linePolish, polishInk = clean.ink, edgeStraighten = clean.edgeStraighten
    let plainLayout = plain.layout
    var pageWidthMM: Double?, pageHeightMM: Double?, paperSize: String?
    var paperShape: String?, paperShapeMM: [Double]?
    var pageCorners: [[Double]]?, pageOutline: [[Double]]?
    if let fp = flatPage {
        let across = layout.sAlongX ? fp.lengthAlongS : fp.lengthAlongT
        let down = layout.sAlongX ? fp.lengthAlongT : fp.lengthAlongS
        pageWidthMM = (across * metresToTenthMM).rounded() / tenthMMPerMM
        pageHeightMM = (down * metresToTenthMM).rounded() / tenthMMPerMM
        paperSize = nearestPaperSize(across, down, tolerance: options.edges.paperSizeTolerance)
        if let shape = paperSizeByShape(across, down) {
            paperShape = shape.name
            paperShapeMM = [(shape.short * metresToTenthMM).rounded() / tenthMMPerMM, (shape.long * metresToTenthMM).rounded() / tenthMMPerMM]
        }
        if fp.refinedSides < sideCount {
            runLog.notes.append("\(4 - fp.refinedSides) of the page's 4 edges could not be sharpened in the unfolded picture and are placed roughly.")
        }
        // Corners clockwise as the picture shows them, from its top-left.
        var ring = fp.corners
        let px = ring.map { layout.pixel(s: $0.x, t: $0.y) }
        var area = 0.0
        for i in 0..<cornerCount { area += px[i].x * px[(i + 1) % 4].y - px[(i + 1) % 4].x * px[i].y }
        if area < 0 { ring.reverse() }
        let pr = ring.map { layout.pixel(s: $0.x, t: $0.y) }
        let first = (0..<cornerCount).min { pr[$0].x + pr[$0].y < pr[$1].x + pr[$1].y } ?? 0
        ring = Array(ring[first...] + ring[..<first])
        func inPhoto(_ p: Vec2) -> [Double]? {
            let on = sheet?.mesh.point(s: p.x, t: p.y) ?? model.surfacePoint(s: p.x, t: p.y)
            guard let uv = k.project(w2c.transformPoint(on)) else { return nil }
            return [(uv.x * roundTo1Place).rounded() / roundTo1Place, (uv.y * roundTo1Place).rounded() / roundTo1Place]
        }
        var corners: [[Double]] = [], outline: [[Double]] = []
        for i in 0..<cornerCount {
            let a = ring[i], b = ring[(i + 1) % 4]
            guard let pa = inPhoto(a) else { continue }
            corners.append(pa); outline.append(pa)
            // Where creases cross this side.
            var cuts: [Double] = []
            for j in 1..<max(1, model.panelCount) {
                let s = model.arc[j]
                if (a.x - s) * (b.x - s) < 0 { cuts.append((s - a.x) / (b.x - a.x)) }
            }
            for f in cuts.sorted() {
                if let p = inPhoto(Vec2(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f)) { outline.append(p) }
            }
        }
        if corners.count == cornerCount { pageCorners = corners; pageOutline = outline }
    }
    if pageLookedFor { runLog.timings.edges = edgeTime }

    if sheet != nil {
        runLog.notes.append("The page was flattened through a fine net settled on the depth readings (a prototype). It follows curl in two directions and a lifted corner as far as the depth sensor sees them; wrinkles finer than a centimetre are not unrolled, and lens distortion is not corrected.")
    } else {
    runLog.notes.append("The page is modelled as bent along one direction only: straight, parallel folds (four panels at most) or a smooth curve with straight rulings. Curl in two directions, a single lifted corner and wrinkles are not unrolled, and lens distortion is not corrected.")
    }

    func r3(_ v: Double) -> Double { (v * roundTo3Places).rounded() / roundTo3Places }
    runLog.timings.load = r3(runLog.timings.load); runLog.timings.region = r3(runLog.timings.region); runLog.timings.points = r3(runLog.timings.points)
    runLog.timings.align = r3(runLog.timings.align); runLog.timings.fit = r3(runLog.timings.fit); runLog.timings.flatten = r3(runLog.timings.flatten)
    runLog.timings.plain = r3(runLog.timings.plain); runLog.timings.total = r3(runLog.timings.total)
    runLog.timings.edges = runLog.timings.edges.map(r3)
    // Crease positions count from the page's edge when it was found, else from the edge
    // of the fitted region. The page may be turned a little against the creases, so
    // measure where each crease crosses the page's middle.
    let cosTurn = cos(turn), sinTurn = sin(turn)
    func creasePosition(_ flatS: Double) -> Double {
        guard flatPage != nil else { return flatS - fit.bounds.sMin }
        let tMid = 0.5 * (shown.tMin + shown.tMax)
        // s = s′·cos − t′·sin on the crease, at t′ = tMid.
        return (flatS + tMid * sinTurn) / max(0.5, cosTurn) - shown.sMin
    }
    var summary = FlattenSummary(
        stillIndex: still.index, stillFile: still.imageFile, dpi: dpi,
        widthPixels: layout.width, heightPixels: layout.height,
        widthMM: r3(Double(layout.width) / layout.pixelsPerMeter * metresToMM),
        heightMM: r3(Double(layout.height) / layout.pixelsPerMeter * metresToMM),
        plainWidthPixels: plainLayout?.width, plainHeightPixels: plainLayout?.height,
        panelCount: fit.panelCount,
        creases: fit.creases.map {
            FlattenCrease(positionMM: r3(creasePosition($0.flatS) * metresToMM),
                          foldAngleDeg: ($0.foldAngleDeg * roundTo2Places).rounded() / roundTo2Places)
        },
        curved: fit.model.isCurved ? true : nil,
        curveRiseMM: fit.model.isCurved ? r3(fit.model.bulge * metresToMM) : nil,
        residualRmsMM: r3(fit.residuals.rms * metresToMM),
        singlePlaneRmsMM: plane.map { r3($0.rms * metresToMM) },
        poseMode: mode, stillPoseTracked: !borrowStillPose,
        framesUsed: n, frameCount: manifest.depthFrames.count,
        medianPageDistanceM: verdict.map { ($0.medianDistance * roundTo4Places).rounded() / roundTo4Places },
        timings: runLog.timings, warnings: runLog.warnings, notes: runLog.notes,
        pageFound: pageLookedFor ? (pageCorners != nil) : nil,
        pageWidthMM: pageWidthMM, pageHeightMM: pageHeightMM, pageConfidence: pageConfidence,
        paperSize: paperSize, paperShape: paperShape, paperShapeMM: paperShapeMM,
        scaledToPaper: scaledToPaper,
        squared: squared,
        pageCorners: pageCorners, pageOutline: pageOutline, sheetMesh: sheet?.summary)
    summary.linePolish = linePolish
    summary.edgeStraighten = edgeStraighten
    summary.parallax = parallaxReport
    summary.confidenceCuts = judgement.cuts
    summary.folds = surface.folds
    // How the page was captured, for the verdict (ScanQuality.swift).
    var quality = CaptureQualityReport()
    quality.photoEdgeWidthPixels = still.sharpness?.edgeWidthPixels
    quality.photoMotionBlurPixels = still.motion?.blurPixels
    if let corners = pageCorners {
        quality.cornersOffPhoto = cornersOffPhoto(corners, photoWidth: image.width, photoHeight: image.height)
        quality.blownShare = blownShare(of: image, corners: corners).map { ($0 * roundTo3Places).rounded() / roundTo3Places }
        quality.glareSpotShare = glareSpot(of: image, corners: corners).map { ($0 * roundTo3Places).rounded() / roundTo3Places }
    }
    summary.capture = quality
    if options.reportWrinkles {
        summary.wrinkles = wrinkleSignal(flattened, mmPerPixel: metresToMM / layout.pixelsPerMeter,
                                         background: options.background, ink: polishInk, options: options.wrinkles)
        if summary.pageFound == false { summary.wrinkles?.likely = false }
    }
    return summary
}
