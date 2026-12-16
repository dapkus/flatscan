import Foundation

// A second way to get a page's structure: from a document reader that returns
// its own paragraphs, lists and tables (Apple Vision's RecognizeDocumentsRequest,
// iOS 26), instead of working them out from line boxes (`TextLayout`).
//
// The app copies what the reader gave into the plain structs here; this file
// turns them into the same blocks `TextLayout` makes, so both readers write
// text the same way and are scored the same way. It knows no particular page.
//
// The text is what the reader read. Every line it gave comes out exactly once:
// a line that the reader lists twice (in the page's text and again in a table
// or a paragraph) is one line. Nothing is added except a list item's mark,
// when the reader gave the mark apart from the item's line. Joining the lines
// of a paragraph closes a word broken by a hyphen the way `TextLayout` does.
//
// This file stands alone with TextLayout.swift and ReadingOrder.swift
// (Foundation only), so the app's command-line text reader can be built with
// them outside the package.

public enum DocumentReading {
    /// A box in fractions of the page's width and height from the top left,
    /// y downward.
    public struct Box: Equatable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    /// One line as the reader gave it.
    public struct Line: Equatable {
        public var text: String
        public var box: Box?
        /// 0 to 1, where known.
        public var confidence: Double?
        /// The reader's own name for the line, where it has one. Two lines
        /// with the same id are the same line.
        public var id: String?

        public init(text: String, box: Box? = nil, confidence: Double? = nil, id: String? = nil) {
            self.text = text
            self.box = box
            self.confidence = confidence
            self.id = id
        }
    }

    public struct Cell: Equatable {
        /// Rows and columns the cell spans, counted from 0.
        public var rows: ClosedRange<Int>
        public var columns: ClosedRange<Int>
        public var lines: [Line]

        public init(rows: ClosedRange<Int>, columns: ClosedRange<Int>, lines: [Line]) {
            self.rows = rows
            self.columns = columns
            self.lines = lines
        }
    }

    public struct Table: Equatable {
        /// The rows top to bottom, each row's cells as the reader gave them.
        public var rows: [[Cell]]

        public init(rows: [[Cell]]) {
            self.rows = rows
        }
    }

    public struct ListItem: Equatable {
        /// The item's mark as the reader read it: "•", "-", "1.", "a)".
        public var marker: String
        /// True for numbers and letters, false for bullets and dashes; nil
        /// when the reader did not say.
        public var ordered: Bool?
        public var lines: [Line]

        public init(marker: String, ordered: Bool? = nil, lines: [Line]) {
            self.marker = marker
            self.ordered = ordered
            self.lines = lines
        }
    }

    public struct List: Equatable {
        public var items: [ListItem]

        public init(items: [ListItem]) {
            self.items = items
        }
    }

    /// One page as the reader gave it.
    public struct Page: Equatable {
        /// All the page's lines in the reader's own order.
        public var lines: [Line]
        public var title: [Line]?
        public var paragraphs: [[Line]]
        public var lists: [List]
        public var tables: [Table]
        /// Groups of scattered lines in no paragraph, list or table (a
        /// chart's labels), each a figure block of its own.
        public var figures: [[Line]]
        /// Where each figure goes; missing ones go by `FigurePlace.own`.
        public var figurePlaces: [FigurePlace] = []

        public init(lines: [Line], title: [Line]? = nil, paragraphs: [[Line]] = [],
                    lists: [List] = [], tables: [Table] = [], figures: [[Line]] = []) {
            self.lines = lines
            self.title = title
            self.paragraphs = paragraphs
            self.lists = lists
            self.tables = tables
            self.figures = figures
        }
    }

    /// Where a figure block goes in the page's order.
    public enum FigurePlace: Equatable {
        /// Where the reader's order reaches one of its lines; if none is in
        /// that order, by height.
        case own
        /// Right after the part that holds this line.
        case after(Line)
        /// After everything else on the page.
        case end
    }

    /// A line of the result, in reading order.
    public struct PlacedLine: Equatable {
        public var text: String
        public var box: Box?
        public var confidence: Double?
        /// Index of the block in `Result.document` the line belongs to.
        public var block: Int
    }

    public struct Result: Equatable {
        /// The blocks, as `TextLayout.read` makes them.
        public var document: TextLayout.Document
        /// Every line once, in reading order: a table row by row, each row's
        /// cells left to right; a list item with its mark.
        public var lines: [PlacedLine]
    }

    // Untuned guesses, kept in one place.

