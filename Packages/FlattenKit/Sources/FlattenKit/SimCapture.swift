import Foundation

// Simulated captures: what a LiDAR phone would see while a person scans pages,
// made up in code, so that the app can run whole scans in the iOS simulator
// (which has no camera and no depth sensor). Debug simulator builds feed these
// frames through the recorder's own code; nothing here is used on a phone.
//
// A script is a list of moments: the camera away from the page, coming closer,
// held still over it, the page turned in place, a hand passing over. A
// timeline plays it, holding a moment until the app has finished a given
// number of scans where the script says so. The scene is a table with one
// page on it, or an open book, drawn here: white paper with dark bars where
// lines of print go, in a layout that differs from page to page. Nothing is a
// photograph, and nothing here knows the printed test sheets.
//
// Coordinates. The scene's world has the table at z = 0 and z up; the page
// lies centred on the origin, its top edge toward +y. Cameras are the capture
// format's (+x right, +y down, +z forward in the picture as the sensor gives
// it). The sensor's picture is landscape; the portrait view turns it a quarter
// turn clockwise, as ARKit's displayTransform does (`viewPoint`).

public enum SimCapture {
    // The video frames, the photos and the depth maps share one field of view,
    // as ARKit's do. The photo is a third of the width of a real one (1920, not
    // 4032) so that it can be drawn quickly in a debug build.
    public static let videoWidth = 640
    public static let videoHeight = 480
    public static let stillWidth = 1920
    public static let stillHeight = 1440
    public static let depthWidth = 256
    public static let depthHeight = 192
    public static let stillIntrinsics = Intrinsics(fx: 1450, fy: 1450, cx: 960, cy: 720)
    public static let videoIntrinsics = stillIntrinsics.scaled(fromWidth: Double(stillWidth), height: Double(stillHeight),
                                                               toWidth: Double(videoWidth), height: Double(videoHeight))
    public static let depthIntrinsics = stillIntrinsics.scaled(fromWidth: Double(stillWidth), height: Double(stillHeight),
                                                               toWidth: Double(depthWidth), height: Double(depthHeight))
    public static let exposureSeconds = 1.0 / 60
    /// The page: US Letter, meters.
    public static let pageWidth = 0.2159
    public static let pageLength = 0.2794

    /// The open book: each of its two pages, meters. The gutter runs along y at x = 0.
    public static let bookPageWidth = 0.128
    public static let bookPageLength = 0.190
    /// How high the book's paper lies over the table at x: it dips into the
    /// gutter, is highest `bookCrestAt` from it and falls away to the outer edge.
    static let bookCrest = 0.008
    static let bookCrestAt = 0.025
    static func bookHeight(_ x: Double) -> Double {
        let s = abs(x) / bookCrestAt
        return bookCrest * s * Maths.exp(1 - s)
    }

    /// A point of the sensor's picture (0…1 each way from its top-left) in the
    /// portrait camera view (0…1 from its top-left): what ARKit's
    /// `displayTransform(for: .portrait, …)` does for the back camera.
    public static func viewPoint(_ p: Vec2) -> Vec2 { Vec2(1 - p.y, p.x) }

    /// ARKit's camera transform for a camera at `pose` (capture-format camera to
    /// the scene's world). ARKit's camera has +y up and +z toward the viewer,
    /// and its world has +y up: the scene's (x, y, z) is ARKit's (x, z, −y).
    /// The capture format's cameraToWorld made from it (arkit · diag(1, −1, −1))
    /// is the pose in ARKit's world.
    public static func arkitTransform(_ pose: Mat4) -> Mat4 {
        let toARKitWorld = Mat4(r: Mat3(1, 0, 0, 0, 0, 1, 0, -1, 0), t: .zero)
        let flipYZ = Mat4(r: Mat3(1, 0, 0, 0, -1, 0, 0, 0, -1), t: .zero)
        return toARKitWorld * pose * flipYZ
    }

    /// The hand's small, steady tremor: a camera held "still" still moves a
    /// little. Under a millimetre and a few hundredths of a degree, so a photo
    /// is not smeared by it.
    public static func tremor(at time: Double) -> Mat4 {
        let tau = 2 * Double.pi
        let t = Vec3(0.00025 * Maths.sin(tau * 2.3 * time), 0.0002 * Maths.sin(tau * 3.1 * time + 1),
                     0.00015 * Maths.sin(tau * 1.7 * time + 2))
        let degrees = Double.pi / 180
        let r = Mat3.rotation(Vec3(0.03 * degrees * Maths.sin(tau * 1.9 * time), 0.03 * degrees * Maths.sin(tau * 2.7 * time + 0.5), 0))
        return Mat4(r: r, t: t)
    }
}

