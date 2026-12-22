// The outline a person drew for a page, on disk: `outline_user.json` beside the
// capture's other files and an entry in its capture.json (docs/CAPTURE_FORMAT.md).
// While the file is there every flattening of the capture uses it (Flattener);
// Reset removes it. FlattenKit reads and writes the file (UserOutline.swift) and
// says which outlines can be used (GivenOutline.swift); this file is the app's
// side, and keeps FlattenKit's names out of the views.

import CoreGraphics
import Foundation
import UIKit
import FlattenKit

/// What the Adjust edges screen starts from. Corners are in pixels of the photo
/// as stored, never turned.
struct EdgesToAdjust: Identifiable {
    let id = UUID()
    /// The photo, scaled for the screen and standing as the page does.
    var picture: UIImage
    var photoFile: String
    var width: Int
    var height: Int
    /// Quarter turns clockwise from the stored photo to `picture`.
    var turns: Int
    /// The outline in use now.
    var corners: [CGPoint]
    /// The outline found without help, or a rectangle set in from the rim.
    var automatic: [CGPoint]
    /// `automatic` was found, not made up.
    var automaticFound: Bool
    /// The outline in use is one the person drew before.
    var drawnBefore: Bool

    /// A point of the stored photo, as a share of the turned picture's width
    /// and height.
    func share(of point: CGPoint) -> CGPoint {
        let x = point.x / CGFloat(width)
        let y = point.y / CGFloat(height)
        switch PageTurnGeometry.quarter(turns) {
        case 1: return CGPoint(x: 1 - y, y: x)
        case 2: return CGPoint(x: 1 - x, y: 1 - y)
        case 3: return CGPoint(x: y, y: 1 - x)
        default: return CGPoint(x: x, y: y)
        }
    }

    /// The point of the stored photo at a share of the turned picture.
    func point(at share: CGPoint) -> CGPoint {
        var x = share.x
        var y = share.y
        switch PageTurnGeometry.quarter(turns) {
        case 1: (x, y) = (share.y, 1 - share.x)
        case 2: (x, y) = (1 - share.x, 1 - share.y)
        case 3: (x, y) = (1 - share.y, share.x)
        default: break
        }
        return CGPoint(x: x * CGFloat(width), y: y * CGFloat(height))
    }

    /// The same corners in the same order round the page, starting at the one
    /// nearest the picture's top left (the page may have been turned since).
    func fromTopLeft(_ corners: [CGPoint]) -> [CGPoint] {
        let far = corners.map { corner -> CGFloat in
            let at = share(of: corner)
            return at.x + at.y
        }
        guard let least = far.min(), let first = far.firstIndex(of: least) else { return corners }
        return Array(corners[first...] + corners[..<first])
    }

    /// What is wrong with these corners, in plain words; nil when they can be used.
    func problem(with corners: [CGPoint]) -> String? {
        let points = corners.map { FlattenKit.Vec2(Double($0.x), Double($0.y)) }
        return FlattenKit.GivenOutline.problem(corners: points, photoWidth: width, photoHeight: height)?.sentence
    }
}

enum UserOutlineStore {
    private static let queue = DispatchQueue(label: "flatscan.useroutline", qos: .userInitiated)

    /// The capture still has what a page is made from: its frames and photos.
    static func canAdjust(_ captureFolder: URL) -> Bool {
        let manifest = captureFolder.appendingPathComponent(CaptureFormat.manifestFileName)
        return FileManager.default.fileExists(atPath: manifest.path) && !Storage.isTrimmed(captureFolder)
    }

    /// Gathers what the screen needs. `completion` runs on the main queue, with
    /// nil when the photo cannot be read.
    static func load(captureFolder: URL, completion: @escaping (EdgesToAdjust?) -> Void) {
        queue.async {
            let edges = loadNow(captureFolder)
            DispatchQueue.main.async { completion(edges) }
        }
    }

    private static func loadNow(_ captureFolder: URL) -> EdgesToAdjust? {
        let facts = Flattener.savedFacts(in: captureFolder)
        let drawn = FlattenKit.UserOutline.load(from: captureFolder)
        let named = drawn?.photo ?? facts?.stillFile ?? Flattener.chosenPhoto(in: captureFolder)
        guard let file = Flattener.photoFile(in: captureFolder, named: named),
              let size = Flattener.pixelSize(of: file) else { return nil }
        let turns = facts?.turns ?? 1
        guard let picture = Flattener.photoForDisplay(file, turns: turns) else { return nil }

        // The outline found without help: what the drawn one replaced, or the
        // last flattening's own.
        var found: [CGPoint]?
        if let drawn {
            found = points(drawn.replaced)
        } else if facts?.stillFile == file.lastPathComponent {
            found = points(facts?.pageCorners)
        }
        let w = CGFloat(size.width), h = CGFloat(size.height)
        found = found.map { $0.map { CGPoint(x: min(max($0.x, 0), w), y: min(max($0.y, 0), h)) } }
        let inset = FlattenKit.GivenOutline.inset(photoWidth: size.width, photoHeight: size.height)
            .map { CGPoint(x: $0.x, y: $0.y) }
        let automatic = found ?? inset
        let before = drawn?.outline(width: size.width, height: size.height)?.map { CGPoint(x: $0.x, y: $0.y) }
        var edges = EdgesToAdjust(picture: picture, photoFile: file.lastPathComponent,
                                  width: size.width, height: size.height, turns: turns,
                                  corners: before ?? automatic, automatic: automatic,
                                  automaticFound: found != nil, drawnBefore: before != nil)
        edges.corners = edges.fromTopLeft(edges.corners)
        edges.automatic = edges.fromTopLeft(edges.automatic)
        return edges
    }

    private static func points(_ corners: [[Double]]?) -> [CGPoint]? {
        guard let corners, corners.count == 4, corners.allSatisfy({ $0.count == 2 }) else { return nil }
        return corners.map { CGPoint(x: $0[0], y: $0[1]) }
    }

    /// Keeps the person's outline with the capture. `completion` runs on the
    /// main queue with whether it was saved.
    static func save(_ corners: [CGPoint], for edges: EdgesToAdjust, in captureFolder: URL,
                     completion: @escaping (Bool) -> Void) {
        queue.async {
            let replaced = edges.automaticFound ? edges.automatic.map { [Double($0.x), Double($0.y)] } : nil
            let outline = FlattenKit.UserOutline(photo: edges.photoFile, width: edges.width, height: edges.height,
                                                 corners: corners.map { FlattenKit.Vec2(Double($0.x), Double($0.y)) },
                                                 replaced: replaced, app: appVersion, time: Date())
            let file = captureFolder.appendingPathComponent(FlattenKit.UserOutline.fileName)
            var saved = false
            if let data = try? outline.encoded(), (try? data.write(to: file, options: .atomic)) != nil {
                let record = UserOutlineRecord(file: FlattenKit.UserOutline.fileName, photo: outline.photo,
                                               time: outline.time)
                CaptureLibrary.recordUserOutline(record, in: captureFolder)
                saved = true
            }
            DispatchQueue.main.async { completion(saved) }
        }
    }

    /// Back to the automatic outline. `completion` runs on the main queue.
    static func remove(from captureFolder: URL, completion: @escaping (Bool) -> Void) {
        queue.async {
            let file = captureFolder.appendingPathComponent(FlattenKit.UserOutline.fileName)
            try? FileManager.default.removeItem(at: file)
            let gone = !FileManager.default.fileExists(atPath: file.path)
            if gone { CaptureLibrary.recordUserOutline(nil, in: captureFolder) }
            DispatchQueue.main.async { completion(gone) }
        }
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