    /// Two boxes hold the same line when they share this much of the smaller.
    private static let sameLineShare = 0.5
    /// A line whose words hold another's (a list item's line read with its
    /// mark, and without) is the same line when the boxes share this much.
    private static let heldLineShare = 0.6
    /// The longest mark a list item's line may carry before its words.
    private static let markMost = 4

    // MARK: Reading

    /// The pages' blocks and lines in reading order. `isWord`, as for
    /// `TextLayout.read`, decides whether a hyphen at a line's end is dropped
    /// when two lines of a paragraph are joined.
    public static func layout(_ pages: [Page], isWord: ((String) -> Bool)? = nil) -> Result {
        var blocks: [TextLayout.Block] = []
        var lines: [PlacedLine] = []
        for page in pages {
            layout(page, isWord: isWord, blocks: &blocks, lines: &lines)
        }
        return Result(document: TextLayout.Document(blocks: blocks), lines: lines)
    }

    /// One line in the page's pool: each line the reader gave, once.
    private struct Entry {
        var line: Line
        /// Place in the reader's list of the page's lines, if it is there.
        var order: Int?
        /// The part the line belongs to; -1 for a line that is another
        /// part's lines read once more.
        var unit: Int?
    }

    private enum UnitKind {
        case table(Table)
        case list(ListItem, first: Bool)
        case title
        case paragraph
        case figure
        case line
    }

    /// A part of the page that becomes one block (a table, a list item, the
    /// title, a paragraph, a lone line).
    private struct Unit {
        var kind: UnitKind
        /// Its lines in the pool, in its own order. For a table, by cell.
        var entries: [Int] = []
        /// For a table: the pool lines of each cell, row by row.
        var cells: [[(columns: ClosedRange<Int>, entries: [Int])]] = []
    }

