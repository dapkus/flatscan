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
import FlattenKit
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
    /// Before a scan the same cue stands this long, then gives way.
    static let resolutionIdlePatienceSeconds: Double = 4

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

    /// The shown hint goes from "Move closer" straight to "Move back a little",
    /// or back, only once the new one has stood this long (OppositeCueHold).
    /// The checks themselves are not held; only the words on the screen.
    static let cueFlipSeconds: Double = 0.4
    static func cueHold() -> OppositeCueHold {
        OppositeCueHold(first: "Move closer", second: "Move back a little", flipSeconds: cueFlipSeconds)
    }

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
            "autoStartSeconds": autoStartSeconds,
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
            "resolutionIdlePatienceSeconds": resolutionIdlePatienceSeconds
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
    /// While a guided sweep runs: the arrow and the bar. Set by the recorder.
    var sweep: SweepCue? = nil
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
    /// The larger of the outline's width and height, as a share of the view.
    var extentShare: Float = 0
    /// The page's corners in the camera picture as the sensor delivers it,
    /// 0…1 each way from its top-left, in order round the page. For choosing
    /// where to measure sharpness and for the page's size in pixels.
    var imageCorners: [CGPoint] = []
}

/// How sharp a picture is. `edgeWidthPixels` is the worse of the two directions.
struct SharpnessReading {
    var edgeWidthPixels: Float
    var across: Float?
    var down: Float?
    var edges: Int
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
    /// Photo width over video width, for turning the video's focal length
    /// into the photo's.
    var stillScale: Float = ScanTuning.defaultStillScale
    /// The lens is hunting, or the video picture is softer than it has been
    /// on this page. Set by the recorder.
    var softFocus: Bool = false
    /// Edge width of the video picture, in its pixels, when last measured.
    var liveEdgeWidth: Float? = nil
    /// Before a scan: how long "Move closer" has stood on account of the
    /// page's size in pixels. Set by the recorder.
    var resolutionCueSeconds: Double = 0
    /// "Move back a little" stood on the last reading. Set by the recorder,
    /// so the cue clears a little beyond where it began.
    var nearLatched: Bool = false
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
    /// After the page photo, ask for a guided sweep (see SweepGuide.swift), and
    /// whether its arrow is turned a quarter turn by hand.
    var sweep = false
    var sweepTurned = false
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
    /// The depth map has given a distance in this scan.
    private var distanceKnown = false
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

    /// Time the ring has waited for the lens in this scan.
    private var focusWait: Double = 0
    private var liveWidths: [Float] = []
    private var pixelsPerMMReadings: [Float] = []
    private var lastImageCorners: [CGPoint] = []
    private var stillSize: (width: Int, height: Int)?

    /// Recorded under `missing` when every check was met at the end but no
    /// sharp photo was taken with the whole page in view. `pageLostSeconds`
    /// and `movingSeconds` on the record say which it was.
    static let holdName = "hold"
    /// Recorded under `missing`, beside "steady", when the phone was held
    /// still enough but no photo came out sharp: focus, not motion.
    static let focusName = "focus"
    /// Recorded under `missing` when a scan that did not end well ended with
    /// "Move back a little" standing: the phone was too near the page.
    static let nearName = "near"
    /// "Move back a little" stood on the latest frame.
    private var tooNearNow = false
    /// Keeps the two distance cues from flipping back and forth on screen.
    private var cueHold = ScanTuning.cueHold()

    private struct StillNote {
        var index: Int
        var position: SIMD3<Float>
        var forward: SIMD3<Float>
        var blur: Float?
        /// Measured edge width, photo pixels. Nil when it could not be measured.
        var edgeWidth: Float?
        /// The whole page was in view on the frame nearest the photo.
        var pageInView = false

        /// Sharp by measurement when there is one, else by the motion estimate.
        var sharp: Bool { ScanJudge.isSharp(edgeWidth: edgeWidth, blur: blur) }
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

    init(options: ScanOptions) {
        self.options = options
    }

    /// Whether a photo counts as sharp: by its measured edge width when that is
    /// clear, else by the smear its motion would leave.
    static func isSharp(edgeWidth: Float?, blur: Float?) -> Bool {
        if let edgeWidth {
            if edgeWidth <= ScanTuning.sharpEdgeWidthPixels { return true }
            if edgeWidth > ScanTuning.softEdgeWidthPixels { return false }
        }
        return (blur ?? .infinity) <= ScanTuning.sharpBlurPixels
    }

