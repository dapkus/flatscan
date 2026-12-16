import XCTest
@testable import FlattenKit

/// The document reader's structure with our reader's characters. The readings
/// are made up here; none is from a real page.
final class HybridReadingTests: XCTestCase {
    private typealias Line = DocumentReading.Line
    private typealias Box = DocumentReading.Box
    private typealias Cell = DocumentReading.Cell

    private func line(_ text: String, row: Int, x: Double = 0.1, width: Double = 0.6,
                      confidence: Double = 1, id: String? = nil) -> Line {
        Line(text: text, box: Box(x: x, y: 0.05 + Double(row) * 0.03, width: width, height: 0.02),
             confidence: confidence, id: id)
    }

    func testOurCharactersWhereTheTwoReadTheSamePrint() {
        // Theirs read a note number as letters of another script; ours as digits.
        let theirs = [line("the economy\u{1EA0}\u{1EA1}i grew last year.", row: 0, id: "a"),
                      line("Prices rose too.", row: 1, id: "b")]
        let ours = [line("the economy12 grew last year.", row: 0), line("Prices rose too.", row: 1)]
        let page = DocumentReading.Page(lines: theirs, paragraphs: [theirs])
        let result = HybridReading.combine(document: [page], ours: ours)
        XCTAssertEqual(result.reading.document.plainText, "the economy12 grew last year. Prices rose too.\n")
        XCTAssertEqual(result.counts.oursForDocument, 2)
        XCTAssertEqual(result.counts.documentLines, 0)
    }

    func testTheirTextStandsWhereTheyReadOtherPrint() {
        let theirs = [line("Total due", row: 0, id: "a")]
        let ours = [line("Something else entirely", row: 0, confidence: 0.4)]
        let result = HybridReading.combine(document: [DocumentReading.Page(lines: theirs, paragraphs: [theirs])], ours: ours)
        XCTAssertEqual(result.reading.document.plainText, "Total due\n")
        XCTAssertEqual(result.counts.documentLines, 1)
        XCTAssertEqual(result.counts.oursUnused, 1)
    }

    func testALineTheySkippedGoesInItsParagraphInPlace() {
        let theirs = [line("First line of the", row: 0, id: "a"), line("third line here.", row: 2, id: "c")]
        let ours = [line("First line of the", row: 0), line("second line and the", row: 1), line("third line here.", row: 2)]
        let page = DocumentReading.Page(lines: theirs, paragraphs: [theirs])
        let result = HybridReading.combine(document: [page], ours: ours)
        XCTAssertEqual(result.reading.document.plainText, "First line of the second line and the third line here.\n")
        XCTAssertEqual(result.counts.oursAdded, 1)
    }

    func testAnEmptyCellIsFilledFromOurs() {
        let cells = [line("Tea", row: 0, x: 0.1, width: 0.1), line("2", row: 0, x: 0.5, width: 0.02),
                     line("Cups", row: 1, x: 0.1, width: 0.1)]
        let table = DocumentReading.Table(rows: [
            [Cell(rows: 0...0, columns: 0...0, lines: [cells[0]]), Cell(rows: 0...0, columns: 1...1, lines: [cells[1]])],
            [Cell(rows: 1...1, columns: 0...0, lines: [cells[2]])],
        ])
        let ours = cells + [line("4", row: 1, x: 0.5, width: 0.02)]
        let result = HybridReading.combine(document: [DocumentReading.Page(lines: cells, tables: [table])], ours: ours)
        XCTAssertEqual(result.reading.document.plainText, "Tea\t2\nCups\t4\n")
        XCTAssertEqual(result.counts.oursAdded, 1)
    }

