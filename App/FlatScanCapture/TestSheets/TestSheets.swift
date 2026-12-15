// The printable test sheets, for people who help by scanning them.
//
// This file and TestSheetsView.swift may do three things only: show, print and
// share the PDF; remember what the tester typed (ruler readings, initials,
// consent); and name the next capture through its label and notes.
//
// The sheets are for scoring scans afterwards, on another machine. Nothing here
// describes what is printed on them, and the capture and flattening code must
// never refer to this file: a scan of a test sheet is treated like any other page.

import Foundation
import UIKit

enum TestSheets {

    // MARK: Paper

    enum Paper: String, CaseIterable, Identifiable {
        case letter = "Letter"
        case a4 = "A4"

        var id: String { rawValue }

        /// Page size in points, for choosing the printer's paper.
        var pageSize: CGSize {
            switch self {
            case .letter: return CGSize(width: 612, height: 792)
            case .a4: return CGSize(width: 595.3, height: 841.9)
            }
        }

        var resourceName: String { "FlatScanTestSheets-\(rawValue)" }

        /// The four-page PDF in the app bundle.
        var pdfURL: URL? {
            Bundle.main.url(forResource: resourceName, withExtension: "pdf")
        }

        /// Letter where people measure in inches, A4 elsewhere.
        static var usual: Paper {
            Locale.current.measurementSystem == .us ? .letter : .a4
        }
    }

    // MARK: What the tester typed (UserDefaults)

    enum Key {
        /// Bool. The tester agreed that scans leave the phone for the developer's
        /// test storage. False until they switch it on.
        static let shareScans = "testSheets.shareScans"
        /// String, optional: name or initials, added to the notes.
        static let tester = "testSheets.tester"
        /// String: "Letter" or "A4", the paper the sheets were printed on.
        static let paper = "testSheets.paper"
        /// Strings: what the ruler read on the printed 150 mm and 200 mm bars.
        static let barAcross = "testSheets.bar150"
        static let barDown = "testSheets.bar200"
        /// [String]: labels of test scans already made, kept after captures are deleted.
        static let done = "testSheets.done"
    }

    /// True once the tester has agreed to share scans. The uploader should ask this
    /// before sending anything with the key built into the app.
    static var sharingAllowed: Bool {
        UserDefaults.standard.bool(forKey: Key.shareScans)
    }

    // MARK: The list of scans to make

    struct Shape {
        var code: String
        var title: String
        var hint: String
    }

    struct Step: Identifiable, Hashable {
        var sheet: String          // "A" … "D"
        var shapeCode: String
        var title: String
        var hint: String

        /// The capture's label, and so the start of its folder name. Letters,
        /// digits and "_" only.
        var label: String { "sheet\(sheet)_\(shapeCode)" }
        var id: String { label }
    }

    static let sheets = ["A", "B", "C", "D"]

    /// In the order to do them: crumpling ruins a printout, so it comes last.
    private static let shapes: [Shape] = [
        Shape(code: "flat", title: "Flat", hint: "Lying flat on a table."),
        Shape(code: "thirds", title: "Folded in thirds, opened",
              hint: "Fold as for an envelope, open it, and let it rest as it likes."),
        Shape(code: "half", title: "Folded in half, opened",
              hint: "Fold once across the middle, open it, leave the ridge standing."),
        Shape(code: "curled", title: "Rolled or curled",
              hint: "Roll it into a tube for a moment, then let it lie with the edges lifting."),
        Shape(code: "crumpled", title: "Crumpled, opened out",
              hint: "Do this last. Crumple into a loose ball, then open it out by hand."),
    ]

    /// Two more for the sheets with ordinary print on them.
    private static let lightShapes: [Shape] = [
        Shape(code: "dim", title: "In poor light", hint: "Flat, in a dim room or in the evening."),
        Shape(code: "shadow", title: "With a shadow across it",
              hint: "Flat, with your hand's or the phone's shadow over part of the page."),
    ]

