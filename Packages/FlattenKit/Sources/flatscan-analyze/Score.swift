import Foundation
import FlattenKit
import FlattenEval

// The yardsticks, from the command line: the dot target and the straightness of lines
// of print, on one picture or on the three pictures of a capture.

struct ScoreRow: Codable {
    var picture: String
    var target: TargetScore?
    var lines: LineScore?
}

func scoreTable(_ rows: [ScoreRow], target: Bool, lines: Bool) -> String {
    var out: [String] = []
    func pad(_ s: String, _ n: Int) -> String { s.padding(toLength: n, withPad: " ", startingAt: 0) }
    if target {
        out.append("Dot target, millimetres (RMS / median / max):")
        out.append(pad("  picture", 14) + pad("dots", 6) + pad("as it lies", 19) + pad("turn+shift+scale", 19) + pad("scale", 8)
                   + pad("flat-page fit", 19) + pad("rows", 6) + pad("cols", 6) + "gaps across; down (%)")
        for r in rows {
            guard let t = r.target else { out.append(pad("  " + r.picture, 14) + "no grid of dots found"); continue }
            out.append(pad("  " + r.picture, 14) + pad("\(t.dotsFound)", 6)
                       + pad(String(format: "%.2f/%.2f/%.2f", t.absolute.rms, t.absolute.median, t.absolute.max) + (t.absoluteAnchored ? "" : "*"), 19)
                       + pad(String(format: "%.2f/%.2f/%.2f", t.similarity.rms, t.similarity.median, t.similarity.max), 19)
                       + pad(String(format: "%.4f", t.scale), 8)
                       + pad(String(format: "%.2f/%.2f/%.2f", t.homography.rms, t.homography.median, t.homography.max), 19)
                       + pad(String(format: "%.2f", t.rowStraightness.rms), 6) + pad(String(format: "%.2f", t.columnStraightness.rms), 6)
                       + String(format: "%+.1f..%+.1f; %+.1f..%+.1f", t.spacingAcross.worstSqueezePercent, t.spacingAcross.worstStretchPercent,
                                t.spacingDown.worstSqueezePercent, t.spacingDown.worstStretchPercent)
                       + (t.orientationCertain ? "" : "  (which way up: unsure)"))
        }
        if rows.contains(where: { $0.target?.absoluteAnchored == false }) {
            out.append("  * the picture shows more than the page: its mean shift is taken out first")
        }
    }
    if lines {
        out.append("Lines of print:")
        out.append(pad("  picture", 14) + pad("lines", 7) + pad("length mm", 11) + pad("bend RMS", 10) + pad("median", 8) + pad("max mm", 8)
                   + pad("at (x, y) mm", 14) + pad("spread deg", 12) + pad("range deg", 11) + "margin: lines, RMS, max mm")
        for r in rows {
            guard let l = r.lines, l.linesMeasured > 0 else { out.append(pad("  " + r.picture, 14) + "no lines found"); continue }
            out.append(pad("  " + r.picture, 14) + pad("\(l.linesMeasured)", 7) + pad(String(format: "%.0f", l.totalLengthMM), 11)
                       + pad(String(format: "%.3f", l.rms), 10) + pad(String(format: "%.3f", l.medianLineRms), 8)
                       + pad(String(format: "%.2f", l.max), 8)
                       + pad(String(format: "(%.0f, %.0f)", l.worstAtMM.first ?? 0, l.worstAtMM.last ?? 0), 14)
                       + pad(String(format: "%.3f", l.angleSpreadDeg), 12) + pad(String(format: "%.3f", l.angleRangeDeg), 11)
                       + (l.marginLines >= 8 ? String(format: "%d, %.2f, %.2f", l.marginLines, l.marginRms, l.marginMax) : "-")
                       + (l.enough ? "" : "  (too few lines to trust)"))
        }
    }
    return out.joined(separator: "\n")
}

/// Scores the pictures, writes `scores.json` and the debug pictures to `outDir`, and
/// prints the table.
func runScores(_ pictures: [ScoringPicture], target: Bool, lines: Bool, outDir: URL?, printScale: Double = 1) throws {
    var targetOptions = TargetScoreOptions()
    targetOptions.printScale = printScale
    var rows: [ScoreRow] = []
    for p in pictures {
        var row = ScoreRow(picture: p.name)
        if target {
            row.target = scoreTarget(p.image, mmPerPixel: p.mmPerPixel, pageFillsPicture: p.pageFills, options: targetOptions)
            if let t = row.target, let dir = outDir {
                try ImageFiles.save(targetDebugPicture(p.image, score: t),
                                    to: dir.appendingPathComponent("target-\(p.name)." + ImageFiles.outputExtension))
            }
        }
        if lines {
            row.lines = scoreLines(p.image, mmPerPixel: p.mmPerPixel)
            if let dir = outDir {
                try ImageFiles.save(lineDebugPicture(p.image, mmPerPixel: p.mmPerPixel),
                                    to: dir.appendingPathComponent("lines-\(p.name)." + ImageFiles.outputExtension))
            }
        }
        rows.append(row)
    }
    print(scoreTable(rows, target: target, lines: lines))
    if target {
        // The printer's scale shows as a picture "too small" by the same share. Say so,
        // and never apply it unasked.
        let sizes = rows.compactMap { $0.target?.sizeAgainstTrueSheet }
        if printScale != 1 {
            print(String(format: "  sheet taken as printed at %.1f%% (--print-scale %.4f); measured against a true-size sheet: %@",
                         printScale * 100, printScale, sizes.map { String(format: "%.4f", $0) }.joined(separator: ", ")))
        } else if let worst = sizes.max(by: { abs($0 - 1) < abs($1 - 1) }), abs(worst - 1) > 0.015 {
            print(String(format: "  measured/expected size %.4f: if the sheet was not printed at 100%%, measure its 200 mm bar and pass --print-scale reading/200",
                         worst))
        }
    }
    for r in rows {
        if let t = r.target { print("  \(r.picture), target: \(t.plainWords)") }
        if let l = r.lines { print("  \(r.picture), lines: \(l.plainWords)") }
    }
    if let dir = outDir {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(rows).write(to: dir.appendingPathComponent("scores.json"))
    }
}
