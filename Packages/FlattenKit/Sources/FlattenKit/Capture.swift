import Foundation

// Model of one capture folder, matching docs/CAPTURE_FORMAT.md (formatVersion 1 and 2).
// Unknown keys are ignored. Fields that the doc allows to be null are optional and are
// written back as explicit nulls.

public enum CaptureError: Error, CustomStringConvertible {
    case missingManifest(String)
    case badManifest(String)
    case badBinary(String)

    public var description: String {
        switch self {
        case .missingManifest(let s): return "capture.json not found: \(s)"
        case .badManifest(let s): return "capture.json is not valid: \(s)"
        case .badBinary(let s): return "bad binary file: \(s)"
        }
    }
}

/// Reads an integer that a writer may have emitted as `1920` or `1920.0`.
private func decodeFlexibleInt<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) throws -> Int {
    if let i = try? c.decode(Int.self, forKey: key) { return i }
    return Int(try c.decode(Double.self, forKey: key).rounded())
}

public struct DepthFrameRecord: Codable, Equatable {
    public var index: Int
    public var timestamp: Double
    public var depthFile: String
    public var confidenceFile: String?
    public var previewFile: String?
    public var depthWidth: Int
    public var depthHeight: Int
    /// Row-major 3×3, in pixels at the reference size.
    public var intrinsics: [Double]
    public var intrinsicsReferenceWidth: Int
    public var intrinsicsReferenceHeight: Int
    /// Row-major 4×4 (translation at 3, 7, 11), or nil when the source does not track.
    public var cameraToWorld: [Double]?
    public var trackingState: String

    public init(index: Int, timestamp: Double, depthFile: String, confidenceFile: String? = nil,
                previewFile: String? = nil, depthWidth: Int, depthHeight: Int, intrinsics: [Double],
                intrinsicsReferenceWidth: Int, intrinsicsReferenceHeight: Int,
                cameraToWorld: [Double]?, trackingState: String) {
        self.index = index; self.timestamp = timestamp; self.depthFile = depthFile
        self.confidenceFile = confidenceFile; self.previewFile = previewFile
        self.depthWidth = depthWidth; self.depthHeight = depthHeight; self.intrinsics = intrinsics
        self.intrinsicsReferenceWidth = intrinsicsReferenceWidth
        self.intrinsicsReferenceHeight = intrinsicsReferenceHeight
        self.cameraToWorld = cameraToWorld; self.trackingState = trackingState
    }

