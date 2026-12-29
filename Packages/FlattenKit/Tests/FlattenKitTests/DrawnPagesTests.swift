import Foundation
import XCTest
import FlattenEval
import FlattenKit

/// Six drawn pages, flattened as the app does, for tools/drawn_scores.py to score (docs/EVAL_LOOP.md,
/// "Drawn pages"). Runs only when FLATSCAN_DRAWN names a folder to write to; CI's flattenkit-linux sets it.
/// It is here and not in `flatscan-analyze` because the key of the kit (tools/verified) is made from the kit's
/// sources: a scene that changes must not make a scored kit look unscored.
final class DrawnPagesTests: XCTestCase {
    /// One scene: what the camera sees, and where the print's truth lies.
    struct Scene {
        var name: String
        var sheet: SheetSpec
        /// The page's light at a place on the paper, 1 for full light.
        var light: (_ s: Double, _ t: Double) -> Double = { _, _ in 1 }
        var distance = 0.36
        /// The page's place in the picture: how far its middle lies from the picture's, in reference pixels (of 1920).
        var aside = 0.0
        /// How far the picture is turned on the page, degrees.
        var roll = 3.0
        /// An open book: two pages that meet at half the sheet's length.
        var book = false
    }

    static let scenes: [Scene] = {
        let letter = SheetSpec()
        // Two pages of 190 by 250 mm. Each dives to the spine over its last 4 cm.
        var spread = SheetSpec()
        spread.length = 0.38; spread.width = 0.25
        spread.creasePositions = [0.19]; spread.foldAnglesDeg = [70]
        spread.bends = [.init(from: 0.13, to: 0.19, turnDeg: -35), .init(from: 0.19, to: 0.25, turnDeg: -35)]
        return [
            Scene(name: "flat", sheet: letter),
            Scene(name: "folded", sheet: .letter(foldAnglesDeg: [28, -28])),
            Scene(name: "curled", sheet: .curledEnds(curl: 0.09, turnDeg: 40)),
            Scene(name: "book", sheet: spread, light: { s, _ in
                // The shade in the gutter: the page towards the lamp casts it over the other.
                s < 0.19 ? 1 - 0.15 * max(0, 1 - (0.19 - s) / 0.012) : 1 - 0.55 * max(0, 1 - (s - 0.19) / 0.012)
            }, distance: 0.42, book: true),
            Scene(name: "uneven-light", sheet: letter, light: { s, t in
                // A lamp to one side, and the soft shadow of a hand over one corner.
                let lamp = 1 - 0.3 * t / 0.2159
                let far = ((s - 0.23) * (s - 0.23) + (t - 0.06) * (t - 0.06)).squareRoot()
                let shadow = min(1, max(0, (0.065 - far) / 0.02))
                return lamp * (1 - 0.25 * shadow)
            }),
            // Turned, and too far to one side: the photo loses a corner, and 3 cm of its border shows the page.
            Scene(name: "off-the-edge", sheet: letter, aside: 315, roll: 30),
        ]
    }()

    /// Print on a page `w` wide and `h` high at (x, y) from its top left corner, as it is read; metres. Ink 0 to 1: rows of
    /// words, three long rules across and two down.
    static let ruleHalf = 0.00025
    static func print(x: Double, y: Double, w: Double, h: Double) -> Double {
        let margin = 0.018
        guard x > margin, x < w - margin, y > margin, y < h - margin else { return 0 }
        func stroke(_ d: Double) -> Double { min(1, max(0, (ruleHalf + 0.00006 - d) / 0.00012)) }
        var ink = 0.0
        for at in rulesDown(h) { ink = max(ink, stroke(abs(y - at))) }
        for at in rulesAcross(w) { ink = max(ink, stroke(abs(x - at))) }
        if ink > 0 { return ink }
        // Text between the two rules down, clear of every rule.
        let left = margin + 0.006, right = w - margin - 0.006
        guard x > left, x < right, rulesDown(h).allSatisfy({ abs(y - $0) > 0.004 }) else { return 0 }
        let pitch = 0.0065, row = (y / pitch).rounded(.down), up = y - row * pitch
        guard up > 0.002, up < 0.0042, row.truncatingRemainder(dividingBy: 9) != 0 else { return 0 }
        // Words of 6 to 18 mm.
        var hash = UInt64(row) &* 2_654_435_761 &+ 99, at = left
        while at < right {
            hash = (hash ^ (hash >> 29)) &* 0xBF58_476D_1CE4_E5B9
            let word = 0.006 + Double((hash >> 40) & 0xFF) / 255 * 0.012
            if x < at { return 0 }
            if x < at + word, at + word < right {
                let letter = ((x - at) / 0.0016).truncatingRemainder(dividingBy: 1)
                return letter < 0.32 || (up < 0.0024 && letter < 0.75) ? 0.95 : 0
            }
            at += word + 0.0028
        }
        return 0
    }
    /// The long rules' places: across the page (distances down it), and down the page (distances across it).
    static func rulesDown(_ h: Double) -> [Double] { [0.03, h / 2, h - 0.03] }
    static func rulesAcross(_ w: Double) -> [Double] { [0.021, w - 0.021] }

