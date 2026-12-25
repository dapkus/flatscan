import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Chooses the page's outline on the live scan screen by what each candidate is
/// in the world, not in the picture.
///
/// Vision offers a few four-cornered shapes per camera frame. Most pages are
/// rectangles, and the phone knows its lens and has LiDAR depth, so each shape
/// is lifted into the world: the four corner rays meet a plane fitted to the
/// depth readings inside the shape (not at the corners, whose depth straddles
/// the page's edge). A shape whose world corners are near right angles, whose
/// opposite sides are near equal, whose size is that of paper or an open book,
/// and whose inside lies near the plane, is page-like. One that only looks
/// square in the picture because the phone is tilted is not.
///
/// This is a preference, not a gate on flatness: a curled letter or an open
/// book is not a perfect rectangle in the world, so the tolerances are loose.
/// What it does refuse is a degenerate shape (a corner nearly straight, so it
/// reads as a triangle; corners run together; sides crossing; a shape that
/// fills little of its own enclosing rectangle) and a shape far from a
/// rectangle in the world.
///
/// For the live screen only. The scan's own outline is found again after the
/// photo by the pipeline, which reads none of this.
public enum LiveOutline {
    // MARK: Tuning

    /// The numbers the choice rests on, each named for what it means.
    public struct Tuning: Equatable {
        // Shapes refused before any lifting, in the picture (0…1 each way).
        /// A corner may lie this far outside the picture and still count (Vision
        /// sometimes puts a corner just past the rim of a page cut by it).
        public var cornerBeyondPictureAllowance = 0.05
        /// No side shorter than this share of the picture: corners run together.
        public var minPictureSide = 0.03
        /// No turn at a corner gentler than this sine (about 20°): a nearly
        /// straight corner turns a four-cornered shape into a triangle.
        public var minPictureCornerSine = 0.34
        /// The shape must fill at least this share of its smallest enclosing
        /// rectangle. A rectangle fills all of it, a strong perspective
        /// trapezoid about three quarters, a triangle half.
        public var minFillOfEnclosingRectangle = 0.6

        // Lifting.
        /// Depth is read inside the shape pulled toward its middle by this share
        /// of the way to each corner, keeping clear of the edge, where depth
        /// mixes page and table.
        public var depthInsetShare = 0.8
        /// At most about this many depth readings per shape (cost per frame).
        public var maxDepthSamples = 600
        /// Fewer readings than this inside the shape: no plane is fitted.
        public var minPlaneSamples = 30
        /// Fewer than this: not even a distance is taken from depth.
        public var minDistanceSamples = 8
        /// ARKit's depth confidence: 0 low, 1 medium, 2 high. Low is skipped.
        public var minDepthConfidence: UInt8 = 1
        /// After the first plane fit, readings farther than this many median
        /// misfits (and the floor below) are dropped and the plane fitted again.
        public var trimMedianMultiple = 3.0
        public var trimFloorMeters = 0.004
        /// A plane seen nearer edge-on than this (cosine of about 75°) gives
        /// corner rays that graze it: no plane.
        public var minPlaneFacing = 0.26
        /// With no depth at all, the shape is put this far away facing the
        /// camera, a usual scanning distance. Its size is then not judged.
        public var assumedDistanceMeters = 0.3

        // The world shape. Most pages are rectangles, so the score leans
        // toward one, but it is a prior, not a gate: a page that is honestly
        // not square (a bowed book page, a torn or trimmed sheet) keeps its
        // outline. Corners and sides are judged by a smooth curve,
        // 1 / (1 + (off / half)^steepness): flat near square, steep for the
        // absurd.
        /// How fast the curves fall past their half point.
        public var priorSteepness = 4.0
        /// A corner this many degrees from 90 counts half. Each corner counts,
        /// and the four multiply: a trapezoid of 75° and 105° corners (a bowed
        /// book page) keeps about 0.87, of 65° and 115° about 0.4; a
        /// parallelogram of 60° and 120° about 0.2; a corner of 30° or 150°
        /// (a sliver or a triangle) about 0.1 by itself.
        public var cornerHalfDegrees = 35.0
        /// The shorter of two opposite sides over the longer, worse pair: one
        /// minus it counts half at this. 0.75 keeps 0.9, 0.6 about 0.6, 0.4
        /// about a quarter.
        public var sideShortfallHalf = 0.45
        /// Side lengths of paper or an open book. A till receipt is 57 mm wide
        /// and a business card 51, so 5 cm is the shortest page side; 3 cm is
        /// a strip of something else. An open tabloid or A3 spread is about
        /// 60 cm across, so 70 cm is the longest; a shape a metre long is a
        /// table or a wall.
        public var shortestSideGoodMeters = 0.05
        public var shortestSideBadMeters = 0.03
        public var longestSideGoodMeters = 0.7
        public var longestSideBadMeters = 1.0
        /// The share of depth readings inside the shape near the fitted plane.
        /// A page with what lies around it, or the gap between two objects, is
        /// not one surface.
        public var nearPlaneShareGood = 0.75
        public var nearPlaneShareBad = 0.45
        /// "Near the plane": within this, or within this share of the shape's
        /// mean side if that is more (a book's spread curls up a few cm).
        public var nearPlaneFloorMeters = 0.015
        public var nearPlaneShareOfSide = 0.08
        /// The world shape's fill of its smallest enclosing rectangle on the
        /// plane: one minus it counts half at this. A trapezoid of 75° and
        /// 105° corners fills about 0.8 and keeps 0.9; a near-triangle fills
        /// half and keeps 0.2.
        public var worldFillShortfallHalf = 0.35

        /// Below this a shape is not shown, however it compares with others.
        public var minAcceptableShape = 0.3

        // Choosing among the acceptable.
        /// The larger is preferred: a shape of half the largest acceptable one's
        /// area loses a quarter of its score (one page against the spread).
        public var smallerPenalty = 0.5
        /// Moving away from the outline shown last costs up to this share of the
        /// score, so near-equal shapes do not trade places frame by frame. Less
        /// than what one page loses against the spread, so a spread that comes
        /// into view still takes over from its page.
        public var movePenalty = 0.2
        /// Corner moves (share of the picture) under this are steady; from it
        /// up to `moveFull` the penalty grows to its whole.
        public var moveSteady = 0.03
        public var moveFull = 0.15