    enum CodingKeys: String, CodingKey {
        case index, timestamp, depthFile, confidenceFile, previewFile, depthWidth, depthHeight
        case intrinsics, intrinsicsReferenceWidth, intrinsicsReferenceHeight, cameraToWorld, trackingState
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = try c.decode(Int.self, forKey: .index)
        timestamp = try c.decode(Double.self, forKey: .timestamp)
        depthFile = try c.decode(String.self, forKey: .depthFile)
        confidenceFile = try c.decodeIfPresent(String.self, forKey: .confidenceFile)
        previewFile = try c.decodeIfPresent(String.self, forKey: .previewFile)
        depthWidth = try c.decode(Int.self, forKey: .depthWidth)
        depthHeight = try c.decode(Int.self, forKey: .depthHeight)
        intrinsics = try c.decode([Double].self, forKey: .intrinsics)
        intrinsicsReferenceWidth = try decodeFlexibleInt(c, .intrinsicsReferenceWidth)
        intrinsicsReferenceHeight = try decodeFlexibleInt(c, .intrinsicsReferenceHeight)
        cameraToWorld = try c.decodeIfPresent([Double].self, forKey: .cameraToWorld)
        trackingState = try c.decodeIfPresent(String.self, forKey: .trackingState) ?? "none"
        guard intrinsics.count == 9 else {
            throw CaptureError.badManifest("depth frame \(index): intrinsics needs 9 numbers, has \(intrinsics.count)")
        }
        if let m = cameraToWorld, m.count != 16 {
            throw CaptureError.badManifest("depth frame \(index): cameraToWorld needs 16 numbers, has \(m.count)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(index, forKey: .index)
        try c.encode(timestamp, forKey: .timestamp)
        try c.encode(depthFile, forKey: .depthFile)
        try c.encode(confidenceFile, forKey: .confidenceFile)   // explicit null when absent
        try c.encode(previewFile, forKey: .previewFile)
        try c.encode(depthWidth, forKey: .depthWidth)
        try c.encode(depthHeight, forKey: .depthHeight)
        try c.encode(intrinsics, forKey: .intrinsics)
        try c.encode(intrinsicsReferenceWidth, forKey: .intrinsicsReferenceWidth)
        try c.encode(intrinsicsReferenceHeight, forKey: .intrinsicsReferenceHeight)
        try c.encode(cameraToWorld, forKey: .cameraToWorld)
        try c.encode(trackingState, forKey: .trackingState)
    }

    /// Intrinsics scaled to the depth raster.
    public var depthIntrinsics: Intrinsics { depthIntrinsics(pixelCenterOffset: 0) }
    /// See `Intrinsics.scaled` for what the offset means.
    public func depthIntrinsics(pixelCenterOffset: Double) -> Intrinsics {
        Intrinsics(rowMajor: intrinsics)!.scaled(fromWidth: Double(intrinsicsReferenceWidth),
                                                 height: Double(intrinsicsReferenceHeight),
                                                 toWidth: Double(depthWidth), height: Double(depthHeight),
                                                 pixelCenterOffset: pixelCenterOffset)
    }
    public var pose: Mat4? { cameraToWorld.flatMap { Mat4(rowMajor: $0) } }
}

public struct StillRecord: Codable, Equatable {
    public var index: Int
    public var timestamp: Double
    public var imageFile: String
    public var imageWidth: Int
    public var imageHeight: Int
    public var intrinsics: [Double]
    public var intrinsicsReferenceWidth: Int
    public var intrinsicsReferenceHeight: Int
    public var cameraToWorld: [Double]?
    /// AVFoundation calibration data when present. The doc does not fix the element
    /// layout; we keep a flat list of numbers and tolerate anything else as nil.
    public var lensDistortionLookup: [Double]?
    public var lensDistortionCenter: [Double]?
    /// What the phone noted of the photo when it took it, when it did: how sharp it
    /// measured and how the phone was moving. Read only; never written back.
    public var sharpness: StillSharpness? = nil
    public var motion: StillMotion? = nil
    /// The phone's flashlight when the photo was taken: whether it was on (nil when
    /// the phone has none or the capture is older) and at what level, 0 to 1.
    /// Recorded only; nothing in flattening reads it.
    public var torchOn: Bool? = nil
    public var torchLevel: Double? = nil

    /// The width of the photo's edges in its own pixels (1 is crisp).
    public struct StillSharpness: Codable, Equatable {
        public var edgeWidthPixels: Double?
    }
    /// The smear the phone's motion would leave in the photo, in its pixels.
    public struct StillMotion: Codable, Equatable {
        public var blurPixels: Double?
    }

    public init(index: Int, timestamp: Double, imageFile: String, imageWidth: Int, imageHeight: Int,
                intrinsics: [Double], intrinsicsReferenceWidth: Int, intrinsicsReferenceHeight: Int,
                cameraToWorld: [Double]?, lensDistortionLookup: [Double]? = nil,
                lensDistortionCenter: [Double]? = nil) {
        self.index = index; self.timestamp = timestamp; self.imageFile = imageFile
        self.imageWidth = imageWidth; self.imageHeight = imageHeight; self.intrinsics = intrinsics
        self.intrinsicsReferenceWidth = intrinsicsReferenceWidth
        self.intrinsicsReferenceHeight = intrinsicsReferenceHeight
        self.cameraToWorld = cameraToWorld
        self.lensDistortionLookup = lensDistortionLookup
        self.lensDistortionCenter = lensDistortionCenter
    }

