import Foundation

// Capture guidance: the distance rules of the scan screen that can be tested here.
// The thresholds are the app's (ScanTuning in App/FlatScanCapture/ScanJudge.swift)
// and are passed in.
//
//   - `ScanDistance.tooNear`: "Move back a little" stands. Nearer than `near`, or,
//     once said, nearer than `clear`, so the cue does not flicker.
//   - `ScanDistance.mayEndGood`: a scan whose checks are done ends "good" only while
//     the near cue does not stand. Too near, LiDAR and the lens are unreliable;
//     the scan goes on, and the time limit or a manual end still ends it.
//   - `ScanDistance.asksCloserForArea`: "Move closer" for a page small in the view,
//     but not when the page already spans the view one way (a wide page, an opened
//     booklet): coming closer would only push it off the edge, and the hint then
//     fights "Move back".
//   - `ApproachWatch`: whether the phone is still coming closer. "Start by itself"
//     waits while it is, so the momentum of following "Move closer" does not carry
//     the phone inside the near limit once the scan has begun.
//   - `OppositeCueHold`: the shown hint flips from one distance cue straight to
//     the opposite one only after the new one has stood a moment, so "Move closer"
//     and "Move back a little" do not fight each other. Other changes show at once.
//
// Distances only: nothing here knows what is printed on the page.

public enum ScanDistance {
    public static func tooNear(_ meters: Float, latched: Bool, near: Float, clear: Float) -> Bool {
        meters < (latched ? clear : near)
    }

    public static func mayEndGood(checksDone: Bool, tooNear: Bool) -> Bool {
        checksDone && !tooNear
    }

    /// The page covers less than `minAreaShare` of the view, the phone is beyond
    /// `beyondMeters` (or the distance is unknown), and the page spans less than
    /// `roomShare` of the view's width or height (`extentShare`; 0 means unknown,
    /// taken as room to spare).
    public static func asksCloserForArea(areaShare: Float, extentShare: Float, meters: Float?,
                                         minAreaShare: Float, roomShare: Float,
                                         beyondMeters: Float) -> Bool {
        guard areaShare < minAreaShare, (meters ?? .infinity) > beyondMeters else { return false }
        return extentShare <= 0 || extentShare < roomShare
    }
}

/// The page's distance over the last moment, to tell a phone held still from one
/// still approaching the page.
public struct ApproachWatch: Equatable {
    /// How far back to look, seconds.
    public let windowSeconds: Double
    /// The phone is approaching when the distance fell by more than this within the
    /// window, meters.
    public let maxFallMeters: Float
    private var samples: [Sample] = []

    private struct Sample: Equatable {
        var time: TimeInterval
        var meters: Float
    }

    public init(windowSeconds: Double, maxFallMeters: Float) {
        self.windowSeconds = windowSeconds
        self.maxFallMeters = maxFallMeters
    }

    public mutating func reset() {
        samples.removeAll()
    }

    /// One reading. Nil (no distance) or a clock that went backwards starts afresh.
    public mutating func add(time: TimeInterval, meters: Float?) {
        guard let meters, meters.isFinite else {
            samples.removeAll()
            return
        }
        if let last = samples.last, time < last.time {
            samples.removeAll()
        }
        samples.append(Sample(time: time, meters: meters))
        // Keep one sample older than the window, so its start is covered.
        while samples.count > 2, time - samples[1].time >= windowSeconds {
            samples.removeFirst()
        }
    }

    /// The distance fell by more than `maxFallMeters` from the farthest reading in
    /// the window to the latest one.
    public var approaching: Bool {
        guard let last = samples.last else { return false }
        let farthest = samples
            .filter { last.time - $0.time <= windowSeconds }
            .map(\.meters).max() ?? last.meters
        return farthest - last.meters > maxFallMeters
    }
}

/// Holds the shown hint for a moment before it flips between two opposite cues.
public struct OppositeCueHold: Equatable {
    public let first: String
    public let second: String
    /// The opposite cue must stand this long before it is shown.
    public let flipSeconds: Double
    public private(set) var shown: String?
    private var pending: String?
    private var pendingSince: TimeInterval = 0
    private var lastTime: TimeInterval?

    public init(first: String, second: String, flipSeconds: Double) {
        self.first = first
        self.second = second
        self.flipSeconds = flipSeconds
    }

    public mutating func reset() {
        shown = nil
        pending = nil
        lastTime = nil
    }

    /// The cue the judge would say now; returns the cue to show.
    public mutating func update(_ cue: String?, time: TimeInterval) -> String? {
        if let last = lastTime, time < last { reset() }
        lastTime = time
        let opposite = (shown == first && cue == second) || (shown == second && cue == first)
        guard opposite else {
            shown = cue
            pending = nil
            return cue
        }
        if pending != cue {
            pending = cue
            pendingSince = time
        }
        if time - pendingSince >= flipSeconds {
            shown = cue
            pending = nil
        }
        return shown
    }
}