        // Something on the page.
        /// A shape lying on the outline followed (at least `insideOverlapShare`
        /// of its own area inside it; Vision's two finders put the same edge a
        /// few percent of the picture apart, and one page of a spread may
        /// stand a little past the spread's own outline) and smaller than
        /// `insideAreaShare` of it in the world (not in the picture: the page
        /// itself seen from farther off is smaller there too) is taken for something printed or lying on
        /// the page (a photo, a table, a card, one page of the spread): while
        /// the page itself passed within `insideHoldSeconds`, the page's
        /// outline stands and counts as seen.
        public var insideOverlapShare = 0.8
        public var insideAreaShare = 0.8
        public var insideHoldSeconds = 1.5

        // The outline over time: a page does not teleport.
        /// A shape each of whose corners lies within this share of the picture
        /// of the outline followed is that outline seen again; one farther off
        /// is another shape.
        public var sameOutlineMove = 0.12
        /// The outline shown moves this share of the way to the outline seen
        /// again, at each reading.
        public var followShare = 0.6
        /// Another shape takes the place of the outline followed only once it
        /// has been the reading's best at this many readings, each within
        /// `rivalGapSeconds` of the one before (Vision offers a book's spread
        /// at some readings and not at others), and the outline followed has
        /// not beaten it in between: a shape offered once is not followed.
        public var rivalReadings = 2
        public var rivalGapSeconds = 0.5

        // The two pages of an open book.
        /// Vision often offers each page of an open book as a shape of its
        /// own and the spread as none, or as one whose corner sits on the
        /// gutter. Two shapes that pass, side by side, are taken for the two
        /// pages, and the outline round both is put up as one more shape
        /// (`LiveOutline.spreads`): when two neighbouring corners of the one
        /// lie within `sharedCornerGap` of the picture of two neighbouring
        /// corners of the other (they meet along a whole side, the gutter),
        /// the smaller is at least `pagesAlikeArea` of the larger in the
        /// world (two pages of one book, not a sheet beside a card), and
        /// neither lies on the other by more than `pagesMostOverlap` of its
        /// area. On the dev logs the two pages of a book meet within 0.086 of
        /// the picture at most (a bowed page's far corner), and no other two
        /// shapes alike in size come nearer than 0.11.
        public var sharedCornerGap = 0.09
        public var pagesAlikeArea = 0.6
        public var pagesMostOverlap = 0.2
        /// The outline followed is "part of a larger shape" of the last
        /// moments (`LiveOutlineTracker.partOfLarger`) when it is under this
        /// share of that shape's size in the world: one page is half its
        /// spread; a page block inside its covers is about 0.8 and is not.
        public var partAreaShare = 0.65

        public init() {}
    }

    // MARK: Inputs

    /// The camera for one frame: its lens on a raster, and the depth on the
    /// same raster when there is depth. The picture's unit square (0…1 from its
    /// top-left) covers the raster.
    public struct Camera {
        public var intrinsics: Intrinsics
        public var width: Int
        public var height: Int
        /// Metres along the camera's axis, `width × height`, row by row.
        public var depth: [Float]?
        /// ARKit's confidence for each depth reading, same size, or nil.
        public var confidence: [UInt8]?

        public init(intrinsics: Intrinsics, width: Int, height: Int,
                    depth: [Float]? = nil, confidence: [UInt8]? = nil) {
            self.intrinsics = intrinsics
            self.width = width
            self.height = height
            self.depth = depth
            self.confidence = confidence
        }

        /// Pixel index of a unit point (pixel centres at index + ½).
        func pixel(_ p: Vec2) -> Vec2 {
            Vec2(p.x * Double(width) - 0.5, p.y * Double(height) - 0.5)
        }

        /// The ray through a unit point, with z = 1.
        func ray(_ p: Vec2) -> Vec3 {
            let q = pixel(p)
            return intrinsics.ray(u: q.x, v: q.y)
        }
    }

    /// Where the world corners came from.
    public enum Source: String, Equatable {
        /// Corner rays met a plane fitted to depth inside the shape.
        case depthPlane
        /// Too little depth for a plane: the shape faces the camera at the
        /// readings' median distance.
        case depthDistance
        /// No depth: facing the camera at an assumed distance.
        case pictureOnly
    }

    /// One candidate judged.
    public struct Judged: Equatable {
        public var corners: [Vec2]
        /// Why the shape was refused outright, or nil.
        public var fault: String?
        public var source: Source?
        /// World corners, metres, in the camera's frame.
        public var world: [Vec3] = []
        public var worstCornerDegrees = 0.0
        public var worstSideRatio = 1.0
        public var shortestSideMeters = 0.0
        public var longestSideMeters = 0.0
        public var areaSquareMeters = 0.0
        public var nearPlaneShare: Double?
        public var worldFill = 1.0
        /// The product of the terms, 0…1.
        public var shape = 0.0
        public var acceptable = false
        /// For the outline round two shapes taken for the pages of an open
        /// book (`LiveOutline.spreads`): which two, by their place among the
        /// reading's shapes. Nil for a shape Vision offered.
        public var unionOf: [Int]?
    }

    /// The frame's choice.
    public struct Choice: Equatable {
        public var judged: [Judged]
        /// Selection scores (shape, size preference and steadiness), one per candidate.
        public var scores: [Double]
        /// The chosen candidate, if any is acceptable. From LiveOutlineTracker:
        /// the candidate the outline was taken from at this reading, nil when
        /// the outline stood without one or there is none.
        public var chosen: Int?
        /// Its corners, turned to start at the corner nearest the first corner
        /// of the outline shown last (so smoothing pairs like with like). From
        /// LiveOutlineTracker: the outline followed, when it was seen or held
        /// at this reading.
        public var corners: [Vec2]?
        /// Only shapes on the outline followed were offered and were taken for
        /// something on the page: `corners` are the followed outline's, and
        /// `chosen` is nil. Set by LiveOutlineTracker.
        public var keptOuter = false
        /// Another shape was the reading's best, not for long enough to be
        /// followed yet. Set by LiveOutlineTracker.
        public var rivalSeen = false
        /// The two selection terms behind `scores`, one per candidate (1 for
        /// one not acceptable): the size preference and the steadiness. For
        /// the outline log only; nothing chooses by them here.
        public var sizeFactors: [Double] = []
        public var moveFactors: [Double] = []
    }

