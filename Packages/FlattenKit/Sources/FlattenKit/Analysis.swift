import Foundation

// The Phase 0 measurement, end to end, for one capture: find the page, measure each
// frame's noise, stack the burst with and without fine alignment, fit the tier-2 model,
// and say whether the page moved. `flatscan-analyze` is a thin shell around this.

public enum AnalysisError: Error, CustomStringConvertible {
    case noFrames
    case noPage(String)

    public var description: String {
        switch self {
        case .noFrames: return "the capture has no depth frames"
        case .noPage(let s): return "could not find the page: \(s)"
        }
    }
}

public struct AnalysisOptions {
    /// Page rectangle in depth pixels of the first frame; nil = find it automatically.
    public var roi: PixelRect? = nil
    /// Use only the first N depth frames.
    public var maxFrames: Int? = nil
    /// Height-field cell, meters; nil = the footprint of one depth pixel on the page.
    public var cellSize: Double? = nil
    /// Width of the rim of the page region left out of every fit, meters.
    public var edgeMargin = 0.006
    public var region = PageRegionOptions()
    public var stack = StackOptions()
    public var align = FineAlignOptions()
    public var fold = FoldFitOptions()
    public var motion = MotionOptions()
    /// Compute the noise-against-frames curve (the slowest part).
    public var computeCurve = true
    /// Open question for real captures, see `Intrinsics.scaled`. 0 follows the format
    /// doc literally; 0.5 assumes pixel centres at integer indices in the reference image.
    public var pixelCenterOffset = 0.0
    public var seed: UInt64 = 1
    public init() {}
}

// MARK: Report (written as report.json). Lengths are millimetres unless the name says otherwise.

public struct FrameReport: Codable {
    public var index: Int
    public var timestamp: Double
    public var trackingState: String
    /// False for a frame left out of the stack because tracking was not normal.
    public var usedInStack: Bool
    public var points: Int
    /// Residual to a single plane through this frame's page points. On a folded page
    /// this is mostly the folds, not noise.
    public var planeRmsMM: Double
    public var planeMadSigmaMM: Double
    public var planeP95MM: Double
    /// Pixel-to-pixel noise from second differences along rows. Blind to anything
    /// smooth, so it understates noise that is correlated between neighbours.
    public var pixelNoiseMM: Double
    /// Residual of this frame's points to the final stacked model: as tracked, and
    /// after fine alignment.
    public var rmsToModelTrackedMM: Double?
    public var rmsToModelAlignedMM: Double?
    /// Size of the fine-alignment nudge at the page.
    public var alignShiftMM: Double?
    public var alignRotationDeg: Double?
}

public struct CreaseReport: Codable {
    public var index: Int
    /// Distance across the flattened page from its first edge.
    public var positionMM: Double
    public var foldAngleDeg: Double
    public var dihedralDeg: Double
    /// Ends of the crease line in world coordinates, meters.
    public var end0M: [Double]
    public var end1M: [Double]
}

public struct PanelReport: Codable {
    public var index: Int
    public var widthMM: Double
    public var points: Int
    public var rmsMM: Double
    public var madSigmaMM: Double
}

public struct CandidateReport: Codable {
    public var panels: Int
    public var rmsMM: Double
    public var score: Double
    public var valid: Bool
}

public struct FoldFitReport: Codable {
    public var panels: Int
    public var creases: [CreaseReport]
    public var panelStats: [PanelReport]
    public var rmsMM: Double
    public var madSigmaMM: Double
    public var p95MM: Double
    public var points: Int
    public var trimmedPoints: Int
    /// Extent of the fitted page region across and along the creases.
    public var pageLengthMM: Double
    public var pageWidthMM: Double
    public var candidates: [CandidateReport]
    public var effectiveSampleSize: Double
    public var designEffect: Double
}

public struct StackCurvePointReport: Codable {
    public var frames: Int
    public var cells: Int
    public var cellRmsTrackedMM: Double
    public var cellRmsAlignedMM: Double?
    public var sampleRmsTrackedMM: Double
    public var sampleRmsAlignedMM: Double?
}

