import Foundation

// Limits named by cleanup row 16 (docs/STAGES.md). Each value is the literal that stood in the code, in the
// type the code gave it, and the code was not changed otherwise. The comment after a constant gives its unit or
// share where that is known; where there is none, unit, bin and source were not recorded. Grouped by the
// function that uses them; the header names the first.
// fitFolds
private let motionMinFrames: Int = 3  // frames
private let metresToMM: Double = 1000  // metres to millimetres
private let motionWindowMinFrames: Int = 12  // frames
private let nearHomeLimit: Double = 0.001  // m
private let windowMinFrames: Int = 4  // frames
// spans
private let spanMinPoints: Int = 50  // points
private let quarter: Double = 0.25  // a quarter
// photoRelief
private let percentToShare: Double = 100  // percent to share
private let toPercent: Double = 100  // share to percent
private let roundTo3Places: Double = 1000  // rounds a figure to thousandths

/// The sheet's surface as the fold fit left it (docs/STAGES.md, stage 3; the first half
/// of the record, before the outline is judged on it and the net settled).
struct SheetSurface {
    /// The folds fitted to `cells`, in the page's frame.
    var fit: FoldFitResult
    /// The points the fit was made on, with their weights (nil for one reading).
    var cells: (points: [Vec3], weights: [Double]?)
    /// How many readings the surface stands on: the stack, the readings nearest the
    /// photo, or one.
    var framesUsed: Int
    /// The stack's poses, times, alignment and reference slot as the fit left them (cut
    /// down with the readings when the fit fell back to fewer).
    var refSlot: Int; var framePoses: [Mat4]; var timestamps: [Double]
    var corrections: [RigidCorrection]?
    var localToWorld: Mat4
    /// Where the photo was taken from, given the readings the fit kept.
    var stillWorldToCamera: Mat4
    /// The photos' relief when it moved the surface (or, for creases' heights alone,
    /// its patches), and what comparing the photos came to.
    var relief: ReliefField?; var parallax: ParallaxReport?
    /// The two switches the relief step may turn for this capture: parallax relief, and
    /// the net's crease layer. The net and a restart read these, not the options.
    var parallaxOn: Bool; var creaseOn: Bool
    /// The fine net, when it was settled (`fitNet`), and the page as the net left it
    /// (the outline judged, with its sides found again by the net). Set after the fit.
    var net: SheetMeshFit?; var page: FlatPage?
    /// How the readings were brought together: one reading, lined up by their own shape, or
    /// stacked on the phone's tracking. Told from how many readings the fit kept.
    var poseMode: FlattenPoseMode
    /// The same points through one plane: its model (in the page's frame) and its RMS
    /// distance. Nil until the driver has fitted it, and when the plain picture is not
    /// asked for.
    var plane: (model: FoldModel, rms: Double)?
    /// The folds of the fit as the one list of folds (the net adds its own later).
    var folds: [SheetFold] {
        fit.creases.map { SheetFold(arcS: $0.flatS, angleDeg: $0.foldAngleDeg, heightMM: nil, source: "depth", applied: true) }
    }
}

/// One fold of the sheet, whoever found it (docs/STAGES.md section 2). As in `flatten.json`.
public struct SheetFold: Codable, Equatable {
    /// Where the fold lies along the sheet's own axis, metres, in the fitted region's frame.
    public var arcS: Double
    /// Signed fold, degrees away from flat; positive folds toward the camera.
    public var angleDeg: Double
    public var heightMM: Double?
    /// "depth", "light", "photos" or "witness".
    public var source: String
    public var applied: Bool
}

