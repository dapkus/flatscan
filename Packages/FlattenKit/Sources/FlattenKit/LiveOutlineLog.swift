import Foundation

/// A record of what the live outline did before and during a scan, kept beside
/// the capture as `liveoutline.json`, so that how the finder behaved on a real
/// page can be studied later: no video is kept, and Vision does not run off the
/// phone, so this is the only trace of it.
///
/// Geometry and numbers only: corners, world sizes, scores, the hint's words and
/// the auto-start state. No pixels and nothing read from the page. The
/// flattener never reads it.
///
/// Corners are in the camera picture as the sensor delivers it, 0…1 from its
/// top-left (the picture's own frame, however the phone is held), as eight
/// numbers x0, y0, … x3, y3 rounded to three places. Times are seconds from the
/// scan's start (negative before it).
public enum LiveOutlineLog {
    public static let fileName = "liveoutline.json"
    public static let formatVersion = 1

    /// One shape Vision offered, as LiveOutline judged it.
    public struct Candidate: Codable, Equatable {
        /// The request it came from: "doc" (document segmentation) or "rect";
        /// "union" (0.38 on) for the outline round two of the reading's
        /// shapes taken for the pages of an open book, which Vision did not
        /// offer (`of` names the two).
        public var r: String
        public var of: [Int]?
        /// Its corners (8 numbers).
        public var q: [Double]
        /// Vision's confidence.
        public var c: Double?
        /// Why it was refused outright (in the picture, or edge-on in depth).
        public var fault: String?
        /// How it was lifted: "plane", "distance" or "picture".
        public var lift: String?
        /// The four corners in the world (0.36 on): x, y, z of each in the
        /// camera's frame at this reading, metres to the millimetre (12
        /// numbers). With the reading's `cam` they place the shape in the
        /// room, so an outline can be followed there in a replay.
        public var w: [Double]?
        /// The four world corner angles, whole degrees.
        public var ang: [Int]?
        /// The worse pair of opposite sides, shorter over longer.
        public var side: Double?
        /// The world shape's fill of its enclosing rectangle.
        public var fill: Double?
        /// Shortest and longest world sides, metres.
        public var short: Double?
        public var long: Double?
        /// World area, square metres.
        public var area: Double?
        /// Share of depth readings near the fitted plane.
        public var near: Double?
        /// The shape score (the product of the terms); a shape passes at
        /// `LiveOutline.Tuning.minAcceptableShape` (0.3) or more.
        public var shape: Double?
        /// For a shape that passed: the steadiness term and the selection score
        /// (shape × size × steadiness). The size term is not kept: it is
        /// 1 − 0.5 × (1 − area ÷ the largest passing area of the reading).
        public var move: Double?
        public var score: Double?

        public init(r: String, q: [Double]) {
            self.r = r
            self.q = q
        }
    }

    /// One reading of the finder.
    public struct Read: Codable, Equatable {
        public var t: Double
        /// The interface orientation ("portrait", "landscapeLeft", "landscapeRight").
        public var o: String
        /// The requests run: "doc+rect" or "rect".
        public var req: String
        public var cands: [Candidate]
        /// The candidate the outline shown was taken from at this reading, by
        /// index, if any.
        public var pick: Int?
        /// Why: "only", "bestShape", "bigger" (won on size), "steady" (won on
        /// steadiness), "insidePage" (only shapes on the page; the page's
        /// outline stands, with no pick), "rival" (0.36 on: another shape was
        /// the reading's best, not yet for long enough to be followed; the pick
        /// is the outline followed if it was seen, else none and it stands a
        /// moment), "linger" (none passed; the last outline stands a moment),
        /// "noneAcceptable", "noCandidates", "failed" (Vision failed).
        public var why: String
        /// The outline shown after this reading (smoothed), or nil, and
        /// whether it touches the picture's edge (the "whole page" rule).
        public var shown: [Double]?
        public var edge: Bool?
        /// True (0.38 on) when the outline shown is part of a larger shape of
        /// the last moments (LiveOutlineTracker.partOfLarger): no scan starts
        /// by itself on it. Absent otherwise.
        public var part: Bool?
        /// How much of the view the sheet or book spans, as the scan's rules
        /// were told (0.43 on; LiveOutlineTracker.extentShare): `shown`'s own
        /// larger side, or a wider drawing of the same outline from the last
        /// moments. Absent with no outline.
        public var extent: Double?
        /// What keeping this record cost on the phone, microseconds.
        public var us: Int?
        /// Where the camera was (0.36 on): the top three rows of its
        /// camera-to-world matrix, row by row (12 numbers; each row's last is
        /// the position, metres). ARKit's camera frame: x to the right of the
        /// picture as the sensor delivers it, y up, z toward the person.
        public var cam: [Double]?

        public init(t: Double, o: String, req: String, cands: [Candidate], pick: Int?, why: String,
                    shown: [Double]?, edge: Bool?, us: Int? = nil, cam: [Double]? = nil) {
            self.t = t; self.o = o; self.req = req; self.cands = cands; self.pick = pick
            self.why = why; self.shown = shown; self.edge = edge; self.us = us; self.cam = cam
        }
    }

