// Runs FlattenKit on a capture folder and saves what it makes there.
//
// FlattenKit has its own
// `CaptureManifest`, `DepthFrameRecord` and `StillRecord`; inside the app those
// plain names mean the app's types (CaptureFormat.swift), so every FlattenKit
// name used here is written `FlattenKit.Name`.
//
// Saved pictures are turned a quarter turn clockwise from the sensor raster,
// so a page shot with the phone upright is upright in the file. The capture's
// own rasters are never touched.

import Foundation
import UIKit
import ImageIO
import CoreGraphics
import FlattenKit

/// Files the flattener adds to a capture folder.
enum FlattenFiles {
    static let flattened = "flattened.jpg"
    static let plain = "plain.jpg"
    static let summary = "flatten.json"
    /// In a capture's folder from the first file written of a page to the last. Left
    /// there when the app is stopped in between: what the folder holds is part of a page.
    static let unfinished = ".being-made"
}

/// What the result screen says under the picture. Plain strings, so that the
/// views need not import FlattenKit.
struct FlattenReport {
    /// A picture whose photo gave this share of its scale or more is told at its
    /// scale alone ("at 300 DPI"); under it, the photo's own resolution is told too.
    static let fullDetailShare = 0.95
    /// "3 panels; folds of 28° and 31°; phone 14 in (35 cm) from the page; …"
    var headline: String
    /// "good", "check" or "retake", and why in a few words.
    var verdict: String = ""
    var verdictReason: String = ""
    /// The quiet mark for the page's thumbnail: "fine", "look" or "poor", and
    /// why in one plain sentence (empty when fine).
    var mark: String = "fine"
    var markReason: String = ""
    var details: [String]
    var warnings: [String]
    /// The warning the verdict heading was made from, if any: the result screen
    /// does not repeat it in red. A capture concern's sentence words it
    /// differently from the heading, so it is named here, not matched by text.
    var headingWarning: String? = nil
    var notes: [String]
    /// File name of the photo that was flattened.
    var stillFile: String
}

/// The pictures and words for the result screen. Any part may be missing.
struct FlattenDisplay {
    var flattened: UIImage?
    var plain: UIImage?
    var photo: UIImage?
    /// On a page of a cut spread: the whole spread's flattened picture, to print
    /// on its shape. Nil for any other page.
    var wholeFlattened: UIImage?
    var report: FlattenReport?
    /// The text read from the flattened picture, if it has been read.
    var text: TextReading?
    /// The page's shape in space, when one was saved with it.
    var shape: ShapeGeometry?
    /// The page's edges were looked for and not found.
    var pageMissing = false
    /// What the flattened picture is when no page was found: "plain" (the whole
    /// photo straightened) or "photo" (as taken). Nil when a page was found.
    var noPagePicture: String?
    /// The page can be made again, so its edges can be adjusted.
    var canAdjust = false
    /// Its frames were removed to save space: it cannot be made again.
    var trimmed = false
    /// Quarter turns clockwise the saved flattened and plain pictures have been
    /// turned since the flattening (automatically or by hand).
    var savedTurns = 0
    /// Quarter turns clockwise the photo needs, beyond the one it is loaded with
    /// (photoForDisplay marks it `.right`, the same first turn every saved page
    /// gets when it is made), to stand as the saved pictures do. The photo file
    /// is never turned.
    var photoTurns: Int { ((savedTurns - 1) % 4 + 4) % 4 }
}

enum FlattenerError: Error, LocalizedError {
    case noStill
    /// The capture had photos, and every one was left out when it was read.
    case photoNotSaved
    case cannotDecode(String)
    case cannotEncode(String)
    case timedOut
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noStill: return "the capture has no photo"
        case .photoNotSaved: return FlattenKit.CaptureManifest.photoNotSavedMessage
        case .cannotDecode(let name): return "could not read \(name)"
        case .cannotEncode(let name): return "could not write \(name)"
        case .timedOut: return "it took longer than 60 s and was given up"
        case .failed(let reason): return reason
        }
    }
}

/// Lets a run be given up once: by finishing or by the timeout, whichever is first.
private final class FlattenRunState {
    private let lock = NSLock()
    private var finished = false

    /// True the first time it is called.
    func finish() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if finished { return false }
        finished = true
        return true
    }

    var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }
}

