// The documents as the screens see them. Main thread only. Every change is
// written to disk at once, so a document survives the app being closed.

import Foundation
import SwiftUI

final class DocumentSession: ObservableObject {
    /// Newest first.
    @Published private(set) var documents: [ScanDocument] = []
    /// The document being scanned into; the next page joins it. Nil: the next
    /// page starts a new document.
    @Published private(set) var currentID: String? {
        didSet { defaults.set(currentID, forKey: DocumentSession.currentKey) }
    }
    /// Set by Rescan: the next scan replaces this page.
    @Published var rescanTarget: PageTarget?
    /// Set by "Add page before / after": where the next scans go.
    /// Nil: they join the end.
    @Published private(set) var insertPoint: InsertPoint?
    /// Goes up when a thumbnail is made, so the strips reload theirs.
    @Published private(set) var thumbGeneration = 0
    /// A plain sentence when something could not be saved.
    @Published var problem: String?
    /// Captures whose spread is being cut into its two pages now ("Split pages").
    @Published private(set) var splitting: Set<String> = []

    private static let currentKey = "currentDocument"
    /// Where the open document's id is kept. The unit tests give their own.
    private let defaults: UserDefaults
    private var turnWatch: NSObjectProtocol?

    deinit {
        if let turnWatch { NotificationCenter.default.removeObserver(turnWatch) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        documents = DocumentStore.loadAll()
        let saved = defaults.string(forKey: DocumentSession.currentKey)
        if let saved, documents.contains(where: { $0.id == saved }) {
            currentID = saved
        }
        // A page was turned, or read again: its thumbnail and, if it is a
        // first page, the document's name follow.
        turnWatch = NotificationCenter.default.addObserver(forName: PageTurn.didChange, object: nil,
                                                           queue: .main) { [weak self] note in
            guard let self, let capture = note.object as? String else { return }
            for document in self.documents { self.finishPages(of: capture, in: document) }
        }
    }

    /// Turns a page a quarter turn, in every file it has. Its thumbnail and
    /// text follow when the turn is done.
    func turnPage(_ target: PageTarget, clockwise: Bool) {
        guard let page = page(target), page.state == .done else { return }
        PageTurn.turnByHand(captureFolder: page.folder, clockwise: clockwise) { [weak self] done in
            if !done { self?.problem = "The page could not be turned. The phone may be out of space." }
        }
    }

    /// Names the document again from the page now first, if the person has
    /// not named it. Called when the first page changes.
    private func nameFromFirstPage(_ documentID: String) {
        guard let document = document(documentID), document.nameIsDefault,
              let first = document.pages.first, first.state == .done else { return }
        finishPage(documentID: documentID, page: first, isFirst: true)
    }

    var current: ScanDocument? {
        guard let currentID else { return nil }
        return document(currentID)
    }

    func document(_ id: String) -> ScanDocument? {
        documents.first { $0.id == id }
    }

    func page(_ target: PageTarget) -> DocumentPage? {
        document(target.documentID)?.pages.first { $0.id == target.pageID }
    }

    /// The page's place in its document, counted from 1.
    func pageNumber(_ target: PageTarget) -> Int? {
        guard let index = document(target.documentID)?.pages.firstIndex(where: { $0.id == target.pageID }) else { return nil }
        return index + 1
    }

    // MARK: Changing documents

    private func index(_ id: String) -> Int? {
        documents.firstIndex { $0.id == id }
    }

    private func store(_ document: ScanDocument) {
        if let index = index(document.id) {
            documents[index] = document
        } else {
            documents.insert(document, at: 0)
        }
        if !DocumentStore.save(document) {
            problem = "The document could not be saved. The phone may be out of space."
        }
    }

    /// A scan has just been made in Scan mode. It replaces the page Rescan
    /// named, or else joins the open document (a new one if none is open).
    /// Returns what to write in the capture's own manifest.
    func addPage(capture: String, timeLimit: Bool) -> CaptureDocumentRef {
        if let target = rescanTarget {
            rescanTarget = nil
            if var document = document(target.documentID),
               var at = document.pages.firstIndex(where: { $0.id == target.pageID }) {
                let old = document.pages[at].capture
                LookStore.forget(capture: old)
                // A page of a cut spread: the new scan replaces both pages, here.
                if document.pages[at].spreadPage != nil {
                    let keep = document.pages[at].id
                    for page in document.pages where page.capture == old {
                        try? FileManager.default.removeItem(at: DocumentStore.thumbnailURL(documentID: document.id, capture: page.thumbKey))
                    }
                    document.pages.removeAll { $0.capture == old && $0.id != keep }
                    at = document.pages.firstIndex { $0.id == keep } ?? 0
                    document.pages[at].spreadPage = nil
                }
                document.pages[at].replaced.append(old)
                document.pages[at].capture = capture
                document.pages[at].state = .waiting
                document.pages[at].verdict = nil
                document.pages[at].mark = nil
                document.pages[at].markReason = nil
                document.pages[at].timeLimit = timeLimit
                // Which picture suits was a judgement of the old scan.
                document.pages[at].picture = nil
                store(document)
                currentID = document.id
                return CaptureDocumentRef(id: document.id, page: at, replaces: old)
            }
        }
        var document = current ?? ScanDocument.new()
        let page = DocumentPage(id: UUID().uuidString, capture: capture, timeLimit: timeLimit)
        var at = document.pages.count
        if let point = insertPoint, point.documentID == document.id {
            if let after = point.afterPageID {
                // The page it was to follow may have been deleted: then the end.
                if let found = document.pages.firstIndex(where: { $0.id == after }) { at = found + 1 }
            } else {
                at = 0
            }
            // The scan after this one follows it, so a run of scans stays in order.
            insertPoint = InsertPoint(documentID: document.id, afterPageID: page.id)
        } else {
            insertPoint = nil
        }
        document.pages.insert(page, at: at)
        store(document)
        currentID = document.id
        // The place it has now. Later inserts and moves can change it; the
        // document's own list of pages is what says the order.
        return CaptureDocumentRef(id: document.id, page: at)
    }

    /// Scan into this document, the next pages going after the page named,
    /// or at the start when none is named.
    func addPages(to id: String, after pageID: String?) {
        guard let document = document(id) else { return }
        if let pageID, !document.pages.contains(where: { $0.id == pageID }) { return }
        rescanTarget = nil
        currentID = id
        insertPoint = InsertPoint(documentID: id, afterPageID: pageID)
    }

    /// Scan into this document, the next pages going before the page named.
    func addPages(to id: String, before pageID: String) {
        guard let document = document(id),
              let at = document.pages.firstIndex(where: { $0.id == pageID }) else { return }
        addPages(to: id, after: at == 0 ? nil : document.pages[at - 1].id)
    }

    /// Back to adding at the end.
    func addAtEnd() {
        insertPoint = nil
    }

    /// A few plain words on where the next scan goes, when not at the end.
    var insertWords: String? {
        guard let point = insertPoint, point.documentID == currentID,
              let document = document(point.documentID) else { return nil }
        guard let after = point.afterPageID else {
            return document.pages.isEmpty ? nil : "Adding at the start"
        }
        guard let at = document.pages.firstIndex(where: { $0.id == after }) else { return nil }
        if at == document.pages.count - 1 { return nil }
        return "Adding after page \(at + 1)"
    }

    /// A capture has been flattened, or could not be. Nothing happens if it
    /// is not a page of a document.
    func pageFlattened(capture: String, verdict: String?, succeeded: Bool,
                       mark: String? = nil, markReason: String? = nil) {
        for var document in documents {
            guard document.pages.contains(where: { $0.capture == capture }) else { continue }
            for at in document.pages.indices where document.pages[at].capture == capture {
                document.pages[at].state = succeeded ? .done : .failed
                document.pages[at].verdict = succeeded ? verdict : nil
                document.pages[at].mark = succeeded ? mark : nil
                document.pages[at].markReason = succeeded ? markReason : nil
            }
            arrangeSpread(&document, capture: capture)
            store(document)
            finishPages(of: capture, in: document)
            return
        }
    }

    // MARK: A book's two pages

    /// A capture that is a cut spread is two pages in the document, in the
    /// order they are read, unless the person joined them; any other capture
    /// is one. The pages keep their place, and the first keeps its id. Each
    /// page of a spread then takes the mark of its own picture. A page of a
    /// spread whose other page the person deleted stays alone.
    private func arrangeSpread(_ document: inout ScanDocument, capture: String) {
        let indices = document.pages.indices.filter { document.pages[$0].capture == capture }
        guard let first = indices.first, document.pages[first].state == .done else { return }
        let wanted = SpreadFiles.shownPages(DocumentStore.captureFolder(capture))
        let have = indices.map { document.pages[$0].spreadPage }
        let keptPart = wanted.count == 2 && have.count == 1 && have[0] != nil
        if !keptPart, !(have.count == wanted.count && Set(have) == Set(wanted)) {
            let base = document.pages[first]
            let ids = indices.map { document.pages[$0].id }
            // Each page of a spread has a look of its own. Joined, the whole takes the
            // first page's and keeps both; split again, each page has its own back.
            var partLooks = base.spreadLooks
            if have.count == 2, have.allSatisfy({ $0 != nil }) {
                var looks: [String?] = [nil, nil]
                for at in indices {
                    if let part = document.pages[at].spreadPage, looks.indices.contains(part) {
                        looks[part] = document.pages[at].look
                    }
                }
                partLooks = looks
            }
            for page in indices.map({ document.pages[$0] }) {
                try? FileManager.default.removeItem(at: DocumentStore.thumbnailURL(documentID: document.id, capture: page.thumbKey))
            }
            for at in indices.reversed() { document.pages.remove(at: at) }
            let made = wanted.enumerated().map { k, part -> DocumentPage in
                var page = base
                page.id = k < ids.count ? ids[k] : UUID().uuidString
                page.spreadPage = part
                if let part {
                    if let looks = partLooks, looks.indices.contains(part) { page.look = looks[part] }
                    page.spreadLooks = nil
                } else {
                    page.spreadLooks = partLooks
                }
                // Plain and Photo are pictures of the whole capture.
                if part != nil { page.picture = nil }
                if k > 0 { page.replaced = [] }
                return page
            }
            document.pages.insert(contentsOf: made, at: min(first, document.pages.count))
            // What pointed at one of the old pages points at what took its place: the
            // next scan goes after the last of them, and a rescan replaces the first.
            if let point = insertPoint, point.documentID == document.id, let after = point.afterPageID,
               ids.contains(after), let last = made.last {
                insertPoint = InsertPoint(documentID: document.id, afterPageID: last.id)
            }
            if let target = rescanTarget, target.documentID == document.id, ids.contains(target.pageID),
               !made.contains(where: { $0.id == target.pageID }), let one = made.first {
                rescanTarget = PageTarget(documentID: document.id, pageID: one.id)
            }
        }
        for at in document.pages.indices where document.pages[at].capture == capture {
            let folder = document.pages[at].folder
            guard document.pages[at].spreadPage != nil || have.contains(where: { $0 != nil }) else { continue }
            // The numbers saved with the picture this page now is.
            document.pages[at].verdict = Flattener.savedVerdict(in: folder)
            let saved = Flattener.savedMark(in: folder)
            document.pages[at].mark = saved?.mark
            document.pages[at].markReason = saved?.reason
        }
    }

    /// Thumbnails, and a name from a first page, for every page of a capture.
    private func finishPages(of capture: String, in document: ScanDocument) {
        for (at, page) in document.pages.enumerated() where page.capture == capture {
            finishPage(documentID: document.id, page: page, isFirst: at == 0)
        }
    }

    /// Shows a cut spread as one page again ("Join pages"), or shows a spread
    /// kept whole as its two pages ("Split pages"). The choice is kept with
    /// the capture. Cutting again may take a few seconds (each page is read).
    func setJoined(_ joined: Bool, for target: PageTarget) {
        guard let page = page(target), page.state == .done, !splitting.contains(page.capture) else { return }
        // A page whose other page was deleted is a page of its own: there is nothing to join.
        if joined, !hasBothPages(of: page.capture, documentID: target.documentID) { return }
        let capture = page.capture
        let folder = DocumentStore.captureFolder(capture)
        guard SpreadFiles.setJoined(joined, in: folder) else {
            problem = "The choice could not be saved. The phone may be out of space."
            return
        }
        if joined || SpreadFiles.pagesMade(folder) {
            rearrange(capture)
            return
        }
        splitting.insert(capture)
        DispatchQueue.global(qos: .userInitiated).async {
            let began = ProcessInfo.processInfo.systemUptime
            let made = SpreadPages.make(captureFolder: folder,
                                        secondsLeft: { 45 - (ProcessInfo.processInfo.systemUptime - began) })
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.splitting.remove(capture)
                if !made { self.problem = "The pages could not be cut apart. The phone may be out of space." }
                self.rearrange(capture)
            }
        }
    }

