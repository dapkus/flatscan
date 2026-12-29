// The pages of the open document, in a row under the camera, and the screen
// one page opens into.

import SwiftUI
import UIKit

/// A small picture of one page, with a spinner until it is flattened and a
/// quiet mark when it deserves a second look: an amber dot, or a red one for
/// a clear fault. Opening the page says why.
struct PageThumb: View {
    let documentID: String
    let page: DocumentPage
    let number: Int

    @EnvironmentObject private var documents: DocumentSession
    @State private var image: UIImage?

    /// The look the page is shown in.
    private var look: ScanLook {
        documents.document(documentID)?.pageLook(page) ?? .original
    }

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
            let level = page.flag.level
            if level != .none {
                Circle()
                    .fill(level == .poor ? Color.red : Color.orange)
                    .frame(width: 8, height: 8)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1))
                    .padding(3)
            }
        }
        .overlay(alignment: .bottomLeading) {
            Text("\(number)")
                .font(.caption2.monospacedDigit())
                // Sized for the thumbnail: past this it grew larger than the
                // picture. The page's number is in its spoken label.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.horizontal, 4)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 3))
                .padding(2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .task(id: "\(page.thumbKey) \(documents.thumbGeneration) \(look.rawValue)") {
            let plain = DocumentStore.thumbnail(documentID: documentID, capture: page.thumbKey)
            guard let plain, look != .original else {
                image = plain
                return
            }
            // The look, worked out on the small picture, off the main thread.
            let folder = page.folder
            let chosen = look
            let made = await withCheckedContinuation { (done: CheckedContinuation<UIImage?, Never>) in
                DispatchQueue.global(qos: .utility).async {
                    done.resume(returning: LookStore.smallImage(plain, look: chosen, captureFolder: folder))
                }
            }
            if !Task.isCancelled { image = made ?? plain }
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

/// The pages of a document, one screen each: swipe sideways, or use the
/// arrows, to go between them. What can be done to the page on screen sits
/// under it.
struct PageSheet: View {
    /// The document, and the page to open on.
    let target: PageTarget
    /// Runs after Rescan is chosen and this screen has closed.
    let onRescan: () -> Void

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var documents: DocumentSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var confirmingDelete = false
    /// The page on screen.
    @State private var pageID: String
    /// Where the page on screen sat, so that when it is deleted its
    /// neighbour takes its place.
    @State private var lastIndex = 0
    /// The last press in the navigation bar, handed to the page it was for.
    @State private var request: PageRequest?
    /// Pages being turned now, by `thumbKey`.
    @State private var turning: Set<String> = []
    /// Book pages showing the photo or shape of both pages, by `thumbKey`.
    @State private var wholeBook: Set<String> = []

    init(target: PageTarget, onRescan: @escaping () -> Void) {
        self.target = target
        self.onRescan = onRescan
        _pageID = State(initialValue: target.pageID)
    }

    var body: some View {
        if let pages = documents.document(target.documentID)?.pages, !pages.isEmpty {
            let index = pages.firstIndex { $0.id == pageID } ?? min(lastIndex, pages.count - 1)
            let shown = pages[index]
            let title = "Page \(index + 1) of \(pages.count)"
            // One navigation bar, here, for the page on screen. With one in each
            // page, a page put in mid-swipe (a book cut in two) stopped the app.
            NavigationStack {
                VStack(spacing: 0) {
                    TabView(selection: $pageID) {
                        ForEach(pages) { page in
                            content(page)
                                .tag(page.id)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    bar(pages, index: index)
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    PageToolbar(title: title, largeText: typeSize.isAccessibilitySize,
                                hasActions: hasScan(shown),
                                redoing: model.flatteningName == shown.capture,
                                turning: turning.contains(shown.thumbKey) || wholeBook.contains(shown.thumbKey),
                                ask: { action in
                                    request = PageRequest(pageID: shown.id, action: action,
                                                          number: (request?.number ?? 0) + 1)
                                },
                                done: { dismiss() })
                }
            }
            .onAppear { lastIndex = index }
            .onChange(of: pageID) { _, id in
                if let at = pages.firstIndex(where: { $0.id == id }) { lastIndex = at }
            }
            .onChange(of: pages.map(\.id)) { _, ids in
                // The page on screen was deleted: show the one that took its place.
                if !ids.isEmpty, !ids.contains(pageID) {
                    pageID = ids[min(lastIndex, ids.count - 1)]
                } else if let at = ids.firstIndex(of: pageID) {
                    // A page put in or taken out before it moved it.
                    lastIndex = at
                }
            }
        } else {
            // The last page was deleted, or the document.
            Color.clear.onAppear { dismiss() }
        }
    }

    /// The capture's own folder is what says the scan is still on the phone: a
    /// page of a book is cut again, in a new folder, when its capture is made again.
    private func hasScan(_ page: DocumentPage) -> Bool {
        FileManager.default.fileExists(atPath: DocumentStore.captureFolder(page.capture).path)
    }

    /// One page. It has no navigation bar: the pager's is for the page on screen.
    @ViewBuilder
    private func content(_ page: DocumentPage) -> some View {
        let folder = page.folder
        let key = page.thumbKey
        if hasScan(page) {
            FlattenResultView(captureFolder: folder,
                              look: documents.document(target.documentID)?.pageLook(page) ?? .original,
                              note: page.flag.level == .none ? nil
                                  : (page.flag.reason, page.flag.level == .poor),
                              choice: page.choice,
                              onChoose: { choice in
                                  let shown = PageTarget(documentID: target.documentID, pageID: page.id)
                                  documents.setPicture(choice, for: shown)
                              },
                              inPager: true,
                              request: request?.pageID == page.id ? request : nil,
                              onTurning: { on in
                                  if on { turning.insert(key) } else { turning.remove(key) }
                              },
                              onWholeBook: { on in
                                  if on { wholeBook.insert(key) } else { wholeBook.remove(key) }
                              })
                .id(page.thumbKey)
        } else {
            Text("This page's scan is no longer on the phone. Scan it again, or delete the page.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// On a page of a book cut in two, "Join pages" shows the spread as one
    /// page while the document holds both; on a spread shown whole, "Split
    /// pages" shows its two pages again.
    /// Nothing on any other page.
    @ViewBuilder
    private func spreadControl(_ page: DocumentPage, target shown: PageTarget) -> some View {
        if page.state == .done {
            if documents.splitting.contains(page.capture) {
                ProgressView()
                    .accessibilityLabel("Cutting the two pages apart")
            } else if page.spreadPage != nil {
                // A page whose other page was deleted is a page of its own: no Join.
                if documents.hasBothPages(of: page.capture, documentID: target.documentID) {
                Button {
                    // The joined spread keeps the id of the first of its pages.
                    if let first = documents.document(target.documentID)?.pages.first(where: { $0.capture == page.capture }) {
                        pageID = first.id
                    }
                    documents.setJoined(true, for: shown)
                } label: {
                    Label("Join pages", systemImage: "rectangle.split.2x1.slash")
                }
                .accessibilityHint("Shows the book's two pages as one page")
                .accessibilityIdentifier("joinPages")
                }
            } else if SpreadFiles.joined(in: page.folder) {
                // Only a spread is ever joined: the choice is forgotten when the
                // capture is made again and is no spread (Flattener.swift).
                Button {
                    documents.setJoined(false, for: shown)
                } label: {
                    Label("Split pages", systemImage: "rectangle.split.2x1")
                }
                .accessibilityHint("Shows the book's two pages as two pages, cut at the gutter")
                .accessibilityIdentifier("splitPages")
            }
        }
    }

    /// The next scan replaces this page: close, and back to the camera.
    private func rescan(_ shown: PageTarget) {
        documents.open(target.documentID)
        documents.rescanTarget = shown
        dismiss()
        onRescan()
    }

    private func bar(_ pages: [DocumentPage], index: Int) -> some View {
        let page = pages[index]
        let number = index + 1
        let shown = PageTarget(documentID: target.documentID, pageID: page.id)
        let look = documents.document(target.documentID)?.pageLook(page) ?? .original
        // The page's number is in the title. Here only a quiet word, and only
        // for a page that is not good.
        let flag = page.flag
        let status: Text? = (flag.level == .none && page.state == .done) ? nil
            : Text(String(page.stateWords.prefix(1)).uppercased() + String(page.stateWords.dropFirst()))
                .foregroundStyle(.secondary)
        // The one way to scan the page again: tinted like the note above when
        // the page is flagged, so the two read as one.
        let warningTint: Color? = flag.level == .none ? nil : (flag.level == .poor ? Color.red : Color.orange)
        // This page's look; the document's is set on the document's screen. A
        // page shown as its photo has none.
        let lookMenu = Menu {
            Picker("Look of this page", selection: Binding(
                get: { look },
                set: { documents.setLook($0, for: shown) })) {
                ForEach(ScanLook.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
        } label: {
            Label(look.title, systemImage: "circle.lefthalf.filled")
        }
        .disabled(page.state != .done)
        .accessibilityLabel("Look of this page: \(look.title)")
        .accessibilityHint("Changes how this page is shown and saved. The scan itself is kept.")
        let rescanButton = Button("Rescan") { rescan(shown) }
            .tint(warningTint)
            .accessibilityHint("The next scan replaces this page")
        let previous = Button {
            withAnimation { pageID = pages[index - 1].id }
        } label: {
            Image(systemName: "chevron.left")
        }
        .disabled(index == 0)
        .accessibilityLabel("Previous page")
        let next = Button {
            withAnimation { pageID = pages[index + 1].id }
        } label: {
            Image(systemName: "chevron.right")
        }
        .disabled(index == pages.count - 1)
        .accessibilityLabel("Next page")
        let delete = Button("Delete", role: .destructive) { confirmingDelete = true }
        let spreadButton = spreadControl(page, target: shown)
        // Each row on one line when it fits; at large text sizes it is
        // stacked rather than cut to "…".
        let rows = VStack(spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    if let status { status }
                    Spacer()
                    spreadButton
                    if page.choice != .photo { lookMenu }
                }
                VStack(alignment: .leading, spacing: 4) {
                    if let status {
                        status
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    spreadButton
                    if page.choice != .photo { lookMenu }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.footnote)
            ViewThatFits(in: .horizontal) {
                HStack {
                    rescanButton
                    Spacer()
                    previous
                    next
                    Spacer()
                    delete
                }
                VStack(spacing: 6) {
                    HStack {
                        rescanButton
                        Spacer()
                        delete
                    }
                    HStack(spacing: 24) {
                        previous
                        next
                    }
                }
            }
            .buttonStyle(.bordered)
        }
        return Group {
            if heightClass == .compact {
                // Sideways the height is short: the two rows as one when
                // they fit, so the bar takes as little of it as it can.
                ViewThatFits(in: .horizontal) {
                    HStack {
                        if let status {
                            status
                                .font(.footnote)
                        }
                        spreadButton
                            .font(.footnote)
                        if page.choice != .photo {
                            lookMenu
                                .font(.footnote)
                        }
                        Spacer()
                        rescanButton
                        previous
                        next
                        Spacer()
                        delete
                    }
                    .buttonStyle(.bordered)
                    rows
                }
            } else {
                rows
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .confirmationDialog("Delete page \(number) from the document?", isPresented: $confirmingDelete,
                            titleVisibility: .visible) {
            // The next page, or else the one before, takes its place.
            Button("Delete page", role: .destructive) { documents.deletePage(shown) }
        }
    }
}
