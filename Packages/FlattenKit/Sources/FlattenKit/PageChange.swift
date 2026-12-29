import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGPoint's Equatable, on Apple platforms
#endif

// After a scan, "Start by itself" waits for a new page: one page is not scanned
// over and over. Before, it waited for the page to leave the view for a second,
// and a book's page turned under the phone never leaves it (HISTORY.md,
// 2026-12-15, question (g)). Now any of these shows a new page:
//
//   - no page for a second (as before);
//   - the picture inside the outline differs from the scanned page's, with the
//     outline where it was and the phone still, for a moment (a page turned in
//     place);
//   - the outline has moved or changed size by a clear margin and settled there
//     (a new page laid down elsewhere);
//   - the phone moved for rearmMotionSeconds on end, and is still again
//     (swung away and back).
//
// The same page, untouched and steady, never re-arms it. A hand passing over the
// page does not either, unless it stays over the page, with the outline where
// it was, for rearmPictureSeconds: then at most once.
//
// Nothing here knows what is on the page: the picture is a small grey thumbnail,
// compared after taking out its brightness and contrast.

/// A small grey picture of what lies inside the page's outline.
public enum PagePicture {
    /// Samples `size` × `size` cells inside the quad `corners` (picture
    /// coordinates 0…1 from the top-left, in order round the page: top-left,
    /// top-right, bottom-right, bottom-left as Vision gives them), leaving a
    /// margin of `inset` of the quad on each side. Each cell averages 2 × 2
    /// samples. `luma(x, y)` reads the picture at a point (0…1 each way).
    public static func sample(corners: [CGPoint], size: Int = 16, inset: Double = 0.1,
                              luma: (Double, Double) -> UInt8) -> [UInt8] {
        guard corners.count == 4, size > 0 else { return [] }
        let tl = corners[0], tr = corners[1], br = corners[2], bl = corners[3]
        func point(_ u: Double, _ v: Double) -> (Double, Double) {
            let top = (Double(tl.x) + (Double(tr.x) - Double(tl.x)) * u, Double(tl.y) + (Double(tr.y) - Double(tl.y)) * u)
            let bottom = (Double(bl.x) + (Double(br.x) - Double(bl.x)) * u, Double(bl.y) + (Double(br.y) - Double(bl.y)) * u)
            return (top.0 + (bottom.0 - top.0) * v, top.1 + (bottom.1 - top.1) * v)
        }
        let span = 1 - 2 * inset
        var out: [UInt8] = []
        out.reserveCapacity(size * size)
        for row in 0..<size {
            for column in 0..<size {
                var sum = 0
                for sub in 0..<4 {
                    let u = inset + span * (Double(column) + 0.25 + 0.5 * Double(sub % 2)) / Double(size)
                    let v = inset + span * (Double(row) + 0.25 + 0.5 * Double(sub / 2)) / Double(size)
                    let (x, y) = point(u, v)
                    sum += Int(luma(min(max(x, 0), 1), min(max(y, 0), 1)))
                }
                out.append(UInt8(sum / 4))
            }
        }
        return out
    }

    /// How different two thumbnails are once their brightness and contrast are
    /// taken out: the mean absolute difference of the two, each shifted to mean
    /// 0 and scaled to standard deviation 1. 0 for the same picture; about 1 for
    /// two unrelated ones. Nil when they cannot be compared.
    public static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double? {
        guard a.count == b.count, a.count >= 4 else { return nil }
        func normalized(_ values: [UInt8]) -> [Double]? {
            let d = values.map(Double.init)
            let mean = d.reduce(0, +) / Double(d.count)
            let sd = (d.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(d.count)).squareRoot()
            // A blank picture (no detail at all) cannot be told from another.
            guard sd >= 2 else { return nil }
            return d.map { ($0 - mean) / sd }
        }
        guard let x = normalized(a), let y = normalized(b) else { return nil }
        return zip(x, y).reduce(0) { $0 + abs($1.0 - $1.1) } / Double(x.count)
    }
}