/// A scan held still at one moment, as the app's recorder would write it from
/// the simulated frames: the depth readings with the video's intrinsics and
/// ARKit's pose in the capture format, and one photo. For tests: the app
/// flattens what its recorder wrote, and this is the same thing in memory.
public struct SimRecordedCapture {
    public var manifest: CaptureManifest
    public var depth: [Int: [Float]]
    public var confidence: [UInt8]
    public var still: RGB8Image
}

extension SimCapture {
    /// The capture format's camera-to-world, row-major, from ARKit's transform
    /// (as the app's Geometry.cameraToWorldRowMajor makes it).
    public static func formatPose(arkit: Mat4) -> [Double] {
        (arkit * Mat4(r: Mat3(1, 0, 0, 0, -1, 0, 0, 0, -1), t: .zero)).rowMajor
    }

    /// `frames` depth readings 1/30 s apart from `start` seconds, the photo
    /// taken at the middle one. The reported pose carries the hand's tremor;
    /// the picture and the depth are drawn from the steady pose, as the
    /// player draws them.
    public static func recorded(scene: SimScene, moment: SimMoment, frames: Int, start: Double) -> SimRecordedCapture {
        let base = moment.view.pose
        var records: [DepthFrameRecord] = []
        var depth: [Int: [Float]] = [:]
        for i in 0..<frames {
            let t = start + Double(i) / 30
            let pose = base * tremor(at: t)
            records.append(DepthFrameRecord(index: i, timestamp: t, depthFile: String(format: "depth_%04d.bin", i),
                                            confidenceFile: String(format: "confidence_%04d.bin", i),
                                            depthWidth: depthWidth, depthHeight: depthHeight,
                                            intrinsics: videoIntrinsics.rowMajor,
                                            intrinsicsReferenceWidth: videoWidth, intrinsicsReferenceHeight: videoHeight,
                                            cameraToWorld: formatPose(arkit: arkitTransform(pose)), trackingState: "normal"))
            // Drawn anew each frame, as the player draws it: the noise differs.
            depth[i] = scene.renderDepth(moment, pose: base, intrinsics: depthIntrinsics,
                                         width: depthWidth, height: depthHeight, seed: UInt64(i + 1))
        }
        let meters = depth[0] ?? []
        let tStill = start + Double(frames / 2) / 30
        let stillPose = base * tremor(at: tStill)
        let still = StillRecord(index: 0, timestamp: tStill, imageFile: "still_0000.jpg",
                                imageWidth: stillWidth, imageHeight: stillHeight,
                                intrinsics: stillIntrinsics.rowMajor,
                                intrinsicsReferenceWidth: stillWidth, intrinsicsReferenceHeight: stillHeight,
                                cameraToWorld: formatPose(arkit: arkitTransform(stillPose)))
        var manifest = CaptureManifest(source: "arkit", label: "simulated", createdAt: "2026-01-01T00:00:00Z",
                                       deviceModel: "simulator", systemVersion: "0",
                                       depthFrames: records, stills: [still])
        manifest.paper = "Letter"
        let confidence = meters.map { $0 > 0 ? UInt8(2) : 0 }
        let picture = scene.renderRGB(moment, pose: stillPose, intrinsics: stillIntrinsics,
                                      width: stillWidth, height: stillHeight)
        return SimRecordedCapture(manifest: manifest, depth: depth, confidence: confidence, still: picture)
    }
}

// MARK: - Scripts

/// Where the camera is: at `eye`, looking at `target` on the table, turned
/// about its view by `rollDeg`.
public struct SimView: Equatable {
    public var eye: Vec3
    public var target: Vec3
    public var rollDeg: Double

    public init(eye: Vec3, target: Vec3, rollDeg: Double = 0) {
        self.eye = eye
        self.target = target
        self.rollDeg = rollDeg
    }

    /// Looking at (x, y) on the table from `height` above it, tilted `tiltDeg`
    /// toward the person (the camera stands a little toward −y).
    public static func over(x: Double, y: Double, height: Double, tiltDeg: Double = 0, rollDeg: Double = 0) -> SimView {
        let back = height * Maths.tan(tiltDeg * Double.pi / 180)
        return SimView(eye: Vec3(x, y - back, height), target: Vec3(x, y, 0), rollDeg: rollDeg)
    }

    /// Camera to world. With no tilt and no roll the portrait view shows the
    /// page upright: its top edge (+y) at the top of the view.
    public var pose: Mat4 {
        // The sensor's x runs down the portrait view (−y in the world).
        var base = lookAt(eye: eye, target: target, rightHint: Vec3(0, -1, 0))
        if rollDeg != 0 {
            base.r = base.r * Mat3.rotation(axis: Vec3(0, 0, 1), angle: rollDeg * Double.pi / 180)
        }
        return base
    }

    public static func mix(_ a: SimView, _ b: SimView, _ f: Double) -> SimView {
        SimView(eye: a.eye + (b.eye - a.eye) * f, target: a.target + (b.target - a.target) * f,
                rollDeg: a.rollDeg + (b.rollDeg - a.rollDeg) * f)
    }
}

