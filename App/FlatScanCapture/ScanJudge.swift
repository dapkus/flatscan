// "Scan until good": the live checks that decide when a scan has what it
// needs, the cue shown while it does not, and when to take a photo.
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
import Foundation
import simd

enum ScanCheck: String, CaseIterable {
    case page
    case steady
    case depth
    case secondView
    case light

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
    /// check of its own: every check was met, but the phone was never held
    /// still for long enough.
    static func title(forMissing name: String) -> String {
        if name == ScanJudge.holdName { return "a steady hold" }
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

    /// "Start by itself": the page seen, whole and still for this long.
    static let autoStartSeconds: Double = 0.6

    /// Used for the smear estimate until the first photo shows the real ratio
    /// of photo width to video width (4032 / 1920).
    static let defaultStillScale: Float = 2.1
    /// Distance assumed when depth gives none.
    static let defaultDistanceMeters: Float = 0.35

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
            "autoStartSeconds": autoStartSeconds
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
    /// The page's outline in the camera view, if Vision sees one. Set by the
    /// recorder, not the judge.
    var outline: PageOutline?
}

/// The page's outline as the screen draws it. Corners are in the camera view,
/// 0…1 each way from its top-left, in order round the page.
struct PageOutline: Equatable {
    var corners: [CGPoint]
    /// Share of the view the page covers.
    var areaShare: Double
    /// A corner is at the view's edge: the page is not all in view.
    var touchesEdge: Bool
}

/// What the page finder told the judge about one moment. `found` false means
/// Vision looked and saw no page.
struct OutlineReading {
    var found: Bool
    var areaShare: Float
    var touchesEdge: Bool
}

// MARK: - Measurements

struct DepthReading {
    /// Share of the sampled middle of the map that is valid and high-confidence.
    var validShare: Float
    var medianMeters: Float?
    /// Distance from one plane, mm (RMS, worst tenth dropped). Nil when too few readings.
    var planeResidualMM: Float?
}

struct LightReading {
    /// 0–255, whatever the buffer's range.
    var meanLuma: Float
    var blownShare: Float
}

struct MotionSample {
    var timestamp: TimeInterval
    var angularDegreesPerSecond: Float
    var translationMMPerSecond: Float
}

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
    static func blurPixels(_ motion: MotionSample, exposure: TimeInterval, focalVideoPixels: Float,
                           stillScale: Float, distanceMeters: Float) -> Float {
        let seconds = Float(max(0, min(exposure, 0.25)))
        let turning = motion.angularDegreesPerSecond * .pi / 180
        let sliding = motion.translationMMPerSecond / 1000 / max(0.1, distanceMeters)
        return (turning + sliding) * focalVideoPixels * stillScale * seconds
    }
}

// MARK: - The judge

/// What one video frame told the recorder.
struct FrameReading {
    var timestamp: TimeInterval
    var trackingNormal: Bool
    var exposure: TimeInterval
    /// fx of the video frame, in its pixels.
    var focalVideoPixels: Float
    var motion: MotionSample?
    var depth: DepthReading?
    var light: LightReading?
    /// Nil when the page finder is off or has no recent answer.
    var outline: OutlineReading? = nil
}

enum ScanDecision {
    case goOn
    case good
    case timeLimit
}

/// How a scan is to be run. Built on the main thread from the screen's settings.
struct ScanOptions {
    /// "auto": the scan as a user gets it. "manual": settings varied by hand.
    var mode = "auto"
    /// The scan ends itself when it is good. False: a fixed burst, as before;
    /// the judge then only watches, so that the capture still records the checks.
    var endWhenGood = true
    var maxSeconds = ScanTuning.maxSeconds
    /// Take photos only at steady moments (after the first), never on a clock.
    var steadyOnlyStills = false
    /// "Sharpen creases" is on: the second view is used, so it is always waited for.
    var secondViewAlways = false
    /// The scan started by itself, without a tap.
    var autoStarted = false
}

/// One scan's state. Recorder queue only.
final class ScanJudge {
    let options: ScanOptions
    var secondViewAlways: Bool { options.secondViewAlways }

    private var startTime: TimeInterval?
    private var elapsed: Double = 0
    private var depthGoodFrames = 0
    private var residuals: [Float] = []
    private var distance: Float = ScanTuning.defaultDistanceMeters
    private var stillScale: Float = ScanTuning.defaultStillScale
    private var lastMotionBlur: Float?
    private var met: Set<ScanCheck> = []
    private var required: Set<ScanCheck> = []
    private var firstMet: [ScanCheck: Double] = [:]
    private var cues: [ScanCueRecord] = []
    private var lastCue: String?
    /// Time held still with the page in view, less what moving took back.
    private var held: Double = 0
    private var lastFrameTime: TimeInterval?
    private var frames = 0
    private var outlineFrames = 0
    private var outlineAreaSum: Double = 0

