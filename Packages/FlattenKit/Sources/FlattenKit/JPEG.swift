import Foundation
import StbJPEG

extension RGB8Image {
    /// Decodes a JPEG with FlattenKit's own decoder (stb_image, plain C, Sources/StbJPEG),
    /// the same code on iOS, macOS and Linux, so a photo gives the same pixels everywhere.
    /// The pixels are as stored: no EXIF rotation (a capture's photos are written in sensor
    /// orientation with no orientation tag) and no colour management (the embedded profile
    /// is ignored, as the app's ImageIO path left the values alone too). Nil if the bytes
    /// are not a JPEG it can read.
    public init?(jpeg data: Data) {
        var width: Int32 = 0, height: Int32 = 0
        let decoded: UnsafeMutablePointer<UInt8>? = data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return nil }
            return stb_jpeg_decode_rgb(base.assumingMemoryBound(to: UInt8.self), raw.count, &width, &height)
        }
        guard let decoded else { return nil }
        defer { stb_jpeg_free(decoded) }
        let w = Int(width), h = Int(height)
        guard w > 0, h > 0 else { return nil }
        self.init(width: w, height: h, pixels: Array(UnsafeBufferPointer(start: decoded, count: w * h * 3)))
    }

    /// True if the bytes start as a JPEG does (FF D8 FF).
    public static func isJPEG(_ data: Data) -> Bool {
        data.count >= 3 && data.prefix(3).elementsEqual([0xFF, 0xD8, 0xFF])
    }
}
