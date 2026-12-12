// Ties the UI to the two recorders. Only one camera session runs at a time.

import Foundation
import SwiftUI
import UIKit

enum CaptureMode: String, CaseIterable, Identifiable {
    case arkit
    case avfoundation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .arkit: return "ARKit"
        case .avfoundation: return "AVFoundation"
        }
    }

    var source: CaptureSource {
        switch self {
        case .arkit: return .arkit
        case .avfoundation: return .avfoundation
        }
    }
}

final class AppModel: ObservableObject {
    static let labels = ["flat", "trifold", "halffold", "curled", "wrinkled", "other"]
    static let burstDurations: [Double] = [0.5, 1.0, 2.0]
    static let photoCounts = [1, 3, 5]

    @Published private(set) var mode: CaptureMode = .arkit
    @Published var label = "flat"
    @Published var notes = ""
    @Published var burstSeconds = 0.5
    @Published var photoCount = 3
    @Published var stillsMode: StillsMode = .firstAndLast
    @Published private(set) var smoothedDepth = false

    @Published private(set) var status = LiveStatus(source: .arkit)
    @Published private(set) var isCapturing = false
    @Published private(set) var progress = 0
    @Published private(set) var lastCaptureName: String?
    @Published private(set) var lastCaptureSummary = ""
    @Published private(set) var lastCaptureWarnings: [String] = []
    @Published private(set) var captureError: String?
    @Published private(set) var captures: [CaptureInfo] = []

    /// The folder each capture is copied to as a zip, if one is chosen.
    @Published private(set) var copyFolderURL: URL?
    /// Shown in place of the folder name when none is set.
    @Published private(set) var copyFolderPlaceholder = "Not set"
    /// Outcome of the latest copy or share, for the status area.
    @Published private(set) var copyStatus: String?
    @Published private(set) var copyStatusIsError = false

    let arkit = ARKitRecorder()
    let avf = AVFRecorder()

    let arkitSupported = ARKitRecorder.isSupported
    let avfSupported = AVFRecorder.isSupported
    var hasLiDAR: Bool { arkitSupported || avfSupported }

    private var active = false

    init() {
        if !arkitSupported && avfSupported {
            mode = .avfoundation
        }
        arkit.onStatus = { [weak self] status in self?.receive(status) }
        avf.onStatus = { [weak self] status in self?.receive(status) }
        arkit.onProgress = { [weak self] count in self?.receiveProgress(count) }
        avf.onProgress = { [weak self] count in self?.receiveProgress(count) }
        CaptureLibrary.ensureRoot()
        refreshCaptures()
        switch CaptureExporter.loadDestination() {
        case .notSet:
            break
        case .resolved(let folder):
            copyFolderURL = folder
        case .lost:
            copyFolderPlaceholder = "Not set — choose again"
        }
    }

    // MARK: Session lifecycle (main thread)

    /// The app came to the foreground.
    func activate() {
        guard hasLiDAR, !active else { return }
        active = true
        UIApplication.shared.isIdleTimerDisabled = true
        startCurrentSession()
    }

    /// The app left the foreground.
    func deactivate() {
        guard active else { return }
        active = false
        UIApplication.shared.isIdleTimerDisabled = false
        arkit.stop()
        avf.stop()
    }

    func setMode(_ newMode: CaptureMode) {
        guard newMode != mode, !isCapturing else { return }
        mode = newMode
        status = LiveStatus(source: newMode.source)
        if active {
            startCurrentSession()
        }
    }

    func setSmoothedDepth(_ value: Bool) {
        guard value != smoothedDepth, !isCapturing else { return }
        smoothedDepth = value
        if active, mode == .arkit {
            arkit.start(smoothedDepth: value)
        }
    }

    /// Stops the other session, waits for it to let go of the camera, then
    /// starts the one for the current mode.
    private func startCurrentSession() {
        switch mode {
        case .arkit:
            avf.stop { [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.active, self.mode == .arkit else { return }
                    self.arkit.start(smoothedDepth: self.smoothedDepth)
                }
            }
        case .avfoundation:
            arkit.stop()
            avf.start()
        }
    }

    // MARK: Capture

    var canCapture: Bool {
        active && !isCapturing && status.source == mode.source && status.running
    }

