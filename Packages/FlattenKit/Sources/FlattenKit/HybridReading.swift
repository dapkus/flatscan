import Foundation

// A third reading made from two: the page's structure from the document
// reader (its paragraphs, lists and tables, and its order), the characters
// from our own line reader where the two read the same print.
//
// Each of our lines is matched to the document reader's lines it lies on (by
// box). Where they read the same print closely, or where the document
// reader's line holds characters our page never shows (a footnote number read
// as a letter of another script), our text is taken; else the document
// reader's. Our lines the document reader skipped are put in the paragraph,
// list item or table cell whose region holds them; a cell the document reader
// left empty gets one. Our lines in no region, and the document reader's own
// stray lines, are grouped by nearness into figure blocks (a chart's labels),
// kept apart from the body and never joined to its lines.
//
// Nothing is made up: every line of the result is one the document reader or
// our reader read, or several of our lines that lie on one of its lines,
// joined left to right. It knows no particular page. The numbers below are
// untuned.
//
// Foundation only, beside DocumentReading.swift, so the app's command-line
// text reader can be built with it.

public enum HybridReading {
    /// How the page was made, for the evaluation to see.
    public struct Counts: Equatable {
        /// The document reader's lines kept with its own text.
        public var documentLines = 0
        /// The document reader's lines given our text instead.
        public var oursForDocument = 0
        /// Our lines put into a part the document reader had (it skipped them).
        public var oursAdded = 0
        /// Our lines in no part of the document reader's: figure blocks.
        public var oursUnassigned = 0
        /// Our lines whose text was not used: they lie across more than one
        /// of the document reader's lines, or read unlike the line they lie on.
        public var oursUnused = 0
        /// Figure blocks made.
        public var figures = 0
    }

    public struct Result: Equatable {
        public var reading: DocumentReading.Result
        public var counts: Counts
    }

    // Untuned guesses, kept in one place.

    /// Our line lies on one of the document reader's when their boxes share
    /// this much of the smaller.
    static let onLine = 0.5
    /// Our text is taken when the two read this alike (1 is the same).
    static let alike = 0.75
    /// ...or at least this alike when the document reader's line holds a
    /// character our page never shows, or our reader was surer.
    static let alikeAtAll = 0.4
    static let surer = 0.1
    /// Our line is in a part's region when its middle lies inside it, the
    /// region grown by this many line heights.
    static let regionMargin = 0.3
    /// Lines of one figure lie no further apart than this many line heights.
    static let figureGap = 2.0

