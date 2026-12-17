import Foundation

/// What the depth sensor does to what it measures, named once (docs/STAGES.md, row 15).
/// Every value is the one the code had where it came from, as the same type; the option
/// defaults and `CaptureLimits` below read these, so the figures are in one place and
/// nowhere else. They are measured facts or fitted trust; the weights and gates that use
/// them stay with their stages.
enum SensorFacts {
    // MARK: How far the depth can be believed from the camera

    /// LiDAR depth is unreliable nearer than this, meters ...
    static let minReliableDistance = 0.25
    /// ... and too coarse for a page beyond this.
    static let maxReliableDistance = 0.6
    /// Mean page depth wandering by more than this fraction of the distance within one
    /// burst is called out as depth jumps.
    static let depthSpreadWarnFraction = 0.05
    /// A frame with fewer page points than this gets no noise figures.
    static let minFramePoints = 50

    // MARK: Finding the page in the depth

    /// Half-width of the slab around the dominant plane that counts as page, meters.
    static let pageSlabHalfWidth = 0.04
    /// Inlier distance for the RANSAC plane, meters.
    static let planeInlierDistance = 0.01
    /// Neighbouring pixels further apart in depth than this are not connected, meters.
    static let connectedDepthStep = 0.03
    /// Depth points nearer than this to the outline found are left out of the fit, meters.
    static let outlineShrink = 0.004
    /// Depth readings within this of the page's plane lift the photo before the search
    /// and count as page inside the outline, meters.
    static let reliefBand = 0.10

    // MARK: Noise of a depth point, and what the edge does to it

    /// The depth sensor's blur across the page, meters (one sigma of a Gaussian).
    static let depthBlur = 0.006
    /// One depth point's error in the net's data term, meters.
    static let depthPointSigma = 0.0015
    /// A depth point further off than this pulls with a constant force, meters.
    static let depthPointHuber = 0.002
    /// With one depth reading only, a depth point's error is taken this many times larger.
    static let singleReadingSigma = 3.0
    /// Only where what lies just past the outline is at least this much further from the
    /// camera than the sheet carried on (meters): an edge that rests on the table has
    /// nothing below it to mix with.
    static let edgeDrop = 0.004
    /// Depth points within reach of traced print count this much (1: as elsewhere).
    static let depthNearPrint = 0.4
    /// Depth points where the net is raised by `reliefDeaf` or more count this much.
    static let reliefDeaf = 0.003
    static let reliefDepthShare = 0.05
}