    static func words(_ text: String) -> String {
        text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).joined(separator: " ")
    }

    static func share(_ a: Box, _ b: Box) -> Double {
        let w = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
        let h = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
        guard w > 0, h > 0 else { return 0 }
        let smaller = min(a.width * a.height, b.width * b.height)
        return smaller > 0 ? w * h / smaller : 0
    }

    /// True when `a` and `b` are the same line read twice: the same id; or
    /// the same words in the same place; or the same place and one is the
    /// other with a short mark before it (a list item's line read with its
    /// mark, and without).
    static func same(_ a: Line, _ b: Line) -> Bool {
        if let x = a.id, let y = b.id, x == y { return true }
        let ta = words(a.text), tb = words(b.text)
        guard !ta.isEmpty, !tb.isEmpty else { return false }
        guard let boxA = a.box, let boxB = b.box else { return ta == tb }
        let overlap = share(boxA, boxB)
        if ta == tb { return overlap >= sameLineShare }
        let (long, short) = ta.count > tb.count ? (ta, tb) : (tb, ta)
        guard overlap >= heldLineShare, long.hasSuffix(" " + short) else { return false }
        let mark = long.dropLast(short.count + 1)
        return mark.count <= markMost && !mark.contains(" ")
    }

    /// Non-space characters, in order.
    private static func letters(_ text: String) -> String {
        String(text.filter { !$0.isWhitespace })
    }

    private static func layout(_ page: Page, isWord: ((String) -> Bool)?,
                               blocks: inout [TextLayout.Block], lines: inout [PlacedLine]) {
        var pool: [Entry] = page.lines.enumerated().compactMap { index, line in
            words(line.text).isEmpty ? nil : Entry(line: line, order: index, unit: nil)
        }
        var units: [Unit] = []

        // The pool line that `line` is, claimed for `unit`. Nil when the
        // line is empty, or is a pool line some part has already (the same
        // line listed twice). A line not in the pool joins it.
        func claim(_ line: Line, for unit: Int) -> Int? {
            guard !words(line.text).isEmpty else { return nil }
            var repeated = false
            for index in pool.indices where same(pool[index].line, line) {
                guard pool[index].unit == nil else {
                    repeated = true
                    continue
                }
                pool[index].unit = unit
                // The fuller reading of the two: a mark kept, not lost.
                if words(line.text).count > words(pool[index].line.text).count {
                    pool[index].line.text = line.text
                }
                if pool[index].line.box == nil { pool[index].line.box = line.box }
                if pool[index].line.confidence == nil { pool[index].line.confidence = line.confidence }
                return index
            }
            if repeated { return nil }
            pool.append(Entry(line: line, order: nil, unit: unit))
            return pool.count - 1
        }

        // Tables first, then lists, the title and paragraphs: a line in a
        // table that is also listed in a paragraph is the table's.
        for table in page.tables {
            let unit = units.count
            units.append(Unit(kind: .table(table)))
            for row in table.rows {
                var cells: [(columns: ClosedRange<Int>, entries: [Int])] = []
                for cell in row {
                    let entries = cell.lines.compactMap { claim($0, for: unit) }
                    units[unit].entries += entries
                    cells.append((cell.columns, entries))
                }
                units[unit].cells.append(cells)
            }
        }
        for list in page.lists {
            for (number, item) in list.items.enumerated() {
                let unit = units.count
                units.append(Unit(kind: .list(item, first: number == 0)))
                units[unit].entries = item.lines.compactMap { claim($0, for: unit) }
            }
        }
        if let title = page.title {
            let unit = units.count
            units.append(Unit(kind: .title))
            units[unit].entries = title.compactMap { claim($0, for: unit) }
        }
        for paragraph in page.paragraphs {
            let unit = units.count
            units.append(Unit(kind: .paragraph))
            units[unit].entries = paragraph.compactMap { claim($0, for: unit) }
        }
        // A line of the page's text that no part claimed, but whose print
        // the lines of one part cover word for word (a table row the page's
        // text gives as one line, its cells as several), is those lines read
        // once more: it is not kept twice, and the part takes its place in
        // the reader's order.
        for index in pool.indices where pool[index].unit == nil {
            guard let box = pool[index].line.box, let order = pool[index].order else { continue }
            let inside = pool.indices.filter { other in
                other != index && (pool[other].unit ?? -1) >= 0
                    && pool[other].line.box.map { share(box, $0) >= heldLineShare } == true
            }
            guard let unit = inside.first.flatMap({ pool[$0].unit }),
                  inside.allSatisfy({ pool[$0].unit == unit }) else { continue }
            let pieces = inside.sorted { (pool[$0].line.box?.x ?? 0) < (pool[$1].line.box?.x ?? 0) }
            guard letters(pieces.map { pool[$0].line.text }.joined()) == letters(pool[index].line.text) else { continue }
            pool[index].unit = -1
            for piece in pieces {
                pool[piece].order = min(pool[piece].order ?? order, order)
            }
        }
        var figureUnits: [(unit: Int, place: FigurePlace)] = []
        for (number, figure) in page.figures.enumerated() {
            let unit = units.count
            figureUnits.append((unit, number < page.figurePlaces.count ? page.figurePlaces[number] : .own))
            units.append(Unit(kind: .figure))
            units[unit].entries = figure.compactMap { claim($0, for: unit) }
        }
        // Lines no part claimed stand alone.
        for index in pool.indices where pool[index].unit == nil {
            pool[index].unit = units.count
            units.append(Unit(kind: .line, entries: [index]))
        }

        // Each part where the reader's order first reaches one of its lines.
        // A part none of whose lines is in that order goes in by height:
        // before the first placed part that starts lower on the page.
        func top(_ unit: Unit) -> Double? {
            unit.entries.compactMap { pool[$0].line.box?.y }.min()
        }
        let live = units.indices.filter { !units[$0].entries.isEmpty }
        var placed = live.filter { u in units[u].entries.contains { pool[$0].order != nil } }
            .sorted { a, b in
                let oa = units[a].entries.compactMap { pool[$0].order }.min() ?? 0
                let ob = units[b].entries.compactMap { pool[$0].order }.min() ?? 0
                return oa != ob ? oa < ob : a < b
            }
        for u in live where !units[u].entries.contains(where: { pool[$0].order != nil }) {
            guard let y = top(units[u]),
                  let at = placed.firstIndex(where: { (top(units[$0]) ?? -1) > y }) else {
                placed.append(u)
                continue
            }
            placed.insert(u, at: at)
        }
        // Figures with a place of their own: after a part, or at the end.
        for (unit, place) in figureUnits where place != .own && placed.contains(unit) {
            placed.removeAll { $0 == unit }
            switch place {
            case .after(let line):
                let owner = pool.firstIndex { ($0.unit ?? -1) >= 0 && same($0.line, line) }.flatMap { pool[$0].unit }
                if let owner, let at = placed.firstIndex(of: owner) {
                    // After the owner and any figures already put after it.
                    var next = at + 1
                    while next < placed.count, figureUnits.contains(where: { $0.unit == placed[next] && $0.place == place }) {
                        next += 1
                    }
                    placed.insert(unit, at: next)
                } else {
                    placed.append(unit)
                }
            default:
                placed.append(unit)
            }
        }

        var previousLone = false
        for u in placed {
            let unit = units[u]
            let index = blocks.count
            func place(_ entry: Int, _ text: String? = nil) {
                let line = pool[entry].line
                lines.append(PlacedLine(text: text ?? line.text, box: line.box,
                                        confidence: line.confidence, block: index))
            }
            func joined(_ entries: [Int]) -> String {
                var text = ""
                for entry in entries {
                    let line = words(pool[entry].line.text)
                    text = text.isEmpty ? line : TextLayout.joined(text, line, isWord: isWord)
                }
                return text
            }
            switch unit.kind {
            case .table:
                let width = (unit.cells.flatMap { $0.map { max(0, $0.columns.upperBound) } }.max() ?? 0) + 1
                var rows: [[String]] = []
                for row in unit.cells {
                    var cells = [String](repeating: "", count: width)
                    var any = false
                    for cell in row.sorted(by: { $0.columns.lowerBound < $1.columns.lowerBound })
                    where !cell.entries.isEmpty {
                        let column = min(width - 1, max(0, cell.columns.lowerBound))
                        let text = joined(cell.entries)
                        cells[column] = cells[column].isEmpty ? text : cells[column] + " " + text
                        cell.entries.forEach { place($0) }
                        any = true
                    }
                    if any { rows.append(cells) }
                }
                let header = rows.count > 1 && !rows[0].joined().contains(where: { $0.isNumber })
                let table = TextLayout.Table(rows: rows,
                                             alignments: [TextLayout.Alignment](repeating: .left, count: width),
                                             hasHeader: header)
                blocks.append(TextLayout.Block(kind: .table(table),
                                               text: rows.map { $0.joined(separator: "\t") }.joined(separator: "\n"),
                                               spaceAbove: true))
            case .list(let item, let first):
                let text = joined(unit.entries)
                let mark = words(item.marker)
                guard !mark.isEmpty else {
                    unit.entries.forEach { place($0) }
                    blocks.append(TextLayout.Block(kind: .paragraph, text: text, spaceAbove: true))
                    break
                }
                var rest = text
                var markRead = false
                if text == mark {
                    rest = ""
                    markRead = true
                } else if text.hasPrefix(mark + " ") {
                    rest = String(text.dropFirst(mark.count + 1))
                    markRead = true
                }
                for (k, entry) in unit.entries.enumerated() {
                    // The mark goes with the item's first line, as on the page.
                    place(entry, k == 0 && !markRead ? mark + " " + pool[entry].line.text : nil)
                }
                if rest.isEmpty {
                    blocks.append(TextLayout.Block(kind: .line, text: mark, spaceAbove: true))
                } else {
                    let ordered = item.ordered ?? mark.contains(where: { $0.isLetter || $0.isNumber })
                    blocks.append(TextLayout.Block(kind: .listItem(marker: mark, ordered: ordered),
                                                   text: rest, spaceAbove: first))
                }
            case .title:
                unit.entries.forEach { place($0) }
                blocks.append(TextLayout.Block(kind: .heading(level: 1), text: joined(unit.entries), spaceAbove: true))
            case .paragraph:
                unit.entries.forEach { place($0) }
                blocks.append(TextLayout.Block(kind: .paragraph, text: joined(unit.entries), spaceAbove: true))
            case .figure:
                // Row by row, top to bottom, each row's labels left to right,
                // three spaces apart, as `TextLayout` writes a figure.
                var rows: [[Int]] = []
                let sorted = unit.entries.sorted {
                    let a = pool[$0].line.box, b = pool[$1].line.box
                    return (a.map { $0.y + $0.height / 2 } ?? 0) < (b.map { $0.y + $0.height / 2 } ?? 0)
                }
                for entry in sorted {
                    if let last = rows.last?.last, let a = pool[last].line.box, let b = pool[entry].line.box,
                       abs((a.y + a.height / 2) - (b.y + b.height / 2)) < 0.5 * min(a.height, b.height) {
                        rows[rows.count - 1].append(entry)
                    } else {
                        rows.append([entry])
                    }
                }
                rows = rows.map { $0.sorted { (pool[$0].line.box?.x ?? 0) < (pool[$1].line.box?.x ?? 0) } }
                rows.joined().forEach { place($0) }
                blocks.append(TextLayout.Block(
                    kind: .figure,
                    text: rows.map { $0.map { words(pool[$0].line.text) }.joined(separator: "   ") }.joined(separator: "\n"),
                    spaceAbove: true))
            case .line:
                unit.entries.forEach { place($0) }
                blocks.append(TextLayout.Block(kind: .line, text: joined(unit.entries), spaceAbove: !previousLone))
            }
            if case .line = unit.kind { previousLone = true } else { previousLone = false }
        }
    }
}