/// Fits the folds to the stacked readings: checks that the burst is one consistent view
/// (falling back to the readings nearest the photo, or to one reading), fits the fold
/// model, places the photo, and then lets the capture's other photos move the surface
/// where they can measure it (`photoRelief`). Moved whole out of `flattenOnce`; same
/// order of steps.
func fitFolds(stack: DepthStack, page: PageSetup, still: StillRecord, image: RGB8Image, k: Intrinsics,
              extraStills: [ExtraStill], options: FlattenOptions, runLog: inout RunLog) throws -> SheetSurface {
    let opt = options.analysis
    let poseFree = stack.poseFree
    let borrowStillPose = stack.stillPoseBorrowed
    var frames = stack.framePoints
    var framePoses = stack.framePoses
    var timestamps = stack.timestamps
    var refSlot = stack.refSlot
    let toward = stack.toward
    let grid = stack.grid
    let pivot = stack.pivot
    var n = frames.count
    var corrections = stack.corrections
    var stackFrames = stack.alignedPoints
    let misfitWarning = stack.misfitWarning

    runLog.stage("fitting the folds")
    var fit: FoldFitResult?
    var cells: (points: [Vec3], weights: [Double]?) = (frames[refSlot], nil)
    if n >= 2 {
        let hf = buildHeightField(frames: stackFrames, grid: grid, options: opt.stack)
        let c = hf.points(minCount: max(1, n / 4))
        var moved = false
        if n >= motionMinFrames, let corr = corrections {
            let motion = checkPageMotion(frames: stackFrames, corrections: corr, pivot: pivot, grid: grid,
                                         stack: opt.stack, smoothingRadius: opt.align.smoothingRadius,
                                         options: opt.motion,
                                         cameraPositions: poseFree ? nil : framePoses.map { page.frame.toLocal($0.t) })
            moved = motion.pageMoved
            runLog.edgeLog.append(String(format: "burst check: shape change %.2f mm in time order, %.2f mm interleaved (ratio %.1f); shift %.1f mm in time order, %.1f mm interleaved; %@",
                                  motion.shapeChange * metresToMM, motion.control * metresToMM, motion.ratio,
                                  motion.rigidShift * metresToMM, motion.rigidControl * metresToMM, moved ? "flagged" : "not flagged"))
            if motion.phoneMoved {
                runLog.edgeLog.append(String(format: "the phone moved %.0f mm about its mean position: shape change as read %.2f mm, %.2f mm once the part that follows the camera is taken out (flagged above %.2f mm); shift flagged above %.1f mm",
                                      motion.cameraSpread * metresToMM, motion.shapeChangeAsRead * metresToMM, motion.shapeChange * metresToMM,
                                      motion.shapeFloor * metresToMM, motion.rigidFloor * metresToMM))
            }
            if moved {
                // The numbers behind the warning, for whoever looks into it.
                runLog.notes.append(String(format: "Burst check: the surface's shape differs by %.2f mm between the four quarters of the burst in time order, %.2f mm between quarters picked alternately (%.1f times; flagged above %.1f). Lining the readings up shifted a quarter by %.1f mm, alternate quarters by %.1f mm (flagged above %.1f mm and %.1f times).",
                                    motion.shapeChange * metresToMM, motion.control * metresToMM, motion.ratio, opt.motion.ratioThreshold,
                                    motion.rigidShift * metresToMM, motion.rigidControl * metresToMM,
                                    motion.rigidFloor * metresToMM, opt.motion.ratioThreshold))
            }
        }
        windowed: if moved, opt.motion.fallBackToWindow, n >= motionWindowMinFrames, let corr = corrections {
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
                if openHi { if hi + 1 < n, (at(hi + 1) - home).length < nearHomeLimit { hi += 1 } else { openHi = false } }
                if hi - lo + 1 >= cap { break }
                if openLo { if lo - 1 >= 0, (at(lo - 1) - home).length < nearHomeLimit { lo -= 1 } else { openLo = false } }
            }
            let m = hi - lo + 1
            let idx = m >= windowMinFrames ? Array(lo...hi) : []
            guard !idx.isEmpty else { break windowed }
            let sub = idx.map { stackFrames[$0] }
            let subCorr = idx.map { corr[$0] }
            let subPoses = idx.map { framePoses[$0] }
            let again = checkPageMotion(frames: sub, corrections: subCorr, pivot: pivot, grid: grid,
                                        stack: opt.stack, smoothingRadius: opt.align.smoothingRadius,
                                        options: opt.motion,
                                        cameraPositions: poseFree ? nil : subPoses.map { page.frame.toLocal($0.t) })
            runLog.edgeLog.append(String(format: "burst check on the %d readings nearest the photo: shape change %.2f mm (ratio %.1f), shift %.1f mm; %@",
                                  m, again.shapeChange * metresToMM, again.ratio, again.rigidShift * metresToMM,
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
    guard let fit = fit else { throw FlattenError.noFit }
    let l2w = page.frame.localToWorld
    let w2c = stillWorldToCamera(still: still, timestamps: timestamps, framePoses: framePoses,
                                 poseFree: borrowStillPose, corrections: corrections, pivot: pivot,
                                 pageFrame: page.frame)
    var surface = SheetSurface(fit: fit, cells: cells, framesUsed: n, refSlot: refSlot, framePoses: framePoses,
                               timestamps: timestamps, corrections: corrections, localToWorld: l2w,
                               stillWorldToCamera: w2c, relief: nil, parallax: nil,
                               parallaxOn: options.parallax.enabled, creaseOn: options.mesh.crease.enabled,
                               net: nil, page: nil,
                               poseMode: n == 1 ? .singleFrame : (poseFree ? .poseFree : .tracked), plane: nil)
    photoRelief(&surface, toward: toward, pivot: pivot, page: page, still: still, image: image, k: k,
                extraStills: extraStills, borrowStillPose: borrowStillPose, options: options, runLog: &runLog)
    logFoldProfile(fit: surface.fit, cells: surface.cells, runLog: &runLog)
    return surface
}

/// The optional photo relief (docs/STAGES.md, stage 3b): where the capture's other
/// photos can measure the paper's height, the depth points are moved to where the
/// print's shift between photos says the paper is and the folds are fitted again. It
/// may turn parallax relief and the crease layer on or off for this capture
/// (`surface.parallaxOn`, `surface.creaseOn`). Moved whole out of `flattenOnce`.
private func photoRelief(_ surface: inout SheetSurface, toward: Vec3, pivot: Vec3, page: PageSetup,
                         still: StillRecord, image: RGB8Image, k: Intrinsics, extraStills: [ExtraStill],
                         borrowStillPose: Bool, options: FlattenOptions, runLog: inout RunLog) {
    func now() -> Double { ProcessInfo.processInfo.systemUptime }
    let opt = options.analysis
    var parallaxOn = surface.parallaxOn
    var creaseOn = surface.creaseOn
    var fit = surface.fit
    var cells = surface.cells
    let timestamps = surface.timestamps
    let framePoses = surface.framePoses
    let corrections = surface.corrections
    let l2w = surface.localToWorld
    let w2c = surface.stillWorldToCamera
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
                                  usable.count, (usable.compactMap { $0.pose.map { ($0.t - (still.pose?.t ?? $0.t)).length } }.max() ?? 0) * metresToMM))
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
        // What the comparison says goes to the log as it did, in the same place: nothing
        // else writes to the log while it runs.
        var reliefLog: [String] = []
        var made = parallaxRelief(reference: ParallaxView(gray: GrayImage(image, factor: f), k: k.binned(f), worldToCamera: w2c),
                                  others: others, points: world, options: parallaxOptions, pixelScale: Double(f),
                                  log: { reliefLog.append($0) })
        runLog.edgeLog.append(contentsOf: reliefLog)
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
                    guard f.count >= spanMinPoints else { return (0, 0) }
                    let n = Double(f.count)
                    let ms = f.reduce(0) { $0 + $1.s } / n, mt = f.reduce(0) { $0 + $1.t } / n
                    var a = 0.0, b = 0.0, c = 0.0
                    for q in f { a += (q.s - ms) * (q.s - ms); b += (q.s - ms) * (q.t - mt); c += (q.t - mt) * (q.t - mt) }
                    a /= n; b /= n; c /= n
                    let mid = 0.5 * (a + c), r = (quarter * (a - c) * (a - c) + b * b).squareRoot()
                    return ((mid + r).squareRoot(), max(0, mid - r).squareRoot())
                }
                let was = spans(fit.model, cells.points), now = spans(again.model, movedPoints)
                let grew = was.s > 0 && was.t > 0 ? (now.s / was.s - 1, now.t / was.t - 1) : (0, 0)
                var adds = made.report.lengthGainPercent?.max() ?? 0
                if parallaxOptions.maxLengthGain > 0 { adds = min(adds, parallaxOptions.maxLengthGain) }
                let allowed = adds / percentToShare + options.parallax.outlineSlack
                let said = String(format: "the unrolled sheet changes by %+.1f%% along its length and %+.1f%% across; the relief itself adds %.1f%%",
                                  grew.0 * toPercent, grew.1 * toPercent, adds)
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
        runLog.timings.parallax = ((now() - t) * roundTo3Places).rounded() / roundTo3Places
    }
    surface.fit = fit
    surface.cells = cells
    surface.relief = reliefField
    surface.parallax = parallaxReport
    surface.parallaxOn = parallaxOn
    surface.creaseOn = creaseOn
}

/// What the fit says of the sheet's profile, for the log; with FLATSCAN_EDGE_VERBOSE
/// set, the profile itself.
private func logFoldProfile(fit: FoldFitResult, cells: (points: [Vec3], weights: [Double]?), runLog: inout RunLog) {
    if let st = fit.smooth {
        runLog.edgeLog.append(String(format: "profile: smooth curve %.2f mm against %.2f mm for %d flat panel%@ (score %.0f against %.0f; %.1f free parameters, waves down to %.0f mm, %d crease%@ kept sharp): %@",
                              st.weightedRMS * metresToMM, st.panelsWeightedRMS * metresToMM, st.panels,
                              st.panels == 1 ? "" : "s", st.score, st.panelsScore, st.freedom,
                              st.wavelength * metresToMM, st.kinks, st.kinks == 1 ? "" : "s",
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
}
