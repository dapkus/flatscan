import Foundation

// Limits named by hand (cleanup row 16, docs/STAGES.md): each is a rule's limit, with its unit or share in the
// comment where it is known. The value and type are the literal that stood in the code. Numbers whose meaning
// is not known stay literals, and unit conversions and roundings stay where they are used.
// outlinePaperInAnyLight
private let lumaRed: Float = 0.299  // Rec. 601 luma weight
private let lumaGreen: Float = 0.587  // Rec. 601 luma weight
private let lumaBlue: Float = 0.114  // Rec. 601 luma weight
private let anyLightLowShare: Float = 0.35  // of the paper's brightness `lm`; page search, paper in any light
private let anyLightHighShare: Float = 1.3  // of the paper's brightness
private let anyLightColourShare: Float = 0.12  // of the brighter of `lm` and the floor, per colour channel
private let anyLightColourFloor: Float = 50  // grey levels; the brightness is not taken lower than this
// outlineTableLike
private let outlineTableColourShare: Float = 0.2  // of the table's brightness `lt`
// outlineSameLightPaper
private let sameLightColourShare: Float = 0.16  // of the paper's brightness; paper in the same light, page search
// runsPastPaper
private let runsPastColourShare: Double = 0.16  // of the page's own colour; Double, not the Float of sameLightColourShare
// sideTableLike
private let sideTableScaleMax: Double = 1.2
private let sideTableScaleMin: Double = 0.4
// overhangPaper
private let overhangPaperLightShare: Double = 0.55  // of the page's light; trim
// overhangTable
private let overhangTableScaleMin: Double = 0.35
private let overhangTableToleranceShare: Double = 0.8  // of `tableTolerance`
// profileTable
private let profileTableContrastSteps: Double = 3  // times `minContrast`
private let profileTableDarkMin: Double = 60  // grey levels
private let profileTableScaleMin: Double = 0.35
private let profileTableToleranceShare: Double = 0.8  // of `tableTolerance`
// rimTable
private let rimTableScaleMax: Double = 1.05
private let rimTableScaleMin: Double = 0.35
private let rimTableChromaMin: Double = 20  // grey levels
// rimPartTable
private let rimPartScaleMax: Double = 1.15
private let rimPartChromaMin: Double = 20  // grey levels
// rimTableGoesOn
private let rimGoesOnToleranceShare: Double = 0.6  // of `tableTolerance`
private let rimGoesOnChromaMin: Double = 20  // grey levels
// notPaperInsideEdge
private let insideEdgeLightShare: Double = 0.8  // of the paper's light; trim
private let insideEdgeTintStep: Double = 30  // grey levels
// paperColour
private let paperColourMinPixels: Int = 100  // pixels

// The paper and table tests, in one place (docs/STAGES.md, row 14). Each one is the
// expression it was where it came from, moved whole: the same arithmetic in the same
// order, the same types (`Float` where the page search read the blurred photo as
// `Float`, `Double` everywhere else), the same limits. They are NOT the same test and
// are not merged: each is named for the code that asks it, and the callers pass in the
// values the test used to capture from where it stood. Making them one model changes
// pictures and is scored work for afterwards.
//
// Left where they are, because they are estimators of the paper's level on a grid and not
// tests: `paper` in SeamLight.swift, and `lookPaperGrid` and the paper-and-shadow grow in
// PageLook.swift. The tests inside `findTrimAndCleanRim` and `paintAndSquarePage`
// (Trim.swift) are only calls to functions that keep their names (`paperColour`, which is
// below, `cleanRim`, `notPaperInsideEdge`), and those two functions are not touched.

enum PaperModel {
    // MARK: - The page search (PageEdges.swift), on the blurred photo as Float

