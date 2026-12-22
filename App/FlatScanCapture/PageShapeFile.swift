// The saved shape of a page: a small file beside its pictures that says where the
// paper was in space, for the Shape view. FlattenKit builds and reads it
// (PageShape.swift); this file is the app's side, and keeps FlattenKit's names out of
// the views: they get plain arrays.

import Foundation
import FlattenKit

/// What the Shape view draws: triangles with a normal and a texture coordinate at
/// each corner, in meters, centred. Plain arrays, three floats a position and normal,
/// two a texture coordinate; (0, 0) of the texture is the picture's top left.
struct ShapeGeometry: Equatable {
    var positions: [Float]
    var normals: [Float]
    var uvs: [Float]
    /// The sheet's size across, down and out of its face (how far it stands off a
    /// plane), millimeters.
    var widthMM: Double
    var depthMM: Double
    var reliefMM: Double

    var cornerCount: Int { positions.count / 3 }
}

enum PageShapeFile {
    static let name = "shape.bin"

    static func url(in captureFolder: URL) -> URL { captureFolder.appendingPathComponent(name) }

    static func exists(in captureFolder: URL) -> Bool {
        FileManager.default.fileExists(atPath: url(in: captureFolder).path)
    }

    /// Saves the shape of a flattening's page, or removes the one an earlier run left
    /// when this one has none. Reads the result; changes nothing in it.
    static func save(_ result: FlattenKit.FlattenResult, in captureFolder: URL) {
        let file = url(in: captureFolder)
        guard let shape = FlattenKit.PageShape(result: result) else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        try? shape.encoded().write(to: file, options: .atomic)
    }

    /// Removes a page's shape, if it has one.
    static func remove(in captureFolder: URL) {
        try? FileManager.default.removeItem(at: url(in: captureFolder))
    }

    /// Reads a page's shape for the picture as it stands now: the file is of the
    /// flattening's picture, and the saved picture may since have been turned.
    /// Nil when there is no shape or it cannot be read. Blocking: call it off the
    /// main thread.
    static func load(captureFolder: URL) -> ShapeGeometry? {
        guard let data = try? Data(contentsOf: url(in: captureFolder)),
              let shape = FlattenKit.PageShape(data: data) else { return nil }
        var turns = 0
        if let summaryData = try? Data(contentsOf: captureFolder.appendingPathComponent(FlattenFiles.summary)),
           let summary = try? JSONDecoder().decode(FlattenKit.FlattenSummary.self, from: summaryData) {
            turns = summary.quarterTurnsClockwise
        }
        let soup = shape.triangleSoup(quarterTurnsClockwise: turns)
        let e = shape.extent
        // Turn the sheet with its picture, about the axis out of its face, so the
        // picture's top is at the far edge (-z) as the view first shows it. A quarter
        // turn clockwise, seen from the face, takes (x, z) to (-z, x).
        let n = ((turns % 4) + 4) % 4
        let positions = turnedFlat(soup.positions, quarterTurns: n)
        let normals = turnedFlat(soup.normals, quarterTurns: n)
        let sideways = n % 2 == 1
        return ShapeGeometry(positions: positions, normals: normals, uvs: soup.uvs,
                             widthMM: (sideways ? e.z : e.x) * 1000,
                             depthMM: (sideways ? e.x : e.z) * 1000, reliefMM: e.y * 1000)
    }

    /// x, y, z triples turned `quarterTurns` quarter turns clockwise about y.
    private static func turnedFlat(_ xyz: [Float], quarterTurns n: Int) -> [Float] {
        guard n > 0 else { return xyz }
        var out = xyz
        for k in stride(from: 0, to: out.count - 2, by: 3) {
            var x = out[k], z = out[k + 2]
            for _ in 0..<n { (x, z) = (-z, x) }
            out[k] = x; out[k + 2] = z
        }
        return out
    }

    #if DEBUG && targetEnvironment(simulator)
    /// A made-up sheet for the UI tour: Letter size, bowed along its length and
    /// lifted at one corner. Not from any capture.
    static func writeSample(in captureFolder: URL) {
        let columns = 40, rows = 52
        let width = 0.2159, height = 0.2794
        var points: [FlattenKit.Vec3] = []
        for j in 0..<rows {
            for i in 0..<columns {
                let u = Double(i) / Double(columns - 1), v = Double(j) / Double(rows - 1)
                let bow = 0.012 * sin(u * Double.pi)
                let lift = 0.018 * pow(max(0, u + v - 1.1) / 0.9, 2)
                points.append(FlattenKit.Vec3((u - 0.5) * width, bow + lift, (v - 0.5) * height))
            }
        }
        guard let shape = FlattenKit.PageShape(worldPoints: points, columns: columns, rows: rows) else { return }
        try? shape.encoded().write(to: url(in: captureFolder), options: .atomic)
    }
    #endif
}