/// Whether a new page has come into view since the last scan. Pure: fed the
/// readings between scans, it says when, and why.
public struct PageChangeWatch {
    public let tuning: ScanRuleTuning

    private struct Look {
        var center: CGPoint
        var area: Double
        var thumb: [UInt8]
    }
    /// The scanned page, as first seen after the scan.
    private var reference: Look?
    private var lastTime: TimeInterval?
    private var lostSince: TimeInterval?
    private var differentSince: TimeInterval?
    private var movedTo: Look?
    private var movedSince: TimeInterval?
    /// Since when the phone has been moving, and whether it moved long enough.
    private var unsteadySince: TimeInterval?
    private var movedEnough = false

    public init(tuning: ScanRuleTuning) {
        self.tuning = tuning
    }

    /// A scan ended: the page now in view is the scanned one.
    public mutating func reset() {
        self = PageChangeWatch(tuning: tuning)
    }

    /// One reading. `steady`: the phone is still enough for a photo. Returns
    /// why a new page is taken to be in view ("gone", "picture", "place",
    /// "moved"), or nil.
    public mutating func update(time: TimeInterval, pageSeen: Bool, outline: OutlineReading?,
                                steady: Bool) -> String? {
        if UserDefaults.standard.bool(forKey: "trialNeverAgain") { return nil }
        if UserDefaults.standard.bool(forKey: "trialAlwaysAgain"), !pageSeen { return "gone" }
        if lastTime.map({ time < $0 }) == true { unsteadySince = nil }
        lastTime = time
        if steady {
            unsteadySince = nil
        } else if let since = unsteadySince {
            if time - since >= tuning.rearmMotionSeconds { movedEnough = true }
        } else {
            unsteadySince = time
        }
        guard pageSeen else {
            differentSince = nil
            movedSince = nil
            if let lost = lostSince, time >= lost {
                if time - lost >= tuning.rearmLostSeconds { return "gone" }
            } else {
                lostSince = time
            }
            return nil
        }
        lostSince = nil
        guard let look = Self.look(outline) else { return nil }
        guard let reference else {
            self.reference = look
            return nil
        }
        guard steady else {
            differentSince = nil
            movedSince = nil
            return nil
        }
        if movedEnough { return "moved" }
        if Self.far(look, reference, tuning: tuning) {
            differentSince = nil
            // A new place counts once the outline has settled there.
            if let to = movedTo, let since = movedSince, time >= since,
               !Self.far(look, to, share: tuning.rearmMoveShare / 2, areaChange: tuning.rearmAreaChange / 2) {
                if time - since >= tuning.rearmSettleSeconds { return "place" }
            } else {
                movedTo = look
                movedSince = time
            }
            return nil
        }
        movedSince = nil
        if let difference = PagePicture.difference(look.thumb, reference.thumb),
           difference > tuning.rearmPictureDifference {
            if let since = differentSince, time >= since {
                if time - since >= tuning.rearmPictureSeconds { return "picture" }
            } else {
                differentSince = time
            }
        } else {
            differentSince = nil
        }
        return nil
    }

    private static func look(_ outline: OutlineReading?) -> Look? {
        guard let outline, outline.found, outline.imageCorners.count == 4 else { return nil }
        let c = outline.imageCorners
        let center = CGPoint(x: c.map(\.x).reduce(0, +) / 4, y: c.map(\.y).reduce(0, +) / 4)
        return Look(center: center, area: Double(abs(PageQuad.area(c))), thumb: outline.thumb)
    }

    private static func far(_ a: Look, _ b: Look, tuning: ScanRuleTuning) -> Bool {
        far(a, b, share: tuning.rearmMoveShare, areaChange: tuning.rearmAreaChange)
    }

    private static func far(_ a: Look, _ b: Look, share: Double, areaChange: Double) -> Bool {
        let dx = Double(a.center.x - b.center.x), dy = Double(a.center.y - b.center.y)
        if (dx * dx + dy * dy).squareRoot() > share { return true }
        guard b.area > 0 else { return a.area > 0 }
        return abs(a.area / b.area - 1) > areaChange
    }
}
