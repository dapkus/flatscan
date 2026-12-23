// Turning a page that has already been flattened: its pictures, the boxes of
// its text, and its numbers, all together, so every screen and every saved
// file shows the page the same way up.
//
// A page is turned once by the reader's own finding, when its print clearly
// reads another way up (see `Flattener`), and again whenever the person asks.
// The photo as taken is never touched, and `turnedBy` in `ocr.json` says how
// far the pictures were turned, so the turn can be undone or allowed for.

import Foundation
import UIKit
import ImageIO
import CoreGraphics

enum PageTurn {
    /// Posted on the main queue when a capture's pictures or text change
    /// here. The object is the capture folder's name.
    static let didChange = Notification.Name("FlatScanPageTurned")

    /// One turn at a time, off the main thread.
    private static let queue = DispatchQueue(label: "flatscan.pageturn", qos: .userInitiated)

    private static func save(_ reading: TextReading, in captureFolder: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(reading).write(to: captureFolder.appendingPathComponent(TextFiles.ocr), options: .atomic)
            try Data(reading.plainText.utf8).write(to: captureFolder.appendingPathComponent(TextFiles.text),
                                                   options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// The saved reading after the stored pictures were turned `turns`
    /// quarter turns clockwise to stand as the print reads. Its boxes were
    /// already those of the turned picture, so they stay; only the count of
    /// turns still owed goes to zero and the turn is written down. Returns
    /// the new reading; nil, with the text files removed, if it cannot be
    /// saved (text that no longer fits its picture is worse than none).
    @discardableResult
    static func markStoodUpright(captureFolder: URL, turns: Int) -> TextReading? {
        guard var reading = TextReader.load(captureFolder: captureFolder) else { return nil }
        reading.totals.turnsClockwise = 0
        for index in reading.others.indices {
            reading.others[index].turnsClockwise = 0
        }
        reading.turnedBy = ((reading.turnedBy ?? 0) + PageTurnGeometry.quarter(turns) * 90) % 360
        if save(reading, in: captureFolder) { return reading }
        try? FileManager.default.removeItem(at: captureFolder.appendingPathComponent(TextFiles.ocr))
        try? FileManager.default.removeItem(at: captureFolder.appendingPathComponent(TextFiles.text))
        return nil
    }

    /// Turns a JPEG file's pixels clockwise, keeping its resolution tag.
    /// The picture is packed again, at high quality.
    static func turnFile(_ url: URL, quarterTurnsClockwise: Int) -> Bool {
        let turns = PageTurnGeometry.quarter(quarterTurnsClockwise)
        if turns == 0 { return true }
        return autoreleasepool { () -> Bool in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return false }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let odd = turns % 2 == 1
            let width = odd ? image.height : image.width
            let height = odd ? image.width : image.height
            let space = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: space.model == .rgb ? space : CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .none
            // Core Graphics turns counter-clockwise for a positive angle, with
            // y upward: turn the other way about the middle.
            context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
            context.rotate(by: -CGFloat(turns) * .pi / 2)
            context.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                                           width: CGFloat(image.width), height: CGFloat(image.height)))
            guard let turned = context.makeImage() else { return false }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output as CFMutableData,
                                                                     "public.jpeg" as CFString, 1, nil) else {
                return false
            }
            var out: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.92]
            if let dpi = properties?[kCGImagePropertyDPIWidth] {
                out[kCGImagePropertyDPIWidth] = dpi
                out[kCGImagePropertyDPIHeight] = properties?[kCGImagePropertyDPIHeight] ?? dpi
            }
            CGImageDestinationAddImage(destination, turned, out as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return false }
            return (try? (output as Data).write(to: url, options: .atomic)) != nil
        }
    }

    /// The person turns a page a quarter turn. The pictures, the numbers and
    /// the boxes of the text are turned at once, and `completion` runs on the
    /// main queue with whether that worked. Then the page is read again the
    /// new way up, since text read sideways is mostly wrong; `didChange` is
    /// posted after each step.
    static func turnByHand(captureFolder: URL, clockwise: Bool, completion: @escaping (Bool) -> Void) {
        // The capture's name, also for one page of a cut spread (its own folder).
        let name = SpreadFiles.captureFolder(ofPage: captureFolder).lastPathComponent
        queue.async {
            let files = turnSaved(captureFolder: captureFolder, clockwise: clockwise)
            // A whole spread turned while its pages are joined: pages cut before the
            // turn no longer match it, and are cut again when they are next asked for.
            if files != nil, !SpreadFiles.isPageFolder(captureFolder) { SpreadFiles.removePages(captureFolder) }
            let done = files != nil
            DispatchQueue.main.async {
                completion(done)
                NotificationCenter.default.post(name: didChange, object: name)
            }
            guard let files else { return }
            readAgain(captureFolder: captureFolder, filesTurned: files)
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: didChange, object: name)
            }
        }
    }

    /// Returns the quarter turns the files were given; nil if they could not be turned.
    private static func turnSaved(captureFolder: URL, clockwise: Bool) -> Int? {
        let fm = FileManager.default
        let flattened = captureFolder.appendingPathComponent(FlattenFiles.flattened)
        guard fm.fileExists(atPath: flattened.path) else { return nil }
        let reading = TextReader.load(captureFolder: captureFolder)
        // The pictures turn one quarter from how they are stored, which is
        // how the page screen shows them. A page from before pages were stood
        // upright may still owe turns: its boxes are those of the picture
        // after them, so they are first brought back to the stored picture.
        let owed = PageTurnGeometry.quarter(reading?.totals.turnsClockwise ?? 0)
        let files = clockwise ? 1 : 3
        let asked = PageTurnGeometry.quarter(files - owed)

        guard turnFile(flattened, quarterTurnsClockwise: files) else { return nil }
        let plain = captureFolder.appendingPathComponent(FlattenFiles.plain)
        if fm.fileExists(atPath: plain.path) {
            _ = turnFile(plain, quarterTurnsClockwise: files)
        }
        Flattener.turnSavedSummary(in: captureFolder, quarterTurnsClockwise: files)

        guard var turned = reading else { return files }
        turned.lines = TextReader.regions(turned.lines.map {
            PageTurnGeometry.turned($0, quarterTurnsClockwise: asked)
        }).flatMap { $0 }.flatMap { $0 }
        turned.plainOnly = turned.plainOnly?.map { PageTurnGeometry.turned($0, quarterTurnsClockwise: asked) }
        if var look = turned.smallPrint {
            for index in look.blocks.indices {
                look.blocks[index].box = PageTurnGeometry.turned(look.blocks[index].box, quarterTurnsClockwise: asked)
            }
            turned.smallPrint = look
        }
        if var look = turned.missingLines {
            look.added = look.added.map { PageTurnGeometry.turned($0, quarterTurnsClockwise: asked) }
            turned.missingLines = look
        }
        turned.totals.turnsClockwise = 0
        for index in turned.others.indices {
            turned.others[index].turnsClockwise = 0
        }
        turned.turnedBy = ((turned.turnedBy ?? 0) + files * 90) % 360
        if !save(turned, in: captureFolder) {
            try? fm.removeItem(at: captureFolder.appendingPathComponent(TextFiles.ocr))
            try? fm.removeItem(at: captureFolder.appendingPathComponent(TextFiles.text))
        }
        return files
    }

    /// Reads the page again as it now stands. If that fails, the turned
    /// boxes of the old reading are put back.
    private static func readAgain(captureFolder: URL, filesTurned: Int) {
        let before = TextReader.load(captureFolder: captureFolder)
        let fm = FileManager.default
        let hasPlain = fm.fileExists(atPath: captureFolder.appendingPathComponent(FlattenFiles.plain).path)
        let began = ProcessInfo.processInfo.systemUptime
        let fresh = TextReader.readAndSave(captureFolder: captureFolder, flattened: FlattenFiles.flattened,
                                           plain: hasPlain ? FlattenFiles.plain : nil, turns: 0,
                                           secondsLeft: { 45 - (ProcessInfo.processInfo.systemUptime - began) })
        if var fresh {
            fresh.turnedBy = before?.turnedBy ?? (filesTurned * 90) % 360
            _ = save(fresh, in: captureFolder)
        } else if let before {
            _ = save(before, in: captureFolder)
        }
    }
}
