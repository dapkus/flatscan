import XCTest
@testable import FlattenKit

/// After a scan, "Start by itself" waits for a new page (PageChangeWatch): question
/// (g), a book's page turned under the phone never started by itself. Made-up
/// readings, ten a second; the "pictures" are made-up thumbnails.
final class PageChangeTests: XCTestCase {
    let tuning = ScanRuleTuning()

    /// Two unlike pages, as 16 × 16 grey thumbnails, with a little noise.
    func page(_ which: Int, noise seed: Int = 0) -> [UInt8] {
        (0..<256).map { i in
            let x = Double(i % 16), y = Double(i / 16)
            let base = which == 0
                ? 128 + 60 * sin(x * 0.7) * cos(y * 0.4)
                : 128 + 60 * sin(y * 1.1 + 1) * cos(x * 0.3)
            let jitter = Double((i * 7919 + seed * 104729) % 7) - 3
            return UInt8(max(0, min(255, base + jitter)))
        }
    }

    let corners = [CGPoint(x: 0.2, y: 0.15), CGPoint(x: 0.8, y: 0.15), CGPoint(x: 0.8, y: 0.85),
                   CGPoint(x: 0.2, y: 0.85)]

    func outline(_ thumb: [UInt8], shift: CGFloat = 0, scale: CGFloat = 1) -> OutlineReading {
        let moved = corners.map { CGPoint(x: 0.5 + ($0.x - 0.5) * scale + shift, y: 0.5 + ($0.y - 0.5) * scale) }
        return OutlineReading(found: true, areaShare: 0.4, touchesEdge: false, extentShare: 0.7,
                              imageCorners: moved, thumb: thumb)
    }

    /// Feeds `count` readings from `start`; returns the time and reason of the
    /// first re-arm.
    func feed(_ watch: inout PageChangeWatch, from start: Double, count: Int,
              _ make: (Int) -> (seen: Bool, outline: OutlineReading?, steady: Bool)) -> (Double, String)? {
        for i in 0..<count {
            let t = start + Double(i) * 0.1
            let r = make(i)
            if let why = watch.update(time: t, pageSeen: r.seen, outline: r.outline, steady: r.steady) {
                return (t, why)
            }
        }
        return nil
    }

    func testThumbnailsIgnoreBrightnessAndContrast() {
        let a = page(0)
        let brighter = a.map { UInt8(min(255, Int($0) / 2 + 90)) }
        XCTAssertLessThan(PagePicture.difference(a, brighter) ?? 9, 0.05)
        XCTAssertLessThan(PagePicture.difference(a, page(0, noise: 5)) ?? 9, 0.15)
        XCTAssertGreaterThan(PagePicture.difference(a, page(1)) ?? 0, 0.6)
        XCTAssertNil(PagePicture.difference(a, [UInt8](repeating: 128, count: 256)), "a blank picture")
        XCTAssertNil(PagePicture.difference(a, Array(a.prefix(100))))
    }

    /// Sampling inside a quad: a picture dark on its left half and light on its
    /// right gives a thumbnail dark on the left and light on the right, and the
    /// same quad given the other way up gives it upside down.
    func testThumbnailSamplesInsideTheQuad() {
        let luma: (Double, Double) -> UInt8 = { x, _ in x < 0.5 ? 20 : 220 }
        let thumb = PagePicture.sample(corners: corners, size: 4, luma: luma)
        XCTAssertEqual(thumb.count, 16)
        XCTAssertEqual(Array(thumb.prefix(4)), [20, 20, 220, 220])
        let turned = [corners[2], corners[3], corners[0], corners[1]]
        XCTAssertEqual(Array(PagePicture.sample(corners: turned, size: 4, luma: luma).prefix(4)), [220, 220, 20, 20])
    }

    /// The same page, untouched and steady, for 30 s: never re-armed.
    func testSamePageHeldThirtySecondsIsNotScannedAgain() {
        var watch = PageChangeWatch(tuning: tuning)
        let out = feed(&watch, from: 0, count: 300) { i in
            (true, self.outline(self.page(0, noise: i), shift: CGFloat(i % 3) * 0.002), true)
        }
        XCTAssertNil(out.map { "\($0)" })
    }

    /// The page turned in place: the hand and the turning leaf hide the outline
    /// and move it about, then the next spread lies where the last one did.
    func testPageTurnedInPlace() {
        var watch = PageChangeWatch(tuning: tuning)
        let out = feed(&watch, from: 0, count: 60) { i in
            switch i {
            case ..<20: return (true, self.outline(self.page(0, noise: i)), true)
            case 20..<24: return (false, OutlineReading(found: false, areaShare: 0, touchesEdge: false), true)
            case 24..<27: return (true, self.outline(self.page(1), shift: 0.2, scale: 0.6), true)
            default: return (true, self.outline(self.page(1, noise: i)), true)
            }
        }
        XCTAssertEqual(out?.1, "picture")
        XCTAssertEqual(out?.0 ?? -1, 2.7 + 0.5, accuracy: 1e-6)
    }

