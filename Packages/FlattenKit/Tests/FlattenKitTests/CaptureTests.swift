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

    func testTorchFieldsAreOptional() throws {
        // The fixture is an old capture: no torch keys.
        let old = try CaptureManifest.decode(from: Data(Self.fixture.utf8))
        XCTAssertNil(old.stills[0].torchOn)
        XCTAssertNil(old.stills[0].torchLevel)
        let lit = Self.fixture.replacingOccurrences(
            of: "\"lensDistortionCenter\": null\n", with: "\"lensDistortionCenter\": null, \"torchOn\": true, \"torchLevel\": 0.5\n")
        XCTAssertNotEqual(lit, Self.fixture)
        let m = try CaptureManifest.decode(from: Data(lit.utf8))
        XCTAssertEqual(m.stills[0].torchOn, true)
        XCTAssertEqual(try XCTUnwrap(m.stills[0].torchLevel), 0.5, accuracy: 1e-12)
        // A wrong type is ignored, as for the other optional notes.
        let odd = Self.fixture.replacingOccurrences(
            of: "\"lensDistortionCenter\": null\n", with: "\"lensDistortionCenter\": null, \"torchOn\": \"yes\"\n")
        XCTAssertNil(try CaptureManifest.decode(from: Data(odd.utf8)).stills[0].torchOn)
    }

    func testInterfaceOrientationIsReadPastAndChangesNothing() throws {
        // App 0.20 records how the screen stood ("portrait", "landscapeLeft",
        // "landscapeRight") at the top level. The flattener does not read it:
        // a capture with it decodes to exactly what the same capture without
        // it does, whatever its value or type.
        let old = try CaptureManifest.decode(from: Data(Self.fixture.utf8))
        for value in ["\"portrait\"", "\"landscapeLeft\"", "\"landscapeRight\"", "\"sideways\"", "3", "null"] {
            let held = Self.fixture.replacingOccurrences(
                of: "\"systemVersion\": \"18.2\",\n",
                with: "\"systemVersion\": \"18.2\",\n  \"interfaceOrientation\": \(value),\n")
            XCTAssertNotEqual(held, Self.fixture)
            let m = try CaptureManifest.decode(from: Data(held.utf8))
            XCTAssertEqual(m, old, "interfaceOrientation \(value) changed the decoded capture")
        }
    }

    func testAppVersionIsOptionalAndOnlyRecorded() throws {
        // App 0.26 writes appVersion beside appBuild. Old captures have none.
        let old = try CaptureManifest.decode(from: Data(Self.fixture.utf8))
        XCTAssertNil(old.appVersion)
        let held = Self.fixture.replacingOccurrences(
            of: "\"systemVersion\": \"18.2\",\n",
            with: "\"systemVersion\": \"18.2\",\n  \"appVersion\": \"0.26\",\n")
        XCTAssertNotEqual(held, Self.fixture)
        var m = try CaptureManifest.decode(from: Data(held.utf8))
        XCTAssertEqual(m.appVersion, "0.26")
        // Nothing else changes with it, and a value of the wrong type is ignored.
        m.appVersion = nil
        XCTAssertEqual(m, old)
        let odd = Self.fixture.replacingOccurrences(
            of: "\"systemVersion\": \"18.2\",\n",
            with: "\"systemVersion\": \"18.2\",\n  \"appVersion\": 7,\n")
        XCTAssertEqual(try CaptureManifest.decode(from: Data(odd.utf8)), old)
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

    /// The fixture's one still, with the intrinsics a phone once wrote when ARKit's
    /// high-resolution still came back without a sound calibration.
    static let stillIntrinsics = "[3045.0, 0, 2016.0, 0, 3045.0, 1512.0, 0, 0, 1]"
    static let notANumberIntrinsics = "[\"NaN\", \"NaN\", \"NaN\", \"NaN\", \"NaN\", \"NaN\", 0, 0, 1]"

    /// The fixture with a second, sound still after its first.
    static func withSecondStill(_ text: String) -> String {
        let second = """
            ,
            {
              "index": 1,
              "timestamp": 12346.0,
              "imageFile": "image_0001.jpg",
              "imageWidth": 4032,
              "imageHeight": 3024,
              "intrinsics": \(stillIntrinsics),
              "intrinsicsReferenceWidth": 4032,
              "intrinsicsReferenceHeight": 3024,
              "cameraToWorld": null
            }
          ]
        }
        """
        let end = try! XCTUnwrap(text.range(of: "]\n}", options: .backwards))
        return text.replacingCharacters(in: end, with: second)
    }

    func testAStillWithNotANumberIntrinsicsIsLeftOutAndTheRestIsUsed() throws {
        let bad = Self.fixture.replacingOccurrences(of: Self.stillIntrinsics, with: Self.notANumberIntrinsics)
        XCTAssertNotEqual(bad, Self.fixture)
        let m = try CaptureManifest.decode(from: Data(Self.withSecondStill(bad).utf8))
        XCTAssertEqual(m.depthFrames.count, 2)
        XCTAssertEqual(m.stills.map(\.index), [1])
        XCTAssertEqual(m.skippedStills.count, 1)
        XCTAssertTrue(m.warnings.contains(m.skippedStills[0]))
        // A sound capture leaves nothing out.
        XCTAssertEqual(try CaptureManifest.decode(from: Data(Self.fixture.utf8)).skippedStills, [])
    }

    func testAStillWithNumbersThatCannotBeUsedIsLeftOut() throws {
        // Read with a decoder that lets "NaN" through as a number: still refused.
        let bad = Self.fixture.replacingOccurrences(of: Self.stillIntrinsics, with: Self.notANumberIntrinsics)
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        XCTAssertEqual(try decoder.decode(CaptureManifest.self, from: Data(bad.utf8)).stills.count, 0)
        // A focal length of zero.
        let flat = Self.fixture.replacingOccurrences(of: Self.stillIntrinsics,
                                                     with: "[0, 0, 2016.0, 0, 0, 1512.0, 0, 0, 1]")
        XCTAssertEqual(try CaptureManifest.decode(from: Data(flat.utf8)).stills.count, 0)
    }

    func testACaptureWhoseOnlyStillWasLeftOutSaysSoInPlainWords() throws {
        let bad = Self.fixture.replacingOccurrences(of: Self.stillIntrinsics, with: Self.notANumberIntrinsics)
        let m = try CaptureManifest.decode(from: Data(bad.utf8))
        XCTAssertTrue(m.stills.isEmpty)
        XCTAssertEqual(m.skippedStills.count, 1)
        XCTAssertThrowsError(try flattenCapture(manifest: m, still: RGB8Image(width: 4, height: 3), stillIndex: 0,
                                                depth: { _ in [] })) { error in
            XCTAssertEqual(String(describing: error), CaptureManifest.photoNotSavedMessage)
        }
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

    // MARK: depth encoding (format v2)

    private func temporaryFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flattenkit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testDepthFileUInt16IsLittleEndianTwentiethsOfAMillimetre() throws {
        let dir = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("depth_0000.bin")
        //                     1 m   0.35 m  none  none  none  none       ceiling  one unit
        let values: [Float] = [1.0, 0.35, 0, .nan, -1, -.infinity, 5.0, 0.00005, .infinity, 3.27675]
        try writeDepthFile(values, to: url, encoding: .uint16TwentiethMillimeter)
        let bytes = [UInt8](try Data(contentsOf: url))
        XCTAssertEqual(bytes.count, 20)
        XCTAssertEqual(Array(bytes[0..<2]), [0x20, 0x4E])     // 20000, low byte first
        XCTAssertEqual(Array(bytes[2..<4]), [0x58, 0x1B])     // 7000
        for i in 2...5 { XCTAssertEqual(Array(bytes[(i * 2)..<(i * 2 + 2)]), [0, 0], "value \(i)") }
        XCTAssertEqual(Array(bytes[12..<14]), [0xFF, 0xFF])   // clamped
        XCTAssertEqual(Array(bytes[14..<16]), [0x01, 0x00])
        XCTAssertEqual(Array(bytes[16..<18]), [0, 0])         // +infinity is not a reading
        XCTAssertEqual(Array(bytes[18..<20]), [0xFF, 0xFF])

        let back = try readDepthFile(url, width: 5, height: 2, encoding: .uint16TwentiethMillimeter)
        XCTAssertEqual(back[0], 1.0); XCTAssertEqual(back[1], 0.35, accuracy: 1e-6)
        // Every kind of "no reading" comes back as the 0 that a Float32 file may hold.
        for i in [2, 3, 4, 5, 8] {
            XCTAssertEqual(back[i], 0, "value \(i)")
            XCTAssertFalse(isValidDepth(back[i]), "value \(i)")
        }
        XCTAssertEqual(back[6], 3.27675, accuracy: 1e-6)
        XCTAssertEqual(back[7], 0.00005, accuracy: 1e-9)
        // The two encodings have different file sizes; neither reads as the other.
        XCTAssertThrowsError(try readDepthFile(url, width: 5, height: 2))
        XCTAssertThrowsError(try readDepthFile(url, width: 5, height: 2, encoding: .float32))
        XCTAssertNoThrow(try readDepthFile(url, width: 5, height: 1, encoding: .float32))
    }

    func testUInt16DepthRoundsToWithinFortiethOfAMillimetre() throws {
        let dir = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("depth_0000.bin")
        var rng = SeededRNG(seed: 5)
        var values: [Float] = []
        for _ in 0..<4000 { values.append(Float(0.05 + 3.15 * rng.uniform())) }
        try writeDepthFile(values, to: url, encoding: .uint16TwentiethMillimeter)
        let back = try readDepthFile(url, width: 80, height: 50, encoding: .uint16TwentiethMillimeter)
        var worst: Float = 0
        for i in values.indices { worst = max(worst, abs(back[i] - values[i])) }
        XCTAssertLessThanOrEqual(worst, 0.0000255)   // half a unit, plus Float32 rounding
        XCTAssertGreaterThan(worst, 0.00001)         // and it really was quantised
    }

    func testManifestDepthEncodingKey() throws {
        // v1: no key means Float32, and writing it back adds no key.
        let old = try CaptureManifest.decode(from: Data(Self.fixture.utf8))
        XCTAssertEqual(old.depthEncoding, .float32)
        XCTAssertFalse(String(decoding: try old.encoded(), as: UTF8.self).contains("depthEncoding"))

        func v2(_ encoding: String) -> Data {
            Data(Self.fixture.replacingOccurrences(of: "\"formatVersion\": 1,",
                                                   with: "\"formatVersion\": 2, \"depthEncoding\": \(encoding),").utf8)
        }
        let explicit = try CaptureManifest.decode(from: v2("\"float32\""))
        XCTAssertEqual(explicit.depthEncoding, .float32)
        XCTAssertEqual(explicit.formatVersion, 2)

        let packed = try CaptureManifest.decode(from: v2("\"uint16_0.05mm\""))
        XCTAssertEqual(packed.depthEncoding, .uint16TwentiethMillimeter)
        let text = String(decoding: try packed.encoded(), as: UTF8.self)
        XCTAssertTrue(text.contains("\"depthEncoding\" : \"uint16_0.05mm\""), text)
        XCTAssertEqual(try CaptureManifest.decode(from: try packed.encoded()), packed)

        // An encoding this reader does not know must not be read as something else.
        XCTAssertThrowsError(try CaptureManifest.decode(from: v2("\"uint16_1mm\"")))
        XCTAssertThrowsError(try CaptureManifest.decode(from: v2("16")))
    }

    /// A folder as the first app builds wrote it: formatVersion 1, no `depthEncoding`,
    /// Float32 bytes laid down by hand rather than by our writer.
    func testOldFormatFolderStillLoads() throws {
        let dir = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let json = """
        {"formatVersion": 1, "source": "arkit", "label": "old",
         "depthFrames": [{"index": 0, "timestamp": 1.0, "depthFile": "depth_0000.bin",
           "confidenceFile": null, "depthWidth": 2, "depthHeight": 2,
           "intrinsics": [100, 0, 1, 0, 100, 1, 0, 0, 1],
           "intrinsicsReferenceWidth": 2, "intrinsicsReferenceHeight": 2,
           "cameraToWorld": null, "trackingState": "normal"}],
         "stills": []}
        """
        try Data(json.utf8).write(to: dir.appendingPathComponent("capture.json"))
        let bytes: [UInt8] = [0x00, 0x00, 0x80, 0x3F,    // 1.0
                              0x33, 0x33, 0xB3, 0x3E,    // 0.35
                              0x00, 0x00, 0x00, 0x00,    // 0: no reading
                              0x00, 0x00, 0xC0, 0x7F]    // NaN: no reading
        try Data(bytes).write(to: dir.appendingPathComponent("depth_0000.bin"))

        let capture = try Capture(folder: dir)
        XCTAssertEqual(capture.manifest.depthEncoding, .float32)
        let map = try capture.depthMap(capture.manifest.depthFrames[0])
        XCTAssertEqual(map[0], 1.0); XCTAssertEqual(map[1], 0.35); XCTAssertEqual(map[2], 0)
        XCTAssertTrue(map[3].isNaN)
    }

    /// The same synthetic capture written in each encoding loads, and analyses the same.
    func testSyntheticCaptureRoundTripsInBothDepthEncodings() throws {
        var cfg = SyntheticConfig()
        cfg.frameCount = 6; cfg.noiseSigma = 0.002; cfg.stillWidth = 320; cfg.stillHeight = 240; cfg.seed = 33
        var cap = makeSyntheticCapture(cfg)
        // Holes of both kinds a Float32 file may hold.
        cap.depthMaps[2][0] = 0
        cap.depthMaps[2][1] = .nan

        var angles: [DepthEncoding: [Double]] = [:]
        for encoding in DepthEncoding.allCases {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flattenkit-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            try cap.write(to: dir, depthEncoding: encoding)

            let loaded = try Capture(folder: dir)
            XCTAssertEqual(loaded.manifest.depthEncoding, encoding)
            XCTAssertEqual(loaded.manifest.formatVersion, encoding == .float32 ? 1 : 2)
            let frame = loaded.manifest.depthFrames[2]
            let size = try XCTUnwrap(try FileManager.default.attributesOfItem(
                atPath: dir.appendingPathComponent(frame.depthFile).path)[.size] as? Int)
            XCTAssertEqual(size, frame.depthWidth * frame.depthHeight * (encoding == .float32 ? 4 : 2))

            let map = try loaded.depthMap(frame)
            XCTAssertEqual(map.count, cap.depthMaps[2].count)
            XCTAssertFalse(isValidDepth(map[0])); XCTAssertFalse(isValidDepth(map[1]))
            var worst: Float = 0
            for i in 2..<map.count { worst = max(worst, abs(map[i] - cap.depthMaps[2][i])) }
            if encoding == .float32 {
                XCTAssertEqual(worst, 0)
            } else {
                XCTAssertEqual(map[0], 0); XCTAssertEqual(map[1], 0)
                XCTAssertLessThanOrEqual(worst, 0.0000255)
            }

            let result = try analyzeCapture(loaded, options: AnalysisOptions())
            XCTAssertEqual(result.report.framesUsed, 6)
            let fit = try XCTUnwrap(result.finalFit)
            XCTAssertEqual(fit.panelCount, 3)
            angles[encoding] = (1...fit.model.creaseCount).map { fit.model.foldAngleDeg(crease: $0) }
        }
        let a = try XCTUnwrap(angles[.float32]), b = try XCTUnwrap(angles[.uint16TwentiethMillimeter])
        XCTAssertEqual(a.count, b.count)
        for i in a.indices { XCTAssertEqual(a[i], b[i], accuracy: 0.5) }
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

    // MARK: motion.bin

    private func motionRecord(count: Int) -> CaptureMotion {
        CaptureMotion(file: "motion.bin", requestedHz: 100, sampleCount: count,
                      fields: CaptureMotion.rowFields, encoding: CaptureMotion.rowEncoding,
                      clock: "bootSeconds (ARFrame.timestamp)")
    }

    func testMotionFileIsLittleEndianFloat64RowsNoHeader() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("motion-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Two rows, bytes written by hand (not by the reader's own inverse).
        var data = Data()
        for row in 0..<2 {
            for col in 0..<14 {
                var bits = (Double(row) * 100 + Double(col) + 0.5).bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
            }
        }
        XCTAssertEqual(data.count, 2 * 14 * 8)
        // 1.5 as a little-endian Float64 starts with six zero bytes, then F8 3F.
        XCTAssertEqual([UInt8](data[8..<16]), [0, 0, 0, 0, 0, 0, 0xF8, 0x3F])
        try data.write(to: dir.appendingPathComponent("motion.bin"))
        let samples = try readMotionFile(dir.appendingPathComponent("motion.bin"), record: motionRecord(count: 2))
        XCTAssertEqual(samples.count, 2)
        XCTAssertEqual(samples[0].t, 0.5)
        XCTAssertEqual(samples[0].rotationRate, [1.5, 2.5, 3.5])
        XCTAssertEqual(samples[0].userAcceleration, [4.5, 5.5, 6.5])
        XCTAssertEqual(samples[0].gravity, [7.5, 8.5, 9.5])
        XCTAssertEqual(samples[1].attitude, [110.5, 111.5, 112.5, 113.5])

        // A manifest that names it hands the same samples back through Capture.
        var manifest = try CaptureManifest.decode(from: Data(CaptureFormatTests.fixture.utf8))
        manifest.motion = motionRecord(count: 2)
        try manifest.encoded().write(to: dir.appendingPathComponent("capture.json"))
        let capture = try Capture(folder: dir)
        XCTAssertEqual(capture.manifest.motion, motionRecord(count: 2))
        XCTAssertEqual(try capture.motionSamples()?.count, 2)

        // A file that stops mid-row is an error, not a short read.
        try data.dropLast(8).write(to: dir.appendingPathComponent("motion.bin"))
        XCTAssertThrowsError(try capture.motionSamples())
    }

    func testCaptureWithoutMotionDecodesAndHasNoSamples() throws {
        let manifest = try CaptureManifest.decode(from: Data(CaptureFormatTests.fixture.utf8))
        XCTAssertNil(manifest.motion)
        let text = String(decoding: try manifest.encoded(), as: UTF8.self)
        XCTAssertFalse(text.contains("motion"))
    }
}
