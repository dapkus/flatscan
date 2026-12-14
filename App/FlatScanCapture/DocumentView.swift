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
    @State private var working: String?
    @State private var note: String?
    @State private var toSave: ExportFiles?
    @State private var toShare: ExportFiles?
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
        let waiting = document.pages.filter { $0.state == .waiting }.count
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

            Section("Pages") {
                if document.pages.isEmpty {
                    Text("No pages. Scan one to add it.")
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(document.pages.enumerated()), id: \.element.id) { index, page in
                    Button {
                        openedPage = PageTarget(documentID: documentID, pageID: page.id)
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
                }
                .onMove { source, destination in
                    documents.movePages(in: documentID, from: source, to: destination)
                }
                .onDelete { offsets in
                    let targets = offsets.map { PageTarget(documentID: documentID, pageID: document.pages[$0].id) }
                    targets.forEach { documents.deletePage($0) }
                }
            }

            Section("Save") {
                Button("Save PDF…") { export(.pdf, share: false) }
                Button("Save JPEGs…") { export(.jpegs, share: false) }
                Button("Save text…") { export(.text, share: false) }
                Button("Share PDF…") { export(.pdf, share: true) }
                if let working {
                    HStack {
                        ProgressView()
                        Text(working)
                    }
                    .font(.footnote)
                } else if waiting > 0 {
                    Text(waiting == 1 ? "1 page is still being made. It is left out until it is ready."
                                      : "\(waiting) pages are still being made. They are left out until they are ready.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(working != nil || document.pages.isEmpty)

            Section {
                Button("Scan more pages") {
                    documents.rename(documentID, to: name)
                    documents.open(documentID)
                    backToCamera()
                }
                Button("Delete document", role: .destructive) { confirmingDelete = true }
            } footer: {
                Text("Deleting a document leaves its scans in Captures.")
            }
        }
        .navigationTitle("Document")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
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
        .sheet(item: $openedPage) { target in
            PageSheet(target: target) {
                // Rescan: once the page has closed, back to the camera.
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
            .ignoresSafeArea()
        }
        .sheet(item: $toShare) { files in
            ActivityView(items: files.urls)
        }
        .confirmationDialog("Delete this document?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete document", role: .destructive) {
                documents.deleteDocument(documentID)
                dismiss()
            }
        }
    }

    private func export(_ kind: ExportKind, share: Bool) {
        nameFocused = false
        documents.rename(documentID, to: name)
        guard let document = documents.document(documentID) else { return }
        note = nil
        switch kind {
        case .pdf: working = "Making the PDF…"
        case .jpegs: working = "Making the pictures…"
        case .text: working = "Gathering the text…"
        }
        DocumentExporter.make(kind, document: document) { result in
            working = nil
            note = result.note
            guard !result.urls.isEmpty else { return }
            if share {
                toShare = ExportFiles(urls: result.urls)
            } else {
                toSave = ExportFiles(urls: result.urls)
            }
        }
    }
}
