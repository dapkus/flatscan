import XCTest
@testable import FlattenKit

/// Replays of real scans through the scan rules (ScanRules.swift).
///
/// Each trace is modelled on one of the dev scans of 15 December (build 73), named
/// by its time. Numbers only: the page's distance, the depth map's plane residual and
/// the phone's motion over the scan (from the capture's depth maps and poses, sampled
/// and joined by straight lines), and each photo's time, sharpness, motion and place.
/// What a capture does not record is filled in from what it does: Vision's outline is
/// taken as found on every frame at the recorded mean area (`outlineSeenShare` 1),
/// its extent from the outline's recorded size in photo pixels; the light as fine
/// (met from the start in every scan); the lens as settled (no `focusWaitSeconds`);
/// a photo as noted by the rules on the frame before its check first shows.
///
/// Each test asserts the recorded cues and ending where the rules have not changed
/// since build 73, and says where they have (PR 66: no "good" while "Move back a
/// little" stands).
final class ScanReplayTests: XCTestCase {
    /// The app's ScanTuning (ScanRuleTuning's defaults are the same numbers).
    let tuning = ScanRuleTuning()

    // MARK: The harness

    enum Outline {
        /// Vision saw the page on every frame.
        case found(area: Float, extent: Float)
        /// On this share of frames, the first of every twenty; looked and saw none on the rest.
        case sometimes(area: Float, extent: Float, seenShare: Double)
        /// Looked on every frame and saw none.
        case none
        /// The whole page, except during these times, when only a part of it (one
        /// page of an open spread).
        case switching(whole: (area: Float, extent: Float), part: (area: Float, extent: Float),
                       partDuring: [(Double, Double)])
    }

    struct Shot {
        var t: Double
        /// The rules hear of the photo after the frame at this time.
        var noteAfter: Double
        var edge: Float?
        var deg: Float
        var mm: Float
        var exposure: Double
        var focal: Float
        /// Where the camera was, mm from the first photo, and which way it looked.
        var atMM: (Float, Float, Float)
        var forward: (Float, Float, Float)
        /// As recorded: the smear, the distance and the checks met when it came.
        var blur: Float
        var meters: Float
        var checks: String
    }

    struct Trace {
        var exposure: Double
        var focal: Float
        var outline: Outline
        var meters: [(Double, Float)]
        var residual: [(Double, Float)]
        var motion: [(Double, Float, Float)]
        var stills: [Shot]
        /// "Move back a little" stood before the scan began (the recorder's latch).
        var nearLatchedAtStart = false
    }

    struct Replay {
        var cues: [ScanCue]
        var decision: ScanDecision
        var endSeconds: Double
        var summary: ScanSummary
        var notes: [ScanRun.StillNoteResult]
        /// On the last frame: whether a photo would have been asked for, had the
        /// scan gone on (photos asked so far, time since the last asked).
        var photoDueAtEnd: Bool
    }

    static func at<T>(_ knots: [(Double, T)], _ t: Double, _ value: (T) -> Float) -> Float {
        guard let first = knots.first else { return 0 }
        if t <= first.0 { return value(first.1) }
        for i in 1..<knots.count where t <= knots[i].0 {
            let (t0, a) = knots[i - 1], (t1, b) = knots[i]
            let u = Float((t - t0) / max(1e-9, t1 - t0))
            return value(a) + (value(b) - value(a)) * u
        }
        return value(knots[knots.count - 1].1)
    }

    /// Feeds the trace at 60 frames a second until the scan ends, or `seconds` (the
    /// last values held past the trace's end), as ARKitRecorder does: the near latch
    /// carried from frame to frame, each photo noted when it arrives, the photo's
    /// width over the video's 4032 / 1920.
    func replay(_ trace: Trace, seconds: Double = 4.0, options: ScanOptions = ScanOptions()) -> Replay {
        let run = ScanRun(options: options, tuning: tuning)
        var latched = trace.nearLatchedAtStart
        var pending = trace.stills.enumerated().map { $0 }
        var notes: [ScanRun.StillNoteResult] = []
        var decision = ScanDecision.goOn
        var t = 0.0
        var frame = 0
        var asked = 0
        var lastAsked = 0.0
        var photoDue = false
        while t <= seconds + 1e-9 {
            t = Double(frame) / 60
            let meters = Self.at(trace.meters, t) { $0 }
            latched = ScanRules.tooNear(meters, latched: latched, tuning: tuning)
            var outline: OutlineReading?
            switch trace.outline {
            case let .found(area, extent):
                outline = OutlineReading(found: true, areaShare: area, touchesEdge: false, extentShare: extent)
            case let .sometimes(area, extent, share):
                let seen = Double(frame % 20) < share * 20
                outline = seen ? OutlineReading(found: true, areaShare: area, touchesEdge: false, extentShare: extent)
                    : OutlineReading(found: false, areaShare: 0, touchesEdge: false)
            case .none:
                outline = OutlineReading(found: false, areaShare: 0, touchesEdge: false)
            case let .switching(whole, part, during):
                let o = during.contains { t >= $0.0 - 1e-6 && t < $0.1 - 1e-6 } ? part : whole
                outline = OutlineReading(found: true, areaShare: o.area, touchesEdge: false, extentShare: o.extent)
            }
            let turning = trace.motion.map { ($0.0, $0.1) }, sliding = trace.motion.map { ($0.0, $0.2) }
            let motion = MotionSample(timestamp: t,
                                      angularDegreesPerSecond: Self.at(turning, t) { $0 },
                                      translationMMPerSecond: Self.at(sliding, t) { $0 })
            let reading = FrameReading(
                timestamp: t, trackingNormal: true, exposure: trace.exposure, focalVideoPixels: trace.focal,
                motion: motion,
                depth: ScanDepthReading(validShare: 1, medianMeters: meters,
                                    planeResidualMM: Self.at(trace.residual, t) { $0 }),
                light: LightReading(meanLuma: 128, blownShare: 0),
                outline: outline, nearLatched: latched)
            let outcome = run.update(reading, position: .zero)
            decision = outcome.decision
            photoDue = run.wantsStill(count: max(1, asked), sinceLast: t - lastAsked)
            while let next = pending.first, next.element.noteAfter <= t + 1e-6 {
                pending.removeFirst()
                let (index, shot) = (next.offset, next.element)
                asked = max(asked, index + 1)
                // The first photo is asked for on the scan's first frame.
                lastAsked = index == 0 ? 0 : shot.t
                let p = SIMD3<Float>(shot.atMM.0, shot.atMM.1, shot.atMM.2) / 1000
                let f = SIMD3<Float>(shot.forward.0, shot.forward.1, shot.forward.2)
                notes.append(run.noteStill(
                    index: index, timestamp: shot.t, position: p, forward: f, exposure: shot.exposure,
                    focalStillPixels: shot.focal, stillWidth: 4032, videoWidth: 1920, stillHeight: 3024,
                    edgeWidth: shot.edge,
                    motion: MotionSample(timestamp: shot.t, angularDegreesPerSecond: shot.deg,
                                         translationMMPerSecond: shot.mm)))
            }
            if decision != .goOn { break }
            frame += 1
        }
        let endedBy: String
        switch decision {
        case .good: endedBy = "good"
        case .timeLimit: endedBy = "timeLimit"
        case .goOn: endedBy = "user"
        }
        let summary = run.summary(endedBy: endedBy)
        return Replay(cues: summary.cues, decision: decision, endSeconds: t, summary: summary, notes: notes,
                      photoDueAtEnd: photoDue)
    }

    /// The cues as recorded: time and text.
    func assertCues(_ replay: Replay, _ expected: [(Double, String)],
                    file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(replay.cues.map(\.text), expected.map(\.1), file: file, line: line)
        for (got, want) in zip(replay.cues, expected) {
            XCTAssertEqual(got.seconds, want.0, accuracy: 0.02, "\(want.1)", file: file, line: line)
        }
    }

    /// Each photo, as the rules noted it, against its record: the smear, the
    /// distance and the checks met by then.
    func assertPhotos(_ replay: Replay, _ trace: Trace, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(replay.notes.count, trace.stills.count, file: file, line: line)
        for (note, shot) in zip(replay.notes, trace.stills) {
            XCTAssertEqual(note.checks.joined(separator: " "), shot.checks, "photo at \(shot.t)", file: file, line: line)
            XCTAssertEqual(Double(note.blurPixels ?? -1), Double(shot.blur), accuracy: 0.05,
                           "photo at \(shot.t)", file: file, line: line)
            XCTAssertEqual(note.distanceMeters ?? -1, Double(shot.meters), accuracy: 0.0015,
                           "photo at \(shot.t)", file: file, line: line)
        }
    }

    func check(_ replay: Replay, _ name: String) -> ScanSummary.Check? {
        replay.summary.checks.first { $0.name == name }
    }