    /// For the guided sweep: the sharpest photo so far, whether there is a sharp
    /// one, and the distance to the page.
    var bestStillIndex: Int? { best?.index }
    var hasSharpPhoto: Bool { hasSharpStill }
    var distanceMeters: Float { distance }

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

        if let outline = reading.outline, outline.found, outline.imageCorners.count == 4 {
            lastImageCorners = outline.imageCorners
        }
        if let live = reading.liveEdgeWidth, liveWidths.count < 200 {
            liveWidths.append(live)
        }
        if let density = Self.pixelsPerMM(reading), pixelsPerMMReadings.count < 400 {
            pixelsPerMMReadings.append(density)
        }

        let page = Self.pageState(reading, scanSeconds: elapsed)
        let pageMet = page.met
        // Too near holds the scan open, as a blocking cue: the page photo may be
        // in hand, but the depth now is not to be trusted. Photos taken now do
        // not count as page photos either (the page is not met).
        if let meters = reading.depth?.medianMeters {
            tooNearNow = Self.tooNear(meters, latched: reading.nearLatched)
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

        // The page photo is in hand: a sharp photo taken with the whole page
        // in view. From then on the page need not stay in view, nor the phone
        // stay still, for the scan to end well; the photo is already taken.
        let photoInHand = hasPagePhoto
        if photoInHand, photoInHandAt == nil { photoInHandAt = elapsed }

        var now: Set<ScanCheck> = []
        if pageMet || photoInHand { now.insert(.page) }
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
        // The lens is still settling: the ring waits, neither filling nor
        // running back, but not for long.
        let focusing = pageMet && steadyNow && reading.softFocus && !photoInHand
            && focusWait < ScanTuning.focusPatienceSeconds
        waitingForFocus = focusing
        if focusing {
            focusWait += dt
        } else if pageMet, steadyNow {
            held += dt
        } else if !needSide, !photoInHand {
            // With the page photo in hand, moving takes nothing back.
            held = max(0, held - dt * ScanTuning.holdBackOff)
        }
        if !pageMet {
            pageLostSeconds += dt
        } else if !steadyNow, !focusing {
            movingSeconds += dt
        }
        // The ring. Before the page photo it is the steady hold. Once the
        // photo is in hand the hold has done its work, and the ring runs out
        // the short minimum time instead, so it never falls back.
        var holdShare = min(1, held / ScanTuning.holdSeconds)
        if photoInHand {
            holdShare = max(holdShare, min(1, elapsed / ScanTuning.minSeconds))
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
        snapshot.holding = pageMet && steadyNow && !focusing
        // The ring stops short of full until every check is met as well.
        snapshot.progress = unmet.isEmpty && !tooNearNow ? holdShare : min(0.9, holdShare)

        var decision = ScanDecision.goOn
        // Good: every check met and either the page photo is in hand or the
        // hold is full. The hold alone used to be required as well, so a
        // scan with its sharp photo taken at 0.3 s still ran to the time
        // limit if the hand then moved or the page slipped to the edge.
        // Never while "Move back a little" stands: the time limit, or a press,
        // ends a scan that stays too near.
        let checksDone = unmet.isEmpty && elapsed >= ScanTuning.minSeconds
            && (photoInHand || held >= ScanTuning.holdSeconds)
        if ScanDistance.mayEndGood(checksDone: checksDone, tooNear: tooNearNow) {
            decision = .good
            snapshot.progress = 1
        } else if elapsed >= options.maxSeconds {
            decision = .timeLimit
        }
        return (snapshot, decision)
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
    static func pageState(_ reading: FrameReading, scanSeconds: Double? = nil) -> (met: Bool, cue: String?) {
        var depthMet = false
        var cue: String? = "Point at the page"
        var median: Float?
        if let depth = reading.depth, let meters = depth.medianMeters {
            median = meters
            if tooNear(meters, latched: reading.nearLatched) {
                cue = "Move back a little"
            } else if meters > ScanTuning.farMeters {
                cue = "Move closer"
            } else if depth.validShare >= ScanTuning.pageValidShare {
                if let residual = depth.planeResidualMM, residual <= ScanTuning.sheetPlaneResidualMM {
                    depthMet = true
                    cue = nil
                }
            }
        }
        if let outline = reading.outline, outline.found {
            if let meters = median, tooNear(meters, latched: reading.nearLatched) {
                return (false, "Move back a little")
            }
            if outline.touchesEdge {
                return (false, "Move back to show the whole page")
            }
            if let meters = median, meters > ScanTuning.farMeters {
                return (false, "Move closer")
            }
            // Not when the page already spans the view one way (a wide page):
            // coming closer would push it off the edge.
            if ScanDistance.asksCloserForArea(areaShare: outline.areaShare, extentShare: outline.extentShare,
                                              meters: median,
                                              minAreaShare: ScanTuning.outlineMinAreaShare,
                                              roomShare: ScanTuning.closerRoomShare,
                                              beyondMeters: ScanTuning.outlineCloserBeyondMeters) {
                return (false, "Move closer")
            }
            let patient: Bool
            if let scanSeconds {
                patient = scanSeconds < ScanTuning.resolutionPatienceSeconds
            } else {
                patient = reading.resolutionCueSeconds < ScanTuning.resolutionIdlePatienceSeconds
            }
            if patient, tooCoarse(reading) {
                return (false, "Move closer")
            }
            return (true, nil)
        }
        if reading.outline != nil, scanSeconds == nil, depthMet {
            // Vision is looking and sees no sheet, yet something flat fills
            // the view: an empty table, or a page too close to show its edges.
            return (false, "Show the whole page")
        }
        return (depthMet, cue)
    }

    /// Nearer than the lens and the depth sensor work. Once said, it stands
    /// until the phone is clearly beyond the limit.
    static func tooNear(_ meters: Float, latched: Bool) -> Bool {
        ScanDistance.tooNear(meters, latched: latched,
                             near: ScanTuning.nearMeters, clear: ScanTuning.nearClearMeters)
    }

    /// The page is small in the view, far enough to come closer, and has too
    /// few photo pixels to the millimeter for fine print. Once said
    /// (`resolutionCueSeconds` > 0) it clears a little above the limit.
    static func tooCoarse(_ reading: FrameReading) -> Bool {
        guard let outline = reading.outline, outline.found,
              outline.extentShare > 0, outline.extentShare < ScanTuning.closerRoomShare,
              let meters = reading.depth?.medianMeters, meters > ScanTuning.closerBeyondMeters,
              let density = pixelsPerMM(reading) else { return false }
        let limit = reading.resolutionCueSeconds > 0
            ? ScanTuning.minPixelsPerMM * ScanTuning.coarseClearFactor : ScanTuning.minPixelsPerMM
        return density < limit
    }

    /// Photo pixels to the millimeter of paper, for a page square to the
    /// camera at the depth map's median distance: focal length over distance.
    static func pixelsPerMM(_ reading: FrameReading) -> Float? {
        guard let meters = reading.depth?.medianMeters, meters > 0.05,
              reading.focalVideoPixels > 0, reading.stillScale > 0 else { return nil }
        let value = reading.focalVideoPixels * reading.stillScale / (meters * 1000)
        return value.isFinite ? value : nil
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

    private var hasSharpStill: Bool {
        stills.contains { $0.sharp }
    }

    /// A sharp photo taken with the whole page in view.
    private var hasPagePhoto: Bool {
        stills.contains { $0.sharp && $0.pageInView }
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
        return median > ScanTuning.nonFlatResidualMM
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
                if b < a - ScanTuning.edgeWidthTiePixels {
                    chosen = still
                } else if b <= a + ScanTuning.edgeWidthTiePixels,
                          (still.blur ?? .infinity) <= (current.blur ?? .infinity) + ScanTuning.blurTiePixels {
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

    /// The page's corners in the camera picture, as last seen in this scan.
    var pageImageCorners: [CGPoint] { lastImageCorners }

    // MARK: Photos

    /// Whether to ask for a photo on this frame. `count` is the number asked
    /// for so far, `sinceLast` the time since the last request.
    func wantsStill(count: Int, sinceLast: Double) -> Bool {
        guard count < ScanTuning.maxStills, sinceLast >= ScanTuning.stillGapSeconds else { return false }
        // A photo taken while the lens hunts would be soft.
        if waitingForFocus { return false }
        let steadyNow = (lastMotionBlur ?? .infinity) <= ScanTuning.sharpBlurPixels
        let needSecondView = required.contains(.secondView) && !met.contains(.secondView)
        var newSideView = false
        if needSecondView, let best, let position = lastPosition {
            newSideView = sideways(position, from: best) >= ScanTuning.secondViewBaselineMeters
        }
        if hasPagePhoto {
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
                   stillHeight: Int = 0, sharpness: SharpnessReading? = nil,
                   motion: MotionSample?) -> (motion: StillMotionRecord?, seconds: Double?, checks: [String],
                                              distanceMeters: Double?, pixelsPerMM: Double?) {
        if stillWidth > 0, videoWidth > 0 {
            stillScale = Float(stillWidth) / Float(videoWidth)
        }
        if stillWidth > 0, stillHeight > 0 {
            stillSize = (stillWidth, stillHeight)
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
                                forward: forward, blur: blur, edgeWidth: sharpness?.edgeWidthPixels,
                                pageInView: pageWasInView(at: timestamp)))
        let seconds = startTime.map { timestamp - $0 }
        // Distance to the page when the photo came, and the photo's pixels to
        // the millimeter of paper there (focal length over distance).
        var meters: Double?
        var density: Double?
        if distanceKnown, distance > 0.05 {
            meters = Double(distance)
            if focalStillPixels > 0 { density = Double(focalStillPixels / (distance * 1000)) }
        }
        return (record, seconds, ScanCheck.allCases.filter { met.contains($0) }.map(\.rawValue),
                meters, density)
    }

    // MARK: The record

    /// `endedBy`: "good", "timeLimit", "user", "fixedBurst" or "interrupted".
    func makeRecord(endedBy: String) -> ScanRecord {
        // Photos may have arrived since the last frame.
        var final = met
        if hasSharpStill { final.insert(.steady) }
        if sideViews >= ScanTuning.secondViewOthers { final.insert(.secondView) }
        if hasPagePhoto { final.insert(.page) }
        let checks = ScanCheck.allCases.map { check in
            ScanCheckRecord(name: check.rawValue, required: required.contains(check),
                            met: final.contains(check), firstMetSeconds: firstMet[check])
        }
        var missing = ScanCheck.allCases.filter { required.contains($0) && !final.contains($0) }.map(\.rawValue)
        // Every check met at the end, yet the scan did not end well: there
        // were sharp photos and the page was seen, but never both at once.
        if missing.isEmpty, options.endWhenGood, endedBy == "timeLimit", !hasPagePhoto {
            missing.append(Self.holdName)
        }
        // No sharp photo although one was taken with the phone still: the
        // trouble was focus, not the hand.
        // Ended (not well) with "Move back a little" standing.
        if options.endWhenGood, endedBy != "good", tooNearNow {
            missing.insert(Self.nearName, at: 0)
        }
        if missing.contains(ScanCheck.steady.rawValue),
           stills.contains(where: { $0.edgeWidth != nil && ($0.blur ?? .infinity) <= ScanTuning.sharpBlurPixels }) {
            missing.append(Self.focusName)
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
        record.pageLostSeconds = pageLostSeconds
        record.movingSeconds = movingSeconds
        record.pagePhotoSeconds = photoInHandAt
        record.autoStarted = options.autoStarted
        if frames > 0 {
            record.outlineSeenShare = Double(outlineFrames) / Double(frames)
        }
        if outlineFrames > 0 {
            record.pageAreaShare = outlineAreaSum / Double(outlineFrames)
        }
        record.sharpnessMethod = ScanMeasure.sharpnessMethod
        if focusWait > 0 { record.focusWaitSeconds = focusWait }
        if !liveWidths.isEmpty {
            let sorted = liveWidths.sorted()
            record.liveEdgeWidthBest = Double(sorted[0])
            record.liveEdgeWidthMedian = Double(sorted[sorted.count / 2])
        }
        if !pixelsPerMMReadings.isEmpty {
            let sorted = pixelsPerMMReadings.sorted()
            record.pagePixelsPerMM = Double(sorted[sorted.count / 2])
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
            record.pageLongPixels = max(first, second)
            record.pageShortPixels = min(first, second)
        }
        return record
    }

    // MARK: Before a scan

    /// The live reading shown before the shutter is pressed: page, distance,
    /// steadiness and light as they are this instant. Nothing is remembered.
    static func idleSnapshot(_ reading: FrameReading, autoStart: Bool = false) -> ScanSnapshot {
        var snapshot = ScanSnapshot()
        let page = pageState(reading, scanSeconds: nil)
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
