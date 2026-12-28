// Capture format v2 — see docs/CAPTURE_FORMAT.md.
//
// This file is the only place that knows the on-disk layout. It imports
// Foundation only: no ARKit, no AVFoundation, no simd. Callers hand it plain
// numbers and bytes that are already in the format's conventions:
//   - matrices row-major
//   - cameraToWorld in the format's camera space (+x right, +y down, +z forward)
//   - depth as tightly packed Float32 little-endian rows, meters, z-depth
//     (the writer stores it as UInt16, see `CaptureFormat.depthEncoding`)
//   - confidence as tightly packed UInt8 rows

import Foundation

enum CaptureSource: String, Codable {
    case arkit
    /// Written by an older build that recorded without ARKit. Never written
    /// now; kept so such captures still open and decode.
    case avfoundation
}

enum CaptureFormat {
    static let version = 2
    /// How depth files are stored: UInt16 little-endian, units of 0.05 mm,
    /// 0 for no reading. A quarter the size of Float32 once zipped.
    static let depthEncoding = "uint16_0.05mm"
    /// Stored units per meter in that encoding.
    static let depthUnitsPerMeter: Float32 = 20000

    /// The word capture.json uses for a thermal state.
    static func thermalStateName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
    static let manifestFileName = "capture.json"

    /// The phone's raw motion readings, one file per capture (see MotionLog.swift).
    static let motionFileName = "motion.bin"
    /// What the live outline did before and during the scan (LiveOutlineLog).
    static let liveOutlineFileName = "liveoutline.json"
    /// The numbers of one motion row, in order. Each is a Float64, little-endian,
    /// rows tightly packed, no header. `t` is seconds since boot (CMLogItem.timestamp,
    /// the same clock as ARFrame.timestamp, which depth and still `timestamp` carry
    /// unchanged); r = rotationRate (rad/s), a = userAcceleration (g), g = gravity (g),
    /// q = attitude quaternion.
    static let motionFields = ["t", "rx", "ry", "rz", "ax", "ay", "az",
                               "gx", "gy", "gz", "qw", "qx", "qy", "qz"]
    static let motionClock = "bootSeconds (ARFrame.timestamp)"
    static let motionEncoding = "float64le_rows"

    /// Little-endian Float64 bytes of `values` (rows of `motionFields.count`).
    static func motionData(_ values: [Double]) -> Data {
        var data = Data(capacity: values.count * 8)
        for value in values {
            var bits = value.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }
        return data
    }

    /// LiDAR is unreliable when the page is nearer than this.
    static let minimumReliableDepthMeters = 0.25
    /// A capture from farther than this gets a warning.
    static let maximumUsefulDepthMeters = 0.6
    /// A hand-held burst never moves this fast; a faster camera path means
    /// the pose is wrong.
    static let maximumPlausibleSpeedMetersPerSecond = 0.5

    static func depthFileName(_ index: Int) -> String { String(format: "depth_%04d.bin", index) }
    static func confidenceFileName(_ index: Int) -> String { String(format: "conf_%04d.bin", index) }
    static func previewFileName(_ index: Int) -> String { String(format: "preview_%04d.jpg", index) }
    static func imageFileName(_ index: Int) -> String { String(format: "image_%04d.jpg", index) }

    /// Why a camera's calibration (3×3 row-major) and pose (4×4) cannot be written
    /// to capture.json, or nil when they can. A number that is not finite would be
    /// written as a string that no reader takes for a number.
    static func unusableCameraReason(intrinsics: [Double], cameraToWorld: [Double]?) -> String? {
        if intrinsics.count != 9 || !intrinsics.allSatisfy({ $0.isFinite }) {
            return "its calibration is not all numbers"
        }
        if let pose = cameraToWorld, !pose.allSatisfy({ $0.isFinite }) {
            return "its pose is not all numbers"
        }
        if !(intrinsics[0] > 0) || !(intrinsics[4] > 0) {
            return "its focal length is not positive"
        }
        return nil
    }

    /// Reads capture.json as written: a number written as "NaN" or "Infinity"
    /// (see `CaptureWriter.finish`) is read back, not refused.
    static func manifestDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        return decoder
    }

    /// `<label>-<source>-<yyyyMMdd-HHmmss>` (local time). With no label (every
    /// scan but a Test sheets one) the first part is `scan`.
    static func folderName(label: String?, source: CaptureSource, date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "\(label ?? "scan")-\(source.rawValue)-\(formatter.string(from: date))"
    }

    /// `2026-12-11T21:50:00Z`
    static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    /// Converts tightly packed Float32 little-endian meters to the stored
    /// encoding: `round(meters × 20000)` as UInt16 little-endian. A reading
    /// that is not finite or not above zero becomes 0; anything past the top
    /// of the range (about 3.28 m) becomes 65535.
    static func uint16DepthData(fromFloat32 depth: Data) -> Data {
        let size = MemoryLayout<UInt32>.size
        let count = depth.count / size
        var bytes = [UInt8]()
        bytes.reserveCapacity(count * 2)
        depth.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<count {
                let bits = raw.loadUnaligned(fromByteOffset: i * size, as: UInt32.self)
                let meters = Float32(bitPattern: UInt32(littleEndian: bits))
                var units: UInt16 = 0
                if meters.isFinite, meters > 0 {
                    let scaled = (meters * depthUnitsPerMeter).rounded()
                    units = scaled >= 65535 ? 65535 : UInt16(scaled)
                }
                bytes.append(UInt8(units & 0xFF))
                bytes.append(UInt8(units >> 8))
            }
        }
        return Data(bytes)
    }
}

