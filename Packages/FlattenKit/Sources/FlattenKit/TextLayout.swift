import Foundation

// The shape of a page of read text: which lines are a heading, which run on as
// one paragraph, which are a list, and which are the rows and cells of a table.
// It is worked out from where the pieces of text sit on the page and how tall
// they are, and from nothing else; it knows no particular document. When it is
// unsure it leaves a line as a plain line. It never drops a piece, and never
// changes the order of pieces on a row.
//
// Columns, the two pages of a spread and side panels are found first
// (`ReadingOrder`), and each is laid out on its own, in reading order.

public enum TextLayout {
    /// One piece of read text and its box, in fractions of the page's width
    /// and height from the top left corner, y downward. A piece is usually a
    /// line; a table row may come as one piece per cell or as a single piece.
    public struct Piece: Equatable {
        public var text: String
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double
        /// The reader's confidence, 0 to 1, where known. Pieces it doubted are
        /// kept, but do not help measure the page's type size or slant.
        public var confidence: Double?

        public init(text: String, x: Double, y: Double, width: Double, height: Double,
                    confidence: Double? = nil) {
            self.text = text
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.confidence = confidence
        }
    }

    public enum Alignment: String, Equatable {
        case left, right, center
    }

    public struct Table: Equatable {
        /// Every row has one string per column; an empty cell is "".
        public var rows: [[String]]
        /// How each column's cells line up.
        public var alignments: [Alignment]
        /// True when the first row reads as column titles: it has no digits.
        public var hasHeader: Bool

        public init(rows: [[String]], alignments: [Alignment], hasHeader: Bool) {
            self.rows = rows
            self.alignments = alignments
            self.hasHeader = hasHeader
        }
    }

    public enum Kind: Equatable {
        /// Level 1 for the page's largest type, 2 for other headings.
        case heading(level: Int)
        /// Lines that ran on from one to the next, joined.
        case paragraph
        /// `marker` is what the page had: "•", "-", "1.", "(a)". `ordered` is
        /// true for numbers and letters.
        case listItem(marker: String, ordered: Bool)
        case table(Table)
        /// Scattered short labels and figures, such as a chart's ticks and
        /// legend, kept apart from the running text. Its text is the labels
        /// row by row, a row's labels three spaces apart, rows on lines of
        /// their own. Nothing is said of what the figure shows.
        case figure
        /// A line on its own, or one this could not place.
        case line
    }

    public struct Block: Equatable {
        public var kind: Kind
        /// The block's text. For a table, its rows with cells joined by tabs.
        public var text: String
        /// True when the page had clear space above this block, or it is the
        /// first. Lines without space between them belong together, as the
        /// lines of an address do.
        public var spaceAbove: Bool

        public init(kind: Kind, text: String, spaceAbove: Bool) {
            self.kind = kind
            self.text = text
            self.spaceAbove = spaceAbove
        }
    }

    public struct Document: Equatable {
        public var blocks: [Block]

        public init(blocks: [Block]) {
            self.blocks = blocks
        }

        /// The first table, if any.
        public var firstTable: Table? {
            for block in blocks {
                if case .table(let table) = block.kind { return table }
            }
            return nil
        }
    }

    // Untuned guesses, kept in one place. Lengths are in line heights.

    /// Two pieces share a row when their middles are this close.
    private static let rowReach = 0.5
    /// Left edges this close are the same margin.
    private static let sameEdge = 0.7
    /// A table column's cells keep to one edge within this.
    private static let columnEdge = 0.8
    /// Lines of one paragraph are no further apart than this, top to top.
    private static let linePitchMost = 1.9
    /// A block has clear space above it when the step down to it is over this.
    private static let apartStep = 1.75
    /// A heading's type is at least this many times the page's usual type.
    private static let headingTall = 1.3
    /// Lines of one paragraph differ in height by no more than this factor.
    private static let sameType = 1.3

    // MARK: Reading the layout