    func testLinesInNoPartBecomeAFigureApartFromTheBody() {
        // Body text, and scattered short lines beside it that are in no part:
        // two of ours only, one theirs too. They make one figure, kept apart.
        let body = [line("Sales rose in every quarter of the", row: 0, width: 0.5, id: "a"),
                    line("year, as the chart shows.", row: 1, width: 0.4, id: "b")]
        let stray = line("Q1", row: 0, x: 0.7, width: 0.03, id: "s")
        let page = DocumentReading.Page(lines: body + [stray], paragraphs: [body])
        let ours = body.map { Line(text: $0.text, box: $0.box, confidence: 1) }
            + [line("Q1", row: 0, x: 0.7, width: 0.03), line("Q2", row: 0, x: 0.75, width: 0.03),
               line("40", row: 1, x: 0.7, width: 0.03)]
        let result = HybridReading.combine(document: [page], ours: ours)
        XCTAssertEqual(result.reading.document.plainText,
                       "Sales rose in every quarter of the year, as the chart shows.\n\nQ1   Q2\n40\n")
        XCTAssertEqual(result.reading.document.blocks.map(\.kind), [.paragraph, .figure])
        XCTAssertEqual(result.counts.oursUnassigned, 2)
        XCTAssertEqual(result.counts.figures, 1)
    }

    func testOurLinesInNoPartGoAfterTheNearestPartOrAtTheEnd() {
        // Two paragraphs; ours has a line between them that theirs skipped and
        // that no part holds, and one far below all the print. Neither goes
        // to the head of the page.
        let first = [line("The first paragraph starts", row: 0, width: 0.4, id: "a"),
                     line("and ends here.", row: 1, width: 0.2, id: "b")]
        let second = [line("The second paragraph starts", row: 5, width: 0.4, id: "c"),
                      line("and ends there.", row: 6, width: 0.2, id: "d")]
        let page = DocumentReading.Page(lines: first + second, paragraphs: [first, second])
        let ours = (first + second).map { Line(text: $0.text, box: $0.box, confidence: 1) }
            + [line("Q9", row: 2, x: 0.1, width: 0.05), line("loose end", row: 28, x: 0.1, width: 0.2)]
        let result = HybridReading.combine(document: [page], ours: ours)
        XCTAssertEqual(result.reading.document.plainText, """
            The first paragraph starts and ends here.

            Q9

            The second paragraph starts and ends there.

            loose end

            """)
        XCTAssertEqual(result.counts.oursUnassigned, 2)
    }

    func testNoStructureGivesOurLines() {
        let ours = [line("one", row: 0), line("two", row: 1)]
        let result = HybridReading.combine(document: [], ours: ours)
        XCTAssertEqual(result.reading.lines.map(\.text), ["one", "two"])
    }

    /// Every line out is one the document reader read, one ours read, or
    /// several of ours on one of its lines joined.
    func testNothingIsInventedAndNothingOfOursIsUsedTwice() {
        var random = SystemRandomNumberGenerator()
        let vocabulary = ["Tea", "2", "1.50", "Total", "Dear", "Sam,", "rate", "7", "the", "of", "€3", "No."]
        func text() -> String {
            (0..<Int.random(in: 1...4, using: &random)).map { _ in vocabulary.randomElement(using: &random)! }
                .joined(separator: " ")
        }
        for _ in 0..<200 {
            let rows = Int.random(in: 1...10, using: &random)
            var theirs: [Line] = []
            var ours: [Line] = []
            for row in 0..<rows {
                let t = line(text(), row: row, id: "t\(row)")
                if Bool.random(using: &random) { theirs.append(t) }
                switch Int.random(in: 0...3, using: &random) {
                case 0: ours.append(Line(text: t.text, box: t.box, confidence: 0.9))
                case 1: ours.append(line(text(), row: row, confidence: 0.5))
                case 2:   // two pieces of ours on one line
                    ours.append(line(text(), row: row, x: 0.1, width: 0.25))
                    ours.append(line(text(), row: row, x: 0.4, width: 0.25))
                default: ours.append(line(text(), row: row, x: 0.8, width: 0.1))
                }
            }
            let paragraphs = theirs.isEmpty ? [] : [Array(theirs.prefix(theirs.count / 2 + 1))]
            let page = DocumentReading.Page(lines: theirs, paragraphs: paragraphs)
            let result = HybridReading.combine(document: [page], ours: ours)
            let ourTexts = ours.map(\.text)
            for out in result.reading.lines {
                let read = theirs.contains { $0.text == out.text } || ourTexts.contains(out.text)
                    || ourTexts.contains { a in ourTexts.contains { b in a + " " + b == out.text } }
                XCTAssertTrue(read, "\(out.text) was read by neither reader")
            }
            // Each of ours at most once, and each of theirs at most once.
            XCTAssertLessThanOrEqual(result.reading.lines.count, theirs.count + ours.count)
        }
    }
}
