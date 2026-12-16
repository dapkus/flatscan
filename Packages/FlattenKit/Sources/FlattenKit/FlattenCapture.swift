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
    /// Look for the page's edges in the photo, fit the folds to the page only and crop
    /// the pictures to it. When no outline is found with confidence the whole depth
    /// region is used, as without this, and a warning says so. A rectangle given in
    /// `analysis.roi` turns edge finding off: the rectangle is taken as the page.
    public var findEdges = true
    public var edges = PageEdgeOptions()
    /// Even out the light on the flattened picture, panel by panel, so that bare paper
    /// is one white all over (see Shading.swift). Only when the page's edges were found.
    public var evenShading = true
    /// Follow the paper's own edge along each side of the outline when trimming the
    /// flattened picture, so that no table is left where a side is not quite straight
    /// (see Trim.swift). Off: the outline's straight sides are the trim.
    public var followPaperEdge = true
    public var trim = TrimOptions()
    /// When the page is shaped like a common paper size, make the flattened picture
    /// exactly that paper's size at the picture's DPI.
    public var scaleToPaper = true
    /// Make the flattened page a true rectangle: its four corners go to the corners of
    /// the picture (the unfolded outline is often a few degrees off square).
    public var squarePage = true
    /// Move the trimmed edge of each side onto the picture's straight side, by a shift
    /// that fades out 12 mm into the page (see EdgeStraighten.swift). Only when the
    /// page is squared. On: over the 52 dev captures it made the outline straighter on
    /// every page it ran on (see docs/PLAN.md, edges, 2026-12-15), and no group's
    /// placement or reading changed beyond noise.
    public var straightenEdges = true
    public var edgeStraighten = EdgeStraightenOptions()
    public var shading = ShadingOptions()
    /// Straighten what wobble is left in the flattened picture by the print's own long
    /// lines (see LinePolish.swift). Only when the page's edges were found; the picture
    /// is left alone unless its lines come out measurably straighter.
    public var polishLines = true
    public var linePolish = LinePolishOptions()
    /// After the folds are fitted, settle a fine net on the depth points and flatten
    /// through that instead (see SheetMesh.swift). Only when the page's edges were found.
    /// Off in the package; the app turns it on.
    public var sheetMesh = false
    public var mesh = SheetMeshOptions()
    /// Say in the summary whether fine wrinkles look to be left (Wrinkles.swift). It
    /// reads the flattened picture only and changes nothing. Never likely when the
    /// page's edges were not found: the table is then in the picture.
    public var reportWrinkles = true
    public var wrinkles = WrinkleOptions()
    /// Fine relief from parallax between the capture's photos (ParallaxRelief.swift). It
    /// needs the other photos handed to `flattenCapture` as `extraStills`. Off by default.
    public var parallax = ParallaxOptions()
    /// Measure from the capture's other photos when, and only when, they can measure
    /// (`photosCanMeasure`: `parallax.minOthers` or more other photos with a tracked
    /// place, the farthest at least `parallax.witnessBaseline` from the one flattened, as
    /// a guided sweep or a scan taken while the phone moves gives). Then parallax relief
    /// runs, and with the net the crease layer lays cusps whose height the photos
    /// measured (never one the kinks alone gave). Otherwise neither runs, and the picture
    /// is the same as with both off. The other photos must be handed in as `extraStills`;
    /// `wantsOtherPhotos` says, before any is decoded, whether they will be used. Off: on
    /// the dev set it changed only the captures whose photos qualify and no group's
    /// placement got worse (crumpled sweeps 1.53 to 1.34 mm), but on a sweep of a folded
    /// letter the relief drew one line of text about a third taller at a fold, and it
    /// read worse (docs/HISTORY.md, 2026-12-15, "measured cusps only").
    public var reliefWhenPhotosMeasure = false
    /// Also return the picture the edges were looked for in, with the line candidates
    /// and the outline drawn on it (`FlattenResult.edgeDebug`).
    public var wantEdgeDebug = false
    /// Set on the second pass, after an outline was found and then did not hold up: the
    /// whole depth region is used and the warning says the edges were not found.
    var edgeSearchFailed = false
    /// Settings of the shared steps. `computeCurve` is ignored: the lean path never
    /// computes the stacking curve.
    public var analysis = AnalysisOptions()
    public init() {}

    /// What the app flattens with: through the fine net (`sheetMesh`), at 300 dpi for
    /// small print (on four real letters Tesseract read 11% more words than at 150, 48%
    /// more on the one with fine print; a letter page is 8.4 million pixels at 300), up
    /// to 10 million pixels. The app adds the paper the person picked (`mesh.paper`).
    /// tools/eval_loop.py passes the same three settings as analyser flags (`APP_FLAGS`):
    /// change them together.
    public static var app: FlattenOptions {
        var options = FlattenOptions()
        options.sheetMesh = true
        options.dpi = 300
        options.maxOutputPixels = 10_000_000
        return options
    }

    /// Whether `flattenCapture` will use the capture's other photos with these options,
    /// told from their tracked places alone, before any is decoded.
    public func wantsOtherPhotos(stills: [StillRecord], stillIndex: Int) -> Bool {
        if parallax.enabled { return true }
        if sheetMesh, mesh.crease.enabled, mesh.crease.layer, mesh.crease.heightsFromPhotos { return true }
        return reliefWhenPhotosMeasure && photosCanMeasure(stills: stills, stillIndex: stillIndex, options: parallax)
    }
}