    /// A change of what the screen said or did.
    public struct Event: Codable, Equatable {
        public var t: Double
        /// "hint" (the instruction's words, nil for none), "auto" ("off",
        /// "armed", "waiting" for a new page, "fired"), or "end" (the scan
        /// ended: `text` says how, `shown` is the outline held on the screen).
        public var kind: String
        public var text: String?
        public var shown: [Double]?

        public init(t: Double, kind: String, text: String?, shown: [Double]? = nil) {
            self.t = t; self.kind = kind; self.text = text; self.shown = shown
        }
    }

    public struct File: Codable, Equatable {
        public var version = LiveOutlineLog.formatVersion
        /// The share of the picture within which a corner counts as at its edge.
        public var edgeMargin: Double
        public var reads: [Read]
        public var events: [Event]
        /// Readings left out because the scan ran long.
        public var dropped: Int

        public init(edgeMargin: Double, reads: [Read], events: [Event], dropped: Int) {
            self.edgeMargin = edgeMargin; self.reads = reads; self.events = events; self.dropped = dropped
        }
    }

    // MARK: Building a reading

    public static func round(_ value: Double, _ places: Double) -> Double {
        guard value.isFinite else { return 0 }
        return (value * places).rounded() / places
    }

    /// Corners as eight numbers, three places.
    public static func flat(_ corners: [Vec2]) -> [Double] {
        corners.flatMap { [round($0.x, 1000), round($0.y, 1000)] }
    }

    /// A camera pose as the log keeps it: the top three rows of the
    /// camera-to-world matrix, row by row, the turn to five places and the
    /// position to a tenth of a millimetre. Nil unless twelve finite numbers.
    public static func pose(rows: [Double]) -> [Double]? {
        guard rows.count == 12, rows.allSatisfy(\.isFinite) else { return nil }
        return rows.enumerated().map { round($0.element, $0.offset % 4 == 3 ? 10000 : 100000) }
    }

    /// The candidates as the log keeps them. `requests` names each one's
    /// request, `confidences` Vision's confidence (either may be shorter).
    public static func candidates(_ choice: LiveOutline.Choice, requests: [String],
                                  confidences: [Double]) -> [Candidate] {
        var out: [Candidate] = []
        for (index, judged) in choice.judged.enumerated() {
            let request = index < requests.count ? requests[index] : "rect"
            var item = Candidate(r: judged.unionOf == nil ? request : "union", q: flat(judged.corners))
            if index < confidences.count { item.c = round(confidences[index], 100) }
            item.fault = judged.fault
            if let parts = judged.unionOf {
                item.of = parts
                item.area = round(judged.areaSquareMeters, 10000)
                item.shape = round(judged.shape, 100)
            } else if judged.fault == nil, let source = judged.source {
                fill(&item, judged: judged, source: source)
            }
            if judged.acceptable, index < choice.scores.count {
                item.score = round(choice.scores[index], 100)
                if index < choice.moveFactors.count { item.move = round(choice.moveFactors[index], 100) }
            }
            out.append(item)
        }
        return out
    }

    private static func fill(_ item: inout Candidate, judged: LiveOutline.Judged, source: LiveOutline.Source) {
        switch source {
        case .depthPlane: item.lift = "plane"
        case .depthDistance: item.lift = "distance"
        case .pictureOnly: item.lift = "picture"
        }
        item.w = judged.world.flatMap { [round($0.x, 1000), round($0.y, 1000), round($0.z, 1000)] }
        item.ang = cornerAngles(judged.world)
        item.side = round(judged.worstSideRatio, 100)
        item.fill = round(judged.worldFill, 100)
        item.short = round(judged.shortestSideMeters, 1000)
        item.long = round(judged.longestSideMeters, 1000)
        item.area = round(judged.areaSquareMeters, 10000)
        if let near = judged.nearPlaneShare { item.near = round(near, 100) }
        item.shape = round(judged.shape, 100)
    }

    /// Each world corner's angle, whole degrees.
    public static func cornerAngles(_ world: [Vec3]) -> [Int]? {
        guard world.count == 4 else { return nil }
        var angles: [Int] = []
        for index in 0..<4 {
            let here = world[index]
            let toNext = world[(index + 1) % 4] - here
            let toPrevious = world[(index + 3) % 4] - here
            let denominator = max(toNext.length * toPrevious.length, .leastNonzeroMagnitude)
            let cosine = max(-1, min(1, toNext.dot(toPrevious) / denominator))
            let degrees = Maths.acos(cosine) * 180 / .pi
            angles.append(Int(degrees.rounded()))
        }
        return angles
    }

