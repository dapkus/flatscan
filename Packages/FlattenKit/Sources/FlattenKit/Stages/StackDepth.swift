import Foundation

// Limits named by cleanup row 16 (docs/STAGES.md). Each value is the literal that stood in the code, in the
// type the code gave it, and the code was not changed otherwise. The comment after a constant gives its unit or
// share where that is known; where there is none, unit, bin and source were not recorded. Grouped by the
// function that uses them; the header names the first.
// stackDepth
private let metresToMM: Double = 1000  // metres to millimetres
private let poseFreeMinFrames: Int = 3  // frames
private let metresToCM: Double = 100  // metres to centimetres
private let metresPerInch: Double = 0.0254  // m
private let alignMinFrames: Int = 3  // frames
private let dropMinFramesLeft: Int = 3  // frames

/// The depth readings brought into the page's frame and lined up (docs/STAGES.md,
/// stage 2). The fold fit reads all of it, and may cut it down to the readings nearest
/// the photo, so the fit takes its own copies of the arrays.
struct DepthStack {
    /// The loaded readings, the one nearest the photo in time, and whether the photo
    /// borrowed that reading's pose (as the gather step left them).
    var kept: [LoadedFrame]; var reference: Int
    var poseFree: Bool; var stillPoseBorrowed: Bool
    /// Each stacked reading's page points in the page frame, its pose, its time, and the
    /// slot of the reference reading among them.
    var framePoints: [[Vec3]]; var framePoses: [Mat4]; var timestamps: [Double]; var refSlot: Int
    /// The same points once lined up (the input when fewer than three were stacked).
    var alignedPoints: [[Vec3]]
    var corrections: [RigidCorrection]?
    var grid: GridSpec; var pivot: Vec3; var toward: Vec3
    var depthVerdict: PageDepthVerdict?
    /// Said once the fit has decided whether the stack stands (a reading was left out).
    var misfitWarning: String?
}

/// Takes the page points of each reading chosen for stacking, judges the page distance
/// and lines the readings up. Moved whole out of `flattenOnce`; same order of steps.
func stackDepth(kept: [LoadedFrame], stackIdx: [Int], ref: Int, page: PageSetup,
                confidence: (DepthFrameRecord) -> [UInt8]?, poseFree: Bool, borrowStillPose: Bool,
                options opt: AnalysisOptions, runLog: inout RunLog) -> DepthStack {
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
        if let d = got.meanDepth { depthsMM.append(d * metresToMM) }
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
    if poseFree && frames.count < poseFreeMinFrames && frames.count > 1 {
        frames = [frames[refSlot]]; framePoses = [framePoses[refSlot]]; timestamps = [timestamps[refSlot]]
        refSlot = 0
    }
    let verdict = assessPageDepth(depthsMM)
    if let v = verdict {
        let cm = v.medianDistance * metresToCM, inches = v.medianDistance / metresPerInch
        if v.distanceUnreliable && v.tooClose {
            runLog.warnings.append(String(format: "The page was %.0f cm (%.0f in) from the phone. LiDAR depth is unreliable under %.0f cm, so the shape found may be wrong. 30–40 cm (12–16 in) works best.",
                                   cm, inches, CaptureLimits.minReliableDistance * metresToCM))
        } else if v.distanceUnreliable {
            runLog.warnings.append(String(format: "The page was %.0f cm (%.0f in) from the phone. Beyond %.0f cm LiDAR depth is too coarse for folds. 30–40 cm (12–16 in) works best.",
                                   cm, inches, CaptureLimits.maxReliableDistance * metresToCM))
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
    if n >= alignMinFrames {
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
                                  median(known) * metresToMM, (known.max() ?? 0) * metresToMM, out.count))
        }
        if !out.isEmpty && n - out.count >= dropMinFramesLeft {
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
    return DepthStack(kept: kept, reference: ref, poseFree: poseFree, stillPoseBorrowed: borrowStillPose,
                      framePoints: frames, framePoses: framePoses, timestamps: timestamps, refSlot: refSlot,
                      alignedPoints: stackFrames, corrections: corrections, grid: grid, pivot: pivot,
                      toward: toward, depthVerdict: verdict, misfitWarning: misfitWarning)
}
