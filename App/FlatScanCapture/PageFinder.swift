// Finds the page's outline in the live camera picture, for the screen only.
//
// Vision's document segmentation looks for any sheet of paper; nothing here
// knows what is printed on it. The outline is drawn over the camera view and
// tells the scan whether the whole page is in view. It is never written into a
// capture's geometry and the flattener does not see it.
//
// The outline is kept, smoothed and measured in the picture as the sensor
// delivers it, whichever way the phone is held. The camera view shows the
// whole picture turned upright, at its own shape, so its share of the view,
// whether it touches the edge and its extent are the same numbers in the view
// as in the picture: the scan rules never depend on how the phone is held.
// The recorder turns the corners into the view as the screen stands when it
// hands them to the screen.
//
// Called from the ARKit recorder's queue. The Vision work runs on its own
// queue, one picture at a time; a frame that arrives while one is being read
// is skipped. Only the frame's pixel buffer is kept for that long, never the
// ARFrame.

import CoreGraphics
import CoreVideo
import FlattenKit
import Foundation
import Vision

final class PageFinder {
    /// Pictures are read at most this often (about six a second).
    private static let interval: TimeInterval = 0.16
    /// An outline is still shown this long after Vision last saw the page.
    private static let lingerSeconds: TimeInterval = 0.45
    /// An answer older than this no longer counts as "Vision is looking".
    private static let freshSeconds: TimeInterval = 0.8
    /// Vision's own confidence in the sheet it found.
    private static let minConfidence: VNConfidence = 0.5
    /// A corner that jumps farther than this (share of the view) starts a new
    /// outline; smaller moves are smoothed.
    private static let jumpShare: CGFloat = 0.12
    private static let smoothing: CGFloat = 0.6

    private let work = DispatchQueue(label: "com.flatscan.capture.pagefinder", qos: .userInitiated)
    private let lock = NSLock()

    // Guarded by `lock`.
    private var enabled = true
    private var busy = false
    private var lastSubmit: TimeInterval = -1
    private var lastAnswer: TimeInterval = -1
    private var lastSeen: TimeInterval = -1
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
            lastAnswer = -1
            lastSeen = -1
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

    /// Reads one camera picture.
    func submit(_ pixelBuffer: CVPixelBuffer, timestamp: TimeInterval) {
        lock.lock()
        guard enabled, !busy else {
            lock.unlock()
            return
        }
        busy = true
        lastSubmit = timestamp
        let rectangles = useRectangles
        lock.unlock()

        work.async {
            let found = Self.detect(pixelBuffer, rectangles: rectangles)
            var thumb: [UInt8] = []
            if case .quad(let corners) = found, PageQuad.isUsable(corners) {
                thumb = Self.thumb(pixelBuffer, corners: corners)
            }
            #if DEBUG && targetEnvironment(simulator)
            SimCaptureFeed.noteFinder(rectangles: rectangles, found: Self.describe(found))
            #endif
            self.lock.lock()
            defer { self.lock.unlock() }
            self.busy = false
            guard self.enabled else { return }
            switch found {
            case .failed:
                // Try the plainer detector from now on.
                self.useRectangles = true
            case .none:
                self.lastAnswer = timestamp
            case .quad(let corners) where !PageQuad.isUsable(corners):
                // Crossed sides or corners run together: no page. Vision has
                // answered, but the last outline stands until it lapses.
                self.lastAnswer = timestamp
            case .quad(let corners):
                self.lastAnswer = timestamp
                self.lastSeen = timestamp
                self.outline = Self.makeOutline(corners, after: self.outline)
                self.imageCorners = corners
                self.thumb = thumb
            }
        }
    }

    /// The outline to draw, in the picture as the sensor delivers it (the
    /// recorder turns it into the view), and the reading for the judge, as of
    /// `timestamp`. `reading` is nil when the finder is off or has given no
    /// recent answer.
    func current(at timestamp: TimeInterval) -> (outline: PageOutline?, reading: OutlineReading?) {
        lock.lock()
        defer { lock.unlock() }
        guard enabled, lastAnswer >= 0, abs(timestamp - lastAnswer) <= Self.freshSeconds else {
            return (nil, nil)
        }
        if let outline, lastSeen >= 0, abs(timestamp - lastSeen) <= Self.lingerSeconds {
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

    private enum Found {
        case failed
        case none
        /// Corners in the picture, 0…1 from its top-left, in order round the sheet.
        case quad([CGPoint])
    }

    #if DEBUG && targetEnvironment(simulator)
    /// For the simulated session's log: what Vision answered.
    private static func describe(_ found: Found) -> String {
        switch found {
        case .failed: return "failed"
        case .none: return "none"
        case .quad(let corners):
            return corners.map { String(format: "%.2f,%.2f", $0.x, $0.y) }.joined(separator: " ")
        }
    }
    #endif

    private static func detect(_ pixelBuffer: CVPixelBuffer, rectangles: Bool) -> Found {
        // The picture as the sensor delivers it; the caller's transform turns
        // its coordinates into the view's.
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        var observation: VNRectangleObservation?
        do {
            if rectangles {
                let request = VNDetectRectanglesRequest()
                request.maximumObservations = 1
                request.minimumSize = 0.25
                request.minimumConfidence = 0.6
                request.minimumAspectRatio = 0.2
                request.quadratureTolerance = 30
                try handler.perform([request])
                observation = request.results?.first
            } else {
                let request = VNDetectDocumentSegmentationRequest()
                try handler.perform([request])
                observation = request.results?.first
            }
        } catch {
            return rectangles ? .none : .failed
        }
        guard let observation, observation.confidence >= minConfidence else { return .none }
        // Vision measures from the bottom-left; the picture's own coordinates
        // run from the top-left.
        let corners = [observation.topLeft, observation.topRight,
                       observation.bottomRight, observation.bottomLeft].map {
            CGPoint(x: $0.x, y: 1 - $0.y)
        }
        guard corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return .none }
        return .quad(corners)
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
