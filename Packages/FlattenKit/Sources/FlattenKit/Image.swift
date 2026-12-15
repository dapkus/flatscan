import Foundation

/// Luminance of a colour, in the channels' own units (0…255 for 8-bit channels): the
/// Rec. 601 weights, written once here.
@inline(__always)
func luma(_ r: Double, _ g: Double, _ b: Double) -> Double {
    0.299 * r + 0.587 * g + 0.114 * b
}

/// Minimal 8-bit RGB raster, row-major, top row first.
public struct RGB8Image: Equatable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]   // width × height × 3

    public init(width: Int, height: Int, fill: (UInt8, UInt8, UInt8) = (0, 0, 0)) {
        self.width = width; self.height = height
        pixels = [UInt8](repeating: 0, count: width * height * 3)
        if fill != (0, 0, 0) {
            let n = width * height
            pixels.withUnsafeMutableBufferPointer { p in
                for i in 0..<n {
                    p[i * 3] = fill.0; p[i * 3 + 1] = fill.1; p[i * 3 + 2] = fill.2
                }
            }
        }
    }
    public init?(width: Int, height: Int, pixels: [UInt8]) {
        guard width > 0, height > 0, pixels.count == width * height * 3 else { return nil }
        self.width = width; self.height = height; self.pixels = pixels
    }

    public func pixel(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
        let i = (y * width + x) * 3
        return (pixels[i], pixels[i + 1], pixels[i + 2])
    }
    public mutating func setPixel(_ x: Int, _ y: Int, _ c: (UInt8, UInt8, UInt8)) {
        let i = (y * width + x) * 3
        pixels[i] = c.0; pixels[i + 1] = c.1; pixels[i + 2] = c.2
    }

    /// Bilinear sample at pixel-index coordinates (integer = pixel centre). Nil when the
    /// point is outside the raster.
    @inline(__always)
    public func sample(x: Double, y: Double) -> (Double, Double, Double)? {
        guard x >= 0, y >= 0, x <= Double(width - 1), y <= Double(height - 1) else { return nil }
        let x0 = min(Int(x), max(0, width - 2))
        let y0 = min(Int(y), max(0, height - 2))
        let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
        let tx = x - Double(x0), ty = y - Double(y0)
        let i00 = (y0 * width + x0) * 3, i10 = (y0 * width + x1) * 3
        let i01 = (y1 * width + x0) * 3, i11 = (y1 * width + x1) * 3
        let w00 = (1 - tx) * (1 - ty), w10 = tx * (1 - ty), w01 = (1 - tx) * ty, w11 = tx * ty
        return pixels.withUnsafeBufferPointer { p -> (Double, Double, Double) in
            func mix(_ c: Int) -> Double {
                let top: Double = w00 * Double(p[i00 + c]) + w10 * Double(p[i10 + c])
                let bottom: Double = w01 * Double(p[i01 + c]) + w11 * Double(p[i11 + c])
                return top + bottom
            }
            return (mix(0), mix(1), mix(2))
        }
    }

    /// Luminance (0…255) by bilinear sampling; nil outside.
    public func luminance(x: Double, y: Double) -> Double? {
        guard let c = sample(x: x, y: y) else { return nil }
        return luma(c.0, c.1, c.2)
    }

    /// The raster turned a quarter turn clockwise: its left column becomes the top row.
    /// A photo in sensor orientation, taken with the phone upright, comes out upright.
    public func rotatedClockwise() -> RGB8Image {
        var out = RGB8Image(width: height, height: width)
        let w = width, h = height
        pixels.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                for y in 0..<h {
                    let dx = h - 1 - y
                    for x in 0..<w {
                        let i = (y * w + x) * 3, o = (x * h + dx) * 3
                        dst[o] = src[i]; dst[o + 1] = src[i + 1]; dst[o + 2] = src[i + 2]
                    }
                }
            }
        }
        return out
    }

    // MARK: PPM (binary P6), the one format we can read and write everywhere

    public func ppmData() -> Data {
        var d = Data("P6\n\(width) \(height)\n255\n".utf8)
        d.append(contentsOf: pixels)
        return d
    }

    public init?(ppm data: Data) {
        let bytes = [UInt8](data)
        var pos = 0
        func token() -> String? {
            // Skip whitespace and comments.
            while pos < bytes.count {
                if bytes[pos] == 35 { while pos < bytes.count && bytes[pos] != 10 { pos += 1 } }
                else if bytes[pos] == 32 || bytes[pos] == 10 || bytes[pos] == 13 || bytes[pos] == 9 { pos += 1 }
                else { break }
            }
            let start = pos
            while pos < bytes.count && !(bytes[pos] == 32 || bytes[pos] == 10 || bytes[pos] == 13 || bytes[pos] == 9) { pos += 1 }
            return pos > start ? String(decoding: bytes[start..<pos], as: UTF8.self) : nil
        }
        guard token() == "P6", let w = token().flatMap({ Int($0) }), let h = token().flatMap({ Int($0) }),
              token() == "255", w > 0, h > 0 else { return nil }
        pos += 1   // single whitespace after maxval
        guard bytes.count - pos >= w * h * 3 else { return nil }
        self.init(width: w, height: h, pixels: Array(bytes[pos..<(pos + w * h * 3)]))
    }
}
