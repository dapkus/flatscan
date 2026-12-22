import Foundation

// Was the page captured well? Reasons to look at a scan again, or to take it again,
// that come from how it was shot and not from how it was flattened: a blurred photo,
// a page not wholly in the photo, hard light that leaves shadows on every crease,
// glare, wrinkles the flattening could not take out.
//
// Each is a small rule on numbers that are already in hand, so that it can be tested
// alone. Every limit here is a first guess. Those for light and wrinkles were set on
// fourteen flattened pages shot on 2026-12-14 (flat, folded and crumpled; ordinary
// light and hard side light); those for sharpness are the capture screen's own; none
// has been tried against a phone's verdicts yet.

/// One reason to doubt a scan: how bad, why in a few words (the verdict's reason, with
/// what to do about it), and the same as a sentence for the list of warnings.
/// An advisory concern is the lowest kind: it is told among the warnings but does not
/// change the verdict or mark the page. Rules tuned on too few pages are advisory.
public struct ScanConcern: Equatable {
    public var grade: ScanVerdict
    public var reason: String
    public var sentence: String
    public var advisory: Bool

    public init(grade: ScanVerdict, reason: String, sentence: String, advisory: Bool = false) {
        self.grade = grade; self.reason = reason; self.sentence = sentence; self.advisory = advisory
    }
}

/// The limits the rules below use.
public enum ScanQualityLimits {
    /// Width of the photo's edges, in its own pixels, as the phone measures it when
    /// the photo is taken (1 is crisp). Over `softEdgeWidth` the photo is a little
    /// soft; over `blurredEdgeWidth` it is blurred. The capture screen calls a photo
    /// sharp at 2.4 or under and soft over 3.0 whatever else it knows; in between it
    /// goes by the phone's motion. Here the measure alone decides.
    public static let softEdgeWidth = 2.4
    public static let blurredEdgeWidth = 3.0
    /// With no measure: the smear the phone's motion would leave in the photo, in its
    /// pixels. Over this the phone was moving (the capture screen's own limit).
    public static let movingBlurPixels = 4.0

    /// A corner of the page outside the photo, or on its border within this many of
    /// its pixels, is off the photo: part of the page is cut off. A corner merely near
    /// the border is a tightly framed page and is not a fault.
    public static let cornerBorderPixels = 2.0

    /// Hard light on bent paper: this share of the blank paper is shaded off its
    /// surroundings, and the strongly shaded tenth of it by this many percent
    /// (`WrinkleReport.score` and `.strongPercent`). On the fourteen pages: flat and
    /// folded pages 0.05–0.16 and 0.8–1.3 %; crumpled pages in ordinary light
    /// 0.54–0.63 and 3.9–4.3 %; crumpled pages in hard side light 0.72–0.73 and
    /// 6.0–6.7 %.
    public static let hardLightShare = 0.4
    public static let hardLightPercent = 5.0
    /// A pixel is blown out when all three colours are at this level or over.
    public static let blownLevel: UInt8 = 250
    /// Glare is a hot spot, not bright paper: one patch of blown-out blocks covering
    /// at least this share of the page in the photo, while the rest of the paper is
    /// clearly darker (its typical brightness, `glarePaperLevel` or under). Clean
    /// white paper evenly lit can be blown out nearly all over; that is not glare.
    public static let glareSpotShare = 0.01
    public static let glarePaperLevel = 230.0
}

/// What is known of how the page was captured. All optional: a number is nil when it
/// could not be had.
public struct CaptureQualityReport: Codable, Equatable {
    /// Width of the photo's edges in its own pixels, as the phone measured it when the
    /// photo was taken (capture.json: the still's `sharpness.edgeWidthPixels`).
    public var photoEdgeWidthPixels: Double? = nil
    /// The smear the phone's motion would leave in the photo, in its pixels
    /// (capture.json: the still's `motion.blurPixels`).
    public var photoMotionBlurPixels: Double? = nil
    /// Share of the page in the photo that is blown out. Kept for the record; bright
    /// white paper can reach a good share, so no warning rests on it.
    public var blownShare: Double? = nil
    /// Share of the page in the photo covered by a glare hot spot (`glareSpot`); 0
    /// when there is none.
    public var glareSpotShare: Double? = nil
    /// Written by older versions, which counted corners within 1% of the border; read
    /// by nothing now.
    public var cornersAtBorder: Int? = nil
    /// Of the page's four corners in the photo: how many lie outside it, or on its
    /// border (`ScanQualityLimits.cornerBorderPixels`).
    public var cornersOffPhoto: Int? = nil

    public init() {}
}

