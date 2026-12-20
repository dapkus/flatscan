// Finds the page's outline in the live camera picture, for the screen only.
//
// Vision's document segmentation looks for any sheet of paper, and its
// rectangle finder for a few four-cornered shapes; nothing here knows what is
// printed on them. Each shape is judged by what it is in the world: its
// corners are lifted with the camera's lens and the LiDAR depth inside it, and
// the shape nearest a page-sized rectangle on one surface is shown
// (LiveOutline in FlattenKit). A shape that only looks square because the
// phone is tilted, or a degenerate one (a triangle, crossed sides), is not.
// Where none passes, the last good outline stands briefly and then none: no
// outline, no coaching and no automatic start on a poor shape. The outline is
// drawn over the camera view and tells the scan whether the whole page is in
// view. It is never written into a capture's geometry and the flattener does
// not see it.
//
// The outline is kept, smoothed and measured in the picture as the sensor
// delivers it, whichever way the phone is held. The camera view shows the
// whole picture turned upright, at its own shape, so its share of the view,
// whether it touches the edge and its extent are the same numbers in the view
// as in the picture: the scan rules never depend on how the phone is held.
// The recorder turns the corners into the view as the screen stands when it
// hands them to the screen.
//
// Each reading is also kept, as numbers, in a short log (OutlineLogBook,
// FlattenKit's LiveOutlineLog): the ten seconds before a scan and the scan
// itself go into the capture as liveoutline.json, for study. Corners, world
// sizes and scores only; no pixels.
//
// Called from the ARKit recorder's queue. The Vision work runs on its own
// queue, one picture at a time; a frame that arrives while one is being read
// is skipped. Only the frame's pixel buffer and a copy of its depth are kept
// for that long, never the ARFrame.

import CoreGraphics
import CoreVideo
import FlattenKit
import Foundation
import Vision
import simd

final class PageFinder {
    /// Pictures are read at most this often (about six a second).
    private static let interval: TimeInterval = 0.16
    /// An outline is still shown this long after a shape last passed.
    private static let lingerSeconds: TimeInterval = 0.45
    /// An answer older than this no longer counts as "Vision is looking".
    private static let freshSeconds: TimeInterval = 0.8
    /// Vision's own confidence in the sheet it found.
    private static let minConfidence: VNConfidence = 0.5
    /// The rectangle finder offers at most this many shapes a picture, beside
    /// the document finder's one: a page and the spread it belongs to, the
    /// table, a card on the page.
    private static let rectangleCandidates = 5
    /// A corner that jumps farther than this (share of the view) starts a new
    /// outline; smaller moves are smoothed.
    private static let jumpShare: CGFloat = 0.12
    private static let smoothing: CGFloat = 0.6

    private let work = DispatchQueue(label: "com.flatscan.capture.pagefinder", qos: .userInitiated)
    private let lock = NSLock()
    /// The readings of the last moments, for the capture's liveoutline.json.
    let log = OutlineLogBook()

    // Guarded by `lock`.
    private var enabled = true
    private var busy = false
    private var lastSubmit: TimeInterval = -1
    /// Which shape is shown, judged in the world, and for how long.
    private var tracker = LiveOutlineTracker(lingerSeconds: PageFinder.lingerSeconds,
                                             freshSeconds: PageFinder.freshSeconds)
    /// Counts the times the finder was turned off, so a reading begun before
    /// is not kept after.
    private var generation = 0
    private var outline: PageOutline?
    /// The same sheet's corners in the camera picture as the sensor delivers
    /// it (0…1 from its top-left), as Vision last gave them, not smoothed.
    private var imageCorners: [CGPoint] = []
    /// A small grey picture of what lies inside those corners (PagePicture),
    /// for telling a new page from the one just scanned.
    private var thumb: [UInt8] = []
    /// Document segmentation failed outright once; use plain rectangles.
    /// The simulator starts with rectangles: there document segmentation
    /// gives the same tall band down one side of the view whatever the
    /// picture holds (seen with simulated captures), so its answers say
    /// nothing. Plain rectangles are the phone's own fallback.
    #if targetEnvironment(simulator)
    private var useRectangles = true
    #else
    private var useRectangles = false
    #endif

    func setEnabled(_ value: Bool) {
        lock.lock()
        enabled = value
        if !value {
            outline = nil
            imageCorners = []
            thumb = []
            tracker.reset()
            generation += 1
        }
        lock.unlock()
    }

