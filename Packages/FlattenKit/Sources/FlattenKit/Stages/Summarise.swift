import Foundation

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
    let judged = confidenceAfterTheJudge(confidence: judgement.confidence, cuts: judgement.cuts, margin: outline.margin,
                                         without: options.edges.without)
    let pageConfidence = judged.confidence
    if judged.thin {
        runLog.warnings.append("Another outline of the page scores about as well as the one taken. See that nothing is cut off or added.")
    }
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
    let askPageBeyond = outline.pageBeyond
    var pageBeyond: Double?
    var pageWidthMM: Double?, pageHeightMM: Double?, paperSize: String?
    var paperShape: String?, paperShapeMM: [Double]?
    var pageCorners: [[Double]]?, pageOutline: [[Double]]?
    if let fp = flatPage {
        let across = layout.sAlongX ? fp.lengthAlongS : fp.lengthAlongT
        let down = layout.sAlongX ? fp.lengthAlongT : fp.lengthAlongS
        pageWidthMM = (across * 1e4).rounded() / 10
        pageHeightMM = (down * 1e4).rounded() / 10
        paperSize = nearestPaperSize(across, down, tolerance: PageEdgeLimits.paperSizeTolerance)
        if let shape = paperSizeByShape(across, down) {
            paperShape = shape.name
            paperShapeMM = [(shape.short * 1e4).rounded() / 10, (shape.long * 1e4).rounded() / 10]
        }
        if fp.refinedSides < 4 {
            runLog.notes.append("\(4 - fp.refinedSides) of the page's 4 edges could not be sharpened in the unfolded picture and are placed roughly.")
        }
        // Corners clockwise as the picture shows them, from its top-left.
        var ring = fp.corners
        let px = ring.map { layout.pixel(s: $0.x, t: $0.y) }
        var area = 0.0
        for i in 0..<4 { area += px[i].x * px[(i + 1) % 4].y - px[(i + 1) % 4].x * px[i].y }
        if area < 0 { ring.reverse() }
        let pr = ring.map { layout.pixel(s: $0.x, t: $0.y) }
        let first = (0..<4).min { pr[$0].x + pr[$0].y < pr[$1].x + pr[$1].y } ?? 0
        ring = Array(ring[first...] + ring[..<first])
        func onSheet(_ p: Vec2) -> Vec3 { sheet?.mesh.point(s: p.x, t: p.y) ?? model.surfacePoint(s: p.x, t: p.y) }
        func inPhoto(_ p: Vec2) -> [Double]? {
            guard let uv = k.project(w2c.transformPoint(onSheet(p))) else { return nil }
            return [(uv.x * 10).rounded() / 10, (uv.y * 10).rounded() / 10]
        }
        var corners: [[Double]] = [], outline: [[Double]] = []
        for i in 0..<4 {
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
        if corners.count == 4 { pageCorners = corners; pageOutline = outline }
        pageBeyond = askPageBeyond.map { ($0(ring.map(onSheet)) * 1000).rounded() / 1000 }
    }
    if pageLookedFor { runLog.timings.edges = edgeTime }

    if pageLookedFor, flatPage == nil {
        // Nothing was unrolled: the notes on how a page is modelled do not apply.
    } else if sheet != nil {
        runLog.notes.append("The page was flattened through a fine net settled on the depth readings (a prototype). It follows curl in two directions and a lifted corner as far as the depth sensor sees them; wrinkles finer than a centimetre are not unrolled, and lens distortion is not corrected.")
    } else {
    runLog.notes.append("The page is modelled as bent along one direction only: straight, parallel folds (four panels at most) or a smooth curve with straight rulings. Curl in two directions, a single lifted corner and wrinkles are not unrolled, and lens distortion is not corrected.")
    }

    func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
    runLog.timings.load = r3(runLog.timings.load); runLog.timings.region = r3(runLog.timings.region); runLog.timings.points = r3(runLog.timings.points)
    runLog.timings.align = r3(runLog.timings.align); runLog.timings.fit = r3(runLog.timings.fit); runLog.timings.flatten = r3(runLog.timings.flatten)
    runLog.timings.plain = r3(runLog.timings.plain); runLog.timings.total = r3(runLog.timings.total)
    runLog.timings.edges = runLog.timings.edges.map(r3)
    // Crease positions count from the page's edge when it was found, else from the edge
    // of the fitted region. The page may be turned a little against the creases, so
    // measure where each crease crosses the page's middle.
    let cosTurn = Maths.cos(turn), sinTurn = Maths.sin(turn)
    func creasePosition(_ flatS: Double) -> Double {
        guard flatPage != nil else { return flatS - fit.bounds.sMin }
        let tMid = 0.5 * (shown.tMin + shown.tMax)
        // s = s′·cos − t′·sin on the crease, at t′ = tMid.
        return (flatS + tMid * sinTurn) / max(0.5, cosTurn) - shown.sMin
    }
    var summary = FlattenSummary(
        stillIndex: still.index, stillFile: still.imageFile, dpi: dpi,
        widthPixels: layout.width, heightPixels: layout.height,
        widthMM: r3(Double(layout.width) / layout.pixelsPerMeter * 1000),
        heightMM: r3(Double(layout.height) / layout.pixelsPerMeter * 1000),
        plainWidthPixels: plainLayout?.width, plainHeightPixels: plainLayout?.height,
        panelCount: fit.panelCount,
        creases: fit.creases.map {
            FlattenCrease(positionMM: r3(creasePosition($0.flatS) * 1000),
                          foldAngleDeg: ($0.foldAngleDeg * 100).rounded() / 100)
        },
        curved: fit.model.isCurved ? true : nil,
        curveRiseMM: fit.model.isCurved ? r3(fit.model.bulge * 1000) : nil,
        residualRmsMM: r3(fit.residuals.rms * 1000),
        singlePlaneRmsMM: plane.map { r3($0.rms * 1000) },
        poseMode: mode, stillPoseTracked: !borrowStillPose,
        framesUsed: n, frameCount: manifest.depthFrames.count,
        medianPageDistanceM: verdict.map { ($0.medianDistance * 1e4).rounded() / 1e4 },
        timings: runLog.timings, warnings: runLog.warnings, notes: runLog.notes,
        pageFound: pageLookedFor ? (pageCorners != nil) : nil,
        pageWidthMM: pageWidthMM, pageHeightMM: pageHeightMM, pageConfidence: pageConfidence,
        paperSize: paperSize, paperShape: paperShape, paperShapeMM: paperShapeMM,
        scaledToPaper: scaledToPaper,
        squared: squared,
        pageCorners: pageCorners, pageOutline: pageOutline, sheetMesh: sheet?.summary)
    // Photo pixels to the inch of paper at the page: focal length (pixels) over distance.
    summary.photoDPI = verdict.flatMap { v -> Double? in
        guard v.medianDistance > 0 else { return nil }
        return (0.5 * (k.fx + k.fy) / v.medianDistance * 0.0254 * 10).rounded() / 10
    }
    summary.linePolish = linePolish
    summary.edgeStraighten = edgeStraighten
    summary.tone = clean.tone
    summary.parallax = parallaxReport
    summary.confidenceCuts = judged.cuts
    summary.outlineScore = outline.score.map { r3($0) }
    summary.outlineMargin = outline.margin.map { r3($0) }
    summary.outlineJudgeChose = outline.judgeChose
    summary.pageBeyond = pageBeyond
    summary.folds = surface.folds
    if options.givenOutline != nil { summary.outlineSource = "given" }
    // How the page was captured, for the verdict (ScanQuality.swift).
    var quality = CaptureQualityReport()
    quality.photoEdgeWidthPixels = still.sharpness?.edgeWidthPixels
    quality.photoMotionBlurPixels = still.motion?.blurPixels
    if let corners = pageCorners {
        quality.cornersOffPhoto = cornersOffPhoto(corners, photoWidth: image.width, photoHeight: image.height)
        // The photo's scale on the page: the page's size round its outline over the outline's length in the photo.
        if let ring = pageOutline, let across = pageWidthMM, let down = pageHeightMM {
            var length = 0.0
            for i in ring.indices {
                let a = ring[i], b = ring[(i + 1) % ring.count]
                length += ((b[0] - a[0]) * (b[0] - a[0]) + (b[1] - a[1]) * (b[1] - a[1])).squareRoot()
            }
            if length > 0 {
                let shown = pageOnPhotoBorder(image, outline: ring, mmPerPixel: 2 * (across + down) / length)
                quality.pageOnPhotoBorderMM = (shown * 10).rounded() / 10
            }
        }
        quality.blownShare = blownShare(of: image, corners: corners).map { ($0 * 1000).rounded() / 1000 }
        quality.glareSpotShare = glareSpot(of: image, corners: corners).map { ($0 * 1000).rounded() / 1000 }
    }
    summary.capture = quality
    // What the trim painted past a straight side (PageEvidence.swift). With no page the
    // picture is the photo, and nothing was painted.
    if summary.pageFound == true {
        summary.edgePaint = edgePaint(flattened, mmPerPixel: summary.widthMM > 0 ? summary.widthMM / Double(max(1, summary.widthPixels)) : nil,
                                      notOfTheRectangle: clean.sidesNotOfTheRectangle)
    }
    summary.wrinkles = wrinkleSignal(flattened, mmPerPixel: 1000 / layout.pixelsPerMeter,
                                     background: options.background, ink: polishInk)
    if summary.pageFound == false { summary.wrinkles?.likely = false }
    return summary
}
