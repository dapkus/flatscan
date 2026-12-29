import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGPoint's Equatable, on Apple platforms
#endif

// "Scan until good", the rules: which checks a scan has met, the one cue to show,
// when to take a photo, when the scan ends and how, and, before a scan, when it
// starts by itself. Moved here from the app (App/FlatScanCapture/ScanJudge.swift
// and ARKitRecorder.swift) unchanged, so that they can be tested and recorded
// scans replayed (ScanRulesTests, ScanReplayTests).
//
//   - `ScanRun`: one scan, frame by frame. The app's ScanJudge feeds it each video
//     frame's readings and each photo as it arrives, and writes its summary into
//     capture.json (`scan`).
//   - `ScanIdle`: before a scan. The live cue, and "Start by itself".
//   - `ScanRules`: the rules that need no memory (the page check, too near, too
//     coarse, sharp or not), shared by both.
//   - `ScanTrace`: what the rules were fed, frame by frame, written into
//     capture.json (`scan.trace`) so a scan can be replayed exactly.
//
// The inputs are numbers the app has already measured (depth, the page's outline
// from Vision, motion, light, focus) and times. Nothing here touches ARKit, the
// camera or the screen, and nothing knows what is printed on the page. The
// thresholds are the app's (ScanTuning) and are passed in (`ScanRuleTuning`).

/// The checks a scan waits for.
public enum ScanCheck: String, CaseIterable, Sendable {
    case page
    case steady
    case depth
    case secondView
    case light
}

/// The thresholds the rules use. The app sets every one from its ScanTuning
/// (`ScanTuning.rules`); the defaults are the same numbers, for tests.
public struct ScanRuleTuning: Equatable, Sendable {
    public var minSeconds: Double = 0.8
    public var lightPatienceSeconds: Double = 2.0
    /// How long the light must have been too dark, steadily, before the
    /// flashlight is offered (TorchOfferWatch). An untuned guess.
    public var torchOfferPatienceSeconds: Double = 1.5
    public var secondViewPatienceSeconds: Double = 2.0
    public var pageValidShare: Float = 0.6
    public var nearMeters: Float = 0.25
    public var farMeters: Float = 0.55
    public var sharpBlurPixels: Float = 4.0
    public var blurTiePixels: Float = 0.25
    public var sharpEdgeWidthPixels: Float = 2.4
    public var softEdgeWidthPixels: Float = 3.0
    public var edgeWidthTiePixels: Float = 0.08
    public var focusPatienceSeconds: Double = 1.5
    public var minPixelsPerMM: Float = 10
    public var closerRoomShare: Float = 0.80
    /// Once "Move closer" is said for the page's pixels, the page must span
    /// this much of the view (not closerRoomShare) for the span alone to clear
    /// it: a span hovering at 80 % made the cue come and go reading by reading.
    public var closerRoomClearShare: Float = 0.82
    public var closerBeyondMeters: Float = 0.28
    public var coarseClearFactor: Float = 1.05
    public var nearClearMeters: Float = 0.27
    public var resolutionPatienceSeconds: Double = 1.5
    public var resolutionIdlePatienceSeconds: Double = 2.5
    /// Before a scan, "Move closer" for the page's pixels: a break shorter than
    /// this (the distance or the page's span hovering at a limit) does not
    /// start its patience over.
    public var coarseGraceSeconds: Double = 1.0
    public var depthFrames = 30
    public var secondViewOthers = 2
    public var secondViewBaselineMeters: Float = 0.006
    public var nonFlatResidualMM: Float = 4.0
    public var minMeanLuma: Float = 60
    public var maxBlownShare: Float = 0.04
    public var maxStills = 5
    public var fallbackStills = 3
    public var stillGapSeconds: Double = 0.3
    public var fallbackGapSeconds: Double = 0.8
    public var holdSeconds: Double = 0.8
    public var holdBackOff: Double = 0.5
    public var outlineMinAreaShare: Float = 0.30
    public var outlineCloserBeyondMeters: Float = 0.30
    public var sheetPlaneResidualMM: Float = 12
    public var autoStartSeconds: Double = 0.6
    /// "Start by itself": a break in the page check shorter than this, with
    /// the phone still, does not start the hold over (Vision's outline can
    /// flicker between the whole page, part of it and nothing).
    public var autoStartGraceSeconds: Double = 0.4
    /// "Start by itself": with the phone still and the page outlined this
    /// long, start on a reading with the page check met, even if it never
    /// held for autoStartSeconds.
    public var autoStartFallbackSeconds: Double = 3.0
    /// After a scan, "Start by itself" waits for a new page (PageChangeWatch):
    /// no page for rearmLostSeconds; the picture inside the outline differing
    /// from the scanned page's by over rearmPictureDifference (PagePicture) for
    /// rearmPictureSeconds; the outline moved by rearmMoveShare of the
    /// picture, or its area changed by rearmAreaChange, and settled there
    /// rearmSettleSeconds; or the phone moving rearmMotionSeconds on end.
    public var rearmLostSeconds: Double = 1.0
    public var rearmPictureDifference: Double = 0.45
    public var rearmPictureSeconds: Double = 0.5
    public var rearmMoveShare: Double = 0.08
    public var rearmAreaChange: Double = 0.25
    public var rearmSettleSeconds: Double = 1.0
    public var rearmMotionSeconds: Double = 0.7
    public var settleWindowSeconds: Double = 0.5
    public var settleFallMeters: Float = 0.008
    public var cueFlipSeconds: Double = 0.4
    public var defaultStillScale: Float = 2.1
    public var defaultDistanceMeters: Float = 0.35

    public init() {}

    func cueHold() -> OppositeCueHold {
        OppositeCueHold(first: "Move closer", second: "Move back a little", flipSeconds: cueFlipSeconds)
    }
}

// MARK: - Readings

public struct ScanDepthReading: Equatable, Sendable {
    /// Share of the sampled middle of the map that is valid and high-confidence.
    public var validShare: Float
    public var medianMeters: Float?
    /// Distance from one plane, mm (RMS, worst tenth dropped). Nil when too few readings.
    public var planeResidualMM: Float?

    public init(validShare: Float, medianMeters: Float?, planeResidualMM: Float?) {
        self.validShare = validShare
        self.medianMeters = medianMeters
        self.planeResidualMM = planeResidualMM
    }
}

public struct LightReading: Equatable, Sendable {
    /// 0–255, whatever the buffer's range.
    public var meanLuma: Float
    public var blownShare: Float

    public init(meanLuma: Float, blownShare: Float) {
        self.meanLuma = meanLuma
        self.blownShare = blownShare
    }
}

public struct MotionSample: Equatable, Sendable {
    public var timestamp: TimeInterval
    public var angularDegreesPerSecond: Float
    public var translationMMPerSecond: Float

    public init(timestamp: TimeInterval, angularDegreesPerSecond: Float, translationMMPerSecond: Float) {
        self.timestamp = timestamp
        self.angularDegreesPerSecond = angularDegreesPerSecond
        self.translationMMPerSecond = translationMMPerSecond
    }

    /// Smear in photo pixels over one exposure. Turning smears by angle × focal
    /// length; sliding by (distance moved ÷ distance to the page) × focal length.
    public static func blurPixels(_ motion: MotionSample, exposure: TimeInterval, focalVideoPixels: Float,
                                  stillScale: Float, distanceMeters: Float) -> Float {
        let seconds = Float(max(0, min(exposure, 0.25)))
        let turning = motion.angularDegreesPerSecond * .pi / 180
        let sliding = motion.translationMMPerSecond / 1000 / max(0.1, distanceMeters)
        return (turning + sliding) * focalVideoPixels * stillScale * seconds
    }
}

/// What the page finder told the judge about one moment. `found` false means
/// Vision looked and saw no page.
public struct OutlineReading: Equatable {
    public var found: Bool
    public var areaShare: Float
    public var touchesEdge: Bool
    /// The larger of the page's width and height, as a share of the view: the
    /// outline's, or that of a wider drawing of the same outline seen in the
    /// last moments (LiveOutlineTracker.extentShare). What would leave the
    /// view first if the phone came closer.
    public var extentShare: Float = 0
    /// The page's corners in the camera picture as the sensor delivers it,
    /// 0…1 each way from its top-left, in order round the page. For choosing
    /// where to measure sharpness and for the page's size in pixels.
    public var imageCorners: [CGPoint] = []
    /// A small grey picture of what lies inside the outline (PagePicture), or
    /// empty. For telling a new page from the one just scanned.
    public var thumb: [UInt8] = []
    /// The outline is part of a larger shape seen in the last moments (one
    /// page, with the spread outlined just before or on offer now:
    /// LiveOutlineTracker.partOfLarger). It has not settled, and no scan
    /// starts by itself on it.
    public var partOfLarger = false

