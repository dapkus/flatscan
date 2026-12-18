// The guided sweep, as the recorder runs it: once the scan's sharp page photo is in
// hand, the person slides the phone slowly across the page while a few more photos
// are taken from places well apart, so that a later step can read the paper's height
// from the print's shift between them. The flattener does not use them yet.
//
// The choices are FlattenKit's (GuidedSweep.swift): which way to slide, where the
// camera is over the page's plane, which photos to keep. This file feeds them the
// recorder's numbers and keeps one sweep's state. Recorder queue only.
//
// The sweep never costs the scan: if tracking is lost, the phone does not move, or
// time runs out, it ends with what it has and the scan ends as it would have.

import CoreGraphics
import Foundation
import simd
import FlattenKit

/// What the screen draws while a sweep runs.
struct SweepCue: Equatable {
    /// The arrow's direction in the camera view (x right, y down), radians.
    var viewRadians: Double
    /// The thin bar, 0...1.
    var progress: Double
    /// The one line to show.
    var text: String = SweepGuide.cueText
    /// Where to draw the arrow: the page's middle in the view, 0...1 each way, if seen.
    var center: CGPoint?
}

/// The latest depth map of a scan, kept for choosing the sweep's direction.
struct SweepDepthSample {
    var depth: Data
    var confidence: Data?
    var width: Int
    var height: Int
    var intrinsics: [Double]
    var referenceWidth: Int
    var referenceHeight: Int
}

enum SweepGuide {
    /// The one line shown while the phone is to slide.
    static let cueText = "Slide slowly this way"
    /// Said instead once the slide has gone on a moment and its photos are still
    /// almost in one place.
    static let furtherText = "Slide a little further"

    /// Scan mode: whether a rescan of this page asks for the sweep. `sheetVerdict`
    /// is the page's recorded sheetCondition verdict, if any.
    static func rescanWantsSweep(page: DocumentPage, sheetVerdict: String?) -> Bool {
        SweepAsk.wanted(sheetVerdict: sheetVerdict, flattenFailed: page.state == .failed,
                        mark: page.mark, markReason: page.markReason, verdict: page.verdict)
    }

    /// The record of a sweep that was asked for but never began. `why`: "noPhoto"
    /// (no sharp page photo), "tracking" (motion tracking was not normal) or
    /// "scanNotGood" (the scan ended another way: out of time, by hand, interrupted).
    static func notStartedRecord(_ why: String) -> SweepRecord {
        var r = SweepRecord(asked: true, baselineMM: 0, direction: nil, stillCount: 0, reached: false)
        r.endedBy = "notStarted"
        r.why = why
        return r
    }

    /// Whether a photo counts as sharp: the scan's own rule.
    static func isSharp(edgeWidth: Float?, blur: Float?) -> Bool {
        ScanJudge.isSharp(edgeWidth: edgeWidth, blur: blur)
    }
}

/// One sweep. Recorder queue only.
final class SweepRun {
    /// The longest a sweep runs, s.
    static let maxSeconds = SweepTuning().maxSeconds
    let tuning = SweepTuning()
    let startTime: TimeInterval
    let anchorIndex: Int
    let choice: SweepDirectionChoice
    let frame: SweepPageFrame
    /// "outline" when the page's own sides set the page axes; "camera" when the
    /// outline was not seen and the picture's axes stand for them.
    let pageAxes: String
    /// The slide's line in the camera picture as the sensor delivers it (x right,
    /// y down, in its 4:3 pixels), radians. The arrow is turned into the view as
    /// the screen stands, frame by frame (`arrowViewRadians`).
    let arrowImageRadians: Double
    private(set) var picker: SweepStillPicker
    private(set) var stillIndices: [Int]
    var rejected = 0
    var lastRequest: TimeInterval = -1
    private var trackingLostSince: TimeInterval?
    private(set) var seconds: Double = 0
    private(set) var movedMM: Double = 0
    private(set) var endedBy: String?
    /// The photo in flight is the closing one, asked for as the slide ended.
    var closing = false

