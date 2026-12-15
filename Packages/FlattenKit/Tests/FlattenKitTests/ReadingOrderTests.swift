import XCTest
import FlattenKit

/// Reading order from line boxes: spreads, columns, side panels and lists
/// beside text are read one after another; letters, tables and forms keep
/// their rows. The layouts are made up here; boxes are fractions of the page.
final class ReadingOrderTests: XCTestCase {
    private typealias Line = ReadingOrder.Line

    private static let words = """
        the dough is mixed by hand in a large bowl and then left to rise slowly in a cool place \
        overnight so that the flavour can develop fully before it is shaped into loaves and baked \
        until the crust is deep brown and the bottom sounds hollow when it is tapped with a finger
        """.split(separator: " ").map(String.init)

    /// Running text of about `characters` characters a line; `tag` starts
    /// each line so the test can tell where it came from.
    private static func text(_ tag: String, _ index: Int, characters: Int) -> String {
        var line = "\(tag)\(index)"
        var word = index * 7
        while line.count < characters {
            line += " " + words[word % words.count]
            word += 1
        }
        return line
    }

    /// A column of running text: `count` lines from `top`, `pitch` apart.
    private static func column(_ tag: String, x: Double, width: Double, top: Double, count: Int,
                               pitch: Double = 0.02, height: Double = 0.012,
                               last short: Bool = true) -> [Line] {
        (0..<count).map { index in
            let full = !(short && index == count - 1)
            let characters = Int(width / 0.0075)
            let text = text(tag, index, characters: full ? characters : characters / 2)
            return Line(text: text, x: x, y: top + Double(index) * pitch,
                        width: width * Double(text.count) / Double(max(characters, text.count)), height: height)
        }
    }

    private func tags(_ lines: [Line], _ order: [Int]) -> [String] {
        order.map { String(lines[$0].text.split(separator: " ")[0]) }
    }

    /// The tags in order, each run of one tag letter as one entry.
    private func runs(_ lines: [Line], _ order: [Int]) -> [String] {
        var out: [String] = []
        for tag in tags(lines, order) {
            let letter = String(tag.prefix { $0.isLetter })
            if out.last != letter { out.append(letter) }
        }
        return out
    }

    /// The order the reader used before: rows straight across the page.
    private func rowOrder(_ lines: [Line]) -> [Int] {
        ReadingOrder.rows(lines, Array(lines.indices), apart: false).flatMap { $0 }
    }

    func testSpreadIsReadPageByPage() {
        // Both pages set on the same baselines, as a book is.
        let left = Self.column("L", x: 0.06, width: 0.38, top: 0.08, count: 40)
        let right = Self.column("R", x: 0.56, width: 0.38, top: 0.08, count: 40)
        let lines = right + left
        let order = ReadingOrder.order(lines)
        XCTAssertEqual(runs(lines, order), ["L", "R"])
        XCTAssertEqual(tags(lines, order), (0..<40).map { "L\($0)" } + (0..<40).map { "R\($0)" })
        XCTAssertEqual(ReadingOrder.regions(lines).count, 2)
    }

    func testSpreadWithTitleOverOnePage() {
        // The right page has a title across its whole width, then two
        // columns on shared baselines with a gutter of some five characters.
        // (Narrower columns closer set stay in rows: too like a table.)
        let left = Self.column("L", x: 0.06, width: 0.38, top: 0.08, count: 40)
        let title = [Line(text: "Title of the recipe", x: 0.52, y: 0.06, width: 0.44, height: 0.03)]
        let first = Self.column("A", x: 0.52, width: 0.2, top: 0.12, count: 30)
        let second = Self.column("B", x: 0.76, width: 0.2, top: 0.12, count: 30)
        let lines = left + second + title + first
        XCTAssertEqual(runs(lines, ReadingOrder.order(lines)), ["L", "Title", "A", "B"])
    }