/// Whether a capture's other photos can measure the paper's height by parallax: at least
/// `minOthers` of them with a tracked place, the farthest at least `witnessBaseline` from
/// the photo flattened. From the phone's tracked places only (no photo's content). Photos
/// taken at steady moments a millimetre or two apart cannot; those of a guided sweep, or
/// of a scan taken while the phone moves, can.
public func photosCanMeasure(stills: [StillRecord], stillIndex: Int, options: ParallaxOptions = ParallaxOptions()) -> Bool {
    guard let me = stills.first(where: { $0.index == stillIndex })?.pose?.t else { return false }
    let apart = stills.compactMap { s -> Double? in
        guard s.index != stillIndex, let p = s.pose else { return nil }
        return (p.t - me).length
    }
    return apart.count >= options.minOthers && (apart.max() ?? 0) >= options.witnessBaseline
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
    /// Looking for the page's edges in the photo (part of `region` and `fit`, which
    /// include it). Nil when edges were not looked for.
    public var edges: Double? = nil
    /// Resampling the photo with the fold model.
    public var flatten = 0.0
    /// Resampling the photo with the single plane.
    public var plain = 0.0
    public var total = 0.0
    /// The fine net (SheetMesh.swift), when it was used.
    public var mesh: Double? = nil
    /// Relief from parallax between photos, when it was looked for.
    public var parallax: Double? = nil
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
    /// True when the page was unrolled along a smooth curve rather than as flat panels.
    /// `panelCount` and `creases` then count only the sharp folds kept in that curve.
    public var curved: Bool?
    /// How far the curve stands off the straight line between its two ends, in mm; the sign
    /// says to which side. Nil for a page of flat panels.
    public var curveRiseMM: Double?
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

    // Edge finding. All optional: files written before it existed still decode.
    /// True when the page's outline was found and the pictures are cropped to it. False
    /// when it was looked for and not found. Nil when it was not looked for.
    public var pageFound: Bool? = nil
    /// The page's size as it lies in the saved picture: across, then down.
    public var pageWidthMM: Double? = nil
    public var pageHeightMM: Double? = nil
    /// 0…1. How sure the outline is.
    public var pageConfidence: Double? = nil
    /// "Letter", "A4", … when both sides are within a few millimetres of one.
    public var paperSize: String? = nil
    /// The one common paper size the page is shaped like: its long side over its short
    /// side is within a few percent of that paper's, and neither side is far off. The
    /// shape comes mostly from the photo, so it holds when the depth scale is a little
    /// off and the measured size is not. Nil when no size fits, or two do.
    public var paperShape: String? = nil
    /// That paper's own size, short side then long, millimetres.
    public var paperShapeMM: [Double]? = nil
    /// Set when the flattened picture was stretched to be exactly the paper `paperShape`
    /// names: the stretch across and down, as the saved picture lies. `widthMM` and
    /// `heightMM` are then the paper's; `pageWidthMM` and `pageHeightMM` stay as measured.
    public var scaledToPaper: [Double]? = nil
    /// Set when the flattened page was warped to a true rectangle: how far it was from
    /// one before, as [worst corner's error in degrees, worst difference between
    /// opposite sides in percent].
    public var squared: [Double]? = nil
    /// What the straightening by the print's own lines did; nil when it was not tried.
    /// After it the layout places a point to within the largest shift made, no closer.
    public var linePolish: LinePolishReport? = nil
    /// What the straightening of the page's sides did; nil when it was not asked for.
    /// After it the layout places a point near an edge to within the largest shift
    /// made, no closer.
    public var edgeStraighten: EdgeStraightenReport? = nil
    /// The page's four corners in the photo, as [x, y] in pixels of the still as stored
    /// (sensor orientation, never turned). They go clockwise as seen in the saved
    /// picture, starting from its top-left corner.
    public var pageCorners: [[Double]]? = nil
    /// The outline to draw on the photo: the corners plus the points where creases cross
    /// the sides, in the same order and units. A folded page's sides bend at those points.
    public var pageOutline: [[Double]]? = nil
    /// What the fine net did, when it was used (SheetMesh.swift).
    public var sheetMesh: SheetMeshSummary? = nil
    /// Relief from parallax between photos, when it was looked for.
    public var parallax: ParallaxReport? = nil
    /// Whether fine wrinkles look to be left in the flattened picture, read from its
    /// shading and its print (Wrinkles.swift). A report only: nothing in flattening acts on it. Nil
    /// when too little blank paper could be read.
    public var wrinkles: WrinkleReport? = nil
    /// How the page was captured: the photo's sharpness, glare, and whether the whole
    /// page is in the photo (ScanQuality.swift). Nil in files written before it existed.
    public var capture: CaptureQualityReport? = nil

    /// The summary of the same pictures after `RGB8Image.rotatedClockwise()`: widths and
    /// heights change places.
    public func turnedClockwise() -> FlattenSummary {
        var s = self
        s.quarterTurnsClockwise = (quarterTurnsClockwise + 1) % 4
        s.widthPixels = heightPixels; s.heightPixels = widthPixels
        s.widthMM = heightMM; s.heightMM = widthMM
        s.plainWidthPixels = plainHeightPixels; s.plainHeightPixels = plainWidthPixels
        s.pageWidthMM = pageHeightMM; s.pageHeightMM = pageWidthMM
        if let f = scaledToPaper, f.count == 2 { s.scaledToPaper = [f[1], f[0]] }
        // The corner now at the top left was at the bottom left.
        if let c = pageCorners, c.count == 4 { s.pageCorners = [c[3], c[0], c[1], c[2]] }
        if let o = pageOutline, let c = pageCorners, c.count == 4, let start = o.firstIndex(of: c[3]) {
            s.pageOutline = Array(o[start...] + o[..<start])
        }
        return s
    }

    /// One line for the screen: "3 panels; folds of 28° and 31°; phone 14 in (35 cm)
    /// from the page; 27 readings stacked; fit error 1.2 mm; page edges found, 216 × 279 mm
    /// (Letter); took 3.4 s".
    public var plainWords: String {
        var parts: [String] = []
        if curved == true {
            let rise = String(format: "%.0f mm", abs(curveRiseMM ?? 0))
            parts.append(panelCount == 1 ? "curved, bulges \(rise) (no sharp fold)"
                                         : "curved, bulges \(rise), in \(panelCount) panels")
        } else {
            parts.append(panelCount == 1 ? "1 panel (no fold found)" : "\(panelCount) panels")
        }
        let angles = creases.map { String(format: "%.0f°", abs($0.foldAngleDeg)) }
        if angles.count == 1 {
            parts.append("fold of \(angles[0])")
        } else if angles.count > 1 {
            parts.append("folds of " + angles.dropLast().joined(separator: ", ") + " and " + angles[angles.count - 1])
        }
        if let d = medianPageDistanceM {
            parts.append(String(format: "phone %.0f in (%.0f cm) from the page", d / 0.0254, d * 100))
        }
        parts.append(framesUsed == 1 ? "1 reading, not stacked" : "\(framesUsed) readings stacked")
        parts.append(String(format: "fit error %.1f mm", residualRmsMM))
        if pageFound == true, let w = pageWidthMM, let h = pageHeightMM {
            var size = String(format: "page edges found, %.0f × %.0f mm", w, h)
            if let name = paperSize {
                size += " (\(name))"
            } else if let name = paperShape, let mm = paperShapeMM, mm.count == 2 {
                size += String(format: ", shaped like \(name) (%.0f × %.0f mm)", mm[0], mm[1])
            }
            if scaledToPaper != nil, let name = paperShape { size += ", picture made \(name) size" }
            parts.append(size)
        } else if pageFound == false {
            parts.append("page edges not found")
        }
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

    /// The picture the edges were looked for in (the photo laid on the page's plane, two
    /// pixels per millimetre as drawn), with the line candidates in colour and the
    /// outline chosen in green, or in red when it was not trusted. Nil unless asked for.
    public var edgeDebug: RGB8Image? = nil
    /// What the edge search saw, for a developer.
    public var edgeLog: [String] = []
    /// The fine net the picture was made through, when `FlattenOptions.sheetMesh` was on.
    public var mesh: SheetMesh? = nil
    /// The corrections from parallax between photos, when they were used.
    public var relief: ReliefField? = nil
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
                           extraStills: [ExtraStill] = [],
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
                              extraStills: extraStills, progress: progress, startedAt: t0,
                              depth: { rec in
                                  guard let m = maps[rec.index] else {
                                      throw CaptureError.badBinary("\(rec.depthFile): not loaded")
                                  }
                                  return m
                              },
                              confidence: { confs[$0.index] })
}

/// The same on frames supplied by closures (in-memory synthetic data).
///
/// One pass, and a second only when the outline found did not hold once the page was
/// unfolded: then the whole depth region is used instead, with the page search off.
public func flattenCapture(manifest: CaptureManifest, still image: RGB8Image, stillIndex: Int = 0,
                           options: FlattenOptions = FlattenOptions(),
                           extraStills: [ExtraStill] = [],
                           progress: ((String) -> Void)? = nil, startedAt: Double? = nil,
                           depth: (DepthFrameRecord) throws -> [Float],
                           confidence: (DepthFrameRecord) -> [UInt8]? = { _ in nil }) throws -> FlattenResult {
    switch try flattenOnce(manifest: manifest, still: image, stillIndex: stillIndex, options: options,
                           extraStills: extraStills, progress: progress, startedAt: startedAt,
                           depth: depth, confidence: confidence) {
    case .done(let result):
        return result
    case .outlineDidNotHold(let restart, let edgeDebug, let edgeLog, let conf, let spent):
        // Not sure enough to crop to it. Start again on the whole depth region.
        guard case .done(var result) = try flattenOnce(manifest: manifest, still: image, stillIndex: stillIndex,
                                                        options: restart, extraStills: extraStills, progress: progress,
                                                        startedAt: nil, depth: depth, confidence: confidence) else {
            preconditionFailure("a pass with the page search off cannot ask for another")
        }
        result.edgeDebug = edgeDebug
        result.edgeLog = edgeLog + [String(format: "the outline did not hold up once the page was unfolded (confidence %.2f); not used", conf)]
        result.summary.timings.region = ((result.summary.timings.region + spent) * 1000).rounded() / 1000
        result.summary.timings.total = ((result.summary.timings.total + spent) * 1000).rounded() / 1000
        result.summary.timings.edges = (spent * 1000).rounded() / 1000
        return result
    }
}

/// What one pass of `flattenCapture` came to.
private enum FlattenPass {
    case done(FlattenResult)
    /// The outline found was not trusted once the page was unfolded. `restart` is the
    /// options as this pass left them, with the page search off; the rest is what the
    /// second pass's result is patched with. `spent` is the seconds this pass took.
    case outlineDidNotHold(restart: FlattenOptions, edgeDebug: RGB8Image?, edgeLog: [String], confidence: Double, spent: Double)
}

