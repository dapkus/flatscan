// Page looks: Original, Clean colour, Greyscale, Black & white. A look is a
// view of the flattened picture, made from it (FlattenKit's PageLook.swift)
// and kept in the caches folder. The flattened picture and the photo are never
// changed, so a look can be changed back at any time. Text is still read from
// the flattened picture itself.

import Foundation
import UIKit
import ImageIO
import UniformTypeIdentifiers
import FlattenKit

/// A page's look as the screens name it. Saved by its raw value.
enum ScanLook: String, CaseIterable, Identifiable {
    case original
    case clean
    case greyscale
    case blackAndWhite

    var id: String { rawValue }

    /// The look a new document starts in. It is saved in the document, so documents made
    /// before it (0.41), which have none saved, stay in Original.
    static let forNewDocuments = ScanLook.clean

    /// A saved value, or Original when there is none.
    init(stored: String?) {
        self = stored.flatMap { ScanLook(rawValue: $0) } ?? .original
    }

    var title: String {
        switch self {
        case .original: return "Original"
        case .clean: return "Clean colour"
        case .greyscale: return "Greyscale"
        case .blackAndWhite: return "Black & white"
        }
    }

    /// For the segmented picker.
    var shortTitle: String {
        switch self {
        case .original: return "Original"
        case .clean: return "Clean"
        case .greyscale: return "Grey"
        case .blackAndWhite: return "B&W"
        }
    }

    var caption: String {
        switch self {
        case .original: return "Original: the flattened page as it came out."
        case .clean: return "Clean colour: the paper made white; ink and colour kept."
        case .greyscale: return "Greyscale: the clean page in grey."
        case .blackAndWhite: return "Black & white: for text. Photos and colour stay grey."
        }
    }

    fileprivate var kit: FlattenKit.PageLook {
        switch self {
        case .original: return .original
        case .clean: return .clean
        case .greyscale: return .greyscale
        case .blackAndWhite: return .blackAndWhite
        }
    }
}

extension ScanDocument {
    /// The look a page is shown and saved in: its own, else the document's.
    /// A page shown as its photo has none: the photo stays as taken.
    func pageLook(_ page: DocumentPage) -> ScanLook {
        page.choice == .photo ? .original : ScanLook(stored: page.look ?? self.look)
    }
}

enum LookStore {
    /// One look made at a time: the screen and an export asking for the same
    /// picture then make it once.
    private static let lock = NSLock()
    private static let queue = DispatchQueue(label: "flatscan.looks", qos: .userInitiated)

