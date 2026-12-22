// swift-tools-version: 5.9
import PackageDescription

// Evaluation only; nothing in the app or FlattenKit refers to it. The kit it links is the
// one being scored: tools/eval_loop.py names it in FLATTENKIT_PATH.
let kit = Context.environment["FLATTENKIT_PATH"] ?? "../../Packages/FlattenKit"

let package = Package(
    name: "app-verdict",
    platforms: [.macOS(.v13)],
    dependencies: [.package(name: "FlattenKit", path: kit)],
    targets: [
        .executableTarget(name: "app-verdict", dependencies: [.product(name: "FlattenKit", package: "FlattenKit")]),
    ]
)