    public static func combine(document pages: [DocumentReading.Page], ours: [DocumentReading.Line],
                               isWord: ((String) -> Bool)? = nil) -> Result {
        var counts = Counts()
        guard !pages.isEmpty else {
            // No structure at all: our lines, each its own line.
            let page = DocumentReading.Page(lines: ours)
            counts.oursUnassigned = ours.count
            return Result(reading: DocumentReading.layout([page], isWord: isWord), counts: counts)
        }
        let ours = ours.filter { !DocumentReading.words($0.text).isEmpty && $0.box != nil }
        var used = [Bool](repeating: false, count: ours.count)
        let ourCharacters = Set(ours.flatMap { $0.text })
        var out: [DocumentReading.Page] = []

        for (pageIndex, page) in pages.enumerated() {
            // The document reader's distinct lines on this page.
            var theirs: [DocumentReading.Line] = []
            func note(_ line: DocumentReading.Line) {
                if !DocumentReading.words(line.text).isEmpty, !theirs.contains(where: { DocumentReading.same($0, line) }) {
                    theirs.append(line)
                }
            }
            page.lines.forEach(note)
            page.title?.forEach(note)
            page.paragraphs.forEach { $0.forEach(note) }
            page.lists.forEach { $0.items.forEach { $0.lines.forEach(note) } }
            page.tables.forEach { $0.rows.forEach { $0.forEach { $0.lines.forEach(note) } } }

            // Which of ours lie on which of theirs.
            var on: [[Int]] = Array(repeating: [], count: theirs.count)
            var lies: [[Int]] = Array(repeating: [], count: ours.count)
            for (o, line) in ours.enumerated() where !used[o] {
                for (t, their) in theirs.enumerated() {
                    guard let a = line.box, let b = their.box, DocumentReading.share(a, b) >= onLine else { continue }
                    on[t].append(o)
                    lies[o].append(t)
                }
            }
            // The text each of their lines takes.
            var chosen: [String?] = Array(repeating: nil, count: theirs.count)
            for t in theirs.indices {
                let pieces = on[t].filter { lies[$0].count == 1 }
                guard !pieces.isEmpty, pieces.count == on[t].count else {
                    // Some of ours run on past this line: its own text stands,
                    // and ours that lie on it alone are not used twice.
                    counts.documentLines += 1
                    for o in pieces where !used[o] {
                        used[o] = true
                        counts.oursUnused += 1
                    }
                    continue
                }
                let sorted = pieces.sorted { (ours[$0].box?.x ?? 0) < (ours[$1].box?.x ?? 0) }
                let mine = sorted.map { DocumentReading.words(ours[$0].text) }.joined(separator: " ")
                let their = DocumentReading.words(theirs[t].text)
                let likeness = similarity(mine, their)
                let odd = their.contains { !$0.isWhitespace && !ourCharacters.contains($0) }
                let ourConfidence = sorted.compactMap { ours[$0].confidence }.min() ?? 0
                let sure = ourConfidence > (theirs[t].confidence ?? 1) + surer
                sorted.forEach { used[$0] = true }
                if likeness >= alike || (likeness >= alikeAtAll && (odd || sure)) {
                    chosen[t] = mine
                    counts.oursForDocument += 1
                } else {
                    counts.documentLines += 1
                    counts.oursUnused += sorted.count
                }
            }
            // Ours that lie across two or more of theirs: their text stands.
            for o in ours.indices where !used[o] && lies[o].count > 1 {
                used[o] = true
                counts.oursUnused += 1
            }
            func swapped(_ line: DocumentReading.Line) -> DocumentReading.Line {
                guard let t = theirs.firstIndex(where: { DocumentReading.same($0, line) }), let text = chosen[t] else { return line }
                var copy = line
                copy.text = text
                return copy
            }
            var made = page
            made.lines = page.lines.map(swapped)
            made.title = page.title?.map(swapped)
            made.paragraphs = page.paragraphs.map { $0.map(swapped) }
            made.lists = page.lists.map { list in
                var list = list
                list.items = list.items.map { item in
                    var item = item
                    item.lines = item.lines.map(swapped)
                    return item
                }
                return list
            }
            made.tables = page.tables.map { table in
                var table = table
                table.rows = table.rows.map { $0.map { cell in
                    var cell = cell
                    cell.lines = cell.lines.map(swapped)
                    return cell
                } }
                return table
            }

            // Ours the document reader skipped, into the part that holds them;
            // else, if on this page, loose. The last page takes what no page holds.
            let last = pageIndex == pages.count - 1
            let hull = union(theirs.compactMap(\.box))
            var loose: [DocumentReading.Line] = []
            for o in ours.indices where !used[o] {
                let line = ours[o]
                if place(line, in: &made) {
                    used[o] = true
                    counts.oursAdded += 1
                } else if last || holds(grown(hull, by: line.box?.height ?? 0), line) {
                    used[o] = true
                    loose.append(line)
                    counts.oursUnassigned += 1
                }
            }
            // Their own stray lines (in no part) join ours in figures. A figure
            // with a stray of theirs goes where they put it; one of ours only
            // goes after the nearest part of the page, or at the page's end
            // when it lies outside all the page's print. Never at the head.
            let parts = partLines(made)
            let strays = made.lines.filter { line in !parts.contains { DocumentReading.same($0, line) } && line.box != nil }
            let regions = partRegions(made)
            for group in figures(loose + strays) {
                made.figures.append(group)
                counts.figures += 1
                if group.contains(where: { line in strays.contains { DocumentReading.same($0, line) } }) {
                    made.figurePlaces.append(.own)
                    continue
                }
                let height = group.compactMap { $0.box?.height }.min() ?? 0
                guard let box = union(group.compactMap(\.box)), let page = grown(hull, by: height),
                      holds(page, DocumentReading.Line(text: "", box: box)),
                      let nearest = regions.min(by: { gap($0.region, box) < gap($1.region, box) }) else {
                    made.figurePlaces.append(.end)
                    continue
                }
                made.figurePlaces.append(.after(nearest.anchor))
            }
            out.append(made)
        }
        return Result(reading: DocumentReading.layout(out, isWord: isWord), counts: counts)
    }