/// A blurred or soft photo. `edgeWidthPixels` is the phone's measure of the photo's
/// edges; `motionBlurPixels` its estimate from the phone's motion, used only when
/// there is no measure.
public func sharpnessConcern(edgeWidthPixels: Double?, motionBlurPixels: Double?) -> ScanConcern? {
    if let width = edgeWidthPixels, width.isFinite {
        if width > ScanQualityLimits.blurredEdgeWidth {
            return ScanConcern(grade: .retake, reason: "the photo is blurred; hold the phone still and scan again",
                               sentence: String(format: "The photo is blurred (its edges are %.1f pixels wide; a sharp photo's are under %.1f). Hold the phone still and scan again.",
                                                width, ScanQualityLimits.softEdgeWidth))
        }
        if width > ScanQualityLimits.softEdgeWidth {
            return ScanConcern(grade: .check, reason: "the photo is a little soft; look at the small print",
                               sentence: String(format: "The photo is a little soft (its edges are %.1f pixels wide; a sharp photo's are under %.1f). Small print may not read.",
                                                width, ScanQualityLimits.softEdgeWidth))
        }
        return nil
    }
    if let blur = motionBlurPixels, blur.isFinite, blur > ScanQualityLimits.movingBlurPixels {
        return ScanConcern(grade: .check, reason: "the phone was moving when the photo was taken; look at the small print",
                           sentence: "The phone was moving when the photo was taken, so it may be blurred.")
    }
    return nil
}

/// How many of the page's corners (pixels of the photo, [x, y]) lie outside the photo
/// or on its border, within `ScanQualityLimits.cornerBorderPixels` of it.
public func cornersOffPhoto(_ corners: [[Double]], photoWidth: Int, photoHeight: Int) -> Int {
    guard photoWidth > 0, photoHeight > 0 else { return 0 }
    let w = Double(photoWidth), h = Double(photoHeight)
    var off = 0
    for c in corners where c.count == 2 {
        // How far inside the photo the corner lies, in its pixels; negative outside.
        let inside = min(c[0], w - c[0], c[1], h - c[1])
        if inside < ScanQualityLimits.cornerBorderPixels { off += 1 }
    }
    return off
}

/// A page not wholly in the photo: a corner outside it, or on its border, is content
/// lost. A corner merely near the border is not.
public func pageInViewConcern(cornersOffPhoto: Int?) -> ScanConcern? {
    if let off = cornersOffPhoto, off > 0 {
        return ScanConcern(grade: .retake, reason: "the whole page is not in view; move back and scan again",
                           sentence: "The whole page is not in view: \(off == 1 ? "a corner lies" : "\(off) corners lie") outside the photo, so part of the page is missing. Move back and scan again.")
    }
    return nil
}

/// Hard, uneven light. `shadedShare` and `strongPercent` are the wrinkle report's
/// reading of the blank paper's shading in the flattened picture. Advisory only: the
/// limits were set on fourteen pages.
public func lightConcern(shadedShare: Double?, strongPercent: Double?) -> ScanConcern? {
    if let share = shadedShare, let strong = strongPercent,
       share >= ScanQualityLimits.hardLightShare, strong >= ScanQualityLimits.hardLightPercent {
        return ScanConcern(grade: .check, reason: "hard side light left shadows on the creases; try softer light, or turn the page",
                           sentence: "Hard light from one side left shadows on the creases, and may hide faint print. Move to softer light, or turn the page to face the light, and scan again.",
                           advisory: true)
    }
    return nil
}

/// Glare: a hot spot (`glareSpot`) covering `spotShare` of the page in the photo.
public func glareConcern(spotShare: Double?) -> ScanConcern? {
    guard let spot = spotShare, spot >= ScanQualityLimits.glareSpotShare else { return nil }
    return ScanConcern(grade: .check, reason: "glare has washed out part of the page; tilt the phone or soften the light",
                       sentence: String(format: "Glare has washed out %.0f%% of the page in the photo, and faint print there is lost. Tilt the phone a little, or soften the light.", max(1, spot * 100)))
}

/// Wrinkles left in the flattened picture, with the print bent by them. Advisory only:
/// the rule was set on fourteen pages.
public func wrinkleConcern(likely: Bool?) -> ScanConcern? {
    guard likely == true else { return nil }
    return ScanConcern(grade: .check, reason: "wrinkles are left and some print is bent; press the page flatter and scan again",
                       sentence: "Wrinkles are left in the picture and some lines of print are bent. Press the page flatter and scan again.",
                       advisory: true)
}

/// Share of the page in a photo that is blown out: all three colours at
/// `ScanQualityLimits.blownLevel` or over. `corners` are the page's four corners in
/// the photo's pixels, in order round the page. Read on a grid of about a quarter of a
/// million pixels. Nil when the outline covers too little of the photo to say.
public func blownShare(of photo: RGB8Image, corners: [[Double]]) -> Double? {
    var seen = 0, blown = 0
    let level = ScanQualityLimits.blownLevel
    guard visitPage(of: photo, corners: corners, { _, _, r, g, b in
        seen += 1
        if r >= level, g >= level, b >= level { blown += 1 }
    }) else { return nil }
    guard seen >= 1000 else { return nil }
    return Double(blown) / Double(seen)
}