    /// Recorded under `missing` when every check was met but the hold was not.
    static let holdName = "hold"

    private struct StillNote {
        var index: Int
        var position: SIMD3<Float>
        var forward: SIMD3<Float>
        var blur: Float?
    }
    private var stills: [StillNote] = []
    private var lastPosition: SIMD3<Float>?

    init(options: ScanOptions) {
        self.options = options
    }

    // MARK: Per frame

    /// Takes one frame's readings; returns what to show and whether to end.
    func update(_ reading: FrameReading, cameraTransform: simd_float4x4) -> (snapshot: ScanSnapshot, decision: ScanDecision) {
        let start: TimeInterval
        if let known = startTime {
            start = known
        } else {
            start = reading.timestamp
            startTime = start
        }
        elapsed = max(0, reading.timestamp - start)
        lastPosition = simd_make_float3(cameraTransform.columns.3)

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

        let page = Self.pageState(reading)
        let pageMet = page.met
        let pageCue = page.cue
        if let depth = reading.depth {
            if let median = depth.medianMeters {
                distance = median
            }
            if depth.validShare >= ScanTuning.pageValidShare, reading.trackingNormal {
                depthGoodFrames += 1
            }
            if let residual = depth.planeResidualMM {
                residuals.append(residual)
                if residuals.count > 15 { residuals.removeFirst() }
            }
        }

        if let motion = reading.motion {
            lastMotionBlur = MotionTracker.blurPixels(motion, exposure: reading.exposure,
                                                      focalVideoPixels: reading.focalVideoPixels,
                                                      stillScale: stillScale, distanceMeters: distance)
        } else {
            lastMotionBlur = nil
        }

        var lightMet = true
        var lightCue: String?
        if let light = reading.light {
            if light.meanLuma < ScanTuning.minMeanLuma {
                lightMet = false
                lightCue = "More light"
            } else if light.blownShare > ScanTuning.maxBlownShare {
                lightMet = false
                lightCue = "Tilt to lose the glare"
            }
        }

        var now: Set<ScanCheck> = []
        if pageMet { now.insert(.page) }
        if hasSharpStill { now.insert(.steady) }
        if depthGoodFrames >= ScanTuning.depthFrames { now.insert(.depth) }
        if sideViews >= ScanTuning.secondViewOthers { now.insert(.secondView) }
        if lightMet { now.insert(.light) }
        for check in now where firstMet[check] == nil {
            firstMet[check] = elapsed
        }
        met = now

        var needed: Set<ScanCheck> = [.page, .steady, .depth]
        if elapsed < ScanTuning.lightPatienceSeconds { needed.insert(.light) }
        if secondViewAlways || (nonFlat && elapsed < ScanTuning.secondViewPatienceSeconds) {
            needed.insert(.secondView)
        }
        required = needed

        // Hold to fill. Holding still over the page adds to the hold; moving
        // takes some back. Moving to the side for the second view, when the
        // page photo is already in hand, is asked for and costs nothing.
        let steadyNow = (lastMotionBlur ?? .infinity) <= ScanTuning.sharpBlurPixels
        let needSide = needed.contains(.secondView) && !now.contains(.secondView) && hasSharpStill
        if pageMet, steadyNow {
            held += dt
        } else if !needSide {
            held = max(0, held - dt * ScanTuning.holdBackOff)
        }
        let holdShare = min(1, held / ScanTuning.holdSeconds)
        let unmet = needed.subtracting(now)

        // One instruction: the most important thing to do now.
        var cue: String?
        var cueSymbol: String?
        if !pageMet {
            cue = pageCue ?? "Point at the page"
        } else if needSide {
            cue = "Now move a little to the side"
            cueSymbol = "arrow.left.and.right"
        } else if !steadyNow, lastMotionBlur != nil {
            cue = "Too fast — hold still"
        } else if holdShare >= 1, now.contains(.steady), now.contains(.depth), !lightMet {
            cue = lightCue
        } else {
            cue = "Hold still"
        }
        if cue != lastCue {
            lastCue = cue
            if let cue, cues.count < 40 {
                cues.append(ScanCueRecord(seconds: elapsed, text: cue))
            }
        }

        var snapshot = ScanSnapshot()
        snapshot.scanning = true
        snapshot.met = now
        snapshot.required = needed
        snapshot.cue = cue
        snapshot.cueSymbol = cueSymbol
        snapshot.fraction = needed.isEmpty ? 1 : Double(needed.count - unmet.count) / Double(needed.count)
        snapshot.holding = pageMet && steadyNow
        // The ring stops short of full until every check is met as well.
        snapshot.progress = unmet.isEmpty ? holdShare : min(0.9, holdShare)

        var decision = ScanDecision.goOn
        if unmet.isEmpty, elapsed >= ScanTuning.minSeconds, held >= ScanTuning.holdSeconds {
            decision = .good
            snapshot.progress = 1
        } else if elapsed >= options.maxSeconds {
            decision = .timeLimit
        }
        return (snapshot, decision)
    }