    func testBodyWithSidePanel() {
        // A narrow panel in smaller type, on its own leading, beside the top
        // of the body text; the body runs on below it.
        let body = Self.column("B", x: 0.08, width: 0.55, top: 0.06, count: 44, pitch: 0.02)
        let panel = Self.column("P", x: 0.70, width: 0.24, top: 0.20, count: 16, pitch: 0.016, height: 0.009)
        let lines = panel + body
        XCTAssertEqual(runs(lines, ReadingOrder.order(lines)), ["B", "P"])
    }

    func testIngredientListOnItsOwnLeadingIsReadWhole() {
        // Ingredients in smaller type, closer set, beside the method.
        let method = Self.column("M", x: 0.40, width: 0.52, top: 0.20, count: 30)
        let items = ["2 cups unbleached white flour", "1 teaspoon fine table salt", "1 cup warm water, or more",
                     "2 large eggs, beaten well", "3 tablespoons clover honey", "1 packet instant dry yeast",
                     "4 tablespoons melted butter", "1 egg beaten for the glaze"]
        let list = items.enumerated().map { index, text in
            Line(text: text, x: 0.08, y: 0.21 + Double(index) * 0.0145, width: 0.006 * Double(text.count), height: 0.009)
        }
        let lines = method + list
        let order = ReadingOrder.order(lines)
        XCTAssertEqual(order.prefix(list.count).map { lines[$0].text }, items)
        XCTAssertEqual(tags(lines, Array(order.dropFirst(list.count))), (0..<30).map { "M\($0)" })
    }

    func testShortListOnTheTextsBaselinesKeepsRows() {
        // Short items set line for line with the text beside them: not
        // enough to call columns, so the order is as before.
        let method = Self.column("M", x: 0.40, width: 0.52, top: 0.20, count: 12)
        let items = ["2 cups flour", "1 tsp salt", "1 cup water", "2 eggs", "honey", "yeast"]
        let list = items.enumerated().map { index, text in
            Line(text: text, x: 0.08, y: 0.20 + Double(index) * 0.02, width: 0.0075 * Double(text.count), height: 0.012)
        }
        let lines = method + list
        XCTAssertEqual(ReadingOrder.order(lines), rowOrder(lines))
    }

    func testLetterKeepsItsOrder() {
        // Date on the right, then the address, the greeting, paragraphs and
        // the signature: one column, read as before.
        var lines = [Line(text: "December 14, 2026", x: 0.66, y: 0.08, width: 0.2, height: 0.012),
                     Line(text: "Jordan Example", x: 0.1, y: 0.12, width: 0.15, height: 0.012),
                     Line(text: "88 Willow Court, Apt 3B", x: 0.1, y: 0.14, width: 0.2, height: 0.012),
                     Line(text: "Riverton, OR 97001", x: 0.1, y: 0.16, width: 0.16, height: 0.012),
                     Line(text: "Dear Jordan,", x: 0.1, y: 0.20, width: 0.12, height: 0.012)]
        lines += Self.column("P", x: 0.1, width: 0.8, top: 0.23, count: 6)
        lines += Self.column("Q", x: 0.1, width: 0.8, top: 0.37, count: 5)
        lines += [Line(text: "Yours sincerely,", x: 0.1, y: 0.50, width: 0.16, height: 0.012),
                  Line(text: "Sam Sender", x: 0.1, y: 0.56, width: 0.12, height: 0.012),
                  Line(text: "Page 1 of 1", x: 0.75, y: 0.56, width: 0.1, height: 0.012)]
        XCTAssertEqual(ReadingOrder.order(lines), rowOrder(lines))
    }

    func testLetterheadBesideAddressKeepsRows() {
        // Sender on the left, reference on the right, on the same rows: a
        // form, not columns.
        let left = ["Northfield Garden Supply", "412 Orchard Lane", "Millbrook, OR 97000"]
        let right = ["Account 30-4471-902", "Invoice 2026-118", "Page 1 of 2"]
        var lines: [Line] = []
        for row in 0..<3 {
            lines.append(Line(text: left[row], x: 0.1, y: 0.05 + 0.02 * Double(row), width: 0.25, height: 0.012))
            lines.append(Line(text: right[row], x: 0.62, y: 0.05 + 0.02 * Double(row), width: 0.2, height: 0.012))
        }
        XCTAssertEqual(ReadingOrder.order(lines), rowOrder(lines))
    }