public struct MotionReport: Codable {
    public var evaluated: Bool
    public var pageMoved: Bool
    public var shapeMoved: Bool
    public var rigidMoved: Bool
    public var shapeChangeMM: Double
    public var controlMM: Double
    public var ratio: Double
    public var rigidShiftMM: Double
    public var rigidControlMM: Double
}

public struct RegionReport: Codable {
    public var automatic: Bool
    public var roi: PixelRect?
    public var pixels: Int
    public var meanDepthM: Double
    public var pixelFootprintMM: Double
    public var cellSizeMM: Double
}

public struct StillReport: Codable {
    public var present: Bool
    public var flattened: Bool
    public var outputFile: String?
    public var note: String
}

public struct AnalysisReport: Codable {
    public var formatVersion: Int
    public var source: String
    public var label: String
    public var frameCount: Int
    /// Frames that went into the stack.
    public var framesUsed: Int
    /// Frames whose depth bytes equalled the previous kept frame's (ARKit repeats depth
    /// maps); dropped before anything was measured.
    public var repeatedFramesDropped: Int
    /// Frames kept for per-frame noise but left out of the stack: tracking not "normal".
    public var framesExcludedForTracking: Int
    /// `settings.smoothedDepth` from the capture, if it said. True means the noise
    /// figures in this report are not valid.
    public var smoothedDepth: Bool?
    /// `warnings` from the capture, verbatim.
    public var captureWarnings: [String]
    public var pixelCenterOffset: Double
    public var hasPose: Bool
    public var depthWidth: Int
    public var depthHeight: Int
    public var region: RegionReport
    public var frames: [FrameReport]
    public var medianPlaneRmsMM: Double
    public var medianPixelNoiseMM: Double
    /// Scatter of single readings within a height-field cell (median over cells): one
    /// reading's noise as the stack sees it, before and after fine alignment.
    public var cellScatterTrackedMM: Double?
    public var cellScatterAlignedMM: Double?
    public var singleFrameFit: FoldFitReport?
    public var stackedFitTracked: FoldFitReport?
    public var stackedFitAligned: FoldFitReport?
    public var stackingCurve: [StackCurvePointReport]
    public var motion: MotionReport?
    public var still: StillReport
    public var notes: [String]
}

public struct AnalysisResult {
    public var report: AnalysisReport
    /// Page frame (world coordinates) in which stacking was done.
    public var pageFrame: PlaneFrame
    /// Fits, in page-frame coordinates.
    public var singleFrameFit: FoldFitResult?
    public var trackedFit: FoldFitResult?
    public var alignedFit: FoldFitResult?
    public var corrections: [RigidCorrection]
    public var pivot: Vec3
    public var timestamps: [Double]
    public var pixelCenterOffset: Double = 0

    /// Best available fit: aligned stack, else tracked stack, else the single frame.
    public var finalFit: FoldFitResult? { alignedFit ?? trackedFit ?? singleFrameFit }
    public var finalIsAligned: Bool { alignedFit != nil }

    /// The final model in world coordinates.
    public var worldModel: FoldModel? { finalFit?.model.transformed(by: pageFrame.localToWorld) }

    /// World → camera for a still, including the fine-alignment nudge of the depth
    /// frame nearest in time (the still shares that frame's tracking error).
    public func worldToCamera(for still: StillRecord) -> Mat4 {
        let base = (still.pose ?? .identity).inverseRigid
        guard finalIsAligned, !corrections.isEmpty else { return base }
        var best = 0
        for i in 0..<timestamps.count where abs(timestamps[i] - still.timestamp) < abs(timestamps[best] - still.timestamp) {
            best = i
        }
        let l = pageFrame.localToWorld
        let c = l * corrections[best].matrix(pivot: pivot) * l.inverseRigid
        return base * c.inverseRigid
    }