    /// Why the frame's choice came out as it did. `showing`: an outline stands
    /// after the reading.
    public static func why(_ choice: LiveOutline.Choice, showing: Bool) -> String {
        if choice.keptOuter { return "insidePage" }
        guard let pick = choice.chosen else {
            if showing { return choice.rivalSeen ? "rival" : "linger" }
            return choice.judged.isEmpty ? "noCandidates" : "noneAcceptable"
        }
        if choice.rivalSeen { return "rival" }
        let acceptable = choice.judged.indices.filter { choice.judged[$0].acceptable }
        if acceptable.count <= 1 { return "only" }
        func best(_ value: (Int) -> Double) -> Int? {
            var top: Int?
            for index in acceptable where top == nil || value(index) > value(top!) { top = index }
            return top
        }
        if best({ choice.judged[$0].shape }) == pick { return "bestShape" }
        let sized = best { index in
            let size = index < choice.sizeFactors.count ? choice.sizeFactors[index] : 1
            return choice.judged[index].shape * size
        }
        return sized == pick ? "bigger" : "steady"
    }

    // MARK: Keeping the last moments

    /// Keeps the finder's readings and the screen's changes for the last
    /// `keepSeconds` before a scan and for the scan itself (at most
    /// `maxScanReads` readings, about 10 s at six a second), and hands them over as a File when the scan
    /// ends. Times given here are the frames' own clock.
    public struct Recorder {
        public var keepSeconds: Double
        public var maxScanReads: Int
        public var edgeMargin: Double
        private var reads: [Read] = []
        private var events: [Event] = []
        private var scanStart: Double?
        private var scanReads = 0
        private var dropped = 0
        private var lastHint: String??
        private var lastAuto: String?

        public init(keepSeconds: Double = 10, maxScanReads: Int = 60, edgeMargin: Double) {
            self.keepSeconds = keepSeconds
            self.maxScanReads = maxScanReads
            self.edgeMargin = edgeMargin
        }

        public var count: Int { reads.count }

        /// One reading, its `t` the frame's time.
        public mutating func add(_ read: Read) {
            if scanStart != nil {
                if scanReads >= maxScanReads {
                    dropped += 1
                    return
                }
                scanReads += 1
            }
            reads.append(read)
            prune(now: read.t)
        }

        /// The instruction shown, when it changes.
        public mutating func hint(_ text: String?, at time: Double) {
            if let last = lastHint, last == text { return }
            lastHint = .some(text)
            events.append(Event(t: time, kind: "hint", text: text))
            prune(now: time)
        }

        /// The auto-start state, when it changes ("fired" is always kept).
        public mutating func auto(_ state: String, at time: Double) {
            if state != "fired", state == lastAuto { return }
            lastAuto = state
            events.append(Event(t: time, kind: "auto", text: state))
            prune(now: time)
        }

        /// A scan began. One that began before and never ended is let go:
        /// only the last `keepSeconds` stay.
        public mutating func scanStarted(at time: Double) {
            scanStart = nil
            prune(now: time)
            scanStart = time
            scanReads = 0
            dropped = 0
        }

        /// The scan ended: the record from `keepSeconds` before its start,
        /// times made relative to the start. The recorder starts afresh.
        public mutating func scanEnded(at time: Double, how: String, shown: [Double]?) -> File? {
            guard let start = scanStart else { return nil }
            events.append(Event(t: time, kind: "end", text: how, shown: shown))
            let from = start - keepSeconds
            func relative(_ t: Double) -> Double { LiveOutlineLog.round(t - start, 1000) }
            let kept = reads.filter { $0.t >= from }.map { read -> Read in
                var copy = read
                copy.t = relative(read.t)
                return copy
            }
            // The state standing when the window opens, then the changes in it.
            var keptEvents: [Event] = []
            for kind in ["hint", "auto"] {
                if var standing = events.last(where: { $0.kind == kind && $0.t < from }) {
                    standing.t = from
                    keptEvents.append(standing)
                }
            }
            keptEvents += events.filter { $0.t >= from }
            keptEvents = keptEvents.map { event in
                var copy = event
                copy.t = relative(event.t)
                return copy
            }.sorted { $0.t < $1.t }
            let file = File(edgeMargin: edgeMargin, reads: kept, events: keptEvents, dropped: dropped)
            reads.removeAll()
            events.removeAll()
            scanStart = nil
            scanReads = 0
            dropped = 0
            lastHint = nil
            lastAuto = nil
            return file
        }

        private mutating func prune(now: Double) {
            guard scanStart == nil else { return }
            let cutoff = now - keepSeconds
            if let first = reads.firstIndex(where: { $0.t >= cutoff }) {
                if first > 0 { reads.removeFirst(first) }
            } else {
                reads.removeAll()
            }
            // Events: keep the newest of each kind from before the window, so the
            // standing state is known when it opens.
            let older = events.filter { $0.t < cutoff }
            guard older.count > 2 else { return }
            var keep: [Event] = []
            for kind in ["hint", "auto"] {
                if let last = older.last(where: { $0.kind == kind }) { keep.append(last) }
            }
            events = keep + events.filter { $0.t >= cutoff }
        }
    }

    // MARK: Reading a file back

    public static func decode(_ data: Data) throws -> File {
        try JSONDecoder().decode(File.self, from: data)
    }

    public static func encode(_ file: File) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        return try encoder.encode(file)
    }
}