    enum CodingKeys: String, CodingKey {
        case index, timestamp, imageFile, imageWidth, imageHeight, intrinsics
        case intrinsicsReferenceWidth, intrinsicsReferenceHeight, cameraToWorld
        case lensDistortionLookup, lensDistortionCenter
        case sharpness, motion, torchOn, torchLevel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = try c.decode(Int.self, forKey: .index)
        timestamp = try c.decode(Double.self, forKey: .timestamp)
        imageFile = try c.decode(String.self, forKey: .imageFile)
        imageWidth = try c.decode(Int.self, forKey: .imageWidth)
        imageHeight = try c.decode(Int.self, forKey: .imageHeight)
        intrinsics = try c.decode([Double].self, forKey: .intrinsics)
        intrinsicsReferenceWidth = try decodeFlexibleInt(c, .intrinsicsReferenceWidth)
        intrinsicsReferenceHeight = try decodeFlexibleInt(c, .intrinsicsReferenceHeight)
        cameraToWorld = try c.decodeIfPresent([Double].self, forKey: .cameraToWorld)
        lensDistortionLookup = (try? c.decodeIfPresent([Double].self, forKey: .lensDistortionLookup)) ?? nil
        lensDistortionCenter = (try? c.decodeIfPresent([Double].self, forKey: .lensDistortionCenter)) ?? nil
        sharpness = (try? c.decodeIfPresent(StillSharpness.self, forKey: .sharpness)) ?? nil
        motion = (try? c.decodeIfPresent(StillMotion.self, forKey: .motion)) ?? nil
        torchOn = (try? c.decodeIfPresent(Bool.self, forKey: .torchOn)) ?? nil
        torchLevel = (try? c.decodeIfPresent(Double.self, forKey: .torchLevel)) ?? nil
        guard intrinsics.count == 9 else {
            throw CaptureError.badManifest("still \(index): intrinsics needs 9 numbers, has \(intrinsics.count)")
        }
        if let m = cameraToWorld, m.count != 16 {
            throw CaptureError.badManifest("still \(index): cameraToWorld needs 16 numbers, has \(m.count)")
        }
        // A camera that gave no sound calibration for the photo (seen once: ARKit's
        // high-resolution still with intrinsics that were not numbers). Nothing can
        // be measured from it, so it is refused here and left out by the manifest.
        guard intrinsics.allSatisfy(\.isFinite), (cameraToWorld ?? []).allSatisfy(\.isFinite) else {
            throw CaptureError.badManifest("still \(index): its camera numbers are not all finite")
        }
        guard intrinsics[0] > 0, intrinsics[4] > 0 else {
            throw CaptureError.badManifest("still \(index): its focal length is not positive")
        }
    }

    public func encode(to encoder: Encoder) throws {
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
    }

    /// Intrinsics scaled to a raster of the given size (normally the image's own size).
    public func intrinsics(forWidth w: Int, height h: Int, pixelCenterOffset: Double = 0) -> Intrinsics {
        Intrinsics(rowMajor: intrinsics)!.scaled(fromWidth: Double(intrinsicsReferenceWidth),
                                                 height: Double(intrinsicsReferenceHeight),
                                                 toWidth: Double(w), height: Double(h),
                                                 pixelCenterOffset: pixelCenterOffset)
    }
    public var pose: Mat4? { cameraToWorld.flatMap { Mat4(rowMajor: $0) } }
}

/// Optional `settings` block. Only `smoothedDepth` changes what the analysis may claim;
/// the rest is carried for the report. Every field may be absent.
public struct CaptureSettings: Codable, Equatable {
    public var burstSeconds: Double?
    /// True when ARKit's temporally smoothed depth was recorded. Noise measured on such
    /// a capture is not the sensor's noise.
    public var smoothedDepth: Bool?
    public var photoCount: Int?
    public var previewWidth: Int?
    public var videoFormat: String?
    /// How the app took its stills. Carried, not used.
    public var stillsMode: String?

    public init(burstSeconds: Double? = nil, smoothedDepth: Bool? = nil, photoCount: Int? = nil,
                previewWidth: Int? = nil, videoFormat: String? = nil, stillsMode: String? = nil) {
        self.burstSeconds = burstSeconds; self.smoothedDepth = smoothedDepth
        self.photoCount = photoCount; self.previewWidth = previewWidth; self.videoFormat = videoFormat
        self.stillsMode = stillsMode
    }

    enum CodingKeys: String, CodingKey {
        case burstSeconds, smoothedDepth, photoCount, previewWidth, videoFormat, stillsMode
    }

