// "Scan until good": the live checks that decide when a scan has what it
// needs, the cue shown while it does not, and when to take a photo.
//
// The rules themselves are FlattenKit's (ScanRules.swift: ScanRun for one scan,
// ScanIdle before one), where they are tested and recorded scans replayed. This
// file measures (depth, light, sharpness, motion), holds the thresholds
// (ScanTuning), and turns the rules' answers into what the screen and
// capture.json need.
//
// Nothing here touches ARKit types beyond pixel buffers and simd matrices.
// ScanJudge and MotionTracker are used on the recorder's queue only; a
// ScanSnapshot is a value handed to the main thread for the screen.
//
// Every threshold in ScanTuning is an untuned guess. Each scan writes what it
// saw into capture.json (`scan`, and `motion` on each photo) so that they can
// be set from uploaded captures.

import CoreGraphics
import CoreVideo
import FlattenKit
import Foundation
import simd

// Moved to FlattenKit (ScanRules.swift) unchanged; the names stay (DepthReading
// is ScanDepthReading there, as FlattenKit has a DepthReading of its own).
typealias ScanCheck = FlattenKit.ScanCheck
typealias DepthReading = FlattenKit.ScanDepthReading
typealias LightReading = FlattenKit.LightReading
typealias MotionSample = FlattenKit.MotionSample
typealias OutlineReading = FlattenKit.OutlineReading
typealias SharpnessReading = FlattenKit.SharpnessReading
typealias FrameReading = FlattenKit.FrameReading
typealias ScanDecision = FlattenKit.ScanDecision
typealias ScanOptions = FlattenKit.ScanOptions
typealias ScanTrace = FlattenKit.ScanTrace
typealias ScanWait = FlattenKit.ScanWait

extension ScanCheck {
    /// Short name for the missing-checks line.
    var title: String {
        switch self {
        case .page: return "page in view"
        case .steady: return "sharp photo"
        case .depth: return "depth"
        case .secondView: return "second view"
        case .light: return "light"
        }
    }

    /// Name for a missing check as the capture records it. "hold" is not a
    /// check of its own: every check was met at the end, but no sharp photo
    /// was taken while the whole page was in view.
    static func title(forMissing name: String) -> String {
        if name == ScanJudge.holdName { return "a sharp photo of the whole page" }
        if name == ScanJudge.focusName { return "focus" }
        if name == ScanJudge.nearName { return "a safe distance from the page" }
        return ScanCheck(rawValue: name)?.title ?? name
    }

    /// SF Symbol for the row of lights.
    var symbol: String {
        switch self {
        case .page: return "doc"
        case .steady: return "hand.raised"
        case .depth: return "square.stack.3d.up"
        case .secondView: return "arrow.left.and.right"
        case .light: return "sun.max"
        }
    }
}

/// All untuned guesses; see the note at the top of the file.
enum ScanTuning {
    /// A scan never ends itself sooner than this, nor runs longer than `maxSeconds`.
    static let minSeconds: Double = 0.8
    static let maxSeconds: Double = 4.0
    /// After this long, poor light no longer holds the scan open; it becomes a warning.
    static let lightPatienceSeconds: Double = 2.0
    /// The flashlight is offered once the light has been too dark, steadily,
    /// this long.
    static let torchOfferPatienceSeconds: Double = 1.5
    /// How bright the flashlight shines, 0 to 1. Moderate, to limit the hot
    /// spot on glossy paper. An untuned guess: nobody has compared levels on
    /// a phone yet.
    static let torchLevel: Float = 0.5
    /// After this long, a bent page no longer holds the scan open for a second
    /// view, unless "Sharpen creases" is on (which uses it).
    static let secondViewPatienceSeconds: Double = 2.0

    /// Page found: this share of the middle of the depth map reads with high
    /// confidence, at a distance between these two.
    static let pageValidShare: Float = 0.6
    static let nearMeters: Float = 0.25
    static let farMeters: Float = 0.55

    /// A photo counts as sharp when its estimated smear is at most this many of
    /// its own pixels. The same limit decides "the phone is steady now".
    /// Was 2.5 in build 29: a hand moving 16-36 mm/s read 2.6-5.0 and never
    /// passed in 4 s. The 150 dpi page has one pixel per 2.3 photo pixels.
    static let sharpBlurPixels: Float = 4.0
    /// Two smears within this of each other count as equal; the later photo wins.
    static let blurTiePixels: Float = 0.25

    /// Measured sharpness: the width of the photo's edges, in its own pixels
    /// (see ScanMeasure.sharpness). A photo measured at or under this counts
    /// as sharp whatever the motion estimate says; one measured over it does
    /// not. Photos in the test set ran 1.4 to 3.4; a clean one is under 2.
    static let sharpEdgeWidthPixels: Float = 2.4
    /// A photo measured over this is soft whatever the motion estimate says.
    /// Between the two, the motion estimate decides: the measure reads a
    /// little wide on small or faint print, and must not hold up every scan.
    static let softEdgeWidthPixels: Float = 3.0
    /// Two measured widths within this of each other count as equal; the
    /// photo with less motion wins, then the later one.
    static let edgeWidthTiePixels: Float = 0.08
    /// The measure needs this many edge pixels, and counts as an edge pixel
    /// one whose brightness changes by this much (of 255) over `sharpnessSpan`.
    static let sharpnessMinEdges = 1500
    static let sharpnessEdgeStep: Int32 = 24
    static let sharpnessSpan = 8
    static let sharpnessTile = 128

