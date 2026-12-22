import Foundation
import FlattenKit

// What the app says of a flattened page: flatten.json read back as the app reads it
// (Flattener.savedVerdict and savedMark), by FlattenKit's own rule. The verdict is not a
// field of the file; the app works it out from the file's numbers, so this asks the same code.
//
//   app-verdict flatten.json     prints {verdict, reason, mark, markReason, warnings, heading}

struct Said: Encodable {
    var verdict: String, reason: String, mark: String, markReason: String
    /// The sentences the result screen lists, in its order (Flattener.swift).
    var warnings: [String]
    /// The one of them the verdict was made from, if any (`headingWarning` there).
    var heading: String?
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: app-verdict flatten.json\n".utf8))
    exit(2)
}
do {
    let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
    let summary = try JSONDecoder().decode(FlattenSummary.self, from: data)
    let verdict = summary.verdict, judged = summary.pageMark
    var heading: String?
    if verdict.grade != .good {
        if let concern = summary.captureConcerns.first(where: { $0.reason == verdict.reason }) {
            heading = concern.sentence
        } else if let first = summary.warnings.first {
            let short = first.split(separator: ".").first.map(String.init) ?? first
            if short.prefix(1).lowercased() + short.dropFirst() == verdict.reason { heading = first }
        }
    }
    let said = Said(verdict: verdict.grade.rawValue, reason: verdict.reason,
                    mark: judged.mark.rawValue, markReason: judged.reason,
                    warnings: summary.captureConcerns.map(\.sentence) + summary.warnings,
                    heading: heading)
    print(String(decoding: try JSONEncoder().encode(said), as: UTF8.self))
} catch {
    FileHandle.standardError.write(Data("app-verdict: \(error)\n".utf8))
    exit(1)
}
