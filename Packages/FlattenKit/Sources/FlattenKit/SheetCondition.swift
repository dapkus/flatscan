import Foundation

// Is this sheet flat, bent (folded or curled), or crumpled?
//
// Read from one live camera frame and its depth map; no photo, no flattening.
// Crumpled paper is lit in small facets that face every way, so the shading of the
// blank paper changes in every direction. A flat page, or one folded or curled along
// straight lines, is shaded in bands that run with the page's own edges. So:
//
//   1. Take the page out of the frame (bright, at one depth, around the middle).
//   2. Take the print out: drop pixels darker than 0.75 of the local paper white and
//      fill them from the paper around (a ratio of two blurs).
//   3. Take the gradient of what is left, the shading. SHARE is the share of its
//      energy whose direction lies 15-75 degrees off the page's edges (isotropic
//      shading gives 0.667, bands along the edges give 0); OFF is the mean
//      off-axis gradient, per pixel of a 320-wide picture, in paper-white units.
//   4. RMS1: distance of the page's depth points from one plane, mm.
//
// Crumpled when SHARE >= 0.47 and OFF >= 0.0029; else bent when RMS1 >= 3.5 mm; else
// flat. The numbers were tuned offline on recorded captures of real mail and match
// that reference where they can (same morphology, same resampling); its Gaussian
// blurs are repeated box filters here, which keeps a frame to a few milliseconds.
//
// Generic shading and depth arithmetic only: nothing here knows what is printed.
// Pure Swift, no platform frameworks, so it runs in Linux tests.

public enum SheetVerdict: String, Codable, Equatable, CaseIterable {
    case flat, bent, crumpled
}

public struct SheetConditionTuning: Equatable {
    /// Crumpled: off-axis share of the shading-gradient energy, and the mean
    /// off-axis shading gradient, both at least these.
    public var minShare = 0.47
    public var minOff = 0.0029
    /// Bent (folded or curled) when not crumpled and the page's depth points lie
    /// at least this far from one plane, RMS, mm.
    public var bentRMS1MM = 3.5
    /// A running verdict of "crumpled" stands until SHARE falls under `keepShare`
    /// or OFF under `keepOff`.
    public var keepShare = 0.44
    public var keepOff = 0.0026
    public init() {}
}

/// One frame's (or a median's) measures and verdict.
public struct SheetConditionReading: Equatable, Codable {
    public var share: Double
    public var off: Double
    /// Nil when no depth was given.
    public var rms1MM: Double?
    public var verdict: SheetVerdict
    public init(share: Double, off: Double, rms1MM: Double?, verdict: SheetVerdict) {
        self.share = share; self.off = off; self.rms1MM = rms1MM; self.verdict = verdict
    }
}

/// A grey picture, row-major, 0...255. At most 640 wide is meant; the
/// measure's sizes are set for 640 and scale with the width.
public struct SheetLuma {
    public let width: Int
    public let height: Int
    public var values: [Float]
    public init(width: Int, height: Int, values: [Float]) {
        precondition(values.count == width * height)
        self.width = width; self.height = height; self.values = values
    }
    public init(width: Int, height: Int, bytes: [UInt8]) {
        self.init(width: width, height: height, values: bytes.map { Float($0) })
    }
}

/// A depth map in metres (0 for "no reading"), its confidence (0, 1, 2) if any,
/// and the camera's focal lengths and centre in the depth map's own pixels.
public struct SheetDepth {
    public let width: Int
    public let height: Int
    public var meters: [Float]
    public var confidence: [UInt8]?
    public var fx, fy, cx, cy: Double
    public init(width: Int, height: Int, meters: [Float], confidence: [UInt8]?,
                fx: Double, fy: Double, cx: Double, cy: Double) {
        precondition(meters.count == width * height)
        precondition(confidence == nil || confidence!.count == width * height)
        self.width = width; self.height = height
        self.meters = meters.map { $0.isFinite && $0 > 0 ? $0 : 0 }
        self.confidence = confidence
        self.fx = fx; self.fy = fy; self.cx = cx; self.cy = cy
    }
    /// Intrinsics given row-major (3x3) for a picture of `referenceWidth` x
    /// `referenceHeight`, scaled to the depth map.
    public init(width: Int, height: Int, meters: [Float], confidence: [UInt8]?,
                intrinsics k: [Double], referenceWidth: Int, referenceHeight: Int) {
        let sx = Double(width) / Double(referenceWidth), sy = Double(height) / Double(referenceHeight)
        self.init(width: width, height: height, meters: meters, confidence: confidence,
                  fx: k[0] * sx, fy: k[4] * sy, cx: k[2] * sx, cy: k[5] * sy)
    }
}