    /// Focus, live: the video picture's edges are this much wider than the
    /// best seen on this page (a ratio, and at least `focusSlackPixels` more),
    /// or the lens is moving. The ring waits, for at most `focusPatienceSeconds`
    /// in one scan.
    static let focusSlack: Float = 1.3
    static let focusSlackPixels: Float = 0.3
    static let focusPatienceSeconds: Double = 1.5
    /// The live measure is taken at most this often.
    static let focusIntervalSeconds: Double = 0.2

    /// Fine print needs about this many photo pixels to the millimeter of
    /// paper (10 is 254 dpi). Under it, "Move closer" is said while the page
    /// spans less than `closerRoomShare` of the view and the phone is more
    /// than `closerBeyondMeters` away; in a scan, for `resolutionPatienceSeconds`.
    static let minPixelsPerMM: Float = 10
    static let closerRoomShare: Float = 0.80
    static let closerBeyondMeters: Float = 0.28
    /// Once "Move closer" stands for the page's pixels, it clears only at
    /// this much more than `minPixelsPerMM`, so it does not flicker.
    static let coarseClearFactor: Float = 1.05
    /// Once "Move back a little" stands, it clears only beyond this distance.
    /// While it stands a scan does not end "good" (ScanDistance.mayEndGood).
    static let nearClearMeters: Float = 0.27
    static let resolutionPatienceSeconds: Double = 1.5
    /// Before a scan the same cue stands this long, then gives way. It counts
    /// from when the cue was first said for the page: a clear shorter than
    /// `coarseGraceSeconds` (the distance or the page's span hovering at a
    /// limit) does not start it over.
    static let resolutionIdlePatienceSeconds: Double = 2.5
    static let coarseGraceSeconds: Double = 1.0

    /// Depth settled: this many frames with good depth and normal tracking.
    static let depthFrames = 30

    /// Second view: this many other photos at least this far to the side of the
    /// best one (the flattener's ParallaxRelief minOthers and minBaseline).
    static let secondViewOthers = 2
    static let secondViewBaselineMeters: Float = 0.006
    /// The page counts as bent when the middle of the depth map is this far from
    /// one plane (RMS, worst tenth of the readings dropped).
    static let nonFlatResidualMM: Float = 4.0

    /// Light: mean brightness of the middle of the picture (0–255) at least this,
    /// and at most this share of it blown out.
    static let minMeanLuma: Float = 60
    static let maxBlownShare: Float = 0.04

    /// Photos: at most this many; at least `stillGapSeconds` apart. Up to
    /// `fallbackStills` are taken on a clock (`fallbackGapSeconds`) even while
    /// the phone moves, so that a scan always has photos; the rest wait for a
    /// steady moment or a new side view.
    static let maxStills = 5
    static let fallbackStills = 3
    static let stillGapSeconds: Double = 0.3
    static let fallbackGapSeconds: Double = 0.8

    /// Hold to fill: the ring fills over this much time held still with the
    /// page in view (the scan's shortest length), and runs back at this share
    /// of real time while the phone moves.
    static var holdSeconds: Double { minSeconds }
    static let holdBackOff: Double = 0.5

    /// The page's outline, from Vision. A corner this near the view's edge
    /// (share of the view) means the page is not all in view. A page smaller
    /// than `outlineMinAreaShare` of the view is too far, if the phone is
    /// more than `outlineCloserBeyondMeters` from it and so can come closer.
    static let outlineEdgeMargin: Double = 0.02
    static let outlineMinAreaShare: Float = 0.30
    static let outlineCloserBeyondMeters: Float = 0.30

    /// Without an outline from Vision, the middle of the depth map counts as
    /// a sheet only if it lies this close to one plane (RMS, mm). A page,
    /// even folded or curled, is far nearer one plane than a sofa with a
    /// knee on it; `nonFlatResidualMM` is the much tighter "bent" mark.
    static let sheetPlaneResidualMM: Float = 12

    /// "Start by itself": the page seen, whole and still for this long,
    static let autoStartSeconds: Double = 0.6
    /// and not still approaching: the distance has not fallen by more than
    /// `settleFallMeters` over the last `settleWindowSeconds`. Without it the
    /// hand coming in after "Move closer" (beyond `closerBeyondMeters`) started
    /// the scan at the first good frame and carried on inside `nearMeters`.
    /// "Steady" alone allows about 2 cm/s of slide.
    static let settleWindowSeconds: Double = 0.5
    static let settleFallMeters: Float = 0.008

    /// A break in the page check shorter than this, with the phone still,
    /// does not start that hold over: Vision's outline flickers between the
    /// whole page, part of it and nothing. And with the phone still and the
    /// page outlined `autoStartFallbackSeconds`, it starts on the next
    /// reading with the page check met, so the wait is bounded.
    static let autoStartGraceSeconds: Double = 0.4
    static let autoStartFallbackSeconds: Double = 3.0
    /// After a scan, the next starts by itself only once a new page is in
    /// view (FlattenKit's PageChangeWatch): no page for `rearmLostSeconds`;
    /// the picture inside the outline unlike the scanned page's
    /// (PagePicture.difference over `rearmPictureDifference`) for
    /// `rearmPictureSeconds`, the outline where it was; the outline moved by
    /// `rearmMoveShare` of the picture or its area by `rearmAreaChange`, and
    /// settled there `rearmSettleSeconds`; or the phone moving
    /// `rearmMotionSeconds` on end, then still. Same-page and new-page
    /// pictures of the dev book spreads differ by 0.07–0.3 and 0.5–1.1.
    static let rearmLostSeconds: Double = 1.0
    static let rearmPictureDifference: Double = 0.45
    static let rearmPictureSeconds: Double = 0.5
    static let rearmMoveShare: Double = 0.08
    static let rearmAreaChange: Double = 0.25
    static let rearmSettleSeconds: Double = 1.0
    static let rearmMotionSeconds: Double = 0.7