    // Extras must never stop a capture from loading: a field of an unexpected type reads as nil.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        burstSeconds = (try? c.decodeIfPresent(Double.self, forKey: .burstSeconds)) ?? nil
        smoothedDepth = (try? c.decodeIfPresent(Bool.self, forKey: .smoothedDepth)) ?? nil
        photoCount = (try? c.decodeIfPresent(Int.self, forKey: .photoCount)) ?? nil
        previewWidth = (try? c.decodeIfPresent(Int.self, forKey: .previewWidth)) ?? nil
        videoFormat = (try? c.decodeIfPresent(String.self, forKey: .videoFormat)) ?? nil
        stillsMode = (try? c.decodeIfPresent(String.self, forKey: .stillsMode)) ?? nil
    }
}

/// Optional `stats` block: the app's own quick figures for the burst. Carried, not used;
/// the analysis measures the same things itself. Every field may be absent.
public struct CaptureStats: Codable, Equatable {
    public var medianCenterDepthMeters: Double?
    public var cameraPathMeters: Double?
    public var burstDurationSeconds: Double?

    public init(medianCenterDepthMeters: Double? = nil, cameraPathMeters: Double? = nil,
                burstDurationSeconds: Double? = nil) {
        self.medianCenterDepthMeters = medianCenterDepthMeters
        self.cameraPathMeters = cameraPathMeters; self.burstDurationSeconds = burstDurationSeconds
    }

    enum CodingKeys: String, CodingKey { case medianCenterDepthMeters, cameraPathMeters, burstDurationSeconds }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        medianCenterDepthMeters = (try? c.decodeIfPresent(Double.self, forKey: .medianCenterDepthMeters)) ?? nil
        cameraPathMeters = (try? c.decodeIfPresent(Double.self, forKey: .cameraPathMeters)) ?? nil
        burstDurationSeconds = (try? c.decodeIfPresent(Double.self, forKey: .burstDurationSeconds)) ?? nil
    }
}

/// How the `depth_NNNN.bin` files of a capture are stored. Readers always hand out metres.
public enum DepthEncoding: String, Codable, Equatable, CaseIterable {
    /// `Float32` little-endian, metres. Format v1, and the meaning of an absent key.
    case float32
    /// `UInt16` little-endian, units of 0.05 mm (`round(metres × 20000)`). 0 means no
    /// reading; 65535 (about 3.28 m) is the ceiling. Format v2.
    case uint16TwentiethMillimeter = "uint16_0.05mm"

    public var bytesPerValue: Int { self == .float32 ? 4 : 2 }
    /// Stored units per metre for the integer encoding.
    public static let unitsPerMeter: Float = 20000
}

public struct CaptureManifest: Codable, Equatable {
    public var formatVersion: Int
    /// Encoding of every depth file in the capture. `.float32` when the key is absent.
    public var depthEncoding: DepthEncoding
    public var source: String
    public var label: String
    public var notes: String
    public var createdAt: String
    public var deviceModel: String
    public var systemVersion: String
    public var depthFrames: [DepthFrameRecord]
    public var stills: [StillRecord]
    /// Optional extras (see the doc). Nil / empty when the capture does not have them.
    public var settings: CaptureSettings?
    public var warnings: [String]
    public var stats: CaptureStats?
    /// What the person capturing said the paper is ("Letter", "A4", …, "other"). The
    /// truth to check the measured size against. Nil when they did not say.
    public var paper: String? = nil
    /// The app's version number that made the capture (CFBundleShortVersionString).
    /// Nil in older captures. For telling captures apart; nothing reads it.
    public var appVersion: String? = nil
    /// The guided sweep, when the capture asked for one: a few photos from places
    /// well apart on the page's plane, for reading height by parallax. Nil in older
    /// captures and when none was asked for. Nothing in the flattening reads it yet.
    public var sweep: CaptureSweep? = nil
    /// The phone's raw motion readings, when the capture has them (`motion.bin`).
    /// Nil in older captures and where the phone gave none. Nothing in the
    /// flattening reads it.
    public var motion: CaptureMotion? = nil
    /// Why each still record that could not be used was left out of `stills`
    /// (one that does not decode, or holds a number that is not finite). The
    /// same sentences are added to `warnings`. Empty when none was left out.
    public var skippedStills: [String] = []

    /// What a person is told when a capture's only photos were left out.
    public static let photoNotSavedMessage = "This scan's photo was not saved properly; scan the page again."