    static func steps(for sheet: String) -> [Step] {
        // Flat first; the light scans need a flat sheet too, so they come before folding.
        var list = [shapes[0]]
        if sheet == "B" || sheet == "D" { list += lightShapes }
        list += shapes.dropFirst()
        return list.map { Step(sheet: sheet, shapeCode: $0.code, title: $0.title, hint: $0.hint) }
    }

    static var allSteps: [Step] { sheets.flatMap { steps(for: $0) } }

    static func sheetTitle(_ sheet: String) -> String {
        switch sheet {
        case "A": return "Sheet A (page 1, squares)"
        case "B": return "Sheet B (page 2, a letter)"
        case "C": return "Sheet C (page 3, dots)"
        default: return "Sheet D (page 4, small and faint print)"
        }
    }

    // MARK: Notes for a capture

    /// A ruler reading as typed, if it is a plausible number of millimetres.
    static func reading(_ text: String) -> String? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(cleaned), value >= 100, value <= 250 else { return nil }
        return String(format: "%.1f", value)
    }

    /// e.g. "sheet B; thirds; bars 150.2/199.6; paper Letter; by PD".
    /// The flattener never reads notes; they tell the scoring tool what was scanned.
    static func notes(for step: Step) -> String {
        let defaults = UserDefaults.standard
        var parts = ["sheet \(step.sheet)", step.shapeCode]
        let across = reading(defaults.string(forKey: Key.barAcross) ?? "")
        let down = reading(defaults.string(forKey: Key.barDown) ?? "")
        if let across, let down {
            parts.append("bars \(across)/\(down)")
        } else {
            parts.append("bars not measured")
        }
        parts.append("paper \(defaults.string(forKey: Key.paper) ?? Paper.usual.rawValue)")
        let tester = (defaults.string(forKey: Key.tester) ?? "")
            .replacingOccurrences(of: ";", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !tester.isEmpty { parts.append("by \(String(tester.prefix(40)))") }
        return parts.joined(separator: "; ")
    }

    // MARK: Which scans are done

    /// Labels of test scans made so far: those remembered, plus any capture folder
    /// on the phone whose name starts with a step's label. Remembered, because
    /// captures may be deleted once uploaded.
    static func doneLabels() -> Set<String> {
        let defaults = UserDefaults.standard
        var done = Set(defaults.stringArray(forKey: Key.done) ?? [])
        let labels = Set(allSteps.map { $0.label })
        let names = (try? FileManager.default.contentsOfDirectory(atPath: CaptureLibrary.capturesRoot.path)) ?? []
        for name in names {
            // Folder names are "<label>-<source>-<date>".
            guard let label = name.split(separator: "-").first.map(String.init) else { continue }
            if labels.contains(label) { done.insert(label) }
        }
        defaults.set(Array(done).sorted(), forKey: Key.done)
        return done
    }

    static func forgetDone() {
        UserDefaults.standard.removeObject(forKey: Key.done)
    }
}

// MARK: Printing

/// Sends the PDF to the system print dialog. iOS offers no "actual size" switch for
/// a PDF; the most that can be done is to ask for paper of the page's own size, so
/// that nothing needs to be shrunk to fit. The ruler readings catch the rest.
final class TestSheetPrinter: NSObject, UIPrintInteractionControllerDelegate {
    static let shared = TestSheetPrinter()
    private var pageSize = TestSheets.Paper.letter.pageSize

    /// Returns false when the phone cannot print or the PDF is missing.
    @discardableResult
    func print(_ paper: TestSheets.Paper) -> Bool {
        guard UIPrintInteractionController.isPrintingAvailable, let url = paper.pdfURL else { return false }
        pageSize = paper.pageSize
        let info = UIPrintInfo.printInfo()
        info.jobName = "FlatScan test sheets"
        info.outputType = .grayscale
        info.orientation = .portrait
        info.duplex = .none
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.delegate = self
        controller.printingItem = url
        controller.present(animated: true, completionHandler: nil)
        return true
    }

    func printInteractionController(_ printInteractionController: UIPrintInteractionController,
                                    choosePaper paperList: [UIPrintPaper]) -> UIPrintPaper {
        UIPrintPaper.bestPaper(forPageSize: pageSize, withPapersFrom: paperList)
    }
}
