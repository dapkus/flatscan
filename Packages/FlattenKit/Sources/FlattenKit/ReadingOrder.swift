import Foundation

// The order in which a person reads the lines of a page: page by page on a book
// spread, column by column, top to bottom, and a side panel or list after the
// text it sits beside, not interleaved with it line by line.
//
// It works from the lines' boxes and words alone and knows no particular page.
// A gap that runs down between lines (a gutter) splits them into columns, but
// only where the two sides are really side by side: each side has two lines or
// more, they share most of their height, and their rows do not pair up like the
// cells of a table. Rows that pair up (a label and its amount, a form) are kept
// together unless both sides are running text, or one side is running text and
// the other a close-set list. When unsure, lines keep the plain row order:
// top to bottom, each row left to right, as the reader gave them before.
//
// This file stands alone (Foundation only), so the app's command-line text
// reader can be built with it outside the package.

public enum ReadingOrder {
    /// A line of read text and its box, in fractions of the page's width and
    /// height from the top left, y downward.
    public struct Line: Equatable {
        public var text: String
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(text: String, x: Double, y: Double, width: Double, height: Double) {
            self.text = text
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    // Untuned guesses, kept in one place.

    /// A gutter is at least this many characters wide.
    private static let gutterCharacters = 2.0
    /// Two lines share a row when their middles are this close, in heights of
    /// the smaller (and the same rule as the row order the reader used before).
    private static let rowReach = 0.5
    /// Lines on two sides of a gutter pair up as a table row when their
    /// middles are this close, in heights of the smaller (a figure's box has
    /// no descender, so its middle sits a little higher)...
    private static let pairReach = 0.6
    /// ...and their heights differ by no more than this factor (digits and
    /// capitals stand shorter than words with descenders).
    private static let pairHeights = 1.6
    /// Two sides whose rows pair up this often are a table, unless they are
    /// both text.
    private static let tableShare = 0.5
    /// Running text beside other print is its own column when fewer than
    /// this share of its lines have a partner across the gutter.
    private static let loneText = 0.4
    /// The sides of a gutter must share this much of the shorter side's height.
    private static let sharedHeight = 0.5
    /// How deep columns may nest.
    private static let deepest = 6

    /// The lines, each region of the page in turn: a column, a page of a
    /// spread, or a run of rows read straight across. Every index of `lines`
    /// is in exactly one region. Within a region, lines are in rows, top to
    /// bottom, each row left to right. Lines with no usable box come last,
    /// as a region of their own.
    public static func regions(_ lines: [Line]) -> [[Int]] {
        var placed: [Int] = []
        var unplaced: [Int] = []
        for (index, line) in lines.enumerated() {
            if line.width > 0, line.height > 0, line.x.isFinite, line.y.isFinite,
               line.width.isFinite, line.height.isFinite {
                placed.append(index)
            } else {
                unplaced.append(index)
            }
        }
        var out: [[Int]] = []
        if !placed.isEmpty {
            // A page a little askew: rows are taken level with its slant.
            let slope = guessSlope(placed.map { lines[$0] })
            var level = lines
            if slope != 0 {
                for index in placed {
                    level[index].y -= slope * (lines[index].x + lines[index].width / 2)
                }
            }
            let page = Page(lines: level)
            out = page.arrange(placed, depth: 0).filter { !$0.isEmpty }
        }
        if !unplaced.isEmpty { out.append(unplaced) }
        return out
    }

    /// The lines' indices in reading order.
    public static func order(_ lines: [Line]) -> [Int] {
        regions(lines).flatMap { $0 }
    }

    /// Lines gathered into rows, top to bottom, each row left to right. Two
    /// lines share a row when their middles lie within half the height of the
    /// row's first line or of the line, whichever is smaller.
    public static func rows(_ lines: [Line], _ indices: [Int]) -> [[Int]] {
        func middle(_ i: Int) -> Double { lines[i].y + lines[i].height / 2 }
        let sorted = indices.sorted { middle($0) < middle($1) }
        var rows: [[Int]] = []
        var rowMiddle = 0.0
        for index in sorted {
            let m = middle(index)
            // A line under another one (their spans across overlap) is never
            // on its row, however tall a slanted line's box makes it.
            if let last = rows.last, let first = last.first,
               abs(m - rowMiddle) < rowReach * min(lines[first].height, lines[index].height),
               !last.contains(where: { other in
                   let shared = min(lines[other].x + lines[other].width, lines[index].x + lines[index].width)
                       - max(lines[other].x, lines[index].x)
                   return shared > 0.25 * min(lines[other].width, lines[index].width)
               }) {
                rows[rows.count - 1].append(index)
            } else {
                rows.append([index])
                rowMiddle = m
            }
        }
        return rows.map { row in row.sorted { lines[$0].x < lines[$1].x } }
    }

    private struct Page {
        let lines: [Line]
        /// The narrowest gutter, in fractions of the page's width.
        let gutter: Double

        init(lines: [Line]) {
            self.lines = lines
            let widths = lines.filter { $0.text.count >= 4 && $0.width > 0 && $0.width.isFinite }
                .map { $0.width / Double($0.text.count) }
            self.gutter = gutterCharacters * (ReadingOrder.median(widths) ?? 0.01)
        }

        func right(_ i: Int) -> Double { lines[i].x + lines[i].width }
        func bottom(_ i: Int) -> Double { lines[i].y + lines[i].height }
        func middle(_ i: Int) -> Double { lines[i].y + lines[i].height / 2 }

        /// The regions of these lines, in reading order.
        func arrange(_ indices: [Int], depth: Int) -> [[Int]] {
            let rows = ReadingOrder.rows(lines, indices)
            guard depth < deepest, indices.count >= 4, rows.count >= 2 else { return [rows.flatMap { $0 }] }
            var out: [[Int]] = []
            var plain: [Int] = []
            var start = 0
            while start < rows.count {
                // The longest run of rows from here that a gutter runs down.
                var end = start
                var most = gaps(rows[start]).count, mostAt = start
                while end + 1 < rows.count {
                    let count = gaps(rows[start...(end + 1)].flatMap { $0 }).count
                    if count == 0 { break }
                    end += 1
                    if count >= most { most = count; mostAt = end }
                }
                // Rows at the foot that close a gutter and need none of the
                // rest (a footer under two of three columns) are not part of
                // the columns.
                if mostAt < end {
                    let tail = rows[(mostAt + 1)...end].flatMap { $0 }
                    let kept = gaps(rows[start...end].flatMap { $0 })
                    if kept.allSatisfy({ gap in
                        tail.allSatisfy { right($0) <= gap.left } || tail.allSatisfy { lines[$0].x >= gap.right }
                    }) {
                        end = mostAt
                    }
                }
                if end > start || !gaps(rows[start]).isEmpty,
                   var parts = columns(rows[start...end].flatMap { $0 }) {
                    // A paragraph that runs on past the columns, above or
                    // below, keeps its lines together: they leave the columns.
                    var first = start, last = end
                    while last > first, last + 1 < rows.count, runsOn(rows[last], into: rows[last + 1]) { last -= 1 }
                    while first < last, first > 0, runsOn(rows[first - 1], into: rows[first]) { first += 1 }
                    if first > start || last < end, let kept = columns(rows[first...last].flatMap { $0 }) {
                        for row in start..<first { plain.append(contentsOf: rows[row]) }
                        parts = kept
                        end = last
                    }
                    if !plain.isEmpty {
                        out.append(plain)
                        plain = []
                    }
                    for part in parts {
                        out.append(contentsOf: arrange(part, depth: depth + 1))
                    }
                    start = end + 1
                } else {
                    plain.append(contentsOf: rows[start])
                    start += 1
                }
            }
            if !plain.isEmpty { out.append(plain) }
            return out
        }

        /// True when a row of one line is followed by another of one line, in
        /// the same type, on the same left edge, one line pitch down: the
        /// next line of one paragraph.
        func runsOn(_ upper: [Int], into lower: [Int]) -> Bool {
            guard upper.count == 1, lower.count == 1 else { return false }
            let a = upper[0], b = lower[0]
            let small = min(lines[a].height, lines[b].height)
            let large = max(lines[a].height, lines[b].height)
            let step = middle(b) - middle(a)
            return large <= 1.3 * small && step > 0 && step <= 1.9 * large
                && abs(lines[a].x - lines[b].x) <= gutter
        }

        /// Gaps across the lines no line reaches into, at least a gutter wide,
        /// between the leftmost and rightmost print.
        func gaps(_ indices: [Int]) -> [(left: Double, right: Double)] {
            let spans = indices.map { (lines[$0].x, right($0)) }.sorted { $0.0 < $1.0 }
            var found: [(left: Double, right: Double)] = []
            guard var reach = spans.first?.1 else { return found }
            for span in spans.dropFirst() {
                if span.0 - reach >= gutter { found.append((reach, span.0)) }
                reach = max(reach, span.1)
            }
            return found
        }

        /// The lines cut into columns at the gutters where the two sides are
        /// side by side. Nil when no gutter qualifies.
        func columns(_ indices: [Int]) -> [[Int]]? {
            let found = gaps(indices)
            guard !found.isEmpty else { return nil }
            var parts = [[Int]](repeating: [], count: found.count + 1)
            for index in indices {
                let column = found.filter { lines[index].x >= $0.right }.count
                parts[column].append(index)
            }
            var merged: [[Int]] = [parts[0]]
            for part in parts.dropFirst() {
                if sideBySide(merged[merged.count - 1], part) {
                    merged.append(part)
                } else {
                    merged[merged.count - 1].append(contentsOf: part)
                }
            }
            return merged.count > 1 ? merged : nil
        }

        func sideBySide(_ a: [Int], _ b: [Int]) -> Bool {
            guard a.count >= 2, b.count >= 2 else { return false }
            let aTop = a.map { lines[$0].y }.min()!, aBottom = a.map { bottom($0) }.max()!
            let bTop = b.map { lines[$0].y }.min()!, bBottom = b.map { bottom($0) }.max()!
            let shared = min(aBottom, bBottom) - max(aTop, bTop)
            guard shared >= sharedHeight * min(aBottom - aTop, bBottom - bTop) else { return false }

            // How often a line of the shorter side has a partner on its row.
            let (few, many) = a.count <= b.count ? (a, b) : (b, a)
            func pairedShare(_ these: [Int], _ others: [Int]) -> Double {
                let paired = these.filter { i in
                    others.contains { j in
                        let small = min(lines[i].height, lines[j].height)
                        let large = max(lines[i].height, lines[j].height)
                        return abs(middle(i) - middle(j)) <= pairReach * small && large <= pairHeights * small
                    }
                }.count
                return Double(paired) / Double(these.count)
            }
            if pairedShare(few, many) < tableShare { return true }
            let textA = running(a), textB = running(b)
            if textA && textB { return true }
            if textA && list(b) { return true }
            if textB && list(a) { return true }
            // Running text beside scattered words and figures (a chart's
            // labels and ticks): most lines of the text have nothing on
            // their row. A table's rows nearly all do, on both sides.
            if textA && pairedShare(a, b) < loneText { return true }
            if textB && pairedShare(b, a) < loneText { return true }
            return false
        }

        /// Running text: most lines hold several words and are mostly letters.
        func running(_ part: [Int]) -> Bool {
            guard part.count >= 3 else { return false }
            let texty = part.filter { i in
                let text = lines[i].text
                let words = text.split(separator: " ").count
                let letters = text.filter { $0.isLetter }.count
                return words >= 3 && text.count >= 15 && 2 * letters >= text.count
            }.count
            return Double(texty) >= 0.6 * Double(part.count)
        }

        /// A list set close, line under line, in words rather than figures:
        /// ingredients, a side panel's points.
        func list(_ part: [Int]) -> Bool {
            guard part.count >= 4 else { return false }
            let worded = part.filter { lines[$0].text.filter { $0.isLetter }.count >= 3 }.count
            guard Double(worded) >= 0.7 * Double(part.count) else { return false }
            let sorted = part.sorted { middle($0) < middle($1) }
            let steps = zip(sorted, sorted.dropFirst()).map { middle($1) - middle($0) }
            guard let step = ReadingOrder.median(steps),
                  let height = ReadingOrder.median(part.map { lines[$0].height }) else { return false }
            return step <= 2.0 * height
        }
    }

    /// How far rows fall per page width across, when the page lies a little
    /// askew: the slant that brings the most lines level with a neighbour
    /// beside them. Zero unless a slant is clearly better than none. (The
    /// same rule as TextLayout's, in this unit.)
    static func guessSlope(_ lines: [Line]) -> Double {
        guard lines.count >= 6, let body = median(lines.map { $0.height }) else { return 0 }
        func score(_ slope: Double) -> Int {
            let placed = lines.map { (y: $0.y + $0.height / 2 - slope * ($0.x + $0.width / 2), left: $0.x, right: $0.x + $0.width) }
                .sorted { $0.y < $1.y }
            var level = 0
            for index in 1..<placed.count {
                let a = placed[index - 1], b = placed[index]
                if b.y - a.y < 0.2 * body, a.right <= b.left || b.right <= a.left { level += 1 }
            }
            return level
        }
        let flat = score(0)
        var best = flat
        var at: [Double] = [0]
        for step in -20...20 {
            let slope = Double(step) * 0.0025
            let got = score(slope)
            if got > best {
                best = got
                at = [slope]
            } else if got == best {
                at.append(slope)
            }
        }
        guard best >= flat + 3, Double(best) >= 1.25 * Double(flat) else { return 0 }
        return at.reduce(0, +) / Double(at.count)
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let half = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[half] : (sorted[half - 1] + sorted[half]) / 2
    }
}
