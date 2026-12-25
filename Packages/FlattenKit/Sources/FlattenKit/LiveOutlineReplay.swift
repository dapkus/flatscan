import Foundation

/// A recorded live-outline log played again through the tracker as it is now.
///
/// What Vision offered at each reading, and how each shape was judged in the
/// world, does not depend on which outline was followed: the log's candidates
/// are the tracker's whole input. So a change to how the outline is followed
/// over time (LiveOutlineTracker) can be tried on every recorded scan, off the
/// phone: `run` gives the log the tracker would have written, to be compared
/// with the one it did write (LiveOutlineSummary), and `start` asks the scan's
/// own rules (ScanIdle), fed the capture's recorded readings with the replayed
/// outline in place of the recorded one, when the scan would have started by
/// itself. A change to which shapes pass cannot be replayed: the log holds no
/// depth and no picture.
public enum LiveOutlineReplay {
    /// A logged candidate as the tracker takes it: its corners, whether it
    /// passed, its shape score and its world area (what the choice reads).
    public static func judged(_ candidate: LiveOutlineLog.Candidate) -> LiveOutline.Judged {
        var item = LiveOutline.Judged(corners: LiveOutlineSummary.points(candidate.q))
        item.fault = candidate.fault
        item.shape = candidate.shape ?? 0
        item.areaSquareMeters = candidate.area ?? 0
        // Only a shape that passed was given a score.
        item.acceptable = candidate.fault == nil && candidate.score != nil
        return item
    }

    /// The log as `tracker` would have written it: the same readings and
    /// candidates, with the choice, its reason, the steadiness terms and the
    /// outline shown as they come out now. Events are kept as recorded.
    public static func run(_ file: LiveOutlineLog.File,
                           tracker: LiveOutlineTracker = LiveOutlineTracker()) -> LiveOutlineLog.File {
        var tracker = tracker
        tracker.reset()
        var out = file
        for index in file.reads.indices {
            var read = file.reads[index]
            guard read.why != "failed" else { continue }
            // What Vision offered; the outlines round two pages are made again by the tracker.
            read.cands.removeAll { $0.r == "union" }
            let choice = tracker.offer(judged: read.cands.map(judged), at: read.t)
            let showing = tracker.showing(at: read.t)
            for made in choice.judged[read.cands.count...] {
                var item = LiveOutlineLog.Candidate(r: "union", q: LiveOutlineLog.flat(made.corners))
                item.of = made.unionOf
                item.area = LiveOutlineLog.round(made.areaSquareMeters, 10000)
                item.shape = LiveOutlineLog.round(made.shape, 100)
                item.score = 0
                read.cands.append(item)
            }
            for at in read.cands.indices where read.cands[at].score != nil {
                read.cands[at].score = LiveOutlineLog.round(choice.scores[at], 100)
                read.cands[at].move = LiveOutlineLog.round(choice.moveFactors[at], 100)
            }
            read.part = showing && tracker.partOfLarger(at: read.t) ? true : nil
            read.extent = showing ? LiveOutlineLog.round(tracker.extentShare(at: read.t), 10000) : nil
            read.pick = choice.chosen
            read.why = LiveOutlineLog.why(choice, showing: showing)
            let shown = showing ? tracker.shown : nil
            read.shown = shown.map(LiveOutlineLog.flat)
            read.edge = shown.map { touchesEdge($0, margin: file.edgeMargin) }
            out.reads[index] = read
        }
        return out
    }

    /// Whether a corner lies within `margin` of the picture's edge.
    public static func touchesEdge(_ corners: [Vec2], margin: Double) -> Bool {
        corners.contains { $0.x < margin || $0.y < margin || $0.x > 1 - margin || $0.y > 1 - margin }
    }

    /// What the scan's rules are told of an outline shown (8 numbers), or of none.
    /// `extent`: how much of the view it spans, where the log says (0.43 on), else the outline's own.
    public static func reading(shown: [Double]?, edgeMargin: Double, part: Bool = false,
                               extent: Double? = nil) -> OutlineReading {
        guard let shown, shown.count == 8 else {
            return OutlineReading(found: false, areaShare: 0, touchesEdge: false)
        }
        let corners = LiveOutlineSummary.points(shown)
        return OutlineReading(found: true, areaShare: Float(abs(LiveOutline.signedArea(corners))),
                              touchesEdge: touchesEdge(corners, margin: edgeMargin),
                              extentShare: Float(extent ?? LiveOutline.extent(corners)),
                              partOfLarger: part)
    }