    public init(formatVersion: Int = 1, source: String, label: String, notes: String = "",
                createdAt: String, deviceModel: String, systemVersion: String,
                depthFrames: [DepthFrameRecord], stills: [StillRecord],
                settings: CaptureSettings? = nil, warnings: [String] = [], stats: CaptureStats? = nil,
                depthEncoding: DepthEncoding = .float32) {
        self.depthEncoding = depthEncoding
        self.settings = settings; self.warnings = warnings; self.stats = stats
        self.formatVersion = formatVersion; self.source = source; self.label = label
        self.notes = notes; self.createdAt = createdAt; self.deviceModel = deviceModel
        self.systemVersion = systemVersion; self.depthFrames = depthFrames; self.stills = stills
    }

    enum CodingKeys: String, CodingKey {
        case formatVersion, source, label, notes, createdAt, deviceModel, systemVersion, depthFrames, stills
        case settings, warnings, stats, depthEncoding, paper, appVersion, sweep, motion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decode(Int.self, forKey: .formatVersion)
        source = try c.decode(String.self, forKey: .source)
        // Descriptive fields: tolerate absence, they do not affect the math.
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        deviceModel = try c.decodeIfPresent(String.self, forKey: .deviceModel) ?? ""
        systemVersion = try c.decodeIfPresent(String.self, forKey: .systemVersion) ?? ""
        depthFrames = try c.decode([DepthFrameRecord].self, forKey: .depthFrames)
        // One bad still record costs that still, not the capture: the rest is used.
        let read = try c.decodeIfPresent([SkippableStill].self, forKey: .stills) ?? []
        stills = read.compactMap(\.record)
        skippedStills = read.compactMap(\.skipped)
        settings = (try? c.decodeIfPresent(CaptureSettings.self, forKey: .settings)) ?? nil
        warnings = ((try? c.decodeIfPresent([String].self, forKey: .warnings)) ?? nil) ?? []
        warnings += skippedStills
        stats = (try? c.decodeIfPresent(CaptureStats.self, forKey: .stats)) ?? nil
        paper = (try? c.decodeIfPresent(String.self, forKey: .paper)) ?? nil
        appVersion = (try? c.decodeIfPresent(String.self, forKey: .appVersion)) ?? nil
        sweep = (try? c.decodeIfPresent(CaptureSweep.self, forKey: .sweep)) ?? nil
        motion = (try? c.decodeIfPresent(CaptureMotion.self, forKey: .motion)) ?? nil
        // Not an extra: a wrong guess here would misread every depth file, so a name
        // this reader does not know is an error.
        if let name = try c.decodeIfPresent(String.self, forKey: .depthEncoding) {
            guard let known = DepthEncoding(rawValue: name) else {
                throw CaptureError.badManifest("unknown depthEncoding \"\(name)\"")
            }
            depthEncoding = known
        } else {
            depthEncoding = .float32
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(formatVersion, forKey: .formatVersion)
        try c.encode(source, forKey: .source)
        // Left out for Float32 so that a v1 manifest is written back unchanged.
        if depthEncoding != .float32 { try c.encode(depthEncoding.rawValue, forKey: .depthEncoding) }
        try c.encode(label, forKey: .label)
        try c.encode(notes, forKey: .notes)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(deviceModel, forKey: .deviceModel)
        try c.encode(systemVersion, forKey: .systemVersion)
        try c.encode(depthFrames, forKey: .depthFrames)
        try c.encode(stills, forKey: .stills)
        try c.encodeIfPresent(settings, forKey: .settings)
        if !warnings.isEmpty { try c.encode(warnings, forKey: .warnings) }
        try c.encodeIfPresent(stats, forKey: .stats)
        try c.encodeIfPresent(paper, forKey: .paper)
        try c.encodeIfPresent(appVersion, forKey: .appVersion)
        try c.encodeIfPresent(sweep, forKey: .sweep)
        try c.encodeIfPresent(motion, forKey: .motion)
    }

    public static func decode(from data: Data) throws -> CaptureManifest {
        do { return try JSONDecoder().decode(CaptureManifest.self, from: data) }
        catch let e as CaptureError { throw e }
        catch { throw CaptureError.badManifest("\(error)") }
    }

    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(self)
    }
}