    /// Swung away and back: the phone moving for a second (the outline seen or
    /// not), then held over the same page again. Or away with no page for a
    /// second.
    func testCameraSwungAwayAndBack() {
        var watch = PageChangeWatch(tuning: tuning)
        let out = feed(&watch, from: 0, count: 50) { i in
            switch i {
            case ..<20: return (true, self.outline(self.page(0)), true)
            case 20..<30: return (i % 2 == 0, self.outline(self.page(0), shift: 0.15), false)
            default: return (true, self.outline(self.page(0)), true)
            }
        }
        XCTAssertEqual(out?.1, "moved")
        XCTAssertEqual(out?.0 ?? -1, 3.0, accuracy: 1e-6)

        var away = PageChangeWatch(tuning: tuning)
        let gone = feed(&away, from: 0, count: 50) { i in
            i < 20 || i >= 32 ? (true, self.outline(self.page(0)), true)
                : (false, OutlineReading(found: false, areaShare: 0, touchesEdge: false), true)
        }
        XCTAssertEqual(gone?.1, "gone")
        XCTAssertEqual(gone?.0 ?? -1, 3.0, accuracy: 1e-6)
    }

    /// A hand passing over the page (0.4 s), the phone still: the same page
    /// remains, and is not scanned again. A hand that stays over the page half a
    /// second or more, the outline where it was, re-arms it, once: the chosen
    /// limit of telling a hand from a new page by the picture alone.
    func testHandPassingOverIsNotANewPage() {
        var watch = PageChangeWatch(tuning: tuning)
        let passing = feed(&watch, from: 0, count: 300) { i in
            if (50..<54).contains(i) || (150..<154).contains(i) {
                return (true, self.outline(self.page(1)), true)
            }
            if (100..<104).contains(i) {
                return (true, self.outline(self.page(1), shift: 0.2, scale: 0.7), true)
            }
            return (true, self.outline(self.page(0, noise: i)), true)
        }
        XCTAssertNil(passing.map { "\($0)" })

        var lingering = PageChangeWatch(tuning: tuning)
        let stays = feed(&lingering, from: 0, count: 100) { i in
            (true, self.outline((50..<60).contains(i) ? self.page(1) : self.page(0)), true)
        }
        XCTAssertEqual(stays?.1, "picture")
    }

    /// A new page laid down elsewhere in the view: the outline moved, and settled.
    func testNewPagePutDownElsewhere() {
        var watch = PageChangeWatch(tuning: tuning)
        let out = feed(&watch, from: 0, count: 60) { i in
            (true, i < 20 ? self.outline(self.page(0)) : self.outline(self.page(0), shift: 0.12, scale: 0.9), true)
        }
        XCTAssertEqual(out?.1, "place")
        XCTAssertEqual(out?.0 ?? -1, 3.0, accuracy: 1e-6)
    }

    /// Through ScanIdle: after a scan, the same spread in view says so and does not
    /// start; the page turned, it starts by itself, and the wait records why.
    func testBookPageAfterPage() {
        var idle = ScanIdle(tuning: tuning)
        idle.setAutoStart(true)
        idle.scanEnded()
        var start: Double?
        var cues: [String] = []
        for i in 0..<200 {
            let t = Double(i) * 0.1
            let turned = i >= 150
            var r = FrameReading(
                timestamp: t, trackingNormal: true, exposure: 0.009, focalVideoPixels: 1395,
                motion: MotionSample(timestamp: t, angularDegreesPerSecond: 0.8, translationMMPerSecond: 3),
                depth: ScanDepthReading(validShare: 1, medianMeters: 0.27, planeResidualMM: 1),
                light: LightReading(meanLuma: 128, blownShare: 0))
            r.outline = outline(page(turned ? 1 : 0, noise: i))
            let out = idle.update(r, pageSeen: true)
            if let cue = out.screen.cue, cues.last != cue { cues.append(cue) }
            if out.start { start = t; break }
        }
        XCTAssertEqual(cues, [ScanIdle.scannedCue, "Hold still to scan"])
        XCTAssertEqual(start ?? -1, 15 + 0.5 + 0.6, accuracy: 1e-6)
        XCTAssertEqual(idle.wait.rearmedBy, "picture")
        XCTAssertEqual(idle.wait.started, "auto")
        XCTAssertEqual(idle.wait.unmetSeconds["armed"] ?? 0, 15.4, accuracy: 1e-6)
    }
}
