// Every kind of file the app saves or shares, made from a made-up document and
// opened again: the pages in it, their size, the way up, the look and the words.

import PDFKit
import UIKit
import XCTest
@testable import FlatScanCapture

final class ExportTests: ExportTestCase {
    private func openPDF(_ url: URL, pages: Int,
                         file: StaticString = #filePath, line: UInt = #line) throws -> PDFDocument {
        let pdf = try XCTUnwrap(PDFDocument(url: url), file: file, line: line)
        XCTAssertEqual(pdf.pageCount, pages, file: file, line: line)
        return pdf
    }

    /// Three pages of three sizes: one column, two columns read straight across, and one on its side.
    private func threePages() throws -> [DocumentPage] {
        try makePage("a", width: 340, height: 440, dpi: 40, lines: Self.notes.reversed())
        try makePage("b", width: 425, height: 550, dpi: 50, lines: Self.columnsAcross)
        try makePage("c", width: 300, height: 200, dpi: 50, lines: [Self.notes[3]])
        return ["a", "b", "c"].map { madePage($0) }
    }

    // MARK: PDF

    func testAPDFHasEveryPageInOrderAtItsSizeWithItsWordsUnseenInPlace() throws {
        let result = try export(.pdf, makeDocument("Garden papers", threePages()))
        XCTAssertNil(result.note)
        let pdf = try openPDF(onlyFile(result, named: "Garden papers.pdf"), pages: 3)
        let pages = try (0..<3).map { try XCTUnwrap(pdf.page(at: $0)) }
        try assertPage(pages[0], width: 612, height: 792, "page 1")
        try assertPage(pages[1], width: 612, height: 792, "page 2")
        try assertPage(pages[2], width: 432, height: 288, "page 3")
        // However the lines were saved, they are written column by column.
        try assertText(pages[0], Self.notes)
        try assertText(pages[1], Self.leftColumn + Self.rightColumn)
        try assertText(pages[2], [Self.notes[3]])
    }

    /// Set as one glyph, "fi" had no letters behind it: "first" was found as "rst".
    func testWordsWithFiAndFlAreFoundInAPDF() throws {
        try makePage("a", width: 340, height: 440, lines: Self.notes)
        let pdf = try openPDF(onlyFile(export(.pdf, makeDocument("Notes", [madePage("a")])), named: "Notes.pdf"), pages: 1)
        for word in ["first", "five", "office", "flower"] {
            XCTAssertEqual(pdf.findString(word, withOptions: .literal).map(\.string), [word], pdf.string ?? "no text")
        }
        let page = try XCTUnwrap(pdf.page(at: 0))
        // PDFKit takes a ligature apart; not every reader does. So each letter is written as itself.
        let codes = try XCTUnwrap(WrittenText.read(page)).pieces.reduce(0) { $0 + $1.codes }
        let letters = Self.notes.reduce(0) { $0 + $1.text.count }
        XCTAssertTrue(codes == letters || codes == 2 * letters, "\(codes) bytes of codes for \(letters) letters")
    }

    /// The page screen's own "PDF": that page alone, in its look.
    func testAPDFOfOnePageAsTheScreenSharesIt() throws {
        let folder = try makePage("a", lines: Self.notes)
        var made: URL??
        SearchablePDF.makeShareFile(captureFolder: folder, name: "a", look: .greyscale) { made = .some($0) }
        waitUntil("the PDF", seconds: 60) { made != nil }
        let url = try XCTUnwrap(made ?? nil)
        XCTAssertEqual(url.lastPathComponent, "a.pdf")
        let pdf = try openPDF(url, pages: 1)
        let page = try XCTUnwrap(pdf.page(at: 0))
        try assertPage(page, width: 360, height: 504, grey: true)
        try assertText(page, Self.notes)
    }

    // MARK: Pictures