    /// The same trace fed to ScanIdle, "Start by itself" on, as the readings before
    /// a scan: ten a second (every sixth frame, as ARKitRecorder samples), the
    /// near latch carried, the outline given as the page finder's answer. Returns
    /// when it would have started by itself, if within the trace's time.
    func idleStart(_ trace: Trace, seconds: Double = 4.0) -> (start: Double?, wait: ScanWait) {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        var latched = trace.nearLatchedAtStart
        var frame = 0
        while Double(frame) / 60 <= seconds + 1e-9 {
            let t = Double(frame) / 60
            frame += 6
            let meters = Self.at(trace.meters, t) { $0 }
            latched = ScanRules.tooNear(meters, latched: latched, tuning: tuning)
            var outline: OutlineReading
            switch trace.outline {
            case let .found(area, extent):
                outline = OutlineReading(found: true, areaShare: area, touchesEdge: false, extentShare: extent)
            case let .sometimes(area, extent, share):
                // The sampled frames fall on every sixth: seen as the scan saw them.
                let seen = Double((frame - 6) % 20) < share * 20
                outline = seen ? OutlineReading(found: true, areaShare: area, touchesEdge: false, extentShare: extent)
                    : OutlineReading(found: false, areaShare: 0, touchesEdge: false)
            case .none:
                outline = OutlineReading(found: false, areaShare: 0, touchesEdge: false)
            case let .switching(whole, part, during):
                let o = during.contains { t >= $0.0 - 1e-6 && t < $0.1 - 1e-6 } ? part : whole
                outline = OutlineReading(found: true, areaShare: o.area, touchesEdge: false, extentShare: o.extent)
            }
            let reading = FrameReading(
                timestamp: t, trackingNormal: true, exposure: trace.exposure, focalVideoPixels: trace.focal,
                motion: MotionSample(timestamp: t,
                                     angularDegreesPerSecond: Self.at(trace.motion.map { ($0.0, $0.1) }, t) { $0 },
                                     translationMMPerSecond: Self.at(trace.motion.map { ($0.0, $0.2) }, t) { $0 }),
                depth: ScanDepthReading(validShare: 1, medianMeters: meters,
                                        planeResidualMM: Self.at(trace.residual, t) { $0 }),
                light: LightReading(meanLuma: 128, blownShare: 0),
                outline: outline, nearLatched: latched)
            if idle.update(reading, pageSeen: outline.found).start { return (t, idle.wait) }
        }
        return (nil, idle.wait)
    }

    // MARK: Flat pages: "good" at the minimum, with one photo

    /// 094807, 094826, 100250, 100304, 100824: a flat page, held still. "Hold still"
    /// throughout, and "good" at 0.8 s with one photo, as recorded.
    ///
    /// Question (c): this is the rule as written. A flat page (the depth map's
    /// residual under 4 mm) needs no second view; the page, a sharp photo with the
    /// whole page in view, settled depth (30 frames, about 0.48 s) and the light are
    /// all met well before 0.8 s, the shortest a scan may be. Only one photo is taken
    /// because the next one is on a clock (0.8 s after the first was asked for, at
    /// the start, once the page photo is in hand), and the scan ends on that very
    /// frame: the recorder checks the end before it asks for a photo.
    func testFlatPagesEndGoodAtTheMinimumWithOnePhoto() {
        for (name, trace) in [("094807", Self.s094807), ("094826", Self.s094826), ("100250", Self.s100250),
                              ("100304", Self.s100304), ("100824", Self.s100824)] {
            let r = replay(trace)
            XCTAssertEqual(r.decision, .good, name)
            XCTAssertEqual(r.endSeconds, 0.8, accuracy: 0.001, name)
            XCTAssertEqual(r.cues.map(\.text), ["Hold still"], name)
            XCTAssertEqual(r.summary.missing, [], name)
            XCTAssertEqual(r.summary.nonFlat, false, name)
            XCTAssertEqual(check(r, "secondView")?.required, false, name)
            XCTAssertEqual(check(r, "depth")?.firstMetSeconds ?? -1, 0.483, accuracy: 0.02, name)
            XCTAssertTrue(r.photoDueAtEnd, "\(name): the second photo falls due on the frame the scan ends")
            assertPhotos(r, trace)
        }
        // The photo in hand: as recorded (0.333, 0.1, 0.117, 0.133, 0.117 s).
        XCTAssertEqual(replay(Self.s094807).summary.pagePhotoSeconds ?? -1, 0.333, accuracy: 0.02)
        XCTAssertEqual(replay(Self.s094826).summary.pagePhotoSeconds ?? -1, 0.1, accuracy: 0.02)
    }

    // MARK: Bent pages: the second view, until its patience runs out

    /// 100333, 100429, 100942: the depth map's residual 4.4 to 6 mm, so the page
    /// counts as bent and a second view is asked for ("Now move a little to the
    /// side") once the first sharp photo is in. The phone moved 1 to 2 mm, under the
    /// 6 mm a side view needs; at 2 s the second view stops being required and the
    /// scan ends "good" at once, with "Hold still", as recorded.
    func testBentPagesAskForTheSideUntilTwoSeconds() {
        for (name, trace, side) in [("100333", Self.s100333, 0.1), ("100429", Self.s100429, 0.167),
                                    ("100942", Self.s100942, 0.1)] {
            let r = replay(trace)
            assertCues(r, [(0, "Hold still"), (side, "Now move a little to the side"), (2.0, "Hold still")])
            XCTAssertEqual(r.decision, .good, name)
            XCTAssertEqual(r.endSeconds, 2.0, accuracy: 0.001, name)
            XCTAssertEqual(r.summary.nonFlat, true, name)
            XCTAssertEqual(check(r, "secondView")?.met, false, name)
            XCTAssertEqual(check(r, "secondView")?.required, false, name)
            XCTAssertEqual(r.summary.missing, [], name)
            assertPhotos(r, trace)
        }
    }

    /// 100429 was 37 cm away: 7.8 photo pixels to the millimeter, under the 10 fine
    /// print wants, yet no "Move closer". The booklet spanned 82 % of the view one
    /// way, and coming closer would cut it off. Had it spanned less, the first 1.5 s
    /// would have asked to come closer.
    func testWideBookletAt37cmIsNotAskedCloser() {
        var narrower = Self.s100429
        narrower.outline = .found(area: 0.388, extent: 0.7)
        let r = replay(narrower)
        XCTAssertEqual(r.cues.first?.text, "Move closer")
    }

    // MARK: Too near

    /// 095100: the phone came in while the scan ran (25.9 to 23.8 cm). Build 73
    /// showed "Move back a little" from 0.4 s and still ended "good" at 2.0 s with the
    /// first photo, the page photo, in hand. Since PR 66 the near cue holds the scan
    /// open: the same 2 s replay the same cues up to 0.4 s and then keep "Move back a
    /// little"; held there, the scan ends at the time limit with `near` missing.
    func testOnObjectScanThatCameTooNear() {
        let trace = Self.s095100
        let r = replay(trace)
        // As recorded, up to the near cue.
        assertCues(r, [(0, "Too fast — hold still"), (0.017, "Hold still"), (0.05, "Too fast — hold still"),
                       (0.133, "Now move a little to the side"), (0.4, "Move back a little")])
        // Build 73: "Hold still" and "good" at 2.0 s. Now: not good while near.
        XCTAssertEqual(r.decision, .timeLimit)
        XCTAssertEqual(r.endSeconds, 4.0, accuracy: 0.001)
        XCTAssertEqual(r.summary.missing.first, "near")
        XCTAssertEqual(r.summary.nonFlat, true)
        XCTAssertEqual(r.summary.pagePhotoSeconds ?? -1, 0.133, accuracy: 0.02)
        assertPhotos(r, trace)
    }

    /// 100213, question (b): an opened booklet, about 28 cm across, filling 81 % of
    /// the view. "Move back a little" stood for the whole 4 s and the page was never
    /// found. The depth map read 25.0 to 25.3 cm all scan long (24.99 once, at
    /// 1.45 s), and the photos agree (11.6 photo pixels to the millimeter, the
    /// outline 3,278 pixels long: 282 mm at 25 cm). So the phone was at about 25 cm,
    /// not 28 to 38. The scan's first frame already showed the near cue at 25.17 cm,
    /// which is over the 25 cm limit: the cue had been said before the tap, and once
    /// said it clears only beyond 27 cm. The phone never went beyond 26.2 cm, so it
    /// stood to the end, and with it the page check (too near is not "page found").
    ///
    /// Without that latch from before the scan, the same frames end "good" at
    /// 0.8 s: five sharp photos were taken at 25.1 cm.
    func testWideBookletHeldJustInsideTheNearBand() {
        var trace = Self.s100213
        trace.nearLatchedAtStart = true
        let r = replay(trace)
        assertCues(r, [(0, "Move back a little")])
        XCTAssertEqual(r.decision, .timeLimit)
        XCTAssertEqual(r.endSeconds, 4.0, accuracy: 0.001)
        // Build 73 recorded ["page"]; since PR 66 `near` comes first.
        XCTAssertEqual(r.summary.missing, ["near", "page"])
        XCTAssertEqual(check(r, "page")?.met, false)
        XCTAssertNil(r.summary.pagePhotoSeconds)
        XCTAssertEqual(r.summary.pageLostSeconds ?? -1, 4.0, accuracy: 0.02)
        assertPhotos(r, trace)

        trace.nearLatchedAtStart = false
        let unlatched = replay(trace)
        XCTAssertEqual(unlatched.decision, .good)
        XCTAssertEqual(unlatched.endSeconds, 0.8, accuracy: 0.001)
        XCTAssertEqual(unlatched.cues.map(\.text), ["Hold still"])
    }