    /// How bright a colour is (Rec. 601 luma), grey levels.
    static func light(_ c: (Float, Float, Float)) -> Float { lumaRed * c.0 + lumaGreen * c.1 + lumaBlue * c.2 }
    /// The paper's or the table's brightness is not taken lower than this, grey levels, where
    /// a share of it is the limit of a colour test (`lm` and `lt` below).
    static let outlineLightFloor: Float = 50

    /// Whether a colour could be the page's paper in another light: about the paper's
    /// tint, and not much darker than half of it.
    static func outlinePaperInAnyLight(_ c: (Float, Float, Float), paper m: (Float, Float, Float)) -> Bool {
        let lc = lumaRed * c.0 + lumaGreen * c.1 + lumaBlue * c.2, lm = lumaRed * m.0 + lumaGreen * m.1 + lumaBlue * m.2
        guard lm > 1, lc >= anyLightLowShare * lm, lc <= anyLightHighShare * lm else { return false }
        let k = lm / max(1, lc)
        return max(abs(c.0 * k - m.0), abs(c.1 * k - m.1), abs(c.2 * k - m.2)) < anyLightColourShare * max(anyLightColourFloor, lm)
    }

    /// The table's colour, as the strip between two outlines counts it (`lt` is the table's
    /// brightness, at least 50).
    static func outlineTableLike(_ c: (Float, Float, Float), table tb: (Float, Float, Float), lt: Float) -> Bool {
        max(abs(c.0 - tb.0), abs(c.1 - tb.1), abs(c.2 - tb.2)) < outlineTableColourShare * lt
    }

    /// The paper's colour in the same light, as the strip between two outlines counts it
    /// (`lm` is the paper's brightness, at least 50).
    static func outlineSameLightPaper(_ c: (Float, Float, Float), paper m: (Float, Float, Float), lm: Float) -> Bool {
        max(abs(c.0 - m.0), abs(c.1 - m.1), abs(c.2 - m.2)) < sameLightColourShare * lm
    }

    /// Beyond a side of the unfolded outline: the colour is the paper's (`paper` is the
    /// middle colour of what lies just inside the sides, `unit` its brightness, at least 50).
    static func runsPastPaper(_ a: (Double, Double, Double), paper: (Double, Double, Double), unit: Double) -> Bool {
        max(abs(a.0 - paper.0), abs(a.1 - paper.1), abs(a.2 - paper.2)) < runsPastColourShare * unit
    }

    // MARK: - The trim (Trim.swift), on the unrolled picture as Double

    private static func dist(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        max(abs(a.0 - b.0), abs(a.1 - b.1), abs(a.2 - b.2))
    }
    private static func chroma(_ c: (Double, Double, Double)) -> Double { max(c.0, c.1, c.2) - min(c.0, c.1, c.2) }

    /// `findPageTrim`: a sample on the side's one table colour, or a shade of it.
    static func sideTableLike(_ c: (Double, Double, Double), table t: (Double, Double, Double), options o: TrimOptions) -> Bool {
        let k = min(sideTableScaleMax, max(sideTableScaleMin, (c.0 + c.1 + c.2) / max(1, t.0 + t.1 + t.2)))
        return max(abs(c.0 - t.0 * k), abs(c.1 - t.1 * k), abs(c.2 - t.2 * k)) <= o.tableTolerance
    }

    /// `followOverhang`: paper past the edge must look like the page: as bright for the most
    /// part, and no more coloured (a second surface under the page, wood say, is not it).
    static func overhangPaper(_ c: (Double, Double, Double), pageL: Double, pageTint: Double, options o: TrimOptions) -> Bool {
        c.0 + c.1 + c.2 >= overhangPaperLightShare * pageL && max(c.0, c.1, c.2) - min(c.0, c.1, c.2) <= pageTint + o.overhangTint
    }

