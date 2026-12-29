// One saving or sharing, from the tap to its files. Pages still being made are
// waited for, so that no half-made page goes out and none is left behind. A page
// that fails ends the wait for it like one that is done; the exporter then says
// that it was left out. Main thread only.

import Combine
import Foundation

final class ExportRun: ObservableObject {
    /// What is happening, for the screen. Nil when nothing runs.
    @Published private(set) var progress: String?

    private struct Request {
        var ids: [String]
        var documents: DocumentSession
        var beingMade: (String) -> Bool
        var making: String
        var make: ([ScanDocument], @escaping (ExportResult) -> Void) -> Void
        var completion: (ExportResult) -> Void
        /// Some page was not ready at first.
        var waited = false
    }

    /// The request while it waits.
    private var request: Request?
    private var watch: AnyCancellable?
    /// Goes up with each start and cancel: an answer to an earlier run is dropped.
    private var run = 0

    /// `ids`: the documents to export, as they stand when their pages are ready.
    /// `beingMade`: whether the flattener has this capture in hand or in its queue;
    /// a finished page can be there again, after Adjust edges or Process again.
    /// `making`: what to say while `make` makes the files. `completion` does not run
    /// after `cancel`, nor when every document was deleted meanwhile.
    func start(_ ids: [String], in documents: DocumentSession, beingMade: @escaping (String) -> Bool,
               making: String, make: @escaping ([ScanDocument], @escaping (ExportResult) -> Void) -> Void,
               completion: @escaping (ExportResult) -> Void) {
        cancel()
        request = Request(ids: ids, documents: documents, beingMade: beingMade, making: making,
                          make: make, completion: completion)
        // Told just before a change: looked at once it has been made.
        watch = documents.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.goOnIfReady()
        }
        goOnIfReady()
    }

    func cancel() {
        run += 1
        request = nil
        watch = nil
        if progress != nil { progress = nil }
    }

    private func goOnIfReady() {
        guard let asked = request else { return }
        var chosen = asked.ids.compactMap { asked.documents.document($0) }
        guard !chosen.isEmpty else {
            cancel()
            return
        }
        let left = chosen.reduce(0) {
            $0 + ExportRun.unfinished($1, in: asked.documents, beingMade: asked.beingMade)
        }
        if left > 0 {
            request?.waited = true
            let words = left == 1 ? "Finishing 1 page…" : "Finishing \(left) pages…"
            if progress != words { progress = words }
            return
        }
        request = nil
        watch = nil
        progress = asked.making
        if asked.waited { chosen = chosen.map(ExportRun.named) }
        let mine = run
        asked.make(chosen) { [weak self] result in
            guard let self, self.run == mine else { return }
            self.progress = nil
            asked.completion(result)
        }
    }

    /// How many of the document's pages are not in their final state yet.
    static func unfinished(_ document: ScanDocument, in documents: DocumentSession,
                           beingMade: (String) -> Bool) -> Int {
        document.pages.filter {
            $0.state == .waiting || documents.splitting.contains($0.capture) || beingMade($0.capture)
        }.count
    }

    /// A first page just made names its document a moment later: its files have that name already.
    private static func named(_ document: ScanDocument) -> ScanDocument {
        guard document.nameIsDefault, let first = document.pages.first, first.state == .done,
              let title = TextReader.load(captureFolder: first.folder).flatMap({ DocumentSession.title(from: $0) })
        else { return document }
        var document = document
        document.name = title
        return document
    }
}
