// Ties the UI to the recorder (ARKit with LiDAR depth).

import Combine
import FlattenKit
import Foundation
import SwiftUI
import UIKit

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

/// The one plain message on the scan screen: something stopped a scan from
/// starting or a page from being saved.
struct Trouble: Equatable {
    var text: String
    /// Freeing space would help: the message offers it.
    var offerFreeUp = false
}

final class AppModel: ObservableObject {
    static let burstDurations: [Double] = [0.5, 1.0, 2.0]

    /// The app does not ask what the page looks like (flat, folded, the light):
    /// a session on the Mac labels each uploaded scan from its photos, into the
    /// captures INDEX. Set only by Test sheets, for the next scan alone; nil
    /// leaves `label` out of capture.json.
    @Published var label: String? = nil
    /// What the person typed, for what a photo cannot show.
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
    /// Which way up the screen stood when it was frozen: the frozen picture and
    /// outline are shown only while it still stands so.
    @Published private(set) var frozenView: ViewOrientation = .portrait
    /// Which way up the screen stands (ViewOrientation.current, for the views).
    @Published private(set) var viewOrientation: ViewOrientation = .portrait
    private var endingGeneration = 0
    /// A scan that ran out of time, waiting for Retake or Keep.
    private var awaitingChoice: CaptureResult?
    /// Retake or Keep, tapped before the capture had finished writing.
    private var earlyChoice: Bool?
    /// Scans started in Scan mode, for the first-run hint.
    @Published private(set) var scansStarted = UserDefaults.standard.integer(forKey: "scansStarted")
    var showFirstRunHint: Bool { scansStarted < 3 }
    /// A sheet covers the camera: no scan starts by itself, and the camera's
    /// readings are held until it closes. Set by the view.
    var sheetShowing = false {
        didSet { if !holdsReadings { showHeldReadings() } }
    }
    /// The camera runs on under a sheet and reads many times a second. Each
    /// reading shown redraws every screen that watches the model, the open
    /// page too, and a redraw between a tap on a row of choices and the
    /// control's answer puts the old choice back: the tap is lost.
    private var holdsReadings: Bool { sheetShowing && !isCapturing }
    /// The newest readings not shown, for when the sheet closes.
    private var heldStatus: LiveStatus?
    private var heldScan: ScanSnapshot?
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
    /// Manual mode: after the photo, ask for a guided sweep (a slow slide of the
    /// phone, for test captures of any sheet). Off unless switched on.
    @Published var manualSweep = false
    /// Manual mode, with Sweep on: the arrow is turned a quarter turn from the
    /// way the app chose, to compare a slide along the folds with one across.
    @Published var sweepTurned = false
    /// Scan mode: whether a rescan of the page named asks for the sweep, worked
    /// out when "Scan again" is tapped. Never on a first scan.
    private var rescanSweep: (target: PageTarget, wanted: Bool)?
    private var rescanWatch: AnyCancellable?

    /// The flashlight: whether the phone has one to switch (in the simulator's
    /// Debug builds, a state with nothing behind it), and whether it is on.
    @Published private(set) var torchAvailable = false
    @Published private(set) var torchOn = false

    /// The live checks, from the ARKit recorder.
    @Published private(set) var scan = ScanSnapshot()
    /// After a scan that ended without all its checks: what was missing.
    @Published private(set) var scanNote: String?
    /// True for a moment after a scan ends itself as good, for the tick.
    @Published private(set) var scanTick = false
    private var scanTickGeneration = 0

    /// True when the shutter starts a scan that ends itself.
    var scanEndsItself: Bool {
        scanMode == .auto || manualEndWhenGood
    }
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