    /// 100957: a small card at 22.8 to 23.8 cm, inside the near limit all along, and
    /// Vision never outlined it. "Move back a little" for 4 s, as recorded; since
    /// PR 66 the record says `near` as well as `page`.
    func testSmallCardTooNear() {
        let trace = Self.s100957
        let r = replay(trace)
        assertCues(r, [(0, "Move back a little")])
        XCTAssertEqual(r.decision, .timeLimit)
        XCTAssertEqual(r.summary.missing, ["near", "page"])
        XCTAssertEqual(r.summary.outlineSeenShare ?? -1, 0, accuracy: 1e-9)
        assertPhotos(r, trace)
    }

    // MARK: Cues that trade places

    /// 114130 (build 76), question (d): an open cookbook spread at 32 to 34 cm. The
    /// cues went "Move closer", "Now move a little to the side", and back, three
    /// times, then "Hold still" and "good" at 1.72 s.
    ///
    /// The two come from different checks. The side cue: the spread is bent (the
    /// depth map's residual 4.1 to 4.9 mm, over the 4 mm mark) and a sharp photo is
    /// in hand, so a second view is wanted. "Move closer": the page check fails, and
    /// in the scan's cue order the page comes before the side. At 33 cm the photo
    /// has 8.8 pixels to the millimeter (under 10), so any outline spanning under
    /// 80 % of the view asks to come closer for the first 1.5 s; after that, one
    /// under 30 % of the view's area does. The outline the scan ended on was
    /// 2,031 by 1,639 photo pixels: half the view across, 27 % of its area, the size
    /// of one page of the spread, while the scan's mean was 38 %. So Vision's outline
    /// went back and forth between the whole spread and one page, and the page
    /// check with it. Modelled so (the outline per frame is not recorded), the
    /// replay gives the recorded cues to the frame.
    ///
    /// Not changed: the app's screen already keeps any cue up for at least 0.7 s
    /// (AppModel.cueHoldSeconds), so of these six the person saw "Move closer", the
    /// side cue from 0.82 s and "Move closer" from 1.67 s. The flip comes from the
    /// outline, so a steadier outline (keep the larger of the last few, or hold the
    /// page check a moment) would fix the cause where a general hold on the words
    /// would only hide it, and would delay "Too fast" and "Move back a little".
    func testOpenSpreadOutlineSwitchingBetweenOneAndTwoPages() {
        let trace = Self.s114130
        let r = replay(trace)
        assertCues(r, [(0, "Move closer"), (0.5, "Now move a little to the side"), (0.65, "Move closer"),
                       (0.817, "Now move a little to the side"), (1.667, "Move closer"), (1.717, "Hold still")])
        XCTAssertEqual(r.decision, .good)
        XCTAssertEqual(r.endSeconds, 1.717, accuracy: 0.01)
        XCTAssertEqual(r.summary.pagePhotoSeconds ?? -1, 0.883, accuracy: 0.02)
        XCTAssertEqual(check(r, "page")?.firstMetSeconds ?? -1, 0.5, accuracy: 0.02)
        XCTAssertEqual(check(r, "secondView")?.firstMetSeconds ?? -1, 1.717, accuracy: 0.02)
        assertPhotos(r, trace)

        // With the whole spread outlined throughout, the side cue alone, no flips.
        var steady = trace
        steady.outline = .found(area: 0.45, extent: 0.85)
        let s = replay(steady)
        XCTAssertEqual(s.cues.map(\.text), ["Hold still", "Now move a little to the side", "Hold still"])
    }

    // MARK: Before a scan: "Start by itself" on the same traces

    /// Each scan's own readings fed to ScanIdle as if they came before it ("Start
    /// by itself" on): when it would have started. The same as before version
    /// 0.9's changes, scan for scan (measured on main before them): a page held
    /// still starts at 0.6 s; 100333 (outline seen on 65 % of frames) at 0.7 s;
    /// 114130 (the outline flipping between the spread and one page, the phone
    /// coming closer) at 1.1 s; 095100 (coming in, 2 to 6 px of smear, then too
    /// near) and 100957 (too near, no outline) never.
    func testIdleStartsOnTheReplayedScans() {
        let expected: [(String, Trace, Double?)] = [
            ("094807", Self.s094807, 0.6), ("094826", Self.s094826, 0.6), ("095100", Self.s095100, nil),
            ("100213", Self.s100213, 0.6), ("100250", Self.s100250, 0.6), ("100304", Self.s100304, 0.6),
            ("100333", Self.s100333, 0.7), ("100429", Self.s100429, 0.6), ("100824", Self.s100824, 0.6),
            ("100942", Self.s100942, 0.6), ("100957", Self.s100957, nil), ("114130", Self.s114130, 1.1),
        ]
        for (name, trace, start) in expected {
            let got = idleStart(trace).start
            if let start {
                XCTAssertEqual(got ?? -1, start, accuracy: 1e-6, name)
            } else {
                XCTAssertNil(got, name)
            }
        }
    }

    /// Recorded rows of `scan.trace.idle` fed back to ScanIdle as the recorder fed
    /// them (the reading arrives with no "Move closer" time; ScanIdle sets it).
    func replayIdle(_ rows: [[Double?]], tuning: ScanRuleTuning? = nil,
                    edit: (Int, inout FrameReading) -> Void = { _, _ in })
        -> (idle: ScanIdle, start: Double?, cues: [(Double, String)], screens: [(FrameReading, ScanScreen)]) {
        var idle = ScanIdle(tuning: tuning ?? self.tuning)
        idle.setAutoStart(true)
        var cues: [(Double, String)] = []
        var screens: [(FrameReading, ScanScreen)] = []
        for (i, row) in rows.enumerated() {
            var r = ScanTrace.reading(row)
            r.resolutionCueSeconds = 0
            edit(i, &r)
            let out = idle.update(r, pageSeen: r.outline?.found == true)
            screens.append((r, out.screen))
            if let cue = out.screen.cue, cues.last?.1 != cue { cues.append((r.timestamp, cue)) }
            if out.start { return (idle, r.timestamp, cues, screens) }
        }
        return (idle, nil, cues, screens)
    }

    /// 154222 (version 0.6): a curled paperback spread lying on another book.
    /// It started by itself, but 23.7 s after the page was first outlined, with
    /// 55 breaks; its log: page and depth unmet 17.4 s each, steady 14.2,
    /// outline 5.8, armed 5.0, approaching 4.3. `scan.trace` kept only the last
    /// three seconds of that wait (the 30 rows below); they replay to the
    /// recorded start, on the last row.
    ///
    /// What held it in those three seconds: not flatness. The depth map read
    /// 6.0 to 7.3 mm from one plane (bent, over the 4 mm line, under the 12 mm
    /// sheet line), but with Vision's outline found that number is not part of
    /// the page check at all, and depth was valid on 98 to 99.6 % of the map
    /// with normal tracking. The page check failed on "Move closer" for fine
    /// print: at 29.1 to 29.7 cm this spread had 9.82 to 10.07 photo pixels to
    /// the millimeter against the 10 asked, and it spanned 79.3 to 80.0 % of
    /// the view against the 80 % beyond which the cue is not said. Both hover
    /// at their limits, so the cue came and went: before version 0.10 each
    /// reading that cleared it started its patience (4 s) over, so it never
    /// gave way. Depth was unmet exactly as long as the page because the depth
    /// check was counted only on readings with the page check met. Steady was
    /// unmet only while the phone moved (4.1 to 4.5 px of smear, 3 rows, as the
    /// person came 2 cm closer, as asked): steadiness is judged reading by
    /// reading from the phone's motion, and nothing about the page resets it.
    /// The other 20 s of the wait are not in the trace; from version 0.10 the
    /// trace keeps the whole wait.
    func testCurledSpreadOnABook154222() {
        // Row -2.65 s: the trace rounded its extent to 0.800; the recorded cue
        // ("Move closer" from that row) and coarseSeconds show it was under 0.80.
        let r = replayIdle(Self.w154222) { i, reading in if i == 3 { reading.outline?.extentShare = 0.7995 } }
        XCTAssertEqual(r.start ?? 0, -0.0500, accuracy: 1e-6, "as recorded: the last row before the scan")
        XCTAssertEqual(r.idle.wait.started, "auto")
        XCTAssertEqual(r.cues.map(\.1), ["Hold still to scan", "Move closer", "Hold still", "Hold still to scan"])
        for (reading, screen) in r.screens {
            let t = reading.timestamp
            let residual = reading.depth?.planeResidualMM ?? 0
            XCTAssertTrue(residual > 5.9 && residual < 7.4, "\(t): bent, and no part of the start")
            XCTAssertTrue(screen.met.contains(.depth), "\(t): depth valid and tracking normal throughout")
            if !screen.met.contains(.page) {
                // The page check is unmet only on "Move closer" for the pixels.
                // Once said, the cue clears 5 % over the 10 px/mm limit and at a
                // span of 82 %, not at the limits: the readings here are the
                // replay's own, without the time the cue has stood, so the
                // reason is read from the wait's record below, not from them.
                XCTAssertEqual(screen.cue, "Move closer", "\(t)")
                let density = ScanRules.pixelsPerMM(reading) ?? 0
                XCTAssertTrue(density > 9.8 && density < 10.5, "\(t): \(density) px/mm, under the clearing limit")
                XCTAssertTrue((reading.outline?.extentShare ?? 0) >= 0.793, "\(t): at the 80 % limit")
            }
            if !screen.met.contains(.steady) {
                XCTAssertTrue(t > -1.0 && t < -0.7, "\(t): unsteady only while coming closer")
            }
        }
        let wait = r.idle.wait
        XCTAssertNil(wait.unmetSeconds["depth"], "depth no longer follows the page check")
        // 2.0 s: from the cue's first saying at -2.65 s to -0.75 s, when the
        // person, come closer as asked, had 10.3 px/mm on a span of 81.6 %.
        // (It was 1.7 s while a span reading 80.0 % cleared the cue.)
        XCTAssertEqual(wait.unmetSeconds["page"] ?? 0, 2.0, accuracy: 0.01)
        XCTAssertEqual(wait.pageUnmetSeconds, ["pixels": wait.unmetSeconds["page"] ?? 0])
        XCTAssertEqual(wait.unmetSeconds["steady"] ?? 0, 0.3, accuracy: 0.01)
    }