// MARK: - capture.json

struct DepthFrameRecord: Codable {
    var index: Int
    var timestamp: Double
    var depthFile: String
    var confidenceFile: String?
    var previewFile: String?
    var depthWidth: Int
    var depthHeight: Int
    /// 3×3 row-major: fx, 0, cx, 0, fy, cy, 0, 0, 1
    var intrinsics: [Double]
    var intrinsicsReferenceWidth: Int
    var intrinsicsReferenceHeight: Int
    /// 4×4 row-major, format camera space → world. nil when untracked.
    var cameraToWorld: [Double]?
    /// "normal", "limited", "notAvailable", or "none" (untracked source).
    var trackingState: String

    // Extra keys, outside the v1 core. Readers ignore unknown keys.
    var trackingStateReason: String?
    var exposureDuration: Double?
    var depthFiltered: Bool?
    var depthAccuracy: String?
    var depthQuality: String?

    init(index: Int,
         timestamp: Double,
         depthWidth: Int,
         depthHeight: Int,
         intrinsics: [Double],
         intrinsicsReferenceWidth: Int,
         intrinsicsReferenceHeight: Int,
         cameraToWorld: [Double]?,
         trackingState: String) {
        self.index = index
        self.timestamp = timestamp
        self.depthFile = CaptureFormat.depthFileName(index)
        self.confidenceFile = nil
        self.previewFile = nil
        self.depthWidth = depthWidth
        self.depthHeight = depthHeight
        self.intrinsics = intrinsics
        self.intrinsicsReferenceWidth = intrinsicsReferenceWidth
        self.intrinsicsReferenceHeight = intrinsicsReferenceHeight
        self.cameraToWorld = cameraToWorld
        self.trackingState = trackingState
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(index, forKey: .index)
        try c.encode(timestamp, forKey: .timestamp)
        try c.encode(depthFile, forKey: .depthFile)
        // Core optional keys are written as explicit null, as in the format doc.
        try c.encode(confidenceFile, forKey: .confidenceFile)
        try c.encode(previewFile, forKey: .previewFile)
        try c.encode(depthWidth, forKey: .depthWidth)
        try c.encode(depthHeight, forKey: .depthHeight)
        try c.encode(intrinsics, forKey: .intrinsics)
        try c.encode(intrinsicsReferenceWidth, forKey: .intrinsicsReferenceWidth)
        try c.encode(intrinsicsReferenceHeight, forKey: .intrinsicsReferenceHeight)
        try c.encode(cameraToWorld, forKey: .cameraToWorld)
        try c.encode(trackingState, forKey: .trackingState)
        try c.encodeIfPresent(trackingStateReason, forKey: .trackingStateReason)
        try c.encodeIfPresent(exposureDuration, forKey: .exposureDuration)
        try c.encodeIfPresent(depthFiltered, forKey: .depthFiltered)
        try c.encodeIfPresent(depthAccuracy, forKey: .depthAccuracy)
        try c.encodeIfPresent(depthQuality, forKey: .depthQuality)
    }
}

struct StillRecord: Codable {
    var index: Int
    var timestamp: Double
    var imageFile: String
    var imageWidth: Int
    var imageHeight: Int
    var intrinsics: [Double]
    var intrinsicsReferenceWidth: Int
    var intrinsicsReferenceHeight: Int
    var cameraToWorld: [Double]?
    /// Radial lookup table as delivered by AVCameraCalibrationData
    /// (`lensDistortionLookupTable`), else nil.
    var lensDistortionLookup: [Float]?
    /// `[x, y]` in pixels at the intrinsics reference size, else nil.
    var lensDistortionCenter: [Double]?

    // Extra keys, outside the v1 core.
    var inverseLensDistortionLookup: [Float]?
    var trackingState: String?
    var exposureDuration: Double?
    /// ARKit: how the phone was moving when the photo was taken,
    /// seconds from the scan's start, and the checks that were met by then.
    var motion: StillMotionRecord?
    var scanSeconds: Double?
    var checksMet: [String]?
    /// ARKit: how sharp the photo measured, or absent when it showed too
    /// little print to tell. Lens position (0 near … 1 far) and ISO when known.
    var sharpness: StillSharpnessRecord?
    var lensPosition: Double?
    /// ARKit: the flashlight when the photo was asked for: whether it was on
    /// (absent when the phone has none) and at what level, 0 to 1. Recorded
    /// only; the flattener does not read it.
    var torchOn: Bool?
    var torchLevel: Double?
    var iso: Double?
    /// ARKit: the camera's exposure offset (EV) when the photo was taken, if known.
    var exposureOffset: Double?
    /// ARKit, in a scan: distance to the page when the photo came (the depth
    /// map's median), and the photo's pixels to the millimeter of paper there.
    var distanceMeters: Double?
    var pixelsPerMM: Double?
    /// ARKit, a photo of a guided sweep: where the camera was, on the page's plane,
    /// from the page photo, mm: `[x, y]` along the page's long and short sides.
    var sweepOffsetMM: [Double]?
    /// The same as a distance, mm: how far from the page photo this one was taken.
    var sweepDistanceMM: Double?
    /// ARKit: set when some of the photo's camera numbers were not numbers and came
    /// from the video frame nearest in time: "lens", "pose" or "lens+pose"
    /// (FlattenKit's StillCamera). Absent for a photo with its own.
    var cameraFrom: String?