    // MARK: Choosing

    /// Judges every candidate (corners 0…1 from the picture's top-left, in
    /// order round the shape) and chooses the best acceptable one, against
    /// `shown`, the outline shown last frame, if any.
    public static func choose(_ candidates: [[Vec2]], camera: Camera, shown: [Vec2]?,
                              tuning: Tuning = Tuning()) -> Choice {
        choose(judged: candidates.map { judge($0, camera: camera, tuning: tuning) }, shown: shown, tuning: tuning)
    }

    /// The same choice among candidates already judged (from a camera frame,
    /// or read back from an outline log).
    public static func choose(judged: [Judged], shown: [Vec2]?, tuning: Tuning = Tuning()) -> Choice {
        var largest = 0.0
        for item in judged where item.acceptable {
            largest = max(largest, item.areaSquareMeters)
        }
        var scores = [Double](repeating: 0, count: judged.count)
        var sizeFactors = [Double](repeating: 1, count: judged.count)
        var moveFactors = [Double](repeating: 1, count: judged.count)
        var best: Int?
        for index in judged.indices where judged[index].acceptable {
            let item = judged[index]
            let share = largest > 0 ? item.areaSquareMeters / largest : 1
            let sizeFactor = 1 - tuning.smallerPenalty * (1 - min(1, share))
            var moveFactor = 1.0
            if let shown, shown.count == 4 {
                let moved = largestCornerMove(aligned(item.corners, to: shown), shown)
                let grown = rampUp(moved, from: tuning.moveSteady, to: tuning.moveFull)
                moveFactor = 1 - tuning.movePenalty * grown
            }
            let score = item.shape * sizeFactor * moveFactor
            scores[index] = score
            sizeFactors[index] = sizeFactor
            moveFactors[index] = moveFactor
            if best == nil || score > scores[best!] { best = index }
        }
        var corners: [Vec2]?
        if let best {
            let raw = judged[best].corners
            if let shown, shown.count == 4 {
                corners = aligned(raw, to: shown)
            } else {
                corners = raw
            }
        }
        return Choice(judged: judged, scores: scores, chosen: best, corners: corners,
                      sizeFactors: sizeFactors, moveFactors: moveFactors)
    }

    // MARK: The two pages of an open book

    /// The outlines round each two of `judged` that lie side by side as the
    /// two pages of an open book do (Tuning, "The two pages of an open book"),
    /// each as one more shape: its corners the four outer corners of the two,
    /// its world area the sum of theirs, its shape score the lesser of
    /// theirs. Made from what was judged of the two alone, so a recorded
    /// reading gives the same shapes again (LiveOutlineReplay). None where a
    /// shape Vision offered already holds both.
    public static func spreads(among judged: [Judged], tuning: Tuning = Tuning()) -> [Judged] {
        var out: [Judged] = []
        let passing = judged.indices.filter { judged[$0].acceptable && judged[$0].unionOf == nil && judged[$0].corners.count == 4 }
        for (at, first) in passing.enumerated() {
            for second in passing[(at + 1)...] {
                let a = judged[first], b = judged[second]
                let small = min(a.areaSquareMeters, b.areaSquareMeters), large = max(a.areaSquareMeters, b.areaSquareMeters)
                guard large > 0, small >= tuning.pagesAlikeArea * large else { continue }
                guard share(of: a.corners, inside: b.corners) <= tuning.pagesMostOverlap,
                      share(of: b.corners, inside: a.corners) <= tuning.pagesMostOverlap else { continue }
                guard let ring = ringRound(a.corners, b.corners, gap: tuning.sharedCornerGap),
                      pictureFault(ring, tuning: tuning) == nil else { continue }
                // Vision's own shape of the whole, where it passed, is the better drawn.
                let held = judged.contains { whole in
                    whole.acceptable && whole.unionOf == nil
                        && share(of: a.corners, inside: whole.corners) >= tuning.insideOverlapShare
                        && share(of: b.corners, inside: whole.corners) >= tuning.insideOverlapShare
                }
                if held { continue }
                var item = Judged(corners: ring)
                item.source = a.source
                item.areaSquareMeters = a.areaSquareMeters + b.areaSquareMeters
                item.shape = min(a.shape, b.shape)
                item.acceptable = true
                item.unionOf = [first, second]
                out.append(item)
            }
        }
        return out
    }

    /// The four outer corners of two four-cornered shapes that meet along a
    /// whole side (two neighbouring corners of each within `gap` of the
    /// other's), going round; nil when they do not.
    static func ringRound(_ a: [Vec2], _ b: [Vec2], gap: Double) -> [Vec2]? {
        func apart(_ p: Vec2, _ q: Vec2) -> Double { Maths.hypot(p.x - q.x, p.y - q.y) }
        var best: (ring: [Vec2], gap: Double)?
        for i in 0..<4 {
            for j in 0..<4 {
                for way in [1, 3] {
                    // a[i] meets b[j], and a's next corner meets b's neighbour one way round or the other.
                    let widest = max(apart(a[i], b[j]), apart(a[(i + 1) % 4], b[(j + way) % 4]))
                    guard widest <= gap, widest < (best?.gap ?? .infinity) else { continue }
                    let ring = [a[(i + 2) % 4], a[(i + 3) % 4], b[(j + 4 - way) % 4], b[(j + 2 * way) % 4]]
                    best = (ring, widest)
                }
            }
        }
        return best?.ring
    }