    func testReceiptRowsStayTogether() {
        // Labels and amounts, a wide gap between: rows kept, label then amount.
        let items = [("Delivery charge for the first part of the order", "30.00"),
                     ("Blueberry plants, Northland, two gallon pots", "111.00"),
                     ("Raspberry canes in bundles of ten", "48.00"),
                     ("Screened compost by the cubic yard", "128.25"),
                     ("Drip line kit with fittings, fifty feet", "36.90"),
                     ("Subtotal", "354.15"), ("Tax", "0.00"), ("Total due", "354.15")]
        var lines: [Line] = []
        for (row, item) in items.enumerated() {
            let y = 0.3 + 0.02 * Double(row)
            lines.append(Line(text: item.0, x: 0.1, y: y, width: 0.0075 * Double(item.0.count), height: 0.012))
            lines.append(Line(text: item.1, x: 0.86 - 0.0075 * Double(item.1.count), y: y,
                              width: 0.0075 * Double(item.1.count), height: 0.012))
        }
        let order = ReadingOrder.order(lines)
        XCTAssertEqual(order, rowOrder(lines))
        XCTAssertEqual(order.prefix(4).map { lines[$0].text }, ["Delivery charge for the first part of the order", "30.00",
                                                                "Blueberry plants, Northland, two gallon pots", "111.00"])
    }

    func testFormWithLabelsAndValuesKeepsRows() {
        let rows = [("Name", "Jordan Example"), ("Account number", "30-4471-902"), ("Date of birth", "01/02/1980"),
                    ("Phone", "(555) 014-2290"), ("Email", "jordan@example.com")]
        var lines: [Line] = []
        for (row, pair) in rows.enumerated() {
            let y = 0.2 + 0.025 * Double(row)
            lines.append(Line(text: pair.0, x: 0.1, y: y, width: 0.0075 * Double(pair.0.count), height: 0.012))
            lines.append(Line(text: pair.1, x: 0.45, y: y, width: 0.0075 * Double(pair.1.count), height: 0.012))
        }
        XCTAssertEqual(ReadingOrder.order(lines), rowOrder(lines))
    }

    func testNewsletterInThreeColumns() {
        let a = Self.column("A", x: 0.05, width: 0.28, top: 0.1, count: 35)
        let b = Self.column("B", x: 0.36, width: 0.28, top: 0.1, count: 35)
        let c = Self.column("C", x: 0.67, width: 0.28, top: 0.1, count: 20)
        let footer = [Line(text: "Spring newsletter, page 2 of 4, printed on recycled paper", x: 0.05, y: 0.9,
                           width: 0.45, height: 0.012)]
        let lines = c + footer + b + a
        XCTAssertEqual(runs(lines, ReadingOrder.order(lines)), ["A", "B", "C", "Spring"])
    }

    func testChartLabelsBesideTextKeepRowOrder() {
        // A chart's ticks and legend beside text are not running text: no
        // columns are called, and the order is as before. (Not handled: the
        // labels come in among the text's rows. Inside a column, TextLayout
        // gathers such labels into one figure block.)
        let body = Self.column("T", x: 0.08, width: 0.5, top: 0.1, count: 30)
        let labels = ["400", "300", "200", "100", "0", "Jan", "Feb", "Mar", "Sales", "Costs"]
        let places: [(Double, Double)] = [(0.66, 0.12), (0.66, 0.18), (0.66, 0.24), (0.66, 0.30), (0.66, 0.36),
                                          (0.70, 0.40), (0.78, 0.40), (0.86, 0.40), (0.72, 0.44), (0.84, 0.44)]
        let chart = zip(labels, places).map { Line(text: $0.0, x: $0.1.0, y: $0.1.1, width: 0.0075 * Double($0.0.count), height: 0.012) }
        let lines = body + chart
        XCTAssertEqual(ReadingOrder.order(lines), rowOrder(lines))
    }