/// What lies on the table at one stretch of a script, beside the page's number.
public enum SimThing: Equatable {
    /// One sheet.
    case sheet
    /// An open book: the page of that number on the left, the next on the right.
    case book
    /// The same with a dark cloth over its right page, or over all of it.
    case bookRightCovered, bookCovered

    var isBook: Bool { self != .sheet }
    /// The cloth lies from here on, along x; nil when there is none.
    var clothFrom: Double? {
        switch self {
        case .sheet, .book: return nil
        case .bookRightCovered: return 0.002
        case .bookCovered: return -.infinity
        }
    }
}

/// One stretch of a script. The camera moves from `from` to `to` over
/// `duration` seconds (easing in and out). With `untilScans`, the stretch
/// does not end before the app has finished that many scans in all.
public struct SimSegment: Equatable {
    public var name: String
    public var duration: Double
    public var from: SimView
    public var to: SimView
    /// Which drawn page lies on the table (0, 1, …), or nil for none.
    public var page: Int?
    /// A hand passes over the page.
    public var hand: Bool
    public var untilScans: Int?
    public var thing: SimThing

    public init(_ name: String, duration: Double, from: SimView, to: SimView? = nil, page: Int?,
                hand: Bool = false, untilScans: Int? = nil, thing: SimThing = .sheet) {
        self.name = name
        self.duration = duration
        self.from = from
        self.to = to ?? from
        self.page = page
        self.hand = hand
        self.untilScans = untilScans
        self.thing = thing
    }
}

public struct SimScript: Equatable {
    public var name: String
    public var segments: [SimSegment]

    public init(name: String, segments: [SimSegment]) {
        self.name = name
        self.segments = segments
    }

    public static func named(_ name: String) -> SimScript? {
        all.first { $0.name == name }
    }

    public static var all: [SimScript] { [twoPages, handOver, swingAway, openBook] }

    /// Away over the empty table, high up.
    static let away = SimView.over(x: 0.55, y: 0, height: 0.70)
    /// Over the page, a little nearer than 28 cm, so it fills the view and the
    /// photo has enough pixels for fine print.
    static let overPage = SimView.over(x: 0.002, y: -0.004, height: 0.27, tiltDeg: 4, rollDeg: 1.5)

    /// A book read page by page: the camera comes over page 1 and is held
    /// there; page 1 is scanned (by itself, with "Start by itself" on); the
    /// page is turned in place; page 2 is scanned. Then it holds.
    public static let twoPages = SimScript(name: "two-pages", segments: [
        SimSegment("no page", duration: 6, from: away, page: 0),
        SimSegment("coming closer", duration: 2.8, from: away, to: overPage, page: 0),
        SimSegment("page 1", duration: 1.5, from: overPage, page: 0, untilScans: 1),
        SimSegment("page 1 scanned", duration: 5, from: overPage, page: 0),
        SimSegment("page 2", duration: 1.5, from: overPage, page: 1, untilScans: 2),
        SimSegment("page 2 scanned", duration: .infinity, from: overPage, page: 1),
    ])

    /// One page scanned, then a hand passes over it and away. The page is the
    /// same: no second scan should start.
    public static let handOver = SimScript(name: "hand-over", segments: [
        SimSegment("coming closer", duration: 2.8, from: away, to: overPage, page: 0),
        SimSegment("page 1", duration: 1.5, from: overPage, page: 0, untilScans: 1),
        SimSegment("page 1 scanned", duration: 3, from: overPage, page: 0),
        SimSegment("hand over the page", duration: 0.35, from: overPage, page: 0, hand: true),
        SimSegment("page 1 again", duration: .infinity, from: overPage, page: 0),
    ])

    /// One page scanned, the camera swung away for two seconds and back: the
    /// same page is scanned again, as the screen says it will be.
    public static let swingAway = SimScript(name: "swing-away", segments: [
        SimSegment("coming closer", duration: 2.8, from: away, to: overPage, page: 0),
        SimSegment("page 1", duration: 1.5, from: overPage, page: 0, untilScans: 1),
        SimSegment("page 1 scanned", duration: 3, from: overPage, page: 0),
        SimSegment("swinging away", duration: 1.2, from: overPage, to: away, page: 0),
        SimSegment("away", duration: 2, from: away, page: 0),
        SimSegment("coming back", duration: 2.8, from: away, to: overPage, page: 0),
        SimSegment("page 1 again", duration: 1.5, from: overPage, page: 0, untilScans: 2),
        SimSegment("done", duration: .infinity, from: overPage, page: 0),
    ])
}

extension SimScript {
    /// Over the open book, near enough that it fills the width of the view.
    static let overBook = SimView.over(x: 0.002, y: -0.003, height: 0.30, tiltDeg: 3, rollDeg: 1)

