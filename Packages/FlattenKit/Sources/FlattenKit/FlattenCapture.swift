import Foundation

// The lean path for the app: one capture folder and one decoded still in, a flattened
// picture out. It runs the same steps as `analyze` (see Pipeline.swift) but computes
// nothing that only the Phase 0 report needs: no per-frame noise figures, no stacking
// curve, no fits that are not used for the picture.
//
//   load → choose pose mode → find the page → stack → fine-align → tier-2 fit
//        → resample the still (folds unrolled), and again through one plane
//
// The second picture is what an ordinary scanner's correction would give from the same
// photo. Showing the two side by side is the point: where they differ, the folds did
// something; where they do not, the depth added nothing.

public enum FlattenError: Error, CustomStringConvertible {
    case noStill(Int)
    case noFrames
    case noPage(String)
    case noFit

    public var description: String {
        switch self {
        case .noStill(let i): return "the capture has no photo number \(i)"
        case .noFrames: return "the capture has no depth readings"
        case .noPage(let s): return "could not find the page in the depth data: \(s)"
        case .noFit: return "could not fit a surface to the page"
        }
    }
}

/// How the depth readings were brought together.
public enum FlattenPoseMode: String, Codable {
    /// Stacked with the phone's motion tracking, then fine-aligned.
    case tracked
    /// Tracking absent or not believable: readings lined up from depth alone.
    case poseFree
    /// One depth reading, nothing stacked.
    case singleFrame
}

public struct FlattenOptions {
    /// Output resolution, pixels per inch of paper.
    public var dpi = 150.0
    /// Paper shown beyond the fitted region on every side, meters. The fit leaves out
    /// the outer 6 mm of the region, so some margin is needed to show all of it.
    public var margin = 0.012
    /// The DPI is lowered when the output would have more pixels than this (a region
    /// that takes in the whole desk can be very large).
    public var maxOutputPixels = 6_000_000
    /// Colour of output pixels the photo does not cover. Grey, so that it is not taken
    /// for paper.
    public var background: (UInt8, UInt8, UInt8) = (112, 112, 112)
    /// Also make the single-plane picture.
    public var makePlain = true
    /// Settings of the shared steps. `computeCurve` is ignored: the lean path never
    /// computes the stacking curve.
    public var analysis = AnalysisOptions()
    public init() {}
}

/// Seconds spent in each stage.
public struct FlattenTimings: Codable, Equatable {
    /// Reading capture.json and the depth files.
    public var load = 0.0
    /// Finding the page in the reference reading.
    public var region = 0.0
    /// Bringing every reading's points into the page frame.
    public var points = 0.0
    /// Fine alignment of the readings.
    public var align = 0.0
    /// Merging, the fold fit, the single-plane fit and the page-motion check.
    public var fit = 0.0
    /// Resampling the photo with the fold model.
    public var flatten = 0.0
    /// Resampling the photo with the single plane.
    public var plain = 0.0
    public var total = 0.0
    public init() {}
}

public struct FlattenCrease: Codable, Equatable {
    /// Distance across the flattened page from the first edge of the fitted region.
    public var positionMM: Double
    /// Signed fold, degrees away from flat. Positive folds toward the camera (a valley).
    public var foldAngleDeg: Double
}

/// The numbers of one flattening, as written to `flatten.json`.
public struct FlattenSummary: Codable, Equatable {
    public var version = 1
    /// Quarter turns clockwise by which the saved pictures differ from the sensor raster
    /// (see `turnedClockwise`). 0 for what `flattenCapture` returns.
    public var quarterTurnsClockwise = 0
    public var stillIndex: Int
    public var stillFile: String
    public var dpi: Double
    public var widthPixels: Int
    public var heightPixels: Int
    /// Physical size of the flattened picture, margin included.
    public var widthMM: Double
    public var heightMM: Double
    public var plainWidthPixels: Int?
    public var plainHeightPixels: Int?
    public var panelCount: Int
    public var creases: [FlattenCrease]
    /// RMS distance of the (stacked) depth points from the fold model.
    public var residualRmsMM: Double
    /// The same from the single plane: how far the page is from flat.
    public var singlePlaneRmsMM: Double?
    public var poseMode: FlattenPoseMode
    /// True when the photo was placed with its own tracked pose; false when it borrowed
    /// the position of the depth reading nearest in time.
    public var stillPoseTracked: Bool
    /// Depth readings that went into the model, and how many the capture holds.
    public var framesUsed: Int
    public var frameCount: Int
    public var medianPageDistanceM: Double?
    public var timings: FlattenTimings
    /// Reasons to doubt the picture, in plain language.
    public var warnings: [String]
    /// Standing limits of the method that apply to this picture.
    public var notes: [String]