    /// `anchorTransform`: the page photo's pose. `cameraTransform`: the camera now
    /// (ARKit's). `depth`: the scan's latest depth map. `imageCorners`: the page's
    /// corners in the camera picture, 0...1, or empty. `verdict`: the sheet's look.
    init(startTime: TimeInterval, anchorIndex: Int, anchorTransform: simd_float4x4,
         cameraTransform: simd_float4x4, depth: SweepDepthSample?, imageCorners: [CGPoint],
         verdict: String?, turned: Bool) {
        self.startTime = startTime
        self.anchorIndex = anchorIndex
        self.stillIndices = [anchorIndex]

        var sheetDepth: SheetDepth?
        var mask: SheetPageMask?
        var longSide: Double?
        if let depth, depth.width > 0, depth.height > 0,
           depth.depth.count == depth.width * depth.height * MemoryLayout<Float>.size {
            var meters = [Float](repeating: 0, count: depth.width * depth.height)
            _ = meters.withUnsafeMutableBufferPointer { depth.depth.copyBytes(to: $0) }
            let conf = depth.confidence.map { [UInt8]($0) }
            sheetDepth = SheetDepth(width: depth.width, height: depth.height, meters: meters,
                                    confidence: conf?.count == meters.count ? conf : nil,
                                    intrinsics: depth.intrinsics, referenceWidth: depth.referenceWidth,
                                    referenceHeight: depth.referenceHeight)
            if imageCorners.count == 4 {
                let quad = imageCorners.map { (x: Double($0.x) * Double(depth.width), y: Double($0.y) * Double(depth.height)) }
                mask = SheetPageMask(quad: quad, width: depth.width, height: depth.height)
                longSide = SweepPlan.longSideRadians(corners: quad.map { Vec2($0.x, $0.y) })
            }
        } else if imageCorners.count == 4 {
            // No depth: the picture's 4:3 shape stands in for its pixels.
            longSide = SweepPlan.longSideRadians(corners: imageCorners.map { Vec2(Double($0.x) * 4, Double($0.y) * 3) })
        }
        if mask?.area == 0 { mask = nil }
        var chosen = SweepPlan.chooseDirection(depth: sheetDepth, page: mask,
                                               verdict: verdict.flatMap { SheetVerdict(rawValue: $0) },
                                               longSideImageRadians: longSide, tuning: tuning)
        if turned { chosen = chosen.turnedQuarter() }
        choice = chosen
        pageAxes = longSide == nil ? "camera" : "outline"

        let pose = Mat4(rowMajor: Geometry.cameraToWorldRowMajor(arkitTransform: cameraTransform)) ?? .identity
        let a = anchorTransform.columns.3
        frame = SweepPageFrame(cameraToWorld: pose, normalCamera: chosen.relief?.normal,
                               longSideImageRadians: chosen.longSideImageRadians,
                               origin: Vec3(Double(a.x), Double(a.y), Double(a.z)))
        picker = SweepStillPicker(anchor: Vec2(0, 0), tuning: tuning)

        arrowImageRadians = chosen.imageRadians
    }

    /// The arrow in the camera view (x right, y down), radians: pointing right,
    /// or up when upright. `toView` takes the picture (0…1) to the view (0…1),
    /// whose shape is `viewport`. The line is the same whichever way along it
    /// the arrow points; upright it is the picture's line turned a quarter turn.
    func arrowViewRadians(toView: CGAffineTransform, viewport: CGSize) -> Double {
        SweepRun.viewRadians(imageRadians: arrowImageRadians, toView: toView, viewport: viewport)
    }

    static func viewRadians(imageRadians: Double, toView t: CGAffineTransform, viewport: CGSize) -> Double {
        // A step along the line in the picture's 4:3 pixels, as shares of its
        // width and height.
        let px = cos(imageRadians) / 4
        let py = sin(imageRadians) / 3
        // Through the transform's turn, then into the view's own units.
        let vx = (Double(t.a) * px + Double(t.c) * py) * Double(viewport.width)
        let vy = (Double(t.b) * px + Double(t.d) * py) * Double(viewport.height)
        var view = SweepPlan.halfTurn(atan2(vy, vx))
        if view >= .pi / 2 { view -= .pi }
        return view
    }

