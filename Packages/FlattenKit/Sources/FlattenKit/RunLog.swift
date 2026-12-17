import Foundation

/// What one run of `flattenCapture` says about itself while it works: the page-search
/// and fit log, the notes and warnings for the person, the seconds spent in each
/// stage, and the progress callback. One value, passed `inout` to whatever stage
/// writes to it, in place of six loose locals.
struct RunLog {
    /// Lines for `FlattenResult.edgeLog`: what the page search, the fit and the trim did.
    var edgeLog: [String] = []
    /// Said to the person, as `summary.notes` (things that are so) ...
    var notes: [String] = []
    /// ... and `summary.warnings` (things that make the result doubtful).
    var warnings: [String] = []
    /// The page search's pools of candidate outlines, one for each search
    /// (OutlineJudge.swift), for `FlattenResult.outlinePools`.
    var outlinePools: [OutlinePool] = []
    var timings = FlattenTimings()
    /// Called with the name of each stage as it starts.
    let progress: ((String) -> Void)?
    private var mark: Double

    init(startedAt: Double, progress: ((String) -> Void)?) {
        mark = startedAt
        self.progress = progress
    }

    static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    /// Seconds since the last lap (or the start); the next lap counts from now.
    mutating func lap() -> Double { let t = RunLog.now(); defer { mark = t }; return t - mark }

    /// Seconds since the last lap, without starting a new one.
    func sinceLap() -> Double { RunLog.now() - mark }

    func stage(_ name: String) { progress?(name) }
}