    /// The shown hint goes from "Move closer" straight to "Move back a little",
    /// or back, only once the new one has stood this long (OppositeCueHold).
    /// The checks themselves are not held; only the words on the screen.
    static let cueFlipSeconds: Double = 0.4

    /// Used for the smear estimate until the first photo shows the real ratio
    /// of photo width to video width (4032 / 1920).
    static let defaultStillScale: Float = 2.1
    /// Distance assumed when depth gives none.
    static let defaultDistanceMeters: Float = 0.35

    /// The thresholds as FlattenKit's rules take them: every one set from here.
    static let rules: ScanRuleTuning = {
        var t = ScanRuleTuning()
        t.minSeconds = minSeconds
        t.lightPatienceSeconds = lightPatienceSeconds
        t.torchOfferPatienceSeconds = torchOfferPatienceSeconds
        t.secondViewPatienceSeconds = secondViewPatienceSeconds
        t.pageValidShare = pageValidShare
        t.nearMeters = nearMeters
        t.farMeters = farMeters
        t.sharpBlurPixels = sharpBlurPixels
        t.blurTiePixels = blurTiePixels
        t.sharpEdgeWidthPixels = sharpEdgeWidthPixels
        t.softEdgeWidthPixels = softEdgeWidthPixels
        t.edgeWidthTiePixels = edgeWidthTiePixels
        t.focusPatienceSeconds = focusPatienceSeconds
        t.minPixelsPerMM = minPixelsPerMM
        t.closerRoomShare = closerRoomShare
        t.closerBeyondMeters = closerBeyondMeters
        t.coarseClearFactor = coarseClearFactor
        t.nearClearMeters = nearClearMeters
        t.resolutionPatienceSeconds = resolutionPatienceSeconds
        t.resolutionIdlePatienceSeconds = resolutionIdlePatienceSeconds
        t.coarseGraceSeconds = coarseGraceSeconds
        t.depthFrames = depthFrames
        t.secondViewOthers = secondViewOthers
        t.secondViewBaselineMeters = secondViewBaselineMeters
        t.nonFlatResidualMM = nonFlatResidualMM
        t.minMeanLuma = minMeanLuma
        t.maxBlownShare = maxBlownShare
        t.maxStills = maxStills
        t.fallbackStills = fallbackStills
        t.stillGapSeconds = stillGapSeconds
        t.fallbackGapSeconds = fallbackGapSeconds
        t.holdSeconds = holdSeconds
        t.holdBackOff = holdBackOff
        t.outlineMinAreaShare = outlineMinAreaShare
        t.outlineCloserBeyondMeters = outlineCloserBeyondMeters
        t.sheetPlaneResidualMM = sheetPlaneResidualMM
        t.autoStartSeconds = autoStartSeconds
        t.autoStartGraceSeconds = autoStartGraceSeconds
        t.autoStartFallbackSeconds = autoStartFallbackSeconds
        t.rearmLostSeconds = rearmLostSeconds
        t.rearmPictureDifference = rearmPictureDifference
        t.rearmPictureSeconds = rearmPictureSeconds
        t.rearmMoveShare = rearmMoveShare
        t.rearmAreaChange = rearmAreaChange
        t.rearmSettleSeconds = rearmSettleSeconds
        t.rearmMotionSeconds = rearmMotionSeconds
        t.settleWindowSeconds = settleWindowSeconds
        t.settleFallMeters = settleFallMeters
        t.cueFlipSeconds = cueFlipSeconds
        t.defaultStillScale = defaultStillScale
        t.defaultDistanceMeters = defaultDistanceMeters
        return t
    }()

    static var record: [String: Double] {
        [
            "minSeconds": minSeconds,
            "maxSeconds": maxSeconds,
            "lightPatienceSeconds": lightPatienceSeconds,
            "secondViewPatienceSeconds": secondViewPatienceSeconds,
            "pageValidShare": Double(pageValidShare),
            "nearMeters": Double(nearMeters),
            "farMeters": Double(farMeters),
            "sharpBlurPixels": Double(sharpBlurPixels),
            "depthFrames": Double(depthFrames),
            "secondViewOthers": Double(secondViewOthers),
            "secondViewBaselineMeters": Double(secondViewBaselineMeters),
            "nonFlatResidualMM": Double(nonFlatResidualMM),
            "minMeanLuma": Double(minMeanLuma),
            "maxBlownShare": Double(maxBlownShare),
            "maxStills": Double(maxStills),
            "fallbackStills": Double(fallbackStills),
            "stillGapSeconds": stillGapSeconds,
            "fallbackGapSeconds": fallbackGapSeconds,
            "holdSeconds": holdSeconds,
            "holdBackOff": holdBackOff,
            "outlineEdgeMargin": outlineEdgeMargin,
            "outlineMinAreaShare": Double(outlineMinAreaShare),
            "outlineCloserBeyondMeters": Double(outlineCloserBeyondMeters),
            "autoStartSeconds": autoStartSeconds,
            "autoStartGraceSeconds": autoStartGraceSeconds,
            "autoStartFallbackSeconds": autoStartFallbackSeconds,
            "rearmLostSeconds": rearmLostSeconds,
            "rearmPictureDifference": rearmPictureDifference,
            "rearmPictureSeconds": rearmPictureSeconds,
            "rearmMoveShare": rearmMoveShare,
            "rearmAreaChange": rearmAreaChange,
            "rearmSettleSeconds": rearmSettleSeconds,
            "rearmMotionSeconds": rearmMotionSeconds,
            "settleWindowSeconds": settleWindowSeconds,
            "settleFallMeters": Double(settleFallMeters),
            "cueFlipSeconds": cueFlipSeconds,
            "sheetPlaneResidualMM": Double(sheetPlaneResidualMM),
            "sharpEdgeWidthPixels": Double(sharpEdgeWidthPixels),
            "edgeWidthTiePixels": Double(edgeWidthTiePixels),
            "sharpnessMinEdges": Double(sharpnessMinEdges),
            "sharpnessEdgeStep": Double(sharpnessEdgeStep),
            "sharpnessSpan": Double(sharpnessSpan),
            "sharpnessTile": Double(sharpnessTile),
            "focusSlack": Double(focusSlack),
            "focusSlackPixels": Double(focusSlackPixels),
            "focusPatienceSeconds": focusPatienceSeconds,
            "minPixelsPerMM": Double(minPixelsPerMM),
            "closerRoomShare": Double(closerRoomShare),
            "closerBeyondMeters": Double(closerBeyondMeters),
            "softEdgeWidthPixels": Double(softEdgeWidthPixels),
            "coarseClearFactor": Double(coarseClearFactor),
            "nearClearMeters": Double(nearClearMeters),
            "resolutionPatienceSeconds": resolutionPatienceSeconds,
            "resolutionIdlePatienceSeconds": resolutionIdlePatienceSeconds,
            "coarseGraceSeconds": coarseGraceSeconds
        ]
    }
}