    /// The page's blocks in reading order. `aspect` is the page's width over
    /// its height; without it, it is guessed from the shape of the letters.
    ///
    /// `isWord`, when given, says whether a word is in the language's word
    /// list. With it, a word broken by a hyphen at a line's end is closed up
    /// without the hyphen when the whole is a word ("recom-" and "mend" give
    /// "recommend") and keeps it otherwise ("well-known"). Without it the
    /// hyphen is always kept.
    public static func read(_ pieces: [Piece], aspect: Double? = nil,
                            isWord: ((String) -> Bool)? = nil) -> Document {
        var items: [Item] = []
        // Text with no usable box cannot be placed. It goes last, as lines.
        var unplaced: [Block] = []
        for piece in pieces {
            let text = piece.text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
                .joined(separator: " ")
            guard !text.isEmpty else { continue }
            guard piece.width > 0, piece.height > 0,
                  piece.x.isFinite, piece.y.isFinite, piece.width.isFinite, piece.height.isFinite
            else {
                unplaced.append(Block(kind: .line, text: text, spaceAbove: true))
                continue
            }
            let sure = (piece.confidence ?? 1) >= 0.3
            items.append(Item(text: text, x: piece.x, y: piece.y, w: piece.width, h: piece.height, sure: sure))
        }
        guard !items.isEmpty else { return Document(blocks: unplaced) }

        // Measure across the page in the same unit as down it.
        var across = guessAspect(items)
        if let aspect, aspect > 0, aspect.isFinite { across = aspect }
        for index in items.indices {
            items[index].x *= across
            items[index].w *= across
        }
        let body = bodyHeight(items)
        let slope = guessSlope(items, body: body)
        for index in items.indices {
            items[index].lift = slope * (items[index].x + items[index].w / 2)
        }
        // Each column, page or panel on its own, in reading order.
        let regions = ReadingOrder.regions(items.map {
            ReadingOrder.Line(text: $0.text, x: $0.x, y: $0.y - $0.lift, width: $0.w, height: $0.h)
        })
        var blocks: [Block] = []
        for region in regions {
            let part = region.map { items[$0] }
            let rows = makeRows(part)
            let tables = findTables(rows, body: body)
            let drafts = makeDrafts(rows, tables: tables, items: part, body: body, isWord: isWord)
            blocks += finish(drafts, rows: rows, body: body)
        }
        return Document(blocks: blocks + unplaced)
    }

    /// A piece with its box measured in page heights both ways.
    private struct Item {
        var text: String
        var x: Double
        var y: Double
        var w: Double
        var h: Double
        var sure: Bool
        /// How much of its y is the page's slant, at this place across.
        var lift = 0.0

        var right: Double { x + w }
        var middle: Double { y + h / 2 - lift }
        var count: Int { text.count }
        /// Width of one character, in heights of this piece.
        var pitch: Double { w / Double(max(1, count)) / h }
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let half = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[half] : (sorted[half - 1] + sorted[half]) / 2
    }

    /// The page's width over its height, from the letters: a character of
    /// ordinary print is a little under half as wide as its line is tall.
    private static func guessAspect(_ items: [Item]) -> Double {
        let shapes = items.filter { $0.count >= 4 }.map { $0.pitch }
        guard !shapes.isEmpty else { return 0.77 }
        return min(2.0, max(0.3, 0.47 / median(shapes)))
    }

    /// The height of the page's usual type: the height half the characters
    /// are no taller than.
    private static func bodyHeight(_ items: [Item]) -> Double {
        var sized = items.filter { $0.sure }
        if sized.isEmpty { sized = items }
        sized.sort { $0.h < $1.h }
        let total = sized.reduce(0) { $0 + $1.count }
        var seen = 0
        for item in sized {
            seen += item.count
            if seen * 2 >= total { return item.h }
        }
        return sized[sized.count / 2].h
    }

