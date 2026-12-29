// One document: its name, its pages in order, and the ways to save it.

import SwiftUI
import UIKit

/// Files ready for the system's "save to" picker or the share sheet.
struct ExportFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}

/// The system's picker for saving files: iCloud Drive, On My iPhone, Google
/// Drive and any other place the Files app knows. It opens where the person
/// last saved.
struct ExportPicker: UIViewControllerRepresentable {
    let urls: [URL]
    /// True when the files were saved.
    let done: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: (Bool) -> Void
        init(done: @escaping (Bool) -> Void) { self.done = done }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            done(true)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            done(false)
        }
    }
}

struct DocumentView: View {
    let documentID: String
    /// Closes whatever screen this is on and goes back to the camera.
    let backToCamera: () -> Void

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var documents: DocumentSession
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var nameFocused: Bool
    @State private var openedPage: PageTarget?
    /// The saving or sharing under way: it waits for pages still being made.
    @StateObject private var exporting = ExportRun()
    @State private var note: String?
    @State private var toSave: ExportFiles?
    @State private var toShare: ExportFiles?
    /// Files that were ready while something was open over this screen, and whether
    /// they are to be shared: offered once it has closed.
    @State private var held: (files: ExportFiles, share: Bool)?
    @State private var confirmingDelete = false

    static func pageCount(_ count: Int) -> String {
        count == 1 ? "1 page" : "\(count) pages"
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        if let document = documents.document(documentID) {
            list(document)
        } else {
            Text("This document is gone.")
                .foregroundStyle(.secondary)
        }
    }