    public init(found: Bool, areaShare: Float, touchesEdge: Bool, extentShare: Float = 0,
                imageCorners: [CGPoint] = [], thumb: [UInt8] = [], partOfLarger: Bool = false) {
        self.found = found
        self.areaShare = areaShare
        self.touchesEdge = touchesEdge
        self.extentShare = extentShare
        self.imageCorners = imageCorners
        self.thumb = thumb
        self.partOfLarger = partOfLarger
    }

    // Written out: the app's build did not find CGPoint's own Equatable here.
    public static func == (a: OutlineReading, b: OutlineReading) -> Bool {
        a.found == b.found && a.areaShare == b.areaShare && a.touchesEdge == b.touchesEdge
            && a.extentShare == b.extentShare && a.thumb == b.thumb && a.partOfLarger == b.partOfLarger
            && a.imageCorners.count == b.imageCorners.count
            && zip(a.imageCorners, b.imageCorners).allSatisfy { $0.x == $1.x && $0.y == $1.y }
    }
}

/// How sharp a picture is. `edgeWidthPixels` is the worse of the two directions.
public struct SharpnessReading: Equatable, Sendable {
    public var edgeWidthPixels: Float
    public var across: Float?
    public var down: Float?
    public var edges: Int

    public init(edgeWidthPixels: Float, across: Float?, down: Float?, edges: Int) {
        self.edgeWidthPixels = edgeWidthPixels
        self.across = across
        self.down = down
        self.edges = edges
    }
}

/// What one video frame told the recorder.
public struct FrameReading {
    public var timestamp: TimeInterval
    public var trackingNormal: Bool
    public var exposure: TimeInterval
    /// fx of the video frame, in its pixels.
    public var focalVideoPixels: Float
    public var motion: MotionSample?
    public var depth: ScanDepthReading?
    public var light: LightReading?
    /// Nil when the page finder is off or has no recent answer.
    public var outline: OutlineReading? = nil
    /// Photo width over video width, for turning the video's focal length
    /// into the photo's. The default is the app's ScanTuning.defaultStillScale.
    public var stillScale: Float = 2.1
    /// The lens is hunting, or the video picture is softer than it has been
    /// on this page. Set by the recorder.
    public var softFocus: Bool = false
    /// Edge width of the video picture, in its pixels, when last measured.
    public var liveEdgeWidth: Float? = nil
    /// Before a scan: how long "Move closer" has stood on account of the
    /// page's size in pixels. Set by ScanIdle.
    public var resolutionCueSeconds: Double = 0
    /// "Move back a little" stood on the last reading. Set by the recorder,
    /// so the cue clears a little beyond where it began.
    public var nearLatched: Bool = false

    public init(timestamp: TimeInterval, trackingNormal: Bool, exposure: TimeInterval, focalVideoPixels: Float,
                motion: MotionSample?, depth: ScanDepthReading?, light: LightReading?,
                outline: OutlineReading? = nil, stillScale: Float = 2.1, softFocus: Bool = false,
                liveEdgeWidth: Float? = nil, resolutionCueSeconds: Double = 0, nearLatched: Bool = false) {
        self.timestamp = timestamp
        self.trackingNormal = trackingNormal
        self.exposure = exposure
        self.focalVideoPixels = focalVideoPixels
        self.motion = motion
        self.depth = depth
        self.light = light
        self.outline = outline
        self.stillScale = stillScale
        self.softFocus = softFocus
        self.liveEdgeWidth = liveEdgeWidth
        self.resolutionCueSeconds = resolutionCueSeconds
        self.nearLatched = nearLatched
    }
}

public enum ScanDecision: Equatable, Sendable {
    case goOn
    case good
    case timeLimit
}

/// How a scan is to be run. Built on the main thread from the screen's settings.
public struct ScanOptions: Equatable, Sendable {
    /// "auto": the scan as a user gets it. "manual": settings varied by hand.
    public var mode = "auto"
    /// The scan ends itself when it is good. False: a fixed burst, as before;
    /// the judge then only watches, so that the capture still records the checks.
    public var endWhenGood = true
    /// The default is the app's ScanTuning.maxSeconds.
    public var maxSeconds: Double = 4.0
    /// Take photos only at steady moments (after the first), never on a clock.
    public var steadyOnlyStills = false
    /// "Sharpen creases" is on: the second view is used, so it is always waited for.
    public var secondViewAlways = false
    /// The scan started by itself, without a tap.
    public var autoStarted = false
    /// After the page photo, ask for a guided sweep (see SweepGuide.swift), and
    /// whether its arrow is turned a quarter turn by hand.
    public var sweep = false
    public var sweepTurned = false

    public init() {}
}

/// What the screen shows, as far as the rules decide it. The app adds the page's
/// outline and the sweep's arrow.
public struct ScanScreen: Equatable, Sendable {
    /// True while a scan is running; false for the live reading before one.
    public var scanning = false
    public var met: Set<ScanCheck> = []
    public var required: Set<ScanCheck> = []
    /// The one instruction to show: what to do now.
    public var cue: String?
    /// An SF Symbol to show beside it, or nil.
    public var cueSymbol: String?
    /// Share of the required checks that are met, 0…1.
    public var fraction: Double = 0
    /// The ring: how far the hold has come, 0…1.
    public var progress: Double = 0
    /// The phone is still and the page is in view, this instant.
    public var holding = false
    /// The light check fails because the picture is too dark (not for glare),
    /// this instant. Data for the flashlight offer; it changes no decision.
    public var lowLight = false
    /// The flashlight is on offer: the light has been too dark for a while and
    /// the torch is there and off. Set by `ScanRules.offeringTorch`, never by
    /// the rules themselves; the cue then reads `ScanRules.torchOfferCue`.
    public var torchOffer = false

    public init() {}
}

/// Says when the light has been too dark for long enough to offer the
/// flashlight. Fed one reading at a time (`lowLight` from `ScanScreen`).
public struct TorchOfferWatch: Equatable, Sendable {
    public let patienceSeconds: Double
    private var since: TimeInterval?

    public init(patienceSeconds: Double) {
        self.patienceSeconds = patienceSeconds
    }

    /// Whether to offer now. `lowLight` false at any reading starts the wait
    /// afresh; so does time running backwards.
    public mutating func update(lowLight: Bool, time: TimeInterval) -> Bool {
        guard lowLight else {
            since = nil
            return false
        }
        if let start = since, time >= start {
            return time - start >= patienceSeconds
        }
        since = time
        return patienceSeconds <= 0
    }

    public mutating func reset() {
        since = nil
    }
}

// MARK: - Rules without memory

public enum ScanRules {
    /// The cue while the picture is too dark.
    public static let lowLightCue = "More light"
    /// The cue in its place while the flashlight is on offer.
    public static let torchOfferCue = "Low light. Turn on the flashlight?"

    /// The screen with the flashlight on offer: the flag set, and the dark-light
    /// cue (only that one) replaced by the offer. Nothing else changes.
    public static func offeringTorch(_ screen: ScanScreen) -> ScanScreen {
        var offered = screen
        offered.torchOffer = true
        if offered.cue == lowLightCue { offered.cue = torchOfferCue }
        return offered
    }

    /// Recorded under `missing` when every check was met at the end but no
    /// sharp photo was taken with the whole page in view.
    public static let holdName = "hold"
    /// Recorded under `missing`, beside "steady", when the phone was held
    /// still enough but no photo came out sharp: focus, not motion.
    public static let focusName = "focus"
    /// Recorded under `missing` when a scan that did not end well ended with
    /// "Move back a little" standing: the phone was too near the page.
    public static let nearName = "near"

    /// Whether a photo counts as sharp: by its measured edge width when that is
    /// clear, else by the smear its motion would leave.
    public static func isSharp(edgeWidth: Float?, blur: Float?, tuning: ScanRuleTuning) -> Bool {
        if let edgeWidth {
            if edgeWidth <= tuning.sharpEdgeWidthPixels { return true }
            if edgeWidth > tuning.softEdgeWidthPixels { return false }
        }
        return (blur ?? .infinity) <= tuning.sharpBlurPixels
    }

    /// Nearer than the lens and the depth sensor work. Once said, it stands
    /// until the phone is clearly beyond the limit.
    public static func tooNear(_ meters: Float, latched: Bool, tuning: ScanRuleTuning) -> Bool {
        ScanDistance.tooNear(meters, latched: latched, near: tuning.nearMeters, clear: tuning.nearClearMeters)
    }

