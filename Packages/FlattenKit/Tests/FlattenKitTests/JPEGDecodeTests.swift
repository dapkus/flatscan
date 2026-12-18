import XCTest
import FlattenKit

/// The photo the pipeline flattens is decoded by FlattenKit's own JPEG decoder on every
/// platform. These pin its output to the byte, so a change of decoder, compiler or
/// processor that moves a pixel fails here on Linux and on macOS alike.
///
/// The pictures in Resources are made up (301×203, colour bars, a checker of small dots,
/// thin slanted lines, a triangle and a ring, all saturated colours on cream), saved by
/// Pillow at quality 88 with 4:2:0 chroma: one baseline with an EXIF orientation tag of 6
/// (rotate 90°), one progressive without. Sharp colour edges are where decoders differ
/// most (chroma upsampling), and 301×203 is no multiple of the 16-pixel block.
final class JPEGDecodeTests: XCTestCase {
    private func resource(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "jpg", subdirectory: "Resources"))
        return try Data(contentsOf: url)
    }

    /// FNV-1a, 64 bits, over the RGB bytes.
    private func fnv1a(_ bytes: [UInt8]) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in bytes { h ^= UInt64(b); h = h &* 0x0000_0100_0000_01b3 }
        return h
    }

    func testDecodesTheSamePixelsOnEveryPlatform() throws {
        let image = try XCTUnwrap(RGB8Image(jpeg: try resource("colour-edges-420")))
        // As stored: the orientation tag is not applied.
        XCTAssertEqual(image.width, 301)
        XCTAssertEqual(image.height, 203)
        XCTAssertEqual(String(fnv1a(image.pixels), radix: 16), "7236fa7f6e1c73cd")
        // Two pixels to read beside the hash: the cream corner and the red bar.
        let corner = image.pixel(0, 0), bar = image.pixel(9, 40)
        XCTAssertEqual([corner.0, corner.1, corner.2], [248, 246, 247])
        XCTAssertEqual([bar.0, bar.1, bar.2], [253, 1, 0])
    }

    func testProgressiveGivesTheSamePixelsAsBaseline() throws {
        let baseline = try XCTUnwrap(RGB8Image(jpeg: try resource("colour-edges-420")))
        let progressive = try XCTUnwrap(RGB8Image(jpeg: try resource("colour-edges-420-progressive")))
        XCTAssertEqual(progressive, baseline)
    }

    func testRefusesWhatIsNotAJPEG() {
        XCTAssertNil(RGB8Image(jpeg: Data()))
        XCTAssertNil(RGB8Image(jpeg: Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 0])))
        XCTAssertNil(RGB8Image(jpeg: RGB8Image(width: 4, height: 4).ppmData()))
        XCTAssertFalse(RGB8Image.isJPEG(RGB8Image(width: 4, height: 4).ppmData()))
    }
}
