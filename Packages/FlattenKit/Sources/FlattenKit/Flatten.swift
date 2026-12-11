import Foundation

// Resampling a photo onto the flat page.
//
// For each output pixel: flat (s, t) → 3D point on the fitted surface → into the
// still's camera → its pixel → bilinear colour. Lens distortion is not modelled.

/// How flat page coordinates map to output pixels.
public struct FlattenLayout: Equatable {
    public var bounds: FlatBounds
    public var pixelsPerMeter: Double
    /// True when s runs along output x (and t along y); false when swapped.
    public var sAlongX: Bool
    /// +1 when the coordinate increases with the pixel index, −1 when it decreases.
    public var sSign: Double
    public var tSign: Double
    public var width: Int
    public var height: Int

    public func flat(x: Double, y: Double) -> (s: Double, t: Double) {
        let along = (x + 0.5) / pixelsPerMeter, down = (y + 0.5) / pixelsPerMeter
        let ps = sAlongX ? along : down, pt = sAlongX ? down : along
        return (sSign > 0 ? bounds.sMin + ps : bounds.sMax - ps,
                tSign > 0 ? bounds.tMin + pt : bounds.tMax - pt)
    }
    public func pixel(s: Double, t: Double) -> (x: Double, y: Double) {
        let ps = (sSign > 0 ? s - bounds.sMin : bounds.sMax - s) * pixelsPerMeter - 0.5
        let pt = (tSign > 0 ? t - bounds.tMin : bounds.tMax - t) * pixelsPerMeter - 0.5
        return sAlongX ? (ps, pt) : (pt, ps)
    }
}

/// Chooses the output orientation that matches the photo (no mirror, no quarter turn):
/// output x follows whichever of s, t runs most nearly along image x.
public func makeFlattenLayout(model: FoldModel, bounds: FlatBounds, dpi: Double, margin: Double = 0,
                              intrinsics: Intrinsics, worldToCamera: Mat4) -> FlattenLayout {
    let b = FlatBounds(sMin: bounds.sMin - margin, sMax: bounds.sMax + margin,
                       tMin: bounds.tMin - margin, tMax: bounds.tMax + margin)
    let ppm = dpi / 0.0254
    var layout = FlattenLayout(bounds: b, pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: 0, height: 0)
    let sc = 0.5 * (b.sMin + b.sMax), tc = 0.5 * (b.tMin + b.tMax)
    let eps = 0.005
    func proj(_ s: Double, _ t: Double) -> Vec2? {
        intrinsics.project(worldToCamera.transformPoint(model.surfacePoint(s: s, t: t)))
    }
    if let p0 = proj(sc, tc), let ps = proj(sc + eps, tc), let pt = proj(sc, tc + eps) {
        let dsx = ps.x - p0.x, dsy = ps.y - p0.y, dtx = pt.x - p0.x, dty = pt.y - p0.y
        if abs(dsx) >= abs(dsy) {
            layout.sAlongX = true
            layout.sSign = dsx >= 0 ? 1 : -1
            layout.tSign = dty >= 0 ? 1 : -1
        } else {
            layout.sAlongX = false
            layout.sSign = dsy >= 0 ? 1 : -1
            layout.tSign = dtx >= 0 ? 1 : -1
        }
    }
    let ns = max(1, Int((b.length * ppm).rounded())), nt = max(1, Int((b.width * ppm).rounded()))
    layout.width = layout.sAlongX ? ns : nt
    layout.height = layout.sAlongX ? nt : ns
    return layout
}

/// Flattened page image. Pixels whose source falls outside the photo get `background`.
public func flattenImage(model: FoldModel, layout: FlattenLayout, still: RGB8Image,
                         intrinsics: Intrinsics, worldToCamera: Mat4,
                         background: (UInt8, UInt8, UInt8) = (255, 255, 255)) -> RGB8Image {
    var out = RGB8Image(width: layout.width, height: layout.height, fill: background)
    out.pixels.withUnsafeMutableBufferPointer { dst in
        for y in 0..<layout.height {
            for x in 0..<layout.width {
                let f = layout.flat(x: Double(x), y: Double(y))
                let cam = worldToCamera.transformPoint(model.surfacePoint(s: f.s, t: f.t))
                guard let uv = intrinsics.project(cam), let c = still.sample(x: uv.x, y: uv.y) else { continue }
                let i = (y * layout.width + x) * 3
                dst[i] = UInt8(max(0, min(255, c.0.rounded())))
                dst[i + 1] = UInt8(max(0, min(255, c.1.rounded())))
                dst[i + 2] = UInt8(max(0, min(255, c.2.rounded())))
            }
        }
    }
    return out
}
