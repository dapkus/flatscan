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
    /// The picture's point (0…1) to the upright 3:4 camera view's (0…1).
    /// Worked out only when asked.
    var toView: () -> CGAffineTransform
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
                  toView: {
                      // The camera view is upright and 3:4, the shape of the
                      // picture turned upright, so nothing is cropped.
                      frame.displayTransform(for: .portrait, viewportSize: CGSize(width: 3, height: 4))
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