/// Where the page is, at any size (usually the depth map's).
public struct SheetPageMask: Equatable {
    public let width: Int
    public let height: Int
    public var inside: [Bool]
    public init(width: Int, height: Int, inside: [Bool]) {
        precondition(inside.count == width * height)
        self.width = width; self.height = height; self.inside = inside
    }
    public var area: Int { inside.reduce(0) { $0 + ($1 ? 1 : 0) } }

    /// A quadrilateral (or any convex polygon), corners in pixels of a
    /// `width` x `height` picture, pixel centres at whole numbers.
    public init(quad: [(x: Double, y: Double)], width: Int, height: Int) {
        var m = [Bool](repeating: false, count: width * height)
        let n = quad.count
        if n >= 3 {
            var signedArea = 0.0
            for i in 0..<n { let a = quad[i], b = quad[(i + 1) % n]; signedArea += a.x * b.y - b.x * a.y }
            let s = signedArea >= 0 ? 1.0 : -1.0
            for y in 0..<height {
                for x in 0..<width {
                    var ok = true
                    for i in 0..<n {
                        let a = quad[i], b = quad[(i + 1) % n]
                        let c = (b.x - a.x) * (Double(y) - a.y) - (b.y - a.y) * (Double(x) - a.x)
                        if c * s < 0 { ok = false; break }
                    }
                    m[y * width + x] = ok
                }
            }
        }
        self.init(width: width, height: height, inside: m)
    }

    /// Direction of the page's edges, radians in the picture (y down), from the
    /// smallest rectangle around the mask. Only its value modulo 90 degrees matters.
    public var axisRadians: Double {
        var pts: [(Int, Int)] = []
        for y in 0..<height {
            for x in 0..<width where inside[y * width + x] {
                let edge = x == 0 || y == 0 || x == width - 1 || y == height - 1
                    || !inside[y * width + x - 1] || !inside[y * width + x + 1]
                    || !inside[(y - 1) * width + x] || !inside[(y + 1) * width + x]
                if edge { pts.append((x, y)) }
            }
        }
        let hull = convexHull(pts)
        guard hull.count >= 3 else { return 0 }
        var best = Double.infinity, angle = 0.0
        for i in 0..<hull.count {
            let a = hull[i], b = hull[(i + 1) % hull.count]
            let dx = Double(b.0 - a.0), dy = Double(b.1 - a.1)
            let len = (dx * dx + dy * dy).squareRoot()
            if len == 0 { continue }
            let ux = dx / len, uy = dy / len
            var lo = Double.infinity, hi = -Double.infinity, lo2 = Double.infinity, hi2 = -Double.infinity
            for p in hull {
                let u = Double(p.0) * ux + Double(p.1) * uy
                let v = -Double(p.0) * uy + Double(p.1) * ux
                lo = min(lo, u); hi = max(hi, u); lo2 = min(lo2, v); hi2 = max(hi2, v)
            }
            let area = (hi - lo) * (hi2 - lo2)
            if area < best - 1e-9 { best = area; angle = Maths.atan2(uy, ux) }
        }
        return angle
    }
}

public enum SheetCondition {
    // Sizes in pixels of a 640-wide picture, as tuned.
    static let referenceWidth = 640.0
    static let insetPixels = 12.0
    static let envelopeWindow = 21.0
    static let inkRatio: Float = 0.75
    static let shadingSigma = 2.0
    static let minPageShare = 0.03

    /// The verdict for one set of measures (no hysteresis).
    public static func verdict(share: Double, off: Double, rms1MM: Double?,
                               tuning: SheetConditionTuning = SheetConditionTuning()) -> SheetVerdict {
        if share >= tuning.minShare && off >= tuning.minOff { return .crumpled }
        if let r = rms1MM, r >= tuning.bentRMS1MM { return .bent }
        return .flat
    }

    /// One frame. With no `page`, the page is found from the depth map and the
    /// picture (`findPage`); then `depth` is needed. With depth, nil when either
    /// the shading or the plane cannot be measured; without, `rms1MM` is nil and
    /// the verdict is flat or crumpled only.
    public static func measure(luma: SheetLuma, depth: SheetDepth?, page: SheetPageMask? = nil,
                               tuning: SheetConditionTuning = SheetConditionTuning()) -> SheetConditionReading? {
        let mask: SheetPageMask
        if let page { mask = page } else {
            guard let depth, let found = findPage(depth: depth, luma: luma) else { return nil }
            mask = found
        }
        guard let sh = shading(luma: luma, page: mask) else { return nil }
        var rms: Double?
        if let depth {
            let m = mask.width == depth.width && mask.height == depth.height
                ? mask : resizeNearest(mask, width: depth.width, height: depth.height)
            guard let r = planeRMSMM(depth: depth, page: m) else { return nil }
            rms = r
        }
        return SheetConditionReading(share: sh.share, off: sh.off, rms1MM: rms,
                                     verdict: verdict(share: sh.share, off: sh.off, rms1MM: rms, tuning: tuning))
    }

