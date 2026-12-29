import Foundation

// The evidence the page's mark is made from (docs/STAGES.md, section 7).
//
// A page is marked from terms, not from "any warning". A term is one measured thing with a
// stated meaning and one role. A term a person would scan again for is "retake". A "check"
// term marks the page as worth a look. A "told" term is listed in Details and never marks.
// The verdict is retake if any retake term is found, else check if any check term is, else
// good. The roles were set on the dev scans against marks made by eye: a warning that was
// shown on pages good by eye as often as on doubted ones is told, no more.

/// How much of the finished picture was painted where the page falls short of a straight
/// side. The trim paints what lies outside the page with one flat colour. A page whose
/// four sides are straight leaves an even strip of it along each side of the picture, or
/// none. Where the page's side is ragged, runs at a slant, or stops short (table kept and
/// painted over, a corner missing, a page that is not a rectangle), the paint reaches
/// further in there.
public struct EdgePaintReport: Codable, Equatable {
    /// The paint that reaches further in than the side's own even strip, summed over the
    /// four sides, as a share of the picture's area (0 to 1).
    public var share: Double
    /// The same for each side: top, bottom, left, right.
    public var sides: [Double]
    /// How much the page's edge jumps in and out: the steps in the paint's depth from one pixel along a side to the
    /// next, in mm to each metre of the picture's border. A straight, slanted or curled edge has none; an edge torn into
    /// spikes, or put together from pieces, has many. Of each step what is over `stepAllowedMM` counts, up to
    /// `stepMostMM`, so that one deep notch is not a ragged edge. Nil in files written before 0.50.
    public var steps: Double?

    public init(share: Double, sides: [Double], steps: Double? = nil) { self.share = share; self.sides = sides; self.steps = steps }
}

/// A step in the paint's depth up to this is no jump of the page's edge, mm.
private let stepAllowedMM = 2.0
/// The most one step counts, mm.
private let stepMostMM = 5.0
/// This much at the ends of each side is left out of the steps, mm: the next side's strip is there.
private let stepCornerMM = 8.0

/// The share of the picture's border that must be one exact colour for it to count as
/// paint. A photo's own pixels do not repeat one colour that often.
private let paintedRingShare = 0.02
/// With this share of the picture's middle in the paint's exact colour, the paper cannot be
/// told from the paint.
let paperLikePaintShare = 0.10

/// The colour painted outside the page in a finished picture, as 0xRRGGBB: the commonest on the
/// picture's border, if common enough. Nil when the border is not painted.
func borderPaint(_ image: RGB8Image) -> UInt32? {
    let w = image.width, h = image.height
    guard w > 0, h > 0 else { return nil }
    return image.pixels.withUnsafeBufferPointer { p -> UInt32? in
        func colour(_ x: Int, _ y: Int) -> UInt32 {
            let i = (y * w + x) * 3
            return UInt32(p[i]) << 16 | UInt32(p[i + 1]) << 8 | UInt32(p[i + 2])
        }
        var counts: [UInt32: Int] = [:]
        var ring = 0
        for x in 0..<w { counts[colour(x, 0), default: 0] += 1; counts[colour(x, h - 1), default: 0] += 1; ring += 2 }
        for y in 0..<h { counts[colour(0, y), default: 0] += 1; counts[colour(w - 1, y), default: 0] += 1; ring += 2 }
        var paint: UInt32 = 0, most = 0
        for (c, n) in counts where n > most || (n == most && c < paint) { paint = c; most = n }
        return Double(most) >= paintedRingShare * Double(ring) ? paint : nil
    }
}