    /// A printed line the reader cut in two at a curl, row after row: long
    /// pieces on shared baselines with a word space between. Not columns.
    func testLinesCutInTwoAreNotColumns() {
        var lines: [Line] = []
        for row in 0..<10 {
            let text = Self.text("P", row, characters: 80)
            let cut = text.index(text.startIndex, offsetBy: 40)
            let head = String(text[..<cut]), tail = String(text[cut...])
            let y = 0.2 + 0.02 * Double(row) + 0.002 * Double(row % 3)
            lines.append(Line(text: head, x: 0.08, y: y, width: 0.0075 * Double(head.count), height: 0.012))
            lines.append(Line(text: tail, x: 0.08 + 0.0075 * Double(head.count + 2), y: y + 0.001,
                              width: 0.0075 * Double(tail.count), height: 0.012))
        }
        XCTAssertEqual(ReadingOrder.order(lines), rowOrder(lines))
    }

    /// An unruled table whose label column and figure columns would each
    /// make a tidy block: the header's figure titles read as one piece, some
    /// quantities missing, the rows on a gentle curve. Rows whole at every
    /// scale.
    func testLabelBlockBesideFigureBlockStaysATable() {
        let rows = [("Item", "Qty Unit Total"), ("Garden twine, jute, three rolls", "3  4.10  12.30"),
                    ("Seed potatoes, first early", "  6.00  6.00"), ("Bulb planter with depth marks", "1  9.25  9.25"),
                    ("Fleece for frost, two metres", "  3.40  3.40"), ("Total due", "31.95")]
        for scale in [0.6, 0.8, 1.0, 1.25, 1.6] {
            let height = 0.012 * scale
            var lines: [Line] = []
            for (index, row) in rows.enumerated() {
                let y = 0.3 + 1.5 * height * Double(index)
                lines.append(Line(text: row.0, x: 0.1, y: y, width: 0.0075 * scale * Double(row.0.count), height: height))
                let cells = row.1.split(separator: " ").map(String.init)
                for (column, cell) in cells.reversed().enumerated() {
                    let right = 0.86 - 0.12 * Double(column)
                    let width = 0.0075 * scale * Double(cell.count)
                    let curve = 0.15 * height * sin(right * 3)
                    lines.append(Line(text: cell, x: right - width, y: y + 0.1 * height + curve,
                                      width: width, height: 0.8 * height))
                }
            }
            let texts = ReadingOrder.order(lines).map { lines[$0].text }
            for row in rows {
                guard let at = texts.firstIndex(of: row.0) else { return XCTFail("lost \(row.0)") }
                let first = row.1.split(separator: " ").first.map(String.init)
                XCTAssertEqual(texts[at + 1], first, "scale \(scale): \(texts)")
            }
        }
    }

    /// The cut edge of the next page beside the text, on the text's
    /// baselines: line ends a word or two long. Read after the text.
    func testCutEdgeOfTheNextPageComesAfterTheText() {
        let body = Self.column("T", x: 0.08, width: 0.6, top: 0.1, count: 20)
        let ends = ["ould be", "the oven", "ingre-", "select", "ou in-", "ns how", "whole", "ages of",
                    "idlessly", "free.", "tchen.", "best-", "ok au-", "baking", "in Des-", "around"]
        let edge = ends.enumerated().map { index, text in
            Line(text: text, x: 0.86, y: 0.1 + 0.02 * Double(index), width: 0.0075 * Double(text.count), height: 0.012)
        }
        let lines = edge + body
        XCTAssertEqual(tags(lines, Array(ReadingOrder.order(lines).prefix(20))), (0..<20).map { "T\($0)" })
        XCTAssertEqual(ReadingOrder.order(lines).suffix(ends.count).map { lines[$0].text }, ends)
    }

