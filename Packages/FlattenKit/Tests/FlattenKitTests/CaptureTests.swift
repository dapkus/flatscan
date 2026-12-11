import XCTest
import FlattenKit

final class CaptureFormatTests: XCTestCase {
    /// Written by hand from docs/CAPTURE_FORMAT.md, not produced by our own encoder.
    static let fixture = """
    {
      "formatVersion": 1,
      "source": "arkit",
      "label": "trifold",
      "notes": "",
      "createdAt": "2026-12-11T21:50:00Z",
      "deviceModel": "iPhone16,1",
      "systemVersion": "18.2",
      "someFutureKey": {"ignored": true},
      "depthFrames": [
        {
          "index": 0,
          "timestamp": 12345.678,
          "depthFile": "depth_0000.bin",
          "confidenceFile": "conf_0000.bin",
          "previewFile": "preview_0000.jpg",
          "depthWidth": 256,
          "depthHeight": 192,
          "intrinsics": [1450.5, 0, 961.25, 0, 1451.5, 718.75, 0, 0, 1],
          "intrinsicsReferenceWidth": 1920,
          "intrinsicsReferenceHeight": 1440,
          "cameraToWorld": [1, 0, 0, 0.1,
                            0, 0, -1, 0.2,
                            0, 1, 0, 0.3,
                            0, 0, 0, 1],
          "trackingState": "normal",
          "anotherUnknownKey": 3
        },
        {
          "index": 1,
          "timestamp": 12345.695,
          "depthFile": "depth_0001.bin",
          "confidenceFile": null,
          "depthWidth": 256,
          "depthHeight": 192,
          "intrinsics": [1450.5, 0, 961.25, 0, 1451.5, 718.75, 0, 0, 1],
          "intrinsicsReferenceWidth": 1920,
          "intrinsicsReferenceHeight": 1440,
          "cameraToWorld": null,
          "trackingState": "none"
        }
      ],
      "stills": [
        {
          "index": 0,
          "timestamp": 12345.700,
          "imageFile": "image_0000.jpg",
          "imageWidth": 4032,
          "imageHeight": 3024,
          "intrinsics": [3045.0, 0, 2016.0, 0, 3045.0, 1512.0, 0, 0, 1],
          "intrinsicsReferenceWidth": 4032,
          "intrinsicsReferenceHeight": 3024,
          "cameraToWorld": [1, 0, 0, 0.1, 0, 0, -1, 0.2, 0, 1, 0, 0.3, 0, 0, 0, 1],
          "lensDistortionLookup": null,
          "lensDistortionCenter": null
        }
      ]
    }
    """

    func testReadsHandWrittenFixtureFromTheDoc() throws {
        let m = try CaptureManifest.decode(from: Data(Self.fixture.utf8))
        XCTAssertEqual(m.formatVersion, 1)
        XCTAssertEqual(m.source, "arkit")
        XCTAssertEqual(m.label, "trifold")
        XCTAssertEqual(m.deviceModel, "iPhone16,1")
        XCTAssertEqual(m.depthFrames.count, 2)
        XCTAssertEqual(m.stills.count, 1)

        let f = m.depthFrames[0]
        XCTAssertEqual(f.timestamp, 12345.678)
        XCTAssertEqual(f.confidenceFile, "conf_0000.bin")
        XCTAssertEqual(f.previewFile, "preview_0000.jpg")
        XCTAssertEqual(f.intrinsicsReferenceWidth, 1920)

        // Row-major 4×4: translation is elements 3, 7, 11.
        let pose = try XCTUnwrap(f.pose)
        XCTAssertEqual(pose.t, Vec3(0.1, 0.2, 0.3))
        // Second row of the rotation is (0, 0, −1): camera +z maps to world −y.
        XCTAssertEqual(pose.transformDirection(Vec3(0, 0, 1)), Vec3(0, -1, 0))
        XCTAssertEqual(pose.transformPoint(Vec3(0, 0, 1)), Vec3(0.1, -0.8, 0.3))

        // Row-major 3×3 intrinsics, scaled from the reference size to the depth raster.
        let k = f.depthIntrinsics
        XCTAssertEqual(k.fx, 1450.5 * 256 / 1920, accuracy: 1e-12)
        XCTAssertEqual(k.fy, 1451.5 * 192 / 1440, accuracy: 1e-12)
        XCTAssertEqual(k.cx, 961.25 * 256 / 1920, accuracy: 1e-12)
        XCTAssertEqual(k.cy, 718.75 * 192 / 1440, accuracy: 1e-12)

        // Nullable and omitted fields.
        let g = m.depthFrames[1]
        XCTAssertNil(g.confidenceFile)
        XCTAssertNil(g.previewFile)          // key absent altogether
        XCTAssertNil(g.cameraToWorld)
        XCTAssertNil(g.pose)
        XCTAssertEqual(g.trackingState, "none")

        let s = m.stills[0]
        XCTAssertEqual(s.imageWidth, 4032)
        XCTAssertNil(s.lensDistortionLookup)
        XCTAssertNil(s.lensDistortionCenter)
        XCTAssertEqual(try XCTUnwrap(s.pose).t, Vec3(0.1, 0.2, 0.3))
        // Used at half size, the still's intrinsics halve.
        XCTAssertEqual(s.intrinsics(forWidth: 2016, height: 1512).fx, 1522.5, accuracy: 1e-12)
    }