    /// Whether the page is in view, and what to say if it is not. With an
    /// outline from Vision: the page must be whole and not too small. Without
    /// one, depth stands in only for something sheet-like: a surface at a
    /// sane distance that fills the middle of the depth map and lies close to
    /// one plane. Before a scan, when Vision has looked and found no sheet,
    /// that is not enough: "Hold still to scan" is said only for a sheet
    /// Vision outlines (as auto-start already required). In a scan the
    /// person has tapped, so a flat surface still counts, for pages Vision
    /// misses (dark paper, a page filling the view).
    ///
    /// `scanSeconds` is the time into a scan, or nil before one. A page too
    /// small in the picture for fine print asks to come closer, but not for
    /// long: `resolutionPatienceSeconds` into a scan, and before one until
    /// the cue has stood `resolutionIdlePatienceSeconds`.
    public static func pageState(_ reading: FrameReading, scanSeconds: Double? = nil,
                                 tuning: ScanRuleTuning) -> (met: Bool, cue: String?) {
        var depthMet = false
        var cue: String? = "Point at the page"
        var median: Float?
        if let depth = reading.depth, let meters = depth.medianMeters {
            median = meters
            if tooNear(meters, latched: reading.nearLatched, tuning: tuning) {
                cue = "Move back a little"
            } else if meters > tuning.farMeters {
                cue = "Move closer"
            } else if depth.validShare >= tuning.pageValidShare {
                if let residual = depth.planeResidualMM, residual <= tuning.sheetPlaneResidualMM {
                    depthMet = true
                    cue = nil
                }
            }
        }
        if let outline = reading.outline, outline.found {
            if let meters = median, tooNear(meters, latched: reading.nearLatched, tuning: tuning) {
                return (false, "Move back a little")
            }
            if outline.touchesEdge {
                return (false, "Move back to show the whole page")
            }
            if let meters = median, meters > tuning.farMeters {
                return (false, "Move closer")
            }
            // Not when the page already spans the view one way (a wide page):
            // coming closer would push it off the edge.
            if ScanDistance.asksCloserForArea(areaShare: outline.areaShare, extentShare: outline.extentShare,
                                              meters: median,
                                              minAreaShare: tuning.outlineMinAreaShare,
                                              roomShare: tuning.closerRoomShare,
                                              beyondMeters: tuning.outlineCloserBeyondMeters) {
                return (false, "Move closer")
            }
            let patient: Bool
            if let scanSeconds {
                patient = scanSeconds < tuning.resolutionPatienceSeconds
            } else {
                patient = reading.resolutionCueSeconds < tuning.resolutionIdlePatienceSeconds
            }
            if patient, tooCoarse(reading, tuning: tuning) {
                return (false, "Move closer")
            }
            return (true, nil)
        }
        if reading.outline != nil, scanSeconds == nil {
            // Vision is looking and sees no sheet, yet something flat fills
            // the view: an empty table, or a page too close to show its edges.
            // Otherwise no distance cue: closer or farther means nothing until
            // there is a page.
            return (false, depthMet ? "Show the whole page" : "Point at the page")
        }
        return (depthMet, cue)
    }

    /// The page is small in the view, far enough to come closer, and has too
    /// few photo pixels to the millimeter for fine print. Once said
    /// (`resolutionCueSeconds` > 0) it clears a little above the limit.
    public static func tooCoarse(_ reading: FrameReading, tuning: ScanRuleTuning) -> Bool {
        // Once said, it clears a little beyond each limit, not at it.
        let said = reading.resolutionCueSeconds > 0
        let room = said ? tuning.closerRoomClearShare : tuning.closerRoomShare
        guard let outline = reading.outline, outline.found,
              outline.extentShare > 0, outline.extentShare < room,
              let meters = reading.depth?.medianMeters, meters > tuning.closerBeyondMeters,
              let density = pixelsPerMM(reading) else { return false }
        let limit = said ? tuning.minPixelsPerMM * tuning.coarseClearFactor : tuning.minPixelsPerMM
        return density < limit
    }

    /// Photo pixels to the millimeter of paper, for a page square to the
    /// camera at the depth map's median distance: focal length over distance.
    public static func pixelsPerMM(_ reading: FrameReading) -> Float? {
        guard let meters = reading.depth?.medianMeters, meters > 0.05,
              reading.focalVideoPixels > 0, reading.stillScale > 0 else { return nil }
        let value = reading.focalVideoPixels * reading.stillScale / (meters * 1000)
        return value.isFinite ? value : nil
    }

    /// The live reading shown before the shutter is pressed: page, distance,
    /// steadiness and light as they are this instant. Nothing is remembered.
    public static func idleScreen(_ reading: FrameReading, autoStart: Bool = false,
                                  tuning: ScanRuleTuning) -> ScanScreen {
        var snapshot = ScanScreen()
        let page = pageState(reading, scanSeconds: nil, tuning: tuning)
        var distance = tuning.defaultDistanceMeters
        if let depth = reading.depth, let median = depth.medianMeters {
            distance = median
            // Depth present and trusted: normal tracking and enough of the
            // middle of the map valid. Not the page check, and not flatness
            // (a curled book is far from one plane and scans well).
            if reading.trackingNormal, depth.validShare >= tuning.pageValidShare {
                snapshot.met.insert(.depth)
            }
        }
        if page.met { snapshot.met.insert(.page) }
        var steadyNow = false
        if let motion = reading.motion {
            let blur = MotionSample.blurPixels(motion, exposure: reading.exposure,
                                               focalVideoPixels: reading.focalVideoPixels,
                                               stillScale: tuning.defaultStillScale, distanceMeters: distance)
            steadyNow = blur <= tuning.sharpBlurPixels
            if steadyNow { snapshot.met.insert(.steady) }
        }
        var lightCue: String?
        if let light = reading.light {
            if light.meanLuma < tuning.minMeanLuma {
                lightCue = lowLightCue
                snapshot.lowLight = true
            } else if light.blownShare > tuning.maxBlownShare {
                lightCue = "Tilt to lose the glare"
            } else {
                snapshot.met.insert(.light)
            }
        } else {
            snapshot.met.insert(.light)
        }
        snapshot.required = [.page, .steady, .depth, .light]
        // Before the tap the instruction says what to do next, in order: find
        // the page, fix the light, then hold still and tap.
        if !page.met {
            snapshot.cue = page.cue ?? "Point at the page"
        } else if let lightCue {
            snapshot.cue = lightCue
        } else if steadyNow, reading.softFocus {
            snapshot.cue = "Focusing…"
            snapshot.cueSymbol = "camera.metering.center.weighted"
        } else {
            // "to scan" promises a start by itself, which needs Vision's outline.
            let outlined = reading.outline?.found == true
            snapshot.cue = autoStart && outlined ? "Hold still to scan" : "Hold still, then tap"
        }
        snapshot.holding = page.met && steadyNow
        let unmet = snapshot.required.subtracting(snapshot.met)
        snapshot.fraction = Double(snapshot.required.count - unmet.count) / Double(snapshot.required.count)
        return snapshot
    }
}

// MARK: - Before a scan

/// The live reading before a scan, and "Start by itself". One per recorder; fed
/// the readings it takes between scans (about ten a second).
public struct ScanIdle {
    public let tuning: ScanRuleTuning
    public private(set) var autoStartEnabled = false
    /// False from the end of a scan until a new page is in view (see
    /// PageChangeWatch), so that one page is not scanned over and over.
    public private(set) var autoArmed = true
    /// Since when the page check has held, breaks shorter than
    /// autoStartGraceSeconds forgiven.
    private var idleSteadySince: TimeInterval?
    /// The last reading with the page check met and the phone still.
    private var lastReadyAt: TimeInterval?
    /// Since when the phone has been still with the page outlined (breaks
    /// in the outline shorter than autoStartGraceSeconds forgiven).
    private var patientSince: TimeInterval?
    private var lastOutlinedAt: TimeInterval?
    /// After a scan: whether a new page has come into view.
    private var pageChange: PageChangeWatch
    /// Since when "Move closer" has stood for the page's size in pixels, and
    /// the last reading it held on (breaks shorter than coarseGraceSeconds
    /// do not start its patience over).
    private var coarseSince: TimeInterval?
    private var coarseLastAt: TimeInterval?
    /// The page's distance over the last moment, so "Start by itself" waits
    /// while the phone is still coming closer.
    private var approachWatch: ApproachWatch
    /// Keeps "Move closer" and "Move back a little" from flipping.
    private var cueHold: OppositeCueHold
    /// The last few seconds of readings, for the next scan's trace.
    public private(set) var recent = ScanTrace.Recorder(limit: ScanTrace.idleRows)
    /// The wait before the next scan, for its record (`scan.wait`).
    public private(set) var wait = ScanWait()
    private var lastWaitTime: TimeInterval?
    private var waitFrozen = false