    /// True when a picture offered now would be read.
    func wantsFrame(at timestamp: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard enabled, !busy else { return false }
        return timestamp - lastSubmit >= Self.interval || timestamp < lastSubmit
    }

    /// Reads one camera picture, with the frame's depth and lens to judge
    /// the shapes found in it. The depth is copied here, on the caller's
    /// queue, so no ARKit buffer but the picture is held.
    func submit(_ pixelBuffer: CVPixelBuffer, depthMap: CVPixelBuffer?, confidenceMap: CVPixelBuffer?,
                intrinsics: simd_float3x3, imageResolution: CGSize, timestamp: TimeInterval) {
        lock.lock()
        guard enabled, !busy else {
            lock.unlock()
            return
        }
        busy = true
        lastSubmit = timestamp
        let rectangles = useRectangles
        let started = generation
        lock.unlock()

        let depth = depthMap.flatMap { PixelBufferTools.copyDepthFloat32($0) }
        let confidence = confidenceMap.flatMap { PixelBufferTools.copyUInt8($0) }
        work.async {
            let found = Self.detect(pixelBuffer, rectangles: rectangles)
            let camera = Self.camera(intrinsics: intrinsics, imageResolution: imageResolution,
                                     depth: depth, confidence: confidence)
            self.lock.lock()
            var tracker = self.tracker
            self.lock.unlock()
            var chosen: [CGPoint]?
            var choice: LiveOutline.Choice?
            if case .quads(let shapes) = found {
                let offered = tracker.offer(shapes.map { $0.corners.map { Vec2(Double($0.x), Double($0.y)) } },
                                            camera: camera, at: timestamp)
                chosen = offered.corners?.map { CGPoint(x: $0.x, y: $0.y) }
                choice = offered
            }
            var thumb: [UInt8] = []
            if let chosen {
                thumb = Self.thumb(pixelBuffer, corners: chosen)
            }
            #if DEBUG && targetEnvironment(simulator)
            SimCaptureFeed.noteFinder(rectangles: rectangles, found: Self.describe(found, chosen: chosen))
            #endif
            self.lock.lock()
            self.busy = false
            guard self.enabled, self.generation == started else {
                self.lock.unlock()
                return
            }
            switch found {
            case .failed:
                // Try the plainer detector from now on.
                self.useRectangles = true
            case .quads:
                // Vision answered. Only a shape that passed in the world is
                // shown; otherwise the last outline stands until it lapses.
                self.tracker = tracker
                if let chosen {
                    self.outline = Self.makeOutline(chosen, after: self.outline)
                    self.imageCorners = chosen
                    self.thumb = thumb
                }
            }
            let showing = tracker.showing(at: timestamp)
            let shown = showing ? self.outline : nil
            self.lock.unlock()
            // The log, off the lock: what Vision offered, how each shape was
            // judged, what was chosen and why, and what the screen shows.
            self.log.addReading(found: found.forLog, choice: choice, showing: showing, shown: shown,
                                rectanglesOnly: rectangles, at: timestamp)
        }
    }

    /// The lens on the depth raster, with the depth, or on the picture's own
    /// raster when the frame has no depth.
    private static func camera(intrinsics: simd_float3x3, imageResolution: CGSize,
                               depth: RasterCopy?,
                               confidence: RasterCopy?) -> LiveOutline.Camera {
        let lens = Intrinsics(fx: Double(intrinsics.columns.0.x), fy: Double(intrinsics.columns.1.y),
                              cx: Double(intrinsics.columns.2.x), cy: Double(intrinsics.columns.2.y))
        let pictureWidth = Double(imageResolution.width)
        let pictureHeight = Double(imageResolution.height)
        guard let depth, depth.width > 1, depth.height > 1,
              depth.data.count == depth.width * depth.height * MemoryLayout<Float32>.size else {
            return LiveOutline.Camera(intrinsics: lens, width: Int(pictureWidth.rounded()),
                                      height: Int(pictureHeight.rounded()))
        }
        let onDepth = lens.scaled(fromWidth: pictureWidth, height: pictureHeight,
                                  toWidth: Double(depth.width), height: Double(depth.height))
        let values: [Float] = depth.data.withUnsafeBytes { Array($0.bindMemory(to: Float32.self)) }
        var levels: [UInt8]?
        if let confidence, confidence.width == depth.width, confidence.height == depth.height,
           confidence.data.count == depth.width * depth.height {
            levels = [UInt8](confidence.data)
        }
        return LiveOutline.Camera(intrinsics: onDepth, width: depth.width, height: depth.height,
                                  depth: values, confidence: levels)
    }

