import Foundation

/// A photo's camera numbers, checked, and its lens put right from the video where it is not all numbers.
///
/// ARKit's high-resolution frame has come back with a lens matrix that was not all numbers (twice: before
/// 0.19 and at 0.52); Apple documents no such case. Its picture was sound. The photo is the video frame itself,
/// larger: on 173 captures of one phone (iPhone16,1) its focal length was the video's times the ratio of the
/// widths to five digits, and matched features gave a scale of 1.0000 to the corners (docs/HISTORY.md, 2026-12-15,
/// "where the page's scale error comes from"). So the lens of the video frame nearest in time, scaled, stands in
/// for the photo's. The pose is not lent: that a video frame's would do for the photo has not been measured, and a
/// wrong one bends the page without a word. What it would have been is recorded, so that scans can tell.
public struct CameraReading: Equatable {
    public var timestamp: Double
    /// 3 × 3, row by row, in pixels of a picture `width` × `height`.
    public var intrinsics: [Double]
    public var width: Double
    public var height: Double
    /// 4 × 4, row by row, in whatever convention the caller keeps to.
    public var pose: [Double]
    public var trackingNormal: Bool

    public init(timestamp: Double, intrinsics: [Double], width: Double, height: Double, pose: [Double],
                trackingNormal: Bool) {
        self.timestamp = timestamp; self.intrinsics = intrinsics; self.width = width; self.height = height
        self.pose = pose; self.trackingNormal = trackingNormal
    }

    /// Every number of the lens is one, and both focal lengths are above zero.
    public var lensSound: Bool {
        intrinsics.count == 9 && intrinsics.allSatisfy(\.isFinite) && intrinsics[0] > 0 && intrinsics[4] > 0
    }
    public var poseSound: Bool { pose.count == 16 && pose.allSatisfy(\.isFinite) }
    var sizeSound: Bool { width.isFinite && height.isFinite && width > 0 && height > 0 }
}

/// What was wrong with a photo's camera numbers, as capture.json keeps it (`stillFaults`). Numbers only.
public struct StillFault: Codable, Equatable {
    /// Which photo asked for in the scan it was, from 1, and when it was taken, seconds from the scan's start.
    public var request: Int
    public var scanSeconds: Double?
    /// The places of the numbers that are not finite, row by row from 0, as ARKit gave the matrices
    /// (its pose, before the change of axes).
    public var badIntrinsics: [Int]
    public var badPose: [Int]
    /// How many of those are infinite; the rest are not numbers at all.
    public var infinite: Int
    /// The matrices as given, null where the number is not finite.
    public var intrinsics: [Double?]
    public var pose: [Double?]
    public var referenceWidth: Double?
    public var referenceHeight: Double?
    public var trackingState: String
    /// Whether the photo was kept, with the video frame's lens (the still's `cameraFrom`); if not, `why`.
    public var mended: Bool
    public var why: String?
    /// How far in time the nearest video frame was, ms. Nil when there was none.
    public var videoGapMS: Double?
    /// When the photo's pose was bad: that frame's pose, which was not used, its tracking, and how far it is
    /// from the pose of the scan's last sound photo, when there was one.
    public var videoPose: [Double]?
    public var videoTrackingNormal: Bool?
    public var fromLastPhotoMM: Double?
    public var fromLastPhotoDegrees: Double?
}

public enum StillCamera {
    /// The lens moves with focus: a frame further off in time does not stand in for it.
    static let maxLensGapSeconds = 0.05
    /// Photo and video must be the same shape to be the same view, and a focal length the photo does give
    /// must agree with the video's.
    static let maxShapeDifference = 0.005
    static let maxFocalDifference = 0.02

    /// Of the video frames whose own numbers are sound, the nearest in time to `still`.
    static func nearest(_ still: CameraReading, in video: [CameraReading]) -> CameraReading? {
        video.filter { $0.lensSound && $0.poseSound && $0.sizeSound && $0.timestamp.isFinite }
            .min { abs($0.timestamp - still.timestamp) < abs($1.timestamp - still.timestamp) }
    }

