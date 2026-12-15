import XCTest
import FlattenKit

/// The shape of a page from the boxes of its text: tables, headings, lists and
/// paragraphs. The boxes are real ones, in TextLayoutFixtures.swift.
final class TextLayoutTests: XCTestCase {
    private typealias Piece = TextLayout.Piece

    private let letterTable = [
        ["Item", "Qty", "Unit", "Total"],
        ["Blueberry, Northland, 2 gal", "6", "18.50", "111.00"],
        ["Raspberry canes, bundle of 10", "2", "24.00", "48.00"],
        ["Compost, screened, cubic yard", "3", "42.75", "128.25"],
        ["Drip line kit, 50 ft", "1", "36.90", "36.90"],
        ["Delivery, two trips", "1", "30.00", "30.00"],
        ["Total", "", "", "354.15"],
    ]

    private func letter() -> TextLayout.Document {
        TextLayout.read(LayoutFixtures.letter, aspect: LayoutFixtures.letterAspect)
    }

    private func texts(_ document: TextLayout.Document, where keep: (TextLayout.Kind) -> Bool) -> [String] {
        document.blocks.filter { keep($0.kind) }.map { $0.text }
    }

    /// The words of a text that have a letter or a digit, sorted. Bullets and
    /// table rules are not words.
    private func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
            .map(String.init)
            .filter { $0.contains { $0.isLetter || $0.isNumber } }
            .sorted()
    }

    /// The pieces with the letter's table rows joined into one piece each, as
    /// a reader gives them when it takes a whole row for one line. `which`
    /// picks the rows, counted from the header row as 0.
    private func letterWithRowsAsOneLine(_ which: (Int) -> Bool) -> [Piece] {
        var rows: [[Piece]] = []
        var others: [Piece] = []
        for piece in LayoutFixtures.letter {
            guard piece.y > 0.36, piece.y < 0.52 else {
                others.append(piece)
                continue
            }
            if let last = rows.indices.last, abs(rows[last][0].y - piece.y) < 0.012 {
                rows[last].append(piece)
            } else {
                rows.append([piece])
            }
        }
        XCTAssertEqual(rows.count, 7)
        for (index, row) in rows.enumerated() {
            guard which(index) else {
                others.append(contentsOf: row)
                continue
            }
            let sorted = row.sorted { $0.x < $1.x }
            let left = sorted.map { $0.x }.min() ?? 0
            let top = sorted.map { $0.y }.min() ?? 0
            let right = sorted.map { $0.x + $0.width }.max() ?? 0
            let bottom = sorted.map { $0.y + $0.height }.max() ?? 0
            others.append(Piece(text: sorted.map { $0.text }.joined(separator: " "),
                                x: left, y: top, width: right - left, height: bottom - top))
        }
        return others
    }

    // MARK: the letter

    func testLetterTableHasItsRowsAndColumns() {
        let document = letter()
        guard let table = document.firstTable else {
            return XCTFail("no table found:\n" + document.plainText)
        }
        XCTAssertEqual(table.rows, letterTable)
        XCTAssertTrue(table.hasHeader)
        XCTAssertEqual(table.alignments.count, 4)

        let markdown = document.markdown
        XCTAssertTrue(markdown.contains("""
            | Item | Qty | Unit | Total |
            | --- | --- | --- | --- |
            | Blueberry, Northland, 2 gal | 6 | 18.50 | 111.00 |
            | Raspberry canes, bundle of 10 | 2 | 24.00 | 48.00 |
            | Compost, screened, cubic yard | 3 | 42.75 | 128.25 |
            | Drip line kit, 50 ft | 1 | 36.90 | 36.90 |
            | Delivery, two trips | 1 | 30.00 | 30.00 |
            | Total |  |  | 354.15 |
            """), markdown)

        // Plain text: the same cells in columns that line up.
        XCTAssertTrue(document.plainText.contains("""
            Item                           Qty  Unit   Total
            Blueberry, Northland, 2 gal    6    18.50  111.00
            Raspberry canes, bundle of 10  2    24.00  48.00
            Compost, screened, cubic yard  3    42.75  128.25
            Drip line kit, 50 ft           1    36.90  36.90
            Delivery, two trips            1    30.00  30.00
            Total                                      354.15
            """), document.plainText)
    }

    func testLetterHeadingListAndParagraphs() {
        let document = letter()
        let markdown = document.markdown

        // The letterhead is the page's largest type.
        XCTAssertEqual(texts(document) { $0 == .heading(level: 1) }, ["Northfield Garden Supply"])
        XCTAssertTrue(markdown.contains("\n# Northfield Garden Supply\n"), markdown)
        // The subject line stands apart above the first paragraph.
        XCTAssertTrue(texts(document) { $0 == .heading(level: 2) }
            .contains("Re: Your seasonal order and delivery schedule"), markdown)

        // Three bullets. Tesseract read the bullet as "=" and "*"; a lone
        // mark at the start of neighbouring lines is a bullet all the same.
        let items = document.blocks.filter {
            if case .listItem(_, let ordered) = $0.kind { return !ordered }
            return false
        }.map { $0.text }
        XCTAssertEqual(items, [
            "Bring the pots indoors if a frost below -5 C is forecast in the first week.",
            "Mulch the raspberry canes with 5 cm of compost after planting.",
            "Keep this letter: it is your receipt for the deposit of 100.00.",
        ])
        XCTAssertTrue(markdown.contains("""
            - Bring the pots indoors if a frost below -5 C is forecast in the first week.
            - Mulch the raspberry canes with 5 cm of compost after planting.
            - Keep this letter: it is your receipt for the deposit of 100.00.
            """), markdown)

        // Wrapped lines are one paragraph each: four lines, three, and the two
        // of small print.
        let paragraphs = texts(document) { $0 == .paragraph }
        XCTAssertEqual(paragraphs.count, 3, markdown)
        XCTAssertEqual(paragraphs.first, "Thank you for your order of December 2. We have reserved the items listed below and will deliver them in two parts, so that the plants arrive after the risk of a hard frost has passed. Please check the quantities and tell us of any change before January 15; after that date the nursery begins potting and we can no longer swap varieties without a charge.")
        XCTAssertTrue(paragraphs.contains { $0.hasPrefix("Before delivery, please clear") && $0.hasSuffix("even in cool weather.") })
        XCTAssertTrue(paragraphs.contains { $0.hasPrefix("Terms: deposits are refundable") && $0.hasSuffix("refers to no real business.") })

        // The address is short lines, not a paragraph: each stays a line, and
        // they stay together.
        let lines = texts(document) { $0 == .line }
        for line in ["Jordan Example", "88 Willow Court, Apt 3B", "Riverton, OR 97001", "Kind regards,", "Page 1 of 1"] {
            XCTAssertTrue(lines.contains(line), line)
        }
        XCTAssertTrue(markdown.contains("Jordan Example  \n88 Willow Court, Apt 3B  \nRiverton, OR 97001\n"), markdown)
        XCTAssertTrue(document.plainText.contains("Jordan Example\n88 Willow Court, Apt 3B\nRiverton, OR 97001\n\n"))

        // Reading order: heading, paragraph, table, paragraph, list, sign-off.
        let order = ["Northfield Garden Supply", "Thank you for your order", "| Item |", "Before delivery",
                     "- Bring the pots", "Kind regards,", "Terms: deposits", "Page 1 of 1"]
        var from = markdown.startIndex
        for part in order {
            guard let found = markdown.range(of: part, range: from..<markdown.endIndex) else {
                return XCTFail("\(part) is missing or out of order:\n" + markdown)
            }
            from = found.upperBound
        }
    }

    func testLetterReadsTheSameWithoutThePageShape() {
        // The app does not pass the page's width over height; it is guessed.
        XCTAssertEqual(TextLayout.read(LayoutFixtures.letter), letter())
    }

    func testTableRowsReadAsOneLineAreCutIntoCells() {
        let cases: [(String, (Int) -> Bool)] = [
            ("the header", { $0 == 0 }),
            ("the total", { $0 == 6 }),
            ("odd rows", { $0 % 2 == 1 }),
            ("even rows", { $0 % 2 == 0 }),
            ("all but two", { $0 != 2 && $0 != 3 }),
        ]
        for (name, which) in cases {
            let document = TextLayout.read(letterWithRowsAsOneLine(which), aspect: LayoutFixtures.letterAspect)
            XCTAssertEqual(document.firstTable?.rows, letterTable, name + ":\n" + document.plainText)
        }
    }

    func testTableReadWhollyAsLinesStaysLines() {
        // With every row one piece there are no columns to see. The rows must
        // at least stay rows, not run together as a paragraph would.
        let pieces = letterWithRowsAsOneLine { _ in true }
        let document = TextLayout.read(pieces, aspect: LayoutFixtures.letterAspect)
        XCTAssertNil(document.firstTable)
        let lines = texts(document) { $0 == .line }
        for row in letterTable {
            let line = row.filter { !$0.isEmpty }.joined(separator: " ")
            XCTAssertTrue(lines.contains(line), line + "\n" + document.plainText)
        }
        XCTAssertEqual(words(document.plainText), words(pieces.map { $0.text }.joined(separator: " ")))
    }

    func testTiltedAndWavyRowsStillMakeTheTable() {
        // A page a degree or two askew, with rows that rise and fall by a
        // sixth of a line height.
        for (degrees, wave) in [(1.5, 0.002), (-1.5, 0.002), (2.0, 0.0), (-2.0, 0.0), (0.5, 0.004), (-1.0, 0.004)] {
            let slope = tan(degrees * .pi / 180)
            let pieces = LayoutFixtures.letter.map { piece -> Piece in
                var moved = piece
                moved.y += slope * piece.x * LayoutFixtures.letterAspect + wave * sin(piece.x * 14)
                return moved
            }
            let document = TextLayout.read(pieces, aspect: LayoutFixtures.letterAspect)
            XCTAssertEqual(document.firstTable?.rows, letterTable,
                           "\(degrees) degrees, wave \(wave):\n" + document.plainText)
            let items = document.blocks.filter {
                if case .listItem = $0.kind { return true }
                return false
            }
            XCTAssertEqual(items.count, 3, "\(degrees) degrees, wave \(wave)")
            XCTAssertEqual(texts(document) { $0 == .paragraph }.count, 3, "\(degrees) degrees, wave \(wave)")
        }
    }

    // MARK: the other sheet

    func testSmallRuledTable() {
        for aspect in [LayoutFixtures.sheetDAspect, nil] {
            let document = TextLayout.read(LayoutFixtures.fineTable, aspect: aspect)
            guard let table = document.firstTable else {
                return XCTFail("no table found:\n" + document.plainText)
            }
            // As Tesseract read it: "item", "Kembie" and "Lome" are its mistakes.
            XCTAssertEqual(table.rows, [
                ["item", "Qty", "Unit", "Amount", "Code"],
                ["Hume", "261", "68.60", "3361.63", "XK-78854"],
                ["Kembie", "286", "12.61", "4392.65", "RQ-16247"],
                ["Farrow", "176", "39.19", "6080.75", "GQ-19969"],
                ["Galt", "29", "9.38", "329.14", "KL-97864"],
                ["Farrow", "457", "38.85", "7345.30", "WN-95283"],
                ["Hume", "382", "24.68", "8114.43", "BR-33240"],
                ["Lome", "48", "48.04", "7869.60", "TT-20631"],
            ], document.plainText)
            XCTAssertTrue(table.hasHeader)
            // The label above it is not a row of it.
            XCTAssertEqual(document.blocks.first?.text, "6b TABLE, 0.15 mm RULES, 7 pt")
        }
    }

    func testReceiptPricesAreAColumnOnTheRight() {
        let document = TextLayout.read(LayoutFixtures.receipt, aspect: LayoutFixtures.sheetDAspect)
        guard let table = document.firstTable else {
            return XCTFail("no table found:\n" + document.plainText)
        }
        XCTAssertEqual(table.alignments, [.left, .right])
        XCTAssertEqual(table.rows.count, 13, document.plainText)
        XCTAssertTrue(table.rows.contains(["06 COFFEE BEANS 340G", "11.99"]))
        XCTAssertTrue(table.rows.contains(["SUBTOTAL", "53.70"]))
        // Its first row has digits, so it is not a header: Markdown gets an
        // empty one.
        XCTAssertFalse(table.hasHeader)
        XCTAssertTrue(document.markdown.contains("|  |  |\n| --- | ---: |\n| Date 11/09/2026 |"), document.markdown)
        // Plain text: prices end in one column.
        XCTAssertTrue(document.plainText.contains("""
            05 TOMATO VINE KG                 2.86
            06 COFFEE BEANS 340G             11.99
            07 DISH SOAP                      3.15
            """), document.plainText)
        // The shop's name and address above stay lines, in order.
        XCTAssertEqual(Array(document.blocks.prefix(3)).map { $0.text },
                       ["PINEBROOK MARKET #0417", "2290 Alder Street, Riverton OF", "Tel (555) 013-7742"])
    }

    // MARK: nothing lost

    func testEveryWordIsKept() {
        let pages: [(String, [Piece])] = [
            ("letter", LayoutFixtures.letter),
            ("fine table", LayoutFixtures.fineTable),
            ("receipt", LayoutFixtures.receipt),
            ("crumpled", LayoutFixtures.crumpled),
            ("everything at once", LayoutFixtures.letter + LayoutFixtures.fineTable + LayoutFixtures.receipt
                + LayoutFixtures.crumpled),
        ]
        for (name, pieces) in pages {
            let document = TextLayout.read(pieces)
            let given = words(pieces.map { $0.text }.joined(separator: " "))
            XCTAssertEqual(words(document.plainText), given, name)
            let table = document.blocks.map { $0.text }.joined(separator: "\n")
            XCTAssertEqual(words(table), given, name)
        }
    }

    func testCrumpledPageIsLeftAsLines() {
        // Little was read and the boxes are poor. Nothing here should be
        // taken for a table or run together.
        let document = TextLayout.read(LayoutFixtures.crumpled)
        XCTAssertNil(document.firstTable, document.plainText)
        XCTAssertTrue(document.plainText.contains("Blueberry, Northland, 2 gal\n"), document.plainText)
    }

    // MARK: small made-up pages

    /// A line of ordinary print at a place on a made-up page 0.77 as wide as
    /// it is tall.
    private func line(_ text: String, _ x: Double, _ y: Double, height: Double = 0.012) -> Piece {
        Piece(text: text, x: x, y: y, width: Double(text.count) * 0.0115 * height / 0.012, height: height)
    }

    private func read(_ pieces: [Piece]) -> TextLayout.Document {
        TextLayout.read(pieces, aspect: 0.77)
    }

    func testNumberedListWithHangingLine() {
        let document = read([
            line("1. First item that is long enough to wrap onto the next line of the", 0.1, 0.10),
            line("page and ends here.", 0.135, 0.118),
            line("2. Second item.", 0.1, 0.136),
            line("3. Third item.", 0.1, 0.154),
        ])
        XCTAssertEqual(document.blocks.map { $0.kind }, [
            .listItem(marker: "1.", ordered: true),
            .listItem(marker: "2.", ordered: true),
            .listItem(marker: "3.", ordered: true),
        ])
        XCTAssertEqual(document.markdown, """
            1. First item that is long enough to wrap onto the next line of the page and ends here.
            2. Second item.
            3. Third item.

            """)
        XCTAssertEqual(document.plainText, document.markdown)
    }

    func testWordBrokenAtLineEndIsClosedUp() {
        let document = read([
            line("This paragraph has a line that goes on to the margin and ends with a hyphen-", 0.1, 0.10),
            line("ated word and then stops.", 0.1, 0.118),
        ])
        XCTAssertEqual(document.blocks.map { $0.kind }, [.paragraph])
        XCTAssertTrue(document.plainText.contains("with a hyphen-ated word and"))
    }

    /// Joining lines never deletes a character: a hyphen at a line's end stays.
    func testHyphenAtLineEndIsKept() {
        let document = read([
            line("This paragraph has a line that goes on to the margin and speaks of a well-", 0.1, 0.10),
            line("known rule and then stops.", 0.1, 0.118),
        ])
        XCTAssertEqual(document.blocks.map { $0.kind }, [.paragraph])
        XCTAssertTrue(document.plainText.contains("a well-known rule"), document.plainText)
        XCTAssertFalse(document.plainText.contains("wellknown"))
        XCTAssertTrue(document.markdown.contains("a well-known rule"), document.markdown)
    }

    func testTwoLinesInTwoPiecesAreNotATable() {
        let document = read([
            line("Date 3 May", 0.1, 0.10), line("Page 2", 0.7, 0.10),
            line("Ref 2231", 0.1, 0.118), line("Copy", 0.7, 0.118),
        ])
        XCTAssertNil(document.firstTable)
        XCTAssertEqual(document.plainText, "Date 3 May   Page 2\nRef 2231   Copy\n")
    }

    func testPiecesOnARowKeepTheirOrder() {
        // Given out of order, and a little off level.
        let document = read([line("right", 0.7, 0.10), line("left", 0.1, 0.10), line("middle", 0.4, 0.101)])
        XCTAssertEqual(document.plainText, "left   middle   right\n")
    }

    func testRightAlignedNumbersWithoutAHeader() {
        func price(_ text: String, _ y: Double) -> Piece {
            line(text, 0.8 - Double(text.count) * 0.0115, y)
        }
        let document = read([
            line("Apples", 0.1, 0.10), price("3.50", 0.10),
            line("Pears and plums", 0.1, 0.118), price("12.00", 0.118),
            line("Figs", 0.1, 0.136), price("120.25", 0.136),
        ])
        XCTAssertEqual(document.firstTable?.alignments, [.left, .right])
        XCTAssertEqual(document.plainText, """
            Apples             3.50
            Pears and plums   12.00
            Figs             120.25

            """)
        XCTAssertEqual(document.markdown, """
            |  |  |
            | --- | ---: |
            | Apples | 3.50 |
            | Pears and plums | 12.00 |
            | Figs | 120.25 |

            """)
    }

    func testMarkdownMarksInTheTextAreEscaped() {
        let document = read([
            line("# not a heading", 0.1, 0.10),
            line("+ plus", 0.1, 0.20),
            line("a | b", 0.1, 0.30), line("c", 0.5, 0.30), line("d", 0.7, 0.30),
            line("e | f", 0.1, 0.318), line("g", 0.5, 0.318), line("h", 0.7, 0.318),
        ])
        XCTAssertEqual(document.markdown, """
            \\# not a heading

            \\+ plus

            | a \\| b | c | d |
            | --- | --- | --- |
            | e \\| f | g | h |

            """)
        // Plain text is left as it was read.
        XCTAssertTrue(document.plainText.hasPrefix("# not a heading\n\n+ plus\n\na | b  c  d\n"))
    }

    func testEmptyAndBrokenInput() {
        XCTAssertEqual(TextLayout.read([]).blocks.count, 0)
        XCTAssertEqual(TextLayout.read([]).markdown, "")
        let odd = [
            Piece(text: "   ", x: 0.1, y: 0.1, width: 0.2, height: 0.01),
            Piece(text: "no box", x: 0.1, y: 0.2, width: 0, height: 0),
            Piece(text: "not a number", x: .nan, y: 0.3, width: 0.2, height: 0.01),
            Piece(text: "kept", x: 0.1, y: 0.4, width: 0.05, height: 0.01),
        ]
        // Text without a box is not lost: it follows what could be placed.
        XCTAssertEqual(TextLayout.read(odd).plainText, "kept\n\nno box\n\nnot a number\n")
    }
}
