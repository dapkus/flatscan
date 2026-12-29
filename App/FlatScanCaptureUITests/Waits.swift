// What the UI tests wait with: conditions, not clocks.

import XCTest

/// What the app has said of its simulated session (SimSignal in
/// SimCapturePlayer.swift), heard without asking the app anything. Made before
/// the app is launched; used on the main thread.
final class SimSignals {
    private static let prefix = "com.dapkus.flatscan.sim."
    /// Heard so far, each once, in order.
    private(set) var names: [String] = []
    /// How many times each was heard.
    private(set) var counts: [String: Int] = [:]

    /// `wanted`: names without the prefix, as "pages.2".
    init(_ wanted: [String]) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        for name in wanted {
            CFNotificationCenterAddObserver(center, Unmanaged.passUnretained(self).toOpaque(), { _, observer, name, _, _ in
                guard let observer, let name else { return }
                let signals = Unmanaged<SimSignals>.fromOpaque(observer).takeUnretainedValue()
                let said = String((name.rawValue as String).dropFirst(SimSignals.prefix.count))
                if !signals.names.contains(said) { signals.names.append(said) }
                signals.counts[said, default: 0] += 1
            }, (Self.prefix + name) as CFString, nil, .deliverImmediately)
        }
    }

    deinit {
        CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                                Unmanaged.passUnretained(self).toOpaque())
    }

    func heard(_ name: String) -> Bool { names.contains(name) }

    /// Returns as soon as `name` is heard, or at `end`.
    func wait(for name: String, until end: Date) {
        while !heard(name), Date() < end { wait(0.1) }
    }

    /// Lets signals in for this long: they come by the main run loop.
    func wait(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if !RunLoop.current.run(mode: .default, before: end) { Thread.sleep(forTimeInterval: 0.05) }
        }
    }
}

extension XCTestCase {
    /// Taps "Save PDF…" and waits for the system's save picker, for `seconds`
    /// in all. The picker is another process's: on CI it came up twice
    /// (22 and 23 Dec) as a sheet whose controls never showed to the test. So
    /// at half time a sheet that is there is swiped away, and "Save PDF…" is
    /// tapped once more. The picker must still show its controls.
    func openSavePicker(_ app: XCUIApplication, savePDF: XCUIElement, seconds: TimeInterval,
                        isOpen: () -> Bool) -> Bool {
        for attempt in 1...2 {
            if savePDF.exists, savePDF.isHittable { savePDF.tap() }
            let end = Date().addingTimeInterval(seconds / 2)
            while Date() < end {
                if isOpen() { return true }
                Thread.sleep(forTimeInterval: 0.5)
            }
            print("Save picker: no controls after \(Int(seconds / 2)) s (attempt \(attempt))")
            guard attempt == 1 else { break }
            // Under a sheet the Document screen stands back, narrower than the
            // window. Without one, the swipe would close Documents itself.
            let bar = app.navigationBars["Document"]
            if bar.exists, bar.frame.width < app.windows.firstMatch.frame.width - 8 {
                print("Save picker: a sheet is up; closing it")
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
                    .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
                Thread.sleep(forTimeInterval: 2)
            }
        }
        return isOpen()
    }
}
