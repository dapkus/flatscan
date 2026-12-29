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
    /// The capture's photos were all left out when it was read (see
    /// `CaptureManifest.skippedStills`).
    case photoNotSaved
    case noFrames
    case noPage(String)
    case noFit
    /// The outline given with the options cannot be used (GivenOutline.swift).
    case badOutline(GivenOutline.Problem)

    public var description: String {
        switch self {
        case .noStill(let i): return "the capture has no photo number \(i)"
        case .photoNotSaved: return CaptureManifest.photoNotSavedMessage
        case .noFrames: return "the capture has no depth readings"
        case .noPage(let s): return "could not find the page in the depth data: \(s)"
        case .noFit: return "could not fit a surface to the page"
        case .badOutline(let p): return "the outline given cannot be used: \(p.sentence)"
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
    // MARK: Choices: what the person asked for (9)
    /// Output resolution, pixels per inch of paper.
    public var dpi = 150.0
    /// The DPI is lowered when the output would have more pixels than this (a region
    /// that takes in the whole desk can be very large).
    public var maxOutputPixels = 6_000_000
    /// Also make the single-plane picture.
    public var makePlain = true
    /// Even out the light on the flattened picture, panel by panel, so that bare paper
    /// is one white all over (see Shading.swift). Only when the page's edges were found.
    public var evenShading = false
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
    /// Straighten what wobble is left in the flattened picture by the print's own long
    /// lines (see LinePolish.swift). Only when the page's edges were found; the picture
    /// is left alone unless its lines come out measurably straighter.
    public var polishLines = true
    /// The page's four corners as the person marked them: pixels of the stored photo
    /// (sensor orientation), in order round the page, either way. The page search is then
    /// not run and this outline is used as it is; `flatten.json` says so
    /// (`outlineSource`). Nil: the page is looked for.
    public var givenOutline: [Vec2]? = nil
    // MARK: Switches: an on/off for a rule (2)
    /// Look for the page's edges in the photo, fit the folds to the page only and crop
    /// the pictures to it. When no outline is found with confidence the whole depth
    /// region is used, as without this, and a warning says so. A rectangle given in
    /// `analysis.roi` turns edge finding off: the rectangle is taken as the page.
    public var findEdges = true
    /// After the folds are fitted, settle a fine net on the depth points and flatten
    /// through that instead (see SheetMesh.swift). Only when the page's edges were found.
    /// Off in the package; the app turns it on.
    public var sheetMesh = false
    /// Set on the second pass, after an outline was found and then did not hold up: the
    /// whole depth region is used and the warning says the edges were not found.
    var edgeSearchFailed = false
    // MARK: Nested settings of the stages (not choices) (7)
    public var edges = PageEdgeOptions()
    public var trim = TrimOptions()
    public var edgeStraighten = EdgeStraightenOptions()
    public var shading = ShadingOptions()
    public var mesh = SheetMeshOptions()
    /// Fine relief from parallax between the capture's photos (ParallaxRelief.swift). It
    /// needs the other photos handed to `flattenCapture` as `extraStills`. Off by default.
    public var parallax = ParallaxOptions()
    /// Settings of the shared steps. `computeCurve` is ignored: the lean path never
    /// computes the stacking curve.
    public var analysis = AnalysisOptions()
    // MARK: To remove or justify (2)
    /// Colour of output pixels the photo does not cover. Grey, so that it is not taken
    /// for paper.
    public var background: (UInt8, UInt8, UInt8) = (112, 112, 112)
    /// Also return the picture the edges were looked for in, with the line candidates
    /// and the outline drawn on it (`FlattenResult.edgeDebug`).
    public var wantEdgeDebug = false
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
}

/// Settled numbers beside `FlattenOptions`: no caller sets them.
enum FlattenLimits {
    // MARK: Choices: what the person asked for
    /// Paper shown beyond the fitted region on every side, meters. The fit leaves out
    /// the outer 6 mm of the region, so some margin is needed to show all of it.
    static let margin = 0.012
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
    /// What the light evening did to the flattened picture: its panels and creases, how
    /// much each panel's paper was scaled, and where it withdrew itself (Shading.swift,
    /// ShadingCheck.swift). Nil when it was not asked for, and in files written before
    /// this existed.
    public var tone: ToneReport? = nil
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

    // What the stages recorded (docs/STAGES.md, section 2). New keys; nothing above reads
    // them, and files written before they existed still decode.
    /// The cuts that lowered the page outline's confidence once the page was unfolded, in
    /// the order they were asked. Empty when the outline was judged and none applied; nil
    /// when there was no outline to judge.
    public var confidenceCuts: [ConfidenceCut]? = nil
    /// The outline's number by the one score of the page search (OutlineJudge.swift), and
    /// its margin: the score less that of the best candidate that is a different outline.
    /// A thin margin means another outline was nearly as good; a negative one, that the
    /// one score would have taken another. Nil when no outline was found.
    public var outlineScore: Double? = nil
    public var outlineMargin: Double? = nil
    /// True when the outline is the judge's own first choice, taken in place of the search rules'; false when
    /// it is the rules' outline, or the two chose the same one. Nil when no outline was found, and in files
    /// written before 0.40.
    public var outlineJudgeChose: Bool? = nil
    /// How much page the outline leaves beyond one of its sides, as where it stops at the gutter of a book: the share of the
    /// outline, laid over again beyond that side, that is the page's own paper (`OutlineScene.pageBeyondASide`). Nil when no
    /// outline was found or it was given by hand, and in files written before 0.52.
    public var pageBeyond: Double? = nil
    /// The folds the depth fit found, along the sheet's axis (the same ones `creases` counts
    /// from the page's edge), each with the name of what found it.
    public var folds: [SheetFold]? = nil
    /// How much of the finished picture the trim painted where the page falls short of a
    /// straight side (PageEvidence.swift). Nil when the page was not found, and in files
    /// written before this existed.
    public var edgePaint: EdgePaintReport? = nil
    /// "given" when the outline was the person's own (`FlattenOptions.givenOutline`). Nil
    /// when the page was looked for.
    public var outlineSource: String? = nil
    /// What the whole job cost on the phone, which the app adds when it is done (PowerLog.swift). `timings` has the
    /// stages. Nil off the phone, and in files written before 0.54.
    public var job: FlattenJobCost? = nil
    /// What the picture is when the page's edges were not found: "plain", the photo
    /// straightened as a whole; "photo", the photo as it was taken. Nil otherwise.
    public var noPagePicture: String? = nil
    /// Set when the picture is an open book's spread and was cut in two at its gutter (Spread.swift):
    /// where the gutter is and what it was known by. Nil for every other picture, and in files written
    /// before this existed.
    public var spread: SpreadReport? = nil
    /// How much of a spread's pages lies at the edge of a cast shadow (CastShadow.swift). Nil for every other
    /// picture, and in files written before this existed.
    public var castShadow: CastShadowReport? = nil
    /// What the tone of the finished picture's paper says (PaperTone.swift). Nil when the page was not found, and in files
    /// written before this existed.
    public var paperTone: PaperToneReport? = nil
    /// The photo's own resolution on the page, in its pixels to the inch of paper: focal length
    /// over the page's median distance. The picture is drawn at `dpi`, which is its scale (pixels to
    /// the inch of paper, so its size on paper is right); drawn finer than the photo, it holds no more
    /// detail than the photo gave. Nil where the distance is not known, and in files written before
    /// this existed.
    public var photoDPI: Double? = nil
    /// The resolution the picture really holds: its scale, or the photo's where that is less.
    /// Nil where the photo's is not known.
    public var realDPI: Double? { photoDPI.map { min(dpi, $0) } }
    /// Set in the numbers of a page cut from a spread: 1 for the page on the low side of the gutter
    /// (the left one, the picture the right way up), 2 for the other. Nil for a whole picture.
    public var spreadPage: Int? = nil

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
        s.spread = spread?.turnedClockwise(height: heightPixels)
        // The two pages keep their order or change places, as the spread's do.
        if spread?.axis == "y", let c = castShadow { s.castShadow = CastShadowReport(pages: c.pages.reversed()) }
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
            var size = String(format: outlineSource == "given" ? "page edges set by hand, %.0f × %.0f mm"
                                                               : "page edges found, %.0f × %.0f mm", w, h)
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
    /// Every candidate outline the page search weighed, as the judge measured it, with the
    /// outline chosen: one pool for each search. For a developer, and for
    /// fitting the judge's weights by script (`flatscan-analyze --outline-pool`).
    public var outlinePools: [OutlinePool] = []
    /// The fine net the picture was made through, when `FlattenOptions.sheetMesh` was on.
    public var mesh: SheetMesh? = nil
    /// The corrections from parallax between photos, when they were used.
    public var relief: ReliefField? = nil
    /// What the spread stage measured of the flattened picture (Spread.swift): the gutter it
    /// weighed and whether the picture is two pages. Nil when the page was not found.
    public var spread: SpreadReport? = nil
    /// The two pages of a spread, cut from `flattened` at its gutter, each with its own numbers
    /// (`cutSpreadPages`). Empty for every other picture. `flattened` is the whole spread still.
    public var pages: [SpreadPage] = []

    /// The pictures and their numbers turned `turns` quarter turns clockwise, as they are saved. The
    /// result itself lies as the sensor has the photo. The app saves one turn (a phone held upright)
    /// and then as many more as the print asks for (Flattener.swift); `flatscan-analyze --turns`
    /// saves the same.
    public func saved(quarterTurnsClockwise turns: Int) -> SavedPictures {
        var out = SavedPictures(flattened: flattened, plain: plain, summary: summary)
        for _ in 0..<(((turns % 4) + 4) % 4) {
            out.flattened = out.flattened.rotatedClockwise()
            out.plain = out.plain?.rotatedClockwise()
            out.summary = out.summary.turnedClockwise()
        }
        return out
    }
}

/// What one flattening saves, all lying the same way (`FlattenResult.saved`).
public struct SavedPictures {
    public var flattened: RGB8Image
    public var plain: RGB8Image?
    public var summary: FlattenSummary
    /// The two pages of a spread, cut from the picture as it lies here, so in its own order: left
    /// then right, or top then bottom. Empty for every other picture.
    public var pages: [SpreadPage] { spreadPages(of: flattened, summary: summary) }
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
    case .outlineDidNotHold(let restart, let edgeDebug, let edgeLog, let pools, let conf, let spent):
        // Not sure enough to crop to it. Start again on the whole depth region.
        guard case .done(var result) = try flattenOnce(manifest: manifest, still: image, stillIndex: stillIndex,
                                                        options: restart, extraStills: extraStills, progress: progress,
                                                        startedAt: nil, depth: depth, confidence: confidence) else {
            preconditionFailure("a pass with the page search off cannot ask for another")
        }
        result.edgeDebug = edgeDebug
        result.outlinePools = pools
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
    case outlineDidNotHold(restart: FlattenOptions, edgeDebug: RGB8Image?, edgeLog: [String], outlinePools: [OutlinePool],
                           confidence: Double, spent: Double)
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

    guard let still = manifest.stills.first(where: { $0.index == stillIndex }) else {
        if manifest.stills.isEmpty, !manifest.skippedStills.isEmpty { throw FlattenError.photoNotSaved }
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
    if let given = options.givenOutline,
       let problem = GivenOutline.problem(corners: given, photoWidth: image.width, photoHeight: image.height) {
        throw FlattenError.badOutline(problem)
    }
    let outline = try findPage(options: options, still: still, image: image, k: k, kept: kept, ref: ref,
                               poseFree: poseFree, borrowStillPose: borrowStillPose,
                               confidence: confidence, runLog: &runLog)
    let coarsePage = outline.coarse
    let page = outline.page
    let edgeDebug = outline.debug

    // MARK: points
    let stack = stackDepth(kept: kept, stackIdx: stackIdx, ref: ref, page: page, confidence: confidence,
                           poseFree: poseFree, borrowStillPose: borrowStillPose, options: opt, runLog: &runLog)
    let toward = stack.toward
    let pivot = stack.pivot

    // MARK: fit
    var surface = try fitFolds(stack: stack, page: page, still: still, image: image, k: k,
                               extraStills: extraStills, options: options, runLog: &runLog)
    let fit = surface.fit
    let cells = surface.cells
    let timestamps = surface.timestamps
    let l2w = surface.localToWorld
    let w2c = surface.stillWorldToCamera
    let reliefField = surface.relief
    if surface.poseMode == .poseFree && !selection.poseImplausible {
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
    let judged = judgeOutline(coarse: coarsePage, surface: surface, model: model, kept: kept, ref: ref,
                              poseFree: poseFree, image: image, k: k, options: options,
                              edgeSeconds: outline.edgeSeconds, runLog: &runLog)
    if !judged.holds {
        // Not sure enough to crop to it: the driver starts again on the whole depth region.
        let spent = now() - start
        var again = options
        again.edgeSearchFailed = true
        return .outlineDidNotHold(restart: again, edgeDebug: edgeDebug, edgeLog: runLog.edgeLog, outlinePools: runLog.outlinePools,
                                  confidence: judged.rawConfidence ?? 0, spent: spent)
    }
    // Looked for and not found: the whole photo is shown, and nothing is unrolled.
    let noPage = outline.lookedFor && judged.flat == nil
    surface.plane = options.makePlain || noPage
        ? singlePlaneModel(points: cells.points, weights: cells.weights, like: fit.model, toward: toward) : nil
    runLog.timings.fit = runLog.lap()

    // MARK: the fine net
    surface.page = judged.flat
    if options.sheetMesh, let fp = surface.page {
        fitNet(&surface, page: fp, model: model, kept: kept, ref: ref, pivot: pivot, image: image, k: k,
               options: options, sideSay: options.edges.without.contains("net-sides") ? nil : outline.sideSay,
               runLog: &runLog)
    }
    let sheet = surface.net
    let flatPage = surface.page

    if noPage {
        return .done(resultWithNoPage(manifest: manifest, still: still, image: image, k: k, model: model, stack: stack,
                                      outline: outline, judged: judged, surface: surface, options: options,
                                      start: start, runLog: &runLog))
    }

    var trimOptions = options.trim
    // A given side is off by a finger's breadth at most: no edge further in is taken for it.
    if options.givenOutline != nil { trimOptions.reachIn = min(trimOptions.reachIn, givenReachIn) }
    let flatPicture = unroll(model: model, fit: fit, cells: cells, page: flatPage, net: sheet, worldToCamera: w2c,
                             intrinsics: k, image: image, trimOptions: trimOptions, options: options, runLog: &runLog)
    let cleaned = cleanPage(flatPicture, surface: surface, model: model, toward: toward,
                            options: options, runLog: &runLog)

    // MARK: a spread of two pages
    let spread = splitSpread(cleaned, unrolled: flatPicture, surface: surface, model: model, runLog: &runLog)

    // MARK: plain
    let plain = makePlain(plane: surface.plane, picture: flatPicture, model: model, localToWorld: l2w, worldToCamera: w2c,
                          intrinsics: k, image: image, options: options, runLog: &runLog)
    runLog.timings.total = now() - start

    // MARK: the page, for the summary
    var summary = summarise(manifest: manifest, still: still, image: image, k: k, model: model, stack: stack,
                            outline: outline, judgement: judged, surface: surface,
                            picture: cleaned, plain: plain,
                            options: options, runLog: &runLog)
    let pictureLayout = cleaned.picture.layout
    let mmPerPixel = 1000 / (pictureLayout.pixelsPerMeter * (pictureLayout.xScale + pictureLayout.yScale) / 2)
    if var found = spread, found.split {
        found.candidates = nil
        summary.spread = found
        summary.castShadow = castShadow(cleaned.picture.image, mmPerPixel: mmPerPixel, spread: found)
    }
    var result = FlattenResult(flattened: cleaned.picture.image, layout: cleaned.picture.layout, plain: plain.image,
                               plainLayout: plain.layout, summary: summary, model: model, plainModel: plain.model,
                               worldToCamera: w2c, edgeDebug: edgeDebug, edgeLog: runLog.edgeLog, mesh: surface.net?.mesh,
                               relief: reliefField)
    result.outlinePools = runLog.outlinePools
    result.spread = spread
    if summary.pageFound == true {
        let pages = summary.spread.map { cutSpreadPages(cleaned.picture.image, $0) } ?? []
        result.summary.paperTone = paperTone(cleaned.picture.image, mmPerPixel: mmPerPixel, pages: pages, alongX: summary.spread?.axis != "y")
    }
    result.pages = spreadPages(of: cleaned.picture.image, summary: result.summary)
    return .done(result)
}

/// The result when the page's edges were looked for and not found: the photo as a whole
/// (`noPagePicture`), as the flattened picture and as the plain one alike.
private func resultWithNoPage(manifest: CaptureManifest, still: StillRecord, image: RGB8Image, k: Intrinsics, model: FoldModel,
                              stack: DepthStack, outline: PageOutline, judged: PageJudgement, surface: SheetSurface,
                              options: FlattenOptions, start: Double, runLog: inout RunLog) -> FlattenResult {
    runLog.stage("straightening the photo")
    let w2c = surface.stillWorldToCamera
    let plane = surface.plane?.model.transformed(by: surface.localToWorld) ?? model
    let shown = noPagePicture(plane: plane, photo: image, intrinsics: k, worldToCamera: w2c, options: options, runLog: &runLog)
    let flat = FlatPicture(image: shown.image, layout: shown.layout, dpi: shown.dpi, turn: shown.turn, shown: shown.shown,
                           margin: 0, trimOptions: options.trim)
    var tone: ToneReport?
    if options.evenShading {
        tone = ToneReport()
        tone?.why = "no page outline was found"
    }
    let cleaned = CleanPicture(picture: flat, tone: tone)
    var plain = PlainPicture()
    if options.makePlain { plain = PlainPicture(image: shown.image, layout: shown.layout, model: shown.model) }
    runLog.timings.flatten = runLog.lap()
    runLog.timings.total = ProcessInfo.processInfo.systemUptime - start
    var summary = summarise(manifest: manifest, still: still, image: image, k: k, model: model, stack: stack,
                            outline: outline, judgement: judged, surface: surface, picture: cleaned, plain: plain,
                            options: options, runLog: &runLog)
    summary.noPagePicture = shown.kind
    var result = FlattenResult(flattened: shown.image, layout: shown.layout, plain: plain.image, plainLayout: plain.layout,
                               summary: summary, model: shown.model, plainModel: plain.model, worldToCamera: w2c,
                               edgeDebug: outline.debug, edgeLog: runLog.edgeLog, mesh: nil, relief: surface.relief)
    result.outlinePools = runLog.outlinePools
    return result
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
    let c = Maths.cos(rotation), sn = Maths.sin(rotation)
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
        turn = Maths.atan2(b.t - a.t, b.s - a.s)
    }
    let pc = Maths.cos(turn), ps = Maths.sin(turn)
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

/// The single plane's RMS, meters, under which a sheet is called flat for the snap allowance.
let snapFlatReliefRms = 0.003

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
/// that does not 5%. `paperSnap` still asks that the two sides agree, and holds half sheets closer whatever is given here.
func paperSnapAllowance(reliefRms: Double, flat: Double = snapFlatReliefRms) -> Double {
    reliefRms >= flat ? 0.05 : 0.04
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

/// How a sheet of paper measures on the net before the photo settles it.
enum PaperReading {
    // MARK: Sensor facts: measured once
    /// A sheet reads this much larger than it is, the same both ways, and one sigma of that: over the dev set's 49
    /// Letter pages with all four sides seen (31 of them test sheets). They lie between 1.3 % small and 3.3 % large.
    static let readsLarge = 0.017
    static let readsLargeSigma = 0.011
    // MARK: Weights: limits and terms of a score or an energy
    /// A size that would need the sheet to read this many sigmas off that is not the sheet's.
    static let sigmas = 3.5
}

/// The paper a sheet is, told by the lengths of its four seen sides: the one common size it is shaped like
/// (`paperSizeByShape`), when it also reads as large as a sheet of that size does.
///
/// How far opposite sides differ is not asked. It shows a net that leans, which says nothing of the paper: on the 31
/// dev captures of Letter test sheets the long side over the short one is off by 1.3 % RMS, as much where opposite
/// sides differ by under 1 % as where they differ by 3 to 7 %. The size does count. A curled sheet measures narrow, and
/// so takes another paper's shape: a Letter page read 203 × 285 mm is shaped like A4, but A4 does not read 4 % small.
func paperNamedBySides(_ a: Double, _ b: Double) -> (name: String, short: Double, long: Double)? {
    guard let p = paperSizeByShape(a, b) else { return nil }
    let large = 0.5 * Maths.log(a * b / (p.short * p.long))
    return abs(large - PaperReading.readsLarge) <= PaperReading.sigmas * PaperReading.readsLargeSigma ? p : nil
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
    /// The verdict and its reason in a few words, from the page's evidence
    /// (PageEvidence.swift): a term that asks for a new scan, else a term that marks the
    /// page, else good. A warning does not change the verdict by being there.
    public var verdict: (grade: ScanVerdict, reason: String) {
        if let term = decidingTerm {
            return (term.role == .retake ? .retake : .check, term.reason)
        }
        return (.good, pageFound == true ? "page found and flattened" : "flattened")
    }
}
