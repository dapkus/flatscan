import XCTest
import FlattenEval
@testable import FlattenKit

/// A spread's cut taken back to the photo (FlattenEval/CutInPhoto.swift): the evaluation's gutter score
/// stands on it.
final class CutInPhotoTests: XCTestCase {
    private func flattened() throws -> (result: FlattenResult, photo: RGB8Image, still: StillRecord) {
        var cfg = SyntheticConfig()
        cfg.surface = ConeSheetSpec.liftedCorner(lift: 0.04).surface()
        cfg.scene = .desk(otherSheets: 0)
        cfg.tiltDeg = 12
        cfg.noiseSigma = 0.003; cfg.frameCount = 12; cfg.seed = 5
        cfg.stillWidth = 1008; cfg.stillHeight = 756
        let cap = makeSyntheticCapture(cfg)
        let photo = try XCTUnwrap(cap.still)
        let maps = cap.depthMaps
        var options = FlattenOptions()
        options.dpi = 100
        options.makePlain = false
        options.sheetMesh = true
        options.evenShading = false          // the picture's colours stay the photo's
        let r = try flattenCapture(manifest: cap.manifest, still: photo, stillIndex: 0, options: options, depth: { maps[$0.index] })
        XCTAssertNotNil(r.mesh)
        return (r, photo, try XCTUnwrap(cap.manifest.stills.first))
    }

    private func cut(_ r: FlattenResult, axis: String, at: [Double]) -> FlattenResult {
        var r = r
        let extent = axis == "x" ? r.flattened.width : r.flattened.height
        r.spread = SpreadReport(split: true, axis: axis, extent: extent, gutter: at.map { $0 * Double(extent) }, score: 6,
                                source: "line", evidence: SpreadEvidence(), why: "", candidates: nil)
        return r
    }

    /// The photo at the place given has the colour the flattened picture shows; two pixels beside it, it has not.
    func testThePlaceInThePhotoIsWhereThePicturesColourCameFrom() throws {
        let (r, photo, still) = try flattened()
        let camera = still.intrinsics(forWidth: photo.width, height: photo.height)
        func meanDifference(shift: Double) -> Double {
            var sum = 0.0, count = 0.0
            for y in stride(from: 80, to: r.flattened.height - 80, by: 3) {
                for x in stride(from: 80, to: r.flattened.width - 80, by: 3) {
                    guard let p = r.placeInPhoto(x: Double(x), y: Double(y), camera: camera),
                          let c = photo.sample(x: p.x + shift, y: p.y) else { continue }
                    let shown = Double(r.flattened.pixels[(y * r.flattened.width + x) * 3])
                    sum += abs(c.0 - shown)
                    count += 1
                }
            }
            XCTAssertGreaterThan(count, 1000)
            return sum / count
        }
        let here = meanDifference(shift: 0), beside = meanDifference(shift: 2)
        print(String(format: "cut in photo: mean difference %.2f levels, %.2f two pixels beside", here, beside))
        XCTAssertLessThan(here, 0.4 * beside)
    }

    /// The middle column lies on the cut, from the picture's first edge to its last, and the others lie
    /// their millimetres to its side.
    func testTheStripLiesAlongTheCut() throws {
        let (whole, photo, still) = try flattened()
        let camera = still.intrinsics(forWidth: photo.width, height: photo.height)
        for axis in ["x", "y"] {
            let r = cut(whole, axis: axis, at: [0.48, 0.51])
            let c = try XCTUnwrap(CutInPhoto(of: r, still: still, width: photo.width, height: photo.height))
            XCTAssertEqual(c.photo, still.imageFile)
            XCTAssertEqual(c.places.count, 33)
            XCTAssertEqual(c.acrossMM.count, 51)
            XCTAssertEqual(c.acrossMM[25], 0)
            let extent = Double(axis == "x" ? r.flattened.width : r.flattened.height)
            let span = Double(axis == "x" ? r.flattened.height : r.flattened.width)
            let scale = axis == "x" ? r.layout.xScale : r.layout.yScale
            let pixelsPerMM = r.layout.pixelsPerMeter * scale / 1000
            for i in [0, 8, 16, 32] {
                XCTAssertEqual(c.places[i].count, 51)
                let share = Double(i) / 32
                let along = share * span - 0.5
                for (k, mm) in [(25, 0.0), (28, 6.0), (5, -40.0)] {
                    let at = (0.48 + 0.03 * share) * extent - 0.5 + mm * pixelsPerMM
                    let p = axis == "x" ? r.placeInPhoto(x: at, y: along, camera: camera)
                                        : r.placeInPhoto(x: along, y: at, camera: camera)
                    let want = try XCTUnwrap(p)
                    XCTAssertEqual(c.places[i][k][0], want.x, accuracy: 0.006)
                    XCTAssertEqual(c.places[i][k][1], want.y, accuracy: 0.006)
                }
            }
        }
    }

    func testAPictureLeftWholeHasNone() throws {
        let (r, photo, still) = try flattened()
        XCTAssertNil(CutInPhoto(of: r, still: still, width: photo.width, height: photo.height))
        var left = cut(r, axis: "x", at: [0.5, 0.5])
        left.spread?.split = false
        XCTAssertNil(CutInPhoto(of: left, still: still, width: photo.width, height: photo.height))
    }
}