    /// Flattens `image` (the decoded still) to the page. Nil when there is no fit.
    public func flatten(still: StillRecord, image: RGB8Image, dpi: Double = 150,
                        margin: Double = 0.012) -> (image: RGB8Image, layout: FlattenLayout)? {
        guard let fit = finalFit, let model = worldModel else { return nil }
        let k = still.intrinsics(forWidth: image.width, height: image.height, pixelCenterOffset: pixelCenterOffset)
        let w2c = worldToCamera(for: still)
        let layout = makeFlattenLayout(model: model, bounds: fit.bounds, dpi: dpi, margin: margin,
                                       intrinsics: k, worldToCamera: w2c)
        return (flattenImage(model: model, layout: layout, still: image, intrinsics: k, worldToCamera: w2c), layout)
    }
}

private func mm(_ meters: Double) -> Double { (meters * 1e6).rounded() / 1e3 }

private func foldReport(_ fit: FoldFitResult, frame: PlaneFrame) -> FoldFitReport {
    FoldFitReport(
        panels: fit.panelCount,
        creases: fit.creases.map {
            CreaseReport(index: $0.index, positionMM: mm($0.flatS - fit.bounds.sMin),
                         foldAngleDeg: ($0.foldAngleDeg * 100).rounded() / 100,
                         dihedralDeg: ($0.dihedralDeg * 100).rounded() / 100,
                         end0M: frame.toWorld($0.end0).array, end1M: frame.toWorld($0.end1).array)
        },
        panelStats: fit.panelStats.map {
            PanelReport(index: $0.index, widthMM: mm($0.width), points: $0.pointCount,
                        rmsMM: mm($0.residuals.rms), madSigmaMM: mm($0.residuals.madSigma))
        },
        rmsMM: mm(fit.residuals.rms), madSigmaMM: mm(fit.residuals.madSigma), p95MM: mm(fit.residuals.p95Abs),
        points: fit.pointCount, trimmedPoints: fit.trimmedCount,
        pageLengthMM: mm(fit.bounds.length), pageWidthMM: mm(fit.bounds.width),
        candidates: fit.candidates.map {
            CandidateReport(panels: $0.panels, rmsMM: mm($0.weightedRMS),
                            score: ($0.score * 10).rounded() / 10, valid: $0.valid)
        },
        effectiveSampleSize: fit.effectiveSampleSize.rounded(),
        designEffect: (fit.designEffect * 100).rounded() / 100)
}

/// Runs the analysis on a capture folder.
public func analyzeCapture(_ capture: Capture, options: AnalysisOptions = AnalysisOptions()) throws -> AnalysisResult {
    try analyze(manifest: capture.manifest, options: options,
                depth: { try capture.depthMap($0) }, confidence: { capture.confidenceMap($0) })
}

