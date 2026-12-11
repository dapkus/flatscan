import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingCaptures = false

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

    private var statusOverlay: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(statusLine)
            if !model.status.detail.isEmpty {
                Text(model.status.detail)
            }
            if model.isCapturing {
                Text("Recording… \(model.progress) frames")
            } else if let name = model.lastCaptureName {
                Text("Last: \(name) (\(model.lastCaptureSummary))")
            }
            if let message = model.status.message {
                Text(message).foregroundStyle(.red)
            }
            if let error = model.captureError {
                Text(error).foregroundStyle(.orange)
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.white)
        .padding(6)
        .background(Color.black.opacity(0.55))
        .padding(6)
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
                    Circle()
                        .stroke(Color.primary, lineWidth: 3)
                        .frame(width: 82, height: 82)
                    if model.isCapturing {
                        ProgressView()
                            .tint(.white)
                    }
                }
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

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.captures) { capture in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(capture.name)
                                    .font(.callout.monospaced())
                                Text(subtitle(for: capture))
                                    .font(.caption)
                                    .foregroundStyle(capture.complete ? Color.secondary : Color.orange)
                            }
                            Spacer()
                            ShareLink(item: capture.url) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .onDelete { offsets in
                        let doomed = offsets.map { model.captures[$0] }
                        doomed.forEach { model.delete($0) }
                    }
                } footer: {
                    Text("Captures are in the Files app under On My iPhone › FlatScan Capture › Captures, and in Finder when the phone is connected to a Mac.")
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
