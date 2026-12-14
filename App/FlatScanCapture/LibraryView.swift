// Past documents: open one, save it again, or delete it.

import SwiftUI

struct LibraryView: View {
    /// Closes this screen and goes back to the camera.
    let backToCamera: () -> Void

    @EnvironmentObject private var documents: DocumentSession
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: ScanDocument?

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        NavigationStack {
            Group {
                if documents.documents.isEmpty {
                    Text("No documents yet. Scan a page in Scan mode and it starts one.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding()
                } else {
                    List {
                        ForEach(documents.documents) { document in
                            NavigationLink(value: document.id) {
                                row(document)
                            }
                            .swipeActions {
                                Button("Delete", role: .destructive) { deleting = document }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Documents")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { id in
                DocumentView(documentID: id, backToCamera: backToCamera)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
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
            }
        }
        .accessibilityElement(children: .combine)
    }
}
