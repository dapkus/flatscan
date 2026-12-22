import Foundation

// Steps shared by the two ways of running a capture through the math:
//
//   analyze          (Analysis.swift)        everything, for the Phase 0 report
//   flattenCapture   (FlattenCapture.swift)  only what a flattened picture needs
//
// Both read the frames, decide whether the tracked pose can be believed, find the page in
// one reference frame, bring every frame's page points into the page frame, and judge the
// page distance. What they do with the points differs.

/// One depth frame, loaded.
struct LoadedFrame {
    var rec: DepthFrameRecord
    var depth: [Float]
}

/// Loads the frames and drops repeats. ARKit can deliver one depth map on several
/// consecutive frames. A repeat is not a new reading, so it would make stacking look
/// worse than it is. Bit patterns are compared (NaN never equals itself as a number).
func loadDistinctFrames(_ records: [DepthFrameRecord],
                        depth: (DepthFrameRecord) throws -> [Float]) throws -> (kept: [LoadedFrame], repeatsDropped: Int) {
    var kept: [LoadedFrame] = []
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
        kept.append(LoadedFrame(rec: rec, depth: d))
    }
    return (kept, repeatsDropped)
}

/// Which frames may be stacked, and whether their tracked pose can be believed.
struct StackSelection {
    /// Indices into the loaded frames, in time order as recorded. Never empty.
    var stackIdx: [Int]
    /// Frames left out because tracking was not "normal" (ARKit only).
    var excludedForTracking: Int
    /// True when no frame had normal tracking and the first frame stands in alone.
    var noneNormal: Bool
    /// Every stackable frame carries a pose.
    var hasPose: Bool
    var poseCheck: PosePlausibility?
    var poseImplausible: Bool { poseCheck?.implausible ?? false }
}

func selectStackFrames(_ kept: [LoadedFrame], source: String) -> StackSelection {
    // With ARKit, a frame whose tracking is not normal has a pose that cannot be trusted.
    let judgeTracking = source == "arkit"
    var stackIdx = kept.indices.filter { !judgeTracking || kept[$0].rec.trackingState == "normal" }
    let excluded = kept.count - stackIdx.count
    let noneNormal = stackIdx.isEmpty
    if noneNormal { stackIdx = [0] }
    let hasPose = stackIdx.allSatisfy { kept[$0].rec.cameraToWorld != nil }
    // Is the tracked pose believable at all? ARKit can report "normal" tracking while the
    // pose runs away (seen on an aircraft). Judge the frames that would be stacked.
    var poseCheck: PosePlausibility?
    if hasPose && stackIdx.count >= 2 {
        poseCheck = checkPosePlausibility(timestamps: stackIdx.map { kept[$0].rec.timestamp },
                                          positions: stackIdx.map { (kept[$0].rec.pose ?? .identity).t })
    }
    return StackSelection(stackIdx: stackIdx, excludedForTracking: excluded, noneNormal: noneNormal,
                          hasPose: hasPose, poseCheck: poseCheck)
}

/// The page as found in the reference frame, and the grid everything is stacked on.
struct PageSetup {
    /// Record of the reference frame.
    var first: DepthFrameRecord
    var region: PageRegion
    var k0: Intrinsics
    /// Camera → world of the reference frame as used (identity when pose-free).
    var pose0: Mat4
    /// The reference frame's page pixels, lifted to world.
    var lifted0: (points: [Vec3], pixels: [Int])
    var frame: PlaneFrame
    /// Mean depth of the page pixels in the reference frame, meters.
    var meanDepth: Double
    /// Size of one depth pixel on the page, meters.
    var footprint: Double
    var cell: Double
    var grid: GridSpec
    /// Grid cells the page covers, clear of its rim.
    var occ: [Bool]
    /// Camera-space plane of the reference frame's page pixels (pose-free registration).
    var refPlane: Plane?
}

