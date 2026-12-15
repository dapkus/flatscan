import XCTest
@testable import FlattenKit

/// The resamples run a band of rows at a time on every core. They must give the same
/// picture, bit for bit, as one pass row by row.
final class BandsTests: XCTestCase {
    func testBandsCoverEveryIndexOnce() {
        for count in [0, 1, 2, 7, 8, 9, 15, 16, 17, 63, 64, 65, 1000, 4097] {
            for minBand in [1, 2, 8, 50] {
                var seen = [Int](repeating: 0, count: count)
                let lock = NSLock()
                concurrentBands(count, minBand: minBand) { rows in
                    lock.lock(); for i in rows { seen[i] += 1 }; lock.unlock()
                }
                XCTAssertEqual(seen, [Int](repeating: 1, count: count), "count \(count), minBand \(minBand)")
            }
        }
    }

    private struct Scene {
        var model: FoldModel
        var bounds: FlatBounds
        var photo: RGB8Image
        var k: Intrinsics
        var w2c: Mat4
    }

    private func scene() throws -> Scene {
        var cfg = SyntheticConfig()
        cfg.noiseSigma = 0.002; cfg.frameCount = 4; cfg.seed = 91
        cfg.tiltDeg = 14
        cfg.stillWidth = 640; cfg.stillHeight = 480
        let run = try Run(cfg)
        let fit = try XCTUnwrap(run.result.finalFit)
        let still = run.cap.manifest.stills[0]
        let photo = try XCTUnwrap(run.cap.still)
        let model = try XCTUnwrap(run.result.worldModel)
        let w2c = run.result.worldToCamera(for: still)
        let k = still.intrinsics(forWidth: photo.width, height: photo.height)
        return Scene(model: model, bounds: fit.bounds, photo: photo, k: k, w2c: w2c)
    }

    /// `flattenImage(model:…)` as it was written before the bands, row by row.
    private func rowByRow(model: FoldModel, layout: FlattenLayout, still: RGB8Image,
                          intrinsics: Intrinsics, worldToCamera: Mat4,
                          background: (UInt8, UInt8, UInt8)) -> RGB8Image {
        var out = RGB8Image(width: layout.width, height: layout.height, fill: background)
        var straight = layout
        straight.rotation = 0
        let cr = cos(layout.rotation), sr = sin(layout.rotation)
        for y in 0..<layout.height {
            for x in 0..<layout.width {
                var f = straight.flat(x: Double(x), y: Double(y))
                if layout.rotation != 0 { f = (f.s * cr - f.t * sr, f.s * sr + f.t * cr) }
                let cam = worldToCamera.transformPoint(model.surfacePoint(s: f.s, t: f.t))
                guard let uv = intrinsics.project(cam), let c = still.sample(x: uv.x, y: uv.y) else { continue }
                out.setPixel(x, y, (UInt8(max(0, min(255, c.0.rounded()))), UInt8(max(0, min(255, c.1.rounded()))),
                                    UInt8(max(0, min(255, c.2.rounded())))))
            }
        }
        return out
    }

    func testFoldModelResampleIsTheSameAsRowByRow() throws {
        let sc = try scene()
        // Turned and not, a margin that runs off the photo, and sizes that are no
        // multiple of the bands.
        for (rotation, dpi, margin) in [(0.0, 97.0, 0.01), (0.23, 61.0, 0.05), (-1.1, 13.0, 0.0)] {
            let layout = makeFlattenLayout(model: sc.model, bounds: sc.bounds, dpi: dpi, margin: margin,
                                           intrinsics: sc.k, worldToCamera: sc.w2c, rotation: rotation)
            let a = flattenImage(model: sc.model, layout: layout, still: sc.photo, intrinsics: sc.k,
                                 worldToCamera: sc.w2c, background: (1, 2, 3))
            let b = rowByRow(model: sc.model, layout: layout, still: sc.photo, intrinsics: sc.k,
                             worldToCamera: sc.w2c, background: (1, 2, 3))
            XCTAssertEqual(a.width, b.width); XCTAssertEqual(a.height, b.height)
            XCTAssertTrue(a.pixels == b.pixels, "rotation \(rotation), dpi \(dpi)")
            XCTAssertTrue(a.pixels.contains { $0 != 255 })
        }
    }

