// The battery and the heat while the scan screen is up, for the `power` block of each capture
// (docs/CAPTURE_FORMAT.md). The phone is read when the screen opens, when it says that its thermal
// state or its charger changed, and as each photo is asked for; never for a video frame. The sums are
// FlattenKit's PowerSession. Numbers and the system's own state names only. Recorded only: nothing acts on it.

import FlattenKit
import Foundation
import UIKit

// CaptureFormat.swift imports Foundation only.
typealias PowerRecord = FlattenKit.PowerRecord
typealias StillFault = FlattenKit.StillFault

final class PowerWatch {
    private let lock = NSLock()
    // Guarded by `lock`.
    private var session: FlattenKit.PowerSession?
    private var photo: PowerRecord.Photo?
    // Main thread only.
    private var observers: [NSObjectProtocol] = []

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: The scan screen (main thread)

    /// The scan screen opened: a new session.
    func open() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let begun = FlattenKit.PowerSession(openedAt: Date().timeIntervalSince1970, now: Self.now,
                                            batteryLevel: Double(UIDevice.current.batteryLevel),
                                            batteryState: Self.batteryState,
                                            thermalState: Self.thermalState, appCPUSeconds: CPUClock.app())
        lock.lock()
        session = begun
        photo = nil
        lock.unlock()
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil,
                               queue: .main) { [weak self] _ in
                let state = Self.thermalState
                self?.change { $0.thermal(state) }
            },
            center.addObserver(forName: UIDevice.batteryStateDidChangeNotification, object: nil,
                               queue: .main) { [weak self] _ in
                let state = Self.batteryState
                self?.change { $0.battery(state: state) }
            },
        ]
    }

    /// The app left the foreground. The sums stay for a capture still being written.
    func close() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        UIDevice.current.isBatteryMonitoringEnabled = false
    }

    // MARK: Any thread

    func cameraStarted() {
        let now = Self.now
        change { $0.started(at: now) }
    }

    func cameraStopped() {
        let now = Self.now
        change { $0.stopped(at: now) }
    }

    func setVideo(width: Int, height: Int, fps: Int) {
        change { $0.setVideo(width: width, height: height, fps: fps) }
    }

    /// One search for the page's outline.
    func searched(cpuSeconds: Double, wallSeconds: Double) {
        change { $0.searched(cpuSeconds: cpuSeconds, wallSeconds: wallSeconds) }
    }

    /// A scan begins: the last one's photo is not its own.
    func scanBegan() {
        lock.lock()
        photo = nil
        lock.unlock()
    }

    /// A photo is asked for. The phone is read on the main thread a moment later.
    func photoAsked(torchOn: Bool?, torchLevel: Double?) {
        DispatchQueue.main.async {
            let screens = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }
            let reading = PowerRecord.Photo(batteryLevel: Double(UIDevice.current.batteryLevel),
                                            batteryState: Self.batteryState,
                                            thermalState: Self.thermalState,
                                            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                            brightness: screens.first.map { (Double($0.brightness) * 1000).rounded() / 1000 },
                                            torchOn: torchOn, torchLevel: torchLevel)
            self.lock.lock()
            self.photo = reading
            self.lock.unlock()
        }
    }

    /// The session so far; nil before the screen first opened.
    func record() -> PowerRecord? {
        let now = Self.now
        let cpu = CPUClock.app()
        lock.lock()
        defer { lock.unlock() }
        return session?.record(photo: photo, now: now, appCPUSeconds: cpu)
    }

    private func change(_ edit: (inout FlattenKit.PowerSession) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        if session != nil { edit(&session!) }
    }

    // MARK: The phone's words

    private static var thermalState: String {
        CaptureFormat.thermalStateName(ProcessInfo.processInfo.thermalState)
    }

    private static var batteryState: String {
        switch UIDevice.current.batteryState {
        case .unplugged: return "unplugged"
        case .charging: return "charging"
        case .full: return "full"
        case .unknown: return "unknown"
        @unknown default: return "unknown"
        }
    }
}

/// CPU time used so far, seconds.
enum CPUClock {
    /// By every thread of the app.
    static func app() -> Double? {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// By the thread that asks.
    static func thread() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9
    }
}
