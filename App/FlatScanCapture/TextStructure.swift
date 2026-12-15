// The shape of a page's text: headings, paragraphs, lists and tables, worked
// out from where the read lines sit. It is made from the lines each time and
// not stored, so captures read before it existed have it too.

import Foundation
import FlattenKit

extension TextReading {
    /// The page's blocks in reading order.
    /// Columns and the pages of a spread are read one after another; a word
    /// broken at a line's end is closed up, its hyphen dropped when the
    /// phone's word list knows the whole word.
    var layout: TextLayout.Document {
        TextLayout.read(lines.map { line in
            let box = Self.levelBox(line)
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