    /// The summary of the same pictures after `RGB8Image.rotatedClockwise()`: widths and
    /// heights change places.
    public func turnedClockwise() -> FlattenSummary {
        var s = self
        s.quarterTurnsClockwise = (quarterTurnsClockwise + 1) % 4
        s.widthPixels = heightPixels; s.heightPixels = widthPixels
        s.widthMM = heightMM; s.heightMM = widthMM
        s.plainWidthPixels = plainHeightPixels; s.plainHeightPixels = plainWidthPixels
        return s
    }

    /// One line for the screen: "3 panels; folds of 28° and 31°; page 14 in (35 cm)
    /// away; 27 readings stacked; fit error 1.2 mm; took 3.4 s".
    public var plainWords: String {
        var parts: [String] = []
        parts.append(panelCount == 1 ? "1 panel (no fold found)" : "\(panelCount) panels")
        let angles = creases.map { String(format: "%.0f°", abs($0.foldAngleDeg)) }
        if angles.count == 1 {
            parts.append("fold of \(angles[0])")
        } else if angles.count > 1 {
            parts.append("folds of " + angles.dropLast().joined(separator: ", ") + " and " + angles[angles.count - 1])
        }
        if let d = medianPageDistanceM {
            parts.append(String(format: "page %.0f in (%.0f cm) away", d / 0.0254, d * 100))
        }
        parts.append(framesUsed == 1 ? "1 reading, not stacked" : "\(framesUsed) readings stacked")
        parts.append(String(format: "fit error %.1f mm", residualRmsMM))
        parts.append(String(format: "took %.1f s", timings.total))
        return parts.joined(separator: "; ")
    }
}

public struct FlattenResult {
    /// The still resampled with the fold model: folds unrolled.
    public var flattened: RGB8Image
    public var layout: FlattenLayout
    /// The same still resampled through one plane over the same region at the same DPI:
    /// what an ordinary perspective correction gives. Nil when not asked for.
    public var plain: RGB8Image?
    public var plainLayout: FlattenLayout?
    public var summary: FlattenSummary

    /// The fold model and the single plane in world coordinates, and the still's
    /// world → camera transform as used. For tests and overlays.
    public var model: FoldModel
    public var plainModel: FoldModel?
    public var worldToCamera: Mat4
}

/// Flattens one still of a capture folder. `still` is the decoded photo in sensor
/// orientation (not rotated); `stillIndex` is its `index` in capture.json. `progress`
/// is called with the name of each stage as it starts, on the calling thread.
///
/// Conditions that make the result doubtful (page too close, tracking not believable,
/// page moved, depth unstable) come back as `summary.warnings`, not as errors. It throws
/// only when there is nothing to show: no such still, no depth, no surface.
public func flattenCapture(folder: URL, still: RGB8Image, stillIndex: Int = 0,
                           options: FlattenOptions = FlattenOptions(),
                           progress: ((String) -> Void)? = nil) throws -> FlattenResult {
    let t0 = ProcessInfo.processInfo.systemUptime
    progress?("reading depth")
    let capture = try Capture(folder: folder)
    // Read every file once, up front, so the time shows up under "load".
    var maps: [Int: [Float]] = [:]
    var confs: [Int: [UInt8]] = [:]
    for rec in capture.manifest.depthFrames.prefix(options.analysis.maxFrames ?? Int.max) {
        maps[rec.index] = try capture.depthMap(rec)
        if options.analysis.region.minConfidence > 0, let c = capture.confidenceMap(rec) { confs[rec.index] = c }
    }
    return try flattenCapture(manifest: capture.manifest, still: still, stillIndex: stillIndex, options: options,
                              progress: progress, startedAt: t0,
                              depth: { rec in
                                  guard let m = maps[rec.index] else {
                                      throw CaptureError.badBinary("\(rec.depthFile): not loaded")
                                  }
                                  return m
                              },
                              confidence: { confs[$0.index] })
}