/// What the screen shows. Built on the recorder's queue, delivered on main.
struct ScanSnapshot: Equatable {
    /// True while a scan is running; false for the live reading before one.
    var scanning = false
    var met: Set<ScanCheck> = []
    var required: Set<ScanCheck> = []
    /// The one instruction to show: what to do now.
    var cue: String?
    /// An SF Symbol to show beside it, or nil.
    var cueSymbol: String?
    /// Share of the required checks that are met, 0…1.
    var fraction: Double = 0
    /// The ring: how far the hold has come, 0…1. It rises while the phone is
    /// held still over the page, runs back while it moves, and is 1 when the
    /// scan is good.
    var progress: Double = 0
    /// The phone is still and the page is in view, this instant.
    var holding = false
    /// The light is too dark this instant, and the flashlight on offer
    /// (ScanScreen). `torchOffer` is set by the recorder, which knows the torch.
    var lowLight = false
    var torchOffer = false
    /// The page's outline in the camera view, if Vision sees one. Set by the
    /// recorder, not the judge.
    var outline: PageOutline?
    /// While a guided sweep runs: the arrow and the bar. Set by the recorder.
    var sweep: SweepCue? = nil
    /// Which way up the screen stood when the outline and the arrow were put
    /// into the view. The screen draws them only while it still stands so.
    var view: ViewOrientation = .portrait
}

extension ScanSnapshot {
    /// What the rules decided; the recorder adds the outline and the sweep.
    init(_ screen: ScanScreen) {
        self.init()
        scanning = screen.scanning
        met = screen.met
        required = screen.required
        cue = screen.cue
        cueSymbol = screen.cueSymbol
        fraction = screen.fraction
        progress = screen.progress
        holding = screen.holding
        lowLight = screen.lowLight
        torchOffer = screen.torchOffer
    }
}

/// The page's outline. Corners are 0…1 each way from the top-left, in order
/// round the page: in the camera picture as the sensor delivers it while the
/// page finder holds it, in the camera view once the recorder hands it to the
/// screen (ScanSnapshot.outline).
struct PageOutline: Equatable {
    var corners: [CGPoint]
    /// Share of the view the page covers.
    var areaShare: Double
    /// A corner is at the view's edge: the page is not all in view.
    var touchesEdge: Bool
}

// MARK: - Measurements

enum ScanMeasure {
    /// Reads the middle 60 % of a depth map, every fourth pixel each way.
    /// `confidence` is ARKit's map (0 low, 1 medium, 2 high), or nil.
    static func depth(_ depth: CVPixelBuffer, confidence: CVPixelBuffer?) -> DepthReading? {
        guard CVPixelBufferGetPixelFormatType(depth) == kCVPixelFormatType_DepthFloat32,
              !CVPixelBufferIsPlanar(depth) else { return nil }
        let width = CVPixelBufferGetWidth(depth)
        let height = CVPixelBufferGetHeight(depth)
        guard width >= 16, height >= 16 else { return nil }

        CVPixelBufferLockBaseAddress(depth, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depth, .readOnly) }
        guard let depthBase = CVPixelBufferGetBaseAddress(depth) else { return nil }
        let depthStride = CVPixelBufferGetBytesPerRow(depth)

        var confidenceBase: UnsafeRawPointer?
        var confidenceStride = 0
        var lockedConfidence: CVPixelBuffer?
        if let confidence,
           CVPixelBufferGetPixelFormatType(confidence) == kCVPixelFormatType_OneComponent8,
           !CVPixelBufferIsPlanar(confidence),
           CVPixelBufferGetWidth(confidence) == width,
           CVPixelBufferGetHeight(confidence) == height {
            CVPixelBufferLockBaseAddress(confidence, .readOnly)
            lockedConfidence = confidence
            if let base = CVPixelBufferGetBaseAddress(confidence) {
                confidenceBase = UnsafeRawPointer(base)
                confidenceStride = CVPixelBufferGetBytesPerRow(confidence)
            }
        }
        defer {
            if let lockedConfidence { CVPixelBufferUnlockBaseAddress(lockedConfidence, .readOnly) }
        }