    /// An open book: the camera comes over it, and as it arrives something dark
    /// passes over the book and lies on the right page a moment longer. The page
    /// finder then sees the left page alone, with the whole book seen a moment
    /// before, as on a phone it now and then does by itself. No scan may start on
    /// that one page. Then the book lies free, and is scanned.
    ///
    /// The times are the rules' own: the outline of the book lapses 0.45 s after it was
    /// last seen, one page held for 0.6 s would start a scan, and the wait for the
    /// spread lasts 1.5 s from when it was last seen (`insideHoldSeconds`).
    public static let openBook = SimScript(name: "open-book", segments: [
        SimSegment("coming closer", duration: 2.8, from: away, to: overBook, page: 0, thing: .book),
        SimSegment("book covered", duration: 0.55, from: overBook, page: 0, thing: .bookCovered),
        SimSegment("one page covered", duration: 0.95, from: overBook, page: 0, thing: .bookRightCovered),
        SimSegment("open book", duration: 1.5, from: overBook, page: 0, untilScans: 1, thing: .book),
        SimSegment("book scanned", duration: .infinity, from: overBook, page: 0, thing: .book),
    ])
}

/// What the scene is at one moment of a script.
public struct SimMoment: Equatable {
    public var segment: Int
    public var name: String
    public var view: SimView
    public var page: Int?
    public var hand: Bool
    public var thing = SimThing.sheet
}

/// Plays a script. Fed the time that passed and how many scans the app has
/// finished; a stretch with `untilScans` holds its last pose until then.
public struct SimTimeline {
    public let script: SimScript
    public private(set) var segment = 0
    /// Seconds into the current segment.
    public private(set) var local = 0.0

    public init(_ script: SimScript) {
        precondition(!script.segments.isEmpty)
        self.script = script
    }

    public mutating func advance(by seconds: Double, scansEnded: Int) {
        local += max(0, seconds)
        while true {
            let s = script.segments[segment]
            if local < s.duration { return }
            if let wanted = s.untilScans, scansEnded < wanted {
                local = s.duration
                return
            }
            if segment == script.segments.count - 1 {
                local = s.duration
                return
            }
            local -= s.duration
            segment += 1
        }
    }

    public var moment: SimMoment {
        let s = script.segments[segment]
        var f = 1.0
        if s.duration.isFinite, s.duration > 0 {
            let x = min(1, max(0, local / s.duration))
            f = x * x * (3 - 2 * x)
        }
        return SimMoment(segment: segment, name: s.name, view: SimView.mix(s.from, s.to, f),
                         page: s.page, hand: s.hand, thing: s.thing)
    }
}

// MARK: - The scene

/// The table, the drawn pages and the hand, and how a camera sees them.
public final class SimScene {
    /// Ink on each page: one byte a cell of `inkCell` meters, 0 paper, 255 ink.
    private let pageInk: [[UInt8]]
    /// The same for the pages of a book, which are smaller.
    private let bookInk: [[UInt8]]
    private let bookColumns: Int
    private let bookRows: Int
    private let inkColumns: Int
    private let inkRows: Int
    public static let inkCell = 0.0002
    /// The table's shade, in cells of `tableCell` meters over ±`tableHalf`.
    private let table: [UInt8]
    private static let tableCell = 0.004
    private static let tableHalf = 1.2
    private let tableSide: Int

    static let paper: (Double, Double, Double) = (226, 224, 218)
    static let ink: (Double, Double, Double) = (38, 38, 46)
    static let skin: (Double, Double, Double) = (196, 146, 118)
    /// The hand: a band of fingers this high above the table, meters.
    static let handHeight = 0.09

    public init(pages: Int = 2) {
        let columns = Int((SimCapture.pageWidth / Self.inkCell).rounded())
        let rows = Int((SimCapture.pageLength / Self.inkCell).rounded())
        inkColumns = columns
        inkRows = rows
        pageInk = (0..<pages).map { SimPageLayout.draw(page: $0, columns: columns, rows: rows, cell: Self.inkCell) }
        let bookColumns = Int((SimCapture.bookPageWidth / Self.inkCell).rounded())
        let bookRows = Int((SimCapture.bookPageLength / Self.inkCell).rounded())
        self.bookColumns = bookColumns
        self.bookRows = bookRows
        bookInk = (0..<2).map { SimPageLayout.drawBookPage($0, columns: bookColumns, rows: bookRows, cell: Self.inkCell) }
        tableSide = Int((2 * Self.tableHalf / Self.tableCell).rounded())
        var rng = SeededRNG(seed: 4242)
        // Soft, low blotches: a dark table, nothing a page finder could take
        // for a sheet.
        let coarse = 24
        let knots = (0..<(coarse + 1) * (coarse + 1)).map { _ in rng.uniform() }
        var shade = [UInt8](repeating: 0, count: tableSide * tableSide)
        for j in 0..<tableSide {
            for i in 0..<tableSide {
                let fx = Double(i) / Double(tableSide) * Double(coarse)
                let fy = Double(j) / Double(tableSide) * Double(coarse)
                let x0 = min(coarse - 1, Int(fx)), y0 = min(coarse - 1, Int(fy))
                let ax = fx - Double(x0), ay = fy - Double(y0)
                let k = { (x: Int, y: Int) in knots[y * (coarse + 1) + x] }
                let v = (k(x0, y0) * (1 - ax) + k(x0 + 1, y0) * ax) * (1 - ay)
                    + (k(x0, y0 + 1) * (1 - ax) + k(x0 + 1, y0 + 1) * ax) * ay
                shade[j * tableSide + i] = UInt8(max(0, min(255, 76 + 8 * v + 3 * rng.uniform())))
            }
        }
        table = shade
    }

