import Foundation
import FlattenKit
import FlattenEval

let usage = """
flatscan-analyze: measure a FlatScan capture, or make a synthetic one.

  flatscan-analyze <capture-folder> [options]
      --roi x,y,w,h     page rectangle in depth pixels of the first frame (default: automatic).
                        With --lean it is taken as the page: the edges are not looked for.
      --out dir         where to write report.json, report.txt and the flattened page
                        (default: <capture-folder>/analysis)
      --max-frames n    use only the first n depth frames
      --depth-scale X   multiply every depth reading by X (default 1: the sensor's word; a trial
                        value for one phone is 0.974, see docs/HISTORY.md)
      --max-panels n    most panels the tier-2 fit may use (default 4)
      --dpi n           resolution of the flattened page (default 150)
      --max-pixels n    most pixels in the flattened page before the DPI is lowered (default 6000000)
      --cell-mm x       height-field cell size (default: one depth pixel's footprint)
      --min-confidence c  ignore depth pixels with confidence below c (0, 1 or 2; default 0)
      --no-curve        skip the noise-against-frames curve
      --pixel-center-offset 0|0.5
                        how the principal point scales to the depth map: 0 follows the
                        format doc (default); 0.5 assumes pixel centres at integer indices
      --lean            run what the phone app runs instead (flattenCapture): writes the
                        flattened and single-plane pictures and flatten.json, prints the
                        time per stage. --still-index n picks the photo (default: the first).
                        Where the photo cannot be decoded (JPEG on Linux) a blank gradient
                        of its size stands in, which is enough for timing.
      --no-edges        with --lean: do not look for the page's edges in the photo; use
                        everything near the page's depth, as before edge finding
      --no-shading      with --lean: leave the light on the flattened picture as the photo has it
      --no-smooth       with --lean: flat panels only; do not try a smooth curve for the profile
      --no-fall-off     with --lean: fit depth that falls away at a lifted edge as it stands
      --no-side-relief  with --mesh: do not raise the net where the paper's sides bend
      --ends-and-folds  with --mesh: lifted ends and folds together (off by default): depth beside an edge
                        that stands off the table is a floor only, the paper's sides are read against
                        the whole side, and a fold may cross the sheet at a lean
      --crease-witnesses  with --mesh: place each crease by witnesses (kinks in the paper's sides and in
                        print, the shading step, the crease's own line, depth) and fit it as a crease
                        with bent flanks (see CreaseWitness.swift); --no-crease-witnesses turns it off.
                        --crease-opt band=MM,window=MM,gain=X,min=MM,most=MM,blur=MM,move=MM,agree=MM,sides=0|1
      --smooth-gain X   with --lean: use the curve when its fit error is under X times the panels' (default 1: the score decides)
      --flank MM        with --lean: beside a crease the smooth curve keeps sharp, the paper may roll
                        up to the crease in waves this short (default 0: one smoothing everywhere; 15 is a trial value)
      --no-square       with --lean: do not warp the page to a true rectangle
      --no-polish       with --lean: do not straighten the print by its own lines
      --shape NAME      with --synthetic: cone (one corner lifted by --lift-mm, default 40),
                        corners (two corners lifted), pucker (a pucker opening from one edge),
                        roll (rolled, --radius-mm, default 120), curl (both ends curled)
      --mesh            with --lean: a prototype; settle a fine net on the depth readings,
                        then on the photo's lines of print and the paper's sides, and
                        flatten through it (--mesh-spacing MM, default 6). The polish by
                        the print's lines still looks afterwards, and seldom finds anything.
      --parallax        with --lean, best with --mesh: a prototype; use the capture's other
                        photos to find the fine relief depth blurs away (a book's gutter, a
                        sharp crease) from how the print shifts between them. Needs the
                        phone to have moved 6 mm or more. (--parallax-opt floor=MM, default 1.5: drop corrections smaller; length=PCT: most the relief may lengthen the surface (default 0, no limit); strip=SHARE: most the relief may lengthen any strip (default 0, no limit; 0.1 with --photo-relief); stripwidth=MM, default 5; detail=MM, default
                        40: keep only relief finer than this; --parallax-dump FILE)
      --photo-relief    with --lean: when the capture's other photos can measure the paper's
                        height (two or more, the farthest 12 mm or more away), run --parallax and, with --mesh,
                        the crease layer with measured cusps only; otherwise neither (--no-photo-relief turns it off).
                        --crease-opt kink=1 also lays cusps whose height the kinks alone gave (experiments).
      --wrinkles        with --lean or --score-image: say whether fine wrinkles look to be
                        left in the flattened picture, from its shading and its print (a report only)
      --no-straighten-edges  with --lean: leave the trimmed sides as found (the sides are
                        moved onto straight lines by default, see EdgeStraighten.swift)
      --trim-straight   with --lean: lay the trimmed edge on straight pieces (TrimOptions.straighten)
      --no-seams        with --lean: do not even the light across fold seams (SeamLight.swift)
      --edge-measure    with --no-straighten-edges: still report how far the trimmed sides
                        wander from straight (the straightening's plan, nothing moved)
      --edge-broad-move MM, --edge-broad-reach MM, --edge-broad-smooth MM
                        the straightening's broad part: most it moves, how far in it reaches,
                        how broad (EdgeStraightenOptions; off unless --edge-broad-move is given, 4 was tried)
      --edge-broad-about-picture
                        the broad part is the side's wander about the picture's side
      --edge-no-print-check
                        do not hold the straightening to the print along the sides
      --paper NAME      with --mesh: the paper is letter, a4 or legal; its sides are held
                        that shape apart
      (with --lean, a bound spread is looked for after flattening: spread.json says what was
                        found, and when it splits, flattened-page1 and flattened-page2 are its two pages;
                        flattened.* is the whole spread as before. --spread-off skips the look;
                        --spread-opt name=value,... sets SpreadOptions by the names in SpreadOptions.set)
      --score-target    with --lean (implied): the capture is of the printed dot target
                        (docs/target). Scores the flattened picture, the single-plane one and
                        the photo with its four page corners pulled square (no depth), by how
                        far the dots lie from where they were printed; prints a table, writes
                        scores.json and target-*.ppm (dots found, what is left ×5)
      --print-scale f   with --score-target: the sheet was printed at f of true size
                        (ruler's reading of the 200 mm bar over 200; inches x 25.4 / 200).
                        Default 1. The dots are expected that much closer; all scores stay
                        in real millimetres. Used by the scorer only, never by the flattener
      --score-lines     the same three pictures by how straight and how parallel their
                        lines of print are: for any printed page, no target needed
      --edge-debug file with --lean: also write the picture the edges were looked for in
                        (the photo as seen from straight above the page's plane), with the line candidates in
                        colour and the outline chosen in green, or red when not trusted;
                        prints what the search saw. PPM on Linux, PNG on macOS.

  flatscan-analyze --score-image file --dpi n [--score-target] [--print-scale f] [--score-lines] [--out dir]
      score one picture (PPM, or PNG/JPEG on macOS) that shows the page and no more

  flatscan-analyze --synthetic --out dir [options]
      --target          print the dot target on the sheet (on a desk unless --scene says otherwise)
      --fold-angles a,b folds in degrees from flat, one per crease; "" or 0 creases = flat
                        (default 30,-30: a letter in thirds)
      --frames n        depth frames (default 60)
      --noise-mm x      depth noise sigma per frame (default 3)
      --corr-px r       blur radius of the noise in pixels, 0 = independent (default 0)
      --distance-cm d   camera distance (default 35)      --tilt deg   camera tilt (default 10)
      --shake-mm x      hand shake translation sigma (default 2)
      --shake-deg x     hand shake rotation sigma (default 0.3)
      --pose-error-mm x --pose-error-deg x   tracking error per frame (default 0)
      --dropout p       fraction of depth pixels lost (default 0)
      --background-cm d flat surface this far behind the sheet (default none)
      --move-at k       the page moves at frame k: --move-lift-mm x and/or --move-fold-deg x
      --still WxH       still size (default 2016x1512)    --seed s
      --depth WxH       depth map size (default 256x192)
      --scene name      what the sheet lies on: desk, board (a notice board with other
                        sheets), empty-desk or empty-board (no page at all); default none
      --others n        other sheets in the scene     --standoff-mm x   gap behind the sheet

  flatscan-analyze --sweep [--quick]
      print accuracy tables over synthetic conditions (slow; build with -c release)
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("error: " + message + "\n").utf8))
    exit(1)
}

// MARK: argument parsing

var positional: [String] = []
var flags: [String: String] = [:]
let booleanFlags: Set<String> = ["--synthetic", "--sweep", "--quick", "--no-curve", "--lean", "--score-target", "--score-lines", "--target", "--no-edges", "--no-shading", "--no-smooth", "--no-fall-off", "--no-side-relief", "--ends-and-folds", "--crease-witnesses", "--no-crease-witnesses", "--no-square", "--no-polish", "--mesh", "--parallax", "--wrinkles", "--no-straighten-edges", "--trim-straight", "--no-seams", "--edge-measure", "--photo-relief", "--no-photo-relief", "--uses-other-photos", "--edge-broad-about-picture", "--edge-no-print-check", "--sheet-condition", "--each-frame", "--half", "--spread-off", "--help", "-h"]
do {
    var args = Array(CommandLine.arguments.dropFirst())
    while !args.isEmpty {
        let a = args.removeFirst()
        if a.hasPrefix("--") || a == "-h" {
            if booleanFlags.contains(a) { flags[a] = "1" }
            else if args.isEmpty { fail("\(a) needs a value") }
            else { flags[a] = args.removeFirst() }
        } else {
            positional.append(a)
        }
    }
}
func double(_ name: String) -> Double? {
    guard let s = flags[name] else { return nil }
    guard let v = Double(s) else { fail("\(name): '\(s)' is not a number") }
    return v
}
func int(_ name: String) -> Int? {
    guard let s = flags[name] else { return nil }
    guard let v = Int(s) else { fail("\(name): '\(s)' is not a whole number") }
    return v
}

if flags["--uses-other-photos"] != nil, positional.isEmpty {
    // For tools/eval_loop.py: whether this build's default flattening may use a capture's
    // other photos, so that they are unpacked for it.
    print(FlattenOptions().reliefWhenPhotosMeasure || FlattenOptions.app.reliefWhenPhotosMeasure ? "yes" : "no")
    exit(0)
}
if flags["--help"] != nil || flags["-h"] != nil || (positional.isEmpty && flags.isEmpty) {
    print(usage)
    exit(0)
}

// MARK: synthetic capture

func syntheticConfig() -> SyntheticConfig {
    var cfg = SyntheticConfig()
    if let s = flags["--fold-angles"] {
        let parts = s.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let angles = parts.map { p -> Double in
            guard let v = Double(p) else { fail("--fold-angles: '\(p)' is not a number") }
            return v
        }
        cfg.sheet = .letter(foldAnglesDeg: angles)
    }
    if let name = flags["--shape"] {
        let lift = (double("--lift-mm") ?? 40) / 1000
        switch name {
        case "cone": cfg.surface = ConeSheetSpec.liftedCorner(lift: lift).surface()
        case "corners": cfg.surface = ConeSheetSpec.twoCorners(lift: lift).surface()
        case "pucker": cfg.surface = ConeSheetSpec.pucker(valleyDeg: double("--valley-deg") ?? 30).surface()
        case "roll": cfg.sheet = .rolled(radius: double("--radius-mm").map { $0 / 1000 } ?? 0.12)
        case "curl": cfg.sheet = .curledEnds(curl: 0.07, turnDeg: 50)
        default: fail("--shape wants cone, corners, pucker, roll or curl")
        }
    }
    if let v = int("--frames") { cfg.frameCount = max(1, v) }
    cfg.noiseSigma = (double("--noise-mm") ?? 3) / 1000
    if let v = int("--corr-px") { cfg.noiseCorrelationRadius = v }
    if let v = double("--distance-cm") { cfg.distance = v / 100 }
    if let v = double("--tilt") { cfg.tiltDeg = v }
    if let v = double("--shake-mm") { cfg.shakeTranslationSigma = v / 1000 }
    if let v = double("--shake-deg") { cfg.shakeRotationSigmaDeg = v }
    if let v = double("--pose-error-mm") { cfg.poseErrorTranslationSigma = v / 1000 }
    if let v = double("--pose-error-deg") { cfg.poseErrorRotationSigmaDeg = v }
    if let v = double("--dropout") { cfg.dropoutRate = v }
    if let v = double("--background-cm") { cfg.backgroundDistance = v / 100 }
    if let v = int("--move-at") { cfg.moveAtFrame = v }
    if let v = double("--move-lift-mm") { cfg.moveLift = v / 1000 }
    if let v = double("--move-fold-deg") { cfg.moveFoldDeltaDeg = v }
    if let v = int("--seed") { cfg.seed = UInt64(max(0, v)) }
    if let name = flags["--scene"] {
        switch name {
        case "desk": cfg.scene = .desk()
        case "board": cfg.scene = .board()
        case "empty-desk": cfg.scene = .desk(); cfg.scene?.pagePresent = false
        case "empty-board": cfg.scene = .board(); cfg.scene?.pagePresent = false
        default: fail("--scene wants desk, board, empty-desk or empty-board")
        }
        if let v = int("--others") { cfg.scene?.otherSheets = max(0, v) }
        if let v = double("--standoff-mm") { cfg.scene?.standoff = v / 1000 }
    }
    if flags["--target"] != nil {
        var scene = cfg.scene ?? .desk(otherSheets: 0)
        scene.printMargin = 0
        scene.ink = { s, t in TargetGeometry.ink(x: t * 1000, y: s * 1000, soft: 0.3) }
        cfg.scene = scene
    }
    cfg.stillWidth = 2016; cfg.stillHeight = 1512
    if let s = flags["--depth"] {
        let p = s.lowercased().split(separator: "x").compactMap { Int($0) }
        guard p.count == 2, p[0] > 0, p[1] > 0 else { fail("--depth wants WxH, e.g. 768x576") }
        cfg.depthWidth = p[0]; cfg.depthHeight = p[1]
    }
    if let s = flags["--still"] {
        let p = s.lowercased().split(separator: "x").compactMap { Int($0) }
        guard p.count == 2, p[0] > 0, p[1] > 0 else { fail("--still wants WxH, e.g. 2016x1512") }
        cfg.stillWidth = p[0]; cfg.stillHeight = p[1]
    }
    return cfg
}

if flags["--synthetic"] != nil {
    guard let out = flags["--out"] else { fail("--synthetic needs --out dir") }
    let cfg = syntheticConfig()
    let cap = makeSyntheticCapture(cfg)
    let folder = URL(fileURLWithPath: out)
    do {
        if ImageFiles.canDecodeJPEG {
            try cap.write(to: folder, stillFileName: "image_0000.jpg", encodeStill: { ImageFiles.jpegData($0) })
        } else {
            try cap.write(to: folder)
        }
    } catch { fail("could not write \(out): \(error)") }
    print("Wrote synthetic capture to \(folder.path)")
    print("  \(cfg.frameCount) depth frames \(cfg.depthWidth)x\(cfg.depthHeight), noise \(cfg.noiseSigma * 1000) mm, folds \(cfg.sheet.foldAnglesDeg) deg")
    print("  true crease positions across the page: \(cfg.sheet.creasePositions.map { String(format: "%.1f mm", $0 * 1000) })")
    print("Analyze it with: flatscan-analyze \(folder.path)")
    exit(0)
}

if flags["--sweep"] != nil {
    runSweep(quick: flags["--quick"] != nil)
    exit(0)
}

let wantTarget = flags["--score-target"] != nil, wantLines = flags["--score-lines"] != nil
let printScale = double("--print-scale") ?? 1
guard printScale > 0.5, printScale < 2 else { fail("--print-scale wants the printed size over the true size, such as 0.954") }

if let path = flags["--score-image"] {
    guard let dpi = double("--dpi"), dpi > 0 else { fail("--score-image needs --dpi") }
    guard let image = ImageFiles.load(URL(fileURLWithPath: path)) else { fail("cannot read \(path)") }
    do {
        let out = flags["--out"].map { URL(fileURLWithPath: $0) }
        if flags["--wrinkles"] != nil {
            if let wr = wrinkleSignal(image, mmPerPixel: 25.4 / dpi) {
                let bend = wr.printBendMM.map { ", print bend \($0) mm RMS, \(wr.printMedianBendMM ?? 0) median, \(wr.linesMeasured ?? 0) lines" } ?? ", print not measured"
                print("wrinkles: \(wr.likely ? "likely left" : "not likely"); score \(wr.score), typical \(wr.typicalPercent)%, strong \(wr.strongPercent)%, blank paper \(wr.blankShare)\(bend)")
            } else {
                print("wrinkles: too little blank paper to tell")
            }
            if !wantTarget && !wantLines { exit(0) }
        }
        if let o = out { try FileManager.default.createDirectory(at: o, withIntermediateDirectories: true) }
        try runScores([ScoringPicture(name: "picture", image: image, mmPerPixel: 25.4 / dpi, pageFills: true)],
                      target: wantTarget || !wantLines, lines: wantLines || !wantTarget, outDir: out, printScale: printScale)
    } catch { fail("\(error)") }
    exit(0)
}

// Hidden: the sheet-condition measure over capture folders (SheetConditionRun.swift).
if flags["--sheet-condition"] != nil {
    runSheetCondition(folders: positional, window: double("--window") ?? 0.5,
                      perFrame: flags["--each-frame"] != nil, half: flags["--half"] != nil, previewDir: flags["--preview-dir"])
    exit(0)
}

// MARK: analysis of a capture folder

guard positional.count == 1 else { fail("expected one capture folder\n\n" + usage) }
let folder = URL(fileURLWithPath: positional[0])
var options = AnalysisOptions()
if let s = flags["--roi"] {
    let p = s.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    guard p.count == 4, p[2] > 0, p[3] > 0 else { fail("--roi wants x,y,w,h in depth pixels") }
    options.roi = PixelRect(x: p[0], y: p[1], width: p[2], height: p[3])
}
if let v = int("--max-frames") { options.maxFrames = max(1, v) }
if let v = double("--depth-scale"), v > 0 { options.depthScale = Float(v) }
if let v = int("--max-panels") { options.fold.maxPanels = max(1, v) }
if let v = double("--cell-mm") { options.cellSize = v / 1000 }
if let v = int("--min-confidence") { options.region.minConfidence = UInt8(max(0, min(255, v))) }
if flags["--no-curve"] != nil { options.computeCurve = false }
if let v = double("--pixel-center-offset") {
    guard v == 0 || v == 0.5 else { fail("--pixel-center-offset wants 0 or 0.5") }
    options.pixelCenterOffset = v
}
let dpi = double("--dpi") ?? 150
let outDir = flags["--out"].map { URL(fileURLWithPath: $0) } ?? folder.appendingPathComponent("analysis")

if flags["--lean"] != nil || wantTarget || wantLines {
    do {
        let capture = try Capture(folder: folder)
        guard !capture.manifest.stills.isEmpty else { fail("the capture has no photo") }
        let index = int("--still-index") ?? capture.manifest.stills[0].index
        guard let still = capture.manifest.stills.first(where: { $0.index == index }) else {
            fail("no photo with index \(index)")
        }
        let decodeStart = ProcessInfo.processInfo.systemUptime
        var image = ImageFiles.load(folder.appendingPathComponent(still.imageFile))
        if image == nil {
            print("note: cannot decode \(still.imageFile) here; using a blank gradient of \(still.imageWidth)x\(still.imageHeight)")
            var g = RGB8Image(width: still.imageWidth, height: still.imageHeight)
            g.pixels.withUnsafeMutableBufferPointer { p in
                for y in 0..<still.imageHeight {
                    for x in 0..<still.imageWidth {
                        let i = (y * still.imageWidth + x) * 3
                        p[i] = UInt8(x * 255 / max(1, still.imageWidth - 1))
                        p[i + 1] = UInt8(y * 255 / max(1, still.imageHeight - 1))
                        p[i + 2] = (x / 64 + y / 64) % 2 == 0 ? 200 : 120
                    }
                }
            }
            image = g
        }
        let decodeTime = ProcessInfo.processInfo.systemUptime - decodeStart
        var fo = FlattenOptions()
        fo.dpi = dpi
        if let m = double("--max-pixels"), m > 0 { fo.maxOutputPixels = Int(m) }
        fo.analysis = options
        if flags["--no-edges"] != nil { fo.findEdges = false }
        if flags["--no-shading"] != nil { fo.evenShading = false }
        if flags["--no-smooth"] != nil { fo.analysis.fold.smoothProfile = false }
        if flags["--no-fall-off"] != nil { fo.analysis.fold.edgeFallOff = false }
        if flags["--no-side-relief"] != nil { fo.mesh.sideRelief = false }
        if flags["--ends-and-folds"] != nil { fo.mesh.endsAndFolds = true }
        if flags["--crease-witnesses"] != nil { fo.mesh.crease.enabled = true }
        if flags["--no-crease-witnesses"] != nil { fo.mesh.crease.enabled = false }
        if let list = flags["--crease-opt"] {
            for part in list.split(separator: ",") {
                let kv = part.split(separator: "=", maxSplits: 1)
                guard kv.count == 2, let v = Double(kv[1]) else { fail("--crease-opt: bad entry \(part)") }
                switch kv[0] {
                case "band": fo.mesh.crease.band = v / 1000
                case "window": fo.mesh.crease.window = v / 1000
                case "gain": fo.mesh.crease.kinkGain = v
                case "min": fo.mesh.crease.minHeight = v / 1000
                case "most": fo.mesh.crease.mostHeight = v / 1000
                case "blur": fo.mesh.crease.depthBlur = v / 1000
                case "move": fo.mesh.crease.moveCrease = v / 1000
                case "sides": fo.mesh.crease.thenSides = v != 0
                case "agree": fo.mesh.crease.agree = v / 1000
                case "layer": fo.mesh.crease.layer = v != 0
                case "even": fo.mesh.crease.evenHeight = v
                case "z": fo.mesh.crease.cuspZ = v
                case "each": fo.mesh.crease.cuspEachSide = v
                case "cuspmin": fo.mesh.crease.cuspMinHeight = v / 1000
                case "every": fo.mesh.crease.cuspEvery = v / 1000
                case "explain": fo.mesh.crease.explain = v != 0
                case "mean": fo.mesh.crease.keepMean = v != 0
                case "turn": fo.mesh.crease.netTurn = v
                case "judge": fo.mesh.crease.printJudges = v != 0
                case "stretch": fo.mesh.crease.mostStretch = v
                case "square": fo.mesh.crease.squareTilt = v
                case "bow": fo.mesh.crease.overBow = v
                case "prior": fo.mesh.crease.kinkShapePrior = v != 0
                case "perheight": fo.mesh.crease.reachPerHeight = v
                case "mostkink": fo.mesh.crease.mostKinkHeight = v / 1000
                case "photos": fo.mesh.crease.heightsFromPhotos = v != 0
                case "kink": fo.mesh.crease.kinkCusps = v != 0
                case "photoonly": fo.mesh.crease.photoOnlyCusps = v != 0
                case "pz": fo.mesh.crease.cuspParallaxZ = v
                case "pleast": fo.mesh.crease.cuspParallaxLeast = v / 1000
                default: fail("--crease-opt: unknown \(kv[0])")
                }
            }
        }
        if let g = double("--smooth-gain") { fo.analysis.fold.smoothGain = g }
        if let f = double("--flank") { fo.analysis.fold.flankWavelength = max(0, f) / 1000 }
        if flags["--no-square"] != nil { fo.squarePage = false }
        if flags["--no-polish"] != nil { fo.polishLines = false }
        if flags["--mesh"] != nil { fo.sheetMesh = true }
        if flags["--trim-straight"] != nil { fo.trim.straighten = true }
        if flags["--no-seams"] != nil { fo.shading.evenSeams = false }
        if flags["--no-straighten-edges"] != nil { fo.straightenEdges = false }
        if flags["--edge-measure"] != nil, !fo.straightenEdges {
            // Measure the sides' wander only: the plan is made, nothing is moved.
            fo.straightenEdges = true
            fo.edgeStraighten.maxMove = 0
            fo.edgeStraighten.broadMaxMove = 0
        }
        if let v = double("--edge-broad-move") { fo.edgeStraighten.broadMaxMove = max(0, v) / 1000 }
        if let v = double("--edge-broad-reach") { fo.edgeStraighten.broadFalloff = max(0, v) / 1000 }
        if let v = double("--edge-broad-smooth") { fo.edgeStraighten.broadSmooth = max(0, v) / 1000 }
        if flags["--edge-broad-about-picture"] != nil { fo.edgeStraighten.broadAboutLine = false }
        if flags["--edge-no-print-check"] != nil { fo.edgeStraighten.printCheck = false }
        var extraStills: [ExtraStill] = []
        if flags["--parallax"] != nil { fo.parallax.enabled = true }
        // The other photos: for parallax relief, and with the crease layer on for the
        // height of creases (which needs them further apart).
        if flags["--photo-relief"] != nil { fo.reliefWhenPhotosMeasure = true }
        if flags["--no-photo-relief"] != nil { fo.reliefWhenPhotosMeasure = false }
        if fo.wantsOtherPhotos(stills: capture.manifest.stills, stillIndex: index) {
            for other in capture.manifest.stills where other.index != index {
                if let im = ImageFiles.load(folder.appendingPathComponent(other.imageFile)) {
                    extraStills.append(ExtraStill(record: other, image: im))
                }
            }
        }
        if let list = flags["--parallax-opt"] {
            for item in list.split(separator: ",") {
                let kv = item.split(separator: "=")
                guard kv.count == 2, let v = Double(kv[1]) else { fail("--parallax-opt: cannot read '\(item)'") }
                switch String(kv[0]) {
                case "bend": fo.parallax.bendScale = v / 1000
                case "cell": fo.parallax.cell = v / 1000
                case "width": fo.parallax.workWidth = Int(v)
                case "patch": fo.parallax.patch = Int(v)
                case "step": fo.parallax.step = Int(v)
                case "search": fo.parallax.search = Int(v)
                case "texture": fo.parallax.minTexture = v
                case "score": fo.parallax.minScore = v
                case "sigma": fo.parallax.maxHeightSigma = v / 1000
                case "baseline": fo.parallax.minBaseline = v / 1000
                case "rounds": fo.parallax.rounds = Int(v)
                case "gain": fo.parallax.gain = v
                case "detail": fo.parallax.detail = v / 1000
                case "only": fo.parallax.only = Int(v)
                case "length": fo.parallax.maxLengthGain = v
                case "strip": fo.parallax.maxStripStretch = v; fo.parallax.measuredStripStretch = v
                case "stripwidth": fo.parallax.stripWidth = v / 1000
                case "floor": fo.parallax.floor = v / 1000
                case "tilt": fo.parallax.keepTilt = v != 0
                case "shift": fo.parallax.poseShift = v / 1000
                case "turn": fo.parallax.poseTurn = v * Double.pi / 180
                case "penalty": fo.parallax.fitPenalty = v
                case "sharp": fo.parallax.sharpCreases = v != 0
                case "sheetrounds": fo.parallax.sheetRounds = Int(v)
                default: fail("--parallax-opt: no option '\(kv[0])'")
                }
            }
        }
        if let v = flags["--mesh-spacing"], let mm = Double(v) { fo.mesh.spacing = mm / 1000 }
        if let v = flags["--paper"] {
            switch v.lowercased() {
            case "letter": fo.mesh.paper = (0.2159, 0.2794)
            case "a4": fo.mesh.paper = (0.210, 0.297)
            case "legal": fo.mesh.paper = (0.2159, 0.3556)
            default: fail("--paper: letter, a4 or legal")
            }
        }
        // For experiments: --mesh-opt stretch=0.04,bend=0.5,data=0.5,cg=120,rounds=40,step=4,slack=10,anchor=30,huber=1.5,crease=8,grow=1,verbose=1
        if let list = flags["--mesh-opt"] {
            for item in list.split(separator: ",") {
                let kv = item.split(separator: "=")
                guard kv.count == 2, let v = Double(kv[1]) else { fail("--mesh-opt: cannot read '\(item)'") }
                switch String(kv[0]) {
                case "stretch": fo.mesh.stretchSigma = v / 1000
                case "bend": fo.mesh.bendSigma = v / 1000
                case "data": fo.mesh.dataSigma = v / 1000
                case "datahuber": fo.mesh.dataHuber = v / 1000
                case "cg": fo.mesh.solverSteps = Int(v)
                case "depthcg": fo.mesh.depthSolverSteps = Int(v)
                case "rounds": fo.mesh.iterations = Int(v)
                case "step": fo.mesh.maxStep = v / 1000
                case "slack": fo.mesh.slackAtStart = v
                case "tighten": fo.mesh.tightenRounds = Int(v)
                case "anchor": fo.mesh.anchorSigma = v / 1000
                case "huber": fo.mesh.bendHuber = v
                case "crease": fo.mesh.creaseFreedom = v
                case "grow": fo.mesh.grow = v != 0
                case "margin": fo.mesh.growMargin = v / 1000
                case "reach": fo.mesh.roundReach = v / 1000
                case "rim": fo.mesh.rim = Int(v)
                case "edgeband": fo.mesh.edgeBand = v / 1000
                case "edgelow": fo.mesh.edgeLow = v
                case "edgedrop": fo.mesh.edgeDrop = v / 1000
                case "ends": fo.mesh.liftedEnds = v != 0
                case "endlow": fo.mesh.endLow = v
                case "endreach": fo.mesh.endReach = v / 1000
                case "sidewhole": fo.mesh.sideReliefWhole = v != 0
                case "sidemin": fo.mesh.sideReliefMinHeight = v / 1000; fo.mesh.sideReliefMoreHeight = v / 2000
                case "sideslant": fo.mesh.sideSlantMost = v
                case "sideslantcost": fo.mesh.sideSlantCost = v
                case "sideagree": fo.mesh.sideReliefAgree = v
                case "verbose": fo.mesh.verbose = v != 0
                case "sidehuber": fo.mesh.sideHuber = v / 1000
                case "sidegain": fo.mesh.sideReliefGain = v
                case "sidemost": fo.mesh.sideReliefMost = v / 1000
                case "lines": fo.mesh.lines = v != 0
                case "sides": fo.mesh.sides = v != 0
                case "line": fo.mesh.lineSigma = v / 1000
                case "linehuber": fo.mesh.lineHuber = v / 1000
                case "side": fo.mesh.sideSigma = v / 1000
                case "pull": fo.mesh.sizePull = v
                case "depthrounds": fo.mesh.depthRounds = Int(v)
                case "photorounds": fo.mesh.photoRounds = Int(v)
                case "traces": fo.mesh.traces = Int(v)
                case "nearprint": fo.mesh.depthNearPrint = v
                case "single": fo.mesh.singleReadingSigma = v
                case "linepx": fo.mesh.linePixel = v / 1000
                case "margins": fo.mesh.margins = v != 0
                case "marginsigma": fo.mesh.marginSigma = v / 1000
                case "marginhuber": fo.mesh.marginHuber = v / 1000
                case "shape": fo.mesh.paperByShape = v != 0
                case "gate": fo.mesh.flatGate = v != 0
                case "gatesigma": fo.mesh.gateSigma = v / 1000
                case "gatequiet": fo.mesh.gateQuiet = v / 1000; fo.mesh.gateLoud = 2 * v / 1000
                case "gatefew": fo.mesh.gateFewLoud = v; fo.mesh.gateManyLoud = max(fo.mesh.gateManyLoud, v + 0.01)
                case "gatemany": fo.mesh.gateManyLoud = v
                case "polish": fo.mesh.polishAfter = v != 0
                case "creasestrings": fo.mesh.creaseStrings = v != 0
                default: fail("--mesh-opt: no option '\(kv[0])'")
                }
            }
        }
        // For experiments: --page-opt carry=0,directions=0,smallside=70,overhangrim=0,inner=0,middle=0,patch=0
        if let list = flags["--page-opt"] {
            for item in list.split(separator: ",") {
                let kv = item.split(separator: "=")
                guard kv.count == 2, let v = Double(kv[1]) else { fail("--page-opt: cannot read '\(item)'") }
                switch String(kv[0]) {
                case "carry": fo.edges.carriesOnPastABand = v != 0
                case "directions": fo.edges.triesOtherDirections = v != 0
                case "smallside": fo.edges.smallSide = v / 1000
                case "inner": fo.edges.sheetOnALargerThing = v != 0
                case "middle": fo.edges.boundDownTheMiddle = v != 0
                case "patch": fo.edges.stepsInOnePatch = v != 0
                case "overhangrim": fo.trim.overhangEndsAtADarkerStep = v != 0
                default: fail("--page-opt: no option '\(kv[0])'")
                }
            }
        }
        fo.wantEdgeDebug = flags["--edge-debug"] != nil
        if flags["--spread-off"] != nil { fo.spread.enabled = false }
        if let list = flags["--spread-opt"] {
            for pair in list.split(separator: ",") {
                let kv = pair.split(separator: "=").map(String.init)
                guard kv.count == 2, let v = Double(kv[1]), fo.spread.set(kv[0], v) else { fail("--spread-opt: cannot read '\(pair)'") }
            }
        }
        let r = try flattenCapture(folder: folder, still: image!, stillIndex: index, options: fo,
                                   extraStills: extraStills, progress: { print("  ... \($0)") })
        for line in r.edgeLog where line.hasPrefix("parallax") { print("  \(line)") }
        if let path = flags["--parallax-dump"], let f = r.relief {
            let text = f.table().map { $0.map { String(format: "%.5f", $0) }.joined(separator: " ") }.joined(separator: "\n")
            try text.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
        }
        if let pt = r.summary.timings.parallax { print(String(format: "  parallax took %.2f s", pt)) }
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        try ImageFiles.save(r.flattened, to: outDir.appendingPathComponent("flattened." + ImageFiles.outputExtension))
        if let p = r.plain { try ImageFiles.save(p, to: outDir.appendingPathComponent("plain." + ImageFiles.outputExtension)) }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(r.summary).write(to: outDir.appendingPathComponent("flatten.json"))
        // A bound spread: its two pages beside the whole (extra files; the whole is unchanged).
        for (k, page) in r.spreadPages.enumerated() {
            try ImageFiles.save(page, to: outDir.appendingPathComponent("flattened-page\(k + 1)." + ImageFiles.outputExtension))
        }
        if let sp = r.summary.spread {
            try enc.encode(sp).write(to: outDir.appendingPathComponent("spread.json"))
            print(String(format: "  spread: %@, confidence %.2f, gutter at %.1f mm (%.0f%%) along %@; valley %.1f mm on %.0f%%, other fold %.1f mm, clear band %.1f mm, ink across %.3f, lines %@, gutter darker %.3f",
                         sp.split ? "SPLIT" : "one page", sp.confidence, sp.gutterMM, sp.gutterShare * 100, sp.axis,
                         sp.valleyDepthMM, sp.fullHeightShare * 100, sp.otherFoldMM, sp.corridorMM, sp.corridorInk,
                         sp.linesAcross.joined(separator: "/"), sp.gutterDarker))
            print(String(format: "  spread gutter: depth put it at %.1f mm; pages [%d, %d) and [%d, %d) of %d px; outer sides trimmed %.1f and %.1f mm",
                         sp.valleyAtMM, sp.firstStart, sp.firstEnd, sp.secondStart, sp.secondEnd, sp.extent,
                         sp.outerTrimMM[0], sp.outerTrimMM[1]))
            if sp.split { print("  spread pages: \(sp.firstMM) and \(sp.secondMM) mm") }
            print("  spread why: " + sp.reasons.joined(separator: "; "))
        }
        let s = r.summary, t = s.timings
        if let path = flags["--edge-debug"] {
            for line in r.edgeLog { print("  edges: \(line)") }
            if let d = r.edgeDebug {
                try ImageFiles.save(d, to: URL(fileURLWithPath: path))
                print("  edges: wrote \(path)")
            } else {
                print("  edges: no debug picture (edges were not looked for)")
            }
        }
        print(s.plainWords)
        if s.pageFound == true, let c = s.pageCorners {
            print("  page: \(s.pageWidthMM ?? 0) x \(s.pageHeightMM ?? 0) mm" + (s.paperSize.map { " (\($0))" } ?? "")
                  + ", confidence \(s.pageConfidence ?? 0); corners in the photo: "
                  + c.map { String(format: "(%.0f, %.0f)", $0[0], $0[1]) }.joined(separator: " "))
        }
        print("  mode: \(s.poseMode.rawValue); photo placed by \(s.stillPoseTracked ? "its tracked pose" : "the nearest depth reading")")
        print("  flattened \(s.widthPixels)x\(s.heightPixels) px, \(s.widthMM) x \(s.heightMM) mm at \(Int(s.dpi)) DPI"
              + (s.plainWidthPixels.map { "; plain \($0)x\(s.plainHeightPixels ?? 0) px" } ?? ""))
        if let p = s.singlePlaneRmsMM { print("  distance from one plane: \(p) mm RMS; from the fold model: \(s.residualRmsMM) mm RMS") }
        for c in s.creases { print("  crease at \(c.positionMM) mm, fold \(c.foldAngleDeg) deg") }
        print(String(format: "  seconds: load %.3f, region %.3f, points %.3f, align %.3f, fit %.3f, flatten %.3f, plain %.3f; total %.3f (photo decode or synthesis, not counted: %.3f)",
                     t.load, t.region, t.points, t.align, t.fit, t.flatten, t.plain, t.total, decodeTime))
        if let m = s.sheetMesh {
            print("  mesh: \(m.nodes) nodes, \(m.rounds) rounds, \(m.seconds) s; depth points \(m.startRmsMM) -> \(m.residualRmsMM) mm from the surface; \(m.grownPoints) points beyond the outline; sides moved (mm) \(m.sidesMovedMM); stretch \(m.worstStretchPercent)%; picture moved \(m.pictureShiftRmsMM) mm RMS, \(m.pictureShiftMaxMM) mm at most")
        }
        if let path = flags["--mesh-dump"], let m = r.mesh,
           let entry = capture.manifest.stills.first(where: { $0.index == index }) {
            // The net as numbers, for drawing: each node in world metres and in photo pixels.
            let k = entry.intrinsics(forWidth: image!.width, height: image!.height, pixelCenterOffset: fo.analysis.pixelCenterOffset)
            var world: [[Double]] = [], pixel: [[Double]] = []
            for n in m.nodes {
                world.append([n.x, n.y, n.z])
                let uv = k.project(r.worldToCamera.transformPoint(n))
                pixel.append(uv.map { [$0.x, $0.y] } ?? [-1, -1])
            }
            let dump: [String: Any] = ["nx": m.nx, "ny": m.ny, "spacing": m.spacing, "world": world, "pixel": pixel,
                                       "photoWidth": image!.width, "photoHeight": image!.height]
            try JSONSerialization.data(withJSONObject: dump).write(to: URL(fileURLWithPath: path))
            print("  mesh: wrote \(path)")
        }
        if flags["--wrinkles"] != nil {
            if let wr = s.wrinkles {
                print("  wrinkles: \(wr.likely ? "likely left" : "not likely"); \(Int((wr.score * 100).rounded()))% of the blank paper is shaded more than 1% off its surroundings (typical \(wr.typicalPercent)%, strong \(wr.strongPercent)%; blank paper read: \(Int((wr.blankShare * 100).rounded()))% of the picture)"
                      + (wr.printBendMM.map { "; print bend \($0) mm RMS, \(wr.printMedianBendMM ?? 0) median, \(wr.linesMeasured ?? 0) lines" } ?? "; print not measured"))
            } else {
                print("  wrinkles: too little blank paper to tell")
            }
        }
        if let e = t.edges { print(String(format: "  of which edge finding: %.3f", e)) }
        for w in s.warnings { print("  warning: \(w)") }
        for n in s.notes { print("  note: \(n)") }
        if wantTarget || wantLines {
            try runScores(scoringPictures(result: r, still: image!, manifest: capture.manifest, stillIndex: index, options: fo),
                          target: wantTarget, lines: wantLines, outDir: outDir, printScale: printScale)
        }
        print("Wrote \(outDir.path)")
    } catch {
        fail("\(error)")
    }
    exit(0)
}

do {
    let capture = try Capture(folder: folder)
    var result = try analyzeCapture(capture, options: options)

    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    if let still = capture.manifest.stills.first {
        let url = folder.appendingPathComponent(still.imageFile)
        if result.finalFit == nil {
            result.report.still.note = "Not flattened: no surface fit."
        } else if let image = ImageFiles.load(url) {
            if let flat = result.flatten(still: still, image: image, dpi: dpi) {
                let name = "flattened." + ImageFiles.outputExtension
                try ImageFiles.save(flat.image, to: outDir.appendingPathComponent(name))
                result.report.still.flattened = true
                result.report.still.outputFile = name
                result.report.still.note = "Flattened \(still.imageFile) to \(name), \(flat.image.width)x\(flat.image.height) at \(Int(dpi)) DPI. Lens distortion is not corrected."
            }
        } else if !FileManager.default.fileExists(atPath: url.path) {
            result.report.still.note = "Not flattened: \(still.imageFile) is missing."
        } else if !ImageFiles.canDecodeJPEG {
            result.report.still.note = "Not flattened: this platform cannot decode \(still.imageFile) (only PPM here; run on macOS for JPEG)."
        } else {
            result.report.still.note = "Not flattened: could not decode \(still.imageFile)."
        }
    }
    let text = renderTextReport(result.report)
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    try enc.encode(result.report).write(to: outDir.appendingPathComponent("report.json"))
    try Data(text.utf8).write(to: outDir.appendingPathComponent("report.txt"))
    print(text)
    print("Wrote \(outDir.appendingPathComponent("report.json").path)")
} catch {
    fail("\(error)")
}