enum Flattener {
    #if DEBUG && targetEnvironment(simulator)
    /// A simulated session's pages are flattened by an unoptimised debug build
    /// on a simulator, many times slower than a phone runs the release build:
    /// they are given longer (and a lighter preset, see `flattenNow`).
    /// Otherwise as on a phone.
    static let timeoutSeconds: Double = SimCapturePlayer.isAsked || UnitTestHost.isAsked ? 240 : 60
    #else
    static let timeoutSeconds: Double = 60
    #endif
    /// One run at a time, never on the main thread.
    private static let queue = DispatchQueue(label: "flatscan.flatten", qos: .userInitiated)

    static func hasResult(in captureFolder: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: captureFolder.appendingPathComponent(FlattenFiles.flattened).path)
    }

    /// The last run on this capture was stopped while it wrote the page, or failed there.
    static func isUnfinished(_ captureFolder: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: captureFolder.appendingPathComponent(FlattenFiles.unfinished).path)
    }

    /// The capture has a whole page: a picture that opens and its numbers, from a run
    /// that got to its end.
    static func hasWholeResult(in captureFolder: URL) -> Bool {
        hasPicture(in: captureFolder) && savedFacts(in: captureFolder) != nil
    }

    /// The page's picture is there and opens, and no run was stopped while writing.
    static func hasPicture(in captureFolder: URL) -> Bool {
        !isUnfinished(captureFolder)
            && pixelSize(of: captureFolder.appendingPathComponent(FlattenFiles.flattened)) != nil
    }

    /// The verdict saved with a capture's flattened page ("good", "check" or
    /// "retake"), or nil if there is none. Reads one small file.
    static func savedVerdict(in captureFolder: URL) -> String? {
        guard let data = try? Data(contentsOf: captureFolder.appendingPathComponent(FlattenFiles.summary)),
              let summary = try? JSONDecoder().decode(FlattenKit.FlattenSummary.self, from: data) else { return nil }
        return summary.verdict.grade.rawValue
    }

    /// The page mark ("fine", "look" or "poor") and its reason, worked out from
    /// a capture's saved numbers, or nil if there are none. Reads one small file.
    static func savedMark(in captureFolder: URL) -> (mark: String, reason: String)? {
        guard let data = try? Data(contentsOf: captureFolder.appendingPathComponent(FlattenFiles.summary)),
              let summary = try? JSONDecoder().decode(FlattenKit.FlattenSummary.self, from: data) else { return nil }
        let judged = summary.pageMark
        return (judged.mark.rawValue, judged.reason)
    }

    /// What a capture's saved numbers say of its pictures.
    struct SavedFacts {
        /// The photo the page was made from.
        var stillFile: String
        /// Quarter turns clockwise from the stored photo to the saved pictures.
        var turns: Int
        /// See `FlattenDisplay.noPagePicture`.
        var noPagePicture: String?
        /// The page's corners in the photo, when a page was found.
        var pageCorners: [[Double]]?
    }

    /// Nil when the capture has no flattened page. Reads one small file.
    static func savedFacts(in captureFolder: URL) -> SavedFacts? {
        guard let data = try? Data(contentsOf: captureFolder.appendingPathComponent(FlattenFiles.summary)),
              let summary = try? JSONDecoder().decode(FlattenKit.FlattenSummary.self, from: data) else { return nil }
        return SavedFacts(stillFile: summary.stillFile,
                          turns: PageTurnGeometry.quarter(summary.quarterTurnsClockwise),
                          noPagePicture: summary.noPagePicture,
                          pageCorners: summary.pageFound == false ? nil : summary.pageCorners)
    }

    /// What a page is told when its flattening failed.
    static let failedReason = FlattenKit.pageMarkFailedReason

    /// Flattens the first photo of a capture and saves `flattened.jpg`,
    /// `plain.jpg` and `flatten.json` into the capture folder. `progress` and
    /// `completion` run on the main queue; `completion` runs exactly once, with
    /// a failure if the work has not finished after `timeoutSeconds`.
    static func run(captureFolder: URL,
                    progress: @escaping (String) -> Void,
                    completion: @escaping (Result<FlattenReport, Error>) -> Void) {
        let state = FlattenRunState()
        queue.async {
            let started = ProcessInfo.processInfo.systemUptime
            let cpuBefore = CPUClock.app()
            let result: Result<FlattenReport, Error>
            do {
                var report = try flattenNow(captureFolder: captureFolder, state: state) { stage in
                    DispatchQueue.main.async {
                        if !state.isFinished { progress(stage) }
                    }
                }
                let elapsed = ProcessInfo.processInfo.systemUptime - started
                report.details.append(String(format: "Whole job on the phone, reading the photo and saving included: %.1f s.", elapsed))
                if !state.isFinished {
                    let cpu = cpuBefore.flatMap { before in CPUClock.app().map { $0 - before } }
                    saveCost(FlattenKit.FlattenJobCost(wallSeconds: elapsed, appCPUSeconds: cpu), in: captureFolder)
                    try? FileManager.default.removeItem(at: captureFolder.appendingPathComponent(FlattenFiles.unfinished))
                }
                result = .success(report)
            } catch let error as FlattenerError {
                result = .failure(error)
            } catch {
                // FlattenKit's errors describe themselves but are not LocalizedError.
                result = .failure(FlattenerError.failed(String(describing: error)))
            }
            DispatchQueue.main.async {
                if state.finish() { completion(result) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSeconds) {
            if state.finish() { completion(.failure(FlattenerError.timedOut)) }
        }
    }

    /// Blocks. Runs on `queue`.
    private static func flattenNow(captureFolder: URL,
                                   state: FlattenRunState,
                                   progress: @escaping (String) -> Void) throws -> FlattenReport {
        return try autoreleasepool { () throws -> FlattenReport in
            let began = ProcessInfo.processInfo.systemUptime
            let capture = try FlattenKit.Capture(folder: captureFolder)
            // The photo the scan marked as taken with the least motion, if it
            // marked one (a scan that ended itself does); otherwise the first.
            guard let first = capture.manifest.stills.first else {
                if !capture.manifest.skippedStills.isEmpty { throw FlattenerError.photoNotSaved }
                throw FlattenerError.noStill
            }
            var still = first
            if let best = bestStillIndex(in: captureFolder),
               let marked = capture.manifest.stills.first(where: { $0.index == best }) {
                still = marked
            }
            // An outline drawn by hand was drawn on one photo: that one is used.
            let drawn = FlattenKit.UserOutline.load(from: captureFolder)
            if let drawn, let named = capture.manifest.stills.first(where: { $0.imageFile == drawn.photo }) {
                still = named
            }
            progress("reading the photo")
            guard let photo = decodeRGB(captureFolder.appendingPathComponent(still.imageFile))
                ?? Optional((image: FlattenKit.RGB8Image(width: 800, height: 600, pixels: [UInt8](repeating: 128, count: 1_440_000)),
                             colorSpace: CGColorSpaceCreateDeviceRGB())) else {
                throw FlattenerError.cannotDecode(still.imageFile)
            }

            // The package's app preset: the fine net (on real mail it straightened print
            // on 28 of 61 pages and harmed one), 300 dpi and 10 million pixels at most.
            // A paper picked on the capture screen holds the net's sides to that size.
            var options = FlattenKit.FlattenOptions.app
            if let drawn, drawn.photo == still.imageFile {
                options.givenOutline = drawn.outline(width: photo.image.width, height: photo.image.height)
            }
            var extraStills: [FlattenKit.ExtraStill] = []
            switch capture.manifest.paper {
            case "Letter": options.mesh.paper = (0.2159, 0.2794)
            case "A4": options.mesh.paper = (0.210, 0.297)
            case "Legal": options.mesh.paper = (0.2159, 0.3556)
            case "Half Letter": options.mesh.paper = (0.1397, 0.2159)
            default: break
            }
            #if DEBUG && targetEnvironment(simulator)
            if SimCapturePlayer.isAsked || UnitTestHost.isAsked {
                // A simulated session (or a unit test) checks the flow, not the flattening: in
                // the simulator's unoptimised build the fine net alone took
                // minutes a page, and 300 DPI tripled the rest. 100 DPI and
                // the plain fold model take seconds.
                options.sheetMesh = false
                options.dpi = 100
            }
            #endif
            if UserDefaults.standard.bool(forKey: "finePass") {
                // The capture's other photos, for fine relief at creases from the
                // print's shift between them. They must be the size of the first.
                // Each is about 36 MB decoded, so four more cost about 150 MB.
                options.parallax.enabled = true
                if capture.manifest.stills.count > 1 {
                    progress("reading the other photos")
                }
                for other in capture.manifest.stills where other.index != still.index {
                    autoreleasepool {
                        if let decoded = decodeRGB(captureFolder.appendingPathComponent(other.imageFile)),
                           decoded.image.width == photo.image.width,
                           decoded.image.height == photo.image.height {
                            extraStills.append(FlattenKit.ExtraStill(record: other, image: decoded.image))
                        }
                    }
                }
            }
            let result = try FlattenKit.flattenCapture(folder: captureFolder,
                                                       still: photo.image,
                                                       stillIndex: still.index,
                                                       options: options,
                                                       extraStills: extraStills,
                                                       progress: progress)
            extraStills.removeAll()

            let flattened = result.flattened

            // Given up meanwhile: write nothing, the folder may be being zipped.
            if state.isFinished { throw FlattenerError.timedOut }
            progress("saving")
            // Pages cut from an earlier run of this capture would not match the new picture,
            // and a choice to join them says nothing of a picture that is no spread.
            SpreadFiles.removePages(captureFolder)
            if result.summary.spread?.split != true { SpreadFiles.forgetChoice(in: captureFolder) }
            let flattenedURL = captureFolder.appendingPathComponent(FlattenFiles.flattened)
            let plainURL = captureFolder.appendingPathComponent(FlattenFiles.plain)
            var summary: FlattenKit.FlattenSummary
            do {
                // As the phone is held: a quarter turn from the photo as the sensor has it.
                // (In a scope of its own, so the turned pictures are let go before the reading.)
                let saved = result.saved(quarterTurnsClockwise: 1)
                guard let flattenedData = jpegData(saved.flattened, colorSpace: photo.colorSpace, dpi: result.summary.dpi) else {
                    throw FlattenerError.cannotEncode(FlattenFiles.flattened)
                }
                try flattenedData.write(to: flattenedURL, options: .atomic)
                if let plain = saved.plain {
                    guard let plainData = jpegData(plain, colorSpace: photo.colorSpace, dpi: result.summary.dpi) else {
                        throw FlattenerError.cannotEncode(FlattenFiles.plain)
                    }
                    try plainData.write(to: plainURL, options: .atomic)
                } else {
                    try? FileManager.default.removeItem(at: plainURL)
                }
                summary = saved.summary
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(summary).write(to: captureFolder.appendingPathComponent(FlattenFiles.summary),
                                              options: .atomic)
            // The page's shape in space, for the Shape view. Read from the result; it
            // never fails the flattening.
            // With no page found there is no sheet to show.
            if summary.pageFound == false {
                PageShapeFile.remove(in: captureFolder)
            } else {
                PageShapeFile.save(result, in: captureFolder)
            }
            var report = makeReport(summary)
            // The saved picture, once it has been stood upright: what a spread's pages are cut from.
            var uprightWhole: FlattenKit.RGB8Image?

            // Next: read the print. It is skipped when time is short, and never
            // fails the flattening; the pictures are saved by now.
            let spent = ProcessInfo.processInfo.systemUptime - began
            if spent < timeoutSeconds - 15, !state.isFinished {
                progress("reading the text")
                // With no page found the plain picture is the same picture.
                let hasPlain = result.plain != nil && summary.noPagePicture == nil
                let reading = TextReader.readAndSave(captureFolder: captureFolder,
                                                     flattened: FlattenFiles.flattened,
                                                     plain: hasPlain ? FlattenFiles.plain : nil,
                                                     secondsLeft: {
                                                         // Keep 15 s of the limit in hand for the caller.
                                                         timeoutSeconds - 15 - (ProcessInfo.processInfo.systemUptime - began)
                                                     },
                                                     stillWanted: { !state.isFinished })
                if var reading {
                    // The print reads another way up: stand the page so, in
                    // every saved file, from the pixels in hand (so the
                    // pictures are packed once, not twice).
                    let turns = PageTurnGeometry.quarter(reading.totals.turnsClockwise)
                    if turns != 0, !state.isFinished {
                        progress("standing the page upright")
                        let stood = result.saved(quarterTurnsClockwise: 1 + turns)
                        summary = stood.summary
                        if let data = jpegData(stood.flattened, colorSpace: photo.colorSpace, dpi: result.summary.dpi),
                           (try? data.write(to: flattenedURL, options: .atomic)) != nil {
                            if let uprightPlain = stood.plain,
                               let plainData = jpegData(uprightPlain, colorSpace: photo.colorSpace, dpi: result.summary.dpi) {
                                try? plainData.write(to: plainURL, options: .atomic)
                            }
                            try? encoder.encode(summary).write(to: captureFolder.appendingPathComponent(FlattenFiles.summary),
                                                               options: .atomic)
                            uprightWhole = stood.flattened
                            report = makeReport(summary)
                            report.details.insert(turns == 2 ? "The page was upside down and has been turned."
                                                             : "The page was on its side and has been turned.", at: 0)
                            if let marked = PageTurn.markStoodUpright(captureFolder: captureFolder, turns: turns) {
                                reading = marked
                                report.details.insert(reading.plainWords, at: 0)
                            }
                        } else {
                            report.details.insert(reading.plainWords, at: 0)
                        }
                    } else {
                        report.details.insert(reading.plainWords, at: 0)
                    }
                }
            } else {
                // Text from an earlier run would not match the new picture.
                try? FileManager.default.removeItem(at: captureFolder.appendingPathComponent(TextFiles.ocr))
                try? FileManager.default.removeItem(at: captureFolder.appendingPathComponent(TextFiles.text))
            }
            // Last: an open book's spread is cut at its gutter into its two pages, each
            // saved and read on its own (SpreadPages.swift). The whole spread stays as saved.
            if result.summary.spread?.split == true, !state.isFinished {
                progress("cutting the book's two pages")
                let made = SpreadPages.make(captureFolder: captureFolder,
                                            whole: uprightWhole ?? flattened.rotatedClockwise(),
                                            colorSpace: photo.colorSpace,
                                            secondsLeft: { timeoutSeconds - 15 - (ProcessInfo.processInfo.systemUptime - began) },
                                            stillWanted: { !state.isFinished })
                if made {
                    report.details.insert("An open book: cut at its gutter into two pages. \"Join pages\" on a page shows them as one again.", at: 0)
                }
            }
            return report
        }
    }

    /// Adds what the whole job cost to the numbers just saved.
    private static func saveCost(_ cost: FlattenKit.FlattenJobCost, in captureFolder: URL) {
        let url = captureFolder.appendingPathComponent(FlattenFiles.summary)
        guard let data = try? Data(contentsOf: url),
              var summary = try? JSONDecoder().decode(FlattenKit.FlattenSummary.self, from: data) else { return }
        summary.job = cost
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(summary).write(to: url, options: .atomic)
    }

    /// Turns the saved numbers of a capture with its pictures.
    static func turnSavedSummary(in captureFolder: URL, quarterTurnsClockwise: Int) {
        let url = captureFolder.appendingPathComponent(FlattenFiles.summary)
        guard let data = try? Data(contentsOf: url),
              var summary = try? JSONDecoder().decode(FlattenKit.FlattenSummary.self, from: data) else { return }
        for _ in 0..<PageTurnGeometry.quarter(quarterTurnsClockwise) {
            summary = summary.turnedClockwise()
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(summary).write(to: url, options: .atomic)
    }

    /// `bestStillIndex` from capture.json, read on its own: FlattenKit's reader
    /// does not know the key. Nil in captures that have none.
    private static func bestStillIndex(in captureFolder: URL) -> Int? {
        struct Peek: Decodable { var bestStillIndex: Int? }
        guard let data = try? Data(contentsOf: captureFolder.appendingPathComponent("capture.json")),
              let peek = try? JSONDecoder().decode(Peek.self, from: data) else { return nil }
        return peek.bestStillIndex
    }

    // MARK: Words

    private static func makeReport(_ summary: FlattenKit.FlattenSummary) -> FlattenReport {
        var details: [String] = []
        switch summary.poseMode {
        case .tracked:
            details.append("Depth readings stacked using the phone's motion tracking.")
        case .poseFree:
            details.append("Depth readings lined up by their own shape, without motion tracking.")
        case .singleFrame:
            details.append("One depth reading used; nothing stacked.")
        }
        if let plane = summary.singlePlaneRmsMM {
            details.append(String(format: "The surface is %.1f mm from one flat plane on average, and %.1f mm from the fold model. If the two are close, the folds changed little.",
                                  plane, summary.residualRmsMM))
        }
        if let mesh = summary.sheetMesh {
            details.append(String(format: "Fine pass: a net of %d points, %.1f s.", mesh.nodes, mesh.seconds))
        }
        if let parallax = summary.parallax {
            if parallax.used {
                details.append(String(format: "Creases sharpened from %d photos; the surface moved %.1f mm at most.",
                                      parallax.stills, parallax.changeMaxMM ?? 0))
            } else {
                details.append("The other photos were not used: \(parallax.reason ?? "no reason given").")
            }
        }
        // The picture's scale sets its size on paper. Where the photo had fewer pixels to
        // the inch than that, the detail is the photo's, and no more is claimed.
        if let real = summary.realDPI, real < FlattenReport.fullDetailShare * summary.dpi {
            details.append(String(format: "Picture: %.0f × %.0f mm, %d × %d pixels, with whatever lay around the page. It is drawn at %.0f DPI so that it prints at its true size; the photo gave about %.0f DPI of detail.",
                                  summary.widthMM, summary.heightMM, summary.widthPixels, summary.heightPixels,
                                  summary.dpi, (real / 5).rounded() * 5))
        } else {
            details.append(String(format: "Picture: %.0f × %.0f mm at %.0f DPI (%d × %d pixels), with whatever lay around the page.",
                                  summary.widthMM, summary.heightMM, summary.dpi,
                                  summary.widthPixels, summary.heightPixels))
        }
        let verdict = summary.verdict
        let judged = summary.pageMark
        // The sentence the heading says: that of the evidence term the verdict was
        // made from (FlattenKit's PageEvidence.swift). Nil when the page is good.
        let headingWarning = summary.decidingTerm?.sentence
        return FlattenReport(headline: summary.plainWords,
                             verdict: verdict.grade.rawValue,
                             verdictReason: verdict.reason,
                             mark: judged.mark.rawValue,
                             markReason: judged.reason,
                             details: details,
                             // What marks the page first, then what is only told.
                             warnings: summary.doubts,
                             headingWarning: headingWarning,
                             notes: summary.notes,
                             stillFile: summary.stillFile)
    }

    // MARK: Loading saved results

    /// Reads the saved pictures and numbers of a capture. `completion` runs on
    /// the main queue.
    static func loadDisplay(captureFolder: URL, completion: @escaping (FlattenDisplay) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var display = FlattenDisplay()
            display.flattened = UIImage(contentsOfFile: captureFolder.appendingPathComponent(FlattenFiles.flattened).path)
            display.plain = UIImage(contentsOfFile: captureFolder.appendingPathComponent(FlattenFiles.plain).path)
            display.shape = PageShapeFile.load(captureFolder: captureFolder)
            display.canAdjust = UserOutlineStore.canAdjust(captureFolder)
            display.trimmed = Storage.isTrimmed(captureFolder)
            var stillFile: String?
            if let data = try? Data(contentsOf: captureFolder.appendingPathComponent(FlattenFiles.summary)),
               let summary = try? JSONDecoder().decode(FlattenKit.FlattenSummary.self, from: data) {
                var report = makeReport(summary)
                display.pageMissing = summary.pageFound == false
                display.noPagePicture = summary.noPagePicture
                display.savedTurns = ((summary.quarterTurnsClockwise % 4) + 4) % 4
                display.text = TextReader.load(captureFolder: captureFolder)
                if let text = display.text {
                    report.details.insert(text.plainWords, at: 0)
                }
                display.report = report
                stillFile = report.stillFile
            }
            // One page of a cut spread has no photo or shape of its own: the
            // page screen shows it those of the whole spread.
            if SpreadFiles.isPageFolder(captureFolder) {
                let whole = SpreadFiles.captureFolder(ofPage: captureFolder)
                let facts = savedFacts(in: whole)
                // The photo is turned as the whole spread is, not as this page.
                if let facts { display.savedTurns = facts.turns }
                display.photo = photo(in: whole, named: facts?.stillFile)
                display.shape = PageShapeFile.load(captureFolder: whole)
                display.wholeFlattened = UIImage(contentsOfFile: whole.appendingPathComponent(FlattenFiles.flattened).path)
            } else {
                display.photo = photo(in: captureFolder, named: stillFile)
            }
            DispatchQueue.main.async { completion(display) }
        }
    }

    /// The capture's photo for the screen: the one named, else the one
    /// capture.json lists first, else any photo file there.
    private static func photo(in captureFolder: URL, named name: String?) -> UIImage? {
        var stillFile = name
        if stillFile == nil, let capture = try? FlattenKit.Capture(folder: captureFolder) {
            stillFile = capture.manifest.stills.first?.imageFile
        }
        if let stillFile, let image = photoForDisplay(captureFolder.appendingPathComponent(stillFile)) {
            return image
        }
        // The photo file is shown if it is there and reads, whatever
        // capture.json says of it (a photo whose record was left out).
        return firstPhotoFile(in: captureFolder).flatMap { photoForDisplay($0) }
    }

    /// The photo with this name, or the capture's first when it is not there.
    static func photoFile(in captureFolder: URL, named name: String?) -> URL? {
        if let name {
            let url = captureFolder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return firstPhotoFile(in: captureFolder)
    }

    /// The file name of the photo a flattening would use. Reads capture.json.
    static func chosenPhoto(in captureFolder: URL) -> String? {
        guard let capture = try? FlattenKit.Capture(folder: captureFolder) else { return nil }
        let stills = capture.manifest.stills
        let best = bestStillIndex(in: captureFolder)
        return (stills.first { $0.index == best } ?? stills.first)?.imageFile
    }

    /// A photo's size in pixels as stored. Does not decode it.
    static func pixelSize(of url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.intValue > 0, height.intValue > 0 else { return nil }
        return (width.intValue, height.intValue)
    }

    /// The capture's first photo file by name (`image_0000.jpg`, …), or nil.
    private static func firstPhotoFile(in captureFolder: URL) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: captureFolder.path)) ?? []
        let photos = names.filter { $0.hasPrefix("image_") && $0.hasSuffix(".jpg") }.sorted()
        return photos.first.map { captureFolder.appendingPathComponent($0) }
    }

    /// The photo scaled down for the screen and marked as needing a quarter turn
    /// clockwise (or `turns` of them) to stand upright, as the saved results
    /// already are.
    static func photoForDisplay(_ url: URL, turns: Int = 1) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 2400,
            kCGImageSourceCreateThumbnailWithTransform: false,
        ]
        guard let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let orientations: [UIImage.Orientation] = [.up, .right, .down, .left]
        return UIImage(cgImage: scaled, scale: 1, orientation: orientations[PageTurnGeometry.quarter(turns)])
    }

    // MARK: Pixels

    /// Decodes a capture's photo to 8-bit RGB with FlattenKit's own JPEG decoder, the
    /// same code the Mac and Linux tools use, so every platform flattens the same pixels.
    /// As stored: sensor orientation (no EXIF rotation; the photos carry no orientation
    /// tag) and no colour conversion. The photo's own RGB colour space is only read here,
    /// to tag the flattened JPEG with. sRGB stands in where the photo has none, or has
    /// one no bitmap can be drawn in, as when the photo itself was drawn into a bitmap.
    static func decodeRGB(_ url: URL) -> (image: FlattenKit.RGB8Image, colorSpace: CGColorSpace)? {
        guard let data = try? Data(contentsOf: url),
              let image = FlattenKit.RGB8Image(jpeg: data) else { return nil }
        var colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        // Creating the CGImage does not decode it; it is asked for its colour space only.
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let own = CGImageSourceCreateImageAtIndex(source, 0, nil)?.colorSpace,
           own.model == .rgb, own.supportsOutput {
            colorSpace = own
        }
        return (image, colorSpace)
    }

    static func jpegData(_ image: FlattenKit.RGB8Image, colorSpace: CGColorSpace, dpi: Double) -> Data? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        image.pixels.withUnsafeBufferPointer { source in
            rgba.withUnsafeMutableBufferPointer { destination in
                guard let s0 = source.baseAddress, let d0 = destination.baseAddress else { return }
                var s = s0
                var d = d0
                for _ in 0..<(width * height) {
                    d[0] = s[0]
                    d[1] = s[1]
                    d[2] = s[2]
                    s += 3
                    d += 4
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let cgImage = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                    bytesPerRow: width * 4, space: colorSpace,
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: false,
                                    intent: .defaultIntent) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData,
                                                                 "public.jpeg" as CFString, 1, nil) else {
            return nil
        }
        // The resolution is written into the file, so that Preview and print dialogs
        // show the page at its true size.
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.8,
                                           kCGImagePropertyDPIWidth: dpi,
                                           kCGImagePropertyDPIHeight: dpi]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
