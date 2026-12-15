// Reads one picture with the app's own TextReader (App/FlatScanCapture/TextReader.swift), built for Mac Catalyst.
// usage: app_reader <picture> [--no-recovery] [--turns n]   prints JSON {turns, seconds, lines:[{text,confidence,box}], recovered}
import Foundation
let args = CommandLine.arguments
let recover = !args.contains("--no-recovery")
var turns: Int? = nil
if let i = args.firstIndex(of: "--turns"), i + 1 < args.count { turns = Int(args[i + 1]) }
guard let r = TextReader.read(pictureAt: URL(fileURLWithPath: args[1]), turns: turns, lineRecovery: { recover }) else {
    FileHandle.standardError.write("cannot read \(args[1])\n".data(using: .utf8)!); exit(1)
}
struct Out: Encodable { var turns: Int; var seconds: Double; var lines: [TextLine]; var recovered: Int }
let out = Out(turns: r.totals.turnsClockwise, seconds: r.totals.seconds, lines: r.lines, recovered: r.missingLines?.added.count ?? 0)
FileHandle.standardOutput.write(try! JSONEncoder().encode(out))