    /// 154222's readings held at the limit, the way the log says the wait went
    /// (page unmet and the phone moving off and on): the still rows (29.1 to
    /// 29.7 cm, 0.7 to 2.5 px of smear) over and over, and every 2.5 s a moment
    /// of the phone moving (the 35 mm/s of its row at -0.95 s). Before version
    /// 0.9 this never started: each pass of the rows cleared "Move closer" for
    /// three readings, starting its 4 s patience over, and each move started the
    /// 3 s still-with-a-page clock over (checked on main: no start in 30 s). Now
    /// the cue's patience runs 2.5 s from its first saying through such breaks,
    /// and the start comes 0.6 s later: 3.4 s after the page was outlined.
    func testHeldAtTheFinePrintLimitStartsWithinSeconds() {
        var still = Array(Self.w154222.prefix(20))
        still[3][5] = 0.7995 // as in the test above
        let moving = Self.w154222[20]
        var rows: [[Double?]] = []
        for i in 0..<300 {
            var row = i % 25 == 24 ? moving : still[i % still.count]
            row[0] = Double(i) * 0.1
            rows.append(row)
        }
        let r = replayIdle(rows)
        // The cue is first said at 0.3 s (row 3, its span set under 80 % as
        // above), stands its 2.5 s to 2.8 s, and the start comes 0.6 s later.
        XCTAssertEqual(r.start ?? -1, 3.4, accuracy: 1e-6)
        XCTAssertEqual(r.cues.map(\.1), ["Hold still to scan", "Move closer", "Hold still to scan"],
                       "says what it waits for: closer, then held still")
        XCTAssertEqual(r.idle.wait.pageUnmetSeconds.keys.sorted(), ["pixels"])
        // Moved off the page for good (no outline 1 s), a page comes back: its
        // "Move closer" is said again, for its own 2.5 s.
        let again = replayIdle(rows) { i, reading in
            if i >= 20 && i < 33 { reading.outline = OutlineReading(found: false, areaShare: 0, touchesEdge: false) }
        }
        // With no outline and the table's depth still flat and valid, the
        // rule says "Show the whole page" ("Point at the page" is for no depth).
        XCTAssertEqual(again.cues.map(\.1), ["Hold still to scan", "Move closer", "Show the whole page", "Move closer",
                                             "Hold still to scan"])
        XCTAssertGreaterThan(again.start ?? 0, 3.3 + 2.5)
    }

    // MARK: The traces

    /// 094807: 48 frames.
    static let s094807 = Trace(
        exposure: 0.008333, focal: 1391.3,
        outline: .found(area: 0.249, extent: 0.64),
        meters: [(0.000, 0.2786), (0.017, 0.2788), (0.033, 0.2793), (0.050, 0.2788), (0.100, 0.2788), (0.217, 0.2796), (0.317, 0.2798), (0.417, 0.2798), (0.517, 0.2802), (0.617, 0.2798), (0.717, 0.2801), (0.800, 0.2791)],
        residual: [(0.000, 0.8), (0.017, 0.8), (0.033, 0.8), (0.050, 0.7), (0.100, 0.8), (0.217, 0.8), (0.317, 0.8), (0.417, 0.7), (0.517, 0.8), (0.617, 0.7), (0.717, 0.7), (0.800, 0.7)],
        motion: [(0.000, 2.5, 8.4), (0.017, 3.5, 7.7), (0.033, 3.9, 7.6), (0.050, 3.9, 7.9), (0.100, 2.2, 6.8), (0.217, 2.3, 8.1), (0.317, 1.6, 7.7), (0.417, 0.9, 4.6), (0.517, 1.7, 3.3), (0.617, 1.1, 3.3), (0.717, 1.6, 5.4), (0.800, 1.4, 7.8)],
        stills: [
            Shot(t: 0.283, noteAfter: 0.317, edge: 2.12, deg: 2.50, mm: 8.39, exposure: 0.008333, focal: 2920.5,
                 atMM: (0.0, 0.0, 0.0), forward: (0.046, 0.996, -0.070), blur: 1.79, meters: 0.2798, checks: "page light")])

    /// 094826: 49 frames.
    static let s094826 = Trace(
        exposure: 0.008333, focal: 1390.7,
        outline: .found(area: 0.251, extent: 0.65),
        meters: [(0.000, 0.2776), (0.017, 0.2776), (0.033, 0.2773), (0.050, 0.2771), (0.100, 0.2761), (0.200, 0.2759), (0.300, 0.2757), (0.400, 0.2759), (0.500, 0.2752), (0.600, 0.2759), (0.700, 0.2759), (0.800, 0.2759)],
        residual: [(0.000, 0.9), (0.017, 0.9), (0.033, 1.2), (0.050, 1.2), (0.100, 1.3), (0.200, 1.3), (0.300, 1.3), (0.400, 1.3), (0.500, 1.2), (0.600, 1.1), (0.700, 0.7), (0.800, 0.9)],
        motion: [(0.000, 4.9, 13.7), (0.017, 2.5, 7.8), (0.033, 1.9, 8.4), (0.050, 2.7, 9.3), (0.100, 3.1, 13.0), (0.200, 4.4, 7.1), (0.300, 2.6, 6.6), (0.400, 1.4, 2.6), (0.500, 1.6, 6.6), (0.600, 2.4, 6.9), (0.700, 3.0, 9.4), (0.800, 2.9, 2.6)],
        stills: [
            Shot(t: 0.033, noteAfter: 0.083, edge: 1.79, deg: 4.90, mm: 13.73, exposure: 0.008333, focal: 2920.4,
                 atMM: (0.0, 0.0, 0.0), forward: (0.069, 0.997, -0.028), blur: 3.29, meters: 0.2764, checks: "page light")])

