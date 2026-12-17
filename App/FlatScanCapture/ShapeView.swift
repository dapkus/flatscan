// The Shape view of a page: the fitted paper surface as a sheet in space, to turn
// about with a finger. Blank white paper by default, so folds and curls read by
// shading alone; or with the page's flattened picture printed on it. No colour
// stands for depth, and the height is the real height.

import SwiftUI
import SceneKit
import UIKit

/// What is on the sheet.
enum ShapeSurface: String, CaseIterable, Identifiable {
    case blank
    case printed

    var id: String { rawValue }
    var title: String { self == .blank ? "Blank" : "Printed" }
}

/// The Shape tab: the sheet, and the switch under it.
struct ShapePane: View {
    let shape: ShapeGeometry
    /// The page's flattened picture, to print on the sheet.
    let picture: UIImage?
    @State private var surface: ShapeSurface = .blank

    var body: some View {
        VStack(spacing: 8) {
            ShapeSceneView(shape: shape, texture: surface == .printed ? picture : nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Picker("Sheet", selection: $surface) {
                ForEach(ShapeSurface.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .choicePickerStyle()
            .accessibilityIdentifier("shapeSurface")
            .accessibilityLabel("Sheet")
            .accessibilityHint("Blank shows plain white paper. Printed shows the page's picture on it.")
            .padding(.horizontal)
        }
    }
}

struct ShapeSceneView: UIViewRepresentable {
    let shape: ShapeGeometry
    /// Printed on the sheet; nil for plain white paper.
    let texture: UIImage?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        let c = context.coordinator
        view.scene = c.scene
        view.pointOfView = c.cameraNode
        view.backgroundColor = .systemGray4
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.target = SCNVector3Zero
        view.defaultCameraController.inertiaEnabled = !UIAccessibility.isReduceMotionEnabled

        view.isAccessibilityElement = true
        view.accessibilityLabel = "3D shape of the page"
        view.accessibilityIdentifier = "shapeView"
        view.accessibilityTraits = .image
        view.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "Reset the view", target: c, selector: #selector(Coordinator.resetFromAccessibility))
        ]

        let reset = UITapGestureRecognizer(target: c, action: #selector(Coordinator.reset))
        reset.numberOfTapsRequired = 2
        view.addGestureRecognizer(reset)
        c.view = view
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        view.defaultCameraController.inertiaEnabled = !UIAccessibility.isReduceMotionEnabled
        c.show(shape)
        c.printPicture(texture)
        view.accessibilityValue = Self.spoken(shape)
    }

    /// The sheet in words, for VoiceOver, which cannot drag.
    static func spoken(_ shape: ShapeGeometry) -> String {
        let size = String(format: "%.0f by %.0f millimeters", shape.widthMM, shape.depthMM)
        if shape.reliefMM < 2 {
            return "\(size), almost flat."
        }
        return size + String(format: ", standing %.0f millimeters off flat at the most.", shape.reliefMM)
    }

    final class Coordinator: NSObject {
        let scene = SCNScene()
        let cameraNode = SCNNode()
        weak var view: SCNView?
        private let sheetNode = SCNNode()
        private let material = SCNMaterial()
        private var shown: ShapeGeometry?
        private var home = SCNMatrix4Identity
        private var printedImage: UIImage?

        /// Degrees the camera looks down from the sheet's plane at the start.
        private let startElevation = 35.0

        override init() {
            super.init()
            // Matte white paper; both faces drawn (the back has only the ambient light).
            material.lightingModel = .lambert
            material.diffuse.contents = UIColor(white: 0.97, alpha: 1)
            material.isDoubleSided = true
            material.diffuse.wrapS = .clamp
            material.diffuse.wrapT = .clamp
            material.diffuse.minificationFilter = .linear
            material.diffuse.magnificationFilter = .linear
            material.diffuse.mipFilter = .linear

            let camera = SCNCamera()
            camera.fieldOfView = 40
            camera.zNear = 0.01
            camera.zFar = 20
            cameraNode.camera = camera
            scene.rootNode.addChildNode(cameraNode)
            scene.rootNode.addChildNode(sheetNode)

            // One key light from the left, low (about 30 degrees over the sheet) so a
            // bow or fold shades across the page, and a low ambient fill. Higher, as
            // first set, the paper came out evenly white and a 12 mm bow barely showed.
            let key = SCNNode()
            key.light = SCNLight()
            key.light?.type = .directional
            key.light?.intensity = 1300
            key.light?.color = UIColor.white
            key.position = SCNVector3(-1.0, 0.6, 0.3)
            key.look(at: SCNVector3Zero)
            scene.rootNode.addChildNode(key)
            let fill = SCNNode()
            fill.light = SCNLight()
            fill.light?.type = .ambient
            fill.light?.intensity = 200
            fill.light?.color = UIColor.white
            scene.rootNode.addChildNode(fill)
        }

        /// Builds the sheet from its triangles, once per shape.
        func show(_ shape: ShapeGeometry) {
            guard shape != shown else { return }
            shown = shape
            let count = shape.cornerCount
            guard count >= 3 else { return }
            let positions = SCNGeometrySource(data: Self.data(shape.positions), semantic: .vertex,
                                              vectorCount: count, usesFloatComponents: true,
                                              componentsPerVector: 3, bytesPerComponent: 4,
                                              dataOffset: 0, dataStride: 12)
            let normals = SCNGeometrySource(data: Self.data(shape.normals), semantic: .normal,
                                            vectorCount: count, usesFloatComponents: true,
                                            componentsPerVector: 3, bytesPerComponent: 4,
                                            dataOffset: 0, dataStride: 12)
            // SceneKit's texture coordinates, like the shape's, start at the picture's
            // top left with v growing down (seen in the simulator): no flip.
            let uvs = SCNGeometrySource(data: Self.data(shape.uvs), semantic: .texcoord,
                                        vectorCount: count, usesFloatComponents: true,
                                        componentsPerVector: 2, bytesPerComponent: 4,
                                        dataOffset: 0, dataStride: 8)
            let indices = (0..<count).map { UInt32($0) }
            let element = SCNGeometryElement(data: Self.data(indices), primitiveType: .triangles,
                                             primitiveCount: count / 3, bytesPerIndex: 4)
            let geometry = SCNGeometry(sources: [positions, normals, uvs], elements: [element])
            geometry.materials = [material]
            sheetNode.geometry = geometry
            frame(shape)
        }

        /// Puts the camera where the whole sheet fits, looking down at it from the
        /// bottom of the page at the starting elevation.
        private func frame(_ shape: ShapeGeometry) {
            let longest = max(shape.widthMM, shape.depthMM, 1) / 1000
            let fov = Double(cameraNode.camera?.fieldOfView ?? 40) * Double.pi / 180
            let distance = longest / (2 * tan(fov / 2)) * 1.25
            let e = startElevation * Double.pi / 180
            cameraNode.position = SCNVector3(0, Float(distance * sin(e)), Float(distance * cos(e)))
            cameraNode.eulerAngles = SCNVector3(Float(-e), 0, 0)
            home = cameraNode.transform
            view?.pointOfView = cameraNode
        }

        /// The picture on the sheet, or plain paper when nil.
        func printPicture(_ picture: UIImage?) {
            guard picture !== printedImage else { return }
            printedImage = picture
            material.diffuse.contents = picture.map(Self.small) ?? UIColor(white: 0.97, alpha: 1)
        }

        @objc func reset() {
            guard let view else { return }
            let duration = UIAccessibility.isReduceMotionEnabled ? 0 : 0.3
            view.pointOfView = cameraNode
            SCNTransaction.begin()
            SCNTransaction.animationDuration = duration
            cameraNode.transform = home
            SCNTransaction.commit()
            view.defaultCameraController.target = SCNVector3Zero
        }

        @objc func resetFromAccessibility() -> Bool {
            reset()
            return true
        }

        private static func data(_ floats: [Float]) -> Data {
            floats.withUnsafeBufferPointer { Data(buffer: $0) }
        }

        private static func data(_ ints: [UInt32]) -> Data {
            ints.withUnsafeBufferPointer { Data(buffer: $0) }
        }

        /// The picture drawn afresh as a plain 8-bit RGB bitmap, upright, no larger than
        /// 2048 pixels a side, which any phone's GPU takes. Always drawn: a JPEG as
        /// loaded can be in a pixel format Metal refuses (SceneKit then stops the app),
        /// and SceneKit ignores a UIImage's orientation.
        private static func small(_ image: UIImage) -> UIImage {
            let longest = max(image.size.width, image.size.height) * image.scale
            let factor = min(1, 2048 / max(longest, 1))
            let size = CGSize(width: max(1, (image.size.width * image.scale * factor).rounded()),
                              height: max(1, (image.size.height * image.scale * factor).rounded()))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            format.preferredRange = .standard
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }
}