private func flattenOnce(manifest: CaptureManifest, still image: RGB8Image, stillIndex: Int,
                         options: FlattenOptions, extraStills: [ExtraStill],
                         progress: ((String) -> Void)?, startedAt: Double?,
                         depth: (DepthFrameRecord) throws -> [Float],
                         confidence: (DepthFrameRecord) -> [UInt8]?) throws -> FlattenPass {
    func now() -> Double { ProcessInfo.processInfo.systemUptime }
    let start = startedAt ?? now()
    var runLog = RunLog(startedAt: start, progress: progress)
    let opt = options.analysis
    // The two options this function turns on or off for this capture. `options` itself
    // is not written; every later read takes these.
    var parallaxOn = options.parallax.enabled
    var creaseOn = options.mesh.crease.enabled

    guard let still = manifest.stills.first(where: { $0.index == stillIndex }) else {
        throw FlattenError.noStill(stillIndex)
    }

    // MARK: load
    if startedAt == nil { runLog.stage("reading depth") }
    let records = Array(manifest.depthFrames.prefix(opt.maxFrames ?? Int.max))
    guard !records.isEmpty else { throw FlattenError.noFrames }
    let (kept, _) = try loadDistinctFrames(records, depth: depth)
    runLog.timings.load = runLog.lap()

    // MARK: pose mode
    let selection = selectStackFrames(kept, source: manifest.source)
    var stackIdx = selection.stackIdx
    if selection.noneNormal {
        runLog.warnings.append("Motion tracking was not normal for any depth reading, so nothing was stacked: one reading was used.")
    } else if selection.excludedForTracking > 0 {
        runLog.notes.append("\(selection.excludedForTracking) depth reading(s) with limited motion tracking were left out.")
    }
    // Trust the tracked pose only if every frame has one and the path is one a hand can make.
    let poseFree = !selection.hasPose || selection.poseImplausible
    if let pc = selection.poseCheck, pc.implausible {
        runLog.warnings.append(String(format: "Motion tracking was not believable (the phone reported moving %.1f m in %.1f s), so it was ignored. The depth readings were lined up by their own shape instead, which cannot tell a moving phone from a moving page.",
                               pc.pathLength, pc.duration))
    }
    // Pose-free alignment needs three readings; with fewer, use the one nearest the photo.
    if poseFree && stackIdx.count < 3 {
        if stackIdx.count == 2 {
            runLog.notes.append("Two depth readings without usable motion tracking cannot be stacked: one was used.")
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
    runLog.stage("finding the page")
    let k = still.intrinsics(forWidth: image.width, height: image.height, pixelCenterOffset: opt.pixelCenterOffset)
    var coarsePage: CoarsePage?
    var pageLookedFor = false
    var cutRegion: PageRegion?
    var edgeDebug: RGB8Image?
    var edgeTime = 0.0
    if options.edgeSearchFailed { pageLookedFor = true }
    if options.findEdges && !options.edgeSearchFailed && opt.roi == nil {
        // The photo's place for now: its own pose, or the reference reading's. Fine
        // alignment moves it by a millimetre or two later, which the outline can stand.
        let refRec = kept[ref].rec
        let k0 = refRec.depthIntrinsics(pixelCenterOffset: opt.pixelCenterOffset)
        let pose0 = poseFree ? Mat4.identity : (refRec.pose ?? .identity)
        let stillPose0 = borrowStillPose ? pose0 : (still.pose ?? pose0)
        if let region0 = findPageRegion(depth: kept[ref].depth, confidence: confidence(refRec), width: refRec.depthWidth,
                                        height: refRec.depthHeight, intrinsics: k0, roi: nil,
                                        options: opt.region, seed: opt.seed) {
            // The region's plane is in the reference camera's space.
            let n = pose0.transformDirection(region0.plane.normal)
            let onPlane = pose0.transformPoint(region0.plane.normal * (-region0.plane.d))
            // Two rounds at most. The first plane is fitted to the middle of the view, which
            // may hold more than the page (a frame beside it, the wall behind it). Once an
            // outline is found, the plane of the depth readings inside it is the page's own,
            // and if that differs the search is run again on it.
            var plane = Plane(normal: n, point: onPlane)
            var best: (search: PageSearch, rect: RectifiedPhoto, heights: HeightMap)?
            var shrunk: (factor: Int, image: RGB8Image)?
            // The outline of the first round, in the world: the second round places it,
            // and does not choose again.
            var priorWorld: [Vec3]?
            for round in 0..<2 {
                let reading = DepthReading(depth: kept[ref].depth, width: refRec.depthWidth, height: refRec.depthHeight,
                                           intrinsics: k0, cameraToWorld: pose0, band: options.edges.reliefBand)
                guard let made = rectifyPhoto(still: image, intrinsics: k, worldToCamera: stillPose0.inverseRigid,
                                              plane: plane, pixelsPerMM: options.edges.pixelsPerMM, depth: reading,
                                              shrunk: &shrunk), let heights = made.heights else {
                    if round == 0 { runLog.notes.append("The photo is too small to look for the page's edges in it.") }
                    break
                }
                let rect = made.photo
                pageLookedFor = true
                var search = findPageOutline(rect: rect, heights: heights, options: options.edges,
                                             wantDebug: options.wantEdgeDebug,
                                             prior: options.edges.secondSearchKeepsTheFirst ? priorWorld?.map { rect.pixel(under: $0) } : nil)
                runLog.edgeLog.append(round == 0 ? "on the plane of the middle of the view:" : "again, on the plane of the outline found:")
                runLog.edgeLog += search.log
                search.log = []
                if let b = best, (search.best?.confidence ?? 0) < (b.search.best?.confidence ?? 0) {
                    runLog.edgeLog.append("the second search was no better; the first stands")
                    break
                }
                // The two searches see the same scene. Where they disagree, the usual
                // reason is a whole page against the page cut short at a line of print:
                // the two score within a few hundredths of each other, and which one a
                // search takes can turn on noise in the photo. So the second search may
                // place the first one's outline better, or find a larger one; it may not
                // replace an outline the first search was as sure of as it gets with a
                // clearly smaller one. (An unsure first outline that is too large, a page
                // and what lies beyond its end, is still put right by the second search.)
                if options.edges.secondSearchKeepsTheFirst, let b = best, let one = b.search.page, one.confidence >= 1,
                   let two = search.best {
                    func area(_ c: [Vec3]) -> Double {
                        0.5 * ((c[2] - c[0]).cross(c[3] - c[1])).length
                    }
                    var worst = 0.0
                    for p in one.cornersWorld {
                        worst = max(worst, two.cornersWorld.map { ($0 - p).length }.min() ?? 0)
                    }
                    let a1 = area(one.cornersWorld), a2 = area(two.cornersWorld)
                    if worst > 0.006 && a2 < 0.92 * a1 {
                        runLog.edgeLog.append(String(format: "the second search took a smaller outline (%.0f cm² against %.0f, corners up to %.0f mm apart); the first stands",
                                              a2 * 1e4, a1 * 1e4, worst * 1000))
                        break
                    }
                }
                best = (search, rect, heights)
                guard round == 0, let found = search.best, found.confidence >= 0.3 else { break }
                // The page's own plane.
                let inside = depthMask(inside: found.cornersPixel, heights: heights,
                                       shrink: options.edges.shrink * rect.pixelsPerMeter)
                var pts: [Vec3] = []
                let dw = refRec.depthWidth
                for i in inside.indices where inside[i] && region0.mask[i] {
                    pts.append(pose0.transformPoint(k0.lift(u: Double(i % dw), v: Double(i / dw), depth: Double(kept[ref].depth[i]))))
                }
                guard pts.count >= 200, let own = fitPlane(pts) else { break }
                let tilt = acos(min(1, abs(own.normal.dot(plane.normal)))) * 180 / Double.pi
                let shift = abs(own.signedDistance(rect.origin))
                runLog.edgeLog.append(String(format: "the outline's own plane is tilted %.1f° and %.1f mm off", tilt, shift * 1000))
                guard tilt > 1.0 || shift > 0.003 else { break }
                plane = own
                priorWorld = found.cornersWorld
            }
            if let b = best {
                edgeDebug = b.search.debug
                if let found = b.search.page {
                    // The depth region, cut down to the outline.
                    let inside = depthMask(inside: found.cornersPixel, heights: b.heights,
                                           shrink: options.edges.shrink * b.rect.pixelsPerMeter)
                    var cut = region0
                    cut.count = 0
                    let band = Float(options.edges.reliefBand)
                    for i in cut.mask.indices {
                        // Inside the outline a folded page may stand further off the plane
                        // than the depth-only region allows.
                        cut.mask[i] = inside[i] && (cut.mask[i] || abs(b.heights.above[i]) <= band)
                        if cut.mask[i] { cut.count += 1 }
                    }
                    if cut.count >= 200 {
                        coarsePage = found
                        cutRegion = cut
                    } else {
                        runLog.edgeLog.append("the outline holds too few depth readings (\(cut.count)); not used")
                    }
                }
            }
        }
        edgeTime = runLog.sinceLap()
    }
    let page: PageSetup
    do {
        page = try setUpPage(reference: kept[ref], confidence: confidence(kept[ref].rec), poseFree: poseFree,
                             options: opt, region: cutRegion)
    } catch AnalysisError.noPage {
        throw FlattenError.noPage(opt.roi == nil ? "no surface near the middle of the view"
                                                 : "no surface inside the given rectangle")
    }
    if coarsePage == nil && !page.region.usedROI {
        if pageLookedFor {
            runLog.warnings.append("The page's edges were not found in the photo. The picture shows everything near the page, not the page alone, and folds may be found where the page ends.")
        } else {
            runLog.notes.append("The page region comes from depth alone, with no edge finding. A page lying on a desk cannot be told from the desk, so the picture may take in the desk around it.")
        }
        if regionTouchesBorder(page.region) {
            runLog.notes.append("The region reaches the edge of the depth image: it is probably more than the page, or the page is cut off.")
        }
    }
    runLog.timings.region = runLog.lap()

    // MARK: points
    runLog.stage(stackIdx.count > 1 ? "stacking \(stackIdx.count) readings" : "reading one depth frame")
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
        runLog.warnings.append("\(sparse) of \(stackIdx.count) depth readings did not line up with the page and were left out.")
    }
    if poseFree && frames.count < 3 && frames.count > 1 {
        frames = [frames[refSlot]]; framePoses = [framePoses[refSlot]]; timestamps = [timestamps[refSlot]]
        refSlot = 0
    }
    let verdict = assessPageDepth(depthsMM)
    if let v = verdict {
        let cm = v.medianDistance * 100, inches = v.medianDistance / 0.0254
        if v.distanceUnreliable && v.tooClose {
            runLog.warnings.append(String(format: "The page was %.0f cm (%.0f in) from the phone. LiDAR depth is unreliable under %.0f cm, so the shape found may be wrong. 30–40 cm (12–16 in) works best.",
                                   cm, inches, CaptureLimits.minReliableDistance * 100))
        } else if v.distanceUnreliable {
            runLog.warnings.append(String(format: "The page was %.0f cm (%.0f in) from the phone. Beyond %.0f cm LiDAR depth is too coarse for folds. 30–40 cm (12–16 in) works best.",
                                   cm, inches, CaptureLimits.maxReliableDistance * 100))
        }
        if v.depthUnstable {
            runLog.warnings.append(String(format: "The measured distance to the page jumped between readings (%.0f to %.0f mm): the depth is unreliable here, or something moved.",
                                   v.minMM, v.maxMM))
        }
    }
    runLog.timings.points = runLog.lap()

    // MARK: align
    let toward = page.frame.toLocal(page.pose0.t)
    let grid = page.grid
    let pivot = grid.center
    var n = frames.count
    var corrections: [RigidCorrection]?
    var stackFrames = frames
    var misfitWarning: String?
    if n >= 3 {
        runLog.stage("aligning \(n) readings")
        let alignOptions = poseFree ? poseFreeAlignOptions(opt.align) : opt.align
        var fa = fineAlign(frames: frames, grid: grid, stack: opt.stack, options: alignOptions)
        // A reading that still sits far from the others once lined up (a depth glitch, a
        // pose that jumped) is left out, and the rest are lined up again without it.
        let misfits = frameMisfits(frames: fa.frames, grid: grid, stack: opt.stack,
                                   smoothingRadius: opt.align.smoothingRadius, blockCells: opt.motion.blockCells)
        let out = misfitFrames(misfits, keep: refSlot, options: opt.motion)
        let known = misfits.compactMap { $0 }
        if !known.isEmpty {
            runLog.edgeLog.append(String(format: "readings sit %.2f mm (median) to %.2f mm (worst) from the stack once lined up; %d left out",
                                  median(known) * 1000, (known.max() ?? 0) * 1000, out.count))
        }
        if !out.isEmpty && n - out.count >= 3 {
            let drop = Set(out)
            let keepIdx = (0..<n).filter { !drop.contains($0) }
            refSlot = keepIdx.firstIndex(of: refSlot) ?? 0
            frames = keepIdx.map { frames[$0] }
            framePoses = keepIdx.map { framePoses[$0] }
            timestamps = keepIdx.map { timestamps[$0] }
            n = frames.count
            fa = fineAlign(frames: frames, grid: grid, stack: opt.stack, options: alignOptions)
            misfitWarning = "\(out.count) of \(n + out.count) depth readings did not fit the others and were left out."
        }
        corrections = fa.corrections
        stackFrames = fa.frames
    }
    runLog.timings.align = runLog.lap()

    // MARK: fit
    runLog.stage("fitting the folds")
    var fit: FoldFitResult?
    var cells: (points: [Vec3], weights: [Double]?) = (frames[refSlot], nil)
    if n >= 2 {
        let hf = buildHeightField(frames: stackFrames, grid: grid, options: opt.stack)
        let c = hf.points(minCount: max(1, n / 4))
        var moved = false
        if n >= 3, let corr = corrections {
            let motion = checkPageMotion(frames: stackFrames, corrections: corr, pivot: pivot, grid: grid,
                                         stack: opt.stack, smoothingRadius: opt.align.smoothingRadius,
                                         options: opt.motion,
                                         cameraPositions: poseFree ? nil : framePoses.map { page.frame.toLocal($0.t) })
            moved = motion.pageMoved
            runLog.edgeLog.append(String(format: "burst check: shape change %.2f mm in time order, %.2f mm interleaved (ratio %.1f); shift %.1f mm in time order, %.1f mm interleaved; %@",
                                  motion.shapeChange * 1000, motion.control * 1000, motion.ratio,
                                  motion.rigidShift * 1000, motion.rigidControl * 1000, moved ? "flagged" : "not flagged"))
            if motion.phoneMoved {
                runLog.edgeLog.append(String(format: "the phone moved %.0f mm about its mean position: shape change as read %.2f mm, %.2f mm once the part that follows the camera is taken out (flagged above %.2f mm); shift flagged above %.1f mm",
                                      motion.cameraSpread * 1000, motion.shapeChangeAsRead * 1000, motion.shapeChange * 1000,
                                      motion.shapeFloor * 1000, motion.rigidFloor * 1000))
            }
            if moved {
                // The numbers behind the warning, for whoever looks into it.
                runLog.notes.append(String(format: "Burst check: the surface's shape differs by %.2f mm between the four quarters of the burst in time order, %.2f mm between quarters picked alternately (%.1f times; flagged above %.1f). Lining the readings up shifted a quarter by %.1f mm, alternate quarters by %.1f mm (flagged above %.1f mm and %.1f times).",
                                    motion.shapeChange * 1000, motion.control * 1000, motion.ratio, opt.motion.ratioThreshold,
                                    motion.rigidShift * 1000, motion.rigidControl * 1000,
                                    motion.rigidFloor * 1000, opt.motion.ratioThreshold))
            }
        }
        windowed: if moved, opt.motion.fallBackToWindow, n >= 12, let corr = corrections {
            // The burst is not one consistent view. Before settling for one reading, which is off
            // by a millimetre in patches, try the readings taken nearest the photo: a quarter of
            // the burst. Use them only if they agree among themselves.
            // Grow the window outward from the photo's reading while each reading's alignment
            // agrees with that reading's to a millimetre: a page that lifted or slid part-way
            // through shows as a jump there, and the window stops at it.
            let cap = max(6, n / 4)
            let at = { (i: Int) -> Vec3 in corr[i].matrix(pivot: pivot).transformPoint(pivot) }
            let home = at(refSlot)
            var lo = refSlot, hi = refSlot
            var openLo = true, openHi = true
            while hi - lo + 1 < cap && (openLo || openHi) {
                if openHi { if hi + 1 < n, (at(hi + 1) - home).length < 0.001 { hi += 1 } else { openHi = false } }
                if hi - lo + 1 >= cap { break }
                if openLo { if lo - 1 >= 0, (at(lo - 1) - home).length < 0.001 { lo -= 1 } else { openLo = false } }
            }
            let m = hi - lo + 1
            let idx = m >= 4 ? Array(lo...hi) : []
            guard !idx.isEmpty else { break windowed }
            let sub = idx.map { stackFrames[$0] }
            let subCorr = idx.map { corr[$0] }
            let subPoses = idx.map { framePoses[$0] }
            let again = checkPageMotion(frames: sub, corrections: subCorr, pivot: pivot, grid: grid,
                                        stack: opt.stack, smoothingRadius: opt.align.smoothingRadius,
                                        options: opt.motion,
                                        cameraPositions: poseFree ? nil : subPoses.map { page.frame.toLocal($0.t) })
            runLog.edgeLog.append(String(format: "burst check on the %d readings nearest the photo: shape change %.2f mm (ratio %.1f), shift %.1f mm; %@",
                                  m, again.shapeChange * 1000, again.ratio, again.rigidShift * 1000,
                                  again.pageMoved ? "flagged" : "not flagged"))
            if !again.pageMoved {
                let hfs = buildHeightField(frames: sub, grid: grid, options: opt.stack)
                let cs = hfs.points(minCount: max(1, m / 4))
                if let f = fitFoldModel(points: cs.points, weights: cs.weights, toward: toward, options: opt.fold) {
                    fit = f
                    cells = (cs.points, Optional(cs.weights))
                    refSlot -= lo
                    frames = idx.map { frames[$0] }
                    stackFrames = sub
                    corrections = subCorr
                    framePoses = subPoses
                    timestamps = idx.map { timestamps[$0] }
                    runLog.warnings.append("The depth readings disagree with each other: the page or the phone moved during the capture. Only the \(m) readings nearest the photo were used.")
                    n = m
                    moved = false
                }
            }
        }
        if fit != nil {
            // The window nearest the photo was used.
        } else if moved {
            // The burst is not one consistent view. Use the reading nearest the photo.
            runLog.warnings.append("The depth readings disagree with each other: the page or the phone moved during the capture. Only the reading nearest the photo was used.")
        } else {
            if let w = misfitWarning { runLog.warnings.append(w) }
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
    guard var fit = fit else { throw FlattenError.noFit }
    let l2w = page.frame.localToWorld
    let w2c = stillWorldToCamera(still: still, timestamps: timestamps, framePoses: framePoses,
                                 poseFree: borrowStillPose, corrections: corrections, pivot: pivot,
                                 pageFrame: page.frame)
    // Photos that can measure (`reliefWhenPhotosMeasure`): parallax relief, and with the
    // net the crease layer, run for this capture. Photos that cannot change nothing.
    var photosMeasure = false
    if options.reliefWhenPhotosMeasure, !parallaxOn, !borrowStillPose {
        let usable = extraStills.filter { $0.record.index != still.index && $0.record.pose != nil
            && $0.image.width == image.width && $0.image.height == image.height }.map(\.record)
        if photosCanMeasure(stills: [still] + usable, stillIndex: still.index, options: options.parallax) {
            parallaxOn = true
            photosMeasure = true
            runLog.edgeLog.append(String(format: "photos: %d other photos, the farthest %.0f mm away by tracking, may measure the paper's height: they are compared",
                                  usable.count, (usable.compactMap { $0.pose.map { ($0.t - (still.pose?.t ?? $0.t)).length } }.max() ?? 0) * 1000))
        }
    }
    // Fine relief from parallax between the photos: the depth points are moved to where
    // the print's shift between photos says the paper is, and the folds fitted again.
    var parallaxReport: ParallaxReport?
    var reliefField: ReliefField?
    // With the crease layer on and parallax itself off, the photos are still compared
    // where they can name heights, for the cusps' heights alone (CuspHeight.swift): the
    // depth points are then left where depth has them.
    let cuspHeightsOnly = !parallaxOn && options.sheetMesh && creaseOn && options.mesh.crease.layer
        && options.mesh.crease.heightsFromPhotos
    if parallaxOn || cuspHeightsOnly, !extraStills.isEmpty, !borrowStillPose {
        let t = now()
        runLog.stage("comparing the photos")
        let f = max(1, Int((Double(image.width) / Double(max(1, options.parallax.workWidth))).rounded()))
        var others: [ParallaxView] = []
        for e in extraStills where e.record.index != still.index && e.record.pose != nil
            && e.image.width == image.width && e.image.height == image.height {
            let ke = e.record.intrinsics(forWidth: e.image.width, height: e.image.height, pixelCenterOffset: opt.pixelCenterOffset)
            let we = stillWorldToCamera(still: e.record, timestamps: timestamps, framePoses: framePoses,
                                        poseFree: false, corrections: corrections, pivot: pivot, pageFrame: page.frame)
            others.append(ParallaxView(gray: GrayImage(e.image, factor: f), k: ke.binned(f), worldToCamera: we))
        }
        let world = cells.points.map { l2w.transformPoint($0) }
        var parallaxOptions = options.parallax
        parallaxOptions.enabled = parallaxOn
        if photosMeasure, parallaxOptions.maxLengthGain <= 0 { parallaxOptions.maxLengthGain = parallaxOptions.measuredLengthGain }
        if photosMeasure, parallaxOptions.maxStripStretch <= 0 { parallaxOptions.maxStripStretch = parallaxOptions.measuredStripStretch }
        if cuspHeightsOnly { parallaxOptions.minBaseline = max(parallaxOptions.minBaseline, parallaxOptions.witnessBaseline) }
        var made = parallaxRelief(reference: ParallaxView(gray: GrayImage(image, factor: f), k: k.binned(f), worldToCamera: w2c),
                                  others: others, points: world, options: parallaxOptions, pixelScale: Double(f),
                                  log: { runLog.edgeLog.append($0) })
        if photosMeasure {
            // Once placed, the photos must still name heights (two or more placed, the
            // farthest far enough away); if they do not, nothing of them is used.
            if made.report.used, let field = made.field, field.namesHeights {
                if options.sheetMesh { creaseOn = true }
            } else {
                made.field = nil
                if made.report.used { made.report.reason = "the photos, once placed, are too near each other to measure the paper's height" }
                made.report.used = false
                made.report.changeRmsMM = nil; made.report.changeMaxMM = nil
            }
        }
        if cuspHeightsOnly {
            // Only the patches are kept, for the cusps; the surface stays depth's.
            if var field = made.field, field.namesHeights {
                for q in field.grid.v.indices { field.grid.v[q] = 0 }
                reliefField = field
                made.report.reason = "the photos are kept for the height of creases only"
            } else if made.report.used {
                made.report.reason = "the photos are too near each other to name a crease's height"
            }
            made.report.used = false
            made.report.changeRmsMM = nil; made.report.changeMaxMM = nil
        }
        parallaxReport = made.report
        if !cuspHeightsOnly, let field = made.field {
            let movedPoints = world.map { page.frame.toLocal(field.corrected($0)) }
            var foldOptions = opt.fold
            foldOptions.penalty *= options.parallax.fitPenalty
            var refit = fitFoldModel(points: movedPoints, weights: cells.weights, toward: toward, options: foldOptions)
            if photosMeasure, let again = refit {
                // Paper does not stretch: the photos' relief may lengthen the unrolled sheet
                // by what it adds itself (`lengthGainPercent`), and no more. A refit whose
                // unrolled sheet grows or shrinks beyond that went astray, and is refused.
                // The unrolled points' spread along their own two main axes, which does not
                // turn with the fit's axes.
                func spans(_ m: FoldModel, _ pts: [Vec3]) -> (s: Double, t: Double) {
                    let f = pts.map { m.unfold($0) }
                    guard f.count >= 50 else { return (0, 0) }
                    let n = Double(f.count)
                    let ms = f.reduce(0) { $0 + $1.s } / n, mt = f.reduce(0) { $0 + $1.t } / n
                    var a = 0.0, b = 0.0, c = 0.0
                    for q in f { a += (q.s - ms) * (q.s - ms); b += (q.s - ms) * (q.t - mt); c += (q.t - mt) * (q.t - mt) }
                    a /= n; b /= n; c /= n
                    let mid = 0.5 * (a + c), r = (0.25 * (a - c) * (a - c) + b * b).squareRoot()
                    return ((mid + r).squareRoot(), max(0, mid - r).squareRoot())
                }
                let was = spans(fit.model, cells.points), now = spans(again.model, movedPoints)
                let grew = was.s > 0 && was.t > 0 ? (now.s / was.s - 1, now.t / was.t - 1) : (0, 0)
                var adds = made.report.lengthGainPercent?.max() ?? 0
                if parallaxOptions.maxLengthGain > 0 { adds = min(adds, parallaxOptions.maxLengthGain) }
                let allowed = adds / 100 + options.parallax.outlineSlack
                let said = String(format: "the unrolled sheet changes by %+.1f%% along its length and %+.1f%% across; the relief itself adds %.1f%%",
                                  grew.0 * 100, grew.1 * 100, adds)
                    + String(format: " (folds fitted to %.2f mm on depth, %.2f mm on the relief)", fit.residuals.rms * 1000, again.residuals.rms * 1000)
                // Relief only lengthens the surface; a refit that shrinks the sheet is the
                // fold fit going astray (on a folded sheet it narrowed the page 2%).
                if max(grew.0, grew.1) > allowed || min(grew.0, grew.1) < -options.parallax.shrinkSlack {
                    runLog.edgeLog.append("parallax: " + said + ": paper does not stretch, and the relief is refused")
                    refit = nil
                    made.report.reason = "the relief changed the page's size more than it lengthens the paper"
                } else {
                    runLog.edgeLog.append("parallax: " + said)
                }
            }
            if let again = refit {
                cells.points = movedPoints
                reliefField = field
                fit = again
            } else {
                parallaxReport?.used = false
                parallaxReport?.reason = made.report.reason ?? "no fold fit on the corrected surface"
                if options.sheetMesh, photosMeasure { creaseOn = false }
                made.report.used = false
            }
        }
        runLog.edgeLog.append("parallax: " + (made.report.used
            ? String(format: "used; %d photos, %d of %d patches, heights to %.2f mm, surface moved %.2f mm RMS, %.2f mm at most",
                     made.report.stills, made.report.kept, made.report.features, made.report.heightSigmaMM ?? 0,
                     made.report.changeRmsMM ?? 0, made.report.changeMaxMM ?? 0)
            : "not used: \(made.report.reason ?? "")"))
        runLog.timings.parallax = ((now() - t) * 1000).rounded() / 1000
    }
    if let st = fit.smooth {
        runLog.edgeLog.append(String(format: "profile: smooth curve %.2f mm against %.2f mm for %d flat panel%@ (score %.0f against %.0f; %.1f free parameters, waves down to %.0f mm, %d crease%@ kept sharp): %@",
                              st.weightedRMS * 1000, st.panelsWeightedRMS * 1000, st.panels,
                              st.panels == 1 ? "" : "s", st.score, st.panelsScore, st.freedom,
                              st.wavelength * 1000, st.kinks, st.kinks == 1 ? "" : "s",
                              st.used ? String(format: "curve used, bulge %.1f mm", fit.model.bulge * 1000) : "panels kept"))
    }
    if ProcessInfo.processInfo.environment["FLATSCAN_EDGE_VERBOSE"] != nil {
        let m = fit.model
        var bins: [Int: [Double]] = [:]
        for p in cells.points {
            let q = p - m.origin
            bins[Int((q.dot(m.profileAxis) / 0.005).rounded(.down)), default: []].append(q.dot(m.normalAxis))
        }
        let line = bins.keys.sorted().map { k -> String in
            let v = bins[k]!.sorted()
            return String(format: "%d:%.1f", k * 5, v[v.count / 2] * 1000)
        }.joined(separator: " ")
        runLog.edgeLog.append("DBG profile mm (across folds : height): " + line)
        // The same every 2 mm (about a depth pixel), with the model's height beside it.
        var fine: [Int: [Double]] = [:]
        for p in cells.points {
            let q = p - m.origin
            fine[Int((q.dot(m.profileAxis) / 0.002).rounded(.down)), default: []].append(q.dot(m.normalAxis))
        }
        func modelHeight(_ a: Double) -> Double {
            var k = 0
            while k < m.alphas.count - 2 && a >= m.alphas[k + 1] { k += 1 }
            let f = (a - m.alphas[k]) / (m.alphas[k + 1] - m.alphas[k])
            return m.betas[k] + f * (m.betas[k + 1] - m.betas[k])
        }
        runLog.edgeLog.append("DBG profile fine mm (across : height : model): " + fine.keys.sorted().map { k -> String in
            let v = fine[k]!.sorted()
            return String(format: "%d:%.2f:%.2f", k * 2 + 1, v[v.count / 2] * 1000, modelHeight(Double(k) * 0.002 + 0.001) * 1000)
        }.joined(separator: " "))
        runLog.edgeLog.append("DBG model creases at mm: " + m.creaseVertices.map { String(format: "%.0f", m.alphas[$0] * 1000) }.joined(separator: " "))
        runLog.edgeLog.append("DBG model knots: " + zip(m.alphas, m.betas).map { String(format: "%.0f:%.1f", $0 * 1000, $1 * 1000) }.joined(separator: " "))
    }
    let mode: FlattenPoseMode = n == 1 ? .singleFrame : (poseFree ? .poseFree : .tracked)
    if mode == .poseFree && !selection.poseImplausible {
        runLog.notes.append("This capture has no motion tracking: the depth readings were lined up by their own shape.")
    }
    for c in fit.fallOff {
        runLog.edgeLog.append(String(format: "fold fit: the depth at one end of the sheet falls away from a lifted edge (it read as a panel %.0f mm wide folded %.0f° down); it is left out and the panel before it carries on to the sheet's end", c.width * 1000, c.angleDeg))
    }
    let model = fit.model.transformed(by: l2w)
    if borrowStillPose {
        let dt = abs(timestamps[nearestIndex(in: timestamps, to: still.timestamp)] - still.timestamp)
        // In an AVFoundation capture each photo comes with its own depth map: same
        // camera position, nothing assumed.
        if dt > 0.001 {
            runLog.warnings.append(String(format: "The photo was placed as if taken from the same spot as the depth reading nearest in time (%.0f ms apart), because there is no trusted motion tracking to say otherwise. If the phone moved in between, folds are drawn in the wrong place.",
                                   dt * 1000))
        }
    }
    // The page in the unfolded sheet: each side found again where it is straight.
    var flatPage: FlatPage?
    var pageConfidence: Double?
    if let cp = coarsePage {
        let t = now()
        let fp = refinePageInFlat(coarse: cp, eye: w2c.inverseRigid.t, model: model, still: image, intrinsics: k,
                                  worldToCamera: w2c, wideSearch: options.edges.wideSideSearch, log: &runLog.edgeLog)
        flatPage = fp
        edgeTime += now() - t
        runLog.edgeLog.append(String(format: "outline unfolded: %.0f × %.0f mm, corners off square by %.2f°, opposite sides differ by %.2f%%",
                              fp.lengthAlongS * 1000, fp.lengthAlongT * 1000, fp.worstAngleDeg, fp.sideMismatch * 100))
        // An outline that is not a rectangle once unfolded is doubtful: either a side is
        // wrong or the surface is.
        var conf = cp.confidence
        let off = options.edges.without
        if (fp.worstAngleDeg > 3.5 || fp.sideMismatch > 0.04), !off.contains("check-rectangle") {
            conf *= 0.8
            runLog.warnings.append(String(format: "The page outline is not a clean rectangle once unfolded (corners off square by up to %.0f°). An edge may be wrong.",
                                   fp.worstAngleDeg))
        }
        // Depth inside the outline that the folded sheet does not explain: the outline
        // probably takes in something beside the page, at another height.
        if fit.residuals.rms > 0.004, !off.contains("check-one-sheet") {
            conf *= 0.4
            runLog.warnings.append(String(format: "The surface inside the outline is not one folded sheet (fit error %.0f mm). The outline may take in more than the page.",
                                   fit.residuals.rms * 1000))
        }
        // The page going on beyond a side: that side is a line on the page, not its edge.
        let refRec = kept[ref].rec
        let reading = DepthReading(depth: kept[ref].depth, width: refRec.depthWidth, height: refRec.depthHeight,
                                   intrinsics: refRec.depthIntrinsics(pixelCenterOffset: opt.pixelCenterOffset),
                                   cameraToWorld: poseFree ? Mat4.identity : (refRec.pose ?? .identity),
                                   band: options.edges.reliefBand)
        let t2 = now()
        if !off.contains("check-runs-past"),
           sideThePageRunsPast(page: fp, model: model, depth: reading, still: image, intrinsics: k,
                               worldToCamera: w2c, log: &runLog.edgeLog) != nil {
            conf *= 0.4
            runLog.warnings.append("The page seems to go on beyond the outline found. The outline may have stopped at a line printed on the page.")
        }
        edgeTime += now() - t2
        pageConfidence = (conf * 100).rounded() / 100
        if conf < options.edges.minConfidence {
            // Not sure enough to crop to it: the driver starts again on the whole depth region.
            let spent = now() - start
            var again = options
            again.parallax.enabled = parallaxOn
            again.mesh.crease.enabled = creaseOn
            again.edgeSearchFailed = true
            return .outlineDidNotHold(restart: again, edgeDebug: edgeDebug, edgeLog: runLog.edgeLog, confidence: conf, spent: spent)
        }
    }
    let plane = options.makePlain
        ? singlePlaneModel(points: cells.points, weights: cells.weights, like: fit.model, toward: toward) : nil
    runLog.timings.fit = runLog.lap()

    // MARK: the fine net
    var sheet: SheetMeshFit?
    if options.sheetMesh, let fp = flatPage {
        runLog.stage("settling the sheet")
        let slot = min(refSlot, framePoses.count - 1)
        var toWorld = framePoses[slot]
        if let corr = corrections, slot < corr.count {
            toWorld = l2w * corr[slot].matrix(pivot: pivot) * l2w.inverseRigid * toWorld
        }
        let refRec = kept[ref].rec
        let reading = DepthReading(depth: kept[ref].depth, width: refRec.depthWidth, height: refRec.depthHeight,
                                   intrinsics: refRec.depthIntrinsics(pixelCenterOffset: opt.pixelCenterOffset),
                                   cameraToWorld: toWorld, band: options.edges.reliefBand)
        let singleReading = n <= 1 || options.mesh.singleReading
        var meshOptions = options.mesh
        meshOptions.crease.enabled = creaseOn
        meshOptions.singleReading = singleReading
        sheet = fitSheetMesh(model: model, page: fp, points: cells.points.map { l2w.transformPoint($0) },
                             weights: cells.weights, reading: reading, still: image, intrinsics: k,
                             worldToCamera: w2c, shrink: options.edges.shrink, fallOff: fit.fallOff, relief: reliefField, options: meshOptions)
        if let m = sheet {
            flatPage = m.page
            runLog.edgeLog.append(contentsOf: m.log)
        }
        runLog.timings.mesh = ((runLog.lap()) * 1000).rounded() / 1000
    }

    // MARK: flatten
    runLog.stage("flattening the photo")
    var dpi = options.dpi
    // With the page found the picture is the page and a little more, turned so its sides
    // run along the picture's. Otherwise it is the fitted region and a wider margin.
    var shown = flatPage?.bounds ?? fit.bounds
    let margin = flatPage != nil ? options.edges.cropMargin : options.margin
    // With the page found the picture is first made with some table round it, in which
    // the paper's edge is looked for; it is cropped afterwards (Trim.swift).
    let workMargin = flatPage != nil ? max(margin, options.trim.workMargin) : margin
    // Paper bows out past its straight outline only where the sheet is curled or folded.
    // On a sheet found lying flat (one panel, bulging under 5 mm), something darker past the outline is not the page in
    // shadow (see `overhangEndsAtADarkerStep`); on a bent one it may be.
    let darkerStepEnds = options.trim.overhangEndsAtADarkerStep
        && !(model.panelCount > 1 || (model.isCurved && abs(model.bulge) >= 0.005))
    var trimOptions = options.trim
    trimOptions.overhangEndsAtADarkerStep = darkerStepEnds
    var turn = flatPage?.rotation ?? 0
    if flatPage == nil {
        // No page outline: the fitted region's own axes follow its creases, which may lie
        // any way round (and mean nothing when the region takes in the desk). Keep the
        // picture the way the photo is: turn it so that the photo's horizontal, laid on
        // the sheet, runs along the picture's rows or columns, whichever is nearer.
        let sc = 0.5 * (fit.bounds.sMin + fit.bounds.sMax), tc = 0.5 * (fit.bounds.tMin + fit.bounds.tMax)
        let c2w = w2c.inverseRigid
        func onSheet(_ u: Double, _ v: Double) -> (s: Double, t: Double)? {
            model.intersect(rayOrigin: c2w.t, direction: c2w.r * k.ray(u: u, v: v)).map { ($0.s, $0.t) }
        }
        let d = Double(image.width) / 20
        if let p0 = k.project(w2c.transformPoint(model.surfacePoint(s: sc, t: tc))),
           let a = onSheet(p0.x - d, p0.y), let b = onSheet(p0.x + d, p0.y) {
            var angle = atan2(b.t - a.t, b.s - a.s)
            angle -= (angle / (Double.pi / 2)).rounded() * (Double.pi / 2)
            if abs(angle) > 0.002 {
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
        dpi = max(10, dpi)
        layout = makeFlattenLayout(model: model, bounds: shown, dpi: dpi, margin: workMargin,
                                   intrinsics: k, worldToCamera: w2c, rotation: turn)
        runLog.notes.append(String(format: "The region is large (%.0f × %.0f cm), so the picture was made at %.0f DPI instead of %.0f.",
                            shown.length * 100, shown.width * 100, dpi, options.dpi))
    }
    var flattened = sheet.map {
        flattenImageInBands(mesh: $0.mesh, layout: layout, still: image, intrinsics: k, worldToCamera: w2c, background: options.background)
    } ?? flattenImage(model: model, layout: layout, still: image, intrinsics: k, worldToCamera: w2c,
                      background: options.background)
    // A curled-up corner or a lifted edge can bow out past the outline further than the
    // table shown round it. Where the paper is still paper at the picture's end, the
    // picture is made again with more room on that side (Trim.swift follows it there).
    if let fp = flatPage, options.trim.followOverhang {
        let q = fp.corners.map { c -> Vec2 in let p = layout.pixel(s: c.x, t: c.y); return Vec2(p.x, p.y) }
        if let probe = findPageTrim(flattened, page: q, pixelsPerMeter: layout.pixelsPerMeter, options: trimOptions) {
            let cr = cos(turn), sr = sin(turn)
            let turned = fp.corners.map { Vec2($0.x * cr + $0.y * sr, -$0.x * sr + $0.y * cr) }
            let mid = Vec2(turned.reduce(0) { $0 + $1.x } / 4, turned.reduce(0) { $0 + $1.y } / 4)
            var wider = shown
            var sidesCut = 0
            let more = options.trim.overhangReach
            for (i, side) in probe.sides.enumerated() where side.overhangCut >= 5 {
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
                flattened = sheet.map {
                    flattenImageInBands(mesh: $0.mesh, layout: layout, still: image, intrinsics: k, worldToCamera: w2c, background: options.background)
                } ?? flattenImage(model: model, layout: layout, still: image, intrinsics: k, worldToCamera: w2c,
                                  background: options.background)
                runLog.edgeLog.append("trim: the paper runs past the picture on \(sidesCut) side\(sidesCut == 1 ? "" : "s") (a curled or lifted edge); the picture was made again with \(Int(more * 1000)) mm more room there")
            }
        }
    }
    var scaledToPaper: [Double]?, squared: [Double]?
    var linePolish: LinePolishReport?
    // The ink map of the picture as the polish left it; the wrinkle check reads the same
    // picture (nothing changes it in between) and need not find it again.
    var polishInk: FoundInk?
    var edgeStraighten: EdgeStraightenReport?
    if let fp = flatPage {
        let across = layout.sAlongX ? fp.lengthAlongS : fp.lengthAlongT
        let down = layout.sAlongX ? fp.lengthAlongT : fp.lengthAlongS
        let paper = options.scaleToPaper
            ? ((sheet != nil ? options.mesh.paper : nil) ?? paperSizeByShape(across, down).map { (short: $0.short, long: $0.long) }) : nil
        let done = finishPagePicture(&flattened, layout: &layout, corners: fp.corners,
                                     creaseS: (1..<max(1, model.panelCount)).map { model.arc[$0] },
                                     follow: options.followPaperEdge, trimOptions: trimOptions,
                                     whiteOutside: options.edges.whiteOutside,
                                     shading: options.evenShading ? options.shading : nil, paper: paper,
                                     square: options.squarePage,
                                     straighten: options.straightenEdges ? options.edgeStraighten : nil,
                                     background: options.background,
                                     snapMost: paperSnapAllowance(
                                        reliefRms: plane?.rms ?? singlePlaneModel(points: cells.points, weights: cells.weights, like: fit.model, toward: toward)?.rms ?? 0,
                                        cusps: (sheet?.summary.creases ?? []).contains { $0.applied && $0.depthAtMM < 0 }))
        edgeStraighten = done.straightened
        if let r = done.straightened {
            runLog.edgeLog.append(r.applied
                ? String(format: "sides straightened: %d of 4, wander %.2f mm to %.2f mm, largest shift %.2f mm; outline %.2f mm to %.2f mm; %d stations held by table", r.sides, r.wanderMM, r.leftMM, r.peakMoveMM, r.outlineMM, r.outlineLeftMM, r.heldStations)
                : "sides not straightened: \(r.why)")
        }
        if let r = done.shading {
            runLog.edgeLog.append("light evened over \(r.panels) panels (creases moved to a jump in brightness: \(r.creasesMoved), added at one: \(r.creasesAdded)); paper was at \(r.paperLevels)")
        }
        runLog.edgeLog.append(contentsOf: done.notes)
        runLog.edgeLog.append("trim: the paper's edge was seen at \(done.edgeStations) of \(done.stations) stations along the sides")
        if done.overhangSides > 0 {
            runLog.edgeLog.append(String(format: "trim: paper runs past the outline on %d side%@, %.1f mm at most; it is kept", done.overhangSides, done.overhangSides == 1 ? "" : "s", done.overhangMost * 1000))
            runLog.notes.append(String(format: "The paper bows out past its straight outline (a curled or lifted edge), by up to %.0f mm. That part is kept, so the picture is a little larger than the page.", done.overhangMost * 1000))
        }
        if let f = done.scale {
            scaledToPaper = [(f.x * 1e4).rounded() / 1e4, (f.y * 1e4).rounded() / 1e4]
            runLog.edgeLog.append(String(format: "picture stretched to the paper's size: %.3f across, %.3f down", f.x, f.y))
        }
        if let q = done.squared {
            squared = [(q.angle * 100).rounded() / 100, (q.sides * 100).rounded() / 100]
            runLog.edgeLog.append(String(format: "page squared: its corners were up to %.1f° off, opposite sides up to %.1f%% apart", q.angle, q.sides))
        }
        // The net held the print's lines straight itself; the polish still looks, and
        // changes nothing unless the lines come out measurably straighter.
        if options.polishLines, !(sheet != nil && options.mesh.lines && !options.mesh.polishAfter) {
            let t0 = now()
            let scale = 1000 / (layout.pixelsPerMeter * (layout.xScale + layout.yScale) / 2)
            // Each sharp crease as two points on it in the picture.
            let mid = fp.corners.reduce(0) { $0 + $1.y } / Double(max(1, fp.corners.count))
            let creases = model.creaseVertices.map { v -> (Vec2, Vec2) in
                let a = layout.pixel(s: model.vertexArc[v], t: mid - 0.05), b = layout.pixel(s: model.vertexArc[v], t: mid + 0.05)
                return (Vec2(a.x, a.y), Vec2(b.x, b.y))
            }
            let (report, ink) = polishLinesKeepingInk(&flattened, mmPerPixel: scale, creases: creases, options: options.linePolish)
            linePolish = report
            polishInk = ink
            for p in report.passes {
                let which = p.linesRunAlongX ? "across the picture" : "down the picture"
                runLog.edgeLog.append(p.applied
                    ? String(format: "print straightened by its own lines (%d lines %@): bend %.2f mm to %.2f mm, largest shift %.2f mm", p.linesUsed, which, p.bendBefore, p.bendAfter, p.peakShiftMM)
                    : "print not straightened by lines \(which): \(p.why)")
            }
            runLog.edgeLog.append(String(format: "straightening by the print took %.2f s", now() - t0))
        }
    }
    runLog.timings.flatten = runLog.lap()

    // MARK: plain
    var plainImage: RGB8Image?
    var plainLayout: FlattenLayout?
    var plainModel: FoldModel?
    if let p = plane {
        runLog.stage("making the plain version")
        let pm = p.model.transformed(by: l2w)
        let b = FlatBounds(sMin: shown.sMin - margin, sMax: shown.sMax + margin,
                           tMin: shown.tMin - margin, tMax: shown.tMax + margin)
        let same = sameViewBounds(of: b, rotation: turn, on: model, onto: pm, cameraToWorld: w2c.inverseRigid)
        let pl = makeFlattenLayout(model: pm, bounds: same.bounds, dpi: dpi, margin: 0, intrinsics: k,
                                   worldToCamera: w2c, rotation: same.rotation)
        plainImage = flattenImage(model: pm, layout: pl, still: image, intrinsics: k, worldToCamera: w2c,
                                  background: options.background)
        plainLayout = pl
        plainModel = pm
    }
    runLog.timings.plain = runLog.lap()
    runLog.timings.total = now() - start

    // MARK: the page, for the summary
    var pageWidthMM: Double?, pageHeightMM: Double?, paperSize: String?
    var paperShape: String?, paperShapeMM: [Double]?
    var pageCorners: [[Double]]?, pageOutline: [[Double]]?
    if let fp = flatPage {
        let across = layout.sAlongX ? fp.lengthAlongS : fp.lengthAlongT
        let down = layout.sAlongX ? fp.lengthAlongT : fp.lengthAlongS
        pageWidthMM = (across * 1e4).rounded() / 10
        pageHeightMM = (down * 1e4).rounded() / 10
        paperSize = nearestPaperSize(across, down, tolerance: options.edges.paperSizeTolerance)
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
        func inPhoto(_ p: Vec2) -> [Double]? {
            let on = sheet?.mesh.point(s: p.x, t: p.y) ?? model.surfacePoint(s: p.x, t: p.y)
            guard let uv = k.project(w2c.transformPoint(on)) else { return nil }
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
    }
    if pageLookedFor { runLog.timings.edges = edgeTime }

    if sheet != nil {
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
    summary.linePolish = linePolish
    summary.edgeStraighten = edgeStraighten
    summary.parallax = parallaxReport
    // How the page was captured, for the verdict (ScanQuality.swift).
    var quality = CaptureQualityReport()
    quality.photoEdgeWidthPixels = still.sharpness?.edgeWidthPixels
    quality.photoMotionBlurPixels = still.motion?.blurPixels
    if let corners = pageCorners {
        quality.cornersOffPhoto = cornersOffPhoto(corners, photoWidth: image.width, photoHeight: image.height)
        quality.blownShare = blownShare(of: image, corners: corners).map { ($0 * 1000).rounded() / 1000 }
        quality.glareSpotShare = glareSpot(of: image, corners: corners).map { ($0 * 1000).rounded() / 1000 }
    }
    summary.capture = quality
    if options.reportWrinkles {
        summary.wrinkles = wrinkleSignal(flattened, mmPerPixel: 1000 / layout.pixelsPerMeter,
                                         background: options.background, ink: polishInk, options: options.wrinkles)
        if summary.pageFound == false { summary.wrinkles?.likely = false }
    }
    return .done(FlattenResult(flattened: flattened, layout: layout, plain: plainImage, plainLayout: plainLayout,
                               summary: summary, model: model, plainModel: plainModel, worldToCamera: w2c,
                               edgeDebug: edgeDebug, edgeLog: runLog.edgeLog, mesh: sheet?.mesh, relief: reliefField))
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
/// pictures then show the same part of the photo. `bounds` is in coordinates turned by
/// `rotation` (see `FlattenLayout.rotation`); the result comes with the turn that keeps
/// the plane's picture the same way round.
func sameViewBounds(of bounds: FlatBounds, rotation: Double = 0, on model: FoldModel, onto plane: FoldModel,
                    cameraToWorld: Mat4) -> (bounds: FlatBounds, rotation: Double) {
    let eye = cameraToWorld.t
    let c = cos(rotation), sn = sin(rotation)
    /// Turned coordinates on the model → plain coordinates on the plane.
    func onPlane(_ s: Double, _ t: Double) -> (s: Double, t: Double) {
        let p = model.surfacePoint(s: s * c - t * sn, t: s * sn + t * c)
        if let hit = plane.intersect(rayOrigin: eye, direction: p - eye) { return (hit.s, hit.t) }
        let u = plane.unfold(p)
        return (u.s, u.t)
    }
    // The plane's turn: where the model's turned s axis points once on the plane.
    var turn = 0.0
    if rotation != 0 {
        let sc = 0.5 * (bounds.sMin + bounds.sMax), tc = 0.5 * (bounds.tMin + bounds.tMax)
        let a = onPlane(sc - 0.02, tc), b = onPlane(sc + 0.02, tc)
        turn = atan2(b.t - a.t, b.s - a.s)
    }
    let pc = cos(turn), ps = sin(turn)
    var sMin = Double.infinity, sMax = -Double.infinity, tMin = Double.infinity, tMax = -Double.infinity
    let steps = 24
    func add(_ s: Double, _ t: Double) {
        let f = onPlane(s, t)
        let fs = f.s * pc + f.t * ps, ft = -f.s * ps + f.t * pc
        sMin = min(sMin, fs); sMax = max(sMax, fs); tMin = min(tMin, ft); tMax = max(tMax, ft)
    }
    for i in 0...steps {
        let u = Double(i) / Double(steps)
        let s = bounds.sMin + u * bounds.length, t = bounds.tMin + u * bounds.width
        add(s, bounds.tMin); add(s, bounds.tMax); add(bounds.sMin, t); add(bounds.sMax, t)
    }
    return (FlatBounds(sMin: sMin, sMax: sMax, tMin: tMin, tMax: tMax), turn)
}

/// How far each side of the measured page may be from a paper's and the picture still be
/// stretched to that paper (the `most` of `paperSnap`).
///
/// Two things make a whole page read large, the same both ways. Depth's own scale: 2.5 to
/// 3.1% on sheets lying flat. And height the net does not have: paper that stands a height
/// h nearer the camera than the net is laid out h / d too large, d being the camera's
/// distance, whichever side it is on. Measured against the print on folded and crumpled
/// sheets, the net is 2 to 5 mm out at lifted ends and corners, which at 29 cm is 1 to 2%
/// and puts the outline 2 to 5 mm past the paper on each lifted side.
///
/// So a sheet that lies flat (within `flat` of one plane, RMS, meters) is given 4%, and one
/// that does not 5%. Creases laid over the net as cusps hold paper the net did not, which
/// also reads as a larger page: 5% as well, and no more for both. `paperSnap` still asks
/// that the two sides agree, and holds half sheets closer whatever is given here.
func paperSnapAllowance(reliefRms: Double, cusps: Bool, flat: Double = 0.003) -> Double {
    cusps || reliefRms >= flat ? 0.05 : 0.04
}

/// The common paper size a measured page is shaped like, if exactly one fits: long side
/// over short side within `ratioTolerance` of the paper's, and each side within
/// `sizeTolerance` of it. Sides in meters, either order.
public func paperSizeByShape(_ a: Double, _ b: Double, ratioTolerance: Double = 0.05,
                             sizeTolerance: Double = 0.08) -> (name: String, short: Double, long: Double)? {
    let s = min(a, b), l = max(a, b)
    guard s > 0 else { return nil }
    let fits = standardPaperSizes.filter { p in
        abs((l / s) / (p.long / p.short) - 1) <= ratioTolerance
            && abs(s / p.short - 1) <= sizeTolerance && abs(l / p.long - 1) <= sizeTolerance
    }
    guard fits.count == 1, let p = fits.first else { return nil }
    return (p.name, p.short, p.long)
}

/// Paints every pixel outside a convex four-sided outline (pixel coordinates, either
/// winding) white. Pixels within half a pixel of a side are left alone.
func paintOutside(_ image: inout RGB8Image, polygon: [Vec2]) {
    guard polygon.count == 4 else { return }
    var area = 0.0
    for i in 0..<4 {
        let a = polygon[i], b = polygon[(i + 1) % 4]
        area += a.x * b.y - b.x * a.y
    }
    guard abs(area) > 1 else { return }
    let sign = area > 0 ? 1.0 : -1.0
    // Each side as a·x + b·y + c, positive inside, in pixels.
    var sides: [(a: Double, b: Double, c: Double)] = []
    for i in 0..<4 {
        let p = polygon[i], q = polygon[(i + 1) % 4]
        let dx = q.x - p.x, dy = q.y - p.y
        let len = (dx * dx + dy * dy).squareRoot()
        guard len > 0 else { return }
        let a = -dy / len * sign, b = dx / len * sign
        sides.append((a, b, -(a * p.x + b * p.y)))
    }
    for y in 0..<image.height {
        let py = Double(y)
        for x in 0..<image.width {
            let px = Double(x)
            var outside = false
            for s in sides where s.a * px + s.b * py + s.c < -0.5 { outside = true; break }
            if outside {
                let i = (y * image.width + x) * 3
                image.pixels[i] = 255; image.pixels[i + 1] = 255; image.pixels[i + 2] = 255
            }
        }
    }
}

/// How a scan turned out, for someone deciding whether to move on to the next page.
public enum ScanVerdict: String, Codable {
    /// The page was found and nothing looks wrong. Move on.
    case good
    /// Usable, but something is doubtful. Worth a look before moving on.
    case check
    /// The page was not captured well enough to flatten. Scan it again.
    case retake
}

extension FlattenSummary {
    /// The verdict and its reason in a few words. Made from numbers the first quick
    /// pass already has, so it can be shown at once; finer work can follow later.
    public var verdict: (grade: ScanVerdict, reason: String) {
        if let d = medianPageDistanceM, d < 0.25 {
            return (.retake, String(format: "too close (%.0f in); hold the phone 12–16 in away", d / 0.0254))
        }
        if pageFound == false { return (.retake, "the page's edges were not found") }
        // How it was shot (ScanQuality.swift): a blurred photo or a page that runs off
        // the photo cannot be mended by flattening, so they come before its own doubts.
        let concerns = captureConcerns
        if let worst = concerns.first, worst.grade == .retake { return (.retake, worst.reason) }
        if frameCount > 1, framesUsed == 1 { return (.check, "the phone or the page moved, so one depth reading was used") }
        if let c = pageConfidence, c < 0.7 { return (.check, "the page's outline is doubtful") }
        // Advisory concerns are told among the warnings only.
        if let first = concerns.first(where: { !$0.advisory }) { return (first.grade, first.reason) }
        if let first = warnings.first {
            let short = first.split(separator: ".").first.map(String.init) ?? first
            return (.check, short.prefix(1).lowercased() + short.dropFirst())
        }
        return (.good, pageFound == true ? "page found and flattened" : "flattened")
    }
}