    /// 095100: 121 frames.
    static let s095100 = Trace(
        exposure: 0.008333, focal: 1398.9,
        outline: .found(area: 0.382, extent: 0.79),
        meters: [(0.000, 0.2595), (0.017, 0.2593), (0.033, 0.2581), (0.050, 0.2581), (0.100, 0.2576), (0.200, 0.2546), (0.300, 0.2527), (0.400, 0.2499), (0.500, 0.2477), (0.600, 0.2456), (0.700, 0.2444), (0.800, 0.2420), (0.900, 0.2427), (1.000, 0.2414), (1.100, 0.2396), (1.200, 0.2395), (1.300, 0.2381), (1.400, 0.2376), (1.500, 0.2377), (1.600, 0.2381), (1.700, 0.2399), (1.800, 0.2427), (1.900, 0.2450), (2.000, 0.2500)],
        residual: [(0.000, 44.6), (0.017, 99.0), (0.033, 99.0), (0.050, 44.2), (0.100, 99.0), (0.200, 99.0), (0.300, 99.0), (0.400, 99.0), (0.500, 37.4), (0.600, 29.1), (0.700, 26.4), (0.800, 22.7), (0.900, 21.6), (1.000, 23.4), (1.100, 23.0), (1.200, 24.1), (1.300, 23.9), (1.400, 24.9), (1.500, 26.7), (1.600, 23.8), (1.700, 23.8), (1.800, 28.1), (1.900, 31.0), (2.000, 33.1)],
        motion: [(0.000, 5.9, 28.3), (0.017, 1.9, 27.1), (0.033, 3.0, 27.7), (0.050, 4.3, 28.1), (0.100, 5.0, 29.6), (0.200, 2.2, 26.6), (0.300, 1.9, 20.4), (0.400, 2.6, 22.2), (0.500, 4.6, 26.9), (0.600, 4.8, 29.2), (0.700, 1.2, 19.5), (0.800, 4.5, 16.1), (0.900, 2.6, 11.1), (1.000, 2.8, 15.9), (1.100, 1.2, 10.6), (1.200, 2.5, 12.2), (1.300, 2.7, 12.4), (1.400, 1.5, 9.2), (1.500, 1.6, 6.8), (1.600, 2.8, 7.0), (1.700, 2.7, 12.9), (1.800, 3.5, 16.1), (1.900, 4.0, 30.3), (2.000, 2.6, 40.8)],
        stills: [
            Shot(t: 0.000, noteAfter: 0.117, edge: 2.09, deg: 5.90, mm: 28.35, exposure: 0.008333, focal: 2937.7,
                 atMM: (0.0, 0.0, 0.0), forward: (0.183, 0.454, 0.872), blur: 5.22, meters: 0.2571, checks: "page light"),
            Shot(t: 1.067, noteAfter: 1.117, edge: 2.25, deg: 4.47, mm: 14.14, exposure: 0.008333, focal: 2950.1,
                 atMM: (-1.5, -9.3, -13.2), forward: (0.183, 0.465, 0.866), blur: 3.37, meters: 0.2393, checks: "page steady depth light"),
            Shot(t: 1.600, noteAfter: 1.650, edge: 2.20, deg: 5.16, mm: 16.63, exposure: 0.008333, focal: 2952.4,
                 atMM: (-3.8, -9.4, -14.2), forward: (0.182, 0.465, 0.866), blur: 3.92, meters: 0.2401, checks: "page steady depth light")])

    /// 100213: 241 frames.
    static let s100213 = Trace(
        exposure: 0.009009, focal: 1395.6,
        outline: .found(area: 0.587, extent: 0.81),
        meters: [(0.000, 0.2517), (0.017, 0.2517), (0.033, 0.2515), (0.050, 0.2517), (0.200, 0.2522), (0.400, 0.2522), (0.600, 0.2517), (0.800, 0.2512), (1.000, 0.2510), (1.200, 0.2507), (1.400, 0.2500), (1.600, 0.2502), (1.800, 0.2512), (2.000, 0.2512), (2.200, 0.2520), (2.400, 0.2515), (2.600, 0.2515), (2.800, 0.2522), (3.000, 0.2520), (3.200, 0.2520), (3.400, 0.2522), (3.600, 0.2527), (3.800, 0.2571), (4.000, 0.2622)],
        residual: [(0.000, 0.9), (0.017, 0.9), (0.033, 0.9), (0.050, 0.9), (0.200, 0.9), (0.400, 0.9), (0.600, 0.9), (0.800, 0.9), (1.000, 0.9), (1.200, 0.8), (1.400, 0.9), (1.600, 0.9), (1.800, 0.8), (2.000, 0.9), (2.200, 0.8), (2.400, 0.8), (2.600, 0.9), (2.800, 0.8), (3.000, 0.8), (3.200, 0.8), (3.400, 0.7), (3.600, 0.7), (3.800, 0.9), (4.000, 0.8)],
        motion: [(0.000, 1.5, 8.9), (0.017, 0.4, 0.9), (0.033, 0.7, 1.3), (0.050, 0.9, 3.8), (0.200, 1.0, 5.5), (0.400, 1.3, 3.5), (0.600, 0.5, 1.4), (0.800, 2.2, 9.5), (1.000, 0.9, 2.6), (1.200, 0.9, 2.7), (1.400, 1.4, 5.8), (1.600, 0.7, 1.2), (1.800, 1.0, 3.4), (2.000, 0.8, 2.3), (2.200, 1.2, 3.8), (2.400, 0.9, 5.7), (2.600, 0.7, 2.6), (2.800, 0.4, 1.8), (3.000, 0.5, 2.0), (3.200, 0.9, 3.1), (3.400, 0.9, 4.6), (3.600, 1.1, 6.8), (3.800, 4.2, 31.2), (4.000, 3.0, 23.4)],
        stills: [
            Shot(t: 0.017, noteAfter: 0.083, edge: 1.75, deg: 1.49, mm: 8.87, exposure: 0.009009, focal: 2930.8,
                 atMM: (0.0, 0.0, 0.0), forward: (-0.024, 0.993, 0.120), blur: 1.62, meters: 0.2517, checks: "light"),
            Shot(t: 0.350, noteAfter: 0.400, edge: 1.72, deg: 0.94, mm: 8.41, exposure: 0.009009, focal: 2930.8,
                 atMM: (-0.3, 0.4, -0.2), forward: (-0.024, 0.992, 0.120), blur: 1.32, meters: 0.2517, checks: "steady light"),
            Shot(t: 0.617, noteAfter: 0.667, edge: 1.71, deg: 0.72, mm: 3.68, exposure: 0.009009, focal: 2930.8,
                 atMM: (-0.4, 0.4, -0.5), forward: (-0.024, 0.992, 0.121), blur: 0.72, meters: 0.2517, checks: "steady depth light"),
            Shot(t: 0.950, noteAfter: 1.000, edge: 1.71, deg: 1.45, mm: 4.66, exposure: 0.009009, focal: 2930.8,
                 atMM: (-0.1, -0.2, -0.4), forward: (-0.022, 0.992, 0.122), blur: 1.16, meters: 0.2512, checks: "steady depth light"),
            Shot(t: 1.217, noteAfter: 1.267, edge: 1.72, deg: 1.54, mm: 6.67, exposure: 0.009009, focal: 2930.9,
                 atMM: (0.3, -0.9, -0.4), forward: (-0.019, 0.993, 0.121), blur: 1.41, meters: 0.2507, checks: "steady depth light")])

    /// 100250: 49 frames.
    static let s100250 = Trace(
        exposure: 0.009009, focal: 1391.2,
        outline: .found(area: 0.520, extent: 0.79),
        meters: [(0.000, 0.2663), (0.017, 0.2663), (0.033, 0.2663), (0.050, 0.2666), (0.100, 0.2673), (0.200, 0.2671), (0.300, 0.2673), (0.400, 0.2671), (0.500, 0.2673), (0.600, 0.2676), (0.700, 0.2676), (0.800, 0.2673)],
        residual: [(0.000, 0.8), (0.017, 0.9), (0.033, 0.9), (0.050, 0.9), (0.100, 0.8), (0.200, 0.7), (0.300, 0.7), (0.400, 0.8), (0.500, 0.8), (0.600, 0.7), (0.700, 0.8), (0.800, 0.8)],
        motion: [(0.000, 4.7, 13.5), (0.017, 2.8, 7.5), (0.033, 2.4, 10.5), (0.050, 2.3, 11.2), (0.100, 2.2, 10.8), (0.200, 1.8, 3.3), (0.300, 0.9, 1.8), (0.400, 1.2, 4.2), (0.500, 0.9, 3.5), (0.600, 0.5, 2.6), (0.700, 1.4, 1.9), (0.800, 0.9, 1.6)],
        stills: [
            Shot(t: 0.017, noteAfter: 0.100, edge: 1.56, deg: 4.66, mm: 13.53, exposure: 0.009009, focal: 2922.8,
                 atMM: (0.0, 0.0, 0.0), forward: (-0.039, 0.992, 0.118), blur: 3.47, meters: 0.2673, checks: "page light")])

    /// 100304: 49 frames.
    static let s100304 = Trace(
        exposure: 0.009009, focal: 1389.6,
        outline: .found(area: 0.461, extent: 0.74),
        meters: [(0.000, 0.2744), (0.017, 0.2744), (0.033, 0.2742), (0.050, 0.2747), (0.100, 0.2747), (0.200, 0.2749), (0.300, 0.2742), (0.400, 0.2747), (0.500, 0.2740), (0.600, 0.2737), (0.700, 0.2740), (0.800, 0.2740)],
        residual: [(0.000, 2.2), (0.017, 2.2), (0.033, 2.3), (0.050, 2.2), (0.100, 2.3), (0.200, 2.3), (0.300, 2.3), (0.400, 2.4), (0.500, 2.2), (0.600, 2.1), (0.700, 2.1), (0.800, 2.2)],
        motion: [(0.000, 2.4, 8.8), (0.017, 2.2, 8.8), (0.033, 1.9, 8.0), (0.050, 1.8, 7.9), (0.100, 1.2, 8.6), (0.200, 1.8, 8.6), (0.300, 1.6, 2.2), (0.400, 2.1, 3.5), (0.500, 2.0, 7.6), (0.600, 1.6, 8.4), (0.700, 1.0, 3.8), (0.800, 1.9, 5.1)],
        stills: [
            Shot(t: 0.017, noteAfter: 0.117, edge: 1.70, deg: 2.37, mm: 8.80, exposure: 0.009009, focal: 2918.3,
                 atMM: (0.0, 0.0, 0.0), forward: (-0.094, 0.991, 0.093), blur: 1.93, meters: 0.2744, checks: "page light")])