        let x0 = width / 5, x1 = width - width / 5
        let y0 = height / 5, y1 = height - height / 5
        let step = 4
        let source = UnsafeRawPointer(depthBase)

        var us: [Float] = []
        var vs: [Float] = []
        var zs: [Float] = []
        us.reserveCapacity(2048)
        vs.reserveCapacity(2048)
        zs.reserveCapacity(2048)
        var total = 0
        var y = y0
        while y < y1 {
            var x = x0
            while x < x1 {
                total += 1
                let z = source.loadUnaligned(fromByteOffset: y * depthStride + x * MemoryLayout<Float32>.size,
                                             as: Float32.self)
                var sure = true
                if let confidenceBase {
                    sure = confidenceBase.load(fromByteOffset: y * confidenceStride + x, as: UInt8.self) >= 2
                }
                if sure, z.isFinite, z > 0.05, z < 3 {
                    us.append(Float(x))
                    vs.append(Float(y))
                    zs.append(z)
                }
                x += step
            }
            y += step
        }
        guard total > 0 else { return nil }
        var reading = DepthReading(validShare: Float(zs.count) / Float(total), medianMeters: nil, planeResidualMM: nil)
        guard zs.count >= 50 else { return reading }
        let sorted = zs.sorted()
        reading.medianMeters = sorted[sorted.count / 2]
        reading.planeResidualMM = planeResidualMM(us: us, vs: vs, zs: zs,
                                                  centerU: Float(width) / 2, centerV: Float(height) / 2)
        return reading
    }

    /// A plane seen by a pinhole camera has 1/z linear in the pixel position, so
    /// fit 1/z = a·u + b·v + c and turn what is left over back into millimeters.
    private static func planeResidualMM(us: [Float], vs: [Float], zs: [Float],
                                        centerU: Float, centerV: Float) -> Float? {
        let n = zs.count
        var suu = 0.0, suv = 0.0, su = 0.0, svv = 0.0, sv = 0.0
        var suw = 0.0, svw = 0.0, sw = 0.0
        for i in 0..<n {
            let u = Double(us[i] - centerU)
            let v = Double(vs[i] - centerV)
            let w = 1.0 / Double(zs[i])
            suu += u * u; suv += u * v; su += u
            svv += v * v; sv += v
            suw += u * w; svw += v * w; sw += w
        }
        let m = simd_double3x3(rows: [
            SIMD3<Double>(suu, suv, su),
            SIMD3<Double>(suv, svv, sv),
            SIMD3<Double>(su, sv, Double(n))
        ])
        let determinant = m.determinant
        guard determinant.isFinite, abs(determinant) > 1e-9 else { return nil }
        let solution = m.inverse * SIMD3<Double>(suw, svw, sw)
        guard solution.x.isFinite, solution.y.isFinite, solution.z.isFinite else { return nil }

        var squares: [Double] = []
        squares.reserveCapacity(n)
        for i in 0..<n {
            let u = Double(us[i] - centerU)
            let v = Double(vs[i] - centerV)
            let z = Double(zs[i])
            // d(z) ≈ −z² · d(1/z)
            let miss = (1.0 / z - (solution.x * u + solution.y * v + solution.z)) * z * z
            squares.append(miss * miss)
        }
        squares.sort()
        let kept = max(1, Int(Double(n) * 0.9))
        var sum = 0.0
        for i in 0..<kept { sum += squares[i] }
        let rms = (sum / Double(kept)).squareRoot() * 1000
        return rms.isFinite ? Float(rms) : nil
    }

    /// Brightness of the middle 60 % of a camera frame, from a sparse grid of
    /// its luma plane. Nil when the buffer is not the usual two-plane YCbCr.
    static func light(_ image: CVPixelBuffer) -> LightReading? {
        let format = CVPixelBufferGetPixelFormatType(image)
        let fullRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        guard fullRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              CVPixelBufferGetPlaneCount(image) >= 1 else { return nil }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(image, 0)
        let height = CVPixelBufferGetHeightOfPlane(image, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        guard width >= 64, height >= 64, stride >= width else { return nil }

        let x0 = width / 5, x1 = width - width / 5
        let y0 = height / 5, y1 = height - height / 5
        let stepX = max(1, (x1 - x0) / 48)
        let stepY = max(1, (y1 - y0) / 36)
        // Video range tops out at 235.
        let blownAt: UInt8 = fullRange ? 250 : 232
        let source = UnsafeRawPointer(base)
        var sum = 0
        var blown = 0
        var count = 0
        var y = y0
        while y < y1 {
            var x = x0
            while x < x1 {
                let value = source.load(fromByteOffset: y * stride + x, as: UInt8.self)
                sum += Int(value)
                if value >= blownAt { blown += 1 }
                count += 1
                x += stepX
            }
            y += stepY
        }
        guard count > 0 else { return nil }
        var mean = Float(sum) / Float(count)
        if !fullRange {
            mean = max(0, (mean - 16) * 255 / 219)
        }
        return LightReading(meanLuma: mean, blownShare: Float(blown) / Float(count))
    }
}

extension ScanMeasure {
    static let sharpnessMethod = "edgeWidth8"

