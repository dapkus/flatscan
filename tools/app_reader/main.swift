// Reads one picture with the app's own TextReader (App/FlatScanCapture/TextReader.swift), built for Mac Catalyst.
// usage: app_reader <picture> [--no-recovery] [--turns n] [--reader ours|apple|auto]
// prints JSON {reader, turns, seconds, lines:[{text,confidence,box}], recovered, text, trial}
//   lines: the reader's lines in reading order (what the eval scores by default).
//   text:  the page as the person sees it in the Text tab and Copy text (TextLayout's plain text).
//   kinds: blocks of each kind; tableOfProse: a table whose cells are running prose (a wrong table).
//   reader: which reading this is: ours, or apple (Apple's RecognizeDocumentsRequest, macOS/iOS 26).
//   With --reader hybrid: Apple's structure with our lines' characters (HybridReading); hybrid gives the counts.
//   With --reader auto both are read and one kept by ReaderChoice; trial says how far they agreed.
import Foundation
import ImageIO
#if canImport(FlattenKit)
import FlattenKit
#endif

let args = CommandLine.arguments
let recover = !args.contains("--no-recovery")
var turns: Int? = nil
if let i = args.firstIndex(of: "--turns"), i + 1 < args.count { turns = Int(args[i + 1]) }
var mode = "ours"
if let i = args.firstIndex(of: "--reader"), i + 1 < args.count { mode = args[i + 1] }
guard ["ours", "apple", "auto", "hybrid"].contains(mode) else {
    FileHandle.standardError.write("--reader is ours, apple, auto or hybrid\n".data(using: .utf8)!); exit(2)
}
let url = URL(fileURLWithPath: args[1])

func fail(_ why: String) -> Never {
    FileHandle.standardError.write("\(why)\n".data(using: .utf8)!); exit(1)
}

struct Trial: Encodable {
    var kept: String
    var agreement: Double
    var oursSeconds: Double
    var appleSeconds: Double
    var oursCharacters: Int
    var appleCharacters: Int
    var appleOnly: [String]
    var oursOnly: [String]
    var appleOnlyFigures: [String]
    var oursTableOfProse: Bool
}
struct Out: Encodable {
    var reader: String
    var turns: Int
    var seconds: Double
    var lines: [TextLine]
    var recovered: Int
    var text: String
    var blocks: Int
    /// Blocks of each kind: heading, paragraph, listItem, table, figure, line. Text the
    /// reader put in no paragraph, list or table (a chart's labels) is "line" or "figure".
    var kinds: [String: Int]
    /// A table whose cells are running prose (ReaderChoice.tableOfProse): a wrong table.
    var tableOfProse: Bool
    var trial: Trial?
    /// Hybrid only: how the page was made (HybridReading.Counts).
    var hybrid: [String: Int]? = nil
}

func kinds(_ document: TextLayout.Document) -> [String: Int] {
    var out: [String: Int] = [:]
    for block in document.blocks {
        let name: String
        switch block.kind {
        case .heading: name = "heading"
        case .paragraph: name = "paragraph"
        case .listItem: name = "listItem"
        case .table: name = "table"
        case .figure: name = "figure"
        case .line: name = "line"
        }
        out[name, default: 0] += 1
    }
    return out
}

func shown(_ reader: String, turns: Int, seconds: Double, lines: [TextLine], recovered: Int,
           layout: TextLayout.Document) -> Out {
    Out(reader: reader, turns: turns, seconds: seconds, lines: lines, recovered: recovered,
        text: layout.plainText, blocks: layout.blocks.count, kinds: kinds(layout),
        tableOfProse: ReaderChoice.tableOfProse(layout), trial: nil, hybrid: nil)
}

var ours: TextReader.PictureReading? = nil
if mode != "apple" {
    guard let r = TextReader.read(pictureAt: url, turns: turns, lineRecovery: { recover }) else { fail("cannot read \(args[1])") }
    ours = r
}
if mode == "ours", let r = ours {
    let out = shown("ours", turns: r.totals.turnsClockwise, seconds: r.totals.seconds, lines: r.lines,
                    recovered: r.missingLines?.added.count ?? 0, layout: TextReading.layout(of: r.lines))
    FileHandle.standardOutput.write(try! JSONEncoder().encode(out))
    exit(0)
}

// Apple's document reader, the same way up as ours read the page (auto), as --turns says,
// or else by our reader's quick look at the four turns.
var lookSeconds = 0.0
var appleTurns = ours?.totals.turnsClockwise ?? turns ?? 0
if ours == nil, turns == nil {
    let started = ProcessInfo.processInfo.systemUptime
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fail("cannot read \(args[1])") }
    appleTurns = TextReader.pickTurns(image).turns
    lookSeconds = ProcessInfo.processInfo.systemUptime - started
}
guard let apple = AppleDocumentReader.read(pictureAt: url, turns: appleTurns) else {
    fail("Apple's document reader did not read \(args[1]) (it needs macOS 26)")
}
let appleLines = AppleDocumentReader.textLines(apple.result)
var out = shown("apple", turns: apple.turns, seconds: lookSeconds + apple.seconds, lines: appleLines,
                recovered: 0, layout: apple.result.document)
if mode == "hybrid", let r = ours {
    let made = AppleDocumentReader.hybrid(apple, ours: r.lines)
    let c = made.counts
    out = shown("hybrid", turns: apple.turns, seconds: r.totals.seconds + apple.seconds,
                lines: AppleDocumentReader.textLines(made.reading), recovered: r.missingLines?.added.count ?? 0,
                layout: made.reading.document)
    out.hybrid = ["appleLines": c.documentLines, "oursForApple": c.oursForDocument, "oursAdded": c.oursAdded,
                  "oursUnassigned": c.oursUnassigned, "oursUnused": c.oursUnused, "figures": c.figures,
                  "oursLines": r.lines.count]
    FileHandle.standardOutput.write(try! JSONEncoder().encode(out))
    exit(0)
}
if let r = ours {
    let oursLayout = TextReading.layout(of: r.lines)
    let verdict = ReaderChoice.pick(ours: r.lines.map { $0.text }, document: appleLines.map { $0.text },
                                    oursLayout: oursLayout)
    let trial = Trial(kept: verdict.useDocumentReader ? "apple" : "ours", agreement: verdict.agreement,
                      oursSeconds: r.totals.seconds, appleSeconds: apple.seconds,
                      oursCharacters: verdict.oursCharacters, appleCharacters: verdict.documentCharacters,
                      appleOnly: verdict.documentOnly, oursOnly: verdict.oursOnly,
                      appleOnlyFigures: verdict.documentOnlyFigures,
                      oursTableOfProse: verdict.oursTableOfProse)
    if !verdict.useDocumentReader {
        out = shown("ours", turns: r.totals.turnsClockwise, seconds: r.totals.seconds, lines: r.lines,
                    recovered: r.missingLines?.added.count ?? 0, layout: oursLayout)
    }
    out.seconds = r.totals.seconds + apple.seconds
    out.trial = trial
}
FileHandle.standardOutput.write(try! JSONEncoder().encode(out))