    init(index: Int,
         timestamp: Double,
         imageWidth: Int,
         imageHeight: Int,
         intrinsics: [Double],
         intrinsicsReferenceWidth: Int,
         intrinsicsReferenceHeight: Int,
         cameraToWorld: [Double]?,
         lensDistortionLookup: [Float]? = nil,
         lensDistortionCenter: [Double]? = nil) {
        self.index = index
        self.timestamp = timestamp
        self.imageFile = CaptureFormat.imageFileName(index)
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.intrinsics = intrinsics
        self.intrinsicsReferenceWidth = intrinsicsReferenceWidth
        self.intrinsicsReferenceHeight = intrinsicsReferenceHeight
        self.cameraToWorld = cameraToWorld
        self.lensDistortionLookup = lensDistortionLookup
        self.lensDistortionCenter = lensDistortionCenter
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(index, forKey: .index)
        try c.encode(timestamp, forKey: .timestamp)
        try c.encode(imageFile, forKey: .imageFile)
        try c.encode(imageWidth, forKey: .imageWidth)
        try c.encode(imageHeight, forKey: .imageHeight)
        try c.encode(intrinsics, forKey: .intrinsics)
        try c.encode(intrinsicsReferenceWidth, forKey: .intrinsicsReferenceWidth)
        try c.encode(intrinsicsReferenceHeight, forKey: .intrinsicsReferenceHeight)
        try c.encode(cameraToWorld, forKey: .cameraToWorld)
        try c.encode(lensDistortionLookup, forKey: .lensDistortionLookup)
        try c.encode(lensDistortionCenter, forKey: .lensDistortionCenter)
        try c.encodeIfPresent(inverseLensDistortionLookup, forKey: .inverseLensDistortionLookup)
        try c.encodeIfPresent(trackingState, forKey: .trackingState)
        try c.encodeIfPresent(exposureDuration, forKey: .exposureDuration)
        try c.encodeIfPresent(motion, forKey: .motion)
        try c.encodeIfPresent(scanSeconds, forKey: .scanSeconds)
        try c.encodeIfPresent(checksMet, forKey: .checksMet)
        try c.encodeIfPresent(sharpness, forKey: .sharpness)
        try c.encodeIfPresent(lensPosition, forKey: .lensPosition)
        try c.encodeIfPresent(torchOn, forKey: .torchOn)
        try c.encodeIfPresent(torchLevel, forKey: .torchLevel)
        try c.encodeIfPresent(iso, forKey: .iso)
        try c.encodeIfPresent(distanceMeters, forKey: .distanceMeters)
        try c.encodeIfPresent(pixelsPerMM, forKey: .pixelsPerMM)
        try c.encodeIfPresent(exposureOffset, forKey: .exposureOffset)
        try c.encodeIfPresent(sweepOffsetMM, forKey: .sweepOffsetMM)
        try c.encodeIfPresent(sweepDistanceMM, forKey: .sweepDistanceMM)
        try c.encodeIfPresent(cameraFrom, forKey: .cameraFrom)
    }
}

/// Measured sharpness of a photo: the width of its edges in its own pixels
/// (1 is crisp; lower is sharper), the worse of the two directions, by the
/// named method. `across` and `down` are the picture's x and y.
struct StillSharpnessRecord: Codable {
    var method: String
    var edgeWidthPixels: Double
    var across: Double?
    var down: Double?
    /// Edge pixels the measure rested on.
    var edges: Int
}

/// How the phone was moving when a photo was taken, from the motion tracking
/// of the video frames nearest in time.
struct StillMotionRecord: Codable {
    var angularDegreesPerSecond: Double
    var translationMMPerSecond: Double
    /// Estimated smear in the photo, in its own pixels, over the exposure.
    var blurPixels: Double
}

/// One check of a "scan until good" scan.
struct ScanCheckRecord: Codable {
    var name: String
    /// Whether the scan waited for it at the end.
    var required: Bool
    var met: Bool
    /// Seconds from the scan's start to when it was first met, if ever.
    var firstMetSeconds: Double?
}

struct ScanCueRecord: Codable {
    var seconds: Double
    var text: String
}

