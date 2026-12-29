import FlattenKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var documents: DocumentSession
    @Environment(\.scenePhase) private var scenePhase
    /// At the accessibility text sizes some rows are laid out another way,
    /// so that no control is cut to "…".
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showingCaptures = false
    @State private var showingLibrary = false
    /// A page of the open document, opened from the strip.
    @State private var openedPage: PageTarget?
    /// The document screen, after Done.
    @State private var finishedDocument: FinishedDocument?
    @State private var choosingCopyFolder = false
    @State private var showingS3Settings = false
    @AppStorage(TestSheets.Key.shareScans) private var shareScans = false
    /// The settings sheet: everything but the picture, the instruction and
    /// the shutter row.
    @State private var showingSettings = false
    @State private var showingTestSheets = false
    @State private var askingToShare = false
    /// "Free up space": what it would remove, once worked out. Asked from the
    /// message under the camera view, or from the settings sheet.
    @State private var freeUpPlan: Storage.Plan?
    @State private var settingsFreeUpPlan: Storage.Plan?

    var body: some View {
        Group {
            if model.hasLiDAR {
                captureScreen
            } else {
                noLiDARScreen
            }
        }
        // The screen's shape tells when it has turned; the camera view and
        // what is drawn over it follow (AppModel.noteViewOrientation).
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { model.noteViewOrientation(landscape: geo.size.width > geo.size.height) }
                    .onChange(of: geo.size) { _, size in
                        model.noteViewOrientation(landscape: size.width > size.height)
                    }
            }
        }
        .onAppear {
            if scenePhase == .active { model.activate() }
        }
        // The flashlight never stays lit once this screen is gone.
        .onDisappear { model.torchOff() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.activate()
            } else if phase == .background {
                model.deactivate()
            }
        }
        .sheet(isPresented: $showingCaptures) {
            CapturesView()
                .environmentObject(model)
        }
        .sheet(isPresented: $showingSettings) {
            settingsSheet
        }
        .onChange(of: showingSettings) { _, _ in noteSheets() }
        .onChange(of: shareScans) { _, on in
            if on { model.uploadPending() }
        }
        // The sheet never stays over a scan; the camera runs under it.
        .onChange(of: model.isCapturing) { _, capturing in
            if capturing { showingSettings = false }
        }
        .onChange(of: showingTestSheets) { _, _ in noteSheets() }
        .onAppear {
            // Asked once: scans are test data only with the person's say-so.
            if UserDefaults.standard.object(forKey: TestSheets.Key.shareScans) == nil {
                askingToShare = true
            }
        }
        .alert("Share your scans for testing?", isPresented: $askingToShare) {
            Button("Share") { UserDefaults.standard.set(true, forKey: TestSheets.Key.shareScans) }
            Button("Not now", role: .cancel) { UserDefaults.standard.set(false, forKey: TestSheets.Key.shareScans) }
        } message: {
            Text("Each scan is uploaded to the developer's test storage to improve the app. Scan only papers you are happy to share. You can change this under Test sheets.")
        }
        .sheet(isPresented: $showingLibrary) {
            LibraryView(backToCamera: { showingLibrary = false })
                .environmentObject(model)
                .environmentObject(documents)
        }
        .fullScreenCover(item: $openedPage) { target in
            PageSheet(target: target, onRescan: {})
                .environmentObject(model)
                .environmentObject(documents)
        }
        .sheet(item: $finishedDocument) { finished in
            NavigationStack {
                DocumentView(documentID: finished.id, backToCamera: { finishedDocument = nil })
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Close") { finishedDocument = nil }
                        }
                    }
            }
            .environmentObject(model)
            .environmentObject(documents)
        }
        .alert("Could not save", isPresented: Binding(get: { documents.problem != nil },
                                                      set: { if !$0 { documents.problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(documents.problem ?? "")
        }
        .modifier(FreeUpAlert(plan: $freeUpPlan, text: freeUpText) {
            model.freeUp(uploadedOnly: false, wholeCaptures: true)
        })
        .onChange(of: showingCaptures) { _, _ in noteSheets() }
        .onChange(of: showingLibrary) { _, _ in noteSheets() }
        .onChange(of: openedPage) { _, _ in noteSheets() }
        .onChange(of: finishedDocument) { _, _ in noteSheets() }
        .onChange(of: showingS3Settings) { _, _ in noteSheets() }
        .onChange(of: choosingCopyFolder) { _, _ in noteSheets() }
    }

    /// "Version 0.2 (74)": the version from App/project.yml, then the build
    /// number TestFlight gave it. Shown at the foot of Settings.
    static var versionLine: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(version) (\(build))"
    }

    /// Settings, in a sheet over the running camera. "This scan" first: in
    /// Manual mode those values are set for every test scan.
    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Section("This scan") {
                    thisScanRows
                }
                Section("Sharing") {
                    s3Row
                }
                if model.scanMode == .manual {
                    Section("After a capture") {
                        manualAfterRows
                    }
                }
                Section {
                    testSheetsRow
                }
                Section {
                    storageRow(inSettings: true)
                } header: {
                    Text("Storage")
                } footer: {
                    Text(Self.versionLine)
                }
            }
            .font(.callout)
            .disabled(model.isCapturing)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { showingSettings = false }
                }
            }
        }
        // Half height shows only the first rows at the accessibility text
        // sizes, so there it opens full height.
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        // Opened from here only, so presented from the sheet.
        .sheet(isPresented: $showingS3Settings) {
            S3SettingsView()
                .environmentObject(model)
        }
        .sheet(isPresented: $showingTestSheets) {
            TestSheetsView { label, notes in
                model.label = label
                model.notes = notes
            }
        }
        .fileImporter(isPresented: $choosingCopyFolder,
                      allowedContentTypes: [.folder],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let folder = urls.first {
                    model.setCopyFolder(folder)
                }
            case .failure(let error):
                model.reportCopyFailure("Cannot use that folder: \(error.localizedDescription)")
            }
        }
        .modifier(FreeUpAlert(plan: $settingsFreeUpPlan, text: freeUpText) {
            model.freeUp(uploadedOnly: false, wholeCaptures: true)
        })
    }

    /// Tells the model whether a sheet covers the camera, so that no scan
    /// starts by itself under it.
    private func noteSheets() {
        model.sheetShowing = showingCaptures || showingS3Settings || choosingCopyFolder || showingTestSheets
            || showingLibrary || openedPage != nil || finishedDocument != nil || showingSettings
    }

    /// Done: the open document is finished and its screen shown. The next
    /// scan starts a new document, unless "Add page" reopens this one.
    private func finishDocument() {
        guard let current = documents.current else { return }
        documents.finish()
        finishedDocument = FinishedDocument(id: current.id)
    }

    /// Scan mode's own feedback: outline, one instruction, hold-to-fill ring.
    private var scanFeedback: Bool {
        model.scanMode == .auto
    }

    /// "Copy captures to: <folder>" with Choose… and, when set, Clear.
    private var copyFolderRow: some View {
        HStack {
            Text("Copy captures to: \(model.copyFolderName ?? model.copyFolderPlaceholder)")
                .lineLimit(2)
            Spacer()
            Button("Choose…") { choosingCopyFolder = true }
            if model.copyFolderURL != nil {
                Button("Clear") { model.clearCopyFolder() }
            }
        }
        .buttonStyle(.borderless)
    }

    /// "Upload captures to S3: On" with a button that opens the form.
    private var s3Row: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The one switch for sharing, here beside the upload status it
            // governs. The Test sheets screen shows the same switch.
            Toggle("Share my scans for testing", isOn: $shareScans)
            WordsAndButton {
                Text("Upload captures to S3: \(model.s3Summary)")
            } button: {
                Button("Set up…") { showingS3Settings = true }
            }
        }
    }

    /// What "Free up space" will do, in plain words.
    private func freeUpText(_ plan: Storage.Plan?) -> String {
        guard let plan else { return "" }
        var lines: [String] = []
        if plan.trimCount > 0 {
            lines.append("The depth frames and spare photos of \(plan.trimCount) older scan(s): \(Storage.text(plan.trimBytes)). Each page keeps its pictures, its text and the photo it was made from, but cannot be flattened again.")
        }
        if plan.deleteCount > 0 {
            lines.append("\(plan.deleteCount) uploaded test scan(s) that are in no document: \(Storage.text(plan.deleteBytes)).")
        }
        if lines.isEmpty {
            lines.append("FlatScan has nothing it can safely remove. The newest \(Storage.keepNewestRaw) scans are always kept whole.")
        }
        if plan.unreadableDocuments == 1 {
            lines.append("One document could not be read; its scans are kept.")
        } else if plan.unreadableDocuments > 1 {
            lines.append("\(plan.unreadableDocuments) documents could not be read; their scans are kept.")
        }
        if plan.waitingCount > 0 {
            lines.append("\(plan.waitingCount) scan(s) are still waiting to upload (\(Storage.text(plan.waitingBytes))) and are left alone.")
        }
        lines.append("No document or page is removed.")
        return lines.joined(separator: "\n\n")
    }

    /// "FlatScan holds 1.2 GB · 14 GB free" with the button that frees some.
    /// The figures are at the size of the other rows; they were shrunk to
    /// fit one line.
    private func storageRow(inSettings: Bool) -> some View {
        WordsAndButton {
            Text(model.storageSummary)
                .foregroundStyle(.secondary)
        } button: {
            Button("Free up space…") { askToFreeUp(inSettings: inSettings) }
        }
    }

    private func askToFreeUp(inSettings: Bool = false) {
        model.planFreeUp { plan in
            if inSettings { settingsFreeUpPlan = plan } else { freeUpPlan = plan }
        }
    }

    /// The one plain message: why a scan did not start or a page was not
    /// saved. It stays until dismissed or until the next scan starts.
    @ViewBuilder
    private var troubleBanner: some View {
        if let text = model.trouble?.text ?? model.status.message {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(text)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.trouble?.offerFreeUp == true {
                        Button("Free up space…") { askToFreeUp() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                Spacer(minLength: 0)
                if model.trouble != nil {
                    Button {
                        model.dismissTrouble()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                }
            }
            .font(.callout)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal)
            .accessibilityElement(children: .contain)
        }
    }

    /// Opens the sheets to print and the list of test scans to make.
    private var testSheetsRow: some View {
        WordsAndButton {
            Text("Test sheets")
        } button: {
            Button("Print and scan…") { showingTestSheets = true }
        }
    }

    private var noLiDARScreen: some View {
        VStack(spacing: 12) {
            Text("No LiDAR scanner")
                .font(.title2)
            Text("FlatScan needs an iPhone or iPad with a LiDAR scanner (iPhone 12 Pro or later, or an iPad Pro with LiDAR).")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Captures (\(model.captures.count))") { showingCaptures = true }
                .padding(.top, 8)
        }
        .padding()
    }

    /// The screen stands sideways: the picture beside a column of controls.
    private var landscape: Bool { model.viewOrientation.isLandscape }

    /// Upright: the picture above the controls. Sideways: the picture beside
    /// them. One layout that changes its axis, so the camera view is the same
    /// view either way: turning the phone, even mid-scan, neither stops the
    /// scan nor starts the camera again.
    private var captureScreen: some View {
        let layout = landscape ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 8))
        return layout {
            cameraArea
            if landscape {
                landscapeControls
            } else {
                portraitControls
            }
        }
        // The simulated session's record (SimCaptureFeed), noted on the
        // screen itself rather than on buttons that are rebuilt as it turns.
        .simNote(.scanning, model.canEndScan ? "yes" : "")
        .simNote(.pages, pagesNote)
        .simNote(.view, model.viewOrientation.rawValue)
    }

    /// The pages beside Done, for the simulated session's record; "" with no Done.
    private var pagesNote: String {
        guard scanFeedback, let current = documents.current, !current.pages.isEmpty else { return "" }
        return String(current.pages.count)
    }

    /// The camera picture and everything laid over it.
    private var cameraArea: some View {
        preview
            // These two lie on the picture itself, so they are laid over
            // it before it is fitted: the picture is 3:4 and narrower than
            // the black band it sits in. (Build 31 laid them over the whole
            // band, which stretched the outline and the held frame sideways.)
            .overlay {
                // The last frame of a scan, held while its ending shows; not
                // once the screen has turned since.
                if let frozen = model.frozenFrame, model.frozenView == model.viewOrientation {
                    Image(uiImage: frozen)
                        .resizable()
                        .accessibilityHidden(true)
                }
            }
            .overlay {
                if scanFeedback, model.showOutline { pageOutline }
            }
            .overlay {
                // The guided sweep's arrow, over the page.
                if model.isCapturing, let sweep = model.scan.sweep, model.scan.view == model.viewOrientation {
                    SweepArrow(cue: sweep)
                }
            }
            // The picture's own shape, turned the way the screen stands: 3:4
            // upright, 4:3 sideways. Nothing of it is cropped.
            .aspectRatio(model.viewOrientation.aspect, contentMode: .fit)
            // Upright, the band is the screen's width. Sideways, the buttons
            // and the instruction below lie on the picture itself, in its
            // corners; the band is added after them.
            .frame(maxWidth: landscape ? nil : .infinity)
            .background(Color.black)
            .overlay(alignment: .center) {
                // The cross marks where the Details' depth is read; a scan
                // that ends itself has no use for it.
                if !model.scanEndsItself || model.showDetails { crosshair }
            }
            .overlay(alignment: .center) {
                if scanFeedback, let ending = model.scanEnding { endingCard(ending) }
            }
            // The instruction sits at the top, under the folded Details
            // button and never over it, at any text size; with Details
            // open it moves to the bottom.
            .overlay(alignment: .top) {
                VStack(spacing: 0) {
                    // The flashlight button at the picture's top right, level
                    // with Details; the instruction lies under both.
                    HStack(alignment: .top, spacing: 8) {
                        statusOverlay
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if model.torchAvailable {
                            TorchButton(isOn: model.torchOn, offered: model.scan.torchOffer) {
                                model.toggleTorch()
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, 4)
                        }
                    }
                    if !model.showDetails { cueBanner }
                }
            }
            .overlay(alignment: .bottom) {
                if model.showDetails { cueBanner.padding(.bottom, 8) }
            }
            .overlay(alignment: .bottom) {
                if scanFeedback || (model.isCapturing && model.scan.sweep != nil) {
                    EmptyView()
                } else if model.scanEndsItself {
                    scanGuide
                } else {
                    distanceGuide
                }
            }
            .frame(maxWidth: landscape ? .infinity : nil, maxHeight: landscape ? .infinity : nil)
            .background(Color.black)
            // The picture takes the room first; it gives way only to the
            // rows below (a message, the pages strip), or upright to the
            // column beside it.
            .layoutPriority(1)
    }

    /// Upright: under the picture, the message, the pages, then the controls
    /// at the bottom, near the thumb.
    private var portraitControls: some View {
        VStack(spacing: 8) {
            troubleBanner

            backlogLine

            // Scan mode: the pages of the document being scanned.
            pageStrip

            // Room the 3:4 picture cannot use goes here, so the controls sit
            // at the bottom, near the thumb.
            Spacer(minLength: 0)

            modePicker
            modeRow

            // Just above the home indicator, which stays clear of the button.
            shutterRow
                .padding(.horizontal)
        }
    }

    /// Sideways: a column at the picture's trailing side, the shutter in its
    /// middle with Documents above it and Done and Settings below; the mode,
    /// "Start by itself" above those, the pages and any message under them.
    /// What does not fit above or below the shutter scrolls there, so nothing
    /// is drawn over anything at large text sizes.
    private var landscapeControls: some View {
        VStack(spacing: 8) {
            ScrollView {
                VStack(spacing: 8) {
                    modePicker
                    modeRow
                }
                .padding(.top, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: .infinity)

            shutterColumn

            ScrollView {
                VStack(spacing: 8) {
                    pageStrip
                    troubleBanner
                    backlogLine
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: .infinity)
        }
        .frame(width: typeSize.isAccessibilitySize ? 300 : 270)
    }

    /// The flattener is behind the camera. Pages still save meanwhile.
    @ViewBuilder
    private var backlogLine: some View {
        if let backlog = model.backlogText {
            Text(backlog)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Scan mode: the pages of the document being scanned.
    @ViewBuilder
    private var pageStrip: some View {
        if scanFeedback, let current = documents.current, !current.pages.isEmpty {
            PageStripView(document: current) { target in openedPage = target }
                .padding(.horizontal)
        }
    }

    /// "Scan": the scan as a user gets it. "Manual": every setting by hand.
    /// Every scan is kept and uploaded in both. Always in view.
    private var modePicker: some View {
        Picker("Scan mode", selection: $model.scanMode) {
            ForEach(ScanMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .disabled(model.isCapturing)
            .padding(.horizontal)
    }

    /// Under the mode: "Start by itself" in Scan mode, the scan's summary row in
    /// Manual mode, in one slot as tall as the taller of the two, so the shutter
    /// and the picture do not move when the mode changes.
    private var modeRow: some View {
        ZStack {
            // Hidden in Manual, but still holding its place (and gone from
            // VoiceOver and the accessibility tree).
            if model.scanMode == .auto {
                autoStartToggle
            } else {
                autoStartToggle.hidden()
            }
            manualSummaryButton
        }
    }

    /// Flipped often, so here and not in the settings. It starts a scan in
    /// Scan mode only, so Manual mode hides it (a switch shown on but doing
    /// nothing drew the eye and raised questions).
    private var autoStartToggle: some View {
        Toggle("Start by itself", isOn: $model.autoStart)
            .font(.callout)
            .disabled(model.isCapturing)
            .padding(.horizontal)
            .accessibilityLabel("Start by itself when the page is still")
    }

    /// Manual mode: how this test scan is taken, one tap from changing it.
    @ViewBuilder
    private var manualSummaryButton: some View {
        if model.scanMode == .manual {
            Button {
                showingSettings = true
            } label: {
                HStack(spacing: 4) {
                    Text(manualSummary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .font(.callout)
            }
            .buttonStyle(.plain)
            .disabled(model.isCapturing)
            .padding(.horizontal)
            .accessibilityLabel("Scan details: \(manualSummary)")
            .accessibilityHint("Opens the settings for this scan")
        }
    }

    /// "Documents (3)". At the accessibility text sizes the words do not fit
    /// beside the shutter (they were cut to "Docume…"), so a symbol and the
    /// count stand for them; the button's spoken label stays the words.
    @ViewBuilder
    private func libraryLabel(_ title: String, count: Int, symbol: String) -> some View {
        if typeSize.isAccessibilitySize {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text("\(count)")
            }
            .lineLimit(1)
            .fixedSize()
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        } else {
            // Sideways the column has room for it at full size: there it
            // was shrunk to three quarters with room to spare.
            Text("\(title) (\(count))")
                .lineLimit(1)
                .minimumScaleFactor(landscape ? 1 : 0.7)
                .fixedSize(horizontal: landscape, vertical: false)
        }
    }

    /// "Letter · 2 s · Sweep": how Manual mode takes the next scan. What the
    /// page looks like is not asked: the Mac session labels scans from their
    /// photos.
    private var manualSummary: String {
        var parts = [model.paper == "auto" ? "Auto paper size" : model.paper]
        parts.append(model.manualEndWhenGood
                     ? String(format: "until good, %g s", model.manualMaxSeconds)
                     : String(format: "%g s", model.burstSeconds))
        if model.manualSweep { parts.append(model.sweepTurned ? "Sweep, arrow turned" : "Sweep") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var preview: some View {
        #if targetEnvironment(simulator)
        // No camera in the simulator: a plain stand-in, so the screen can be
        // seen, or in a Debug build the simulated session's pictures
        // (-simCapture, SimCapturePlayer.swift).
        ZStack {
            Color(white: 0.18)
            #if DEBUG
            SimCameraView()
            #else
            Text("Camera (simulator)")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.6))
            #endif
        }
        #else
        ARPreviewView(session: model.arkit.session, holder: model.previewHolder)
        #endif
    }

    /// The page's edge, drawn on the page. White while the scan is live, green
    /// when it ends well, amber when it does not. With no page found: a dim
    /// dashed frame that shows where to put one.
    @ViewBuilder
    private var pageOutline: some View {
        let ending = model.scanEnding
        let outline = ending == nil ? model.scan.outline : model.frozenOutline
        // Put into the view as the screen stood then: drawn only while it
        // still stands so (a moment after it turns, the next one comes).
        let drawnFor = ending == nil ? model.scan.view : model.frozenView
        if let outline, outline.corners.count == 4, drawnFor == model.viewOrientation {
            QuadShape(corners: outline.corners)
                .stroke(outlineColor(ending), style: StrokeStyle(lineWidth: ending == nil ? 3 : 5, lineJoin: .round))
                .shadow(color: .black.opacity(0.6), radius: 2)
                .animation(.linear(duration: 0.12), value: outline.corners)
                .accessibilityHidden(true)
                .simOutline(outline.corners, drawnFor)
        } else if ending == nil {
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 2, dash: [10, 8]))
                .padding(.horizontal, 30)
                .padding(.vertical, 44)
                .accessibilityHidden(true)
        }
    }

    private func outlineColor(_ ending: ScanEnding?) -> Color {
        switch ending {
        case .none: return Color.white
        case .some(.problem): return Color.orange
        case .some(.good), .some(.kept): return Color.green
        }
    }

    /// The instruction, or the sweep's line in its place.
    @ViewBuilder
    private var cueBanner: some View {
        if model.isCapturing, let sweep = model.scan.sweep {
            // The sweep's one line, in either mode, in place of the instruction.
            sweepInstruction(sweep)
        } else if scanFeedback, model.scanEnding == nil {
            instruction
        }
    }

    /// The largest text size the instruction grows to.
    private var cueLargest: DynamicTypeSize {
        landscape ? .xLarge : .xxxLarge
    }

    /// The one instruction: large, plain, and there before the tap.
    private var instruction: some View {
        let text = model.shownCue ?? (model.isCapturing ? "Hold still" : "Point at the page")
        return VStack(spacing: 4) {
            HStack(spacing: 10) {
                if let symbol = model.shownCueSymbol {
                    Image(systemName: symbol)
                }
                Text(text)
                    .multilineTextAlignment(.center)
            }
            .font(.title2.weight(.bold))
            if model.showFirstRunHint, !model.isCapturing {
                Text("Lay the page down, hold the phone above it, keep still.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.7))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12)
        // Large already; past this size it covered much of the page. The
        // picture is lower sideways: there it stops sooner.
        .dynamicTypeSize(...cueLargest)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("scanCue")
        .simNote(.cue, text)
    }

    /// The guided sweep: one line, and a thin bar that fills as the slide goes.
    private func sweepInstruction(_ sweep: SweepCue) -> some View {
        VStack(spacing: 8) {
            Text(sweep.text)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            ProgressView(value: min(1, max(0, sweep.progress)))
                .progressViewStyle(.linear)
                .tint(.green)
                .frame(width: 180)
                .animation(.linear(duration: 0.12), value: sweep.progress)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.7))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12)
        // Large already; past this size it covered much of the page.
        .dynamicTypeSize(...cueLargest)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("scanCue")
        .simNote(.cue, sweep.text)
    }

    /// How the scan ended, over its frozen last frame.
    @ViewBuilder
    private func endingCard(_ ending: ScanEnding) -> some View {
        VStack(spacing: 10) {
            switch ending {
            case .good, .kept:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 56, weight: .bold))
                    .foregroundStyle(.green)
                Text(ending == .good ? "Got it" : "Kept")
                    .font(.title2.weight(.bold))
                if model.isFlattening {
                    Text("Making the page…")
                        .font(.footnote)
                }
            case .problem(let sentence):
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(.orange)
                Text(sentence)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    Button("Retake") { model.chooseAfterTimeLimit(keep: false) }
                        .buttonStyle(.borderedProminent)
                    Button("Keep") { model.chooseAfterTimeLimit(keep: true) }
                        .buttonStyle(.bordered)
                        .tint(.white)
                }
                .font(.headline)
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(Color.black.opacity(0.75))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .padding(20)
    }

    /// Marks the pixel whose depth the status line reports.
    private var crosshair: some View {
        Image(systemName: "plus")
            .font(.system(size: 22, weight: .light))
            .foregroundStyle(.yellow)
    }

    /// Top-left of the camera view. Folded, it is its button and nothing else
    /// (but for the frame count of a fixed burst). The "Details" button
    /// unfolds the live readings, the last capture's summary and the statuses.
    private var statusOverlay: some View {
        let details = model.showDetails
        return VStack(alignment: .leading, spacing: 2) {
            Button {
                model.showDetails.toggle()
            } label: {
                Label("Details", systemImage: details ? "chevron.down" : "chevron.right")
            }
            .buttonStyle(.plain)
            if details {
                Text(statusLine)
                if !model.status.detail.isEmpty {
                    Text(model.status.detail)
                }
                if scanFeedback {
                    // The checks behind the instruction, by name.
                    Text(checksLine)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(model.showOutline ? "Page outline: on" : "Page outline: off") {
                        model.showOutline.toggle()
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                }
            }
            if model.isCapturing {
                if details || !model.scanEndsItself {
                    Text("Recording… \(model.progress) frames")
                }
            } else if details, let name = model.lastCaptureName {
                Text("Last: \(name) (\(model.lastCaptureSummary))")
                ForEach(shownWarnings.indices, id: \.self) { index in
                    Text(shownWarnings[index])
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // Folded, nothing below shows. What the person must see is in
            // the message under the camera view, not here.
            if details {
                if let message = model.status.message {
                    Text(message).foregroundStyle(.red)
                }
                if let error = model.captureError {
                    Text(error).foregroundStyle(.orange)
                }
                if let note = model.scanNote, !model.isCapturing {
                    Text(note)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let flattenStatus = model.flattenStatus {
                    Text(flattenStatus)
                        .foregroundStyle(model.flattenStatusIsError ? Color.red : Color.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let copyStatus = model.copyStatus {
                    Text(copyStatus)
                        .foregroundStyle(model.copyStatusIsError ? Color.red : Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let uploadStatus = model.uploadStatus {
                    Text(uploadStatus)
                        .foregroundStyle(model.uploadStatusIsError ? Color.red
                                         : (model.uploadStatusIsQuiet ? Color.white.opacity(0.7) : Color.green))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.uploadsFailed {
                    Button("Retry upload") { model.uploadPending() }
                        .buttonStyle(.bordered)
                        .tint(.white)
                }
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.white)
        .padding(6)
        .background(Color.black.opacity(0.55))
        .padding(6)
    }

    /// The last capture's warnings, cut short so they cannot fill the preview.
    private var shownWarnings: [String] {
        let all = model.lastCaptureWarnings
        let limit = 4
        guard all.count > limit else { return all }
        return Array(all.prefix(limit)) + ["… and \(all.count - limit) more warning(s) in capture.json"]
    }

    /// Large, coloured distance to the page under the cross.
    @ViewBuilder
    private var distanceGuide: some View {
        if let meters = model.status.centerDepthMeters {
            let advice = distanceAdvice(meters)
            VStack(spacing: 2) {
                Text(String(format: "%.0f in (%.0f cm)", Double(meters) / 0.0254, Double(meters) * 100))
                    .font(.system(size: 34, weight: .bold).monospacedDigit())
                Text(advice.text)
                    .font(.headline)
            }
            .foregroundStyle(advice.color)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.65))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(8)
        }
    }

    /// Bottom of the camera view for a scan that ends itself: one cue, and a
    /// light for each check. Before the shutter the lights show the checks as
    /// they are this instant; during a scan, the scan's own.
    private var scanGuide: some View {
        let scan = model.scan
        return VStack(spacing: 6) {
            if model.scanTick {
                Label("Good scan", systemImage: "checkmark.circle.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.green)
            } else if let cue = scan.cue {
                Text(cue)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
            } else {
                Text(model.isCapturing ? "Scanning…" : "Ready")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
            }
            HStack(alignment: .top, spacing: 10) {
                ForEach(ScanCheck.allCases, id: \.self) { check in
                    // A tick as well as green, and the name under the sign.
                    VStack(spacing: 2) {
                        Image(systemName: scan.met.contains(check) ? "checkmark.circle.fill" : check.symbol)
                            .font(.system(size: 17, weight: .semibold))
                        Text(check.title)
                            .font(.caption2)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(scanLightColor(check, in: scan))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(check.title + (scan.met.contains(check) ? ": met" : ": not met"))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(8)
    }

    /// Each check by name: "✓" met, "–" waited for, "·" not needed.
    private var checksLine: String {
        let scan = model.scan
        return ScanCheck.allCases.map { check -> String in
            let mark = scan.met.contains(check) ? "✓" : (scan.required.contains(check) ? "–" : "·")
            return "\(mark) \(check.title)"
        }.joined(separator: "  ")
    }

    /// Green when met; white when waited for; dim when the scan does not need it.
    private func scanLightColor(_ check: ScanCheck, in scan: ScanSnapshot) -> Color {
        if scan.met.contains(check) { return Color.green }
        return scan.required.contains(check) ? Color.white : Color.white.opacity(0.35)
    }

    // Bands: under 0.25 m (10 in) too close, over 0.5 m (20 in) too far,
    // 12–16 in best.
    private static let tooCloseMeters: Float = 0.25
    private static let tooFarMeters: Float = 0.5

    private func distanceAdvice(_ meters: Float) -> (text: String, color: Color) {
        if meters < Self.tooCloseMeters {
            return ("Too close — back off to 12–16 in", Color.red)
        } else if meters > Self.tooFarMeters {
            return ("Too far — move in to 12–16 in", Color.orange)
        } else if meters >= 0.30 && meters <= 0.41 {
            return ("Good distance", Color.green)
        } else {
            return ("Good distance — best is 12–16 in", Color.green)
        }
    }

    /// True while the live reading is under the reliable LiDAR range.
    private var tooClose: Bool {
        guard let meters = model.status.centerDepthMeters else { return false }
        return meters < Self.tooCloseMeters
    }

    private var statusLine: String {
        let status = model.status
        var parts: [String] = []
        parts.append(status.running ? "running" : "starting")
        parts.append("tracking \(status.tracking)")
        parts.append(status.depthAvailable ? "depth \(status.depthSize)" : "no depth")
        if let meters = status.centerDepthMeters {
            parts.append(String(format: "center %.1f cm", meters * 100))
        } else {
            parts.append("center -")
        }
        return parts.joined(separator: " · ")
    }

    /// The paper size, a note and, in Manual mode, how the scan is taken.
    /// Nothing here asks what the page looks like (flat, folded, the light):
    /// a session on the Mac labels each uploaded scan from its photos. The
    /// note is for what a photo cannot show; nothing in the flattening reads it.
    @ViewBuilder
    private var thisScanRows: some View {
        Picker("Paper", selection: $model.paper) {
            ForEach(AppModel.papers, id: \.self) { paper in
                Text(paper).tag(paper)
            }
        }
        .pickerStyle(.menu)

        TextField("Note: what the photo can't show (optional)", text: $model.notes)
            .autocorrectionDisabled()

        if model.scanMode == .manual {
            manualControls
        }
    }

    /// Everything that can be varied by hand. Shown in manual mode only.
    @ViewBuilder
    private var manualControls: some View {
            Toggle("End the scan when it is good", isOn: $model.manualEndWhenGood)
                .disabled(model.isCapturing)
            if model.manualEndWhenGood {
                HStack {
                    Text("Time limit")
                    Picker("Time limit", selection: $model.manualMaxSeconds) {
                        ForEach(AppModel.scanTimeLimits, id: \.self) { seconds in
                            Text(String(format: "%g s", seconds)).tag(seconds)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                .disabled(model.isCapturing)
                Toggle("Photos at steady moments only", isOn: $model.manualSteadyOnlyStills)
                    .disabled(model.isCapturing)
            }
            // A scan that ends itself uses neither the burst nor the stills
            // setting (ARKitRecorder.captureBurst): shown only for a fixed burst.
            if !model.manualEndWhenGood {
                HStack {
                    Text("Burst")
                    Picker("Burst", selection: $model.burstSeconds) {
                        ForEach(AppModel.burstDurations, id: \.self) { seconds in
                            Text(String(format: "%g s", seconds)).tag(seconds)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                .disabled(model.isCapturing)
                HStack {
                    Text("Stills")
                    Picker("Stills", selection: $model.stillsMode) {
                        ForEach(StillsMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                .disabled(model.isCapturing)
            }
            // A guided sweep after the photo, for test captures of any sheet.
            Toggle("Sweep (slide the phone after the photo)", isOn: $model.manualSweep)
                .disabled(model.isCapturing)
            if model.manualSweep {
                HStack {
                    Text(model.sweepTurned ? "Arrow: turned a quarter turn" : "Arrow: as the app chooses")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Turn arrow") { model.sweepTurned.toggle() }
                        .buttonStyle(.borderless)
                        .accessibilityHint("Turns the sweep's arrow a quarter turn, to slide along the folds instead of across")
                }
                .disabled(model.isCapturing)
            }
            Toggle("Smoothed depth (default: raw)", isOn: Binding(
                get: { model.smoothedDepth },
                set: { model.setSmoothedDepth($0) }))
                .disabled(model.isCapturing)
    }

    /// Manual mode: what happens to a capture once it is taken.
    @ViewBuilder
    private var manualAfterRows: some View {
            Toggle("Flatten after capture", isOn: $model.flattenAfterCapture)
            Toggle("Sharpen creases from all photos (experimental, slower)", isOn: $model.finePass)

            copyFolderRow

            // Both act only once a scan has been uploaded: with sharing off
            // they would show a state that does nothing, so they are hidden.
            if model.s3UploadConfig != nil {
                Toggle("Delete from phone once uploaded (keeps the newest)", isOn: $model.deleteAfterUpload)
                Toggle("Trim uploaded scans to save space (keeps every page)", isOn: $model.autoFreeUp)
            }
    }

    /// Under Documents, over nothing that moves: "1 to check" with an amber
    /// or red dot (tap to open the first marked page), or "2 processing".
    /// The line is always there, empty when there is nothing to say, so the
    /// row and the camera above it keep their size.
    @ViewBuilder
    private var scanProgressMark: some View {
        let current = documents.current
        let marked = current?.markedPages ?? 0
        let waiting = current?.waitingPages ?? 0
        Group {
            if marked > 0, let current, let first = current.firstMarked {
                Button {
                    openedPage = PageTarget(documentID: current.id, pageID: first.page.id)
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(first.level == .poor ? Color.red : Color.orange)
                            .frame(width: 8, height: 8)
                        Text("\(marked) to check")
                    }
                }
                .accessibilityLabel(marked == 1 ? "1 page to check" : "\(marked) pages to check")
                .accessibilityHint("Opens the first page that needs a look")
            } else if model.uploadsFailed {
                Button { model.uploadPending() } label: {
                    Text("Not shared yet · retry")
                }
                .foregroundStyle(.secondary)
                .accessibilityLabel("Not shared yet. Retry")
                .accessibilityHint(model.uploadFailureReason ?? "")
            } else if waiting > 0 {
                HStack(spacing: 4) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("\(waiting) processing")
                }
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(waiting == 1 ? "1 page processing" : "\(waiting) pages processing")
            } else {
                Text(" ").accessibilityHidden(true)
            }
        }
        .font(.caption)
        .lineLimit(1)
        // One short line in the narrow space beside the shutter.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// Under Documents, after the progress line: a small cloud while scans go to S3, a cloud with a
    /// tick once they are there. Quiet: no colour, no words on screen; failure
    /// is said by "Not shared yet · retry" under it. Nothing when sharing is off.
    @ViewBuilder
    private var sharingSignView: some View {
        if let sign = model.sharingSign {
            Image(systemName: sign.symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
                // Small beside the shutter at every text size.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityLabel(sign.spoken)
                .accessibilityIdentifier("sharingSign")
        }
    }

    /// Manual mode's version of the same caption, under Captures: the
    /// captures flattened this session, by the same mark rule.
    @ViewBuilder
    private var manualProgressMark: some View {
        let names = Set(model.captures.map(\.name))
        let marks = model.manualMarks.filter { names.contains($0.key) }
        let waiting = model.flattenPending
        Group {
            if !marks.isEmpty {
                Button { showingCaptures = true } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(marks.values.contains(.poor) ? Color.red : Color.orange)
                            .frame(width: 8, height: 8)
                        Text("\(marks.count) to check")
                    }
                }
                .accessibilityLabel(marks.count == 1 ? "1 capture to check" : "\(marks.count) captures to check")
                .accessibilityHint("Opens the captures")
            } else if waiting > 0 {
                HStack(spacing: 4) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("\(waiting) processing")
                }
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(waiting == 1 ? "1 capture processing" : "\(waiting) captures processing")
            } else {
                Text(" ").accessibilityHidden(true)
            }
        }
        .font(.caption)
        .lineLimit(1)
        // One short line in the narrow space beside the shutter.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// Upright: Documents (or Captures), the shutter, then Done and Settings,
    /// in one row.
    private var shutterRow: some View {
        HStack {
            libraryBlock
                .frame(maxWidth: .infinity, alignment: .leading)

            shutterButton

            HStack(spacing: 12) {
                Spacer(minLength: 0)
                doneButton
                settingsButton
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// Sideways: the same controls stacked, the shutter in the middle.
    private var shutterColumn: some View {
        VStack(spacing: 6) {
            libraryBlock
            shutterButton
            HStack(spacing: 12) {
                doneButton
                settingsButton
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal)
    }

    /// Scan mode makes documents; Manual mode is the test harness and lists
    /// the captures themselves.
    @ViewBuilder
    private var libraryBlock: some View {
        if scanFeedback {
            VStack(alignment: .leading, spacing: 2) {
                Button { showingLibrary = true } label: {
                    libraryLabel("Documents", count: documents.documents.count, symbol: "folder")
                }
                .accessibilityLabel("Documents (\(documents.documents.count))")
                // With sharing off, the progress line stands alone, as before.
                if model.sharingSign != nil {
                    HStack(spacing: 6) {
                        scanProgressMark
                        sharingSignView
                    }
                } else {
                    scanProgressMark
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Button { showingCaptures = true } label: {
                    libraryLabel("Captures", count: model.captures.count, symbol: "tray.full")
                }
                .accessibilityLabel("Captures (\(model.captures.count))")
                manualProgressMark
            }
        }
    }

    private var shutterButton: some View {
        Button {
            model.shutter()
        } label: {
            ZStack {
                Circle()
                    .fill(model.canCapture || model.canEndScan ? Color.red : Color.gray)
                    .frame(width: 72, height: 72)
                if model.scanEndsItself {
                    // A ring that fills while the phone is held still on
                    // the page, and backs off when it moves.
                    Circle()
                        .stroke(Color.primary.opacity(0.25), lineWidth: 6)
                        .frame(width: 86, height: 86)
                    Circle()
                        .trim(from: 0, to: CGFloat(ringProgress))
                        .stroke(ringColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 86, height: 86)
                        .animation(.linear(duration: 0.12), value: ringProgress)
                } else {
                    // Too close: a heavy red ring and a warning sign. The
                    // button still works; the capture records a warning.
                    Circle()
                        .stroke(tooClose ? Color.red : Color.primary, lineWidth: tooClose ? 8 : 3)
                        .frame(width: tooClose ? 90 : 82, height: tooClose ? 90 : 82)
                }
                if case .some(.problem) = model.scanEnding {
                    Image(systemName: "exclamationmark")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                } else if model.scanTick || model.scanEnding != nil {
                    Image(systemName: "checkmark")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                } else if model.canEndScan {
                    // A second tap ends the scan early.
                    Image(systemName: "stop.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(.white)
                } else if model.isCapturing {
                    ProgressView()
                        .tint(.white)
                } else if tooClose, !model.scanEndsItself {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.white)
                }
            }
            // Fixed size, so the layout does not shift with the ring.
            .frame(width: 98, height: 98)
        }
        // Never dead: a tap that cannot start a scan says why. Only a
        // fixed burst, which shows its own progress, takes no tap.
        .disabled(model.isCapturing && !model.canEndScan)
        .accessibilityLabel(model.canEndScan ? "End scan" : "Shutter")
        .accessibilityValue(model.scanEndsItself
                            ? "\(Int((ringProgress * 100).rounded())) percent held still" : "")
    }

    /// Done: the open document is finished and its screen shown.
    @ViewBuilder
    private var doneButton: some View {
        if scanFeedback, let current = documents.current, !current.pages.isEmpty {
            Button { finishDocument() } label: {
                if typeSize.isAccessibilitySize {
                    // The word does not fit beside the shutter at
                    // these sizes: it was cut to "…". A tick says it.
                    Image(systemName: "checkmark")
                        .font(.body.weight(.bold))
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                } else {
                    // One line always: it shrinks a little at large
                    // text sizes rather than wrapping ("Don" / "e").
                    Text("Done")
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
                .buttonStyle(.borderedProminent)
                .layoutPriority(1)
                .accessibilityLabel("Done, \(DocumentView.pageCount(current.pages.count))")
                .accessibilityHint("Shows the document, to name and save it")
        }
    }

    private var settingsButton: some View {
        Button {
            showingSettings = true
        } label: {
            Image(systemName: "gearshape")
                .font(.title2)
                .frame(width: 44, height: 44)
        }
        .disabled(model.isCapturing)
        .accessibilityLabel("Settings")
    }
}

/// The flashlight button among the scan controls. While the flashlight is on
/// offer (poor light for a while), it is lit up: a soft pulse, or a still
/// highlight when Reduce Motion is on. It never turns the light on itself.
private struct TorchButton: View {
    let isOn: Bool
    let offered: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        Button(action: action) {
            Image(systemName: isOn ? "flashlight.on.fill" : "flashlight.off.fill")
                .font(.title3)
                .frame(width: 44, height: 44)
                .foregroundStyle(.white)
                .background(Circle().fill(Color.black.opacity(0.55)))
                .background(Circle().fill(Color.yellow.opacity(highlightOpacity)))
                .overlay(Circle().stroke(Color.yellow, lineWidth: offered ? 2 : 0))
        }
        .accessibilityLabel("Flashlight")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityIdentifier("torchButton")
        .onChange(of: offered, initial: true) { _, now in
            guard now, !reduceMotion else {
                // Ends the pulse: a zero-length animation replaces the repeating one.
                withAnimation(.linear(duration: 0)) { pulse = false }
                return
            }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
        }
    }

    /// Still when Reduce Motion is on; otherwise it breathes between two levels.
    private var highlightOpacity: Double {
        guard offered else { return 0 }
        return reduceMotion ? 0.45 : (pulse ? 0.55 : 0.2)
    }
}

/// A settings row: its words with the button beside them, or under them
/// when the two do not fit on one line (large text). Neither is shrunk or cut.
private struct WordsAndButton<Words: View, Trailing: View>: View {
    @ViewBuilder let words: Words
    @ViewBuilder let button: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                words
                Spacer()
                button
            }
            VStack(alignment: .leading, spacing: 8) {
                words
                    .fixedSize(horizontal: false, vertical: true)
                button
            }
        }
        .buttonStyle(.borderless)
    }
}

/// "Free up space": what it would remove, and the button that does it.
private struct FreeUpAlert: ViewModifier {
    @Binding var plan: Storage.Plan?
    let text: (Storage.Plan?) -> String
    let remove: () -> Void

    func body(content: Content) -> some View {
        content.alert("Free up space", isPresented: Binding(get: { plan != nil },
                                                            set: { if !$0 { plan = nil } })) {
            if let plan, !plan.isEmpty {
                Button("Remove \(Storage.text(plan.totalBytes))", role: .destructive) { remove() }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: {
            Text(text(plan))
        }
    }
}

/// The document whose screen Done opened.
struct FinishedDocument: Identifiable, Equatable {
    let id: String
}

extension ContentView {
    /// How full the ring is: the steady hold so far, full at a good ending.
    fileprivate var ringProgress: Double {
        switch model.scanEnding {
        case .some(.good), .some(.kept): return 1
        default: return min(1, max(0, model.scan.progress))
        }
    }

    /// Plain while filling, dim while the hold is paused, green when full.
    fileprivate var ringColor: Color {
        if case .some(.problem) = model.scanEnding { return Color.orange }
        if ringProgress >= 1 { return Color.green }
        return model.scan.holding ? Color.primary : Color.primary.opacity(0.4)
    }
}

/// The guided sweep's arrow: which way to slide the phone, drawn over the page.
private struct SweepArrow: View {
    let cue: SweepCue

    var body: some View {
        GeometryReader { geo in
            let center = cue.center ?? CGPoint(x: 0.5, y: 0.5)
            Image(systemName: "arrow.right")
                .font(.system(size: 72, weight: .heavy))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.7), radius: 3)
                .rotationEffect(.radians(cue.viewRadians))
                .position(x: center.x * geo.size.width, y: center.y * geo.size.height)
                .animation(.easeOut(duration: 0.15), value: cue.center)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A four-cornered outline. Corners are fractions of the view, from the top left.
private struct QuadShape: Shape {
    var corners: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard corners.count == 4 else { return path }
        let points = corners.map {
            CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height)
        }
        path.addLines(points)
        path.closeSubpath()
        return path
    }
}

struct CapturesView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var sharedZip: SharedZip?
    @State private var preparingShare: String?
    @State private var openedFlatten: FlattenTarget?

    var body: some View {
        NavigationStack {
            List {
                if let copyStatus = model.copyStatus {
                    Section {
                        Text(copyStatus)
                            .font(.caption)
                            .foregroundStyle(model.copyStatusIsError ? Color.red : Color.secondary)
                    }
                }
                if let uploadStatus = model.uploadStatus {
                    Section {
                        Text(uploadStatus)
                            .font(.caption)
                            .foregroundStyle(model.uploadStatusIsError ? Color.red : Color.secondary)
                    }
                }
                if let flattenStatus = model.flattenStatus {
                    Section {
                        Text(flattenStatus)
                            .font(.caption)
                            .foregroundStyle(model.flattenStatusIsError ? Color.red : Color.secondary)
                    }
                }
                Section {
                    ForEach(model.captures) { capture in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(capture.name)
                                    .font(.callout.monospaced())
                                Text(subtitle(for: capture) + (capture.uploaded ? " · uploaded" : ""))
                                    .font(.caption)
                                    .foregroundStyle(capture.complete ? Color.secondary : Color.orange)
                            }
                            Spacer()
                            Button {
                                openFlattened(capture)
                            } label: {
                                if model.flatteningName == capture.name {
                                    ProgressView()
                                } else {
                                    Image(systemName: Flattener.hasResult(in: capture.url)
                                          ? "doc.text.magnifyingglass" : "wand.and.stars")
                                }
                            }
                            .buttonStyle(.borderless)
                            .disabled(!capture.complete || (capture.stillCount ?? 0) == 0
                                      || (capture.depthFrameCount ?? 0) == 0 || model.isFlattening)
                            .accessibilityLabel(Flattener.hasResult(in: capture.url) ? "Show flattened" : "Flatten")
                            if let folderName = model.copyFolderName {
                                Button {
                                    model.copyToFolder(captureFolder: capture.url)
                                } label: {
                                    Image(systemName: "folder.badge.plus")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Copy to \(folderName)")
                            }
                            Button {
                                share(capture)
                            } label: {
                                if preparingShare == capture.name {
                                    ProgressView()
                                } else {
                                    Image(systemName: "square.and.arrow.up")
                                }
                            }
                            .buttonStyle(.borderless)
                            .disabled(preparingShare != nil)
                            .accessibilityLabel("Share")
                        }
                    }
                    .onDelete { offsets in
                        let doomed = offsets.map { model.captures[$0] }
                        doomed.forEach { model.delete($0) }
                    }
                } footer: {
                    Text("The wand flattens a capture and shows the result; once that is done the button opens the result, where More, then Process again, runs it again. Captures are in the Files app under On My iPhone › FlatScan Capture › Captures, and in Finder when the phone is connected to a Mac.")
                }
            }
            .overlay {
                if model.captures.isEmpty {
                    Text("No captures yet")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Captures")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .onAppear { model.refreshCaptures() }
            .sheet(item: $sharedZip) { zip in
                ActivityView(items: [zip.url])
                    .simFiles([zip.url], "share")
            }
            .fullScreenCover(item: $openedFlatten) { target in
                FlattenResultView(captureFolder: target.folder)
                    .environmentObject(model)
            }
        }
    }

    /// Zips the capture into the temporary directory, then shows the share sheet.
    private func share(_ capture: CaptureInfo) {
        guard preparingShare == nil else { return }
        preparingShare = capture.name
        CaptureExporter.makeShareZip(of: capture.url) { result in
            preparingShare = nil
            switch result {
            case .success(let url):
                sharedZip = SharedZip(url: url)
            case .failure(let error):
                model.reportCopyFailure("Share failed: \(error.localizedDescription)")
            }
        }
    }

    /// Opens the saved result, or flattens the capture first when there is none.
    private func openFlattened(_ capture: CaptureInfo) {
        let target = FlattenTarget(folder: capture.url)
        if Flattener.hasResult(in: capture.url) {
            openedFlatten = target
            return
        }
        model.flatten(captureFolder: capture.url, copyAfter: false) { succeeded in
            if succeeded { openedFlatten = target }
        }
    }

    private func subtitle(for capture: CaptureInfo) -> String {
        guard capture.complete else { return "incomplete: no capture.json" }
        var text = "\(capture.depthFrameCount ?? 0) depth, \(capture.stillCount ?? 0) stills"
        if !capture.notes.isEmpty {
            text += " — \(capture.notes)"
        }
        return text
    }
}

/// A zip ready for the share sheet.
struct SharedZip: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// The system share sheet.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// "Scan" and "Manual". A view of its own, drawn again only when the mode or the lock
/// changes. The camera's readings redraw the scan screen many times a second, and a
/// redraw between a tap on a row of choices and the control's answer puts the old choice
/// back: the tap was lost now and then.
private struct ModePicker: View, Equatable {
    let mode: ScanMode
    let locked: Bool
    let choose: (ScanMode) -> Void

    static func == (a: ModePicker, b: ModePicker) -> Bool { a.mode == b.mode && a.locked == b.locked }

    var body: some View {
        Picker("Scan mode", selection: Binding(get: { mode }, set: choose)) {
            ForEach(ScanMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .disabled(locked)
    }
}
