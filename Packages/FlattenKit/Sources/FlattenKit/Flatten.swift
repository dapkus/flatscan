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
    /// Turn of the picture's axes against the model's s and t, radians: to the page's
    /// sides when its edges were found, else to the photo's own axes. `bounds` is a box
    /// in the turned coordinates s′ = s·cos + t·sin, t′ = −s·sin + t·cos.
    public var rotation = 0.0
    /// The picture's stretch along x and y after it was laid out at `pixelsPerMeter`:
    /// other than 1 only when the picture was made a named paper's exact size.
    public var xScale = 1.0
    public var yScale = 1.0
    /// Set when the picture was warped after it was laid out (the page made a true
    /// rectangle): the 3 × 3 projective map, row by row, from the laid-out picture's
    /// pixels to the saved picture's, and its inverse.
    public var warp: [Double]? = nil
    public var unwarp: [Double]? = nil

    public func flat(x x0: Double, y y0: Double) -> (s: Double, t: Double) {
        var x = x0, y = y0
        if let h = unwarp, h.count == 9 { (x, y) = applyHomography(h, x0, y0) }
        let along = (x + 0.5) / (pixelsPerMeter * xScale), down = (y + 0.5) / (pixelsPerMeter * yScale)
        let ps = sAlongX ? along : down, pt = sAlongX ? down : along
        let s = sSign > 0 ? bounds.sMin + ps : bounds.sMax - ps
        let t = tSign > 0 ? bounds.tMin + pt : bounds.tMax - pt
        if rotation == 0 { return (s, t) }
        let c = cos(rotation), sn = sin(rotation)
        return (s * c - t * sn, s * sn + t * c)
    }
    public func pixel(s s0: Double, t t0: Double) -> (x: Double, y: Double) {
        var s = s0, t = t0
        if rotation != 0 {
            let c = cos(rotation), sn = sin(rotation)
            s = s0 * c + t0 * sn; t = -s0 * sn + t0 * c
        }
        let ps = (sSign > 0 ? s - bounds.sMin : bounds.sMax - s) * pixelsPerMeter
        let pt = (tSign > 0 ? t - bounds.tMin : bounds.tMax - t) * pixelsPerMeter
        let p = sAlongX ? (ps * xScale - 0.5, pt * yScale - 0.5) : (pt * xScale - 0.5, ps * yScale - 0.5)
        if let h = warp, h.count == 9 { return applyHomography(h, p.0, p.1) }
        return p
    }

    /// The layout of this picture cut down to `width` by `height` pixels from (x, y).
    /// For a picture not yet stretched.
    public func cropped(x: Int, y: Int, width cw: Int, height ch: Int) -> FlattenLayout {
        var l = self
        let ppm = pixelsPerMeter
        func cut(_ lo: inout Double, _ hi: inout Double, sign: Double, from: Int, count: Int) {
            if sign > 0 { lo += Double(from) / ppm; hi = lo + Double(count) / ppm }
            else { hi -= Double(from) / ppm; lo = hi - Double(count) / ppm }
        }
        if sAlongX {
            cut(&l.bounds.sMin, &l.bounds.sMax, sign: sSign, from: x, count: cw)
            cut(&l.bounds.tMin, &l.bounds.tMax, sign: tSign, from: y, count: ch)
        } else {
            cut(&l.bounds.tMin, &l.bounds.tMax, sign: tSign, from: x, count: cw)
            cut(&l.bounds.sMin, &l.bounds.sMax, sign: sSign, from: y, count: ch)
        }
        l.width = cw; l.height = ch
        return l
    }
}

/// Chooses the output orientation that matches the photo (no mirror, no quarter turn):
/// output x follows whichever of s, t runs most nearly along image x.
public func makeFlattenLayout(model: FoldModel, bounds: FlatBounds, dpi: Double, margin: Double = 0,
                              intrinsics: Intrinsics, worldToCamera: Mat4, rotation: Double = 0) -> FlattenLayout {
    let b = FlatBounds(sMin: bounds.sMin - margin, sMax: bounds.sMax + margin,
                       tMin: bounds.tMin - margin, tMax: bounds.tMax + margin)
    let ppm = dpi / 0.0254
    var layout = FlattenLayout(bounds: b, pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: 0, height: 0,
                               rotation: rotation)
    let sc = 0.5 * (b.sMin + b.sMax), tc = 0.5 * (b.tMin + b.tMax)
    let eps = 0.005
    let cr = cos(rotation), sr = sin(rotation)
    func proj(_ s: Double, _ t: Double) -> Vec2? {
        intrinsics.project(worldToCamera.transformPoint(model.surfacePoint(s: s * cr - t * sr, t: s * sr + t * cr)))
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
    // `layout.flat` with the turn's sine and cosine worked out once.
    var straight = layout
    straight.rotation = 0
    let cr = cos(layout.rotation), sr = sin(layout.rotation)
    out.pixels.withUnsafeMutableBufferPointer { dst in
        for y in 0..<layout.height {
            for x in 0..<layout.width {
                var f = straight.flat(x: Double(x), y: Double(y))
                if layout.rotation != 0 { f = (f.s * cr - f.t * sr, f.s * sr + f.t * cr) }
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