/// Extra, non-core block: how a "scan until good" scan went. For tuning the
/// thresholds from uploaded captures. The flattener reads `bestStillIndex` only.
struct ScanRecord: Codable {
    /// "auto": the scan as a user gets it. "manual": settings varied by hand.
    var mode: String
    /// False for a fixed burst; the checks are then recorded but decided nothing.
    var endWhenGood: Bool
    /// Only when `endWhenGood`: the time limit, and whether photos were taken
    /// at steady moments only.
    var maxSeconds: Double?
    var steadyOnlyStills: Bool?
    var durationSeconds: Double
    /// "good", "timeLimit", "user", "fixedBurst" or "interrupted".
    var endedBy: String
    var checks: [ScanCheckRecord]
    /// Names of the required checks not met at the end.
    var missing: [String]
    var cues: [ScanCueRecord]
    /// The sharpest photo: by measurement when two or more could be measured,
    /// else the one taken with the least motion. When the scan ended itself
    /// the page is made from it (see the manifest's `bestStillIndex`).
    var bestStillIndex: Int?
    /// Median distance of the surface from one plane while scanning, mm, and
    /// whether that counted as "not flat".
    var planeResidualMM: Double?
    var nonFlat: Bool?
    /// The thresholds in force, by name.
    var thresholds: [String: Double]
    /// Time held still with the page in view, less what moving took back.
    var heldSeconds: Double? = nil
    /// Time in the scan with the page not whole in view, and with the page
    /// in view but the phone moving too fast for a sharp photo.
    var pageLostSeconds: Double? = nil
    var movingSeconds: Double? = nil
    /// When a sharp photo taken with the whole page in view was first in
    /// hand. From then on the scan no longer needs the hand to stay still.
    var pagePhotoSeconds: Double? = nil
    /// Share of the scan's frames in which Vision saw the page's outline, and
    /// the mean share of the view it covered when seen.
    var outlineSeenShare: Double? = nil
    var pageAreaShare: Double? = nil
    /// The scan started by itself, without a tap.
    var autoStarted: Bool? = nil
    /// After a scan that ran out of time in Scan mode: "retake" or "keep",
    /// as the person chose. The capture is kept either way.
    var afterTimeLimit: String? = nil
    /// How photo sharpness was measured (see `StillSharpnessRecord`).
    var sharpnessMethod: String? = nil
    /// Time the ring waited for focus; the video picture's edge width, best
    /// and median over the scan, in video pixels.
    var focusWaitSeconds: Double? = nil
    var liveEdgeWidthBest: Double? = nil
    var liveEdgeWidthMedian: Double? = nil
    /// Photo pixels to the millimeter of paper (median over the scan), and
    /// the page outline's long and short sides in photo pixels.
    var pagePixelsPerMM: Double? = nil
    var pageLongPixels: Double? = nil
    var pageShortPixels: Double? = nil
    /// What the rules were fed, frame by frame, before and during the scan, so
    /// it can be replayed (FlattenKit's ScanTrace; docs/CAPTURE_FORMAT.md).
    var trace: ScanTrace? = nil
    /// The wait before the scan: how long from the page first outlined to the
    /// start, and how long each start condition was unmet (FlattenKit's
    /// ScanWait; docs/CAPTURE_FORMAT.md).
    var wait: ScanWait? = nil
}

/// Extra, non-core block: how crumpled the sheet looked while scanning
/// (FlattenKit's SheetCondition, measured on a few frames; see SheetWatch).
/// Recorded only; nothing acts on it yet.
struct SheetConditionRecord: Codable {
    /// Share of the blank paper's shading-gradient energy that runs 15-75
    /// degrees off the page's edges, and the mean such gradient (paper white
    /// per pixel of a 320-wide picture); medians over the last frames.
    var share: Double
    var off: Double
    /// RMS distance of the page's depth points from one plane, mm.
    var rms1: Double?
    /// "flat", "bent" or "crumpled".
    var verdict: String
    /// Frames measured in the scan, and how many of the last the medians are of.
    var frames: Int
    var medianOf: Int
}

/// Extra, non-core block: the guided sweep, when one was asked for: after the page
/// photo the phone slid across the page and a few photos were kept from places well
/// apart, for reading the paper's height by parallax later. Recorded only; the
/// flattener does not use it yet. See docs/CAPTURE_FORMAT.md.
struct SweepRecord: Codable {
    /// Always true when present: the scan asked for a sweep.
    var asked: Bool
    /// The largest distance between two kept photos on the page's plane, mm.
    var baselineMM: Double
    /// The way the person was asked to slide, a unit vector in page coordinates:
    /// x along the page's long side, y along its short side. Sign carries nothing.
    /// Nil when the sweep never began.
    var direction: [Double]?
    /// Photos of the sweep, the page photo included (0 when it never began).
    var stillCount: Int
    /// The photos span the baseline wanted (50 mm, 3 photos at least).
    var reached: Bool

    /// Why that way: "acrossCrease", "crossingFolds", "crumpled" or "longSide".
    var reason: String? = nil
    /// Turned a quarter turn by hand (Manual mode's "Turn arrow").
    var turned: Bool? = nil
    /// "outline": the page's own sides set the page axes. "camera": the page's
    /// outline was not seen; the picture's long axis stood for the long side.
    var pageAxes: String? = nil
    /// The page photo the sweep started from, and every photo of the sweep.
    var anchorStillIndex: Int? = nil
    var stillIndices: [Int]? = nil
    /// "reached", "full" (five photos), "time", "still" (the phone did not move),
    /// "tracking" (motion tracking lost), "user", "interrupted", or "notStarted".
    var endedBy: String? = nil
    /// When "notStarted": "noPhoto", "tracking" or "scanNotGood".
    var why: String? = nil
    /// Length of the sweep, s; farthest the phone went from the page photo, mm;
    /// the way the kept photos run (unit vector, page coordinates).
    var seconds: Double? = nil
    var movedMM: Double? = nil
    var movedDirection: [Double]? = nil
    /// Photos taken during the sweep but not kept (blurred, or too near another).
    var rejectedStills: Int? = nil
    /// The depth map's relief when the direction was chosen: RMS height from one
    /// plane (mm), and how much its slopes agreed in direction (0...1).
    var reliefMM: Double? = nil
    var coherence: Double? = nil
}

