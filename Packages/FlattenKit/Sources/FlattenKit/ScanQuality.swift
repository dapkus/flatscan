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
public struct ScanConcern: Equatable {
    public var grade: ScanVerdict
    public var reason: String
    public var sentence: String

    public init(grade: ScanVerdict, reason: String, sentence: String) {
        self.grade = grade; self.reason = reason; self.sentence = sentence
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

    /// A corner of the page this near the photo's border (a share of the photo's
    /// width or height) touches it; one this far beyond the border is off the photo.
    public static let cornerMargin = 0.01
    public static let cornerBeyond = 0.01

    /// Hard light on bent paper: this share of the blank paper is shaded off its
    /// surroundings, and the strongly shaded tenth of it by this many percent
    /// (`WrinkleReport.score` and `.strongPercent`). On the fourteen pages: flat and
    /// folded pages 0.05–0.16 and 0.8–1.3 %; crumpled pages in ordinary light
    /// 0.54–0.63 and 3.9–4.3 %; crumpled pages in hard side light 0.72–0.73 and
    /// 6.0–6.7 %.
    public static let hardLightShare = 0.4
    public static let hardLightPercent = 5.0
    /// Glare: this share of the page in the photo is blown out (all three colours at
    /// `blownLevel` or over). The capture screen's limit for the live picture.
    public static let glareShare = 0.04
    public static let blownLevel: UInt8 = 250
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
    /// Share of the page in the photo that is blown out.
    public var blownShare: Double? = nil
    /// Of the page's four corners in the photo: how many lie within
    /// `ScanQualityLimits.cornerMargin` of its border, and how many beyond it.
    public var cornersAtBorder: Int? = nil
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

/// How many of the page's corners (pixels of the photo, [x, y]) lie at the photo's
/// border, and how many beyond it. A corner beyond is not also counted at the border.
public func cornersAgainstBorder(_ corners: [[Double]], photoWidth: Int, photoHeight: Int)
    -> (atBorder: Int, off: Int) {
    guard photoWidth > 0, photoHeight > 0 else { return (0, 0) }
    let w = Double(photoWidth), h = Double(photoHeight)
    var at = 0, off = 0
    for c in corners where c.count == 2 {
        // How far inside the photo the corner lies, as a share of its size; negative outside.
        let inside = min(c[0] / w, 1 - c[0] / w, c[1] / h, 1 - c[1] / h)
        if inside < -ScanQualityLimits.cornerBeyond {
            off += 1
        } else if inside < ScanQualityLimits.cornerMargin {
            at += 1
        }
    }
    return (at, off)
}

/// A page not wholly in the photo: a corner beyond the photo's border is content lost;
/// a corner at the border may be.
public func pageInViewConcern(cornersAtBorder: Int?, cornersOffPhoto: Int?) -> ScanConcern? {
    if let off = cornersOffPhoto, off > 0 {
        return ScanConcern(grade: .retake, reason: "the whole page is not in view; move back and scan again",
                           sentence: "The whole page is not in view: \(off == 1 ? "a corner lies" : "\(off) corners lie") outside the photo, so part of the page is missing. Move back and scan again.")
    }
    if let at = cornersAtBorder, at > 0 {
        return ScanConcern(grade: .check, reason: "the page touches the edge of the photo; see that nothing is cut off",
                           sentence: "The page touches the edge of the photo, so part of it may be cut off. Move back a little to show the whole page.")
    }
    return nil
}

/// Hard, uneven light. `shadedShare` and `strongPercent` are the wrinkle report's
/// reading of the blank paper's shading in the flattened picture; `blownShare` is the
/// share of the page in the photo that is blown out.
public func lightConcern(shadedShare: Double?, strongPercent: Double?, blownShare: Double?) -> ScanConcern? {
    if let share = shadedShare, let strong = strongPercent,
       share >= ScanQualityLimits.hardLightShare, strong >= ScanQualityLimits.hardLightPercent {
        return ScanConcern(grade: .check, reason: "hard side light left shadows on the creases; try softer light, or turn the page",
                           sentence: "Hard light from one side left shadows on the creases, and may hide faint print. Move to softer light, or turn the page to face the light, and scan again.")
    }
    if let blown = blownShare, blown > ScanQualityLimits.glareShare {
        return ScanConcern(grade: .check, reason: "glare has washed out part of the page; tilt the phone or soften the light",
                           sentence: String(format: "Glare has washed out %.0f%% of the page in the photo, and faint print there is lost. Tilt the phone a little, or soften the light.", blown * 100))
    }
    return nil
}

/// Wrinkles left in the flattened picture, with the print bent by them.
public func wrinkleConcern(likely: Bool?) -> ScanConcern? {
    guard likely == true else { return nil }
    return ScanConcern(grade: .check, reason: "wrinkles are left and some print is bent; press the page flatter and scan again",
                       sentence: "Wrinkles are left in the picture and some lines of print are bent. Press the page flatter and scan again.")
}

/// Share of the page in a photo that is blown out: all three colours at
/// `ScanQualityLimits.blownLevel` or over. `corners` are the page's four corners in
/// the photo's pixels, in order round the page. Read on a grid of about a quarter of a
/// million pixels. Nil when the outline covers too little of the photo to say.
public func blownShare(of photo: RGB8Image, corners: [[Double]]) -> Double? {
    guard corners.count == 4, corners.allSatisfy({ $0.count == 2 }), photo.width > 0, photo.height > 0 else { return nil }
    let ys = corners.map { $0[1] }
    guard let top = ys.min(), let bottom = ys.max() else { return nil }
    let step = max(1, Int((Double(photo.width * photo.height) / 250_000).squareRoot()))
    let level = ScanQualityLimits.blownLevel
    var seen = 0, blown = 0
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
                    seen += 1
                    if p[i] >= level, p[i + 1] >= level, p[i + 2] >= level { blown += 1 }
                    x += step
                }
            }
            y += step
        }
    }
    guard seen >= 1000 else { return nil }
    return Double(blown) / Double(seen)
}

extension FlattenSummary {
    /// Every reason to doubt how the page was captured, the worst first.
    public var captureConcerns: [ScanConcern] {
        var found: [ScanConcern] = []
        if let c = pageInViewConcern(cornersAtBorder: capture?.cornersAtBorder, cornersOffPhoto: capture?.cornersOffPhoto) {
            found.append(c)
        }
        if let c = sharpnessConcern(edgeWidthPixels: capture?.photoEdgeWidthPixels,
                                    motionBlurPixels: capture?.photoMotionBlurPixels) {
            found.append(c)
        }
        // The shading is read with the table in the picture when the page was not
        // found, so it says nothing of the paper then.
        let shading = pageFound == false ? nil : wrinkles
        if let c = lightConcern(shadedShare: shading?.score, strongPercent: shading?.strongPercent,
                                blownShare: capture?.blownShare) {
            found.append(c)
        }
        // The wrinkle report was read before any ironing; a picture ironed since is
        // not the one it speaks of.
        if ironing?.kept != true, let c = wrinkleConcern(likely: wrinkles?.likely) {
            found.append(c)
        }
        return found.filter { $0.grade == .retake } + found.filter { $0.grade != .retake }
    }
}
