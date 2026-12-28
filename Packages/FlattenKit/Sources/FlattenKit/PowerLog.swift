import Foundation

/// What a capture says of the battery and of heat: the `power` block of capture.json
/// (docs/CAPTURE_FORMAT.md). The app reads the phone (PowerWatch.swift) and this keeps the sums,
/// so that they can be tested off the phone. Recorded only: nothing in the flattening reads it.
public struct PowerRecord: Codable, Equatable {
    /// The phone as it stood when a photo was asked for.
    public struct Photo: Codable, Equatable {
        /// 0 to 1, in steps of 0.01. Nil where the phone does not say.
        public var batteryLevel: Double?
        /// "unplugged", "charging", "full" or "unknown".
        public var batteryState: String
        public var thermalState: String
        public var lowPowerMode: Bool
        /// The screen's, 0 to 1.
        public var brightness: Double?
        /// Nil when the phone has no torch.
        public var torchOn: Bool?
        /// 0 to 1, only when on.
        public var torchLevel: Double?

        public init(batteryLevel: Double?, batteryState: String, thermalState: String, lowPowerMode: Bool,
                    brightness: Double?, torchOn: Bool? = nil, torchLevel: Double? = nil) {
            self.batteryLevel = batteryLevel; self.batteryState = batteryState
            self.thermalState = thermalState; self.lowPowerMode = lowPowerMode
            self.brightness = brightness; self.torchOn = torchOn; self.torchLevel = torchLevel
        }
    }

    /// The scan screen from when it opened to the end of this scan.
    public struct Session: Codable, Equatable {
        /// When the screen opened, seconds since 1970. The same in every capture of one session.
        public var openedAt: Double
        public var openSeconds: Double
        /// Of those, the seconds the camera session ran.
        public var runSeconds: Double
        public var openBatteryLevel: Double?
        /// The phone was seen charging, or full on its charger, at some time in the session.
        public var charged: Bool
        /// Battery level lost a minute since the screen opened (0.01 is one percent). Nil in a session
        /// shorter than `PowerSession.minDropSeconds`, and in one with the charger in.
        public var dropPerMinute: Double?
        public var worstThermalState: String
        /// Live-outline searches run, the CPU seconds of the thread each ran on, and their wall seconds.
        public var searches: Int
        public var searchCPUSeconds: Double
        public var searchSeconds: Double
        /// CPU seconds of the whole app since the screen opened.
        public var appCPUSeconds: Double?
        /// The video ARKit runs.
        public var videoWidth: Int?
        public var videoHeight: Int?
        public var videoFPS: Int?
    }

    /// As the last photo of the scan was asked for. Nil when none was.
    public var photo: Photo?
    public var session: Session

    public init(photo: Photo?, session: Session) {
        self.photo = photo; self.session = session
    }
}

/// What the whole job of making a page cost (`flatten.json`, `job`): reading the photo, flattening,
/// saving and reading the text. `timings` beside it has the flattening's own stages.
public struct FlattenJobCost: Codable, Equatable {
    public var wallSeconds: Double
    /// CPU seconds of the whole app over that time: the camera and the live outline are in it when they ran.
    public var appCPUSeconds: Double?

    public init(wallSeconds: Double, appCPUSeconds: Double?) {
        self.wallSeconds = PowerSession.rounded(wallSeconds)
        self.appCPUSeconds = appCPUSeconds.map(PowerSession.rounded)
    }
}

/// The running sums of one scan-screen session. Times are seconds on any one clock that goes on evenly.
public struct PowerSession {
    /// The battery's level moves in steps of a hundredth, so a shorter session gives no rate.
    public static let minDropSeconds = 300.0
    /// Thermal states, coolest first.
    public static let thermalStates = ["nominal", "fair", "serious", "critical"]