/// Reads `EdgePaintReport` from a finished picture. From each side, at each pixel along
/// it, the paint's depth is how many pixels of the painted colour lie between the border
/// and the first pixel of anything else. A place where the paint runs right across the
/// picture belongs to the strip of the side next to it and is left out. The side's even
/// strip is the depth that a quarter of its places do not reach; what goes deeper than that
/// is counted. Nil when the picture
/// is too small to say, or its paper is the paint's own colour. A picture with no paint on
/// its border gives 0. `mmPerPixel`: the picture's scale, for the steps, which are not read without it.
/// `notOfTheRectangle` (top, bottom, left, right): sides of the picture at which the page's own side is not a side of
/// its rectangle (a torn end; `PageTrim.quadOfTheRectangle`). The page stops short there by what it is, which says
/// nothing of a page cut short: that side counts nothing, in the share or the steps, and its strip, as deep as its
/// deepest paint, is left out of the two sides beside it.
public func edgePaint(_ image: RGB8Image, mmPerPixel: Double? = nil, notOfTheRectangle: [Bool] = []) -> EdgePaintReport? {
    let w = image.width, h = image.height
    guard w >= 16, h >= 16 else { return nil }
    return image.pixels.withUnsafeBufferPointer { p -> EdgePaintReport? in
        func colour(_ x: Int, _ y: Int) -> UInt32 {
            let i = (y * w + x) * 3
            return UInt32(p[i]) << 16 | UInt32(p[i + 1]) << 8 | UInt32(p[i + 2])
        }
        guard let paint = borderPaint(image) else { return EdgePaintReport(share: 0, sides: [0, 0, 0, 0], steps: mmPerPixel.map { _ in 0 }) }
        // Paper of the paint's exact colour (a drawn page, paper burnt out to one white)
        // cannot be told from paint: nothing can be said then. On the dev scans at most 4%
        // of the middle of a page was that colour.
        var middle = 0, same = 0
        for y in stride(from: h / 4, to: h - h / 4, by: 2) {
            for x in stride(from: w / 4, to: w - w / 4, by: 2) {
                middle += 1
                if colour(x, y) == paint { same += 1 }
            }
        }
        guard Double(same) < paperLikePaintShare * Double(middle) else { return nil }
        // The paint's depth at each place along a side. `at(along, depth)` is the pixel
        // `depth` in from the border.
        var jumps = 0.0, border = 0.0       // mm
        let torn = notOfTheRectangle.count == 4 ? notOfTheRectangle : [false, false, false, false]
        /// The deepest the paint goes in from a side, short of right across: the strip of a side that is torn.
        func deepest(length: Int, reach: Int, _ at: (Int, Int) -> UInt32) -> Int {
            var most = 0
            for a in 0..<length {
                var d = 0
                while d < reach, at(a, d) == paint { d += 1 }
                if d < reach { most = max(most, d) }
            }
            return most
        }
        let stripTop = torn[0] ? deepest(length: w, reach: h) { colour($0, $1) } : 0
        let stripBottom = torn[1] ? deepest(length: w, reach: h) { colour($0, h - 1 - $1) } : 0
        let stripLeft = torn[2] ? deepest(length: h, reach: w) { colour($1, $0) } : 0
        let stripRight = torn[3] ? deepest(length: h, reach: w) { colour(w - 1 - $1, $0) } : 0
        /// `skipLow`, `skipHigh`: this many places at either end lie in a torn side's strip.
        func excess(length: Int, reach: Int, skipLow: Int = 0, skipHigh: Int = 0, _ at: (Int, Int) -> UInt32) -> Double {
            var depths: [Int] = []
            var before: Int? = nil
            let corner = mmPerPixel.map { Int(stepCornerMM / $0) } ?? 0
            if let mm = mmPerPixel { border += Double(max(0, length - 2 * corner)) * mm }
            depths.reserveCapacity(length)
            for a in 0..<length {
                if a < skipLow || a >= length - skipHigh { before = nil; continue }
                var d = 0
                while d < reach, at(a, d) == paint { d += 1 }
                // Paint right across: this place is part of the next side's strip.
                if d < reach { depths.append(d) }
                guard let mm = mmPerPixel, a >= corner, a < length - corner else { continue }
                if d < reach, let b = before { jumps += min(stepMostMM, max(0, Double(abs(d - b)) * mm - stepAllowedMM)) }
                before = d < reach ? d : nil
            }
            guard !depths.isEmpty else { return 0 }
            let even = depths.sorted()[depths.count / 4]
            var over = 0
            for d in depths where d > even { over += d - even }
            return Double(over) / Double(w * h)
        }
        let sides = [
            torn[0] ? 0 : excess(length: w, reach: h, skipLow: stripLeft, skipHigh: stripRight) { colour($0, $1) },
            torn[1] ? 0 : excess(length: w, reach: h, skipLow: stripLeft, skipHigh: stripRight) { colour($0, h - 1 - $1) },
            torn[2] ? 0 : excess(length: h, reach: w, skipLow: stripTop, skipHigh: stripBottom) { colour($1, $0) },
            torn[3] ? 0 : excess(length: h, reach: w, skipLow: stripTop, skipHigh: stripBottom) { colour(w - 1 - $1, $0) },
        ]
        func r4(_ v: Double) -> Double { (v * 10000).rounded() / 10000 }
        return EdgePaintReport(share: r4(min(1, sides.reduce(0, +))), sides: sides.map(r4),
                               steps: mmPerPixel.map { _ in (jumps / max(1, border) * 10_000).rounded() / 10 })
    }
}

