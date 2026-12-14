// A document: an ordered list of pages. Each page is one capture folder under
// Documents/Captures; the document itself is a small manifest that names them.

import Foundation

/// Where a page stands.
enum PageState: String, Codable {
    /// Scanned; its flattened picture is not made yet.
    case waiting
    /// Flattened and read.
    case done
    /// Flattening failed. The photo is still there.
    case failed
}

struct DocumentPage: Codable, Identifiable, Equatable {
    /// Stays with the page when it is rescanned or moved.
    var id: String
    /// Folder name of the capture that is this page now.
    var capture: String
    /// Captures this page was before it was rescanned, oldest first. They
    /// stay on disk (until purged as uploaded) and are not part of the page.
    var replaced: [String] = []
    var state: PageState = .waiting
    /// The flattener's verdict: "good", "check" or "retake". Nil until made.
    var verdict: String? = nil
    /// The scan ran out of time and was kept all the same.
    var timeLimit: Bool = false

    /// True when the page deserves a second look.
    var needsLook: Bool {
        timeLimit || state == .failed || verdict == "check" || verdict == "retake"
    }

    /// A few words for VoiceOver and the page list.
    var stateWords: String {
        switch state {
        case .waiting: return "being made"
        case .failed: return "could not be flattened"
        case .done:
            if verdict == "retake" { return "scan again" }
            if verdict == "check" { return "check it" }
            if timeLimit { return "the scan ran out of time" }
            return "good"
        }
    }
}

struct ScanDocument: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    /// True until the person names it, so the first page's text may name it.
    var nameIsDefault: Bool = true
    var created: Date
    var pages: [DocumentPage] = []

    static func new(now: Date = Date()) -> ScanDocument {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return ScanDocument(id: UUID().uuidString, name: "Scan " + formatter.string(from: now), created: now)
    }
}

/// A page to show: which document, which page.
struct PageTarget: Identifiable, Equatable {
    var documentID: String
    var pageID: String
    var id: String { documentID + "/" + pageID }
}

/// Where the next scanned pages go when not at the end of the document:
/// after the page named, or at the start when none is named.
struct InsertPoint: Equatable {
    var documentID: String
    var afterPageID: String?
}