    func testManifestRoundTripKeepsEverythingAndWritesNulls() throws {
        let m = try CaptureManifest.decode(from: Data(Self.fixture.utf8))
        let data = try m.encoded()
        let again = try CaptureManifest.decode(from: data)
        XCTAssertEqual(again, m)
        // Nullable fields are written as explicit nulls, as the doc shows them.
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let frames = try XCTUnwrap(obj["depthFrames"] as? [[String: Any]])
        XCTAssertTrue(frames[1]["cameraToWorld"] is NSNull)
        XCTAssertTrue(frames[1]["confidenceFile"] is NSNull)
        let stills = try XCTUnwrap(obj["stills"] as? [[String: Any]])
        XCTAssertTrue(stills[0]["lensDistortionLookup"] is NSNull)
        let pose = try XCTUnwrap(frames[0]["cameraToWorld"] as? [Double])
        XCTAssertEqual(pose.count, 16)
        XCTAssertEqual(pose[3], 0.1); XCTAssertEqual(pose[7], 0.2); XCTAssertEqual(pose[11], 0.3)
        XCTAssertEqual(frames[0]["intrinsicsReferenceWidth"] as? Int, 1920)
    }

    func testRejectsMatricesOfTheWrongLength() {
        let bad = Self.fixture.replacingOccurrences(of: "[1450.5, 0, 961.25, 0, 1451.5, 718.75, 0, 0, 1]",
                                                    with: "[1450.5, 0, 961.25, 0, 1451.5, 718.75]")
        XCTAssertThrowsError(try CaptureManifest.decode(from: Data(bad.utf8)))
    }

    func testDepthFileIsLittleEndianFloat32RowMajorNoHeader() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flattenkit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("depth_0000.bin")
        let values: [Float] = [1.0, 0.35, 0, .nan, 2.5, -1]
        try writeDepthFile(values, to: url)
        let bytes = [UInt8](try Data(contentsOf: url))
        XCTAssertEqual(bytes.count, 24)
        XCTAssertEqual(Array(bytes[0..<4]), [0x00, 0x00, 0x80, 0x3F])   // 1.0f, little-endian
        let back = try readDepthFile(url, width: 3, height: 2)
        XCTAssertEqual(back[0], 1.0); XCTAssertEqual(back[1], 0.35); XCTAssertEqual(back[4], 2.5)
        XCTAssertTrue(back[3].isNaN)
        XCTAssertFalse(isValidDepth(back[2])); XCTAssertFalse(isValidDepth(back[3])); XCTAssertFalse(isValidDepth(back[5]))
        XCTAssertThrowsError(try readDepthFile(url, width: 4, height: 2))   // size mismatch
    }

    /// Synthetic generator → capture folder on disk → loader → analysis → flattened image.
    func testSyntheticCaptureFolderEndToEnd() throws {
        var cfg = SyntheticConfig()
        cfg.frameCount = 8; cfg.noiseSigma = 0.002; cfg.stillWidth = 320; cfg.stillHeight = 240; cfg.seed = 21
        let cap = makeSyntheticCapture(cfg)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flattenkit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try cap.write(to: dir)

        let loaded = try Capture(folder: dir)
        XCTAssertEqual(loaded.manifest.depthFrames.count, 8)
        XCTAssertEqual(loaded.manifest.source, "arkit")
        XCTAssertEqual(try loaded.depthMap(loaded.manifest.depthFrames[3]), cap.depthMaps[3])
        XCTAssertNil(loaded.confidenceMap(loaded.manifest.depthFrames[0]))

        var opt = AnalysisOptions()
        opt.computeCurve = true
        let result = try analyzeCapture(loaded, options: opt)
        XCTAssertEqual(result.report.framesUsed, 8)
        XCTAssertEqual(result.finalFit?.panelCount, 3)
        XCTAssertEqual(result.report.stackingCurve.map { $0.frames }, [1, 2, 4, 8])
        XCTAssertEqual(result.report.motion?.pageMoved, false)

        let still = loaded.manifest.stills[0]
        let data = try Data(contentsOf: dir.appendingPathComponent(still.imageFile))
        let image = try XCTUnwrap(RGB8Image(ppm: data))
        let flat = try XCTUnwrap(result.flatten(still: still, image: image, dpi: 50))
        // The fitted region is the sheet less the rim margin; with the 12 mm output
        // margin the page comes out near Letter size (279 × 216 mm → 550 × 425 px at 50 DPI).
        XCTAssertEqual(Double(max(flat.image.width, flat.image.height)), 560, accuracy: 30)
        XCTAssertEqual(Double(min(flat.image.width, flat.image.height)), 435, accuracy: 30)

        // The report encodes, and the text version mentions what it found.
        let json = try JSONEncoder().encode(result.report)
        XCTAssertGreaterThan(json.count, 1000)
        let text = renderTextReport(result.report)
        XCTAssertTrue(text.contains("panels: 3"))
        XCTAssertTrue(text.contains("page moved: no"))
    }

    func testMissingCaptureFolderIsAnErrorNotACrash() {
        XCTAssertThrowsError(try Capture(folder: URL(fileURLWithPath: "/nonexistent/capture")))
    }
}
