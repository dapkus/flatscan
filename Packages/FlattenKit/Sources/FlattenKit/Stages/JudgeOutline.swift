import Foundation

// Limits named by cleanup row 16 (docs/STAGES.md). Each value is the literal that stood in the code, in the
// type the code gave it, and the code was not changed otherwise. The comment after a constant gives its unit or
// share where that is known; where there is none, unit, bin and source were not recorded. Grouped by the
// function that uses them; the header names the first.
// judgeOutline
private let metresToMM: Double = 1000  // metres to millimetres
private let toPercent: Double = 100  // share to percent
private let cornersOffSquareLimitDeg: Double = 3.5  // degrees; check-rectangle
private let sideMismatchLimit: Double = 0.04  // share; check-rectangle
private let fitErrorLimit: Double = 0.004  // m (4 mm); check-one-sheet
private let roundTo2Places: Double = 100  // rounds a figure to hundredths

/// The outline judged on the unfolded surface (docs/STAGES.md, stage 1b): the page with
/// each side found again where it is straight, and how far the outline is trusted.
struct PageJudgement {
    /// The page in the unfolded sheet; nil when there was no outline to judge.
    var flat: FlatPage?
    /// The confidence as `flatten.json` has it (to two places); nil when there was no outline.
    var confidence: Double?
    /// The same before rounding, for the line the restart writes.
    var rawConfidence: Double?
    /// False when the confidence is under the one limit: the driver starts again on the
    /// whole depth region, with the page search off.
    var holds: Bool
    /// The cuts that were applied to the confidence, in the order they were asked; nil when
    /// there was no outline to judge, empty when none applied.
    var cuts: [ConfidenceCut]?
    /// Seconds the page search took in all: the first pass's, and this step's own.
    var edgeSeconds: Double
}

/// One of the cuts that lowered the page outline's confidence, as `flatten.json` has it.
public struct ConfidenceCut: Codable, Equatable {
    /// The rule's name, as `PageEdgeOptions.without` knows it.
    public var rule: String
    /// What the confidence was multiplied by.
    public var factor: Double
    /// The numbers the rule looked at.
    public var measured: [CutMeasure]
}

/// A number a confidence cut looked at.
public struct CutMeasure: Codable, Equatable {
    public var name: String
    public var value: Double
    public var unit: String
}

private let rectangleCutFactor = 0.8
private let oneSheetCutFactor = 0.4
private let runsPastCutFactor = 0.4

/// Finds the page's sides again in the unfolded sheet and applies the three confidence
/// cuts (not a rectangle, not one folded sheet, page runs on past a side). Moved whole out
/// of `flattenOnce`; the order of steps, the second depth reading and the sums into
/// `edgeTime` are as they were.
func judgeOutline(coarse coarsePage: CoarsePage?, surface: SheetSurface, model: FoldModel,
                  kept: [LoadedFrame], ref: Int, poseFree: Bool, image: RGB8Image, k: Intrinsics,
                  options: FlattenOptions, edgeSeconds: Double, runLog: inout RunLog) -> PageJudgement {
    func now() -> Double { ProcessInfo.processInfo.systemUptime }
    let opt = options.analysis
    let fit = surface.fit
    let w2c = surface.stillWorldToCamera
    var edgeTime = edgeSeconds
    guard let cp = coarsePage else {
        return PageJudgement(flat: nil, confidence: nil, rawConfidence: nil, holds: true, cuts: nil, edgeSeconds: edgeTime)
    }
    var cuts: [ConfidenceCut] = []
    let t = now()
    let fp = refinePageInFlat(coarse: cp, eye: w2c.inverseRigid.t, model: model, still: image, intrinsics: k,
                              worldToCamera: w2c, wideSearch: options.edges.wideSideSearch, log: &runLog.edgeLog)
    edgeTime += now() - t
    runLog.edgeLog.append(String(format: "outline unfolded: %.0f × %.0f mm, corners off square by %.2f°, opposite sides differ by %.2f%%",
                          fp.lengthAlongS * metresToMM, fp.lengthAlongT * metresToMM, fp.worstAngleDeg, fp.sideMismatch * toPercent))
    // An outline that is not a rectangle once unfolded is doubtful: either a side is
    // wrong or the surface is.
    var conf = cp.confidence
    let off = options.edges.without
    if (fp.worstAngleDeg > cornersOffSquareLimitDeg || fp.sideMismatch > sideMismatchLimit), !off.contains("check-rectangle") {
        conf *= rectangleCutFactor
        cuts.append(ConfidenceCut(rule: "check-rectangle", factor: rectangleCutFactor, measured: [
            CutMeasure(name: "cornersOffSquare", value: fp.worstAngleDeg, unit: "deg"),
            CutMeasure(name: "oppositeSidesDiffer", value: fp.sideMismatch * 100, unit: "%")]))
        runLog.warnings.append(String(format: "The page outline is not a clean rectangle once unfolded (corners off square by up to %.0f°). An edge may be wrong.",
                               fp.worstAngleDeg))
    }
    // Depth inside the outline that the folded sheet does not explain: the outline
    // probably takes in something beside the page, at another height.
    if fit.residuals.rms > fitErrorLimit, !off.contains("check-one-sheet") {
        conf *= oneSheetCutFactor
        cuts.append(ConfidenceCut(rule: "check-one-sheet", factor: oneSheetCutFactor, measured: [
            CutMeasure(name: "fitError", value: fit.residuals.rms * 1000, unit: "mm")]))
        runLog.warnings.append(String(format: "The surface inside the outline is not one folded sheet (fit error %.0f mm). The outline may take in more than the page.",
                               fit.residuals.rms * metresToMM))
    }
    // The page going on beyond a side: that side is a line on the page, not its edge.
    let refRec = kept[ref].rec
    let reading = DepthReading(depth: kept[ref].depth, width: refRec.depthWidth, height: refRec.depthHeight,
                               intrinsics: refRec.depthIntrinsics(pixelCenterOffset: opt.pixelCenterOffset),
                               cameraToWorld: poseFree ? Mat4.identity : (refRec.pose ?? .identity),
                               band: options.edges.reliefBand)
    let t2 = now()
    if !off.contains("check-runs-past"),
       let side = sideThePageRunsPast(page: fp, model: model, depth: reading, still: image, intrinsics: k,
                                      worldToCamera: w2c, log: &runLog.edgeLog) {
        conf *= runsPastCutFactor
        cuts.append(ConfidenceCut(rule: "check-runs-past", factor: runsPastCutFactor, measured: [
            CutMeasure(name: "sideNumber", value: Double(side), unit: "index")]))
        runLog.warnings.append("The page seems to go on beyond the outline found. The outline may have stopped at a line printed on the page.")
    }
    edgeTime += now() - t2
    return PageJudgement(flat: fp, confidence: (conf * roundTo2Places).rounded() / roundTo2Places, rawConfidence: conf,
                         holds: !(conf < options.edges.minConfidence), cuts: cuts, edgeSeconds: edgeTime)
}