    // MARK: Parts and regions

    private static func grown(_ box: DocumentReading.Box?, by margin: Double) -> DocumentReading.Box? {
        box.map { DocumentReading.Box(x: $0.x - margin, y: $0.y - margin,
                                      width: $0.width + 2 * margin, height: $0.height + 2 * margin) }
    }

    /// The distance between two boxes, across and down (0 when they touch).
    private static func gap(_ a: DocumentReading.Box, _ b: DocumentReading.Box) -> Double {
        let across = max(0, max(a.x, b.x) - min(a.x + a.width, b.x + b.width))
        let down = max(0, max(a.y, b.y) - min(a.y + a.height, b.y + b.height))
        return (across * across + down * down).squareRoot()
    }

    /// Each part's region and its last line, to put a figure after it.
    private static func partRegions(_ page: DocumentReading.Page) -> [(region: DocumentReading.Box, anchor: DocumentReading.Line)] {
        var parts: [[DocumentReading.Line]] = []
        if let title = page.title { parts.append(title) }
        parts += page.paragraphs
        for list in page.lists { parts += list.items.map(\.lines) }
        for table in page.tables {
            var lines: [DocumentReading.Line] = []
            for row in table.rows {
                for cell in row { lines += cell.lines }
            }
            parts.append(lines)
        }
        return parts.compactMap { lines in
            let real = lines.filter { !DocumentReading.words($0.text).isEmpty }
            guard let region = union(real.compactMap(\.box)), let last = real.last else { return nil }
            return (region, last)
        }
    }

