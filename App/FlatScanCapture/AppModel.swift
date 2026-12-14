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

/// Who is driving. Switchable at any time; every scan is kept either way.
enum ScanMode: String, CaseIterable, Identifiable {
    /// The scan as a user gets it: it ends itself when it is good.
    case auto
    /// The scan's settings are varied by hand.
    case manual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Scan"
        case .manual: return "Manual"
        }
    }
}

/// How a Scan-mode scan ended, while the screen is frozen on its last frame.
enum ScanEnding: Equatable {
    /// It ended itself as good. The page is being made.
    case good
    /// It ran out of time. The sentence says what went wrong and what to do;
    /// the person chooses Retake or Keep.
    case problem(String)
    /// It ran out of time and the person chose Keep. The page is being made.
    case kept
}

final class AppModel: ObservableObject {
    static let labels = ["flat", "trifold", "halffold", "curled", "wrinkled", "other"]
    static let burstDurations: [Double] = [0.5, 1.0, 2.0]
    static let photoCounts = [1, 3, 5]

    @Published private(set) var mode: CaptureMode = .arkit
    @Published var label = "flat"
    @Published var notes = ""
    /// The paper's size. "auto" leaves it to the flattener, which names the paper from
    /// the page's shape. Any other choice is the person's word, kept between launches
    /// and written into the capture as the answer key for the measured size.
    static let papers = ["auto", "Letter", "A4", "Legal", "Half Letter", "other"]
    @Published var paper = AppModel.papers.contains(UserDefaults.standard.string(forKey: "paper") ?? "")
        ? (UserDefaults.standard.string(forKey: "paper") ?? "auto") : "auto" {
        didSet { UserDefaults.standard.set(paper, forKey: "paper") }
    }
    @Published var burstSeconds = 2.0

