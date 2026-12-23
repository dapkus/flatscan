import Foundation

/// A short account of one capture's live-outline log (LiveOutlineLog): what the
/// screen showed how often, how steady it was, which hints stood, and whether
/// each "Move back to show the whole page" had an outline at the picture's edge
/// behind it. Pure; `flatscan-analyze --outline-log` prints it.
public struct LiveOutlineSummary: Equatable {
    /// What a reading left on the screen.
    public enum Kind: String, CaseIterable {
        /// An outline about as large as the largest the finder chose in this log
        /// (on an open book, the spread).
        case spread
        /// About half that (one page of the spread).
        case page
        /// Smaller still.
        case small
        /// A shape far from a rectangle in the world: a corner over 25° from
        /// square, opposite sides under 0.6 of each other, or a fill under 0.85.
        case odd
        /// The outline was not seen at this reading and stood a moment longer.
        case linger
        /// Vision offered shapes and all were refused: nothing shown.
        case refused
        /// Vision offered nothing (or failed): nothing shown.
        case nothing
    }

    public struct WholePageHint: Equatable {
        /// When it was first shown, seconds from the scan's start.
        public var t: Double
        /// How long it stood.
        public var seconds: Double
        /// The least margin between a shown corner and the picture's edge over
        /// the readings while it stood (negative: outside), or nil with no outline.
        public var nearestMargin: Double?
        /// A shown corner lay within the asked share of the edge.
        public var nearEdge: Bool
    }

    public var reads = 0
    public var seconds = 0.0
    public var counts: [Kind: Int] = [:]
    /// The area taken as the spread's, square metres, and its longest side.
    public var referenceArea = 0.0
    public var referenceLongSide = 0.0
    public var longestSteadySeconds = 0.0
    /// Shown outline to shown outline with a corner moving over 12% of the picture.
    public var jumps = 0
    /// The same with a corner moving over 5%: a visible step.
    public var steps = 0
    /// The median largest corner move from one shown outline to the next, as a
    /// share of the picture.
    public var medianMove = 0.0
    /// Changes of kind from one reading to the next.
    public var kindChanges = 0
    /// Each hint's words and how many times it came up, in order of first showing.
    public var hints: [(text: String, count: Int)] = []
    public var wholePageHints: [WholePageHint] = []
    public var autoFired = 0
    public var orientations: [String: Int] = [:]
    public var costMedianMicroseconds: Int?
    public var costMostMicroseconds: Int?
    public var endedBy: String?
    public var frozen: [Double]?
    public var dropped = 0

    public static let wholePageHint = "Move back to show the whole page"

    public static func == (a: LiveOutlineSummary, b: LiveOutlineSummary) -> Bool {
        a.reads == b.reads && a.counts == b.counts && a.jumps == b.jumps && a.kindChanges == b.kindChanges
            && a.wholePageHints == b.wholePageHints && a.hints.map(\.text) == b.hints.map(\.text)
            && a.hints.map(\.count) == b.hints.map(\.count) && a.longestSteadySeconds == b.longestSteadySeconds
    }

    public func share(_ kind: Kind) -> Double {
        reads > 0 ? Double(counts[kind] ?? 0) / Double(reads) : 0
    }

    // MARK: Making it

    /// `edgeShare`: a corner this close to the picture's edge counts as at it.
    public static func make(_ file: LiveOutlineLog.File, edgeShare: Double = 0.03) -> LiveOutlineSummary {
        var out = LiveOutlineSummary()
        let reads = file.reads
        out.reads = reads.count
        out.dropped = file.dropped
        if let first = reads.first, let last = reads.last { out.seconds = last.t - first.t }
        let areas = reads.compactMap { read -> Double? in
            guard let pick = read.pick, pick < read.cands.count else { return nil }
            return read.cands[pick].area
        }.sorted()
        if !areas.isEmpty {
            out.referenceArea = areas[min(areas.count - 1, Int(Double(areas.count) * 0.9))]
            out.referenceLongSide = reads.compactMap { read -> Double? in
                guard let pick = read.pick, pick < read.cands.count,
                      read.cands[pick].area == out.referenceArea else { return nil }
                return read.cands[pick].long
            }.first ?? 0
        }
        var previousKind: Kind?
        var previousShown: [Vec2]?
        var steadyFrom: Double?
        var moves: [Double] = []
        for read in reads {
            let kind = classify(read, after: previousKind, reference: out.referenceArea)
            out.counts[kind, default: 0] += 1
            if let previousKind, previousKind != kind { out.kindChanges += 1 }
            previousKind = kind
            out.orientations[read.o, default: 0] += 1
            let shown = read.shown.map(points)
            if let shown, let before = previousShown {
                let move = LiveOutline.largestCornerMove(LiveOutline.aligned(shown, to: before), before)
                if move > 0.12 { out.jumps += 1 }
                if move > 0.05 { out.steps += 1 }
                moves.append(move)
                if move <= 0.03 {
                    let from = steadyFrom ?? read.t
                    steadyFrom = from
                    out.longestSteadySeconds = max(out.longestSteadySeconds, read.t - from)
                } else {
                    steadyFrom = read.t
                }
            } else {
                steadyFrom = shown == nil ? nil : read.t
            }
            previousShown = shown
        }
        out.longestSteadySeconds = LiveOutlineLog.round(out.longestSteadySeconds, 100)
        moves.sort()
        if !moves.isEmpty { out.medianMove = LiveOutlineLog.round(moves[moves.count / 2], 1000) }
        hints(file, edgeShare: edgeShare, into: &out)
        out.autoFired = file.events.filter { $0.kind == "auto" && $0.text == "fired" }.count
        let costs = reads.compactMap(\.us).sorted()
        if !costs.isEmpty {
            out.costMedianMicroseconds = costs[costs.count / 2]
            out.costMostMicroseconds = costs.last
        }
        if let end = file.events.last(where: { $0.kind == "end" }) {
            out.endedBy = end.text
            out.frozen = end.shown
        }
        return out
    }

