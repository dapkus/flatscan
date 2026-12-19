import Foundation
import FlattenKit
import FlattenEval

// Accuracy tables over synthetic conditions. This is how the numbers in the README
// were produced. It answers "what would we see if LiDAR noise looked like this", not
// "what does LiDAR noise look like"; only real captures answer that.

private struct Outcome {
    var detected = 0          // runs with the right panel count
    var runs = 0
    var crease: [Double] = [] // max crease error per detected run, mm
    var angle: [Double] = []  // max fold-angle error per detected run, deg
    var line: [Double] = []   // line straightness per detected run, mm
    var width: [Double] = []  // middle panel width error per detected run, mm
    var scatter: [Double] = []

    mutating func add(_ fit: FoldFitResult?, cap: SyntheticCapture, result: AnalysisResult, usedPose: Mat4?) {
        runs += 1
        guard let fit = fit else { return }
        let world = fit.transformed(by: result.pageFrame.localToWorld)
        let cmp = compareWithTruth(fit: world, sheet: cap.sheet, stillPoseTrue: cap.stillTruePose, stillPoseUsed: usedPose)
        guard cmp.panelCountCorrect else { return }
        detected += 1
        crease.append(cmp.maxCreaseError * 1000)
        angle.append(cmp.maxAngleErrorDeg)
        if let l = cmp.lineStraightness { line.append(l * 1000) }
        if !cmp.panelWidthErrors.isEmpty { width.append(cmp.maxPanelWidthError * 1000) }
    }

    func med(_ v: [Double]) -> String { v.isEmpty ? "    -" : String(format: "%5.2f", median(v)) }
    func mx(_ v: [Double]) -> String { v.isEmpty ? "    -" : String(format: "%5.2f", v.max()!) }
    var summary: String {
        "\(detected)/\(runs)   crease mm \(med(crease)) /\(mx(crease))   angle deg \(med(angle)) /\(mx(angle))   line mm \(med(line)) /\(mx(line))" + (width.isEmpty ? "" : "   panel width mm \(med(width)) /\(mx(width))")
    }
}

private func run(_ base: SyntheticConfig, seeds: Int) -> (single: Outcome, tracked: Outcome, aligned: Outcome, moved: Int, scatterT: Double, scatterA: Double) {
    var single = Outcome(), tracked = Outcome(), aligned = Outcome()
    var moved = 0
    var st: [Double] = [], sa: [Double] = []
    for s in 0..<seeds {
        var cfg = base
        cfg.seed = UInt64(1000 + s * 17)
        cfg.stillWidth = 64; cfg.stillHeight = 48   // the image itself is not used here
        let cap = makeSyntheticCapture(cfg)
        var opt = AnalysisOptions()
        opt.computeCurve = false
        guard let r = try? analyze(manifest: cap.manifest, options: opt, depth: { cap.depthMaps[$0.index] }) else {
            single.runs += 1; tracked.runs += 1; aligned.runs += 1
            continue
        }
        let still = cap.manifest.stills[0]
        let reported = still.pose
        single.add(r.singleFrameFit, cap: cap, result: r, usedPose: reported)
        if cfg.frameCount >= 3 {
            tracked.add(r.trackedFit, cap: cap, result: r, usedPose: reported)
            aligned.add(r.alignedFit, cap: cap, result: r, usedPose: r.worldToCamera(for: still).inverseRigid)
            if r.report.motion?.pageMoved == true { moved += 1 }
            if let v = r.report.cellScatterTrackedMM { st.append(v) }
            if let v = r.report.cellScatterAlignedMM { sa.append(v) }
        }
    }
    return (single, tracked, aligned, moved, st.isEmpty ? 0 : median(st), sa.isEmpty ? 0 : median(sa))
}

func runSweep(quick: Bool) {
    let seeds = quick ? 3 : 8
    let frames = 60
    print("Synthetic sweep. US Letter at 35 cm, 256x192 depth, \(seeds) seeds per row.")
    print("Each cell: runs with the right panel count; then median / worst over those runs.")
    print("'corr' is the blur radius of the depth noise in pixels (0 = independent per pixel).\n")

    print("A. Letter in thirds, folds +30 / -30 deg, no tracking error")
    for sigma in [2.0, 5.0] {
        for corr in [0, 6] {
            var cfg = SyntheticConfig()
            cfg.noiseSigma = sigma / 1000; cfg.noiseCorrelationRadius = corr; cfg.frameCount = frames
            let r = run(cfg, seeds: seeds)
            print(String(format: "  noise %.0f mm corr %d   1 frame:   %@", sigma, corr, r.single.summary))
            print(String(format: "                      %2d frames: %@", frames, r.aligned.summary))
        }
    }

    print("\nB. Tracking error (letter in thirds +30/-30, noise 3 mm, \(frames) frames)")
    for (et, er) in [(0.0, 0.0), (1.0, 0.1), (3.0, 0.3), (6.0, 0.6)] {
        var cfg = SyntheticConfig()
        cfg.noiseSigma = 0.003; cfg.frameCount = frames
        cfg.poseErrorTranslationSigma = et / 1000; cfg.poseErrorRotationSigmaDeg = er
        let r = run(cfg, seeds: seeds)
        print(String(format: "  pose error %.0f mm / %.1f deg   one-reading scatter: tracked %.2f mm, aligned %.2f mm   flagged moved %d/%d", et, er, r.scatterT, r.scatterA, r.moved, seeds))
        print("      tracked: \(r.tracked.summary)")
        print("      aligned: \(r.aligned.summary)")
    }

    print("\nC. How shallow a fold is still found? One crease across the middle of the page.")
    print("   Entries: runs (of \(seeds)) that found exactly two panels, 1 frame | \(frames) frames.")
    let angles = [1.0, 2.0, 3.0, 5.0, 8.0, 12.0, 20.0]
    print("   fold deg (relief mm):   " + angles.map { a in
        String(format: "%4.0f (%4.1f)", a, 0.25 * 279.4 * Maths.tan(a * Double.pi / 360))
    }.joined(separator: " "))
    for sigma in [2.0, 5.0] {
        for corr in [0, 6] {
            var cells: [String] = []
            for a in angles {
                var cfg = SyntheticConfig()
                cfg.sheet = .letter(foldAnglesDeg: [a])
                cfg.noiseSigma = sigma / 1000; cfg.noiseCorrelationRadius = corr; cfg.frameCount = frames
                let r = run(cfg, seeds: seeds)
                cells.append(String(format: "   %d | %d   ", r.single.detected, r.aligned.detected))
            }
            print(String(format: "   noise %.0f mm corr %d:    ", sigma, corr) + cells.joined(separator: " "))
        }
    }

    print("\nD. Flat sheet: runs that (rightly) report one panel, 1 frame | \(frames) frames")
    for sigma in [2.0, 5.0] {
        for corr in [0, 6] {
            var cfg = SyntheticConfig()
            cfg.sheet = .letter(foldAnglesDeg: [])
            cfg.noiseSigma = sigma / 1000; cfg.noiseCorrelationRadius = corr; cfg.frameCount = frames
            let r = run(cfg, seeds: seeds)
            print(String(format: "   noise %.0f mm corr %d:   %d/%d | %d/%d", sigma, corr, r.single.detected, r.single.runs, r.aligned.detected, r.aligned.runs))
        }
    }
}
