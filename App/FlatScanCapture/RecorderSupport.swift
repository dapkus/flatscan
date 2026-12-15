// Small shared types for the two recorders.

import Foundation
import UIKit

/// What the status line shows. Built off the main thread, delivered on it.
struct LiveStatus {
    var source: CaptureSource
    var running = false
    /// "normal", "limited (…)", "notAvailable", or "none".
    var tracking = "-"
    var depthAvailable = false
    var depthSize = "-"
    var centerDepthMeters: Float?
    /// Free text: video format, photo size and the like.
    var detail = ""
    /// Problems worth showing in red.
    var message: String?
}

/// How many high-resolution stills an ARKit burst keeps.
enum StillsMode: String, CaseIterable, Identifiable {
    case first
    case firstAndLast
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .first: return "First only"
        case .firstAndLast: return "First and last"
        case .all: return "All"
        }
    }
}

enum DeviceInfo {
    /// Hardware identifier such as "iPhone16,1".
    static var modelIdentifier: String {
        var info = utsname()
        uname(&info)
        let capacity = MemoryLayout.size(ofValue: info.machine)
        return withUnsafePointer(to: &info.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { String(cString: $0) }
        }
    }

    static var systemVersion: String {
        UIDevice.current.systemVersion
    }
}