    /// 100333: 121 frames.
    static let s100333 = Trace(
        exposure: 0.009009, focal: 1390.1,
        outline: .sometimes(area: 0.340, extent: 0.72, seenShare: 0.645),
        meters: [(0.000, 0.2796), (0.017, 0.2796), (0.033, 0.2796), (0.050, 0.2801), (0.100, 0.2805), (0.200, 0.2801), (0.300, 0.2810), (0.400, 0.2810), (0.500, 0.2807), (0.600, 0.2807), (0.700, 0.2802), (0.800, 0.2807), (0.900, 0.2810), (1.000, 0.2810), (1.100, 0.2810), (1.200, 0.2802), (1.300, 0.2802), (1.400, 0.2815), (1.500, 0.2805), (1.600, 0.2802), (1.700, 0.2796), (1.800, 0.2805), (1.900, 0.2805), (2.000, 0.2805)],
        residual: [(0.000, 4.4), (0.017, 4.5), (0.033, 4.4), (0.050, 4.4), (0.100, 4.4), (0.200, 4.4), (0.300, 4.3), (0.400, 4.6), (0.500, 4.5), (0.600, 4.4), (0.700, 4.6), (0.800, 4.4), (0.900, 4.4), (1.000, 4.5), (1.100, 4.5), (1.200, 4.4), (1.300, 4.5), (1.400, 4.4), (1.500, 4.4), (1.600, 4.6), (1.700, 4.4), (1.800, 4.3), (1.900, 4.4), (2.000, 4.6)],
        motion: [(0.000, 2.1, 11.8), (0.017, 2.1, 11.5), (0.033, 2.0, 11.7), (0.050, 1.8, 10.6), (0.100, 1.8, 7.3), (0.200, 1.2, 5.6), (0.300, 2.1, 7.6), (0.400, 1.1, 6.6), (0.500, 0.9, 4.3), (0.600, 1.3, 4.8), (0.700, 1.3, 4.5), (0.800, 0.4, 1.3), (0.900, 0.4, 2.3), (1.000, 0.8, 3.3), (1.100, 1.0, 2.6), (1.200, 1.3, 3.4), (1.300, 1.1, 4.0), (1.400, 0.9, 4.4), (1.500, 1.5, 4.3), (1.600, 0.8, 3.6), (1.700, 1.0, 2.4), (1.800, 1.0, 1.8), (1.900, 1.1, 2.2), (2.000, 1.1, 4.1)],
        stills: [
            Shot(t: 0.000, noteAfter: 0.083, edge: 1.69, deg: 2.11, mm: 11.79, exposure: 0.009009, focal: 2919.4,
                 atMM: (0.0, 0.0, 0.0), forward: (-0.035, 0.995, 0.090), blur: 2.07, meters: 0.2803, checks: "page light"),
            Shot(t: 0.800, noteAfter: 0.850, edge: 1.63, deg: 0.76, mm: 1.81, exposure: 0.009009, focal: 2919.4,
                 atMM: (-0.8, 1.3, -0.9), forward: (-0.039, 0.995, 0.092), blur: 0.52, meters: 0.2820, checks: "page steady depth light"),
            Shot(t: 1.600, noteAfter: 1.650, edge: 1.67, deg: 1.05, mm: 4.30, exposure: 0.009009, focal: 2920.5,
                 atMM: (-0.9, 1.0, -1.6), forward: (-0.038, 0.995, 0.091), blur: 0.89, meters: 0.2800, checks: "page steady depth light")])

    /// 100429: 121 frames.
    static let s100429 = Trace(
        exposure: 0.009009, focal: 1377.8,
        outline: .found(area: 0.388, extent: 0.82),
        meters: [(0.000, 0.3725), (0.017, 0.3725), (0.033, 0.3725), (0.050, 0.3725), (0.100, 0.3728), (0.200, 0.3725), (0.300, 0.3730), (0.400, 0.3738), (0.500, 0.3733), (0.600, 0.3735), (0.700, 0.3730), (0.800, 0.3730), (0.900, 0.3730), (1.000, 0.3728), (1.100, 0.3728), (1.200, 0.3728), (1.300, 0.3720), (1.400, 0.3723), (1.500, 0.3720), (1.600, 0.3720), (1.700, 0.3720), (1.800, 0.3720), (1.900, 0.3719), (2.000, 0.3716)],
        residual: [(0.000, 4.5), (0.017, 4.5), (0.033, 4.5), (0.050, 4.5), (0.100, 4.5), (0.200, 4.4), (0.300, 4.3), (0.400, 4.4), (0.500, 4.4), (0.600, 4.4), (0.700, 4.4), (0.800, 4.4), (0.900, 4.3), (1.000, 4.3), (1.100, 4.4), (1.200, 4.2), (1.300, 4.2), (1.400, 4.3), (1.500, 4.3), (1.600, 4.4), (1.700, 4.4), (1.800, 4.4), (1.900, 4.4), (2.000, 4.3)],
        motion: [(0.000, 1.3, 3.9), (0.017, 0.6, 1.7), (0.033, 0.8, 1.6), (0.050, 0.8, 2.0), (0.100, 1.2, 3.5), (0.200, 1.4, 3.3), (0.300, 1.3, 5.1), (0.400, 1.0, 3.9), (0.500, 0.7, 2.6), (0.600, 1.0, 3.3), (0.700, 0.5, 1.4), (0.800, 1.7, 3.2), (0.900, 0.7, 2.5), (1.000, 0.5, 2.2), (1.100, 0.6, 1.1), (1.200, 0.9, 2.1), (1.300, 1.0, 2.4), (1.400, 0.9, 1.9), (1.500, 1.0, 1.4), (1.600, 0.4, 1.0), (1.700, 1.0, 2.1), (1.800, 1.3, 1.9), (1.900, 1.0, 1.9), (2.000, 0.9, 1.0)],
        stills: [
            Shot(t: 0.067, noteAfter: 0.150, edge: 1.11, deg: 1.34, mm: 3.86, exposure: 0.009009, focal: 2892.2,
                 atMM: (0.0, 0.0, 0.0), forward: (-0.074, 0.993, 0.096), blur: 0.88, meters: 0.3728, checks: "page light"),
            Shot(t: 0.800, noteAfter: 0.850, edge: 1.08, deg: 2.60, mm: 4.93, exposure: 0.009009, focal: 2892.2,
                 atMM: (0.2, -0.2, -0.1), forward: (-0.073, 0.993, 0.098), blur: 1.53, meters: 0.3728, checks: "page steady depth light"),
            Shot(t: 1.600, noteAfter: 1.650, edge: 1.09, deg: 0.86, mm: 2.18, exposure: 0.009009, focal: 2892.1,
                 atMM: (0.6, -0.6, -0.1), forward: (-0.073, 0.993, 0.096), blur: 0.54, meters: 0.3723, checks: "page steady depth light")])

    /// 100824: 49 frames.
    static let s100824 = Trace(
        exposure: 0.009009, focal: 1400.0,
        outline: .found(area: 0.078, extent: 0.43),
        meters: [(0.000, 0.2735), (0.017, 0.2730), (0.033, 0.2730), (0.050, 0.2730), (0.100, 0.2727), (0.200, 0.2725), (0.300, 0.2730), (0.400, 0.2725), (0.500, 0.2727), (0.600, 0.2730), (0.700, 0.2727), (0.800, 0.2732)],
        residual: [(0.000, 2.0), (0.017, 2.2), (0.033, 2.2), (0.050, 2.2), (0.100, 2.1), (0.200, 2.1), (0.300, 2.1), (0.400, 2.2), (0.500, 2.2), (0.600, 2.1), (0.700, 2.2), (0.800, 2.1)],
        motion: [(0.000, 2.2, 7.5), (0.017, 1.5, 3.8), (0.033, 1.3, 4.0), (0.050, 1.2, 4.8), (0.100, 2.1, 7.3), (0.200, 1.5, 6.3), (0.300, 1.6, 4.4), (0.400, 1.6, 4.8), (0.500, 1.1, 4.8), (0.600, 1.3, 3.7), (0.700, 1.8, 4.0), (0.800, 1.4, 8.5)],
        stills: [
            Shot(t: 0.050, noteAfter: 0.100, edge: 1.33, deg: 2.20, mm: 7.53, exposure: 0.009009, focal: 2939.9,
                 atMM: (0.0, 0.0, 0.0), forward: (0.091, 0.987, 0.134), blur: 1.75, meters: 0.2727, checks: "page light")])

