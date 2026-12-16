// The shape of a page's text: headings, paragraphs, lists and tables, worked
// out from where the read lines sit. It is made from the lines each time and
// not stored, so captures read before it existed have it too; only a reading
// by Apple's document reader (a developer trial) keeps that reader's blocks.

import Foundation
// The command-line reader (tools/app_reader) is built with FlattenKit's text
// files beside this one instead.
#if canImport(FlattenKit)
import FlattenKit
#endif

extension TextReading {
    /// The page's blocks in reading order.
    /// Columns and the pages of a spread are read one after another; a word
    /// broken at a line's end is closed up, its hyphen dropped when the
    /// phone's word list knows the whole word.
    /// A reading by Apple's document reader keeps that reader's blocks.
    var layout: TextLayout.Document {
        if let blocks {
            return TextLayout.Document(blocks: blocks.map { $0.block })
        }
        return Self.layout(of: lines)
    }

    /// Our own reader's blocks, from its lines' boxes.
    static func layout(of lines: [TextLine]) -> TextLayout.Document {
        TextLayout.read(lines.map { line in
            let box = levelBox(line)
            return TextLayout.Piece(text: line.text, x: box.x, y: box.y, width: box.width,
                                    height: box.height, confidence: line.confidence)
        }, isWord: TextReader.wordTest())
    }

    /// The text with its shape kept, as plain text: paragraphs joined, a
    /// blank line where the page had space, tables in columns that line up
    /// in fixed-width type.
    var structuredText: String {
        layout.plainText
    }

    /// The same as Markdown, with tables as Markdown tables.
    var markdown: String {
        layout.markdown
    }

    /// The line's box as if the line were level. A slanted line's box is
    /// taller than its print; its corners give the print's own height.
    private static func levelBox(_ line: TextLine) -> TextBox {
        guard let corners = line.corners, corners.count == 8,
              !corners.contains(where: { !$0.isFinite }) else { return line.box }
        // x then y of the top left, top right, bottom right, bottom left.
        let xs = [corners[0], corners[2], corners[4], corners[6]]
        let ys = [corners[1], corners[3], corners[5], corners[7]]
        let height = ((ys[3] - ys[0]) + (ys[2] - ys[1])) / 2
        let left = xs.min() ?? line.box.x
        let right = xs.max() ?? line.box.x + line.box.width
        guard height > 0, right > left, height <= line.box.height * 1.05 else { return line.box }
        let middle = (ys[0] + ys[1] + ys[2] + ys[3]) / 4
        return TextBox(x: left, y: middle - height / 2, width: right - left, height: height)
    }
}

/// A block of `TextLayout` as `ocr.json` keeps it, for a reading by Apple's
/// document reader (whose blocks cannot be worked out again from the lines).
struct StoredBlock: Codable {
    /// "heading", "paragraph", "listItem", "table", "figure" or "line".
    var kind: String
    var text: String
    var spaceAbove: Bool
    var level: Int?
    var marker: String?
    var ordered: Bool?
    var rows: [[String]]?
    /// "left", "right" or "center", one for each column.
    var alignments: [String]?
    var hasHeader: Bool?

    init(_ block: TextLayout.Block) {
        text = block.text
        spaceAbove = block.spaceAbove
        switch block.kind {
        case .heading(let level):
            kind = "heading"
            self.level = level
        case .paragraph: kind = "paragraph"
        case .listItem(let marker, let ordered):
            kind = "listItem"
            self.marker = marker
            self.ordered = ordered
        case .table(let table):
            kind = "table"
            rows = table.rows
            alignments = table.alignments.map { $0.rawValue }
            hasHeader = table.hasHeader
        case .figure: kind = "figure"
        case .line: kind = "line"
        }
    }

    var block: TextLayout.Block {
        let made: TextLayout.Kind
        switch kind {
        case "heading": made = .heading(level: level ?? 1)
        case "paragraph": made = .paragraph
        case "listItem": made = .listItem(marker: marker ?? "•", ordered: ordered ?? false)
        case "table":
            let rows = rows ?? []
            let width = rows.map { $0.count }.max() ?? 0
            let read = (alignments ?? []).compactMap { TextLayout.Alignment(rawValue: $0) }
            made = .table(TextLayout.Table(
                rows: rows,
                alignments: read.count == width ? read : [TextLayout.Alignment](repeating: .left, count: width),
                hasHeader: hasHeader ?? false))
        case "figure": made = .figure
        default: made = .line
        }
        return TextLayout.Block(kind: made, text: text, spaceAbove: spaceAbove)
    }
}

/// The developer's trial of both readers on one page (`TextReaderChoice`).
struct ReaderTrial: Codable {
    /// The setting: "apple" or "auto".
    var choice: String
    /// The reading kept: "apple" or "ours".
    var kept: String
    /// How far the two readings' characters agreed (`ReaderChoice`); nil
    /// when Apple's reader did not run.
    var agreement: Double?
    var appleSeconds: Double?
    /// Words only one reader read.
    var appleOnly: [String]
    var oursOnly: [String]
    /// Of `appleOnly`, lone figures of one or two digits.
    var appleOnlyFigures: [String]
    /// Hybrid only (`HybridReading.Counts`): Apple's lines kept, Apple's
    /// lines given our text, ours added to Apple's parts, ours in no part,
    /// ours not used, figure blocks.
    var hybrid: [Int]? = nil
}
