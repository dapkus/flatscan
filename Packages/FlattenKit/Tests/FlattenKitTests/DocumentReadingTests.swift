import XCTest
import FlattenKit

/// The document reader's paragraphs, lists and tables, turned into the blocks
/// and plain text our own reader writes. The readings are made up here, in the
/// shapes the reader is documented to give; none is from a real page.
final class DocumentReadingTests: XCTestCase {
    private typealias Line = DocumentReading.Line
    private typealias Box = DocumentReading.Box

    /// A line `index` rows down a column at `x`.
    private func line(_ text: String, row: Int, x: Double = 0.1, width: Double = 0.6,
                      id: String? = nil) -> Line {
        Line(text: text, box: Box(x: x, y: 0.05 + Double(row) * 0.03, width: width, height: 0.02),
             confidence: 1, id: id)
    }

    private func nonSpace(_ s: String) -> [Character: Int] {
        var bag: [Character: Int] = [:]
        for c in s where !c.isWhitespace { bag[c, default: 0] += 1 }
        return bag
    }

    /// Characters of the request's own lines against the blocks' text and the
    /// lines given out: nothing added, nothing dropped, but for hyphens at a
    /// line's end closed up when a paragraph is joined (`hyphensJoined` of
    /// them) and list marks given apart from their lines (`marks`).
    private func assertSameCharacters(_ source: [Line], _ result: DocumentReading.Result,
                                      hyphensJoined: Int = 0, marks: [String] = [],
                                      file: StaticString = #filePath, line: UInt = #line) {
        var expected = nonSpace(source.map(\.text).joined(separator: " ") + " " + marks.joined(separator: " "))
        XCTAssertEqual(nonSpace(result.lines.map(\.text).joined(separator: " ")), expected,
                       "the lines given out", file: file, line: line)
        var fromBlocks = ""
        for block in result.document.blocks {
            if case .listItem(let marker, _) = block.kind { fromBlocks += marker + " " }
            fromBlocks += block.text + " "
        }
        if hyphensJoined > 0 { expected["-", default: 0] -= hyphensJoined }
        if expected["-"] == 0 { expected["-"] = nil }
        XCTAssertEqual(nonSpace(fromBlocks), expected, "the blocks", file: file, line: line)
    }

    func testParagraphsTitleAndLooseLines() {
        let lines = [
            line("Annual Notice", row: 0),
            line("Your account was reviewed and the", row: 2),
            line("new rate applies from the first", row: 3),
            line("of next month.", row: 4),
            line("Page 1 of 2", row: 9),
        ]
        let page = DocumentReading.Page(lines: lines, title: [lines[0]],
                                        paragraphs: [[lines[1], lines[2], lines[3]]])
        let result = DocumentReading.layout([page])
        XCTAssertEqual(result.document.plainText, """
            Annual Notice

            Your account was reviewed and the new rate applies from the first of next month.

            Page 1 of 2

            """)
        XCTAssertEqual(result.lines.map(\.text), lines.map(\.text))
        XCTAssertEqual(result.lines.map(\.block), [0, 1, 1, 1, 2])
        assertSameCharacters(lines, result)
    }

    func testHyphenAtLineEndIsJoinedAsOursDoes() {
        let lines = [line("we recom-", row: 0), line("mend a well-", row: 1), line("known route", row: 2)]
        let page = DocumentReading.Page(lines: lines, paragraphs: [lines])
        let isWord: (String) -> Bool = { ["recommend"].contains($0) }
        let result = DocumentReading.layout([page], isWord: isWord)
        XCTAssertEqual(result.document.blocks.map(\.text), ["we recommend a well-known route"])
        // The lines given out keep the hyphens, as the reader's own lines do.
        XCTAssertEqual(result.lines.map(\.text), lines.map(\.text))
        assertSameCharacters(lines, result, hyphensJoined: 1)
    }