    private static func union(_ boxes: [DocumentReading.Box]) -> DocumentReading.Box? {
        guard let first = boxes.first else { return nil }
        var x0 = first.x, y0 = first.y, x1 = first.x + first.width, y1 = first.y + first.height
        for b in boxes.dropFirst() {
            x0 = min(x0, b.x); y0 = min(y0, b.y)
            x1 = max(x1, b.x + b.width); y1 = max(y1, b.y + b.height)
        }
        return DocumentReading.Box(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    private static func holds(_ region: DocumentReading.Box?, _ line: DocumentReading.Line) -> Bool {
        guard let region, let box = line.box else { return false }
        let margin = regionMargin * box.height
        let mx = box.x + box.width / 2, my = box.y + box.height / 2
        return mx >= region.x - margin && mx <= region.x + region.width + margin
            && my >= region.y - margin && my <= region.y + region.height + margin
    }

    /// Lines in order of where they sit: by row, then across.
    private static func inPlace(_ lines: [DocumentReading.Line], adding line: DocumentReading.Line) -> [DocumentReading.Line] {
        guard let box = line.box else { return lines + [line] }
        let middle = box.y + box.height / 2
        let at = lines.firstIndex { other in
            guard let b = other.box else { return false }
            let m = b.y + b.height / 2
            if abs(m - middle) < 0.5 * min(b.height, box.height) { return b.x > box.x }
            return m > middle
        } ?? lines.count
        var out = lines
        out.insert(line, at: at)
        return out
    }

    /// Puts one of our lines in the cell, list item, title or paragraph whose
    /// region holds it. False when none does.
    private static func place(_ line: DocumentReading.Line, in page: inout DocumentReading.Page) -> Bool {
        for t in page.tables.indices {
            let table = page.tables[t]
            let all = table.rows.flatMap { $0.flatMap { $0.lines.compactMap(\.box) } }
            guard holds(union(all), line), let box = line.box else { continue }
            let middle = (x: box.x + box.width / 2, y: box.y + box.height / 2)
            // A cell that holds it.
            for r in table.rows.indices {
                for c in table.rows[r].indices where holds(union(table.rows[r][c].lines.compactMap(\.box)), line) {
                    page.tables[t].rows[r][c].lines = inPlace(table.rows[r][c].lines, adding: line)
                    return true
                }
            }
            // Else the row its middle is level with, and the column it is under.
            func spans(_ cells: [DocumentReading.Cell], _ key: (DocumentReading.Box) -> (Double, Double)) -> (Double, Double)? {
                let boxes = cells.flatMap { $0.lines.compactMap(\.box) }
                guard !boxes.isEmpty else { return nil }
                let ends = boxes.map(key)
                return (ends.map { $0.0 }.min()!, ends.map { $0.1 }.max()!)
            }
            guard let r = table.rows.indices.first(where: { r in
                spans(table.rows[r], { ($0.y, $0.y + $0.height) }).map { middle.y >= $0.0 && middle.y <= $0.1 } == true
            }) else { continue }
            let cells = table.rows.flatMap { $0 }
            let width = (cells.map { $0.columns.upperBound }.max() ?? 0) + 1
            guard let c = (0..<width).first(where: { c in
                spans(cells.filter { $0.columns.lowerBound == c }, { ($0.x, $0.x + $0.width) })
                    .map { middle.x >= $0.0 && middle.x <= $0.1 } == true
            }) else { continue }
            if let k = table.rows[r].firstIndex(where: { $0.columns.contains(c) }) {
                page.tables[t].rows[r][k].lines = inPlace(table.rows[r][k].lines, adding: line)
            } else {
                let rowNumber = table.rows[r].first?.rows.lowerBound ?? r
                page.tables[t].rows[r].append(DocumentReading.Cell(rows: rowNumber...rowNumber, columns: c...c, lines: [line]))
            }
            return true
        }
        for l in page.lists.indices {
            for i in page.lists[l].items.indices where holds(union(page.lists[l].items[i].lines.compactMap(\.box)), line) {
                page.lists[l].items[i].lines = inPlace(page.lists[l].items[i].lines, adding: line)
                return true
            }
        }
        if let title = page.title, holds(union(title.compactMap(\.box)), line) {
            page.title = inPlace(title, adding: line)
            return true
        }
        for p in page.paragraphs.indices where holds(union(page.paragraphs[p].compactMap(\.box)), line) {
            page.paragraphs[p] = inPlace(page.paragraphs[p], adding: line)
            return true
        }
        return false
    }

    private static func partLines(_ page: DocumentReading.Page) -> [DocumentReading.Line] {
        var lines: [DocumentReading.Line] = page.title ?? []
        for paragraph in page.paragraphs { lines += paragraph }
        for list in page.lists {
            for item in list.items { lines += item.lines }
        }
        for table in page.tables {
            for row in table.rows {
                for cell in row { lines += cell.lines }
            }
        }
        return lines
    }

    /// Lines grouped by nearness: two lines are of one group when the gap
    /// between their boxes, across and down, is under `figureGap` line heights.
    private static func figures(_ lines: [DocumentReading.Line]) -> [[DocumentReading.Line]] {
        var group = Array(lines.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while group[i] != i { i = group[i] }
            return i
        }
        for i in lines.indices {
            for j in lines.indices where j > i {
                guard let a = lines[i].box, let b = lines[j].box else { continue }
                let reach = figureGap * min(a.height, b.height)
                let across = max(0, max(a.x, b.x) - min(a.x + a.width, b.x + b.width))
                let down = max(0, max(a.y, b.y) - min(a.y + a.height, b.y + b.height))
                if across <= reach && down <= reach { group[root(j)] = root(i) }
            }
        }
        var out: [Int: [DocumentReading.Line]] = [:]
        var order: [Int] = []
        for i in lines.indices {
            let r = root(i)
            if out[r] == nil { order.append(r) }
            out[r, default: []].append(lines[i])
        }
        return order.map { out[$0]! }
    }

    /// How alike two readings are, 0 to 1: one less the edits between them
    /// (spaces aside) over the longer.
    static func similarity(_ a: String, _ b: String) -> Double {
        let x = Array(a.filter { !$0.isWhitespace }), y = Array(b.filter { !$0.isWhitespace })
        guard !x.isEmpty || !y.isEmpty else { return 1 }
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var row = [i] + [Int](repeating: 0, count: y.count)
            for j in 1...y.count {
                row[j] = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = row
        }
        return 1 - Double(previous[y.count]) / Double(max(x.count, y.count))
    }
}