    /// Whether the page is in view, and what to say if it is not. With an
    /// outline from Vision: the page must be whole and not too small. Without
    /// one: something at a sane distance fills the middle of the depth map.
    static func pageState(_ reading: FrameReading) -> (met: Bool, cue: String?) {
        var depthMet = false
        var cue: String? = "Point at the page"
        var median: Float?
        if let depth = reading.depth, let meters = depth.medianMeters {
            median = meters
            if meters < ScanTuning.nearMeters {
                cue = "Move back"
            } else if meters > ScanTuning.farMeters {
                cue = "Move closer"
            } else if depth.validShare >= ScanTuning.pageValidShare {
                depthMet = true
                cue = nil
            }
        }
        if let outline = reading.outline, outline.found {
            if let meters = median, meters < ScanTuning.nearMeters {
                return (false, "Move back")
            }
            if outline.touchesEdge {
                return (false, "Move back to show the whole page")
            }
            if let meters = median, meters > ScanTuning.farMeters {
                return (false, "Move closer")
            }
            if outline.areaShare < ScanTuning.outlineMinAreaShare,
               (median ?? 1) > ScanTuning.outlineCloserBeyondMeters {
                return (false, "Move closer")
            }
            return (true, nil)
        }
        return (depthMet, cue)
    }

