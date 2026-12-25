import FlattenKit

// Where a spread's cut falls in the photo it was made from (docs/EVAL_LOOP.md, "The gutter").
//
// A gutter mark says where the crease of a book lies in the untouched photo. Every build makes its
// own picture, with its own width and left edge, so the cut is taken back to the photo and compared
// there. Evaluation only: this knows no mark, and the app does not link it.

extension FlattenResult {
    /// The place in the photo that the flattened picture shows at (`x`, `y`). Both are pixel indices: pixel
    /// k's middle is at k. The picture lies as the sensor has the photo (before `saved(quarterTurnsClockwise:)`).
    /// Goes the way the picture was made: layout, net or fold model, the photo's camera. Two last touches are
    /// not in it: the page's sides made straight (at most 2.5 mm, gone 12 mm into the page, and across its own
    /// side only) and the straightening by lines of print.
    public func placeInPhoto(x: Double, y: Double, camera: Intrinsics) -> Vec2? {
        let f = layout.flat(x: x, y: y)
        let onPage = mesh?.point(s: f.s, t: f.t) ?? model.surfacePoint(s: f.s, t: f.t)
        return camera.project(worldToCamera.transformPoint(onPage))
    }
}

/// The cut of a spread, and a strip of the page to either side of it, as places in the photo.
public struct CutInPhoto: Codable, Equatable {
    /// The photo's file, and its size in pixels as the file has them (not turned).
    public var photo: String
    public var width: Int
    public var height: Int
    /// The strip's columns: millimetres on the page from the cut, straight across it; the cut is 0 and
    /// the second page's side is positive.
    public var acrossMM: [Double]
    /// For each of the rows, evenly spaced from the flattened picture's first row (column, when it is cut
    /// across) to its last, the places of those columns: [x, y] in pixels of the photo, to a hundredth. A grid and
    /// not one scale, since paper that turns down into a gutter is seen ever more narrowly.
    public var places: [[[Double]]]

    /// Nil when the picture was not cut, or part of the strip has no place in front of the camera.
    public init?(of result: FlattenResult, still: StillRecord, width: Int, height: Int,
                 pixelCenterOffset: Double = 0, rows: Int = 33, reachMM: Int = 50, stepMM: Int = 2) {
        guard let spread = result.spread, spread.split, spread.gutter.count == 2, rows >= 2 else { return nil }
        let camera = still.intrinsics(forWidth: width, height: height, pixelCenterOffset: pixelCenterOffset)
        let layout = result.layout
        let alongX = spread.axis == "x"
        let pixelsPerMM = layout.pixelsPerMeter * (alongX ? layout.xScale : layout.yScale) / 1000
        let span = Double(alongX ? layout.height : layout.width)
        photo = still.imageFile
        self.width = width
        self.height = height
        acrossMM = stride(from: -reachMM, through: reachMM, by: stepMM).map { Double($0) }
        places = []
        for i in 0..<rows {
            // The report counts from the picture's edge, where pixel 0 begins; an index counts from its middle.
            let share = Double(i) / Double(rows - 1)
            let along = share * span - 0.5
            let gutter = spread.gutter[0] + (spread.gutter[1] - spread.gutter[0]) * share - 0.5
            var row: [[Double]] = []
            for mm in acrossMM {
                let at = gutter + mm * pixelsPerMM
                let place = alongX ? result.placeInPhoto(x: at, y: along, camera: camera)
                                   : result.placeInPhoto(x: along, y: at, camera: camera)
                guard let p = place else { return nil }
                row.append([(p.x * 100).rounded() / 100, (p.y * 100).rounded() / 100])
            }
            places.append(row)
        }
    }
}