    func testJPEGsAndPNGsAreOnePictureAPageInOrder() throws {
        let document = makeDocument("Garden papers", try threePages())
        for (kind, ending, type) in [(ExportKind.jpegs, "jpg", "public.jpeg"), (.pngs, "png", "public.png")] {
            let result = try export(kind, document)
            XCTAssertNil(result.note)
            XCTAssertEqual(result.urls.map(\.lastPathComponent), (1...3).map { "Garden papers-0\($0).\(ending)" })
            let pictures = try result.urls.map { try opened($0) }
            XCTAssertEqual(pictures.map(\.type), [type, type, type])
            XCTAssertEqual(pictures.map(\.width), [340, 425, 300])
            XCTAssertEqual(pictures.map(\.height), [440, 550, 200])
            for (index, picture) in pictures.enumerated() {
                XCTAssertEqual(picture.orientation, 1)
                XCTAssertFalse(picture.isGrey)
                try assertUpright(picture.shown, "\(ending) \(index + 1)")
            }
        }
    }

    /// The resolution other programs read, and print by: BACKLOG F28. The flattener
    /// gives whole numbers only: 300, or less for a sheet too big for that.
    func testPicturesSayTheirResolution() throws {
        let sizes = [("a", 300.0), ("b", 287.0), ("c", 72.0)]
        for (capture, dpi) in sizes { try makePage(capture, dpi: dpi) }
        for (look, wanted) in [(ScanLook.original, sizes), (.clean, [sizes[1]])] {
            let document = makeDocument("Sizes", wanted.map { madePage($0.0) }, look: look)
            for kind in [ExportKind.jpegs, .pngs] {
                let found = try export(kind, document).urls.map { try opened($0) }
                XCTAssertEqual(found.count, wanted.count)
                for (one, page) in zip(found, wanted) {
                    XCTAssertEqual(try XCTUnwrap(one.dpi, "\(kind), \(look): no resolution in \(one.start)"), page.1,
                                   accuracy: 0.05, "\(kind), \(look)")
                    // A JPEG says it twice, and programs differ in which they read.
                    XCTAssertEqual(one.places, kind == .jpegs ? 2 : 1, one.start)
                }
            }
            let pdf = try openPDF(onlyFile(export(.pdf, document), named: "Sizes.pdf"), pages: wanted.count)
            for (index, page) in wanted.enumerated() {
                let size = pageSize(try XCTUnwrap(pdf.page(at: index)))
                XCTAssertEqual(size.width, 200 / page.1 * 72, accuracy: 0.05)
                XCTAssertEqual(size.height, 280 / page.1 * 72, accuracy: 0.05)
            }
        }
    }

    // MARK: Turned pages

    private let turnedLines = [ExportTestCase.line("Read this page the long way", x: 0.1, y: 0.4, height: 0.03),
                               ExportTestCase.line("now that it has been turned", x: 0.1, y: 0.5, height: 0.03)]

    func testAPageTurnedByHandIsSavedAsItNowStands() throws {
        for capture in ["a", "b"] { try makePage(capture, lines: Self.notes) }
        let session = openedAgain()
        let id = try scannedDocument(session, ["a", "b"])
        finishMaking(session, "a")
        finishMaking(session, "b")
        session.rename(id, to: "Turned")
        var steps = 0
        let watch = NotificationCenter.default.addObserver(forName: PageTurn.didChange, object: nil, queue: .main) { _ in steps += 1 }
        defer { NotificationCenter.default.removeObserver(watch) }
        session.turnPage(try target(session, id, "b"), clockwise: true)
        waitUntil("the turn", seconds: 60) { steps == 2 }
        // The page has no word drawn on it, so the reading after the turn found none.
        try saveReading(turnedLines, in: DocumentStore.captureFolder("b"))
        let document = try XCTUnwrap(session.document(id))

        let pdf = try openPDF(onlyFile(export(.pdf, document), named: "Turned.pdf"), pages: 2)
        try assertPage(try XCTUnwrap(pdf.page(at: 0)), width: 360, height: 504)
        let turned = try XCTUnwrap(pdf.page(at: 1))
        XCTAssertEqual(pageSize(turned).width, 504, accuracy: 0.5)
        XCTAssertEqual(pageSize(turned).height, 360, accuracy: 0.5)
        XCTAssertEqual(turned.rotation, 0)
        XCTAssertTrue(try isDark(picture(of: turned), x: 0.97, y: 0.03))
        XCTAssertFalse(try isDark(picture(of: turned), x: 0.03, y: 0.03))
        try assertText(turned, turnedLines)

        for kind in [ExportKind.jpegs, .pngs] {
            let pictures = try export(kind, document).urls.map { try opened($0) }
            XCTAssertEqual(pictures.map(\.width), [200, 280])
            XCTAssertEqual(pictures.map(\.height), [280, 200])
            XCTAssertEqual(pictures.map(\.orientation), [1, 1])
            XCTAssertTrue(try isDark(pictures[1].shown, x: 0.97, y: 0.03))
            XCTAssertFalse(try isDark(pictures[1].shown, x: 0.03, y: 0.03))
            XCTAssertEqual(try XCTUnwrap(pictures[1].dpi, pictures[1].start), 40, accuracy: 0.05)
        }
    }

