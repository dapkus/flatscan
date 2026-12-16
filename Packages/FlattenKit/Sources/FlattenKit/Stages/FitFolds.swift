import Foundation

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
}

/// Fits the folds to the stacked readings: checks that the burst is one consistent view
/// (falling back to the readings nearest the photo, or to one reading), fits the fold
/// model, and places the photo. Moved whole out of `flattenOnce`; same order of steps.
func fitFolds(stack: DepthStack, page: PageSetup, still: StillRecord, options: FlattenOptions,
              runLog: inout RunLog) throws -> SheetSurface {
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
    guard let fit = fit else { throw FlattenError.noFit }
    let l2w = page.frame.localToWorld
    let w2c = stillWorldToCamera(still: still, timestamps: timestamps, framePoses: framePoses,
                                 poseFree: borrowStillPose, corrections: corrections, pivot: pivot,
                                 pageFrame: page.frame)
    return SheetSurface(fit: fit, cells: cells, framesUsed: n, refSlot: refSlot, framePoses: framePoses,
                        timestamps: timestamps, corrections: corrections, localToWorld: l2w,
                        stillWorldToCamera: w2c)
}