    /// The outline to draw, in the picture as the sensor delivers it (the
    /// recorder turns it into the view), and the reading for the judge, as of
    /// `timestamp`. `reading` is nil when the finder is off or has given no
    /// recent answer.
    func current(at timestamp: TimeInterval) -> (outline: PageOutline?, reading: OutlineReading?) {
        lock.lock()
        defer { lock.unlock() }
        guard enabled, tracker.answered(at: timestamp) else {
            return (nil, nil)
        }
        if let outline, tracker.showing(at: timestamp) {
            // The larger of the outline's width and height: the same share
            // of the view as of the picture, whichever way up the view stands.
            let xs = outline.corners.map(\.x)
            let ys = outline.corners.map(\.y)
            let extent = max((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
            return (outline, OutlineReading(found: true, areaShare: Float(outline.areaShare),
                                            touchesEdge: outline.touchesEdge,
                                            extentShare: Float(extent),
                                            imageCorners: imageCorners, thumb: thumb))
        }
        return (nil, OutlineReading(found: false, areaShare: 0, touchesEdge: false))
    }

    // MARK: Vision

    /// One shape Vision offered: its corners in the picture, 0…1 from its
    /// top-left, in order round it; the request it came from; its confidence.
    struct Shape {
        var corners: [CGPoint]
        var request: String
        var confidence: Double
    }

    private enum Found {
        case failed
        /// The shapes; none when Vision saw nothing.
        case quads([Shape])

        /// For the log: nil when Vision failed.
        var forLog: [Shape]? {
            if case .quads(let shapes) = self { return shapes }
            return nil
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    /// For the simulated session's log: the shape shown, or why none.
    private static func describe(_ found: Found, chosen: [CGPoint]?) -> String {
        switch found {
        case .failed: return "failed"
        case .quads(let all) where all.isEmpty: return "none"
        case .quads(let all):
            guard let chosen else { return "none of \(all.count) passed" }
            // Corners only: the sideways UI test reads them back.
            return chosen.map { String(format: "%.2f,%.2f", $0.x, $0.y) }.joined(separator: " ")
        }
    }
    #endif

    private static func detect(_ pixelBuffer: CVPixelBuffer, rectangles: Bool) -> Found {
        // The picture as the sensor delivers it; the caller's transform turns
        // its coordinates into the view's.
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        let shapes = VNDetectRectanglesRequest()
        shapes.maximumObservations = rectangleCandidates
        shapes.minimumSize = 0.25
        shapes.minimumConfidence = 0.6
        shapes.minimumAspectRatio = 0.2
        shapes.quadratureTolerance = 30
        let document = VNDetectDocumentSegmentationRequest()
        var observations: [(VNRectangleObservation, String)] = []
        do {
            if rectangles {
                try handler.perform([shapes])
            } else {
                try handler.perform([document, shapes])
                observations += (document.results ?? []).map { ($0, "doc") }
            }
            observations += (shapes.results ?? []).map { ($0, "rect") }
        } catch {
            return rectangles ? .quads([]) : .failed
        }
        var quads: [Shape] = []
        for (observation, request) in observations where observation.confidence >= minConfidence {
            // Vision measures from the bottom-left; the picture's own
            // coordinates run from the top-left.
            let corners = [observation.topLeft, observation.topRight,
                           observation.bottomRight, observation.bottomLeft].map {
                CGPoint(x: $0.x, y: 1 - $0.y)
            }
            if corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) {
                quads.append(Shape(corners: corners, request: request, confidence: Double(observation.confidence)))
            }
        }
        return .quads(quads)
    }

    /// The grey picture inside `corners` (0…1 from the picture's top-left),
    /// read from the luma plane of the camera's picture; empty for any other
    /// kind of buffer.
    private static func thumb(_ pixelBuffer: CVPixelBuffer, corners: [CGPoint]) -> [UInt8] {
        guard CVPixelBufferIsPlanar(pixelBuffer), CVPixelBufferGetPlaneCount(pixelBuffer) >= 1 else { return [] }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return [] }
        let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        guard width > 1, height > 1 else { return [] }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        return PagePicture.sample(corners: corners) { x, y in
            let column = min(width - 1, max(0, Int(x * Double(width - 1))))
            let row = min(height - 1, max(0, Int(y * Double(height - 1))))
            return bytes[row * stride + column]
        }
    }

    /// Smooths the corners against the last outline and measures the result,
    /// all in the picture (0…1 each way). A quarter or half turn of the unit
    /// square keeps distances, the area and the margin at the edge, so these
    /// are the view's numbers too.
    private static func makeOutline(_ corners: [CGPoint], after previous: PageOutline?) -> PageOutline {
        var points = corners
        if let previous, previous.corners.count == points.count {
            var jump: CGFloat = 0
            for index in points.indices {
                let dx = points[index].x - previous.corners[index].x
                let dy = points[index].y - previous.corners[index].y
                jump = max(jump, (dx * dx + dy * dy).squareRoot())
            }
            if jump <= jumpShare {
                for index in points.indices {
                    let old = previous.corners[index]
                    points[index] = CGPoint(x: old.x + (points[index].x - old.x) * smoothing,
                                            y: old.y + (points[index].y - old.y) * smoothing)
                }
            }
        }
        // Smoothing must not make a crossed shape of two good ones.
        if !PageQuad.isUsable(points) { points = corners }
        let margin = CGFloat(ScanTuning.outlineEdgeMargin)
        let touches = points.contains {
            $0.x < margin || $0.y < margin || $0.x > 1 - margin || $0.y > 1 - margin
        }
        // The picture is the unit square, so the area is its share.
        return PageOutline(corners: points, areaShare: Double(abs(PageQuad.area(points))), touchesEdge: touches)
    }
}

/// Watches the live picture's sharpness for the "Focusing…" cue.
///
/// A few times a second one video frame's edge width is measured (the same
/// measure as the photos', ScanMeasure.sharpness) on its own queue, and kept
/// beside the best seen on this page. A picture much softer than that best
/// means the lens has not settled. The best creeps up with every reading, so
/// a page that simply got harder to see stops counting as soft in a few
/// seconds. Only the frame's pixel buffer is held, for the length of one
/// measurement.
final class FocusWatch {
    /// The best width relaxes by this factor at every reading.
    private static let relax: Float = 1.03
    /// A reading older than this says nothing.
    private static let freshSeconds: TimeInterval = 0.7

    private let work = DispatchQueue(label: "com.flatscan.capture.focuswatch", qos: .userInitiated)
    private let lock = NSLock()

    // Guarded by `lock`.
    private var busy = false
    private var lastSubmit: TimeInterval = -1
    private var lastAnswer: TimeInterval = -1
    private var width: Float?
    private var best: Float?

    /// True when a picture offered now would be measured.
    func wantsFrame(at timestamp: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !busy else { return false }
        return timestamp - lastSubmit >= ScanTuning.focusIntervalSeconds || timestamp < lastSubmit
    }

    /// Measures one camera picture. `corners` is the page in it, or empty.
    func submit(_ pixelBuffer: CVPixelBuffer, timestamp: TimeInterval, corners: [CGPoint]) {
        lock.lock()
        guard !busy else {
            lock.unlock()
            return
        }
        busy = true
        lastSubmit = timestamp
        lock.unlock()

        work.async {
            let reading = ScanMeasure.sharpness(pixelBuffer, corners: corners, columns: 4, rows: 3)
            self.lock.lock()
            defer { self.lock.unlock() }
            self.busy = false
            self.lastAnswer = timestamp
            self.width = reading?.edgeWidthPixels
            if let measured = reading?.edgeWidthPixels {
                if let known = self.best {
                    self.best = min(measured, known * Self.relax)
                } else {
                    self.best = measured
                }
            }
        }
    }

    /// The page went away: the next one starts afresh.
    func reset() {
        lock.lock()
        width = nil
        best = nil
        lastAnswer = -1
        lock.unlock()
    }

    /// The last measured width, if recent, and whether it is soft beside the
    /// best seen on this page.
    func current(at timestamp: TimeInterval) -> (width: Float?, soft: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard lastAnswer >= 0, abs(timestamp - lastAnswer) <= Self.freshSeconds,
              let width, let best else { return (nil, false) }
        let soft = width > best * ScanTuning.focusSlack && width > best + ScanTuning.focusSlackPixels
        return (width, soft)
    }
}
