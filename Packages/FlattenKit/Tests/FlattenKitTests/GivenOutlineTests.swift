import Foundation
import XCTest
@testable import FlattenKit

/// The person's own outline (GivenOutline.swift, UserOutline.swift), and what is shown when
/// no outline was found (Stages/NoPagePicture.swift).
final class GivenOutlineTests: XCTestCase {
    private func config(folds: [Double], scene: SyntheticScene?, tilt: Double, seed: UInt64 = 1) -> SyntheticConfig {
        var cfg = SyntheticConfig()
        cfg.sheet = .letter(foldAnglesDeg: folds)
        cfg.scene = scene
        cfg.tiltDeg = tilt; cfg.distance = 0.42; cfg.seed = seed
        cfg.frameCount = 6; cfg.noiseSigma = 0.003
        cfg.stillWidth = 1008; cfg.stillHeight = 756
        return cfg
    }

    private func flatten(_ cap: SyntheticCapture, _ adjust: (inout FlattenOptions) -> Void = { _ in }) throws -> FlattenResult {
        var options = FlattenOptions()
        options.dpi = 100
        adjust(&options)
        let maps = cap.depthMaps
        return try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), stillIndex: 0,
                                  options: options, depth: { maps[$0.index] })
    }

    /// The four true corners, in order round the page.
    private func truth(_ cap: SyntheticCapture) throws -> [Vec2] {
        let c = try XCTUnwrap(cap.trueCornersInStill)
        let mx = c.reduce(0) { $0 + $1.x } / 4, my = c.reduce(0) { $0 + $1.y } / 4
        return c.sorted { atan2($0.y - my, $0.x - mx) < atan2($1.y - my, $1.x - mx) }
    }

    /// The farthest a corner of the result lies from the given one nearest it, pixels.
    private func farthest(_ found: [[Double]], from given: [Vec2]) -> Double {
        found.map { f in
            given.map { g in ((f[0] - g.x) * (f[0] - g.x) + (f[1] - g.y) * (f[1] - g.y)).squareRoot() }.min() ?? 1e9
        }.max() ?? 1e9
    }

    func testAGivenOutlineIsUsedAsItIs() throws {
        let cap = makeSyntheticCapture(config(folds: [25, -25], scene: .desk(), tilt: 15))
        let given = try truth(cap)
        for mesh in [false, true] {
            let r = try flatten(cap) { $0.givenOutline = given; $0.sheetMesh = mesh }
            let s = r.summary
            print("given, mesh \(mesh): \(s.plainWords)")
            XCTAssertEqual(s.pageFound, true)
            XCTAssertEqual(s.outlineSource, "given")
            XCTAssertNil(s.noPagePicture)
            XCTAssertEqual(s.pageConfidence, 1)
            XCTAssertEqual(s.confidenceCuts, [])
            XCTAssertNil(s.outlineMargin)
            XCTAssertTrue(r.outlinePools.isEmpty, "the page search ran")
            XCTAssertLessThan(farthest(try XCTUnwrap(s.pageCorners), from: given), 3)
            XCTAssertEqual(s.panelCount, 3)
            let sides = [try XCTUnwrap(s.pageWidthMM), try XCTUnwrap(s.pageHeightMM)].sorted()
            XCTAssertEqual(sides[0], 215.9, accuracy: 3)
            XCTAssertEqual(sides[1], 279.4, accuracy: 3)
            XCTAssertTrue(s.plainWords.contains("set by hand"), s.plainWords)
        }
        // The same corners the other way round come to the same page.
        let back = try flatten(cap) { $0.givenOutline = Array(given.reversed()) }
        XCTAssertLessThan(farthest(try XCTUnwrap(back.summary.pageCorners), from: given), 3)
    }

    /// The outline search misses the page's right half, say: the person's larger or smaller
    /// outline is what comes out, though it is no clean rectangle and no paper's shape.
    func testAnOddOutlineIsTrusted() throws {
        let cap = makeSyntheticCapture(config(folds: [], scene: .desk(), tilt: 12))
        let page = try truth(cap)
        // The first half of the page, its cut slanting: one corner off square by some degrees.
        func between(_ a: Vec2, _ b: Vec2, _ f: Double) -> Vec2 { Vec2(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f) }
        let half = [page[0], between(page[0], page[1], 0.45), between(page[3], page[2], 0.6), page[3]]
        let r = try flatten(cap) { $0.givenOutline = half; $0.sheetMesh = true }
        let s = r.summary
        XCTAssertEqual(s.pageFound, true)
        XCTAssertEqual(s.pageConfidence, 1)
        XCTAssertFalse(s.warnings.contains { $0.contains("clean rectangle") || $0.contains("go on beyond") }, "\(s.warnings)")
        XCTAssertNotEqual(s.pageMark.reason, PageMarkReason.edgesUncertain)
        // The sides stay where they were put: the net does not grow back over the page.
        XCTAssertLessThan(farthest(try XCTUnwrap(s.pageCorners), from: half), 4)
        XCTAssertLessThan(max(s.widthMM, s.heightMM), 235)
    }

    func testAnOutlineIsUsedWhereNoneIsFound() throws {
        var desk = SyntheticScene.desk()
        desk.pagePresent = false
        let cap = makeSyntheticCapture(config(folds: [], scene: desk, tilt: 10, seed: 4))
        XCTAssertEqual(try flatten(cap).summary.pageFound, false)
        let box = GivenOutline.inset(photoWidth: 1008, photoHeight: 756, share: 0.25)
        let s = try flatten(cap) { $0.givenOutline = box }.summary
        XCTAssertEqual(s.pageFound, true)
        XCTAssertLessThan(farthest(try XCTUnwrap(s.pageCorners), from: box), 3)
        XCTAssertFalse(s.warnings.contains { $0.contains("edges were not found") })
    }

    func testBadOutlinesAreRefused() throws {
        func problem(_ p: [(Double, Double)]) -> GivenOutline.Problem? {
            GivenOutline.problem(corners: p.map { Vec2($0.0, $0.1) }, photoWidth: 400, photoHeight: 300)
        }
        XCTAssertNil(problem([(50, 50), (350, 50), (350, 250), (50, 250)]))
        XCTAssertNil(problem([(50, 250), (350, 250), (350, 50), (50, 50)]), "either way round")
        XCTAssertNil(problem([(0, 0), (400, 0), (400, 300), (0, 300)]), "the whole photo")
        XCTAssertEqual(problem([(50, 50), (350, 50), (350, 250)]), .notFourCorners)
        XCTAssertEqual(problem([(50, 50), (.nan, 50), (350, 250), (50, 250)]), .notFourCorners)
        XCTAssertEqual(problem([(50, 50), (350, 250), (350, 50), (50, 250)]), .crossed)
        XCTAssertEqual(problem([(50, 50), (350, 50), (100, 100), (50, 250)]), .crossed, "dented")
        XCTAssertEqual(problem([(50, 50), (440, 50), (350, 250), (50, 250)]), .outsideThePhoto)
        XCTAssertEqual(problem([(50, 50), (55, 50), (55, 250), (50, 250)]), .tooSmall)
        XCTAssertEqual(problem([(50, 50), (200, 52), (350, 50), (200, 280)]), .crossed)
        XCTAssertEqual(problem([(50, 50), (200, 45), (350, 50), (200, 280)]), .tooNarrow)

        let cap = makeSyntheticCapture(config(folds: [], scene: .desk(), tilt: 5))
        XCTAssertThrowsError(try flatten(cap) { $0.givenOutline = [Vec2(1, 1), Vec2(900, 700), Vec2(900, 1), Vec2(1, 700)] }) {
            guard case FlattenError.badOutline(.crossed) = $0 else { return XCTFail("\($0)") }
        }
    }

    // MARK: No page

    /// Straight above a bare desk the photo is straightened and cut clean: no grey, most
    /// of the photo kept.
    func testNoPageGivesTheStraightenedPhoto() throws {
        var desk = SyntheticScene.desk()
        desk.pagePresent = false
        let cap = makeSyntheticCapture(config(folds: [], scene: desk, tilt: 3, seed: 4))
        let r = try flatten(cap) { $0.background = (255, 0, 255) }
        let s = r.summary
        XCTAssertEqual(s.pageFound, false)
        XCTAssertEqual(s.noPagePicture, "plain")
        XCTAssertNil(s.outlineSource)
        XCTAssertEqual(r.flattened, try XCTUnwrap(r.plain))
        XCTAssertEqual(s.widthPixels, r.flattened.width)
        XCTAssertEqual(s.heightPixels, r.flattened.height)
        XCTAssertEqual(uncovered(r.flattened, (255, 0, 255)), 0, "pixels the photo does not cover")
        XCTAssertEqual(s.pageMark.mark, .look)
        XCTAssertEqual(s.pageMark.reason, PageMarkReason.edgesNotFound)
    }

    /// Seen aslant, straightening would cut much of the photo away: the photo is shown.
    func testNoPageSeenAslantGivesThePhotoItself() throws {
        var desk = SyntheticScene.desk()
        desk.pagePresent = false
        let cap = makeSyntheticCapture(config(folds: [], scene: desk, tilt: 35, seed: 4))
        let r = try flatten(cap)
        XCTAssertEqual(r.summary.pageFound, false)
        XCTAssertEqual(r.summary.noPagePicture, "photo")
        XCTAssertEqual(r.flattened, try XCTUnwrap(cap.still))
        XCTAssertEqual(r.layout.width, 1008)
        XCTAssertEqual(r.layout.height, 756)
        XCTAssertGreaterThan(r.summary.dpi, 20)
        XCTAssertEqual(r.summary.pageMark.mark, .look)
    }

    private func uncovered(_ image: RGB8Image, _ colour: (UInt8, UInt8, UInt8)) -> Int {
        var n = 0
        for i in stride(from: 0, to: image.pixels.count, by: 3) {
            let same = image.pixels[i] == colour.0 && image.pixels[i + 1] == colour.1 && image.pixels[i + 2] == colour.2
            if same { n += 1 }
        }
        return n
    }

    // MARK: The file

    func testTheOutlineFileReadsAsAMarkedOutline() throws {
        let corners = [Vec2(400.04, 300), Vec2(3600, 310), Vec2(3590, 2700), Vec2(410, 2690)]
        let made = UserOutline(photo: "image_0002.heic", width: 4032, height: 3024, corners: corners,
                               replaced: nil, app: "0.29 (1)", time: Date(timeIntervalSince1970: 1_790_000_000))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: made.encoded()) as? [String: Any])
        XCTAssertEqual(object["photo"] as? String, "image_0002.heic")
        XCTAssertEqual(object["width"] as? Int, 4032)
        XCTAssertEqual((object["corners"] as? [[Double]])?.count, 4)
        XCTAssertNil(object["replaced"])

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("outline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(UserOutline.load(from: folder))
        try made.encoded().write(to: folder.appendingPathComponent(UserOutline.fileName))
        let read = try XCTUnwrap(UserOutline.load(from: folder))
        XCTAssertEqual(read, made)
        // A photo decoded at half size gets the corners at half size.
        let half = try XCTUnwrap(read.outline(width: 2016, height: 1512))
        XCTAssertEqual(half[1].x, 1800, accuracy: 0.1)
        XCTAssertEqual(half[2].y, 1350, accuracy: 0.1)
        // An outline that cannot be used is not handed on.
        var crossed = read
        crossed.corners.swapAt(1, 2)
        XCTAssertNil(crossed.outline(width: 4032, height: 3024))
    }

    /// A new or changed outline sends the capture again; captures without one keep the
    /// marks they had.
    func testTheOutlineIsPartOfWhatWasSent() {
        var facts: [String: (Int64, TimeInterval)] = ["capture.json": (10, 1), "flatten.json": (5, 2)]
        let before = UploadQueue.fingerprint { facts[$0] }
        XCTAssertFalse(before.contains("outline"))
        facts[UserOutline.fileName] = (300, 3)
        let after = UploadQueue.fingerprint { facts[$0] }
        XCTAssertNotEqual(before, after)
        facts[UserOutline.fileName] = (300, 4)
        XCTAssertNotEqual(after, UploadQueue.fingerprint { facts[$0] })
    }
}
