// A bound spread (an open book) cut into its two pages. FlattenKit decides
// whether a flattened picture is a spread and where its gutter is
// (`FlattenSummary.spread`); here the two pages are saved, each in a folder of
// its own inside the capture folder, with its own picture, numbers and text,
// so every screen and export that reads a page's folder reads one page.
//
// The whole spread stays as it was in the capture folder, and the photo is
// never touched. "Join pages" shows the capture as one spread again and
// "Split pages" cuts it again; the choice is kept in the capture folder.

import Foundation
import UIKit
import ImageIO
import FlattenKit

enum SpreadFiles {
    /// The person's choice for this capture: {"joined": true} keeps it whole.
    static let choice = "spread.json"
    private static let pagePrefix = "spread-page"

    struct Choice: Codable { var joined: Bool }

    static func pageFolderName(_ page: Int) -> String { pagePrefix + "\(page + 1)" }

    /// The folder of one page of the capture, or the capture's own for nil.
    static func pageFolder(_ captureFolder: URL, page: Int?) -> URL {
        guard let page else { return captureFolder }
        return captureFolder.appendingPathComponent(pageFolderName(page), isDirectory: true)
    }

    /// The capture folder a page's folder belongs to.
    static func captureFolder(ofPage folder: URL) -> URL {
        folder.lastPathComponent.hasPrefix(pagePrefix) ? folder.deletingLastPathComponent() : folder
    }

    static func joined(in captureFolder: URL) -> Bool {
        guard let data = try? Data(contentsOf: captureFolder.appendingPathComponent(choice)),
              let saved = try? JSONDecoder().decode(Choice.self, from: data) else { return false }
        return saved.joined
    }

    static func setJoined(_ joined: Bool, in captureFolder: URL) {
        if let data = try? JSONEncoder().encode(Choice(joined: joined)) {
            try? data.write(to: captureFolder.appendingPathComponent(choice), options: .atomic)
        }
    }

    /// The saved whole picture is a spread that can be cut side by side.
    static func canSplit(_ captureFolder: URL) -> Bool {
        guard let data = try? Data(contentsOf: captureFolder.appendingPathComponent(FlattenFiles.summary)),
              let summary = try? JSONDecoder().decode(FlattenKit.FlattenSummary.self, from: data) else { return false }
        return summary.spread?.splitsSideBySide == true
    }

    /// Both pages are saved.
    static func pagesMade(_ captureFolder: URL) -> Bool {
        (0..<2).allSatisfy {
            FileManager.default.fileExists(atPath: pageFolder(captureFolder, page: $0)
                .appendingPathComponent(FlattenFiles.flattened).path)
        }
    }

    /// The pages a capture is shown as in a document: its two pages when it is a
    /// cut spread the person has not joined, else the whole capture.
    static func shownPages(_ captureFolder: URL) -> [Int?] {
        if !joined(in: captureFolder), canSplit(captureFolder), pagesMade(captureFolder) { return [0, 1] }
        return [nil]
    }

    static func removePages(_ captureFolder: URL) {
        for page in 0..<2 { try? FileManager.default.removeItem(at: pageFolder(captureFolder, page: page)) }
    }
}

enum SpreadPages {
    /// Cuts the capture's saved whole picture at its gutter and saves the two
    /// pages, each with its numbers, then reads each page's text on its own.
    /// `whole` is the saved picture as it stands (upright); nil reads it from
    /// disk. Returns false, with no pages left, if the picture is not a spread
    /// that can be cut side by side or the pages could not be saved. Blocking.
    @discardableResult
    static func make(captureFolder: URL, whole: FlattenKit.RGB8Image? = nil, colorSpace: CGColorSpace? = nil,
                     secondsLeft: () -> Double = { .infinity },
                     stillWanted: () -> Bool = { true }) -> Bool {
        SpreadFiles.removePages(captureFolder)
        guard let data = try? Data(contentsOf: captureFolder.appendingPathComponent(FlattenFiles.summary)),
              let summary = try? JSONDecoder().decode(FlattenKit.FlattenSummary.self, from: data),
              let spread = summary.spread, spread.splitsSideBySide else { return false }
        var picture = whole
        var space = colorSpace
        if picture == nil, let decoded = Flattener.decodeRGB(captureFolder.appendingPathComponent(FlattenFiles.flattened)) {
            picture = decoded.image
            space = decoded.colorSpace
        }
        guard let picture, picture.width == spread.extent || picture.height == spread.extent else { return false }
        let colorSpace = space ?? CGColorSpaceCreateDeviceRGB()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Each page is cut out first and saved, and only then read, alone: no
        // line of one page can be joined onto a line of the other.
        let saved = eachSpreadPage(picture, spread) { index, page -> Bool in
            autoreleasepool {
                let folder = SpreadFiles.pageFolder(captureFolder, page: index)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                guard let jpeg = Flattener.jpegData(page, colorSpace: colorSpace, dpi: summary.dpi),
                      (try? jpeg.write(to: folder.appendingPathComponent(FlattenFiles.flattened), options: .atomic)) != nil
                else { return false }
                var own = summary
                own.spread = nil
                own.widthPixels = page.width
                own.heightPixels = page.height
                let mm = index == 0 ? spread.firstMM : spread.secondMM
                own.widthMM = mm[0]
                own.heightMM = mm[1]
                own.plainWidthPixels = nil
                own.plainHeightPixels = nil
                own.pageCorners = nil
                own.pageOutline = nil
                own.notes.insert(index == 0 ? "The left page of a bound spread, cut at its gutter."
                                            : "The right page of a bound spread, cut at its gutter.", at: 0)
                guard let numbers = try? encoder.encode(own),
                      (try? numbers.write(to: folder.appendingPathComponent(FlattenFiles.summary), options: .atomic)) != nil
                else { return false }
                return true
            }
        }
        guard saved.count == 2, saved.allSatisfy({ $0 }) else {
            SpreadFiles.removePages(captureFolder)
            return false
        }
        for index in 0..<2 where stillWanted() {
            TextReader.readAndSave(captureFolder: SpreadFiles.pageFolder(captureFolder, page: index),
                                   flattened: FlattenFiles.flattened, plain: nil, turns: 0,
                                   secondsLeft: { secondsLeft() / Double(2 - index) },
                                   stillWanted: stillWanted)
        }
        return true
    }
}
