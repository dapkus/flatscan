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

    /// The app carries the test sheets as a PDF for testers to print. The screen that
    /// shows them may set a capture's label and notes, and nothing else. Capture and
    /// flattening code must not refer to it: a test sheet is scanned like any page.
    func testCaptureAndFlatteningDoNotReferToTheTestSheets() throws {
        var files = swiftFiles(under: packageRoot.appendingPathComponent("Sources/FlattenKit"))
        let app = packageRoot.appendingPathComponent("../../App/FlatScanCapture").standardizedFileURL
        let pipeline = ["Flattener.swift", "TextReader.swift", "ScanJudge.swift",
                        "ARKitRecorder.swift", "PageFinder.swift",
                        "CaptureFormat.swift", "PixelBufferTools.swift", "Geometry.swift",
                        "SweepGuide.swift", "SheetWatch.swift", "RecorderSupport.swift",
                        "PageLooks.swift", "PageTurn.swift", "PageTurnGeometry.swift",
                        "LineRecovery.swift", "TextStructure.swift", "FlattenQueue.swift",
                        "UserOutlineStore.swift", "ShownPicture.swift"]
        if FileManager.default.fileExists(atPath: app.path) {
            files += swiftFiles(under: app).filter { pipeline.contains($0.lastPathComponent) }
            // The sheets' own code may not hold their layout: only the PDF knows it.
            let own = swiftFiles(under: app.appendingPathComponent("TestSheets"))
            for f in own {
                let s = text(f)
                for word in ["corners", "marker", "squareSize", "pitch", "layout-"] where s.contains(word) {
                    XCTFail("\(f.path) mentions \(word): the app must not carry the sheets' layout")
                }
            }
        }
        for f in files {
            let s = text(f)
            for word in ["TestSheet", "testSheets."] where s.contains(word) {
                XCTFail("\(f.path) mentions \(word): capture and flattening must not know the test sheets")
            }
        }
    }
}
