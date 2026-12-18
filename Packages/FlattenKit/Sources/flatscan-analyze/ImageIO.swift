import Foundation
import FlattenKit
import FlattenEval

#if canImport(ImageIO) && canImport(CoreGraphics)
import ImageIO
import CoreGraphics
#endif

/// Image files: PPM, and JPEG through FlattenKit's own decoder (`RGB8Image(jpeg:)`), the
/// same on every platform and the same the app uses for the photo it flattens. PNG/HEIC
/// reading and PNG/JPEG writing only where Apple's ImageIO exists.
enum ImageFiles {
    static var hasImageIO: Bool {
        #if canImport(ImageIO) && canImport(CoreGraphics)
        return true
        #else
        return false
        #endif
    }

    /// Extension of the flattened output on this platform.
    static var outputExtension: String { hasImageIO ? "png" : "ppm" }

    static func load(_ url: URL) -> RGB8Image? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if url.pathExtension.lowercased() == "ppm" { return RGB8Image(ppm: data) }
        if RGB8Image.isJPEG(data) { return RGB8Image(jpeg: data) }
        #if canImport(ImageIO) && canImport(CoreGraphics)
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        // Raw pixels, no EXIF rotation, in the picture's own RGB colour space so the
        // bytes are the file's own and nothing is converted.
        let w = cg.width, h = cg.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let own = cg.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        let ok: Bool = rgba.withUnsafeMutableBytes { buf in
            let info = CGImageAlphaInfo.noneSkipLast.rawValue
            let ctx = own.flatMap {
                CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                          bytesPerRow: w * 4, space: $0, bitmapInfo: info)
            } ?? CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                           bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)
            guard let ctx else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var rgb = [UInt8](repeating: 0, count: w * h * 3)
        for i in 0..<(w * h) {
            rgb[i * 3] = rgba[i * 4]; rgb[i * 3 + 1] = rgba[i * 4 + 1]; rgb[i * 3 + 2] = rgba[i * 4 + 2]
        }
        return RGB8Image(width: w, height: h, pixels: rgb)
        #else
        return nil
        #endif
    }

    /// Writes PNG where possible, otherwise PPM. `url` should carry `outputExtension`.
    static func save(_ image: RGB8Image, to url: URL) throws {
        #if canImport(ImageIO) && canImport(CoreGraphics)
        if let data = encode(image, type: "public.png") {
            try data.write(to: url)
            return
        }
        #endif
        try image.ppmData().write(to: url)
    }

    /// JPEG bytes for a synthetic still, where the platform can make them.
    static func jpegData(_ image: RGB8Image) -> Data? {
        #if canImport(ImageIO) && canImport(CoreGraphics)
        return encode(image, type: "public.jpeg")
        #else
        return nil
        #endif
    }

    #if canImport(ImageIO) && canImport(CoreGraphics)
    private static func encode(_ image: RGB8Image, type: String) -> Data? {
        let w = image.width, h = image.height
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<(w * h) {
            rgba[i * 4] = image.pixels[i * 3]; rgba[i * 4 + 1] = image.pixels[i * 3 + 1]
            rgba[i * 4 + 2] = image.pixels[i * 3 + 2]
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false,
                               intent: .defaultIntent) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, type as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
    #endif
}
