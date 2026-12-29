// The result of flattening one capture: the unrolled page, the same photo
// corrected through a single plane, and the photo itself, to flip between.

import SwiftUI
import UIKit
import Combine

enum FlattenPicture: String, CaseIterable, Identifiable {
    case flattened
    case plain
    case photo
    case text
    case shape

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flattened: return "Flattened"
        case .plain: return "Plain"
        case .photo: return "Photo"
        case .text: return "Text"
        case .shape: return "Shape"
        }
    }
}

/// The forms the read text can be shown, copied and shared in. Lines comes
/// first and is the default: the page's shape is opt-in until it has been
/// checked against the app's own reader on real pages.
enum TextForm: String, CaseIterable, Identifiable {
    /// One line of the page per line, as read.
    case lines
    /// Paragraphs, lists, and tables in columns.
    case layout
    /// The same as Markdown.
    case markdown

    var id: String { rawValue }

    var title: String {
        switch self {
        case .layout: return "Layout"
        case .markdown: return "Markdown"
        case .lines: return "Lines"
        }
    }
}

/// What the page screen's navigation bar can ask of a page.
enum PageAction {
    case processAgain
    case rotate
}

/// One press in the bar of a pager, for the page then on screen.
struct PageRequest: Equatable {
    var pageID: String
    var action: PageAction
    /// Goes up with each press, so that the same one twice is two.
    var number: Int
}

/// The page screen's navigation bar: More, Rotate and Done.
struct PageToolbar: ToolbarContent {
    let title: String
    /// An accessibility text size.
    let largeText: Bool
    /// False when there is no scan to act on: Done alone.
    let hasActions: Bool
    let redoing: Bool
    let turning: Bool
    let ask: (PageAction) -> Void
    let done: () -> Void

    var body: some ToolbarContent {
        if largeText {
            // The bar's own title is cut to "ui-screens-s…" at these
            // sizes: this one shrinks to fit instead.
            ToolbarItem(placement: .principal) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        if hasActions {
            // Running the processing again is rare: it sits in this menu.
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button("Process again") { ask(.processAgain) }
                        .disabled(redoing)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("moreMenu")
            }
            // Two items, not one HStack in one item: on iOS 26 the bar
            // draws one shared glass capsule round everything in an item
            // (and round neighbours in the same place), so the rotate icon
            // and "Done" read as a single button. The fixed spacer between
            // them splits the capsule in two.
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    ask(.rotate)
                } label: {
                    Image(systemName: "rotate.right")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(turning || redoing)
                .accessibilityLabel("Rotate")
                .accessibilityHint("Turns the page a quarter turn")
                .accessibilityIdentifier("rotateButton")
            }
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            #endif
        }
        ToolbarItem(placement: .topBarTrailing) {
            // The main button: filled, in the app's tint.
            Button("Done") { done() }
                .buttonStyle(.borderedProminent)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("resultDoneButton")
        }
    }
}