    /// `followOverhang`: the side's table colour, or (`shade`, when the page is the brighter)
    /// a darker shade of it.
    static func overhangTable(_ c: (Double, Double, Double), table t: (Double, Double, Double), tl: Double, shade: Bool,
                              options o: TrimOptions) -> Bool {
        if dist(c, t) <= o.tableTolerance { return true }
        guard shade else { return false }
        let cl = c.0 + c.1 + c.2
        guard cl < tl else { return false }
        let k = cl / tl
        guard k > overhangTableScaleMin else { return false }
        return dist(c, (t.0 * k, t.1 * k, t.2 * k)) <= o.tableTolerance * overhangTableToleranceShare
    }

    /// `edgeOffset`: the table at one station: one of `tables`, or a darker shade of it when
    /// the innermost samples (`innerL`) are the brighter.
    static func profileTable(_ c: (Double, Double, Double), tables: [(Double, Double, Double)], innerL: Double,
                             options o: TrimOptions) -> Bool {
        for t in tables {
            if dist(c, t) <= o.tableTolerance { return true }
            let tl = t.0 + t.1 + t.2
            guard innerL > tl + profileTableContrastSteps * o.minContrast, tl > profileTableDarkMin else { continue }
            let cl = c.0 + c.1 + c.2
            guard cl < tl else { continue }
            let k = cl / tl
            guard k > profileTableScaleMin else { continue }
            if dist(c, (t.0 * k, t.1 * k, t.2 * k)) <= o.tableTolerance * profileTableToleranceShare { return true }
        }
        return false
    }

    /// `edgeOffset`: the table's own colour, not a shade.
    static func profilePlainTable(_ c: (Double, Double, Double), tables: [(Double, Double, Double)], options o: TrimOptions) -> Bool {
        tables.contains { dist(c, $0) <= o.tableTolerance }
    }

    /// `cleanRim`: the table's colour or a darker shade of it, with the table's own colour
    /// in it (black print is near a dark shade of brown, but has no brown).
    static func rimTable(_ c: (Double, Double, Double), _ tables: [(Double, Double, Double)], options o: TrimOptions) -> Bool {
        for t in tables {
            let tl = t.0 + t.1 + t.2
            guard tl > 1 else { continue }
            let k = min(rimTableScaleMax, max(rimTableScaleMin, (c.0 + c.1 + c.2) / tl))
            let e = (t.0 * k, t.1 * k, t.2 * k)
            guard max(abs(c.0 - e.0), abs(c.1 - e.1), abs(c.2 - e.2)) <= o.tableTolerance else { continue }
            if chroma(e) > rimTableChromaMin, chroma(c) < 0.5 * chroma(e) { continue }
            return true
        }
        return false
    }

    /// `cleanRim`: part table, part paper (the edge's own blur): on the line from the paper's
    /// colour to the table's, a fair way along it.
    static func rimPartTable(_ c: (Double, Double, Double), _ p: (Double, Double, Double),
                             _ tables: [(Double, Double, Double)], options o: TrimOptions) -> Bool {
        for t in tables {
            for k in [1.0, 0.7, 0.45] {
                let ax = (t.0 * k - p.0, t.1 * k - p.1, t.2 * k - p.2)
                let aa = ax.0 * ax.0 + ax.1 * ax.1 + ax.2 * ax.2
                guard aa > 1 else { continue }
                let f = ((c.0 - p.0) * ax.0 + (c.1 - p.1) * ax.1 + (c.2 - p.2) * ax.2) / aa
                guard f >= o.rimShare else { continue }
                let g = min(f, rimPartScaleMax)
                let e = (p.0 + g * ax.0, p.1 + g * ax.1, p.2 + g * ax.2)
                guard max(abs(c.0 - e.0), abs(c.1 - e.1), abs(c.2 - e.2)) <= o.tableTolerance else { continue }
                if chroma(e) > rimPartChromaMin, chroma(c) < 0.5 * chroma(e) { continue }
                return true
            }
        }
        return false
    }

