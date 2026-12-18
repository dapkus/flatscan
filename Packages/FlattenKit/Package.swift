// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FlattenKit",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "FlattenKit", targets: ["FlattenKit"]),
        .executable(name: "flatscan-analyze", targets: ["flatscan-analyze"]),
    ],
    targets: [
        // The one JPEG decoder for the photo the pipeline flattens, the same C on every
        // platform (stb_image; see Sources/StbJPEG/README.md).
        .target(name: "StbJPEG"),
        // The one maths library for sin, cos, exp, log, pow and the rest, the same C on
        // every platform (musl's; see Sources/PortableMaths/README.md). Swift calls it
        // through `Maths` (Maths.swift).
        .target(name: "PortableMaths"),
        .target(name: "FlattenKit", dependencies: ["StbJPEG", "PortableMaths"]),
        // Evaluation only: the printed-target scorers. Deliberately not in the FlattenKit
        // library product, so the app cannot link it.
        .target(name: "FlattenEval", dependencies: ["FlattenKit"]),
        .executableTarget(name: "flatscan-analyze", dependencies: ["FlattenKit", "FlattenEval"]),
        .testTarget(name: "FlattenKitTests", dependencies: ["FlattenKit", "FlattenEval"],
                    resources: [.copy("Resources")]),
    ]
)