    /// "auto": scan until good, with the screen kept clean. "manual": every
    /// control shown. Kept between launches.
    @Published var scanMode: ScanMode = ScanMode(rawValue: UserDefaults.standard.string(forKey: "scanMode") ?? "") ?? .auto {
        didSet {
            UserDefaults.standard.set(scanMode.rawValue, forKey: "scanMode")
            arkit.setAutoStart(autoStart && scanMode == .auto)
        }
    }
    /// Scan mode: start the scan without a tap once the page is seen and still.
    @Published var autoStart: Bool = UserDefaults.standard.bool(forKey: "autoStart") {
        didSet {
            UserDefaults.standard.set(autoStart, forKey: "autoStart")
            arkit.setAutoStart(autoStart && scanMode == .auto)
        }
    }
    /// Draw the page's outline over the camera view and use it for the page
    /// check. On unless switched off under Details.
    @Published var showOutline: Bool = (UserDefaults.standard.object(forKey: "showOutline") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(showOutline, forKey: "showOutline")
            arkit.setOutlineEnabled(showOutline)
        }
    }
    /// The one instruction on screen, held for a moment so it does not flicker.
    @Published private(set) var shownCue: String?
    @Published private(set) var shownCueSymbol: String?
    private var cueChangedAt = Date.distantPast
    private var pendingCue: (text: String?, symbol: String?)?
    private var cueGeneration = 0
    private static let cueHoldSeconds: TimeInterval = 0.7

    /// Scan mode, after a scan ends: the screen is frozen on the last frame
    /// until the page is made or the person chooses what to do.
    @Published private(set) var scanEnding: ScanEnding?
    @Published private(set) var frozenFrame: UIImage?
    @Published private(set) var frozenOutline: PageOutline?
    private var endingGeneration = 0
    /// A scan that ran out of time, waiting for Retake or Keep.
    private var awaitingChoice: CaptureResult?
    /// Retake or Keep, tapped before the capture had finished writing.
    private var earlyChoice: Bool?
    /// Scans started in Scan mode, for the first-run hint.
    @Published private(set) var scansStarted = UserDefaults.standard.integer(forKey: "scansStarted")
    var showFirstRunHint: Bool { scansStarted < 3 }
    /// A sheet covers the camera: no scan starts by itself. Set by the view.
    var sheetShowing = false
    /// Lets the model freeze the camera view at the end of a scan.
    let previewHolder = PreviewHolder()
    /// Manual mode: end the scan when it is good (as auto does) rather than
    /// after a fixed burst, with the two settings below.
    @Published var manualEndWhenGood: Bool = UserDefaults.standard.bool(forKey: "manualEndWhenGood") {
        didSet { UserDefaults.standard.set(manualEndWhenGood, forKey: "manualEndWhenGood") }
    }
    static let scanTimeLimits: [Double] = [2.0, 4.0, 6.0]
    @Published var manualMaxSeconds = ScanTuning.maxSeconds
    @Published var manualSteadyOnlyStills = false

    /// The live checks, from the ARKit recorder.
    @Published private(set) var scan = ScanSnapshot()
    /// After a scan that ended without all its checks: what was missing.
    @Published private(set) var scanNote: String?
    /// True for a moment after a scan ends itself as good, for the tick.
    @Published private(set) var scanTick = false
    private var scanTickGeneration = 0

    /// True when the shutter starts a scan that ends itself (ARKit only).
    var scanEndsItself: Bool {
        mode == .arkit && (scanMode == .auto || manualEndWhenGood)
    }
    @Published var photoCount = 3
    @Published var stillsMode: StillsMode = .all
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

    /// Upload of each capture's zip to S3. The secret key is in the Keychain.
    @Published private(set) var s3Settings = S3Settings.load()
    @Published private(set) var s3HasSecretKey = S3Keychain.hasSecretKey
    /// Outcome of the latest upload, for the status area.
    @Published private(set) var uploadStatus: String?
    @Published private(set) var uploadStatusIsError = false

    /// The capture whose S3 upload last failed, kept so it can be sent again.
    @Published private(set) var failedUploadFolder: URL?

    /// Delete a capture from the phone once S3 has it (the newest is kept).
    @Published var deleteAfterUpload: Bool = UserDefaults.standard.bool(forKey: "deleteAfterUpload") {
        didSet {
            UserDefaults.standard.set(deleteAfterUpload, forKey: "deleteAfterUpload")
            if deleteAfterUpload {
                CaptureLibrary.deleteUploaded(keeping: captures.first?.url)
                refreshCaptures()
            }
        }
    }

    /// Whether the readings over the camera view are shown. Off until asked for.
    @Published var showDetails: Bool = UserDefaults.standard.bool(forKey: "showDetails") {
        didSet { UserDefaults.standard.set(showDetails, forKey: "showDetails") }
    }

    /// Run the flattener on each capture as soon as it is written.
    /// Experimental: use the capture's other photos to sharpen creases (slower).
    @Published var finePass: Bool = UserDefaults.standard.bool(forKey: "finePass") {
        didSet { UserDefaults.standard.set(finePass, forKey: "finePass") }
    }
    /// Experimental: let a model iron out leftover wrinkles; its picture is used only
    /// when the print comes out straighter. Read by the flattener from UserDefaults.
    @Published var ironWrinkles: Bool = UserDefaults.standard.bool(forKey: "ironWrinkles") {
        didSet { UserDefaults.standard.set(ironWrinkles, forKey: "ironWrinkles") }
    }
    @Published var flattenAfterCapture: Bool {
        didSet { UserDefaults.standard.set(flattenAfterCapture, forKey: AppModel.flattenAfterCaptureKey) }
    }
    /// "Flattening… <stage>" while it runs, then the outcome.
    @Published private(set) var flattenStatus: String?
    @Published private(set) var flattenStatusIsError = false
    /// Folder name of the capture being flattened, if any.
    @Published private(set) var flatteningName: String?
    /// Goes up each time a flattening ends, so an open result screen reloads.
    @Published private(set) var flattenGeneration = 0
    /// Set when a capture has just been flattened: the main screen shows its result.
    @Published var presentedFlatten: FlattenTarget?

    private static let flattenAfterCaptureKey = "flattenAfterCapture"
    private var flattenPending = 0
    /// Flattens one capture at a time, in the order they were scanned.
    private let flattenQueue = FlattenQueue()

    /// The documents: ordered pages, each one capture. Scan mode adds to them.
    let documents = DocumentSession()

    let arkit = ARKitRecorder()
    let avf = AVFRecorder()

    let arkitSupported = ARKitRecorder.isSupported
    let avfSupported = AVFRecorder.isSupported
    var hasLiDAR: Bool { arkitSupported || avfSupported }

    private var active = false

    init() {
        flattenAfterCapture = (UserDefaults.standard.object(forKey: AppModel.flattenAfterCaptureKey) as? Bool) ?? true
        if !arkitSupported && avfSupported {
            mode = .avfoundation
        }
        arkit.onStatus = { [weak self] status in self?.receive(status) }
        avf.onStatus = { [weak self] status in self?.receive(status) }
        arkit.onProgress = { [weak self] count in self?.receiveProgress(count) }
        arkit.onScan = { [weak self] snapshot in self?.receiveScan(snapshot) }
        arkit.onScanEnded = { [weak self] endedBy, endsItself, missing in
            self?.scanEnded(endedBy, endsItself: endsItself, missing: missing)
        }
        arkit.onAutoStart = { [weak self] in self?.autoStartWanted() }
        arkit.setOutlineEnabled(showOutline)
        arkit.setAutoStart(autoStart && scanMode == .auto)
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
        // Pages scanned but not flattened when the app last closed.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for folder in self.documents.resume() {
                self.flatten(captureFolder: folder, copyAfter: !CaptureLibrary.isUploaded(folder))
            }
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
        // A scan waiting for Retake or Keep is kept, so that it is delivered.
        if awaitingChoice != nil { chooseAfterTimeLimit(keep: true) }
        arkit.stop()
        avf.stop()
    }

    func setMode(_ newMode: CaptureMode) {
        guard newMode != mode, !isCapturing else { return }
        mode = newMode
        status = LiveStatus(source: newMode.source)
        scan = ScanSnapshot()
        showCue(nil, nil)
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
        active && !isCapturing && status.source == mode.source && status.running && scanEnding == nil
    }

    /// A scan that ends itself is running: a second tap ends it early.
    var canEndScan: Bool {
        isCapturing && scanEndsItself
    }

    /// What the ARKit recorder is told about the scan. In manual mode with a
    /// fixed burst the checks are still watched and recorded, but decide nothing.
    private var scanOptions: ScanOptions {
        var options = ScanOptions()
        options.mode = scanMode.rawValue
        options.secondViewAlways = finePass
        options.autoStarted = false
        switch scanMode {
        case .auto:
            options.endWhenGood = true
        case .manual:
            options.endWhenGood = manualEndWhenGood
            options.maxSeconds = manualMaxSeconds
            options.steadyOnlyStills = manualSteadyOnlyStills
        }
        return options
    }

    /// "Start by itself" saw a still page. Start, or let the recorder ask again.
    private func autoStartWanted() {
        if autoStart, scanMode == .auto, mode == .arkit, canCapture, !sheetShowing, presentedFlatten == nil {
            shutter(autoStarted: true)
        } else {
            arkit.rearmAutoStart()
        }
    }

    func shutter(autoStarted: Bool = false) {
        if canEndScan {
            arkit.endBurstEarly()
            return
        }
        guard canCapture else { return }
        let source = mode.source
        var scanOptions = self.scanOptions
        scanOptions.autoStarted = autoStarted
        if scanMode == .auto {
            scansStarted += 1
            UserDefaults.standard.set(scansStarted, forKey: "scansStarted")
        }
        var settings = CaptureSettingsRecord()
        switch mode {
        case .arkit:
            settings.burstSeconds = scanOptions.endWhenGood ? scanOptions.maxSeconds : burstSeconds
            settings.smoothedDepth = smoothedDepth
            settings.previewWidth = ARKitRecorder.previewWidth
            settings.stillsMode = stillsMode.rawValue
            settings.scanMode = scanOptions.mode
            settings.scanUntilGood = scanOptions.endWhenGood
            if scanOptions.endWhenGood { settings.steadyOnlyStills = scanOptions.steadyOnlyStills }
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
                paper: paper == "auto" ? nil : paper,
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
        scanNote = nil
        scanTick = false
        let completion: (CaptureResult) -> Void = { [weak self] result in
            DispatchQueue.main.async { self?.captureFinished(result) }
        }
        switch mode {
        case .arkit:
            arkit.captureBurst(writer: writer, duration: burstSeconds, stillsMode: stillsMode,
                               scan: scanOptions, completion: completion)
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
        // A scan that ended itself without everything it wanted: say what was
        // missing. The capture is kept and delivered all the same.
        if let scan = result.scan, scan.endWhenGood, scan.endedBy != "good", !scan.missing.isEmpty {
            let names = scan.missing.map { ScanCheck.title(forMissing: $0) }
            let why = scan.endedBy == "timeLimit" ? "Time limit reached" : "Ended early"
            scanNote = "\(why) without: \(names.joined(separator: ", "))"
        } else {
            scanNote = nil
        }
        captureError = problems.isEmpty ? nil : problems.joined(separator: "; ")
        refreshCaptures()
        // capture.json is on disk by now. The local capture stays either way.
        copyStatus = nil
        uploadStatus = nil
        guard result.error == nil else {
            earlyChoice = nil
            clearEnding()
            return
        }
        // Scan mode, out of time: the person chooses Retake or Keep first.
        // The capture is kept and delivered whichever they choose.
        if case .problem = scanEnding {
            awaitingChoice = result
            return
        }
        if let keep = earlyChoice {
            earlyChoice = nil
            awaitingChoice = result
            chooseAfterTimeLimit(keep: keep)
            return
        }
        proceed(result, present: true, generation: endingGeneration)
    }

    /// Flattens (if that is on) and delivers a finished capture. `present`:
    /// show its result when flattened. `generation` names the frozen screen
    /// this capture put up, so that a later scan's is not taken down.
    private func proceed(_ result: CaptureResult, present: Bool, generation: Int) {
        let canFlatten = result.depthFrameCount > 0 && result.stillCount > 0
        if present, canFlatten, result.scan?.mode == "auto" {
            // Scan mode: the capture is a page of the open document. It is
            // flattened in its turn while the camera goes on to the next
            // page; no result screen interrupts.
            let folder = result.folderURL
            let ref = documents.addPage(capture: result.name, timeLimit: result.scan?.endedBy == "timeLimit")
            documents.makeEarlyThumbnail(documentID: ref.id, capture: result.name)
            DispatchQueue.global(qos: .utility).async {
                // Written before the flattening, so the zip carries it.
                CaptureLibrary.recordDocument(ref, in: folder)
                DispatchQueue.main.async { [weak self] in
                    self?.flatten(captureFolder: folder, copyAfter: true)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                self?.clearEnding(ifGeneration: generation)
            }
            return
        }
        if flattenAfterCapture, canFlatten {
            // Flatten first, so that the zip holds the results too. The copy
            // and the upload follow whether or not flattening worked.
            let folder = result.folderURL
            flatten(captureFolder: folder, copyAfter: true) { [weak self] succeeded in
                guard let self else { return }
                self.clearEnding(ifGeneration: generation)
                if succeeded, present { self.presentedFlatten = FlattenTarget(folder: folder) }
            }
        } else {
            deliver(captureFolder: result.folderURL)
            // Nothing to wait for: show the tick a moment, then the camera.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                self?.clearEnding(ifGeneration: generation)
            }
        }
    }

    /// Retake or Keep, after a scan that ran out of time. Either way the
    /// capture is kept, flattened and uploaded with the choice written in it;
    /// Retake goes straight back to the camera and does not show the result.
    func chooseAfterTimeLimit(keep: Bool) {
        let generation = endingGeneration
        if keep {
            scanEnding = .kept
        } else {
            let waiting = awaitingChoice
            clearEnding()
            awaitingChoice = waiting
        }
        guard let result = awaitingChoice else {
            // The capture is still being written; it is dealt with when done.
            if isCapturing { earlyChoice = keep }
            return
        }
        awaitingChoice = nil
        let folder = result.folderURL
        DispatchQueue.global(qos: .utility).async {
            CaptureLibrary.recordScanChoice(keep ? "keep" : "retake", in: folder)
            DispatchQueue.main.async { [weak self] in
                self?.proceed(result, present: keep, generation: generation)
            }
        }
    }

    /// Takes the frozen screen down. With a generation: only if it is still
    /// the one that capture put up.
    private func clearEnding(ifGeneration generation: Int? = nil) {
        if let generation, generation != endingGeneration { return }
        guard scanEnding != nil || frozenFrame != nil else { return }
        scanEnding = nil
        frozenFrame = nil
        frozenOutline = nil
        awaitingChoice = nil
    }

    /// Freezes the camera view on its current frame and outline.
    private func freeze(_ ending: ScanEnding) {
        endingGeneration += 1
        frozenFrame = previewHolder.snapshot()
        frozenOutline = scan.outline
        scanEnding = ending
    }

    // MARK: Flatten

    var isFlattening: Bool { flatteningName != nil }

    /// Flattens a capture in the background and saves the results into its
    /// folder. `completion` runs on the main queue with whether it worked.
    func flatten(captureFolder: URL, copyAfter: Bool, completion: ((Bool) -> Void)? = nil) {
        let name = captureFolder.lastPathComponent
        flattenPending += 1
        if flatteningName == nil {
            flattenStatus = "Flattening…"
            flattenStatusIsError = false
        }
        flattenQueue.add(captureFolder: captureFolder, started: { [weak self] in
            guard let self else { return }
            self.flatteningName = name
            self.flattenStatus = "Flattening…"
            self.flattenStatusIsError = false
        }, progress: { [weak self] stage in
            guard let self, self.flatteningName == name else { return }
            self.flattenStatus = "Flattening… \(stage)"
        }, completion: { [weak self] result in
            guard let self else { return }
            self.flattenPending = max(0, self.flattenPending - 1)
            // The next in line names itself when it starts.
            self.flatteningName = nil
            var succeeded = false
            var verdict: String?
            switch result {
            case .success(let report):
                succeeded = true
                verdict = report.verdict
                // The verdict first, so a glance says whether to move on.
                switch report.verdict {
                case "good": self.flattenStatus = "Good scan: \(name)"
                case "check": self.flattenStatus = "Check \(name): \(report.verdictReason)"
                case "retake": self.flattenStatus = "Retake \(name): \(report.verdictReason)"
                default: self.flattenStatus = "Flattened \(name)"
                }
                self.flattenStatusIsError = report.verdict == "retake"
            case .failure(let error):
                self.flattenStatus = "Flattening \(name) failed: \(error.localizedDescription)"
                self.flattenStatusIsError = true
            }
            // If the capture is a page of a document, the page learns of it.
            self.documents.pageFlattened(capture: name, verdict: verdict, succeeded: succeeded)
            self.flattenGeneration += 1
            if copyAfter {
                self.deliver(captureFolder: captureFolder)
            }
            completion?(succeeded)
        })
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
            self?.copyFinished(result, folderName: folderName)
        }
    }

    private func copyFinished(_ result: Result<CaptureExportOutcome, Error>, folderName: String) {
        switch result {
        case .success(let outcome):
            let megabytes = Double(outcome.byteCount) / 1_048_576
            copyStatus = String(format: "Copied to %@: %@ (%.1f MB)",
                                folderName, outcome.zipName, megabytes)
            copyStatusIsError = false
        case .failure(let error):
            reportCopyFailure("Copy failed: \(error.localizedDescription)")
        }
    }

    /// After a capture: makes one zip, copies it to the chosen folder and
    /// uploads it to S3, whichever of the two are set up. A failure of one
    /// does not affect the other.
    private func deliver(captureFolder: URL) {
        let destination = copyFolderURL
        let s3 = s3UploadConfig
        guard destination != nil || s3 != nil else { return }
        let name = captureFolder.lastPathComponent
        let folderName = destination?.lastPathComponent ?? ""
        if destination != nil {
            copyStatus = "Copying \(name) to \(folderName)…"
            copyStatusIsError = false
        }
        if s3 != nil {
            uploadStatus = "Uploading \(name) to S3…"
            uploadStatusIsError = false
            failedUploadFolder = nil
        }
        CaptureExporter.deliverZip(of: captureFolder, copyTo: destination, uploadTo: s3,
                                   copied: { [weak self] result in
            self?.copyFinished(result, folderName: folderName)
        }, uploadRetrying: { [weak self] attempt in
            self?.uploadStatus = "Uploading \(name) to S3… (try \(attempt) of 4)"
        }, uploaded: { [weak self] result in
            self?.uploadFinished(result, captureFolder: captureFolder)
        })
    }

    private func uploadFinished(_ result: Result<CaptureExportOutcome, Error>, captureFolder: URL) {
        switch result {
        case .success(let outcome):
            let megabytes = Double(outcome.byteCount) / 1_048_576
            uploadStatus = String(format: "Uploaded to S3 (%.1f MB)", megabytes)
            uploadStatusIsError = false
            failedUploadFolder = nil
            CaptureLibrary.markUploaded(captureFolder)
            if deleteAfterUpload {
                // The newest stays, so its flattened page can still be opened.
                CaptureLibrary.deleteUploaded(keeping: captureFolder)
            }
            refreshCaptures()
        case .failure(let error):
            uploadStatus = "Upload failed: \(error.localizedDescription)"
            uploadStatusIsError = true
            failedUploadFolder = captureFolder
        }
    }

    /// Sends the capture whose upload last failed to S3 again. The copy to
    /// the chosen folder is not repeated.
    func retryFailedUpload() {
        guard let folder = failedUploadFolder, let s3 = s3UploadConfig else { return }
        let name = folder.lastPathComponent
        failedUploadFolder = nil
        uploadStatus = "Uploading \(name) to S3…"
        uploadStatusIsError = false
        CaptureExporter.deliverZip(of: folder, copyTo: nil, uploadTo: s3,
                                   copied: { _ in },
                                   uploadRetrying: { [weak self] attempt in
            self?.uploadStatus = "Uploading \(name) to S3… (try \(attempt) of 4)"
        }, uploaded: { [weak self] result in
            self?.uploadFinished(result, captureFolder: folder)
        })
    }

    // MARK: Upload to S3

    /// True when settings were typed in on this phone. They take the place of the ones
    /// built into the app.
    private var s3HasOwnSettings: Bool {
        !s3Settings.bucket.isEmpty && !s3Settings.accessKeyId.isEmpty && s3HasSecretKey
    }

    /// Where captures are uploaded: the settings typed in on this phone if there are
    /// any (and uploading is switched on), otherwise the ones built into the app.
    var s3UploadConfig: S3Config? {
        if s3HasOwnSettings { return s3Settings.enabled ? s3Settings.config() : nil }
        // The key built into the app is used only with the person's say-so.
        return TestSheets.sharingAllowed ? S3Settings.builtIn() : nil
    }

    /// "On", "Off", "On (built in)" or "Not set", for the settings row.
    var s3Summary: String {
        if s3HasOwnSettings { return s3Settings.enabled ? "On" : "Off" }
        guard S3Settings.builtIn() != nil else { return "Not set" }
        return TestSheets.sharingAllowed ? "On (built in)" : "Off (sharing not allowed)"
    }

    /// Stores the settings. An empty `secretKey` keeps the stored one.
    /// Returns false if the Keychain refused the key.
    @discardableResult
    func saveS3(_ settings: S3Settings, secretKey: String) -> Bool {
        let tidy = settings.tidied
        tidy.save()
        s3Settings = tidy
        var stored = true
        let secret = secretKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            stored = S3Keychain.save(secret)
        }
        s3HasSecretKey = S3Keychain.hasSecretKey
        return stored
    }

    func clearS3() {
        S3Settings.clear()
        s3Settings = S3Settings()
        s3HasSecretKey = false
        uploadStatus = nil
    }

    /// Uploads a tiny text object, `captures/test-<time>.txt`, with the stored
    /// settings, whether or not uploading is on. `completion` runs on the
    /// main queue with what to show and whether it is an error.
    func testS3Upload(completion: @escaping (String, Bool) -> Void) {
        guard let config = s3HasOwnSettings ? s3Settings.config() : S3Settings.builtIn() else {
            completion("Fill in all four fields first.", true)
            return
        }
        let key = "captures/test-\(SigV4.timestamp(Date())).txt"
        S3Uploader.upload(data: Data("FlatScan test upload\n".utf8),
                          key: key,
                          contentType: "text/plain",
                          config: config) { error in
            if let error {
                completion("Test failed: \(error.localizedDescription)", true)
            } else {
                completion("Test upload worked: \(key)", false)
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

    private func receiveScan(_ snapshot: ScanSnapshot) {
        guard mode == .arkit else { return }
        scan = snapshot
        proposeCue(snapshot.cue, snapshot.cueSymbol)
    }

    /// Shows a new instruction, but not sooner than a moment after the last
    /// change, so that two instructions never trade places many times a second.
    private func proposeCue(_ text: String?, _ symbol: String?) {
        if text == shownCue {
            pendingCue = nil
            cueGeneration += 1
            if symbol != shownCueSymbol { shownCueSymbol = symbol }
            return
        }
        let since = Date().timeIntervalSince(cueChangedAt)
        if shownCue == nil || since >= Self.cueHoldSeconds {
            showCue(text, symbol)
            return
        }
        pendingCue = (text, symbol)
        cueGeneration += 1
        let generation = cueGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + (Self.cueHoldSeconds - since)) { [weak self] in
            guard let self, self.cueGeneration == generation, let pending = self.pendingCue else { return }
            self.showCue(pending.text, pending.symbol)
        }
    }

    private func showCue(_ text: String?, _ symbol: String?) {
        pendingCue = nil
        cueGeneration += 1
        shownCue = text
        shownCueSymbol = symbol
        cueChangedAt = Date()
        // Spoken for VoiceOver; the instruction is the whole of the feedback.
        if let text, scanMode == .auto, scanEnding == nil, UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }

    /// The recorder ended a burst. A tap of feedback for a scan that ended
    /// itself: success when good, a warning at the time limit.
    private func scanEnded(_ endedBy: String, endsItself: Bool, missing: [String]) {
        guard endsItself else { return }
        let feedback = UINotificationFeedbackGenerator()
        // Scan mode: freeze on the last frame. Good: a tick while the page is
        // made. Out of time: what went wrong, with Retake and Keep.
        if scanMode == .auto, mode == .arkit {
            switch endedBy {
            case "good":
                feedback.notificationOccurred(.success)
                freeze(.good)
                if UIAccessibility.isVoiceOverRunning {
                    UIAccessibility.post(notification: .announcement, argument: "Got it")
                }
            case "timeLimit":
                feedback.notificationOccurred(.warning)
                let sentence = ScanJudge.problemSentence(missing: missing)
                freeze(.problem(sentence))
                if UIAccessibility.isVoiceOverRunning {
                    UIAccessibility.post(notification: .announcement, argument: sentence)
                }
            default:
                break
            }
            return
        }
        switch endedBy {
        case "good":
            feedback.notificationOccurred(.success)
            scanTick = true
            scanTickGeneration += 1
            let generation = scanTickGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self, self.scanTickGeneration == generation else { return }
                self.scanTick = false
            }
        case "timeLimit":
            feedback.notificationOccurred(.warning)
        default:
            break
        }
    }
}
