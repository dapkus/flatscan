# Stages, records and parameters: the cleanup design

**Status, 17 December 2026: rows 1 to 18 are done and the cleanup is complete (row 16 only where the meaning of a limit is known).** "As built" says
where the code differs from the design, and section 5 ends with the ablation of what was named.
Section 6 is the first new work after it: the outline by one score, its steps as built and the path.
What follows is the design as it was written, with the counts of that day.

A design, not code. It answers issue 96 and `STOCKTAKE.md` sections 2, 3d, 4, 6, and
it is the cleanup that `PLAN.md` puts before any new tuning. Line numbers are of main
on 16 December 2026. `FC` is `Packages/FlattenKit/Sources/FlattenKit/FlattenCapture.swift`;
other kit files are named without their folder. Nothing here was built or run; counts
come from `grep` and are marked as such.

## 1. The stages as the code has them today

`flattenCapture` (FC:409–1362, 954 lines) is one function. It copies its options into a
`var` (FC:416) and changes them as it goes (FC:836, 904, 1045, 1070). Its own marks give
this order, which is not quite the target list:

| # | Stage | Code today | Reads | Writes | Reaches where it should not |
|---|---|---|---|---|---|
| 0 | **Gather** (load, choose frames, pose mode) | FC:429–463; `loadDistinctFrames` Pipeline:21, `selectStackFrames` Pipeline:54, `nearestIndex` Pipeline:289 | manifest, depth, poses | `kept`, `selection`, `ref`, `poseFree`, `borrowStillPose` | nothing; but its values stay live as locals for 900 lines |
| 1 | **Find the page**, first pass | FC:464–605; `rectifyPhoto` PageEdges:240, `makeHeightMap` :354, `findPageOutline` :521–1980, `depthMask` :1981, `fitPlane` | reference depth, photo, `options.edges` | `coarsePage: CoarsePage?`, `plane`, depth mask, `edgeLog` | runs the search twice and picks by bare limits in the driver (FC:511–530); builds its own `DepthReading` (FC:498) |
| 2 | **Stack the depth** (points, align, motion) | FC:606–687; `pagePoints` Pipeline:176, `assessPageDepth` :246, `fineAlign` Stacking:315, `frameMisfits` :513, `checkPageMotion` :558 | frames, mask from 1 | `cells` (points, weights), `corrections`, `l2w`, `framePoses` | needs stage 1's mask, so 1 cannot move after it |
| 3 | **Fit the surface**: folds | FC:688–790; `buildHeightField` Stacking:98, `fitFoldModel` FoldFit:521 | `cells` | `fit: FoldFitResult` (model, creases, fallOff, residuals) | refits after dropping frames (FC:741–751) inside the same block |
| 3b | photo relief (off by default) | FC:790–914; `parallaxRelief`, second `fitFoldModel` FC:861 | other photos, `fit`, `cells` | changed `cells`, `fit`, `reliefField` | **turns a mesh option on and off** (FC:836, 904); judges outline growth with its own slack (FC:883, 889) |
| 1b | **Find the page**, second pass, and its confidence | FC:970–1026; `refinePageInFlat` PageEdges:2084, `sideThePageRunsPast` :2304 | `coarsePage`, fold model, depth, photo | `flatPage: FlatPage?`, `pageConfidence` | three confidence cuts with bare limits live in the driver (FC:985, 992, 1007); on failure the function **calls itself** (FC:1017) and patches the result's timings |
| 3c | **Fit the surface**: the net | FC:1031–1054; `fitSheetMesh` SheetMesh:1945 | model, `flatPage`, `cells`, depth, photo, relief | `sheet: SheetMeshFit?`; **replaces `flatPage`** (FC:1050) | re-finds the page's sides (`refitPageSides` SheetMesh:1679) and paper past the outline (:1464) with its own paper model (:1375); takes `options.edges.shrink` |
| 4 | **Unroll** | FC:1056–1152; `makeFlattenLayout` Flatten:80, `flattenImage` :112, `flattenImageInBands` :146 | model or mesh, page, photo | `flattened`, `layout`, `turn`, `shown`, `dpi` | runs the trim once as a probe (`findPageTrim`, FC:1124) and unrolls again if paper runs past; switches a trim option by fold height (FC:1070) |
| 5 | **Trim** with shading inside it | FC:1159–1197 → `finishPagePicture` Trim:1130–1340: `findPageTrim` :178, `cleanRim` :652, `evenShading` Shading:124 (calls `evenSeams` SeamLight:79), `paintOutside` Trim:819, `paperSnap` :1341, squaring, `planEdgeStraightening` EdgeStraighten:442 | picture, corners, crease positions, paper size | picture changed in place, `PageFinish` | shading sits between the rim clean and the paint; it moves and adds creases of its own (`creasesFromLight` Shading:451) that nobody downstream sees; `snapMost` is worked out in the driver from a second plane fit (FC:1172–1174) |
| 6 | **Clean**: print lines, wrinkle report | FC:1200–1219 `polishLinesKeepingInk` LinePolish:357; FC:1352 `wrinkleSignal` Wrinkles:80 | picture, fold lines | picture, `LinePolishReport`, `FoundInk`, `WrinkleReport` | recomputes crease lines in pixels from the model (FC:1204–1208) |
| 7 | plain picture | FC:1223–1242; `singlePlaneModel` FC:1386, `sameViewBounds` FC:1418 | cells, layout | `plain`, `plainLayout` | none |
| 8 | **Summarise and judge** | FC:1243–1362; `paperSizeByShape` FC:1473; `pageMark` ScanQuality:346 | every local above | `FlattenSummary`, `CaptureQualityReport` | reads about forty locals; the "to check" mark applies a second limit to confidence (ScanQuality:365, 0.7) |
| 9 | tone (**clean**, app side) | `applyPageLook` PageLook.swift | flattened.jpg | the look's picture | finds paper again (`estimatePaperLight` PaperLight.swift: the one estimate every look asks; since 0.41 it does not take the pale parts of a picture for paper) |
| 10 | **Read** | `TextReader.read` App/FlatScanCapture/TextReader.swift:298, `readAndSave` :386; `TextLayout.read` TextLayout:122; `ReadingOrder.order` ReadingOrder:103 | picture files only | `TextReading` (ocr.json, text.txt) | does not get folds, outline or page boxes; guesses regions and turns from the text alone (TextReader:1127, 742) |
| — | **Lay out** | does not exist | | | `TextLayout`/`ReadingOrder` do part of its job after reading |