struct FlattenResultView: View {
    let captureFolder: URL
    /// The look the flattened page is shown in (a page of a document may have
    /// one). The flattened picture itself is not changed.
    var look: ScanLook = .original
    /// The screen's title, such as "Page 2 of 5". Without one (a capture
    /// opened from the Captures list) the capture's folder name is used.
    var title: String? = nil
    /// A page's mark, when it has one: why, in plain words, shown at the top
    /// of the screen under its bar, with a red dot for a clear fault and an
    /// amber one otherwise. The verdict line is then not shown, and the
    /// warning the note carries is not told again under Details.
    var note: (reason: String, poor: Bool)? = nil
    /// The picture this page is shown and saved as, and what to do when the
    /// person chooses another. Without the second (a capture that is no page of
    /// a document) the choice is only a view.
    var choice: PictureChoice = .flattened
    var onChoose: ((PictureChoice) -> Void)? = nil
    /// One page of a pager that has the navigation bar (`PageSheet`). A page
    /// there must have no bar of its own: a page put in while another slides
    /// left one bar holding another's title, and UIKit stops the app for that.
    var inPager = false
    /// What was last pressed in the pager's bar for this page.
    var request: PageRequest? = nil
    /// Tells the pager when a turn of the saved page begins and ends.
    var onTurning: ((Bool) -> Void)? = nil
    /// Tells the pager when a page of a book shows the whole book's photo or
    /// shape, where Rotate has nothing it can turn.
    var onWholeBook: ((Bool) -> Void)? = nil
    private var flagged: Bool { note != nil }

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var picture: FlattenPicture = .flattened
    @State private var display = FlattenDisplay()
    @State private var loading = true
    /// Extra quarter turns clockwise, for viewing only: used when there is no
    /// flattened page to turn for good.
    @State private var quarterTurns = 0
    /// A turn of the saved page is under way.
    @State private var turning = false
    @State private var sharedPDF: SharedPDF?
    /// Which form of the text the Text tab shows, copies and shares.
    @State private var textForm: TextForm = .layout
    /// The text in the chosen form, made once per reading and form (the
    /// layout is worked out off the main thread), with the key it was made for.
    @State private var formatted: (key: String, text: String)?
    /// Counts loads, so that text made from an older reading is not shown.
    @State private var loadCount = 0
    /// The flattened page in its look, with the key it was made for.
    @State private var lookImage: (key: String, image: UIImage)?
    /// The flattened picture's size and time when last loaded: a look is made
    /// again only when the picture itself changed (turned, made again), not
    /// on every reload (any page's flattening reloads every open page).
    @State private var flattenedStamp = ""
    @State private var makingPDF = false
    @State private var pdfFailed = false
    /// The Details under the picture are open. Closed each time a page opens.
    @State private var showingDetails = false
    /// The page's own choice has been put on screen: once, not at every load.
    @State private var choiceShown = false
    /// The Adjust edges screen, when it is open.
    @State private var adjusting: EdgesToAdjust?
    /// A plain sentence when the edges could not be opened or saved.
    @State private var edgesProblem: String?

    /// The capture this page comes from: the folder itself, or for one page of
    /// a cut spread (SpreadPages.swift), the capture folder that holds it.
    private var capture: URL { SpreadFiles.captureFolder(ofPage: captureFolder) }
    /// One page of a cut spread: it has its flattened picture and its text. The
    /// photo and the shape are the whole capture's, and are shown here to look
    /// at only. The plain picture and the edges are on the whole spread
    /// ("Join pages").
    private var isSpreadPage: Bool { SpreadFiles.isPageFolder(captureFolder) }
    /// The photo or the shape of both pages is on a book page's screen.
    private var showsWholeBook: Bool { isSpreadPage && (picture == .photo || picture == .shape) }
    private var name: String { capture.lastPathComponent }

    private var screenTitle: String { title ?? name }

    /// The least height the picture keeps, whatever is open below it.
    private var pictureMinHeight: CGFloat { typeSize.isAccessibilitySize ? 80 : 140 }

    private var redoing: Bool { model.flatteningName == name }

    /// The picture choices: Shape only for a page that has a saved shape (pages
    /// made before it was kept have none). Where no page was found the picture
    /// made is already the plain one, or the photo: it is not offered twice.
    private var choices: [FlattenPicture] {
        FlattenPicture.allCases.filter { one in
            switch one {
            case .shape: return display.shape != nil
            case .plain: return display.noPagePicture == nil && !isSpreadPage
            case .photo: return display.noPagePicture != "photo" && (!isSpreadPage || display.photo != nil)
            case .flattened, .text: return true
            }
        }
    }

    /// A choice's name: what the picture is, where no page was found.
    private func words(for one: FlattenPicture) -> String {
        guard one == .flattened, let instead = display.noPagePicture else { return one.title }
        return instead == "photo" ? FlattenPicture.photo.title : FlattenPicture.plain.title
    }

    /// The page has no outline of its own yet: adjusting its edges is the next
    /// thing to do.
    private var needsEdges: Bool {
        display.pageMissing || (display.flattened == nil && display.photo != nil && !redoing)
    }