    public init(tuning: ScanRuleTuning) {
        self.tuning = tuning
        approachWatch = ApproachWatch(windowSeconds: tuning.settleWindowSeconds,
                                      maxFallMeters: tuning.settleFallMeters)
        cueHold = tuning.cueHold()
        pageChange = PageChangeWatch(tuning: tuning)
    }

    public mutating func setAutoStart(_ value: Bool) {
        autoStartEnabled = value
        autoArmed = true
        resetHold()
    }

    /// The receiver of the start could not start a scan.
    public mutating func rearm() {
        autoArmed = true
        resetHold()
        waitFrozen = false
        wait.started = nil
    }

    /// A scan ended. The same page is not scanned again by itself.
    public mutating func scanEnded() {
        autoArmed = false
        resetHold()
        pageChange.reset()
        recent.removeAll()
        wait = ScanWait()
        lastWaitTime = nil
        waitFrozen = false
    }

    /// A scan is running: what was held for the live reading starts afresh.
    public mutating func scanFrame() {
        coarseSince = nil
        coarseLastAt = nil
        approachWatch.reset()
        cueHold.reset()
    }

    private mutating func resetHold() {
        idleSteadySince = nil
        lastReadyAt = nil
        patientSince = nil
        lastOutlinedAt = nil
    }

    /// One reading between scans. `pageSeen`: Vision sees the page's outline.
    /// Returns what to show, and whether to start a scan by itself now.
    public mutating func update(_ reading: FrameReading, pageSeen: Bool) -> (screen: ScanScreen, start: Bool) {
        var reading = reading
        let time = reading.timestamp
        // "Move closer" for the page's size in pixels stands only so long.
        // While it stands it clears a little above the limit (the
        // time, being over zero, tells the judge it stands). Its patience
        // counts from when it was first said for this page: a page whose
        // distance or span hovers at a limit clears it for a reading or two
        // now and then, and that does not start it over (it did: 154222
        // waited at 9.9 to 10.07 pixels to the millimeter, 79 to 80 % of the
        // view). Only a clear lasting coarseGraceSeconds does.
        reading.resolutionCueSeconds = 0
        if let since = coarseSince, time >= since {
            reading.resolutionCueSeconds = max(0.001, time - since)
        }
        if let last = coarseLastAt, time < last || time - last > tuning.coarseGraceSeconds {
            coarseSince = nil
            coarseLastAt = nil
            reading.resolutionCueSeconds = 0
        }
        if ScanRules.tooCoarse(reading, tuning: tuning) {
            if coarseSince == nil {
                coarseSince = time
                reading.resolutionCueSeconds = 0
            }
            coarseLastAt = time
        } else if coarseSince == nil {
            reading.resolutionCueSeconds = 0
        }
        approachWatch.add(time: time, meters: reading.depth?.medianMeters)
        var screen = ScanRules.idleScreen(reading, autoStart: autoStartEnabled, tuning: tuning)
        let steady = screen.met.contains(.steady)
        if autoStartEnabled, !autoArmed,
           let why = pageChange.update(time: time, pageSeen: pageSeen, outline: reading.outline, steady: steady) {
            autoArmed = true
            resetHold()
            if !waitFrozen { wait.rearmedBy = why }
        }
        // "to scan" promises a start by itself: said only while one is coming.
        // Otherwise the cue says what it waits for.
        let settling = reading.outline?.found == true && reading.outline?.partOfLarger == true
        if autoStartEnabled, screen.cue == "Hold still to scan" {
            if !autoArmed {
                screen.cue = ScanIdle.scannedCue
            } else if !steady || approachWatch.approaching || settling {
                screen.cue = "Hold still"
            } else if !screen.met.contains(.depth) {
                screen.cue = "Reading depth…"
            }
        }
        screen.cue = cueHold.update(screen.cue, time: time)
        let start = considerAutoStart(screen, pageSeen: pageSeen, approaching: approachWatch.approaching,
                                      settling: settling, at: time)
        noteWait(screen, pageSeen: pageSeen, settling: settling, at: time, started: start,
                 pageWhy: screen.met.contains(.page) ? nil : ScanIdle.pageWhy(reading, tuning: tuning))
        recent.add(reading, cue: screen.cue, armed: autoStartEnabled ? autoArmed || start != nil : nil)
        return (screen, start != nil)
    }

    /// Said while "Start by itself" waits for another page after a scan.
    public static let scannedCue = "Scanned. Turn the page, or tap to scan again"

    /// Why the page check is unmet on a reading, for the record of the wait:
    /// "noOutline" (Vision sees no page), "near", "edge" (not all in view),
    /// "far", "small" (small in the view, by area), "pixels" (too few photo
    /// pixels to the millimeter for fine print), or "other".
    static func pageWhy(_ reading: FrameReading, tuning: ScanRuleTuning) -> String {
        guard let outline = reading.outline, outline.found else { return "noOutline" }
        let meters = reading.depth?.medianMeters
        if let meters, ScanRules.tooNear(meters, latched: reading.nearLatched, tuning: tuning) { return "near" }
        if outline.touchesEdge { return "edge" }
        if let meters, meters > tuning.farMeters { return "far" }
        if ScanDistance.asksCloserForArea(areaShare: outline.areaShare, extentShare: outline.extentShare,
                                          meters: meters, minAreaShare: tuning.outlineMinAreaShare,
                                          roomShare: tuning.closerRoomShare,
                                          beyondMeters: tuning.outlineCloserBeyondMeters) { return "small" }
        if ScanRules.tooCoarse(reading, tuning: tuning) { return "pixels" }
        return "other"
    }

    /// Starts a scan by itself when that is on and Vision has seen the page,
    /// whole and still, for long enough, and the phone is no longer coming
    /// closer (`approaching`: see ApproachWatch). Short breaks in the page
    /// check (an outline flickering between candidates) do not start the
    /// hold over; and with the phone held still and the page outlined for
    /// autoStartFallbackSeconds, a page check met within the last moment is
    /// enough. While the outline is `settling` (part of a larger shape seen
    /// in the last moments: one page of a spread that was outlined just
    /// before, or is on offer now and not yet followed) the hold starts over,
    /// so the scan waits for the outline to settle on one of the two; the
    /// patient clock runs on. Returns how it started, or nil.
    private mutating func considerAutoStart(_ snapshot: ScanScreen, pageSeen: Bool, approaching: Bool,
                                            settling: Bool, at time: TimeInterval) -> String? {
        guard autoStartEnabled, autoArmed else {
            resetHold()
            return nil
        }
        let steady = snapshot.met.contains(.steady)
        let ready = pageSeen && snapshot.met.isSuperset(of: [.page, .steady, .depth])
        if lastReadyAt.map({ time < $0 }) == true || lastOutlinedAt.map({ time < $0 }) == true {
            resetHold()
        }
        // The hold: broken by the phone moving, or by the page check failing
        // for longer than the grace.
        if ready {
            if idleSteadySince == nil { idleSteadySince = time }
            lastReadyAt = time
        } else if !steady || lastReadyAt.map({ time - $0 > tuning.autoStartGraceSeconds }) ?? true {
            idleSteadySince = nil
        }
        // The outline is part of a larger shape seen a moment ago (one page of a spread): the
        // hold starts over when it has settled. The patient clock runs on, so a page that
        // stays so is still scanned after `autoStartFallbackSeconds`.
        if settling, !UserDefaults.standard.bool(forKey: "trialNoWait") { idleSteadySince = nil }
        // The patient clock: the phone still and the page outlined.
        if steady && pageSeen {
            if patientSince == nil { patientSince = time }
            lastOutlinedAt = time
        } else if !steady || lastOutlinedAt.map({ time - $0 > tuning.autoStartGraceSeconds }) ?? true {
            patientSince = nil
        }
        // Still coming closer: not yet. The hold is not restarted, so the scan
        // starts as soon as the distance settles (within settleWindowSeconds).
        guard ready, !approaching else { return nil }
        if let since = idleSteadySince, time - since >= tuning.autoStartSeconds {
            autoArmed = false
            resetHold()
            return "auto"
        }
        if let since = patientSince, time - since >= tuning.autoStartFallbackSeconds {
            autoArmed = false
            resetHold()
            return "fallback"
        }
        return nil
    }