    // MARK: page

    /// The page at the depth map's size: the bright, depth-continuous blob that
    /// covers most of the middle of the view. Nil when it covers under 3% of it.
    public static func findPage(depth: SheetDepth, luma: SheetLuma) -> SheetPageMask? {
        let w = depth.width, h = depth.height, n = w * h
        let ld = resizeArea(luma.values, luma.width, luma.height, w, h)
        // Otsu on the 8-bit picture.
        var hist = [Int](repeating: 0, count: 256)
        for v in ld { hist[Int(min(max(v, 0), 255))] += 1 }
        let t = Float(otsu(hist, total: n))
        let d = depth.meters
        let cy0 = Int(Double(h) * 0.3), cy1 = Int(Double(h) * 0.7)
        let cx0 = Int(Double(w) * 0.3), cx1 = Int(Double(w) * 0.7)
        var central: [Float] = [], centralAll: [Float] = []
        for y in cy0..<cy1 {
            for x in cx0..<cx1 {
                let i = y * w + x
                if d[i] > 0 {
                    centralAll.append(d[i])
                    if ld[i] > t { central.append(d[i]) }
                }
            }
        }
        guard !centralAll.isEmpty else { return nil }
        let zc = central.count > 50 ? medianOf(&central) : medianOf(&centralAll)
        var cand = [Bool](repeating: false, count: n)
        for i in 0..<n { cand[i] = ld[i] > t && d[i] > 0 && abs(d[i] - zc) < 0.08 }
        cand = erodeSquare(dilateSquare(cand, w, h, 2), w, h, 2)
        cand = fillHoles(cand, w, h)
        cand = dilateSquare(erodeSquare(cand, w, h, 1), w, h, 1)
        let (labels, count) = label4(cand, w, h)
        guard count > 0 else { return nil }
        var inMiddle = [Int](repeating: 0, count: count + 1)
        for y in cy0..<cy1 { for x in cx0..<cx1 { inMiddle[labels[y * w + x]] += 1 } }
        inMiddle[0] = 0
        var k = argmax(inMiddle)
        if inMiddle[k] == 0 {
            var all = [Int](repeating: 0, count: count + 1)
            for l in labels { all[l] += 1 }
            all[0] = -1
            k = argmax(all)
        }
        var page = labels.map { $0 == k }
        page = fillHoles(page, w, h)
        let mask = SheetPageMask(width: w, height: h, inside: page)
        guard Double(mask.area) >= minPageShare * Double(n) else { return nil }
        return mask
    }

    // MARK: shading