    func shutter() {
        guard canCapture else { return }
        let source = mode.source
        var settings = CaptureSettingsRecord()
        switch mode {
        case .arkit:
            settings.burstSeconds = burstSeconds
            settings.smoothedDepth = smoothedDepth
            settings.previewWidth = ARKitRecorder.previewWidth
            settings.stillsMode = stillsMode.rawValue
        case .avfoundation:
            settings.photoCount = photoCount
        }
        settings.videoFormat = status.detail

        let writer: CaptureWriter
        do {
            writer = try CaptureWriter(
                root: CaptureLibrary.capturesRoot,
                source: source,
                label: label,
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                deviceModel: DeviceInfo.modelIdentifier,
                systemVersion: DeviceInfo.systemVersion,
                settings: settings)
        } catch {
            captureError = error.localizedDescription
            return
        }

        isCapturing = true
        progress = 0
        captureError = nil
        let completion: (CaptureResult) -> Void = { [weak self] result in
            DispatchQueue.main.async { self?.captureFinished(result) }
        }
        switch mode {
        case .arkit:
            arkit.captureBurst(writer: writer, duration: burstSeconds, stillsMode: stillsMode,
                               completion: completion)
        case .avfoundation:
            avf.capturePhotos(count: photoCount, writer: writer, completion: completion)
        }
    }

    private func captureFinished(_ result: CaptureResult) {
        isCapturing = false
        lastCaptureName = result.name
        lastCaptureSummary = "\(result.depthFrameCount) depth, \(result.stillCount) stills"
        var problems: [String] = []
        if let error = result.error {
            problems.append("capture.json not written: \(error)")
        }
        if result.depthFrameCount == 0 {
            problems.append("no depth frames were written")
        }
        if result.stillCount == 0 {
            problems.append("no stills were written")
        }
        // Warnings are shown on their own, under the "Last:" line.
        lastCaptureWarnings = result.warnings
        captureError = problems.isEmpty ? nil : problems.joined(separator: "; ")
        refreshCaptures()
        // capture.json is on disk by now. The local capture stays either way.
        if result.error == nil, copyFolderURL != nil {
            copyToFolder(captureFolder: result.folderURL)
        } else {
            copyStatus = nil
        }
    }

    // MARK: Copy to a chosen folder

    var copyFolderName: String? {
        copyFolderURL?.lastPathComponent
    }

    /// The folder picker returned a folder.
    func setCopyFolder(_ folder: URL) {
        do {
            try CaptureExporter.saveBookmark(for: folder)
            copyFolderURL = folder
            copyFolderPlaceholder = "Not set"
            copyStatus = nil
        } catch {
            reportCopyFailure("Cannot use that folder: \(error.localizedDescription)")
        }
    }

    func clearCopyFolder() {
        CaptureExporter.clearBookmark()
        copyFolderURL = nil
        copyFolderPlaceholder = "Not set"
        copyStatus = nil
    }

    func reportCopyFailure(_ text: String) {
        copyStatus = text
        copyStatusIsError = true
    }

    /// Zips a capture folder and copies the zip to the chosen folder.
    func copyToFolder(captureFolder: URL) {
        guard let destination = copyFolderURL else { return }
        let folderName = destination.lastPathComponent
        copyStatus = "Copying \(captureFolder.lastPathComponent) to \(folderName)…"
        copyStatusIsError = false
        CaptureExporter.copyZip(of: captureFolder, to: destination) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let outcome):
                let megabytes = Double(outcome.byteCount) / 1_048_576
                self.copyStatus = String(format: "Copied to %@: %@ (%.1f MB)",
                                         folderName, outcome.zipName, megabytes)
                self.copyStatusIsError = false
            case .failure(let error):
                self.reportCopyFailure("Copy failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: Library

    func refreshCaptures() {
        captures = CaptureLibrary.list()
    }

    func delete(_ info: CaptureInfo) {
        CaptureLibrary.delete(info)
        refreshCaptures()
    }

    // MARK: Recorder callbacks (main thread)

    private func receive(_ newStatus: LiveStatus) {
        // A session that was just stopped may still report once or twice.
        guard newStatus.source == mode.source else { return }
        status = newStatus
    }

    private func receiveProgress(_ count: Int) {
        guard isCapturing else { return }
        progress = count
    }
}