    /// Adds this reading to the record of the wait: from when the page was
    /// first outlined after the last scan, the time each start condition was
    /// unmet, until a scan starts.
    private mutating func noteWait(_ screen: ScanScreen, pageSeen: Bool, settling: Bool, at time: TimeInterval,
                                   started: String?, pageWhy: String?) {
        guard !waitFrozen else { return }
        if wait.firstSeen == nil {
            guard pageSeen else { return }
            wait.firstSeen = time
            lastWaitTime = time
        }
        let step = lastWaitTime.map { time > $0 ? min(time - $0, 0.5) : 0 } ?? 0
        lastWaitTime = time
        wait.seconds = max(0, time - (wait.firstSeen ?? time))
        var unmet: [String] = []
        if !pageSeen { unmet.append("outline") }
        for check in [ScanCheck.page, .steady, .depth] where !screen.met.contains(check) {
            unmet.append(check.rawValue)
        }
        if autoStartEnabled, !autoArmed, started == nil { unmet.append("armed") }
        if autoStartEnabled, approachWatch.approaching { unmet.append("approaching") }
        if autoStartEnabled, settling { unmet.append("settling") }
        for name in unmet {
            wait.unmetSeconds[name, default: 0] += step
        }
        if let pageWhy {
            wait.pageUnmetSeconds[pageWhy, default: 0] += step
        }
        if !unmet.isEmpty, unmet != wait.lastUnmet {
            wait.breaks += 1
        }
        wait.lastUnmet = unmet
        wait.autoStartOn = autoStartEnabled
        if let started {
            wait.started = started
            waitFrozen = true
        }
    }
}

/// The wait before a scan, from the readings between scans: recorded in
/// capture.json (`scan.wait`) so a slow start can be read afterwards.
public struct ScanWait: Codable, Equatable, Sendable {
    /// Seconds from the page first outlined (after the last scan) to the
    /// start, or to the tap.
    public var seconds: Double = 0
    /// For each start condition, the seconds of the wait it was unmet:
    /// "outline" (Vision saw no page), "page", "steady", "depth" (the
    /// checks), "armed" (a scan just ended; waiting for another page),
    /// "approaching" (the phone still coming closer), "settling" (the outline
    /// is part of a larger shape seen in the last moments).
    public var unmetSeconds: [String: Double] = [:]
    /// The seconds of `unmetSeconds["page"]` by reason (ScanIdle.pageWhy):
    /// "noOutline", "near", "edge", "far", "small", "pixels", "other".
    public var pageUnmetSeconds: [String: Double] = [:]
    /// How many times the set of unmet conditions changed to a new non-empty
    /// set: a rough count of the hold being broken.
    public var breaks = 0
    /// "auto" (held long enough), "fallback" (held still with the page
    /// outlined long enough), or nil: started by a tap.
    public var started: String?
    /// After the last scan, why "Start by itself" took a new page to be in
    /// view (PageChangeWatch: "gone", "picture", "place", "moved"); nil if it
    /// did not in this wait.
    public var rearmedBy: String?
    public var autoStartOn = false
    var firstSeen: TimeInterval?
    var lastUnmet: [String] = []

    public init() {}

    enum CodingKeys: String, CodingKey {
        case seconds, unmetSeconds, pageUnmetSeconds, breaks, started, rearmedBy, autoStartOn
    }

    // Written out so that a record from before `pageUnmetSeconds` still reads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seconds = try c.decodeIfPresent(Double.self, forKey: .seconds) ?? 0
        unmetSeconds = try c.decodeIfPresent([String: Double].self, forKey: .unmetSeconds) ?? [:]
        pageUnmetSeconds = try c.decodeIfPresent([String: Double].self, forKey: .pageUnmetSeconds) ?? [:]
        breaks = try c.decodeIfPresent(Int.self, forKey: .breaks) ?? 0
        started = try c.decodeIfPresent(String.self, forKey: .started)
        rearmedBy = try c.decodeIfPresent(String.self, forKey: .rearmedBy)
        autoStartOn = try c.decodeIfPresent(Bool.self, forKey: .autoStartOn) ?? false
    }
}

// MARK: - One scan

/// One scan's state, frame by frame. Recorder queue only, in the app.
public final class ScanRun {
    public let options: ScanOptions
    public let tuning: ScanRuleTuning
    public var secondViewAlways: Bool { options.secondViewAlways }

    private var startTime: TimeInterval?
    private var elapsed: Double = 0
    private var depthGoodFrames = 0
    private var residuals: [Float] = []
    private var distance: Float
    /// The depth map has given a distance in this scan.
    private var distanceKnown = false
    private var stillScale: Float
    private var lastMotionBlur: Float?
    private var met: Set<ScanCheck> = []
    private var required: Set<ScanCheck> = []
    private var firstMet: [ScanCheck: Double] = [:]
    private var cues: [ScanCue] = []
    private var lastCue: String?
    /// Time held still with the page in view, less what moving took back.
    private var held: Double = 0
    private var lastFrameTime: TimeInterval?
    private var frames = 0
    private var outlineFrames = 0
    private var outlineAreaSum: Double = 0

    /// Time the ring has waited for the lens in this scan.
    private var focusWait: Double = 0
    private var liveWidths: [Float] = []
    private var pixelsPerMMReadings: [Float] = []
    private var lastImageCorners: [CGPoint] = []
    private var stillSize: (width: Int, height: Int)?

    /// "Move back a little" stood on the latest frame.
    private var tooNearNow = false
    /// Keeps the two distance cues from flipping back and forth on screen.
    private var cueHold: OppositeCueHold

    private struct StillNote {
        var index: Int
        var position: SIMD3<Float>
        var forward: SIMD3<Float>
        var blur: Float?
        /// Measured edge width, photo pixels. Nil when it could not be measured.
        var edgeWidth: Float?
        /// The whole page was in view on the frame nearest the photo.
        var pageInView = false
    }
    private var stills: [StillNote] = []
    private var lastPosition: SIMD3<Float>?

    /// Whether the page was in view, frame by frame, so a photo that arrives
    /// later can be matched to the frame it was taken on.
    private var pageHistory: [(time: TimeInterval, met: Bool)] = []
    /// Time in the scan with the page not whole in view, and with the page
    /// in view but the phone moving. Recorded, so a scan that ran out of
    /// time says why.
    private var pageLostSeconds: Double = 0
    private var movingSeconds: Double = 0
    /// When the page photo was first in hand: sharp, with the page in view.
    private var photoInHandAt: Double?

    /// What the run was fed, for `scan.trace`.
    private var trace = ScanTrace.Recorder(limit: ScanTrace.maxRows)
    private var idleTrace = ScanTrace.Recorder(limit: ScanTrace.idleRows)
    private var autoStartOn = false
    private var wait: ScanWait?
    private var stillRows: [Int] = []

    public init(options: ScanOptions, tuning: ScanRuleTuning) {
        self.options = options
        self.tuning = tuning
        distance = tuning.defaultDistanceMeters
        stillScale = tuning.defaultStillScale
        cueHold = tuning.cueHold()
    }

    private func sharp(_ still: StillNote) -> Bool {
        ScanRules.isSharp(edgeWidth: still.edgeWidth, blur: still.blur, tuning: tuning)
    }

    /// For the guided sweep: the sharpest photo so far, whether there is a sharp
    /// one, and the distance to the page.
    public var bestStillIndex: Int? { best?.index }
    public var hasSharpPhoto: Bool { hasSharpStill }
    public var distanceMeters: Float { distance }
    /// The page's corners in the camera picture, as last seen in this scan.
    public var pageImageCorners: [CGPoint] { lastImageCorners }

    /// The readings taken before the scan began (ScanIdle.recent), and whether
    /// "Start by itself" was on, for the trace.
    public func setIdleTrace(_ recent: ScanTrace.Recorder, autoStartOn: Bool, wait: ScanWait? = nil) {
        idleTrace = recent
        self.autoStartOn = autoStartOn
        // Only a wait that began: with no page outlined before, there is none.
        self.wait = wait?.firstSeen == nil ? nil : wait
    }

    // MARK: Per frame