    func testTableRowsAreTabbedAndEachCellComesOnce() {
        // The page's text lists each cell; the table lists them again, a
        // spanning cell in both its rows, and a paragraph repeats a cell.
        let cells = [
            line("Item", row: 1, x: 0.1, width: 0.1), line("Qty", row: 1, x: 0.5, width: 0.05),
            line("Tea", row: 2, x: 0.1, width: 0.1), line("2", row: 2, x: 0.5, width: 0.02),
            line("Cups", row: 3, x: 0.1, width: 0.1), line("4", row: 3, x: 0.5, width: 0.02),
        ]
        let intro = line("Your order:", row: 0)
        let note = line("Thank you.", row: 5)
        let all = [intro] + cells + [note]
        typealias Cell = DocumentReading.Cell
        let table = DocumentReading.Table(rows: [
            [Cell(rows: 0...0, columns: 0...0, lines: [cells[0]]), Cell(rows: 0...0, columns: 1...1, lines: [cells[1]])],
            [Cell(rows: 1...2, columns: 0...0, lines: [cells[2]]), Cell(rows: 1...1, columns: 1...1, lines: [cells[3]])],
            [Cell(rows: 1...2, columns: 0...0, lines: [cells[2]]), Cell(rows: 2...2, columns: 1...1, lines: [cells[5]])],
            [Cell(rows: 3...3, columns: 0...0, lines: [cells[4]])],
        ])
        let page = DocumentReading.Page(lines: all, paragraphs: [[intro], [cells[2]], [note]], tables: [table])
        let result = DocumentReading.layout([page])
        XCTAssertEqual(result.document.plainText, "Your order:\n\nItem\tQty\nTea\t2\n\t4\nCups\t\n\nThank you.\n")
        guard case .table(let found)? = result.document.blocks.dropFirst().first?.kind else {
            return XCTFail("no table")
        }
        XCTAssertTrue(found.hasHeader)
        XCTAssertEqual(found.rows.count, 4)
        assertSameCharacters(all, result)
    }

    func testRowTheTextGivesAsOneLineIsNotKeptTwice() {
        // The page's text has a row as one line; the table has its cells.
        let row = line("Tea 2 1.50", row: 1, x: 0.1, width: 0.6)
        let all = [line("Bill", row: 0), row, line("Total 1.50", row: 3)]
        typealias Cell = DocumentReading.Cell
        let table = DocumentReading.Table(rows: [[
            Cell(rows: 0...0, columns: 0...0, lines: [line("Tea", row: 1, x: 0.1, width: 0.1)]),
            Cell(rows: 0...0, columns: 1...1, lines: [line("2", row: 1, x: 0.4, width: 0.02)]),
            Cell(rows: 0...0, columns: 2...2, lines: [line("1.50", row: 1, x: 0.6, width: 0.1)]),
        ]])
        let page = DocumentReading.Page(lines: all, tables: [table])
        let result = DocumentReading.layout([page])
        XCTAssertEqual(result.document.plainText, "Bill\n\nTea\t2\t1.50\n\nTotal 1.50\n")
        assertSameCharacters(all, result)
    }

    func testListItemsKeepThePagesMark() {
        // One item's line carries its mark; the other's was read apart.
        let a = line("• Milk", row: 0)
        let b = line("Bread", row: 1, x: 0.13)
        let c = line("12. Eggs, a dozen,", row: 2)
        let d = line("free range", row: 3, x: 0.14)
        let all = [a, b, c, d]
        let list1 = DocumentReading.List(items: [
            DocumentReading.ListItem(marker: "•", ordered: false, lines: [line("Milk", row: 0, x: 0.12, width: 0.55)]),
            DocumentReading.ListItem(marker: "•", ordered: false, lines: [b]),
        ])
        let list2 = DocumentReading.List(items: [DocumentReading.ListItem(marker: "12.", lines: [c, d])])
        let page = DocumentReading.Page(lines: all, paragraphs: [[a, b]], lists: [list1, list2])
        let result = DocumentReading.layout([page])
        XCTAssertEqual(result.document.plainText, "• Milk\n• Bread\n\n12. Eggs, a dozen, free range\n")
        XCTAssertEqual(result.lines.map(\.text), ["• Milk", "• Bread", "12. Eggs, a dozen,", "free range"])
        guard case .listItem(_, let ordered) = result.document.blocks[2].kind else { return XCTFail("no item") }
        XCTAssertTrue(ordered)
        assertSameCharacters(all, result, marks: ["•"])
    }

