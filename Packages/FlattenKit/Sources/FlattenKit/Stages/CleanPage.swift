import Foundation

/// The picture after the clean (docs/STAGES.md, stage 6): the trimmed, shaded, squared
/// picture with its layout, and what the steps that made it report. The summary reads these.
struct CleanPicture {
    /// The finished picture: `image` and `layout` are as the trim and the line polish left them.
    var picture: FlatPicture
    var scaledToPaper: [Double]?, squared: [Double]?
    var linePolish: LinePolishReport?
    /// The ink map of the picture as the polish left it; the wrinkle check reads the same
    /// picture (nothing changes it in between) and need not find it again.
    var ink: FoundInk?
    var edgeStraighten: EdgeStraightenReport?
    /// What the light evening did; nil when it was not asked for.
    var tone: ToneReport?
    /// The picture's sides (top, bottom, left, right) that are not sides of the page's rectangle; empty when none.
    var sidesNotOfTheRectangle: [Bool] = []
}

/// Trims the unrolled picture to the page (with the light evened, the outside painted, the
/// page squared and sized), then lets the print's own lines straighten it. Moved whole out
/// of `flattenOnce`, in the same order; the second `singlePlaneModel` (for the snap
/// allowance, when the plain picture was not asked for) is still fitted here, after the
/// paper size is chosen and before the trim.
func cleanPage(_ unrolled: FlatPicture, surface: SheetSurface, model: FoldModel, toward: Vec3,
               options: FlattenOptions, runLog: inout RunLog) -> CleanPicture {
    func now() -> Double { ProcessInfo.processInfo.systemUptime }
    var flattened = unrolled.image
    var layout = unrolled.layout
    let fit = surface.fit
    let cells = surface.cells
    let flatPage = surface.page
    let sheet = surface.net
    let plane = surface.plane
    let trimOptions = unrolled.trimOptions
    var scaledToPaper: [Double]?, squared: [Double]?
    var sidesNotOfTheRectangle: [Bool] = []
    var linePolish: LinePolishReport?
    // The ink map of the picture as the polish left it; the wrinkle check reads the same
    // picture (nothing changes it in between) and need not find it again.
    var polishInk: FoundInk?
    var edgeStraighten: EdgeStraightenReport?
    var tone: ToneReport?
    if options.evenShading {
        var t = ToneReport()
        t.why = "no page outline was found"
        tone = t
    }
    if let fp = flatPage {
        let across = layout.sAlongX ? fp.lengthAlongS : fp.lengthAlongT
        let down = layout.sAlongX ? fp.lengthAlongT : fp.lengthAlongS
        let paper = options.scaleToPaper
            ? ((sheet != nil ? options.mesh.paper : nil) ?? paperSizeByShape(across, down).map { (short: $0.short, long: $0.long) }) : nil
        let done = finishPagePicture(&flattened, layout: &layout, corners: fp.corners,
                                     creaseS: (1..<max(1, model.panelCount)).map { model.arc[$0] },
                                     trimOptions: trimOptions,
                                     shading: options.evenShading ? options.shading : nil, paper: paper,
                                     square: options.squarePage,
                                     straighten: options.straightenEdges ? options.edgeStraighten : nil,
                                     background: options.background,
                                     snapMost: paperSnapAllowance(
                                        reliefRms: plane?.rms ?? singlePlaneModel(points: cells.points, weights: cells.weights, like: fit.model, toward: toward)?.rms ?? 0),
                                     paperNamed: sheet?.summary.paperByShape != nil)
        edgeStraighten = done.straightened
        if let r = done.straightened {
            runLog.edgeLog.append(r.applied
                ? String(format: "sides straightened: %d of 4, wander %.2f mm to %.2f mm, largest shift %.2f mm; outline %.2f mm to %.2f mm; %d stations held by table", r.sides, r.wanderMM, r.leftMM, r.peakMoveMM, r.outlineMM, r.outlineLeftMM, r.heldStations)
                : "sides not straightened: \(r.why)")
        }
        if let r = done.shading {
            runLog.edgeLog.append("light evened over \(r.panels) panels (creases moved to a jump in brightness: \(r.creasesMoved), added at one: \(r.creasesAdded)); paper was at \(r.paperLevels)")
            var t = ToneReport()
            t.applied = true
            t.panels = r.panels; t.creases = r.creases; t.seams = r.seams
            t.paperLevels = r.paperLevels; t.gainLow = r.gainLow; t.gainHigh = r.gainHigh
            t.withdrawnShare = r.withdrawnShare; t.withdrawnMost = r.withdrawnMost
            if r.withdrawnShare > 0 {
                let note = String(format: "The light evening was withdrawn over %.1f %% of the paper, by up to %.0f %%: there it would have left the paper standing out from its surroundings more than the photo shows (a panel's boundary is likely not where the light steps).", r.withdrawnShare * 100, r.withdrawnMost * 100)
                t.notes.append(note)
                runLog.edgeLog.append("light: " + note)
            }
            tone = t
        } else if let why = done.shadingDeclined {
            tone?.why = why
            runLog.edgeLog.append("light left as the photo has it: \(why)")
        }
        runLog.edgeLog.append(contentsOf: done.notes)
        runLog.edgeLog.append("trim: the paper's edge was seen at \(done.edgeStations) of \(done.stations) stations along the sides")
        if done.overhangSides > 0 {
            runLog.edgeLog.append(String(format: "trim: paper runs past the outline on %d side%@, %.1f mm at most; it is kept", done.overhangSides, done.overhangSides == 1 ? "" : "s", done.overhangMost * 1000))
            runLog.notes.append(String(format: "The paper bows out past its straight outline (a curled or lifted edge), by up to %.0f mm. That part is kept, so the picture is a little larger than the page.", done.overhangMost * 1000))
        }
        if let f = done.scale {
            scaledToPaper = [(f.x * 1e4).rounded() / 1e4, (f.y * 1e4).rounded() / 1e4]
            runLog.edgeLog.append(String(format: "picture stretched to the paper's size: %.3f across, %.3f down", f.x, f.y))
        }
        if let q = done.squared {
            squared = [(q.angle * 100).rounded() / 100, (q.sides * 100).rounded() / 100]
            runLog.edgeLog.append(String(format: "page squared: its corners were up to %.1f° off, opposite sides up to %.1f%% apart", q.angle, q.sides))
            if done.sideLeans.count == 4 {
                sidesNotOfTheRectangle = done.pictureSidesNotOfTheRectangle
                let laid = done.sidesNotOfTheRectangle.filter { $0 }.count
                runLog.edgeLog.append(String(format: "page squared: its sides leaned %.1f°, %.1f°, %.1f°, %.1f° from the rectangle they name",
                                             done.sideLeans[0], done.sideLeans[1], done.sideLeans[2], done.sideLeans[3])
                                      + (laid > 0 ? "; \(laid) lean\(laid == 1 ? "s" : "") more than the unrolling leaves (a torn or cut end) and \(laid == 1 ? "is" : "are") not squared to" : ""))
            }
        }
        // The net held the print's lines straight itself; the polish still looks, and
        // changes nothing unless the lines come out measurably straighter.
        if options.polishLines, !(sheet != nil && options.mesh.lines && !options.mesh.polishAfter) {
            let t0 = now()
            let scale = 1000 / (layout.pixelsPerMeter * (layout.xScale + layout.yScale) / 2)
            // Each sharp crease as two points on it in the picture.
            let mid = fp.corners.reduce(0) { $0 + $1.y } / Double(max(1, fp.corners.count))
            let creases = model.creaseVertices.map { v -> (Vec2, Vec2) in
                let a = layout.pixel(s: model.vertexArc[v], t: mid - 0.05), b = layout.pixel(s: model.vertexArc[v], t: mid + 0.05)
                return (Vec2(a.x, a.y), Vec2(b.x, b.y))
            }
            let (report, ink) = polishLinesKeepingInk(&flattened, mmPerPixel: scale, creases: creases)
            linePolish = report
            polishInk = ink
            for p in report.passes {
                let which = p.linesRunAlongX ? "across the picture" : "down the picture"
                runLog.edgeLog.append(p.applied
                    ? String(format: "print straightened by its own lines (%d lines %@): bend %.2f mm to %.2f mm, largest shift %.2f mm", p.linesUsed, which, p.bendBefore, p.bendAfter, p.peakShiftMM)
                    : "print not straightened by lines \(which): \(p.why)")
            }
            runLog.edgeLog.append(String(format: "straightening by the print took %.2f s", now() - t0))
        }
    }
    runLog.timings.flatten = runLog.lap()
    var picture = unrolled
    picture.image = flattened; picture.layout = layout
    return CleanPicture(picture: picture, scaledToPaper: scaledToPaper, squared: squared, linePolish: linePolish,
                        ink: polishInk, edgeStraighten: edgeStraighten, tone: tone, sidesNotOfTheRectangle: sidesNotOfTheRectangle)
}