/// Extra, non-core block: ARKit's light estimate over the frames of a scan.
/// Recorded only; nothing acts on it. The photo's own exposure facts are on
/// each still (`exposureDuration`, `iso`, `exposureOffset`).
struct LightRecord: Codable {
    /// Median ambient intensity over the frames, lumens, and its extremes.
    var ambientIntensity: Double
    var ambientIntensityMin: Double
    var ambientIntensityMax: Double
    /// Median ambient colour temperature over the frames, kelvin.
    var ambientColorTemperature: Double
    /// Frames the numbers are over.
    var frames: Int

    /// From per-frame estimates; nil when there were none.
    static func summarize(intensities: [Double], temperatures: [Double]) -> LightRecord? {
        guard !intensities.isEmpty, intensities.count == temperatures.count else { return nil }
        func median(_ values: [Double]) -> Double {
            let s = values.sorted()
            let n = s.count
            return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
        }
        return LightRecord(ambientIntensity: median(intensities),
                           ambientIntensityMin: intensities.min() ?? 0,
                           ambientIntensityMax: intensities.max() ?? 0,
                           ambientColorTemperature: median(temperatures),
                           frames: intensities.count)
    }
}

/// Extra, non-core block: the live outline's log beside the capture
/// (`liveoutline.json`, FlattenKit's LiveOutlineLog): the page finder's readings
/// over the ten seconds before the scan and during it. Geometry and numbers only.
/// Recorded only; nothing in the flattening reads it.
struct LiveOutlineRecord: Codable {
    var file: String
    /// Readings kept, and those left out because the scan ran long.
    var reads: Int
    var dropped: Int
    var bytes: Int
}

/// Extra, non-core block: the page's outline as the person drew it, in a file
/// beside the capture (`outline_user.json`, FlattenKit's UserOutline). Written
/// after the capture, by Adjust edges; gone again after Reset.
struct UserOutlineRecord: Codable {
    var file: String
    /// The photo it was drawn on.
    var photo: String
    /// When, ISO 8601.
    var time: String
}

/// Extra, non-core block: the raw motion file beside the capture. Recorded
/// only; nothing reads it yet. Absent when the phone gave no motion.
struct MotionRecord: Codable {
    var file: String
    /// Samples a second asked for (the phone's real rate is in the timestamps).
    var requestedHz: Double
    var sampleCount: Int
    /// Names of the numbers of one row, in order.
    var fields: [String]
    var encoding: String
    var clock: String
}

/// Extra, non-core block recording how the capture was taken.
struct CaptureSettingsRecord: Codable {
    var burstSeconds: Double?
    var smoothedDepth: Bool?
    var previewWidth: Int?
    var videoFormat: String?
    /// ARKit: which high-resolution stills were kept: "first",
    /// "firstAndLast" or "all".
    var stillsMode: String?
    /// ARKit: "auto" or "manual", and whether the scan ended itself; if it
    /// did, `burstSeconds` is the time limit, not the length.
    var scanMode: String?
    var scanUntilGood: Bool?
    var steadyOnlyStills: Bool?
}

/// Extra, non-core block of numbers measured over the capture.
struct CaptureStatsRecord: Codable {
    /// Median over the depth frames of the centre pixel's depth.
    var medianCenterDepthMeters: Double?
    /// ARKit only: sum of the distances between consecutive depth frames'
    /// camera positions.
    var cameraPathMeters: Double?
    /// ARKit only: time from the first depth frame to the last.
    var burstDurationSeconds: Double?
}

struct CaptureManifest: Codable {
    var formatVersion: Int
    var source: CaptureSource
    /// Nil (left out of the file) unless Test sheets named the scan. The app no
    /// longer asks what the page looks like: the Mac session labels each scan
    /// from its photos, in the captures INDEX. Older captures have "flat",
    /// "trifold", … here, from a picker that was often left at "flat".
    var label: String?
    var notes: String
    var createdAt: String
    var deviceModel: String
    var systemVersion: String
    var depthFrames: [DepthFrameRecord]
    var stills: [StillRecord]

    // Extra keys, outside the v1 core.
    var settings: CaptureSettingsRecord?
    var warnings: [String]?
    var stats: CaptureStatsRecord?

    /// Format v2. Absent in v1 captures, where depth files are Float32.
    var depthEncoding: String?

    /// What the person said the paper is ("Letter", "A4", …, "other"). Nil when
    /// they did not say.
    var paper: String? = nil

    /// The app build that made the capture (the TestFlight build number), and
    /// whether "Sharpen creases" was on. For telling captures apart later;
    /// the flattener does not read them.
    var appBuild: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    /// The app's version number (0.26, …), beside the build.
    var appVersion: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    var sharpenCreases: Bool? = UserDefaults.standard.bool(forKey: "finePass")

    /// The phone's thermal state when the capture began: "nominal", "fair",
    /// "serious" or "critical". Recorded only, to tell later whether the depth
    /// sensor's scale error moves with a warm phone; the flattener does not
    /// read it.
    var thermalState: String? = CaptureFormat.thermalStateName(ProcessInfo.processInfo.thermalState)

    /// How the screen stood when the scan began: "portrait", "landscapeLeft" or
    /// "landscapeRight" (the app's interface orientation). Recorded only:
    /// depth, photos and poses are in the sensor's own frame however the phone
    /// is held, and the flattener does not read it.
    var interfaceOrientation: String? = ViewOrientation.current.rawValue