    func testSameIdIsOneLineWhateverTheBox() {
        let a = Line(text: "Dear Sam,", box: Box(x: 0.1, y: 0.1, width: 0.2, height: 0.02), id: "A")
        let again = Line(text: "Dear Sam,", box: Box(x: 0.5, y: 0.5, width: 0.2, height: 0.02), id: "A")
        let page = DocumentReading.Page(lines: [a], paragraphs: [[again]])
        let result = DocumentReading.layout([page])
        XCTAssertEqual(result.lines.count, 1)
        XCTAssertEqual(result.document.blocks.map(\.kind), [.paragraph])
    }

    func testPartsOutsideTheTextGoByHeight() {
        // A table whose cells the page's text does not list goes in where it
        // stands on the page.
        let top = line("Above", row: 0)
        let bottom = line("Below", row: 6)
        typealias Cell = DocumentReading.Cell
        let table = DocumentReading.Table(rows: [[
            Cell(rows: 0...0, columns: 0...0, lines: [line("A", row: 3, x: 0.1, width: 0.05)]),
            Cell(rows: 0...0, columns: 1...1, lines: [line("1", row: 3, x: 0.5, width: 0.02)]),
        ]])
        let page = DocumentReading.Page(lines: [top, bottom], tables: [table])
        let result = DocumentReading.layout([page])
        XCTAssertEqual(result.document.plainText, "Above\n\nA\t1\n\nBelow\n")
    }

    func testOrderIsTheReadersAndTwoPagesFollowEachOther() {
        // Two columns as the reader orders them: all of the left, then the right.
        let left = [line("Left one", row: 0, x: 0.05, width: 0.4), line("left two", row: 1, x: 0.05, width: 0.4)]
        let right = [line("Right one", row: 0, x: 0.55, width: 0.4), line("right two", row: 1, x: 0.55, width: 0.4)]
        let page = DocumentReading.Page(lines: left + right, paragraphs: [left, right])
        let second = DocumentReading.Page(lines: [line("Next page", row: 0)])
        let result = DocumentReading.layout([page, second])
        XCTAssertEqual(result.document.plainText, "Left one left two\n\nRight one right two\n\nNext page\n")
        XCTAssertEqual(result.lines.map(\.block), [0, 0, 1, 1, 2])
    }

    func testEmptyAndBlankLinesGiveNothing() {
        XCTAssertEqual(DocumentReading.layout([]).document.blocks, [])
        let page = DocumentReading.Page(lines: [line("  ", row: 0)], paragraphs: [[line("", row: 1)]])
        let result = DocumentReading.layout([page])
        XCTAssertEqual(result.lines, [])
        XCTAssertEqual(result.document.plainText, "")
    }

    /// Readings made at random from a few shapes: whatever the reader repeats
    /// or leaves out of its parts, the characters out are the characters in.
    func testCharactersAreNeverAddedOrDropped() {
        var random = SystemRandomNumberGenerator()
        let vocabulary = ["Tea", "2", "1.50", "Total", "Dear", "Sam,", "rate", "7", "the", "of", "€3", "No."]
        for _ in 0..<200 {
            let count = Int.random(in: 1...12, using: &random)
            let lines = (0..<count).map { row -> Line in
                let words = (0..<Int.random(in: 1...4, using: &random)).map { _ in vocabulary.randomElement(using: &random)! }
                return line(words.joined(separator: " "), row: row, id: Bool.random(using: &random) ? "L\(row)" : nil)
            }
            var paragraphs: [[Line]] = []
            var cells: [DocumentReading.Cell] = []
            for (row, l) in lines.enumerated() {
                switch Int.random(in: 0...3, using: &random) {
                case 0: paragraphs.append([l])
                case 1: cells.append(DocumentReading.Cell(rows: row...row, columns: 0...0, lines: [l]))
                case 2:
                    paragraphs.append([l])
                    cells.append(DocumentReading.Cell(rows: row...row, columns: 1...1, lines: [l]))
                default: break
                }
            }
            let shuffled = lines.shuffled(using: &random)
            let page = DocumentReading.Page(lines: shuffled, paragraphs: paragraphs,
                                            tables: cells.isEmpty ? [] : [DocumentReading.Table(rows: cells.map { [$0] })])
            let result = DocumentReading.layout([page])
            XCTAssertEqual(nonSpace(result.lines.map(\.text).joined(separator: " ")),
                           nonSpace(lines.map(\.text).joined(separator: " ")))
            XCTAssertEqual(nonSpace(result.document.blocks.map(\.text).joined(separator: " ")),
                           nonSpace(lines.map(\.text).joined(separator: " ")))
        }
    }

