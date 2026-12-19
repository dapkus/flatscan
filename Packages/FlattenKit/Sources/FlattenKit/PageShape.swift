import Foundation

// The shape of one flattened page in space, kept small, for showing it as a sheet
// that can be turned about.
//
// The flattened picture is a grid of pixels, each the paper at one place on the flat
// sheet. The shape is a coarse grid laid over that picture: grid point (i, j) stands
// for the picture's point (i / (columns − 1), j / (rows − 1)) of the way across and
// down, and holds where that paper point is in space. So the picture is its texture
// with no further map: the texture coordinate of a point is its place in the grid.
//
// Positions are in meters in the sheet's own frame, not the capture's world frame:
//   x  along the picture's rows, to the right,
//   y  out of the paper's face (toward the reader),
//   z  down the picture,
// with the origin at the centre of the points. A page laid flat is then y ≈ 0 and a
// fold or curl shows as height. Nothing is scaled: a sheet 0.2159 m wide spans 0.2159
// in x.
//
// The picture the app saves is turned a quarter turn clockwise once, and more when the
// text is read upright or the person turns it. The shape is kept for the picture as the
// flattening made it; `uvs(quarterTurnsClockwise:)` follows the picture's turns.

public struct PageShape: Equatable {
    public let columns: Int
    public let rows: Int
    /// x, y, z of each point, row by row (point (i, j) at index j * columns + i), as Float.
    public let positions: [Float]

    public init?(columns: Int, rows: Int, positions: [Float]) {
        guard columns >= 2, rows >= 2, columns <= 4096, rows <= 4096,
              positions.count == columns * rows * 3,
              positions.allSatisfy({ $0.isFinite }) else { return nil }
        self.columns = columns; self.rows = rows; self.positions = positions
    }

    public var pointCount: Int { columns * rows }

    public func point(_ i: Int, _ j: Int) -> Vec3 {
        let k = (j * columns + i) * 3
        return Vec3(Double(positions[k]), Double(positions[k + 1]), Double(positions[k + 2]))
    }

    // MARK: Building

    /// The shape of a flattening's page: the fine net when it was fitted, else the fold
    /// model, sampled where the flattened picture has its pixels. `longSide` is the number
    /// of points along the picture's longer side. Nil when the layout or the surface is
    /// unusable.
    public init?(result: FlattenResult, longSide: Int = 72) {
        self.init(model: result.model, mesh: result.mesh, layout: result.layout, longSide: longSide)
    }

    public init?(model: FoldModel, mesh: SheetMesh?, layout: FlattenLayout, longSide: Int = 72) {
        guard layout.width > 1, layout.height > 1, longSide >= 2 else { return nil }
        let w = Double(layout.width), h = Double(layout.height)
        let columns: Int, rows: Int
        if layout.width >= layout.height {
            columns = longSide; rows = max(2, Int((Double(longSide) * h / w).rounded()))
        } else {
            rows = longSide; columns = max(2, Int((Double(longSide) * w / h).rounded()))
        }
        var world: [Vec3] = []
        world.reserveCapacity(columns * rows)
        for j in 0..<rows {
            let y = Double(j) / Double(rows - 1) * h - 0.5
            for i in 0..<columns {
                // The picture's pixel centres run from 0 to size − 1; `flat` adds the half.
                let x = Double(i) / Double(columns - 1) * w - 0.5
                let f = layout.flat(x: x, y: y)
                world.append(mesh?.point(s: f.s, t: f.t) ?? model.surfacePoint(s: f.s, t: f.t))
            }
        }
        self.init(worldPoints: world, columns: columns, rows: rows)
    }

    /// Takes points in any frame and puts them in the sheet's own frame (see the top).
    public init?(worldPoints p: [Vec3], columns: Int, rows: Int) {
        guard columns >= 2, rows >= 2, p.count == columns * rows,
              p.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { return nil }
        // Along the rows and down the columns, averaged over the sheet.
        var across = Vec3.zero, down = Vec3.zero
        for j in 0..<rows { across += p[j * columns + columns - 1] - p[j * columns] }
        for i in 0..<columns { down += p[(rows - 1) * columns + i] - p[i] }
        let x = across.normalized
        // Down, made square to x.
        let z = (down - x * down.dot(x)).normalized
        guard x.length > 0.5, z.length > 0.5 else { return nil }
        // Out of the face. The picture is the paper seen from the front, so right × down
        // points into the paper and down × right comes toward the reader.
        let y = z.cross(x)
        var centre = Vec3.zero
        for q in p { centre += q }
        centre = centre / Double(p.count)
        var out: [Float] = []
        out.reserveCapacity(p.count * 3)
        for q in p {
            let d = q - centre
            out.append(Float(d.dot(x))); out.append(Float(d.dot(y))); out.append(Float(d.dot(z)))
        }
        self.init(columns: columns, rows: rows, positions: out)
    }

    // MARK: Reading