    /// ARKit captures. `bestStillIndex` repeats `scan.bestStillIndex` at the
    /// top level, where the flattener looks for it, when the scan ended itself.
    var scan: ScanRecord? = nil
    var bestStillIndex: Int? = nil

    /// ARKit captures: how crumpled the sheet looked (see SheetConditionRecord).
    var sheetCondition: SheetConditionRecord? = nil

    /// ARKit captures: the light as ARKit estimated it over the scan (see
    /// LightRecord). Recorded only; the flattener does not read it.
    var light: LightRecord? = nil

    /// What the person said the lighting was, from the Light picker of app
    /// versions before 0.4. Still read; the app no longer writes it. For
    /// evaluation only: the flattener never reads it.
    var lightLabel: String? = nil

    /// ARKit captures that asked for a guided sweep (see SweepRecord).
    var sweep: SweepRecord? = nil

    /// The document this scan was a page of, if any. Ids only; the flattener
    /// does not read it.
    var document: CaptureDocumentRef? = nil

    /// ARKit captures on a phone: the raw motion file (see MotionRecord). Recorded
    /// only; the flattener does not read it.
    var motion: MotionRecord? = nil

    /// ARKit captures: the live outline's log beside the capture (see
    /// LiveOutlineRecord). Recorded only; the flattener does not read it.
    var liveOutline: LiveOutlineRecord? = nil

    /// The page's outline drawn by hand, if any (see UserOutlineRecord). The
    /// flattener reads the file itself, not this entry.
    var userOutline: UserOutlineRecord? = nil

    /// The battery and the heat, at the photo and over the scan screen's session
    /// (FlattenKit's PowerRecord). Recorded only; the flattener does not read it.
    var power: PowerRecord? = nil

    /// Photos whose camera numbers were not all numbers: which, and what became of
    /// each (FlattenKit's StillFault). Absent when there were none.
    var stillFaults: [StillFault]? = nil
}

/// Which document a capture belonged to when it was scanned, and where.
struct CaptureDocumentRef: Codable {
    /// The document's id (see DocumentModel.swift).
    var id: String
    /// The page's place in the document when scanned, from 0.
    var page: Int
    /// The capture this one was scanned to take the place of, if any.
    var replaces: String? = nil
}

// MARK: - Writer

struct CaptureResult {
    var name: String
    var folderURL: URL
    var depthFrameCount: Int
    var stillCount: Int
    var warnings: [String]
    /// Set when capture.json itself could not be written.
    var error: String?
    /// "Scan until good" only.
    var scan: ScanRecord? = nil
    /// Files of the capture that could not be written, and whether any of
    /// those failures (capture.json included) was a full disk.
    var writeFailures = 0
    var outOfSpace = false
}

enum CaptureWriterError: Error, LocalizedError {
    case cannotCreateFolder(String)

    var errorDescription: String? {
        switch self {
        case .cannotCreateFolder(let reason): return "Cannot create capture folder: \(reason)"
        }
    }
}

/// Writes one capture folder. All file I/O happens on a private serial queue;
/// every method may be called from any thread and returns at once.
final class CaptureWriter {
    let name: String
    let folderURL: URL

    private let queue = DispatchQueue(label: "com.flatscan.capture.writer", qos: .userInitiated)
    // Touched only on `queue`.
    private var manifest: CaptureManifest
    private var warnings: [String] = []
    /// Valid centre-pixel depths (meters) of the depth frames written so far.
    private var centerDepths: [Double] = []
    private var finished = false
    private var writeFailures = 0
    private var outOfSpace = false

    init(root: URL,
         source: CaptureSource,
         label: String?,
         notes: String,
         paper: String? = nil,
         deviceModel: String,
         systemVersion: String,
         settings: CaptureSettingsRecord?,
         now: Date = Date()) throws {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            throw CaptureWriterError.cannotCreateFolder(error.localizedDescription)
        }