    /// What the person must be told, in plain words. Shown on the scan screen
    /// until dismissed or until the next scan starts.
    @Published private(set) var trouble: Trouble?
    /// What the app holds and what the phone has free, for the settings row.
    @Published private(set) var storage = Storage.Usage()
    /// Once a scan's zip has been uploaded, remove its raw frames and spare
    /// photos (see Storage.swift). On unless switched off.
    @Published var autoFreeUp: Bool = (UserDefaults.standard.object(forKey: "autoFreeUp") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(autoFreeUp, forKey: "autoFreeUp") }
    }
    /// The low-space warning has been shown since the phone last had room.
    private var lowSpaceWarned = false
    /// Names the capture in flight, so a scan that never ends can be told
    /// from the next one.
    private var captureGeneration = 0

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
    /// True for a line that is only a remark (sharing is off), not progress or a result.
    @Published private(set) var uploadStatusIsQuiet = false

    /// Names of captures whose S3 upload failed and has not been sent again yet.
    @Published private(set) var failedUploads: Set<String> = []
    /// Why the last upload failed, kept after the status line is cleared.
    @Published private(set) var uploadFailureReason: String?
    /// Not once sharing is switched off: nothing will be tried again then.
    var uploadsFailed: Bool { !failedUploads.isEmpty && s3UploadConfig != nil }
    /// Names being sent now, and folders waiting to be (one is sent at a time).
    private var uploading: Set<String> = []
    private var waitingUploads: [URL] = []
    private var backgroundTasks: [String: UIBackgroundTaskIdentifier] = [:]
    /// How many captures were queued in this round and how many of them are sent. One
    /// just scanned is sent beside them and does not count.
    private var batchTotal = 0
    private var batchDone = 0
    /// Captures saved this session whose page is not settled yet: from the
    /// moment capture.json is written until they are delivered (after their
    /// flattening, or at once when none is to be done). The pending-upload
    /// sweep leaves them alone (UploadQueue.Stage.waiting), as it does pages
    /// in the flattener's queue and pages a document still has waiting.
    private var inTheMaking: Set<String> = []
    /// Uploads that reached S3 this session, for the sign under Documents.
    @Published private(set) var sharedThisSession = 0
    /// The small sign of sharing under Documents, or nil.
    var sharingSign: SharingSign? {
        #if DEBUG && targetEnvironment(simulator)
        // The screen tour has no upload key: its sample shows the sign as
        // after a shared scan, so the tour sees where it sits.
        if UIScreensSample.isAsked { return .shared }
        #endif
        return SharingSign.state(sharingOn: s3UploadConfig != nil, failed: uploadsFailed,
                          sending: !uploading.isEmpty || !waitingUploads.isEmpty,
                          sentThisSession: sharedThisSession)
    }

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
    /// Manual-mode captures flattened this session that deserve a look: the
    /// same mark a Scan page gets (DocumentPage.flag), by capture name.
    @Published private(set) var manualMarks: [String: PageFlag] = [:]

    private static let flattenAfterCaptureKey = "flattenAfterCapture"
    /// Pages waiting for the flattener, the one in work included.
    @Published private(set) var flattenPending = 0
    /// Their capture names: housekeeping leaves these alone.
    private var flattenNames: [String] = []
    /// Flattens one capture at a time, in the order they were scanned.
    private let flattenQueue = FlattenQueue()

    /// The documents: ordered pages, each one capture. Scan mode adds to them.
    let documents = DocumentSession()

    let arkit = ARKitRecorder()

    /// Whether this device has ARKit scene depth (LiDAR). Without it the app
    /// only says that a LiDAR iPhone or iPad is needed. The simulator has no
    /// camera, but shows the capture screen with a placeholder for the
    /// picture, so the UI tests can see it.
    #if targetEnvironment(simulator)
    let hasLiDAR = true
    #else
    let hasLiDAR = ARKitRecorder.isSupported
    #endif

    private var active = false

    init() {
        flattenAfterCapture = (UserDefaults.standard.object(forKey: AppModel.flattenAfterCaptureKey) as? Bool) ?? true
        arkit.onStatus = { [weak self] status in self?.receive(status) }
        arkit.onProgress = { [weak self] count in self?.receiveProgress(count) }
        arkit.onScan = { [weak self] snapshot in self?.receiveScan(snapshot) }
        arkit.onScanEnded = { [weak self] endedBy, endsItself, missing in
            self?.scanEnded(endedBy, endsItself: endsItself, missing: missing)
        }
        arkit.onAutoStart = { [weak self] in self?.autoStartWanted() }
        arkit.onTorch = { [weak self] available, on in
            self?.torchAvailable = available
            self?.torchOn = on
        }
        rescanWatch = documents.$rescanTarget.sink { [weak self] target in
            self?.rescanChanged(target)
        }
        arkit.setOutlineEnabled(showOutline)
        arkit.setAutoStart(autoStart && scanMode == .auto)
        CaptureLibrary.ensureRoot()
        // Zips whose upload was cut short when the app last closed. Before
        // anything of this run makes new ones.
        Storage.cleanTemp()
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
            self.uploadPending()
            #if DEBUG && targetEnvironment(simulator)
            UIScreensSample.listenForSplitting(self)
            UIScreensSample.listenForFinishing(self)
            #endif
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    /// For the UI tests: what the screens are told when the flattener has made a page.
    func simPageMade(capture: String) {
        documents.pageFlattened(capture: capture, verdict: "good", succeeded: true, mark: "fine")
        flattenGeneration += 1
    }
    #endif

    // MARK: Session lifecycle (main thread)

    /// The app came to the foreground.
    func activate() {
        guard hasLiDAR, !active else { return }
        active = true
        UIApplication.shared.isIdleTimerDisabled = true
        arkit.power.open()
        startCurrentSession()
        lowSpaceWarned = false
        refreshStorage()
        uploadPending()
    }

    /// The app left the foreground.
    func deactivate() {
        guard active else { return }
        active = false
        UIApplication.shared.isIdleTimerDisabled = false
        // A scan waiting for Retake or Keep is kept, so that it is delivered.
        if awaitingChoice != nil { chooseAfterTimeLimit(keep: true) }
        arkit.stop()
        arkit.power.close()
        torchOn = false
    }

    /// The torch button. The state shown follows what the recorder reports;
    /// an off by hand stops the offers for this session.
    func toggleTorch() {
        arkit.setTorch(!torchOn, byHand: true)
    }

    /// The scan screen went away: the torch is off, and stays off.
    func torchOff() {
        guard torchOn else { return }
        arkit.setTorch(false, byHand: false)
    }

    func setSmoothedDepth(_ value: Bool) {
        guard value != smoothedDepth, !isCapturing else { return }
        smoothedDepth = value
        if active {
            arkit.start(smoothedDepth: value)
        }
    }

    /// Starts the ARKit session.
    private func startCurrentSession() {
        arkit.start(smoothedDepth: smoothedDepth)
    }

    // MARK: Capture

    var canCapture: Bool {
        active && !isCapturing && status.running && scanEnding == nil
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
            options.sweep = rescanWantsSweep()
        case .manual:
            options.endWhenGood = manualEndWhenGood
            options.maxSeconds = manualMaxSeconds
            options.steadyOnlyStills = manualSteadyOnlyStills
            options.sweep = manualSweep
            options.sweepTurned = options.sweep && sweepTurned
        }
        return options
    }

    /// "Start by itself" saw a still page. Start, or let the recorder ask again.
    private func autoStartWanted() {
        if autoStart, scanMode == .auto, canCapture, !sheetShowing {
            if !shutter(autoStarted: true) {
                // Refused, and the person has been told why. Ask again later,
                // not at once: the reason will not have gone in a moment.
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                    self?.arkit.rearmAutoStart()
                }
            }
        } else {
            arkit.rearmAutoStart()
        }
    }

    /// Why a scan cannot start now, in plain words, or nil if it can. It also
    /// does what can be done about it: takes down a finished scan's held
    /// screen, restarts a camera that stopped.
    private func refusal() -> Trouble? {
        if !active {
            activate()
            return Trouble(text: "The camera is starting. Try again in a moment.")
        }
        switch scanEnding {
        case .some(.problem):
            return Trouble(text: "Choose Retake or Keep first.")
        case .some(.good), .some(.kept):
            // The page is saved and being made; the screen need not wait.
            clearEnding()
        case .none:
            break
        }
        guard status.running else {
            startCurrentSession()
            let why = status.message.map { " (\($0))" } ?? ""
            return Trouble(text: "The camera is not running\(why). It is being started again; try in a moment.")
        }
        if let free = Storage.freeBytes() {
            if free < Storage.refuseBelowBytes {
                refreshStorage()
                return Trouble(text: "The phone is out of space. Free some space, or delete uploaded scans below.",
                               offerFreeUp: true)
            }
            if free >= Storage.warnBelowBytes { lowSpaceWarned = false }
        }
        return nil
    }

    /// Returns whether a scan started (or a running one was ended).
    @discardableResult
    func shutter(autoStarted: Bool = false) -> Bool {
        if canEndScan {
            arkit.endBurstEarly()
            return true
        }
        // A fixed burst is running; the button shows its progress.
        guard !isCapturing else { return false }
        if let why = refusal() {
            trouble = why
            if !autoStarted { UINotificationFeedbackGenerator().notificationOccurred(.error) }
            return false
        }
        trouble = nil
        if let free = Storage.freeBytes(), free < Storage.warnBelowBytes, !lowSpaceWarned {
            lowSpaceWarned = true
            trouble = Trouble(text: "The phone is low on space (\(Storage.text(free)) free). Scans will soon fail to save.",
                              offerFreeUp: true)
        }
        var scanOptions = self.scanOptions
        scanOptions.autoStarted = autoStarted
        if scanMode == .auto {
            scansStarted += 1
            UserDefaults.standard.set(scansStarted, forKey: "scansStarted")
        }
        var settings = CaptureSettingsRecord()
        settings.burstSeconds = scanOptions.endWhenGood ? scanOptions.maxSeconds : burstSeconds
        settings.smoothedDepth = smoothedDepth
        settings.previewWidth = ARKitRecorder.previewWidth
        settings.stillsMode = stillsMode.rawValue
        settings.scanMode = scanOptions.mode
        settings.scanUntilGood = scanOptions.endWhenGood
        if scanOptions.endWhenGood { settings.steadyOnlyStills = scanOptions.steadyOnlyStills }
        settings.videoFormat = status.detail

        let writer: CaptureWriter
        do {
            writer = try CaptureWriter(
                root: CaptureLibrary.capturesRoot,
                source: .arkit,
                label: label,
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                paper: paper == "auto" ? nil : paper,
                deviceModel: DeviceInfo.modelIdentifier,
                systemVersion: DeviceInfo.systemVersion,
                settings: settings)
        } catch {
            captureError = error.localizedDescription
            if Storage.isOutOfSpace(error) {
                trouble = Trouble(text: "The phone is out of space. Free some space, or delete uploaded scans below.",
                                  offerFreeUp: true)
            } else {
                trouble = Trouble(text: "The scan could not start: \(error.localizedDescription)")
            }
            return false
        }
        // A Test sheets step names one scan only; its notes went with it.
        if label != nil {
            label = nil
            notes = ""
        }

        isCapturing = true
        progress = 0
        captureError = nil
        scanNote = nil
        scanTick = false
        captureGeneration += 1
        let generation = captureGeneration
        let completion: (CaptureResult) -> Void = { [weak self] result in
            DispatchQueue.main.async { self?.captureFinished(result, generation: generation) }
        }
        // A scan must end: by itself, by its time limit, or by the recorder's
        // own timeout. If none of these happens the button is given back and
        // the person is told, instead of a button that does nothing.
        let longest = max(burstSeconds, scanOptions.endWhenGood ? scanOptions.maxSeconds : 0) + 30
            + (scanOptions.sweep ? SweepRun.maxSeconds + 2 : 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + longest) { [weak self] in
            self?.captureOverdue(generation)
        }
        arkit.captureBurst(writer: writer, duration: burstSeconds, stillsMode: stillsMode,
                           scan: scanOptions, completion: completion)
        return true
    }

    /// The scan numbered `generation` should have ended long ago.
    private func captureOverdue(_ generation: Int) {
        guard isCapturing, generation == captureGeneration else { return }
        isCapturing = false
        captureGeneration += 1
        earlyChoice = nil
        clearEnding()
        trouble = Trouble(text: "The scan did not finish, so no page was saved. Scan it again. If it keeps happening, close the app and open it again.")
        if active { startCurrentSession() }
        refreshCaptures()
    }

    private func captureFinished(_ result: CaptureResult, generation: Int) {
        // Until it is delivered, the pending-upload sweep leaves it alone: its
        // page may yet be made (UploadQueue).
        if result.error == nil { inTheMaking.insert(result.name) }
        guard generation == captureGeneration else {
            // It ended after it was given up on. What was saved is kept and
            // delivered, but it is no page: the person was told to scan again.
            refreshCaptures()
            if result.error == nil { deliver(captureFolder: result.folderURL) }
            return
        }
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
        refreshStorage()
        // A page needs its photo and its depth, and capture.json to name
        // them. Without them nothing was saved: say so, and say why.
        let outOfSpaceText = "The phone is out of space, so this page was not saved. Free some space, or delete uploaded scans below."
        if result.error != nil || result.stillCount == 0 || result.depthFrameCount == 0 {
            if result.outOfSpace {
                trouble = Trouble(text: outOfSpaceText, offerFreeUp: true)
            } else if let error = result.error {
                trouble = Trouble(text: "This page could not be saved (\(error)). Scan it again.")
            } else if result.writeFailures > 0 {
                trouble = Trouble(text: "This page could not be saved: \(result.writeFailures) of its files could not be written. Scan it again.")
            } else if result.stillCount == 0 {
                trouble = Trouble(text: "The camera gave no photo, so this page was not saved. Scan it again.")
            } else {
                trouble = Trouble(text: "The depth sensor gave nothing, so this page was not saved. Scan it again.")
            }
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            earlyChoice = nil
            clearEnding()
            // What there is of it is still test data.
            if result.error == nil { deliver(captureFolder: result.folderURL) }
            return
        }
        if result.outOfSpace {
            trouble = Trouble(text: "The phone is almost out of space: part of this scan could not be saved. Free some space before the next page.",
                              offerFreeUp: true)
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
    /// Scan mode adds it as a page (Retake does not). `generation` names the frozen screen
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
            flatten(captureFolder: folder, copyAfter: true) { [weak self] _ in
                guard let self else { return }
                // The result is never put up by itself: it is opened from the
                // Captures list, never over the camera.
                self.clearEnding(ifGeneration: generation)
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
        frozenView = viewOrientation
        // An outline put into the view before the screen turned is not kept.
        frozenOutline = scan.view == viewOrientation ? scan.outline : nil
        scanEnding = ending
    }

    /// The scan screen's size changed: the screen may have turned. Main thread.
    /// Read again a moment later, as the window scene can tell the new way
    /// up only once the turn is under way. A scan in progress and the camera
    /// session go on as they were; only what is drawn over the view follows.
    func noteViewOrientation(landscape: Bool) {
        setViewOrientation(ViewOrientation.onScreen(landscape: landscape))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.viewOrientation.isLandscape == landscape else { return }
            self.setViewOrientation(ViewOrientation.onScreen(landscape: landscape))
        }
    }

    private func setViewOrientation(_ turn: ViewOrientation) {
        ViewOrientation.current = turn
        if viewOrientation != turn { viewOrientation = turn }
    }

    // MARK: Guided sweep

    /// "Scan again" named a page (or the rescan was cancelled). Whether its rescan
    /// asks for the sweep is worked out from its record, off the main thread.
    private func rescanChanged(_ target: PageTarget?) {
        rescanSweep = nil
        guard let target, let page = documents.page(target) else { return }
        let folder = DocumentStore.captureFolder(page.capture)
        DispatchQueue.global(qos: .userInitiated).async {
            let verdict = CaptureLibrary.sheetVerdict(in: folder)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.documents.rescanTarget == target,
                      let page = self.documents.page(target) else { return }
                self.rescanSweep = (target, SweepGuide.rescanWantsSweep(page: page, sheetVerdict: verdict))
            }
        }
    }

    /// Scan mode: the next scan is a rescan whose page asks for the sweep.
    private func rescanWantsSweep() -> Bool {
        guard scanMode == .auto, let target = documents.rescanTarget,
              let page = documents.page(target) else { return false }
        if let known = rescanSweep, known.target == target { return known.wanted }
        // Not worked out yet (the scan began at once): read it now.
        let verdict = CaptureLibrary.sheetVerdict(in: DocumentStore.captureFolder(page.capture))
        let wanted = SweepGuide.rescanWantsSweep(page: page, sheetVerdict: verdict)
        rescanSweep = (target, wanted)
        return wanted
    }

    // MARK: Flatten

    /// The flattener has this capture in hand, or in its queue.
    func isBeingMade(_ capture: String) -> Bool { flattenNames.contains(capture) }

    var isFlattening: Bool { flatteningName != nil }

    /// Flattens a capture in the background and saves the results into its
    /// folder. `completion` runs on the main queue with whether it worked.
    func flatten(captureFolder: URL, copyAfter: Bool, completion: ((Bool) -> Void)? = nil) {
        let name = captureFolder.lastPathComponent
        // Its frames were removed to save space: it cannot be made again.
        if Storage.isTrimmed(captureFolder) {
            inTheMaking.remove(name)
            let made = FileManager.default.fileExists(atPath: captureFolder.appendingPathComponent("flattened.jpg").path)
            flattenStatus = "\(name): its scan data was removed to save space"
            flattenStatusIsError = true
            if !made { documents.pageFlattened(capture: name, verdict: nil, succeeded: false) }
            trouble = Trouble(text: "This page's scan data was removed to save space, so the page cannot be made again. The page as it is stays.")
            completion?(false)
            return
        }
        flattenPending += 1
        flattenNames.append(name)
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
            if let at = self.flattenNames.firstIndex(of: name) { self.flattenNames.remove(at: at) }
            // The next in line names itself when it starts.
            self.flatteningName = nil
            var succeeded = false
            var verdict: String?
            var mark: String?
            var markReason: String?
            switch result {
            case .success(let report):
                succeeded = true
                verdict = report.verdict
                mark = report.mark
                markReason = report.markReason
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
            #if DEBUG && targetEnvironment(simulator)
            SimCaptureFeed.noteFlatten((self.flattenStatus ?? "") + ((markReason ?? "").isEmpty ? "" : " (\(mark ?? ""): \(markReason ?? ""))"))
            #endif
            // If the capture is a page of a document, the page learns of it.
            self.documents.pageFlattened(capture: name, verdict: verdict, succeeded: succeeded,
                                         mark: mark, markReason: markReason)
            // A capture that is no page of a document is a Manual-mode one:
            // it gets the page rule's mark, shown by the Captures button.
            if !self.documents.documents.contains(where: { $0.pages.contains { $0.capture == name } }) {
                var page = DocumentPage(id: name, capture: name)
                page.state = succeeded ? .done : .failed
                page.verdict = verdict
                page.mark = mark
                page.markReason = markReason
                let level = page.flag.level
                if level == .none { self.manualMarks[name] = nil } else { self.manualMarks[name] = level }
            }
            self.flattenGeneration += 1
            if copyAfter {
                self.deliver(captureFolder: captureFolder)
            }
            completion?(succeeded)
            // The flattener is idle: anything it held back (and a page made
            // again, whose results are newer than what S3 has) can go now.
            // Not after a failure: that waits for Retry, or the next launch.
            if self.flattenPending == 0, !self.uploadsFailed { self.uploadPending() }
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
        // The person asked for this copy: they must hear that it failed.
        trouble = Trouble(text: text)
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
        // Its page is settled now: made, failed, or never to be made.
        inTheMaking.remove(captureFolder.lastPathComponent)
        let destination = copyFolderURL
        let s3 = s3UploadConfig
        if s3 == nil, let note = sharingOffNote {
            uploadStatus = note
            uploadStatusIsError = false
            uploadStatusIsQuiet = true
        }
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
            uploadStatusIsQuiet = false
            uploading.insert(name)
            beginUploadBackground(name)
        }
        CaptureExporter.deliverZip(of: captureFolder, copyTo: destination, uploadTo: s3,
                                   copied: { [weak self] result in
            self?.copyFinished(result, folderName: folderName)
        }, uploadRetrying: { [weak self] attempt in
            self?.uploadStatus = "Uploading \(name) to S3… (try \(attempt) of 4)"
        }, uploaded: { [weak self] result in
            self?.uploadFinished(result, captureFolder: captureFolder, queued: false)
        })
    }

    private func uploadFinished(_ result: Result<CaptureExportOutcome, Error>, captureFolder: URL, queued: Bool) {
        let name = captureFolder.lastPathComponent
        uploading.remove(name)
        endUploadBackground(name)
        switch result {
        case .success(let outcome):
            let megabytes = Double(outcome.byteCount) / 1_048_576
            uploadStatus = String(format: "Uploaded to S3 (%.1f MB)", megabytes)
            uploadStatusIsError = false
            failedUploads.remove(name)
            if failedUploads.isEmpty { uploadFailureReason = nil }
            if queued { batchDone += 1 }
            sharedThisSession += 1
            CaptureLibrary.markUploaded(captureFolder, fingerprint: outcome.fingerprint)
            if deleteAfterUpload {
                // The newest stays, so its flattened page can still be opened.
                CaptureLibrary.deleteUploaded(keeping: captures.first?.url ?? captureFolder)
            }
            refreshCaptures()
            if autoFreeUp {
                freeUp(uploadedOnly: true, wholeCaptures: false)
            } else {
                refreshStorage()
            }
            if queued, waitingUploads.isEmpty {
                if batchTotal > 1 {
                    uploadStatus = "Shared \(batchTotal) scans"
                    uploadStatusIsError = false
                }
                batchTotal = 0
                batchDone = 0
            }
            sendNextWaiting()
        case .failure where !FileManager.default.fileExists(atPath: captureFolder.path):
            // Deleted while it was being sent: nothing is left to try again.
            uploadStatus = nil
            if queued { batchTotal = max(0, batchTotal - 1) }
            sendNextWaiting()
        case .failure(let error):
            uploadStatus = "Not shared yet: \(error.localizedDescription). Will try again."
            uploadStatusIsError = true
            failedUploads.insert(name)
            uploadFailureReason = error.localizedDescription
            // The rest stay unsent; "Retry upload" (or the next launch) picks them up.
            waitingUploads.removeAll()
            batchTotal = 0
            batchDone = 0
        }
    }

    // MARK: Uploads that outlive a short trip out of the app

    /// iOS lets an app that has just left the screen run for a short while
    /// (about half a minute) if it asks. A plain URLSession is kept: it is the
    /// uploader already tested, and a background session would need the zip to
    /// stay on disk for the system to send, and the 4 tries, the status and the
    /// uploaded mark to survive the app being relaunched by the system.
    private func beginUploadBackground(_ name: String) {
        guard backgroundTasks[name] == nil else { return }
        let id = UIApplication.shared.beginBackgroundTask(withName: "S3 upload") { [weak self] in
            self?.uploadRanOutOfTime(name)
        }
        backgroundTasks[name] = id
    }

    private func endUploadBackground(_ name: String) {
        guard let id = backgroundTasks.removeValue(forKey: name), id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
    }

    /// The time iOS gave ran out before the upload ended. It is marked as not
    /// done; the next time the app is active it is sent again.
    /// (Not private: iOS alone runs out of time, so the unit tests call it.)
    func uploadRanOutOfTime(_ name: String) {
        failedUploads.insert(name)
        uploadFailureReason = "the app was paused before it finished"
        uploadStatus = "Not shared yet: \(uploadFailureReason ?? ""). Will try again."
        uploadStatusIsError = true
        endUploadBackground(name)
    }

    /// Sends every saved capture that S3 does not have yet, one after the other:
    /// the ones whose upload failed, any made while sharing was off, and any whose
    /// results are newer than what was sent. Called at launch, when the app comes
    /// back, when sharing is switched on, when the flattener goes idle, and by
    /// "Retry upload". A capture already being sent is not sent twice, and one
    /// whose page is waiting or being made is not sent at all (UploadQueue): it
    /// goes once made, with its page. The copy to the chosen folder is not repeated.
    func uploadPending() {
        guard s3UploadConfig != nil, !isCapturing else { return }
        refreshCaptures()
        let waiting = Set(waitingUploads.map { $0.lastPathComponent })
        let held = unsettledCaptures()
        let items = captures.map { info in
            UploadQueue.Item(name: info.name, complete: info.complete,
                             stage: held.contains(info.name) ? .waiting : (info.made ? .made : .unmade),
                             sent: info.sent, now: info.fingerprint, trimmed: info.trimmed)
        }
        let names = UploadQueue.toSend(items, busy: uploading.union(waiting))
        let byName = Dictionary(captures.map { ($0.name, $0.url) }, uniquingKeysWith: { first, _ in first })
        for name in names {
            if let url = byName[name] { waitingUploads.append(url) }
        }
        if uploading.isEmpty { batchDone = 0; batchTotal = 0 }
        batchTotal += names.count
        failedUploads = []
        sendNextWaiting()
    }

    /// Captures whose page may still be made: saved and not yet delivered this
    /// session, in the flattener's queue, or a document's page still waiting
    /// (scanned before the app last closed, and not flattened yet).
    private func unsettledCaptures() -> Set<String> {
        var names = inTheMaking.union(flattenNames)
        for document in documents.documents {
            for page in document.pages where page.state == .waiting {
                names.insert(page.capture)
            }
        }
        return names
    }

    /// Starts the next waiting upload, if none is running.
    private func sendNextWaiting() {
        guard uploading.isEmpty, !waitingUploads.isEmpty, let s3 = s3UploadConfig else { return }
        let folder = waitingUploads.removeFirst()
        let name = folder.lastPathComponent
        uploading.insert(name)
        beginUploadBackground(name)
        let label = batchTotal > 1 ? "Sharing \(batchDone + 1) of \(batchTotal)…" : "Uploading \(name) to S3…"
        uploadStatus = label
        uploadStatusIsError = false
        uploadStatusIsQuiet = false
        CaptureExporter.deliverZip(of: folder, copyTo: nil, uploadTo: s3,
                                   copied: { _ in },
                                   uploadRetrying: { [weak self] attempt in
            self?.uploadStatus = "\(label) (try \(attempt) of 4)"
        }, uploaded: { [weak self] result in
            self?.uploadFinished(result, captureFolder: folder, queued: true)
        })
    }

    // MARK: Upload to S3

    /// True when settings were typed in on this phone. They take the place of the ones
    /// built into the app.
    var s3HasOwnSettings: Bool {
        !s3Settings.bucket.isEmpty && !s3Settings.accessKeyId.isEmpty && s3HasSecretKey
    }

    /// Where captures are uploaded: the settings typed in on this phone if there are
    /// any (and uploading is switched on), otherwise the ones built into the app.
    var s3UploadConfig: S3Config? {
        if s3HasOwnSettings { return s3Settings.enabled ? s3Settings.config() : nil }
        // The key built into the app is used only with the person's say-so.
        return TestSheets.sharingAllowed ? S3Settings.builtIn() : nil
    }

    /// The quiet line for a capture that was not uploaded because sharing is off,
    /// or nil when that is not the reason.
    var sharingOffNote: String? {
        SharingNote.line(hasBuiltIn: S3Settings.builtIn() != nil,
                         hasOwnSettings: s3HasOwnSettings,
                         ownEnabled: s3Settings.enabled,
                         sharingAllowed: TestSheets.sharingAllowed)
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

    // MARK: Room on the phone

    func dismissTrouble() {
        trouble = nil
    }

    /// Counts what the app holds, off the main thread.
    func refreshStorage() {
        DispatchQueue.global(qos: .utility).async {
            let usage = Storage.usage()
            DispatchQueue.main.async { [weak self] in self?.storage = usage }
        }
    }

    /// "FlatScan holds 1.2 GB · 14 GB free".
    var storageSummary: String {
        var text = "FlatScan holds \(Storage.text(storage.totalBytes))"
        if let free = storage.freeBytes { text += " · \(Storage.text(free)) free" }
        return text
    }

    /// "Flattening 3 pages…" when the flattener is behind the camera.
    var backlogText: String? {
        flattenPending >= 2 ? "Flattening \(flattenPending) pages…" : nil
    }

    /// What "Free up space" would remove, worked out off the main thread.
    func planFreeUp(completion: @escaping (Storage.Plan) -> Void) {
        let sharing = s3UploadConfig != nil
        let busy = Set(flattenNames)
        DispatchQueue.global(qos: .userInitiated).async {
            let plan = Storage.plan(sharing: sharing, uploadedOnly: false, wholeCaptures: true, except: busy)
            DispatchQueue.main.async { completion(plan) }
        }
    }

    /// Removes the raw frames and spare photos of scans that no longer need
    /// them. No page's pictures or text are touched, and each page keeps the
    /// photo it was made from. `uploadedOnly`: the careful kind that runs by
    /// itself. `wholeCaptures`: also remove uploaded test scans that are no
    /// page of a document.
    func freeUp(uploadedOnly: Bool, wholeCaptures: Bool, completion: ((Storage.Plan) -> Void)? = nil) {
        let sharing = s3UploadConfig != nil
        let busy = Set(flattenNames)
        DispatchQueue.global(qos: .utility).async {
            let done = Storage.freeUp(sharing: sharing, uploadedOnly: uploadedOnly,
                                      wholeCaptures: wholeCaptures, except: busy)
            let usage = Storage.usage()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.storage = usage
                if wholeCaptures { self.refreshCaptures() }
                // Room again: the message that asked for it has done its work.
                if self.trouble?.offerFreeUp == true, (usage.freeBytes ?? 0) >= Storage.refuseBelowBytes {
                    self.trouble = nil
                }
                completion?(done)
            }
        }
    }

    // MARK: Library

    func refreshCaptures() {
        captures = CaptureLibrary.list()
    }

    func delete(_ info: CaptureInfo) {
        CaptureLibrary.delete(info)
        // It is not to be sent any more, nor said to be waiting.
        let queued = waitingUploads.count
        waitingUploads.removeAll { $0.lastPathComponent == info.name }
        batchTotal -= queued - waitingUploads.count
        failedUploads.remove(info.name)
        refreshCaptures()
    }

    // MARK: Recorder callbacks (main thread)

    private func receive(_ newStatus: LiveStatus) {
        if holdsReadings {
            heldStatus = newStatus
            return
        }
        heldStatus = nil
        status = newStatus
    }

    private func showHeldReadings() {
        if let heldStatus { receive(heldStatus) }
        if let heldScan { receiveScan(heldScan) }
    }

    private func receiveProgress(_ count: Int) {
        guard isCapturing else { return }
        progress = count
    }

    private func receiveScan(_ snapshot: ScanSnapshot) {
        if holdsReadings {
            heldScan = snapshot
            return
        }
        heldScan = nil
        // The sweep begins: a tap in the hand, as the arrow comes up.
        if snapshot.sweep != nil, scan.sweep == nil {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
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
        if scanMode == .auto {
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