    /// OFF and SHARE of the page's ink-free shading. Nil when too little paper shows.
    public static func shading(luma: SheetLuma, page: SheetPageMask) -> (off: Double, share: Double)? {
        let W = luma.width, H = luma.height
        let s = Double(W) / referenceWidth
        let L = luma.values
        // Stay inside the outline.
        let up = page.width == W && page.height == H ? page : resizeNearest(page, width: W, height: H)
        let inset = max(1, Int((insetPixels * s).rounded()))
        let m = erodeCross(up.inside, W, H, inset)
        let mCount = m.reduce(0) { $0 + ($1 ? 1 : 0) }
        guard Double(mCount) >= 2000 * s * s else { return nil }
        // Local paper white: brightest within the window, blurred.
        var win = Int((envelopeWindow * s).rounded())
        if win % 2 == 0 { win += 1 }
        win = max(3, win)
        let env = boxGaussian(maxFilter(L, W, H, win / 2), W, H, sigma: Double(win) / 3)
        var paper = [Bool](repeating: false, count: W * H)
        for i in 0..<(W * H) { paper[i] = m[i] && L[i] > inkRatio * env[i] }
        paper = erodeCross(paper, W, H, 1)
        for i in 0..<(W * H) { paper[i] = paper[i] && m[i] }
        // To about 320 wide; fill the ink from the paper around.
        let f = max(1, Int((Double(W) / 320).rounded()))
        let w = W / f, h = H / f
        var lp = [Float](repeating: 0, count: W * H), pp = [Float](repeating: 0, count: W * H)
        for i in 0..<(W * H) where paper[i] { lp[i] = L[i]; pp[i] = 1 }
        let lpS = f == 1 ? lp : resizeArea(lp, W, H, w, h)
        let ppS = f == 1 ? pp : resizeArea(pp, W, H, w, h)
        var m2 = [Bool](repeating: false, count: w * h)
        for y in 0..<h { for x in 0..<w { m2[y * w + x] = m[(y * f) * W + x * f] } }
        let num = smallGaussian(lpS, w, h, sigma: shadingSigma)
        let den = smallGaussian(ppS, w, h, sigma: shadingSigma)
        var S = [Float](repeating: 0, count: w * h)
        var dense = [Bool](repeating: false, count: w * h)
        for i in 0..<(w * h) {
            S[i] = num[i] / max(den[i], 1e-3)
            dense[i] = m2[i] && den[i] > 0.35
        }
        dense = erodeCross(dense, w, h, 2)
        var vals: [Float] = []
        for i in 0..<(w * h) where dense[i] { vals.append(S[i]) }
        guard vals.count >= 500 else { return nil }
        let norm = max(medianOf(&vals), 1)
        let axis = page.axisRadians
        let lo = 15.0 * Double.pi / 180, hi = 75.0 * Double.pi / 180, quarter = Double.pi / 2
        var offSum = 0.0, energy = 0.0, offEnergy = 0.0, count = 0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) where dense[y * w + x] {
                let i = y * w + x
                let a = S[i - w - 1], b = S[i - w], c = S[i - w + 1]
                let d = S[i - 1], e = S[i + 1]
                let g = S[i + w - 1], hh = S[i + w], k = S[i + w + 1]
                let gx = Double((c - a) + 2 * (e - d) + (k - g)) / 8 / Double(norm)
                let gy = Double((g - a) + 2 * (hh - b) + (k - c)) / 8 / Double(norm)
                let mag2 = gx * gx + gy * gy
                count += 1
                energy += mag2
                var phi = (Maths.atan2(gy, gx) - axis).truncatingRemainder(dividingBy: quarter)
                if phi < 0 { phi += quarter }
                if phi > lo && phi < hi {
                    offSum += mag2.squareRoot()
                    offEnergy += mag2
                }
            }
        }
        guard count > 0 else { return nil }
        return (offSum / Double(count), offEnergy / max(energy, 1e-12))
    }

    // MARK: plane

    /// RMS distance (mm) of the page's depth points from one plane, fitted again
    /// without the worst 5%. `page` at the depth map's size.
    public static func planeRMSMM(depth: SheetDepth, page: SheetPageMask) -> Double? {
        let w = depth.width, h = depth.height
        precondition(page.width == w && page.height == h)
        let inner = erodeCross(page.inside, w, h, 5)
        let d = depth.meters
        var m = [Bool](repeating: false, count: w * h)
        var total = 0
        for i in 0..<(w * h) {
            m[i] = inner[i] && d[i] > 0 && (depth.confidence.map { $0[i] >= 2 } ?? true)
            if m[i] { total += 1 }
        }
        guard total >= 300 else { return nil }
        var points: [Vec3] = []
        points.reserveCapacity(total)
        for y in 2..<(h - 2) {
            for x in 2..<(w - 2) where m[y * w + x] {
                var sum: Float = 0, cnt = 0
                for dy in -2...2 {
                    for dx in -2...2 {
                        let j = (y + dy) * w + x + dx
                        if m[j] { sum += d[j]; cnt += 1 }
                    }
                }
                guard cnt >= 15 else { continue }
                let z = Double(sum / Float(cnt) * 1000)
                points.append(Vec3((Double(x) - depth.cx) * z / depth.fx, (Double(y) - depth.cy) * z / depth.fy, z))
            }
        }
        guard let first = fitPlane(points) else { return nil }
        var dist = points.map { abs(first.signedDistance($0)) }
        dist.sort()
        let q = quantileSorted(dist, 0.95)
        let kept = points.filter { abs(first.signedDistance($0)) <= q }
        guard let plane = fitPlane(kept) else { return nil }
        var ss = 0.0
        for p in points { let e = plane.signedDistance(p); ss += e * e }
        return (ss / Double(points.count)).squareRoot()
    }
}

// MARK: - Running verdict

/// The median of the last few frames' measures, and a verdict that leaves
/// "crumpled" only on a clear drop (see `SheetConditionTuning.keepShare`).
public struct SheetConditionTracker {
    public let capacity: Int
    public var tuning: SheetConditionTuning
    public private(set) var recent: [SheetConditionReading] = []
    public private(set) var frames = 0
    public private(set) var verdict: SheetVerdict?

    public init(capacity: Int = 5, tuning: SheetConditionTuning = SheetConditionTuning()) {
        self.capacity = max(1, capacity)
        self.tuning = tuning
    }

