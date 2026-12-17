import Foundation

// Limits named by cleanup row 16 (docs/STAGES.md). Each value is the literal that stood in the code, in the
// type the code gave it, and the code was not changed otherwise. The comment after a constant gives its unit or
// share where that is known; where there is none, unit, bin and source were not recorded. Grouped by the
// function that uses them; the header names the first.
// fitNet
private let roundTo3Places: Double = 1000  // rounds a figure to thousandths

/// Settles the fine net (the sheet mesh) on the depth readings, inside the page's
/// outline (docs/STAGES.md, stage 3c). When it fits, `surface.net` holds it and
/// `surface.page` is the page as the net left it (it finds the sides again where it
/// can). Moved whole out of `flattenOnce`; the third `DepthReading` is as it was built.
func fitNet(_ surface: inout SheetSurface, page fp: FlatPage, model: FoldModel, kept: [LoadedFrame], ref: Int,
            pivot: Vec3, image: RGB8Image, k: Intrinsics, options: FlattenOptions, runLog: inout RunLog) {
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
                               cameraToWorld: toWorld, band: options.edges.reliefBand)
    let singleReading = n <= 1 || options.mesh.singleReading
    var meshOptions = options.mesh
    meshOptions.crease.enabled = surface.creaseOn
    meshOptions.singleReading = singleReading
    let sheet = fitSheetMesh(model: model, page: fp, points: cells.points.map { l2w.transformPoint($0) },
                             weights: cells.weights, reading: reading, still: image, intrinsics: k,
                             worldToCamera: w2c, shrink: options.edges.shrink, fallOff: fit.fallOff, relief: surface.relief, options: meshOptions)
    surface.net = sheet
    if let m = sheet {
        surface.page = m.page
        runLog.edgeLog.append(contentsOf: m.log)
    }
    runLog.timings.mesh = ((runLog.lap()) * roundTo3Places).rounded() / roundTo3Places
}