    /// Where a camera with this (ARKit) pose is over the page's plane, mm from the page photo.
    func position(_ transform: simd_float4x4) -> Vec2 {
        let p = transform.columns.3
        return frame.point(Vec3(Double(p.x), Double(p.y), Double(p.z)))
    }

    /// One video frame. Returns why to end now, if so; whether to ask for a photo;
    /// and the bar's progress.
    func update(time: TimeInterval, transform: simd_float4x4, trackingNormal: Bool,
                endRequested: Bool) -> (end: String?, wantStill: Bool, progress: Double, text: String) {
        seconds = max(0, time - startTime)
        let live = position(transform)
        if trackingNormal {
            trackingLostSince = nil
            movedMM = max(movedMM, (live.x * live.x + live.y * live.y).squareRoot())
        } else if trackingLostSince == nil || time < (trackingLostSince ?? time) {
            trackingLostSince = time
        }
        let progress = picker.progress(live: live)
        var end: String?
        if endRequested {
            end = "user"
        } else if picker.reached {
            end = "reached"
        } else if picker.full {
            end = "full"
        } else if let lost = trackingLostSince, time - lost >= tuning.trackingLostSeconds {
            end = "tracking"
        } else if seconds >= tuning.maxSeconds {
            end = "time"
        } else if seconds >= tuning.stillSeconds, movedMM < tuning.minMoveMM {
            end = "still"
        }
        let want = end == nil && trackingNormal && picker.wantsStill(at: live)
            && (lastRequest < 0 || time - lastRequest >= 0.12)
        // Photos almost in one place a moment in: ask for more slide, plainly.
        let short = seconds >= tuning.furtherAfterSeconds && picker.baselineMM < tuning.shortBaselineMM
        return (end, want, progress, short ? SweepGuide.furtherText : SweepGuide.cueText)
    }

    /// A photo taken during the sweep arrived. True when it is kept.
    /// `offsetMM`: where it was taken, `[x, y]` on the page's plane from the page
    /// photo; `distanceMM`: how far that is. The closing photo is kept by the far-end
    /// rule, any other by the spacing rule.
    func offer(transform: simd_float4x4, sharp: Bool) -> (kept: Bool, offsetMM: [Double], distanceMM: Double) {
        let p = position(transform)
        let kept = closing ? picker.offerFarEnd(p, sharp: sharp) : picker.offer(p, sharp: sharp)
        closing = false
        if !kept { rejected += 1 }
        return (kept, [p.x, p.y], picker.fromAnchorMM(p))
    }

    /// The slide is ending with the phone here: whether a closing photo would add
    /// its far end.
    func wantsClosingStill(_ transform: simd_float4x4) -> Bool {
        picker.wantsFarEnd(at: position(transform))
    }

    func kept(index: Int) {
        stillIndices.append(index)
    }

    var done: String? {
        if picker.reached { return "reached" }
        if picker.full { return "full" }
        return nil
    }

    func end(_ reason: String) {
        if endedBy == nil { endedBy = reason }
    }

    /// What is written into the capture.
    func record() -> SweepRecord {
        let d = SweepPlan.undirected(choice.pageDirection)
        var r = SweepRecord(asked: true, baselineMM: Self.round(picker.baselineMM),
                            direction: [Self.round(d.x, 4), Self.round(d.y, 4)],
                            stillCount: picker.count, reached: picker.reached)
        r.reason = choice.reason.rawValue
        r.turned = choice.turned
        r.pageAxes = pageAxes
        r.anchorStillIndex = anchorIndex
        r.stillIndices = stillIndices
        r.endedBy = endedBy ?? "interrupted"
        r.seconds = Self.round(seconds, 2)
        r.movedMM = Self.round(movedMM)
        if let m = picker.movedDirection { r.movedDirection = [Self.round(m.x, 4), Self.round(m.y, 4)] }
        r.rejectedStills = rejected
        if let relief = choice.relief {
            r.reliefMM = Self.round(relief.reliefMM, 2)
            r.coherence = Self.round(relief.coherence, 3)
        }
        return r
    }

    private static func round(_ v: Double, _ places: Int = 1) -> Double {
        let f = pow(10, Double(places))
        return (v * f).rounded() / f
    }
}