    /// The page's corners in a picture taken from `pose` with `intrinsics`,
    /// pixels, going round from its top-left as the page reads: top-left,
    /// top-right, bottom-right, bottom-left. Nil if one is behind the camera.
    public func pageCorners(pose: Mat4, intrinsics k: Intrinsics) -> [Vec2]? {
        let w = SimCapture.pageWidth / 2, l = SimCapture.pageLength / 2
        let toCamera = pose.inverseRigid
        var out: [Vec2] = []
        for corner in [Vec3(-w, l, 0), Vec3(w, l, 0), Vec3(w, -l, 0), Vec3(-w, -l, 0)] {
            guard let p = k.project(toCamera.transformPoint(corner)) else { return nil }
            out.append(p)
        }
        return out
    }

    /// The corners of the book, or of its left or right page alone, in the same
    /// order. Its outer edges and its gutter lie all but flat on the table.
    public func bookCorners(leftPage: Bool = true, rightPage: Bool = true, pose: Mat4, intrinsics k: Intrinsics) -> [Vec2]? {
        let w = SimCapture.bookPageWidth, l = SimCapture.bookPageLength / 2
        let x0 = leftPage ? -w : 0, x1 = rightPage ? w : 0
        let toCamera = pose.inverseRigid
        var out: [Vec2] = []
        for (x, y) in [(x0, l), (x1, l), (x1, -l), (x0, -l)] {
            guard let p = k.project(toCamera.transformPoint(Vec3(x, y, SimCapture.bookHeight(x)))) else { return nil }
            out.append(p)
        }
        return out
    }

    /// The cloth over a book lies this high over the table, meters.
    static let clothHeight = 0.012

    /// Where a ray from (tx, ty, tz) meets the open book, what covers it, or the
    /// table: how far along the ray, and the place. The ray is followed to the
    /// height of the paper where it last was; the paper is never steep enough for
    /// that to miss.
    @inline(__always)
    static func meetsBook(_ thing: SimThing, tx: Double, ty: Double, tz: Double,
                          dx: Double, dy: Double, dz: Double) -> (l: Double, x: Double, y: Double, paper: Bool) {
        if let from = thing.clothFrom {
            let l = (clothHeight - tz) / dz
            if tx + l * dx > from { return (l, tx + l * dx, ty + l * dy, false) }
        }
        var l = -tz / dz
        var x = tx + l * dx
        for _ in 0..<6 {
            guard abs(x) <= SimCapture.bookPageWidth + 0.01 else { break }
            l = (SimCapture.bookHeight(x) - tz) / dz
            x = tx + l * dx
        }
        let y = ty + l * dy
        if abs(x) <= SimCapture.bookPageWidth, abs(y) <= SimCapture.bookPageLength / 2 { return (l, x, y, true) }
        l = -tz / dz
        return (l, tx + l * dx, ty + l * dy, false)
    }

    /// The light on a book's paper at x: the left page ends at the gutter in full
    /// light, and its curl throws a shade on the right page.
    @inline(__always)
    static func bookLight(_ x: Double) -> Double {
        x < 0 ? 1 - 0.06 * Maths.exp(x / 0.006) : 1 - 0.42 * Maths.exp(-x / 0.007)
    }

