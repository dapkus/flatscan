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

// MARK: Sanity limits for real captures

/// Thresholds past which a capture's own numbers should not be believed.
public enum CaptureLimits {
    /// A hand-held burst does not move faster than this, m/s. A tracker that says it did
    /// has lost the plot (first seen on an aircraft: 3.5 m in 0.5 s, tracking "normal").
    public static let maxPlausibleCameraSpeed = 0.5
    /// The camera path is measured through positions at least this far apart in time,
    /// seconds, so that frame-to-frame tracker jitter does not add up to a false speed.
    public static let posePathStepSeconds = 0.1
    /// Below this path length, meters, the pose is never called implausible: a short
    /// burst divides a few millimetres of jitter by very little time.
    public static let minImplausiblePath = 0.03
    /// LiDAR depth is unreliable nearer than this, meters ...
    public static let minReliableDistance = 0.25
    /// ... and too coarse for a page beyond this.
    public static let maxReliableDistance = 0.6
    /// Mean page depth wandering by more than this fraction of the distance within one
    /// burst is called out as depth jumps.
    public static let depthSpreadWarnFraction = 0.05
    /// A frame with fewer page points than this gets no noise figures.
    public static let minFramePoints = 50
}

public struct PosePlausibility: Equatable {
    /// Path through positions `posePathStepSeconds` apart, meters. Decides the verdict.
    public var pathLength: Double
    /// Path through every frame, meters (includes tracker jitter).
    public var rawPathLength: Double
    public var duration: Double
    /// `pathLength / duration`, m/s.
    public var speed: Double
    public var implausible: Bool
}

/// Did the tracked camera move faster than a hand can? Nil when there are fewer than two
/// poses or no time passes between them.
public func checkPosePlausibility(timestamps: [Double], positions: [Vec3],
                                  maxSpeed: Double = CaptureLimits.maxPlausibleCameraSpeed,
                                  step: Double = CaptureLimits.posePathStepSeconds) -> PosePlausibility? {
    let n = min(timestamps.count, positions.count)
    guard n >= 2 else { return nil }
    let order = (0..<n).sorted { timestamps[$0] < timestamps[$1] }
    let duration = timestamps[order[n - 1]] - timestamps[order[0]]
    guard duration > 0, duration.isFinite else { return nil }
    var raw = 0.0, path = 0.0
    var way = order[0]
    for k in 1..<n {
        let i = order[k]
        raw += (positions[i] - positions[order[k - 1]]).length
        if timestamps[i] - timestamps[way] >= step || k == n - 1 {
            path += (positions[i] - positions[way]).length
            way = i
        }
    }
    guard path.isFinite, raw.isFinite else {
        return PosePlausibility(pathLength: .infinity, rawPathLength: .infinity, duration: duration,
                                speed: .infinity, implausible: true)
    }
    let speed = path / duration
    return PosePlausibility(pathLength: path, rawPathLength: raw, duration: duration, speed: speed,
                            implausible: speed > maxSpeed && path >= CaptureLimits.minImplausiblePath)
}

/// Rigid motion that lays the plane through `points` onto `reference`, turning about the
/// points' centroid and shifting only along the reference normal. Used to register a
/// frame to the first one without any tracked pose. Nil when no plane can be fitted.
func planeRegistration(points: [Vec3], onto reference: Plane, band: Double) -> Mat4? {
    guard var plane = robustPlane(points, band: band) else { return nil }
    if plane.normal.dot(reference.normal) < 0 { plane = plane.flipped }
    var c = Vec3.zero
    var count = 0
    for p in points where abs(plane.signedDistance(p)) <= band { c += p; count += 1 }
    guard count >= 3 else { return nil }
    c = c / Double(count)
    c = c - plane.normal * plane.signedDistance(c)
    let axis = plane.normal.cross(reference.normal)
    let sinA = axis.length
    let r = sinA < 1e-12 ? Mat3.identity
        : Mat3.rotation(axis: axis / sinA, angle: atan2(sinA, plane.normal.dot(reference.normal)))
    return Mat4(r: r, t: c - r * c - reference.normal * reference.signedDistance(c))
}