    /// 100942: 121 frames.
    static let s100942 = Trace(
        exposure: 0.008333, focal: 1396.6,
        outline: .found(area: 0.105, extent: 0.59),
        meters: [(0.000, 0.2749), (0.017, 0.2749), (0.033, 0.2749), (0.050, 0.2747), (0.100, 0.2744), (0.200, 0.2732), (0.300, 0.2737), (0.400, 0.2740), (0.500, 0.2735), (0.600, 0.2737), (0.700, 0.2747), (0.800, 0.2737), (0.900, 0.2744), (1.000, 0.2740), (1.100, 0.2744), (1.200, 0.2749), (1.300, 0.2744), (1.400, 0.2749), (1.500, 0.2747), (1.600, 0.2749), (1.700, 0.2742), (1.800, 0.2749), (1.900, 0.2747), (2.000, 0.2752)],
        residual: [(0.000, 6.1), (0.017, 6.1), (0.033, 6.1), (0.050, 6.0), (0.100, 5.9), (0.200, 6.3), (0.300, 6.3), (0.400, 6.0), (0.500, 6.1), (0.600, 6.0), (0.700, 6.1), (0.800, 6.0), (0.900, 6.1), (1.000, 6.0), (1.100, 6.0), (1.200, 5.9), (1.300, 6.0), (1.400, 6.1), (1.500, 5.9), (1.600, 6.1), (1.700, 6.0), (1.800, 6.0), (1.900, 6.1), (2.000, 6.0)],
        motion: [(0.000, 3.5, 16.4), (0.017, 2.0, 6.0), (0.033, 1.4, 5.5), (0.050, 1.1, 5.6), (0.100, 1.8, 7.8), (0.200, 2.1, 10.6), (0.300, 2.2, 8.5), (0.400, 1.7, 5.8), (0.500, 1.5, 6.4), (0.600, 1.9, 8.4), (0.700, 1.6, 3.8), (0.800, 1.7, 6.4), (0.900, 1.9, 4.6), (1.000, 1.5, 3.2), (1.100, 1.0, 1.7), (1.200, 1.4, 3.2), (1.300, 1.1, 1.2), (1.400, 1.2, 4.5), (1.500, 0.8, 3.3), (1.600, 1.4, 3.3), (1.700, 1.0, 3.3), (1.800, 1.4, 4.3), (1.900, 1.1, 4.8), (2.000, 1.3, 2.1)],
        stills: [
            Shot(t: 0.000, noteAfter: 0.083, edge: 0.87, deg: 3.48, mm: 16.41, exposure: 0.008333, focal: 2933.0,
                 atMM: (0.0, 0.0, 0.0), forward: (-0.046, 0.993, 0.111), blur: 2.95, meters: 0.2744, checks: "page light"),
            Shot(t: 0.800, noteAfter: 0.850, edge: 0.84, deg: 2.19, mm: 7.07, exposure: 0.008333, focal: 2932.9,
                 atMM: (0.4, -0.9, -0.3), forward: (-0.046, 0.993, 0.109), blur: 1.57, meters: 0.2744, checks: "page steady depth light"),
            Shot(t: 1.600, noteAfter: 1.650, edge: 0.86, deg: 2.42, mm: 5.71, exposure: 0.008333, focal: 2933.0,
                 atMM: (0.4, -0.2, -0.2), forward: (-0.047, 0.993, 0.112), blur: 1.54, meters: 0.2749, checks: "page steady depth light")])

    /// 100957: 241 frames.
    static let s100957 = Trace(
        exposure: 0.008333, focal: 1408.5,
        outline: .none,
        meters: [(0.000, 0.2281), (0.017, 0.2284), (0.033, 0.2283), (0.050, 0.2281), (0.200, 0.2279), (0.400, 0.2278), (0.600, 0.2281), (0.800, 0.2291), (1.000, 0.2298), (1.200, 0.2298), (1.400, 0.2303), (1.600, 0.2304), (1.800, 0.2302), (2.000, 0.2300), (2.200, 0.2334), (2.400, 0.2324), (2.600, 0.2304), (2.800, 0.2296), (3.000, 0.2312), (3.200, 0.2316), (3.400, 0.2328), (3.600, 0.2346), (3.800, 0.2364), (4.000, 0.2378)],
        residual: [(0.000, 1.0), (0.017, 0.9), (0.033, 0.9), (0.050, 1.0), (0.200, 1.0), (0.400, 1.1), (0.600, 1.1), (0.800, 1.1), (1.000, 0.9), (1.200, 1.0), (1.400, 1.1), (1.600, 0.9), (1.800, 1.0), (2.000, 1.0), (2.200, 1.0), (2.400, 0.9), (2.600, 1.0), (2.800, 0.9), (3.000, 1.0), (3.200, 1.0), (3.400, 1.0), (3.600, 1.0), (3.800, 1.0), (4.000, 1.0)],
        motion: [(0.000, 1.4, 6.5), (0.017, 0.5, 5.0), (0.033, 0.9, 5.7), (0.050, 1.1, 5.5), (0.200, 2.3, 4.7), (0.400, 0.9, 2.3), (0.600, 1.1, 3.2), (0.800, 2.0, 7.4), (1.000, 0.9, 3.3), (1.200, 0.7, 2.7), (1.400, 1.8, 5.1), (1.600, 1.4, 5.7), (1.800, 2.0, 6.6), (2.000, 4.2, 12.1), (2.200, 6.7, 53.1), (2.400, 5.6, 45.5), (2.600, 2.5, 31.8), (2.800, 1.4, 10.8), (3.000, 1.8, 11.4), (3.200, 2.2, 15.8), (3.400, 3.6, 26.7), (3.600, 3.1, 31.9), (3.800, 2.9, 32.7), (4.000, 2.3, 26.1)],
        stills: [
            Shot(t: 0.017, noteAfter: 0.083, edge: 1.31, deg: 1.35, mm: 6.48, exposure: 0.008333, focal: 2958.0,
                 atMM: (0.0, 0.0, 0.0), forward: (0.050, 0.990, 0.135), blur: 1.28, meters: 0.2281, checks: "light"),
            Shot(t: 0.350, noteAfter: 0.400, edge: 1.30, deg: 2.11, mm: 6.14, exposure: 0.008333, focal: 2958.1,
                 atMM: (0.5, -0.0, 0.1), forward: (0.048, 0.990, 0.134), blur: 1.57, meters: 0.2277, checks: "steady light"),
            Shot(t: 0.617, noteAfter: 0.667, edge: 1.34, deg: 2.48, mm: 7.34, exposure: 0.008333, focal: 2958.0,
                 atMM: (0.2, 0.9, 0.0), forward: (0.047, 0.990, 0.136), blur: 1.86, meters: 0.2286, checks: "steady depth light"),
            Shot(t: 0.950, noteAfter: 1.000, edge: 1.29, deg: 1.21, mm: 2.66, exposure: 0.008333, focal: 2958.0,
                 atMM: (0.5, 1.4, 0.3), forward: (0.048, 0.989, 0.138), blur: 0.81, meters: 0.2294, checks: "steady depth light"),
            Shot(t: 1.217, noteAfter: 1.267, edge: 1.31, deg: 1.10, mm: 9.97, exposure: 0.008333, focal: 2958.0,
                 atMM: (1.1, 2.1, 0.6), forward: (0.048, 0.989, 0.140), blur: 1.55, meters: 0.2295, checks: "steady depth light")])