    /// Median share, off and RMS1 of the frames kept, with the running verdict.
    public var median: SheetConditionReading? {
        guard let verdict, !recent.isEmpty else { return nil }
        let m = Self.medians(recent)
        return SheetConditionReading(share: m.share, off: m.off, rms1MM: m.rms1, verdict: verdict)
    }

    @discardableResult
    public mutating func add(_ reading: SheetConditionReading) -> SheetVerdict {
        frames += 1
        recent.append(reading)
        if recent.count > capacity { recent.removeFirst(recent.count - capacity) }
        let m = Self.medians(recent)
        if verdict == .crumpled, m.share >= tuning.keepShare, m.off >= tuning.keepOff {
            return .crumpled
        }
        let v = SheetCondition.verdict(share: m.share, off: m.off, rms1MM: m.rms1, tuning: tuning)
        verdict = v
        return v
    }

    /// Medians taken one measure at a time, as the tuning did.
    public static func medians(_ readings: [SheetConditionReading]) -> (share: Double, off: Double, rms1: Double?) {
        func med(_ v: [Double]) -> Double {
            let s = v.sorted(), n = s.count
            return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
        }
        let r = readings.compactMap { $0.rms1MM }
        return (med(readings.map { $0.share }), med(readings.map { $0.off }), r.isEmpty ? nil : med(r))
    }
}

// MARK: - Raster helpers (file-private)

private func argmax(_ a: [Int]) -> Int {
    var k = 0
    for i in 1..<a.count where a[i] > a[k] { k = i }
    return k
}

/// numpy-style median (mean of the middle two for an even count).
private func medianOf(_ v: inout [Float]) -> Float {
    let n = v.count
    precondition(n > 0)
    return v.withUnsafeMutableBufferPointer { b -> Float in
        let hi = select(b, n / 2)
        if n % 2 == 1 { return hi }
        // The largest value below the middle one, after selection.
        var lo = -Float.infinity
        for i in 0..<(n / 2) where b[i] > lo { lo = b[i] }
        return (lo + hi) / 2
    }
}

/// Quickselect: puts the k-th smallest at index k, none larger before it.
private func select(_ b: UnsafeMutableBufferPointer<Float>, _ k: Int) -> Float {
    var lo = 0, hi = b.count - 1
    while lo < hi {
        let pivot = b[(lo + hi) / 2]
        var i = lo, j = hi
        while i <= j {
            while b[i] < pivot { i += 1 }
            while b[j] > pivot { j -= 1 }
            if i <= j { b.swapAt(i, j); i += 1; j -= 1 }
        }
        if k <= j { hi = j } else if k >= i { lo = i } else { break }
    }
    return b[k]
}

/// numpy's default (linear) quantile of sorted values.
private func quantileSorted(_ s: [Double], _ q: Double) -> Double {
    guard !s.isEmpty else { return 0 }
    let pos = q * Double(s.count - 1)
    let i = Int(pos.rounded(.down))
    if i >= s.count - 1 { return s[s.count - 1] }
    return s[i] + (s[i + 1] - s[i]) * (pos - Double(i))
}

/// OpenCV's Otsu threshold on a 256-bin histogram.
private func otsu(_ hist: [Int], total: Int) -> Int {
    let scale = 1.0 / Double(max(total, 1))
    var mu = 0.0
    for i in 0..<256 { mu += Double(i) * Double(hist[i]) }
    mu *= scale
    var mu1 = 0.0, q1 = 0.0, maxSigma = 0.0, maxVal = 0
    let eps = Double(Float.ulpOfOne)
    for i in 0..<256 {
        let p = Double(hist[i]) * scale
        mu1 *= q1
        q1 += p
        let q2 = 1 - q1
        if min(q1, q2) < eps || max(q1, q2) > 1 - eps { continue }
        mu1 = (mu1 + Double(i) * p) / q1
        let mu2 = (mu - q1 * mu1) / q2
        let sigma = q1 * q2 * (mu1 - mu2) * (mu1 - mu2)
        if sigma > maxSigma { maxSigma = sigma; maxVal = i }
    }
    return maxVal
}

/// Monotone-chain convex hull, counter-clockwise, no repeated points.
private func convexHull(_ points: [(Int, Int)]) -> [(Int, Int)] {
    let p = points.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
    guard p.count >= 3 else { return p }
    func cross(_ o: (Int, Int), _ a: (Int, Int), _ b: (Int, Int)) -> Int {
        (a.0 - o.0) * (b.1 - o.1) - (a.1 - o.1) * (b.0 - o.0)
    }
    var lower: [(Int, Int)] = [], upper: [(Int, Int)] = []
    for q in p {
        while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], q) <= 0 { lower.removeLast() }
        lower.append(q)
    }
    for q in p.reversed() {
        while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], q) <= 0 { upper.removeLast() }
        upper.append(q)
    }
    return Array(lower.dropLast() + upper.dropLast())
}