/// The same on frames supplied by closures (in-memory synthetic data).
public func flattenCapture(manifest: CaptureManifest, still image: RGB8Image, stillIndex: Int = 0,
                           options: FlattenOptions = FlattenOptions(),
                           progress: ((String) -> Void)? = nil, startedAt: Double? = nil,
                           depth: (DepthFrameRecord) throws -> [Float],
                           confidence: (DepthFrameRecord) -> [UInt8]? = { _ in nil }) throws -> FlattenResult {
    func now() -> Double { ProcessInfo.processInfo.systemUptime }
    let start = startedAt ?? now()
    var mark = start
    var timings = FlattenTimings()
    func lap() -> Double { let t = now(); defer { mark = t }; return t - mark }
    var warnings: [String] = []
    var notes: [String] = []
    let opt = options.analysis

    guard let still = manifest.stills.first(where: { $0.index == stillIndex }) else {
        throw FlattenError.noStill(stillIndex)
    }

    // MARK: load
    if startedAt == nil { progress?("reading depth") }
    let records = Array(manifest.depthFrames.prefix(opt.maxFrames ?? Int.max))
    guard !records.isEmpty else { throw FlattenError.noFrames }
    let (kept, _) = try loadDistinctFrames(records, depth: depth)
    timings.load = lap()

    // MARK: pose mode
    let selection = selectStackFrames(kept, source: manifest.source)
    var stackIdx = selection.stackIdx
    if selection.noneNormal {
        warnings.append("Motion tracking was not normal for any depth reading, so nothing was stacked: one reading was used.")
    } else if selection.excludedForTracking > 0 {
        notes.append("\(selection.excludedForTracking) depth reading(s) with limited motion tracking were left out.")
    }
    // Trust the tracked pose only if every frame has one and the path is one a hand can make.
    let poseFree = !selection.hasPose || selection.poseImplausible
    if let pc = selection.poseCheck, pc.implausible {
        warnings.append(String(format: "Motion tracking was not believable (the phone reported moving %.1f m in %.1f s), so it was ignored. The depth readings were lined up by their own shape instead, which cannot tell a moving phone from a moving page.",
                               pc.pathLength, pc.duration))
    }
    // Pose-free alignment needs three readings; with fewer, use the one nearest the photo.
    if poseFree && stackIdx.count < 3 {
        if stackIdx.count == 2 {
            notes.append("Two depth readings without usable motion tracking cannot be stacked: one was used.")
        }
    }
    // The reference reading is the one nearest the photo in time: the page is found in
    // it, and without a trusted pose the photo is taken to share its camera position.
    let refInStack = nearestIndex(in: stackIdx.map { kept[$0].rec.timestamp }, to: still.timestamp)
    let ref = stackIdx[refInStack]
    if poseFree && stackIdx.count < 3 { stackIdx = [ref] }
    // A photo without a pose of its own borrows the nearest reading's, tracked or not.
    let borrowStillPose = poseFree || still.pose == nil

    // MARK: region
    progress?("finding the page")
    let page: PageSetup
    do {
        page = try setUpPage(reference: kept[ref], confidence: confidence(kept[ref].rec), poseFree: poseFree,
                             options: opt)
    } catch AnalysisError.noPage {
        throw FlattenError.noPage(opt.roi == nil ? "no surface near the middle of the view"
                                                 : "no surface inside the given rectangle")
    }
    if !page.region.usedROI {
        notes.append("The page region comes from depth alone, with no edge finding. A page lying on a desk cannot be told from the desk, so the picture may take in the desk around it.")
        if regionTouchesBorder(page.region) {
            notes.append("The region reaches the edge of the depth image: it is probably more than the page, or the page is cut off.")
        }
    }
    timings.region = lap()

    // MARK: points
    progress?(stackIdx.count > 1 ? "stacking \(stackIdx.count) readings" : "reading one depth frame")
    var frames: [[Vec3]] = []
    var framePoses: [Mat4] = []
    var timestamps: [Double] = []
    var depthsMM: [Double] = []
    var refSlot = 0
    var sparse = 0
    for fi in stackIdx {
        let got = pagePoints(of: kept[fi], isReference: fi == ref, page: page, confidence: confidence(kept[fi].rec),
                             poseFree: poseFree, options: opt, wantMask: false)
        if let d = got.meanDepth { depthsMM.append(d * 1000) }
        // A reading that hardly touches the page (a depth jump, or a pose far off) adds
        // nothing to the stack.
        if fi != ref && got.points.count < CaptureLimits.minFramePoints { sparse += 1; continue }
        if fi == ref { refSlot = frames.count }
        frames.append(got.points)
        framePoses.append(got.pose)
        timestamps.append(kept[fi].rec.timestamp)
    }
    if sparse > 0 {
        warnings.append("\(sparse) of \(stackIdx.count) depth readings did not line up with the page and were left out.")
    }
    if poseFree && frames.count < 3 && frames.count > 1 {
        frames = [frames[refSlot]]; framePoses = [framePoses[refSlot]]; timestamps = [timestamps[refSlot]]
        refSlot = 0
    }
    let verdict = assessPageDepth(depthsMM)
    if let v = verdict {
        let cm = v.medianDistance * 100, inches = v.medianDistance / 0.0254
        if v.distanceUnreliable && v.tooClose {
            warnings.append(String(format: "The page was %.0f cm (%.0f in) from the phone. LiDAR depth is unreliable under %.0f cm, so the shape found may be wrong. 30–40 cm (12–16 in) works best.",
                                   cm, inches, CaptureLimits.minReliableDistance * 100))
        } else if v.distanceUnreliable {
            warnings.append(String(format: "The page was %.0f cm (%.0f in) from the phone. Beyond %.0f cm LiDAR depth is too coarse for folds. 30–40 cm (12–16 in) works best.",
                                   cm, inches, CaptureLimits.maxReliableDistance * 100))
        }
        if v.depthUnstable {
            warnings.append(String(format: "The measured distance to the page jumped between readings (%.0f to %.0f mm): the depth is unreliable here, or something moved.",
                                   v.minMM, v.maxMM))
        }
    }
    timings.points = lap()

    // MARK: align
    let toward = page.frame.toLocal(page.pose0.t)
    let grid = page.grid
    let pivot = grid.center
    var n = frames.count
    var corrections: [RigidCorrection]?
    var stackFrames = frames
    if n >= 3 {
        progress?("aligning \(n) readings")
        let fa = fineAlign(frames: frames, grid: grid, stack: opt.stack,
                           options: poseFree ? poseFreeAlignOptions(opt.align) : opt.align)
        corrections = fa.corrections
        stackFrames = fa.frames
    }
    timings.align = lap()

    // MARK: fit
    progress?("fitting the folds")
    var fit: FoldFitResult?
    var cells: (points: [Vec3], weights: [Double]?) = (frames[refSlot], nil)
    if n >= 2 {
        let hf = buildHeightField(frames: stackFrames, grid: grid, options: opt.stack)
        let c = hf.points(minCount: max(1, n / 4))
        var moved = false
        if n >= 3, let corr = corrections {
            let motion = checkPageMotion(frames: stackFrames, corrections: corr, pivot: pivot, grid: grid,
                                         stack: opt.stack, smoothingRadius: opt.align.smoothingRadius,
                                         options: opt.motion)
            moved = motion.pageMoved
        }
        if moved {
            // The burst is not one consistent view. Use the reading nearest the photo.
            warnings.append("The depth readings disagree with each other: the page or the phone moved during the capture. Only the reading nearest the photo was used.")
        } else {
            cells = (c.points, Optional(c.weights))
            fit = fitFoldModel(points: c.points, weights: c.weights, toward: toward, options: opt.fold)
        }
    }
    if fit == nil {
        // One reading: by choice, because the page moved, or because the stack gave no fit.
        n = 1
        corrections = nil
        cells = (frames[refSlot], nil)
        framePoses = [framePoses[refSlot]]; timestamps = [timestamps[refSlot]]
        fit = fitFoldModel(points: cells.points, toward: toward, options: opt.fold)
    }
    guard let fit = fit else { throw FlattenError.noFit }
    let mode: FlattenPoseMode = n == 1 ? .singleFrame : (poseFree ? .poseFree : .tracked)
    if mode == .poseFree && !selection.poseImplausible {
        notes.append("This capture has no motion tracking: the depth readings were lined up by their own shape.")
    }
    let l2w = page.frame.localToWorld
    let model = fit.model.transformed(by: l2w)
    let w2c = stillWorldToCamera(still: still, timestamps: timestamps, framePoses: framePoses,
                                 poseFree: borrowStillPose, corrections: corrections, pivot: pivot,
                                 pageFrame: page.frame)
    if borrowStillPose {
        let dt = abs(timestamps[nearestIndex(in: timestamps, to: still.timestamp)] - still.timestamp)
        // In an AVFoundation capture each photo comes with its own depth map: same
        // camera position, nothing assumed.
        if dt > 0.001 {
            warnings.append(String(format: "The photo was placed as if taken from the same spot as the depth reading nearest in time (%.0f ms apart), because there is no trusted motion tracking to say otherwise. If the phone moved in between, folds are drawn in the wrong place.",
                                   dt * 1000))
        }
    }
    let k = still.intrinsics(forWidth: image.width, height: image.height, pixelCenterOffset: opt.pixelCenterOffset)
    let plane = options.makePlain
        ? singlePlaneModel(points: cells.points, weights: cells.weights, like: fit.model, toward: toward) : nil
    timings.fit = lap()

    // MARK: flatten
    progress?("flattening the photo")
    var dpi = options.dpi
    var layout = makeFlattenLayout(model: model, bounds: fit.bounds, dpi: dpi, margin: options.margin,
                                   intrinsics: k, worldToCamera: w2c)
    if layout.width * layout.height > options.maxOutputPixels {
        dpi = (dpi * (Double(options.maxOutputPixels) / Double(layout.width * layout.height)).squareRoot()).rounded(.down)
        dpi = max(10, dpi)
        layout = makeFlattenLayout(model: model, bounds: fit.bounds, dpi: dpi, margin: options.margin,
                                   intrinsics: k, worldToCamera: w2c)
        notes.append(String(format: "The region is large (%.0f × %.0f cm), so the picture was made at %.0f DPI instead of %.0f.",
                            fit.bounds.length * 100, fit.bounds.width * 100, dpi, options.dpi))
    }
    let flattened = flattenImage(model: model, layout: layout, still: image, intrinsics: k, worldToCamera: w2c,
                                 background: options.background)
    timings.flatten = lap()

    // MARK: plain
    var plainImage: RGB8Image?
    var plainLayout: FlattenLayout?
    var plainModel: FoldModel?
    if let p = plane {
        progress?("making the plain version")
        let pm = p.model.transformed(by: l2w)
        let b = FlatBounds(sMin: fit.bounds.sMin - options.margin, sMax: fit.bounds.sMax + options.margin,
                           tMin: fit.bounds.tMin - options.margin, tMax: fit.bounds.tMax + options.margin)
        let pb = sameViewBounds(of: b, on: model, onto: pm, cameraToWorld: w2c.inverseRigid)
        let pl = makeFlattenLayout(model: pm, bounds: pb, dpi: dpi, margin: 0, intrinsics: k, worldToCamera: w2c)
        plainImage = flattenImage(model: pm, layout: pl, still: image, intrinsics: k, worldToCamera: w2c,
                                  background: options.background)
        plainLayout = pl
        plainModel = pm
    }
    timings.plain = lap()
    timings.total = now() - start

    notes.append("Folds are modelled as straight and parallel, four panels at most. Curl and wrinkles are not unrolled, and lens distortion is not corrected.")

    func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
    timings.load = r3(timings.load); timings.region = r3(timings.region); timings.points = r3(timings.points)
    timings.align = r3(timings.align); timings.fit = r3(timings.fit); timings.flatten = r3(timings.flatten)
    timings.plain = r3(timings.plain); timings.total = r3(timings.total)
    let summary = FlattenSummary(
        stillIndex: still.index, stillFile: still.imageFile, dpi: dpi,
        widthPixels: layout.width, heightPixels: layout.height,
        widthMM: r3(Double(layout.width) / layout.pixelsPerMeter * 1000),
        heightMM: r3(Double(layout.height) / layout.pixelsPerMeter * 1000),
        plainWidthPixels: plainLayout?.width, plainHeightPixels: plainLayout?.height,
        panelCount: fit.panelCount,
        creases: fit.creases.map {
            FlattenCrease(positionMM: r3(($0.flatS - fit.bounds.sMin) * 1000),
                          foldAngleDeg: ($0.foldAngleDeg * 100).rounded() / 100)
        },
        residualRmsMM: r3(fit.residuals.rms * 1000),
        singlePlaneRmsMM: plane.map { r3($0.rms * 1000) },
        poseMode: mode, stillPoseTracked: !borrowStillPose,
        framesUsed: n, frameCount: manifest.depthFrames.count,
        medianPageDistanceM: verdict.map { ($0.medianDistance * 1e4).rounded() / 1e4 },
        timings: timings, warnings: warnings, notes: notes)
    return FlattenResult(flattened: flattened, layout: layout, plain: plainImage, plainLayout: plainLayout,
                         summary: summary, model: model, plainModel: plainModel, worldToCamera: w2c)
}