    /// The first versions left the picture on its side and wrote down the turn it needs.
    func testAPageLeftOnItsSideByAnOlderVersionIsSavedUpright() throws {
        let folder = try makePage("a")
        XCTAssertTrue(PageTurn.turnFile(folder.appendingPathComponent(FlattenFiles.flattened), quarterTurnsClockwise: 3))
        try saveReading(Self.notes, in: folder, turns: 1)
        let document = makeDocument("Old", [madePage("a")])

        let pdf = try openPDF(onlyFile(export(.pdf, document), named: "Old.pdf"), pages: 1)
        let page = try XCTUnwrap(pdf.page(at: 0))
        try assertPage(page, width: 360, height: 504)
        try assertText(page, Self.notes)

        let jpeg = try opened(onlyFile(export(.jpegs, document), named: "Old.jpg"))
        XCTAssertEqual([jpeg.width, jpeg.height, jpeg.orientation], [280, 200, 6])
        try assertUpright(jpeg.shown, "jpg")
        // Not every program obeys the mark in a PNG: its pixels are turned.
        let png = try opened(onlyFile(export(.pngs, document), named: "Old.png"))
        XCTAssertEqual([png.width, png.height, png.orientation], [200, 280, 1])
        try assertUpright(png.shown, "png")
        for picture in [jpeg, png] { XCTAssertEqual(try XCTUnwrap(picture.dpi, picture.start), 40, accuracy: 0.05) }
    }

    // MARK: Looks, and the picture chosen

    func testPagesAreSavedInTheirLooks() throws {
        for capture in ["a", "b", "c"] { try makePage(capture, lines: Self.notes) }
        let pages = [madePage("a"), madePage("b", look: .original), madePage("c", look: .blackAndWhite)]
        let document = makeDocument("Looks", pages, look: .greyscale)
        let grey = [true, false, true]

        let result = try export(.pdf, document)
        XCTAssertNil(result.note)
        let pdf = try openPDF(onlyFile(result, named: "Looks.pdf"), pages: 3)
        for index in 0..<3 {
            let page = try XCTUnwrap(pdf.page(at: index))
            try assertPage(page, width: 360, height: 504, grey: grey[index], "page \(index + 1)")
            try assertText(page, Self.notes)
        }
        for kind in [ExportKind.jpegs, .pngs] {
            let pictures = try export(kind, document).urls.map { try opened($0) }
            // One grey channel, not three equal ones.
            XCTAssertEqual(pictures.map(\.isGrey), grey)
            XCTAssertEqual(pictures.map(\.width), [200, 200, 200])
            for (index, picture) in pictures.enumerated() {
                try assertUpright(picture.shown, grey: grey[index], "\(kind) \(index + 1)")
            }
        }
    }