/// What a term does to the page's mark.
public enum EvidenceRole: String, Codable {
    /// A person would scan the page again.
    case retake
    /// Worth a look: the page is marked.
    case check
    /// Told in Details; the page is not marked for it.
    case told
}

/// One piece of evidence about a page: a measured thing, what it means, and what it does
/// to the mark.
public struct EvidenceTerm: Equatable {
    /// The term's name, for records and tools.
    public var name: String
    public var role: EvidenceRole
    /// Why, in a few words, as the verdict says it.
    public var reason: String
    /// The same as one plain sentence beside the page's mark.
    public var markReason: String
    /// The same in full, for Details.
    public var sentence: String

    public init(name: String, role: EvidenceRole, reason: String, markReason: String, sentence: String) {
        self.name = name; self.role = role; self.reason = reason; self.markReason = markReason; self.sentence = sentence
    }
}

/// The limits of the terms that are not capture concerns (those are in `ScanQualityLimits`).
public enum EvidenceLimits {
    /// Nearer than this the depth sensor is not to be trusted, metres.
    public static let tooCloseM = 0.25
    /// `EdgePaintReport.share` at or over which the page's edge is ragged or cut short. On
    /// the dev scans of 22 December (126 marked by eye, 118 with a page found): 15 pages at
    /// or over it were doubted by eye and 1 was good; under it, 24 and 78.
    public static let edgePaintShare = 0.035
    /// `EdgePaintReport.steps` at or over which the page's edge is ragged, though little of the picture is blank for it, mm to
    /// the metre. On the dev scans of 26 December three stand over it (91 the least), all doubted by eye; the most of the others is
    /// 54, on a page good by eye (docs/STAGES.md, section 7).
    public static let edgeSteps = 70.0
    /// The page is marked to check when the judge chose the outline and it leads the best different one by less than
    /// this of the one score (`FlattenSummary.outlineMargin`). The numbers it was set on are in docs/STAGES.md
    /// sections 6 and 7.
    public static let outlineLead = 0.06
    /// `FlattenSummary.pageBeyond` at or over which a page is marked, as one that may be half of an open book. Of the dev
    /// set's marked spreads, 45 have an outline of one page alone among the candidates: 43 stand over it (the other two are
    /// pages of photographs, 0.146 and 0.20). None of the 155 outlines taken does (0.164 the most). It is the middle between
    /// that and the least of the 43, 0.272 (docs/STAGES.md, section 7).
    public static let pageBeyondShare = 0.22
    /// A burst of this many depth readings or more is checked for movement, and, when it
    /// moved, cut down to the readings round the photo that agree (Stages/FitFolds.swift).
    public static let burstReadings = 12
    /// That window is grown to six readings at least when it can be. Fewer in use means the
    /// page or the phone was moving at the moment of the photo.
    public static let agreeingReadings = 6
    /// `CastShadowReport.share` at or over which a page is marked for a shadow lying across it. On the dev scans of
    /// 25 December three spreads stand over it, all doubted by eye for their shadow (0.083 the least); the most on one
    /// good by eye is 0.065 (docs/STAGES.md, section 7).
    public static let castShadowShare = 0.07
    /// `PaperToneReport.sides` under which the picture holds something round the page: three of its sides or more are this
    /// much darker than its paper. On the dev scans of 26 December three stand under it (0.71 the most), all doubted by eye,
    /// one of them the wrong object; the least of the others is 0.87 (docs/STAGES.md, section 7).
    public static let sidesLight = 0.8
    /// `PaperToneReport.dark` at or over which the paper's tone is uneven. On the same scans two stand over it (0.30 both), doubted
    /// by eye for bands of tone and for a shadow; the most of the others is 0.18, on a page good by eye.
    public static let darkPaperShare = 0.24
}

