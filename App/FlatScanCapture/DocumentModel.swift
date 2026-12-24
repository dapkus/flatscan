// A document: an ordered list of pages. Each page is one capture folder under
// Documents/Captures; the document itself is a small manifest that names them.

import Foundation

/// The quiet mark on a page's thumbnail: none, a small amber dot (worth a
/// look) or a small red dot (a clear fault: part of the page outside the
/// photo, a blurred photo, a page that could not be flattened).
enum PageFlag {
    case none
    case look
    case poor
}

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
    /// The page's mark, "fine", "look" or "poor", and why in a plain sentence.
    /// Nil until made, and in documents saved before marks existed (then the
    /// verdict stands in).
    var mark: String? = nil
    var markReason: String? = nil
    /// The page's own look ("clean", "greyscale", "blackAndWhite", "original"),
    /// or nil to take the document's. See PageLooks.swift.
    var look: String? = nil
    /// The picture the page is shown and saved as ("plain" or "photo"), or nil
    /// for the flattened one. See ShownPicture.swift.
    var picture: String? = nil
    /// For one page of an open book's spread cut in two: 0 for the first page
    /// (the left one), 1 for the second. Nil for a whole capture, which is
    /// every page saved before spreads were cut. See SpreadPages.swift.
    var spreadPage: Int? = nil
    /// On a spread shown whole after "Join pages": the looks its two pages
    /// had (nil for the document's), which "Split pages" gives back to them.
    var spreadLooks: [String?]? = nil

    /// The folder holding this page's pictures and text: the capture's own,
    /// or for a page of a cut spread, that page's folder inside it.
    var folder: URL {
        SpreadFiles.pageFolder(DocumentStore.captureFolder(capture), page: spreadPage)
    }

    /// The name its thumbnail is kept under.
    var thumbKey: String {
        spreadPage.map { capture + "-page\($0 + 1)" } ?? capture
    }

    /// The mark to show, and why.
    var flag: (level: PageFlag, reason: String) {
        switch state {
        case .waiting:
            return (.none, "")
        case .failed:
            return (.poor, Flattener.failedReason)
        case .done:
            switch mark {
            case "poor": return (.poor, markReason ?? "This page needs a new scan.")
            case "look": return (.look, markReason ?? "This page may need a second look.")
            case "fine": break
            default:
                if verdict == "check" || verdict == "retake" {
                    return (.look, "This page may need a second look.")
                }
            }
            if timeLimit { return (.look, "The scan stopped before it was finished.") }
            return (.none, "")
        }
    }

    /// True when the page deserves a second look.
    var needsLook: Bool { flag.level != .none }

    /// A few words for VoiceOver and the page list.
    var stateWords: String {
        if state == .waiting { return "being made" }
        switch flag.level {
        case .none: return "good"
        case .look: return "worth a look"
        case .poor: return "needs a new scan"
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
    /// The look every page takes unless it has its own; nil is Original. A new
    /// document starts in `ScanLook.forNewDocuments`.
    var look: String? = nil

    /// Pages still being flattened.
    var waitingPages: Int { pages.filter { $0.state == .waiting }.count }

    /// Pages with a mark of either colour (a warning or a failure).
    var markedPages: Int { pages.filter { $0.flag.level != .none }.count }

    /// The first marked page, and the worst colour among them: red if any
    /// page is red, else amber. Nil when no page is marked.
    var firstMarked: (page: DocumentPage, level: PageFlag)? {
        guard let first = pages.first(where: { $0.flag.level != .none }) else { return nil }
        return (first, poorPages > 0 ? .poor : .look)
    }

    /// Pages with a red mark.
    var poorPages: Int { pages.filter { $0.flag.level == .poor }.count }

    static func new(now: Date = Date()) -> ScanDocument {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return ScanDocument(id: UUID().uuidString, name: "Scan " + formatter.string(from: now), created: now,
                            look: ScanLook.forNewDocuments.rawValue)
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