    static func points(_ flat: [Double]) -> [Vec2] {
        stride(from: 0, to: flat.count - 1, by: 2).map { Vec2(flat[$0], flat[$0 + 1]) }
    }

    static func classify(_ read: LiveOutlineLog.Read, after previous: Kind?, reference: Double) -> Kind {
        guard read.shown != nil else {
            return read.cands.isEmpty ? .nothing : .refused
        }
        // Not seen at this reading (nothing passed, or only another shape did
        // and is not followed yet): the last outline stood.
        if read.why == "linger" || (read.why == "rival" && read.pick == nil) { return .linger }
        guard let pick = read.pick, pick < read.cands.count else {
            // The page's outline kept over a shape on it: as it was.
            return previous ?? .page
        }
        let picked = read.cands[pick]
        let squareness = (picked.ang ?? []).map { abs($0 - 90) }.max() ?? 0
        if squareness > 25 || (picked.side ?? 1) < 0.6 || (picked.fill ?? 1) < 0.85 { return .odd }
        let area = picked.area ?? 0
        guard reference > 0 else { return .spread }
        if area >= 0.7 * reference { return .spread }
        return area >= 0.3 * reference ? .page : .small
    }

    private static func hints(_ file: LiveOutlineLog.File, edgeShare: Double, into out: inout LiveOutlineSummary) {
        let changes = file.events.filter { $0.kind == "hint" }
        let end = file.events.last(where: { $0.kind == "end" })?.t ?? file.reads.last?.t ?? 0
        for (index, event) in changes.enumerated() {
            guard let text = event.text else { continue }
            if let at = out.hints.firstIndex(where: { $0.text == text }) {
                out.hints[at].count += 1
            } else {
                out.hints.append((text, 1))
            }
            guard text == wholePageHint else { continue }
            let until = index + 1 < changes.count ? changes[index + 1].t : end
            var during = file.reads.filter { $0.t >= event.t && $0.t <= until && $0.shown != nil }
            if during.isEmpty, let before = file.reads.last(where: { $0.t <= event.t && $0.shown != nil }) {
                during = [before]
            }
            let margins = during.compactMap { $0.shown.map(margin) }
            let nearest = margins.min()
            out.wholePageHints.append(WholePageHint(
                t: event.t, seconds: LiveOutlineLog.round(until - event.t, 1000),
                nearestMargin: nearest.map { LiveOutlineLog.round($0, 1000) },
                nearEdge: (nearest ?? 1) < edgeShare))
        }
    }

    /// The least distance of any corner from the picture's edge (negative: outside).
    static func margin(_ flat: [Double]) -> Double {
        points(flat).map { min($0.x, 1 - $0.x, $0.y, 1 - $0.y) }.min() ?? 1
    }

    // MARK: Text

    public func text(name: String, edgeShare: Double = 0.03) -> String {
        func pct(_ value: Double) -> String { String(format: "%.0f%%", value * 100) }
        var lines: [String] = []
        lines.append("\(name): \(reads) readings over \(String(format: "%.1f", seconds)) s"
                     + (dropped > 0 ? " (\(dropped) left out)" : ""))
        let shares = Kind.allCases.filter { (counts[$0] ?? 0) > 0 }.map { "\($0.rawValue) \(pct(share($0)))" }
        lines.append("  shown: " + shares.joined(separator: ", "))
        lines.append(String(format: "  reference (largest chosen): %.3f m², longest side %.2f m",
                            referenceArea, referenceLongSide))
        lines.append(String(format: "  longest steady stretch %.2f s; jumps %d; steps over 5%% %d; median move %.1f%%; changes of kind %d",
                            longestSteadySeconds, jumps, steps, medianMove * 100, kindChanges))
        let turns = orientations.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
        lines.append("  orientation: " + turns.joined(separator: ", "))
        for hint in hints { lines.append("  hint \"\(hint.text)\" ×\(hint.count)") }
        for hint in wholePageHints {
            let where_ = hint.nearestMargin.map { String(format: "nearest corner %.3f from the edge", $0) } ?? "no outline shown"
            let verdict = hint.nearEdge ? "a corner at the edge" : "NO corner within \(pct(edgeShare)) of the edge"
            lines.append(String(format: "  whole-page hint at %.2f s for %.2f s: ", hint.t, hint.seconds) + "\(where_); \(verdict)")
        }
        lines.append("  auto-start fired: \(autoFired)")
        if let median = costMedianMicroseconds, let most = costMostMicroseconds {
            lines.append("  logging cost per reading: median \(median) µs, most \(most) µs")
        }
        if let endedBy {
            lines.append("  ended: \(endedBy); outline held: " + (frozen.map { "\($0)" } ?? "none"))
        }
        return lines.joined(separator: "\n")
    }
}