    /// Takes one frame's readings and the camera's position; returns what to show
    /// and whether to end.
    public func update(_ reading: FrameReading, position: SIMD3<Float>) -> (screen: ScanScreen, decision: ScanDecision) {
        let start: TimeInterval
        if let known = startTime {
            start = known
        } else {
            start = reading.timestamp
            startTime = start
        }
        elapsed = max(0, reading.timestamp - start)
        lastPosition = position

        let dt: Double
        if let before = lastFrameTime {
            dt = min(0.1, max(0, reading.timestamp - before))
        } else {
            dt = 0
        }
        lastFrameTime = reading.timestamp
        frames += 1
        if let outline = reading.outline, outline.found {
            outlineFrames += 1
            outlineAreaSum += Double(outline.areaShare)
        }

        if let outline = reading.outline, outline.found, outline.imageCorners.count == 4 {
            lastImageCorners = outline.imageCorners
        }
        if let live = reading.liveEdgeWidth, liveWidths.count < 200 {
            liveWidths.append(live)
        }
        if let density = ScanRules.pixelsPerMM(reading), pixelsPerMMReadings.count < 400 {
            pixelsPerMMReadings.append(density)
        }

        let page = ScanRules.pageState(reading, scanSeconds: elapsed, tuning: tuning)
        let pageMet = page.met
        // Too near holds the scan open, as a blocking cue: the page photo may be
        // in hand, but the depth now is not to be trusted. Photos taken now do
        // not count as page photos either (the page is not met).
        if let meters = reading.depth?.medianMeters {
            tooNearNow = ScanRules.tooNear(meters, latched: reading.nearLatched, tuning: tuning)
        } else {
            tooNearNow = false
        }
        let pageCue = page.cue
        pageHistory.append((reading.timestamp, pageMet))
        if pageHistory.count > 600 { pageHistory.removeFirst(pageHistory.count - 600) }
        if let depth = reading.depth {
            if let median = depth.medianMeters {
                distance = median
                distanceKnown = true
            }
            if depth.validShare >= tuning.pageValidShare, reading.trackingNormal {
                depthGoodFrames += 1
            }
            if let residual = depth.planeResidualMM {
                residuals.append(residual)
                if residuals.count > 15 { residuals.removeFirst() }
            }
        }

        if let motion = reading.motion {
            lastMotionBlur = MotionSample.blurPixels(motion, exposure: reading.exposure,
                                                     focalVideoPixels: reading.focalVideoPixels,
                                                     stillScale: stillScale, distanceMeters: distance)
        } else {
            lastMotionBlur = nil
        }

        var lightMet = true
        var lowLightNow = false
        var lightCue: String?
        if let light = reading.light {
            if light.meanLuma < tuning.minMeanLuma {
                lightMet = false
                lightCue = ScanRules.lowLightCue
                lowLightNow = true
            } else if light.blownShare > tuning.maxBlownShare {
                lightMet = false
                lightCue = "Tilt to lose the glare"
            }
        }

        // The page photo is in hand: a sharp photo taken with the whole page
        // in view. From then on the page need not stay in view, nor the phone
        // stay still, for the scan to end well; the photo is already taken.
        let photoInHand = hasPagePhoto
        if photoInHand, photoInHandAt == nil { photoInHandAt = elapsed }

        var now: Set<ScanCheck> = []
        if pageMet || photoInHand { now.insert(.page) }
        if hasSharpStill { now.insert(.steady) }
        if depthGoodFrames >= tuning.depthFrames { now.insert(.depth) }
        if sideViews >= tuning.secondViewOthers { now.insert(.secondView) }
        if lightMet { now.insert(.light) }
        for check in now where firstMet[check] == nil {
            firstMet[check] = elapsed
        }
        met = now

        var needed: Set<ScanCheck> = [.page, .steady, .depth]
        if elapsed < tuning.lightPatienceSeconds { needed.insert(.light) }
        if secondViewAlways || (nonFlat && elapsed < tuning.secondViewPatienceSeconds) {
            needed.insert(.secondView)
        }
        required = needed

        // Hold to fill. Holding still over the page adds to the hold; moving
        // takes some back. Moving to the side for the second view, when the
        // page photo is already in hand, is asked for and costs nothing.
        let steadyNow = (lastMotionBlur ?? .infinity) <= tuning.sharpBlurPixels
        let needSide = needed.contains(.secondView) && !now.contains(.secondView) && hasSharpStill
        // The lens is still settling: the ring waits, neither filling nor
        // running back, but not for long.
        let focusing = pageMet && steadyNow && reading.softFocus && !photoInHand
            && focusWait < tuning.focusPatienceSeconds
        waitingForFocus = focusing
        if focusing {
            focusWait += dt
        } else if pageMet, steadyNow {
            held += dt
        } else if !needSide, !photoInHand {
            // With the page photo in hand, moving takes nothing back.
            held = max(0, held - dt * tuning.holdBackOff)
        }
        if !pageMet {
            pageLostSeconds += dt
        } else if !steadyNow, !focusing {
            movingSeconds += dt
        }
        // The ring. Before the page photo it is the steady hold. Once the
        // photo is in hand the hold has done its work, and the ring runs out
        // the short minimum time instead, so it never falls back.
        var holdShare = min(1, held / tuning.holdSeconds)
        if photoInHand {
            holdShare = max(holdShare, min(1, elapsed / tuning.minSeconds))
        }
        let unmet = needed.subtracting(now)

        // One instruction: the most important thing to do now.
        var cue: String?
        var cueSymbol: String?
        if tooNearNow {
            cue = "Move back a little"
        } else if photoInHand, !needSide, unmet.subtracting([.light]).isEmpty {
            // Photo taken and the page measured: nothing more to ask of the
            // hand. Only the light, or the last instant, is waited for.
            cue = lightMet ? "Hold still" : lightCue
        } else if !pageMet {
            cue = pageCue ?? "Point at the page"
        } else if needSide {
            cue = "Now move a little to the side"
            cueSymbol = "arrow.left.and.right"
        } else if !steadyNow, lastMotionBlur != nil {
            cue = "Too fast — hold still"
        } else if focusing {
            cue = "Focusing…"
            cueSymbol = "camera.metering.center.weighted"
        } else if holdShare >= 1, now.contains(.steady), now.contains(.depth), !lightMet {
            cue = lightCue
        } else {
            cue = "Hold still"
        }
        cue = cueHold.update(cue, time: reading.timestamp)
        if cue != lastCue {
            lastCue = cue
            if let cue, cues.count < 40 {
                cues.append(ScanCue(seconds: elapsed, text: cue))
            }
        }
        trace.add(reading, cue: nil, armed: nil)

        var snapshot = ScanScreen()
        snapshot.scanning = true
        snapshot.met = now
        snapshot.required = needed
        snapshot.cue = cue
        snapshot.cueSymbol = cueSymbol
        snapshot.fraction = needed.isEmpty ? 1 : Double(needed.count - unmet.count) / Double(needed.count)
        snapshot.holding = pageMet && steadyNow && !focusing
        snapshot.lowLight = lowLightNow
        // The ring stops short of full until every check is met as well.
        snapshot.progress = unmet.isEmpty && !tooNearNow ? holdShare : min(0.9, holdShare)

        var decision = ScanDecision.goOn
        // Good: every check met and either the page photo is in hand or the
        // hold is full. The hold alone used to be required as well, so a
        // scan with its sharp photo taken at 0.3 s still ran to the time
        // limit if the hand then moved or the page slipped to the edge.
        // Never while "Move back a little" stands: the time limit, or a press,
        // ends a scan that stays too near.
        let checksDone = unmet.isEmpty && elapsed >= tuning.minSeconds
            && (photoInHand || held >= tuning.holdSeconds)
        if ScanDistance.mayEndGood(checksDone: checksDone, tooNear: tooNearNow) {
            decision = .good
            snapshot.progress = 1
        } else if elapsed >= options.maxSeconds {
            decision = .timeLimit
        }
        return (snapshot, decision)
    }

    private var hasSharpStill: Bool {
        stills.contains { sharp($0) }
    }

    /// A sharp photo taken with the whole page in view.
    private var hasPagePhoto: Bool {
        stills.contains { sharp($0) && $0.pageInView }
    }

    /// Whether the page was in view on the frame nearest `timestamp`.
    private func pageWasInView(at timestamp: TimeInterval) -> Bool {
        var nearest: (gap: TimeInterval, met: Bool)?
        for entry in pageHistory {
            let gap = abs(entry.time - timestamp)
            if nearest == nil || gap < nearest!.gap { nearest = (gap, entry.met) }
        }
        // No frame yet, or none near: fall back on the latest reading.
        guard let nearest, nearest.gap <= 0.25 else { return met.contains(.page) && !hasPagePhoto }
        return nearest.met
    }

    /// True while the ring waits for the lens. Photos are not asked for then.
    private var waitingForFocus = false

    /// The page looks bent: the middle of the depth map is not one plane.
    private var nonFlat: Bool {
        guard let median = medianResidual else { return false }
        return median > tuning.nonFlatResidualMM
    }

    private var medianResidual: Float? {
        guard residuals.count >= 5 else { return nil }
        let sorted = residuals.sorted()
        return sorted[sorted.count / 2]
    }