    // MARK: Which reading to keep

    func testDocumentReaderIsTakenOnlyWhenTheCharactersAgree() {
        let ours = ["Left one Right one", "left two right two"]
        let theirs = ["Left one", "left two", "Right one", "right two"]
        let same = ReaderChoice.pick(ours: ours, document: theirs)
        XCTAssertTrue(same.useDocumentReader)
        XCTAssertEqual(same.agreement, 1)
        XCTAssertEqual(same.documentOnly, [])

        // The document reader read a lone figure ours did not, and lost a word.
        let other = ReaderChoice.pick(ours: ["Item Qty", "Tea", "Cups 4", "Thank you kindly"],
                                      document: ["Item Qty", "Tea 2", "Cups 4", "Thank you"])
        XCTAssertFalse(other.useDocumentReader)
        XCTAssertEqual(other.documentOnly, ["2"])
        XCTAssertEqual(other.documentOnlyFigures, ["2"])
        XCTAssertEqual(other.oursOnly, ["kindly"])

        XCTAssertFalse(ReaderChoice.pick(ours: [], document: ["text"]).useDocumentReader)
    }

    func testFigureLabelsTheReaderLeftOutOfItsPartsStayApart() {
        // A chart's labels beside a paragraph: the request lists them in the
        // page's text but in no paragraph. They stay lines of their own, at
        // their place in the reader's order, never joined to the body.
        let body = [line("Sales rose in every quarter of the", row: 0, width: 0.5),
                    line("year, as the chart shows.", row: 1, width: 0.4)]
        let labels = [line("Q1", row: 0, x: 0.7, width: 0.03), line("40", row: 1, x: 0.7, width: 0.03),
                      line("Q2", row: 0, x: 0.8, width: 0.03)]
        let page = DocumentReading.Page(lines: body + labels, paragraphs: [body])
        let result = DocumentReading.layout([page])
        XCTAssertEqual(result.document.plainText, "Sales rose in every quarter of the year, as the chart shows.\n\nQ1\n40\nQ2\n")
        XCTAssertEqual(result.document.blocks.map(\.kind), [.paragraph, .line, .line, .line])
    }

    func testTableOfProseIsASignOfAWrongTable() {
        func block(_ rows: [[String]]) -> TextLayout.Document {
            let table = TextLayout.Table(rows: rows, alignments: [.left, .left], hasHeader: false)
            return TextLayout.Document(blocks: [TextLayout.Block(kind: .table(table), text: "", spaceAbove: true)])
        }
        XCTAssertTrue(ReaderChoice.tableOfProse(block([
            ["the committee met twice in the spring and agreed", "that the budget for the coming year would be"],
            ["set before the summer, so that every depart-", "ment could plan its work in good time for it"],
        ])))
        XCTAssertFalse(ReaderChoice.tableOfProse(block([["Tea", "2"], ["Cups", "4"]])))
        XCTAssertTrue(ReaderChoice.pick(ours: ["a"], document: ["a"], oursLayout: block([
            ["the committee met twice in the spring and agreed", "that the budget for the coming year would be"],
            ["set before the summer, so that every depart-", "ment could plan its work in good time for it"],
        ])).oursTableOfProse)
    }
}
