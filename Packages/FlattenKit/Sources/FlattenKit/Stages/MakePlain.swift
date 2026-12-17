import Foundation

/// The same still through one plane over the same view (docs/STAGES.md, stage 7): what an
/// ordinary perspective correction gives. All nil when no plane was fitted (not asked for).
struct PlainPicture {
    var image: RGB8Image?
    var layout: FlattenLayout?
    var model: FoldModel?
}

/// Makes the plain picture on `plane`'s model over the box the picture shows. Moved whole
/// out of `flattenOnce`, with the lap of the plain time.
func makePlain(plane: (model: FoldModel, rms: Double)?, picture: FlatPicture, model: FoldModel, localToWorld l2w: Mat4, worldToCamera w2c: Mat4,
               intrinsics k: Intrinsics, image: RGB8Image, options: FlattenOptions, runLog: inout RunLog) -> PlainPicture {
    let shown = picture.shown, margin = picture.margin, turn = picture.turn, dpi = picture.dpi
    var plainImage: RGB8Image?
    var plainLayout: FlattenLayout?
    var plainModel: FoldModel?
    if let p = plane {
        runLog.stage("making the plain version")
        let pm = p.model.transformed(by: l2w)
        let b = FlatBounds(sMin: shown.sMin - margin, sMax: shown.sMax + margin,
                           tMin: shown.tMin - margin, tMax: shown.tMax + margin)
        let same = sameViewBounds(of: b, rotation: turn, on: model, onto: pm, cameraToWorld: w2c.inverseRigid)
        let pl = makeFlattenLayout(model: pm, bounds: same.bounds, dpi: dpi, margin: 0, intrinsics: k,
                                   worldToCamera: w2c, rotation: same.rotation)
        plainImage = flattenImage(model: pm, layout: pl, still: image, intrinsics: k, worldToCamera: w2c,
                                  background: options.background)
        plainLayout = pl
        plainModel = pm
    }
    runLog.timings.plain = runLog.lap()
    return PlainPicture(image: plainImage, layout: plainLayout, model: plainModel)
}
