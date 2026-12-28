import Foundation

/// Settles the fine net (the sheet mesh) on the depth readings, inside the page's
/// outline (docs/STAGES.md, stage 3c). When it fits, `surface.net` holds it and
/// `surface.page` is the page as the net left it (it finds the sides again where it
/// can). Moved whole out of `flattenOnce`; the third `DepthReading` is as it was built.
func fitNet(_ surface: inout SheetSurface, page fp: FlatPage, model: FoldModel, kept: [LoadedFrame], ref: Int,
            pivot: Vec3, image: RGB8Image, k: Intrinsics, options: FlattenOptions,
            sideSay: (([Vec3]) -> SideSay)? = nil, runLog: inout RunLog) {
    let opt = options.analysis
    let fit = surface.fit
    let cells = surface.cells
    let n = surface.framesUsed
    let refSlot = surface.refSlot
    let framePoses = surface.framePoses
    let corrections = surface.corrections
    let l2w = surface.localToWorld
    let w2c = surface.stillWorldToCamera
    runLog.stage("settling the sheet")
    let slot = min(refSlot, framePoses.count - 1)
    var toWorld = framePoses[slot]
    if let corr = corrections, slot < corr.count {
        toWorld = l2w * corr[slot].matrix(pivot: pivot) * l2w.inverseRigid * toWorld
    }
    let refRec = kept[ref].rec
    let reading = DepthReading(depth: kept[ref].depth, width: refRec.depthWidth, height: refRec.depthHeight,
                               intrinsics: refRec.depthIntrinsics(pixelCenterOffset: opt.pixelCenterOffset),
                               cameraToWorld: toWorld, band: PageEdgeLimits.reliefBand)
    let singleReading = n <= 1 || options.mesh.singleReading
    var meshOptions = options.mesh
    meshOptions.singleReading = singleReading
    meshOptions.spread = sideSay?(fp.corners.map { model.surfacePoint(s: $0.x, t: $0.y) }).isASpread ?? false
    if meshOptions.spread { runLog.edgeLog.append("mesh: an open book: the lines of print across it hold the net to their very ends") }
    // The person said where the page ends: no paper is looked for beyond it.
    if options.givenOutline != nil { meshOptions.grow = false }
    let sheet = fitSheetMesh(model: model, page: fp, points: cells.points.map { l2w.transformPoint($0) },
                             weights: cells.weights, reading: reading, still: image, intrinsics: k,
                             worldToCamera: w2c, shrink: PageEdgeLimits.shrink, fallOff: fit.fallOff,
                             sideSay: sideSay, options: meshOptions)
    surface.net = sheet
    if let m = sheet {
        surface.page = m.page
        runLog.edgeLog.append(contentsOf: m.log)
    }
    runLog.timings.mesh = ((runLog.lap()) * 1000).rounded() / 1000
}
