import Foundation
import XCTest
import FlattenKit

/// A synthetic capture run through the full analysis.
struct Run {
    let cap: SyntheticCapture
    let result: AnalysisResult

    init(_ cfg: SyntheticConfig, options: AnalysisOptions? = nil, file: StaticString = #filePath, line: UInt = #line) throws {
        cap = makeSyntheticCapture(cfg)
        var opt = options ?? AnalysisOptions()
        if options == nil { opt.computeCurve = false }
        let maps = cap.depthMaps
        result = try analyze(manifest: cap.manifest, options: opt, depth: { maps[$0.index] })
    }

    /// Scores a fit (page-frame coordinates) against the true sheet. `aligned` says
    /// whether the fit came from the fine-aligned stack, which decides the still pose.
    func truth(_ fit: FoldFitResult?, aligned: Bool) throws -> TruthComparison {
        let fit = try XCTUnwrap(fit)
        let still = cap.manifest.stills[0]
        let used = aligned ? result.worldToCamera(for: still).inverseRigid : still.pose
        return compareWithTruth(fit: fit.transformed(by: result.pageFrame.localToWorld), sheet: cap.sheet,
                                stillPoseTrue: cap.stillTruePose, stillPoseUsed: used)
    }
}

func smallStillConfig() -> SyntheticConfig {
    var cfg = SyntheticConfig()
    cfg.stillWidth = 64; cfg.stillHeight = 48   // the photo is not used; keep it cheap
    return cfg
}

/// Bursts shared by several tests, built once.
enum Shared {
    /// Letter in thirds (+30°/−30°), 5 mm independent noise, 60 frames, perfect tracking.
    static let white5mm = Result { () throws -> Run in
        var cfg = smallStillConfig()
        cfg.noiseSigma = 0.005; cfg.frameCount = 60; cfg.seed = 11
        return try Run(cfg)
    }
    /// Same sheet, 5 mm noise blurred over ~12 pixels (as if upsampled from sparse dots).
    static let correlated5mm = Result { () throws -> Run in
        var cfg = smallStillConfig()
        cfg.noiseSigma = 0.005; cfg.noiseCorrelationRadius = 6; cfg.frameCount = 60; cfg.seed = 12
        return try Run(cfg)
    }
}

func mm(_ meters: Double) -> String { String(format: "%.3f mm", meters * 1000) }

/// Measures printed grid lines in a flattened image.
///
/// The synthetic sheet carries a 10 mm grid. For a true grid line we know where each
/// of its points appears in the photo; following that pixel's ray to the fitted surface
/// and unfolding gives where the flattening should put it. We then look for the ink in
/// the flattened image near that spot (darkness-weighted centroid across the line), so
/// the measurement is of the picture itself, resampling included.
struct LineMeasurement {
    /// Largest departure of any measured line from its own best straight line, meters.
    var straightness = 0.0
    /// Mean flat position of each measured line along the axis it is constant in.
    var positions: [Double] = []
    var samples = 0
}

func measureLines(family: Int, at constants: [Double], cap: SyntheticCapture, model: FoldModel,
                          cameraToWorldUsed: Mat4, flat: RGB8Image, layout: FlattenLayout) -> LineMeasurement {
    var out = LineMeasurement()
    let sheet = cap.sheet
    let inv = cap.stillTruePose!.inverseRigid
    let extent = family == 0 ? sheet.spec.length : sheet.spec.width
    for c in constants {
        var pts: [Vec2] = []
        var along = 0.0225   // between grid lines and clear of the "text" rows
        while along < extent - 0.02 {
            defer { along += 0.010 }
            let p = family == 0 ? sheet.point(s: along, t: c) : sheet.point(s: c, t: along)
            let cam = inv.transformPoint(p)
            let ray = Vec3(cam.x / cam.z, cam.y / cam.z, 1)
            guard let hit = model.intersect(rayOrigin: cameraToWorldUsed.t, direction: cameraToWorldUsed.r * ray) else { continue }
            // Scan across the line: along t for lines of constant t, along s otherwise.
            var sw = 0.0, swd = 0.0
            var d = -0.0025
            while d <= 0.0025 {
                let px = family == 0 ? layout.pixel(s: hit.s, t: hit.t + d) : layout.pixel(s: hit.s + d, t: hit.t)
                if let lum = flat.luminance(x: px.x, y: px.y) {
                    let w = max(0, 215 - lum)
                    sw += w; swd += w * d
                }
                d += 0.00005
            }
            guard sw > 200 else { continue }   // no ink found here
            let off = swd / sw
            pts.append(family == 0 ? Vec2(hit.s, hit.t + off) : Vec2(hit.s + off, hit.t))
        }
        out.samples += pts.count
        out.straightness = max(out.straightness, maxDeviationFromLine(pts))
        let coords = pts.map { family == 0 ? $0.y : $0.x }
        out.positions.append(coords.reduce(0, +) / Double(max(1, coords.count)))
    }
    return out
}

/// Largest departure from straight of the sheet's printed lines after flattening, meters,
/// by geometry alone: true photo ray → `model` (as seen from `cameraToWorldUsed`) → flat.
/// `model` and `cameraToWorldUsed` only need to share a coordinate system.
func geometricStraightness(cap: SyntheticCapture, model: FoldModel, cameraToWorldUsed: Mat4) -> Double {
    let sheet = cap.sheet
    let inv = cap.stillTruePose!.inverseRigid
    var worst = 0.0
    for family in 0..<2 {
        for f in [0.15, 0.5, 0.85] {
            var flat: [Vec2] = []
            for j in 0...40 {
                let u = 0.05 + 0.9 * Double(j) / 40
                let p = family == 0 ? sheet.point(s: u * sheet.spec.length, t: f * sheet.spec.width)
                                    : sheet.point(s: f * sheet.spec.length, t: u * sheet.spec.width)
                let cam = inv.transformPoint(p)
                guard let hit = model.intersect(rayOrigin: cameraToWorldUsed.t,
                                                direction: cameraToWorldUsed.r * Vec3(cam.x / cam.z, cam.y / cam.z, 1)) else {
                    return .infinity
                }
                flat.append(Vec2(hit.s, hit.t))
            }
            worst = max(worst, maxDeviationFromLine(flat))
        }
    }
    return worst
}
