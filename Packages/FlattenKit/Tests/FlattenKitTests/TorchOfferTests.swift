import XCTest
@testable import FlattenKit

/// The flashlight offer as data (ScanRules.swift): which screens say the light is
/// too dark, how long it must stay so, and the cue that takes the light cue's place.
final class TorchOfferTests: XCTestCase {
    let tuning = ScanRuleTuning()

    func reading(_ t: Double, luma: Float, blown: Float = 0) -> FrameReading {
        FrameReading(
            timestamp: t, trackingNormal: true, exposure: 0.009, focalVideoPixels: 1395,
            motion: MotionSample(timestamp: t, angularDegreesPerSecond: 0.8, translationMMPerSecond: 3),
            depth: ScanDepthReading(validShare: 1, medianMeters: 0.27, planeResidualMM: 1),
            light: LightReading(meanLuma: luma, blownShare: blown),
            outline: OutlineReading(found: true, areaShare: 0.4, touchesEdge: false, extentShare: 0.7))
    }

    func testIdleScreenFlagsDarkNotGlare() {
        let dark = ScanRules.idleScreen(reading(0, luma: 10), tuning: tuning)
        XCTAssertTrue(dark.lowLight)
        XCTAssertEqual(dark.cue, ScanRules.lowLightCue)
        XCTAssertFalse(dark.torchOffer, "the rules never offer by themselves")
        let glare = ScanRules.idleScreen(reading(0, luma: 128, blown: 0.9), tuning: tuning)
        XCTAssertFalse(glare.lowLight)
        XCTAssertEqual(glare.cue, "Tilt to lose the glare")
        let fine = ScanRules.idleScreen(reading(0, luma: 128), tuning: tuning)
        XCTAssertFalse(fine.lowLight)
        XCTAssertEqual(fine.cue, "Hold still, then tap")
    }

    func testOfferReplacesOnlyTheDarkCue() {
        let dark = ScanRules.idleScreen(reading(0, luma: 10), tuning: tuning)
        let offered = ScanRules.offeringTorch(dark)
        XCTAssertTrue(offered.torchOffer)
        XCTAssertEqual(offered.cue, "Low light. Turn on the flashlight?")
        XCTAssertEqual(offered.met, dark.met)
        XCTAssertEqual(offered.fraction, dark.fraction)
        // Another cue stays as it was.
        var other = dark
        other.cue = "Point at the page"
        XCTAssertEqual(ScanRules.offeringTorch(other).cue, "Point at the page")
    }

    func testWatchWaitsThenOffersAndResets() {
        var watch = TorchOfferWatch(patienceSeconds: tuning.torchOfferPatienceSeconds)
        XCTAssertEqual(tuning.torchOfferPatienceSeconds, 1.5)
        XCTAssertFalse(watch.update(lowLight: true, time: 10))
        XCTAssertFalse(watch.update(lowLight: true, time: 11.4))
        XCTAssertTrue(watch.update(lowLight: true, time: 11.5))
        XCTAssertTrue(watch.update(lowLight: true, time: 13))
        // One good reading starts the wait over.
        XCTAssertFalse(watch.update(lowLight: false, time: 13.1))
        XCTAssertFalse(watch.update(lowLight: true, time: 13.2))
        XCTAssertFalse(watch.update(lowLight: true, time: 14.6))
        XCTAssertTrue(watch.update(lowLight: true, time: 14.7))
        // Time running backwards (a new session) starts it over too.
        XCTAssertFalse(watch.update(lowLight: true, time: 1))
        watch.reset()
        XCTAssertFalse(watch.update(lowLight: true, time: 2))
    }

    func testScanningScreenFlagsDarkLight() {
        // The scan's own screen carries the same flag; its decisions and cues
        // do not depend on it.
        let dark = ScanRun(options: ScanOptions(), tuning: tuning)
        let bright = ScanRun(options: ScanOptions(), tuning: tuning)
        var darkScreen = ScanScreen(), brightScreen = ScanScreen()
        var darkDecision = ScanDecision.goOn
        for i in 0..<12 {
            let t = Double(i) * 0.1
            (darkScreen, darkDecision) = dark.update(reading(t, luma: 10), position: .zero)
            (brightScreen, _) = bright.update(reading(t, luma: 128), position: .zero)
        }
        XCTAssertTrue(darkScreen.lowLight)
        XCTAssertFalse(brightScreen.lowLight)
        XCTAssertFalse(darkScreen.torchOffer)
        XCTAssertEqual(darkDecision, .goOn)
    }
}
