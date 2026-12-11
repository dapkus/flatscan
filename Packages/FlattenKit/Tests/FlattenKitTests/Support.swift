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
