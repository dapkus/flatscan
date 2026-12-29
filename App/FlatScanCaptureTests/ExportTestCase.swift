// What the export tests share: made-up pages with their text, exports made as the
// Save and Share buttons make them, and readers that open the files again.

import CoreText
import ImageIO
import PDFKit
import UIKit
import XCTest
@testable import FlatScanCapture

class ExportTestCase: LibraryTestCase {
    override func tearDownWithError() throws {
        for name in Storage.tempFolderNames {
            try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(name))
        }
        try super.tearDownWithError()
    }

    // MARK: Made-up pages

    /// One column: a heading, a paragraph with "fi", "ffi" and "fl" in it, and one more.
    static let notes = [
        ExportTestCase.line("Garden club notes", x: 0.1, y: 0.08, height: 0.024),
        ExportTestCase.line("The first meeting of the year is held in the office above the", x: 0.1, y: 0.140),
        ExportTestCase.line("flower shop, and it begins at five in the afternoon sharp.", x: 0.1, y: 0.158),
        ExportTestCase.line("Bring a notebook, old gloves and one question for the others.", x: 0.1, y: 0.206),
    ]

    static let leftColumn = [
        "Sow the beans in a warm and sheltered bed once",
        "the nights are mild, two to a hole, and keep the",
        "weaker one only until its first true leaves are out.",
        "Water them early in the day so that the soil has",
        "time to dry before dusk, when the slugs come out",
        "to look for something soft and green to eat.",
    ].enumerated().map { ExportTestCase.line($1, x: 0.06, y: 0.1 + 0.02 * Double($0)) }

    static let rightColumn = [
        "Pick the pods while they are still thin and snap",
        "when bent, for they grow tough within a few days",
        "and the plant then stops making any new flowers.",
        "Leave the last ones to dry on the stem, shell them",
        "indoors, and store the seed in a paper bag marked",
        "with the year, away from mice and from the damp.",
    ].enumerated().map { ExportTestCase.line($1, x: 0.56, y: 0.1 + 0.02 * Double($0)) }

    /// The two columns as a reader may give them: straight across, row by row.
    static let columnsAcross = zip(ExportTestCase.leftColumn, ExportTestCase.rightColumn).flatMap { [$0, $1] }

    static func line(_ text: String, x: Double, y: Double, height: Double = 0.012) -> TextLine {
        TextLine(text: text, confidence: 1,
                 box: TextBox(x: x, y: y, width: 0.0075 * height / 0.012 * Double(text.count), height: height),
                 pass: 0, corners: nil)
    }

    /// A page as the flattener leaves it, at this resolution: cream paper with a black
    /// block in the top left corner and a red bar low on the right. No word is drawn.
    @discardableResult
    func makePage(_ capture: String, width: Int = 200, height: Int = 280, dpi: Double = 40,
                  lines: [TextLine] = [], part: Int? = nil) throws -> URL {
        let folder = SpreadFiles.pageFolder(DocumentStore.captureFolder(capture), page: part)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: DocumentStore.captureFolder(capture).appendingPathComponent(CaptureFormat.manifestFileName))
        try drawPage(at: folder.appendingPathComponent(FlattenFiles.flattened), width: width, height: height, dpi: dpi)
        try Data(UIScreensSample.summaryJSON.utf8).write(to: folder.appendingPathComponent(FlattenFiles.summary))
        if !lines.isEmpty { try saveReading(lines, in: folder) }
        return folder
    }

    /// Packed by the app itself, which writes the resolution into the file.
    func drawPage(at url: URL, width: Int, height: Int, dpi: Double) throws {
        try drawn(width: width, height: height).write(to: url)
        let decoded = try XCTUnwrap(Flattener.decodeRGB(url))
        let packed = try XCTUnwrap(Flattener.jpegData(decoded.image, colorSpace: decoded.colorSpace, dpi: dpi))
        try packed.write(to: url)
    }

    /// The picture alone, as a camera would save it: it does not say its size on paper.
    func drawn(width: Int, height: Int) throws -> Data {
        let size = CGSize(width: width, height: height)
        let picture = UIGraphicsImageRenderer(size: size, format: Self.format).image { context in
            UIColor(red: 0.98, green: 0.92, blue: 0.80, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width * 0.08, height: size.height * 0.06))
            UIColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1).setFill()
            context.fill(CGRect(x: size.width * 0.6, y: size.height * 0.84, width: size.width * 0.3, height: size.height * 0.1))
        }
        return try XCTUnwrap(picture.jpegData(compressionQuality: 0.95))
    }

    /// `turns`: the quarter turns clockwise the stored picture still needs, as versions
    /// before pages were stood upright left them.
    func saveReading(_ lines: [TextLine], in folder: URL, turns: Int = 0) throws {
        let totals = TextTotals(source: FlattenFiles.flattened, lines: lines.count, words: lines.count * 8,
                                characters: lines.count * 40, meanConfidence: 1, lowConfidence: 1, seconds: 0.1,
                                turnsClockwise: turns)
        let reading = TextReading(revision: 3, totals: totals, others: [], lines: lines)
        try JSONEncoder().encode(reading).write(to: folder.appendingPathComponent(TextFiles.ocr))
    }

    func madePage(_ capture: String, look: ScanLook? = nil, picture: PictureChoice = .flattened) -> DocumentPage {
        DocumentPage(id: "page-" + capture, capture: capture, state: .done, verdict: "good", mark: "fine",
                     look: look?.rawValue, picture: picture.stored)
    }

    func makeDocument(_ name: String, _ pages: [DocumentPage], look: ScanLook? = nil) -> ScanDocument {
        ScanDocument(id: UUID().uuidString, name: name, nameIsDefault: false, created: Date(), pages: pages,
                     look: look?.rawValue)
    }

    // MARK: Exporting

    func export(_ kind: ExportKind, _ document: ScanDocument,
                file: StaticString = #filePath, line: UInt = #line) throws -> ExportResult {
        var made: ExportResult?
        DocumentExporter.make(kind, document: document) { made = $0 }
        waitUntil("the export", seconds: 60, file: file, line: line) { made != nil }
        return try XCTUnwrap(made, file: file, line: line)
    }

    /// The one file of an export that should have just one, and its name.
    func onlyFile(_ result: ExportResult, named name: String,
                  file: StaticString = #filePath, line: UInt = #line) throws -> URL {
        XCTAssertEqual(result.urls.map(\.lastPathComponent), [name], result.note ?? "", file: file, line: line)
        return try XCTUnwrap(result.urls.first, file: file, line: line)
    }

    // MARK: Opening pictures

    /// A saved picture as other programs find it.
    struct Opened {
        var type: String
        /// Pixels as stored.
        var width: Int
        var height: Int
        /// The mark that says which way up it goes: 1 is as stored.
        var orientation: Int
        var isGrey: Bool
        /// As it is shown, the mark obeyed.
        var shown: UIImage
        /// The resolution in the file's own header, dots to the inch.
        var dpi: Double?
        /// In how many places the header says it.
        var places: Int
        /// How the file begins, for a test that finds no resolution.
        var start: String
    }

    func opened(_ url: URL, file: StaticString = #filePath, line: UInt = #line) throws -> Opened {
        let data = try Data(contentsOf: url)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil), file: file, line: line)
        XCTAssertEqual(CGImageSourceGetCount(source), 1, file: file, line: line)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil), file: file, line: line)
        let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let loaded = try XCTUnwrap(UIImage(data: data), file: file, line: line)
        let shown = UIGraphicsImageRenderer(size: loaded.size, format: Self.format).image { _ in loaded.draw(at: .zero) }
        let resolution = Self.jpegDPI(data) ?? Self.pngDPI(data)
        return Opened(type: CGImageSourceGetType(source) as String? ?? "", width: image.width, height: image.height,
                      orientation: (facts?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1,
                      isGrey: image.colorSpace?.model == .monochrome, shown: shown,
                      dpi: resolution?.dpi, places: resolution?.places ?? 0,
                      start: data.prefix(200).map { String(format: "%02x", $0) }.joined())
    }

    private static let format: UIGraphicsImageRendererFormat = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return format
    }()

    private static func number(_ bytes: Data) -> Double { Double(bytes.reduce(0) { $0 << 8 | UInt32($1) }) }

    /// From either place a JPEG may say it: the JFIF header or the Exif block. Nil when
    /// neither does, when across and down differ, or when the two places disagree.
    private static func jpegDPI(_ data: Data) -> (dpi: Double, places: Int)? {
        guard data.starts(with: [0xFF, 0xD8]) else { return nil }
        var found: [Double] = []
        var at = 2
        // The segments before the picture itself: FF, kind, length, contents.
        while at + 4 < data.count, data[at] == 0xFF, data[at + 1] != 0xDA {
            let end = at + 2 + Int(number(data[at + 2..<at + 4]))
            guard end <= data.count else { return nil }
            let part = Data(data[at + 4..<end])
            if part.starts(with: [0x4A, 0x46, 0x49, 0x46, 0]), part.count >= 12, part[7] != 0 {
                // Units (1: to the inch, 2: to the centimetre), across, down.
                let across = number(part[8..<10]), down = number(part[10..<12])
                guard across == down else { return nil }
                found.append(part[7] == 1 ? across : across * 2.54)
            } else if part.starts(with: [0x45, 0x78, 0x69, 0x66, 0, 0]) {
                if let dpi = exifDPI(Data(part.dropFirst(6))) { found.append(dpi) }
            }
            at = end
        }
        guard let first = found.first, found.allSatisfy({ abs($0 - first) < 0.05 }) else { return nil }
        return (first, found.count)
    }

    /// The Exif block's first table: XResolution (282) and YResolution (283), each a
    /// fraction kept elsewhere, and ResolutionUnit (296; 2: to the inch, 3: to the centimetre).
    private static func exifDPI(_ block: Data) -> Double? {
        guard block.count > 14 else { return nil }
        let little = block[0] == 0x49
        func read(_ at: Int, _ count: Int) -> Double {
            guard at + count <= block.count else { return 0 }
            let bytes = Data(block[at..<at + count])
            return number(little ? Data(bytes.reversed()) : bytes)
        }
        let table = Int(read(4, 4))
        var values: [Int: Double] = [:]
        for index in 0..<Int(read(table, 2)) {
            let entry = table + 2 + 12 * index
            let tag = Int(read(entry, 2))
            if tag == 282 || tag == 283 {
                let place = Int(read(entry + 8, 4))
                values[tag] = read(place, 4) / max(1, read(place + 4, 4))
            } else if tag == 296 {
                values[tag] = read(entry + 8, 2)
            }
        }
        guard let across = values[282], across > 0, across == values[283] else { return nil }
        return values[296] == 3 ? across * 2.54 : across
    }

    /// From the pHYs chunk: dots to the metre, across and down, then the unit (1: metre).
    private static func pngDPI(_ data: Data) -> (dpi: Double, places: Int)? {
        guard data.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { return nil }
        var at = 8
        // The chunks: length, name, contents, checksum.
        while at + 12 <= data.count {
            let length = Int(number(data[at..<at + 4]))
            guard at + 12 + length <= data.count else { return nil }
            if Data(data[at + 4..<at + 8]).elementsEqual([0x70, 0x48, 0x59, 0x73]), length == 9 {
                let part = Data(data[at + 8..<at + 17])
                let across = number(part[0..<4]), down = number(part[4..<8])
                return across == down && part[8] == 1 ? (across * 0.0254, 1) : nil
            }
            at += 12 + length
        }
        return nil
    }

    /// Red, green and blue at a place given in fractions from the top left.
    func colour(_ image: UIImage, x: Double, y: Double) throws -> (red: Int, green: Int, blue: Int) {
        let picture = try XCTUnwrap(image.cgImage)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: space,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let width = Double(picture.width), height = Double(picture.height)
        context.interpolationQuality = .none
        context.draw(picture, in: CGRect(x: -(x * width).rounded(.down), y: -((1 - y) * height).rounded(.down),
                                         width: width, height: height))
        let pixel = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    /// The page stands as it was drawn: its block top left and nowhere else, its bar low on the right.
    func assertUpright(_ image: UIImage, grey: Bool = false, _ what: String = "",
                       file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(try isDark(image, x: 0.03, y: 0.03), "\(what): the block is not top left", file: file, line: line)
        for (x, y) in [(0.97, 0.03), (0.03, 0.97), (0.97, 0.97)] {
            XCTAssertFalse(try isDark(image, x: x, y: y), "\(what): dark at \(x), \(y)", file: file, line: line)
        }
        let bar = try colour(image, x: 0.75, y: 0.89)
        if grey {
            XCTAssertLessThan(abs(bar.red - bar.green), 12, "\(what): the bar is not grey: \(bar)", file: file, line: line)
            XCTAssertLessThan(bar.red, 200, "\(what): the bar is gone: \(bar)", file: file, line: line)
        } else {
            XCTAssertGreaterThan(bar.red - bar.green, 80, "\(what): the bar is not red: \(bar)", file: file, line: line)
        }
    }

    // MARK: Opening PDFs

    func pageSize(_ page: PDFPage) -> CGSize { page.bounds(for: .mediaBox).size }

    func picture(of page: PDFPage) -> UIImage {
        let size = pageSize(page)
        return UIGraphicsImageRenderer(size: size, format: Self.format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.translateBy(x: 0, y: size.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            page.draw(with: .mediaBox, to: context.cgContext)
        }
    }

    func assertPage(_ page: PDFPage, width: Double, height: Double, grey: Bool = false, _ what: String = "",
                    file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(pageSize(page).width, width, accuracy: 0.5, what, file: file, line: line)
        XCTAssertEqual(pageSize(page).height, height, accuracy: 0.5, what, file: file, line: line)
        XCTAssertEqual(page.rotation, 0, what, file: file, line: line)
        try assertUpright(picture(of: page), grey: grey, what, file: file, line: line)
    }

    /// The page's unseen text: these lines in this order, each found by a search and lying in its box.
    func assertText(_ page: PDFPage, _ lines: [TextLine],
                    file: StaticString = #filePath, line: UInt = #line) throws {
        let size = pageSize(page)
        let boxes = lines.map { CGRect(x: $0.box.x * size.width, y: $0.box.y * size.height,
                                       width: $0.box.width * size.width, height: $0.box.height * size.height) }
        // The order the words are written in, which is the order they are copied and read aloud in.
        let written = try XCTUnwrap(WrittenText.read(page), file: file, line: line)
        XCTAssertTrue(written.pieces.allSatisfy { $0.mode == 3 }, "text that shows", file: file, line: line)
        var order: [Int] = []
        for piece in written.pieces {
            let at = CGPoint(x: piece.origin.x, y: size.height - piece.origin.y)
            let box = boxes.firstIndex { $0.insetBy(dx: -1, dy: -1).contains(at) }
            let index = try XCTUnwrap(box, "text at \(at), outside every line", file: file, line: line)
            if order.last != index { order.append(index) }
        }
        XCTAssertEqual(order, Array(lines.indices), "the order the lines are written in", file: file, line: line)

        let shown = try XCTUnwrap(picture(of: page).cgImage, file: file, line: line)
        for (one, box) in zip(lines, boxes) {
            let found = page.document?.findString(one.text, withOptions: .literal).filter { $0.pages.contains(page) } ?? []
            XCTAssertEqual(found.count, 1, "“\(one.text)” in: \(page.string ?? "")", file: file, line: line)
            let there = try XCTUnwrap(found.first, file: file, line: line).bounds(for: page)
            XCTAssertEqual(there.minX, box.minX, accuracy: 4, one.text, file: file, line: line)
            XCTAssertEqual(there.maxX, box.maxX, accuracy: 6, one.text, file: file, line: line)
            XCTAssertEqual(size.height - there.midY, box.midY, accuracy: box.height / 2, one.text, file: file, line: line)
            // Nothing of it is seen: the drawn page has no word on it.
            let part = try XCTUnwrap(shown.cropping(to: box.integral), file: file, line: line)
            for x in stride(from: 0.02, to: 1, by: 0.02) {
                for y in [0.25, 0.5, 0.75] {
                    XCTAssertFalse(try isDark(UIImage(cgImage: part), x: x, y: y), "“\(one.text)” shows",
                                   file: file, line: line)
                }
            }
        }
    }
}

/// The text of a PDF page piece by piece, in the order the file has it.
final class WrittenText {
    struct Piece {
        /// Where it begins, in points from the page's bottom left.
        var origin: CGPoint
        /// 3 is text that is not drawn.
        var mode: Int
        /// How many bytes of character codes it has.
        var codes: Int
    }

    private struct State {
        var matrix = CGAffineTransform.identity
        var mode = 0
    }

    private(set) var pieces: [Piece] = []
    private var state = State()
    private var saved: [State] = []
    private var text = CGAffineTransform.identity

    static func read(_ page: PDFPage) -> WrittenText? {
        guard let page = page.pageRef, let table = CGPDFOperatorTableCreate() else { return nil }
        let found = WrittenText()
        CGPDFOperatorTableSetCallback(table, "q") { _, info in
            let me = WrittenText.from(info)
            me.saved.append(me.state)
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            let me = WrittenText.from(info)
            me.state = me.saved.popLast() ?? State()
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            let me = WrittenText.from(info)
            me.state.matrix = WrittenText.matrix(scanner).concatenating(me.state.matrix)
        }
        CGPDFOperatorTableSetCallback(table, "Tr") { scanner, info in
            var mode: CGPDFInteger = 0
            CGPDFScannerPopInteger(scanner, &mode)
            WrittenText.from(info).state.mode = Int(mode)
        }
        CGPDFOperatorTableSetCallback(table, "BT") { _, info in WrittenText.from(info).text = .identity }
        CGPDFOperatorTableSetCallback(table, "Tm") { scanner, info in
            WrittenText.from(info).text = WrittenText.matrix(scanner)
        }
        for move in ["Td", "TD"] {
            CGPDFOperatorTableSetCallback(table, move) { scanner, info in
                let me = WrittenText.from(info)
                let by = WrittenText.numbers(scanner, 2)
                me.text = CGAffineTransform(translationX: by[0], y: by[1]).concatenating(me.text)
            }
        }
        CGPDFOperatorTableSetCallback(table, "Tj") { scanner, info in
            var string: CGPDFStringRef?
            CGPDFScannerPopString(scanner, &string)
            WrittenText.from(info).add(codes: string.map { CGPDFStringGetLength($0) } ?? 0)
        }
        CGPDFOperatorTableSetCallback(table, "TJ") { scanner, info in
            var array: CGPDFArrayRef?
            var codes = 0
            if CGPDFScannerPopArray(scanner, &array), let array {
                for index in 0..<CGPDFArrayGetCount(array) {
                    // Strings, with numbers between them that move the pen.
                    var string: CGPDFStringRef?
                    if CGPDFArrayGetString(array, index, &string), let string { codes += CGPDFStringGetLength(string) }
                }
            }
            WrittenText.from(info).add(codes: codes)
        }
        let stream = CGPDFContentStreamCreateWithPage(page)
        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(found).toOpaque())
        let done = withExtendedLifetime(found) { CGPDFScannerScan(scanner) }
        CGPDFScannerRelease(scanner)
        CGPDFContentStreamRelease(stream)
        CGPDFOperatorTableRelease(table)
        return done ? found : nil
    }

    private func add(codes: Int) {
        pieces.append(Piece(origin: CGPoint.zero.applying(text.concatenating(state.matrix)), mode: state.mode, codes: codes))
    }

    private static func from(_ info: UnsafeMutableRawPointer?) -> WrittenText {
        Unmanaged<WrittenText>.fromOpaque(info!).takeUnretainedValue()
    }

    /// The operator's numbers, in the order they are written.
    private static func numbers(_ scanner: CGPDFScannerRef, _ count: Int) -> [CGFloat] {
        var out = [CGFloat](repeating: 0, count: count)
        for index in out.indices.reversed() { CGPDFScannerPopNumber(scanner, &out[index]) }
        return out
    }

    private static func matrix(_ scanner: CGPDFScannerRef) -> CGAffineTransform {
        let n = numbers(scanner, 6)
        return CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5])
    }
}