    /// The choice made by hand. Text and Shape are views of the flattened page
    /// and choose nothing; so is Photo on a page of a book, where the photo is
    /// of both pages.
    private func choose(_ one: FlattenPicture) {
        NSLog("DIAG choose %@ was %@", one.rawValue, picture.rawValue)
        picture = one
        switch one {
        case .flattened: onChoose?(.flattened)
        case .plain: onChoose?(.plain)
        case .photo: if !isSpreadPage { onChoose?(.photo) }
        case .text, .shape: break
        }
    }

    /// Puts the page's own choice on screen when it first loads, and leaves a
    /// picture the page no longer has.
    private func settlePicture() {
        NSLog("DIAG settle shown=%d picture=%@ choice=%@ shape=%d", choiceShown ? 1 : 0, picture.rawValue, choice.rawValue, display.shape != nil ? 1 : 0)
        if !choiceShown {
            choiceShown = true
            picture = FlattenPicture(rawValue: choice.rawValue) ?? .flattened
        }
        if !choices.contains(picture) { picture = .flattened }
    }

    var body: some View {
        Group {
            if inPager {
                // The pager has the navigation bar. The stack holds still what
                // changes when the phone is turned, as NavigationStack does below.
                VStack(spacing: 0) { page }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                NavigationStack {
                    page
                        .navigationTitle(screenTitle)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            PageToolbar(title: screenTitle, largeText: typeSize.isAccessibilitySize,
                                        hasActions: true, redoing: redoing, turning: turning || showsWholeBook,
                                        ask: { act($0) }, done: { dismiss() })
                        }
                }
            }
        }
        // Outside the stack: what is inside changes when the phone is turned,
        // and that must not close the edges screen.
        .fullScreenCover(item: $adjusting) { edges in
            AdjustEdgesView(edges: edges,
                            use: { useOutline($0, edges: edges) },
                            useAutomatic: { useAutomaticOutline() })
        }
    }

    /// Everything under the navigation bar.
    private var page: some View {
        Group {
            if landscape {
                // Sideways: the picture gets the width and the full
                // height; the choice, the status and the notes go in a
                // column beside it, which scrolls when they do not fit.
                HStack(spacing: 0) {
                    pictureArea
                    ScrollView {
                        VStack(spacing: 8) {
                            markNote
                            mainAdjustButton
                            picturePicker
                            shapeHint
                            choiceNote
                            quietAdjustButton
                            status
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal)
                            detailsGroup
                        }
                        .padding(.vertical, 8)
                    }
                    // One point of padding keeps the column out of the bar's
                    // space: its lines stop under the bar and are cut off
                    // there, and do not pass beneath the floating rotate
                    // and Done buttons, which sit over this column.
                    .padding(.top, 1)
                    .frame(width: typeSize.isAccessibilitySize ? 320 : 280)
                }
            } else {
                VStack(spacing: 8) {
                    markNote
                    mainAdjustButton
                    picturePicker
                    pictureArea
                    shapeHint
                    choiceNote
                    quietAdjustButton
                    status
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                    detailsGroup
                }
            }
        }
        .sheet(item: $sharedPDF) { shared in
            ActivityView(items: [shared.url])
        }
        .onAppear { NSLog("DIAG appear %@", captureFolder.lastPathComponent); reload() }
        .task(id: lookKey) { loadLook() }
        // In a document's pager, pages off screen let go of their pictures;
        // they load again when swiped back.
        .onDisappear {
            NSLog("DIAG disappear %@", captureFolder.lastPathComponent)
            display = FlattenDisplay()
            lookImage = nil
            loading = true
        }
        .onChange(of: model.flattenGeneration) { _, _ in reload() }
        .onChange(of: showsWholeBook, initial: true) { _, shows in onWholeBook?(shows) }
        .onChange(of: request) { _, asked in
            if let asked { act(asked.action) }
        }
        .onReceive(NotificationCenter.default.publisher(for: PageTurn.didChange)) { note in
            // The page was turned, or its text read again the new way up.
            if (note.object as? String) == name { reload() }
        }
    }

    /// Does what was chosen in the navigation bar.
    private func act(_ action: PageAction) {
        switch action {
        case .processAgain: redo()
        case .rotate: turn()
        }
    }

    /// The phone is held sideways (on an iPhone, a compact height).
    private var landscape: Bool { heightClass == .compact }

    /// The page's mark, under the bar, not above it: above, at the
    /// accessibility text sizes, the bar was drawn over the picture choice.
    @ViewBuilder
    private var markNote: some View {
        if let note {
            HStack(spacing: 10) {
                Circle()
                    .fill(note.poor ? Color.red : Color.orange)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                // At the accessibility text sizes the screen is
                // taller than the phone with every line of it: there
                // it shrinks a little, then stops at three lines.
                Text(note.reason)
                    .font(.footnote)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : nil)
                    .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.6 : 1)
                    .fixedSize(horizontal: false, vertical: !typeSize.isAccessibilitySize)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal)
            .accessibilityIdentifier("pageMarkNote")
        }
    }

    /// Sideways the column is too narrow for all the segments in one row
    /// ("Flatt…"): the pictures get one row, Text and Shape another. The
    /// menu of the accessibility text sizes needs no such thing.
    @ViewBuilder
    private var picturePicker: some View {
        if landscape, !typeSize.isAccessibilitySize {
            VStack(spacing: 6) {
                pickerRow(choices.filter { $0 != .text && $0 != .shape })
                pickerRow(choices.filter { $0 == .text || $0 == .shape })
            }
            .padding(.horizontal)
        } else {
            pickerRow(choices)
                .padding(.horizontal)
        }
    }

    /// One control over some of the choices. When the choice is in the other
    /// row, none of its segments is marked.
    private func pickerRow(_ row: [FlattenPicture]) -> some View {
        Picker("Picture", selection: Binding(get: { picture }, set: { choose($0) })) {
            ForEach(row) { one in
                Text(words(for: one)).tag(one)
            }
        }
        .choicePickerStyle()
        .accessibilityIdentifier("pictureChoice")
    }

    /// A page shown as Plain or Photo is saved so too: said in one line. On a
    /// page of a book, Photo and Shape are of both pages: said instead.
    @ViewBuilder
    private var choiceNote: some View {
        if showsWholeBook {
            noteLine(picture == .photo ? "The photo of both pages." : "The shape of both pages.")
                .accessibilityIdentifier("wholeBookNote")
        } else if onChoose != nil, picture == .plain || picture == .photo {
            noteLine(picture == .plain ? "This page is saved and shared as Plain, without searchable text."
                                       : "This page is saved and shared as the photo, without searchable text.")
                .accessibilityIdentifier("pictureChoiceNote")
        }
    }

    private func noteLine(_ words: String) -> some View {
        Text(words)
            .font(.caption)
            .foregroundStyle(.secondary)
            // As the note at the top: at the accessibility text sizes the
            // picture must keep its room.
            .lineLimit(typeSize.isAccessibilitySize ? 2 : nil)
            .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.6 : 1)
            .fixedSize(horizontal: false, vertical: !typeSize.isAccessibilitySize)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
    }

    /// No page was found, or none could be made: the way to mend it, at the top.
    @ViewBuilder
    private var mainAdjustButton: some View {
        if display.canAdjust, needsEdges {
            Button { openEdges() } label: {
                Label("Adjust edges", systemImage: "crop")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal)
            .accessibilityHint("Mark the page's corners on the photo, and the page is made from them")
            .accessibilityIdentifier("adjustEdges")
        }
    }

    /// The same, small, under a page that has its outline.
    @ViewBuilder
    private var quietAdjustButton: some View {
        if display.canAdjust, !needsEdges, picture != .text, picture != .shape {
            Button { openEdges() } label: {
                Label("Adjust edges", systemImage: "crop")
                    .font(.footnote)
            }
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .accessibilityHint("Move the page's corners on the photo, and the page is made again")
            .accessibilityIdentifier("adjustEdges")
        }
    }

    /// The picture, the text or the shape: whichever is chosen.
    @ViewBuilder
    private var pictureArea: some View {
        if picture == .text {
            textPane
                .frame(maxWidth: .infinity, minHeight: pictureMinHeight, maxHeight: .infinity)
        } else if picture == .shape, let shape = display.shape {
            // Printed on the whole book's shape goes the whole book's picture.
            ShapePane(shape: shape, picture: isSpreadPage ? display.wholeFlattened : display.flattened)
                .frame(maxWidth: .infinity, minHeight: pictureMinHeight, maxHeight: .infinity)
        } else {
            ZStack {
                Color.black
                if let image = shownImage {
                    ZoomableImageView(image: image)
                    if makingLook {
                        // The flattened page shows until its look is ready.
                        ProgressView()
                            .tint(.white)
                            .padding(8)
                            .background(Color.black.opacity(0.4), in: Circle())
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            .padding(8)
                            .accessibilityLabel("Making the \(look.title) look")
                    }
                } else if loading || redoing {
                    ProgressView().tint(.white)
                } else {
                    Text(missingText)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding()
                }
            }
            .frame(maxWidth: .infinity, minHeight: pictureMinHeight, maxHeight: .infinity)
        }
    }

    /// Under the shape: how to move it. One line: shorter words where the
    /// whole sentence does not fit (the accessibility text sizes).
    @ViewBuilder
    private var shapeHint: some View {
        if picture == .shape, display.shape != nil {
            ViewThatFits(in: .horizontal) {
                Text("Drag to turn, pinch to zoom, double-tap to reset.")
                    .lineLimit(1)
                Text("Drag to turn, pinch to zoom.")
                    .lineLimit(1)
                Text("Drag, pinch, double-tap.")
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Drag to turn, pinch to zoom, double-tap to reset.")
        }
    }

    private var detailsGroup: some View {
        DisclosureGroup("Details", isExpanded: $showingDetails) {
            detailsBody
        }
        .padding(.horizontal)
        .padding(.bottom, 4)
        .accessibilityIdentifier("detailsDisclosure")
    }

    @ViewBuilder
    private var detailsBody: some View {
        let lines = words.frame(maxWidth: .infinity, alignment: .leading)
        if landscape {
            // Sideways the whole column scrolls. A scroll view of its own
            // here took its full height, and its end was cut off unreachable.
            lines
        } else {
            ScrollView { lines }
                // Open, the notes must not take the picture: at the
                // accessibility text sizes, with a note above the page
                // and a status line, the picture was squeezed to nothing.
                .frame(maxHeight: typeSize.isAccessibilitySize ? 100 : 220)
                // Scrolled lines stop at the top of the notes: unclipped,
                // they were drawn half under the "Details" line.
                .clipped()
        }
    }

    /// The text read from the flattened picture, to select, copy or share, and
    /// the PDF that carries it.
    @ViewBuilder
    private var textPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let reading = display.text, reading.totals.words > 0 {
                let text = formatted?.key == textKey ? formatted?.text : nil
                Picker("Form", selection: $textForm) {
                    ForEach(TextForm.allCases) { form in
                        Text(form.title).tag(form)
                    }
                }
                .choicePickerStyle()
                if let text {
                // Words and symbols when they fit; at large text sizes the
                // symbols alone (each keeps its name for VoiceOver), rather
                // than words cut to "…".
                ViewThatFits(in: .horizontal) {
                    textActions(text)
                    textActions(text)
                        .labelStyle(.iconOnly)
                }
                .font(.callout)
                }
                Text(String(format: "%d words in %d lines, read in %.1f s.",
                            reading.totals.words, reading.totals.lines, reading.totals.seconds))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    // Wrapped, never cut ("read i…").
                    .fixedSize(horizontal: false, vertical: true)
                if reading.isDoubtful {
                    Label("The reader was unsure of much of this. Check it against the picture.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if pdfFailed {
                    Text("The PDF could not be made.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if let text {
                    ScrollView {
                        Text(text)
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if loading || redoing {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(display.text == nil
                     ? "No text has been read for this capture. Tap More, then Process again, to flatten and read it."
                     : "No text could be read on this page.")
                    .font(.callout)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal)
        .task(id: textKey) { await makeShownText() }
    }

    /// Copy, Share and PDF for the shown text.
    private func textActions(_ text: String) -> some View {
        HStack(spacing: 16) {
            Button {
                UIPasteboard.general.string = text
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            ShareLink(item: text) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            Button {
                sharePDF()
            } label: {
                Label(makingPDF ? "Making…" : "PDF", systemImage: "doc.richtext")
            }
            .disabled(makingPDF)
            Spacer()
        }
    }

    /// Which reading and form the shown text must be made from.
    private var textKey: String { "\(loadCount) \(textForm.rawValue)" }

    /// Makes the text in the chosen form once, not on every redraw. Copy and
    /// Share give what is shown.
    private func makeShownText() async {
        let key = textKey
        guard let reading = display.text else { return }
        let form = textForm
        if form == .lines {
            formatted = (key, reading.plainText)
            return
        }
        let text = await withCheckedContinuation { (done: CheckedContinuation<String, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(returning: form == .layout ? reading.structuredText : reading.markdown)
            }
        }
        guard !Task.isCancelled, key == textKey else { return }
        formatted = (key, text)
    }

    /// The picture the page is saved as.
    private var savedAs: PictureChoice {
        guard onChoose != nil, let one = FlattenPicture(rawValue: choice.rawValue), choices.contains(one) else {
            return .flattened
        }
        return choice
    }

    private func sharePDF() {
        guard !makingPDF else { return }
        makingPDF = true
        pdfFailed = false
        SearchablePDF.makeShareFile(captureFolder: captureFolder, name: SpreadFiles.fileName(of: captureFolder),
                                    choice: savedAs, look: look) { url in
            makingPDF = false
            if let url {
                sharedPDF = SharedPDF(url: url)
            } else {
                pdfFailed = true
            }
        }
    }

    /// What is happening now, or went wrong: always in view, not under Details.
    @ViewBuilder
    private var status: some View {
        if redoing {
            Text(model.flattenStatus ?? "Flattening…")
                .font(.callout)
        } else if let edgesProblem {
            Text(edgesProblem)
                .font(.callout)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        } else if model.flattenStatusIsError, let status = model.flattenStatus {
            // A failure can name a long path: a few lines, not the picture.
            Text(status)
                .font(.callout)
                .foregroundStyle(.red)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 4)
        } else if !flagged, let report = display.report,
                  report.verdict == "check" || report.verdict == "retake" {
            // No note above the screen (a capture opened from the Captures
            // list, or a page whose mark is fine): the verdict says why here.
            Label(report.verdict == "check" ? "Check: \(report.verdictReason)"
                    : "Retake: \(report.verdictReason)",
                  systemImage: report.verdict == "check" ? "exclamationmark.triangle.fill" : "xmark.octagon.fill")
                .font(.callout)
                .foregroundStyle(report.verdict == "check" ? Color.orange : Color.red)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : nil)
                .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.6 : 1)
                .accessibilityIdentifier("resultVerdict")
        }
    }

    /// Under Details: what the picture is, the numbers in plain words, then
    /// warnings in red, then standing limits.
    @ViewBuilder
    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let report = display.report {
                Text(report.headline)
                    .font(.callout)
                // The warning the note above the screen already says is not
                // told again; any other is kept here.
                ForEach(Array(report.warnings.enumerated()), id: \.offset) { _, warning in
                    if !Self.isShown(warning, in: report) {
                        Text(warning)
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                }
                ForEach(report.details.indices, id: \.self) { index in
                    Text(report.details[index])
                        .font(.caption)
                }
                ForEach(report.notes.indices, id: \.self) { index in
                    Text(report.notes[index])
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if display.trimmed {
                    Text("This page's scan data was removed to save space, so its edges cannot be adjusted.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if !loading, !redoing {
                Text("No numbers were saved for this capture.")
                    .font(.callout)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Whether the warning is already in view, above Details: the report
    /// names the one the page's verdict was made from, and that is told
    /// either by the note above the screen (a flagged page) or by the
    /// verdict line (any other page that is not good). Anything else is kept.
    private static func isShown(_ warning: String, in report: FlattenReport) -> Bool {
        report.headingWarning == warning
    }

    private var caption: String {
        switch picture {
        case .flattened:
            if display.noPagePicture == "photo" { return "Photo: as taken. The page's edges were not found in it." }
            if display.noPagePicture != nil {
                return "Plain: the whole photo, straightened. The page's edges were not found in it."
            }
            if look != .original {
                return "Flattened, in the \(look.title) look. The flattened picture itself is kept as it was."
            }
            return "Flattened: the photo with the folds found in the depth data unrolled."
        case .plain:
            if look != .original {
                return "Plain, in the \(look.title) look: the same photo corrected as one flat plane."
            }
            return "Plain: the same photo corrected as one flat plane, as an ordinary scanner would."
        case .photo:
            if isSpreadPage { return "Photo: both pages, as taken. To look at only." }
            return display.photoTurns == 0 ? "Photo: as taken."
                : "Photo: as taken, turned to match the page."
        case .text:
            switch savedAs {
            case .flattened:
                return "Text: what the phone read on the flattened picture. The PDF shows the picture and can be searched."
            case .plain: return "Text: what the phone read on the flattened picture. The PDF shows Plain, without this text."
            case .photo: return "Text: what the phone read on the flattened picture. The PDF shows the photo, without this text."
            }
        case .shape:
            if isSpreadPage { return "Shape: both pages' fitted surface in space, at its real size and height." }
            return "Shape: the paper's fitted surface in space, at its real size and height. Drag to turn it, pinch to zoom, double-tap to reset."
        }
    }

    private var missingText: String {
        switch picture {
        case .flattened:
            return display.canAdjust ? "No flattened picture. Adjust the edges, or tap More, then Process again."
                : "No flattened picture. Tap More, then Process again, to try again."
        case .plain: return "No plain picture."
        case .photo: return "The photo could not be read."
        case .text, .shape: return ""
        }
    }

    private var shownImage: UIImage? {
        let base: UIImage?
        switch picture {
        case .flattened:
            if look != .original, let made = lookImage, made.key == lookKey {
                base = made.image
            } else {
                base = display.flattened
            }
        case .plain:
            if look != .original, let made = lookImage, made.key == lookKey {
                base = made.image
            } else {
                base = display.plain
            }
        case .photo:
            // The photo file stays as taken; the view turns it to match the page.
            base = display.photo.map { FlattenResultView.turned($0, quarterTurns: display.photoTurns) }
        case .text, .shape: base = nil
        }
        guard let base else { return nil }
        return FlattenResultView.turned(base, quarterTurns: quarterTurns)
    }

    /// The image marked to be drawn some quarter turns further clockwise. The
    /// pixels are not touched.
    private static func turned(_ image: UIImage, quarterTurns: Int) -> UIImage {
        guard quarterTurns % 4 != 0, let cgImage = image.cgImage else { return image }
        // Clockwise order of the orientations that only turn.
        let order: [UIImage.Orientation] = [.up, .right, .down, .left]
        let start = order.firstIndex(of: image.imageOrientation) ?? 0
        let next = order[(start + quarterTurns) % 4]
        return UIImage(cgImage: cgImage, scale: image.scale, orientation: next)
    }

    /// Which look of which loaded picture is wanted.
    private var lookKey: String { "\(look.rawValue) \(lookFile) \(flattenedStamp)" }

    /// The picture a look is made of: the plain one while it is shown.
    private var lookFile: String { picture == .plain ? FlattenFiles.plain : FlattenFiles.flattened }

    /// The flattened picture's size and modification time, or "" if there is none.
    private static func stamp(of captureFolder: URL) -> String {
        let path = captureFolder.appendingPathComponent(FlattenFiles.flattened).path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attributes[.size] as? NSNumber,
              let date = attributes[.modificationDate] as? Date else { return "" }
        return "\(size.int64Value)-\(date.timeIntervalSince1970)"
    }

    /// The look is wanted and not shown yet.
    private var makingLook: Bool {
        guard look != .original, lookImage?.key != lookKey else { return false }
        return picture == .flattened ? display.flattened != nil : (picture == .plain && display.plain != nil)
    }

    /// Makes (or reads back) the flattened page in its look, off the main thread.
    private func loadLook() {
        guard look != .original, loadCount > 0 else { return }
        let key = lookKey
        LookStore.loadImage(captureFolder: captureFolder, look: look, file: lookFile) { image in
            guard key == lookKey, let image else { return }
            lookImage = (key, image)
        }
    }

    private func reload() {
        loading = true
        Flattener.loadDisplay(captureFolder: captureFolder) { loaded in
            display = loaded
            loading = false
            settlePicture()
            flattenedStamp = Self.stamp(of: captureFolder)
            loadCount += 1
        }
    }

    /// A flattened page is turned for good: its pictures, its text and its
    /// place in any document. With none, only the view turns.
    private func turn() {
        guard display.flattened != nil else {
            quarterTurns = (quarterTurns + 1) % 4
            return
        }
        guard !turning, !redoing else { return }
        turning = true
        onTurning?(true)
        PageTurn.turnByHand(captureFolder: captureFolder, clockwise: true) { _ in
            turning = false
            onTurning?(false)
        }
    }

    // MARK: Edges

    private func openEdges() {
        edgesProblem = nil
        UserOutlineStore.load(captureFolder: captureFolder) { edges in
            if let edges {
                adjusting = edges
            } else {
                edgesProblem = "The photo could not be read, so its edges cannot be adjusted."
            }
        }
    }

    /// The page is made again inside the person's outline, in the background.
    private func useOutline(_ corners: [CGPoint], edges: EdgesToAdjust) {
        UserOutlineStore.save(corners, for: edges, in: captureFolder) { saved in
            guard saved else {
                edgesProblem = "The edges could not be saved. The phone may be out of space."
                return
            }
            // The page being made is what the person asked to see.
            choose(.flattened)
            model.flatten(captureFolder: captureFolder, copyAfter: false)
        }
    }

    private func useAutomaticOutline() {
        UserOutlineStore.remove(from: captureFolder) { gone in
            guard gone else {
                edgesProblem = "The automatic edges could not be put back."
                return
            }
            choose(.flattened)
            model.flatten(captureFolder: captureFolder, copyAfter: false)
        }
    }

    private func redo() {
        guard !redoing else { return }
        edgesProblem = nil
        // For one page of a cut spread, the whole capture is made again, and its pages with it.
        model.flatten(captureFolder: capture, copyAfter: false)
    }
}

/// Segments for a few short choices; at the accessibility text sizes, where
/// segments keep the system's small fixed size, a menu whose label grows
/// with the text.
struct ChoicePickerStyle: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    @ViewBuilder
    func body(content: Content) -> some View {
        if typeSize.isAccessibilitySize {
            content.pickerStyle(.menu)
        } else {
            content.pickerStyle(.segmented)
        }
    }
}

extension View {
    func choicePickerStyle() -> some View {
        modifier(ChoicePickerStyle())
    }
}

/// A PDF ready for the share sheet.
struct SharedPDF: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// An image that can be pinched to zoom and dragged about. Double-tap zooms
/// in, and again back out. The zoom is kept when the image is swapped, so the
/// same spot can be compared between pictures.
struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomingImageScrollView {
        let view = ZoomingImageScrollView(frame: .zero)
        view.setImage(image)
        return view
    }

    func updateUIView(_ uiView: ZoomingImageScrollView, context: Context) {
        uiView.setImage(image)
    }
}

final class ZoomingImageScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    private var laidOutSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 8
        bouncesZoom = true
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .black
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func setImage(_ image: UIImage) {
        if imageView.image !== image {
            imageView.image = image
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Fit the image to the view whenever the view's size changes. Zooming
        // and panning change only the bounds origin, so they are left alone.
        if bounds.size != laidOutSize {
            laidOutSize = bounds.size
            zoomScale = 1
            imageView.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
            contentOffset = .zero
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: true)
        } else {
            let point = recognizer.location(in: imageView)
            let size = CGSize(width: bounds.width / 3, height: bounds.height / 3)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                            width: size.width, height: size.height), animated: true)
        }
    }
}