The photo reaches stage 0 already decoded, by the caller (the app's `Flattener`,
`flatscan-analyze`), always with FlattenKit's own JPEG decoder (`RGB8Image(jpeg:)`,
stb_image in `Sources/StbJPEG`, plain C): the same pixels on the phone, the Mac and Linux.
The pixels are as stored: the photo is in sensor orientation with no EXIF orientation tag,
and its colour profile (Rec. 709 on the dev scans) is not applied. Before version 0.23 the
app and the Mac read it with ImageIO and the Linux evaluation with Pillow, which differ by
up to 21 levels at colour edges, enough to change the outline on a borderline book.
Every sin, cos, exp, log, pow and the like in the pipeline is FlattenKit's own as well
(`Maths`, musl's C in `Sources/PortableMaths`), not the platform's libm: Apple's and glibc's
differ in the last bit, and before version 0.25 that alone gave different pictures on the
Mac and on Linux for 34 of the 121 dev scans.

Where the code differs from the target list, and why the list bends:

- **Gather and stack are real stages** that the target list leaves out. They hold the
  sensor's part (frames, poses, noise). Every later stage reads their result.
- **Finding the page is in two halves** (1 and 1b) with the fold fit between, because
  the outline's last form and its confidence need the unfolded surface. The design keeps
  both halves and gives each a record; it does not pretend they are one call.
- **Trim and clean are woven together** inside `finishPagePicture`. Pulling shading out
  would change the order of work on pixels, so it would change bytes. In this cleanup
  the function is cut into three steps in the same order; the true move comes after.
- **Lay out comes after read today**, in so far as it exists. Only its record is
  defined here.

Target stage list, as adjusted: gather → find the page (outline) → stack → fit the
surface (folds, relief, net) with the outline judged against it → unroll and trim →
clean → lay out (record only) → read.

## 2. The records

Internal structs unless marked. Existing types are reused. Each record has a small
`Codable` report; that part goes into `flatten.json`.

```swift
/// Shared by all stages: what they say, not what they compute.
struct RunLog { var edge: [String] = []; var notes: [String] = []; var warnings: [String] = []
                var timings = FlattenTimings(); var progress: ((String) -> Void)? }

/// Gather + stack → everyone.
struct DepthStack {
    var frames: [LoadedFrame]; var reference: Int; var refSlot: Int
    var poseMode: FlattenPoseMode; var stillPoseBorrowed: Bool
    var cells: HeightField                 // points and weights, as `cells` today
    var localToWorld: Mat4; var framePoses: [Mat4]
    var corrections: [RigidCorrection]?; var pivot: Vec3
    var intrinsics: Intrinsics; var stillWorldToCamera: Mat4
    var motion: MotionCheck?; var depthVerdict: PageDepthVerdict?
    func reading(band: Double) -> DepthReading   // the one place a DepthReading is made (today FC:498, 999, 1041)
}

/// Find the page → stack, fit the surface, the "to check" mark.
struct PageOutline {
    var coarse: CoarsePage?                // nil: not found, or the search is off
    var runnerUp: CoarsePage?              // PageSearch.best
    var plane: Plane; var depthInside: [Bool]?
    var paper: PaperModel?                 // section 3; learned once here
    var searchFailed: Bool                 // today's `edgeSearchFailed`
}

/// The outline judged on the surface (stage 1b).
struct PageJudgement {
    var flat: FlatPage?
    var confidence: Double                 // the one number the mark reads
    var cuts: [ConfidenceCut]              // (rule: "check-one-sheet", factor: 0.4, measured: 5.1, unit: "mm")
    var holds: Bool                        // confidence >= the one limit; false asks the driver to start again
}

/// Fit the surface → unroll, clean, lay out.
struct SheetSurface {
    var model: FoldModel; var bounds: FlatBounds; var residuals: ResidualStats
    var folds: [SheetFold]                 // below; the one list of folds
    var fallOff: [EdgeFallOff]
    var mesh: SheetMesh?; var meshSummary: SheetMeshSummary?
    var page: FlatPage?                    // as the net left it (FC:1050)
    var relief: ReliefField?; var parallax: ParallaxReport?
    var plain: FoldModel?; var reliefRms: Double
    var isFlat: Bool                       // one panel and bulge under the limit: asked at FC:1070, 1174 today
}
struct SheetFold: Codable { var arcS: Double; var angleDeg: Double; var heightMM: Double?
                            var source: String  // "depth", "light", "photos", "witness"
                            var applied: Bool }

/// Unroll and trim → clean, lay out, read.
struct FlatPicture {
    var image: RGB8Image; var layout: FlattenLayout; var dpi: Double; var turn: Double
    var trim: PageTrim?; var finish: PageFinish
    var pageCorners: [Vec2]?               // pixels, after snap, squaring and straightening
    var foldLines: [(Vec2, Vec2)]          // pixels; includes creases shading moved or added
    var boundary: [BoundaryStep]           // who moved which side, by how many mm
}

/// Clean → lay out, read, the wrinkle note.
struct CleanPicture { var picture: FlatPicture; var ink: FoundInk?
                      var linePolish: LinePolishReport?; var wrinkles: WrinkleReport? }

/// Lay out → read. Record only; nothing fills `blocks` yet.
public struct PageLayout: Codable {
    var pages: [PixelRect]                 // one, or two at a gutter
    var gutters: [SheetFold]; var folds: [SheetFold]   // in picture pixels
    var blocks: [LayoutBlock]              // kind: text, table, picture, handwriting; box; order
}
```

What each adds to `flatten.json`. Existing keys keep their names and places; the new
ones are optional, so old files decode (the pattern at FC:238).

| Record | Already in flatten.json | New, optional |
|---|---|---|
| DepthStack | `poseMode`, `framesUsed`, `frameCount`, `medianPageDistanceM`, `stillPoseTracked` | none |
| PageOutline, PageJudgement | `pageFound`, `pageConfidence`, `pageCorners`, `pageOutline` | `confidenceCuts`, `outlineScore`, `outlineMargin` (margin is nil until the one score exists) |
| SheetSurface | `panelCount`, `creases`, `curved`, `curveRiseMM`, `residualRmsMM`, `sheetMesh`, `parallax` | `folds` (the `SheetFold` list, sources named) |
| FlatPicture | `dpi`, sizes, `scaledToPaper`, `squared`, `edgeStraighten`, `paperSize`, `paperShape` | `boundarySteps`, `foldLinesPixel` |
| CleanPicture | `linePolish`, `wrinkles` | none |
| PageLayout | none | `layout` |

What this buys: folds reach layout and reading as pixels (today the reader has none);
the mark reads `PageJudgement.confidence` and its cuts in place of a second limit; the
net's and the trim's moves of the boundary are written down side by side for the first
time.

**As built (rows 11 to 15).** Where the code differs from the design above, in plain words:

- *Row 13, `flatten.json`.* Two new keys, both optional and written after every old key:
  `confidenceCuts` (the cuts of the outline's confidence that applied, each with its rule's
  name as `PageEdgeOptions.without` knows it, the factor, and the numbers it looked at;
  empty when none applied, absent when there was no outline) and `folds` (the depth fit's
  folds on the sheet's axis, each with its source, always "depth" for now). `outlineScore` and
  `outlineMargin` are written since section 6, step 1. Not written: `boundarySteps` (nothing
  records who moved a side), `foldLinesPixel` (the pictures are turned after the fact, and
  these would have to be turned with them) and `layout` (no layout stage). The analyser
  and the app write the file with sorted keys; both read it with decoders that ignore
  unknown keys, so a reader that does not know the new keys sees no difference.
- *`PageJudgement`* holds the confidence, the cuts and the seconds the page search took in
  all (`edgeSeconds`); the summary reads them from it. It does not hold the second limit of
  the "to check" mark (ScanQuality), which is still its own 0.7.
- *`SheetSurface`* gains the pose mode (told from how many readings the fit kept, as
  `DepthStack` could not know it) and the single plane (`plane`: its model and RMS, fitted
  after the outline is judged, nil when the plain picture is not asked for). `isFlat` is not
  on it: the test reads the model after it is moved to the world frame, so it is
  `FoldModel.isFlat` (gone since 0.50, with its one use).
- *`FlatPicture`* holds the trim options it was made and is trimmed with; `cleanPage` reads them there.
  (Until 0.50 one of them was set from `isFlat`; section 6 says what took its place.)
- *Row 14, `PaperModel.swift`.* One `enum PaperModel` whose functions are the tests, moved
  whole with the values they captured now passed in: the page search's four (`Float`), the
  trim's seven (`findPageTrim`, `followOverhang`, `edgeOffset`, `cleanRim`), the straightening's
  not-paper test, the shading's panel-tint test, the wrinkle report's paper test, and
  `PaperLook.isPaper` (an extension), plus `paperColour`. The old sites call them through
  one-line local functions of the old name. None is merged; each says which code asks it.
  Not moved: the grid estimators of the paper's level in `SeamLight` and `PageLook`.
  `findTrimAndCleanRim` and `paintAndSquarePage` are untouched.
- *Row 15, `SensorFacts.swift`.* Seventeen figures of the depth sensor (reliable distance
  range, spread and frame-size limits, the page slab, the plane's inlier distance, the depth
  step, the outline shrink, the relief band, the blur, the net's point sigma, Huber limit, the
  single-reading factor, the edge drop, the near-print weight and the two relief figures)
  named once; the option defaults and `CaptureLimits` read them. `isFlat` is the driver's
  one-panel-and-bulge-under-5-mm test, which had one copy. `paperSnapAllowance`'s flat limit
  (the single plane's RMS under 3 mm) is not the same question and keeps its own name,
  `snapFlatReliefRms`.

**As built (rows 16 to 18).** Where the code differs from the design above, in plain words:

- *Row 16, limits named, by hand where the meaning is known.* A first pass hoisted every
  literal of a dozen files to a `private let` with a name a script proposed from the operand
  next to it (`gapLimit`, `xFactor`, a serial number). It was taken out again: such a name
  says nothing the number did not, and the reader had to jump to the top of the file to learn
  the number. What stays is named by hand, where the name states a rule's limit and its unit or
  share: `PaperModel.swift` (the shade and table rules of the page search and the trim, each with
  its share or grey levels, and the luma weights), the cut thresholds and shares of
  `JudgeOutline.swift` (3.5 degrees, 0.04, 4 mm), the two-search choice in `FindPage.swift`, the
  turn, the least DPI and the overhang cut in `Unroll.swift`, metres per inch in `StackDepth.swift`.
  Unit conversions (`* 1000` for millimetres), roundings (`.rounded() / 100`), degrees of a half
  turn, 1e-6 guards and counts of colour channels stay literals in the code, as does every
  limit whose meaning is not known: naming those is done when a scored change touches them, by
  whoever knows what the number is for. Types are those of the expressions (`Float` stays
  `Float`; the page search's `0.16` is a `Float` in `sameLightColourShare` and a `Double` in
  `runsPastColourShare`). `PageEdges`, `SheetMesh`, `Trim`, `Shading`, `SeamLight`,
  `EdgeStraighten`, `LinePolish` and "the rest" are as they were. `tools/count_limits.py` now
  also says how many bare limits stand as a named `let` or `var`.

  | `count_limits.py`, total (named, unnamed) | before | after |
  |---|---|---|
  | stage files and `PaperModel.swift` | 195 (3, 192) | 192 (41, 151) |
  | PageEdges, SheetMesh, Trim | 626, 411, 257 | unchanged |
  | clean (Shading, SeamLight, EdgeStraighten, LinePolish) | 324 (58, 266) | unchanged |
  | the driver | 6 (0, 6) | unchanged; the timings' rounding |

- *Row 17, options sorted.* In each of the 17 structs the fields are written in their bin, under
  a heading with the count: choices, switches, physics, sensor facts, weights, method, derived,
  nested settings of the stages, and "to remove or justify". `FlattenOptions`, `PageEdgeOptions`,
  `TrimOptions` and `SheetMeshOptions` follow the lists of section 3 above; for the other thirteen the
  sorting is a first judgement (numbers are weights and Booleans are switches unless named
  otherwise; section 3 did not sort them). No field was renamed or removed, and no default or
  call site changed, so the app, the tests and every analyser flag work as before. What was *not*
  done: switches did not become names of `without` (the analyser and the tests set the fields);
  choices were not moved to `FlattenOptions.choices`; derived fields still sit in the structs. Of the
  62 method fields, 16 are named by nothing outside the kit (App, tools, tests, the analyser): one
  of them (`CreaseWitnessOptions.tiltStep`) is set inside the kit by `CreaseLayer`, so it is not a
  constant, and the other 15 are read by no code at all (`TrimOptions.workMargin`,
  `smoothStations`, `bridgeStations`; `FoldFitOptions.binSize`, `scanStepDeg`, `scanBinSize`,
  `blockSize`, `maxIterations`, `convergence`; `LineScoreOptions.stripMM`, `stepMM`;
  `PageRegionOptions.ransacIterations`, `erodePixels`; `MotionOptions.blockCells`;
  `ParallaxOptions.coarseSearch`). They are left where they are: a dead option is for a later
  scored change, not for this one. The other method fields are set by the analyser's `--mesh-opt`,
  `--crease-opt`, `--parallax-opt`, `--page-opt` or by tests, so they stay options.
- *Row 18, the ablation.* See section 5, "Ablation of what was named". No code in the kit;
  `tools/ablate.py` gained one column (pictures whose bytes changed) and a line saying how
  many scans each cut of the outline's confidence fired on in the default run.

- *Settled numbers left the options (2026-12-22).* The rule since then: an option that is off by
  default and unproven does not live in main, and a number nobody sets is not an option. The
  options no caller set to anything but the default are now constants in an `enum …Limits` beside
  their struct (`TrimLimits`, `ShadingLimits`, `SheetMeshLimits` ...), values and order of
  arithmetic unchanged; the switches among them are folded in as on. `LinePolishOptions`,
  `PageLookOptions`, `MotionOptions` and `WrinkleOptions` are gone. So are `CreaseWitness`,
  `CreaseLayer` and `CuspHeight` with their options, and the switches `reliefWhenPhotosMeasure`,
  `oneGrowRule`, `liftedEnds`, `endsAndFolds`, `sideReliefWhole` and the fields that served them.
  Options a caller can set: 432 before, 144 after. The tables of section 3 are the count
  taken before all this, and name some fields that no longer exist.

## 3. The parameters

### Judgements with more than one owner

| Judgement | Decided today at (limit) | One owner |
|---|---|---|
| **Is this pixel paper / table** | PageEdges:1424 `paperInAnyLight` (0.35–1.3 of brightness, 0.12 of colour); PageEdges:2371 (0.16); SheetMesh:1375,1441 `PaperLook` (tolerance 0.06, 0.06); Trim:400 `isPaper` (0.55 of page light, tint + 30); Trim:408, 537, 580, 696 `isTable` (`tableTolerance` 20, `minContrast` 30); Trim:626 `paperColour`; EdgeStraighten:270 `notPaperInsideEdge`; Shading:24 (`tintTolerance` 0.06, red 0.15, blue 0.22); Wrinkles:20 (`paperLevel` 0.8, `colourSpan` 30); SeamLight:213; PageLook:160 | `PaperModel`, learned once in *find the page*, carried in `PageOutline` |
| **How far to trust depth here** | PageRegion:27 (`band` 0.04, `ransacThreshold` 0.01, `maxDepthStep` 0.03); PageEdges:50 `shrink` 0.004, :63 `reliefBand` 0.10; Pipeline:246 `assessPageDepth`; FoldFit:26 `trimSigma` 3.5; SheetMesh:93–95 `dataSigma` 1.5 mm, `dataHuber` 2 mm, :57 `edgeDrop` 4 mm, :200 `depthNearPrint` 0.4, :202 `singleReadingSigma` 3; CreaseWitness:33 `depthBlur` 6 mm; ParallaxRelief:24 `maxHeightSigma` 1.5 mm; FC:992 (fit error 4 mm) | `SensorFacts` (depth noise by distance, edge mixing, crease blur), read by all |
| **Fold height / is the sheet flat** | FoldFit:26 (`minFoldAngleDeg` 1.5, `minPanelWidth` 20 mm); PageEdges:59 `kinkTolerance` 8 mm; FC:1070 (bulge 5 mm); FC:1466 `paperSnapAllowance` (3 mm); SheetMesh:209 `reliefMinHeight` 2 mm, :231 `sideReliefMinHeight` 3 mm; CreaseWitness:33 (`minHeight` 1.2 mm, `cuspMinHeight` 1.5 mm, `minTurnDeg` 4); Shading:24 (`creaseStep` 0.02, `newCreaseStep` 0.03); LinePolish:18 `nearCreaseMM` 25 | *fit the surface*: `SheetSurface.folds` and `isFlat` |
| **Where the sheet ends** | `findPageOutline` PageEdges:521; `refinePageInFlat` :2084; `sideThePageRunsPast` :2304; `paperPointsBeyondOutline` SheetMesh:1464; `refitPageSides` :1679 (`sideHysteresis` 1.5 mm; 3 before 0.50); `findPageTrim` Trim:178 (8 mm out, 12 mm in); `followOverhang` :351 (35 mm); `planEdgeStraightening` EdgeStraighten:442 (2.5 mm) | the outline, with `FlatPicture.boundary` as the list of moves; one variable later |
| **Does the outline hold** | PageEdges:48 `minConfidence` 0.5 (used :1948, :1958, FC:1012); FC:985 (3.5°, 4% → ×0.8); FC:992 (4 mm → ×0.4); FC:1007 (×0.4); ScanQuality:365 (0.7) | `PageJudgement` |
| **Is this ink** | LinePolish:92 `inkMap` (LineScore:59 `darkShare` 0.8); Trim:21 `overhangInk`; EdgeStraighten:327 `printAlongSide`; SheetMesh:1776 `printGuides`; Shading:24 `printDrop` 0.06; Wrinkles:20 `inkContrast` 0.15; CreaseWitness:33 `lineInk` 0.15 | *clean*: one `FoundInk`, already handed on once (FC:1157) |
| **What paper size** | PageEdges:65 `paperSizeTolerance` 4 mm, :118; FC:1473 `paperSizeByShape` (5%); SheetMesh:163–166 (`shapeReach` 15 mm), :153 `sizeReach` 60 mm; Trim:1134 `snapMost` 0.04, :1341 | one `PaperSizeGuess` in `PageOutline` |

Seven judgements, about forty places. In the cleanup an owner means **one file and one
type holding every variant under its own name, with its formula and limit unchanged**.
Making the variants agree changes pictures and is scored work for afterwards.

### The four bins

- **Physics** (fixed): paper does not stretch, sheets come in known sizes, millimetres.
- **Sensor facts** (measured once, `SensorFacts.swift`): depth noise, edge mixing,
  blur at creases, camera noise in grey levels.
- **Weights** (few, fitted by script): terms of a score or an energy, and the limits
  on them. Kept in one table per stage, private.
- **Choices** (app settings): what the person asked for.

Two more labels are needed to sort honestly. **Switch**: an on/off for a rule; it
becomes a name in the `without` set that PR 91 added (`PageEdgeOptions.rules`,
PageEdges:101) and stops being a field, so `tools/ablate.py` can count what it moves.
**Method**: a step size or iteration count of the arithmetic; kept as a private
constant with one line of reason, never an option. **Derived**: set by the driver from
another stage's result; becomes a field of a record.

Options a caller can reach through `FlattenOptions` today: about 380 fields in 17
structs (`grep '^    public var'` inside each `…Options` struct: Flatten 25,
PageEdge 21, Trim 28, SheetMesh 91, CreaseWitness 55, Parallax 34, Shading 28,
FoldFit 20, EdgeStraighten 16, LinePolish 14, Wrinkle 13, Analysis 12, Motion 12,
PageRegion 9, FineAlign 7, LineScore 6, Stack 2).

**FlattenOptions (25).** Choices: `dpi`, `margin`, `maxOutputPixels`, `makePlain`,
`evenShading`, `scaleToPaper`, `squarePage`, `straightenEdges`, `polishLines`,
`reportWrinkles`. Switch: `findEdges`, `followPaperEdge`, `sheetMesh`,
`reliefWhenPhotosMeasure`. Derived: `edgeSearchFailed` (leaves the options; it is the
driver's state). Remove as option: `background` (a constant), `wantEdgeDebug` (goes to
`RunLog`). The nine nested structs stop being public settings.

**PageEdgeOptions (21).** Physics: `minSide`, `smallSide`, `maxSide`,
`paperSizeTolerance`. Sensor: `shrink`, `reliefBand`. Weights: `minConfidence`,
`kinkTolerance`. Choices: `cropMargin`, `whiteOutside`. Method: `pixelsPerMM`,
`candidatesPerSide`. Switch (seven fields become names): `secondSearchKeepsTheFirst`,
`wideSideSearch`, `carriesOnPastABand`, `triesOtherDirections`, `sheetOnALargerThing`,
`boundDownTheMiddle`, `stepsInOnePatch`. Keep: `without`. Remove: `oneGrowRule` (an
unfinished trial; off).

**TrimOptions (28).** Paper model (sensor, to `PaperModel`): `tableTolerance`,
`minContrast`, `overhangTint`, `overhangColourStep`. Weights: `reachOut`, `reachIn`,
`overhangReach`, `overhangMin`, `overhangRun`, `overhangInk`, `overhangLeavesAt`,
`rimReach`, `rimReachGrey`, `minValidShare`, `minPlainShare`, `overhangPlainShare`,
`overhangTableShare`, `rimShare`. Method: `workMargin`,
`station`, `sample`, `smoothStations`, `bridgeStations`, `inset`. Switch:
`followOverhang`, `paperFill`.

**SheetMeshOptions (91).**

| Bin | Fields |
|---|---|
| Physics (2) | `stretchSigma`, `bendSigma` |
| Sensor (8) | `dataSigma`, `dataHuber`, `singleReadingSigma`, `depthNearPrint`, `edgeDrop`, `reliefDepthShare`, `reliefDeaf`, `linePixel` |
| Weights (46) | `bendHuber`, `creaseFreedom`, `anchorSigma`, `sideHysteresis`, `lineSigma`, `lineHuber`, `sideSigma`, `sideHuber`, `namedSideSigma`, `namedSideHuber`, `sizePull`, `sizeReach`, `marginSigma`, `marginHuber`, `shapeReach`, `gateNear`, `gateFar`, `gateSigma`, `gateFewLoud`, `gateManyLoud`, `gateQuiet`, `gateLoud`, `lineMinLength`, `reliefMinHeight`, `reliefMoreHeight`, `reliefMost`, `reliefAlong`, `reliefAcross`, `reliefPrior`, `reliefQuiet`, `reliefSum`, `sideReliefMinHeight`, `sideReliefMoreHeight`, `sideReliefQuiet`, `sideReliefAlong`, `sideReliefLever`, `sideReliefEnds`, `sideReliefAgree`, `sideReliefSettle`, `sideReliefGain`, `sideReliefMost`, `sideSlantMost`, `sideSlantCost`, `growMargin`, `endReach`, `endReachClear` |
| Method (16) | `spacing`, `rim`, `iterations`, `solverSteps`, `maxStep`, `roundReach`, `tolerance`, `slackAtStart`, `tightenRounds`, `depthSolverSteps`, `depthRounds`, `photoRounds`, `traces`, `reliefPasses`, `endDropNear`, `endDropClear` |
| Switch (12) | `grow`, `liftedEnds`, `lines`, `sides`, `margins`, `paperByShape`, `flatGate`, `polishAfter`, `printRelief`, `sideRelief`, `sideReliefWhole`, `endsAndFolds` |
| Derived (2) | `paper` (from `PageOutline`), `singleReading` (set at FC:1045) |
| Remove or justify (5) | `edgeBand`, `edgeLow`, `endLow` (0.0: off unless ends-and-folds), `verbose` (to `RunLog`), `crease` (its 55 fields: sorted in the PR that moves it) |

The weights row is far too long for "few, fitted by script". That is the finding: the
net's energy is right in form (millimetres), but two thirds of its weights are gates
and relief limits added round it. They are the next thing `ablate.py --variants
"--mesh-opt name=…"` should be pointed at, after the cleanup.

**Bare limits in the code.** Not sorted one by one. Counted two ways; record both:
comparisons with a literal other than 0 or 1 (`grep -o '[<>]=\? *[0-9.]\+'`, comments
dropped): PageEdges 153, SheetMesh 74, Trim 61, ParallaxRelief 40, FC 38, Shading 36,
SeamLight 35, CreaseWitness 28, EdgeStraighten 25, CreaseLayer 24. The wider count
that also takes multipliers gives about 200, 170, 115 and 70 for the first four.
Method for each file: (1) hoist every bare limit to a named constant at the top of the
file, value unchanged, with unit and source in a comment, or "source unknown"; (2) tag
each with its bin; (3) a limit that guards one rule gets that rule's switch name;
(4) run `tools/ablate.py` on the rule; a rule that moves nothing goes with its limits,
in a later scored change, not here. In `flattenCapture` itself the limits found are:
FC:511–530 (the two-search choice: 6 mm, 0.92, 0.3, 1.0, 3 mm; weights of the outline,
to *find the page*), FC:985–1007 (3.5°, 4%, 4 mm, and factors 0.8, 0.4, 0.4; to
`PageJudgement`), FC:883–899 (parallax slack; to the relief step), FC:1070 and FC:1466
(5 mm, 3 mm; to `isFlat`), FC:1087 (0.002 rad turn; method), FC:1131 (5 stations;
trim weights). After the moves the driver holds none.

## 4. The path

**The rule for every pull request below:** no behaviour changes, no limit's value
changes, and every `flattened.jpg` on the dev set is the same bytes as main. The
check: `tools/eval_loop.py` on the dev set with the branch's build, SHA-1 of every
`flattened.jpg` (and `plain.jpg`), compared with the list kept from main. About 20
minutes of machine time per build on Linux; one run at a time; same machine, same
toolchain, release build, for both sides (the same code gave two outlines on Linux
and Mac, `STOCKTAKE.md` section 2).

| # | Pull request | What moves; record brought in | Risk | Who |
|---|---|---|---|---|
| 1 | The check and the counts | `tools/same_bytes.py` (hash list, compare, name the scans that differ) and `tools/count_limits.py` (the numbers of section 5). The baseline list from main is committed. No kit code, so no rebuild. | none | mid |
| 2 | Options stop changing | FC:416 `var options` becomes `let`. The four writes (FC:836, 904, 1045, 1070) become named locals (`creaseOn`, `singleReading`, `darkerStepEnds`). | low; every later read of the changed option must take the local | mid, strong review |
| 3 | `RunLog` | `edgeLog`, `notes`, `warnings`, `timings`, `progress`, `lap()` in one value passed `inout`. | low | mid |
| 4 | Restart leaves the middle | The self-call at FC:1017 becomes the driver's: a private `flattenOnce` returns "outline did not hold" and the public function calls it again with the search off, then patches timings as today. | low; work is redone exactly as now | mid |
| 5 | `findPage` | FC:464–605 → `findPage(...) -> PageOutline`, in a new `Stages/FindPage.swift`. The two-search limits go with it. | medium: it shares `plane` and the mask with stage 2 | mid |
| 6 | `stackDepth` | FC:429–463 and 606–687 → `DepthStack`; `reading(band:)` replaces three hand-made `DepthReading`s. | medium: the random stream (`opt.seed`) must be drawn in the same order | mid, strong review |
| 7 | `fitFolds` and relief | FC:688–952 → first half of `SheetSurface`. The debug dump (FC:922–952) goes to a helper. | **high**: 3b rewrites `cells` and `fit` and has the most hidden state | **strong** |
| 8 | `judgeOutline` | FC:970–1026 → `PageJudgement` with `cuts`. The mark at ScanQuality:365 still uses its own 0.7; only the place of the three cuts changes. | low | mid |
| 9 | `fitNet` | FC:1031–1054 → rest of `SheetSurface`; `SheetFold` list filled from `fit.creases` and the mesh summary. | low | mid |
| 10 | `unroll` | FC:1056–1152 → `FlatPicture` (before trim). | medium: the probe-and-redo loop | mid |
| 11 | `trimPage` in three steps | `finishPagePicture` (Trim:1130–1340) cut at its own seams into find-and-clean-rim / shade / paint-snap-square-straighten, same order; `PageTrim` passed between. | medium: the picture is changed in place between steps | mid, strong review |
| 12 | `cleanPage`, `makePlain`, `summarise` | FC:1200–1362. `summarise(records) -> FlattenSummary` reads records only. `flattenCapture` is now a list of about a dozen calls. | low; many fields, easy to drop one: compare `flatten.json` too, timings left out | mid |
| 13 | Records into `flatten.json` | The optional keys of section 2. Pictures untouched; old readers unaffected. `CAPTURE_FORMAT.md` gets the keys. | low | mid |
| 14 | `PaperModel.swift` | The paper and table tests of the table above move, word for word, into one type as named methods (`likeOutlinePaper`, `likeNetPaper`, `likeTrimPaper`, …). Callers call them. Nothing is merged. | medium: closures capture local values; `Float` and `Double` variants must keep their types | mid, strong review |
| 15 | `SensorFacts.swift` and `isFlat` | Depth-trust constants and the flat/fold-height limits named in one place each; values and uses unchanged. | low | mid |
| 16 | Limits named, file by file | One PR per file, largest first: PageEdges, SheetMesh, Trim, Shading and SeamLight, the rest. Each literal hoisted with unit, bin and source. `count_limits.py` must show the same set of values before and after. | medium, see floating point below | mid; a script proposes, a model reviews |
| 17 | Options sorted | One PR per struct. Switch fields become `without` names (the analyser keeps its old flags as aliases); method fields become private constants; choices move to `FlattenOptions.choices`; derived fields leave. | medium: tests and `flatscan-analyze` name these fields | mid |
| 18 | Ablation of what was named | No code: run `tools/ablate.py` over every switch, keep the table in `docs/`. Opens the scored work. | none | script; strong to read the table |

Pull requests 1–4 are cheapest and unblock all the others: no stage can be lifted out
while options change under it, logs are six loose locals, or the function calls
itself. 5–12 are the cuts, in the order of the code, so each leaves a shorter
function. 14–17 can run beside each other once 12 is in; before that they collide
with the cuts.

**Where byte identity can break, and how to keep it.**

- *Literal types.* `0.12 * max(50, lm)` at PageEdges:1428 is `Float` arithmetic. A
  hoisted `let colourLimit = 0.12` is a `Double`. Give every hoisted constant the type
  of the expression it came from, and never hoist across a `Float`/`Double` line.
- *Order of operations.* Do not split, regroup or "simplify" an expression; move it
  whole. Do not precompute a product of two constants that was multiplied in line.
  Do not replace a loop that sums with `reduce`, or the other way.
- *Twice-computed values.* `singlePlaneModel` is fitted at FC:1028 and may be fitted
  again at FC:1173. Keep both calls until a test shows the inputs are the same values.
- *Random numbers.* Plane and fold fits draw from a seeded stream. A move must not
  change how many draws happen or in what order.
- *Sets and dictionaries.* Swift's iteration order changes between runs. `without`
  is only ever asked `contains`; new records must use arrays, or sort before a loop.
- *Bands and threads.* `concurrentBands` (Flatten:199) splits rows; do not change
  band sizes or move a sum across a band's edge.
- *Records.* A record holds a value in the type the code used (`[Float]` depth stays
  `[Float]`); rounding for the summary (`r3`, FC:1299) stays in `summarise`.

**Not to be touched in this cleanup:** any limit's value; the order of steps; default
options; the meaning of the restart; existing `flatten.json` keys; analyser flags;
the frozen copies and `OutlineStabilityTests`; rules that look dead (they go later,
with their ablation row, in a scored change).

**After it, in order:** (1) the outline by one score (`STOCKTAKE.md` section 4, stage 1), which
fills `outlineMargin` and lets the mark use it (section 6: the record is written, the mark does not read it yet); (2) the layout stage, built on `PageLayout` and fed by
`SheetSurface.folds` (PLAN item 3; PRs 86 and 89 feed it); (3) the paper variants made one model, and
the depth limits one error model, each scored on dev and held-out; (4) shading moved out of the trim;
(5) the boundary's moves made one decision.

## 5. How we know it worked

Recorded by `tools/count_limits.py` in pull request 1 and again after 12 and 17.

| Count | Today | After |
|---|---|---|
| Lines in `flattenCapture` | 954 (FC:409–1362) | under 80 |
| Locals alive at the end of it | about 40 (read by the summary) | the records, about 8 |
| Writes to options inside it | 4 | 0 |
| Bare limits in the driver | 38 by the narrow count | 0 |
| Bare limits per stage, unnamed | PageEdges 153, SheetMesh 74, Trim 61, clean (Shading, SeamLight, EdgeStraighten, LinePolish) 103 | 0 unnamed; the same number named, each with a bin |
| Judgements with more than one owning file | 7 | 0 (variants still differ, in one file each) |
| Options a caller can set | about 380 | about 15 choices, plus `without` |
| Rule switches `ablate.py` can reach | 27 (page search only) | every switch in every stage |

**Before** (`tools/count_limits.py` on main at 9874364; its rules are in the script's
header). The script counts every numeric literal in code except 0, 1, 2 and 0.5, so its
limit counts are wider than the "narrow count" of the table above and are not to be
compared with it; compare them only with the script's own later runs.

| Count | Before |
|---|---|
| Lines in `flattenCapture` | 952 (FC:409-1360) |
| Writes to options inside it | 5 (FC:797, 836, 904, 1045, 1070; the table's 4 missed `parallax.enabled` at 797) |
| Writes to the restart's copy (`again`) | 1 |
| Bare limits in the driver | 157 |
| Bare limits: PageEdges / SheetMesh / Trim | 641 / 419 / 289 |
| Bare limits: clean (Shading, SeamLight, EdgeStraighten, LinePolish) | 326 |
| Options a caller can set (`public var` in any `...Options` struct) | 419 |

A test for each boundary that could not be written before:

- **PageOutline → stack and fit.** Give a synthetic capture's true corners as the
  outline, skip the search, and assert the folds found. Today the fold fit cannot be
  run on real frames without the search before it.
- **PageJudgement.** A table of surfaces and outlines (fit error 5 mm; corners 5°
  off) against the expected cuts and `holds`. Today these are three `if`s in the
  middle of the driver.
- **The driver's restart.** A stub `findPage` whose outline does not hold: assert one
  second pass with the search off, and timings summed once.
- **SheetSurface → unroll.** A known `FoldModel` and a rendered photo, no depth:
  the unrolled print is within a pixel of the original, and `foldLines` fall on the
  folds. Today the overhang redo cannot be reached without a whole capture.
- **FlatPicture → clean.** Clean a picture twice: the second pass moves nothing.
  With folds given by hand, shading's creases appear in `foldLines`.
- **Records → summary.** `summarise(records)` on stored records equals the stored
  `flatten.json` for a few dev scans: a stage can be replayed without the ones before.
- **SheetSurface → PageLayout.** A three-panel fit gives two folds at the right
  millimetres in picture pixels; a book's gutter gives two pages. This is the first
  test the layout stage will need, and it can be written before the stage exists.
- **One stage timed alone.** Each stage run from stored records, with its own time.

### Ablation of what was named (row 18)

`tools/ablate.py` on the dev set (105 scans), release build, the app's settings (net, 300 dpi, 10
megapixels). Each row switches one thing off and counts the scans where it matters: *outlines
moved* is a side of the page or of the picture differing by more than 1 mm, or the page found in
one run only (*lost*: found with the rule on and not with it off; *gained*: the other way);
*pictures changed* is the SHA-1 of `flattened.jpg` differing at all. The default found the page on
97 of 105. Counts of scans only; which scans, and whether the change is for the better, is for
`tools/eval_loop.py --variant "--without NAME"` (not run here). The measure of outlines cannot
see a stage that does not change the page's size, so the last column is the one to read for the
clean stages. Run: `tools/ablate.py --captures DIR` for the first table and
`tools/ablate.py --captures DIR --variants "--no-shading;--no-polish;..."` for the second.

**Rules of the page search** (`PageEdgeOptions.rules`; 27):

| switched off | outlines moved | page lost | page gained | pictures changed |
|---|---|---|---|---|
| `cliff` | 4 | 0 | 2 | 6 |
| `cliff-patch` | 0 | 0 | 0 | 0 |
| `patch` | 1 | 1 | 0 | 1 |
| `middle` | 4 | 1 | 0 | 4 |
| `cut-short` | 3 | 0 | 0 | 3 |
| `band` | 0 | 0 | 0 | 0 |
| `carry` | 4 | 0 | 0 | 4 |
| `print-block` | 0 | 0 | 0 | 1 |
| `whole-sheet` | 3 | 0 | 0 | 4 |
| `runs-past` | 0 | 0 | 0 | 0 |
| `leaning` | 2 | 0 | 0 | 2 |
| `inner` | 1 | 0 | 0 | 1 |
| `prior` | 4 | 0 | 0 | 6 |
| `kinked` | 2 | 1 | 0 | 2 |
| `directions` | 2 | 2 | 0 | 2 |
| `t-step-down` | 13 | 1 | 0 | 19 |
| `t-paper-outside` | 11 | 0 | 2 | 12 |
| `t-runs-on` | 8 | 0 | 1 | 9 |
| `t-unproven` | 1 | 0 | 0 | 1 |
| `t-rim` | 4 | 0 | 1 | 6 |
| `t-depth` | 15 | 1 | 1 | 18 |
| `t-paper-size` | 1 | 0 | 0 | 1 |
| `t-area` | 10 | 0 | 0 | 13 |
| `t-angle` | 27 | 0 | 1 | 31 |
| `check-rectangle` | 0 | 0 | 0 | 0 |
| `check-one-sheet` | 1 | 0 | 1 | 1 |
| `check-runs-past` | 1 | 0 | 1 | 1 |

**Other switches** (the analyser's flags; 17):

| switched off | outlines moved | page lost | page gained | pictures changed |
|---|---|---|---|---|
| `--no-shading` | 0 | 0 | 0 | 87 |
| `--no-polish` | 0 | 0 | 0 | 6 |
| `--no-square` | 61 | 0 | 0 | 97 |
| `--no-straighten-edges` | 0 | 0 | 0 | 88 |
| `--no-seams` | 0 | 0 | 0 | 16 |
| `--edge-no-print-check` | 0 | 0 | 0 | 18 |
| `--no-smooth` | 37 | 0 | 0 | 45 |
| `--no-fall-off` | 4 | 0 | 0 | 4 |
| `--no-side-relief` | 12 | 0 | 0 | 18 |
| `--mesh-opt lines=0` | 39 | 0 | 0 | 94 |
| `--mesh-opt sides=0` | 63 | 0 | 0 | 93 |
| `--mesh-opt margins=0` | 13 | 0 | 0 | 65 |
| `--mesh-opt shape=0` | 22 | 0 | 0 | 38 |
| `--mesh-opt gate=0` | 4 | 0 | 0 | 11 |
| `--mesh-opt polish=0` | 0 | 0 | 0 | 6 |
| `--mesh-opt grow=0` | 70 | 0 | 0 | 93 |
| `--no-edges` | 97 | 97 | 0 | 97 |

Reading it:

- Four of the 27 rules of the page search change no picture on the dev set: `cliff-patch`,
  `band`, `runs-past` and `check-rectangle`. Fourteen move two outlines or fewer. These are
  the first candidates to go in the scored work that follows (item 4 of `PLAN.md`, the outline
  by one score); each needs its evidence on held-out scans first, and a rule that decides one
  scan has to be shown to be general or replaced.
- `check-rectangle` fired on 28 scans in the default run (`confidenceCuts` of `flatten.json`;
  `check-one-sheet` and `check-runs-past` on none that stayed in the final result) and moved
  nothing: no outline it cut fell under `minConfidence`. The other two cuts each decide one
  scan when switched off, and fire on no scan in the default's final record; the likely reason
  is that a cut that makes the outline fail starts the search again with the search off, so
  the record that is kept has no cut in it. Not checked further.
- The largest are the terms of the score: `t-angle` (27 outlines, 31 pictures), `t-depth` (15),
  `t-step-down` (13), `t-paper-outside` (11) and `t-area` (10). That is where the outline's
  decision sits.
- Of the 17 other switches none changes no picture. Six change pictures and no outline:
  `--no-polish` and `--mesh-opt polish=0` (6 pictures each), `--no-seams` (16),
  `--edge-no-print-check` (18), `--no-shading` (87) and `--no-straighten-edges` (88).
  `--no-edges` loses the page on all 97 scans that had one. The net's own switches move the
  most outlines: `--mesh-opt grow=0` 70, `sides=0` 63, `lines=0` 39, then `--no-square` 61 and
  `--no-smooth` 37.
- Not run: the switches that need other photos or are off in the app (`--parallax`, and three
  since deleted: `--photo-relief`, `--crease-witnesses`, `--ends-and-folds`): the nine-scan runs of the check
  cover them for byte identity but are no ablation. The rule switches of the net and the trim that
  have no flag (`printRelief`, `sideReliefWhole`, `followPaperEdge`, `paperFill`, `findCreases`,
  `softWhite`) have no switch on the analyser; a flag for each is the first step to reach them.

**After rows 16 to 18** (`tools/count_limits.py`; the figures before are in "Before" above, on
main at 9874364, and the table of "As built"):

| Count | Now |
|---|---|
| Lines in `flattenCapture` | 26 (FC:427-452) |
| Writes to options inside it | 0 |
| Bare limits in the driver | 6, all timing roundings; none named |
| Bare limits, unnamed: PageEdges / SheetMesh / Trim | 613 / 344 / 232 (unchanged; left as literals until a scored change touches them) |
| Bare limits, unnamed: stage files and `PaperModel` / clean group | 151 (of 192) / 266 (unchanged) |
| Options a caller can set | 419 (unchanged; sorted, none removed) |
| Rule switches `ablate.py` can reach | 27 rules of the page search, and 17 flags, in the table above |

## 6. The outline by one score: the path

The first new work after the cleanup (`STOCKTAKE.md` section 4, stage 1; `PLAN.md` item 4). The
page's outline is to be chosen by one judge over a pool of proposals, and the rules of the old
search switched off as the judge takes over each one's scans. Six steps. Steps 1 to 3 are built,
one proposer of step 5, the side model of the evidence (a side that bows where the sheet is
not flat), the gutter of a spread, and of step 4 the first class of outline the judge chooses
(a spread, version 0.21); the rest are in order, each with the test it must pass. The standing rules hold throughout: nothing new in
the old rule form, no option that is off and unproven, held-out scans run once at the end of a step.

### Step 1, as built: the frame and the record (no picture changes)

- **The pool.** Each search (`findPageOutline`) puts its candidates into one `OutlinePool`: the
  400 best outlines of each attempt of the line search by its own score and the 100 best of its
  small sheets, and, in the second search, the outline the first search chose. A candidate is four
  corners and the name of its proposer, nothing else.
- **The judge** (`OutlineJudge.swift`). `OutlineScene.evidence(ring:)` measures any four corners
  from the picture and the depth alone, so a mask's outline or a hand-drawn one is measured like a
  line candidate: the share of each side on photo edges, the paper's colour just beyond each side
  and 12 mm out, the step in height across each side, the rim's one colour, the table's colour
  inside, steps in height inside, squareness, size. `OutlineEvidence.score` is a sum of eleven
  terms times the weights of `OutlineWeight`; the eleventh is agreement, the mean overlap with the
  other proposers' own best outlines.
- **The record.** `flatten.json` gains `outlineScore` (the chosen outline's number) and
  `outlineMargin` (that less the best score of a candidate that is a different outline, one
  overlapping the choice by under nine tenths; negative when the judge would take another). Both
  optional, nil when no outline was found. `flatscan-analyze --outline-pool` writes every candidate
  with its evidence to `outline-pool.json`; `tools/outline_judge.py` reads it (report, fit).
- **The choice is unchanged.** The rules still choose. Every `flattened.jpg` of the dev set is the
  same bytes as main, and `flatten.json` differs only by the two new keys.
- **Weights.** Fitted by script to the outlines the rules chose (a logistic loss on score
  differences), then rounded to a twentieth. Measured and left out, because they added nothing to
  the fit: a common paper size, the middle of the view inside, the share of the inside that is
  paper, the count of sides with a step down.
- **Cost.** The page search takes about a quarter of a second longer a scan on the Linux machine
  (52 s to 80 s over 105 scans).

**Measured on the 105 dev scans** (`tools/outline_judge.py report`, and one run with the judge
choosing in each search, a local patch that is not in the code):

| Question | Answer |
|---|---|
| (a) The judge's best candidate is the outline chosen | 90 of 100 searches that chose one; 89 of the 97 pages found. Fitted on four fifths and counted on the fifth left out: 88 to 89 of 100 |
| (b) With the judge choosing, scans that change | 17 of 105 |
| ... better by evidence | 4: two books go from no page to the whole spread (reading errors 30.9 % to 0.6 % and 4.9 % to 0.5 %); the dropped page of 162312 comes back (159 × 242 mm to 328 × 238; the same spread measures 314 to 334 mm in its other scans); the sideways book 191443 becomes the whole spread (196 × 239 to 378 × 240; 378 and 359 in its other scans) |
| ... worse by evidence | 11: the page lost on 3 (083800, 121717, 141537); the sheet cut short on sheets C 143550 and 155315 (size off 18 % and 8 %, not scored); a spread cut to one page on 114157, 120419 and 100304 (reading errors 30.9 to 63.1 %, 13.0 to 38.7 %, 15.0 to 19.5 %); the band of 094826 cut off (7.0 to 13.1 %); the envelope taken for the note on 100942; the banknote 100824 cut (not scored) |
| ... mixed | 2 books (114130: reading errors 4.4 to 3.1 %, 42 mm narrower; 120328: 2 mm) |
| By group, judge choosing against rules | sheets A and C (21 scans): 2 worse; sheet B (9): none changed; sheet D (4): 1 lost; real documents: 4 better, 8 worse, 2 mixed. `eval_loop`: 2 better, 12 worse, 91 unchanged |
| (c) Pages found with a margin under 0 / under 0.05 / under 0.1 | 10 / 15 / 25 of 97 |
| The known wrong outlines among them | 162312 (−0.074), 191443 (−0.112), 094826's sibling fault (−0.074, here the rules are right and the judge wrong), 162334 (+0.025). Their page confidence is 0.68, 0.80, 1.00 and 0.73: the present mark (confidence under 0.7) flags one of the four |
| Not caught by the margin | a sheet 5 % too long (232919, +0.361); the five scans where no outline was chosen have no margin |

So the judge is not yet the chooser, and step 1 lands as the record only. **What is missing is
one evidence term: the sheet goes on.** The judge sees paper beyond a side only as the colour of
the rim's paper. It does not see a band of another colour that ends in an edge, the other page of
a spread in another light, or print and handwriting running on beyond a side, and it charges a
rim of two colours in full. Those are the scans the rules `carry`, `band`, `whole-sheet`,
`print-block` and `leaning` decide, and every scan the judge made worse but two (the note on the
envelope needs "one paper inside"; the three lost pages come from the trial's stand-in for the
confidence). The four it made better are four of the known faults, and no rule was added for them.

### Step 2, as built: outlines marked by eye, the weights refitted, the margin marks "to check"

- **The marks.** Every dev scan has its true outline, marked by eye on the main still and kept in
  the captures repository (`cases/<case>/outline_truth.json`): 67 sheets, 38 spreads, 2 marked
  unsure (095100, 201413). A book is the whole spread, page block only. The marks carry about 2
  to 5 mm of doubt, more on fanned book edges. FlattenKit does not read them.
- **The comparison.** Each pool now records where its picture lies in the photo (`photoMap`: the
  photo pixel shown at every 8th pixel of the search's picture, the surface lifted as the search
  saw it), and the take-the-other rules that fired (`rulesTaken`). `tools/outline_judge.py truth`
  carries each candidate's corners into the photo and compares them with the mark there: overlap
  (area shared over area covered by either) and the worst corner distance, in mm by the picture's
  own scale over the marked page. The way back, photo to picture, is not single-valued where the
  surface steps, so the comparison is made in the photo. Checked on four scans by drawing both
  outlines on the photo, and against `pageCorners` of `flatten.json`.
- **Right** means overlap 0.95 or more. A page not found counts as wrong. The outline compared is
  the rules' choice as the pool records it (before its sides are placed again on the unfolded
  sheet; with `pageCorners` instead the count is 69, not 72).

**The outline chosen on main, against the mark** (105 dev scans):

| | Right | Sheets A and C | Sheet B | Sheet D | Real documents |
|---|---|---|---|---|---|
| The rules' outline | 72 | 14 of 21 | 9 of 9 | 4 of 4 | 45 of 71 |
| The pool holds a right outline (the ceiling for any judge) | 90 | 14 | 9 | 4 | 63 |
| The judge's best, step 1 weights | 77 | 13 | 9 | 4 | 51 |
| The judge's best, weights refitted to the marks, counted on the fifth left out | 79 | 13 | 9 | 4 | 53 |

Overlap of the 97 pages found: lowest 0.45, tenth 0.91, quarter 0.95, median 0.97; 90 at 0.90 or
more, 47 at 0.97 or more. Worst corner: median 7 mm, three quarters under 12 mm, nine tenths under
23 mm. The 33 wrong: no page on 8 (095100, 100957, 122121, 171155, 171243, 171347, 172012, 172247);
far off on 7 (100824 0.64, the banknote; 162312, 162334 and 191443 about 0.5, a spread cut to one
page; books 114130, 114430 and 120419 about 0.89, cover boards taken in); near the line, 0.90 to
0.95, on 18: curled letters 083612, 083624, 083754, 083800 and 083806 (a curled strip cut off),
sheets C 143532, 143550, 155315, 232750, 233220, 233435 and 233545, books 114405, 114521, 154222,
172214, 191253 and 191547. No right outline is in the pool at all on 15 of the 33: six of the eight
with no page (all but the books 172012 and 172247), the curled 083754 and 083806, and the seven
sheets C (their best candidate overlaps 0.91 to 0.95). These need a better proposer, not a better judge.

**The weights** are now fitted to the marks, not to the rules: a logistic loss on the best right
candidate of each pool against its wrong ones, five folds within dev (fit on four fifths, count
on the rest), then fitted on all and rounded to a twentieth. Size and the mean side support weigh
more than before (0.70 and 0.90). `tableInside`, a term of step 1 (−0.30 there), fits to about
nothing (+0.02) and is kept at 0 for now: a candidate for removal.

**The mark "to check".** A margin under −0.10 (the judge would take a different outline by more
than that) now cuts the page's confidence by 0.6, recorded as the cut `thin-margin`, so the page
falls under the 0.7 that marks it "to check". Read only by the summary and the mark: no outline or
picture moves. Chosen by the test of the step on the 97 pages found (72 right, 25 wrong); the
margins are those of the run with the weights as built:

| Mark | Wrong outlines flagged | Right outlines flagged |
|---|---|---|
| Today: confidence under 0.7 | 3 (083800, 100824, 162312) | 0 |
| Margin under −0.10 alone | 4 (100824 −0.12, 162312 −0.16, 162334 −0.14, 191443 −0.17) | 0 |
| Both together, as built (`flatten.json` of the run) | 5: the three, and 162334, 191443 | 0 |
| Margin under −0.05 | 6 (also 143550 −0.06, 114130 −0.06) | 0 |
| Margin under 0 | 8 | 2 |
| Margin under 0.05 | 10 | 3 |

The thinnest margin of a right page is −0.030 (120328; −0.036 counted on its left-out fold).
−0.05 would flag two more wrong outlines, but the weights are fitted on these same scans and it
leaves 0.02 of room; −0.10 leaves 0.07. The 18 wrong outlines near the line (0.90 to 0.95) have
margins well above 0: the judge prefers them too, and the margin cannot see them. Version 0.16.

### Step 3, as built: the sheet goes on, and one paper inside

Two measures were added to the evidence, as terms of the one score, never as rules:

- **`sidesRunOn`**, per side: how far the two sides that meet it run on past it as edges of the
  photo (the lesser of the two shares of 25 mm beyond each corner that lie on an edge along that
  side's line). A sheet cut short at a band, a spine, a crease or print has its other sides running
  on; a true corner does not. Counted only where depth does not step down across the side.
  Weight −0.25.
- **`holdsASheet`**: the pool's best smaller candidate lying wholly inside this one (6 mm in,
  10 % to 75 % of its area) that is a sheet lying on what this one's rim is: lighter than what
  lies just outside it (under 0.85 of its paper's brightness), with that brightness the outer
  rim's own. Its value is that candidate's least side on an edge times the share of its outside
  that is not its paper. Weight −0.15. A page with a dark block printed on it holds none.

Tried and taken out: print on the paper beyond a side (the share of a strip 3 to 15 mm beyond the
side that is the paper's colour with print on it, in patches of 10 mm), meant to count against a
side cut short through print. It fitted as a reward, not a cost: the fanned page edges round books
read as print on paper beyond the true side. At weight 0 it was off and unproven, so its
measurement is not in the kit.

Property tests on made-up scenes: sheets with a band of colour or of paper in another light along
one end (the cut side runs on, the whole sheet and the overgrown one do not), a note on an
envelope (the envelope holds a sheet, the note does not, a page with a dark printed block does
not), and the mark from a thin margin. 425 tests pass. Cost: each candidate is measured a little
more (the new measure reads the photo beyond every side); not timed on a quiet machine.

**On dev**, the judge's top pick against the mark (weights as built; `outline_judge.py truth`):

| | Right | Sheets A and C | Sheet B | Sheet D | Real documents |
|---|---|---|---|---|---|
| The rules' outline | 72 | 14 | 9 | 4 | 45 |
| The judge, step 2 terms only, refitted (fifth left out) | 79 | 13 | 9 | 4 | 53 |
| The judge with the new terms, refitted (fifth left out) | 78 to 80 | 13 | 9 | 4 | 52 to 54 |
| The judge with the new terms, weights as built | 79 | 13 | 9 | 4 | 53 |

(78 to 80: the agreement term is read as the run wrote it, and it moves with the weights; two runs
gave 80 and 78.) Left out one at a time (counted on the fold left out): without `holdsASheet` the
note on the envelope 100942 is lost; without `sidesRunOn`, 100942 and the book 114248. Together
they add one or two right outlines, and do not yet do the work of the rules.

**The test of the step fails.** On the 15 scans where a take-the-other rule fired, the judge
(counted on the fold left out) is right on 9 (083115, 142518, 144735, 144857, 144939, 100304,
100942 `inner`, 154222, 171328) and not on 6: the band of 094826 is cut off (`carry`; overlap 0.99
to 0.86; right when the weights are fitted on all scans, so the fit is not yet stable there),
122121 has no page by the rules and a poor one by the judge, and four are near the line on both
sides (143550 0.91 to 0.90, 155315 0.94 to 0.93, 144909 0.95 to 0.94, 232750 0.95 to 0.94). The
books 162312 and 191443 and the two found before (172012, 172247) are right by the judge.

**The judge as chooser** (one dev run with the judge's best taken in each search, a local patch
that is not in the code; the page's final outline, `pageCorners`, against the mark, and the
reading errors of `eval_loop`): 14 scans change, all real documents; sheets A, B, C and D none.

| Case | Against the mark (overlap) | Reading errors (%) | |
|---|---|---|---|
| 100824 the banknote | 0.64 to 0.96 | not scored | better |
| 114130 book | 0.88 to 0.92 | 4.4 to 3.0 | better |
| 122121 | no page to 0.60 | not scored | better |
| 172012 book | no page to 0.97 | 4.9 to 0.5 | better |
| 172247 book | no page to 0.98 | 30.9 to 0.6 | better |
| 162312, 162334, 191443 books | about 0.5 to 0.96, 0.97, 0.99 (the whole spread) | not scored | better |
| 083624 curled letter | 0.94 to 0.88 | 7.5 to 9.9 | worse |
| 083800 curled letter | 0.91 to no page | 39.3 to 53.9 | worse |
| 094826 | 0.99 to 0.87 (the band cut off) | 7.0 to 13.1 | worse |
| 100942 | 0.85 to 0.35 (the envelope, not the note) | not scored | worse |
| 114157 book | 0.90 to 0.49 (one page of the spread) | 30.9 to 62.5 | worse |
| 120419 book | 0.86 to 0.46 (one page of the spread) | 13.0 to 38.7 | worse |

Right by the final outline: the rules 69 of 105, the judge 74 (sheets A and C 16 and 16, B 9 and
9, D 4 and 4, real documents 40 and 45). Six scans are worse by case, so the judge does not choose
in this pull request. In the run, 100942 and the two spreads 114157 and 120419 go wrong in the
second search, on the outline's own plane, though the pool of the first search ranks the right
outline first on 100942: the judge's choice in one search moves the plane of the next, which the
pool count above does not see.

### Step 5 in part, as built: a proposer of the paper's four corners (no picture changes)

Step 3's test cannot pass while the pool holds no right outline, so the proposer for sheets with
no four clean lines was built ahead of step 4. First the 15 dev scans with no right candidate
were looked at one by one (the mark carried into the search's picture, each side's distance from
the nearest candidate's side):

| Cases | What they are | Best in the pool | Why no candidate is right | Kind |
|---|---|---|---|---|
| 083754, 083806 | letters with a curled end | 0.93, 0.91 | The lift of the search's picture falls short at the lifted corners, so the true four corners are far off square there (opposite sides 309 and 382 mm, 310 and 342 mm), beyond the search's limit on corner angles; the curled side bows inside the line between its corners. Line outlines lie 25 to 100 mm inside at the lifted corner. | no such outline proposed |
| 143532, 143550, 155315 | sheets C folded in thirds, the ends standing up | 0.94, 0.91, 0.95 | The sides kink at the folds; the mark joins the four corners. Straight lines along the kinked sides lie 3 to 30 mm inside, always inside. | a steady gap, one direction |
| 232750, 233220, 233435, 233545 | crumpled sheets C | 0.94 each | The sides bow; lines along them lie 2 to 13 mm inside on most sides. The same gap, smaller, and near the mark's own doubt (2 to 5 mm). | a steady gap, partly the mark's doubt |
| 171155, 171243, 171347 | open books | 0.90, 0.83, 0.93 | The far side is an arch of low contrast, never traced as a line; candidates end at a line of text or a plank of the table. | true side never traced |
| 122121 | a spiral-bound cover full of pictures | 0.87 | The spiral side is never traced as a line, and the cover has no one paper colour. | true side never traced |
| 095100 | a sign over a cone, one corner hidden | 0.92 | The mark is unsure (its own note). | within the mark's doubt |
| 100957 | a round coaster | 0.87 | The mark is a square about a circle; any turn of it is as right. | within the mark's doubt |

In none of the 15 was the right outline made and then dropped from the 400 kept: the pool's
nearest sides to the true sides are the best candidate's own. There is no steady error of scale
or of the lens: the gaps are all inside, on sides that are not straight.

**What was built** (`OutlineProposers.swift`). One proposer, `paper-region`, into the same pool:
for each of the pool's four best different outlines, the paper it lies on is grown as a region on
a grid of 3 mm cells (a cell's colour is its paper's, the pixel three quarters of the way up by
brightness; the paper's colour is the middle colour of a band 2 to 12 mm inside the outline;
cells join when both are that paper in its own light, or when one is no sudden change from the
next, by `PaperModel`), and the four corners of the region's hull are a candidate (corners of the
hull are taken away, least area first, until four are left). A region of more than 0.7 of the
picture is the table and proposes nothing; one under 50 mm square proposes nothing. The judge
measures the candidate like any other. In the agreement term it is no witness for the others,
and its own witnesses are those of the outline it was made from (`madeFrom`): an outline grown
from a proposer's best agrees with that best by its making, which is no evidence. The pool does
not feed the rules, so the rules choose as before.

Not built: a proposer from the height map alone (a raised thing with no paper colour: 122121, one
scan), and nothing for the two scans whose marks are in doubt.

**The ceiling** (a right outline in the pool, of 105): 90 to **100** (sheets A and C 14 to 20 of
21, sheet B 9 of 9, sheet D 4 of 4, real documents 63 to 67 of 71). Newly right: 083754, 083806,
143532, 143550, 155315, 232750, 233435, 233545, 171155, 171347, each at 0.96 to 0.98, so not far
over the line. Still none: 095100 (0.92), 100957 (0.87, no region), 122121 (0.87), 171243 (0.93:
the region takes in the arch of the far page, the mark is the chord), 233220 (0.948).

**The judge, re-measured** (`outline_judge.py truth`; top pick right, of 105):

| | Right | Sheets A and C | Sheet B | Sheet D | Real documents |
|---|---|---|---|---|---|
| The rules' outline | 72 | 14 | 9 | 4 | 45 |
| The judge, weights as built, pool of main | 79 | 13 | 9 | 4 | 53 |
| The judge, weights as built, pool with the proposer | 79 | 13 | 9 | 4 | 53 |
| Refitted, fifth left out, pool of main (the fit of step 2) | 78 | 13 | 9 | 4 | 52 |
| Refitted, fifth left out, pool of main (the new fit) | 75 | 13 | 8 | 4 | 50 |
| Refitted, fifth left out, pool with the proposer (the new fit) | 75 | 13 | 9 | 4 | 49 |

The weights were not changed. The fit of step 2 (a logistic loss) fell apart once right outlines
that the terms cannot reach were in the pool (55 right on the fold left out), so the script's fit
is now a smooth count of the pools whose best right candidate beats its hardest clearly wrong
one (overlap lower by 0.02 or more), held near the kit's weights. On main's pool it does worse
than the old fit (75 against 78), so its numbers are a floor, not a gain. With the kit's weights
the judge's best is as near the mark as on main in every search of every scan but two: 144939
(a region, right either way) and the banknote 100824 (a region of part of the note, 0.45 against
0.53, wrong either way). So the judge is where it was: the ceiling rose by ten and the top pick
by none. (A build in which a region counted every line proposer as a witness gave 80, with the
book 171347 right by its region and a region taken on 17 scans; that was the agreement term
favouring an outline for agreeing with the one it was grown from, and it was put right.)

**Why the judge does not take the new candidates.** On the ten pools with a newly right outline
the judge takes it on none. The right outline loses to the line outlines inside it by 0.03 to
0.94 of score: on `meanSideSupport` (0.1 to 0.4 lower: the line between two corners of a bowed
side has no edge under it), on `offSquare` (the true four corners are 5 to 14° off square in the
search's picture) and a little on `rimOneColour`. The evidence presumes straight sides that meet
square. Three terms were tried against this in the script, on the dev marks, and none was kept:
support by "the paper's rim follows the side" (a bowed side supported by the region's rim), "paper
beyond the outline" (the share of the region's hull outside the candidate) and relief on
`offSquare` where the rim follows. On an earlier build of the proposer the best gave 79 against
76 on the fold left out, the others 72 to 78: a gain of one to three scans on 105, not to be
trusted, and "paper beyond the outline" cost right book outlines where the region leaks onto the
facing page. No term was added, so none sits in the kit at weight 0.

**The test of step 3 still fails.** On the 15 scans where a take-the-other rule fired the judge
with the kit's weights is right on the same 9 as before and wrong on the same 6 (143550 0.90,
144909 0.91, 155315 0.93, 094826 0.86, 122121 0.61, 232750 0.94). Counted on the fold left out
it is wrong on 7 (those and 100942). On 143550, 155315 and 232750 the right outline is now in
the pool and not taken.

**The judge as chooser, again** (one dev run with the judge's best taken in each search, the same
local patch, not in the code; against a run of this build with the rules choosing): 14 scans
change, all real documents; sheets A, B, C and D none.

| Case | Against the mark (overlap) | Reading errors (%) | |
|---|---|---|---|
| 114130 book | 0.88 to 0.92 | 4.4 to 3.0 | better |
| 122121 | no page to 0.60 | not scored | better |
| 172012 book | no page to 0.97 | 4.9 to 0.5 | better |
| 172247 book | no page to 0.98 | 30.9 to 0.6 | better |
| 162312, 162334, 191443 books | about 0.5 to 0.96, 0.97, 0.99 | not scored | better |
| 083624 curled letter | 0.94 to 0.88 | 7.5 to 9.9 | worse |
| 083800 curled letter | 0.91 to no page | 39.3 to 53.9 | worse |
| 094826 | 0.99 to 0.87 | 7.0 to 13.1 | worse |
| 100824 the banknote | 0.64 to 0.46 | not scored | worse (better before the proposer: 0.64 to 0.96) |
| 100942 | 0.85 to 0.35 | not scored | worse |
| 114157 book | 0.90 to 0.49 | 30.9 to 62.5 | worse |
| 120419 book | 0.86 to 0.46 | 13.0 to 38.7 | worse |

Right by the final outline: the rules 69 of 105, the judge 73 (sheets A and C 16 and 16, B 9 and
9, D 4 and 4, real documents 40 and 44). Better 7, worse 7, none mixed. Seven scans are worse by
case, so the rules still choose: no version bump and no new picture baseline. The proposer cost
the trial one scan: on the banknote the judge now takes a region of part of the note in the first
search (more of its sides on an edge, a rim of one colour).

What the judge lacks on the six that were worse before, from the terms of its best against the
right outline in each search:

- **083624** (curled letter). The right outline has less of its sides on an edge (the curled side
  bows: `meanSideSupport` 0.07 to 0.09 lower) and is further off square in the picture (0.07).
  Lacking: support for a side that is not straight, the same as for the new candidates above.
- **083800** (curled letter). In the first search the judge's best is better than the rules'
  (0.90 against 0.65), and then no page comes out: the path after the first search (the second
  search and the checks) is the rules' and does not carry the judge's outline. Not a term; step 6.
- **094826** (a coloured band at one end). The outline without the band wins by 0.002:
  `rimOneColour` rewards it (0.07) more than `sheetRunsOn` and `size` cost it (0.045, 0.034).
  Lacking: that the band is at the sheet's own height with no step, and ends at an edge with the
  table beyond: the region term of step 3's plan, of which only the sides running on was built.
- **100942** (a note on an envelope). On the first plane the envelope wins by `size` (0.21) and
  `holdsASheet` counts nothing there; the search on the judge's plane then sees the envelope
  only. On the rules' second plane the judge is right. Lacking: the smaller sheet seen in the
  first search.
- **114157, 120419** (book spreads). One page wins over the spread: `stepsInside` counts the
  gutter against the spread (0.08, 0.12) and `size` gives back 0.09. Lacking: telling a gutter,
  which both pages run down into, from a step between two things.

Each is one or two scans, and a term for any one of them would be fitted to it. None was added.

**Checked.** 431 tests pass (six new: the hull, the four corners, random sheets with one or two
bowed sides get their four corners at 0.95 or more, no region where the table is the paper's
colour, the region grown from an outline inside the sheet, the paper-region's witnesses). Every
dev `flattened.jpg` is the same bytes as `tools/baselines/dev-main-6cf2720.sha1` (0 of 105
differ). `flatten.json` differs in `outlineMargin` on one scan (100824, −0.123 to −0.199, marked
"to check" before and after) and in nothing else but times; the mark "to check" flags the same
five wrong pages and no right one; every reading and geometry score of `eval_loop` is the same.
Cost: the page search took 0.41 s a scan before and after (the analyser's `region` time, 105 dev
scans one at a time, twice each, the machine not wholly idle: 43.9 and 42.6 s in all on main,
45.5 and 41.9 s with the proposer; timed on the build before the last change to the agreement
term, which adds no work). The difference is under what two runs of one build differ by. Not
run: held-out, the Mac, the phone.

### The side of a sheet that does not lie flat, as built (no picture changes)

The evidence presumed straight sides that meet square, so the judge took none of the ten right
outlines the `paper-region` proposer made available. One change to how a side is measured, not
a term for each fault:

- **How far a side may bow** (`sideBowMM`, per side). The heights just inside a side are read
  along it. Along the side of a sheet that lies flat they are a straight line, level or leaning.
  A side may leave the line between its two corners by 2 mm for each mm the heights leave their
  own straight line (`bowPerOffFlatMM`), by 30 mm at most (`mostBowMM`), and by nothing where the
  heights are a straight line or are not known. A flat sheet's side is measured exactly as before.
- **The side is a path.** Within that reach the side is the path of edge pixels from one corner
  to the other with the most of its length on an edge (found over the photo's edge map, a pixel
  sideways for every three along at most, starting and ending on the line at the corners). The
  share of the side on an edge is the path's, and every measure across the side is taken across
  the path: the paper's colour inside the rim, the colours just beyond and 12 mm beyond, the step
  in height. A side never loses by being allowed to bow, and an outline lying some mm off a
  parallel edge is not carried onto it whole, because it must come back to its corners.
- **A corner is held square beyond the bow.** A side that may bow by b mm may be turned in the
  picture by the angle b over its length; a corner counts as off square only beyond the turn of
  its two sides (`offSquareBeyondBowDeg`, which the `offSquare` term now reads).

Tried on the way and not built: squareness of the corners lifted into three dimensions by the
height map (the same angles within a degree on the scans in question: the picture is already
lifted by those heights, and where the lift falls short the heights fall short too); one fixed
reach of 12 mm for every side with no relief at the corners (82 with the kit's weights, 76 on
the fold left out); the path with the colours still read across the straight line (81 and 77);
3 and 5 mm of bow for each mm off flat (81 and 80, 80 and 78). The
weights were not changed. No term was added, and none is at weight 0 beyond `tableInside`.

**The judge, re-measured** (`outline_judge.py truth` on a full dev run; top pick right, of 105):

| | Right | Sheets A and C | Sheet B | Sheet D | Real documents |
|---|---|---|---|---|---|
| The rules' outline | 72 | 14 | 9 | 4 | 45 |
| The judge, weights as built, before | 79 | 13 | 9 | 4 | 53 |
| The judge, weights as built, with the side model | 81 | 16 | 9 | 4 | 52 |
| Refitted, fifth left out, before | 75 | 13 | 9 | 4 | 49 |
| Refitted, fifth left out, with the side model | 81 | 17 | 9 | 4 | 51 |

By case, with the kit's weights: six picks become right (the paper's four corners on 143532,
143550, 171155 and 171347, where the pick moves from 0.94, 0.90, 0.44 and 0.91 of overlap to
0.96 or 0.97; line outlines on the curled letter 083624 and on 144909, by the corner rule) and
four stop being right, each for an outline near the line (the note 100942 0.98 to 0.94, the
books 120419 0.97 to 0.91, 154432 0.96 to 0.945, 191253 0.97 to 0.94). The mean overlap of the
top pick goes from 0.945 to 0.952, picks at 0.93 or more from 87 to 91, picks under 0.80 from 4
to 3. Of the ten newly available outlines the judge now takes four. On four more (155315, 232750,
233435, 233545) the right outline is 0.03 to 0.12 of score behind, where it was 0.4 to 0.7
behind, and loses to a line outline of about 0.94 that it nearly coincides with. On the curled
letter 083754 it is still 0.41 behind (1.25 before): one of its sides has no edge under it even
as a path, and `stepsInside` counts against it. On 233435 the heights along the bowed side are
a straight line within a millimetre, so that side may not bow at all: a crumpled sheet's side
can be pulled in without being lifted, which this model does not see. The pool's ceiling is 99 in the search that gave the outline (100 before; 100 in
any search): the region's seeds are the pool's best by score, and on the curled letter 083806
they are now others, so its right outline is proposed in the other search only.

**The mark "to check"** (a margin under −0.10) changes on one scan, 143550: its margin goes
from −0.06 to −0.19, because the judge now prefers the paper's four corners (0.965) to the
outline the search chose (0.91). By the count of step 2 (the search's outline against the mark)
that is 6 of the 25 wrong outlines flagged and none of the 72 right ones, 5 and none before. By
the page's final outline it is a right page flagged: the later stages place that outline's sides
again and the page comes out at 0.98. So the mark is right about the search and wrong about the
page there; the other five flagged pages are wrong either way. The thinnest margin of a page
that is right by the search's outline is −0.014 (100942).

**The test of step 3 still fails**, by less. On the 15 scans where a take-the-other rule fired
the judge with the kit's weights is right on 10 (9 before) and wrong on 5: 155315 (0.945),
232750 (0.94), 094826 (0.86, the band), 100942 (0.94, now) and 122121 (0.66, no right outline
in the pool); 143550 and 144909 are now right. Counted on the fold left out it is wrong on 5
(7 before): 094826, 100304 (0.48), 100942 (0.34), 122121, 232750.

**The judge as chooser, a third time** (one dev run with the judge's best taken in each search,
the same local patch, not in the code; against a run of this build with the rules choosing): 17
scans change, 16 real documents and one sheet C; sheets A, B and D none.

| Case | Against the mark (overlap) | Reading errors (%) | |
|---|---|---|---|
| 114130 book | 0.88 to 0.92 | 4.4 to 3.0 | better |
| 122121 | no page to 0.66 | not scored | better |
| 171155 book | no page to 0.96 | 48.4 to 3.7 | better (new: the paper's four corners) |
| 172012 book | no page to 0.96 | 4.9 to 0.5 | better |
| 172247 book | no page to 0.98 | 30.9 to 0.6 | better |
| 162312, 162334, 191443 books | about 0.5 to 0.96, 0.97, 0.99 | not scored | better |
| 143550 sheet C | 0.98 to 0.98 | placement 1.30 to 1.10 mm | better, a little |
| 083612 curled letter | 0.94 to 0.94 | 9.3 to 13.7 | worse (new) |
| 083624 curled letter | 0.94 to 0.94 | 7.5 to 8.0 | worse, a little (0.94 to 0.88 before) |
| 083800 curled letter | 0.91 to no page | 39.3 to 53.9 | worse |
| 094826 | 0.99 to 0.87 | 7.0 to 13.1 | worse |
| 100824 the banknote | 0.64 to 0.46 | not scored | worse |
| 100942 | 0.85 to 0.35 | not scored | worse |
| 114157 book | 0.90 to no page | 30.9 to 6.5, and marked no page | worse |
| 120419 book | 0.86 to 0.46 | 13.0 to 38.7 | worse |

Right by the final outline: the rules 69 of 105, the judge 74 (73 before; sheets A and C 16 and
16, B 9 and 9, D 4 and 4, real documents 40 and 45). Better 9, worse 8. Eight scans are worse by
case, so the rules still choose: step 4 is not built, no version bump, no new picture baseline.
The side model moved one scan to better (171155) and none of the old seven off the worse list;
083612 joins it.

**Not covered by the side model**, and not given a term each: the gutter of a spread counted by
`stepsInside` as a step between two things (114157, 120419; a book's two pages may lie at
different heights, so a valley with both sides running into it is not what the heights always
show); the band of 094826; the note on the envelope 100942; the path after the first search
(083800, step 6).

**Checked.** 433 tests pass (two new, over random made-up sheets: a side bows only where the
heights say the sheet is not flat, is then on the edge with the paper inside and the table
beyond, no side loses by it, and an outline 16 mm out on the table is not carried onto the edge;
a corner is held square in full on a flat sheet and only beyond the bow on a lifted one). Every
dev `flattened.jpg` is the same bytes as `tools/baselines/dev-main-6cf2720.sha1` (0 of 105
differ). Every score of `eval_loop` is the same; one scan's record changes, 143550, now marked
"to check" (confidence 0.92 to 0.55, see above). Cost: the page search
takes about 0.2 s a scan longer, 0.36 s to 0.55 s (the analyser's `region` time over the 105
dev scans one at a time, twice each on the same machine: 36.3, 35.4, 38.6 and 38.1 s in all
before; 57.2, 60.7, 60.6 and 54.2 s with the side model). Each candidate's sides read the edge
map across their whole reach, up to ten times the pixels of the straight line; two attempts to
make that cheaper (no call for rounding or for the angle) gained nothing measurable and were
taken out. Not run: held-out, the Mac, the phone.

### The gutter of a spread, and what the judge gets wrong, case by case (version 0.18; no picture changes)

The eight scans the judge as chooser made worse, and the five of step 3's test it failed, were
taken one by one to a cause: evidence that is missing, evidence that is wrong, no right
candidate, or a stage after the choice that loses or spoils a right pick. (Overlaps are with
the mark; "first search" is the search on the plane of the middle of the view.)

| Case | What the judge takes | Right by the mark? | Cause | Kind |
|---|---|---|---|---|
| 114157 book | one page of the spread in both searches (0.46); then no page | no | `stepsInside` counted the gutter in full against the spread: steps 0.38 of the perimeter long, every one of them along the gutter | wrong evidence; **put right here** |
| 120419 book | one page in the first search (0.46) | no | the same (0.44 of the perimeter, all at the gutter) | wrong evidence; **put right here** as far as the rules' own outline (the spread with its cover boards, 0.90) |
| 094826 a band at one end | the sheet less its band (0.86), ahead by 0.002 of score | no | `sheetRunsOn` does bite (the cut side's neighbours run on, 0.73) and so does `size`; `rimOneColour` holds the band against the whole sheet by more (0.07). Nothing says the band is the sheet's own | missing evidence |
| 100942 a note on an envelope | the envelope in the first search (0.35); on the rules' second plane an outline of the note a few mm off (0.94) | no | `holdsASheet` counts nothing: its test that what lies round the note is the envelope's own rim compares brightness by a share of the envelope's, and the envelope is dark (59 against 73 grey levels, the limit 16 % of 59). With that put right the envelope is charged, and other outlines of the envelope that cut close to the note, and so hold no sheet, still lead the note by 0.09 on `size` | missing evidence |
| 100824 a banknote | a `paper-region` of part of the note in the first search (0.45) | no | the part has a rim of one colour (0.07) and straighter sides (0.06); the sides of its cut side run on (0.73), but the heights read a step of 10 mm across that side (the note does not lie flat), and a side with a step down is taken as an end. The region was grown from a line outline of the same part, so it is not the proposer's fault | wrong evidence (a step read across a bend) |
| 083800 curled letter | an outline too long at the curled end in the first search (0.89; the rules' first choice there is 0.65, their final one 0.90); then no page | no; a right one (0.95 to 0.97) is in the pool, 0.15 to 0.2 behind: one of its sides has an edge under 0.43 of it even as a path | then the pick's own plane is within 0.6° and 2.3 mm of the first, so there is no second search; the check after unfolding refuses the outline (opposite sides 7 % apart) and nothing else is tried | missing evidence, then a stage after the choice (no second candidate is tried; step 6) |
| 083612 curled letter | the whole sheet in both searches (0.95; the rules' 0.91) | yes | the fit that follows models the longer sheet as four panels where it gave the shorter one a smooth curve (residual 0.9 to 1.7 mm); the final outline is 0.94 either way and the reading errors go from 9.3 to 13.7 % | a stage after the choice (the surface fit) |
| 083624 curled letter | the whole sheet (0.96; the rules' 0.93) | yes | the same: four panels for a curve, residual 0.9 to 1.4 mm, reading errors 7.5 to 8.0 % | a stage after the choice (the surface fit) |
| 155315 sheet C in thirds (step 3) | a line outline (0.945) | by 0.005 not | the paper's four corners (0.97) are 0.05 to 0.06 behind: the folds count as steps inside (0.03 of the perimeter), and the line outline has more agreement | within the mark's doubt |
| 232750 crumpled sheet C (step 3) | a line outline (0.943) | by 0.007 not | the four corners (0.966) are 0.03 to 0.12 behind: one bowed side has paper beyond it on a sixth of its length | within the mark's doubt |
| 122121 spiral cover (step 3) | 0.66 | no | no right outline in the pool (best 0.87) | no candidate |

(094826 and 100942 are in both lists.) So of the eight, the judge picked wrong on six and right
on two; on the two it picked right the surface fit, not the hand-over, spoils the page, and on
083800 a wrong pick becomes no page because nothing else is tried.

**What was built.** One change to the evidence, by the kind of thing outlined, and two
housekeeping changes:

- **A gutter is no step inside** (`stepsAtAGutter`). An open book or a sheet folded in two is two
  halves of one paper meeting along a gutter: a step or valley in the heights running across the
  outline between two opposite sides, near the middle. The steps inside are laid out across the
  outline (each by its share of the way from one side to the opposite one, for both pairs of
  sides); the gutter's steps are those in the one band 30 mm wide (`gutterBandMM`), its middle
  within a tenth of the width of the outline's middle (`gutterOffMiddleShare`), that holds the
  most steps more than the two strips beside it. A gutter lies along its band with nothing
  beside it; the end of a sheet seen from the other pair of sides crosses the band and fills
  the strips as well, so it is no gutter. The `stepsInside` term reads the steps less the
  gutter's. No weight changed.
- **`tableInside` is taken out**, with its measurement (a grid over the inside of every
  candidate). It sat at weight 0 since step 2. Tried again here at −0.1 and −0.3: three pools
  fewer right with the kit's weights, and 133 against 137 of 185 on the fold left out. Left
  in the fit it gains nothing either: 78.0 scans right on the fold left out, the mean of six
  ways of dealing the scans into folds, against 78.2 without it.
- **Each side is measured once.** How far a side may bow, its path, the colours either side of
  it and the step across it depend on the side alone, and the outlines of one search share
  their sides (about 2000 sides in a pool, under half of them different). They are now kept by
  side for the scene (`SideMeasures`). Every pool of the 105 dev scans is the same bytes with
  and without it.

**Tried and not built** (each measured on the pools of the dev scans, all 185 searches):

- *What lies beyond a side is the table's* (the colour beyond the other three sides), to make
  `sheetRunsOn` count only where the sheet goes on into something that is not the table, with
  or without the gate on a step down: 136 to 140 pools right against 141, 134 to 137 on the
  fold left out against 136. The table's colour is not one colour (wood grain): on 094826 no
  side reads as table.
- *`sheetRunsOn` counted across a step down too*: three pools fewer.
- *The rim's one colour taken side by side* (a band along one side is then one colour): six pools
  come right, 094826 among them, and seven go wrong.
- *`holdsASheet` with the envelope's test in any light*: 100942 does not come right (above),
  and a book's page then counts as a sheet lying on the spread (170924 lost).
- *A `paper-region` only where the region covers its seed*: the banknote's region covers its seed.
- *Other weights*: each weight was moved alone over a wide range; none gives more than two
  pools of 185 net. The weights stay.

**The judge's top pick** (`tools/outline_judge.py truth`, 105 dev scans, the pool of the search
that gave the outline; right is an overlap of 0.95 or more with the mark):

| | All | Sheets A and C | Sheet B | Sheet D | Real documents |
|---|---|---|---|---|---|
| The rules' outline | 72 | 14 of 21 | 9 of 9 | 4 of 4 | 45 of 71 |
| The judge, the kit's weights | 81 (81 before) | 16 | 9 | 4 | 52 |
| The judge, refitted, counted on the fifth left out | 80 (81 before) | 16 | 9 | 3 | 52 |
| A right outline is in the pool | 99 (100 in any search) | 20 | 9 | 4 | 66 |

**The gutter does not move the count on the fold left out, and that is said plainly.** The 81
before was with `tableInside` in the fit; with it out and nothing else changed the same split
gives 78, and the gutter then 80. Over six ways of dealing the scans into five folds the mean
is 78.2 before and 78.2 after (78, 78, 76, 77, 80, 80 and 80, 77, 77, 76, 80, 79); over all 185
searches 135 and 135. What the gutter does earn, with no weight touched: one pool more right
of the 185 (142 against 141; 114157's first search, the spread in place of one page), the pick
of 120419's first search from one page (0.46) to the spread with its boards (0.90), a mean
overlap of the pick on the fold left out of 0.946 against 0.942, and the refitted weight of
`stepsInside` at −1.34 where it fitted the wrong way before (+0.21 to +0.23, steps inside
counting *for* an outline). It is kept on those, and on the chooser trial below, where both
books leave the worse list; it is not kept on the count it was asked to move.

**Step 3's test still fails.** Of the 15 scans a take-the-other rule decides, the judge with
the kit's weights is not right on the same 5 (155315 0.945, 232750 0.943, 094826 0.861, 100942
0.941, 122121 0.661); on the fold left out on 4 (155315, 232750, 100942, 122121; 5 before:
094826 and 100304 in place of 155315).

**The judge as chooser, a fourth time** (one dev run with the judge's best taken in each search
where it overlaps the rules' outline under 0.9, the same local patch, not in the code; against
a run of this build with the rules choosing): 14 scans change, 13 real documents and one sheet
C; sheets A, B and D none.

| Case | Against the mark (overlap) | Reading errors (%) | |
|---|---|---|---|
| 114130 book | 0.88 to 0.92 | 4.4 to 3.0 | better |
| 122121 | no page to 0.66 | not scored | better |
| 172012 book | no page to 0.96 | 4.9 to 0.5 | better |
| 172247 book | no page to 0.98 | 30.9 to 0.6 | better |
| 162312, 162334, 191443 books | about 0.5 to 0.96, 0.97, 0.99 | not scored | better |
| 143550 sheet C | 0.98 to 0.98 | placement 1.30 to 1.10 mm | better, a little |
| 083612 curled letter | 0.94 to 0.94 | 9.3 to 13.7 | worse (the judge's pick is right; the surface fit) |
| 083624 curled letter | 0.94 to 0.94 | 7.5 to 8.0 | worse, a little (the same) |
| 083800 curled letter | 0.91 to no page | 39.3 to 53.9 | worse |
| 094826 | 0.99 to 0.87 | 7.0 to 13.1 | worse |
| 100824 the banknote | 0.64 to 0.46 | not scored | worse |
| 100942 | 0.85 to 0.35 | not scored | worse |

Right by the final outline: the rules 69 of 105, the judge 73 (sheets A and C 16 and 16, B 9
and 9, D 4 and 4, real documents 40 and 44). Better 8, worse 6 (9 and 8 before). The two books
114157 and 120419 are off the worse list and now come out as with the rules. 171155 is off the
better list by the trial's own rule, not by the judge: its pick is still right (0.97), but now
overlaps the rules' outline by 0.9 or more, so the trial keeps the rules' corners, and those
fail the check after unfolding as before. (Taking the judge's corners unless the overlap is
0.98 or more was tried on fast runs only: 44 scans change, 15 better and 7 worse by the mark,
171155 and 171347 found. Not taken up.) Six scans are worse by case, so the rules still
choose: step 4 is not built and there is no new picture baseline.

**Still open**, each with its cause above: the band of 094826 and the note on the envelope
100942 (evidence that is missing: nothing says a band at the sheet's own height is the sheet's,
and nothing sees a smaller sheet on a dark one); the banknote 100824 (a step read across a
bend); 083800 (no second candidate tried; step 6); 083612 and 083624, where the judge is right
and the surface fit that follows does worse with the better outline (a fault of the fit, to be
taken up there, not in the judge). 155315 and 232750 are within the mark's doubt: more marked
scans, or a mark with a band of doubt, would settle them, not a term.

**Checked.** 435 tests pass (two new, over random made-up spreads: the gutter of a spread,
down or across, is no step inside, the spread outscores either of its pages, and a page with a
strip of the next is still charged its steps; a side shared by two outlines is measured the
same in each). Every dev `flattened.jpg` is the same bytes as
`tools/baselines/dev-main-6cf2720.sha1` (0 of 105 differ). Every score of `eval_loop` is the
same, every page's confidence, and the mark "to check" on every scan (the same six flagged).
What changes in the records is the margin behind the mark, on six scans: 114430 (+0.011 to
+0.032), 114521, 170924, 171822, and two that were flagged and stay flagged, 162334 (−0.15 to
−0.28) and 191443 (−0.13 to −0.31). The version is 0.18 for that: the number the mark is cut
from has changed, so on a scan outside the dev set the mark may change, though it does on none
here. Cost: the page search is about 0.12 s a scan quicker than before, 0.52 s to 0.40 s (the analyser's `region` time over the 105 dev scans one at a time, twice each on the same machine: 55.7 and 53.8 s in all before; 41.4 and 42.1 s now), from measuring each side once and from the grid over the inside that went with `tableInside`. Of the 0.2 s the side model added (0.36 s before it) about two thirds are back; the pools are the same bytes with and without the side cache, so no result moved for it. Not run: held-out, the Mac, the phone.

### Open books: the judge chooses the outline of a spread (version 0.21; pictures change)

Thirty-two scans were added to the set on 17 December, most of them open books: 16 to dev (2
flat mail, 14 books) and 16 held out, which were not opened. Dev is 121 scans, 48 of them books.

**The 16 new dev scans as main left them** (the final outline against the mark):

| Case | Main's outline | Cause |
|---|---|---|
| 134519 book | no page | every outline of the rules is refused for a step in the heights inside it (a deep gutter). The pool holds the spread; the judge's best is 0.93 |
| 182806 book | no page | the rules' best is one page: the fore-edge side is discounted because the block of page edges beyond it is paper-coloured, and the gutter is the strongest line. It scores under the least a search accepts. The judge's best is the spread (0.95) |
| 134555, 160524 books | one page (0.54, 0.48) | the rules take one page; the judge's best is the spread, ahead by 0.24 and 0.19 of score |
| 182835 book | 0.92, marked "to check" | the rules take one page in the first search (0.48) and a loose outline of the spread in the second; the judge's best in the first is the spread (0.97) |
| 134510, 182509 books | 0.93, 0.94 | the spread, short of the mark by the block of page edges at the fore-edge, which the mark includes; within the mark's doubt |
| 123917 flat mail | 0.53 | a laptop's lid beside the sheet is taken in. The judge agrees with the rules: the larger outline wins on size and rim, and `holdsASheet` counts nothing because the sheet reaches the lid's own ends. Evidence that is missing; not put right here |
| the other 8 (7 books, 1 flat mail) | 0.95 to 0.97 | right |

(On the Mac 182443 was reported as no page and 182835 as one page; on Linux main finds both by
its second search. The Mac was not run here.)

So of the three things a thick book adds, the deep gutter breaks the rules' check for a step
inside (no page), the block of page edges at the fore-edge breaks their weighing of the sides
(one page, or one page too weak to accept), and the arching pages break nothing by themselves
(the side model takes the bow). **No proposer was missing**: a right outline of the spread is in
the pool on 45 of the 48 books, and on every new book but 182806, where the best is 0.949. The
fault is in who chooses.

**What was built.**

- **A gutter is a valley** (`gutterValley`, evidence, no weight). `stepsAtAGutter` (version
  0.18) finds a gutter only where the heights step from one cell to the next, which a minority
  of books show. A bound book's gutter is a valley whatever its slope: along a line across the
  outline near its middle, the height is at least 3 mm (`gutterValleyDeepMM`) under the median
  height of both shoulders, 20 to 40 mm to either side (`gutterShoulderMM`). The evidence is the
  share of that line so placed, for the best line within a tenth of the width of the middle,
  across either pair of sides. It reads near 1 on the thick and bound books and 0 on booklets
  and spiral books that lie flat. Two dev sheets that are no books read 0.89 to 0.94 (084110, 142234)
  and so are of the class; on both the judge's first outline is the rules' own, and nothing
  changes.
- **A spread is the judge's to choose** (`isASpread`: the valley along 0.75 or more of the
  middle, `spreadGutterShare`; the switch `judge-spread`). After the judge has scored a search's
  pool, where its first outline is a spread and is another outline than the rules' (overlap
  under 0.9, or the rules have none), it is the search's outline (`OutlinePool.spreadToTake`,
  `judgeChose` in the record). Its confidence comes from its lead over the best different
  outline: the least a search accepts with no lead, 1 from a lead of 0.10 on
  (`OutlinePool.sureMargin`). The checks after the fit and the mark "to check" then act on it as
  on any outline. This is step 4 for one class, and the class is a thing the judge measures in
  the heights, not a list of scans. The limit 0.75 was not tuned to the count: 0.5 to 0.9 give
  the same 15 scans.

**Tried and not built.**

- *A spread proposer*: not needed, the pool holds the spread.
- *A step down that rises again is a valley's wall and no end of the sheet* (for 182835, where the
  gutter side of one page reads as a step down of 13 mm): the judge's count stays at 89 with the
  kit's weights and 89, 89 and 90 on the fold left out at three depths, and two to four pools
  fewer hold a right first choice. No gain; not merged.
- *The drop beyond a side measured to 40 mm*: the two pages lie at different heights; unreliable.

**The judge's top pick** (`tools/outline_judge.py truth`, 121 dev scans, the pool of the search
that gave the outline; right is an overlap of 0.95 or more with the mark):

| | All | Sheets A and C | Sheet B | Sheet D | Real documents | of which books |
|---|---|---|---|---|---|---|
| The outline chosen, main (the rules) | 81 | 14 of 21 | 9 of 9 | 4 of 4 | 54 of 87 | 24 of 48 |
| The outline chosen, now | 90 | 14 | 9 | 4 | 63 | 33 |
| The judge, the kit's weights (main, now) | 89, 91 | 16 | 9 | 4 | 60, 62 | 31, 33 |
| The judge, refitted, counted on the fifth left out (main, now) | 89, 89 | 16 | 9 | 4 | 60, 60 | 31, 31 |
| A right outline is in the pool | 114 (115 in any search) | 20 | 9 | 4 | 81 | 45 |

The judge itself did not change: no term and no weight moved, so its count on the fold left out
is 89 before and after (the mean of six ways of dealing the folds 86.8 and 88.8; the pools differ
on the scans where the second search now starts from the judge's outline). What changed is who
chooses on a spread. The outline is the judge's own on 12 scans, right by the mark on 9; the
other three are 0.94 (134510, 134519, 160524), short by the block of page edges.

**The chooser by case** (one full dev run of this build against one of main; the final outline
against the mark, reading errors where the scan has a text): 15 of 121 scans change, all books.

| Case | Outline against the mark | Reading errors (%) | |
|---|---|---|---|
| 171155 | no page to 0.96 | 48.4 to 3.2 | better |
| 172012 | no page to 0.96 | 4.9 to 0.5 | better |
| 172247 | no page to 0.98 | 30.9 to 0.6 | better |
| 134519 | no page to 0.94 | not scored | better |
| 182806 | no page to 0.95 | not scored | better |
| 162312, 162334, 191443 | one page (0.45, 0.46, 0.51) to 0.96, 0.97, 0.96 | not scored | better |
| 134555, 160524 | one page (0.54, 0.48) to 0.98, 0.94 | not scored | better |
| 182835 | 0.92 to 0.98 | not scored | better |
| 114130 | 0.88 to 0.92 | 4.4 to 3.0 | better |
| 120328 | 0.96 to 0.95 | 15.8 to 13.7 | the same |
| 134510 | 0.93 to 0.94 | not scored | the same; its confidence falls from 0.8 to 0.6, so it is now marked "to check" |
| 182431 | 0.96 to 0.96 | not scored | the same |

Better 12, worse none, the same 3, by the outline (a change of more than 0.02) and by reading
errors. Right by the final outline: 77 of 121 on main, 86 now (sheets A and C 16 and 16, B 9 and
9, D 4 and 4, real documents 48 and 57). `eval_loop` counts 7 scans better and 1 worse: the one
is 162312, whose text lines bend 0.14 mm where they bent 0.10, measured over the whole spread
where it was over one page (words read well go from 382 to 494). On 120328 the reading errors
in reading order go from 21.5 to 25.8 %, within the noise of that scan (6.7), while the plain
errors fall. No scan outside the books changes by a byte. The six scans the judge as chooser of
everything made worse (083612, 083624, 083800, 094826, 100824, 100942) are not spreads (a valley
along 0.34 of the middle at most) and are as before.

**Still wrong among the books**: 171243 and 171347 (no page; a valley along 0.48 and 0.38 of the
middle, so not of the class; 171243 has no right outline in its pool), 122121 (a spiral book
that lies flat, no right outline in the pool), 182509 and the three at 0.94 above (the block of
page edges: the mark takes it in, and a mark with a band of doubt would settle them).

**Checked.** 440 tests pass (two new, over random made-up books: the gutter is a valley along
the middle of the spread and not of one page, of the book with table beside it, of a flat or
sloping sheet or of a sheet half on a pad; the spread is the judge's first outline and is taken
in place of one page or of nothing, the rules' outline stands where it is the spread, and a flat
sheet is never the judge's to choose). The 105 dev pictures of `tools/baselines/dev-main-6cf2720.sha1`:
97 are the same bytes and 8 differ, all in the table above (114130, 120328, 171155, 172012,
172247, 162312, 162334, 191443). The new list of 121 is `tools/baselines/dev-kit-82e3aeff30d0.sha1`.
Cost: the page search is 0.02 to 0.04 s a scan slower (the analyser's `region` time over the 121
dev scans one at a time: 54.7 and 54.9 s on main and 59.3 s now in one sitting; 49.5 s on main
and 51.9 and 53.3 s now in another). Not run: held-out (the 16 new held-out scans were not opened),
the Mac, the phone.

### The live outline is not a stage (version 0.24)

The outline on the scan screen, before the photo, is chosen by `LiveOutline` (FlattenKit,
`LiveOutline.swift`): Vision's shapes judged in the world by the lens and the depth inside
them. It only steers the screen, the hints and the automatic start. The pipeline does not read
it and finds the page again from the capture, as above.

From 0.27 each capture keeps a log of it, `liveoutline.json` (`LiveOutlineLog`): the finder's
readings over the 10 s before the scan and during it, each shape's world facts and score
terms, the choice and why, the outline shown, the hint and the auto-start state. The pipeline
ignores it; `flatscan-analyze --outline-log` summarises it, for studying the finder on open
books before it is changed again.

From 0.36 one outline is followed over time (`LiveOutlineTracker`): a page does not teleport.
A shape within 12 % of the picture of the outline followed is that outline seen again, and
the outline shown moves 0.6 of the way to it. A shape that lies on it (0.8 of its area
inside) and is under 0.8 of its size in the world is something on the page, or one page of
the spread, and the outline stands for up to 1.5 s. Any other shape must be the reading's
best at two readings no more than 0.5 s apart before it is followed. With no outline
standing the best shape is taken at once. Which shapes pass, and their scores, are as in
0.24. The smoothing moved here from the app, so all of it replays: what Vision offered and
how each shape was judged does not depend on the outline followed, so
`flatscan-analyze --outline-log --replay` plays a recorded log through the tracker as it is
now (`LiveOutlineReplay`) and feeds the capture's recorded readings to `ScanIdle` with the
replayed outline. A change to which shapes pass cannot be replayed: the log has no depth and
no picture. The log now also keeps the camera's pose and each shape's world corners, for
following the outline in the room later.

From 0.38 the open book is the spread here too. Vision often gives the two pages of an open
book as two rectangles and no shape round both (its document finder's shape of the spread is
refused where one corner sits on the gutter). `LiveOutline.spreads` is one more proposer: two
shapes that passed, alike in size in the world (the smaller 0.6 of the larger or more), not
lying on one another (under 0.2), and sharing a whole side (both its ends within 9 % of the
picture) give the outline round both, unless a shape of Vision's already holds both. It is
judged like any other shape: its area is the two together, its shape score the lower of the
two. A made shape is rougher than Vision's own, so where Vision's spread is the outline
followed and passed in the last 1.5 s the made one does not move it; it is followed where
there is no such shape, or none for 1.5 s (before, one page was taken then). Of two drawings
of the outline followed (a book's page block and its covers, both within 12 %) the nearer is
taken, not the larger, so the outline does not hop between them as the second comes and
goes. The tracker also says when the outline followed is part of a larger shape of the last
1.5 s (`partOfLarger`: it lies 0.8 inside a shape that was followed, or was a reading's best,
and is under 0.65 of its size in the world: one page, with the spread seen a moment ago).
`ScanIdle` does not start a scan by itself after the 0.6 s hold on such an outline, shows
"Hold still" in place of "Hold still to scan", and starts the hold over once it has settled;
the wait is recorded as `settling`. The patient start (3 s still with a page outlined) is
not held back, so an outline that stays so is still scanned. All of it replays from a log (`--replay` lists the made shapes as `union`).

From 0.43 the room left for "Move closer" is the whole book's, not that of the drawing followed. The
scan's rules ask for closer only while the page spans under 0.80 of the view (`extentShare`), since a page
that spans more would leave the view. On a thick book the document finder's shape, which is mostly the
one followed, often cuts a corner off the page block and spans 0.70 to 0.77 where the book spans 0.82;
the rectangle finder's, round the covers, spans it all but comes and goes.
`LiveOutlineTracker.extentShare` gives the widest of the drawings of the outline followed (itself, and
every shape of Vision's within the 12 % that makes it that outline) over the last 1.5 s. Each is remembered by its span in
metres and seen again from where the phone is now, so a phone drawing back is not held to what it saw from
nearer; a larger thing under a sheet (a mat, a laptop) is another shape and does not count. The outline
shown, its area and the edge test are as before. The log keeps the value (`extent`), and the
trace's `extent` is the same number.

From 0.46 two gaps in that are closed, with no new number. A new outline taken used to start with no
drawings, so one narrow one decided; it now starts with every shape of Vision's of the last 1.5 s that lies
within the 12 % of it. And where the outline followed is one page of a spread of those moments
(`partOfLarger`), the span is the spread's; a spread made of two pages and not followed, because Vision's
own stood, counts as seen. The cost: a small sheet taken just after a larger shape round it (a mat) can
wait up to 1.5 s for the message. `--replay` also prints every instruction before the scan
(`LiveOutlineReplay.instructions`), from while it waited for a new page too.

### An outline given by hand, and the picture when there is no page (version 0.29; only the no-page pictures change)

`FlattenOptions.givenOutline` holds four corners in pixels of the stored photo. It enters at
stage 1 and has the last word:

- **Stage 1, `findPage`.** The proposers and the judge are not run. `pageInside`
  (GivenOutline.swift) takes the depth readings that lie inside the four lines, fits their
  plane, and hands on a `CoarsePage` with those corners and confidence 1. With under 200
  readings inside, the surface is that of the middle of the view, as when nothing is found.
- **Stage 1b, `judgeOutline`.** `judgeGiven` follows each corner's ray to the unfolded sheet.
  No side is looked for again, no confidence rule is asked, `confidenceCuts` is empty.
- **The net** does not move the sides or look for paper beyond them; the trim looks at most
  4 mm inside a given side, where it looks further inside one it found. Everything else runs as usual.
- **`flatten.json`** says `outlineSource: "given"`. The key is absent when the page was looked for.
- **Bad outlines are refused** before any work (`FlattenError.badOutline`): not four corners,
  outside the photo, crossed, tiny, nearly in line. The app's screen asks the same rules
  (`GivenOutline.problem`).

The kit reads no file for this: the app reads `outline_user.json`, `flatscan-analyze` takes
`--outline`, and `tools/eval_loop.py --given-outline` passes the marked outlines to it.

**No page found** (stage 5b, `noPagePicture`). The whole photo used to be warped onto the depth's
plane, with grey round it. Now the picture is the photo straightened through that plane and cut
to the largest clean rectangle, where that keeps at least 85 % of the photo; else the photo as
taken. `noPagePicture` in `flatten.json` says "plain" or "photo", and `plain.jpg` is the same
picture. No trim, tone step, polish or wrinkle report runs on it. The mark stays "to check".

### The tone step: light at the folds, and a check on itself (version 0.28; pictures change)

`evenShading` (Shading.swift) divides each panel of the page by a model of the light on it.
Two things were added after the model is fitted, both from the paper in the picture and
neither keyed to a kind of document.

- **Lights of two colours (version 0.51).** Where a window lights one panel and a lamp the other, the paper's tint steps at the fold with its
  brightness. The limit on tint (`creaseTint`) now holds only for a crease the model does not have, where nothing else says that it is a fold.
- **A panel that is not white paper (0.51)** takes its neighbour's light as it is at that one's nearest paper (`lightCarriedOn`), not the neighbour's
  fitted surface carried on across it, which ran off into false yellow and pink.
  Since 0.55 it asks the nearest such panel on either side, and takes the light its own cells are more like.
- **When it is done at all (0.55).** When 30 % of the page's *cells* are bare white paper (`minPaperShare`). On dev that is 0 to 27 % on the pages to leave alone and 35 % or more on the others. Before, whole panels were counted:
  one that lay by the limit of tint switched the evening of the page on and off with a millimetre of its crease (114130).
- **No false colour (0.55).** The light of a panel stays within what its paper shows in each channel, where the fitted surface used to run off across a shade too steep to follow. And the three channels are held to the largest gain together
  (`shadingGains`), where the blue of a warm shade used to fall short alone, and came out yellow.
- **Paper in more light (0.55).** The light is followed from cell to cell while it changes by 7 % at most (`smoothStep`). A fall counts in any one channel, for print may be coloured; a rise in the brightness alone,
  for nothing printed is brighter than its paper. Before, warm light turning white by the gutter stopped the following by its blue, and the strip beyond was blown out (114248).
- **A crease and its jump (0.55).** The creases take their jumps in the light together, in order across the page and one each (`jumpsOfCreases`). One after another, a book's outer fold could take the gutter's.
- **The boundary follows the light** (`followLight`, ShadingBoundary.swift). The panels used
  to meet on straight lines: the fold model's creases, moved to a jump in the light where
  `creasesFromLight` finds one. Paper between that line and the place the light really steps
  was divided by the wrong panel's light, thrown out of both panels' fits as "print", and came
  out as a band. Now, once each panel's light is modelled, the paper's level is read in slices
  1 mm wide across every crease, station by station along it. A slice that fits one panel's
  light and clearly not the other's is a witness. The boundary at a station goes where the
  witnesses change sides; it leaves the crease's line only when 70 % of the stations that fix
  a place lie near one slowly turning line, and never goes further than 40 % of the way to the
  next crease. The light is then modelled once more with the panels parted there. Only the
  light's boundary bends. The creases, the geometry and `foldLines` are as before.
- **The check** (`checkItself`, ShadingCheck.swift). On the model's own grid, each cell's paper
  level is compared with the middle level of the cells within 30 mm, before and after the
  division. A cell that was even with its surroundings in the photo (within 3 %) and would
  stand out from them after, by 2 % more than it did, has the division withdrawn by the excess.
  So the step may take a difference out of the paper's light and may not put one in where the
  photo shows none. A cell that already stands out in the photo (print, a picture, a tinted
  box, a real shadow) is left to its panel's light: the check never lightens print. Its limit:
  a solid block that matches the next panel's paper to 3 % in every channel, with that paper
  as most of its surroundings, is taken for that paper.

**The record.** `flatten.json` gains `tone` (optional, after every old key):

| Key | What it holds |
|---|---|
| `applied`, `why` | whether the light was evened; if not, the reason in words |
| `panels`, `seams` | panels the page was treated as; fold lines evened by SeamLight |
| `creases` | per crease, in page order: `atMM` (from the left or top edge at the page's middle), `source` (`model`, `moved`, `added`), `movedMM`, `step` (the jump in light that moved or added it), `bentMM` (how far the light's boundary leaves the line at most) |
| `paperLevels` | each panel's paper level in the photo, 0 to 255 |
| `gainLow`, `gainHigh` | per panel, the least and most the paper was multiplied by |
| `withdrawnShare`, `withdrawnMost` | share of the paper where the check changed the light by more than 1 %, and the largest change |
| `notes` | a sentence when the check acted |

`tools/shade_added.py` measures the step from outside: each case flattened with and without
`--no-shading`, paper cells of 4 mm compared with the paper within 30 mm. "added" is paper the
photo lit evenly that came out more than 4 % darker than its surroundings; "left" is shadow
of more than 4 % that is still there.

### Where the rules are not sure, the judge weighs everything (version 0.33; 26 dev pictures change)

A trial first (draft PR 154, not merged): the old search and its rules deleted, three proposers and the
judge alone. Its outline was right on 92 of the 126 dev scans against 84, but four scans went from right
to wrong, new wrong pages were marked good, and four kit tests failed. What it showed about the old
search: a rule decides 20 of the 126 scans and the line score alone 98, and on 33 scans with a wrong or
missing outline a right one was among the outlines the search had formed and never weighed against the
one it took, because the search returns at the first failure with its best guess or with nothing.

This change mends that and keeps the rules.

- **When the judge chooses.** Where the rules find no page, or the confidence of their outline is under 1
  (`PageEdgeLimits.rulesSure`; their line score under 0.8), the judge's first outline is the search's.
  Where the rules are sure, theirs stands as before. A spread stays the judge's (0.21).
- **What it weighs.** Each attempt's outlines as before, the paper's four corners, the first search's
  outline, and two more sources: the rules' own choice (`pool-rules`), so that what cut-short, carry,
  whole-sheet and the rest arrive at is a candidate and not an override, and the outlines of every edge
  direction (`pool-edges`, `EdgeOutlines.swift`; the old search looks along another direction only when
  the commonest gives it no page). Where the judge's first is the rules' outline placed again (0.98 of
  their area shared), the rules' placing is taken: its sides are fitted to the edge pixels.
- **What it does not take.** An outline the rules turned down for a step in height inside it (more than
  one thing), or the same outline again.
- **No page** only when a side of the judge's first is an edge along under 40 % of it, or the checks after
  the fit bring the confidence under 0.5. Its confidence is 0.65 with no lead over the best different
  outline and 1 with a lead of 0.10.
- **The mark.** A new term of the verdict, `outline-close` ("to check"): the judge's first leads the best
  different outline by under 0.06 (`EvidenceLimits.outlineLead`). On the dev scans (fast pass) a lead
  under 0.06 has 14 of the 35 wrong outlines and 3 of the 89 right ones. In the full run it newly marks
  eight scans: four with a wrong outline that were marked good, four with a right one.
- **The judge's terms and weights** are unchanged (twelve). Tried and withdrawn, each because it cost dev
  scans end to end: the rules as a witness with a weight of their own (0.3: two books lost), a heavier
  weight on steps inside (-0.5: a flat sheet whose depth shows steps that are not there, and a spread).

Each part was admitted by what it does with documents left out. Dev set, Linux, outline right (overlap
0.95 or more), scans (documents):

| | all 126 (82) | books 53 (45) | mail 26 (10) | the rest 47 (27) | right to wrong |
|---|---|---|---|---|---|
| main (0.32) | 84 (52.4) | 28 (22.9) | 19 (7.4) | 37 (22.1) | |
| the judge everywhere, no gate | 90 (55.2) | 30 (24.1) | 21 (8.5) | 39 (22.7) | 4 |
| the judge where the rules are not sure | 89 (56.6) | 33 (27.1) | 19 (7.4) | 37 (22.1) | 0 |
| and not what the rules turned down (**this change**) | 91 (58.6) | 35 (29.1) | 19 (7.4) | 37 (22.1) | 0 |
| this change without the rules' outline | 89 (57.5) | 33 (27.9) | 18 (7.2) | 38 (22.4) | 1 |
| this change without the edge outlines | 87 (55.4) | 31 (25.9) | 19 (7.4) | 37 (22.1) | 1 |

Choosing among these six with each document left out in turn takes this change in all 82 folds: left
out, 91 of 126 (58.6 of 82 documents). The gate's value alone (0.5, 0.6, 0.7, 0.8, 0.9, 1 or no gate),
chosen the same way from main's outlines and the ungated judge's: 1 in 79 of 82 folds, 87 of 126 left out.

The full run against main:

| | main | this change |
|---|---|---|
| no page given | 8 | 2 |
| characters misread, %, by scan (by document) | 11.1 (10.8) | 10.2 (9.9) |
| books / mail / the rest | 9.7 / 8.5 / 16.6 | 8.3 / 7.4 / 16.6 |
| the same with the halves read too (one reading of the JPEG) | 9.1 | 8.5 |
| books / mail / the rest | 8.0 / 6.3 / 14.9 | 7.0 / 5.4 / 14.9 |
| numbers read, % | 65.8 | 66.6 |
| out of order, % | 12.7 | 11.2 |
| wrong outline and marked good | 16 | 9, none new |
| verdict against the eye: hit, false alarm, miss, good by both | 32, 13, 15, 66 | 30, 21, 17, 58 |

Seven outlines go from wrong to right (all books, three of them scans that had no page); none goes from
right to wrong. Of the six scans that had no page and now have one, three are right, one letter is at
0.91 and marked to check, and two are poor pages (a book cut by 35 %, marked to check; a small note
cut by 16 %, still "too close"). One small note that was wrong is worse (cut by 53 %, was 32 %; marked
to check both times). The eye's marks are of main's pictures: the three found pages count as misses
because the eye marked the bare photo poor, and six of the eight new false alarms are the new term.
Time: the analyser took 8.7 s a scan in this run and 12.8 in main's baseline run, under different loads,
so the cost is not measured; the edge sensing is done twice, and the two are to be made one.

**The reading score and spreads.** The trial's reading on books looked worse (9.7 to 13.5 % misread) on
two spreads. Read with the halves too (`pcer`, EVAL_LOOP.md) the 20 book pages are 8.0 % on main and
9.0 % in the trial: on one spread the Linux reader's layout of the whole page dropped a page that the
half read alone has (30 % to 8 %; the scorer), on the other the picture itself came out greyer and reads
worse in halves too (34 %; the picture, by the tone step with a tighter outline, not the outline).

### A side the fine net would move is the judge's to weigh (version 0.34; 8 dev pictures change)

After the outline is chosen the fine net looks for each side again: it walks outward to where the photo
stops showing the paper's colour and moves the side there (`refitPageSides`, 3 mm or more, no upper
limit). On books that is 20 to 35 mm on many scans, and right on most; on some it is the leaves under
the page or the facing page. On at least five dev scans the outline chosen was right and the page given was not.

- **What is asked.** The judge's terms measured across the sides (edge under the side, what lies beyond
  it, the step in height: `OutlineEvidence.sideTerms`, OutlineSides.swift), for the outline as it stands
  and with the one side moved, in the picture of the search that gave the outline. The move does not
  stand where they say less for the outline moved by `OutlinePool.sureMargin` (0.10) or more: the lead
  the judge already calls sure. No new evidence, weight or constant. Switch: `net-sides`.
- **Not asked:** which sheet. The outline is chosen before; only a side's move by the net is held or let.
- **The lead, with documents left out.** Any deficit holds the move: 88 right (five right outlines lost,
  the net's move was right and the terms said a little less). 0.03: 92 (one lost). 0.06 and 0.10: 93, the
  same outlines on every scan, none lost. 0.15: 92. Chosen on the other 81 documents each time (main and
  the five leads): 0.06 in 81 folds, 0.03 in one; 92 of 126 (60.1 of 82 documents) left out. With the lead
  fixed at 0.10 and only "the step or main" chosen: the step in all 82, 93 of 126 (60.6 of 82).

| | main (0.33) | this change |
|---|---|---|
| outline right, scans (documents) | 91 (58.6) | 93 (60.6) |
| books / mail / the rest | 35 / 19 / 37 | 37 / 19 / 37 |
| no page given | 2 | 2 |
| characters misread, %, by scan (by document) | 10.15 (9.90) | 10.21 (10.01) |
| books / mail / the rest | 8.30 / 7.39 / 16.61 | 8.50 / 7.37 / 16.61 |
| the same with the halves read too | 8.88 (8.82) | 8.95 (8.92) |
| books / mail / the rest | 7.49 / 6.05 / 14.88 | 7.66 / 6.08 / 14.88 |
| worst content cut | 53 % (100824) | the same |
| wrong outline and marked good | 9 | 8, none new |
| verdict against the eye: hit, false alarm, miss, good by both | 30, 21, 14, 61 | the same |

A side is held on seven scans. Two book outlines go from wrong to right (114130 0.92 to 0.98, 114248
0.92 to 0.96); none goes from right to wrong. Three more gain overlap (120419, 154222, 160524, 0.6 to 1.0
points). Two that are right lose a little: 201726 (0.1 point; 0.4 points more content cut) and 121952
(0.3; 0.75 more cut), where the move held was partly right. The reading on books is 0.2 points worse by
both scores, within the scorer's noise (`eval_loop` calls every kind unchanged): it is two spreads whose
outline is wrong before and after and a little better after (120419 27 to 29 % misread, 154222 39 to 41).

**Tried and withdrawn** (each run end to end, deleted):

- *Each side placed again among the pool's near-twins by the side terms* (after the choice, same sheet):
  88 right, eight right outlines lost and five gained. The side terms alone prefer a twin a few
  millimetres in or out about as often wrongly as rightly. Taking a twin only when it leads by 0.06: 90,
  one lost and none gained; by 0.03: 91, and one page no longer found.
- *The judge also weighs the pool where the rules are sure but a side of their outline bows* (4 mm or
  more off its line, or 16): 89 and 88 right; six right outlines lost (two of them no page) for four
  or three gained. A bowed side is the rule on a book, so the gate opens on nearly all books, where the
  rules hold outlines the judge does not (as at 0.33). Two curled or crumpled sheets gain (083624, 154432).

**A step up is not passed over (version 0.49; 2 dev pictures change).** Where the surface steps up by
`stepUpMM` (5 mm) or more going out across the side as it stands, what lies beyond stands on or above the
sheet and is not the sheet going on. The side terms lost that when the side moved: the step was then inside the
outline, and steps inside are not a side term. The outline with the side moved now keeps the step's charge
and takes that of a step inside (`SideSay.stepPassedOver`: `sideStepsUp` and `stepsInside`, together -0.20).
No new constant or weight. The move of 10.9 mm on 100942 (onto a thing beside a small note) and one of 20.7 mm on 154432
(onto the book's jacket) are held, and both outlines become right: 112 of 149 for 110, none lost. The limit is not
delicate: among the moves on dev the wrong ones pass steps of 5.6 and 7.9 mm, the right ones at most 3.2.
Tried on it and not taken: the traced edge read from the photo with its print (HISTORY, 2026-12-26).

**The paper's edge is read from the photo (version 0.50; most dev pictures change a little).** The fine net walks
outward from each side in a small photo with its print wiped out, where each pixel takes the brightest of its
neighbourhood. That spreads bright paper over the table, by about 2 mm, and by up to 3.7 where the table is pale (a
book's fore-edge); a fixed allowance was taken off for it. The wiped photo now says only roughly where the paper's
colour ends. The place is read from the photo itself: from `beyondEdge` (2 mm) past it, walking back in, the first place
whose colour is nearer the paper's than that of what lies beyond. Where the two differ by less than `edgeColourStep` there is no edge and the
station says nothing. With the edge in its true place a side may follow it when it is 1.5 mm off (`sideHysteresis`, 3 before),
and the judge weighs a move against the side at its best within `SideSay.wanderMM` (3 mm, the judge's own
allowance), not against the side to the millimetre. The traced edge also holds the net, so nearly every picture moves by a fraction of a millimetre.

**The ends of a line of print hold the net on an open book (version 0.55).** `traceLines` drops the first and last strip of a line, which are half filled with print, and a book's net then had no print over the last 8 to 20 mm before the spine, where depth
reads the dive too shallow. With `keepsEnds` the end strips stay. How far an end lies off its neighbour is read where its ink is densest (`TextLine.densest`), so the upright of a printed box in that strip does not pull the box's top aside. A side's two
places, where it stands and where it would move to, are both weighed at their best within `SideSay.wanderMM`; before, only the first was.

**Print and sides share one direction on a sheet of a known paper** (`straighten`, in the net's solver). The rows of print were held to one direction and the sides to another, each found from
its own lines, so where the depth reads one end of a fold lower than the other the rows could lean against the sides and nothing objected. Where the paper's size is known (`sideGap`) the
direction is now one: print's where print says more of it than the sides do (the sum of their weights), and otherwise as before. The rule adds no number. It takes
for granted that a sheet of a standard size is printed square to its sides; print up to 2 degrees askew moves by 0.1 mm for it (`testPrintAskewOnAKnownPaperDoesNotBendTheSheet`).

**Whether what stands out past the edge is the sheet: one score (version 0.50).** After the trim, paper bowing out past
a straight side is kept (`followOverhang`: a curled corner with print on it, a page that arches), and where it runs off the
picture the picture is made again with 35 mm more room. Two rules guarded it: a station ended where the picture grew
darker, but only on a sheet found flat; and a stretch away from the corners might stand out 8 mm at most. A
grey thing at the corner of an open book passed between them. They are now one question, asked of each stretch
(`OverhangEvidence`): the colour across the edge (the middle station's difference between the brighter quarter just inside and just
past it, over `overhangColourStep`, 20 levels, the allowance used for the table's own colour) plus how far it stands out where it begins away
from a corner (over `overhangLeavesAt`, 8 mm, the old rule's length). Under 1 it is the sheet running on. It holds on flat and bent sheets alike; `isFlat` and the option it
set are gone. On dev the stretches kept score 0.17 to 0.72 and those dropped 1.97 to 9.55, so the
limit is not delicate: any from 0.73 to 1.96 gives the same pictures.

**One reading of the edges.** The page search read the picture's edges (blurred colour, gradient, edge
pixels, directions) and the straight-edge proposer read them again; `readEdges` is now the one reading,
made once for a search and passed to its looks along other directions. Same bytes on the 126 dev
pictures (with `net-sides` off: the 21 timed below; the outlines and every `flatten.json` on all 126).
Time, 21 dev scans one at a time, the three builds turn about, three rounds, the median of each scan:
5.72 s a scan on main, 5.59 here; finding the page 1.365 and 1.337 s. The reading was not what doubled
the page search at 0.33. The proposer does: forming its outlines takes 0.1 to 0.4 s a scan (lines traced
with its own reach, four-line outlines formed; the Hough vote it shares in kind with the search is
0.02 s), and the judge then measures up to 380 of them for each direction. With `pool-edges` off the
page search is 0.65 s against 1.12 s. Making that cheaper changes which outlines are put up, so it
changes pictures; it is not done here.

**The mark's limit.** `outline-close` (a lead under 0.06) fires on 17 dev pages: the eye doubts 10 and
calls 7 good; the outline is wrong on 13. At 0.04 it fires on 14 (7 and 7; wrong on 10). The verdict
against the eye is the same at both (the three more pages are marked by another term too), so with each
document left out neither is chosen over the other. 0.06 stays. Since 0.40 the lead counts only where the judge
chose the outline (section 7).

**A crease is as free as its own fold needs (version 0.50).** The net bends more easily along the creases the quick
pass found (`creaseFreedom`, 8 times in sigma). It did so however small the fold. On 233408 one crease folds by 3
degrees; the bending of a whole ridge gathered on it, and one row of a table came out 1.2 times the height of the rows
round it. The freedom is now what the fold needs to cost `creaseFoldSigmas` (1/3) of a sigma (`creaseFreedom(foldDeg:options:)`):
all 8 from about 13 degrees up, under 2 at 3 degrees.

**Which paper the sheet is, by its four sides (version 0.51).** `paperNamedBySides` replaces a limit of 3 % on how far opposite sides may differ. That limit asked the
wrong thing: the sides differ because the net leans before the photo settles it, and on 31 captures of Letter test sheets the shape is off by 1.3 % rms
whether they differ by under 1 % or by up to 7. It now asks whether the sheet reads its own size. A sheet reads 1.7 % large (sigma 1.1 %, 49 Letter pages), and a
size that needs more than 3.5 sigmas off is refused. That keeps two curled Letter pages, narrow and so of A4's shape, from being called A4
(3.4 and 3.8 % small, where the limit is 2.1 to 2.2 % small and the smallest true Letter reads 1.3 % small). The stretch to a named paper may be uneven by half of what opposite sides still differ (`paperSnap`, `sidesDiffer`).

**The net bends where the light steps (version 0.51).** The quick pass places a fold by blurred depth, 2.7 mm rms (at most 5.6) from where the paper's light steps. The net is
free only within a node of the crease, so the strip between was laid on the wrong panel and a row there came out too tall. `creasesWhereLightSteps`
(`CreaseFromPhoto.swift`) moves the crease to the step, when the sheet is of a known paper and the step runs right across within three sigmas. A known paper is one sheet;
a book's gutter is not a fold in one, and moving creases there lost two outlines and a gutter.

### Books as pages (version 0.35; no whole picture changes)

`splitSpread` (`Stages/SplitSpread.swift`, the model in `Spread.swift`) runs after `cleanPage`
on the finished picture. It reads the picture, the fitted surface's heights over it and the
fold model's creases, and writes a `SpreadReport` (`FlattenSummary.spread`, only when the
picture is cut): the gutter as a line across the picture, its score, the proposer that gave
it and the evidence weighed. `FlattenResult.pages` holds the two pages
(`spreadPages(of:summary:)` cuts any saved picture again from its saved numbers, so the app
needs no second flatten). The whole picture is not touched: all 126 dev pictures are main's
bytes.

Built as the outline judge is: candidates, evidence terms, one score, one threshold. The candidates and the terms
below are those of 0.48; what 0.35 had is in HISTORY.md (2026-12-25, "the cut follows the line that runs from head to tail").

- **Candidates.** The four strongest lines of the picture that run from its head to its tail, within 15 % of its middle. A line is followed as
  the outer edge of a page is (below; `paperSteps` and `strongestWays` in `PageOfBook.swift` serve both): bands 5 mm high, the middle brightness of each column
  in a band, so that rows of print do not count, and the way with the most step under it, moving 1 mm a band at most.
- **The place.** In each band, the column near the line where the brightness changes the most from one column to the next. The cut is the straight line
  through those places. Before, the crease of the depth, the middle and the corridor clear of print were candidates in their own right, and won over the visible crease.
- **Evidence terms** (`SpreadEvidence`; the weights are in `SpreadLimits.weights`): `line` (the step across it, the mean from head to tail), `lineEnds` (the same
  over the last 20 mm at the head or the tail, whichever is less: a photo, a box or a rule printed on a page stops short there), `valley`
  (the surface dips there), `margin` (text lines end short of it on both sides), `printBoth` (print on both sides), and against:
  `printCrosses` (text lines run across it) and `printAlong` (print runs along it, as on a sheet folded and opened).
- **One score**, the weighted sum; the picture is cut where the best candidate scores `splitScore` (10.75) or more.

**The fit.** The weights and the threshold are fitted together: on a marked spread the lines within the mark's tolerance are to outscore the other
lines and the threshold, on another page the threshold is to outscore every line. `printCrosses` is not fitted. No crease of a dev spread has print across it
and only one other dev page has, so the fit cannot tell its weight, and left it so small that a made-up sheet with a strong fold and print across it was
cut (a kit test found this). It is set so that such a sheet is left whole however deep the fold and strong its line.

| Dev set, 149 scans | 0.47 | 0.48, fitted on all, as built | each document left out | each day of scanning left out |
|---|---|---|---|---|
| marked spreads cut, of 62 | 60 | 61 | 60 | 59 |
| ... within the mark's tolerance | 45 | 56 | 55 | 54 |
| spreads cut in all | 66 | 67 | 66 | 65 |
| other pages cut, of 76 | 0 | 0 | 0 | 0 |

(Left out are the weights and the threshold, not the count of four lines or the lengths, which are the page edge's own. The files count each book scan as a document
of its own; hence the last column. 114430, photographs with hardly a line of print, is the one that falls under the threshold in both, 114521, of the same kind, with its day.)

**Still wrong** (mm off, tolerance): 170948 14.2 (2.4), 171822 5.9 (2.4), 172012 5.2 (3.9), 170924 4.1 (2.4), 121952 4.0 (3.9), and 182010, not cut (its line is as faint
as a sheet's). But for the spiral binding 121952 they are one kind: a page curls over the gutter, its own edge is soft, and the far side of the shade
it throws on the other page is the stronger line. By eye no cut goes through print; a strip of the one page's margin goes with the other. On 170924
and 170948 the crease also bends in the flattened picture.

**The light of the gutter (version 0.53).** The step the cut is read from is a step in the light: a page ends there and the other lies in its shade.
Since 0.51 `evenShading` takes that step away, because a gutter is a fold the model has.

- **Read before it is evened.** `splitSpread` gives `findSpread` the brightness of the picture as it was unrolled, before `cleanPage`, in the columns
  the gutter is looked for in. The print is still traced on the finished picture. What counts as a sheet's fold when the light is evened is not touched.
- **Paint is not a missing line.** Where the outline stops short of the gutter's end the picture is painted, and `line` and `lineEnds` counted that as no line. They are
  now read over the paper only. Where the paper itself has the paint's colour (a tenth of the picture's middle), nothing is taken for paint.
- **The cut follows the crease (0.55).** `gutter` is still a straight line, but the line is read band by band, and in the picture a book's crease may come out bent. `gutterBend` takes the bands' places off the straight line, the middle
  of five, smoothed; and of the bend the share that is not wander: half at 1 mm (`wanderSigmaMM`), nearly all at 3. `SpreadReport.gutter(at:)` is what cuts, turns, and reads the shade by the gutter.
- **Where the gutter is (0.56).** Where a page curls over the gutter two lines reach `splitScore`: the page's edge and the end of the shade it throws. Both say there is a gutter.
  Which one it lies at is weighed apart (`GutterPlace`), and never decides whether a picture is cut. Three terms, each 0 to 1, count alike: `narrow + shade - slices`.
  - `narrow`: the step in the light is as narrow as an edge of paper: 0.3 mm (`paperEdgeMM`) over its width, which is the whole step over its steepest slope. The end of a shade is mostly 0.7 to 2 mm wide.
    Up to 0.55 `lineSharp` said this in pixels, which are 0.12 to 0.25 mm from scan to scan, and was full for nearly every line.
  - `shade`: how dark the paper is beside the line, on its darker side, against the darkest beside any of the lines. The crease is where the shade is.
  - `slices`: lines of print that a cut there would slice, or shave: three lines of one page that end within 2 mm of the cut (`printCut`). A page has an inner margin.
- **The far side of the shade (0.56).** The page's edge can be too faint to be among the four strongest lines, and lighter than what lies beyond on one stretch and darker on another. So from each line that reaches `splitScore` one more is
  looked for on its dark side, up to 20 mm away: the strongest way in the *colour* of bare paper, 1.5 mm clear of all print. It takes the score of the line it was found from, for it is one gutter, and has to win the place by the same three terms.

Nothing here is fitted: the terms count alike, and the lengths hold over a range on the dev spreads (0.3 mm from 0.2 to 0.35 and 1.5 mm from 1.25 to 2, tried in a copy of the model outside the kit; 2 mm from 1.5 to 3).
The faint line rests on two scans (171822, 182010); on no other does it win the place. The nearest calls, by 0.12 to 0.17, are 121952, 182010 and 162334.

**Each page's numbers** (`FlattenSummary.pageOfSpread`): its own size, `spreadPage` 1 or 2,
and `edgePaint` read on the page's straight strip before the gutter's wedge is painted, so
that the gutter is not read as a page edge with paper beyond it. Corners, outline and paper
size belong to the whole and are left out. The verdict of a page is the app's own rule on
those numbers: of the 49 cut, both pages take the whole's verdict on 46; on 3 one page is
"check" and the other "good".

**Not proven:** a sheet folded once down its middle with no print across the fold, or a blank one, can be cut where the fold is deep and its line strong
(none in the dev set is; the tests hold only the flat cases); a book whose gutter shows no line at all is left whole; books read right to left come out in the wrong order; the order of the pages of a book
scanned upside down, on a phone (130929); held-out scans.

**Real resolution.** `FlattenSummary.photoDPI` is the photo's own pixels to the inch of
paper on the page (focal length over the page's median distance) and `realDPI` the lesser
of it and the picture's scale. On dev, books: scale 240, photo 226 at the median (180 to
273); other pages: scale 294, photo 262 (152 to 328). The scale stays in the files, since
it sets the size on paper; the app's Details say what the photo gave where that is under
95 % of the scale.

### Sides that ask for more than depth can miss (version 0.53)

Where two opposite sides of a sheet bend and the net does not, the net is moved as over paper that depth missed (`sideRelief`). The bend can also be the outline's own fault: a side laid
askew, or a curl it stops short of. The guard was a second look: finding as much again as the first, what was taken from the sides is given back. A sheet held to its paper's shape (0.51) has stiff sides
that the net follows wherever they lead, so there the second look always finds little and the guard passes. 143806 was moved 14.6 mm in two looks, and ended 2.0 mm from depth's points where 0.7 is reached without.

`sidesNotBelieved` (`SheetMesh.swift`) now also gives it back when the sides ask in all for more than depth can miss (`reliefSum`, 12 mm, which until now only capped the move). Of the dev sheets that move, those left
as they are ask for 8.3 mm or less and the three given back for 13.1 or more, so any limit between does the same.

### The outer edge of a page (version 0.42; only the pages cut from spreads change)

The outline of an open book is the whole book as it lies. Beyond the page that faces the camera it holds
the page block (the stacked edges of the leaves beneath) and often a cover, 5 to 50 mm on a thick book. The
outline, the whole picture and the gutter stay as they are; each *page* now ends at its own edge
(`PageOfBook.swift`, called by `splitSpread` once a spread is cut).

The model: the page's edge is a line from the page's head to its tail, near its outer side, with one paper
inside it. Beyond it lie more such lines, the leaves' and the cover's; none lies inside it.

- **Proposer.** The picture near the outer side is read in bands 5 mm high; of each band the middle
  brightness along it is taken at each column, so rows of print do not count. The eight ways from head to
  tail with the most step in brightness under them are the candidates; each may move 1 mm sideways from one
  band to the next, since a flattened page that curls has an edge that is not quite straight.
- **Evidence** (`PageEdgeEvidence`): `held` (share of the bands with the step), `ends` (the same at head and
  tail: a box or a photo stops short), `step` (its size), and against: `far` (how deep in from the outline),
  `printStarts` (text lines start at it: a column's margin), `printBeyond` (text lines cross it or lie just
  beyond: a rule or a tinted box on the page).
- **One score.** The page's edge is the innermost candidate that scores `cutScore` or more and no less than
  `asGoodAsBest` under the best. With none, the page is left as wide as the outline has it.
- **The cut** follows the line; beyond it is paint, as at the gutter. `SpreadReport.pageEdges` keeps the
  edges in `flatten.json`, so the app cuts a saved picture the same way. A block left on a page is an ugly
  margin; a cut inside the page loses print. The threshold was set for the second.

**What lies inside the line (version 0.50).** The best line on 154222 was a line of gloss inside the blue jacket: held, long,
strong, and near the outline. Every candidate now also says how far the colour of the 3 mm inside it is from the page's own paper
(`PageEdgeEvidence.offPaper`; each colour as a share of the mean of the three, so shade does not count). Where the chosen line has
something else than paper inside it (over `paperColour`, 0.12) and a line further in reaches `cutScore` with paper inside it, the innermost of those is
the edge. A photo printed to the page's rim has no such line further in, and its edge stands. The outline's own side is found
band by band from where the paint ends, so that paint of uneven depth does not make the outline a candidate. On dev this
moves three edges (154222, 120419 and 114405, each from the jacket or the block to the page's edge, by eye); any `paperColour` from 0.05 to
0.26 gives the same.

Fitted (logistic) on the two outer sides of the 60 dev spreads that are cut, against edges marked by eye (the
marks are not in the repository). The two limits were chosen on the same table; chosen afresh for each
document left out as well, two sides of 120 are cut inside the page (one by a phone's shadow, one at a photo's side):

| Outer sides, dev | fitted on all, as built | each document left out |
|---|---|---|
| marked with an edge: cut at it (within about 3 mm) | 72 of 87 | 70 of 87 |
| ... cut at a leaf or cover further out: part of the block stays | 12 | 12 |
| ... left as they were | 3 | 5 |
| cut inside the page | 0 | 0 |
| marked with no edge: left as they are | 15 of 15 | 15 of 15 |
| edge too faint to mark: cut | 4 of 18 | 4 of 18 |

**Not proven:** the marks are one reader's, made on the flattened picture, good to 2 or 3 mm; held-out scans;
a printed photo that bleeds to head and tail with a side inside the page. A faint edge (white block, white page) is left.
**Not changed:** the live outline, where the page block and the covers are still two drawings of one outline
(from 0.43 "Move closer" takes the wider: "The live outline is not a stage").

### The last of the table at the edge (version 0.45; 138 of 142 dev pictures change, all along the edge)

`cleanRim` reads one line of pixels at a time and knows one table colour a side, no more than 0.4 mm of
blur and 1.5 mm of grey. Where a shadow, a cover, a second surface or a wide blur lies against the paper it
stops short, and streaks, specks and a thin dark line stay. `clearEdgeScraps` (`EdgeScraps.swift`, the end of
`findTrimAndCleanRim`) asks the same question of areas, in cells of about 0.17 mm along the edge:

- **What is table:** a cell with a colour seen outside the edge within 10 mm, unlike the paper, that hangs
  together with the outside; and the blur that follows it inwards, up to 2 mm.
- **What must lie behind it:** even, bare paper of the page's tint. A photo or a panel that runs to the edge has
  none, and stays. Past 1.5 mm nothing goes where the picture steps at the trimmed edge, and what has
  no colour must run along the edge.
- **What keeps blank paper whole:** the piece must be table beside the paper *right behind it* (paper that
  falls into shade has the table's greys too); the edge it leaves must be even (0.1 mm, or a tenth
  of the depth taken); and it may not end in a notch cut out of a shaded strip.

The limits are named in `EdgeScrapLimits`. They were set by hand on the dev scans, not fitted, and not
tried with documents left out. **Not handled:** glare brighter than the paper (162312), and grey strips in shade.

### One page of an open book: a side at a gutter (version 0.38; 4 dev pictures change)

160135 came out as its left page (186 × 236 mm) with the whole spread in the photo. The spread was
in the pool (345 × 227, overlap with the mark 0.93; its gutter a valley, 1.00), but the rules were sure
of the page (confidence 1.0), so the judge chose only if its first outline was a spread, and its first
was the page: 2.287 against 2.211. The page's side at the gutter reads as a step down of 24 to 27 mm
with full support (the page ends there, by depth), and the page agrees better with the other proposers;
the spread leads on size alone. Nothing in the score said that the surface rises again beyond that
side.

A thirteenth evidence term says it: `endsAtAGutter`, weight -0.15, the most of the four sides'
`sideAtAGutter`. A side is at a gutter along the share of it where the surface stands 3 mm or more
above the valley's bottom on both sides (the shoulders 20 to 40 mm away, as for `gutterValley`), the
lower shoulder rising at least half of what the higher does, and the bottom taken as the height a
quarter of the 30 mm band lies below. One page of 160135 reads 1.0, its spread 0.06. The judge's first
is then the spread, and `judge-spread` takes it as before; no rule was added.

The two conditions beyond `gutterValley`'s own came from the first trial, which had neither and is
withdrawn: with the lowest height as the bottom and no word on the shoulders, the fore-edge of a
thick book read 0.7 to 0.9 (the depth dips at the foot of a tall step, and the table stands a little
above the dip) and so did a side of two flat sheets. End to end that trial fixed 160135 and lost two
books (185514 right to wrong, 97.2 to 94.8; 155828 93.9 to 91.7). A book open near one cover, one side
a few sheets thick, is not seen by the term and comes out as before.

Dev, end to end, outline right (overlap 0.95 or more): 104 to 105 of 142; none right to wrong. Four
outlines move, all toward the mark: 160135 51.6 to 95.6 (cut 47.7 to 1.6 %; now cut in two pages),
160524 96.4 to 97.7, 121334 95.6 to 96.5, 131326 93.8 to 94.0. With each document left out in turn the
count never falls: the four are four documents, and without 160135's the count stays 104 of 141. The
weight was not fitted: one scan asks for it (a lead of 0.076 over values of 1.0 and 0.06: it needs more than -0.08 there), so held-out books decide
whether it stands. 155904, one page alone in the photo with the gutter at its side, keeps its outline.

### A side the photo does not show (version 0.52)

191026 came out as its right page (193 × 239 mm). The phone was aimed too far to the right, and the left page's outer side lies on the
rim of the photo. The search's rules found no line there and were sure of the right page (confidence 1.0). One proposer (`paper-region`) had the whole spread,
and the judge put it second by 0.012 (2.055 against 2.067): it read no edge along most of the left side, and
took that as a word against the spread. 191008, the same spread scanned a moment before and well inside the photo, has an edge along 91 % or more of
each side and leads by 0.3.

Where the photo ends at a side, no edge is no word against it. `sideUnseen` is, for each side, the share of what the photo shows of it that has no
edge for 5 mm or more (`rimStepMM`, how far apart the places are at which the outside is read) and has the photo's end just outside (`rimInsetMM`); it is 1 for a side
the photo shows nothing of. In the support terms such a stretch counts as what is seen of the four sides does. A side that is a step down by depth keeps its support.
No weight and no limit was added. The spread of 191026 is then first by 0.25, and is taken as a spread by `judge-spread`.

**Only between outlines.** The net asks the same terms whether a side may be moved (`sideScore`, OutlineSides.swift). There such a place still counts as no edge: nothing
speaks for moving a side to where the photo does not show it. The first form had no such difference, and the net moved a side of 120328 59 mm out, to the photo's rim (overlap
94.7 to 85.3 %). It also counted single pixels, and one of them tipped 162312 between two placings of its page 0.0004 apart (96.3 to 93.9 %).

### A torn end is not a side of the rectangle (version 0.60)

The trim lays a straight line along each of the page's four sides, and the squaring pulls the four corners where they meet to a true rectangle, in one
map of the whole picture, when no corner is more than 10 degrees off. That takes every lean of a side for an error of the unrolling. A till receipt torn
off at a slant is not a rectangle: three sides are, and the tear is 7 to 9 degrees off them. Squared by the tear, the print turns toward it, by more the nearer
(20261229-000011: level at the head, several degrees at the foot; the page "like an open book").

What the unrolling leaves is small. `PageTrim.sideLeans` turns each side back by a quarter turn for every side before it and takes the middle one, by length, as the rectangle's
own direction; a side's lean is its angle from that. On the 157 dev scans that are squared the worst side leans under 1 degree on 116 and under 3 on 148. The two torn ends lean 7.0 and 8.7.
A side that leans more than `sideLeanTheUnrollingLeavesDeg` (5.5) is not a side of the rectangle. `quadOfTheRectangle` puts in its place a line square to the other sides,
far enough out to hold all of that side's paper, and the page is squared by that. Three things follow from the same fact:

- The straightening of sides leaves such a side as it is: a tear does not belong on the picture's straight side.
- The blank between the tear and the picture's side is not counted as a page cut short, nor are the tear's teeth counted as steps (`edgePaint`, `notOfTheRectangle`),
  so a torn receipt is not marked for its tear. The other three sides are read as before.
- Nothing is cut: the line stands at the furthest paper of that side.

**A sheet the size of a common paper keeps its four sides.** Its size says none was torn off, so a lean there is the unrolling's (083800, a curled Letter sheet whose
unrolling fails, leans 6.7 degrees and is squared as before). Without this the limit would have to part 6.7 from 7.0.

**How sure the limit is.** Of the sheets that are not a paper's size the most is 5.0 (122121, a book whose outline is off), then 4.3 (a round coaster); the torn ends
start at 7.0. The limit stands between, and rests on two scans of one receipt (BACKLOG U7). Two dev scans change, the two receipts.

**What this is not.** The same scan has a fold that is not there: two panels, 4.9 degrees, from depth, where the paper rolls up. That is the fold fit's, and it stays
(BACKLOG F31). It does not turn the print: held to one panel the picture slants the same before this change, and is level after it.

### Steps 2 to 6

Steps 2 and 3 are built (above), of step 5 the proposer for sheets with no four clean lines,
the side model, the gutter of a spread, and of step 4 one class: the judge chooses where its
first outline is a spread. Step 3's test is not passed: on 5 of the 15 scans a take-the-other
rule decides, the judge's best is not right by the mark. The rest of step 4 waits for it, and
for the six scans the judge as chooser of everything makes worse, each taken to its cause
(above): on two of the six the judge is right and the surface fit that follows does worse, on
one nothing else is tried after a wrong pick (step 6), and three want evidence the judge does
not have. On the 121 dev scans a right outline is in the pool on 114, the judge's best is right
on 91, and the outline chosen on 90.

| # | Step | What it builds | Its test |
|---|---|---|---|
| 2 | **Marked outlines, and the margin on the mark** | The true corners of each dev outline, marked in the captures repository (by hand or a small model; not strong-model work). `outline_judge.py` scores the rules' choice and the judge's best against them in mm, and the weights are fitted to the truth, not to the rules. Then `outlineMargin` under a limit marks the page "to check", in place of the second limit on confidence (`ScanQuality`, 0.7). | Outline error in mm by group for both choosers. The limit is the one that flags the most wrong outlines for the fewest right ones on dev; the mark changes only if it flags more of the wrong outlines than today's (1 of 4 known) at no more than today's count of right pages flagged. A version bump. |
| 3 | **The term "the sheet goes on"** | One paper model for a search (`PaperModel`), and a region term in its place of `paperGoesOn` and `rimOneColour`: beyond a side there is the sheet's paper or print on it, at the same height with no step, as far as an edge with something else beyond. Print lines that cross a side count against it. "One paper inside" for nested candidates. | Property tests over random sheets with a band of colour, a block of print, a second sheet beside, a sheet on a larger one. On dev: the judge's best is right (step 2's truth) on every scan that `cut-short`, `band`, `carry`, `print-block`, `whole-sheet`, `runs-past`, `leaning` and `inner` decide, and still right on 162312, 191443 and the two books it found. |
| 4 | **The judge chooses within a search** | `pool.best` is the search's outline; its confidence comes from the score and the margin. On by default only when it is better or equal to the rules on every measure of the dev table (sheets A, B, C and real documents apart), then held-out once. | `eval_loop` against main: none worse by case. Then the eight take-the-other rules are switched off one at a time; a rule goes when `ablate.py` shows it moves nothing with the judge on. The jitter count (`ablate.py --jitter`) must not rise. |
| 5 | **More proposers** | The two Vision masks: the Mac session writes them for the existing captures and the app records them with each scan; each mask's best quad enters the pool from `findPage` and is measured by `OutlineScene`. A proposer for sheets with no four clean lines: built (above) as the region of the paper model about the pool's best outlines. | The five dev scans with no outline chosen today get a candidate. Agreement of two proposers is right where the stock-take found it (four scans). The cost of the Vision requests on the phone is measured. |
| 6 | **One pool for the whole page search** | The two searches, the kinked attempt and the other directions put their candidates into one pool on one plane; the judge replaces the two-search rule, the fallbacks and the three checks after the fit (they become terms: the fit's residual, the unfolded rectangle). "No candidate above a floor" is "no page", in place of the restart. Then the rule code and its frozen tests are deleted. | `ablate.py`: the rules of the page search fall from 27 to the judge's terms. Lines and bare limits of `findPageOutline` halve (`count_limits.py`). Held-out by group no worse than dev. |

## 7. The mark from evidence (version 0.31; no picture changes)

Until 0.30 any warning at all made the verdict "check". Every dev scan now has a mark made by
eye (`cases/<case>/eye_mark.json`: good, look or poor, with tags), 126 in all, so the verdict
could be scored. At 0.30 it doubted 73 pages: the eye doubted 32 of them and called 41 good; 15
pages the eye doubted it passed. A mark that cries wolf that often is ignored.

**What the old warnings were worth** (dev, pages on which the warning was shown; eye doubts / eye
good):

| Warning or limit | Eye doubts | Eye good | Kept as |
|---|---|---|---|
| the page's edges were not found | 8 | 0 | retake |
| part of the page outside the photo | 2 | 1 | retake |
| too close for the depth sensor | 1 | 1 | retake (the doubted one is also a page not found; too few to judge) |
| a blurred photo | 0 | 0 | retake (no dev scan has it) |
| the photo a little soft | 5 | 4 | check |
| glare | 0 | 1 | check (one page; too few to judge) |
| the depth readings disagree, any number left | 20 | 16 | told, but see "few readings" |
| not a clean rectangle once unfolded | 11 | 18 | told |
| N depth readings did not fit | 1 | 7 | told |
| the distance jumped between readings | 5 | 5 | told |
| outline confidence under 0.7 (a thin margin among them) | 1 | 3 | told |

"Told" means the sentence is still listed in Details; it no longer marks the page. The warnings
about depth and about the rectangle were shown on most open books whatever the picture looked
like, which is why books had 23 false alarms.

**The rule now** (`PageEvidence.swift`). The mark is made from *terms*. A term is one measured
thing with a stated meaning and one of three roles: `retake` (a person would scan again), `check`
(the page is marked) or `told` (listed in Details only). The verdict is retake if any retake term
is found, else check if any check term is, else good. `flatten.json` keeps the numbers; the app
and `tools/app_verdict` ask the kit for the terms each time (`FlattenSummary.evidence`,
`decidingTerm`, `doubts`), so a change of rule re-marks old pages.

| Term | Role | Found when | Meaning |
|---|---|---|---|
| `no-page` | retake | `pageFound` is false | the picture is the photo, not the page |
| `outside-photo` | retake | 20 mm or more of the photo's border shows the page (0.39; before, a corner of the outline on or past the border) | part of the page is not in the photo |
| `blurred` | retake | photo edge width over 3.0 pixels | the photo is blurred |
| `too-close` | retake | under 25 cm | the depth sensor is not to be trusted |
| `edge-paint` | check | `edgePaint.share` 0.035 or more | the page's edge is ragged, slanted or cut short |
| `outline-close` | check | the judge chose the outline and it leads the best different one by under 0.06 (0.40; before, whoever chose) | the page's edges are uncertain |
| `page-beyond` | check | the outline, laid over again beyond one of its sides, is 22 % or more the page's own paper (0.52; which sides are asked: below) | half of an open book, or part of a sheet, is left out |
| `few-readings` | check | a burst of 12 readings or more, fewer than 6 used | the page or phone was moving at the moment of the photo |
| `cast-shadow` | check | 7 % or more of the bare paper of a spread's worse page lies at a shadow's edge (0.47) | a shadow lies across the page |
| `dark-sides` | check | three sides of the picture or more are under 0.8 as light as its lightest paper (0.50) | the picture shows what the page lies on, or is the wrong thing |
| `stepped-edge` | check | the steps in the depth of the paint add up to 70 mm or more to the metre of the picture's border (0.50; where `edge-paint` does not say it) | the page's edge jumps in and out |
| `uneven-tone` | check | 24 % or more of the page (of a spread, the darker page) is bare paper of its own colour under 0.8 as light as its lightest (0.50) | part of the page is much darker than the rest |
| `soft`, `phone-moving`, `glare` | check | as before (`ScanQuality.swift`) | small print or faint print may be lost |
| `hard-light`, `wrinkles` | told | as before | advice |

**The new measure: `edgePaint`.** The trim paints what lies outside the page with one flat
colour. A page with four straight sides leaves an even strip of it along each side of the
picture, or none. Where a side is ragged, slants or stops short, the paint reaches further in
there. From each side, at each pixel along it, the paint's depth is counted; the side's even strip
is the depth a quarter of its places do not reach; what goes deeper is summed over the four sides
as a share of the picture. A place where the paint runs right across belongs to the next side's
strip. When more than a tenth of the picture's middle is the paint's exact colour (a drawn page),
paper cannot be told from paint and nothing is said. On dev, of the 118 pages found: 0.035 or
more on 16, of which the eye doubts 15 (tags: ragged-edge, skew-left, not-paper-kept, smear,
wrong-object) and calls one good (083624, a curled letter, at 0.063); under it the eye doubts 24
of 102. From 0.07 up there are ten pages, all doubted; between 0.035 and 0.045 five, all doubted;
from 0.023 to 0.034 five doubted and seven good, so the limit has little room below it.

**`few-readings`** narrows "the depth readings disagree" to its strong form with a number that is
the code's own: a burst that moved is cut down to the readings round the photo that agree, six at
least when it can be (`Stages/FitFolds.swift`). Fewer than six in use: 12 doubted, 5 good on dev
(9 and 5 where a page was found; 5 and 5 among pages no other term marks). Six to thirty in use: 5 doubted, 11 good; those are
told only.

**Against the eye, dev, 126 scans** (hit: both doubt; false alarm: the app doubts, the eye says
good; miss: the eye doubts, the app says good):

| | hits | false alarms | misses | good by both |
|---|---|---|---|---|
| 0.30, all | 32 | 41 | 15 | 38 |
| 0.31, all | 32 | 13 | 15 | 66 |
| 0.30, books (53) | 16 | 23 | 7 | 7 |
| 0.31, books | 14 | 4 | 9 | 26 |
| 0.30, mail and other real paper (39) | 8 | 3 | 6 | 22 |
| 0.31, mail and other real paper | 12 | 3 | 2 | 22 |
| 0.30, test sheets (34) | 8 | 15 | 2 | 9 |
| 0.31, test sheets | 6 | 6 | 4 | 18 |

Retake is said of 12 pages: the eye calls 8 poor, 2 worth a look and 2 good (182405, a book with
a corner on the photo's border; 083208, a receipt shot from 23 cm).

**Leaving one document out.** 126 marks are few, and several scans show one sheet (82 documents,
`cases/documents.json`). Two checks, each scoring every document with what was chosen without it:

- *The one fitted number.* The paint limit chosen again on the other documents (the value from a
  fixed list that gives most hits less false alarms), the terms as shipped: 32 hits, 15 false
  alarms, 15 misses, 64 good by both. The limit came out 0.035 for 80 documents and 0.03 for two.
- *The whole choice.* The limit and which of the candidate terms mark, chosen again by rule (a
  term marks when, on the pages the paint does not, the eye doubts at least as many as it calls
  good): 24 hits, 16 false alarms, 23 misses, 63 good by both. `soft` and `few-readings` stand on
  an even count there (4 and 4, 5 and 5), so each falls out when one of its own doubted documents
  is held back, and its pages are then missed. That is how weak those two are; `no-page` and
  `edge-paint` hold in every fold. The false alarms hold either way; the hits beyond those two
  terms are not proven.

**What is still wrong, and why.** The 15 misses: four books that are upside down (the flattener
does not know which way up print is; the app's reader does, later, and that is where this
belongs); four with a cast shadow across an open book (a first measure of shaded paper did not
tell them from the gutter's own shade: 0.49 by rank); three with a slightly ragged side under the
limit; two crumpled sheets with smeared print and one folded sheet whose squares are a little wavy
(no measure of stretch or of bent print tells them from good pages: the net's worst stretch is
higher on some good pages); one mailer with a soft far end (sharpness by region was not built: it
is the only such page on dev, so it could not be shown to help). The 13 false alarms: four soft photos of test sheets the eye calls good, five scans with few
readings, and one each of paint, glare, too close and a corner on the border. Not checked: held-out
(it has no marks by eye), the Mac, the phone.

**`outside-photo` measured on the border (0.39).** The term used to count corners of the outline
(`pageCorners`, after the unfolding) on or past the photo's border. Six dev scans had one, 6 to 68
pixels out, and in none of them does the page marked by eye pass the border. The cause: an open
book's lower pages fan out, the outline takes its side as one straight line round them, and the
corner where two such lines meet lies past the frame, where the photo shows table. The term now reads
the photo (`pageOnPhotoBorder`, ScanQuality.swift; `capture.pageOnPhotoBorderMM`). Along the
border, inside the outline, each 8-pixel block is compared with the page a little further in and with what
lies along the border outside the outline; it counts when it looks at least as much like the page. The
sum, in millimetres of paper, is how much of the border the page crosses.

| Scan | Eye | Corner past the border | Page on the border | 0.38 | 0.39 |
|---|---|---|---|---|---|
| 182405 book | good | 9 px | 0 mm | retake | good |
| 121134 book | good | 34 px | 12 mm | retake | good |
| 131326 book | good | 9 px | 0 mm | retake | check (`edge-paint`) |
| 160135 book | look, ragged edge | 53 px | 9 mm | retake | check (`outline-close`) |
| 123917 mail | poor, wrong object | 6 px | 9 mm | retake | check (`edge-paint`, `outline-close`) |
| 171328 book | look, table kept | 68 px | 42 mm | retake | retake |

No dev scan has a page that is truly cut, so the limit comes from cuts made by script: on 90 dev scans
good by eye the photo's frame was moved in on each side in turn until the page's outermost corner lost
a set length, and the same measure (a Python copy of it) was taken. With 12 mm lost, 99 % of 360 cuts show 20 mm or more; with 6 mm,
95 %; with 3 mm, 85 %. Taking instead the length that 99 % of the 12 mm cuts reach, with each document
left out in turn, gives 29 to 30 mm; every dev verdict is the same at any limit from 13 to 42. A cut that only
nicks a corner by a few millimetres, where there is margin, is no longer a retake. Files saved before 0.39 have no such
number and keep the old rule.

**`outline-close`: measured again at 0.39, not changed then.** On the 142 scans it fires on 23: the eye doubts 12 and calls
11 good. It alone marks 14 (counting 160135 as above): 4 doubted (100824, 130810, 130903, 160135), 10 good.
Tried, each against the marks (hits, false alarms, misses, good by both; the term as it is: 33, 25, 16, 68):

| Form | All | Each document left out |
|---|---|---|
| only a rival that shares under 0.8 of the area (0.9 now) | misses rise (100824, 130810, 160135 are let through) | not run |
| only a rival with 0.5 % or more of the page's print in the difference | 33, 22, 16, 71 | 32, 22, 17, 71 (share chosen left out) |
| the same, share and lead both chosen | | 31, 24, 18, 69 |
| only where the judge chose the outline, not the rules | 32, 18, 17, 75 | nothing to choose |

A page the eye doubts must not become good, and each form lets one more through, so none was taken. The
last was the best lead: where the rules are sure and theirs stands, the judge's lead over a rival says little.
The one page it lost, 130810, was tagged only "upside-down", which was so of the evaluation tool's old picture and not
of the phone's (EVAL_LOOP.md, "Which way up").

**`outline-close` counts only where the judge chose the outline (0.40).** The six pages with that tag were marked
again on the pictures as the phone saves them (130810 and three others are good; 130903 and 170948 have a ragged edge),
and the forms scored again. 142 dev scans, 88 documents:

| Form | Good by eye: marked good / doubted | Doubted by eye: marked good / doubted |
|---|---|---|
| any thin lead (0.39) | 70 / 27 | 14 / 31 |
| only a rival with 0.5 % or more of the page's print in the difference | 73 / 24 | 14 / 31 |
| **only where the judge chose the outline** | **78 / 19** | **14 / 31** |
| the form chosen with each document left out in turn | 78 / 19 | 14 / 31 |

The same form is chosen with every document left out. Eight pages become good, all good by eye (094826, 114157, 154222,
134532, 130810, 121354, 155743, 155943); none the eye doubts does. The term now fires on 8 pages, not 23; alone it marks 6:
100824, 130903 and 160135, which the eye doubts, and 134510, 134519 and 121334, which are good. `outlineMargin` is recorded
as before, and `outlineJudgeChose` says who chose; a file saved before 0.40 has no such key and keeps the old rule. The print
form is withdrawn.

**`cast-shadow`: a shadow lying across an open book (0.47).** `CastShadow.swift`, `castShadow.pages` in `flatten.json`, one number a page.
A book's own shade runs along the gutter: at one distance from the gutter the light is the same from head to foot. The
shadow of a hand or a phone is crossed as one goes along the gutter. So:

1. The finished picture is read in cells of 2 mm: the paper's level, with print closed over (each cell the largest, then the
   smallest, of its neighbourhood of three).
2. Left out: 10 mm on either side of the gutter, 10 mm along the other three sides (from the page's own outer edge), cells under three quarters
   of the page's bright paper and those within two cells (pictures), and printed edges, known by a step of 8 % or more between two cells. With under
   half of a page left, nothing is said of it.
3. The middle level at each distance from the gutter is taken away. What is left is smoothed over three cells.
4. The number is the share of the paper where the light changes by more than 3 % over 6 mm along the gutter.

Only a spread that was cut has a number: without a gutter the page's own shade has no known direction. It says that a
shadow's edge can be seen, not how dark the shadow is. A shadow with no edge, and the shade of the gutter itself, it does not see.

Dev, 149 scans, 64 spreads with a number, 51 of them good by eye. 172214 0.087, 171935 0.091 and 172105 0.083 stand over the limit, all
tagged `shadow` by eye; the most on a good one are 212942 0.065, 172012 0.064 and 171856 0.061.

| | Good by eye: marked good / doubted | Doubted by eye: marked good / doubted |
|---|---|---|
| 0.46 | 83 / 21 | 12 / 33 |
| 0.47 | 83 / 21 | 9 / 36 |
| the limit chosen again (half way between the highest good and the lowest doubted above it) with each document left out | 83 / 21 | 9 / 36 |

The verdicts are the same at any limit from 0.066 to 0.082. **How far to trust it.** The good pages nearest the limit have such a shadow
too, only fainter, so the limit is one of degree. The three are three spreads, but of one book in one sitting; leaving one document
out does not test another room or another lamp. Two more pages doubted for a cast shadow stay under it or have no number: 172247
(0.031, marked by `few-readings`) and 182010 (not cut at its gutter).

**`page-beyond` (0.52).** `pageBeyondASide` (`OutlineSides.swift`); `pageBeyond` in `flatten.json`. At 0.51 a scan that took one page of a spread was marked good: the
rules were sure of the page, and no term asked what lay beyond it. An outline that stops at a gutter has as much page again beyond that side.
So the final outline is laid over again across the side, and the share of it that is the page's own paper in some light is taken, in the picture of the search.
Two kinds of side are asked: one that is a gutter by the heights along a quarter of it (`sideAtAGutter`), and one with the page's own colour just beyond it along
half of it (`paperBeyond`), since a book that lies flat shows no valley. What the photo does not show counts as no paper, and so do pictures.

Of the 66 marked spreads of the dev set, 45 have an outline of one page alone (overlap 0.93 or more with half of the mark) among the candidates.

| | one page of a spread, 45 | the outline taken, 155 |
|---|---|---|
| gutter sides only, 0.22 or more | 38 | 0 |
| both kinds, 0.22 or more, as built | 43 | 0 |
| nearest to the limit | under it 114430 0.146 and 154432 0.20 (photographs); over it 155743 0.27 | 084110 0.164, 155315 0.152, both sheets good by eye |

The limit is the middle between 0.164 and 0.272. Put there afresh with each document left out it is 0.21 to 0.24, and no outline taken is marked.
It does not lean on the judge: with `sideUnseen` left out of the score 191026 is one page again, `pageBeyond` is 0.89, and it is marked to check.
**Not proven:** the 45 are candidates of the search, not outlines that were taken; one scan alone has come out this way. A page left out that is mostly photographs is missed. Two sheets that touch, scanned for one of
them, will be marked too.

**`dark-sides`, `uneven-tone` and `stepped-edge` (0.50).** `PaperTone.swift` and `edgePaint`; `paperTone` and `edgePaint.steps` in `flatten.json`.
Seven pages lost their only warning, a ragged edge, when the true edge was read (HISTORY, 2026-12-26), and are still doubted by eye. These
three measure what is wrong on four of them.

- `sides`: strips 12 mm wide along the four sides, without the paint; the middle level of each over the lightest paper (what a tenth
  of the picture is over). Of the three darkest sides the lightest counts: a printed band or a photo to the rim leaves other sides light. A
  spread's pages are read one by one, without the side at the gutter.
- `dark`: squares of 5 mm that are bare (no print) and of the paper's own colour, so not a printed panel, under 0.8 of the lightest paper. Of a
  spread, the darker page's.
- `steps`: from one pixel along a side to the next, how far the depth of the paint jumps; of each jump what is over 2 mm, up to 5 mm, summed over
  the four sides, to the metre of border. A straight, slanted or curled edge has none, a torn one many.

| Dev, 146 pages found | over the limit, all doubted by eye | the next |
|---|---|---|
| `sides` under 0.8 | 122121 0.62, 123917 0.63, 100957 0.71 | 114130 0.87, good |
| `dark` 0.24 or more | 154432 0.30, 162210 0.30 | 120328 0.18, good |
| `steps` 70 or more | 172214 167, 100957 100, 100333 91 | 161909 54, good |

New catches: 123917, 154432, 162210, 100333; no new false alarm. **Each document left out**, the limit put half way between the last doubted
page and the next good one: all four are still caught. `dark` marks no other page. With its nearest good page left out, `sides`
would mark 114130 (marked already) and `steps` would mark 161909: one false alarm more, 21. The terms stand on three, two and three documents, so they are
a start, not a proof. The form of `steps` was chosen after others were tried (allowances from 1 to 4 mm, caps from 3 to 20): with 1.5 to 2.5 mm and caps to 8 the same three lead.

**Three are not caught**, and no limit was bent to reach them; nor is 100304, whose blank share fell from 0.035 to 0.025 (`steps` 15). Against pages good by eye:

- 233545 (a smear at the foot, a stepped side): `steps` 50, under the good 161909's 54. Colour drawn out along a side stands as high on good pages (121740, 121717, 120419).
- 171328 (a strip of jacket or table at a page's foot): 57 mm long; on good pages 185528 156, 182835 141, 162135 108, 154222 72.
- 123938 (a strip of another paper at its left): 182 mm; a printed band or a shade looks the same: 144808 213, 232919 198, 094826 175.
