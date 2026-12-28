import XCTest
@testable import FlattenKit

final class StillCameraTests: XCTestCase {
    private let pose: [Double] = [1, 0, 0, 0.1, 0, 1, 0, 0.2, 0, 0, 1, 0.3, 0, 0, 0, 1]
    private func video(_ t: Double, focal: Double = 1400, tracking: Bool = true) -> CameraReading {
        var moved = pose
        moved[3] = t
        return CameraReading(timestamp: t, intrinsics: [focal, 0, 960, 0, focal, 720, 0, 0, 1],
                             width: 1920, height: 1440, pose: moved, trackingNormal: tracking)
    }
    private func still(_ t: Double, intrinsics: [Double]? = nil, pose: [Double]? = nil,
                       width: Double = 4032, height: Double = 3024) -> CameraReading {
        CameraReading(timestamp: t, intrinsics: intrinsics ?? [Double](repeating: .nan, count: 9),
                      width: width, height: height, pose: pose ?? self.pose, trackingNormal: true)
    }
    private func why(_ r: Result<StillCamera.Mended, StillCamera.Refusal>) -> String? {
        if case .failure(let e) = r { return e.why }
        return nil
    }

    func testTheLensComesFromTheNearestVideoFrameScaled() throws {
        let trail = [video(1.000, focal: 1300), video(1.033), video(1.067, focal: 1500)]
        let mended = try StillCamera.mend(still(1.040), from: trail).get()
        XCTAssertEqual(mended.from, "lens")
        let lens: [Double] = [2940, 0, 2016, 0, 2940, 1512, 0, 0, 1]
        for (got, want) in zip(mended.reading.intrinsics, lens) {
            XCTAssertEqual(got, want, accuracy: 1e-9)
        }
        XCTAssertEqual(mended.reading.pose, pose, "a sound pose is kept")
        XCTAssertTrue(mended.reading.lensSound)
    }

    func testAPoseComesOnlyFromAFrameCloseInTime() throws {
        var bad = pose
        bad[7] = .infinity
        let sound: [Double] = [2940, 0, 2016, 0, 2940, 1512, 0, 0, 1]
        let mended = try StillCamera.mend(still(1.01, intrinsics: sound, pose: bad), from: [video(1)]).get()
        XCTAssertEqual(mended.from, "pose")
        XCTAssertEqual(mended.reading.pose, video(1).pose)
        XCTAssertEqual(mended.reading.intrinsics, sound)
        XCTAssertEqual(try StillCamera.mend(still(1.01, pose: bad), from: [video(1)]).get().from, "lens+pose")
        // 40 ms: near enough for the lens, not for the pose.
        XCTAssertNoThrow(try StillCamera.mend(still(1.04), from: [video(1)]).get())
        XCTAssertEqual(why(StillCamera.mend(still(1.04, pose: bad), from: [video(1)])), "videoFrameTooFarInTime")
        XCTAssertEqual(why(StillCamera.mend(still(1.01, pose: bad), from: [video(1, tracking: false)])), "trackingNotNormal")
    }

    func testWhatCannotBeMendedIsRefused() {
        XCTAssertEqual(why(StillCamera.mend(still(1.06), from: [video(1)])), "videoFrameTooFarInTime")
        XCTAssertEqual(why(StillCamera.mend(still(1), from: [])), "noVideoFrame")
        XCTAssertEqual(why(StillCamera.mend(still(.nan), from: [video(1)])), "noTime")
        XCTAssertEqual(why(StillCamera.mend(still(1, height: 2268), from: [video(1)])), "otherShape")
        XCTAssertEqual(why(StillCamera.mend(still(1, width: 0), from: [video(1)])), "noSize")
        // A video frame whose own numbers are bad stands in for nothing.
        XCTAssertEqual(why(StillCamera.mend(still(1), from: [video(1, focal: .nan)])), "noVideoFrame")
        // The focal length the photo does give must be the video's.
        var part = [Double](repeating: .nan, count: 9)
        part[4] = 3300
        XCTAssertEqual(why(StillCamera.mend(still(1, intrinsics: part), from: [video(1)])), "otherFocalLength")
        part[4] = 2950
        XCTAssertNil(why(StillCamera.mend(still(1, intrinsics: part), from: [video(1)])))
    }

    func testTheFaultSaysWhichNumbersInPlainJSON() throws {
        let k: [Double] = [2940, 0, .nan, 0, 2940, .infinity, 0, 0, 1]
        var bad = pose
        bad[11] = .nan
        let photo = still(1.01, intrinsics: k, pose: bad)
        let fault = StillCamera.fault(photo, request: 1, scanStart: 1, trackingState: "normal",
                                      outcome: StillCamera.mend(photo, from: []), video: [video(1)])
        XCTAssertEqual(fault.badIntrinsics, [2, 5])
        XCTAssertEqual(fault.badPose, [11])
        XCTAssertEqual(fault.infinite, 1)
        XCTAssertEqual(fault.scanSeconds, 0.01)
        XCTAssertEqual(fault.videoGapMS, 10)
        XCTAssertFalse(fault.mended)
        XCTAssertEqual(fault.why, "noVideoFrame")
        // Encodes with no strategy for numbers that are not finite, and reads back.
        let data = try JSONEncoder().encode(fault)
        XCTAssertEqual(try JSONDecoder().decode(StillFault.self, from: data), fault)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("null"))
    }
}