    /// The sharpest photo by measurement, when at least two were measured:
    /// the narrowest edges; among near-equals the one with less motion, then
    /// the later. Otherwise the photo with the least motion; among near-equals,
    /// the latest. A photo whose motion is unknown loses to any whose is known.
    private var best: StillNote? {
        let measured = stills.filter { $0.edgeWidth != nil }
        if measured.count >= 2 {
            var chosen: StillNote?
            for still in measured {
                guard let current = chosen else {
                    chosen = still
                    continue
                }
                let a = current.edgeWidth ?? .infinity
                let b = still.edgeWidth ?? .infinity
                if b < a - tuning.edgeWidthTiePixels {
                    chosen = still
                } else if b <= a + tuning.edgeWidthTiePixels,
                          (still.blur ?? .infinity) <= (current.blur ?? .infinity) + tuning.blurTiePixels {
                    chosen = still
                }
            }
            return chosen
        }
        var chosen: StillNote?
        for still in stills {
            guard let current = chosen else {
                chosen = still
                continue
            }
            let a = current.blur ?? .infinity
            let b = still.blur ?? .infinity
            if b <= a + tuning.blurTiePixels { chosen = still }
        }
        return chosen
    }

    /// Distance to the side of the best photo's line of sight.
    private func sideways(_ position: SIMD3<Float>, from best: StillNote) -> Float {
        let offset = position - best.position
        let along = (offset * best.forward).sum()
        let side = offset - along * best.forward
        return (side * side).sum().squareRoot()
    }

    /// How many photos are far enough to the side of the best one.
    private var sideViews: Int {
        guard let best else { return 0 }
        return stills.filter { $0.index != best.index
            && sideways($0.position, from: best) >= tuning.secondViewBaselineMeters }.count
    }

    // MARK: Photos

    /// Whether to ask for a photo on this frame. `count` is the number asked
    /// for so far, `sinceLast` the time since the last request.
    public func wantsStill(count: Int, sinceLast: Double) -> Bool {
        guard count < tuning.maxStills, sinceLast >= tuning.stillGapSeconds else { return false }
        // A photo taken while the lens hunts would be soft.
        if waitingForFocus { return false }
        let steadyNow = (lastMotionBlur ?? .infinity) <= tuning.sharpBlurPixels
        let needSecondView = required.contains(.secondView) && !met.contains(.secondView)
        var newSideView = false
        if needSecondView, let best, let position = lastPosition {
            newSideView = sideways(position, from: best) >= tuning.secondViewBaselineMeters
        }
        if hasPagePhoto {
            // The page photo is in hand. Further photos are for the second
            // view; a few are taken anyway, as the fixed burst did.
            if newSideView { return true }
            return !options.steadyOnlyStills
                && count < tuning.fallbackStills && sinceLast >= tuning.fallbackGapSeconds
        }
        if steadyNow { return true }
        // Moving (or motion unknown): on a clock, and leave room for a steady moment.
        return !options.steadyOnlyStills
            && count < tuning.fallbackStills && sinceLast >= tuning.fallbackGapSeconds
    }

    /// What a photo's record gains from the run.
    public struct StillNoteResult: Equatable {
        /// The smear its motion would leave, photo pixels, when the motion is known.
        public var blurPixels: Float?
        /// Time from the scan's start.
        public var seconds: Double?
        /// Names of the checks met by then.
        public var checks: [String]
        public var distanceMeters: Double?
        public var pixelsPerMM: Double?
    }

    /// A photo arrived. `position` and `forward` are the camera's (forward need
    /// not be of unit length); `motion` is the camera's motion around the photo.
    public func noteStill(index: Int, timestamp: TimeInterval, position: SIMD3<Float>, forward: SIMD3<Float>,
                          exposure: TimeInterval, focalStillPixels: Float, stillWidth: Int, videoWidth: Int,
                          stillHeight: Int = 0, edgeWidth: Float? = nil,
                          motion: MotionSample?) -> StillNoteResult {
        if stillWidth > 0, videoWidth > 0 {
            stillScale = Float(stillWidth) / Float(videoWidth)
        }
        if stillWidth > 0, stillHeight > 0 {
            stillSize = (stillWidth, stillHeight)
        }
        var blur: Float?
        if let motion {
            // The photo's own focal length, so no scaling from the video's.
            let pixels = MotionSample.blurPixels(motion, exposure: exposure, focalVideoPixels: focalStillPixels,
                                                 stillScale: 1, distanceMeters: distance)
            if pixels.isFinite {
                blur = pixels
            }
        }
        var direction = forward
        let length = (forward * forward).sum().squareRoot()
        direction = length > 0 ? forward / length : SIMD3<Float>(0, 0, 1)
        stills.append(StillNote(index: index, position: position,
                                forward: direction, blur: blur, edgeWidth: edgeWidth,
                                pageInView: pageWasInView(at: timestamp)))
        stillRows.append(trace.count - 1)
        let seconds = startTime.map { timestamp - $0 }
        // Distance to the page when the photo came, and the photo's pixels to
        // the millimeter of paper there (focal length over distance).
        var meters: Double?
        var density: Double?
        if distanceKnown, distance > 0.05 {
            meters = Double(distance)
            if focalStillPixels > 0 { density = Double(focalStillPixels / (distance * 1000)) }
        }
        return StillNoteResult(blurPixels: blur, seconds: seconds,
                               checks: ScanCheck.allCases.filter { met.contains($0) }.map(\.rawValue),
                               distanceMeters: meters, pixelsPerMM: density)
    }

    // MARK: The summary

    /// `endedBy`: "good", "timeLimit", "user", "fixedBurst" or "interrupted".
    public func summary(endedBy: String) -> ScanSummary {
        // Photos may have arrived since the last frame.
        var final = met
        if hasSharpStill { final.insert(.steady) }
        if sideViews >= tuning.secondViewOthers { final.insert(.secondView) }
        if hasPagePhoto { final.insert(.page) }
        let checks = ScanCheck.allCases.map { check in
            ScanSummary.Check(name: check.rawValue, required: required.contains(check),
                              met: final.contains(check), firstMetSeconds: firstMet[check])
        }
        var missing = ScanCheck.allCases.filter { required.contains($0) && !final.contains($0) }.map(\.rawValue)
        // Every check met at the end, yet the scan did not end well: there
        // were sharp photos and the page was seen, but never both at once.
        if missing.isEmpty, options.endWhenGood, endedBy == "timeLimit", !hasPagePhoto {
            missing.append(ScanRules.holdName)
        }
        // Ended (not well) with "Move back a little" standing.
        if options.endWhenGood, endedBy != "good", tooNearNow {
            missing.insert(ScanRules.nearName, at: 0)
        }
        // No sharp photo although one was taken with the phone still: the
        // trouble was focus, not the hand.
        if missing.contains(ScanCheck.steady.rawValue),
           stills.contains(where: { $0.edgeWidth != nil && ($0.blur ?? .infinity) <= tuning.sharpBlurPixels }) {
            missing.append(ScanRules.focusName)
        }
        var summary = ScanSummary(durationSeconds: elapsed, endedBy: endedBy, checks: checks, missing: missing,
                                  cues: cues, bestStillIndex: best?.index,
                                  planeResidualMM: medianResidual.map { Double($0) },
                                  nonFlat: medianResidual == nil ? nil : nonFlat)
        summary.heldSeconds = held
        summary.pageLostSeconds = pageLostSeconds
        summary.movingSeconds = movingSeconds
        summary.pagePhotoSeconds = photoInHandAt
        if frames > 0 {
            summary.outlineSeenShare = Double(outlineFrames) / Double(frames)
        }
        if outlineFrames > 0 {
            summary.pageAreaShare = outlineAreaSum / Double(outlineFrames)
        }
        if focusWait > 0 { summary.focusWaitSeconds = focusWait }
        if !liveWidths.isEmpty {
            let sorted = liveWidths.sorted()
            summary.liveEdgeWidthBest = Double(sorted[0])
            summary.liveEdgeWidthMedian = Double(sorted[sorted.count / 2])
        }
        if !pixelsPerMMReadings.isEmpty {
            let sorted = pixelsPerMMReadings.sorted()
            summary.pagePixelsPerMM = Double(sorted[sorted.count / 2])
        }
        if lastImageCorners.count == 4, let size = stillSize {
            // Side lengths of the outline in photo pixels: the mean of each
            // pair of opposite sides.
            func side(_ a: Int, _ b: Int) -> Double {
                let dx = Double(lastImageCorners[a].x - lastImageCorners[b].x) * Double(size.width)
                let dy = Double(lastImageCorners[a].y - lastImageCorners[b].y) * Double(size.height)
                return (dx * dx + dy * dy).squareRoot()
            }
            let first = (side(0, 1) + side(2, 3)) / 2
            let second = (side(1, 2) + side(3, 0)) / 2
            summary.pageLongPixels = max(first, second)
            summary.pageShortPixels = min(first, second)
        }
        if let startTime {
            summary.trace = ScanTrace(start: startTime, idle: idleTrace, scan: trace, stillRows: stillRows,
                                      autoStartOn: autoStartOn ? true : nil)
        }
        summary.wait = wait
        return summary
    }
}