/// Least-squares plane, refitted twice on the points within `band` of it.
func robustPlane(_ points: [Vec3], band: Double) -> Plane? {
    guard var plane = fitPlane(points) else { return nil }
    for _ in 0..<2 {
        let sel = points.filter { abs(plane.signedDistance($0)) <= band }
        guard sel.count >= CaptureLimits.minFramePoints, let p = fitPlane(sel) else { break }
        plane = p
    }
    return plane
}

// MARK: Report (written as report.json). Lengths are millimetres unless the name says otherwise.

public struct FrameReport: Codable {
    public var index: Int
    public var timestamp: Double
    public var trackingState: String
    /// False for a frame left out of the stack because tracking was not normal.
    public var usedInStack: Bool
    public var points: Int
    /// Mean depth over the page pixels of the first frame, as this frame saw them. Needs
    /// no pose. Nil when the frame has no valid depth there.
    public var meanDepthMM: Double?
    /// Residual to a single plane through this frame's page points. On a folded page
    /// this is mostly the folds, not noise. Nil (like the three figures after it) when
    /// the frame has too few page points to measure, so that an empty frame can never
    /// pass for a noiseless one.
    public var planeRmsMM: Double?
    public var planeMadSigmaMM: Double?
    public var planeP95MM: Double?
    /// Pixel-to-pixel noise from second differences along rows. Blind to anything
    /// smooth, so it understates noise that is correlated between neighbours.
    public var pixelNoiseMM: Double?
    /// Residual of this frame's points to the final stacked model: as tracked, and
    /// after fine alignment (pose-free alignment when the report says so).
    public var rmsToModelTrackedMM: Double?
    public var rmsToModelAlignedMM: Double?
    /// Size of the fine-alignment nudge at the page. With pose-free alignment this is
    /// the whole motion found for the frame, plane registration included.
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
    /// Nil when the tracked pose was not trusted.
    public var cellRmsTrackedMM: Double?
    public var cellRmsAlignedMM: Double?
    public var sampleRmsTrackedMM: Double?
    public var sampleRmsAlignedMM: Double?
    /// Filled instead of the four above when the stack was built by pose-free alignment.
    public var cellRmsPoseFreeMM: Double?
    public var sampleRmsPoseFreeMM: Double?
}

public struct PoseCheckReport: Codable {
    /// Camera path over the stacked frames, through positions 0.1 s apart, meters.
    public var pathM: Double
    /// The same through every frame (includes tracker jitter), meters.
    public var rawPathM: Double
    public var durationS: Double
    public var speedMS: Double
    public var maxPlausibleSpeedMS: Double
}

public struct PageDepthReport: Codable {
    /// Median over frames of the mean page depth, meters.
    public var medianDistanceM: Double
    public var frames: Int
    /// Per-frame mean page depth across the burst.
    public var minMM: Double
    public var maxMM: Double
    public var spreadMM: Double
    /// Largest change between consecutive frames.
    public var maxStepMM: Double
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
    /// True when the tracked camera moved faster than a hand can (`poseCheck`). The
    /// tracked pose is then ignored: nothing "tracked" or "aligned" is reported.
    public var poseImplausible: Bool
    public var poseCheck: PoseCheckReport?
    /// True when the stack was built without tracked pose: each frame registered to the
    /// first by its page plane, then fine-aligned. See `stackedFitPoseFree`.
    public var poseFreeAlignment: Bool
    /// Page distance and how the mean page depth wandered over the burst.
    public var pageDepth: PageDepthReport?
    /// True when the page is nearer than 0.25 m or farther than 0.6 m: LiDAR is
    /// unreliable there and the noise figures are not representative.
    public var distanceUnreliable: Bool
    /// True when the mean page depth wandered by more than 5% of the distance.
    public var depthUnstable: Bool
    /// Frames with too few page points for noise figures; left out of the medians.
    public var framesWithoutFigures: Int
    public var depthWidth: Int
    public var depthHeight: Int
    public var region: RegionReport
    public var frames: [FrameReport]
    /// Medians over the frames that have figures; nil when none has.
    public var medianPlaneRmsMM: Double?
    public var medianPixelNoiseMM: Double?
    /// Scatter of single readings within a height-field cell (median over cells): one
    /// reading's noise as the stack sees it, before and after fine alignment.
    public var cellScatterTrackedMM: Double?
    public var cellScatterAlignedMM: Double?
    /// The same after pose-free alignment (only when `poseFreeAlignment`).
    public var cellScatterPoseFreeMM: Double?
    public var singleFrameFit: FoldFitReport?
    public var stackedFitTracked: FoldFitReport?
    public var stackedFitAligned: FoldFitReport?
    /// Fit to the stack built by pose-free alignment. Camera motion, page motion and a
    /// depth offset that changes from frame to frame cannot be told apart in it.
    public var stackedFitPoseFree: FoldFitReport?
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
    /// True when the tracked pose was not trusted and `alignedFit` comes from pose-free
    /// alignment. The page frame is then in the first stacked frame's camera space.
    public var poseFree = false
    /// Camera → page-frame world for each stacked frame, as used (before `corrections`).
    public var framePoses: [Mat4] = []

