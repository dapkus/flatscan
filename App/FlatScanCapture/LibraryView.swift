// Past documents: open one, save it again, or delete it. Select picks
// several, to share or delete together.

import SwiftUI

struct LibraryView: View {
    /// Closes this screen and goes back to the camera.
    let backToCamera: () -> Void

    @EnvironmentObject private var documents: DocumentSession
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: ScanDocument?
    @State private var editMode = EditMode.inactive
    /// The documents ticked while selecting.
    @State private var selection = Set<String>()
    @State private var confirmingDeleteSelected = false
    /// The sharing under way: it waits for pages still being made.
    @StateObject private var exporting = ExportRun()
    @State private var note: String?
    @State private var toShare: ExportFiles?
    /// Document folders that cannot be read, shown greyed and never deleted here.
    @State private var unreadable: [String] = []
    /// The document opened from the list. Set by the row's own tap, so that
    /// opening never waits on the list's selection.
    @State private var path: [String] = []

    private var selecting: Bool { editMode.isEditing }

    /// The list's selection, only while selecting. Bound all the time, the
    /// list took a tap on a row as a selection: the row stayed grey and the
    /// document did not open.
    private var selectionBinding: Binding<Set<String>>? {
        selecting ? $selection : nil
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if documents.documents.isEmpty && unreadable.isEmpty {
                    Text("No documents yet. Scan a page in Scan mode and it starts one.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding()
                } else {
                    List(selection: selectionBinding) {
                        if model.uploadsFailed {
                            Section {
                                Text("Not shared yet: \(model.uploadFailureReason ?? "the upload failed"). Will try again.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Button("Retry upload") { model.uploadPending() }
                            }
                        }
                        ForEach(documents.documents) { document in
                            Group {
                                if selecting {
                                    row(document)
                                } else {
                                    Button {
                                        path.append(document.id)
                                    } label: {
                                        HStack {
                                            row(document)
                                            Spacer(minLength: 0)
                                            Image(systemName: "chevron.right")
                                                .font(.footnote.weight(.semibold))
                                                .foregroundStyle(.tertiary)
                                                .accessibilityHidden(true)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityHint("Opens the document")
                                }
                            }
                            .tag(document.id)
                            .swipeActions {
                                Button("Delete", role: .destructive) { deleting = document }
                            }
                        }
                        ForEach(unreadable, id: \.self) { folder in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Can't open — made by a newer version?")
                                Text(folder)
                                    .font(.caption.monospaced())
                            }
                            .foregroundStyle(.secondary)
                            .selectionDisabled()
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .environment(\.editMode, $editMode)
                    .safeAreaInset(edge: .bottom) {
                        if selecting { selectionBar }
                    }
                }
            }
            .onAppear { unreadable = DocumentStore.unreadableFolders() }
            .navigationTitle(selecting && !selection.isEmpty ? "\(selection.count) selected" : "Documents")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { id in
                DocumentView(documentID: id, backToCamera: backToCamera)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !documents.documents.isEmpty {
                        Button(selecting ? "Cancel" : "Select") {
                            withAnimation { editMode = selecting ? .inactive : .active }
                            selection = []
                            note = nil
                            exporting.cancel()
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if selecting {
                        let all = Set(documents.documents.map(\.id))
                        Button(selection == all ? "Select none" : "Select all") {
                            selection = selection == all ? [] : all
                        }
                    } else {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .sheet(item: $toShare) { files in
                ActivityView(items: files.urls)
                    .simFiles(files.urls, "share")
            }
            .confirmationDialog(selection.count == 1 ? "Delete 1 document?" : "Delete \(selection.count) documents?",
                                isPresented: $confirmingDeleteSelected, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    selection.forEach { documents.deleteDocument($0) }
                    selection = []
                    withAnimation { editMode = .inactive }
                }
            } message: {
                Text("Their scans stay in Captures.")
            }
            .confirmationDialog("Delete “\(deleting?.name ?? "")”?",
                                isPresented: Binding(get: { deleting != nil },
                                                     set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible) {
                Button("Delete document", role: .destructive) {
                    if let deleting { documents.deleteDocument(deleting.id) }
                    deleting = nil
                }
            }
        }
    }

    /// What can be done to the ticked documents.
    private var selectionBar: some View {
        VStack(spacing: 6) {
            if let progress = exporting.progress {
                ExportProgress(words: progress) { exporting.cancel() }
            } else if let note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            let share = Button {
                shareSelected()
            } label: {
                Label("Share PDFs", systemImage: "square.and.arrow.up")
            }
            let delete = Button(role: .destructive) {
                confirmingDeleteSelected = true
            } label: {
                Label("Delete", systemImage: "trash")
            }
            // Side by side when they fit; stacked at large text sizes rather
            // than cut to "…".
            ViewThatFits(in: .horizontal) {
                HStack {
                    share
                    Spacer()
                    delete
                }
                VStack(alignment: .leading, spacing: 6) {
                    share
                    delete
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.bordered)
            .disabled(selection.isEmpty || exporting.progress != nil)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    /// One PDF per ticked document, in the list's order, to the share sheet.
    private func shareSelected() {
        let chosen = documents.documents.filter { selection.contains($0.id) }
        guard !chosen.isEmpty else { return }
        note = nil
        exporting.start(chosen.map(\.id), in: documents, beingMade: model.isBeingMade, making: "Making the PDFs…",
                        make: DocumentExporter.makePDFs) { result in
            note = result.urls.isEmpty ? "None of these has a flattened page, so there is nothing to share."
                                       : result.note
            if !result.urls.isEmpty { toShare = ExportFiles(urls: result.urls) }
        }
    }

    private func row(_ document: ScanDocument) -> some View {
        HStack(spacing: 12) {
            if let first = document.pages.first {
                PageThumb(documentID: document.id, page: first, number: 1)
                    .frame(width: 42, height: 56)
                    .accessibilityHidden(true)
            } else {
                Color(.secondarySystemBackground)
                    .frame(width: 42, height: 56)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(document.name)
                    .lineLimit(2)
                Text("\(LibraryView.dateFormatter.string(from: document.created)) · \(DocumentView.pageCount(document.pages.count))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                let poor = document.poorPages
                if poor > 0 {
                    Text(poor == 1 ? "1 page to check" : "\(poor) pages to check")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
