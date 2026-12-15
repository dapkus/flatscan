// Live camera previews, one per mode.

import ARKit
import AVFoundation
import SceneKit
import SwiftUI
import UIKit

/// Lets the model take a still picture of the camera view, to freeze the
/// screen at the end of a scan. Main thread only.
final class PreviewHolder {
    weak var view: ARSCNView?

    func snapshot() -> UIImage? {
        view?.snapshot()
    }
}

/// Shows the recorder's ARSession. The view only displays; the recorder owns
/// the session and is its delegate.
struct ARPreviewView: UIViewRepresentable {
    let session: ARSession
    var holder: PreviewHolder? = nil

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        holder?.view = view
        view.session = session
        view.scene = SCNScene()
        view.automaticallyUpdatesLighting = false
        view.rendersCameraGrain = false
        view.rendersMotionBlur = false
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}

final class CapturePreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer? {
        layer as? AVCaptureVideoPreviewLayer
    }
}

struct AVPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CapturePreviewUIView {
        let view = CapturePreviewUIView(frame: .zero)
        view.backgroundColor = .black
        view.previewLayer?.session = session
        view.previewLayer?.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: CapturePreviewUIView, context: Context) {}
}