/// OpenCV INTER_NEAREST.
private func resizeNearest(_ m: SheetPageMask, width: Int, height: Int) -> SheetPageMask {
    let ifx = 1 / (Double(width) / Double(m.width)), ify = 1 / (Double(height) / Double(m.height))
    let xs = (0..<width).map { min(Int((Double($0) * ifx).rounded(.down)), m.width - 1) }
    var out = [Bool](repeating: false, count: width * height)
    for y in 0..<height {
        let sy = min(Int((Double(y) * ify).rounded(.down)), m.height - 1)
        for x in 0..<width { out[y * width + x] = m.inside[sy * m.width + xs[x]] }
    }
    return SheetPageMask(width: width, height: height, inside: out)
}

/// OpenCV INTER_AREA for shrinking: each output pixel is the mean of the input
/// area it covers, partial pixels weighted by the part covered.
private func areaWeights(_ src: Int, _ dst: Int) -> [[(Int, Float)]] {
    let scale = Double(src) / Double(dst)
    return (0..<dst).map { dx in
        let f1 = Double(dx) * scale, f2 = f1 + scale
        let cell = min(scale, Double(src) - f1)
        var s1 = Int(f1.rounded(.up)), s2 = Int(f2.rounded(.down))
        s2 = min(s2, src - 1); s1 = min(s1, s2)
        var w: [(Int, Float)] = []
        if Double(s1) - f1 > 1e-3 { w.append((s1 - 1, Float((Double(s1) - f1) / cell))) }
        for s in s1..<s2 { w.append((s, Float(1 / cell))) }
        if f2 - Double(s2) > 1e-3 { w.append((s2, Float(min(min(f2 - Double(s2), 1), cell) / cell))) }
        return w
    }
}

private func resizeArea(_ a: [Float], _ W: Int, _ H: Int, _ w: Int, _ h: Int) -> [Float] {
    if W == 2 * w && H == 2 * h {
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let i = 2 * y * W + 2 * x
                out[y * w + x] = (a[i] + a[i + 1] + a[i + W] + a[i + W + 1]) * 0.25
            }
        }
        return out
    }
    let wx = areaWeights(W, w), wy = areaWeights(H, h)
    var rows = [Float](repeating: 0, count: w * H)
    for y in 0..<H {
        for x in 0..<w {
            var s: Float = 0
            for (i, k) in wx[x] { s += a[y * W + i] * k }
            rows[y * w + x] = s
        }
    }
    var out = [Float](repeating: 0, count: w * h)
    for y in 0..<h {
        for (j, k) in wy[y] {
            for x in 0..<w { out[y * w + x] += rows[j * w + x] * k }
        }
    }
    return out
}

/// Square erosion of half-width r; outside the picture counts as false.
private func erodeSquare(_ m: [Bool], _ w: Int, _ h: Int, _ r: Int) -> [Bool] {
    var t = [Bool](repeating: false, count: w * h)
    var runs = [Int](repeating: 0, count: max(w, h))
    for y in 0..<h {
        var run = 0
        for x in 0..<w { run = m[y * w + x] ? run + 1 : 0; runs[x] = run }
        for x in r..<max(r, w - r) { t[y * w + x] = runs[x + r] >= 2 * r + 1 }
    }
    var out = [Bool](repeating: false, count: w * h)
    for x in 0..<w {
        var run = 0
        for y in 0..<h { run = t[y * w + x] ? run + 1 : 0; runs[y] = run }
        for y in r..<max(r, h - r) { out[y * w + x] = runs[y + r] >= 2 * r + 1 }
    }
    return out
}

/// Square dilation of half-width r; nothing outside the picture.
private func dilateSquare(_ m: [Bool], _ w: Int, _ h: Int, _ r: Int) -> [Bool] {
    var t = [Bool](repeating: false, count: w * h)
    var near = [Int](repeating: 0, count: max(w, h))
    for y in 0..<h {
        var last = -1_000_000
        for x in 0..<w { if m[y * w + x] { last = x }; near[x] = last }
        var next = 1_000_000
        for x in stride(from: w - 1, through: 0, by: -1) {
            if m[y * w + x] { next = x }
            t[y * w + x] = x - near[x] <= r || next - x <= r
        }
    }
    var out = [Bool](repeating: false, count: w * h)
    for x in 0..<w {
        var last = -1_000_000
        for y in 0..<h { if t[y * w + x] { last = y }; near[y] = last }
        var next = 1_000_000
        for y in stride(from: h - 1, through: 0, by: -1) {
            if t[y * w + x] { next = y }
            out[y * w + x] = y - near[y] <= r || next - y <= r
        }
    }
    return out
}

