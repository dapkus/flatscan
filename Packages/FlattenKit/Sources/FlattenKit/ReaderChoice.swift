import Foundation

// Which of two readings of one page to keep: our own (Vision's line reader,
// ordered by `ReadingOrder` and laid out by `TextLayout`) or the document
// reader's (its own paragraphs, lists and tables, `DocumentReading`).
//
// The rule takes the document reader's structure only where it is safe: when
// both read the same characters, so that only the order and the blocks
// differ, not what was read. Where the characters differ, ours is kept, and
// the words only one of them read are listed so that cases such as a lone
// digit in a table cell, read by one and not the other, can be counted.
//
// It is off in the app and the evaluation unless asked for, and its numbers
// are untuned: the evaluation decides them. It looks at the two readings'
// text and nothing else.
//
// Foundation only, so the app's command-line text reader can be built with it.

public enum ReaderChoice {
    public struct Verdict: Equatable {
        /// True to keep the document reader's reading.
        public var useDocumentReader: Bool
        /// How far the two readings' characters agree, 0 to 1: twice the
        /// characters they share over the characters of both, spaces aside.
        public var agreement: Double
        /// Characters, spaces aside, each reading has.
        public var oursCharacters: Int
        public var documentCharacters: Int
        /// Words only one of the readings has, in its order.
        public var documentOnly: [String]
        public var oursOnly: [String]
        /// Of `documentOnly`, the words of one or two digits: a lone figure
        /// such as a table cell that our reader may not see.
        public var documentOnlyFigures: [String]
    }

    // Untuned guesses, kept in one place.

    /// The characters must agree this well for the document reader's
    /// structure to be taken.
    public static let agreementNeeded = 0.98
    /// And it must have read at least this share of our characters.
    public static let charactersKept = 0.99

    /// `ours` and `document` are the two readings' lines, each in its own
    /// reading order.
    public static func pick(ours: [String], document: [String]) -> Verdict {
        let a = Array(ours.joined(separator: " ").filter { !$0.isWhitespace })
        let b = Array(document.joined(separator: " ").filter { !$0.isWhitespace })
        let shared = common(a, b)
        let agreement = a.isEmpty && b.isEmpty ? 1 : 2 * Double(shared) / Double(a.count + b.count)
        let wordsA = ours.flatMap(words)
        let wordsB = document.flatMap(words)
        let onlyB = missing(wordsB, from: wordsA)
        let onlyA = missing(wordsA, from: wordsB)
        let figures = onlyB.filter { $0.count <= 2 && $0.allSatisfy { $0.isNumber } }
        let use = !a.isEmpty && agreement >= agreementNeeded && Double(b.count) >= charactersKept * Double(a.count)
        return Verdict(useDocumentReader: use, agreement: agreement, oursCharacters: a.count,
                       documentCharacters: b.count, documentOnly: onlyB, oursOnly: onlyA,
                       documentOnlyFigures: figures)
    }

    /// A word without the marks around it, so "12," and "12" are one word.
    private static func words(_ line: String) -> [String] {
        line.split(whereSeparator: { $0.isWhitespace }).compactMap { word in
            let core = word.drop { !$0.isLetter && !$0.isNumber }.reversed().drop { !$0.isLetter && !$0.isNumber }
            let kept = String(core.reversed())
            return kept.isEmpty ? nil : kept
        }
    }

    /// The words of `a` that `b` does not have, counted: a word `b` has once
    /// covers one of `a`'s.
    private static func missing(_ a: [String], from b: [String]) -> [String] {
        var left: [String: Int] = [:]
        for word in b { left[word, default: 0] += 1 }
        var out: [String] = []
        for word in a {
            if let n = left[word], n > 0 {
                left[word] = n - 1
            } else {
                out.append(word)
            }
        }
        return out
    }

    /// Characters the two share, counted as bags: order is left out on
    /// purpose, since the readings may differ in order and the question here
    /// is only whether they read the same print.
    private static func common(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var left: [Character: Int] = [:]
        for c in b { left[c, default: 0] += 1 }
        var shared = 0
        for c in a {
            if let n = left[c], n > 0 {
                left[c] = n - 1
                shared += 1
            }
        }
        return shared
    }
}