    private func list(_ document: ScanDocument) -> some View {
        let waiting = ExportRun.unfinished(document, in: documents, beingMade: model.isBeingMade)
        return List {
            Section {
                TextField("Name", text: $name)
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .onSubmit { documents.rename(documentID, to: name) }
                    .accessibilityLabel("Document name")
                Text("\(DocumentView.pageCount(document.pages.count)) · \(DocumentView.dateFormatter.string(from: document.created))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(Array(document.pages.enumerated()), id: \.element.id) { index, page in
                    Button {
                        openedPage = PageTarget(documentID: documentID, pageID: page.id)
                        #if DEBUG && targetEnvironment(simulator)
                        SimSignal.say("page-pressed")
                        #endif
                    } label: {
                        HStack(spacing: 12) {
                            PageThumb(documentID: documentID, page: page, number: index + 1)
                                .frame(width: 42, height: 56)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Page \(index + 1)")
                                if page.state == .waiting || page.needsLook {
                                    Text(page.stateWords)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Page \(index + 1), \(page.stateWords)")
                    .accessibilityHint("Opens the page. Hold for more: add a page here, retake, move, delete.")
                    .contextMenu { pageMenu(page, index: index, count: document.pages.count) }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button { scan(after: page.id) } label: {
                            Label("Add after", systemImage: "arrow.down.doc")
                        }
                        .tint(.blue)
                        Button { scan(before: page.id) } label: {
                            Label("Add before", systemImage: "arrow.up.doc")
                        }
                        .tint(.indigo)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            documents.deletePage(PageTarget(documentID: documentID, pageID: page.id))
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        Button { retake(page.id) } label: {
                            Label("Retake", systemImage: "camera")
                        }
                        .tint(.orange)
                    }
                }
                .onMove { source, destination in
                    documents.movePages(in: documentID, from: source, to: destination)
                }
                .onDelete { offsets in
                    let targets = offsets.map { PageTarget(documentID: documentID, pageID: document.pages[$0].id) }
                    targets.forEach { documents.deletePage($0) }
                }

                // The new page appears here, so the way to add it sits here.
                Button { scanAtEnd() } label: {
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            .frame(width: 42, height: 56)
                            .overlay { Image(systemName: "plus") }
                            .accessibilityHidden(true)
                        Text("Add page")
                    }
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Scans a page onto the end of the document")
            } header: {
                Text("Pages")
            } footer: {
                if document.pages.count > 1 {
                    Text("Hold and drag a page to move it. Hold a page, or swipe it, to add a page before or after it.")
                } else if !document.pages.isEmpty {
                    Text("Hold a page, or swipe it, to add a page before or after it.")
                }
            }

            Section {
                Picker("Look", selection: Binding(
                    get: { ScanLook(stored: document.look) },
                    set: { documents.setLook($0, documentID: documentID) })) {
                    ForEach(ScanLook.allCases) { look in
                        Text(look.shortTitle).tag(look)
                            .accessibilityLabel(look.title)
                    }
                }
                .choicePickerStyle()
                .disabled(document.pages.isEmpty)
            } header: {
                Text("Look")
            } footer: {
                Text(lookFooter(document))
            }

            Section("Save") {
                Group {
                    Button("Save PDF…") { export(.pdf, share: false) }
                    Button("Save JPEGs…") { export(.jpegs, share: false) }
                    Button("Save PNGs…") { export(.pngs, share: false) }
                    Button("Save text…") { export(.text, share: false) }
                    Button("Save text as Markdown…") { export(.markdown, share: false) }
                    Button("Share PDF…") { export(.pdf, share: true) }
                }
                .disabled(exporting.progress != nil || document.pages.isEmpty)
                if let progress = exporting.progress {
                    ExportProgress(words: progress) { exporting.cancel() }
                } else if waiting > 0 {
                    Text(waiting == 1 ? "1 page is still being made. Saving or sharing waits for it."
                                      : "\(waiting) pages are still being made. Saving or sharing waits for them.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Button("Delete document", role: .destructive) { confirmingDelete = true }
            } footer: {
                Text("Deleting a document leaves its scans in Captures.")
            }
        }
        .navigationTitle("Document")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { scanAtEnd() } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add page")
                EditButton()
            }
        }
        .onAppear { name = document.name }
        .onChange(of: document.name) { _, new in
            // A name found in the first page's text arrives after the fact.
            if !nameFocused { name = new }
        }
        .onChange(of: nameFocused) { _, focused in
            if !focused { documents.rename(documentID, to: name) }
        }
        .onDisappear { documents.rename(documentID, to: name) }
        .fullScreenCover(item: $openedPage, onDismiss: {
            #if DEBUG && targetEnvironment(simulator)
            SimSignal.say("page-closed")
            #endif
            offerHeld()
        }) { target in
            PageSheet(target: target) {
                // Rescan: once the page has closed, back to the camera.
                exporting.cancel()
                held = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { backToCamera() }
            }
            .environmentObject(model)
            .environmentObject(documents)
        }
        .sheet(item: $toSave) { files in
            ExportPicker(urls: files.urls) { saved in
                toSave = nil
                if saved { note = "Saved." }
            }
            .simFiles(files.urls, "save")
            .ignoresSafeArea()
        }
        .sheet(item: $toShare) { files in
            ActivityView(items: files.urls)
                .simFiles(files.urls, "share")
        }
        .confirmationDialog("Delete this document?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete document", role: .destructive) {
                exporting.cancel()
                held = nil
                documents.deleteDocument(documentID)
                dismiss()
            }
        }
        .onChange(of: confirmingDelete) { _, asking in
            if !asking { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { offerHeld() } }
        }
    }

    /// What the chosen look does, that it is only a view, and which pages
    /// have a look of their own.
    private func lookFooter(_ document: ScanDocument) -> String {
        var text = ScanLook(stored: document.look).caption
            + " Every page and what you save take this look; the scan itself is kept, so it can be changed back at any time."
        let own = document.pages.indices.filter { document.pages[$0].look != nil }.map { String($0 + 1) }
        if own.count == 1 {
            text += " Page \(own[0]) has a look of its own; choosing here changes it too."
        } else if own.count > 1 {
            text += " Pages \(own.joined(separator: ", ")) have looks of their own; choosing here changes them too."
        }
        let photos = document.pages.indices.filter { document.pages[$0].choice == .photo }.map { String($0 + 1) }
        if photos.count == 1 {
            text += " Page \(photos[0]) is shown as its photo, which no look changes."
        } else if photos.count > 1 {
            text += " Pages \(photos.joined(separator: ", ")) are shown as their photos, which no look changes."
        }
        return text
    }

    @ViewBuilder
    private func pageMenu(_ page: DocumentPage, index: Int, count: Int) -> some View {
        let target = PageTarget(documentID: documentID, pageID: page.id)
        Button { scan(before: page.id) } label: {
            Label("Add page before", systemImage: "arrow.up.doc")
        }
        Button { scan(after: page.id) } label: {
            Label("Add page after", systemImage: "arrow.down.doc")
        }
        Button { retake(page.id) } label: {
            Label("Retake", systemImage: "camera")
        }
        if page.state == .done {
            Divider()
            Button { documents.turnPage(target, clockwise: false) } label: {
                Label("Rotate left", systemImage: "rotate.left")
            }
            Button { documents.turnPage(target, clockwise: true) } label: {
                Label("Rotate right", systemImage: "rotate.right")
            }
        }
        if count > 1 {
            Divider()
            Button { documents.movePage(target, by: -1) } label: {
                Label("Move up", systemImage: "arrow.up")
            }
            .disabled(index == 0)
            Button { documents.movePage(target, by: 1) } label: {
                Label("Move down", systemImage: "arrow.down")
            }
            .disabled(index == count - 1)
            Button { documents.movePage(target, toStart: true) } label: {
                Label("Move to start", systemImage: "arrow.up.to.line")
            }
            .disabled(index == 0)
            Button { documents.movePage(target, toStart: false) } label: {
                Label("Move to end", systemImage: "arrow.down.to.line")
            }
            .disabled(index == count - 1)
        }
        Divider()
        Button(role: .destructive) { documents.deletePage(target) } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    /// Back to the camera; the next pages join the end.
    private func scanAtEnd() {
        documents.rename(documentID, to: name)
        documents.open(documentID)
        backToCamera()
    }

    /// Back to the camera; the next pages go after this page.
    private func scan(after pageID: String) {
        documents.rename(documentID, to: name)
        documents.addPages(to: documentID, after: pageID)
        backToCamera()
    }

    /// Back to the camera; the next pages go before this page.
    private func scan(before pageID: String) {
        documents.rename(documentID, to: name)
        documents.addPages(to: documentID, before: pageID)
        backToCamera()
    }

    /// Back to the camera; the next scan replaces this page.
    private func retake(_ pageID: String) {
        documents.rename(documentID, to: name)
        documents.open(documentID)
        documents.rescanTarget = PageTarget(documentID: documentID, pageID: pageID)
        backToCamera()
    }

    private func export(_ kind: ExportKind, share: Bool) {
        nameFocused = false
        documents.rename(documentID, to: name)
        guard let document = documents.document(documentID) else { return }
        note = nil
        held = nil
        let making: String
        switch kind {
        case .pdf: making = "Making the PDF…"
        case .jpegs, .pngs: making = "Making the pictures…"
        case .text, .markdown: making = "Gathering the text…"
        }
        exporting.start([document.id], in: documents, beingMade: model.isBeingMade, making: making,
                        make: { DocumentExporter.make(kind, document: $0[0], completion: $1) }) { result in
            note = result.note
            guard !result.urls.isEmpty else { return }
            held = (ExportFiles(urls: result.urls), share)
            // Nothing can open over an open page or question: the files wait for it to close.
            if openedPage == nil, !confirmingDelete { offerHeld() }
        }
    }

    private func offerHeld() {
        guard let ready = held else { return }
        held = nil
        if ready.share { toShare = ready.files } else { toSave = ready.files }
    }
}

/// What a saving or sharing is doing, with a way out.
struct ExportProgress: View {
    let words: String
    let cancel: () -> Void

    var body: some View {
        HStack {
            ProgressView()
            Text(words)
            Spacer()
            Button("Cancel", action: cancel)
                .buttonStyle(.borderless)
                // Not "Cancel" alone, which is also the system's save picker's.
                .accessibilityLabel("Cancel export")
        }
        .font(.footnote)
    }
}