    func testALookThatCannotBeMadeIsSaid() throws {
        try makePage("a")
        try FileManager.default.createDirectory(at: AppFolders.caches, withIntermediateDirectories: true)
        // A file where the looks' folder should be: none can be kept.
        try Data().write(to: LookStore.root)
        let result = try export(.jpegs, makeDocument("Look", [madePage("a", look: .greyscale)]))
        XCTAssertEqual(result.note, "Page 1 was saved without its look.")
        try assertUpright(try opened(onlyFile(result, named: "Look.jpg")).shown)
    }

    /// Page 1 as its photo, stored as the sensor has it, on its side; page 2 as its plain picture.
    func testAPageSavedAsPhotoOrPlain() throws {
        for capture in ["a", "b"] { try makePage(capture, lines: Self.notes) }
        let first = DocumentStore.captureFolder("a"), second = DocumentStore.captureFolder("b")
        let photo = first.appendingPathComponent("image_0000.jpg")
        try drawn(width: 240, height: 320).write(to: photo)
        XCTAssertTrue(PageTurn.turnFile(photo, quarterTurnsClockwise: 3))
        try Data(UIScreensSample.summaryJSON
            .replacingOccurrences(of: "\"quarterTurnsClockwise\": 0", with: "\"quarterTurnsClockwise\": 1").utf8)
            .write(to: first.appendingPathComponent(FlattenFiles.summary))
        try drawPage(at: second.appendingPathComponent(FlattenFiles.plain), width: 220, height: 300, dpi: 40)
        let document = makeDocument("Chosen", [madePage("a", picture: .photo), madePage("b", picture: .plain)], look: .greyscale)

        let result = try export(.pdf, document)
        XCTAssertEqual(result.note, "Pages 1, 2 are saved as Plain or Photo, so their text cannot be searched.")
        let pdf = try openPDF(onlyFile(result, named: "Chosen.pdf"), pages: 2)
        // A photo does not know its size: 8.5 inches across. No look is laid on it.
        try assertPage(try XCTUnwrap(pdf.page(at: 0)), width: 612, height: 816, "photo")
        try assertPage(try XCTUnwrap(pdf.page(at: 1)), width: 396, height: 540, grey: true, "plain")
        // The words lie elsewhere on these pictures.
        XCTAssertEqual((pdf.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines), "")

        for (kind, stored) in [(ExportKind.jpegs, [320, 240, 6]), (.pngs, [240, 320, 1])] {
            let pictures = try export(kind, document).urls.map { try opened($0) }
            XCTAssertEqual([pictures[0].width, pictures[0].height, pictures[0].orientation], stored)
            XCTAssertEqual([pictures[1].width, pictures[1].height, pictures[1].orientation], [220, 300, 1])
            try assertUpright(pictures[0].shown, "photo")
            try assertUpright(pictures[1].shown, grey: true, "plain")
        }
        let text = try export(.text, document)
        XCTAssertNil(text.note)
        XCTAssertTrue(try String(contentsOf: onlyFile(text, named: "Chosen.txt"), encoding: .utf8).contains(Self.notes[1].text))
    }

    // MARK: A book

