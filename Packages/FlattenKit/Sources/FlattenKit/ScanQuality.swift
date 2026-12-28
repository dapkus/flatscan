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
    /// its pixels, is off the photo. Counted for the record, and what files written
    /// before `CaptureQualityReport.pageOnPhotoBorderMM` are judged by.
    public static let cornerBorderPixels = 2.0
    /// The page runs off the photo when it is seen on this much of the photo's border, in
    /// millimetres of paper. An outline is drawn with straight sides round a book whose
    /// pages fan out, so a corner of it can lie past the border with only table there. On
    /// the dev scans the six outlines with a corner off the photo show 0, 0, 9, 9, 12 and
    /// 42 mm, the first five of pages that are whole. With the photo cut by script so that a
    /// page truly lost 12 mm, 99 % of the cuts show 20 mm or more; with 6 mm lost, 95 %
    /// (docs/STAGES.md, section 7).
    public static let pageOnBorderMM = 20.0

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
    /// How much of the photo's border shows the page, in millimetres of paper
    /// (`pageOnPhotoBorder`): where the page truly runs off the photo. Nil in files written
    /// before it existed.
    public var pageOnPhotoBorderMM: Double? = nil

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

/// The photo's border is read in blocks of this many pixels.
private let borderBlock = 8
/// The page and what lies round it are read from this many blocks near a stretch of border...
private let borderSamples = 40
/// ...no farther from it than this, in millimetres of paper, and not at all from fewer than `borderFewest`.
private let borderReachMM = 75.0
private let borderFewest = 5
/// What is read as the page lies this many blocks inside the outline (past the fanned
/// edges of a book's other pages), and what is read as its surroundings this many outside it.
private let borderPageDepth = 10.0
private let borderGroundDepth = 3.0

/// How much of the photo's border shows the page, in millimetres of paper. Only the border
/// inside the outline (`outline`, a ring in pixels of the photo) can. Of that, a block of it
/// counts when its colour is as near to the page's just inside as to what lies along the
/// border outside the outline. An outline that passes the border with only table there
/// gives 0; a page that runs on past the photo gives the length of its cut.
func pageOnPhotoBorder(_ photo: RGB8Image, outline: [[Double]], mmPerPixel: Double) -> Double {
    let ring = outline.filter { $0.count == 2 }.map { Vec2($0[0], $0[1]) }
    let columns = photo.width / borderBlock, rows = photo.height / borderBlock
    guard ring.count >= 3, columns > 0, rows > 0, mmPerPixel > 0, mmPerPixel.isFinite else { return 0 }
    let block = Double(borderBlock)
    /// Distance to the outline, positive inside it.
    func depth(_ p: Vec2) -> Double {
        var inside = false
        var nearest = Double.infinity
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            let dx = b.x - a.x, dy = b.y - a.y
            if (a.y > p.y) != (b.y > p.y), p.x < a.x + (p.y - a.y) * dx / dy { inside.toggle() }
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) : 0
            let ex = p.x - a.x - t * dx, ey = p.y - a.y - t * dy
            nearest = min(nearest, (ex * ex + ey * ey).squareRoot())
        }
        return inside ? nearest : -nearest
    }
    typealias Seen = (at: Vec2, colour: (Double, Double, Double))
    func look(_ column: Int, _ row: Int) -> Seen {
        var r = 0, g = 0, b = 0
        for y in row * borderBlock..<(row + 1) * borderBlock {
            for x in column * borderBlock..<(column + 1) * borderBlock {
                let i = (y * photo.width + x) * 3
                r += Int(photo.pixels[i]); g += Int(photo.pixels[i + 1]); b += Int(photo.pixels[i + 2])
            }
        }
        let n = Double(borderBlock * borderBlock)
        return (centre(column, row), (Double(r) / n, Double(g) / n, Double(b) / n))
    }
    func centre(_ column: Int, _ row: Int) -> Vec2 { Vec2((Double(column) + 0.5) * block, (Double(row) + 0.5) * block) }

    var border: [(Int, Int)] = []
    for c in 0..<columns { border.append((c, 0)); if rows > 1 { border.append((c, rows - 1)) } }
    if rows > 2 { for r in 1..<(rows - 1) { border.append((0, r)); if columns > 1 { border.append((columns - 1, r)) } } }
    let placed = border.map { (cell: $0, depth: depth(centre($0.0, $0.1))) }
    let within = placed.filter { $0.depth > 0 }.map { look($0.cell.0, $0.cell.1) }
    guard !within.isEmpty else { return 0 }
    let ground = placed.filter { $0.depth < -borderGroundDepth * block }.map { look($0.cell.0, $0.cell.1) }
    var page: [Seen] = []
    for r in stride(from: 0, to: rows, by: 4) {
        for c in stride(from: 0, to: columns, by: 4) where depth(centre(c, r)) > borderPageDepth * block { page.append(look(c, r)) }
    }
    /// How far `s` is in colour from the samples round it: a fifth of the nearest ones are closer.
    func apart(_ s: Seen, from samples: [Seen]) -> Double {
        let reach = borderReachMM / mmPerPixel
        var near: [(far: Double, apart: Double)] = []
        for other in samples {
            let dx = other.at.x - s.at.x, dy = other.at.y - s.at.y
            let far = (dx * dx + dy * dy).squareRoot()
            guard far < reach else { continue }
            near.append((far, max(abs(other.colour.0 - s.colour.0), abs(other.colour.1 - s.colour.1), abs(other.colour.2 - s.colour.2))))
        }
        guard near.count >= borderFewest else { return .infinity }
        near.sort { ($0.far, $0.apart) < ($1.far, $1.apart) }
        let close = near.prefix(borderSamples).map(\.apart).sorted()
        return close[close.count / 5]
    }
    let shown = within.filter { apart($0, from: page) <= apart($0, from: ground) }.count
    return Double(shown) * block * mmPerPixel
}