/// Share of the page in a photo covered by a glare hot spot, or 0 when there is none.
///
/// The page is cut into blocks of about a 64th of the photo's longer side. A block is
/// blown when most of its pixels are (`blownShare`). The largest patch of touching
/// blown blocks is a hot spot only when it covers `ScanQualityLimits.glareSpotShare`
/// of the page or more AND the rest of the paper is clearly darker: the typical
/// brightness of the other blocks' paper (each block's 90th percentile, so print does
/// not count) is `glarePaperLevel` or under. An evenly bright white page, blown all
/// over or in patches, has bright paper everywhere and gives 0. Nil when the outline
/// covers too little of the photo to say.
public func glareSpot(of photo: RGB8Image, corners: [[Double]]) -> Double? {
    guard photo.width > 0, photo.height > 0 else { return nil }
    let side = max(1, max(photo.width, photo.height) / 64)
    let columns = (photo.width + side - 1) / side, rows = (photo.height + side - 1) / side
    var count = [Int](repeating: 0, count: columns * rows)
    var blownCount = count
    var lumas = [[UInt8]](repeating: [], count: columns * rows)
    let level = ScanQualityLimits.blownLevel
    var seen = 0
    guard visitPage(of: photo, corners: corners, { x, y, r, g, b in
        let block = (y / side) * columns + x / side
        seen += 1
        count[block] += 1
        if r >= level, g >= level, b >= level { blownCount[block] += 1 }
        lumas[block].append(UInt8((Int(r) + Int(g) + Int(b)) / 3))
    }) else { return nil }
    guard seen >= 1000 else { return nil }

    // Blocks on the page: enough samples to judge. A block is blown when most are.
    let minimum = 4
    var blownBlock = [Bool](repeating: false, count: columns * rows)
    var paper: [Double] = []
    for i in 0..<(columns * rows) where count[i] >= minimum {
        if 2 * blownCount[i] > count[i] {
            blownBlock[i] = true
        } else {
            let sorted = lumas[i].sorted()
            paper.append(Double(sorted[min(sorted.count - 1, sorted.count * 9 / 10)]))
        }
    }
    // Paper blown all over, or no paper left to compare with: not a hot spot.
    guard !paper.isEmpty else { return 0 }
    paper.sort()
    let typicalPaper = paper[paper.count / 2]
    guard typicalPaper <= ScanQualityLimits.glarePaperLevel else { return 0 }

    // The largest patch of touching blown blocks, by the samples it holds.
    var seenBlock = [Bool](repeating: false, count: columns * rows)
    var largest = 0
    for start in 0..<(columns * rows) where blownBlock[start] && !seenBlock[start] {
        var stack = [start], samples = 0
        seenBlock[start] = true
        while let i = stack.popLast() {
            samples += count[i]
            let x = i % columns, y = i / columns
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
            where nx >= 0 && nx < columns && ny >= 0 && ny < rows {
                let j = ny * columns + nx
                if blownBlock[j], !seenBlock[j] { seenBlock[j] = true; stack.append(j) }
            }
        }
        largest = max(largest, samples)
    }
    let share = Double(largest) / Double(seen)
    return share >= ScanQualityLimits.glareSpotShare ? share : 0
}

/// Calls `visit` with x, y and the colours of the photo's pixels inside the page's
/// outline, on a grid of about a quarter of a million pixels. False when the corners
/// are not four points.
private func visitPage(of photo: RGB8Image, corners: [[Double]],
                       _ visit: (Int, Int, UInt8, UInt8, UInt8) -> Void) -> Bool {
    guard corners.count == 4, corners.allSatisfy({ $0.count == 2 }), photo.width > 0, photo.height > 0 else { return false }
    let ys = corners.map { $0[1] }
    guard let top = ys.min(), let bottom = ys.max() else { return false }
    let step = max(1, Int((Double(photo.width * photo.height) / 250_000).squareRoot()))
    photo.pixels.withUnsafeBufferPointer { p in
        var y = max(0, Int(top.rounded(.up)))
        let yEnd = min(photo.height - 1, Int(bottom.rounded(.down)))
        while y <= yEnd {
            // Where the outline crosses this row.
            var crossings: [Double] = []
            for i in 0..<4 {
                let a = corners[i], b = corners[(i + 1) % 4]
                if (a[1] > Double(y)) != (b[1] > Double(y)) {
                    crossings.append(a[0] + (b[0] - a[0]) * (Double(y) - a[1]) / (b[1] - a[1]))
                }
            }
            if crossings.count >= 2, let left = crossings.min(), let right = crossings.max() {
                var x = max(0, Int(left.rounded(.up)))
                let xEnd = min(photo.width - 1, Int(right.rounded(.down)))
                while x <= xEnd {
                    let i = (y * photo.width + x) * 3
                    visit(x, y, p[i], p[i + 1], p[i + 2])
                    x += step
                }
            }
            y += step
        }
    }
    return true
}