extension FlattenSummary {
    /// The first warning that starts with `prefix`, else `otherwise`.
    private func warning(startingWith prefix: String, otherwise: String) -> String {
        warnings.first { $0.hasPrefix(prefix) } ?? otherwise
    }

    /// Every piece of evidence about the page: those that ask for a new scan first, then
    /// those that mark the page, then those that are only told.
    public var evidence: [EvidenceTerm] {
        var terms: [EvidenceTerm] = []
        // Too close for the depth sensor.
        if let d = medianPageDistanceM, d < EvidenceLimits.tooCloseM {
            let reason = String(format: "too close (%.0f in); hold the phone 12–16 in away", d / 0.0254)
            let plain = "The phone was too close to the page for its depth sensor. Hold it 12–16 in away and scan again."
            terms.append(EvidenceTerm(name: "too-close", role: .retake, reason: reason,
                                      markReason: PageMarkReason.tooClose,
                                      sentence: warning(startingWith: "The page was ", otherwise: plain)))
        }
        // No page: the picture is the photo.
        if pageFound == false {
            let plain = "The page's edges were not found in the photo."
            terms.append(EvidenceTerm(name: "no-page", role: .retake, reason: "the page's edges were not found",
                                      markReason: PageMarkReason.edgesNotFound,
                                      sentence: warning(startingWith: "The page's edges were not found", otherwise: plain)))
        }
        // How it was shot (ScanQuality.swift).
        let concerns = captureConcerns
        func term(_ c: ScanConcern) -> EvidenceTerm {
            var name = "capture"
            var mark: String = c.sentence
            if let first = c.sentence.split(separator: ".").first {
                mark = first.trimmingCharacters(in: .whitespaces) + "."
            }
            // The advice first: "softer light" is not a soft photo.
            if c.reason.hasPrefix("hard side light") { name = "hard-light" }
            else if c.reason.hasPrefix("wrinkles") { name = "wrinkles" }
            else if c.reason.hasPrefix("the whole page is not in view") { name = "outside-photo"; mark = PageMarkReason.outsidePhoto }
            else if c.reason.contains("blurred") { name = "blurred"; mark = PageMarkReason.blurred }
            else if c.reason.hasPrefix("glare") { name = "glare"; mark = PageMarkReason.glare }
            else if c.reason.contains("soft") { name = "soft"; mark = PageMarkReason.soft }
            else if c.reason.contains("moving") { name = "phone-moving"; mark = PageMarkReason.moving }
            let role: EvidenceRole = c.advisory ? .told : (c.grade == .retake ? .retake : .check)
            return EvidenceTerm(name: name, role: role, reason: c.reason, markReason: mark, sentence: c.sentence)
        }
        terms += concerns.filter { $0.grade == .retake && !$0.advisory }.map(term)
        // The page's edge in the finished picture.
        if pageFound != false, let paint = edgePaint, paint.share >= EvidenceLimits.edgePaintShare {
            let percent = Int((paint.share * 100).rounded())
            let plain = "The page's edge is ragged or cut short in the picture: \(percent)% of it is blank where the page stops short of a straight side. See that nothing is missing, or adjust the edges."
            terms.append(EvidenceTerm(name: "edge-paint", role: .check,
                                      reason: "the page's edge is ragged or cut short; see that nothing is missing",
                                      markReason: PageMarkReason.edgeRagged, sentence: plain))
        } else if pageFound != false, let steps = edgePaint?.steps, steps >= EvidenceLimits.edgeSteps {
            let plain = "The page's edge is ragged in the picture: it jumps in and out along a side. See that nothing is missing, or adjust the edges."
            terms.append(EvidenceTerm(name: "stepped-edge", role: .check,
                                      reason: "the page's edge is ragged; see that nothing is missing",
                                      markReason: PageMarkReason.edgeRagged, sentence: plain))
        }
        // The judge chose the outline and it is not far ahead of another one (OutlineJudge.swift): either could be
        // the page. Where the rules' outline stands, the judge's lead says little about it. A file that does not
        // say who chose (before 0.40) counts the lead.
        if pageFound != false, outlineSource == nil, outlineJudgeChose != false, let lead = outlineMargin, lead < EvidenceLimits.outlineLead {
            let plain = "The page's edges are uncertain: another outline fits the photo nearly as well. See that nothing is cut off and nothing else is taken in, or adjust the edges."
            terms.append(EvidenceTerm(name: "outline-close", role: .check,
                                      reason: "the page's edges are uncertain; see that nothing is cut off",
                                      markReason: PageMarkReason.edgesUncertain, sentence: plain))
        }
        // The outline leaves page beyond a side, as where it stops at the gutter of a book (OutlineSides.swift).
        if pageFound != false, outlineSource == nil, let beyond = pageBeyond, beyond >= EvidenceLimits.pageBeyondShare {
            let plain = "More of the same paper lies beyond one side of the picture. It may be the other page of an open book. If you want it too, scan again with the whole book in view, or adjust the edges."
            terms.append(EvidenceTerm(name: "page-beyond", role: .check,
                                      reason: "more paper lies beyond one side, perhaps the other page; see that nothing is left out",
                                      markReason: PageMarkReason.pageBeyond, sentence: plain))
        }
        // The page or the phone moving at the moment of the photo.
        if frameCount >= EvidenceLimits.burstReadings, framesUsed < EvidenceLimits.agreeingReadings {
            let said = framesUsed == 1 ? "one depth reading was used" : "\(framesUsed) depth readings were used"
            let plain = "The phone or the page moved as the photo was taken: only \(framesUsed) of \(frameCount) depth readings could be used, so the page may not be quite flat."
            terms.append(EvidenceTerm(name: "few-readings", role: .check,
                                      reason: "the phone or the page moved, so \(said)",
                                      markReason: PageMarkReason.moved,
                                      sentence: warning(startingWith: "The depth readings disagree", otherwise: plain)))
        }
        // The shadow of a hand or a phone across an open book (CastShadow.swift).
        if pageFound != false, let share = castShadow?.share, share >= EvidenceLimits.castShadowShare {
            let plain = "A shadow lies across the page, perhaps of a hand or the phone. The words under it may be harder to read. If they are, scan again with the light from another side."
            terms.append(EvidenceTerm(name: "cast-shadow", role: .check,
                                      reason: "a shadow lies across the page",
                                      markReason: PageMarkReason.shadow, sentence: plain))
        }
        // The page's own paper does not reach the picture's sides, or much of it is dark (PaperTone.swift).
        if pageFound != false, let sides = paperTone?.sides, sides < EvidenceLimits.sidesLight {
            let plain = "The picture is darker along its sides than the paper in it, so it may show what the page lies on. See that the picture is the page, or adjust the edges."
            terms.append(EvidenceTerm(name: "dark-sides", role: .check,
                                      reason: "the picture may show what the page lies on; see that it is the page",
                                      markReason: PageMarkReason.notOnlyPage, sentence: plain))
        }
        if pageFound != false, let dark = paperTone?.dark, dark >= EvidenceLimits.darkPaperShare {
            let percent = Int((dark * 100).rounded())
            let plain = "The paper's tone is uneven: \(percent)% of the page is much darker than the rest. If the words there are hard to read, scan again in more even light."
            terms.append(EvidenceTerm(name: "uneven-tone", role: .check,
                                      reason: "part of the page is much darker than the rest",
                                      markReason: PageMarkReason.unevenTone, sentence: plain))
        }
        terms += concerns.filter { $0.grade != .retake && !$0.advisory }.map(term)
        terms += concerns.filter { $0.advisory }.map(term)
        return terms.filter { $0.role == .retake } + terms.filter { $0.role == .check } + terms.filter { $0.role == .told }
    }

    /// The term the verdict was made from: the first that asks for a new scan, else the
    /// first that marks the page. Nil when the page is good.
    public var decidingTerm: EvidenceTerm? {
        let terms = evidence
        return terms.first { $0.role == .retake } ?? terms.first { $0.role == .check }
    }

    /// Everything Details lists as a doubt: each term's sentence, the deciding ones first,
    /// then the flattening's own warnings. A warning never marks the page by being there.
    public var doubts: [String] {
        var said: [String] = []
        for s in evidence.map(\.sentence) + warnings where !said.contains(s) { said.append(s) }
        return said
    }
}
