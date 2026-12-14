// The pages of the open document, in a row under the camera, and the screen
// one page opens into.

import SwiftUI
import UIKit

/// A small picture of one page, with a spinner until it is flattened and a
/// warning mark when it deserves a second look.
struct PageThumb: View {
    let documentID: String
    let page: DocumentPage
    let number: Int

    @EnvironmentObject private var documents: DocumentSession
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(.secondarySystemBackground)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            }
            if page.state == .waiting {
                ProgressView()
                    .padding(6)
                    .background(.thinMaterial, in: Circle())
            }
        }
        .overlay(alignment: .topTrailing) {
            if page.state != .waiting, page.needsLook {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(2)
            }
        }
        .overlay(alignment: .bottomLeading) {
            Text("\(number)")
                .font(.caption2.monospacedDigit())
                .padding(.horizontal, 4)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 3))
                .padding(2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .task(id: "\(page.capture) \(documents.thumbGeneration)") {
            image = DocumentStore.thumbnail(documentID: documentID, capture: page.capture)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(number), \(page.stateWords)")
    }
}

/// The open document's pages, oldest on the left. Tap one to open it.
struct PageStripView: View {
    let document: ScanDocument
    let open: (PageTarget) -> Void

    @EnvironmentObject private var documents: DocumentSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let target = documents.rescanTarget, let number = documents.pageNumber(target) {
                HStack {
                    Text("The next scan replaces page \(number).")
                        .font(.footnote)
                    Spacer()
                    Button("Cancel") { documents.rescanTarget = nil }
                        .font(.footnote)
                        .accessibilityLabel("Cancel the rescan of page \(number)")
                }
            } else if let words = documents.insertWords {
                HStack {
                    Text(words + ".")
                        .font(.footnote)
                    Spacer()
                    Button("Add at end") { documents.addAtEnd() }
                        .font(.footnote)
                }
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        // Room for the bar that marks "at the start".
                        Color.clear.frame(width: 2)
                        ForEach(Array(document.pages.enumerated()), id: \.element.id) { index, page in
                            let target = PageTarget(documentID: document.id, pageID: page.id)
                            Button {
                                open(target)
                            } label: {
                                PageThumb(documentID: document.id, page: page, number: index + 1)
                                    .frame(width: 48, height: 64)
                                    .overlay {
                                        if documents.rescanTarget == target {
                                            RoundedRectangle(cornerRadius: 4)
                                                .stroke(Color.accentColor, lineWidth: 3)
                                        }
                                    }
                                    .overlay(alignment: .trailing) {
                                        // A bar where the next page will go.
                                        if documents.rescanTarget == nil, documents.insertWords != nil,
                                           documents.insertPoint?.afterPageID == page.id {
                                            Capsule()
                                                .fill(Color.accentColor)
                                                .frame(width: 3)
                                                .offset(x: 5)
                                        }
                                    }
                                    .overlay(alignment: .leading) {
                                        if documents.rescanTarget == nil, documents.insertWords != nil, index == 0,
                                           let point = documents.insertPoint, point.afterPageID == nil {
                                            Capsule()
                                                .fill(Color.accentColor)
                                                .frame(width: 3)
                                                .offset(x: -5)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens the page")
                            .id(page.id)
                        }
                    }
                }
                .onChange(of: document.pages.count) { _, _ in
                    // Show the page just added: mid-document after an insert, else the last.
                    if let point = documents.insertPoint, point.documentID == document.id,
                       let newest = point.afterPageID {
                        proxy.scrollTo(newest, anchor: .center)
                    } else if let last = document.pages.last {
                        proxy.scrollTo(last.id, anchor: .trailing)
                    }
                }
            }
            .frame(height: 64)
        }
    }
}

/// One page of a document: the result screen, with what can be done to the
/// page under it.
struct PageSheet: View {
    let target: PageTarget
    /// Runs after Rescan is chosen and this screen has closed.
    let onRescan: () -> Void

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var documents: DocumentSession
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false

    var body: some View {
        if let page = documents.page(target), let number = documents.pageNumber(target),
           let count = documents.document(target.documentID)?.pages.count {
            content(page)
                .safeAreaInset(edge: .bottom) { bar(page, number: number, count: count) }
        } else {
            // The page was deleted.
            Color.clear.onAppear { dismiss() }
        }
    }

    @ViewBuilder
    private func content(_ page: DocumentPage) -> some View {
        let folder = DocumentStore.captureFolder(page.capture)
        if FileManager.default.fileExists(atPath: folder.path) {
            FlattenResultView(captureFolder: folder)
                .id(page.capture)
        } else {
            NavigationStack {
                Text("This page's scan is no longer on the phone. Scan it again, or delete the page.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { dismiss() }
                        }
                    }
            }
        }
    }

    private func bar(_ page: DocumentPage, number: Int, count: Int) -> some View {
        VStack(spacing: 6) {
            Text("Page \(number) of \(count): \(page.stateWords)")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack {
                Button("Rescan") {
                    documents.open(target.documentID)
                    documents.rescanTarget = target
                    dismiss()
                    onRescan()
                }
                .accessibilityHint("The next scan replaces this page")
                Spacer()
                Button {
                    documents.movePage(target, by: -1)
                } label: {
                    Image(systemName: "arrow.left")
                }
                .disabled(number <= 1)
                .accessibilityLabel("Move page earlier")
                Button {
                    documents.movePage(target, by: 1)
                } label: {
                    Image(systemName: "arrow.right")
                }
                .disabled(number >= count)
                .accessibilityLabel("Move page later")
                Spacer()
                Button("Delete", role: .destructive) { confirmingDelete = true }
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .confirmationDialog("Delete page \(number) from the document?", isPresented: $confirmingDelete,
                            titleVisibility: .visible) {
            Button("Delete page", role: .destructive) {
                documents.deletePage(target)
                dismiss()
            }
        }
    }
}
