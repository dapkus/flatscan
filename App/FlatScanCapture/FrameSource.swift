// What the recorder reads from the camera, whoever supplies it: the live
// ARKit session on a phone, or, in a debug build in the simulator, the
// simulated-capture player (SimCapturePlayer.swift). The recorder's page
// finding, scan rules, capture writing and preview read only these values, so
// a simulated session goes through the same code as a phone's from the moment
// a frame arrives.
//
// A SourceFrame is made and used within one delegate call; it holds the
// frame's buffers, never the ARFrame beyond that call.

import ARKit
import CoreVideo
import Foundation
import UIKit
import simd

/// One camera frame: the picture, depth, the camera, and the light.
struct SourceFrame {
    var timestamp: TimeInterval
    /// The camera's picture as the sensor delivers it (two-plane YCbCr).
    var capturedImage: CVPixelBuffer
    /// Depth (DepthFloat32) and its confidence (OneComponent8), when the frame has depth.
    var depthMap: CVPixelBuffer?
    var confidenceMap: CVPixelBuffer?
    var intrinsics: simd_float3x3
    var imageResolution: CGSize
    /// ARKit's camera transform: +x right, +y up, +z toward the viewer.
    var transform: simd_float4x4
    var tracking: TrackingNames
    var exposureDuration: TimeInterval
    /// ARKit's light estimate, if there is one.
    var ambientIntensity: Double?
    var ambientColorTemperature: Double?
    /// The picture's point (0…1 each way from its top-left, as the sensor
    /// delivers it) to the camera view's (0…1 each way from its top-left),
    /// with the screen standing as given: the view is the picture turned that
    /// way up, at the picture's own shape (3:4 upright, 4:3 sideways), so
    /// nothing is cropped. Worked out only when asked.
    var toView: (ViewOrientation) -> CGAffineTransform
}

/// Which way up the screen stands, and so the camera view on it: the app's
/// interface orientation. iPhone only, never upside down.
///
/// The recorder reads it on its own queue for every frame, to put the page's
/// outline and the sweep's arrow into the view as the screen now stands. The
/// scan screen sets it on the main thread whenever its size changes
/// (AppModel.noteViewOrientation). Nothing recorded in a capture's geometry
/// depends on it: depth, photos and poses stay in the sensor's own frame.
enum ViewOrientation: String, Equatable {
    case portrait
    case landscapeLeft
    case landscapeRight

    init(_ orientation: UIInterfaceOrientation) {
        switch orientation {
        case .landscapeLeft: self = .landscapeLeft
        case .landscapeRight: self = .landscapeRight
        default: self = .portrait
        }
    }

    var interfaceOrientation: UIInterfaceOrientation {
        switch self {
        case .portrait: return .portrait
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        }
    }

    var isLandscape: Bool { self != .portrait }

    /// The camera view's shape: the picture's own, turned this way up.
    var viewport: CGSize {
        isLandscape ? CGSize(width: 4, height: 3) : CGSize(width: 3, height: 4)
    }

    /// The camera view's width over its height.
    var aspect: CGFloat { isLandscape ? 4.0 / 3.0 : 3.0 / 4.0 }

    /// ARKit's displayTransform for a view of exactly the picture's shape,
    /// written out, for the simulated session. The sensor's picture is the
    /// right way up for landscape right (home side on the right); portrait is
    /// it turned a quarter turn clockwise, landscape left a half turn.
    var pictureToView: CGAffineTransform {
        switch self {
        case .portrait:
            // (x, y) → (1 − y, x)
            return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1, ty: 0)
        case .landscapeRight:
            return .identity
        case .landscapeLeft:
            // (x, y) → (1 − x, 1 − y)
            return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 1, ty: 1)
        }
    }

    // MARK: The screen as it stands now

    private static let lock = NSLock()
    private static var stored = ViewOrientation.portrait

    /// As the scan screen last set it. Any thread.
    static var current: ViewOrientation {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            stored = newValue
            lock.unlock()
        }
    }

    /// The app's window scene's orientation, read on the main thread. While
    /// the screen turns the scene can still say the old way; `landscape` (the
    /// screen's shape now) wins, with the phone's own orientation to tell
    /// left from right.
    static func onScreen(landscape: Bool) -> ViewOrientation {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let said = ViewOrientation(scene?.effectiveGeometry.interfaceOrientation ?? .portrait)
        if said.isLandscape == landscape { return said }
        guard landscape else { return .portrait }
        // The phone turned to its left stands as the interface's landscape right.
        return UIDevice.current.orientation == .landscapeRight ? .landscapeLeft : .landscapeRight
    }
}

