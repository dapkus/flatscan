// An open book's spread cut into its two pages. FlattenKit says whether a
// flattened picture is a spread and where its gutter is
// (`FlattenSummary.spread`) and cuts the pages; here they are saved, each in a
// folder of its own inside the capture folder with its own picture, numbers
// and text, so every screen and export that reads a page's folder reads one
// page.
//
// The whole spread stays as it was in the capture folder, and the photo is
// never touched. "Join pages" shows the capture as one page again and "Split
// pages" shows its two pages again; the choice is kept in the capture folder.

import Foundation
import CoreGraphics
import FlattenKit

enum SpreadFiles {
    /// The person's choice for this capture: {"joined": true} keeps it whole.
    static let choice = "spread.json"
    private static let pagePrefix = "spread-page"

    struct Choice: Codable { var joined: Bool }

    static func pageFolderName(_ page: Int) -> String { pagePrefix + "\(page + 1)" }

    /// The folder of one page of the capture (0 or 1), or the capture's own for nil.
    static func pageFolder(_ captureFolder: URL, page: Int?) -> URL {
        guard let page else { return captureFolder }
        return captureFolder.appendingPathComponent(pageFolderName(page), isDirectory: true)
    }

    /// True for the folder of one page of a spread.
    static func isPageFolder(_ folder: URL) -> Bool {
        folder.lastPathComponent.hasPrefix(pagePrefix)
    }

    /// The capture folder a page's folder belongs to; a capture folder is its own.
    static func captureFolder(ofPage folder: URL) -> URL {
        isPageFolder(folder) ? folder.deletingLastPathComponent() : folder
    }

    /// A name for files made from a folder's page: the capture's name, and for
    /// one page of a spread "-page1" or "-page2" after it.
    static func fileName(of folder: URL) -> String {
        guard isPageFolder(folder) else { return folder.lastPathComponent }
        let page = String(folder.lastPathComponent.dropFirst(pagePrefix.count))
        return captureFolder(ofPage: folder).lastPathComponent + "-page" + page
    }

    /// The choice is forgotten: for a capture made again that is no spread now.
    static func forgetChoice(in captureFolder: URL) {
        try? FileManager.default.removeItem(at: captureFolder.appendingPathComponent(choice))
    }

    static func joined(in captureFolder: URL) -> Bool {
        guard let data = try? Data(contentsOf: captureFolder.appendingPathComponent(choice)),
              let saved = try? JSONDecoder().decode(Choice.self, from: data) else { return false }
        return saved.joined
    }

    @discardableResult
    static func setJoined(_ joined: Bool, in captureFolder: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(Choice(joined: joined)) else { return false }
        return (try? data.write(to: captureFolder.appendingPathComponent(choice), options: .atomic)) != nil
    }

    /// The capture's saved picture is a spread with a gutter to cut it at.
    static func canSplit(_ captureFolder: URL) -> Bool {
        guard let data = try? Data(contentsOf: captureFolder.appendingPathComponent(FlattenFiles.summary)),
              let summary = try? JSONDecoder().decode(FlattenKit.FlattenSummary.self, from: data) else { return false }
        return summary.spread?.split == true && !UserDefaults.standard.bool(forKey: "trialNoCut")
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
    /// A page is read only with this much of the caller's time left, seconds;
    /// with less it is saved without text rather than risk the whole job.
    static let readingNeedsSeconds = 12.0

    /// Cuts the capture's saved whole picture at its gutter and saves the two
    /// pages, each with its numbers, then reads each page's text on its own.
    /// `whole` is the saved picture as it stands; nil reads it from disk.
    /// Returns false, with no pages left, if the picture is not a spread or
    /// the pages could not be saved. Blocking.
    @discardableResult
    static func make(captureFolder: URL, whole: FlattenKit.RGB8Image? = nil, colorSpace: CGColorSpace? = nil,
                     secondsLeft: () -> Double = { .infinity },
                     stillWanted: () -> Bool = { true }) -> Bool {
        SpreadFiles.removePages(captureFolder)
        // The numbers as saved: they are those of the saved picture, however it was turned.
        guard let data = try? Data(contentsOf: captureFolder.appendingPathComponent(FlattenFiles.summary)),
              let summary = try? JSONDecoder().decode(FlattenKit.FlattenSummary.self, from: data),
              summary.spread?.split == true && !UserDefaults.standard.bool(forKey: "trialNoCut") else { return false }
        var picture = whole
        var space = colorSpace
        if picture == nil, let decoded = Flattener.decodeRGB(captureFolder.appendingPathComponent(FlattenFiles.flattened)) {
            picture = decoded.image
            space = decoded.colorSpace
        }
        guard let picture else { return false }
        let pages = FlattenKit.spreadPages(of: picture, summary: summary)
        guard pages.count == 2 else { return false }
        let pageSpace = space ?? CGColorSpaceCreateDeviceRGB()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Each page is saved first and only then read, alone: no line of one
        // page can be joined onto a line of the other.
        for (index, page) in pages.enumerated() {
            let saved = autoreleasepool { () -> Bool in
                let folder = SpreadFiles.pageFolder(captureFolder, page: index)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                guard let jpeg = Flattener.jpegData(page.image, colorSpace: pageSpace, dpi: page.summary.dpi),
                      (try? jpeg.write(to: folder.appendingPathComponent(FlattenFiles.flattened), options: .atomic)) != nil,
                      let numbers = try? encoder.encode(page.summary),
                      (try? numbers.write(to: folder.appendingPathComponent(FlattenFiles.summary), options: .atomic)) != nil
                else { return false }
                return true
            }
            if !saved {
                SpreadFiles.removePages(captureFolder)
                return false
            }
        }
        for index in 0..<2 where stillWanted() && secondsLeft() > readingNeedsSeconds {
            // The whole picture stands as its print reads (or as the person
            // turned it), so each page is read as it stands.
            _ = TextReader.readAndSave(captureFolder: SpreadFiles.pageFolder(captureFolder, page: index),
                                   flattened: FlattenFiles.flattened, plain: nil, turns: 0,
                                   secondsLeft: secondsLeft, stillWanted: stillWanted)
        }
        return true
    }
}
