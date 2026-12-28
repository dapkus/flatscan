import Foundation

/// A photo's camera numbers, checked, and put right from the video where they are not numbers.
///
/// ARKit's high-resolution frame has come back with a lens matrix that was not all numbers (twice: before
/// 0.19 and at 0.52); Apple documents no such case. Its picture was sound. The photo is the video frame itself,
/// larger: on 173 captures of one phone (iPhone16,1) its focal length was the video's times the ratio of the
/// widths to five digits, and matched features gave a scale of 1.0000 to the corners (docs/HISTORY.md, 2026-12-15,
/// "where the page's scale error comes from"). So the lens of the video frame nearest in time, scaled, stands in
/// for the photo's.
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
    /// Whether the photo was kept, with the numbers named in the still's `cameraFrom`; if not, `why`.
    public var mended: Bool
    public var why: String?
    /// How far in time the nearest video frame was, ms. Nil when there was none.
    public var videoGapMS: Double?
}

public enum StillCamera {
    /// The lens moves with focus, the phone with the hand: a frame further off in time stands in for neither.
    /// In 20 ms a hand moving at 50 mm/s goes 1 mm; the camera gives a frame every 17 or 33 ms.
    static let maxLensGapSeconds = 0.05
    static let maxPoseGapSeconds = 0.02
    /// Photo and video must be the same shape to be the same view, and a focal length the photo does give
    /// must agree with the video's.
    static let maxShapeDifference = 0.005
    static let maxFocalDifference = 0.02

    public struct Mended: Equatable {
        public var reading: CameraReading
        /// What came from the video frame: "lens", "pose" or "lens+pose".
        public var from: String
    }

    /// `still` as it is to be used, or why it cannot be. Ask only of one that is not sound.
    public static func mend(_ still: CameraReading, from video: [CameraReading]) -> Result<Mended, Refusal> {
        guard still.timestamp.isFinite else { return .failure(Refusal("noTime")) }
        guard still.sizeSound else { return .failure(Refusal("noSize")) }
        let sound = video.filter { $0.lensSound && $0.poseSound && $0.sizeSound && $0.timestamp.isFinite }
        guard let near = sound.min(by: { abs($0.timestamp - still.timestamp) < abs($1.timestamp - still.timestamp) }) else {
            return .failure(Refusal("noVideoFrame"))
        }
        let gap = abs(near.timestamp - still.timestamp)
        func refuse(_ why: String) -> Result<Mended, Refusal> { .failure(Refusal(why)) }
        var out = still
        var from: [String] = []
        if !still.lensSound {
            guard gap <= maxLensGapSeconds else { return refuse("videoFrameTooFarInTime") }
            let across = still.width / near.width, down = still.height / near.height
            guard abs(across / down - 1) <= maxShapeDifference else { return refuse("otherShape") }
            let k = near.intrinsics
            let lens = [k[0] * across, k[1] * across, k[2] * across, k[3] * down, k[4] * down, k[5] * down, k[6], k[7], k[8]]
            if still.intrinsics.count == 9 {
                for i in [0, 4] where still.intrinsics[i].isFinite && still.intrinsics[i] > 0 {
                    guard abs(still.intrinsics[i] / lens[i] - 1) <= maxFocalDifference else { return refuse("otherFocalLength") }
                }
            }
            out.intrinsics = lens
            from.append("lens")
        }
        if !still.poseSound {
            guard gap <= maxPoseGapSeconds else { return refuse("videoFrameTooFarInTime") }
            guard near.trackingNormal else { return refuse("trackingNotNormal") }
            out.pose = near.pose
            out.trackingNormal = true
            from.append("pose")
        }
        return .success(Mended(reading: out, from: from.joined(separator: "+")))
    }

    public struct Refusal: Error, Equatable {
        public var why: String
        init(_ why: String) { self.why = why }
    }

    /// The record of an unsound `still` and of what `mend` made of it.
    public static func fault(_ still: CameraReading, request: Int, scanStart: Double?, trackingState: String,
                             outcome: Result<Mended, Refusal>, video: [CameraReading]) -> StillFault {
        func bad(_ m: [Double]) -> [Int] { m.indices.filter { !m[$0].isFinite } }
        func plain(_ m: [Double]) -> [Double?] { m.map { $0.isFinite ? $0 : nil } }
        var why: String?
        if case .failure(let refusal) = outcome { why = refusal.why }
        let gap = video.map { abs($0.timestamp - still.timestamp) }.filter(\.isFinite).min()
        let seconds = scanStart.map { still.timestamp - $0 }.flatMap { $0.isFinite ? ($0 * 1000).rounded() / 1000 : nil }
        return StillFault(request: request, scanSeconds: seconds,
                          badIntrinsics: bad(still.intrinsics), badPose: bad(still.pose),
                          infinite: (still.intrinsics + still.pose).filter(\.isInfinite).count,
                          intrinsics: plain(still.intrinsics), pose: plain(still.pose),
                          referenceWidth: still.width.isFinite ? still.width : nil,
                          referenceHeight: still.height.isFinite ? still.height : nil,
                          trackingState: trackingState, mended: why == nil, why: why,
                          videoGapMS: gap.map { ($0 * 10000).rounded() / 10 })
    }
}
