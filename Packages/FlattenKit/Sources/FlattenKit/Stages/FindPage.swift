import Foundation

// Limits named by hand (cleanup row 16, docs/STAGES.md): each is a rule's limit, with its unit or share in the
// comment where it is known. The value and type are the literal that stood in the code. Numbers whose meaning
// is not known stay literals, and unit conversions and roundings stay where they are used.
// findPage
private let secondSearchWorstLimit: Double = 0.006  // m; the second search is used when the first leaves more than this off and the second takes less area (FC two-search choice)
private let secondSearchAreaShare: Double = 0.92  // share of the first search's area

/// What finding the page in the photo came to (docs/STAGES.md, stage 1, first pass):
/// the outline the search chose, the depth region cut down to it, and the page set up
/// on that region. Everything later reads these; nothing here is written again.
struct PageOutline {
    /// The outline the photo search chose; nil when none was found or the search is off.
    var coarse: CoarsePage?
    /// The page as set up in the reference reading (its plane frame, grid, region).
    var page: PageSetup
    /// The edge search's debug picture, when it was asked for and a search ran.
    var debug: RGB8Image?
    /// True once a search was run, or was skipped because it had failed before.
    var lookedFor: Bool
    /// Seconds the search took (the second pass adds its own to this later).
    var edgeSeconds: Double
    /// True when this pass was told the search had failed and so did not run it.
    var searchFailed: Bool
    /// The outline's number by the one score (OutlineJudge.swift), and how far it is ahead
    /// of the best different candidate (negative when the judge would take another). Nil
    /// when there is no outline, or no other candidate to compare it with.
    var score: Double? = nil
    var margin: Double? = nil
    /// `OutlinePool.judgeChose` of the search that gave the outline; nil when none did.
    var judgeChose: Bool? = nil
    /// The judge's terms for the sides of an outline given as four points of the world, read in the picture of
    /// the search that gave the page's outline (OutlineSides.swift); nil when no search gave one.
    var sideSay: (([Vec3]) -> SideSay)? = nil
    /// How much page lies beyond a side of it (`OutlineScene.pageBeyondASide`), asked in the same way.
    var pageBeyond: (([Vec3]) -> Double)? = nil
}