    /// One plain sentence for a scan that ran out of time: what went wrong
    /// and what to do. `missing` is the record's list.
    static func problemSentence(missing: [String]) -> String {
        if missing.contains(ScanCheck.page.rawValue) {
            return "I could not see the whole page. Point at it and try again."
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

    private var hasSharpStill: Bool {
        stills.contains { ($0.blur ?? .infinity) <= ScanTuning.sharpBlurPixels }
    }

    /// The page looks bent: the middle of the depth map is not one plane.
    private var nonFlat: Bool {
        guard let median = medianResidual else { return false }
        return median > ScanTuning.nonFlatResidualMM
    }

    private var medianResidual: Float? {
        guard residuals.count >= 5 else { return nil }
        let sorted = residuals.sorted()
        return sorted[sorted.count / 2]
    }

    /// The photo with the least motion; among near-equals, the latest. A photo
    /// whose motion is unknown loses to any whose motion is known.
    private var best: StillNote? {
        var chosen: StillNote?
        for still in stills {
            guard let current = chosen else {
                chosen = still
                continue
            }
            let a = current.blur ?? .infinity
            let b = still.blur ?? .infinity
            if b <= a + ScanTuning.blurTiePixels { chosen = still }
        }
        return chosen
    }

    /// Distance to the side of the best photo's line of sight.
    private func sideways(_ position: SIMD3<Float>, from best: StillNote) -> Float {
        let offset = position - best.position
        return simd_length(offset - simd_dot(offset, best.forward) * best.forward)
    }

    /// How many photos are far enough to the side of the best one.
    private var sideViews: Int {
        guard let best else { return 0 }
        return stills.filter { $0.index != best.index
            && sideways($0.position, from: best) >= ScanTuning.secondViewBaselineMeters }.count
    }

    // MARK: Photos

    /// Whether to ask for a photo on this frame. `count` is the number asked
    /// for so far, `sinceLast` the time since the last request.
    func wantsStill(count: Int, sinceLast: Double) -> Bool {
        guard count < ScanTuning.maxStills, sinceLast >= ScanTuning.stillGapSeconds else { return false }
        let steadyNow = (lastMotionBlur ?? .infinity) <= ScanTuning.sharpBlurPixels
        let needSecondView = required.contains(.secondView) && !met.contains(.secondView)
        var newSideView = false
        if needSecondView, let best, let position = lastPosition {
            newSideView = sideways(position, from: best) >= ScanTuning.secondViewBaselineMeters
        }
        if hasSharpStill {
            // The page photo is in hand. Further photos are for the second
            // view; a few are taken anyway, as the fixed burst did.
            if newSideView { return true }
            return !options.steadyOnlyStills
                && count < ScanTuning.fallbackStills && sinceLast >= ScanTuning.fallbackGapSeconds
        }
        if steadyNow { return true }
        // Moving (or motion unknown): on a clock, and leave room for a steady moment.
        return !options.steadyOnlyStills
            && count < ScanTuning.fallbackStills && sinceLast >= ScanTuning.fallbackGapSeconds
    }

    /// A photo arrived. Returns what to write on its record.
    func noteStill(index: Int, timestamp: TimeInterval, transform: simd_float4x4, exposure: TimeInterval,
                   focalStillPixels: Float, stillWidth: Int, videoWidth: Int,
                   motion: MotionSample?) -> (motion: StillMotionRecord?, seconds: Double?, checks: [String]) {
        if stillWidth > 0, videoWidth > 0 {
            stillScale = Float(stillWidth) / Float(videoWidth)
        }
        var blur: Float?
        var record: StillMotionRecord?
        if let motion {
            // The photo's own focal length, so no scaling from the video's.
            let pixels = MotionTracker.blurPixels(motion, exposure: exposure, focalVideoPixels: focalStillPixels,
                                                  stillScale: 1, distanceMeters: distance)
            if pixels.isFinite {
                blur = pixels
                record = StillMotionRecord(angularDegreesPerSecond: Double(motion.angularDegreesPerSecond),
                                           translationMMPerSecond: Double(motion.translationMMPerSecond),
                                           blurPixels: Double(pixels))
            }
        }
        var forward = simd_make_float3(transform.columns.2)
        let length = simd_length(forward)
        forward = length > 0 ? forward / length : SIMD3<Float>(0, 0, 1)
        stills.append(StillNote(index: index, position: simd_make_float3(transform.columns.3),
                                forward: forward, blur: blur))
        let seconds = startTime.map { timestamp - $0 }
        return (record, seconds, ScanCheck.allCases.filter { met.contains($0) }.map(\.rawValue))
    }

    // MARK: The record

    /// `endedBy`: "good", "timeLimit", "user", "fixedBurst" or "interrupted".
    func makeRecord(endedBy: String) -> ScanRecord {
        // Photos may have arrived since the last frame.
        var final = met
        if hasSharpStill { final.insert(.steady) }
        if sideViews >= ScanTuning.secondViewOthers { final.insert(.secondView) }
        let checks = ScanCheck.allCases.map { check in
            ScanCheckRecord(name: check.rawValue, required: required.contains(check),
                            met: final.contains(check), firstMetSeconds: firstMet[check])
        }
        var missing = ScanCheck.allCases.filter { required.contains($0) && !final.contains($0) }.map(\.rawValue)
        if missing.isEmpty, options.endWhenGood, endedBy != "good", held < ScanTuning.holdSeconds {
            missing.append(Self.holdName)
        }
        var record = ScanRecord(mode: options.mode,
                          endWhenGood: options.endWhenGood,
                          maxSeconds: options.endWhenGood ? options.maxSeconds : nil,
                          steadyOnlyStills: options.endWhenGood ? options.steadyOnlyStills : nil,
                          durationSeconds: elapsed,
                          endedBy: endedBy,
                          checks: checks,
                          missing: missing,
                          cues: cues,
                          bestStillIndex: best?.index,
                          planeResidualMM: medianResidual.map { Double($0) },
                          nonFlat: medianResidual == nil ? nil : nonFlat,
                          thresholds: ScanTuning.record)
        record.heldSeconds = held
        record.autoStarted = options.autoStarted
        if frames > 0 {
            record.outlineSeenShare = Double(outlineFrames) / Double(frames)
        }
        if outlineFrames > 0 {
            record.pageAreaShare = outlineAreaSum / Double(outlineFrames)
        }
        return record
    }

    // MARK: Before a scan

    /// The live reading shown before the shutter is pressed: page, distance,
    /// steadiness and light as they are this instant. Nothing is remembered.
    static func idleSnapshot(_ reading: FrameReading, autoStart: Bool = false) -> ScanSnapshot {
        var snapshot = ScanSnapshot()
        let page = pageState(reading)
        var distance = ScanTuning.defaultDistanceMeters
        if let depth = reading.depth, let median = depth.medianMeters {
            distance = median
            if page.met, reading.trackingNormal, depth.validShare >= ScanTuning.pageValidShare {
                snapshot.met.insert(.depth)
            }
        }
        if page.met { snapshot.met.insert(.page) }
        var steadyNow = false
        if let motion = reading.motion {
            let blur = MotionTracker.blurPixels(motion, exposure: reading.exposure,
                                                focalVideoPixels: reading.focalVideoPixels,
                                                stillScale: ScanTuning.defaultStillScale, distanceMeters: distance)
            steadyNow = blur <= ScanTuning.sharpBlurPixels
            if steadyNow { snapshot.met.insert(.steady) }
        }
        var lightCue: String?
        if let light = reading.light {
            if light.meanLuma < ScanTuning.minMeanLuma {
                lightCue = "More light"
            } else if light.blownShare > ScanTuning.maxBlownShare {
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
        } else {
            snapshot.cue = autoStart ? "Hold still to scan" : "Hold still, then tap"
        }
        snapshot.holding = page.met && steadyNow
        let unmet = snapshot.required.subtracting(snapshot.met)
        snapshot.fraction = Double(snapshot.required.count - unmet.count) / Double(snapshot.required.count)
        return snapshot
    }
}