    /// Draws the picture as the camera's sensor gives it: full-range YCbCr
    /// 4:2:0, the luma plane and the interleaved CbCr plane (BT.601). Each
    /// pixel is read at its centre, with no smoothing, so print has crisp
    /// edges.
    public func renderYCbCr(_ moment: SimMoment, pose: Mat4, intrinsics k: Intrinsics, width: Int, height: Int,
                            luma: UnsafeMutablePointer<UInt8>, lumaStride: Int,
                            chroma: UnsafeMutablePointer<UInt8>, chromaStride: Int) {
        let r = pose.r
        let tx = pose.t.x, ty = pose.t.y, tz = pose.t.z
        let ink: [UInt8]? = moment.page.flatMap { $0 >= 0 && $0 < pageInk.count ? pageInk[$0] : nil }
        let halfW = SimCapture.pageWidth / 2, halfL = SimCapture.pageLength / 2
        let cell = 1 / Self.inkCell
        let columns = inkColumns, rows = inkRows
        let thing = moment.thing
        let isBook = thing.isBook && moment.page != nil
        let bookColumns = self.bookColumns, bookRows = self.bookRows, bookHalf = SimCapture.bookPageLength / 2
        let bookWidth = SimCapture.bookPageWidth
        let tableScale = 1 / Self.tableCell, tableHalf = Self.tableHalf, side = tableSide
        let hand = moment.hand
        let handZ = Self.handHeight
        // The fingers: a band across the page's lower half, from the right.
        let handX0 = -0.02, handY0 = -0.07, handY1 = -0.01
        let left = isBook ? bookInk[0] : [], right = isBook ? bookInk[1] : []
        table.withUnsafeBufferPointer { tablePixels in
            left.withUnsafeBufferPointer { leftPixels in right.withUnsafeBufferPointer { rightPixels in
            (ink ?? []).withUnsafeBufferPointer { inkPixels in
                for v in 0..<height {
                    let cy = (Double(v) + 0.5 - k.cy) / k.fy
                    for u in 0..<width {
                        let cx = (Double(u) + 0.5 - k.cx) / k.fx
                        // The ray in the world.
                        let dx = r.m00 * cx + r.m01 * cy + r.m02
                        let dy = r.m10 * cx + r.m11 * cy + r.m12
                        let dz = r.m20 * cx + r.m21 * cy + r.m22
                        var red = 0.0, green = 0.0, blue = 0.0
                        var done = false
                        if hand, dz < -1e-9 {
                            let lh = (handZ - tz) / dz
                            let hx = tx + lh * dx, hy = ty + lh * dy
                            if lh > 0, hx > handX0, hy > handY0, hy < handY1 {
                                red = Self.skin.0; green = Self.skin.1; blue = Self.skin.2
                                done = true
                            }
                        }
                        if !done, dz < -1e-9 {
                            let l = -tz / dz
                            var px = tx + l * dx, py = ty + l * dy
                            var paper = false
                            if isBook {
                                let met = Self.meetsBook(thing, tx: tx, ty: ty, tz: tz, dx: dx, dy: dy, dz: dz)
                                px = met.x; py = met.y; paper = met.paper
                            }
                            if paper {
                                let column = min(bookColumns - 1, max(0, Int((px < 0 ? px + bookWidth : px) * cell)))
                                let row = min(bookRows - 1, max(0, Int((bookHalf - py) * cell)))
                                let a = Double((px < 0 ? leftPixels : rightPixels)[row * bookColumns + column]) / 255
                                let light = Self.bookLight(px)
                                red = light * (Self.paper.0 + (Self.ink.0 - Self.paper.0) * a)
                                green = light * (Self.paper.1 + (Self.ink.1 - Self.paper.1) * a)
                                blue = light * (Self.paper.2 + (Self.ink.2 - Self.paper.2) * a)
                            } else if !isBook, inkPixels.count > 0, abs(px) <= halfW, abs(py) <= halfL {
                                let column = min(columns - 1, max(0, Int((px + halfW) * cell)))
                                let row = min(rows - 1, max(0, Int((halfL - py) * cell)))
                                let a = Double(inkPixels[row * columns + column]) / 255
                                red = Self.paper.0 + (Self.ink.0 - Self.paper.0) * a
                                green = Self.paper.1 + (Self.ink.1 - Self.paper.1) * a
                                blue = Self.paper.2 + (Self.ink.2 - Self.paper.2) * a
                            } else {
                                let i = min(side - 1, max(0, Int((px + tableHalf) * tableScale)))
                                let j = min(side - 1, max(0, Int((py + tableHalf) * tableScale)))
                                let s = Double(tablePixels[j * side + i])
                                red = s * 1.12; green = s; blue = s * 0.86
                            }
                        }
                        let y = 0.299 * red + 0.587 * green + 0.114 * blue
                        luma[v * lumaStride + u] = UInt8(max(0, min(255, y.rounded())))
                        if v % 2 == 0, u % 2 == 0 {
                            let cb = 128 - 0.168736 * red - 0.331264 * green + 0.5 * blue
                            let cr = 128 + 0.5 * red - 0.418688 * green - 0.081312 * blue
                            let at = (v / 2) * chromaStride + u
                            chroma[at] = UInt8(max(0, min(255, cb.rounded())))
                            chroma[at + 1] = UInt8(max(0, min(255, cr.rounded())))
                        }
                    }
                }
            }
            } }
        }
    }