/// One element of `stills` that may not decode: the record, or why it was left out.
/// (A failed element must still be read past, which `try?` on an unkeyed container
/// does not do.)
private struct SkippableStill: Decodable {
    var record: StillRecord?
    var skipped: String?

    init(from decoder: Decoder) throws {
        do {
            record = try StillRecord(from: decoder)
        } catch {
            let why: String
            if let e = error as? CaptureError, case .badManifest(let s) = e {
                why = s
            } else {
                why = "a still record could not be read (\(error))"
            }
            skipped = "A photo was left out: \(why)."
        }
    }
}

/// The capture's `sweep` block (see docs/CAPTURE_FORMAT.md). Only the core is read.
public struct CaptureSweep: Codable, Equatable {
    public var asked: Bool
    public var baselineMM: Double
    /// Unit vector in page coordinates (x along the long side); nil if it never began.
    public var direction: [Double]?
    public var stillCount: Int
    public var reached: Bool
    public var reason: String?
    public var anchorStillIndex: Int?
    public var stillIndices: [Int]?
    public var endedBy: String?
}

/// The capture's `motion` block (see docs/CAPTURE_FORMAT.md): where the raw
/// motion file is and how its rows are laid out. Recorded only.
public struct CaptureMotion: Codable, Equatable {
    public var file: String
    public var requestedHz: Double
    public var sampleCount: Int
    /// Names of the numbers of one row, in order.
    public var fields: [String]
    public var encoding: String
    /// "bootSeconds (ARFrame.timestamp)": `t` is on the clock of the depth and
    /// still `timestamp`s.
    public var clock: String

    public init(file: String, requestedHz: Double, sampleCount: Int, fields: [String],
                encoding: String, clock: String) {
        self.file = file; self.requestedHz = requestedHz; self.sampleCount = sampleCount
        self.fields = fields; self.encoding = encoding; self.clock = clock
    }

    /// The layout the app writes: `motionFields`, Float64 little-endian rows.
    public static let rowEncoding = "float64le_rows"
    public static let rowFields = ["t", "rx", "ry", "rz", "ax", "ay", "az",
                                   "gx", "gy", "gz", "qw", "qx", "qy", "qz"]
}

/// One reading of the phone's motion sensors.
public struct RawMotionSample: Equatable {
    /// Seconds since the phone booted (the clock of `ARFrame.timestamp`).
    public var t: Double
    /// Radians a second.
    public var rotationRate: [Double]
    /// g, gravity taken out.
    public var userAcceleration: [Double]
    /// g, the direction of gravity in the phone's frame.
    public var gravity: [Double]
    /// Attitude, w x y z.
    public var attitude: [Double]
}

/// Reads a motion file written in the layout `CaptureMotion.rowFields` names
/// (Float64 little-endian rows, no header). Throws if the layout is not the one
/// this reader knows or the file's size does not fit its rows.
public func readMotionFile(_ url: URL, record: CaptureMotion) throws -> [RawMotionSample] {
    guard record.encoding == CaptureMotion.rowEncoding, record.fields == CaptureMotion.rowFields else {
        throw CaptureError.badManifest("unknown motion layout")
    }
    guard let data = try? Data(contentsOf: url) else { throw CaptureError.badManifest("cannot read the motion file") }
    let width = record.fields.count
    guard data.count % (width * 8) == 0 else {
        throw CaptureError.badManifest("motion file is not whole rows")
    }
    let count = data.count / (width * 8)
    var samples: [RawMotionSample] = []
    samples.reserveCapacity(count)
    var row = [Double](repeating: 0, count: width)
    for i in 0..<count {
        for j in 0..<width {
            let at = (i * width + j) * 8
            var bits: UInt64 = 0
            for b in 0..<8 { bits |= UInt64(data[data.startIndex + at + b]) << UInt64(8 * b) }
            row[j] = Double(bitPattern: bits)
        }
        samples.append(RawMotionSample(t: row[0], rotationRate: Array(row[1...3]),
                                    userAcceleration: Array(row[4...6]),
                                    gravity: Array(row[7...9]), attitude: Array(row[10...13])))
    }
    return samples
}