extension FlattenSummary {
    /// Every reason to doubt how the page was captured, the worst first.
    public var captureConcerns: [ScanConcern] {
        var found: [ScanConcern] = []
        if let c = pageInViewConcern(cornersOffPhoto: capture?.cornersOffPhoto) {
            found.append(c)
        }
        if let c = sharpnessConcern(edgeWidthPixels: capture?.photoEdgeWidthPixels,
                                    motionBlurPixels: capture?.photoMotionBlurPixels) {
            found.append(c)
        }
        // The shading is read with the table in the picture when the page was not
        // found, so it says nothing of the paper then.
        let shading = pageFound == false ? nil : wrinkles
        if let c = glareConcern(spotShare: capture?.glareSpotShare) {
            found.append(c)
        }
        if let c = lightConcern(shadedShare: shading?.score, strongPercent: shading?.strongPercent) {
            found.append(c)
        }
        if let c = wrinkleConcern(likely: wrinkles?.likely) {
            found.append(c)
        }
        return found.filter { $0.grade == .retake }
            + found.filter { $0.grade != .retake && !$0.advisory }
            + found.filter { $0.grade != .retake && $0.advisory }
    }
}

/// The quiet mark on a page's thumbnail. Nothing stops for it; tapping the page tells
/// why. Only clear faults are poor: part of the page outside the photo, a blurred
/// photo, a page that could not be flattened. Anything else the verdict doubts is worth
/// a look. Advisory concerns leave the page fine.
public enum PageMark: String, Codable {
    case fine
    case look
    case poor
}

/// The page-mark sentences that name a fault of the photo or of its framing, not of
/// the flattening. A page marked for one of these is not asked for a slow sweep when
/// it is scanned again (see `SweepAsk`): moving the phone would not help.
public enum PageMarkReason {
    public static let outsidePhoto = "Part of the page is outside the photo."
    public static let blurred = "The photo is blurred."
    public static let tooClose = "The phone was too close to the page."
    public static let edgesNotFound = "The page's edges were not found, so this is the whole photo."
    /// The same as pages scanned before 0.29 have it saved.
    static let edgesNotFoundBefore = "The page's edges were not found, so the picture may show what lay round it."
    public static let edgesUncertain = "The page's edges are uncertain; see that nothing is cut off."
    public static let glare = "Glare has washed out part of the page."
    public static let soft = "The photo is a little soft; small print may not read."
    public static let moving = "The phone was moving, so the photo may be blurred."

    public static let photoFaults: Set<String> = [outsidePhoto, blurred, tooClose, edgesNotFound,
                                                 edgesUncertain, glare, soft, moving]
}

/// What the person is told, at the top of the page, when a flattening failed.
public let pageMarkFailedReason = "Could not flatten this page; showing the photo."

extension FlattenSummary {
    /// The page's mark and why, in one plain sentence (empty when fine).
    public var pageMark: (mark: PageMark, reason: String) {
        if let off = capture?.cornersOffPhoto, off > 0 {
            return (.poor, PageMarkReason.outsidePhoto)
        }
        if let c = sharpnessConcern(edgeWidthPixels: capture?.photoEdgeWidthPixels,
                                    motionBlurPixels: capture?.photoMotionBlurPixels), c.grade == .retake {
            return (.poor, PageMarkReason.blurred)
        }
        if verdict.grade == .good { return (.fine, "") }
        // Worth a look: say which doubt, in the verdict's own order.
        if let d = medianPageDistanceM, d < 0.25 {
            return (.look, PageMarkReason.tooClose)
        }
        if pageFound == false {
            return (.look, PageMarkReason.edgesNotFound)
        }
        if frameCount > 1, framesUsed == 1 {
            return (.look, "The phone or the page moved, so the page may not be quite flat.")
        }
        if let c = pageConfidence, c < 0.7 {
            return (.look, PageMarkReason.edgesUncertain)
        }
        if let first = captureConcerns.first(where: { !$0.advisory }) {
            if first.reason.hasPrefix("glare") { return (.look, PageMarkReason.glare) }
            if first.reason.contains("soft") { return (.look, PageMarkReason.soft) }
            if first.reason.contains("moving") { return (.look, PageMarkReason.moving) }
        }
        if let first = warnings.first {
            let sentence = first.split(separator: ".").first.map(String.init) ?? first
            return (.look, sentence.trimmingCharacters(in: .whitespaces) + ".")
        }
        return (.look, "This page may need a second look.")
    }
}