    func testMeshResampleIsTheSameAsRowByRow() throws {
        let sc = try scene()
        for (rotation, dpi, margin) in [(0.0, 97.0, 0.01), (0.31, 59.0, 0.04), (1.9, 11.0, 0.0)] {
            // A net off the fold model, bumped so its squares are not all alike.
            var mesh = SheetMesh(model: sc.model, bounds: sc.bounds, rotation: rotation, spacing: 0.01, margin: 0.02)
            var rng = SeededRNG(seed: 5)
            for i in mesh.nodes.indices {
                mesh.nodes[i].z += (Double(rng.next() % 1000) / 1000 - 0.5) * 0.004
            }
            var layout = makeFlattenLayout(model: sc.model, bounds: sc.bounds, dpi: dpi, margin: margin,
                                           intrinsics: sc.k, worldToCamera: sc.w2c, rotation: rotation)
            for warped in [false, true] {
                if warped {
                    // A picture squared after it was laid out (Trim.swift) carries a warp.
                    let h = [1.01, 0.02, -3.0, -0.015, 0.99, 2.0, 1e-5, -2e-5, 1.0]
                    layout.warp = h; layout.unwarp = invert3(h)
                }
                let a = meshRowByRow(mesh: mesh, layout: layout, still: sc.photo, intrinsics: sc.k,
                                     worldToCamera: sc.w2c, background: (9, 8, 7))
                let b = flattenImage(mesh: mesh, layout: layout, still: sc.photo, intrinsics: sc.k,
                                     worldToCamera: sc.w2c, background: (9, 8, 7))
                XCTAssertEqual(a.width, b.width); XCTAssertEqual(a.height, b.height)
                XCTAssertTrue(a.pixels == b.pixels, "rotation \(rotation), dpi \(dpi), warped \(warped)")
                XCTAssertTrue(a.pixels.contains { $0 != 9 })
            }
        }
    }
}

/// `flattenImage(mesh:…)` as it was written in SheetMesh.swift before the bands, row by row.
private func meshRowByRow(mesh: SheetMesh, layout: FlattenLayout, still: RGB8Image,
                          intrinsics: Intrinsics, worldToCamera: Mat4,
                          background: (UInt8, UInt8, UInt8) = (255, 255, 255)) -> RGB8Image {
    var out = RGB8Image(width: layout.width, height: layout.height, fill: background)
    let step = 4
    let gx = (layout.width + step - 1) / step + 1, gy = (layout.height + step - 1) / step + 1
    var us = [Double](repeating: .nan, count: gx * gy), vs = us
    for j in 0..<gy {
        for i in 0..<gx {
            let f = layout.flat(x: Double(i * step), y: Double(j * step))
            let cam = worldToCamera.transformPoint(mesh.point(s: f.s, t: f.t))
            if let uv = intrinsics.project(cam) { us[j * gx + i] = uv.x; vs[j * gx + i] = uv.y }
        }
    }
    out.pixels.withUnsafeMutableBufferPointer { dst in
        for y in 0..<layout.height {
            let j = y / step
            let b = Double(y - j * step) / Double(step)
            for x in 0..<layout.width {
                let i = x / step
                let a = Double(x - i * step) / Double(step)
                let k = j * gx + i
                let u = (us[k] * (1 - a) + us[k + 1] * a) * (1 - b) + (us[k + gx] * (1 - a) + us[k + gx + 1] * a) * b
                let v = (vs[k] * (1 - a) + vs[k + 1] * a) * (1 - b) + (vs[k + gx] * (1 - a) + vs[k + gx + 1] * a) * b
                guard u.isFinite, v.isFinite, let c = still.sample(x: u, y: v) else { continue }
                let o = (y * layout.width + x) * 3
                dst[o] = UInt8(max(0, min(255, c.0.rounded())))
                dst[o + 1] = UInt8(max(0, min(255, c.1.rounded())))
                dst[o + 2] = UInt8(max(0, min(255, c.2.rounded())))
            }
        }
    }
    return out
}
