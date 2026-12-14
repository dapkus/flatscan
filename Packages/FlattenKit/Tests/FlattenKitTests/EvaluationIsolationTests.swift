import XCTest

/// The printed target is for evaluation only. Flattening code and the app must not be
/// able to depend on it: scorers live in FlattenEval, which the app does not link.
final class EvaluationIsolationTests: XCTestCase {
    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func swiftFiles(under dir: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return e.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    private func text(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

    func testFlatteningAndAppDoNotMentionTheTarget() throws {
        let forbidden = ["FlattenEval", "TargetGeometry", "TargetScore", "scoreTarget",
                         "ArUco", "ChArUco", "Charuco"]
        let kit = packageRoot.appendingPathComponent("Sources/FlattenKit")
        var files = swiftFiles(under: kit)
        XCTAssertFalse(files.isEmpty, "found no sources under \(kit.path)")
        let app = packageRoot.appendingPathComponent("../../App").standardizedFileURL
        if FileManager.default.fileExists(atPath: app.path) {
            files += swiftFiles(under: app)
        }
        for f in files {
            let s = text(f)
            for word in forbidden where s.contains(word) {
                XCTFail("\(f.path) mentions \(word): the target is for evaluation only")
            }
        }
    }

    func testFlatteningDoesNotReadCaptureLabelOrNotes() throws {
        let kit = packageRoot.appendingPathComponent("Sources/FlattenKit")
        let files = swiftFiles(under: kit).filter { f in
            let n = f.lastPathComponent
            return ["FlattenCapture.swift", "SheetMesh.swift", "PageEdges.swift",
                    "LinePolish.swift", "Trim.swift", "Wrinkles.swift", "LineScore.swift"].contains(n) || n.hasPrefix("FoldFit")
        }
        XCTAssertGreaterThanOrEqual(files.count, 6)
        for f in files {
            let s = text(f)
            for word in ["manifest.label", "manifest.notes"] where s.contains(word) {
                XCTFail("\(f.path) reads \(word) to decide something")
            }
        }
    }
}