    /// The luma plane alone, as an array (for tests and thumbnails).
    public func renderLuma(_ moment: SimMoment, pose: Mat4, intrinsics k: Intrinsics,
                           width: Int, height: Int) -> [UInt8] {
        var luma = [UInt8](repeating: 0, count: width * height)
        var chroma = [UInt8](repeating: 0, count: width * ((height + 1) / 2))
        luma.withUnsafeMutableBufferPointer { l in
            chroma.withUnsafeMutableBufferPointer { c in
                renderYCbCr(moment, pose: pose, intrinsics: k, width: width, height: height,
                            luma: l.baseAddress!, lumaStride: width, chroma: c.baseAddress!, chromaStride: width)
            }
        }
        return luma
    }

    /// The picture in RGB, from the same YCbCr the camera gives (BT.601 full
    /// range, chroma shared by each 2 × 2 block), as a photo decodes.
    public func renderRGB(_ moment: SimMoment, pose: Mat4, intrinsics k: Intrinsics,
                          width: Int, height: Int) -> RGB8Image {
        var luma = [UInt8](repeating: 0, count: width * height)
        var chroma = [UInt8](repeating: 0, count: width * ((height + 1) / 2))
        luma.withUnsafeMutableBufferPointer { l in
            chroma.withUnsafeMutableBufferPointer { c in
                renderYCbCr(moment, pose: pose, intrinsics: k, width: width, height: height,
                            luma: l.baseAddress!, lumaStride: width, chroma: c.baseAddress!, chromaStride: width)
            }
        }
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        for v in 0..<height {
            for u in 0..<width {
                let y = Double(luma[v * width + u])
                let at = (v / 2) * width + (u / 2) * 2
                let cb = Double(chroma[at]) - 128, cr = Double(chroma[at + 1]) - 128
                let o = (v * width + u) * 3
                rgb[o] = UInt8(max(0, min(255, (y + 1.402 * cr).rounded())))
                rgb[o + 1] = UInt8(max(0, min(255, (y - 0.344136 * cb - 0.714136 * cr).rounded())))
                rgb[o + 2] = UInt8(max(0, min(255, (y + 1.772 * cb).rounded())))
            }
        }
        return RGB8Image(width: width, height: height, pixels: rgb)!
    }

    /// The depth map (meters along the camera's axis), as LiDAR would give it
    /// if it were clean: the table plane (the page lies flat on it, as thin as
    /// paper) or the open book, the hand above it, and a little noise. Real LiDAR is rougher
    /// than this, and rounder at edges.
    public func renderDepth(_ moment: SimMoment, pose: Mat4, intrinsics k: Intrinsics,
                            width: Int, height: Int, seed: UInt64) -> [Float] {
        var out = [Float](repeating: 0, count: width * height)
        let r = pose.r
        let tx = pose.t.x, ty = pose.t.y, tz = pose.t.z
        let hand = moment.hand
        let handZ = Self.handHeight
        let handX0 = -0.02, handY0 = -0.07, handY1 = -0.01
        let thing = moment.thing
        let isBook = thing.isBook && moment.page != nil
        out.withUnsafeMutableBufferPointer { depth in
            for v in 0..<height {
                let cy = (Double(v) - k.cy) / k.fy
                for u in 0..<width {
                    let cx = (Double(u) - k.cx) / k.fx
                    let dx = r.m00 * cx + r.m01 * cy + r.m02
                    let dy = r.m10 * cx + r.m11 * cy + r.m12
                    let dz = r.m20 * cx + r.m21 * cy + r.m22
                    guard dz < -1e-9 else { continue }
                    var l = -tz / dz
                    if isBook { l = Self.meetsBook(thing, tx: tx, ty: ty, tz: tz, dx: dx, dy: dy, dz: dz).l }
                    if hand {
                        let lh = (handZ - tz) / dz
                        let hx = tx + lh * dx, hy = ty + lh * dy
                        if lh > 0, hx > handX0, hy > handY0, hy < handY1 { l = lh }
                    }
                    guard l > 0 else { continue }
                    // About a millimetre of noise, the same for the same seed.
                    var h = UInt64(truncatingIfNeeded: v &* 7919 &+ u) &+ seed &* 0x9E37_79B9_7F4A_7C15
                    h = (h ^ (h >> 31)) &* 0xBF58_476D_1CE4_E5B9
                    h = (h ^ (h >> 29)) &* 0x94D0_49BB_1331_11EB
                    let noise = (Double((h >> 40) & 0xFFFF) / 65535 - 0.5) * 0.0035
                    depth[v * width + u] = Float(l + noise)
                }
            }
        }
        return out
    }
}