    /// `still` with a sound lens, or why it cannot be used. Ask only of one that is not sound.
    public static func mend(_ still: CameraReading, from video: [CameraReading]) -> Result<CameraReading, Refusal> {
        func refuse(_ why: String) -> Result<CameraReading, Refusal> { .failure(Refusal(why)) }
        guard still.poseSound else { return refuse("badPose") }
        guard still.timestamp.isFinite else { return refuse("noTime") }
        guard still.sizeSound else { return refuse("noSize") }
        guard let near = nearest(still, in: video) else { return refuse("noVideoFrame") }
        guard abs(near.timestamp - still.timestamp) <= maxLensGapSeconds else { return refuse("videoFrameTooFarInTime") }
        let across = still.width / near.width, down = still.height / near.height
        guard abs(across / down - 1) <= maxShapeDifference else { return refuse("otherShape") }
        let k = near.intrinsics
        let lens = [k[0] * across, k[1] * across, k[2] * across, k[3] * down, k[4] * down, k[5] * down, k[6], k[7], k[8]]
        if still.intrinsics.count == 9 {
            for i in [0, 4] where still.intrinsics[i].isFinite && still.intrinsics[i] > 0 {
                guard abs(still.intrinsics[i] / lens[i] - 1) <= maxFocalDifference else { return refuse("otherFocalLength") }
            }
        }
        var out = still
        out.intrinsics = lens
        return .success(out)
    }

    /// How far apart two poses (4 × 4, row by row, meters) are: millimeters, and degrees of turn.
    static func apart(_ a: [Double], _ b: [Double]) -> (mm: Double, degrees: Double) {
        var square = 0.0, trace = 0.0
        for row in 0..<3 {
            let step = a[row * 4 + 3] - b[row * 4 + 3]
            square += step * step
            for column in 0..<3 { trace += a[row * 4 + column] * b[row * 4 + column] }
        }
        return (square.squareRoot() * 1000, Maths.acos(max(-1, min(1, (trace - 1) / 2))) * 180 / Double.pi)
    }

    public struct Refusal: Error, Equatable {
        public var why: String
        init(_ why: String) { self.why = why }
    }

    /// The record of an unsound `still` and of what `mend` made of it. `lastPhotoPose`: the pose of the
    /// scan's last sound photo, in the same convention.
    public static func fault(_ still: CameraReading, request: Int, scanStart: Double?, trackingState: String,
                             outcome: Result<CameraReading, Refusal>, video: [CameraReading],
                             lastPhotoPose: [Double]? = nil) -> StillFault {
        func bad(_ m: [Double]) -> [Int] { m.indices.filter { !m[$0].isFinite } }
        func plain(_ m: [Double]) -> [Double?] { m.map { $0.isFinite ? $0 : nil } }
        var why: String?
        if case .failure(let refusal) = outcome { why = refusal.why }
        let near = still.timestamp.isFinite ? nearest(still, in: video) : nil
        let gap = near.map { abs($0.timestamp - still.timestamp) }
        let lent = still.poseSound ? nil : near
        var off: (mm: Double, degrees: Double)?
        if let lent, let last = lastPhotoPose, last.count == 16, last.allSatisfy(\.isFinite) { off = apart(lent.pose, last) }
        let seconds = scanStart.map { still.timestamp - $0 }.flatMap { $0.isFinite ? ($0 * 1000).rounded() / 1000 : nil }
        return StillFault(request: request, scanSeconds: seconds,
                          badIntrinsics: bad(still.intrinsics), badPose: bad(still.pose),
                          infinite: (still.intrinsics + still.pose).filter(\.isInfinite).count,
                          intrinsics: plain(still.intrinsics), pose: plain(still.pose),
                          referenceWidth: still.width.isFinite ? still.width : nil,
                          referenceHeight: still.height.isFinite ? still.height : nil,
                          trackingState: trackingState, mended: why == nil, why: why,
                          videoGapMS: gap.map { ($0 * 10000).rounded() / 10 },
                          videoPose: lent?.pose, videoTrackingNormal: lent?.trackingNormal,
                          fromLastPhotoMM: off.map { ($0.mm * 100).rounded() / 100 },
                          fromLastPhotoDegrees: off.map { ($0.degrees * 100).rounded() / 100 })
    }
}
