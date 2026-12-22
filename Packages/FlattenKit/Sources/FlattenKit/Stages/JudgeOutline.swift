import Foundation

// Limits named by hand (cleanup row 16, docs/STAGES.md): each is a rule's limit, with its unit or share in the
// comment where it is known. The value and type are the literal that stood in the code. Numbers whose meaning
// is not known stay literals, and unit conversions and roundings stay where they are used.
// judgeOutline
private let cornersOffSquareLimitDeg: Double = 3.5  // degrees; check-rectangle
private let sideMismatchLimit: Double = 0.04  // share; check-rectangle
private let fitErrorLimit: Double = 0.004  // m (4 mm); check-one-sheet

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
    if let given = options.givenOutline {
        return judgeGiven(given, coarse: cp, model: model, worldToCamera: w2c, intrinsics: k, edgeSeconds: edgeTime,
                          log: &runLog.edgeLog)
    }
    var cuts: [ConfidenceCut] = []
    let t = now()
    let fp = refinePageInFlat(coarse: cp, eye: w2c.inverseRigid.t, model: model, still: image, intrinsics: k,
                              worldToCamera: w2c, wideSearch: options.edges.wideSideSearch, log: &runLog.edgeLog)
    edgeTime += now() - t
    runLog.edgeLog.append(String(format: "outline unfolded: %.0f × %.0f mm, corners off square by %.2f°, opposite sides differ by %.2f%%",
                          fp.lengthAlongS * 1000, fp.lengthAlongT * 1000, fp.worstAngleDeg, fp.sideMismatch * 100))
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
                               fit.residuals.rms * 1000))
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
    return PageJudgement(flat: fp, confidence: (conf * 100).rounded() / 100, rawConfidence: conf,
                         holds: !(conf < options.edges.minConfidence), cuts: cuts, edgeSeconds: edgeTime)
}

/// The judge's margin under which the page is marked "to check": the one score
/// (OutlineJudge.swift) would take a different outline by more than this, in its own units.
/// Chosen on the dev scans against outlines marked by eye (docs/STAGES.md section 6, step 2).
let thinMarginLimit = -0.10
/// What a thin margin multiplies the confidence by: a share that puts any confidence under
/// the 0.7 of the mark "to check".
private let thinMarginCutFactor = 0.6

/// The page's confidence after the one judge has had its say: lowered, with a cut recorded,
/// when the judge would take a different outline by more than `thinMarginLimit`. Read only
/// for the summary and the mark; the flattening does not see it.
func confidenceAfterTheJudge(confidence: Double?, cuts: [ConfidenceCut]?, margin: Double?,
                             without: Set<String>) -> (confidence: Double?, cuts: [ConfidenceCut]?, thin: Bool) {
    guard let c = confidence, let m = margin, m < thinMarginLimit, !without.contains("thin-margin") else {
        return (confidence, cuts, false)
    }
    let cut = ConfidenceCut(rule: "thin-margin", factor: thinMarginCutFactor, measured: [
        CutMeasure(name: "outlineMargin", value: (m * 1000).rounded() / 1000, unit: "score")])
    return (((c * thinMarginCutFactor) * 100).rounded() / 100, (cuts ?? []) + [cut], true)
}