    /// `cleanRim`: table still, on a coloured table: the colour of the table pixel before, a
    /// little changed, while it keeps the table's tint and is well off the paper's colour.
    static func rimTableGoesOn(_ c: (Double, Double, Double), before b: (Double, Double, Double),
                               table t: (Double, Double, Double), paper p: (Double, Double, Double), options o: TrimOptions) -> Bool {
        max(abs(c.0 - b.0), abs(c.1 - b.1), abs(c.2 - b.2)) <= rimGoesOnToleranceShare * o.tableTolerance
            && chroma(c) >= 0.5 * chroma(t) * min(1, (c.0 + c.1 + c.2) / max(1, t.0 + t.1 + t.2))
            && chroma(c) >= rimGoesOnChromaMin
            && max(abs(c.0 - p.0), abs(c.1 - p.1), abs(c.2 - p.2)) >= o.minContrast
    }

    // MARK: - Beside the trim

    /// `notPaperInsideEdge` (EdgeStraighten.swift): a sample that is not bare paper: much
    /// darker than the side's paper (`paperL`), or much more coloured (`paperTint`).
    static func notPaperInsideEdge(l: Double, tint: Double, paperL: Double, paperTint: Double) -> Bool {
        l < insideEdgeLightShare * paperL || tint > paperTint + insideEdgeTintStep
    }

    /// `evenShading` (Shading.swift): a cell of the panel whose red and blue share are the
    /// panel's own within `tolerance`.
    static func shadingCellOfPanelTint(red: Double, blue: Double, light l: Double, rMid: Double, bMid: Double,
                                       tolerance: Double) -> Bool {
        abs(red / l - rMid) <= tolerance
            && abs(blue / l - bMid) <= tolerance
    }

    /// `wrinkleSignal` (Wrinkles.swift): a block as bright as the paper round it
    /// (`level`) and of the page's own colour cast.
    static func wrinkleBlockIsPaper(top: Double, level: Double, chroma: Double, cast: Double, options o: WrinkleOptions) -> Bool {
        top > o.paperLevel * level && abs(chroma - cast) < o.colourSpan
    }
}

extension PaperLook {
    /// Paper's colour in the photo (SheetMesh.swift), the net's test.
    @inline(__always)
    static func features(_ c: (Double, Double, Double)) -> (lum: Double, c1: Double, c2: Double) {
        let l = max(1, (c.0 + c.1 + c.2) / 3)
        return (l, (c.0 - c.1) / l, (c.1 - c.2) / l)
    }

    @inline(__always)
    func isPaper(_ c: (Double, Double, Double)) -> Bool {
        let f = PaperLook.features(c)
        return f.lum >= minLum && abs(f.c1 - c1) <= tol1 && abs(f.c2 - c2) <= tol2
    }
}

/// The paper's colour: a high percentile of each channel over the trimmed page. Nil
/// when the page holds too few pixels.
func paperColour(_ image: RGB8Image, trim: PageTrim) -> (UInt8, UInt8, UInt8)? {
    var hist = [Int](repeating: 0, count: 3 * 256)
    var n = 0
    let step = max(1, min(image.width, image.height) / 300)
    image.pixels.withUnsafeBufferPointer { px in
        for y in stride(from: 0, to: image.height, by: step) {
            for x in stride(from: 0, to: image.width, by: step) where !trim.isOutside(Double(x), Double(y)) {
                let i = (y * image.width + x) * 3
                hist[Int(px[i])] += 1; hist[256 + Int(px[i + 1])] += 1; hist[512 + Int(px[i + 2])] += 1
                n += 1
            }
        }
    }
    guard n >= paperColourMinPixels else { return nil }
    // More than 8 in 10 below: acc · 10 > n · 8 is acc > ⌊8n / 10⌋ for whole numbers.
    var out = [UInt8](repeating: 255, count: 3)
    for ch in 0..<3 { out[ch] = UInt8(paperBin(hist, base: ch * 256, bins: 256, want: n * 8 / 10)) }
    return (out[0], out[1], out[2])
}