/// One cue as it was first shown, with its time from the scan's start.
public struct ScanCue: Equatable, Sendable {
    public var seconds: Double
    public var text: String

    public init(seconds: Double, text: String) {
        self.seconds = seconds
        self.text = text
    }
}

/// How a scan went, as the rules saw it. The app writes it into capture.json
/// (`scan`; docs/CAPTURE_FORMAT.md).
public struct ScanSummary {
    public struct Check: Equatable {
        public var name: String
        public var required: Bool
        public var met: Bool
        public var firstMetSeconds: Double?
    }

    public var durationSeconds: Double
    public var endedBy: String
    public var checks: [Check]
    public var missing: [String]
    public var cues: [ScanCue]
    public var bestStillIndex: Int?
    public var planeResidualMM: Double?
    public var nonFlat: Bool?
    public var heldSeconds: Double?
    public var pageLostSeconds: Double?
    public var movingSeconds: Double?
    public var pagePhotoSeconds: Double?
    public var outlineSeenShare: Double?
    public var pageAreaShare: Double?
    public var focusWaitSeconds: Double?
    public var liveEdgeWidthBest: Double?
    public var liveEdgeWidthMedian: Double?
    public var pagePixelsPerMM: Double?
    public var pageLongPixels: Double?
    public var pageShortPixels: Double?
    public var trace: ScanTrace?
    /// The wait before the scan (ScanIdle.wait), when the recorder gave it.
    public var wait: ScanWait?

    init(durationSeconds: Double, endedBy: String, checks: [Check], missing: [String], cues: [ScanCue],
         bestStillIndex: Int?, planeResidualMM: Double?, nonFlat: Bool?) {
        self.durationSeconds = durationSeconds
        self.endedBy = endedBy
        self.checks = checks
        self.missing = missing
        self.cues = cues
        self.bestStillIndex = bestStillIndex
        self.planeResidualMM = planeResidualMM
        self.nonFlat = nonFlat
    }
}

// MARK: - The trace

/// What the rules were fed, frame by frame: the readings of the last seconds
/// before the scan (`idle`, negative times) and of every frame of the scan
/// (`rows`), as numbers. With the photos' own records it is enough to replay the
/// scan through ScanIdle and ScanRun (see ScanReplayTests). Written into
/// capture.json as `scan.trace`; docs/CAPTURE_FORMAT.md describes it.
public struct ScanTrace: Codable, Equatable {
    /// The columns of each row, in order.
    public static let columns = [
        "t", "meters", "validShare", "residualMM", "outline", "extent", "edge",
        "degPerS", "mmPerS", "exposure", "focal", "stillScale", "luma", "blown",
        "soft", "near", "tracking", "coarseSeconds", "armed", "part",
    ]
    /// Readings before the scan kept: about a minute at ten a second, so that
    /// a long wait can be replayed whole (three seconds until version 0.10).
    public static let idleRows = 600
    /// Frames of the scan kept: twenty seconds at sixty a second.
    public static let maxRows = 1200

    public var columns: [String]
    /// Readings before the scan, oldest first.
    public var idle: [[Double?]]
    /// The live cue before the scan each time it changed: time, text.
    public var idleCues: [IdleCue]
    /// Every frame of the scan, from its first.
    public var rows: [[Double?]]
    /// For each photo noted, in order: the row of the last frame before it was
    /// noted (-1: before the first frame).
    public var stillRows: [Int]
    /// "Start by itself" was on before the scan; absent when it was off.
    public var autoStartOn: Bool?

    public struct IdleCue: Codable, Equatable {
        public var seconds: Double
        public var text: String
    }

    init(start: TimeInterval, idle: Recorder, scan: Recorder, stillRows: [Int], autoStartOn: Bool?) {
        columns = Self.columns
        self.idle = idle.rows(from: start)
        idleCues = idle.cueChanges(from: start)
        rows = scan.rows(from: start)
        self.stillRows = stillRows
        self.autoStartOn = autoStartOn
    }

    /// Keeps the latest readings, up to a limit.
    public struct Recorder: Equatable {
        public let limit: Int
        private var entries: [Entry] = []
        private var dropped = false

        struct Entry: Equatable {
            var time: TimeInterval
            var values: [Double?]
            var cue: String?
        }

        public init(limit: Int) {
            self.limit = limit
        }

        public var count: Int { entries.count }

        mutating func removeAll() {
            entries.removeAll()
        }

        /// One reading; `armed` only before a scan with "Start by itself" on.
        mutating func add(_ r: FrameReading, cue: String?, armed: Bool?) {
            func round(_ value: Float?, _ places: Double) -> Double? {
                guard let value, value.isFinite else { return nil }
                return (Double(value) * places).rounded() / places
            }
            func flag(_ value: Bool?) -> Double? { value.map { $0 ? 1 : 0 } }
            let outline: Double? = r.outline.map { $0.found ? (round($0.areaShare, 1000) ?? 0) : 0 }
            let values: [Double?] = [
                0,
                round(r.depth?.medianMeters, 10000),
                round(r.depth?.validShare, 1000),
                round(r.depth?.planeResidualMM, 100),
                outline,
                r.outline.flatMap { $0.found ? round($0.extentShare, 10000) : nil },
                r.outline.flatMap { $0.found ? flag($0.touchesEdge) : nil },
                round(r.motion?.angularDegreesPerSecond, 100),
                round(r.motion?.translationMMPerSecond, 100),
                (r.exposure * 1_000_000).rounded() / 1_000_000,
                round(r.focalVideoPixels, 10),
                round(r.stillScale, 10000),
                round(r.light?.meanLuma, 10),
                round(r.light?.blownShare, 1000),
                flag(r.softFocus),
                flag(r.nearLatched),
                flag(r.trackingNormal),
                r.resolutionCueSeconds > 0 ? (r.resolutionCueSeconds * 1000).rounded() / 1000 : 0,
                flag(armed),
                r.outline.flatMap { $0.found && $0.partOfLarger ? 1 : nil },
            ]
            entries.append(Entry(time: r.timestamp, values: values, cue: cue))
            if entries.count > limit {
                entries.removeFirst(entries.count - limit)
                dropped = true
            }
        }

        func rows(from start: TimeInterval) -> [[Double?]] {
            entries.map { entry in
                var values = entry.values
                values[0] = ((entry.time - start) * 10000).rounded() / 10000
                return values
            }
        }

        func cueChanges(from start: TimeInterval) -> [IdleCue] {
            var out: [IdleCue] = []
            var last: String?
            for entry in entries where entry.cue != last {
                last = entry.cue
                if let cue = entry.cue {
                    out.append(IdleCue(seconds: ((entry.time - start) * 10000).rounded() / 10000, text: cue))
                }
            }
            return out
        }
    }
}

extension ScanTrace {
    /// A row back as the reading it was made from (to the rounding it was
    /// written with). `time` is the row's own `t` plus `start`.
    public static func reading(_ row: [Double?], start: TimeInterval = 0) -> FrameReading {
        func value(_ name: String) -> Double? {
            guard let i = columns.firstIndex(of: name), i < row.count else { return nil }
            return row[i]
        }
        func float(_ name: String) -> Float? { value(name).map { Float($0) } }
        let time = (value("t") ?? 0) + start
        var depth: ScanDepthReading?
        if let valid = float("validShare") {
            depth = ScanDepthReading(validShare: valid, medianMeters: float("meters"), planeResidualMM: float("residualMM"))
        }
        var motion: MotionSample?
        if let degrees = float("degPerS"), let mm = float("mmPerS") {
            motion = MotionSample(timestamp: time, angularDegreesPerSecond: degrees, translationMMPerSecond: mm)
        }
        var light: LightReading?
        if let luma = float("luma"), let blown = float("blown") {
            light = LightReading(meanLuma: luma, blownShare: blown)
        }
        var outline: OutlineReading?
        if let area = float("outline") {
            outline = OutlineReading(found: area > 0, areaShare: area, touchesEdge: value("edge") == 1,
                                     extentShare: float("extent") ?? 0, partOfLarger: value("part") == 1)
        }
        return FrameReading(timestamp: time, trackingNormal: value("tracking") != 0,
                            exposure: value("exposure") ?? 0, focalVideoPixels: float("focal") ?? 0,
                            motion: motion, depth: depth, light: light, outline: outline,
                            stillScale: float("stillScale") ?? 2.1, softFocus: value("soft") == 1,
                            resolutionCueSeconds: value("coarseSeconds") ?? 0, nearLatched: value("near") == 1)
    }
}