    /// Width (x), height (y) and depth (z) of the box around the points, meters.
    public var extent: (x: Double, y: Double, z: Double) {
        var lo = [Float](repeating: .infinity, count: 3), hi = [Float](repeating: -.infinity, count: 3)
        for k in 0..<pointCount {
            for a in 0..<3 {
                let v = positions[k * 3 + a]
                lo[a] = min(lo[a], v); hi[a] = max(hi[a], v)
            }
        }
        return (Double(hi[0] - lo[0]), Double(hi[1] - lo[1]), Double(hi[2] - lo[2]))
    }

    /// Texture coordinates of each point, for the picture turned `quarterTurnsClockwise`
    /// times since the flattening made it, as (u, v) with (0, 0) the picture's top left
    /// and v growing downward.
    public func uvs(quarterTurnsClockwise turns: Int = 0) -> [Float] {
        let n = ((turns % 4) + 4) % 4
        var out: [Float] = []
        out.reserveCapacity(pointCount * 2)
        for j in 0..<rows {
            for i in 0..<columns {
                var u = Float(i) / Float(columns - 1), v = Float(j) / Float(rows - 1)
                for _ in 0..<n { (u, v) = (1 - v, u) }
                out.append(u); out.append(v)
            }
        }
        return out
    }

    /// The triangles, three point indices each, wound so the face looks along +y.
    public var triangles: [UInt32] {
        var out: [UInt32] = []
        out.reserveCapacity((columns - 1) * (rows - 1) * 6)
        for j in 0..<(rows - 1) {
            for i in 0..<(columns - 1) {
                let a = UInt32(j * columns + i), b = a + 1
                let c = a + UInt32(columns), d = c + 1
                out += [a, c, b, b, c, d]
            }
        }
        return out
    }

    /// The sheet as separate triangles (three own corners each), with a normal for every
    /// corner: smooth across a fold of less than `creaseDegrees`, and a hard edge across a
    /// sharper one. A corner's normal is the area-weighted mean of the normals of the
    /// triangles around its point that lean within `creaseDegrees` of its own triangle.
    /// Arrays are x, y, z (positions, normals) and u, v (texture) per corner.
    public func triangleSoup(quarterTurnsClockwise turns: Int = 0, creaseDegrees: Double = 35)
        -> (positions: [Float], normals: [Float], uvs: [Float]) {
        let tri = triangles
        let count = tri.count / 3
        let pointUV = uvs(quarterTurnsClockwise: turns)
        func vec(_ k: UInt32) -> Vec3 { point(Int(k) % columns, Int(k) / columns) }
        // Each face's normal times twice its area.
        var weighted = [Vec3](repeating: .zero, count: count)
        var unit = [Vec3](repeating: .zero, count: count)
        var around = [[Int]](repeating: [], count: pointCount)
        for f in 0..<count {
            let a = tri[f * 3], b = tri[f * 3 + 1], c = tri[f * 3 + 2]
            let n = (vec(b) - vec(a)).cross(vec(c) - vec(a))
            weighted[f] = n; unit[f] = n.normalized
            for k in [a, b, c] { around[Int(k)].append(f) }
        }
        let limit = Maths.cos(creaseDegrees * Double.pi / 180)
        var P: [Float] = [], N: [Float] = [], T: [Float] = []
        P.reserveCapacity(count * 9); N.reserveCapacity(count * 9); T.reserveCapacity(count * 6)
        for f in 0..<count {
            for c in 0..<3 {
                let k = tri[f * 3 + c]
                var sum = Vec3.zero
                for g in around[Int(k)] where unit[f].dot(unit[g]) >= limit { sum += weighted[g] }
                var n = sum.normalized
                if n.lengthSquared == 0 { n = Vec3(0, 1, 0) }
                let p = vec(k)
                P += [Float(p.x), Float(p.y), Float(p.z)]
                N += [Float(n.x), Float(n.y), Float(n.z)]
                T += [pointUV[Int(k) * 2], pointUV[Int(k) * 2 + 1]]
            }
        }
        return (P, N, T)
    }

    // MARK: File

    /// "FSHP", version 1, columns, rows (each a little-endian UInt32), then the positions
    /// as little-endian Float32.
    public func encoded() -> Data {
        var data = Data("FSHP".utf8)
        func put(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        put(1); put(UInt32(columns)); put(UInt32(rows))
        for f in positions { put(f.bitPattern) }
        return data
    }

    public init?(data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 16, Array(bytes[0..<4]) == Array("FSHP".utf8) else { return nil }
        func get(_ at: Int) -> UInt32 {
            UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
        }
        guard get(4) == 1 else { return nil }
        let columns = Int(get(8)), rows = Int(get(12))
        guard columns >= 2, rows >= 2, columns <= 4096, rows <= 4096,
              bytes.count == 16 + columns * rows * 12 else { return nil }
        var positions: [Float] = []
        positions.reserveCapacity(columns * rows * 3)
        for k in 0..<(columns * rows * 3) { positions.append(Float(bitPattern: get(16 + k * 4))) }
        self.init(columns: columns, rows: rows, positions: positions)
    }
}