/// A capture folder on disk.
public struct Capture {
    public let folder: URL
    public let manifest: CaptureManifest

    public init(folder: URL) throws {
        self.folder = folder
        let url = folder.appendingPathComponent("capture.json")
        guard let data = try? Data(contentsOf: url) else {
            throw CaptureError.missingManifest(url.path)
        }
        manifest = try CaptureManifest.decode(from: data)
    }

    public func depthMap(_ frame: DepthFrameRecord) throws -> [Float] {
        try readDepthFile(folder.appendingPathComponent(frame.depthFile),
                          width: frame.depthWidth, height: frame.depthHeight,
                          encoding: manifest.depthEncoding)
    }

    /// The motion readings, oldest first. Nil when the capture has none; throws
    /// when the file is named but cannot be read. Recorded only: nothing in the
    /// flattening uses it.
    public func motionSamples() throws -> [RawMotionSample]? {
        guard let record = manifest.motion else { return nil }
        return try readMotionFile(folder.appendingPathComponent(record.file), record: record)
    }

    /// Nil when the frame has no confidence file or it cannot be read.
    public func confidenceMap(_ frame: DepthFrameRecord) -> [UInt8]? {
        guard let name = frame.confidenceFile,
              let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
              data.count == frame.depthWidth * frame.depthHeight else { return nil }
        return [UInt8](data)
    }
}

/// Reads `width × height` depth values, row-major, no header, and returns metres.
/// `.float32` values come back bit for bit. `.uint16TwentiethMillimeter` values are
/// scaled to metres, and the stored 0 ("no reading") comes back as 0, which
/// `isValidDepth` rejects just as it does in a Float32 file.
public func readDepthFile(_ url: URL, width: Int, height: Int,
                          encoding: DepthEncoding = .float32) throws -> [Float] {
    guard let data = try? Data(contentsOf: url) else {
        throw CaptureError.badBinary("cannot read \(url.path)")
    }
    let n = width * height
    let size = encoding.bytesPerValue
    guard data.count == n * size else {
        throw CaptureError.badBinary("\(url.lastPathComponent): expected \(n * size) bytes for \(width)x\(height) \(encoding.rawValue), found \(data.count)")
    }
    var out = [Float](repeating: 0, count: n)
    data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
        switch encoding {
        case .float32:
            for i in 0..<n {
                let b0 = UInt32(raw[i * 4]), b1 = UInt32(raw[i * 4 + 1])
                let b2 = UInt32(raw[i * 4 + 2]), b3 = UInt32(raw[i * 4 + 3])
                out[i] = Float(bitPattern: b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
            }
        case .uint16TwentiethMillimeter:
            for i in 0..<n {
                let units = UInt16(raw[i * 2]) | (UInt16(raw[i * 2 + 1]) << 8)
                out[i] = Float(units) / DepthEncoding.unitsPerMeter
            }
        }
    }
    return out
}

/// The stored value for one depth in metres: `round(metres × 20000)`, held to 65535.
/// A reading that is not finite or not above zero is stored as 0, "no reading".
public func depthUnits(fromMeters d: Float) -> UInt16 {
    guard d.isFinite, d > 0 else { return 0 }
    let scaled = (d * DepthEncoding.unitsPerMeter).rounded()
    return scaled >= 65535 ? 65535 : UInt16(scaled)
}

public func writeDepthFile(_ depth: [Float], to url: URL,
                           encoding: DepthEncoding = .float32) throws {
    var data = Data(count: depth.count * encoding.bytesPerValue)
    data.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
        switch encoding {
        case .float32:
            for i in 0..<depth.count {
                let bits = depth[i].bitPattern
                raw[i * 4] = UInt8(bits & 0xFF)
                raw[i * 4 + 1] = UInt8((bits >> 8) & 0xFF)
                raw[i * 4 + 2] = UInt8((bits >> 16) & 0xFF)
                raw[i * 4 + 3] = UInt8((bits >> 24) & 0xFF)
            }
        case .uint16TwentiethMillimeter:
            for i in 0..<depth.count {
                let units = depthUnits(fromMeters: depth[i])
                raw[i * 2] = UInt8(units & 0xFF)
                raw[i * 2 + 1] = UInt8(units >> 8)
            }
        }
    }
    try data.write(to: url)
}