        // The folder name has one-second resolution. If it is taken, step the
        // name forward a second rather than invent a suffix.
        var stamp = now
        var candidate = CaptureFormat.folderName(label: label, source: source, date: stamp)
        var attempts = 0
        while fm.fileExists(atPath: root.appendingPathComponent(candidate).path) {
            attempts += 1
            if attempts > 600 {
                throw CaptureWriterError.cannotCreateFolder("no free folder name")
            }
            stamp = stamp.addingTimeInterval(1)
            candidate = CaptureFormat.folderName(label: label, source: source, date: stamp)
        }
        let folder = root.appendingPathComponent(candidate, isDirectory: true)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        } catch {
            throw CaptureWriterError.cannotCreateFolder(error.localizedDescription)
        }

        self.name = candidate
        self.folderURL = folder
        self.manifest = CaptureManifest(
            formatVersion: CaptureFormat.version,
            source: source,
            label: label,
            notes: notes,
            createdAt: CaptureFormat.isoString(now),
            deviceModel: deviceModel,
            systemVersion: systemVersion,
            depthFrames: [],
            stills: [],
            settings: settings,
            warnings: nil,
            depthEncoding: CaptureFormat.depthEncoding,
            paper: paper)
    }

    /// - Parameters:
    ///   - depth: `depthWidth × depthHeight` Float32 LE values, rows tightly packed.
    ///     Converted to `CaptureFormat.depthEncoding` on the writer queue.
    ///   - confidence: `depthWidth × depthHeight` UInt8 values, or nil.
    ///   - preview: produces JPEG bytes; runs on the writer queue. nil for none.
    func addDepthFrame(_ frame: DepthFrameRecord,
                       depth: Data,
                       confidence: Data?,
                       preview: (() -> Data?)?) {
        queue.async {
            guard !self.finished else { return }
            var record = frame
            let pixels = record.depthWidth * record.depthHeight
            guard pixels > 0, depth.count == pixels * MemoryLayout<Float32>.size else {
                self.warnings.append("depth frame \(record.index): \(depth.count) bytes does not match \(record.depthWidth)x\(record.depthHeight); dropped")
                return
            }
            record.depthFile = CaptureFormat.depthFileName(record.index)
            let stored = CaptureFormat.uint16DepthData(fromFloat32: depth)
            guard self.write(stored, to: record.depthFile) else { return }
            if let center = Self.centerDepthMeters(depth, width: record.depthWidth, height: record.depthHeight) {
                self.centerDepths.append(center)
            }

            record.confidenceFile = nil
            if let confidence {
                if confidence.count == pixels {
                    let fileName = CaptureFormat.confidenceFileName(record.index)
                    if self.write(confidence, to: fileName) {
                        record.confidenceFile = fileName
                    }
                } else {
                    self.warnings.append("depth frame \(record.index): confidence size mismatch; omitted")
                }
            }

            record.previewFile = nil
            if let preview {
                if let jpeg = preview() {
                    let fileName = CaptureFormat.previewFileName(record.index)
                    if self.write(jpeg, to: fileName) {
                        record.previewFile = fileName
                    }
                } else {
                    self.warnings.append("depth frame \(record.index): preview could not be encoded; omitted")
                }
            }
            self.manifest.depthFrames.append(record)
        }
    }

    /// - Parameter image: produces JPEG bytes in sensor orientation; runs on
    ///   the writer queue.
    func addStill(_ still: StillRecord, image: @escaping () -> Data?) {
        queue.async {
            guard !self.finished else { return }
            var record = still
            record.imageFile = CaptureFormat.imageFileName(record.index)
            guard let jpeg = image() else {
                self.warnings.append("still \(record.index): image could not be encoded; dropped")
                return
            }
            guard self.write(jpeg, to: record.imageFile) else { return }
            self.manifest.stills.append(record)
        }
    }

    func addWarning(_ text: String) {
        queue.async { self.warnings.append(text) }
    }

    /// Stores how a "scan until good" scan went. Call before `finish`.
    func setScan(_ scan: ScanRecord) {
        queue.async {
            guard !self.finished else { return }
            self.manifest.scan = scan
        }
    }

    /// Stores how crumpled the sheet looked. Call before `finish`.
    func setSheetCondition(_ record: SheetConditionRecord) {
        queue.async {
            guard !self.finished else { return }
            self.manifest.sheetCondition = record
        }
    }

    /// Stores how the guided sweep went. Call before `finish`.
    func setSweep(_ record: SweepRecord) {
        queue.async {
            guard !self.finished else { return }
            self.manifest.sweep = record
        }
    }

    /// Stores the light estimate over the scan. Call before `finish`.
    func setLight(_ record: LightRecord) {
        queue.async {
            guard !self.finished else { return }
            self.manifest.light = record
        }
    }

    /// Stores the battery and heat readings. Call before `finish`.
    func setPower(_ record: PowerRecord) {
        queue.async {
            guard !self.finished else { return }
            self.manifest.power = record
        }
    }

    /// Notes a photo whose camera numbers were not all numbers. Call before `finish`.
    func addStillFault(_ fault: StillFault) {
        queue.async {
            guard !self.finished else { return }
            self.manifest.stillFaults = (self.manifest.stillFaults ?? []) + [fault]
        }
    }

    /// Stores the motion readings (`MotionLog.stop()`'s numbers) as motion.bin and
    /// names the file in capture.json. Nothing is written for no samples, or when
    /// the file cannot be written. Call before `finish`.
    func setMotion(_ values: [Double]) {
        queue.async {
            guard !self.finished else { return }
            let width = CaptureFormat.motionFields.count
            let count = values.count / width
            guard count > 0 else { return }
            let data = CaptureFormat.motionData(Array(values.prefix(count * width)))
            guard self.write(data, to: CaptureFormat.motionFileName) else { return }
            self.manifest.motion = MotionRecord(file: CaptureFormat.motionFileName,
                                                requestedHz: MotionLog.requestedHz,
                                                sampleCount: count,
                                                fields: CaptureFormat.motionFields,
                                                encoding: CaptureFormat.motionEncoding,
                                                clock: CaptureFormat.motionClock)
        }
    }

    /// Writes the live outline's log and names it in capture.json. `make` gives
    /// the file's bytes; it runs on the writer's queue. Nothing is written for
    /// nil, or when the file cannot be written. Call before `finish`.
    func setLiveOutline(reads: Int, dropped: Int, make: @escaping () -> Data?) {
        queue.async {
            guard !self.finished, let data = make() else { return }
            guard self.write(data, to: CaptureFormat.liveOutlineFileName) else { return }
            self.manifest.liveOutline = LiveOutlineRecord(file: CaptureFormat.liveOutlineFileName,
                                                          reads: reads, dropped: dropped, bytes: data.count)
        }
    }

    /// Writes capture.json after everything queued so far. `completion` runs
    /// on the writer queue. Later calls to the writer are ignored.
    func finish(completion: @escaping (CaptureResult) -> Void) {
        queue.async {
            guard !self.finished else { return }
            self.finished = true
            self.manifest.depthFrames.sort { $0.index < $1.index }
            self.manifest.stills.sort { $0.index < $1.index }
            // May add warnings, so it comes before they are stored.
            self.manifest.stats = self.measureCapture()
            // The best photo, if it was written (a photo that failed to encode is
            // dropped). The flattener is pointed at it only when the scan ended
            // itself; a fixed burst is flattened from its first photo, as before.
            if let scan = self.manifest.scan, let best = scan.bestStillIndex {
                if self.manifest.stills.contains(where: { $0.index == best }) {
                    if scan.endWhenGood { self.manifest.bestStillIndex = best }
                } else {
                    self.manifest.scan?.bestStillIndex = nil
                }
            }
            self.manifest.warnings = self.warnings.isEmpty ? nil : self.warnings

            var failure: String?
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted]
                // Should never trigger; keeps a stray non-finite number from
                // costing the whole capture.
                encoder.nonConformingFloatEncodingStrategy = .convertToString(
                    positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
                let data = try encoder.encode(self.manifest)
                try data.write(to: self.folderURL.appendingPathComponent(CaptureFormat.manifestFileName),
                               options: .atomic)
            } catch {
                failure = error.localizedDescription
                if Storage.isOutOfSpace(error) { self.outOfSpace = true }
            }
            completion(CaptureResult(
                name: self.name,
                folderURL: self.folderURL,
                depthFrameCount: self.manifest.depthFrames.count,
                stillCount: self.manifest.stills.count,
                warnings: self.warnings,
                error: failure,
                scan: self.manifest.scan,
                writeFailures: self.writeFailures,
                outOfSpace: self.outOfSpace))
        }
    }

    /// Depth at the middle pixel of a tightly packed Float32 LE raster, or nil
    /// when that reading is invalid.
    private static func centerDepthMeters(_ depth: Data, width: Int, height: Int) -> Double? {
        let size = MemoryLayout<UInt32>.size
        let offset = ((height / 2) * width + width / 2) * size
        guard offset >= 0, offset + size <= depth.count else { return nil }
        let bits = depth.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> UInt32 in
            raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
        }
        let value = Float32(bitPattern: UInt32(littleEndian: bits))
        guard value.isFinite, value > 0 else { return nil }
        return Double(value)
    }

    /// Writer queue, after the depth frames are sorted. Works out the stats
    /// block and adds the distance and motion warnings.
    private func measureCapture() -> CaptureStatsRecord? {
        var stats = CaptureStatsRecord()
        var measured = false

        let depths = centerDepths.sorted()
        if !depths.isEmpty {
            let middle = depths.count / 2
            let median = depths.count % 2 == 1
                ? depths[middle]
                : (depths[middle - 1] + depths[middle]) / 2
            stats.medianCenterDepthMeters = median
            measured = true
            let centimeters = Int((median * 100).rounded())
            if median < CaptureFormat.minimumReliableDepthMeters {
                warnings.append("Page was \(centimeters) cm from the phone; LiDAR is unreliable under 25 cm.")
            } else if median > CaptureFormat.maximumUsefulDepthMeters {
                warnings.append("Page was \(centimeters) cm from the phone; that is too far for fine depth detail. Hold it at 30–40 cm.")
            }
        }

        if manifest.source == .arkit {
            // Camera positions: elements 3, 7 and 11 of the row-major matrix.
            var times: [Double] = []
            var positions: [[Double]] = []
            for frame in manifest.depthFrames {
                if let matrix = frame.cameraToWorld, matrix.count == 16 {
                    times.append(frame.timestamp)
                    positions.append([matrix[3], matrix[7], matrix[11]])
                }
            }
            if positions.count >= 2 {
                var path = 0.0
                for i in 1..<positions.count {
                    let dx = positions[i][0] - positions[i - 1][0]
                    let dy = positions[i][1] - positions[i - 1][1]
                    let dz = positions[i][2] - positions[i - 1][2]
                    path += (dx * dx + dy * dy + dz * dz).squareRoot()
                }
                let duration = times[times.count - 1] - times[0]
                stats.cameraPathMeters = path
                stats.burstDurationSeconds = duration
                measured = true
                if duration > 0 {
                    let speed = path / duration
                    if speed > CaptureFormat.maximumPlausibleSpeedMetersPerSecond {
                        let text = String(format: "%.1f", speed)
                        warnings.append("Motion tracking reported the phone moving at \(text) m/s. Tracking is unreliable here (a moving vehicle?). Stacking will not work for this capture.")
                    }
                }
            }
        }
        return measured ? stats : nil
    }

    private func write(_ data: Data, to fileName: String) -> Bool {
        do {
            try data.write(to: folderURL.appendingPathComponent(fileName))
            return true
        } catch {
            // Once the disk is full every frame fails: one warning says it.
            writeFailures += 1
            if Storage.isOutOfSpace(error) { outOfSpace = true }
            if writeFailures <= 5 {
                warnings.append("\(fileName): \(error.localizedDescription)")
            } else if writeFailures == 6 {
                warnings.append("more files could not be written")
            }
            return false
        }
    }
}