/// True when a good part of the frame's border belongs to the region: the surface found
/// runs off the depth image, so it is not a page seen whole.
func regionTouchesBorder(_ region: PageRegion) -> Bool {
    let w = region.width, h = region.height
    guard w > 8, h > 8 else { return false }
    // The region is eroded by a pixel or two, so look a few pixels in from the border.
    let inset = 3
    var hit = 0, total = 0
    for u in inset..<(w - inset) {
        total += 2
        if region.mask[inset * w + u] { hit += 1 }
        if region.mask[(h - 1 - inset) * w + u] { hit += 1 }
    }
    for v in inset..<(h - inset) {
        total += 2
        if region.mask[v * w + inset] { hit += 1 }
        if region.mask[v * w + w - 1 - inset] { hit += 1 }
    }
    return Double(hit) > 0.1 * Double(total)
}

/// One plane through `points`, expressed as a one-panel fold model whose axes follow
/// `model`'s, so the two models' flat coordinates run the same way. Nil for degenerate
/// points. `rms` is the weighted RMS distance of the points from the plane.
func singlePlaneModel(points: [Vec3], weights: [Double]?, like model: FoldModel,
                      toward: Vec3?) -> (model: FoldModel, rms: Double)? {
    guard let plane = fitPlane(points, weights: weights) else { return nil }
    var c = Vec3.zero
    var wsum = 0.0, sse = 0.0
    for i in 0..<points.count {
        let w = weights?[i] ?? 1
        c += points[i] * w; wsum += w
        let e = plane.signedDistance(points[i])
        sse += w * e * e
    }
    guard wsum > 0 else { return nil }
    c = c / wsum
    var nrm = plane.normal
    if let t = toward { if (t - c).dot(nrm) < 0 { nrm = -nrm } }
    else if nrm.dot(model.normalAxis) < 0 { nrm = -nrm }
    let dRaw = model.creaseDirection - nrm * model.creaseDirection.dot(nrm)
    guard dRaw.length > 1e-6 else { return nil }
    let d = dRaw.normalized
    var a = d.cross(nrm).normalized
    if a.dot(model.profileAxis) < 0 { a = -a }
    let origin = c - nrm * plane.signedDistance(c)
    let m = FoldModel(origin: origin, creaseDirection: d, profileAxis: a, normalAxis: nrm,
                      alphas: [0, 1], betas: [0, 0])
    return (m, (sse / wsum).squareRoot())
}