    /// How wide the picture's edges are, in its own pixels: 1 is a step from
    /// one pixel to the next, and the measure tops out near `sharpnessSpan`.
    ///
    /// On every pixel that sits on a strong edge (its brightness changes by
    /// `sharpnessEdgeStep` over `sharpnessSpan` pixels) the square of that
    /// change is compared with the squares of the single-pixel steps inside
    /// it. A crisp edge makes the whole change in one step; a smeared one
    /// spreads it over many. The ratio does not depend on how dark the print
    /// is, and a blank page has no strong edges and gives nil.
    ///
    /// Read from a grid of full-resolution tiles over `corners` (the page, 0…1
    /// in this picture) or, without them, over the middle of the picture: a
    /// few hundred thousand pixels, a millisecond or two.
    static func sharpness(_ image: CVPixelBuffer, corners: [CGPoint] = [],
                          columns: Int = 6, rows: Int = 5,
                          tile: Int = ScanTuning.sharpnessTile) -> SharpnessReading? {
        let format = CVPixelBufferGetPixelFormatType(image)
        let fullRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        guard fullRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              CVPixelBufferGetPlaneCount(image) >= 1 else { return nil }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(image, 0)
        let height = CVPixelBufferGetHeightOfPlane(image, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let span = ScanTuning.sharpnessSpan
        guard columns > 0, rows > 0, tile > span * 2,
              width >= tile * 2, height >= tile * 2, stride >= width else { return nil }

        // Where to look: the page's bounding box, drawn in a little, or the
        // middle 60 % of the picture.
        var x0 = Double(width) * 0.2, x1 = Double(width) * 0.8
        var y0 = Double(height) * 0.2, y1 = Double(height) * 0.8
        let quad = corners.count == 4 ? corners : []
        if !quad.isEmpty {
            let xs = quad.map { Double($0.x) }, ys = quad.map { Double($0.y) }
            if let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(),
               maxX - minX > 0.15, maxY - minY > 0.15 {
                let insetX = (maxX - minX) * 0.06, insetY = (maxY - minY) * 0.06
                x0 = max(0, minX + insetX) * Double(width)
                x1 = min(1, maxX - insetX) * Double(width)
                y0 = max(0, minY + insetY) * Double(height)
                y1 = min(1, maxY - insetY) * Double(height)
            }
        }
        guard x1 - x0 >= Double(tile), y1 - y0 >= Double(tile) else { return nil }

        // Video range squeezes 0–255 into 16–235.
        let step = fullRange ? ScanTuning.sharpnessEdgeStep : ScanTuning.sharpnessEdgeStep * 219 / 255
        let source = UnsafeRawPointer(base)
        // [across, down]: sum of squared single steps, of squared span changes, count.
        var fine: [Double] = [0, 0]
        var coarse: [Double] = [0, 0]
        var count: [Int] = [0, 0]

        for row in 0..<rows {
            for column in 0..<columns {
                let cx = x0 + (x1 - x0) * (Double(column) + 0.5) / Double(columns)
                let cy = y0 + (y1 - y0) * (Double(row) + 0.5) / Double(rows)
                if !quad.isEmpty,
                   !contains(quad, x: cx / Double(width), y: cy / Double(height)) { continue }
                let left = max(0, min(width - tile, Int(cx) - tile / 2))
                let top = max(0, min(height - tile, Int(cy) - tile / 2))
                // Along x (direction 0) and along y (direction 1).
                for direction in 0..<2 {
                    let along = direction == 0 ? 1 : stride
                    let other = direction == 0 ? stride : 1
                    var sumFine: Int64 = 0
                    var sumCoarse: Int64 = 0
                    var edges = 0
                    for line in 0..<tile {
                        let start = top * stride + left + line * other
                        var position = 0
                        while position < tile - span {
                            let here = start + position * along
                            let a = Int32(source.load(fromByteOffset: here, as: UInt8.self))
                            let b = Int32(source.load(fromByteOffset: here + span * along, as: UInt8.self))
                            let change = b - a
                            if change >= step || change <= -step {
                                var steps: Int32 = 0
                                var before = a
                                for k in 1...span {
                                    let value = Int32(source.load(fromByteOffset: here + k * along, as: UInt8.self))
                                    let d = value - before
                                    steps += d * d
                                    before = value
                                }
                                sumFine += Int64(steps)
                                sumCoarse += Int64(change * change)
                                edges += 1
                            }
                            position += 1
                        }
                    }
                    fine[direction] += Double(sumFine)
                    coarse[direction] += Double(sumCoarse)
                    count[direction] += edges
                }
            }
        }

        let total = count[0] + count[1]
        guard total >= ScanTuning.sharpnessMinEdges else { return nil }
        func widthOf(_ direction: Int) -> Float? {
            guard count[direction] >= ScanTuning.sharpnessMinEdges / 4, fine[direction] > 0 else { return nil }
            let value = Float(coarse[direction] / fine[direction])
            return value.isFinite ? value : nil
        }
        let across = widthOf(0)
        let down = widthOf(1)
        guard let worst = [across, down].compactMap({ $0 }).max() else { return nil }
        return SharpnessReading(edgeWidthPixels: worst, across: across, down: down, edges: total)
    }

    /// Whether (x, y) lies inside the four-cornered shape.
    private static func contains(_ quad: [CGPoint], x: Double, y: Double) -> Bool {
        var inside = false
        var j = quad.count - 1
        for i in 0..<quad.count {
            let xi = Double(quad[i].x), yi = Double(quad[i].y)
            let xj = Double(quad[j].x), yj = Double(quad[j].y)
            if (yi > y) != (yj > y), x < (xj - xi) * (y - yi) / (yj - yi) + xi {
                inside.toggle()
            }
            j = i
        }
        return inside
    }
}

/// Turns consecutive camera poses into rates. Keeps the last second or so, so
/// that a photo's motion can be looked up by its timestamp.
struct MotionTracker {
    private var lastTime: TimeInterval?
    private var lastTransform = matrix_identity_float4x4
    private(set) var recent: [MotionSample] = []