    /// 114130: 104 frames.
    static let s114130 = Trace(
        exposure: 0.009009, focal: 1376.2,
        outline: .switching(whole: (area: 0.45, extent: 0.85), part: (area: 0.27, extent: 0.54),
                            partDuring: [(0, 0.5), (0.65, 0.817), (1.667, 9)]),
        meters: [(0.000, 0.3379), (0.017, 0.3379), (0.033, 0.3379), (0.050, 0.3379), (0.100, 0.3374), (0.200, 0.3360), (0.300, 0.3350), (0.400, 0.3337), (0.500, 0.3323), (0.600, 0.3311), (0.700, 0.3301), (0.800, 0.3283), (0.900, 0.3255), (1.000, 0.3242), (1.100, 0.3222), (1.200, 0.3218), (1.300, 0.3206), (1.400, 0.3196), (1.500, 0.3189), (1.600, 0.3186), (1.700, 0.3181), (1.717, 0.3184)],
        residual: [(0.000, 4.9), (0.017, 4.9), (0.033, 4.9), (0.050, 4.9), (0.100, 4.8), (0.200, 4.7), (0.300, 4.7), (0.400, 4.7), (0.500, 4.5), (0.600, 4.6), (0.700, 4.5), (0.800, 4.4), (0.900, 4.6), (1.000, 4.5), (1.100, 4.2), (1.200, 4.2), (1.300, 4.4), (1.400, 4.0), (1.500, 4.1), (1.600, 4.0), (1.700, 4.1), (1.717, 4.1)],
        motion: [(0.000, 4.1, 10.6), (0.017, 3.2, 9.6), (0.033, 3.6, 9.9), (0.050, 3.5, 9.6), (0.100, 1.0, 8.2), (0.200, 3.6, 8.5), (0.300, 1.2, 17.0), (0.400, 4.4, 21.1), (0.500, 2.2, 14.6), (0.600, 3.2, 12.5), (0.700, 1.1, 13.7), (0.800, 1.9, 16.9), (0.900, 4.0, 23.8), (1.000, 2.9, 15.2), (1.100, 4.7, 15.3), (1.200, 3.1, 11.5), (1.300, 6.2, 11.2), (1.400, 1.8, 8.0), (1.500, 1.1, 8.6), (1.600, 4.4, 6.6), (1.700, 0.6, 5.4), (1.717, 0.6, 4.9)],
        stills: [
            Shot(t: 0.033, noteAfter: 0.117, edge: 1.16, deg: 4.05, mm: 10.59, exposure: 0.009009, focal: 2891.1,
                 atMM: (0.0, 0.0, 0.0), forward: (0.014, 1.000, -0.015), blur: 2.66, meters: 0.3369, checks: "light"),
            Shot(t: 0.300, noteAfter: 0.350, edge: 1.22, deg: 3.49, mm: 26.03, exposure: 0.009009, focal: 2891.0,
                 atMM: (0.5, -2.7, -0.2), forward: (0.021, 1.000, -0.017), blur: 3.62, meters: 0.3337, checks: "steady light"),
            Shot(t: 0.833, noteAfter: 0.883, edge: 1.23, deg: 4.60, mm: 23.62, exposure: 0.009009, focal: 2893.3,
                 atMM: (2.2, -9.9, -3.7), forward: (0.015, 1.000, -0.018), blur: 3.98, meters: 0.3264, checks: "page steady depth light"),
            Shot(t: 1.300, noteAfter: 1.350, edge: 1.32, deg: 6.36, mm: 15.12, exposure: 0.009009, focal: 2895.5,
                 atMM: (4.9, -16.3, -6.6), forward: (0.007, 1.000, -0.024), blur: 4.13, meters: 0.3203, checks: "page steady depth light"),
            Shot(t: 1.634, noteAfter: 1.700, edge: 1.26, deg: 3.17, mm: 8.94, exposure: 0.009009, focal: 2897.7,
                 atMM: (4.3, -18.3, -8.0), forward: (0.013, 1.000, -0.027), blur: 2.18, meters: 0.3181, checks: "page steady depth light")])

    /// 154222 (version 0.6): `scan.trace.idle`, the 30 readings before the scan, as
    /// recorded (columns as ScanTrace.columns; times from the scan's start).
    static let w154222: [[Double?]] = [
        [-2.9503, 0.2908, 0.982, 6.68, 0.426, 0.801, 0, 0.68, 9.05, 0.008333, 1389.7, 2.1, 171.3, 0, 0, 0, 1, 0, 1],
        [-2.8503, 0.291, 0.983, 6.89, 0.426, 0.801, 0, 1.25, 5.03, 0.008333, 1389.6, 2.1, 171.5, 0, 0, 0, 1, 0, 1],
        [-2.7503, 0.2917, 0.984, 6.81, 0.425, 0.8, 0, 0.78, 6.32, 0.008333, 1389.6, 2.1, 172.2, 0, 0, 0, 1, 0, 1],
        [-2.6503, 0.292, 0.984, 6.84, 0.425, 0.8, 0, 1.28, 5.15, 0.008333, 1389.6, 2.1, 171, 0, 0, 0, 1, 0, 1],
        [-2.5502, 0.2917, 0.987, 7.06, 0.424, 0.799, 0, 1.12, 6.27, 0.008333, 1389.6, 2.1, 171.6, 0, 0, 0, 1, 0.1, 1],
        [-2.4502, 0.2915, 0.99, 6.95, 0.426, 0.799, 0, 1.3, 8.23, 0.008333, 1389.6, 2.1, 172.1, 0, 0, 0, 1, 0.2, 1],
        [-2.3502, 0.2915, 0.99, 7.15, 0.426, 0.799, 0, 0.84, 4.36, 0.008333, 1389.6, 2.1, 172, 0, 0, 0, 1, 0.3, 1],
        [-2.2502, 0.292, 0.992, 7.04, 0.424, 0.795, 0, 0.69, 4.43, 0.008333, 1390.2, 2.1, 171.4, 0, 0, 0, 1, 0.4, 1],
        [-2.1502, 0.292, 0.99, 6.99, 0.424, 0.795, 0, 0.86, 3.86, 0.008333, 1390.2, 2.1, 172.1, 0, 0, 0, 1, 0.5, 1],
        [-2.0502, 0.292, 0.987, 6.97, 0.426, 0.797, 0, 1.22, 4.34, 0.008333, 1390.2, 2.1, 171.9, 0, 0, 0, 1, 0.6, 1],
        [-1.9502, 0.293, 0.985, 6.91, 0.424, 0.798, 0, 2.12, 7.62, 0.008333, 1390.2, 2.1, 171.3, 0, 0, 0, 1, 0.7, 1],
        [-1.8502, 0.2927, 0.986, 6.87, 0.424, 0.798, 0, 1.15, 7.22, 0.008333, 1390.2, 2.1, 171.8, 0, 0, 0, 1, 0.8, 1],
        [-1.7502, 0.293, 0.986, 6.76, 0.422, 0.798, 0, 1.36, 8.48, 0.008333, 1390.2, 2.1, 172.4, 0, 0, 0, 1, 0.9, 1],
        [-1.6502, 0.2937, 0.986, 7.03, 0.422, 0.798, 0, 1.39, 11.23, 0.008333, 1390.2, 2.1, 172.3, 0, 0, 0, 1, 1, 1],
        [-1.5501, 0.2944, 0.988, 6.96, 0.421, 0.799, 0, 0.86, 7.44, 0.008333, 1390.2, 2.1, 171.4, 0, 0, 0, 1, 1.1, 1],
        [-1.4501, 0.2949, 0.987, 7.04, 0.42, 0.799, 0, 1.09, 5.23, 0.008333, 1390.2, 2.1, 172, 0, 0, 0, 1, 1.2, 1],
        [-1.3501, 0.2959, 0.992, 6.77, 0.42, 0.799, 0, 3.42, 12.13, 0.008333, 1390.2, 2.1, 171.4, 0.001, 0, 0, 1, 1.3, 1],
        [-1.2501, 0.2974, 0.987, 7.31, 0.415, 0.794, 0, 2.47, 11.26, 0.008333, 1390.1, 2.1, 170.7, 0, 0, 0, 1, 1.4, 1],
        [-1.1501, 0.2966, 0.992, 7.29, 0.415, 0.794, 0, 1.85, 19.82, 0.008333, 1390.2, 2.1, 170.2, 0, 0, 0, 1, 1.5, 1],
        [-1.0501, 0.2937, 0.991, 6.99, 0.415, 0.793, 0, 2.24, 25.49, 0.008333, 1390.2, 2.1, 170.9, 0, 0, 0, 1, 1.6, 1],
        [-0.9501, 0.29, 0.992, 6.92, 0.425, 0.8, 0, 3.5, 35.28, 0.008333, 1390.2, 2.1, 171.4, 0, 0, 0, 1, 0, 1],
        [-0.8501, 0.2869, 0.988, 6.99, 0.425, 0.8, 0, 3.4, 31.3, 0.008333, 1390.2, 2.1, 171.4, 0, 0, 0, 1, 0, 1],
        [-0.7501, 0.283, 0.988, 6.94, 0.44, 0.816, 0, 3.61, 32.25, 0.008333, 1390.2, 2.1, 170.1, 0, 0, 0, 1, 0, 1],
        [-0.6501, 0.2795, 0.996, 6.61, 0.44, 0.816, 0, 3.78, 26.87, 0.008333, 1390.7, 2.1, 171, 0, 0, 0, 1, 0, 1],
        [-0.5501, 0.2771, 0.987, 6.07, 0.451, 0.822, 0, 5.33, 8.86, 0.008333, 1391.3, 2.1, 168.5, 0, 0, 0, 1, 0, 1],
        [-0.45, 0.2766, 0.982, 5.96, 0.457, 0.825, 0, 1.88, 4.66, 0.008333, 1391.7, 2.1, 164.3, 0, 0, 0, 1, 0, 1],
        [-0.35, 0.2766, 0.983, 5.97, 0.457, 0.825, 0, 1.09, 6.44, 0.008333, 1392.3, 2.1, 166, 0, 0, 0, 1, 0, 1],
        [-0.25, 0.2756, 0.98, 6.17, 0.463, 0.834, 0, 1.3, 4.95, 0.008333, 1392.9, 2.1, 166.8, 0, 0, 0, 1, 0, 1],
        [-0.15, 0.2754, 0.981, 5.96, 0.463, 0.834, 0, 1.62, 6.41, 0.008333, 1392.9, 2.1, 165.8, 0, 0, 0, 1, 0, 1],
        [-0.05, 0.2742, 0.977, 6.08, 0.467, 0.838, 0, 1.57, 7.57, 0.008333, 1392.9, 2.1, 165, 0, 0, 0, 1, 0, 1],
    ]
}