    func testABooksTwoPagesAreSavedLeftThenRightInTheirPlace() throws {
        try makePage("a", lines: [Self.notes[0]])
        try makePage("c", lines: [Self.notes[3]])
        // The whole spread, then its two pages, of different widths.
        let whole = try makePage("b", width: 410, height: 280, lines: Self.columnsAcross)
        try Data(UIScreensSample.spreadSummaryJSON.utf8).write(to: whole.appendingPathComponent(FlattenFiles.summary))
        try makePage("b", width: 190, height: 280, lines: Self.leftColumn, part: 0)
        try makePage("b", width: 220, height: 280, lines: [Self.notes[1], Self.notes[2]], part: 1)
        let session = openedAgain()
        let id = try scannedDocument(session, ["a", "b", "c"])
        for capture in ["a", "b", "c"] { finishMaking(session, capture) }
        session.rename(id, to: "Book")
        let right = try XCTUnwrap(session.document(id)?.pages.first { $0.spreadPage == 1 })
        session.setLook(.greyscale, for: PageTarget(documentID: id, pageID: right.id))
        let document = try XCTUnwrap(session.document(id))

        let pdf = try openPDF(onlyFile(export(.pdf, document), named: "Book.pdf"), pages: 4)
        let pages = try (0..<4).map { try XCTUnwrap(pdf.page(at: $0)) }
        for (index, width) in [360.0, 342, 396, 360].enumerated() {
            try assertPage(pages[index], width: width, height: 504, grey: index == 2, "page \(index + 1)")
        }
        try assertText(pages[1], Self.leftColumn)
        try assertText(pages[2], [Self.notes[1], Self.notes[2]])

        for kind in [ExportKind.jpegs, .pngs] {
            let pictures = try export(kind, document).urls.map { try opened($0) }
            XCTAssertEqual(pictures.map(\.width), [200, 190, 220, 200])
            XCTAssertEqual(pictures.map(\.isGrey), [false, false, true, false])
        }
        let text = try String(contentsOf: onlyFile(export(.text, document), named: "Book.txt"), encoding: .utf8)
        XCTAssertEqual(text, """
            --- Page 1 ---

            \(Self.notes[0].text)

            --- Page 2 ---

            \(Self.leftColumn.map(\.text).joined(separator: "\n"))

            --- Page 3 ---

            \(Self.notes[1].text)
            \(Self.notes[2].text)

            --- Page 4 ---

            \(Self.notes[3].text)

            """)
    }

    // MARK: Text

    func testTextIsInReadingOrderPageByPage() throws {
        let document = makeDocument("Garden papers", try threePages())
        let text = try export(.text, document)
        XCTAssertNil(text.note)
        XCTAssertEqual(try String(contentsOf: onlyFile(text, named: "Garden papers.txt"), encoding: .utf8), """
            --- Page 1 ---

            \(Self.notes.map(\.text).joined(separator: "\n"))

            --- Page 2 ---

            \(Self.leftColumn.map(\.text).joined(separator: "\n"))

            \(Self.rightColumn.map(\.text).joined(separator: "\n"))

            --- Page 3 ---

            \(Self.notes[3].text)

            """)

        // One page has no page marks.
        let one = try export(.text, makeDocument("One", [madePage("a")]))
        XCTAssertEqual(try String(contentsOf: onlyFile(one, named: "One.txt"), encoding: .utf8),
                       Self.notes.map(\.text).joined(separator: "\n") + "\n")
    }

    func testMarkdownKeepsTheShapeOfThePage() throws {
        let result = try export(.markdown, makeDocument("Garden papers", threePages()))
        XCTAssertNil(result.note)
        let text = try String(contentsOf: onlyFile(result, named: "Garden papers.md"), encoding: .utf8)
        // A heading, and lines that run on joined to one paragraph.
        XCTAssertTrue(text.hasPrefix("""
            <!-- Page 1 -->

            # \(Self.notes[0].text)

            \(Self.notes[1].text) \(Self.notes[2].text)

            \(Self.notes[3].text)

            <!-- Page 2 -->

            \(Self.leftColumn[0].text)
            """), text)
        // The second column after the first, as one paragraph; then the last page.
        XCTAssertTrue(text.hasSuffix("""
            \(Self.leftColumn[5].text)

            \(Self.rightColumn.map(\.text).joined(separator: " "))

            <!-- Page 3 -->

            \(Self.notes[3].text)

            """), text)
    }

    func testPagesWithoutTextAreSaidAndNoTextAtAllMakesNoFile() throws {
        try makePage("a", lines: Self.notes)
        try makePage("b")
        try makePage("c", lines: [Self.line(" ", x: 0.1, y: 0.1)])
        for kind in [ExportKind.text, .markdown] {
            let some = try export(kind, makeDocument("Some", [madePage("a"), madePage("b"), madePage("c")]))
            XCTAssertEqual(some.urls.count, 1)
            XCTAssertEqual(some.note, "Pages 2, 3 had no text.")
            // Page headings alone are not text.
            let none = try export(kind, makeDocument("None", [madePage("b"), madePage("c")]))
            XCTAssertEqual(none.urls, [])
            XCTAssertEqual(none.note, "No text was read from these pages.")
        }
    }

