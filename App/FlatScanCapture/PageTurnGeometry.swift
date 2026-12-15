// Pure pieces for turning a page and naming a document: where a box lands
// when its picture is turned, which way the print on a page runs, and which
// line of a page is its title. Foundation only, so it can be run off the phone.

import Foundation

enum PageTurnGeometry {
    /// Quarter turns clockwise, as 0, 1, 2 or 3.
    static func quarter(_ turns: Int) -> Int {
        ((turns % 4) + 4) % 4
    }

    /// Where a box of a picture lies once the picture is turned `turns`
    /// quarter turns clockwise. Both boxes are fractions measured from the
    /// top left. At one turn the old top left lands top right.
    static func turned(_ box: TextBox, quarterTurnsClockwise turns: Int) -> TextBox {
        switch quarter(turns) {
        case 1:
            // Old (x, y) lands at (1 − y, x).
            return TextBox(x: 1 - box.y - box.height, y: box.x, width: box.height, height: box.width)
        case 2:
            return TextBox(x: 1 - box.x - box.width, y: 1 - box.y - box.height,
                           width: box.width, height: box.height)
        case 3:
            // Old (x, y) lands at (y, 1 − x).
            return TextBox(x: box.y, y: 1 - box.x - box.width, width: box.height, height: box.width)
        default:
            return box
        }
    }

    /// Where a point lands, the same way: x then y, in fractions.
    static func turned(x: Double, y: Double, quarterTurnsClockwise turns: Int) -> (x: Double, y: Double) {
        switch quarter(turns) {
        case 1: return (1 - y, x)
        case 2: return (1 - x, 1 - y)
        case 3: return (y, 1 - x)
        default: return (x, y)
        }
    }

    /// A line's four corners (x then y of each), turned with the picture.
    /// They keep their order: the first is still where the print begins.
    static func turned(corners: [Double]?, quarterTurnsClockwise turns: Int) -> [Double]? {
        guard let corners, corners.count == 8 else { return corners }
        var out: [Double] = []
        for index in 0..<4 {
            let p = turned(x: corners[2 * index], y: corners[2 * index + 1], quarterTurnsClockwise: turns)
            out.append(p.x)
            out.append(p.y)
        }
        return out
    }

    static func turned(_ line: TextLine, quarterTurnsClockwise turns: Int) -> TextLine {
        var out = line
        out.box = turned(line.box, quarterTurnsClockwise: turns)
        out.corners = turned(corners: line.corners, quarterTurnsClockwise: turns)
        return out
    }

    /// Which way one line of print runs, from its first letter to its last,
    /// in a picture whose y grows downward.
    enum Run {
        case right, left, down, up
    }

    static func run(dx: Double, dy: Double) -> Run {
        if abs(dx) >= abs(dy) { return dx >= 0 ? .right : .left }
        return dy >= 0 ? .down : .up
    }

    /// The quarter turns clockwise still owed to a picture, from the way its
    /// print was found to run. `words` counts words by run. Zero unless one
    /// wrong way holds a clear majority of enough words: a page with a line
    /// or two up its side stays as it is.
    ///
    /// Print running down the page wants a turn counter-clockwise (three
    /// clockwise): its first letter, at the top, goes to the left.
    static func turnsOwed(words: [Run: Int], enough: Int = 6, share: Double = 0.6) -> Int {
        let total = words.values.reduce(0, +)
        guard total >= enough else { return 0 }
        let ordered: [(Run, Int)] = [(.left, 2), (.down, 3), (.up, 1)]
        for (run, turns) in ordered {
            if Double(words[run] ?? 0) >= share * Double(total) { return turns }
        }
        return 0
    }
}

enum PageTitle {
    /// A line fit to name a document, or nil. `lines` are in reading order,
    /// boxes in fractions of the upright page from its top left.
    ///
    /// The first line in the top two fifths that is not small print and
    /// holds a real word; failing that, the first such line above the
    /// bottom 15%, where footers and print instructions sit.
    static func pick(from lines: [TextLine]) -> String? {
        let heights = lines.map { $0.box.height }.filter { $0 > 0 }.sorted()
        let median = heights.isEmpty ? 0 : heights[heights.count / 2]
        var fallback: String?
        for line in lines where line.confidence >= 0.5 {
            let middle = line.box.y + line.box.height / 2
            if middle > 0.85 { continue }
            // Small print: well under the page's usual line.
            if median > 0, line.box.height < 0.6 * median { continue }
            guard let name = clean(line.text) else { continue }
            if middle <= 0.4 { return name }
            if fallback == nil { fallback = name }
        }
        return fallback
    }

    /// The line as a file-safe name of at most 60 characters, or nil when it
    /// holds no real word.
    static func clean(_ text: String) -> String? {
        // One physical line: a reading can join two.
        let first = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).first.map(String.init) ?? ""
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|\t")
        let cleaned = first.components(separatedBy: banned).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        // A real word: three letters together.
        var run = 0
        var longest = 0
        var letters = 0
        for scalar in cleaned.unicodeScalars {
            if CharacterSet.letters.contains(scalar) {
                run += 1
                letters += 1
                longest = max(longest, run)
            } else {
                run = 0
            }
        }
        guard longest >= 3, letters >= 4 else { return nil }
        return String(cleaned.prefix(60)).trimmingCharacters(in: .whitespaces)
    }
}

enum TextTidy {
    private static func isLatin(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x250 || (0x1E00...0x1EFF).contains(scalar.value)
    }

    /// The lines without stray marks read as letters of another script.
    ///
    /// Only when the page is overwhelmingly Latin (at least 30 letters, 95%
    /// of them Latin) is anything dropped, and then only a line of one or two
    /// characters that holds a letter or digit of another script: a printed
    /// square read as "山" or "٣". Longer lines, and any page with real print
    /// in another script, are left alone.
    static func withoutStrayScripts(_ lines: [TextLine]) -> [TextLine] {
        var latin = 0
        var other = 0
        for line in lines {
            for scalar in line.text.unicodeScalars where CharacterSet.letters.contains(scalar) {
                if isLatin(scalar) { latin += 1 } else { other += 1 }
            }
        }
        guard latin >= 30, Double(latin) >= 0.95 * Double(latin + other) else { return lines }
        return lines.filter { line in
            let marks = line.text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
            if marks.count > 2 { return true }
            return !marks.contains { CharacterSet.alphanumerics.contains($0) && !isLatin($0) }
        }
    }
}