    /// How far rows fall for each page height across, when the page lies a
    /// little askew: the slant that brings the most pieces level with a
    /// neighbour. Zero unless a slant is clearly better than none.
    private static func guessSlope(_ items: [Item], body: Double) -> Double {
        var used = items.filter { $0.sure }
        if used.count < 6 { used = items }
        guard used.count >= 6 else { return 0 }
        func score(_ slope: Double) -> Int {
            let placed = used.map { (y: $0.y + $0.h / 2 - slope * ($0.x + $0.w / 2), left: $0.x, right: $0.right) }
                .sorted { $0.y < $1.y }
            var level = 0
            for index in 1..<placed.count {
                let a = placed[index - 1]
                let b = placed[index]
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

    // MARK: Rows

    /// Pieces gathered into rows, top to bottom, each row left to right. A
    /// piece joins the row whose nearest piece across is level with it; a
    /// wavy row is followed from piece to piece.
    private static func makeRows(_ items: [Item]) -> [[Item]] {
        let order = items.indices.sorted { items[$0].middle < items[$1].middle }
        var rows: [[Int]] = []
        for index in order {
            let piece = items[index]
            var best: Int?
            var bestApart = 0.0
            var row = rows.count - 1
            while row >= 0, row >= rows.count - 4 {
                var nearest = items[rows[row][0]]
                var nearestGap = max(nearest.x - piece.right, piece.x - nearest.right)
                for other in rows[row].dropFirst() {
                    let gap = max(items[other].x - piece.right, piece.x - items[other].right)
                    if gap < nearestGap {
                        nearest = items[other]
                        nearestGap = gap
                    }
                }
                row -= 1
                // One above the other, not side by side.
                if nearestGap < -0.25 * min(piece.w, nearest.w) { continue }
                let small = min(piece.h, nearest.h)
                let apart = abs(piece.middle - nearest.middle)
                let allowed = rowReach * small + min(0.02 * max(0, nearestGap), rowReach * small)
                if apart < allowed, best == nil || apart < bestApart {
                    best = row + 1
                    bestApart = apart
                }
            }
            if let best {
                rows[best].append(index)
            } else {
                rows.append([index])
            }
        }
        var made = rows.map { row in row.map { items[$0] }.sorted { $0.x < $1.x } }
        made.sort { rowMiddle($0) < rowMiddle($1) }
        return made
    }

    private static func rowMiddle(_ row: [Item]) -> Double {
        median(row.map { $0.middle })
    }

    private static func rowHeight(_ row: [Item]) -> Double {
        median(row.map { $0.h })
    }

    // MARK: Tables

    private struct FoundTable {
        var first: Int
        var last: Int
        var table: Table
    }

    /// What is known of one column from the rows that came in pieces.
    private struct ColumnFacts {
        var alignment: Alignment
        var left: Double
        var right: Double
        var centre: Double
        /// The share of rows with something in this column.
        var filled: Double
        /// The share of its cells that are numbers.
        var numbers: Double
        /// Its longest cell, in characters.
        var longest: Int
        /// Width of one character.
        var character: Double
    }

    private typealias Span = (left: Double, right: Double)
    private typealias Cell = (column: Int, text: String)

    private static func findTables(_ rows: [[Item]], body: Double) -> [FoundTable] {
        var found: [FoundTable] = []
        var index = 0
        var floor = 0
        while index < rows.count {
            if rows[index].count >= 2,
               let table = growTable(rows, from: index, body: body, end: rows.count, floor: floor) {
                found.append(table)
                index = table.last + 1
                floor = index
            } else {
                index += 1
            }
        }
        return found
    }

    /// The columns a piece lies over.
    private static func columnsUnder(_ piece: Item, _ columns: [Span]) -> [Int] {
        var under: [Int] = []
        for (index, column) in columns.enumerated() {
            let shared = min(piece.right, column.right) - max(piece.x, column.left)
            if shared > 0.15 * min(piece.w, column.right - column.left) { under.append(index) }
        }
        return under
    }

    private enum Fit {
        /// Every piece sits in one column or between columns. `added` is how
        /// many new columns the row brings.
        case fits(columns: [Span], added: Int)
        /// A piece runs across two columns or more.
        case bridges
        /// The row's pieces would make columns that overlap.
        case clashes
    }

    private static func fit(_ row: [Item], _ columns: [Span]) -> Fit {
        var widened = columns
        var fresh: [Span] = []
        for piece in row {
            let under = columnsUnder(piece, columns)
            if under.count > 1 { return .bridges }
            if let column = under.first {
                widened[column].left = min(widened[column].left, piece.x)
                widened[column].right = max(widened[column].right, piece.right)
            } else {
                fresh.append((left: piece.x, right: piece.right))
            }
        }
        widened.append(contentsOf: fresh)
        widened.sort { $0.left < $1.left }
        for index in 1..<max(1, widened.count) where widened[index].left <= widened[index - 1].right {
            return .clashes
        }
        return .fits(columns: widened, added: fresh.count)
    }

    /// The column of each piece of a row, or nil when two pieces want the
    /// same column or one lies over none.
    private static func columnOfEach(_ row: [Item], _ columns: [Span]) -> [Int]? {
        var chosen: [Int] = []
        for piece in row {
            var best: Int?
            var bestShared = 0.0
            for (index, column) in columns.enumerated() {
                let shared = min(piece.right, column.right) - max(piece.x, column.left)
                if shared > bestShared {
                    best = index
                    bestShared = shared
                }
            }
            guard let best, !chosen.contains(best) else { return nil }
            chosen.append(best)
        }
        return chosen
    }

    /// A table that starts at row `from`: rows that follow at a steady step
    /// and keep to the same columns. Rows of one piece inside it are kept
    /// when the piece sits in one column, or can be cut into the columns it
    /// runs across. Nil when there is no table here.
    private static func growTable(_ rows: [[Item]], from start: Int, body: Double,
                                  end: Int, floor: Int) -> FoundTable? {
        let startHeight = rowHeight(rows[start])
        let edge = columnEdge * max(body, startHeight)
        var columns: [Span] = rows[start].map { (left: $0.x, right: $0.right) }.sorted { $0.left < $1.left }
        var members = [start]
        var waiting: [Int] = []
        var steps: [Double] = []
        var at = start
        while at + 1 < end, waiting.count < 3 {
            let next = at + 1
            let row = rows[next]
            let step = rowMiddle(row) - rowMiddle(rows[at])
            let limit = steps.isEmpty ? 3.5 * max(startHeight, rowHeight(row)) : 2.2 * median(steps)
            if step <= 0 || step > limit { break }
            var fitted: [Span]?
            switch fit(row, columns) {
            case .clashes:
                break
            case .bridges:
                waiting.append(next)
                at = next
                continue
            case .fits(let widened, let added):
                if row.count == 1 {
                    if added > 0 { break }
                    waiting.append(next)
                    at = next
                    continue
                }
                fitted = widened
            }
            guard let widened = fitted else { break }
            if (members + [next]).contains(where: { columnOfEach(rows[$0], widened) == nil }) { break }
            columns = widened
            members.append(contentsOf: waiting)
            members.append(next)
            waiting = []
            steps.append(step)
            at = next
        }

        // The rows that came in pieces say where the columns are.
        var cells: [Int: [Cell]] = [:]
        for member in members {
            let row = rows[member]
            guard !row.contains(where: { columnsUnder($0, columns).count > 1 }),
                  let chosen = columnOfEach(row, columns) else { continue }
            cells[member] = zip(chosen, row).map { (column: $0, text: $1.text) }
        }
        guard columns.count >= 2, cells.values.filter({ $0.count >= 2 }).count >= 2,
              let facts = columnFacts(rows, cells: cells, columns: columns, edge: edge)
        else { return nil }

        // A row read as one line is cut into cells, or the table ends above it.
        for member in members where cells[member] == nil {
            guard let cut = cutRow(rows[member], columns: columns, facts: facts, edge: edge) else {
                return growTable(rows, from: start, body: body, end: member, floor: floor)
            }
            cells[member] = cut
        }
        var first = start
        var last = members[members.count - 1]
        let usualStep = steps.isEmpty ? 2 * startHeight : median(steps)
        // The same for rows just below and just above.
        for row in waiting {
            guard row == last + 1, rows[row].contains(where: { columnsUnder($0, columns).count > 1 }),
                  let cut = cutRow(rows[row], columns: columns, facts: facts, edge: edge) else { break }
            cells[row] = cut
            last = row
        }
        var above = first - 1
        while above >= floor, first - above <= 2, rows[above].count == 1 {
            let step = rowMiddle(rows[above + 1]) - rowMiddle(rows[above])
            guard step > 0, step <= 2.2 * usualStep, columnsUnder(rows[above][0], columns).count > 1,
                  let cut = cutRow(rows[above], columns: columns, facts: facts, edge: edge) else { break }
            cells[above] = cut
            first = above
            above -= 1
        }

        // Two rows alone are a table only with three columns or more: two
        // lines that each happen to come in two pieces are not one.
        let full = cells.values.filter { $0.count >= 2 }.count
        guard full >= 3 || (full == 2 && columns.count >= 3) else { return nil }

        var grid: [[String]] = []
        for row in first...last {
            var line = [String](repeating: "", count: columns.count)
            for cell in cells[row] ?? [] {
                line[cell.column] = line[cell.column].isEmpty ? cell.text : line[cell.column] + " " + cell.text
            }
            grid.append(line)
        }
        let header = grid.count >= 2 && grid[0].filter { !$0.isEmpty }.count >= 2
            && !grid[0].contains(where: hasDigit)
        return FoundTable(first: first, last: last,
                          table: Table(rows: grid, alignments: facts.map { $0.alignment }, hasHeader: header))
    }

    /// How each column lines up, or nil when a column's cells keep to no
    /// edge: then these rows are not a table.
    private static func columnFacts(_ rows: [[Item]], cells: [Int: [Cell]], columns: [Span],
                                    edge: Double) -> [ColumnFacts]? {
        var facts: [ColumnFacts] = []
        for column in columns.indices {
            var pieces: [Item] = []
            for (row, rowCells) in cells {
                for (cell, piece) in zip(rowCells, rows[row]) where cell.column == column {
                    pieces.append(piece)
                }
            }
            guard !pieces.isEmpty else { return nil }
            // The share of cells within reach of the usual place, how far
            // they stray from it, and the place.
            func kept(_ values: [Double]) -> (share: Double, stray: Double, at: Double) {
                let usual = median(values)
                let near = values.filter { abs($0 - usual) <= edge }.count
                let stray = values.reduce(0) { $0 + abs($1 - usual) } / Double(values.count)
                return (Double(near) / Double(values.count), stray, usual)
            }
            let left = kept(pieces.map { $0.x })
            let right = kept(pieces.map { $0.right })
            let centre = kept(pieces.map { $0.x + $0.w / 2 })
            // Left unless another edge is kept clearly better.
            var alignment = Alignment.left
            var best = left
            if right.share >= left.share, right.stray < 0.6 * left.stray {
                alignment = .right
                best = right
            }
            if centre.share >= best.share, centre.stray < 0.6 * best.stray, centre.stray < 0.6 * left.stray {
                alignment = .center
                best = centre
            }
            let needed = pieces.count <= 3 ? 1.0 : 0.75
            if pieces.count >= 2, best.share < needed { return nil }
            facts.append(ColumnFacts(
                alignment: alignment, left: left.at, right: right.at, centre: centre.at,
                filled: Double(pieces.count) / Double(max(1, cells.count)),
                numbers: Double(pieces.filter { isNumber($0.text) }.count) / Double(pieces.count),
                longest: pieces.map { $0.count }.max() ?? 0,
                character: median(pieces.map { $0.w / Double(max(1, $0.count)) })))
        }
        return facts
    }

    private static func hasDigit(_ text: String) -> Bool {
        text.contains { $0.isNumber }
    }

    /// Digits and marks with no letters: 18.50, $3.49, 01/08/2025.
    private static func isNumber(_ text: String) -> Bool {
        hasDigit(text) && !text.contains { $0.isLetter }
    }

    /// The cells of a row in which one piece runs across several columns:
    /// its words are dealt to the columns in order. The first word starts
    /// where the piece starts and the last ends where it ends; between them
    /// each cell must fit its column, a column that holds numbers wants a
    /// number no longer than its others, and a column that is rarely empty
    /// wants something. Nil when the words do not fit, or fit two ways about
    /// equally well.
    private static func cutRow(_ row: [Item], columns: [Span], facts: [ColumnFacts],
                               edge: Double) -> [Cell]? {
        var cells: [Cell] = []
        let character = median(facts.map { $0.character })
        for piece in row {
            let under = columnsUnder(piece, columns)
            guard let first = under.first, let last = under.last else { return nil }
            if under.count == 1 {
                cells.append((column: first, text: piece.text))
                continue
            }
            let words = piece.text.split(separator: " ").map(String.init)
            guard words.count >= 2, words.count <= 14 else { return nil }
            // Running text fills its box; a row of cells leaves the gaps
            // between the columns empty.
            var gaps = 0.0
            for column in first..<last { gaps += columns[column + 1].left - columns[column].right }
            guard gaps >= 0.15 * piece.w else { return nil }

            func text(_ from: Int, _ to: Int) -> String {
                words[from..<to].joined(separator: " ")
            }
            func unlikely(_ column: Int, _ cell: String) -> Double {
                if !isNumber(cell) { return 0.5 * facts[column].numbers }
                return facts[column].numbers >= 0.5 && cell.count > facts[column].longest + 1 ? 0.5 : 0
            }
            var ways: [(cost: Double, cells: [Cell])] = []
            // words[from...] are still to place, in columns `column`...last.
            func deal(_ from: Int, _ column: Int, _ placed: [Cell], _ cost: Double, _ leftEdge: Double) {
                if ways.count > 400 { return }
                if column == last {
                    let cell = text(from, words.count)
                    let width = character * Double(cell.count)
                    if piece.right - width < max(leftEdge, columns[last - 1].right) - 0.5 * edge { return }
                    ways.append((cost + unlikely(last, cell), placed + [(column: last, text: cell)]))
                    return
                }
                // Leave this column empty; never the first.
                if column > first { deal(from, column + 1, placed, cost + facts[column].filled, leftEdge) }
                guard from + 1 < words.count else { return }
                for to in (from + 1)..<words.count {
                    let cell = text(from, to)
                    let width = character * Double(cell.count)
                    let starts: Double
                    if column == first {
                        starts = piece.x
                    } else {
                        switch facts[column].alignment {
                        case .left: starts = facts[column].left
                        case .right: starts = facts[column].right - width
                        case .center: starts = facts[column].centre - width / 2
                        }
                    }
                    if starts < leftEdge - 0.5 * edge { continue }
                    if starts + width > columns[column + 1].left + 0.5 * edge { break }
                    deal(to, column + 1, placed + [(column: column, text: cell)],
                         cost + unlikely(column, cell), starts + width)
                }
            }
            deal(0, first, [], 0, piece.x)
            guard !ways.isEmpty, ways.count <= 400 else { return nil }
            ways.sort { $0.cost < $1.cost }
            if ways.count > 1, ways[1].cost - ways[0].cost < 0.25 { return nil }
            cells.append(contentsOf: ways[0].cells)
        }
        guard Set(cells.map { $0.column }).count == cells.count else { return nil }
        return cells
    }

    // MARK: Lines, paragraphs and lists

    private enum Mark {
        case bullet(String)
        case number(String)
        /// A lone mark that is a bullet only if a neighbouring line has one.
        case perhaps(String)
    }

    fileprivate static let bullets: Set<Character> = ["•", "·", "‣", "▪", "■", "●", "○", "◦", "∙", "*", "-", "–", "—", "»", "›", "→", "►", "▸"]
    private static let neverBullets: Set<Character> = ["\"", "'", "“", "”", "‘", "’", "(", "[", "{", "<", "$", "£", "€", "#", "@", "&", "|", "/", "\\"]

    /// The list mark a line starts with, and the rest of the line.
    private static func mark(_ line: String) -> (mark: Mark, rest: String)? {
        guard let space = line.firstIndex(of: " ") else { return nil }
        let head = String(line[..<space])
        let rest = String(line[line.index(after: space)...])
        guard !head.isEmpty, !rest.isEmpty else { return nil }
        if head.count == 1, let only = head.first {
            if bullets.contains(only) { return (.bullet(head), rest) }
            if !only.isLetter, !only.isNumber, !neverBullets.contains(only) { return (.perhaps(head), rest) }
            return nil
        }
        // 1.  12)  (3)  a)  (b)  A.
        var inner = Substring(head)
        let opened = inner.first == "("
        if opened { inner = inner.dropFirst() }
        guard let close = inner.last, close == ")" || (close == "." && !opened) else { return nil }
        inner = inner.dropLast()
        let digits = !inner.isEmpty && inner.count <= 3 && inner.allSatisfy { $0.isASCII && $0.isNumber }
        let letter = inner.count == 1 && inner.allSatisfy { $0.isASCII && $0.isLetter }
        return digits || letter ? (.number(head), rest) : nil
    }

    /// A block before headings and spacing are settled.
    private struct Draft {
        var kind: Kind
        var text: String
        var first: Int
        var last: Int
        /// True when the block is one piece that was not joined to another.
        var single = false
    }

    /// One line run on into the next. A word broken with a hyphen at the line's
    /// end, the next line going on with a letter, is closed up. The hyphen is
    /// dropped only when `isWord` says the word without it is one ("recom-"
    /// and "mend" give "recommend"); otherwise it is kept ("well-" and
    /// "known" give "well-known"), as the hyphen may be the word's own.
    public static func joined(_ a: String, _ b: String, isWord: ((String) -> Bool)? = nil) -> String {
        guard a.count > 1, a.hasSuffix("-"), let before = a.dropLast().last, before.isLetter,
              let next = b.first, next.isLetter else { return a + " " + b }
        // Before a capital the hyphen is the word's own: "Jean-Paul".
        guard next.isLowercase else { return a + b }
        if let isWord {
            // The two halves, letters only: after the last space or hyphen
            // before the break, and up to the next one after it.
            let head = String(a.dropLast().split(whereSeparator: { $0 == " " || $0 == "-" }).last ?? "")
            let tail = String(b.prefix { $0.isLetter })
            let whole = (head + tail).lowercased()
            if !head.isEmpty, head.allSatisfy({ $0.isLetter }), !tail.isEmpty, isWord(whole) {
                return String(a.dropLast()) + b
            }
        }
        return a + b
    }

    private static func makeDrafts(_ rows: [[Item]], tables: [FoundTable], items: [Item],
                                   body: Double, isWord: ((String) -> Bool)?) -> [Draft] {
        var tableAt: [Int: FoundTable] = [:]
        for table in tables {
            for row in table.first...table.last { tableAt[row] = table }
        }
        func alone(_ row: Int) -> Bool {
            row >= 0 && row < rows.count && tableAt[row] == nil && rows[row].count == 1
        }
        var widest = 0.0
        for row in rows.indices where alone(row) { widest = max(widest, rows[row][0].w) }
        let pitches = items.filter { $0.count >= 8 }.map { $0.pitch }
        let usualPitch = pitches.isEmpty ? 0.5 : median(pitches)
        // Running text: its letters are set as close as the page's usual
        // print. A table row read as one line is far looser.
        func dense(_ row: Int) -> Bool {
            rows[row][0].count < 8 || rows[row][0].pitch <= 1.4 * usualPitch
        }
        func step(_ a: Int, _ b: Int) -> Double {
            rows[b][0].middle - rows[a][0].middle
        }
        // The same type, one line under the other.
        func follows(_ a: Int, _ b: Int) -> Bool {
            let upper = rows[a][0]
            let lower = rows[b][0]
            let pitch = step(a, b)
            return max(upper.h, lower.h) <= sameType * min(upper.h, lower.h)
                && pitch > 0 && pitch <= linePitchMost * max(upper.h, lower.h)
        }
        // The line was full: the next line's first word would not have fitted
        // after it. A short line ends its paragraph.
        func runsOn(_ a: Int, _ b: Int, margin: Double) -> Bool {
            let upper = rows[a][0]
            let lower = rows[b][0]
            let firstWord = lower.text.split(separator: " ").first.map { $0.count } ?? lower.count
            let needed = lower.w * Double(firstWord + 1) / Double(max(1, lower.count))
            return margin - upper.right < needed && upper.w >= 0.5 * widest && dense(a) && dense(b)
        }
        func sameMargin(_ a: Item, _ b: Item) -> Bool {
            abs(a.x - b.x) < sameEdge * body
        }

        // Scattered labels: rows of short pieces (two words at most), several
        // rows in a row, some rows in more than one piece and many pieces
        // figures. A chart's ticks and legend look so; a list of words does not.
        func fragment(_ piece: Item) -> Bool {
            piece.count <= 12 && piece.text.split(separator: " ").count <= 2
        }
        func figureEnd(_ start: Int) -> Int? {
            var end = start
            while end < rows.count, tableAt[end] == nil, rows[end].allSatisfy(fragment) { end += 1 }
            end -= 1
            guard end - start + 1 >= 3 else { return nil }
            let pieces = rows[start...end].flatMap { $0 }
            let split = rows[start...end].filter { $0.count >= 2 }.count
            let numbers = pieces.filter { isNumber($0.text) }.count
            guard split >= 2, Double(numbers) >= 0.3 * Double(pieces.count) else { return nil }
            return end
        }

        var drafts: [Draft] = []
        var row = 0
        while row < rows.count {
            if let table = tableAt[row] {
                let text = table.table.rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
                drafts.append(Draft(kind: .table(table.table), text: text, first: table.first, last: table.last))
                row = table.last + 1
                continue
            }
            if let end = figureEnd(row) {
                let text = (row...end).map { r in rows[r].map { $0.text }.joined(separator: "   ") }
                    .joined(separator: "\n")
                drafts.append(Draft(kind: .figure, text: text, first: row, last: end))
                row = end + 1
                continue
            }
            if rows[row].count > 1 {
                let text = rows[row].map { $0.text }.joined(separator: "   ")
                drafts.append(Draft(kind: .line, text: text, first: row, last: row))
                row += 1
                continue
            }
            let piece = rows[row][0]

            // A list item, and the lines that hang under its text.
            var item: (marker: String, ordered: Bool, rest: String)?
            if let found = mark(piece.text) {
                switch found.mark {
                case .bullet(let marker): item = (marker, false, found.rest)
                case .number(let marker): item = (marker, true, found.rest)
                case .perhaps(let marker):
                    for neighbour in [row - 1, row + 1] where alone(neighbour) {
                        if mark(rows[neighbour][0].text) != nil, sameMargin(rows[neighbour][0], piece) {
                            item = (marker, false, found.rest)
                        }
                    }
                }
            }
            var run = [row]
            if let item {
                let textStarts = piece.x + piece.w * Double(item.marker.count + 1) / Double(max(1, piece.count))
                while alone(run[run.count - 1] + 1) {
                    let next = run[run.count - 1] + 1
                    let lower = rows[next][0]
                    guard follows(next - 1, next), mark(lower.text) == nil,
                          abs(lower.x - textStarts) < 1.0 * body || sameMargin(lower, piece) else { break }
                    run.append(next)
                }
            } else {
                while alone(run[run.count - 1] + 1) {
                    let next = run[run.count - 1] + 1
                    let lower = rows[next][0]
                    guard follows(next - 1, next), sameMargin(lower, piece) else { break }
                    if let found = mark(lower.text), case .bullet = found.mark { break }
                    // The lines of a paragraph keep one step.
                    if run.count >= 2, abs(step(next - 1, next) - step(next - 2, next - 1)) > 0.5 * body { break }
                    run.append(next)
                }
            }
            let margin = run.map { rows[$0][0].right }.max() ?? piece.right
            var text = item?.rest ?? piece.text
            var last = row
            for index in 1..<max(1, run.count) {
                guard runsOn(run[index - 1], run[index], margin: margin) else { break }
                text = joined(text, rows[run[index]][0].text, isWord: isWord)
                last = run[index]
            }
            if let item {
                drafts.append(Draft(kind: .listItem(marker: item.marker, ordered: item.ordered),
                                    text: text, first: row, last: last))
            } else if last > row {
                drafts.append(Draft(kind: .paragraph, text: text, first: row, last: last))
            } else {
                drafts.append(Draft(kind: .line, text: text, first: row, last: row, single: true))
            }
            row = last + 1
        }
        return drafts
    }

    /// Marks the headings and the space above each block.
    private static func finish(_ drafts: [Draft], rows: [[Item]], body: Double) -> [Block] {
        var widest = 0.0
        for draft in drafts {
            if case .table = draft.kind { continue }
            for row in draft.first...draft.last where rows[row].count == 1 {
                widest = max(widest, rows[row][0].w)
            }
        }
        var blocks: [Block] = []
        var tall: [Int: Double] = [:]
        for (index, draft) in drafts.enumerated() {
            let height = rowHeight(rows[draft.first])
            var stepAbove: Double?
            var heightAbove = height
            if draft.first > 0 {
                stepAbove = rowMiddle(rows[draft.first]) - rowMiddle(rows[draft.first - 1])
                heightAbove = rowHeight(rows[draft.first - 1])
            }
            var stepBelow: Double?
            if draft.last + 1 < rows.count {
                stepBelow = rowMiddle(rows[draft.last + 1]) - rowMiddle(rows[draft.last])
            }
            let apart = stepAbove.map { $0 > apartStep * max(height, heightAbove) } ?? true
            var kind = draft.kind
            if draft.single {
                let piece = rows[draft.first][0]
                let letters = piece.text.filter { $0.isLetter }.count
                if piece.h >= headingTall * body, piece.count <= 80, letters >= 2 {
                    // Larger type than the page's usual.
                    kind = .heading(level: 2)
                    tall[index] = piece.h
                } else if apart, let stepBelow, stepBelow <= 2.2 * height, index + 1 < drafts.count,
                          piece.w <= 0.6 * widest, piece.h >= 0.9 * body, piece.count <= 80, letters >= 3,
                          let end = piece.text.last, !".,;:!?".contains(end) {
                    // A short line set apart above what it introduces.
                    switch drafts[index + 1].kind {
                    case .paragraph, .table, .listItem: kind = .heading(level: 2)
                    default: break
                    }
                }
            }
            blocks.append(Block(kind: kind, text: draft.text, spaceAbove: apart))
        }
        // The largest type on the page is the first level.
        if let tallest = tall.values.max() {
            for (index, height) in tall where height >= 0.85 * tallest {
                blocks[index].kind = .heading(level: 1)
            }
        }
        return blocks
    }
}

// MARK: Writing it out

extension TextLayout.Document {
    /// The page as Markdown: headings, paragraphs, lists, and tables as pipe
    /// tables. Lines that stood together are kept together with line breaks.
    public var markdown: String {
        var out = ""
        var before: TextLayout.Kind?
        for block in blocks {
            var text: String
            var gap = "\n\n"
            switch block.kind {
            case .heading(let level):
                text = String(repeating: "#", count: max(1, min(6, level))) + " " + block.text
            case .paragraph:
                text = Self.guarded(block.text)
            case .listItem(let marker, let ordered):
                text = (ordered ? marker : "-") + " " + block.text
                if case .listItem = before, !block.spaceAbove { gap = "\n" }
            case .table(let table):
                text = Self.pipes(table)
            case .figure:
                text = block.text.split(separator: "\n").map { Self.guarded(String($0)) }.joined(separator: "  \n")
            case .line:
                text = Self.guarded(block.text)
                // Two spaces before a line end are Markdown's line break.
                if case .line = before, !block.spaceAbove { gap = "  \n" }
            }
            out += (out.isEmpty ? "" : gap) + text
            before = block.kind
        }
        return out.isEmpty ? "" : out + "\n"
    }

    /// The page as plain text: a paragraph on one line, a blank line where
    /// the page had space, list items one to a line after the page's own
    /// mark, and tables one row to a line with a tab between cells, so that
    /// they paste into a spreadsheet.
    public var plainText: String {
        var out = ""
        var before: TextLayout.Kind?
        for block in blocks {
            var text = block.text
            var gap = "\n\n"
            switch block.kind {
            case .heading, .paragraph, .figure:
                break
            case .listItem(let marker, let ordered):
                // The page's own mark: "•", "-", "1.", "a)". A stray mark
                // read where a bullet was becomes "•".
                let shown = ordered || (marker.count == 1 && TextLayout.bullets.contains(marker.first!)) ? marker : "•"
                text = shown + " " + block.text
                if case .listItem = before, !block.spaceAbove { gap = "\n" }
            case .table(let table):
                text = Self.columns(table)
            case .line:
                if case .line = before, !block.spaceAbove { gap = "\n" }
            }
            out += (out.isEmpty ? "" : gap) + text
            before = block.kind
        }
        return out.isEmpty ? "" : out + "\n"
    }

    /// A line that would start with a Markdown mark has it escaped, so a
    /// line of plain text stays one.
    private static func guarded(_ line: String) -> String {
        guard let first = line.first else { return line }
        if first == "#" || first == ">" { return "\\" + line }
        if "-+*".contains(first), line.dropFirst().first == " " { return "\\" + line }
        return line
    }

    private static func pipes(_ table: TextLayout.Table) -> String {
        func line(_ cells: [String]) -> String {
            "| " + cells.map { $0.replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |"
        }
        let width = table.alignments.count
        var lines: [String] = []
        // A Markdown table must have a header; a table without one gets an
        // empty header.
        lines.append(line(table.hasHeader ? table.rows[0] : [String](repeating: "", count: width)))
        lines.append("| " + table.alignments.map { alignment -> String in
            switch alignment {
            case .left: return "---"
            case .right: return "---:"
            case .center: return ":---:"
            }
        }.joined(separator: " | ") + " |")
        for row in table.rows.dropFirst(table.hasHeader ? 1 : 0) { lines.append(line(row)) }
        return lines.joined(separator: "\n")
    }

    private static func columns(_ table: TextLayout.Table) -> String {
        let count = table.alignments.count
        return table.rows.map { row in
            (0..<count).map { $0 < row.count ? row[$0] : "" }.joined(separator: "\t")
        }.joined(separator: "\n")
    }
}
