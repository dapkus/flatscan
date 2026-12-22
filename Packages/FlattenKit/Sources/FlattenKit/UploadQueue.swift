import Foundation

/// Which saved captures still need sending to S3. Pure: the app passes what it
/// knows and sends what comes back, one at a time.
///
/// A capture is sent once its page is settled: made, or given up on (its
/// flattening failed, timed out, or was never asked for), so that a failed page
/// still reaches S3 with its raw scan. Never while the page waits for the
/// flattener or is being made: its zip would hold the raw scan only, and once
/// marked as sent it would not be sent again with its page.
///
/// What was sent is remembered as a fingerprint of the result files (their
/// sizes and times). When the files on disk no longer match it ("Process
/// again", a page turned or its text read again), the capture is sent again,
/// under the same name, unless its raw frames have been trimmed since: the
/// copy on S3 then holds more than the phone does, and is kept.
public enum UploadQueue {
    /// Where a capture's page stands.
    public enum Stage: Hashable {
        /// Saved and waiting for the flattener, or being flattened: not sent.
        case waiting
        /// The page was made: its results are in the folder.
        case made
        /// No page will be made from it: flattening failed or was given up,
        /// or was never asked for. Sent as it is.
        case unmade
    }

    /// What is known of the last upload of a capture.
    public enum Sent: Hashable {
        /// Never sent.
        case never
        /// Sent by an app version that did not record what (an empty mark).
        case unknown
        /// Sent with the result files in this state.
        case fingerprint(String)
    }

    public struct Item: Equatable {
        public var name: String
        /// False while capture.json is missing or unreadable (still being written).
        public var complete: Bool
        public var stage: Stage
        public var sent: Sent
        /// The result files as they are now (see `fingerprint`).
        public var now: String
        /// Its raw frames were removed to save space.
        public var trimmed: Bool

        public init(name: String, complete: Bool, stage: Stage, sent: Sent, now: String = "",
                    trimmed: Bool = false) {
            self.name = name; self.complete = complete; self.stage = stage
            self.sent = sent; self.now = now; self.trimmed = trimmed
        }
    }

    /// Whether one capture is to be sent now.
    public static func wantsSending(_ item: Item) -> Bool {
        guard item.complete, item.stage != .waiting else { return false }
        switch item.sent {
        case .never:
            return true
        case .unknown:
            // An older mark: what it holds is not known, so it stands.
            return false
        case .fingerprint(let then):
            return then != item.now && !item.trimmed
        }
    }

    /// The names to send, in the order given: those `wantsSending` takes and not
    /// in `busy` (being sent, or already waiting to be). Each name once.
    public static func toSend(_ items: [Item], busy: Set<String>) -> [String] {
        var seen = busy
        var names: [String] = []
        for item in items where wantsSending(item) {
            if seen.insert(item.name).inserted { names.append(item.name) }
        }
        return names
    }

    /// The files whose change means the capture is worth sending again: the
    /// manifest (a Retake or Keep choice is written into it), the page's
    /// numbers, its picture and its text.
    public static let fingerprintFiles = ["capture.json", "flatten.json", "flattened.jpg", "ocr.json", UserOutline.fileName]

    /// A short text naming each file's size and modification time (whole
    /// milliseconds), absent files left out. `facts` gives a file's size and
    /// time, or nil when it is not there.
    public static func fingerprint(_ facts: (String) -> (size: Int64, modified: Double)?) -> String {
        var parts: [String] = []
        for name in fingerprintFiles {
            guard let fact = facts(name) else { continue }
            let millis = Int64((fact.modified * 1000).rounded())
            parts.append("\(name):\(fact.size):\(millis)")
        }
        return parts.joined(separator: " ")
    }

    /// The uploaded mark's text read back: empty is an older mark.
    public static func sent(markText: String?) -> Sent {
        guard let markText else { return .never }
        let text = markText.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? .unknown : .fingerprint(text)
    }
}