/// Runs the analysis on frames supplied by closures (used for in-memory synthetic data).
public func analyze(manifest: CaptureManifest, options: AnalysisOptions = AnalysisOptions(),
                    depth: (DepthFrameRecord) throws -> [Float],
                    confidence: (DepthFrameRecord) -> [UInt8]? = { _ in nil }) throws -> AnalysisResult {
    let records = Array(manifest.depthFrames.prefix(options.maxFrames ?? Int.max))
    guard !records.isEmpty else { throw AnalysisError.noFrames }
    var notes: [String] = []

    // ARKit can deliver one depth map on several consecutive frames. A repeat is not a
    // new reading, so it would make stacking look worse than it is. Compare bit patterns
    // (NaN never equals itself as a number).
    var kept: [(rec: DepthFrameRecord, depth: [Float])] = []
    var repeatsDropped = 0
    for rec in records {
        let d = try depth(rec)
        guard d.count == rec.depthWidth * rec.depthHeight else {
            throw CaptureError.badBinary("\(rec.depthFile): wrong size")
        }
        if let last = kept.last, last.depth.count == d.count,
           !zip(last.depth, d).contains(where: { $0.bitPattern != $1.bitPattern }) {
            repeatsDropped += 1
            continue
        }
        kept.append((rec, d))
    }
    if repeatsDropped > 0 {
        notes.append("\(repeatsDropped) frame(s) repeated the previous frame's depth map and were dropped.")
    }

    // With ARKit, a frame whose tracking is not normal has a pose that cannot be
    // trusted: it still counts for per-frame noise but stays out of the stack.
    let judgeTracking = manifest.source == "arkit"
    var stackIdx = kept.indices.filter { !judgeTracking || kept[$0].rec.trackingState == "normal" }
    let excluded = kept.count - stackIdx.count
    if excluded > 0 {
        notes.append("\(excluded) frame(s) with tracking other than normal were left out of the stack.")
    }
    if stackIdx.isEmpty {
        stackIdx = [0]
        notes.append("No frame has normal tracking: only the first frame is fitted, nothing is stacked.")
    }
    let ref = stackIdx[0]
    let first = kept[ref].rec
    let hasPose = stackIdx.allSatisfy { kept[$0].rec.cameraToWorld != nil }
    if !hasPose && stackIdx.count > 1 {
        notes.append("No camera pose in this capture: frames are stacked as if the camera did not move.")
    }
    if manifest.settings?.smoothedDepth == true {
        notes.append("Smoothed depth was recorded: the noise figures and the stacking curve are not valid for this capture.")
    }

    // Page region and page frame from the first stacked frame.
    let depth0 = kept[ref].depth
    let k0 = first.depthIntrinsics(pixelCenterOffset: options.pixelCenterOffset)
    let pose0 = first.pose ?? .identity
    guard let region = findPageRegion(depth: depth0, confidence: confidence(first), width: first.depthWidth,
                                      height: first.depthHeight, intrinsics: k0, roi: options.roi,
                                      options: options.region, seed: options.seed) else {
        throw AnalysisError.noPage("no dominant surface near the image centre"
                                   + (options.roi == nil ? "; try --roi" : " inside the given rectangle"))
    }
    let lifted0 = liftDepthMap(depth0, width: first.depthWidth, height: first.depthHeight, intrinsics: k0,
                               cameraToWorld: pose0, mask: region.mask)
    guard let plane0 = fitPlane(lifted0.points) else { throw AnalysisError.noPage("page points are degenerate") }
    var centroid = Vec3.zero
    for p in lifted0.points { centroid += p }
    centroid = centroid / Double(lifted0.points.count)
    let frame = PlaneFrame(plane: plane0, origin: centroid, toward: pose0.t, xHint: pose0.r.column0)
    let local0 = lifted0.points.map { frame.toLocal($0) }
    var meanDepth = 0.0
    for i in lifted0.pixels { meanDepth += Double(depth0[i]) }
    meanDepth /= Double(lifted0.pixels.count)
    let footprint = meanDepth / k0.fx
    let cell = options.cellSize ?? footprint
    let grid = GridSpec(covering: local0, cell: cell)

    // Cells the page covers, from frame 0, closed so sampling gaps do not leave holes.
    var occ = [Bool](repeating: false, count: grid.nx * grid.ny)
    for q in local0 {
        let c = grid.cellIndex(x: q.x, y: q.y)
        if c >= 0 { occ[c] = true }
    }
    func morph(_ src: [Bool], dilate: Bool) -> [Bool] {
        var out = src
        for j in 0..<grid.ny {
            for i in 0..<grid.nx {
                var any = false, all = true
                for dj in -1...1 {
                    for di in -1...1 {
                        let ii = i + di, jj = j + dj
                        let v = ii >= 0 && jj >= 0 && ii < grid.nx && jj < grid.ny && src[jj * grid.nx + ii]
                        any = any || v; all = all && v
                    }
                }
                out[j * grid.nx + i] = dilate ? any : all
            }
        }
        return out
    }
    occ = morph(morph(occ, dilate: true), dilate: false)
    // Stay clear of the page edge. Depth noise moves a point along its viewing ray, so
    // sideways as well as in height; near the edge only points pushed inward are seen,
    // which biases the rim by a good fraction of the noise. LiDAR also blends page and
    // background there.
    for _ in 0..<Int((options.edgeMargin / cell).rounded(.up)) { occ = morph(occ, dilate: false) }

    // Every frame's page points in page-frame coordinates.
    var allPoints: [[Vec3]] = []
    var frameReports: [FrameReport] = []
    let band = options.region.band
    let stacked = Set(stackIdx)
    for (fi, entry) in kept.enumerated() {
        let rec = entry.rec
        let d = entry.depth
        let k = rec.depthIntrinsics(pixelCenterOffset: options.pixelCenterOffset)
        let pose = rec.pose ?? .identity
        let conf = confidence(rec)
        let w = rec.depthWidth, h = rec.depthHeight
        var pts: [Vec3] = []
        var keep = [Bool](repeating: false, count: w * h)
        for v in 0..<h {
            for u in 0..<w {
                let i = v * w + u
                let dv = d[i]
                guard isValidDepth(dv) else { continue }
                if fi == ref {
                    guard i < region.mask.count, region.mask[i] else { continue }
                } else if let c = conf, c.count == w * h, c[i] < options.region.minConfidence {
                    continue
                }
                let q = frame.toLocal(pose.transformPoint(k.lift(u: Double(u), v: Double(v), depth: Double(dv))))
                if abs(q.z) > band { continue }
                let c = grid.cellIndex(x: q.x, y: q.y)
                if c < 0 || !occ[c] { continue }
                pts.append(q); keep[i] = true
            }
        }
        // Plane residual.
        var planeStats = ResidualStats.empty
        if let pl = fitPlane(pts) { planeStats = ResidualStats(pts.map { pl.signedDistance($0) }) }
        // Pixel noise from second differences along rows.
        var diffs: [Double] = []
        for v in 0..<h {
            var u = 1
            while u + 1 < w {
                let i = v * w + u
                if keep[i - 1] && keep[i] && keep[i + 1] {
                    diffs.append(Double(d[i]) - 0.5 * (Double(d[i - 1]) + Double(d[i + 1])))
                }
                u += 1
            }
        }
        let pixelNoise = diffs.isEmpty ? 0 : ResidualStats(diffs).madSigma / 1.5.squareRoot()
        allPoints.append(pts)
        frameReports.append(FrameReport(index: rec.index, timestamp: rec.timestamp, trackingState: rec.trackingState,
                                        usedInStack: stacked.contains(fi), points: pts.count, planeRmsMM: mm(planeStats.rms),
                                        planeMadSigmaMM: mm(planeStats.madSigma), planeP95MM: mm(planeStats.p95Abs),
                                        pixelNoiseMM: mm(pixelNoise)))
    }

    let frames = stackIdx.map { allPoints[$0] }
    let toward = frame.toLocal(pose0.t)
    let single = fitFoldModel(points: frames[0], toward: toward, options: options.fold)
    var tracked: FoldFitResult?
    var aligned: FoldFitResult?
    var corrections: [RigidCorrection] = []
    var alignedFrames: [[Vec3]]?
    var motion: MotionCheck?
    var scatterTracked: Double?
    var scatterAligned: Double?
    var curve: [StackCurvePointReport] = []
    let n = frames.count
    let pivot = grid.center

    if n >= 2 {
        let hf = buildHeightField(frames: frames, grid: grid, options: options.stack)
        scatterTracked = hf.medianCellSigma()
        let cells = hf.points(minCount: max(1, n / 4))
        tracked = fitFoldModel(points: cells.points, weights: cells.weights, toward: toward, options: options.fold)
    }
    if n >= 3 {
        let fa = fineAlign(frames: frames, grid: grid, stack: options.stack, options: options.align)
        corrections = fa.corrections
        alignedFrames = fa.frames
        let hf = buildHeightField(frames: fa.frames, grid: grid, options: options.stack)
        scatterAligned = hf.medianCellSigma()
        let cells = hf.points(minCount: max(1, n / 4))
        aligned = fitFoldModel(points: cells.points, weights: cells.weights, toward: toward, options: options.fold)
        motion = checkPageMotion(frames: fa.frames, corrections: fa.corrections, pivot: pivot, grid: grid,
                                 stack: options.stack, smoothingRadius: options.align.smoothingRadius,
                                 options: options.motion)
    }
    let final = aligned ?? tracked ?? single

    if let model = final?.model, n >= 2 {
        func rms(_ pts: [Vec3]) -> Double {
            guard !pts.isEmpty else { return 0 }
            var s = 0.0
            for q in pts { let e = model.unfold(q).height; s += e * e }
            return (s / Double(pts.count)).squareRoot()
        }
        for f in 0..<n {
            frameReports[stackIdx[f]].rmsToModelTrackedMM = mm(rms(frames[f]))
            if let af = alignedFrames {
                frameReports[stackIdx[f]].rmsToModelAlignedMM = mm(rms(af[f]))
                // Largest displacement the correction causes at the corners of the grid.
                let m = corrections[f].matrix(pivot: pivot)
                let x1 = grid.x0 + Double(grid.nx) * grid.cell, y1 = grid.y0 + Double(grid.ny) * grid.cell
                var worst = 0.0
                for c in [Vec3(grid.x0, grid.y0, 0), Vec3(x1, grid.y0, 0), Vec3(grid.x0, y1, 0), Vec3(x1, y1, 0)] {
                    worst = max(worst, (m.transformPoint(c) - c).length)
                }
                frameReports[stackIdx[f]].alignShiftMM = mm(worst)
                frameReports[stackIdx[f]].alignRotationDeg = (corrections[f].rotationDeg * 1000).rounded() / 1000
            }
        }
    }

    if options.computeCurve, n >= 2, let panels = final?.panelCount {
        var counts: [Int] = []
        var c = 1
        while c < n { counts.append(c); c *= 2 }
        counts.append(n)
        let plain = stackingCurve(frames: frames, grid: grid, counts: counts, panels: panels, align: false,
                                  toward: toward, stack: options.stack, alignOptions: options.align, fold: options.fold)
        let fine = n >= 3 ? stackingCurve(frames: frames, grid: grid, counts: counts, panels: panels, align: true,
                                          toward: toward, stack: options.stack, alignOptions: options.align,
                                          fold: options.fold) : []
        for e in plain {
            let a = fine.first { $0.frames == e.frames && e.frames >= 3 }
            curve.append(StackCurvePointReport(frames: e.frames, cells: e.cells, cellRmsTrackedMM: mm(e.cellRMS),
                                               cellRmsAlignedMM: a.map { mm($0.cellRMS) },
                                               sampleRmsTrackedMM: mm(e.sampleRMS),
                                               sampleRmsAlignedMM: a.map { mm($0.sampleRMS) }))
        }
    }

    if let m = motion, m.pageMoved {
        notes.append("The frames disagree: the page (or tracking) moved during the burst. Prefer the single-frame fit.")
    }
    if !region.usedROI {
        notes.append("Page region found automatically from depth. A page lying on a desk cannot be told from the desk this way; pass --roi if the region is wrong.")
    }

    let report = AnalysisReport(
        formatVersion: manifest.formatVersion, source: manifest.source, label: manifest.label,
        frameCount: manifest.depthFrames.count, framesUsed: n,
        repeatedFramesDropped: repeatsDropped, framesExcludedForTracking: excluded,
        smoothedDepth: manifest.settings?.smoothedDepth, captureWarnings: manifest.warnings,
        pixelCenterOffset: options.pixelCenterOffset, hasPose: hasPose,
        depthWidth: first.depthWidth, depthHeight: first.depthHeight,
        region: RegionReport(automatic: !region.usedROI, roi: options.roi, pixels: region.count,
                             meanDepthM: (meanDepth * 1e4).rounded() / 1e4,
                             pixelFootprintMM: mm(footprint), cellSizeMM: mm(cell)),
        frames: frameReports,
        medianPlaneRmsMM: mm(median(frameReports.map { $0.planeRmsMM }) / 1000),
        medianPixelNoiseMM: mm(median(frameReports.map { $0.pixelNoiseMM }) / 1000),
        cellScatterTrackedMM: scatterTracked.map(mm), cellScatterAlignedMM: scatterAligned.map(mm),
        singleFrameFit: single.map { foldReport($0, frame: frame) },
        stackedFitTracked: tracked.map { foldReport($0, frame: frame) },
        stackedFitAligned: aligned.map { foldReport($0, frame: frame) },
        stackingCurve: curve,
        motion: motion.map {
            MotionReport(evaluated: $0.evaluated, pageMoved: $0.pageMoved, shapeMoved: $0.shapeMoved,
                         rigidMoved: $0.rigidMoved, shapeChangeMM: mm($0.shapeChange), controlMM: mm($0.control),
                         ratio: ($0.ratio * 100).rounded() / 100, rigidShiftMM: mm($0.rigidShift),
                         rigidControlMM: mm($0.rigidControl))
        },
        still: StillReport(present: !manifest.stills.isEmpty, flattened: false, outputFile: nil,
                           note: manifest.stills.isEmpty ? "No still in this capture." : "Not flattened."),
        notes: notes)
    return AnalysisResult(report: report, pageFrame: frame, singleFrameFit: single, trackedFit: tracked,
                          alignedFit: aligned, corrections: corrections, pivot: pivot,
                          timestamps: stackIdx.map { kept[$0].rec.timestamp },
                          pixelCenterOffset: options.pixelCenterOffset)
}

