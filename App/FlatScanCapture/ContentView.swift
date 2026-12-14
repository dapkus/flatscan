import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingCaptures = false
    @State private var choosingCopyFolder = false
    @State private var showingS3Settings = false

    var body: some View {
        Group {
            if model.hasLiDAR {
                captureScreen
            } else {
                noLiDARScreen
            }
        }
        .onAppear {
            if scenePhase == .active { model.activate() }
        }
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
        .sheet(item: $model.presentedFlatten) { target in
            FlattenResultView(captureFolder: target.folder)
                .environmentObject(model)
        }
        .sheet(isPresented: $showingS3Settings) {
            S3SettingsView()
                .environmentObject(model)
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
        HStack {
            Text("Upload captures to S3: \(model.s3Summary)")
            Spacer()
            Button("Set up…") { showingS3Settings = true }
        }
        .buttonStyle(.borderless)
    }

    private var noLiDARScreen: some View {
        VStack(spacing: 12) {
            Text("No LiDAR scanner")
                .font(.title2)
            Text("This tool records LiDAR depth and needs an iPhone Pro (12 Pro or later).")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Captures (\(model.captures.count))") { showingCaptures = true }
                .padding(.top, 8)
        }
        .padding()
    }

    private var captureScreen: some View {
        VStack(spacing: 8) {
            preview
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .background(Color.black)
                .overlay(alignment: .center) { crosshair }
                .overlay(alignment: .topLeading) { statusOverlay }
                .overlay(alignment: .bottom) { distanceGuide }

            ScrollView {
                VStack(spacing: 10) {
                    controls
                }
                .padding(.horizontal)
            }

            shutterRow
                .padding(.horizontal)
                .padding(.bottom, 8)
        }
    }

    @ViewBuilder
    private var preview: some View {
        switch model.mode {
        case .arkit:
            ARPreviewView(session: model.arkit.session)
        case .avfoundation:
            AVPreviewView(session: model.avf.session)
        }
    }

    /// Marks the pixel whose depth the status line reports.
    private var crosshair: some View {
        Image(systemName: "plus")
            .font(.system(size: 22, weight: .light))
            .foregroundStyle(.yellow)
    }

    /// Top-left of the camera view. Folded, it shows only what needs
    /// attention: recording, problems and failures. The "Details" button
    /// unfolds the live readings and the last capture's summary.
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
            }
            if model.isCapturing {
                Text("Recording… \(model.progress) frames")
            } else if details, let name = model.lastCaptureName {
                Text("Last: \(name) (\(model.lastCaptureSummary))")
                ForEach(shownWarnings.indices, id: \.self) { index in
                    Text(shownWarnings[index])
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if !model.lastCaptureWarnings.isEmpty, model.lastCaptureName != nil {
                Text("\(model.lastCaptureWarnings.count) warning(s) on the last capture")
                    .foregroundStyle(.red)
            }
            if let message = model.status.message {
                Text(message).foregroundStyle(.red)
            }
            if let error = model.captureError {
                Text(error).foregroundStyle(.orange)
            }
            if let flattenStatus = model.flattenStatus, details || model.flattenStatusIsError {
                Text(flattenStatus)
                    .foregroundStyle(model.flattenStatusIsError ? Color.red : Color.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let copyStatus = model.copyStatus, details || model.copyStatusIsError {
                Text(copyStatus)
                    .foregroundStyle(model.copyStatusIsError ? Color.red : Color.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let uploadStatus = model.uploadStatus, details || model.uploadStatusIsError {
                Text(uploadStatus)
                    .foregroundStyle(model.uploadStatusIsError ? Color.red : Color.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.failedUploadFolder != nil {
                Button("Retry upload") { model.retryFailedUpload() }
                    .buttonStyle(.bordered)
                    .tint(.white)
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

    private var controls: some View {
        Group {
            Picker("Mode", selection: Binding(
                get: { model.mode },
                set: { model.setMode($0) })
            ) {
                ForEach(CaptureMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.isCapturing)

            HStack {
                Text("Label")
                Spacer()
                Picker("Label", selection: $model.label) {
                    ForEach(AppModel.labels, id: \.self) { label in
                        Text(label).tag(label)
                    }
                }
                .pickerStyle(.menu)
            }

            HStack {
                Text("Paper")
                Spacer()
                Picker("Paper", selection: $model.paper) {
                    ForEach(AppModel.papers, id: \.self) { paper in
                        Text(paper).tag(paper)
                    }
                }
                .pickerStyle(.menu)
            }
            .disabled(model.isCapturing)

            TextField("Notes (optional)", text: $model.notes)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()

            switch model.mode {
            case .arkit:
                HStack {
                    Text("Burst")
                    Picker("Burst", selection: $model.burstSeconds) {
                        ForEach(AppModel.burstDurations, id: \.self) { seconds in
                            Text(String(format: "%g s", seconds)).tag(seconds)
                        }
                    }
                    .pickerStyle(.segmented)
                }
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
                Toggle("Smoothed depth (default: raw)", isOn: Binding(
                    get: { model.smoothedDepth },
                    set: { model.setSmoothedDepth($0) }))
                    .disabled(model.isCapturing)
            case .avfoundation:
                HStack {
                    Text("Photos")
                    Picker("Photos", selection: $model.photoCount) {
                        ForEach(AppModel.photoCounts, id: \.self) { count in
                            Text("\(count)").tag(count)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            Toggle("Flatten after capture", isOn: $model.flattenAfterCapture)
            Toggle("Sharpen creases from all photos (experimental, slower)", isOn: $model.finePass)
            Toggle("Iron out wrinkles (experimental)", isOn: $model.ironWrinkles)

            copyFolderRow

            s3Row
            Toggle("Delete from phone once uploaded (keeps the newest)", isOn: $model.deleteAfterUpload)
        }
        .font(.callout)
    }

    private var shutterRow: some View {
        HStack {
            Button("Captures (\(model.captures.count))") { showingCaptures = true }
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                model.shutter()
            } label: {
                ZStack {
                    Circle()
                        .fill(model.canCapture ? Color.red : Color.gray)
                        .frame(width: 72, height: 72)
                    // Too close: a heavy red ring and a warning sign. The
                    // button still works; the capture records a warning.
                    Circle()
                        .stroke(tooClose ? Color.red : Color.primary, lineWidth: tooClose ? 8 : 3)
                        .frame(width: tooClose ? 90 : 82, height: tooClose ? 90 : 82)
                    if model.isCapturing {
                        ProgressView()
                            .tint(.white)
                    } else if tooClose {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(.white)
                    }
                }
                // Fixed size, so the layout does not shift with the ring.
                .frame(width: 98, height: 98)
            }
            .disabled(!model.canCapture)
            .accessibilityLabel("Shutter")

            Color.clear
                .frame(maxWidth: .infinity, maxHeight: 1)
        }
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
                    Text("The wand flattens a capture and shows the result; once that is done the button opens the result, where Redo runs it again. Captures are in the Files app under On My iPhone › FlatScan Capture › Captures, and in Finder when the phone is connected to a Mac.")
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
            }
            .sheet(item: $openedFlatten) { target in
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
