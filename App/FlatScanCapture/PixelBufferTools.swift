// Copying bytes out of CVPixelBuffers, and JPEG encoding. Nothing here rotates
// a raster.

import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import ImageIO

struct RasterCopy {
    var data: Data
    var width: Int
    var height: Int
}

enum PixelBufferTools {
    /// Thread-safe; shared by the capture queues and the writer queue.
    static let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// Copies a `kCVPixelFormatType_DepthFloat32` buffer into tightly packed
    /// rows. iOS devices are little-endian, so the bytes are already Float32 LE.
    static func copyDepthFloat32(_ buffer: CVPixelBuffer) -> RasterCopy? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_DepthFloat32 else { return nil }
        return copyTightRows(buffer, bytesPerPixel: MemoryLayout<Float32>.size)
    }

    /// Copies a `kCVPixelFormatType_OneComponent8` buffer (ARKit confidence).
    static func copyUInt8(_ buffer: CVPixelBuffer) -> RasterCopy? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent8 else { return nil }
        return copyTightRows(buffer, bytesPerPixel: 1)
    }

    /// Row-by-row copy that drops any bytesPerRow padding.
    private static func copyTightRows(_ buffer: CVPixelBuffer, bytesPerPixel: Int) -> RasterCopy? {
        guard !CVPixelBufferIsPlanar(buffer) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let sourceStride = CVPixelBufferGetBytesPerRow(buffer)
        let rowBytes = width * bytesPerPixel
        guard width > 0, height > 0, sourceStride >= rowBytes else { return nil }

        var data = Data(count: rowBytes * height)
        data.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) in
            guard let target = destination.baseAddress else { return }
            let source = UnsafeRawPointer(base)
            if sourceStride == rowBytes {
                memcpy(target, source, rowBytes * height)
            } else {
                for row in 0..<height {
                    memcpy(target + row * rowBytes, source + row * sourceStride, rowBytes)
                }
            }
        }
        return RasterCopy(data: data, width: width, height: height)
    }

    /// Depth in meters at the middle pixel of a DepthFloat32 buffer.
    static func centerDepthMeters(_ buffer: CVPixelBuffer) -> Float? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_DepthFloat32,
              !CVPixelBufferIsPlanar(buffer) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0 else { return nil }
        let offset = (height / 2) * CVPixelBufferGetBytesPerRow(buffer) + (width / 2) * MemoryLayout<Float32>.size
        let value = UnsafeRawPointer(base).loadUnaligned(fromByteOffset: offset, as: Float32.self)
        return (value.isFinite && value > 0) ? value : nil
    }

    /// Renders a scaled-down BGRA copy of a camera frame. Runs on the GPU and
    /// takes a few milliseconds, so the caller can drop the (large) source
    /// buffer at once and leave JPEG encoding to a background queue.
    static func downscaledBGRA(_ source: CVPixelBuffer, targetWidth: Int) -> CVPixelBuffer? {
        let sourceWidth = CVPixelBufferGetWidth(source)
        let sourceHeight = CVPixelBufferGetHeight(source)
        guard sourceWidth > 0, sourceHeight > 0, targetWidth > 0 else { return nil }
        let width = min(targetWidth, sourceWidth)
        let height = max(1, Int((Double(sourceHeight) * Double(width) / Double(sourceWidth)).rounded()))

        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ]
        var created: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                         kCVPixelFormatType_32BGRA,
                                         attributes as CFDictionary, &created)
        guard status == kCVReturnSuccess, let output = created else { return nil }

        let scaleX = CGFloat(width) / CGFloat(sourceWidth)
        let scaleY = CGFloat(height) / CGFloat(sourceHeight)
        let scaled = CIImage(cvPixelBuffer: source).applyingFilter(
            "CILanczosScaleTransform",
            parameters: [
                kCIInputScaleKey: scaleY,
                kCIInputAspectRatioKey: scaleX / scaleY
            ])
        ciContext.render(scaled, to: output)
        return output
    }

    /// JPEG of a pixel buffer exactly as it is: no rotation, no orientation tag.
    static func jpegData(_ buffer: CVPixelBuffer, quality: CGFloat) -> Data? {
        jpegData(CIImage(cvPixelBuffer: buffer), quality: quality)
    }

    static func jpegData(_ image: CIImage, quality: CGFloat) -> Data? {
        let colorSpace = image.colorSpace
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        let options: [CIImageRepresentationOption: Any] = [
            kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality
        ]
        return ciContext.jpegRepresentation(of: image, colorSpace: colorSpace, options: options)
    }

    /// Pixel size of an encoded image, read from its header.
    static func imageSize(ofEncoded data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return nil }
        return (width, height)
    }

    static func isJPEG(_ data: Data) -> Bool {
        data.count > 3 && data[data.startIndex] == 0xFF && data[data.startIndex + 1] == 0xD8
    }
}