/// Finds the page in the reference depth reading and the photo: the plane of the middle
/// of the view, the outline on it, the plane of the outline's own readings and the
/// outline again, and then the page set up on the depth region cut down to the outline.
/// Moved whole out of `flattenOnce`; the order of every step, and the one random stream
/// of `findPageRegion`, are as they were.
func findPage(options: FlattenOptions, still: StillRecord, image: RGB8Image, k: Intrinsics,
              kept: [LoadedFrame], ref: Int, poseFree: Bool, borrowStillPose: Bool,
              confidence: (DepthFrameRecord) -> [UInt8]?, runLog: inout RunLog) throws -> PageOutline {
    let opt = options.analysis
    var coarsePage: CoarsePage?
    var pageLookedFor = false
    var cutRegion: PageRegion?
    var edgeDebug: RGB8Image?
    var edgeTime = 0.0
    var outlineScore: Double?, outlineMargin: Double?, judgeChose: Bool?
    var sideSay: (([Vec3]) -> SideSay)?
    var pageBeyond: (([Vec3]) -> Double)?
    if options.edgeSearchFailed { pageLookedFor = true }
    if let corners = options.givenOutline {
        // The person's own outline: the search is not run (GivenOutline.swift).
        let refRec = kept[ref].rec
        let pose0 = poseFree ? Mat4.identity : (refRec.pose ?? .identity)
        let stillPose0 = borrowStillPose ? pose0 : (still.pose ?? pose0)
        pageLookedFor = true
        guard let own = pageInside(given: corners, reading: kept[ref], confidence: confidence(refRec), options: options,
                                   intrinsics: k, cameraToWorld: pose0, stillToWorld: stillPose0, log: &runLog.edgeLog) else {
            throw FlattenError.noPage("no surface inside the outline given")
        }
        coarsePage = own.coarse
        cutRegion = own.region
        edgeTime = runLog.sinceLap()
    } else if options.findEdges && !options.edgeSearchFailed && opt.roi == nil {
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
            // Where the pool of the search that `best` came from sits in the run's list.
            var bestPool: Int?
            var shrunk: (factor: Int, image: RGB8Image)?
            // The outline of the first round, in the world: the second round places it,
            // and does not choose again.
            var priorWorld: [Vec3]?
            for round in 0..<2 {
                let reading = DepthReading(depth: kept[ref].depth, width: refRec.depthWidth, height: refRec.depthHeight,
                                           intrinsics: k0, cameraToWorld: pose0, band: PageEdgeLimits.reliefBand)
                guard let made = rectifyPhoto(still: image, intrinsics: k, worldToCamera: stillPose0.inverseRigid,
                                              plane: plane, pixelsPerMM: PageEdgeLimits.pixelsPerMM, depth: reading,
                                              shrunk: &shrunk), let heights = made.heights else {
                    if round == 0 { runLog.notes.append("The photo is too small to look for the page's edges in it.") }
                    break
                }
                let rect = made.photo
                pageLookedFor = true
                var search = findPageOutline(rect: rect, heights: heights, options: options.edges,
                                             wantDebug: options.wantEdgeDebug,
                                             prior: priorWorld?.map { rect.pixel(under: $0) })
                runLog.edgeLog.append(round == 0 ? "on the plane of the middle of the view:" : "again, on the plane of the outline found:")
                runLog.edgeLog += search.log
                search.log = []
                search.pool.round = round
                search.pool.photoMap = photoMap(of: rect, intrinsics: k, worldToCamera: stillPose0.inverseRigid,
                                                photoWidth: image.width, photoHeight: image.height)
                runLog.outlinePools.append(search.pool)
                search.pool = OutlinePool()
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
                if let b = best, let one = b.search.page, one.confidence >= 1,
                   let two = search.best {
                    func area(_ c: [Vec3]) -> Double {
                        0.5 * ((c[2] - c[0]).cross(c[3] - c[1])).length
                    }
                    var worst = 0.0
                    for p in one.cornersWorld {
                        worst = max(worst, two.cornersWorld.map { ($0 - p).length }.min() ?? 0)
                    }
                    let a1 = area(one.cornersWorld), a2 = area(two.cornersWorld)
                    if worst > secondSearchWorstLimit && a2 < secondSearchAreaShare * a1 {
                        runLog.edgeLog.append(String(format: "the second search took a smaller outline (%.0f cm² against %.0f, corners up to %.0f mm apart); the first stands",
                                              a2 * 1e4, a1 * 1e4, worst * 1000))
                        break
                    }
                }
                best = (search, rect, heights)
                bestPool = runLog.outlinePools.count - 1
                guard round == 0, let found = search.best, found.confidence >= 0.3 else { break }
                // The page's own plane.
                let inside = depthMask(inside: found.cornersPixel, heights: heights,
                                       shrink: PageEdgeLimits.shrink * rect.pixelsPerMeter)
                var pts: [Vec3] = []
                let dw = refRec.depthWidth
                for i in inside.indices where inside[i] && region0.mask[i] {
                    pts.append(pose0.transformPoint(k0.lift(u: Double(i % dw), v: Double(i / dw), depth: Double(kept[ref].depth[i]))))
                }
                guard pts.count >= 200, let own = fitPlane(pts) else { break }
                let tilt = Maths.acos(min(1, abs(own.normal.dot(plane.normal)))) * 180 / Double.pi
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
                                           shrink: PageEdgeLimits.shrink * b.rect.pixelsPerMeter)
                    var cut = region0
                    cut.count = 0
                    let band = Float(PageEdgeLimits.reliefBand)
                    for i in cut.mask.indices {
                        // Inside the outline a folded page may stand further off the plane
                        // than the depth-only region allows.
                        cut.mask[i] = inside[i] && (cut.mask[i] || abs(b.heights.above[i]) <= band)
                        if cut.mask[i] { cut.count += 1 }
                    }
                    if cut.count >= 200 {
                        coarsePage = found
                        cutRegion = cut
                        if let scene = b.search.scene {
                            let rect = b.rect
                            sideSay = { corners in
                                corners.count == 4 ? SideSay(scene.evidence(ring: corners.map { rect.pixel(under: $0) })) : SideSay()
                            }
                            pageBeyond = { corners in
                                corners.count == 4 ? scene.pageBeyondASide(ring: corners.map { rect.pixel(under: $0) }) : 0
                            }
                        }
                        if let i = bestPool {
                            runLog.outlinePools[i].gaveTheOutline = true
                            outlineScore = runLog.outlinePools[i].chosen?.score
                            outlineMargin = runLog.outlinePools[i].margin
                            judgeChose = runLog.outlinePools[i].judgeChose
                        }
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
            runLog.warnings.append("The page's edges were not found in the photo. The picture is the whole photo, not the page alone, and no folds are unrolled in it.")
        } else {
            runLog.notes.append("The page region comes from depth alone, with no edge finding. A page lying on a desk cannot be told from the desk, so the picture may take in the desk around it.")
        }
        if regionTouchesBorder(page.region) {
            runLog.notes.append("The region reaches the edge of the depth image: it is probably more than the page, or the page is cut off.")
        }
    }
    runLog.timings.region = runLog.lap()
    return PageOutline(coarse: coarsePage, page: page, debug: edgeDebug, lookedFor: pageLookedFor,
                       edgeSeconds: edgeTime, searchFailed: options.edgeSearchFailed,
                       score: outlineScore, margin: outlineMargin, judgeChose: judgeChose, sideSay: sideSay, pageBeyond: pageBeyond)
}