/// The part of `plane` that the camera sees through the outline of `bounds` on `model`:
/// the outline is followed along the camera's rays onto the plane and boxed there. Both
/// pictures then show the same part of the photo.
func sameViewBounds(of bounds: FlatBounds, on model: FoldModel, onto plane: FoldModel,
                    cameraToWorld: Mat4) -> FlatBounds {
    var sMin = Double.infinity, sMax = -Double.infinity, tMin = Double.infinity, tMax = -Double.infinity
    let steps = 24
    let eye = cameraToWorld.t
    func add(_ s: Double, _ t: Double) {
        let p = model.surfacePoint(s: s, t: t)
        let f: (s: Double, t: Double)
        if let hit = plane.intersect(rayOrigin: eye, direction: p - eye) {
            f = (hit.s, hit.t)
        } else {
            let u = plane.unfold(p)
            f = (u.s, u.t)
        }
        sMin = min(sMin, f.s); sMax = max(sMax, f.s); tMin = min(tMin, f.t); tMax = max(tMax, f.t)
    }
    for i in 0...steps {
        let u = Double(i) / Double(steps)
        let s = bounds.sMin + u * bounds.length, t = bounds.tMin + u * bounds.width
        add(s, bounds.tMin); add(s, bounds.tMax); add(bounds.sMin, t); add(bounds.sMax, t)
    }
    return FlatBounds(sMin: sMin, sMax: sMax, tMin: tMin, tMax: tMax)
}