    /// `Library/Caches/PageLooks/`. The system may empty it; a look is then made again.
    static var root: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("PageLooks", isDirectory: true)
    }

    /// The name a page's looks are kept under: the capture's, and for one page
    /// of a cut spread the capture's with that page's folder after it.
    private static func cacheName(_ folder: URL) -> String {
        let capture = SpreadFiles.captureFolder(ofPage: folder)
        return capture == folder ? folder.lastPathComponent : capture.lastPathComponent + "-" + folder.lastPathComponent
    }

    private static func prefix(capture: String, look: ScanLook, file: String) -> String {
        let which = file == FlattenFiles.plain ? "plain." : ""
        return capture + "-" + which + look.rawValue + "-"
    }

    /// The file for this look of this picture: named after the picture's size and
    /// time, so a turned or redone page makes a new one, and after the kit's recipe
    /// for looks, so one made by an older version of the app is made again.
    private static func cacheURL(captureFolder: URL, look: ScanLook, file: String) -> URL? {
        let picture = captureFolder.appendingPathComponent(file)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: picture.path),
              let size = attributes[.size] as? NSNumber,
              let date = attributes[.modificationDate] as? Date else { return nil }
        let stamp = "\(size.int64Value)-\(Int64(date.timeIntervalSince1970 * 1000))-r\(FlattenKit.pageLookRecipe)"
        let start = prefix(capture: cacheName(captureFolder), look: look, file: file)
        return root.appendingPathComponent(start + stamp + ".jpg")
    }

    /// The picture of the page in this look: the flattened picture itself for
    /// Original, else the look's file, made now if it is not made yet. Nil if
    /// the page has no flattened picture or the look could not be made.
    /// `file` names another picture of the page to use instead: its plain one.
    /// Blocks; call it off the main thread.
    static func pictureURL(captureFolder: URL, look: ScanLook, file: String = FlattenFiles.flattened) -> URL? {
        let flattened = captureFolder.appendingPathComponent(file)
        guard FileManager.default.fileExists(atPath: flattened.path) else { return nil }
        if look == .original { return flattened }
        guard let target = cacheURL(captureFolder: captureFolder, look: look, file: file) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if FileManager.default.fileExists(atPath: target.path) { return target }
        let made = autoreleasepool { () -> Bool in
            guard let data = render(flattened, look: look) else { return false }
            let fm = FileManager.default
            try? fm.createDirectory(at: root, withIntermediateDirectories: true)
            // Older versions of this look of this page are of no more use.
            let start = prefix(capture: cacheName(captureFolder), look: look, file: file)
            for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where name.hasPrefix(start) {
                try? fm.removeItem(at: root.appendingPathComponent(name))
            }
            return (try? data.write(to: target, options: .atomic)) != nil
        }
        return made ? target : nil
    }

    /// The page's picture in this look, for the screen. `completion` runs on
    /// the main queue.
    static func loadImage(captureFolder: URL, look: ScanLook, file: String = FlattenFiles.flattened,
                          completion: @escaping (UIImage?) -> Void) {
        queue.async {
            let made = pictureURL(captureFolder: captureFolder, look: look, file: file)
            let image = made.flatMap { UIImage(contentsOfFile: $0.path) }
            DispatchQueue.main.async { completion(image) }
        }
    }

    /// Forgets every look made for a capture.
    static func forget(capture: String) {
        queue.async {
            let fm = FileManager.default
            for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where name.hasPrefix(capture + "-") {
                try? fm.removeItem(at: root.appendingPathComponent(name))
            }
        }
    }

    /// A small picture of a page (a thumbnail of its flattened picture) in a
    /// look, worked out at its own size. Blocks; call it off the main thread.
    static func smallImage(_ image: UIImage, look: ScanLook, captureFolder: URL) -> UIImage? {
        guard look != .original, let cgImage = image.cgImage,
              let decoded = rgb(cgImage) else { return image }
        // The thumbnail's resolution, from the flattened picture's.
        var ppm = Double(max(cgImage.width, cgImage.height)) / 0.28
        let flattened = captureFolder.appendingPathComponent(FlattenFiles.flattened)
        if let source = CGImageSourceCreateWithURL(flattened as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
           let height = properties[kCGImagePropertyPixelHeight] as? NSNumber {
            let dpi = (properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 300
            let full = Double(max(width.intValue, height.intValue))
            if full > 0 { ppm = dpi / 0.0254 * Double(max(cgImage.width, cgImage.height)) / full }
        }
        let made = FlattenKit.applyPageLook(look.kit, to: decoded.image, pixelsPerMeter: ppm).image
        guard let out = cgImageOf(made, colorSpace: decoded.colorSpace) else { return nil }
        return UIImage(cgImage: out, scale: image.scale, orientation: image.imageOrientation)
    }

    // MARK: Pixels

    /// Reads the flattened picture, makes the look and packs it as a JPEG with
    /// the same resolution. Grey looks are packed in grey.
    private static func render(_ url: URL, look: ScanLook) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let decoded = rgb(cgImage) else { return nil }
        var dpi = 300.0
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let value = properties[kCGImagePropertyDPIWidth] as? NSNumber, value.doubleValue > 30 {
            dpi = value.doubleValue
        }
        let made = FlattenKit.applyPageLook(look.kit, to: decoded.image, pixelsPerMeter: dpi / 0.0254).image
        let grey = look == .greyscale || look == .blackAndWhite
        guard let out = grey ? greyCGImage(made) : cgImageOf(made, colorSpace: decoded.colorSpace) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData,
                                                                 UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85,
                                           kCGImagePropertyDPIWidth: dpi,
                                           kCGImagePropertyDPIHeight: dpi]
        CGImageDestinationAddImage(destination, out, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    /// 8-bit RGB in the picture's own colour space (sRGB if it has none that is RGB).
    private static func rgb(_ cgImage: CGImage) -> (image: FlattenKit.RGB8Image, colorSpace: CGColorSpace)? {
        let width = cgImage.width, height = cgImage.height
        guard width > 0, height > 0 else { return nil }
        let fallback: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var colorSpace = fallback
        if let own = cgImage.colorSpace, own.model == .rgb { colorSpace = own }
        let info = CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: colorSpace, bitmapInfo: info)
                ?? CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                             bytesPerRow: 0, space: fallback, bitmapInfo: info) else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let base = context.data else { return nil }
        let rowBytes = context.bytesPerRow
        let source = base.assumingMemoryBound(to: UInt8.self)
        var pixels = [UInt8](repeating: 0, count: width * height * 3)
        pixels.withUnsafeMutableBufferPointer { out in
            for y in 0..<height {
                let row = source + y * rowBytes
                for x in 0..<width {
                    let o = (y * width + x) * 3
                    out[o] = row[x * 4]
                    out[o + 1] = row[x * 4 + 1]
                    out[o + 2] = row[x * 4 + 2]
                }
            }
        }
        guard let image = FlattenKit.RGB8Image(width: width, height: height, pixels: pixels) else { return nil }
        return (image, context.colorSpace ?? colorSpace)
    }

    private static func cgImageOf(_ image: FlattenKit.RGB8Image, colorSpace: CGColorSpace) -> CGImage? {
        let width = image.width, height = image.height
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        image.pixels.withUnsafeBufferPointer { s in
            rgba.withUnsafeMutableBufferPointer { d in
                for k in 0..<(width * height) {
                    d[k * 4] = s[k * 3]
                    d[k * 4 + 1] = s[k * 3 + 1]
                    d[k * 4 + 2] = s[k * 3 + 2]
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: colorSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// One channel of a grey picture (all three are equal), as a grey image.
    private static func greyCGImage(_ image: FlattenKit.RGB8Image) -> CGImage? {
        let width = image.width, height = image.height
        var grey = [UInt8](repeating: 255, count: width * height)
        image.pixels.withUnsafeBufferPointer { s in
            for k in 0..<(width * height) { grey[k] = s[k * 3 + 1] }
        }
        guard let provider = CGDataProvider(data: Data(grey) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