    /// A table of items, a unit in lower case and a price: rows whole.
    func testUnitsColumnBesideItemsKeepsRows() {
        let rows = [("Garden twine, jute, three rolls", "pack", "12.30"), ("Seed potatoes, first early", "kg", "6.00"),
                    ("Bulb planter with depth marks", "each", "9.25"), ("Fleece for frost, two metres", "roll", "3.40"),
                    ("Twine for the bean poles", "pack", "2.10"), ("Labels for the seed trays", "box", "1.95")]
        var lines: [Line] = []
        for (index, row) in rows.enumerated() {
            let y = 0.3 + 0.02 * Double(index)
            lines += [Line(text: row.0, x: 0.1, y: y, width: 0.0075 * Double(row.0.count), height: 0.012),
                      Line(text: row.1, x: 0.5, y: y + 0.001, width: 0.0075 * Double(row.1.count), height: 0.012),
                      Line(text: row.2, x: 0.7, y: y, width: 0.0075 * Double(row.2.count), height: 0.012)]
        }
        XCTAssertEqual(ReadingOrder.order(lines), rowOrder(lines))
    }

    func testEveryLineComesOnce() {
        var lines = Self.column("L", x: 0.06, width: 0.38, top: 0.08, count: 12)
            + Self.column("R", x: 0.56, width: 0.38, top: 0.08, count: 12)
        lines.append(Line(text: "no box", x: .nan, y: 0, width: 0, height: 0))
        let order = ReadingOrder.order(lines)
        XCTAssertEqual(order.sorted(), Array(lines.indices))
        XCTAssertEqual(order.last, lines.count - 1)
        XCTAssertEqual(ReadingOrder.order([]), [])
    }

    /// An unruled table, a label column and three columns of figures, as a
    /// reader gives it at several scales: figures' boxes shorter than the
    /// labels' (no descenders) and their baselines a little off. It is read
    /// row by row at every scale.
    func testUnruledTableStaysInRowsAtEveryScale() {
        let rows = [("Item", "Qty", "Unit", "Total"),
                    ("Blueberry, Northland, 2 gal", "6", "18.50", "111.00"),
                    ("Raspberry canes, bundle of 10", "2", "24.00", "48.00"),
                    ("Compost, screened, cubic yard", "3", "42.75", "128.25"),
                    ("Drip line kit, 50 ft", "1", "36.90", "36.90"),
                    ("Delivery, two trips", "1", "30.00", "30.00"),
                    ("Total due", "", "", "354.15")]
        for scale in [0.6, 0.8, 1.0, 1.25, 1.6] {
            for jitter in [0.0, 0.2, -0.25] {
                let height = 0.012 * scale
                var lines: [Line] = []
                for (index, row) in rows.enumerated() {
                    let y = 0.3 + 1.6 * height * Double(index)
                    lines.append(Line(text: row.0, x: 0.1, y: y, width: 0.0075 * scale * Double(row.0.count), height: height))
                    // Figures: three quarters as tall, set a little off the
                    // label's middle.
                    let small = 0.75 * height
                    let figureY = y + (height - small) / 2 + jitter * height * (index % 2 == 0 ? 1 : -1)
                    for (cell, right) in [(row.1, 0.55), (row.2, 0.7), (row.3, 0.86)] where !cell.isEmpty {
                        let width = 0.0075 * scale * Double(cell.count)
                        lines.append(Line(text: cell, x: right - width, y: figureY, width: width, height: small))
                    }
                }
                let order = ReadingOrder.order(lines)
                let texts = order.map { lines[$0].text }
                // Each label comes straight before its own figures.
                for row in rows.dropFirst() {
                    guard let at = texts.firstIndex(of: row.0) else { return XCTFail("lost \(row.0)") }
                    let next = row.1.isEmpty ? row.3 : row.1
                    XCTAssertEqual(texts[at + 1], next, "scale \(scale), jitter \(jitter): \(texts)")
                }
            }
        }
    }

    /// Two columns of prose that happen to share baselines line for line,
    /// the same number of lines each: still two columns. The tie-breaker is
    /// the lines' length: both sides run 25 characters and more a line.
    func testProseColumnsOnSharedBaselinesStayColumns() {
        let left = Self.column("L", x: 0.06, width: 0.4, top: 0.1, count: 12, last: false)
        let right = Self.column("R", x: 0.54, width: 0.4, top: 0.1, count: 12, last: false)
        let lines = left + right
        XCTAssertEqual(runs(lines, ReadingOrder.order(lines)), ["L", "R"])
    }
}