    /// The document holds both pages of this cut spread: "Join pages" is offered.
    func hasBothPages(of capture: String, documentID: String) -> Bool {
        let parts = document(documentID)?.pages.filter { $0.capture == capture }.compactMap(\.spreadPage) ?? []
        return Set(parts) == [0, 1]
    }

    private func rearrange(_ capture: String) {
        for var document in documents where document.pages.contains(where: { $0.capture == capture }) {
            let firstBefore = document.pages.first?.id
            let firstPart = document.pages.first?.spreadPage
            arrangeSpread(&document, capture: capture)
            store(document)
            finishPages(of: capture, in: document)
            if document.pages.first?.id != firstBefore || document.pages.first?.spreadPage != firstPart {
                nameFromFirstPage(document.id)
            }
        }
    }

    /// Makes the page's thumbnail and, for a first page, looks for a name.
    /// The reading happens off the main thread.
    private func finishPage(documentID: String, page: DocumentPage, isFirst: Bool) {
        let capture = page.capture, key = page.thumbKey, folder = page.folder, part = page.spreadPage
        let choice = page.choice
        DispatchQueue.global(qos: .utility).async {
            let reading = TextReader.load(captureFolder: folder)
            DocumentStore.makeThumbnail(documentID: documentID, key: key, folder: folder,
                                        turnsClockwise: reading?.totals.turnsClockwise ?? 0,
                                        choice: choice)
            let title = isFirst ? reading.flatMap { DocumentSession.title(from: $0) } : nil
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.thumbGeneration += 1
                if let title, var document = self.document(documentID), document.nameIsDefault,
                   document.pages.first?.capture == capture, document.pages.first?.spreadPage == part {
                    document.name = title
                    // Still a guess: a rescan of page 1 may find a better one.
                    self.store(document)
                }
            }
        }
    }

    /// A first picture of a page just scanned, before it is flattened.
    func makeEarlyThumbnail(documentID: String, capture: String) {
        DispatchQueue.global(qos: .utility).async {
            DocumentStore.makeThumbnail(documentID: documentID, capture: capture, turnsClockwise: 0)
            DispatchQueue.main.async { [weak self] in self?.thumbGeneration += 1 }
        }
    }

    /// A name from the first line of a page's text, or nil when the text
    /// cannot be trusted that far.
    static func title(from reading: TextReading) -> String? {
        guard !reading.isDoubtful else { return nil }
        // Top of the page first; not small print, not the footer.
        return PageTitle.pick(from: reading.lines)
    }

    func rename(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var document = document(id), document.name != trimmed else { return }
        document.name = trimmed
        document.nameIsDefault = false
        store(document)
    }

    // MARK: Looks

    /// Sets the look of every page of the document: pages with a look of
    /// their own take this one too. The pictures themselves are not changed.
    func setLook(_ look: ScanLook, documentID: String) {
        guard var document = document(documentID) else { return }
        document.look = look == .original ? nil : look.rawValue
        for at in document.pages.indices { document.pages[at].look = nil }
        store(document)
    }

    /// Sets one page's look. The same as the document's is no look of its own.
    func setLook(_ look: ScanLook, for target: PageTarget) {
        guard var document = document(target.documentID),
              let at = document.pages.firstIndex(where: { $0.id == target.pageID }) else { return }
        document.pages[at].look = look == ScanLook(stored: document.look) ? nil : look.rawValue
        store(document)
    }

    /// Sets the picture a page is shown and saved as. Its thumbnail follows.
    func setPicture(_ choice: PictureChoice, for target: PageTarget) {
        guard var document = document(target.documentID),
              let at = document.pages.firstIndex(where: { $0.id == target.pageID }),
              document.pages[at].choice != choice else { return }
        document.pages[at].picture = choice.stored
        store(document)
        finishPage(documentID: document.id, page: document.pages[at], isFirst: false)
    }

    /// Takes a page out of its document. Its capture stays on disk.
    func deletePage(_ target: PageTarget) {
        guard var document = document(target.documentID),
              let at = document.pages.firstIndex(where: { $0.id == target.pageID }) else { return }
        let page = document.pages.remove(at: at)
        try? FileManager.default.removeItem(at: DocumentStore.thumbnailURL(documentID: document.id, capture: page.thumbKey))
        // The other page of a cut spread keeps its looks.
        if !document.pages.contains(where: { $0.capture == page.capture }) { LookStore.forget(capture: page.capture) }
        if rescanTarget == target { rescanTarget = nil }
        store(document)
        if at == 0 { nameFromFirstPage(document.id) }
    }

    /// Moves a page one place: -1 earlier, +1 later.
    func movePage(_ target: PageTarget, by step: Int) {
        guard var document = document(target.documentID),
              let at = document.pages.firstIndex(where: { $0.id == target.pageID }) else { return }
        let to = at + step
        guard to >= 0, to < document.pages.count else { return }
        document.pages.swapAt(at, to)
        store(document)
        if min(at, to) == 0 { nameFromFirstPage(document.id) }
    }

    /// Moves a page to the start or the end.
    func movePage(_ target: PageTarget, toStart: Bool) {
        guard var document = document(target.documentID),
              let at = document.pages.firstIndex(where: { $0.id == target.pageID }) else { return }
        let page = document.pages.remove(at: at)
        document.pages.insert(page, at: toStart ? 0 : document.pages.count)
        store(document)
        if toStart || at == 0 { nameFromFirstPage(document.id) }
    }

    /// For a list's drag to reorder.
    func movePages(in id: String, from source: IndexSet, to destination: Int) {
        guard var document = document(id) else { return }
        let first = document.pages.first?.id
        document.pages.move(fromOffsets: source, toOffset: destination)
        store(document)
        if document.pages.first?.id != first { nameFromFirstPage(document.id) }
    }

    /// Scan into this document from now on; new pages join the end.
    func open(_ id: String) {
        guard document(id) != nil else { return }
        currentID = id
        insertPoint = nil
    }

    /// Done with the open document: the next scan starts a new one.
    func finish() {
        currentID = nil
        rescanTarget = nil
        insertPoint = nil
    }

    /// Removes a document. Its captures stay on disk until purged as uploaded.
    /// One that cannot be removed from disk stays in the list, and that is said.
    func deleteDocument(_ id: String) {
        guard DocumentStore.delete(id) else {
            problem = "The document could not be deleted."
            return
        }
        if currentID == id { currentID = nil }
        if rescanTarget?.documentID == id { rescanTarget = nil }
        if insertPoint?.documentID == id { insertPoint = nil }
        for page in document(id)?.pages ?? [] { LookStore.forget(capture: page.capture) }
        documents.removeAll { $0.id == id }
    }

    // MARK: After a launch

    /// Pages left unfinished when the app last closed. Those whose page is whole
    /// on disk are marked done; those whose capture is gone are marked failed.
    /// Returns the capture folders still to flatten, each once.
    func resume() -> [URL] {
        var todo: [URL] = []
        for var document in documents {
            var changed = false
            var arrangeLater: [String] = []
            // Pages made before marks existed: their mark, once, from the
            // numbers saved with them.
            for at in document.pages.indices where document.pages[at].state == .done && document.pages[at].mark == nil {
                let folder = document.pages[at].folder
                if let saved = Flattener.savedMark(in: folder) {
                    document.pages[at].mark = saved.mark
                    document.pages[at].markReason = saved.reason
                    changed = true
                }
            }
            // A page being made again when the app was stopped: part old, part new, or
            // half a book's two pages. It is made once more.
            for at in document.pages.indices where document.pages[at].state == .done
                && Flattener.isUnfinished(DocumentStore.captureFolder(document.pages[at].capture)) {
                document.pages[at].state = .waiting
                document.pages[at].verdict = nil
                document.pages[at].mark = nil
                document.pages[at].markReason = nil
                changed = true
            }
            for at in document.pages.indices where document.pages[at].state == .waiting {
                let folder = DocumentStore.captureFolder(document.pages[at].capture)
                let captured = FileManager.default.fileExists(atPath: folder.appendingPathComponent("capture.json").path)
                // What cannot be made again is kept as it is, if a picture of it opens.
                let keptAsItIs = (!captured || Storage.isTrimmed(folder)) && Flattener.hasPicture(in: folder)
                if Flattener.hasWholeResult(in: folder) || keptAsItIs {
                    document.pages[at].state = .done
                    document.pages[at].verdict = Flattener.savedVerdict(in: folder)
                    if let saved = Flattener.savedMark(in: folder) {
                        document.pages[at].mark = saved.mark
                        document.pages[at].markReason = saved.reason
                    }
                    changed = true
                    arrangeLater.append(document.pages[at].capture)
                } else if todo.contains(folder) {
                    // The other page of the same book.
                    continue
                } else if captured, !Storage.isTrimmed(folder) {
                    todo.append(folder)
                } else {
                    document.pages[at].state = .failed
                    changed = true
                }
            }
            for capture in arrangeLater { arrangeSpread(&document, capture: capture) }
            if changed { store(document) }
            for capture in arrangeLater { finishPages(of: capture, in: document) }
        }
        return todo
    }
}