    // MARK: Pages that cannot be saved

    /// Page 2's picture is damaged and page 3's scan is gone.
    func testPagesLeftOutAreNamed() throws {
        for capture in ["a", "b", "d"] { try makePage(capture, lines: Self.notes) }
        try Data("not a picture".utf8).write(to: DocumentStore.captureFolder("b").appendingPathComponent(FlattenFiles.flattened))
        let document = makeDocument("Gaps", ["a", "b", "c", "d"].map { madePage($0) })
        let note = "Page 3 has no flattened picture and was left out. Page 2 could not be made and is missing from the export."

        let pdf = try export(.pdf, document)
        XCTAssertEqual(pdf.note, note)
        _ = try openPDF(onlyFile(pdf, named: "Gaps.pdf"), pages: 2)
        for (kind, ending) in [(ExportKind.pngs, "png"), (.jpegs, "jpg")] {
            let result = try export(kind, document)
            XCTAssertEqual(result.note, note, ending)
            // Each keeps its page's number.
            XCTAssertEqual(result.urls.map(\.lastPathComponent), ["Gaps-01.\(ending)", "Gaps-04.\(ending)"])
        }

        // Nothing to save: no file, and why.
        let damaged = makeDocument("Damaged", [madePage("b")])
        for (kind, words) in [(ExportKind.pdf, "The PDF could not be made."), (.pngs, "The pictures could not be made."),
                              (.jpegs, "The pictures could not be made.")] {
            let result = try export(kind, damaged)
            XCTAssertEqual(result.urls, [])
            XCTAssertEqual(result.note, words)
        }
        let gone = try export(.pdf, makeDocument("Gone", [madePage("c")]))
        XCTAssertEqual(gone.urls, [])
        XCTAssertEqual(gone.note, "No page has a flattened picture yet, so there is nothing to save.")
    }

    /// Select, then Share PDFs: one file a document, and what is not in them.
    func testSharingSeveralDocumentsSaysWhatIsLeftOut() throws {
        for capture in ["a", "b"] { try makePage(capture, lines: Self.notes) }
        let documents = [makeDocument("First", [madePage("a")]), makeDocument("Second", [madePage("gone"), madePage("b")]),
                         makeDocument("Third", [madePage("gone")])]
        var made: ExportResult?
        DocumentExporter.makePDFs(of: documents) { made = $0 }
        waitUntil("the PDFs", seconds: 60) { made != nil }
        let result = try XCTUnwrap(made)
        XCTAssertEqual(result.urls.map(\.lastPathComponent), ["First.pdf", "Second.pdf"])
        for url in result.urls { _ = try openPDF(url, pages: 1) }
        XCTAssertEqual(result.note, "“Second”: Page 1 has no flattened picture and was left out. "
            + "1 document has no flattened page yet and was left out.")
    }

    // MARK: Names

    func testFilesAreNamedAfterTheDocument() throws {
        XCTAssertEqual(DocumentExporter.fileName("Letters to Ada"), "Letters to Ada")
        XCTAssertEqual(DocumentExporter.fileName("Bills 3/4: \"May\"?"), "Bills 3 4   May")
        XCTAssertEqual(DocumentExporter.fileName(".hidden. "), "hidden")
        XCTAssertEqual(DocumentExporter.fileName(" / "), "Scan")
        XCTAssertEqual(DocumentExporter.fileName(String(repeating: "a", count: 200)).count, 80)

        try makePage("a")
        let one = makeDocument("Bills 3/4", [madePage("a")])
        let first = try onlyFile(export(.jpegs, one), named: "Bills 3 4.jpg")
        let second = try onlyFile(export(.pngs, one), named: "Bills 3 4.png")
        // An export takes the last one's files away.
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }
}