/// A page not wholly in the photo: it is seen on the photo's border
/// (`ScanQualityLimits.pageOnBorderMM`), so it goes on past it and content is lost. A corner
/// near the border, or an outline drawn a little past it, is not that. Files written before
/// the border was read have only the count of corners off the photo.
public func pageInViewConcern(cornersOffPhoto: Int?, pageOnBorderMM: Double? = nil) -> ScanConcern? {
    let reason = "the whole page is not in view; move back and scan again"
    if let shown = pageOnBorderMM {
        guard shown >= ScanQualityLimits.pageOnBorderMM else { return nil }
        return ScanConcern(grade: .retake, reason: reason,
                           sentence: "The whole page is not in view: it runs off the photo along \(Int((shown / 10).rounded())) cm of the photo's edge, so part of it is missing. Move back and scan again.")
    }
    if let off = cornersOffPhoto, off > 0 {
        return ScanConcern(grade: .retake, reason: reason,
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
        if let c = pageInViewConcern(cornersOffPhoto: capture?.cornersOffPhoto, pageOnBorderMM: capture?.pageOnPhotoBorderMM) {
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
    public static let pageBeyond = "More paper lies beyond one side, perhaps the other page; see that nothing is left out."
    public static let glare = "Glare has washed out part of the page."
    public static let soft = "The photo is a little soft; small print may not read."
    public static let moving = "The phone was moving, so the photo may be blurred."
    public static let edgeRagged = "The page's edge is ragged or cut short; see that nothing is missing."
    public static let shadow = "A shadow lies across the page."
    public static let notOnlyPage = "The picture may show what the page lies on; see that it is the page."
    public static let unevenTone = "Part of the page is much darker than the rest."
    /// A fault of the flattening, not of the photo: a slow sweep may help.
    public static let moved = "The phone or the page moved, so the page may not be quite flat."

    public static let photoFaults: Set<String> = [outsidePhoto, blurred, tooClose, edgesNotFound,
                                                 edgesUncertain, pageBeyond, glare, soft, moving, edgeRagged, shadow, notOnlyPage, unevenTone]
}

/// What the person is told, at the top of the page, when a flattening failed.
public let pageMarkFailedReason = "Could not flatten this page; showing the photo."

extension FlattenSummary {
    /// The page's mark and why, in one plain sentence (empty when fine). Red only for a
    /// page that runs off the photo and for a blurred photo; any other term that decides
    /// the verdict is worth a look.
    public var pageMark: (mark: PageMark, reason: String) {
        let clear = evidence.first { $0.role == .retake && ($0.name == "outside-photo" || $0.name == "blurred") }
        if let fault = clear { return (.poor, fault.markReason) }
        guard let term = decidingTerm else { return (.fine, "") }
        return (.look, term.markReason)
    }
}