    /// Best available fit: aligned stack, else tracked stack, else the single frame.
    public var finalFit: FoldFitResult? { alignedFit ?? trackedFit ?? singleFrameFit }
    public var finalIsAligned: Bool { alignedFit != nil }

    /// The final model in world coordinates.
    public var worldModel: FoldModel? { finalFit?.model.transformed(by: pageFrame.localToWorld) }

    /// World → camera for a still, including the fine-alignment nudge of the depth
    /// frame nearest in time (the still shares that frame's tracking error).
    public func worldToCamera(for still: StillRecord) -> Mat4 {
        var best = 0
        for i in 0..<timestamps.count where abs(timestamps[i] - still.timestamp) < abs(timestamps[best] - still.timestamp) {
            best = i
        }
        // Without a trusted pose the still borrows the pose found for the nearest depth frame.
        let base = poseFree ? (best < framePoses.count ? framePoses[best] : .identity).inverseRigid
                            : (still.pose ?? .identity).inverseRigid
        guard finalIsAligned, !corrections.isEmpty else { return base }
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

    // Is the tracked pose believable at all? ARKit can report "normal" tracking while
    // the pose runs away (seen on an aircraft). Judge the frames that would be stacked.
    var poseCheck: PosePlausibility?
    if hasPose && stackIdx.count >= 2 {
        poseCheck = checkPosePlausibility(timestamps: stackIdx.map { kept[$0].rec.timestamp },
                                          positions: stackIdx.map { (kept[$0].rec.pose ?? .identity).t })
    }
    let poseImplausible = poseCheck?.implausible ?? false
    // Without a trusted pose, work in the first frame's camera space and register every
    // other frame to it from the depth alone.
    let poseFree = poseImplausible
    if let pc = poseCheck, poseImplausible {
        notes.append(String(format: "Tracking implausible: camera reported moving %.2f m in %.2f s (%.1f m/s; a hand-held burst stays under %.1f m/s). The tracked pose is not used, and stacking with tracked pose cannot be assessed for this capture.",
                            pc.pathLength, pc.duration, pc.speed, CaptureLimits.maxPlausibleCameraSpeed))
    }

    // Page region and page frame from the first stacked frame.
    let depth0 = kept[ref].depth
    let k0 = first.depthIntrinsics(pixelCenterOffset: options.pixelCenterOffset)
    let pose0 = poseFree ? Mat4.identity : (first.pose ?? .identity)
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
    var usedPoses: [Mat4] = []
    let band = options.region.band
    let stacked = Set(stackIdx)
    // Camera-space plane of the reference frame's page pixels, for pose-free registration.
    let refPlane = poseFree ? robustPlane(lifted0.points, band: band) : nil
    for (fi, entry) in kept.enumerated() {
        let rec = entry.rec
        let d = entry.depth
        let k = rec.depthIntrinsics(pixelCenterOffset: options.pixelCenterOffset)
        let conf = confidence(rec)
        let w = rec.depthWidth, h = rec.depthHeight
        // The first frame's page pixels as this frame saw them: mean depth (no pose
        // needed) and, pose-free, the plane that registers this frame to the first.
        let sameRaster = w == first.depthWidth && h == first.depthHeight
        var depthSum = 0.0, depthCount = 0
        var maskPoints: [Vec3] = []
        if sameRaster {
            for i in lifted0.pixels where isValidDepth(d[i]) {
                depthSum += Double(d[i]); depthCount += 1
                if poseFree && fi != ref {
                    maskPoints.append(k.lift(u: Double(i % w), v: Double(i / w), depth: Double(d[i])))
                }
            }
        }
        var pose = poseFree ? Mat4.identity : (rec.pose ?? .identity)
        if poseFree, fi != ref, let rp = refPlane,
           let reg = planeRegistration(points: maskPoints, onto: rp, band: band) {
            pose = reg
        }
        usedPoses.append(pose)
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
        // Plane residual. A frame with (almost) no page points has no figures at all:
        // zeros here once passed for a noiseless burst.
        var planeStats: ResidualStats?
        if pts.count >= CaptureLimits.minFramePoints, let pl = fitPlane(pts) {
            planeStats = ResidualStats(pts.map { pl.signedDistance($0) })
        }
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
        let pixelNoise: Double? = planeStats == nil || diffs.count < CaptureLimits.minFramePoints
            ? nil : ResidualStats(diffs).madSigma / 1.5.squareRoot()
        allPoints.append(pts)
        frameReports.append(FrameReport(index: rec.index, timestamp: rec.timestamp, trackingState: rec.trackingState,
                                        usedInStack: stacked.contains(fi), points: pts.count,
                                        meanDepthMM: depthCount > 0 ? mm(depthSum / Double(depthCount)) : nil,
                                        planeRmsMM: planeStats.map { mm($0.rms) },
                                        planeMadSigmaMM: planeStats.map { mm($0.madSigma) },
                                        planeP95MM: planeStats.map { mm($0.p95Abs) },
                                        pixelNoiseMM: pixelNoise.map(mm)))
    }

    // Frames that could not be measured stay out of the medians, and the report says so.
    let withoutFigures = frameReports.filter { $0.planeRmsMM == nil }.count
    if withoutFigures > 0 {
        notes.append("\(withoutFigures) of \(frameReports.count) frame(s) had too few points on the page for noise figures (pose or depth far off the first frame's); they are left out of the single-frame medians.")
    }

    // Page distance, and how the mean page depth wandered over the burst.
    var pageDepth: PageDepthReport?
    var distanceUnreliable = false
    var depthUnstable = false
    let depthsMM = frameReports.compactMap { $0.meanDepthMM }
    if !depthsMM.isEmpty {
        let lo = depthsMM.min()!, hi = depthsMM.max()!
        var step = 0.0
        for i in 1..<max(1, depthsMM.count) { step = max(step, abs(depthsMM[i] - depthsMM[i - 1])) }
        let med = median(depthsMM) / 1000
        pageDepth = PageDepthReport(medianDistanceM: (med * 1e4).rounded() / 1e4, frames: depthsMM.count,
                                    minMM: lo, maxMM: hi, spreadMM: ((hi - lo) * 1000).rounded() / 1000,
                                    maxStepMM: (step * 1000).rounded() / 1000)
        if med < CaptureLimits.minReliableDistance || med > CaptureLimits.maxReliableDistance {
            distanceUnreliable = true
            let limit = med < CaptureLimits.minReliableDistance
                ? String(format: "nearer than %.0f cm", CaptureLimits.minReliableDistance * 100)
                : String(format: "farther than %.0f cm", CaptureLimits.maxReliableDistance * 100)
            notes.append(String(format: "The page is %.1f cm from the camera, ", med * 100) + limit
                         + ". LiDAR depth is unreliable there: the noise figures in this report are not representative.")
        }
        if (hi - lo) / 1000 > CaptureLimits.depthSpreadWarnFraction * med {
            depthUnstable = true
            notes.append(String(format: "Mean page depth ranged from %.1f to %.1f mm across the burst (%.1f%% of the distance): the depth is unreliable or something moved.",
                                lo, hi, (hi - lo) / 10 / med))
        }
    }

    let frames = stackIdx.map { allPoints[$0] }
    let toward = frame.toLocal(pose0.t)
    let single = fitFoldModel(points: frames[0], toward: toward, options: options.fold)
    var tracked: FoldFitResult?
    var aligned: FoldFitResult?     // fine-aligned stack; pose-free when `poseFree`
    var corrections: [RigidCorrection] = []
    var alignedFrames: [[Vec3]]?
    var motion: MotionCheck?
    var scatterTracked: Double?
    var scatterAligned: Double?
    var curve: [StackCurvePointReport] = []
    let n = frames.count
    let pivot = grid.center

    // Pose-free, a frame may sit further from the others than tracking error would put
    // it (the plane registration leaves sliding in the page plane), so loosen the priors.
    var alignOptions = options.align
    if poseFree {
        alignOptions.priorTranslationSigma = max(alignOptions.priorTranslationSigma, 0.01)
        alignOptions.priorRotationSigmaDeg = max(alignOptions.priorRotationSigmaDeg, 1.0)
        alignOptions.iterations += 2
        if n < 3 { notes.append("Too few frames for pose-free alignment: nothing is stacked.") }
        else {
            notes.append("Stacked by pose-free alignment: each frame was registered to the first by its page plane in camera space, then fine-aligned, starting from no camera motion. Camera motion, page motion and a depth offset that changes between frames cannot be told apart this way, and sliding in the plane of a flat page is not seen.")
        }
    }

    if n >= 2 && !poseFree {
        let hf = buildHeightField(frames: frames, grid: grid, options: options.stack)
        scatterTracked = hf.medianCellSigma()
        let cells = hf.points(minCount: max(1, n / 4))
        tracked = fitFoldModel(points: cells.points, weights: cells.weights, toward: toward, options: options.fold)
    }
    if n >= 3 {
        let fa = fineAlign(frames: frames, grid: grid, stack: options.stack, options: alignOptions)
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
            if !poseFree { frameReports[stackIdx[f]].rmsToModelTrackedMM = mm(rms(frames[f])) }
            if let af = alignedFrames {
                frameReports[stackIdx[f]].rmsToModelAlignedMM = mm(rms(af[f]))
                // Largest displacement the correction causes at the corners of the grid.
                var m = corrections[f].matrix(pivot: pivot)
                if poseFree {
                    let l = frame.localToWorld
                    m = m * l.inverseRigid * usedPoses[stackIdx[f]] * l
                }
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

    if options.computeCurve, n >= (poseFree ? 3 : 2), let panels = final?.panelCount {
        var counts: [Int] = []
        var c = 1
        while c < n { counts.append(c); c *= 2 }
        counts.append(n)
        let fine = n >= 3 ? stackingCurve(frames: frames, grid: grid, counts: counts, panels: panels, align: true,
                                          toward: toward, stack: options.stack, alignOptions: alignOptions,
                                          fold: options.fold) : []
        if poseFree {
            // One frame needs no alignment; two cannot be fine-aligned.
            for e in fine where e.frames != 2 {
                curve.append(StackCurvePointReport(frames: e.frames, cells: e.cells,
                                                   cellRmsPoseFreeMM: mm(e.cellRMS), sampleRmsPoseFreeMM: mm(e.sampleRMS)))
            }
        } else {
            let plain = stackingCurve(frames: frames, grid: grid, counts: counts, panels: panels, align: false,
                                      toward: toward, stack: options.stack, alignOptions: alignOptions,
                                      fold: options.fold)
            for e in plain {
                let a = fine.first { $0.frames == e.frames && e.frames >= 3 }
                curve.append(StackCurvePointReport(frames: e.frames, cells: e.cells, cellRmsTrackedMM: mm(e.cellRMS),
                                                   cellRmsAlignedMM: a.map { mm($0.cellRMS) },
                                                   sampleRmsTrackedMM: mm(e.sampleRMS),
                                                   sampleRmsAlignedMM: a.map { mm($0.sampleRMS) }))
            }
        }
    }

    if let m = motion, m.pageMoved {
        notes.append(poseFree
            ? "The frames disagree beyond what pose-free alignment absorbs: the page or the camera moved, or the depth changed, during the burst. Prefer the single-frame fit."
            : "The frames disagree: the page (or tracking) moved during the burst. Prefer the single-frame fit.")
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
        poseImplausible: poseImplausible,
        poseCheck: poseCheck.map {
            PoseCheckReport(pathM: ($0.pathLength * 1e4).rounded() / 1e4, rawPathM: ($0.rawPathLength * 1e4).rounded() / 1e4,
                            durationS: ($0.duration * 1e4).rounded() / 1e4, speedMS: ($0.speed * 1e3).rounded() / 1e3,
                            maxPlausibleSpeedMS: CaptureLimits.maxPlausibleCameraSpeed)
        },
        poseFreeAlignment: poseFree && aligned != nil,
        pageDepth: pageDepth, distanceUnreliable: distanceUnreliable, depthUnstable: depthUnstable,
        framesWithoutFigures: withoutFigures,
        depthWidth: first.depthWidth, depthHeight: first.depthHeight,
        region: RegionReport(automatic: !region.usedROI, roi: options.roi, pixels: region.count,
                             meanDepthM: (meanDepth * 1e4).rounded() / 1e4,
                             pixelFootprintMM: mm(footprint), cellSizeMM: mm(cell)),
        frames: frameReports,
        medianPlaneRmsMM: medianOrNil(frameReports.compactMap { $0.planeRmsMM }),
        medianPixelNoiseMM: medianOrNil(frameReports.compactMap { $0.pixelNoiseMM }),
        cellScatterTrackedMM: scatterTracked.map(mm),
        cellScatterAlignedMM: poseFree ? nil : scatterAligned.map(mm),
        cellScatterPoseFreeMM: poseFree ? scatterAligned.map(mm) : nil,
        singleFrameFit: single.map { foldReport($0, frame: frame) },
        stackedFitTracked: tracked.map { foldReport($0, frame: frame) },
        stackedFitAligned: poseFree ? nil : aligned.map { foldReport($0, frame: frame) },
        stackedFitPoseFree: poseFree ? aligned.map { foldReport($0, frame: frame) } : nil,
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
                          pixelCenterOffset: options.pixelCenterOffset,
                          poseFree: poseFree, framePoses: stackIdx.map { usedPoses[$0] })
}

/// Median in millimetres rounded like the rest of the report; nil for no values.
private func medianOrNil(_ valuesMM: [Double]) -> Double? {
    valuesMM.isEmpty ? nil : mm(median(valuesMM) / 1000)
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
    if r.poseImplausible, let pc = r.poseCheck {
        out.append("")
        out.append("  *** tracking implausible: camera reported moving \(f(pc.pathM)) m in \(f(pc.durationS)) s (\(f(pc.speedMS, 1)) m/s) ***")
        out.append("  *** The tracked pose is NOT TRUSTED. Stacking with tracked pose cannot be assessed for this capture. ***")
        out.append("")
    }
    if r.distanceUnreliable, let pd = r.pageDepth {
        let near = pd.medianDistanceM < CaptureLimits.minReliableDistance
        if out.last != "" { out.append("") }
        out.append("  *** PAGE TOO \(near ? "CLOSE" : "FAR"): \(f(pd.medianDistanceM * 100, 1)) cm (reliable range \(f(CaptureLimits.minReliableDistance * 100, 0)) to \(f(CaptureLimits.maxReliableDistance * 100, 0)) cm). ***")
        out.append("  *** LiDAR is unreliable there: the noise figures below are NOT REPRESENTATIVE. ***")
        out.append("")
    }
    out.append("  label: \(r.label)   source: \(r.source)   format v\(r.formatVersion)")
    out.append("  depth frames: \(r.framesUsed) stacked of \(r.frameCount), \(r.depthWidth)x\(r.depthHeight), pose: \(r.hasPose ? (r.poseImplausible ? "yes, not trusted" : "yes") : "no")")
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
    if let pd = r.pageDepth {
        out.append("  page distance: \(f(pd.medianDistanceM * 100, 1)) cm (median over \(pd.frames) frames)\(r.distanceUnreliable ? "  <-- outside the reliable range" : "")")
        out.append("  mean page depth per frame: \(f(pd.minMM, 1)) to \(f(pd.maxMM, 1)) mm across the burst (spread \(f(pd.spreadMM, 1)) mm, largest step between frames \(f(pd.maxStepMM, 1)) mm)\(r.depthUnstable ? "  <-- depth jumps: unreliable depth or motion" : "")")
        let perFrame = r.frames.map { $0.meanDepthMM.map { f($0, 0) } ?? "-" }
        if perFrame.count > 1 { out.append("  per frame, mm: " + perFrame.joined(separator: " ")) }
    }
    if let pc = r.poseCheck {
        out.append("  camera path from tracking: \(f(pc.pathM)) m in \(f(pc.durationS)) s (\(f(pc.speedMS)) m/s)\(r.poseImplausible ? "  <-- implausible, limit \(f(pc.maxPlausibleSpeedMS, 1)) m/s" : "")")
    }
    out.append("")
    let measured = r.frames.count - r.framesWithoutFigures
    out.append("Single-frame noise (median over \(r.framesWithoutFigures > 0 ? "the \(measured) of \(r.frames.count) frames that could be measured" : "frames"))")
    out.append("  residual to one plane:  \(r.medianPlaneRmsMM.map { f($0) + " mm RMS" } ?? "n/a (no frame could be measured)")   (includes fold relief)")
    out.append("  pixel-to-pixel noise:   \(r.medianPixelNoiseMM.map { f($0) + " mm" } ?? "n/a")        (blind to smooth, correlated error)")
    if let s = r.cellScatterTrackedMM {
        var line = "  scatter of one reading: \(f(s)) mm as tracked"
        if let a = r.cellScatterAlignedMM { line += ", \(f(a)) mm after fine alignment" }
        out.append(line)
    }
    if let s = r.cellScatterPoseFreeMM {
        out.append("  scatter of one reading: \(f(s)) mm after pose-free alignment")
    }
    if r.distanceUnreliable { out.append("  (not representative: the page is outside the reliable distance range)") }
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
    if r.poseImplausible {
        out.append("Tier-2 fit, stacked with tracked pose: not reported, the tracked pose is implausible.")
        out.append("Stacking with tracked pose cannot be assessed for this capture.")
        out.append("")
    }
    fit("Tier-2 fit, stacked by pose-free alignment (tracked pose ignored; frames registered to the first from depth alone)", r.stackedFitPoseFree)

    if !r.stackingCurve.isEmpty, r.poseFreeAlignment {
        out.append("Stacking curve, pose-free alignment (residual to a model fitted to the same stack, mm RMS, on cells two pixels wide)")
        out.append("  frames    cells   stacked   one reading")
        for p in r.stackingCurve {
            out.append("  \(pad(String(p.frames), 6))  \(pad(String(p.cells), 7))   \(pad(p.cellRmsPoseFreeMM.map { f($0) } ?? "-", 7))       \(pad(p.sampleRmsPoseFreeMM.map { f($0) } ?? "-", 7))")
        }
        if let a = r.stackingCurve.first, let b = r.stackingCurve.last, b.frames > a.frames,
           let x = a.cellRmsPoseFreeMM, let y = b.cellRmsPoseFreeMM, y > 0 {
            let ideal = (Double(b.frames) / Double(a.frames)).squareRoot()
            out.append("  \(a.frames) -> \(b.frames) frames: noise fell \(f(x / y, 1))x; independent noise would give \(f(ideal, 1))x")
        }
        out.append("")
    } else if !r.stackingCurve.isEmpty {
        out.append("Stacking curve (residual to a model fitted to the same stack, mm RMS, on cells two pixels wide)")
        out.append("  frames    cells   stacked: tracked  aligned     one reading: tracked  aligned")
        for p in r.stackingCurve {
            out.append("  \(pad(String(p.frames), 6))  \(pad(String(p.cells), 7))            \(pad(p.cellRmsTrackedMM.map { f($0) } ?? "-", 7))  \(pad(p.cellRmsAlignedMM.map { f($0) } ?? "-", 7))                  \(pad(p.sampleRmsTrackedMM.map { f($0) } ?? "-", 7))  \(pad(p.sampleRmsAlignedMM.map { f($0) } ?? "-", 7))")
        }
        if let a = r.stackingCurve.first, let b = r.stackingCurve.last, b.frames > a.frames,
           let at = a.cellRmsTrackedMM, let bt = b.cellRmsTrackedMM, bt > 0 {
            let ideal = (Double(b.frames) / Double(a.frames)).squareRoot()
            var line = "  \(a.frames) -> \(b.frames) frames: noise fell \(f(at / bt, 1))x tracked"
            if let al = b.cellRmsAlignedMM, al > 0 { line += ", \(f(at / al, 1))x aligned" }
            out.append(line + "; independent noise would give \(f(ideal, 1))x")
        }
        out.append("")
    }
    if let m = r.motion {
        out.append("Page motion")
        if r.poseFreeAlignment {
            out.append("  (pose-free: camera motion counts as page motion here)")
        }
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