    /// Judges one candidate on its own.
    public static func judge(_ corners: [Vec2], camera: Camera, tuning: Tuning = Tuning()) -> Judged {
        var item = Judged(corners: corners)
        if let fault = pictureFault(corners, tuning: tuning) {
            item.fault = fault
            return item
        }
        guard let lifted = lift(corners, camera: camera, tuning: tuning) else {
            item.fault = "seen edge-on in depth"
            return item
        }
        item.source = lifted.source
        item.world = lifted.world
        measure(&item, nearPlaneHits: lifted.distances, tuning: tuning)
        return item
    }

    // MARK: Refusals in the picture

    /// Why a shape is no page in the picture, or nil: wrong count, not finite,
    /// a corner well outside the picture, sides crossing, corners run together,
    /// a corner nearly straight, or a shape filling little of its enclosing
    /// rectangle.
    public static func pictureFault(_ corners: [Vec2], tuning: Tuning = Tuning()) -> String? {
        guard corners.count == 4 else { return "not four corners" }
        guard corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return "not finite" }
        let allowance = tuning.cornerBeyondPictureAllowance
        let low = -allowance
        let high = 1 + allowance
        for p in corners where p.x < low || p.y < low || p.x > high || p.y > high {
            return "corner outside the picture"
        }
        var sign = 0.0
        for index in 0..<4 {
            let a = corners[index]
            let b = corners[(index + 1) % 4]
            let c = corners[(index + 2) % 4]
            let ab = Vec2(b.x - a.x, b.y - a.y)
            let bc = Vec2(c.x - b.x, c.y - b.y)
            let lengthAB = Maths.hypot(ab.x, ab.y)
            let lengthBC = Maths.hypot(bc.x, bc.y)
            if lengthAB < tuning.minPictureSide { return "corners run together" }
            let cross = ab.x * bc.y - ab.y * bc.x
            let sine = cross / max(lengthAB * lengthBC, .leastNonzeroMagnitude)
            if abs(sine) < tuning.minPictureCornerSine { return "a corner nearly straight" }
            let turn: Double = cross > 0 ? 1 : -1
            if sign == 0 {
                sign = turn
            } else if turn != sign {
                return "sides cross or bend inward"
            }
        }
        if fillOfEnclosingRectangle(corners) < tuning.minFillOfEnclosingRectangle {
            return "fills little of its rectangle"
        }
        return nil
    }

    /// A convex polygon's area over that of its smallest enclosing rectangle
    /// (whose one side lies along one of the polygon's sides).
    public static func fillOfEnclosingRectangle(_ corners: [Vec2]) -> Double {
        let area = abs(signedArea(corners))
        var smallest = Double.infinity
        let count = corners.count
        for index in 0..<count {
            let a = corners[index]
            let b = corners[(index + 1) % count]
            let length = Maths.hypot(b.x - a.x, b.y - a.y)
            guard length > 0 else { continue }
            let ux = (b.x - a.x) / length
            let uy = (b.y - a.y) / length
            var minAlong = Double.infinity, maxAlong = -Double.infinity
            var minAcross = Double.infinity, maxAcross = -Double.infinity
            for p in corners {
                let dx = p.x - a.x
                let dy = p.y - a.y
                let along = dx * ux + dy * uy
                let across = dx * uy - dy * ux
                minAlong = min(minAlong, along)
                maxAlong = max(maxAlong, along)
                minAcross = min(minAcross, across)
                maxAcross = max(maxAcross, across)
            }
            let box = (maxAlong - minAlong) * (maxAcross - minAcross)
            smallest = min(smallest, box)
        }
        guard smallest.isFinite, smallest > 0 else { return 0 }
        return area / smallest
    }

    /// The larger of a shape's width and height, as a share of the picture.
    public static func extent(_ corners: [Vec2]) -> Double {
        let xs = corners.map(\.x)
        let ys = corners.map(\.y)
        return max((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    /// Metres in the world to one whole picture, where a shape of this size in the world
    /// fills this much of the picture. Nil when either has no size.
    static func metersPerPicture(_ corners: [Vec2], areaSquareMeters: Double) -> Double? {
        let area = abs(signedArea(corners))
        guard area > 0, areaSquareMeters > 0 else { return nil }
        return (areaSquareMeters / area).squareRoot()
    }

    static func signedArea(_ corners: [Vec2]) -> Double {
        var twice = 0.0
        for index in corners.indices {
            let a = corners[index]
            let b = corners[(index + 1) % corners.count]
            twice += a.x * b.y - b.x * a.y
        }
        return twice / 2
    }

    // MARK: Lifting

    struct Lifted {
        var source: Source
        var world: [Vec3]
        /// Each depth reading's distance from the plane, when there is one.
        var distances: [Double]?
    }

    /// The four corners in the world (the camera's frame, metres).
    static func lift(_ corners: [Vec2], camera: Camera, tuning: Tuning) -> Lifted? {
        let rays = corners.map { camera.ray($0) }
        let samples = depthInside(corners, camera: camera, tuning: tuning)
        if samples.count >= tuning.minPlaneSamples, let plane = robustPlane(samples, tuning: tuning) {
            // Depth enough for a plane, but the corner rays graze it or miss
            // it: what lies inside is no sheet facing the phone (a step
            // between two surfaces fits a steep plane). Not a page.
            guard let world = meet(rays, plane: plane, tuning: tuning) else { return nil }
            let distances = samples.map { abs(plane.signedDistance($0)) }
            return Lifted(source: .depthPlane, world: world, distances: distances)
        }
        if samples.count >= tuning.minDistanceSamples {
            let distance = median(samples.map(\.z))
            return Lifted(source: .depthDistance, world: rays.map { $0 * distance }, distances: nil)
        }
        let distance = tuning.assumedDistanceMeters
        return Lifted(source: .pictureOnly, world: rays.map { $0 * distance }, distances: nil)
    }

    /// Depth readings inside the shape pulled in toward its middle, lifted
    /// into the camera's frame.
    static func depthInside(_ corners: [Vec2], camera: Camera, tuning: Tuning) -> [Vec3] {
        guard let depth = camera.depth, depth.count == camera.width * camera.height,
              camera.width > 1, camera.height > 1 else { return [] }
        let middle = Vec2(corners.map(\.x).reduce(0, +) / 4, corners.map(\.y).reduce(0, +) / 4)
        let inset = tuning.depthInsetShare
        let inner = corners.map { Vec2(middle.x + (($0.x - middle.x) * inset), middle.y + (($0.y - middle.y) * inset)) }
        let pixels = inner.map { camera.pixel($0) }
        let minU = max(0, Int(floor(pixels.map(\.x).min() ?? 0)))
        let maxU = min(camera.width - 1, Int(ceil(pixels.map(\.x).max() ?? 0)))
        let minV = max(0, Int(floor(pixels.map(\.y).min() ?? 0)))
        let maxV = min(camera.height - 1, Int(ceil(pixels.map(\.y).max() ?? 0)))
        guard maxU >= minU, maxV >= minV else { return [] }
        let boxPixels = Double((maxU - minU + 1) * (maxV - minV + 1))
        let stride = max(1, Int((boxPixels / Double(tuning.maxDepthSamples)).squareRoot().rounded(.up)))
        let orientation: Double = signedArea(pixels) > 0 ? 1 : -1
        var points: [Vec3] = []
        points.reserveCapacity(tuning.maxDepthSamples * 2)
        var v = minV
        while v <= maxV {
            var u = minU
            while u <= maxU {
                let index = v * camera.width + u
                let here = Vec2(Double(u), Double(v))
                if inside(here, pixels, orientation: orientation), let point = reading(index, u, v, depth, camera, tuning) {
                    points.append(point)
                }
                u += stride
            }
            v += stride
        }
        return points
    }

    private static func reading(_ index: Int, _ u: Int, _ v: Int, _ depth: [Float],
                                _ camera: Camera, _ tuning: Tuning) -> Vec3? {
        let value = depth[index]
        guard isValidDepth(value) else { return nil }
        if let confidence = camera.confidence, confidence.count == depth.count,
           confidence[index] < tuning.minDepthConfidence { return nil }
        return camera.intrinsics.lift(u: Double(u), v: Double(v), depth: Double(value))
    }

    private static func inside(_ p: Vec2, _ quad: [Vec2], orientation: Double) -> Bool {
        for index in 0..<quad.count {
            let a = quad[index]
            let b = quad[(index + 1) % quad.count]
            let cross = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
            if cross * orientation < 0 { return false }
        }
        return true
    }

    /// A least-squares plane, fitted again without the readings far off it.
    static func robustPlane(_ points: [Vec3], tuning: Tuning) -> Plane? {
        guard let first = fitPlane(points) else { return nil }
        let misfits = points.map { abs(first.signedDistance($0)) }
        let limit = max(tuning.trimFloorMeters, tuning.trimMedianMultiple * median(misfits))
        var kept: [Vec3] = []
        kept.reserveCapacity(points.count)
        for (point, misfit) in zip(points, misfits) where misfit <= limit {
            kept.append(point)
        }
        guard kept.count >= tuning.minPlaneSamples, let plane = fitPlane(kept) else { return first }
        return plane
    }

    /// Where the corner rays (from the camera at the origin) meet the plane.
    static func meet(_ rays: [Vec3], plane: Plane, tuning: Tuning) -> [Vec3]? {
        var world: [Vec3] = []
        for ray in rays {
            let along = plane.normal.dot(ray.normalized)
            guard abs(along) >= tuning.minPlaneFacing else { return nil }
            let t = -plane.d / plane.normal.dot(ray)
            guard t.isFinite, t > 0 else { return nil }
            world.append(ray * t)
        }
        return world
    }

    // MARK: The world shape

    static func measure(_ item: inout Judged, nearPlaneHits distances: [Double]?, tuning: Tuning) {
        let world = item.world
        var sides: [Double] = []
        var worstCorner = 0.0
        var cornerPrior = 1.0
        for index in 0..<4 {
            let previous = world[(index + 3) % 4]
            let here = world[index]
            let next = world[(index + 1) % 4]
            let toNext = next - here
            let toPrevious = previous - here
            sides.append(toNext.length)
            let denominator = max(toNext.length * toPrevious.length, .leastNonzeroMagnitude)
            let cosine = max(-1, min(1, toNext.dot(toPrevious) / denominator))
            let degrees = Maths.acos(cosine) * 180 / .pi
            let off = abs(degrees - 90)
            worstCorner = max(worstCorner, off)
            cornerPrior *= soft(off, half: tuning.cornerHalfDegrees, steepness: tuning.priorSteepness)
        }
        let ratioA = min(sides[0], sides[2]) / max(sides[0], sides[2], .leastNonzeroMagnitude)
        let ratioB = min(sides[1], sides[3]) / max(sides[1], sides[3], .leastNonzeroMagnitude)
        item.worstCornerDegrees = worstCorner
        item.worstSideRatio = min(ratioA, ratioB)
        item.shortestSideMeters = sides.min() ?? 0
        item.longestSideMeters = sides.max() ?? 0
        let flat = onPlane(world)
        item.areaSquareMeters = abs(signedArea(flat))
        item.worldFill = fillOfEnclosingRectangle(flat)

        var shape = cornerPrior
        shape *= soft(1 - item.worstSideRatio, half: tuning.sideShortfallHalf, steepness: tuning.priorSteepness)
        shape *= soft(1 - item.worldFill, half: tuning.worldFillShortfallHalf, steepness: tuning.priorSteepness)
        if item.source != .pictureOnly {
            let shortest = rampUpTo(item.shortestSideMeters, bad: tuning.shortestSideBadMeters,
                                    good: tuning.shortestSideGoodMeters)
            let longest = rampDown(item.longestSideMeters, from: tuning.longestSideGoodMeters,
                                   to: tuning.longestSideBadMeters)
            shape *= shortest * longest
        }
        if let distances, !distances.isEmpty {
            let meanSide = sides.reduce(0, +) / 4
            let band = max(tuning.nearPlaneFloorMeters, tuning.nearPlaneShareOfSide * meanSide)
            let near = distances.filter { $0 <= band }.count
            let share = Double(near) / Double(distances.count)
            item.nearPlaneShare = share
            shape *= rampUpTo(share, bad: tuning.nearPlaneShareBad, good: tuning.nearPlaneShareGood)
        }
        item.shape = shape
        item.acceptable = shape >= tuning.minAcceptableShape
    }

    /// Four world corners laid flat on their own best plane, in metres.
    static func onPlane(_ world: [Vec3]) -> [Vec2] {
        let middle = (world[0] + world[1] + world[2] + world[3]) / 4
        let normal = ((world[2] - world[0]).cross(world[3] - world[1])).normalized
        let e1 = (world[1] - world[0]).normalized
        let e2 = normal.cross(e1).normalized
        return world.map {
            let q = $0 - middle
            return Vec2(q.dot(e1), q.dot(e2))
        }
    }

    /// The share of `inner`'s area that lies inside `outer` (both convex,
    /// 0…1 of the picture).
    public static func share(of inner: [Vec2], inside outer: [Vec2]) -> Double {
        guard inner.count == 4, outer.count == 4 else { return 0 }
        let whole = abs(signedArea(inner))
        guard whole > 0 else { return 0 }
        // Sutherland–Hodgman: `inner` cut by each side of `outer` in turn.
        let orientation: Double = signedArea(outer) > 0 ? 1 : -1
        var kept = inner
        for index in 0..<4 {
            let a = outer[index]
            let b = outer[(index + 1) % 4]
            func side(_ p: Vec2) -> Double {
                ((b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)) * orientation
            }
            var next: [Vec2] = []
            for at in kept.indices {
                let p = kept[at]
                let q = kept[(at + 1) % kept.count]
                let sideP = side(p)
                let sideQ = side(q)
                if sideP >= 0 { next.append(p) }
                if (sideP >= 0) != (sideQ >= 0) {
                    let t = sideP / (sideP - sideQ)
                    next.append(Vec2(p.x + t * (q.x - p.x), p.y + t * (q.y - p.y)))
                }
            }
            kept = next
            if kept.count < 3 { return 0 }
        }
        return min(1, abs(signedArea(kept)) / whole)
    }

    // MARK: Steadiness

    /// `corners` turned round (the same shape, the first corner changed) to
    /// lie closest to `reference`, corner by corner.
    public static func aligned(_ corners: [Vec2], to reference: [Vec2]) -> [Vec2] {
        guard corners.count == 4, reference.count == 4 else { return corners }
        var best = corners
        var bestMove = Double.infinity
        for shift in 0..<4 {
            let turned = (0..<4).map { corners[($0 + shift) % 4] }
            let move = largestCornerMove(turned, reference)
            if move < bestMove {
                bestMove = move
                best = turned
            }
        }
        return best
    }

    /// The largest distance between matching corners.
    public static func largestCornerMove(_ a: [Vec2], _ b: [Vec2]) -> Double {
        var largest = 0.0
        for (p, q) in zip(a, b) {
            largest = max(largest, Maths.hypot(p.x - q.x, p.y - q.y))
        }
        return largest
    }

    // MARK: Ramps

    /// 1 at no shortfall, a half at `half`, falling steeply past it.
    static func soft(_ off: Double, half: Double, steepness: Double) -> Double {
        guard off.isFinite else { return 0 }
        return 1 / (1 + Maths.pow(max(0, off) / half, steepness))
    }

    /// 1 at or below `from`, 0 at or above `to`.
    static func rampDown(_ value: Double, from good: Double, to bad: Double) -> Double {
        guard value.isFinite else { return 0 }
        if value <= good { return 1 }
        if value >= bad { return 0 }
        return (bad - value) / (bad - good)
    }

    /// 0 at or below `bad`, 1 at or above `good`.
    static func rampUpTo(_ value: Double, bad: Double, good: Double) -> Double {
        guard value.isFinite else { return 0 }
        if value >= good { return 1 }
        if value <= bad { return 0 }
        return (value - bad) / (good - bad)
    }

    /// 0 at or below `from`, 1 at or above `to`.
    static func rampUp(_ value: Double, from start: Double, to end: Double) -> Double {
        1 - rampDown(value, from: start, to: end)
    }
}

/// The live outline over time. A page does not teleport, so one outline is
/// followed from reading to reading: a shape near it is the same outline seen
/// again and the outline shown moves toward it; a shape on it is something on
/// the page and the outline stands; any other shape must be the reading's
/// best more than once before it is followed instead. With nothing acceptable
/// the outline stands a short while, then there is none, and the next
/// acceptable shape is taken at once. Pure; the app's page finder holds one
/// and feeds it what Vision offers, and a recorded log replays through it
/// (LiveOutlineReplay).
public struct LiveOutlineTracker {
    /// An outline is still shown this long after a candidate last passed.
    public var lingerSeconds: Double
    /// An answer older than this no longer counts as "the finder is looking".
    public var freshSeconds: Double
    public var tuning: LiveOutline.Tuning

    /// The corners of the outline followed, as last seen (0…1 of the picture), unsmoothed.
    public private(set) var chosen: [Vec2]?
    /// Its area in the world when last seen, square metres.
    public private(set) var chosenAreaSquareMeters = 0.0
    /// The outline to show: the one followed, smoothed from reading to reading.
    public private(set) var shown: [Vec2]?
    public private(set) var lastAnswer: Double?
    public private(set) var lastSeen: Double?
    /// When the outline followed last passed itself (not through a shape on it).
    public private(set) var lastOuterSeen: Double?
    /// Another shape that was a reading's best: where, at how many readings
    /// running, and when last.
    private var rival: (corners: [Vec2], readings: Int, seen: Double)?
    /// The shapes of the last moments that were followed, or were a
    /// reading's best while another outline was followed: where, how large
    /// in the world, and when (`partOfLarger`).
    private var lately: [(corners: [Vec2], area: Double, seen: Double)] = []
    /// The drawings of the outline followed over the last moments: how far each spans in the
    /// world, metres (its extent in the picture, by its own scale), and when (`extentShare`).
    private var drawings: [(meters: Double, seen: Double)] = []
    /// Every shape of Vision's that passed in the last moments, whichever outline was followed
    /// then: a new outline taken starts with the drawings of it already seen (`take`).
    private var passed: [(corners: [Vec2], area: Double, seen: Double)] = []
    /// The outline followed was last seen as a shape made here (the outline
    /// round two pages, `LiveOutline.spreads`), not as a shape of Vision's.
    private var followedIsMade = false

    /// The app's values: the outline stands 0.45 s after a shape last passed
    /// (two readings missed, at six a second), and the finder counts as
    /// looking for 0.8 s after its last answer.
    public init(lingerSeconds: Double = 0.45, freshSeconds: Double = 0.8, tuning: LiveOutline.Tuning = .init()) {
        self.lingerSeconds = lingerSeconds
        self.freshSeconds = freshSeconds
        self.tuning = tuning
    }

    public mutating func reset() {
        chosen = nil
        chosenAreaSquareMeters = 0
        shown = nil
        lastAnswer = nil
        lastSeen = nil
        lastOuterSeen = nil
        rival = nil
        lately = []
        drawings = []
        passed = []
        followedIsMade = false
    }

    /// One frame's candidates (possibly none). Returns the frame's choice.
    @discardableResult
    public mutating func offer(_ candidates: [[Vec2]], camera: LiveOutline.Camera, at time: Double) -> LiveOutline.Choice {
        offer(judged: candidates.map { LiveOutline.judge($0, camera: camera, tuning: tuning) }, at: time)
    }

    /// One reading's candidates, already judged.
    @discardableResult
    public mutating func offer(judged offered: [LiveOutline.Judged], at time: Double) -> LiveOutline.Choice {
        // The two pages of an open book, where Vision gave each and not the spread: the outline round both.
        let judged = offered + LiveOutline.spreads(among: offered, tuning: tuning)
        lately.removeAll { time - $0.seen > tuning.insideHoldSeconds || time < $0.seen }
        drawings.removeAll { time - $0.seen > tuning.insideHoldSeconds || time < $0.seen }
        passed.removeAll { time - $0.seen > tuning.insideHoldSeconds || time < $0.seen }
        for shape in offered where shape.acceptable {
            passed.append((shape.corners, shape.areaSquareMeters, time))
        }
        let followed = showing(at: time) ? chosen : nil
        if followed == nil { rival = nil }
        var choice = LiveOutline.choose(judged: judged, shown: followed, tuning: tuning)
        lastAnswer = time
        guard let bestCorners = choice.corners else { return choice }
        guard let followed else {
            // No outline stands: the best shape is taken at once.
            take(bestCorners, area: choice.chosen.map { judged[$0].areaSquareMeters } ?? 0,
                 made: choice.chosen.map { judged[$0].unionOf != nil } ?? false, at: time)
            noteDrawings(offered, at: time)
            return choice
        }
        // The outline followed seen again, and the best of the other shapes
        // that are not something on it.
        var mine: Int?
        var challenger: Int?
        for index in judged.indices where judged[index].acceptable {
            let corners = judged[index].corners
            let moved = LiveOutline.largestCornerMove(LiveOutline.aligned(corners, to: followed), followed)
            if moved <= tuning.sameOutlineMove {
                // The outline round two pages is rougher than a shape of Vision's (each page's own
                // corners). Where Vision's shape is the one followed and passed lately, the two
                // pages are something on it and it stands where it is; the made shape is followed
                // once Vision's has not passed for `insideHoldSeconds`, or was never there.
                if judged[index].unionOf != nil, !followedIsMade,
                   let lastOuterSeen, time - lastOuterSeen <= tuning.insideHoldSeconds {
                    // Not followed, but seen: should one page be taken next, it is part of this.
                    lately.append((corners, judged[index].areaSquareMeters, time))
                    continue
                }
                // Of two shapes that are both the outline followed, the nearer in shape and place:
                // the larger is preferred among different outlines, not between two drawings of one.
                func near(_ at: Int) -> Double { judged[at].shape * choice.moveFactors[at] }
                if mine == nil || near(index) > near(mine!) { mine = index }
            } else if !isOnThePage(judged[index], shown: followed, at: time) {
                if challenger == nil || choice.scores[index] > choice.scores[challenger!] { challenger = index }
            }
        }
        if let other = challenger, let mine, choice.scores[other] <= choice.scores[mine] {
            // The outline followed is the better of the two: the other starts over.
            challenger = nil
            rival = nil
        }
        if let other = challenger {
            let corners = judged[other].corners
            if let known = rival, time - known.seen <= tuning.rivalGapSeconds,
               LiveOutline.largestCornerMove(LiveOutline.aligned(corners, to: known.corners), known.corners)
                <= tuning.sameOutlineMove {
                rival = (corners, known.readings + 1, time)
            } else {
                rival = (corners, 1, time)
            }
            lately.append((corners, judged[other].areaSquareMeters, time))
            if let known = rival, known.readings >= tuning.rivalReadings {
                take(LiveOutline.aligned(corners, to: followed), area: judged[other].areaSquareMeters,
                     made: judged[other].unionOf != nil, at: time)
                noteDrawings(offered, at: time)
                choice.chosen = other
                choice.corners = chosen
                return choice
            }
            choice.rivalSeen = true
        }
        if let mine {
            follow(LiveOutline.aligned(judged[mine].corners, to: followed), area: judged[mine].areaSquareMeters,
                   made: judged[mine].unionOf != nil, at: time)
            noteDrawings(offered, at: time)
            choice.chosen = mine
            choice.corners = chosen
            return choice
        }
        choice.chosen = nil
        choice.corners = nil
        if challenger == nil {
            // Only shapes on the page: its outline stands and counts as seen.
            choice.keptOuter = true
            choice.corners = followed
            lastSeen = time
        }
        return choice
    }

    /// A new outline: shown where it is, at once.
    private mutating func take(_ corners: [Vec2], area: Double, made: Bool, at time: Double) {
        followedIsMade = made
        chosen = corners
        chosenAreaSquareMeters = area
        shown = corners
        lastSeen = time
        lastOuterSeen = time
        rival = nil
        // Drawings of this outline were on offer before it was taken (as the rival, or before a
        // short loss): what they showed of its size still holds.
        drawings = []
        for shape in passed where isDrawing(shape.corners, of: corners) {
            noteDrawing(shape.corners, area: shape.area, at: shape.seen)
        }
        lately.append((corners, area, time))
    }

    /// The outline just taken or followed, and every shape of Vision's that is that outline
    /// seen again: a book is drawn at its page block by one finder and at its covers by the
    /// other, and the one drawing often cuts a corner off the book.
    private mutating func noteDrawings(_ offered: [LiveOutline.Judged], at time: Double) {
        guard let chosen else { return }
        noteDrawing(chosen, area: chosenAreaSquareMeters, at: time)
        for shape in offered where shape.acceptable && isDrawing(shape.corners, of: chosen) {
            noteDrawing(shape.corners, area: shape.areaSquareMeters, at: time)
        }
    }

    private mutating func noteDrawing(_ corners: [Vec2], area: Double, at time: Double) {
        guard let meters = Self.spanMeters(corners, area: area) else { return }
        drawings.append((meters, time))
    }

    /// How far a shape spans in the world, metres: its extent in the picture, by its own scale.
    private static func spanMeters(_ corners: [Vec2], area: Double) -> Double? {
        guard let scale = LiveOutline.metersPerPicture(corners, areaSquareMeters: area) else { return nil }
        return LiveOutline.extent(corners) * scale
    }

    /// Whether a shape is the outline at `corners` seen again.
    private func isDrawing(_ shape: [Vec2], of corners: [Vec2]) -> Bool {
        LiveOutline.largestCornerMove(LiveOutline.aligned(shape, to: corners), corners) <= tuning.sameOutlineMove
    }

    /// How much of the view the sheet or book spans, by the larger of its width and height:
    /// the widest of the drawings of the outline followed in the last moments
    /// (`insideHoldSeconds`), as large as it would look from where the phone is now, and never
    /// less than the outline shown. Where the outline followed is one page of a spread seen in
    /// those moments (`partOfLarger`), the spread's span counts: it is the book that would be
    /// cut off, not the page. This is what would leave the view first if the phone came
    /// closer, so it, and not whichever drawing is followed, says whether there is room for
    /// "Move closer" (ScanDistance). 0 with no outline.
    public func extentShare(at time: Double) -> Double {
        guard showing(at: time), let shown, let chosen else { return 0 }
        let own = LiveOutline.extent(shown)
        guard let scale = LiveOutline.metersPerPicture(chosen, areaSquareMeters: chosenAreaSquareMeters) else { return own }
        var spans: [Double] = drawings
            .filter { time - $0.seen <= tuning.insideHoldSeconds && time >= $0.seen }
            .map(\.meters)
        for larger in largerShapes(at: time) {
            if let meters = Self.spanMeters(larger.corners, area: larger.area) { spans.append(meters) }
        }
        guard let widest = spans.max() else { return own }
        return max(own, widest / scale)
    }

    /// The outline followed, seen again at `corners` (turned to match it):
    /// the outline shown moves part of the way there.
    private mutating func follow(_ corners: [Vec2], area: Double, made: Bool, at time: Double) {
        followedIsMade = made
        if let before = shown, before.count == corners.count {
            let share = tuning.followShare
            let moved = zip(before, corners).map { old, new in
                Vec2(old.x + (new.x - old.x) * share, old.y + (new.y - old.y) * share)
            }
            // Smoothing must not make a crossed shape of two good ones.
            shown = PageQuad.isUsable(moved.map { CGPoint(x: $0.x, y: $0.y) }) ? moved : corners
        } else {
            shown = corners
        }
        chosen = corners
        chosenAreaSquareMeters = area
        lastSeen = time
        lastOuterSeen = time
        lately.append((corners, area, time))
    }

    /// Whether the outline followed is part of a larger shape of the last
    /// moments (`insideHoldSeconds`): it lies on a shape that was followed
    /// until just now, or that is a reading's best and not yet followed, and
    /// is well smaller than it in the world (one page, with the spread seen
    /// a moment ago). The outline has not settled: a scan should not start
    /// by itself on it (ScanIdle).
    public func partOfLarger(at time: Double) -> Bool {
        !largerShapes(at: time).isEmpty
    }

    /// The shapes of the last moments that the outline followed is part of (`partOfLarger`).
    private func largerShapes(at time: Double) -> [(corners: [Vec2], area: Double, seen: Double)] {
        guard showing(at: time), let chosen else { return [] }
        return lately.filter { larger in
            time - larger.seen <= tuning.insideHoldSeconds && time >= larger.seen
                && chosenAreaSquareMeters < tuning.partAreaShare * larger.area
                && LiveOutline.share(of: chosen, inside: larger.corners) >= tuning.insideOverlapShare
        }
    }

    /// A shape lying on the outline followed and well smaller than it in the
    /// world, while the outline itself passed lately: something on the page.
    /// The page itself seen from farther off also lies inside its old outline
    /// in the picture, but is as large as it was in the world.
    private func isOnThePage(_ shape: LiveOutline.Judged, shown: [Vec2], at time: Double) -> Bool {
        guard let lastOuterSeen, time - lastOuterSeen <= tuning.insideHoldSeconds else { return false }
        guard shape.areaSquareMeters < tuning.insideAreaShare * chosenAreaSquareMeters else { return false }
        return LiveOutline.share(of: shape.corners, inside: shown) >= tuning.insideOverlapShare
    }

    /// Whether the finder has answered recently.
    public func answered(at time: Double) -> Bool {
        guard let lastAnswer else { return false }
        return abs(time - lastAnswer) <= freshSeconds
    }

    /// Whether an acceptable outline stands at `time` (chosen within the linger).
    public func showing(at time: Double) -> Bool {
        guard answered(at: time), let lastSeen, chosen != nil else { return false }
        return abs(time - lastSeen) <= lingerSeconds
    }
}