/// `n` erosions by the 4-neighbour cross (outside false): keeps the pixels more
/// than n steps (city-block) from any false pixel or the picture's edge.
private func erodeCross(_ m: [Bool], _ w: Int, _ h: Int, _ n: Int) -> [Bool] {
    let big = Int32.max / 2
    var d = [Int32](repeating: 0, count: w * h)
    for y in 0..<h {
        for x in 0..<w {
            let i = y * w + x
            guard m[i] else { d[i] = 0; continue }
            let left = x == 0 ? 1 : d[i - 1] + 1
            let up = y == 0 ? 1 : d[i - w] + 1
            d[i] = min(big, min(left, up))
        }
    }
    for y in stride(from: h - 1, through: 0, by: -1) {
        for x in stride(from: w - 1, through: 0, by: -1) {
            let i = y * w + x
            guard d[i] > 0 else { continue }
            let right = x == w - 1 ? 1 : d[i + 1] + 1
            let down = y == h - 1 ? 1 : d[i + w] + 1
            d[i] = min(d[i], min(right, down))
        }
    }
    let k = Int32(n)
    return d.map { $0 > k }
}

/// Fills background not joined (4-neighbour) to the picture's edge.
private func fillHoles(_ m: [Bool], _ w: Int, _ h: Int) -> [Bool] {
    var outside = [Bool](repeating: false, count: w * h)
    var stack: [Int] = []
    func seed(_ i: Int) { if !m[i] && !outside[i] { outside[i] = true; stack.append(i) } }
    for x in 0..<w { seed(x); seed((h - 1) * w + x) }
    for y in 0..<h { seed(y * w); seed(y * w + w - 1) }
    while let i = stack.popLast() {
        let x = i % w, y = i / w
        if x > 0 { seed(i - 1) }
        if x < w - 1 { seed(i + 1) }
        if y > 0 { seed(i - w) }
        if y < h - 1 { seed(i + w) }
    }
    return outside.map { !$0 }
}

/// 4-neighbour components, labelled from 1 in scan order.
private func label4(_ m: [Bool], _ w: Int, _ h: Int) -> ([Int], Int) {
    var labels = [Int](repeating: 0, count: w * h)
    var count = 0
    var stack: [Int] = []
    for start in 0..<(w * h) where m[start] && labels[start] == 0 {
        count += 1
        labels[start] = count
        stack.append(start)
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            if x > 0, m[i - 1], labels[i - 1] == 0 { labels[i - 1] = count; stack.append(i - 1) }
            if x < w - 1, m[i + 1], labels[i + 1] == 0 { labels[i + 1] = count; stack.append(i + 1) }
            if y > 0, m[i - w], labels[i - w] == 0 { labels[i - w] = count; stack.append(i - w) }
            if y < h - 1, m[i + w], labels[i + w] == 0 { labels[i + w] = count; stack.append(i + w) }
        }
    }
    return (labels, count)
}

/// Brightest value within half-width r (a square window), clipped at the edges.
private func maxFilter(_ a: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
    // van Herk / Gil-Werman: maxima within blocks of k from the left (g) and
    // from the right (e); a window of k then spans at most two blocks. Windows
    // clipped at an edge may lie inside one block.
    let k = 2 * r + 1
    @inline(__always) func pick(_ i: Int, _ n: Int) -> (lo: Int, hi: Int, which: Int) {
        let lo = max(0, i - r), hi = min(n - 1, i + r)
        if lo == 0 { return (lo, hi, 0) }                      // g[hi]
        if lo / k == hi / k { return (lo, hi, 1) }             // e[lo]: hi ends a block or the line
        return (lo, hi, 2)                                     // max(e[lo], g[hi])
    }
    var rows = a
    var g = [Float](repeating: 0, count: w), e = [Float](repeating: 0, count: w)
    a.withUnsafeBufferPointer { sp in
    rows.withUnsafeMutableBufferPointer { op in
    g.withUnsafeMutableBufferPointer { gp in
    e.withUnsafeMutableBufferPointer { ep in
        for y in 0..<h {
            let b = y * w
            for x in 0..<w { let v = sp[b + x]; gp[x] = x % k == 0 ? v : max(gp[x - 1], v) }
            for x in stride(from: w - 1, through: 0, by: -1) {
                let v = sp[b + x]; ep[x] = (x % k == k - 1 || x == w - 1) ? v : max(ep[x + 1], v)
            }
            for x in 0..<w {
                let p = pick(x, w)
                op[b + x] = p.which == 0 ? gp[p.hi] : p.which == 1 ? ep[p.lo] : max(ep[p.lo], gp[p.hi])
            }
        }
    } } } }
    // Down the columns, a whole row at a time.
    var G = rows, E = rows, out = rows
    rows.withUnsafeBufferPointer { sp in
    G.withUnsafeMutableBufferPointer { gp in
    E.withUnsafeMutableBufferPointer { ep in
    out.withUnsafeMutableBufferPointer { op in
        for y in 0..<h where y % k != 0 {
            let b = y * w
            for x in 0..<w { gp[b + x] = max(gp[b - w + x], sp[b + x]) }
        }
        for y in stride(from: h - 1, through: 0, by: -1) where !(y % k == k - 1 || y == h - 1) {
            let b = y * w
            for x in 0..<w { ep[b + x] = max(ep[b + w + x], sp[b + x]) }
        }
        for y in 0..<h {
            let p = pick(y, h), b = y * w, lo = p.lo * w, hi = p.hi * w
            switch p.which {
            case 0: for x in 0..<w { op[b + x] = gp[hi + x] }
            case 1: for x in 0..<w { op[b + x] = ep[lo + x] }
            default: for x in 0..<w { op[b + x] = max(ep[lo + x], gp[hi + x]) }
            }
        }
    } } } }
    return out
}