/// `region`, when given, is used as the page region instead of looking for one (the
/// lean path passes the depth region cut down to the outline found in the photo).
func setUpPage(reference: LoadedFrame, confidence: [UInt8]?, poseFree: Bool,
               options: AnalysisOptions, region given: PageRegion? = nil) throws -> PageSetup {
    let first = reference.rec
    let depth0 = reference.depth
    let k0 = first.depthIntrinsics(pixelCenterOffset: options.pixelCenterOffset)
    let pose0 = poseFree ? Mat4.identity : (first.pose ?? .identity)
    guard let region = given ?? findPageRegion(depth: depth0, confidence: confidence, width: first.depthWidth,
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

    // Cells the page covers, from the reference frame, closed so sampling gaps do not
    // leave holes.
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
    for _ in 0..<Int((AnalysisLimits.edgeMargin / cell).rounded(.up)) { occ = morph(occ, dilate: false) }

    let refPlane = poseFree ? robustPlane(lifted0.points, band: PageRegionLimits.band) : nil
    return PageSetup(first: first, region: region, k0: k0, pose0: pose0, lifted0: lifted0, frame: frame,
                     meanDepth: meanDepth, footprint: footprint, cell: cell, grid: grid, occ: occ,
                     refPlane: refPlane)
}

/// One frame's page points in page-frame coordinates.
struct FramePagePoints {
    var points: [Vec3]
    /// Camera → page-frame world as used for this frame (before any fine alignment).
    var pose: Mat4
    /// Mean depth over the reference frame's page pixels as this frame saw them, meters.
    /// Needs no pose. Nil when the frame has no valid depth there.
    var meanDepth: Double?
    /// Which depth pixels were kept, row-major. Empty unless asked for.
    var keep: [Bool]
}

/// Brings a frame's page points into the page frame: by its tracked pose or, pose-free,
/// by registering the plane of its page pixels to the reference frame's.
func pagePoints(of entry: LoadedFrame, isReference: Bool, page: PageSetup, confidence conf: [UInt8]?,
                poseFree: Bool, options: AnalysisOptions, wantMask: Bool) -> FramePagePoints {
    let rec = entry.rec
    let d = entry.depth
    let k = rec.depthIntrinsics(pixelCenterOffset: options.pixelCenterOffset)
    let w = rec.depthWidth, h = rec.depthHeight
    let band = PageRegionLimits.band
    // The reference frame's page pixels as this frame saw them: mean depth (no pose
    // needed) and, pose-free, the plane that registers this frame to the reference.
    let sameRaster = w == page.first.depthWidth && h == page.first.depthHeight
    var depthSum = 0.0, depthCount = 0
    var maskPoints: [Vec3] = []
    if sameRaster {
        for i in page.lifted0.pixels where isValidDepth(d[i]) {
            depthSum += Double(d[i]); depthCount += 1
            if poseFree && !isReference {
                maskPoints.append(k.lift(u: Double(i % w), v: Double(i / w), depth: Double(d[i])))
            }
        }
    }
    var pose = poseFree ? Mat4.identity : (rec.pose ?? .identity)
    if poseFree, !isReference, let rp = page.refPlane,
       let reg = planeRegistration(points: maskPoints, onto: rp, band: band) {
        pose = reg
    }
    var pts: [Vec3] = []
    var keep = [Bool](repeating: false, count: wantMask ? w * h : 0)
    let frame = page.frame, grid = page.grid
    for v in 0..<h {
        for u in 0..<w {
            let i = v * w + u
            let dv = d[i]
            guard isValidDepth(dv) else { continue }
            if isReference {
                guard i < page.region.mask.count, page.region.mask[i] else { continue }
            } else if let c = conf, c.count == w * h, c[i] < options.region.minConfidence {
                continue
            }
            let q = frame.toLocal(pose.transformPoint(k.lift(u: Double(u), v: Double(v), depth: Double(dv))))
            if abs(q.z) > band { continue }
            let c = grid.cellIndex(x: q.x, y: q.y)
            if c < 0 || !page.occ[c] { continue }
            pts.append(q)
            if wantMask { keep[i] = true }
        }
    }
    return FramePagePoints(points: pts, pose: pose,
                           meanDepth: depthCount > 0 ? depthSum / Double(depthCount) : nil, keep: keep)
}

/// Page distance over the burst, judged against `CaptureLimits`.
struct PageDepthVerdict {
    /// Median over frames of the mean page depth, meters.
    var medianDistance: Double
    var frames: Int
    /// Smallest and largest per-frame mean page depth, millimetres.
    var minMM: Double
    var maxMM: Double
    /// Largest change between consecutive frames, millimetres.
    var maxStepMM: Double
    /// Nearer than `minReliableDistance` or farther than `maxReliableDistance`.
    var distanceUnreliable: Bool
    var tooClose: Bool
    /// The mean page depth wandered by more than `depthSpreadWarnFraction` of the distance.
    var depthUnstable: Bool
    /// Spread as a percentage of the distance.
    var spreadPercent: Double
}

/// `depthsMM` is the per-frame mean page depth, in time order. Nil when it is empty.
func assessPageDepth(_ depthsMM: [Double]) -> PageDepthVerdict? {
    guard !depthsMM.isEmpty else { return nil }
    let lo = depthsMM.min()!, hi = depthsMM.max()!
    var step = 0.0
    for i in 1..<max(1, depthsMM.count) { step = max(step, abs(depthsMM[i] - depthsMM[i - 1])) }
    let med = median(depthsMM) / 1000
    let near = med < CaptureLimits.minReliableDistance
    return PageDepthVerdict(medianDistance: med, frames: depthsMM.count, minMM: lo, maxMM: hi, maxStepMM: step,
                            distanceUnreliable: near || med > CaptureLimits.maxReliableDistance, tooClose: near,
                            depthUnstable: (hi - lo) / 1000 > CaptureLimits.depthSpreadWarnFraction * med,
                            spreadPercent: (hi - lo) / 10 / med)
}

/// Fine-alignment settings for a stack built without tracked pose. A frame may then sit
/// further from the others than tracking error would put it (the plane registration
/// leaves sliding in the page plane), so the priors are looser and it gets more rounds.
func poseFreeAlignOptions(_ base: FineAlignOptions) -> FineAlignOptions {
    var o = base
    o.priorTranslationSigma = max(o.priorTranslationSigma, 0.01)
    o.priorRotationSigmaDeg = max(o.priorRotationSigmaDeg, 1.0)
    o.iterations += 2
    return o
}

/// World → camera for a still.
///
/// With a trusted pose this is the still's own `cameraToWorld`. Without one the still
/// borrows the pose found for the depth frame nearest in time, which assumes the camera
/// did not move between the two. `corrections` (nil when the model does not come from a
/// fine-aligned stack) adds that depth frame's fine-alignment nudge: the still shares its
/// tracking error.
func stillWorldToCamera(still: StillRecord, timestamps: [Double], framePoses: [Mat4], poseFree: Bool,
                        corrections: [RigidCorrection]?, pivot: Vec3, pageFrame: PlaneFrame) -> Mat4 {
    let best = nearestIndex(in: timestamps, to: still.timestamp)
    let base = poseFree ? (best < framePoses.count ? framePoses[best] : .identity).inverseRigid
                        : (still.pose ?? .identity).inverseRigid
    guard let corr = corrections, best < corr.count else { return base }
    let l = pageFrame.localToWorld
    let c = l * corr[best].matrix(pivot: pivot) * l.inverseRigid
    return base * c.inverseRigid
}

/// Index of the value nearest `t` (the first of equals); 0 for an empty list.
func nearestIndex(in timestamps: [Double], to t: Double) -> Int {
    var best = 0
    for i in 0..<timestamps.count where abs(timestamps[i] - t) < abs(timestamps[best] - t) { best = i }
    return best
}