    private let openedAt: Double
    private let opened: Double
    private let openBatteryLevel: Double?
    private let openAppCPU: Double?
    private var ranBefore = 0.0
    private var runningSince: Double?
    private var charged = false
    private var worst: String
    private var searches = 0
    private var searchCPU = 0.0
    private var searchWall = 0.0
    private var video: (width: Int, height: Int, fps: Int)?

    public init(openedAt: Double, now: Double, batteryLevel: Double?, batteryState: String,
                thermalState: String, appCPUSeconds: Double?) {
        self.openedAt = openedAt
        opened = now
        openBatteryLevel = Self.level(batteryLevel)
        openAppCPU = appCPUSeconds
        worst = thermalState
        battery(state: batteryState)
    }

    /// The camera session began, or went on. Again while it runs: nothing changes.
    public mutating func started(at now: Double) {
        if runningSince == nil { runningSince = now }
    }

    public mutating func stopped(at now: Double) {
        if let since = runningSince { ranBefore += max(0, now - since) }
        runningSince = nil
    }

    public mutating func thermal(_ state: String) {
        worst = Self.worse(worst, state)
    }

    public mutating func battery(state: String) {
        if state == "charging" || state == "full" { charged = true }
    }

    public mutating func searched(cpuSeconds: Double, wallSeconds: Double) {
        searches += 1
        if cpuSeconds.isFinite { searchCPU += max(0, cpuSeconds) }
        if wallSeconds.isFinite { searchWall += max(0, wallSeconds) }
    }

    public mutating func setVideo(width: Int, height: Int, fps: Int) {
        video = (width, height, fps)
    }

    /// The session so far, with the photo's own reading folded in.
    public func record(photo: PowerRecord.Photo?, now: Double, appCPUSeconds: Double?) -> PowerRecord {
        var seen = self
        var photo = photo
        if let p = photo {
            seen.thermal(p.thermalState)
            seen.battery(state: p.batteryState)
            photo?.batteryLevel = Self.level(p.batteryLevel)
        }
        let open = max(0, now - opened)
        let ran = ranBefore + (runningSince.map { max(0, now - $0) } ?? 0)
        let drop = seen.charged ? nil : Self.dropPerMinute(from: openBatteryLevel, to: photo?.batteryLevel, seconds: open)
        var cpu: Double?
        if let openAppCPU, let appCPUSeconds { cpu = Self.rounded(max(0, appCPUSeconds - openAppCPU)) }
        return PowerRecord(photo: photo, session: PowerRecord.Session(
            openedAt: Self.rounded(openedAt), openSeconds: Self.rounded(open), runSeconds: Self.rounded(ran),
            openBatteryLevel: openBatteryLevel, charged: seen.charged, dropPerMinute: drop,
            worstThermalState: seen.worst, searches: searches, searchCPUSeconds: Self.rounded(searchCPU),
            searchSeconds: Self.rounded(searchWall), appCPUSeconds: cpu,
            videoWidth: video?.width, videoHeight: video?.height, videoFPS: video?.fps))
    }

    /// Battery level lost a minute, to five places; nil without both levels or in under `minDropSeconds`.
    public static func dropPerMinute(from: Double?, to: Double?, seconds: Double) -> Double? {
        guard let from, let to, seconds.isFinite, seconds >= minDropSeconds else { return nil }
        return ((from - to) / (seconds / 60) * 1e5).rounded() / 1e5
    }

    /// The hotter of two states. A name not known (a state a later iOS adds) counts as cooler than any known.
    public static func worse(_ a: String, _ b: String) -> String {
        let rank = { (name: String) in thermalStates.firstIndex(of: name) ?? -1 }
        return rank(b) > rank(a) ? b : a
    }

    /// A battery level to the hundredth; nil for the -1 the phone gives when it does not know.
    static func level(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0, value <= 1 else { return nil }
        return (value * 100).rounded() / 100
    }

    static func rounded(_ seconds: Double) -> Double {
        seconds.isFinite ? (seconds * 1000).rounded() / 1000 : 0
    }
}