    public struct Start: Equatable {
        /// When "Start by itself" would have started, seconds from the
        /// recorded scan's start (negative: before it); nil if not within
        /// the rows.
        public var seconds: Double?
        /// The first row fed, seconds from the recorded start.
        public var from: Double
        /// Readings fed with the page check unmet.
        public var pageUnmet: Int
        public var rows: Int
        /// What the wait was for, as the scan records it (`ScanWait`):
        /// seconds unmet by check, and the page check's by reason.
        public var unmetSeconds: [String: Double] = [:]
        public var pageUnmetSeconds: [String: Double] = [:]
        /// The instruction over the readings fed: each change, with its time.
        public var cues: [LiveOutlineLog.Event] = []
    }

    /// The capture's recorded readings before the scan (`scan.trace.idle`) fed
    /// to ScanIdle with "Start by itself" on, the outline of each taken from
    /// `log`: the outline shown after the last reading of the finder that
    /// began at least `answerSeconds` before (the finder's answer comes that
    /// long after its picture; 0.03 s fits the recorded outlines best), none
    /// once that reading is older than `freshSeconds`. Rows from before the
    /// log's first reading, and from while the recorded scan was waiting for
    /// a new page (`armed` 0), are left out; the rules start afresh at the
    /// first row fed, as they do when a new page comes.
    public static func start(idle rows: [[Double?]], log: LiveOutlineLog.File,
                             tuning: ScanRuleTuning = ScanRuleTuning(),
                             answerSeconds: Double = 0.03, freshSeconds: Double = 0.8) -> Start {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        let armedColumn = ScanTrace.columns.firstIndex(of: "armed")
        var first = 0
        if let armedColumn, let lastWaiting = rows.lastIndex(where: { $0.count > armedColumn && $0[armedColumn] == 0 }) {
            first = lastWaiting + 1
        }
        var result = Start(seconds: nil, from: 0, pageUnmet: 0, rows: 0)
        var at = 0
        for row in rows[min(first, rows.count)...] {
            guard let reading = fed(row, log: log, at: &at, answerSeconds: answerSeconds, freshSeconds: freshSeconds) else { continue }
            if result.rows == 0 { result.from = reading.timestamp }
            result.rows += 1
            let out = idle.update(reading, pageSeen: reading.outline?.found == true)
            if !out.screen.met.contains(.page) { result.pageUnmet += 1 }
            if out.screen.cue != result.cues.last?.text {
                result.cues.append(LiveOutlineLog.Event(t: LiveOutlineLog.round(reading.timestamp, 100), kind: "hint", text: out.screen.cue))
            }
            if out.start {
                result.seconds = reading.timestamp
                break
            }
        }
        result.unmetSeconds = idle.wait.unmetSeconds
        result.pageUnmetSeconds = idle.wait.pageUnmetSeconds
        return result
    }

    /// The instruction shown over all the capture's recorded readings before the scan, with the
    /// replayed outline: each change, with its time. `start` leaves out the readings from while
    /// the recorded scan was waiting for a new page; the screen spoke then too, so this feeds
    /// every one, with "Start by itself" off (it does not change what the distance hints say).
    public static func instructions(idle rows: [[Double?]], log: LiveOutlineLog.File,
                                    tuning: ScanRuleTuning = ScanRuleTuning(),
                                    answerSeconds: Double = 0.03, freshSeconds: Double = 0.8) -> [LiveOutlineLog.Event] {
        var idle = ScanIdle(tuning: tuning)
        var cues: [LiveOutlineLog.Event] = []
        var at = 0
        for row in rows {
            guard let reading = fed(row, log: log, at: &at, answerSeconds: answerSeconds, freshSeconds: freshSeconds) else { continue }
            let cue = idle.update(reading, pageSeen: reading.outline?.found == true).screen.cue
            if cue != cues.last?.text {
                cues.append(LiveOutlineLog.Event(t: LiveOutlineLog.round(reading.timestamp, 1000), kind: "hint", text: cue))
            }
        }
        return cues
    }

    /// One recorded reading with the outline of `log` that the screen had then, or nil from
    /// before the log's first reading. `at` is the log's reading in use, moved on as time goes.
    private static func fed(_ row: [Double?], log: LiveOutlineLog.File, at: inout Int,
                            answerSeconds: Double, freshSeconds: Double) -> FrameReading? {
        var reading = ScanTrace.reading(row)
        guard let earliest = log.reads.first?.t, reading.timestamp >= earliest + answerSeconds else { return nil }
        while at + 1 < log.reads.count, log.reads[at + 1].t + answerSeconds <= reading.timestamp { at += 1 }
        let read = log.reads[at]
        reading.resolutionCueSeconds = 0
        if reading.timestamp - read.t > freshSeconds || read.why == "failed" {
            reading.outline = nil
        } else {
            reading.outline = Self.reading(shown: read.shown, edgeMargin: log.edgeMargin, part: read.part == true,
                                           extent: read.extent)
        }
        return reading
    }
}