private func reflect101(_ i: Int, _ n: Int) -> Int {
    if n == 1 { return 0 }
    var j = i
    while j < 0 || j >= n { j = j < 0 ? -j : 2 * n - 2 - j }
    return j
}

/// Mean over a window of half-width r, edges mirrored (OpenCV's default border).
private func boxBlur(_ a: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
    // Both passes run down the columns, a whole row at a time (so that they
    // vectorise); the picture is turned in between.
    let down = boxDown(a, w, h, r)
    return transpose(boxDown(transpose(down, w, h), h, w, r), h, w)
}

private func transpose(_ a: [Float], _ w: Int, _ h: Int) -> [Float] {
    var out = [Float](repeating: 0, count: w * h)
    a.withUnsafeBufferPointer { sp in
    out.withUnsafeMutableBufferPointer { op in
        let tile = 32
        for y0 in stride(from: 0, to: h, by: tile) {
            for x0 in stride(from: 0, to: w, by: tile) {
                for y in y0..<min(h, y0 + tile) {
                    for x in x0..<min(w, x0 + tile) { op[x * h + y] = sp[y * w + x] }
                }
            }
        }
    } }
    return out
}

/// Mean over rows y-r...y+r, edges mirrored.
private func boxDown(_ a: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
    let inv = 1 / Float(2 * r + 1)
    var out = [Float](repeating: 0, count: w * h)
    var acc = [Float](repeating: 0, count: w)
    a.withUnsafeBufferPointer { sp in
    out.withUnsafeMutableBufferPointer { op in
    acc.withUnsafeMutableBufferPointer { cp in
        for k in -r...r {
            let b = reflect101(k, h) * w
            for x in 0..<w { cp[x] += sp[b + x] }
        }
        for y in 0..<h {
            let b = y * w
            for x in 0..<w { op[b + x] = cp[x] * inv }
            let add = y + r + 1, drop = y - r
            let ab = (add < h ? add : reflect101(add, h)) * w, db = (drop >= 0 ? drop : reflect101(drop, h)) * w
            for x in 0..<w { cp[x] += sp[ab + x] - sp[db + x] }
        }
    } } }
    return out
}

/// A Gaussian blur of the given sigma as three box blurs.
private func boxGaussian(_ a: [Float], _ w: Int, _ h: Int, sigma: Double) -> [Float] {
    let ideal = (12 * sigma * sigma / 3 + 1).squareRoot()
    var wl = Int(ideal.rounded(.down)); if wl % 2 == 0 { wl -= 1 }
    wl = max(1, wl)
    let wu = wl + 2
    let mIdeal = (12 * sigma * sigma - Double(3 * wl * wl) - Double(4 * 3 * wl) - 9) / Double(-4 * wl - 4)
    let m = Int(mIdeal.rounded())
    var out = a
    for pass in 0..<3 { out = boxBlur(out, w, h, (pass < m ? wl : wu) / 2) }
    return out
}

/// A small Gaussian blur as repeated 3-wide box blurs (each adds 2/3 to the
/// variance: six make sigma 2), edges mirrored.
private func smallGaussian(_ a: [Float], _ w: Int, _ h: Int, sigma: Double) -> [Float] {
    let passes = max(1, Int((1.5 * sigma * sigma).rounded()))
    var out = a
    for _ in 0..<passes { out = boxDown(out, w, h, 1) }
    out = transpose(out, w, h)
    for _ in 0..<passes { out = boxDown(out, h, w, 1) }
    return transpose(out, h, w)
}
