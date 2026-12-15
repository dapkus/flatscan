// Reads one picture with the app's own TextReader (App/FlatScanCapture/TextReader.swift), built for Mac Catalyst.
// usage: app_reader <picture> [--no-recovery] [--turns n] [--reader ours|apple|auto]
// prints JSON {reader, turns, seconds, lines:[{text,confidence,box}], recovered, text, trial}
//   lines: the reader's lines in reading order (what the eval scores by default).
//   text:  the page as the person sees it in the Text tab and Copy text (TextLayout's plain text).
//   reader: which reading this is: ours, or apple (Apple's RecognizeDocumentsRequest, macOS/iOS 26).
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
guard ["ours", "apple", "auto"].contains(mode) else {
    FileHandle.standardError.write("--reader is ours, apple or auto\n".data(using: .utf8)!); exit(2)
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
}
struct Out: Encodable {
    var reader: String
    var turns: Int
    var seconds: Double
    var lines: [TextLine]
    var recovered: Int
    var text: String
    var blocks: Int
    var trial: Trial?
}

var ours: TextReader.PictureReading? = nil
if mode != "apple" {
    guard let r = TextReader.read(pictureAt: url, turns: turns, lineRecovery: { recover }) else { fail("cannot read \(args[1])") }
    ours = r
}
if mode == "ours", let r = ours {
    let layout = TextReading.layout(of: r.lines)
    let out = Out(reader: "ours", turns: r.totals.turnsClockwise, seconds: r.totals.seconds, lines: r.lines,
                  recovered: r.missingLines?.added.count ?? 0, text: layout.plainText, blocks: layout.blocks.count)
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
var out = Out(reader: "apple", turns: apple.turns, seconds: lookSeconds + apple.seconds, lines: appleLines,
              recovered: 0, text: apple.result.document.plainText, blocks: apple.result.document.blocks.count)
if let r = ours {
    let verdict = ReaderChoice.pick(ours: r.lines.map { $0.text }, document: appleLines.map { $0.text })
    let trial = Trial(kept: verdict.useDocumentReader ? "apple" : "ours", agreement: verdict.agreement,
                      oursSeconds: r.totals.seconds, appleSeconds: apple.seconds,
                      oursCharacters: verdict.oursCharacters, appleCharacters: verdict.documentCharacters,
                      appleOnly: verdict.documentOnly, oursOnly: verdict.oursOnly,
                      appleOnlyFigures: verdict.documentOnlyFigures)
    if !verdict.useDocumentReader {
        let layout = TextReading.layout(of: r.lines)
        out = Out(reader: "ours", turns: r.totals.turnsClockwise, seconds: r.totals.seconds, lines: r.lines,
                  recovered: r.missingLines?.added.count ?? 0, text: layout.plainText, blocks: layout.blocks.count)
    }
    out.seconds = r.totals.seconds + apple.seconds
    out.trial = trial
}
FileHandle.standardOutput.write(try! JSONEncoder().encode(out))