/// The drawn pages: rows of dark bars where lines of words go, headings, a
/// box, a table. Each page has its own layout, so that a page turned in place
/// looks different even as a small thumbnail.
enum SimPageLayout {
    /// A page of the book (0 the left, 1 the right): lines of words between
    /// margins, the inner one wide enough to stop well short of the gutter, with a
    /// heading on the left page and a picture's box on the right.
    static func drawBookPage(_ page: Int, columns: Int, rows: Int, cell: Double) -> [UInt8] {
        var ink = [UInt8](repeating: 0, count: columns * rows)
        let perMM = 0.001 / cell
        func fill(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
            let c0 = max(0, Int(x * perMM)), c1 = min(columns, Int((x + w) * perMM))
            let r0 = max(0, Int(y * perMM)), r1 = min(rows, Int((y + h) * perMM))
            guard c0 < c1, r0 < r1 else { return }
            for row in r0..<r1 { for column in c0..<c1 { ink[row * columns + column] = 255 } }
        }
        var rng = SeededRNG(seed: UInt64(2000 + page))
        let inner = 17.0, outer = 13.0
        let x0 = page == 0 ? outer : inner, x1 = 1000 * SimCapture.bookPageWidth - (page == 0 ? inner : outer)
        func text(_ y: Double, lines: Int) {
            for line in 0..<lines {
                // Both margins even, but for a paragraph's last line.
                let end = line == lines - 1 ? x0 + 0.6 * (x1 - x0) : x1
                var at = x0
                while at < end {
                    let word = 3 + 8 * rng.uniform()
                    let stop = end - (at + word) < 5 ? end : at + word
                    fill(at, y + Double(line) * 5, stop - at, 2.2)
                    at = stop + 1.7
                }
            }
        }
        if page == 0 {
            fill(x0, 16, 62, 6)
            text(30, lines: 9)
            text(80, lines: 7)
            text(120, lines: 10)
        } else {
            text(16, lines: 8)
            fill(x0 + 14, 62, x1 - x0 - 28, 40)
            text(110, lines: 12)
        }
        return ink
    }

    static func draw(page: Int, columns: Int, rows: Int, cell: Double) -> [UInt8] {
        var ink = [UInt8](repeating: 0, count: columns * rows)
        let perMM = 0.001 / cell
        func fill(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ value: UInt8 = 255) {
            let c0 = max(0, Int(x * perMM)), c1 = min(columns, Int((x + w) * perMM))
            let r0 = max(0, Int(y * perMM)), r1 = min(rows, Int((y + h) * perMM))
            guard c0 < c1, r0 < r1 else { return }
            for row in r0..<r1 {
                for column in c0..<c1 { ink[row * columns + column] = value }
            }
        }
        var rng = SeededRNG(seed: UInt64(1000 + page))
        /// Lines of "words" from (x, y), millimetres, `width` wide.
        func text(_ x: Double, _ y: Double, width: Double, lines: Int, pitch: Double = 5.2, last: Double = 0.6) {
            for line in 0..<lines {
                let end = x + width * (line == lines - 1 ? last : 0.92 + 0.08 * rng.uniform())
                var at = x
                while at < end - 3 {
                    let word = min(end - at, 3 + 9 * rng.uniform())
                    fill(at, y + Double(line) * pitch, word, 2.4)
                    at += word + 1.8
                }
            }
        }
        let margin = 22.0
        let inner = 215.9 - 2 * margin
        switch page % 2 {
        case 0:
            // A letter: a dark block for a letterhead, the address, a heading,
            // then paragraphs, then a signature.
            fill(margin, 18, 42, 16)
            text(150, 20, width: 44, lines: 3, pitch: 4.4)
            text(margin, 50, width: 70, lines: 4, last: 0.7)
            fill(margin, 82, 110, 6)
            var y = 98.0
            for paragraph in 0..<4 {
                let lines = [6, 4, 7, 3][paragraph]
                text(margin, y, width: inner, lines: lines)
                y += Double(lines) * 5.2 + 7
            }
            fill(margin + 4, y + 8, 50, 3)
            fill(margin + 10, y + 13, 30, 3)
        default:
            // A form: a heading band across the top, a two-column list, a
            // ruled table and a dark box (a photo) at the bottom right.
            fill(margin, 18, inner, 14)
            text(margin, 42, width: inner / 2 - 6, lines: 8, pitch: 6)
            text(margin + inner / 2 + 6, 42, width: inner / 2 - 6, lines: 8, pitch: 6)
            let top = 100.0, tableHeight = 80.0
            fill(margin, top, inner, 10)
            for line in 0...8 { fill(margin, top + 10 + Double(line) * 8.75, inner, 0.8) }
            for column in 0...4 { fill(margin + Double(column) * inner / 4, top, 0.8, tableHeight) }
            for line in 0..<8 {
                for column in 0..<4 {
                    let w = 8 + 22 * rng.uniform()
                    fill(margin + Double(column) * inner / 4 + 3, top + 13 + Double(line) * 8.75, w, 2.4)
                }
            }
            fill(215.9 - margin - 62, 196, 62, 48)
            text(margin, 198, width: 90, lines: 7, pitch: 5.6)
        }
        return ink
    }
}
