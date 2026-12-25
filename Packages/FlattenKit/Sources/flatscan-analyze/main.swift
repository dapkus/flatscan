import Foundation
import FlattenKit
import FlattenEval

let usage = """
flatscan-analyze: measure a FlatScan capture, or make a synthetic one.

  flatscan-analyze --outline-log <capture-folder or liveoutline.json>... [--edge-pct N] [--replay] [--replay-out DIR]
      what the live outline showed before and during each scan, from the capture's
      liveoutline.json: shares of spread-sized, page-sized, odd, refused and no
      outlines, the longest steady stretch, jumps, the hints, and for each "Move back
      to show the whole page" whether a shown corner lay within N% of the edge (default 3)

  flatscan-analyze <capture-folder> [options]
      --roi x,y,w,h     page rectangle in depth pixels of the first frame (default: automatic).
                        With --lean it is taken as the page: the edges are not looked for.
      --out dir         where to write report.json, report.txt and the flattened page
                        (default: <capture-folder>/analysis)
      --max-frames n    use only the first n depth frames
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
                        Where the photo cannot be decoded (HEIC on Linux) a blank gradient
                        of its size stands in, which is enough for timing.
      --turns n         with --lean: turn the pictures and their numbers n quarter turns
                        clockwise, as the app saves them (1 for a phone held upright, and
                        more when the print reads another way up). 0, the default, leaves
                        them as the sensor has the photo
      --outline x,y,x,y,x,y,x,y
                        with --lean: the page's four corners in pixels of the photo, in
                        order round the page. Used as given; the edges are not looked for.
      --no-edges        with --lean: do not look for the page's edges in the photo; use
                        everything near the page's depth, as before edge finding
      --without A,B     with --lean: switch off rules of the page search by name, to measure what each
                        does (tools/ablate.py; the names are PageEdgeOptions.rules)
      --no-shading      with --lean: leave the light on the flattened picture as the photo has it
      --look NAME       with --lean: write the pictures in that look, as the app shows and saves
                        them (original, clean, greyscale or blackAndWhite; PageLook.swift).
                        flatten.json is still that of the flattened picture
      --no-smooth       with --lean: flat panels only; do not try a smooth curve for the profile
      --no-fall-off     with --lean: fit depth that falls away at a lifted edge as it stands
      --no-side-relief  with --mesh: do not raise the net where the paper's sides bend
      --smooth-gain X   with --lean: use the curve when its fit error is under X times the panels' (default 1: the score decides)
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
                        phone to have moved 6 mm or more. (--parallax-opt floor=MM, default 1.5: drop corrections smaller;
                        detail=MM, default 40: keep only relief finer than this)
      --wrinkles        with --lean or --score-image: say whether fine wrinkles look to be
                        left in the flattened picture, from its shading and its print (a report only)
      --no-straighten-edges  with --lean: leave the trimmed sides as found (the sides are
                        moved onto straight lines by default, see EdgeStraighten.swift)
      --no-seams        with --lean: do not even the light across fold seams (SeamLight.swift)
      --edge-no-print-check
                        do not hold the straightening to the print along the sides
      --paper NAME      with --mesh: the paper is letter, a4 or legal; its sides are held
                        that shape apart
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
      --outline-pool   with --lean: also write outline-pool.json beside the pictures: every candidate outline
                       the page search weighed, as the judge measured it (tools/outline_judge.py reads it)
      --spread-log     with --lean: also write spread.json: every gutter line the spread stage weighed
                       (Spread.swift), with its evidence terms
                        (the photo as seen from straight above the page's plane), with the line candidates in
                        colour and the outline chosen in green, or red when not trusted;
                        prints what the search saw. PPM on Linux, PNG on macOS.

  flatscan-analyze --score-image file --dpi n [--score-target] [--print-scale f] [--score-lines] [--out dir]
      score one picture (PPM or JPEG, or PNG on macOS) that shows the page and no more

  flatscan-analyze --look NAME --picture file --dpi n --out file.ppm
      one picture (PPM or JPEG, or PNG on macOS) in that look, by the call the app makes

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
let booleanFlags: Set<String> = ["--synthetic", "--sweep", "--quick", "--no-curve", "--lean", "--score-target", "--score-lines", "--target", "--no-edges", "--no-shading", "--no-smooth", "--no-fall-off", "--no-side-relief", "--no-square", "--no-polish", "--mesh", "--parallax", "--wrinkles", "--no-straighten-edges", "--no-seams", "--edge-no-print-check", "--outline-pool", "--spread-log", "--sheet-condition", "--outline-log", "--replay", "--each-frame", "--half", "--help", "-h"]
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
        if ImageFiles.hasImageIO {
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

/// The look named by `--look`, or nil when the flag is not given.
func lookAskedFor() -> PageLook? {
    guard let name = flags["--look"] else { return nil }
    guard let look = PageLook(rawValue: name) else {
        fail("--look: no look '\(name)'. Looks: " + PageLook.allCases.map(\.rawValue).joined(separator: ", "))
    }
    return look
}

if let path = flags["--picture"] {
    guard let look = lookAskedFor() else { fail("--picture needs --look") }
    guard let dpi = double("--dpi"), dpi > 0 else { fail("--picture needs --dpi") }
    guard let out = flags["--out"] else { fail("--picture needs --out") }
    guard let image = ImageFiles.load(URL(fileURLWithPath: path)) else { fail("cannot read \(path)") }
    let made = applyPageLook(look, to: image, pixelsPerMeter: dpi / 0.0254)
    print(made.report.plainWords)
    do { try made.image.ppmData().write(to: URL(fileURLWithPath: out)) } catch { fail("\(error)") }
    exit(0)
}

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

// `flatscan-analyze --outline-log <capture folder or liveoutline.json>... [--edge-pct N] [--replay] [--replay-out DIR]`:
// a summary of what the live outline did before and during each scan
// (LiveOutlineLog, LiveOutlineSummary). N: a corner this close to the picture's
// edge, in percent, counts as at it (default 3). With `--replay` the log is
// also played again through the tracker as it is now (LiveOutlineReplay): the
// summary as recorded, then as replayed, then, for a capture folder whose
// capture.json holds the readings before the scan, when "Start by itself"
// would have started with each. `--replay-out DIR` writes each replayed log
// there as <name>.json.
if flags["--outline-log"] != nil {
    let edge = (double("--edge-pct") ?? 3) / 100
    let replay = flags["--replay"] != nil || flags["--replay-out"] != nil
    var failed = false
    for path in positional {
        var url = URL(fileURLWithPath: path)
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue {
            url = url.appendingPathComponent(LiveOutlineLog.fileName)
        }
        let name = isFolder.boolValue ? URL(fileURLWithPath: path).lastPathComponent : url.lastPathComponent
        guard let data = try? Data(contentsOf: url) else {
            print("\(name): no \(LiveOutlineLog.fileName)")
            continue
        }
        do {
            let file = try LiveOutlineLog.decode(data)
            print(LiveOutlineSummary.make(file, edgeShare: edge).text(name: name, edgeShare: edge))
            guard replay else { continue }
            let again = LiveOutlineReplay.run(file)
            print(LiveOutlineSummary.make(again, edgeShare: edge).text(name: name + ", replayed", edgeShare: edge))
            if let out = flags["--replay-out"] {
                let folder = URL(fileURLWithPath: out)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let stem = isFolder.boolValue ? name : url.deletingPathExtension().lastPathComponent
                try LiveOutlineLog.encode(again).write(to: folder.appendingPathComponent(stem + ".json"))
            }
            // The wait before the scan, by the scan's own rules, with each outline.
            struct Manifest: Decodable {
                struct Scan: Decodable { var trace: ScanTrace? }
                var scan: Scan?
            }
            let manifestURL = url.deletingLastPathComponent().appendingPathComponent("capture.json")
            if let raw = try? Data(contentsOf: manifestURL),
               let trace = (try? JSONDecoder().decode(Manifest.self, from: raw))?.scan?.trace,
               trace.autoStartOn == true, !trace.idle.isEmpty {
                func line(_ label: String, _ log: LiveOutlineLog.File) -> String {
                    let start = LiveOutlineReplay.start(idle: trace.idle, log: log)
                    let when = start.seconds.map { String(format: "%.2f s", $0) } ?? "not within the readings"
                    func seconds(_ of: [String: Double]) -> String {
                        of.sorted { $0.key < $1.key }.filter { $0.value >= 0.05 }
                            .map { String(format: "%@ %.1f", $0.key, $0.value) }.joined(separator: ", ")
                    }
                    // The instructions of the last three seconds, each with when it came up.
                    let last = start.seconds ?? 0
                    let cues = start.cues.filter { $0.t >= last - 3 }
                        .map { String(format: "%.1f %@", $0.t, $0.text ?? "none") }.joined(separator: " | ")
                    return String(format: "  start by itself, %@ outline: %@ (readings fed from %.2f s: %d, page check unmet on %d; seconds unmet: %@; page: %@)\n    instructions: %@",
                                  label, when, start.from, start.rows, start.pageUnmet,
                                  seconds(start.unmetSeconds), seconds(start.pageUnmetSeconds), cues)
                }
                print(line("recorded", file))
                print(line("replayed", again))
                // Every instruction before the scan, from while it waited for a new page too.
                let all = LiveOutlineReplay.instructions(idle: trace.idle, log: again)
                print("  all instructions, replayed outline: "
                      + all.map { String(format: "%.2f %@", $0.t, $0.text ?? "none") }.joined(separator: " | "))
            }
        } catch {
            print("\(name): cannot read \(LiveOutlineLog.fileName): \(error)")
            failed = true
        }
    }
    exit(failed ? 1 : 0)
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
        guard !capture.manifest.stills.isEmpty else {
            fail(capture.manifest.skippedStills.isEmpty ? "the capture has no photo" : CaptureManifest.photoNotSavedMessage)
        }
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
        if let list = flags["--outline"] {
            let v = list.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard v.count == 8 else { fail("--outline wants eight numbers: x,y of four corners, in pixels of the photo") }
            fo.givenOutline = stride(from: 0, to: 8, by: 2).map { Vec2(v[$0], v[$0 + 1]) }
        }
        if let list = flags["--without"] {
            for name in list.split(separator: ",").map(String.init) {
                guard PageEdgeOptions.rules.contains(name) else {
                    fail("--without: no rule '\(name)'. Rules: " + PageEdgeOptions.rules.joined(separator: ", "))
                }
                fo.edges.without.insert(name)
            }
        }
        if flags["--no-shading"] != nil { fo.evenShading = false }
        if flags["--no-smooth"] != nil { fo.analysis.fold.smoothProfile = false }
        if flags["--no-fall-off"] != nil { fo.analysis.fold.edgeFallOff = false }
        if flags["--no-side-relief"] != nil { fo.mesh.sideRelief = false }
        if let g = double("--smooth-gain") { fo.analysis.fold.smoothGain = g }
        if flags["--no-square"] != nil { fo.squarePage = false }
        if flags["--no-polish"] != nil { fo.polishLines = false }
        if flags["--mesh"] != nil { fo.sheetMesh = true }
        if flags["--no-seams"] != nil { fo.shading.evenSeams = false }
        if flags["--no-straighten-edges"] != nil { fo.straightenEdges = false }
        if flags["--edge-no-print-check"] != nil { fo.edgeStraighten.printCheck = false }
        var extraStills: [ExtraStill] = []
        if flags["--parallax"] != nil { fo.parallax.enabled = true }
        if fo.parallax.enabled {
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
                case "sidemin": fo.mesh.sideReliefMinHeight = v / 1000; fo.mesh.sideReliefMoreHeight = v / 2000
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
        let r = try flattenCapture(folder: folder, still: image!, stillIndex: index, options: fo,
                                   extraStills: extraStills, progress: { print("  ... \($0)") })
        for line in r.edgeLog where line.hasPrefix("parallax") { print("  \(line)") }
        if let pt = r.summary.timings.parallax { print(String(format: "  parallax took %.2f s", pt)) }
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let saved = r.saved(quarterTurnsClockwise: int("--turns") ?? 0)
        var flattenedShown = saved.flattened, plainShown = saved.plain
        if let look = lookAskedFor() {
            let perMeter = r.summary.dpi / 0.0254
            let made = applyPageLook(look, to: saved.flattened, pixelsPerMeter: perMeter)
            flattenedShown = made.image
            print("  " + made.report.plainWords)
            plainShown = saved.plain.map { applyPageLook(look, to: $0, pixelsPerMeter: perMeter).image }
        }
        try ImageFiles.save(flattenedShown, to: outDir.appendingPathComponent("flattened." + ImageFiles.outputExtension))
        if let p = plainShown { try ImageFiles.save(p, to: outDir.appendingPathComponent("plain." + ImageFiles.outputExtension)) }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(saved.summary).write(to: outDir.appendingPathComponent("flatten.json"))
        // A spread cut at its gutter: each page's picture and numbers beside the whole one's.
        for (i, page) in saved.pages.enumerated() {
            var shown = page.image
            if let look = lookAskedFor() { shown = applyPageLook(look, to: shown, pixelsPerMeter: r.summary.dpi / 0.0254).image }
            try ImageFiles.save(shown, to: outDir.appendingPathComponent("flattened-page\(i + 1)." + ImageFiles.outputExtension))
            try enc.encode(page.summary).write(to: outDir.appendingPathComponent("flatten-page\(i + 1).json"))
        }
        if let spread = r.spread { print("  spread: \(spread.why)") }
        let s = saved.summary, t = s.timings
        if flags["--outline-pool"] != nil {
            let compact = JSONEncoder()
            compact.outputFormatting = [.sortedKeys]
            try compact.encode(r.outlinePools).write(to: outDir.appendingPathComponent("outline-pool.json"))
        }
        if flags["--spread-log"] != nil, let spread = r.spread {
            try enc.encode(spread).write(to: outDir.appendingPathComponent("spread.json"))
        }
        // Where the cut falls in the photo, for scoring it against a mark made there.
        if let cut = CutInPhoto(of: r, still: still, width: image!.width, height: image!.height,
                                pixelCenterOffset: options.pixelCenterOffset) {
            let compact = JSONEncoder()
            compact.outputFormatting = [.sortedKeys]
            try compact.encode(cut).write(to: outDir.appendingPathComponent("cut-in-photo.json"))
        }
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
