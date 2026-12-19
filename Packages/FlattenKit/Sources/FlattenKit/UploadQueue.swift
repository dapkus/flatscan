import Foundation

/// Which saved captures still need sending to S3. Pure: the app passes what it
/// knows and sends what comes back, one at a time.
public enum UploadQueue {
    public struct Item: Equatable {
        public var name: String
        public var uploaded: Bool
        public var complete: Bool
        public init(name: String, uploaded: Bool, complete: Bool) {
            self.name = name; self.uploaded = uploaded; self.complete = complete
        }
    }

    /// The names to send, in the order given: not uploaded yet, complete (a
    /// capture still being written is left alone) and not in `busy` (being sent,
    /// or already waiting to be). Each name once.
    public static func toSend(_ items: [Item], busy: Set<String>) -> [String] {
        var seen = busy
        var names: [String] = []
        for item in items where !item.uploaded && item.complete {
            if seen.insert(item.name).inserted { names.append(item.name) }
        }
        return names
    }
}