    mutating func reset() {
        lastTime = nil
        recent.removeAll()
    }

    /// Returns the rates between the previous frame and this one, or nil for
    /// the first frame or a clock that went backwards.
    @discardableResult
    mutating func update(timestamp: TimeInterval, transform: simd_float4x4) -> MotionSample? {
        defer {
            lastTime = timestamp
            lastTransform = transform
        }
        guard let before = lastTime else { return nil }
        let dt = timestamp - before
        guard dt > 0.001, dt < 0.5 else {
            recent.removeAll()
            return nil
        }
        let a = lastTransform, b = transform
        let a0 = simd_make_float3(a.columns.0), a1 = simd_make_float3(a.columns.1), a2 = simd_make_float3(a.columns.2)
        let b0 = simd_make_float3(b.columns.0), b1 = simd_make_float3(b.columns.1), b2 = simd_make_float3(b.columns.2)
        // R = Aᵀ·B, element (i, j) = aᵢ · bⱼ. For the tiny turn between two
        // frames the cosine is 1 to within Float's precision, so the angle is
        // taken from the antisymmetric part (its sine) as well.
        let trace = simd_dot(a0, b0) + simd_dot(a1, b1) + simd_dot(a2, b2)
        let axis = 0.5 * SIMD3<Float>(simd_dot(a2, b1) - simd_dot(a1, b2),
                                      simd_dot(a0, b2) - simd_dot(a2, b0),
                                      simd_dot(a1, b0) - simd_dot(a0, b1))
        let angle = atan2(simd_length(axis), (trace - 1) / 2)
        let moved = simd_length(simd_make_float3(b.columns.3) - simd_make_float3(a.columns.3))
        guard angle.isFinite, moved.isFinite else { return nil }
        let sample = MotionSample(timestamp: timestamp,
                                  angularDegreesPerSecond: angle * 180 / .pi / Float(dt),
                                  translationMMPerSecond: moved * 1000 / Float(dt))
        recent.append(sample)
        while let first = recent.first, timestamp - first.timestamp > 1.5 {
            recent.removeFirst()
        }
        return sample
    }

    /// Mean of the last few samples: one frame's rate is noisy.
    var now: MotionSample? {
        let tail = recent.suffix(3)
        guard let last = tail.last else { return nil }
        let count = Float(tail.count)
        return MotionSample(timestamp: last.timestamp,
                            angularDegreesPerSecond: tail.reduce(0) { $0 + $1.angularDegreesPerSecond } / count,
                            translationMMPerSecond: tail.reduce(0) { $0 + $1.translationMMPerSecond } / count)
    }

    /// The motion around `timestamp`: the worst of the samples within a
    /// twentieth of a second, else the nearest one.
    func around(_ timestamp: TimeInterval) -> MotionSample? {
        guard !recent.isEmpty else { return nil }
        let near = recent.filter { abs($0.timestamp - timestamp) <= 0.05 }
        if !near.isEmpty {
            return MotionSample(timestamp: timestamp,
                                angularDegreesPerSecond: near.map(\.angularDegreesPerSecond).max() ?? 0,
                                translationMMPerSecond: near.map(\.translationMMPerSecond).max() ?? 0)
        }
        return recent.min { abs($0.timestamp - timestamp) < abs($1.timestamp - timestamp) }
    }

    /// Smear in photo pixels over one exposure. Turning smears by angle × focal
    /// length; sliding by (distance moved ÷ distance to the page) × focal length.
    /// (FlattenKit's MotionSample.blurPixels.)
    static func blurPixels(_ motion: MotionSample, exposure: TimeInterval, focalVideoPixels: Float,
                           stillScale: Float, distanceMeters: Float) -> Float {
        MotionSample.blurPixels(motion, exposure: exposure, focalVideoPixels: focalVideoPixels,
                                stillScale: stillScale, distanceMeters: distanceMeters)
    }
}


// MARK: - The judge

/// One scan's state: FlattenKit's ScanRun, fed the recorder's readings, and its
/// answers turned into the screen's snapshot and capture.json's record.
/// Recorder queue only.
final class ScanJudge {
    let options: ScanOptions
    var secondViewAlways: Bool { options.secondViewAlways }
    private let run: ScanRun

    /// Names recorded under `missing` beside the checks' own (ScanRules).
    static let holdName = ScanRules.holdName
    static let focusName = ScanRules.focusName
    static let nearName = ScanRules.nearName

    init(options: ScanOptions) {
        self.options = options
        run = ScanRun(options: options, tuning: ScanTuning.rules)
    }

    /// Whether a photo counts as sharp: by its measured edge width when that is
    /// clear, else by the smear its motion would leave.
    static func isSharp(edgeWidth: Float?, blur: Float?) -> Bool {
        ScanRules.isSharp(edgeWidth: edgeWidth, blur: blur, tuning: ScanTuning.rules)
    }

    /// Nearer than the lens and the depth sensor work. Once said, it stands
    /// until the phone is clearly beyond the limit.
    static func tooNear(_ meters: Float, latched: Bool) -> Bool {
        ScanRules.tooNear(meters, latched: latched, tuning: ScanTuning.rules)
    }

    /// For the guided sweep: the sharpest photo so far, whether there is a sharp
    /// one, and the distance to the page.
    var bestStillIndex: Int? { run.bestStillIndex }
    var hasSharpPhoto: Bool { run.hasSharpPhoto }
    var distanceMeters: Float { run.distanceMeters }
    /// The page's corners in the camera picture, as last seen in this scan.
    var pageImageCorners: [CGPoint] { run.pageImageCorners }