    static func capture(_ scene: Scene) -> SyntheticCapture {
        var cfg = SyntheticConfig()
        cfg.sheet = scene.sheet
        cfg.distance = scene.distance
        cfg.cx += scene.aside
        cfg.tiltDeg = 8; cfg.rollDeg = scene.roll
        cfg.frameCount = 24; cfg.noiseSigma = 0.003; cfg.noiseCorrelationRadius = 2; cfg.depthSmoothingRadius = 1
        cfg.stillWidth = 4032; cfg.stillHeight = 3024
        cfg.seed = 7
        var table = SyntheticScene.desk(otherSheets: 0)
        table.printMargin = 0
        let length = scene.sheet.length, width = scene.sheet.width
        table.ink = { s, t in
            // A letter's lines run along t, a book's along s.
            let mark: Double
            if scene.book {
                let half = length / 2
                mark = print(x: s < half ? s : s - half, y: width - t, w: half, h: width)
            } else {
                mark = print(x: t, y: s, w: width, h: length)
            }
            // Paper has grain, and the light falls on paper and print alike.
            var g = UInt64(bitPattern: Int64(s * 20000)) &* 73_856_093 ^ UInt64(bitPattern: Int64(t * 20000)) &* 19_349_663
            g = (g ^ (g >> 31)) &* 0x94D0_49BB_1331_11EB
            let grain = 1 - 0.02 * Double((g >> 40) & 0xFF) / 255
            return (1 - grain * scene.light(s, t) * (1 - 0.87 * mark)) / 0.87
        }
        cfg.scene = table
        return makeSyntheticCapture(cfg)
    }

    struct Truth: Encodable {
        var kind = "sheet", photo: String, width: Int, height: Int
        /// The page's corners in the photo; past its border where the page goes off it.
        var corners: [[Double]]
        /// The picture's sides on paper, mm, across and down as it is saved.
        var sizeMM: [Double]
        /// Two places on the gutter, in the photo.
        var points: [[Double]]?
        /// How many long rules were drawn: three across each page and two down it.
        var rulesDrawn: Int
        /// Which way the pictures were turned when saved, quarter turns clockwise.
        var turns: Int
        var verdict: String, reason: String
        var seconds: Double
    }

    func testDrawnPages() throws {
        guard let out = ProcessInfo.processInfo.environment["FLATSCAN_DRAWN"], !out.isEmpty else {
            throw XCTSkip("FLATSCAN_DRAWN names no folder to write to")
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        // One scene alone, while working on it.
        let only = ProcessInfo.processInfo.environment["FLATSCAN_DRAWN_ONLY"] ?? ""
        for scene in Self.scenes where only.isEmpty || only == scene.name {
            let cap = Self.capture(scene)
            let photo = try XCTUnwrap(cap.still), still = try XCTUnwrap(cap.manifest.stills.first)
            let result = try flattenCapture(manifest: cap.manifest, still: photo, options: .app, depth: { cap.depthMaps[$0.index] })
            // A letter's print runs down the photo's long side: held upright, as the app saves it.
            let turns = scene.book ? 0 : 1
            let saved = result.saved(quarterTurnsClockwise: turns)
            let folder = URL(fileURLWithPath: out).appendingPathComponent(scene.name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            func write(_ data: Data, _ name: String) throws { try data.write(to: folder.appendingPathComponent(name)) }
            try write(photo.ppmData(), still.imageFile)
            try write(saved.flattened.ppmData(), "flattened.ppm")
            try write(enc.encode(saved.summary), "flatten.json")
            for (i, page) in saved.pages.enumerated() { try write(page.image.ppmData(), "flattened-page\(i + 1).ppm") }
            if let cut = CutInPhoto(of: result, still: still, width: photo.width, height: photo.height) {
                try write(JSONEncoder().encode(cut), "cut-in-photo.json")
            }
            let camera = try XCTUnwrap(cap.stillTruePose).inverseRigid, lens = try XCTUnwrap(cap.stillIntrinsics)
            func place(_ s: Double, _ t: Double) throws -> [Double] {
                let p = try XCTUnwrap(lens.project(camera.transformPoint(cap.sheet.point(s: s, t: t))))
                return [p.x, p.y]
            }
            let long = scene.sheet.length * 1000, short = scene.sheet.width * 1000
            let truth = Truth(photo: still.imageFile, width: photo.width, height: photo.height,
                              corners: try XCTUnwrap(cap.trueCornersInStill).map { [$0.x, $0.y] },
                              sizeMM: scene.book ? [long, short] : [short, long],
                              points: scene.book ? [try place(0.19, 0.0125), try place(0.19, 0.2375)] : nil,
                              rulesDrawn: scene.book ? 10 : 5, turns: turns, verdict: saved.summary.verdict.grade.rawValue, reason: saved.summary.verdict.reason,
                              seconds: saved.summary.timings.total)
            try write(enc.encode(truth), "truth.json")
            Swift.print("drawn page \(scene.name): \(saved.summary.widthMM) x \(saved.summary.heightMM) mm, \(truth.verdict); \(saved.summary.plainWords)")
        }
    }
}
