import Foundation

/// Pinhole intrinsics in pixels. Axes follow the image: +x right, +y down, +z forward.
/// Pixel coordinates are pixel indices, as in the capture format: pixel (u, v) with
/// z-depth d lifts to ((u − cx)·d/fx, (v − cy)·d/fy, d).
public struct Intrinsics: Equatable {
    public var fx: Double, fy: Double, cx: Double, cy: Double
    public init(fx: Double, fy: Double, cx: Double, cy: Double) {
        self.fx = fx; self.fy = fy; self.cx = cx; self.cy = cy
    }
    /// From a row-major 3×3 `[fx, 0, cx, 0, fy, cy, 0, 0, 1]`.
    public init?(rowMajor a: [Double]) {
        guard a.count == 9 else { return nil }
        self.init(fx: a[0], fy: a[4], cx: a[2], cy: a[5])
    }
    public var rowMajor: [Double] { [fx, 0, cx, 0, fy, cy, 0, 0, 1] }

    /// Rescale from the reference raster to another raster covering the same field of
    /// view: fx, cx by the width ratio; fy, cy by the height ratio.
    ///
    /// `pixelCenterOffset` is the one switch for an open question about real captures.
    /// 0 (the default) follows docs/CAPTURE_FORMAT.md literally: cx and cy scale by the
    /// plain ratio. 0.5 assumes the principal point was measured with pixel centres at
    /// integer indices, so the raster's corner is at −0.5 and the scaled value is
    /// (c + 0.5)·ratio − 0.5. The two differ by about 0.4 depth pixels when going from
    /// 1920 to 256 wide. Pixel indices stay integers either way.
    public func scaled(fromWidth rw: Double, height rh: Double, toWidth w: Double, height h: Double,
                       pixelCenterOffset o: Double = 0) -> Intrinsics {
        let sx = w / rw, sy = h / rh
        return Intrinsics(fx: fx * sx, fy: fy * sy, cx: (cx + o) * sx - o, cy: (cy + o) * sy - o)
    }

    public func lift(u: Double, v: Double, depth d: Double) -> Vec3 {
        Vec3((u - cx) * d / fx, (v - cy) * d / fy, d)
    }
    /// Ray direction through a pixel, scaled so z = 1.
    public func ray(u: Double, v: Double) -> Vec3 {
        Vec3((u - cx) / fx, (v - cy) / fy, 1)
    }
    /// Projects a camera-space point. Nil if it is not in front of the camera.
    public func project(_ p: Vec3) -> Vec2? {
        guard p.z > 1e-9 else { return nil }
        return Vec2(fx * p.x / p.z + cx, fy * p.y / p.z + cy)
    }
}

/// A depth value the capture format counts as a reading.
@inline(__always)
public func isValidDepth(_ d: Float) -> Bool { d.isFinite && d > 0 }

/// Lifts every valid depth pixel (optionally only those in `mask`) to camera space,
/// then through `cameraToWorld` if given. Returns points and their pixel indices
/// (`v·width + u`).
public func liftDepthMap(_ depth: [Float], width: Int, height: Int, intrinsics k: Intrinsics,
                         cameraToWorld: Mat4? = nil, mask: [Bool]? = nil) -> (points: [Vec3], pixels: [Int]) {
    var pts: [Vec3] = []
    var pix: [Int] = []
    pts.reserveCapacity(width * height / 2)
    pix.reserveCapacity(width * height / 2)
    for v in 0..<height {
        for u in 0..<width {
            let i = v * width + u
            if let m = mask, !m[i] { continue }
            let d = depth[i]
            guard isValidDepth(d) else { continue }
            var p = k.lift(u: Double(u), v: Double(v), depth: Double(d))
            if let t = cameraToWorld { p = t.transformPoint(p) }
            pts.append(p)
            pix.append(i)
        }
    }
    return (pts, pix)
}