    /// The readings taken before the scan began, for `scan.trace`.
    func setIdleTrace(_ idle: ScanIdle) {
        run.setIdleTrace(idle.recent, autoStartOn: idle.autoStartEnabled, wait: idle.wait)
    }

    /// Takes one frame's readings; returns what to show and whether to end.
    func update(_ reading: FrameReading, cameraTransform: simd_float4x4) -> (snapshot: ScanSnapshot, decision: ScanDecision) {
        let outcome = run.update(reading, position: simd_make_float3(cameraTransform.columns.3))
        return (ScanSnapshot(outcome.screen), outcome.decision)
    }

    /// Whether to ask for a photo on this frame. `count` is the number asked
    /// for so far, `sinceLast` the time since the last request.
    func wantsStill(count: Int, sinceLast: Double) -> Bool {
        run.wantsStill(count: count, sinceLast: sinceLast)
    }

    /// A photo arrived. Returns what to write on its record.
    func noteStill(index: Int, timestamp: TimeInterval, transform: simd_float4x4, exposure: TimeInterval,
                   focalStillPixels: Float, stillWidth: Int, videoWidth: Int,
                   stillHeight: Int = 0, sharpness: SharpnessReading? = nil,
                   motion: MotionSample?) -> (motion: StillMotionRecord?, seconds: Double?, checks: [String],
                                              distanceMeters: Double?, pixelsPerMM: Double?) {
        let note = run.noteStill(index: index, timestamp: timestamp,
                                 position: simd_make_float3(transform.columns.3),
                                 forward: simd_make_float3(transform.columns.2),
                                 exposure: exposure, focalStillPixels: focalStillPixels,
                                 stillWidth: stillWidth, videoWidth: videoWidth, stillHeight: stillHeight,
                                 edgeWidth: sharpness?.edgeWidthPixels, motion: motion)
        var record: StillMotionRecord?
        if let motion, let pixels = note.blurPixels {
            record = StillMotionRecord(angularDegreesPerSecond: Double(motion.angularDegreesPerSecond),
                                       translationMMPerSecond: Double(motion.translationMMPerSecond),
                                       blurPixels: Double(pixels))
        }
        return (record, note.seconds, note.checks, note.distanceMeters, note.pixelsPerMM)
    }

    /// One plain sentence for a scan that ran out of time: what went wrong
    /// and what to do. `missing` is the record's list.
    static func problemSentence(missing: [String]) -> String {
        if missing.contains(nearName) {
            return "The phone was too close to the page. Hold it a little higher and try again."
        }
        if missing.contains(ScanCheck.page.rawValue) {
            return "I could not see the whole page. Point at it and try again."
        }
        if missing.contains(focusName) {
            return "The photo came out soft. Hold still a moment longer and try again."
        }
        if missing.contains(ScanCheck.steady.rawValue) || missing.contains(holdName) {
            return "The phone was moving. Hold it still and try again."
        }
        if missing.contains(ScanCheck.depth.rawValue) {
            return "I could not measure the page. Hold the phone a little higher and try again."
        }
        if missing.contains(ScanCheck.secondView.rawValue) {
            return "The page is bent. Move the phone a little to the side while it scans."
        }
        if missing.contains(ScanCheck.light.rawValue) {
            return "The light was poor. Add light, or tilt away from glare, and try again."
        }
        return "The scan ran out of time. Hold the phone still and try again."
    }

    /// `endedBy`: "good", "timeLimit", "user", "fixedBurst" or "interrupted".
    func makeRecord(endedBy: String) -> ScanRecord {
        let summary = run.summary(endedBy: endedBy)
        var record = ScanRecord(mode: options.mode,
                          endWhenGood: options.endWhenGood,
                          maxSeconds: options.endWhenGood ? options.maxSeconds : nil,
                          steadyOnlyStills: options.endWhenGood ? options.steadyOnlyStills : nil,
                          durationSeconds: summary.durationSeconds,
                          endedBy: summary.endedBy,
                          checks: summary.checks.map {
                              ScanCheckRecord(name: $0.name, required: $0.required, met: $0.met,
                                              firstMetSeconds: $0.firstMetSeconds)
                          },
                          missing: summary.missing,
                          cues: summary.cues.map { ScanCueRecord(seconds: $0.seconds, text: $0.text) },
                          bestStillIndex: summary.bestStillIndex,
                          planeResidualMM: summary.planeResidualMM,
                          nonFlat: summary.nonFlat,
                          thresholds: ScanTuning.record)
        record.heldSeconds = summary.heldSeconds
        record.pageLostSeconds = summary.pageLostSeconds
        record.movingSeconds = summary.movingSeconds
        record.pagePhotoSeconds = summary.pagePhotoSeconds
        record.autoStarted = options.autoStarted
        record.outlineSeenShare = summary.outlineSeenShare
        record.pageAreaShare = summary.pageAreaShare
        record.sharpnessMethod = ScanMeasure.sharpnessMethod
        record.focusWaitSeconds = summary.focusWaitSeconds
        record.liveEdgeWidthBest = summary.liveEdgeWidthBest
        record.liveEdgeWidthMedian = summary.liveEdgeWidthMedian
        record.pagePixelsPerMM = summary.pagePixelsPerMM
        record.pageLongPixels = summary.pageLongPixels
        record.pageShortPixels = summary.pageShortPixels
        record.trace = summary.trace
        record.wait = summary.wait
        return record
    }
}