// MARK: - Plain-text report

public func renderTextReport(_ r: AnalysisReport) -> String {
    var out: [String] = []
    func f(_ v: Double, _ digits: Int = 2) -> String { String(format: "%.\(digits)f", v) }
    func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : String(repeating: " ", count: n - s.count) + s }

    out.append("FlatScan capture analysis")
    if r.smoothedDepth == true {
        out.append("")
        out.append("  *** SMOOTHED DEPTH: this capture recorded ARKit's smoothed depth. ***")
        out.append("  *** The noise figures and the stacking curve below are NOT VALID. ***")
        out.append("")
    }
    out.append("  label: \(r.label)   source: \(r.source)   format v\(r.formatVersion)")
    out.append("  depth frames: \(r.framesUsed) stacked of \(r.frameCount), \(r.depthWidth)x\(r.depthHeight), pose: \(r.hasPose ? "yes" : "no")")
    out.append("  repeated depth maps dropped: \(r.repeatedFramesDropped)   left out of the stack for tracking: \(r.framesExcludedForTracking)")
    if r.pixelCenterOffset != 0 { out.append("  pixel-centre offset: \(f(r.pixelCenterOffset, 1))") }
    if !r.captureWarnings.isEmpty {
        out.append("")
        out.append("Warnings recorded by the capture app")
        for w in r.captureWarnings { out.append("  - \(w)") }
    }
    out.append("")
    out.append("Page region (\(r.region.automatic ? "automatic" : "from --roi"))")
    out.append("  \(r.region.pixels) depth pixels at \(f(r.region.meanDepthM * 100, 1)) cm; one pixel covers \(f(r.region.pixelFootprintMM)) mm; grid cell \(f(r.region.cellSizeMM)) mm")
    out.append("")
    out.append("Single-frame noise (median over frames)")
    out.append("  residual to one plane:  \(f(r.medianPlaneRmsMM)) mm RMS   (includes fold relief)")
    out.append("  pixel-to-pixel noise:   \(f(r.medianPixelNoiseMM)) mm        (blind to smooth, correlated error)")
    if let s = r.cellScatterTrackedMM {
        var line = "  scatter of one reading: \(f(s)) mm as tracked"
        if let a = r.cellScatterAlignedMM { line += ", \(f(a)) mm after fine alignment" }
        out.append(line)
    }
    out.append("")

    func fit(_ title: String, _ x: FoldFitReport?) {
        guard let x = x else { return }
        out.append(title)
        out.append("  panels: \(x.panels)   residual \(f(x.rmsMM)) mm RMS (robust \(f(x.madSigmaMM)), 95% within \(f(x.p95MM)))   \(x.points) points, \(x.trimmedPoints) trimmed")
        out.append("  fitted region: \(f(x.pageLengthMM, 1)) mm across the creases x \(f(x.pageWidthMM, 1)) mm along them")
        for c in x.creases {
            out.append("  crease \(c.index): at \(f(c.positionMM, 1)) mm, fold \(f(c.foldAngleDeg, 1)) deg from flat (dihedral \(f(c.dihedralDeg, 1)) deg)")
        }
        for p in x.panelStats {
            out.append("  panel \(p.index + 1): width \(f(p.widthMM, 1)) mm, \(p.points) points, residual \(f(p.rmsMM)) mm RMS")
        }
        let cands = x.candidates.map { "\($0.panels): \(f($0.rmsMM)) mm, score \(f($0.score, 0))\($0.valid ? "" : " (rejected)")" }
        out.append("  candidates by panel count  " + cands.joined(separator: " | "))
        out.append("  effective independent samples: \(Int(x.effectiveSampleSize)) (neighbouring residuals \(f(x.designEffect, 1))x more alike than independent noise)")
        out.append("")
    }
    fit("Tier-2 fit, first frame alone", r.singleFrameFit)
    fit("Tier-2 fit, stacked with tracked pose", r.stackedFitTracked)
    fit("Tier-2 fit, stacked with fine alignment", r.stackedFitAligned)

    if !r.stackingCurve.isEmpty {
        out.append("Stacking curve (residual to a model fitted to the same stack, mm RMS, on cells two pixels wide)")
        out.append("  frames    cells   stacked: tracked  aligned     one reading: tracked  aligned")
        for p in r.stackingCurve {
            out.append("  \(pad(String(p.frames), 6))  \(pad(String(p.cells), 7))            \(pad(f(p.cellRmsTrackedMM), 7))  \(pad(p.cellRmsAlignedMM.map { f($0) } ?? "-", 7))                  \(pad(f(p.sampleRmsTrackedMM), 7))  \(pad(p.sampleRmsAlignedMM.map { f($0) } ?? "-", 7))")
        }
        if let a = r.stackingCurve.first, let b = r.stackingCurve.last, b.frames > a.frames, b.cellRmsTrackedMM > 0 {
            let ideal = (Double(b.frames) / Double(a.frames)).squareRoot()
            var line = "  \(a.frames) -> \(b.frames) frames: noise fell \(f(a.cellRmsTrackedMM / b.cellRmsTrackedMM, 1))x tracked"
            if let al = b.cellRmsAlignedMM, al > 0 { line += ", \(f(a.cellRmsTrackedMM / al, 1))x aligned" }
            out.append(line + "; independent noise would give \(f(ideal, 1))x")
        }
        out.append("")
    }
    if let m = r.motion {
        out.append("Page motion")
        if m.evaluated {
            out.append("  page moved: \(m.pageMoved ? "YES" : "no")")
            out.append("  shape change between parts of the burst: \(f(m.shapeChangeMM)) mm against \(f(m.controlMM)) mm from noise alone (ratio \(f(m.ratio, 1)))\(m.shapeMoved ? "  <-- flagged" : "")")
            out.append("  rigid shift absorbed by alignment: \(f(m.rigidShiftMM)) mm between parts of the burst against \(f(m.rigidControlMM)) mm from frame-to-frame jitter\(m.rigidMoved ? "  <-- flagged" : "")")
        } else {
            out.append("  burst too short to judge")
        }
        out.append("")
    }
    out.append("Still: \(r.still.note)")
    if !r.notes.isEmpty {
        out.append("")
        out.append("Notes")
        for n in r.notes { out.append("  - \(n)") }
    }
    return out.joined(separator: "\n") + "\n"
}