/// One high-resolution photo.
struct SourceStill {
    var pixelBuffer: CVPixelBuffer
    var timestamp: TimeInterval
    var intrinsics: simd_float3x3
    var imageResolution: CGSize
    var transform: simd_float4x4
    var trackingState: String
    var exposureDuration: TimeInterval
    var iso: Double?
    var exposureOffset: Double?
}

/// Tracking as the capture records it, and as Details shows it.
struct TrackingNames {
    var state: String
    var reason: String?
    var display: String

    static let normal = TrackingNames(state: "normal", reason: nil, display: "normal")
}

/// Gives photos on request. `completion` may run on any queue.
protocol StillSource: AnyObject {
    func captureStill(_ completion: @escaping (SourceStill?, Error?) -> Void)
}

// MARK: - ARKit

extension SourceFrame {
    /// The ARFrame's values, with depth from `sceneDepth`, or from
    /// `smoothedSceneDepth` when `smoothed`.
    init(_ frame: ARFrame, smoothedDepth: Bool) {
        let depthData = smoothedDepth ? frame.smoothedSceneDepth : frame.sceneDepth
        let camera = frame.camera
        self.init(timestamp: frame.timestamp,
                  capturedImage: frame.capturedImage,
                  depthMap: depthData?.depthMap,
                  confidenceMap: depthData?.confidenceMap,
                  intrinsics: camera.intrinsics,
                  imageResolution: camera.imageResolution,
                  transform: camera.transform,
                  tracking: TrackingNames(camera.trackingState),
                  exposureDuration: camera.exposureDuration,
                  ambientIntensity: frame.lightEstimate.map { Double($0.ambientIntensity) },
                  ambientColorTemperature: frame.lightEstimate.map { Double($0.ambientColorTemperature) },
                  toView: { turn in
                      // The camera view is the picture turned the way the
                      // screen stands, at its own shape, so nothing is cropped.
                      frame.displayTransform(for: turn.interfaceOrientation, viewportSize: turn.viewport)
                  })
    }
}

extension SourceStill {
    init(_ frame: ARFrame) {
        let camera = frame.camera
        self.init(pixelBuffer: frame.capturedImage,
                  timestamp: frame.timestamp,
                  intrinsics: camera.intrinsics,
                  imageResolution: camera.imageResolution,
                  transform: camera.transform,
                  trackingState: TrackingNames(camera.trackingState).state,
                  exposureDuration: camera.exposureDuration,
                  iso: SourceStill.isoSpeed(frame.exifData),
                  exposureOffset: Double(camera.exposureOffset))
    }

    /// ISO from an ARFrame's EXIF, if it carries one.
    private static func isoSpeed(_ exif: [String: Any]) -> Double? {
        if let list = exif["ISOSpeedRatings"] as? [NSNumber], let first = list.first {
            return first.doubleValue
        }
        return (exif["ISOSpeedRatings"] as? NSNumber)?.doubleValue
    }
}

extension TrackingNames {
    init(_ state: ARCamera.TrackingState) {
        switch state {
        case .normal:
            self.init(state: "normal", reason: nil, display: "normal")
        case .notAvailable:
            self.init(state: "notAvailable", reason: nil, display: "notAvailable")
        case .limited(let reason):
            let name: String
            switch reason {
            case .initializing: name = "initializing"
            case .excessiveMotion: name = "excessiveMotion"
            case .insufficientFeatures: name = "insufficientFeatures"
            case .relocalizing: name = "relocalizing"
            @unknown default: name = "unknown"
            }
            self.init(state: "limited", reason: name, display: "limited (\(name))")
        }
    }
}

/// The phone's photos: ARKit's high-resolution frames.
final class ARKitStillSource: StillSource {
    private let session: ARSession

    init(session: ARSession) {
        self.session = session
    }

    func captureStill(_ completion: @escaping (SourceStill?, Error?) -> Void) {
        session.captureHighResolutionFrame { frame, error in
            completion(frame.map { SourceStill($0) }, error)
        }
    }
}
