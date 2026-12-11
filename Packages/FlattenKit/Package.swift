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
        .target(name: "FlattenKit"),
        .executableTarget(name: "flatscan-analyze", dependencies: ["FlattenKit"]),
        .testTarget(name: "FlattenKitTests", dependencies: ["FlattenKit"]),
    ]
)
