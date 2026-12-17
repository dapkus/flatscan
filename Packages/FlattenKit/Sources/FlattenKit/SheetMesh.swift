import Foundation

// Limits named by cleanup row 16 (docs/STAGES.md). Each value is the literal that stood in the code, in the
// type the code gave it, and the code was not changed otherwise. The comment after a constant gives its unit or
// share where that is known; where there is none, unit, bin and source were not recorded. Grouped by the
// function that uses them; the header names the first.
// endReach
private let endReachValue1: Double = 1e-9
// solve
private let minBandValue2: Int = 256
private let minBandValue4: Int = 512
private let minBandValue5: Int = 256
// carries
private let carriesValue5: Double = 1e-9
private let iLimit6: Double = 0.0015
private let onLimit7: Int = 3
// feet
private let minBandValue8: Int = 256
private let detLimit9: Double = 1e-9
private let lenLimit10: Double = 1.5
private let hFactor11: Double = 1.5
private let hFactor12: Double = 1.5
private let lenLimit13: Double = 1e-5
// place
private let placeLimit14: Int = 4
private let detLimit15: Double = 1e-9
private let lenLimit16: Double = 1.5
private let hFactor17: Double = 1.5
private let hFactor18: Double = 1.5
private let lenLimit19: Double = 1e-6
// relaxSheetMesh
private let entriesValue20: Int = 6
private let relaxSheetMeshValue21: Double = 1e-9
// bend
private let bendLimit22: Int = 3
// relaxSheetMesh
private let kLimit23: Double = 0.01
private let relaxSheetMeshLimit24: Int = 4
private let detLimit25: Double = 1e-3
private let relaxSheetMeshLimit26: Int = 4
private let unknownsValue27: Int = 3
private let worstFactor28: Double = 1000
private let relaxSheetMeshFactor29: Double = 1000
private let stFactor30: Double = 100
private let relaxSheetMeshFactor31: Double = 1000
private let relaxSheetMeshFactor32: Double = 1000
private let relaxSheetMeshFactor33: Double = 1000
private let relaxSheetMeshFactor34: Double = 1000
// liftPrintRelief
private let countLimit35: Int = 4
private let countLimit36: Int = 3
private let dnLimit37: Double = 0.2
private let leverLimit38: Double = 0.03
private let countLimit42: Int = 20
private let reachAlongFactor40: Double = 2.5
private let reachAcrossFactor41: Double = 2.5
// raise
private let raiseLimit42: Double = 1e-7
private let raiseValue43: Double = 1e-9
// raiseNet
private let bendLimit44: Double = 3
// sideRelief
private let countLimit45: Int = 20
// profile
private let loLimit46: Double = 0.1
private let lowsLimit47: Int = 3
private let highsLimit48: Int = 3
private let profileLimit49: Int = 30
private let profileValue50: Double = 0.0002
private let dnLimit51: Double = 0.2
private let iOffset52: Double = 2.5
private let iOffset53: Double = 2.5
private let pointsLimit54: Int = 20
// sideRelief
private let acrossLimit55: Double = 0.05
private let countLimit56: Int = 10
// at
private let fLimit57: Double = 1e-9
// together
private let countLimit58: Int = 10
// sideRelief
private let eFactor59: Double = 1000
private let eFactor60: Double = 1000
private let minHeightFactor61: Double = 1000
private let sideReliefLimit62: Int = 3
// init
private let initValue63: Double = 1e-6
private let mmPerPixelFactor64: Double = 1000
// learn
private let countLimit65: Int = 50
private let learnValue66: Double = 0.06
private let learnValue67: Double = 5
private let m1Factor68: Double = 1.48
private let learnValue69: Double = 0.06
private let learnValue70: Double = 5
private let m2Factor71: Double = 1.48
private let lumsFactor72: Double = 0.45
// insideDistance
private let insideDistanceLimit73: Int = 4
private let insideDistanceLimit74: Int = 4
private let insideDistanceValue75: Double = 1e-12
// paperPointsBeyondOutline
private let heightLimit76: Double = 0.02
private let doubleFactor77: Double = 2.5
private let fxOffset78: Double = 0.004
private let seedsFactor79: Double = 1000
private let paperPointsBeyondOutlineFactor80: Double = 1000
// init
private let countLimit81: Int = 20
// below
private let countLimit82: Int = 5
// tracePageSides
private let gwLimit83: Int = 20
private let ghLimit84: Int = 20
private let xFactor85: Double = 4
private let yFactor86: Double = 4
private let tracePageSidesLimit87: Int = 4
private let loOffset88: Double = 0.08
private let hiOffset89: Double = 0.08
// $defer
private let deferValue90: Double = 0.002
// tracePageSides
private let outwardFactor91: Double = 0.015
private let triesLimit92: Int = 12
private let gapLimit93: Int = 3
// refitPageSides
private let countLimit94: Int = 4
private let iLimit95: Double = 1e-6
private let refitPageSidesValue96: Double = 0.08
private let madLimit97: Double = 0.003
private let outFactor98: Double = 1000
private let outFactor99: Double = 1000
// meet
private let denLimit100: Double = 1e-6
// refitPageSides
private let refitPageSidesLimit101: Int = 4
private let refitPageSidesLimit102: Int = 4
private let refitPageSidesLimit103: Int = 4
private let refitPageSidesValue104: Double = 1e-12
private let cosineFactor105: Double = 180
private let piOffset106: Double = 90
// printGuides
private let wLimit107: Int = 100
private let hgtLimit108: Int = 100
private let hgtLimit109: Int = 16_000_000
private let linePixelFactor110: Double = 1000
private let printGuidesValue111: Double = 4
private let printGuidesValue112: Double = 0.9
private let nLimit113: Int = 4
private let printGuidesValue114: Double = 12
private let printGuidesValue115: Double = 4
private let printGuidesValue116: Double = 4
private let printGuidesValue117: Double = 1.2
private let lengthFactor118: Double = 1000
private let myLimit119: Double = 4
private let acrossSizeOffset120: Double = 4
private let nLimit121: Int = 6
private let lineMinLengthFactor122: Double = 1000
private let iLimit123: Double = 2.5
private let onLimit124: Int = 4
private let printGuidesLimit125: Double = 8
private let lastLimit126: Double = 8
// place
private let acrossFactor127: Double = 1000
private let alongFactor128: Double = 1000
// add
private let lengthLimit129: Double = 1e-6
// printGuides
private let printGuidesValue130: Double = 1e-9
private let iLimit131: Double = 1.5
private let onLimit132: Int = 3
private let printGuidesValue133: Double = 0.06
private let printGuidesValue134: Double = 0.026
private let sharedLimit135: Double = 0.026
private let countLimit136: Int = 8
// sideGuides
private let sideGuidesLimit137: Double = 0.004
private let midLimit138: Double = 0.012
private let lengthLimit139: Double = 1e-6
private let countLimit140: Int = 8
// fitSheetMesh
private let countLimit141: Int = 200
private let xFactor142: Double = 4
private let yFactor143: Double = 4
private let fitSheetMeshValue144: Double = 0.05
private let fxFactor145: Double = 1000
private let cornersLimit146: Double = 0.012
private let fitSheetMeshValue147: Double = 0.004
private let fitSheetMeshValue148: Double = 0.004
private let fitSheetMeshLimit149: Int = 4
private let tMinOffset150: Double = 0.012
private let tMaxOffset151: Double = 0.012
private let sMinOffset152: Double = 0.012
private let sMaxOffset153: Double = 0.012
private let fitSheetMeshLimit154: Int = 4
private let fitSheetMeshValue155: Double = 1e-12
private let fitSheetMeshValue156: Double = 0.003
private let fitSheetMeshValue157: Double = 0.003
private let outsideLimit158: Int = 40
private let fitSheetMeshLimit159: Int = 4
private let fitSheetMeshLimit160: Int = 10
private let fitSheetMeshLimit161: Int = 4
private let fitSheetMeshLimit162: Int = 10
private let outsideLimit163: Int = 40
private let paperLimit164: Int = 4
private let fitSheetMeshValue165: Double = 1e-9
private let endReachFactor166: Double = 1000
private let fitSheetMeshValue167: Double = 0.024
private let reachOffset168: Double = 0.012
// evidence
private let cLimit169: Double = 6
private let evidenceValue170: Double = 1e-9
private let xLimit171: Double = 3
private let evidenceValue172: Double = 1e-9
private let evidenceValue173: Double = 1e-9
// fitSheetMesh
private let countLimit174: Int = 4
private let sideMismatchLimit175: Double = 0.03
private let lengthAlongSFactor176: Double = 1000
private let lengthAlongTFactor177: Double = 1000
private let fitSheetMeshLimit178: Double = 0.02
private let tMinFactor179: Double = 1e4
private let fitSheetMeshFactor180: Double = 10
private let heightFactor181: Double = 1000
private let heightFactor182: Double = 1000
private let wasFactor183: Double = 1000
private let t0Factor184: Double = 1000
private let fitSheetMeshFactor185: Double = 1000
private let heightFactor186: Double = 1000
private let tMinFactor187: Double = 1000
private let fitSheetMeshFactor188: Double = 1000
private let fitSheetMeshFactor189: Double = 1000
private let fitSheetMeshFactor190: Double = 1000
private let fitSheetMeshFactor191: Double = 1000
private let fitSheetMeshFactor192: Double = 1000
private let fitSheetMeshFactor193: Double = 1000
private let fitSheetMeshFactor194: Double = 1000
private let fitSheetMeshFactor195: Double = 1000
private let fitSheetMeshFactor196: Double = 1000
private let fitSheetMeshFactor197: Double = 1000
private let spacingFactor198: Double = 1000
private let endRmsFactor199: Double = 1000
private let startRmsFactor200: Double = 1000
private let worstStretchFactor201: Double = 100
private let fitSheetMeshFactor202: Double = 1000
private let mostFactor203: Double = 1000
// r2
private let vFactor204: Double = 100
private let r2Factor205: Double = 100
// fitSheetMesh
private let spacingFactor206: Double = 1000
private let startRmsFactor207: Double = 1000
private let endRmsFactor208: Double = 1000
private let fitSheetMeshFactor209: Double = 1000
private let fitSheetMeshFactor210: Double = 1000
private let worstStretchFactor211: Double = 100
private let fitSheetMeshFactor212: Double = 1000
private let mostFactor213: Double = 1000
private let fitSheetMeshFactor214: Double = 1000
private let shiftMostFactor215: Double = 1000
private let fitSheetMeshFactor216: Double = 1000
private let t0Factor217: Double = 1000
private let fitSheetMeshFactor218: Double = 1000
private let depthSecondsFactor219: Double = 1000
private let fitSheetMeshFactor220: Double = 1000
private let pageStretchWorstFactor221: Double = 100
private let fitSheetMeshFactor222: Double = 100
private let fitSheetMeshFactor223: Double = 1000
private let fitSheetMeshFactor224: Double = 1000
private let loFactor225: Double = 1e5
private let fitSheetMeshFactor226: Double = 100
private let hiFactor227: Double = 1e5
private let fitSheetMeshFactor228: Double = 100
private let sMinFactor229: Double = 1000
private let tMinFactor230: Double = 1000
private let fitSheetMeshFactor231: Double = 1000
private let fitSheetMeshFactor232: Double = 1000
private let fitSheetMeshFactor233: Double = 1000
private let fitSheetMeshFactor234: Double = 1000
private let fitSheetMeshFactor235: Double = 1000
private let fitSheetMeshFactor236: Double = 1000
private let fitSheetMeshFactor237: Double = 1000
private let fitSheetMeshFactor238: Double = 1000
private let traceSecondsFactor239: Double = 1000
private let fitSheetMeshFactor240: Double = 1000
private let solveSecondsFactor241: Double = 1000
private let fitSheetMeshFactor242: Double = 1000
private let nearestFactor243: Double = 1000
private let sFactor244: Double = 1000
private let tFactor245: Double = 1000
private let photoSecondsFactor246: Double = 1000
private let fitSheetMeshFactor247: Double = 1000
private let fitSheetMeshFactor248: Double = 1000
private let fitSheetMeshFactor249: Double = 1000
private let t0Factor250: Double = 1000
private let fitSheetMeshFactor251: Double = 1000

// One flexible model of the sheet, as a fine pass. A prototype, off by default.
//
// The quick pass (outline, flat panels or a smooth curve) models a page that bends one
// way only. This pass lays a net over the paper: a node every few millimetres, each with
// a fixed place on the flat sheet and a free place in space.
//
//   · Paper does not stretch: every string of the net (the sides and both diagonals of
//     each square) keeps its length.
//   · Paper resists bending a little: second differences are held small, with a loss
//     that lets a sharp crease through wherever the depth asks for one.
//   · The depth readings pull each part of the net onto the measured surface, along the
//     surface's normal.
//   · The net starts as the quick pass's surface and reaches some way beyond its
//     outline. Depth readings out there that the photo shows as paper, and that join on
//     to the page without a jump in depth, are taken in: a curled edge that the outline
//     stopped short of is pulled in with the rest.
//   · When the net has settled, the paper's four sides are looked for again in the flat
//     picture it gives, where a lifted edge now lies where it belongs.
//
// Laying the net flat is then nothing: each node already knows where it is on the sheet.
// The photo is painted on through the nodes' places in space.
//
//   · The photo then shapes the net (the second half of the pass). Depth says how far
//     the paper is, not how it slides along itself; print does. Long straight lines of
//     print and rules are traced in the flat picture the net gives, and each traced
//     point is remembered as a sight line from the camera. Wherever the net goes, the
//     place a sight line meets it must lie on one straight line of the flat sheet with
//     the other points of its row; rows are parallel, and columns square to them. The
//     paper's own sides, seen in the photo, are held the same way to a rectangle, and
//     to the paper's shape when the caller names the paper.
//
// What it does not do: the photo tells paper from table by colour alone, so on a table
// the colour of the paper it keeps the quick pass's outline and has no sides to hold.

public struct SheetMeshOptions {
    // MARK: Switches: an on/off for a rule (11)
    /// Look for paper beyond the outline at all.
    public var grow = true
    /// Lifted ends (`--ends-and-folds`), off. At an edge of the paper that stands off
    /// what lies past it, the depth sensor mixes paper with that over a band whose width
    /// goes with how far the paper stands off: about 20 mm where the table is 8 to 15 mm
    /// below (half table at 4 mm inside the edge, a fifth at 17), 3 mm where the paper
    /// stands 40 mm clear. With this on, a stacked reading within that reach of such an
    /// edge is a floor under the paper (it pulls the net toward the camera in full, away
    /// from it only `endLow` as hard), and the readings taken in beyond the outline
    /// there, which lie on the mixed rim itself, are left out. The reach is `endReach`
    /// up to a drop of `endDropNear`, falling evenly to `endReachClear` at `endDropClear`.
    /// (As `edgeBand`, but the reach follows the drop measured at each place.)
    public var liftedEnds = false
    // The photo's say.
    /// Hold traced lines of print straight in the flat sheet.
    public var lines = true
    /// Hold the paper's sides, as the photo shows them, to a rectangle.
    public var sides = true
    /// Hold the margins straight and square to the lines: where the lines of print begin
    /// or end, when eight or more of them do so on one line.
    public var margins = true
    /// With no size given, take the paper the sheet's own outline is shaped like, when
    /// all four sides are seen and exactly one common paper fits.
    public var paperByShape = true
    /// Where the photo shows no print within reach and the depth points agree with the
    /// quick pass's surface to within noise, the net goes back to that surface: there is
    /// nothing there to say the net knows better.
    public var flatGate = true
    /// After the net, still let the print's own lines straighten what wobble is left in
    /// the picture (the polish changes nothing unless the lines come out straighter).
    public var polishAfter = true
    /// A fold the depth missed, as the print shows it: where lines of print bend as paper
    /// standing off the net would bend them, the net is raised by that height before the
    /// lines are held straight.
    public var printRelief = true
    /// The same from the paper's own sides: where two opposite sides both bend, in the
    /// flat sheet, as paper standing off the net would bend them, the net between them
    /// is raised by that height. Lines of print that cross a fold say this better and
    /// are asked first; the sides speak where no print runs that way.
    public var sideRelief = true
    /// The side's straight line is laid through the bulk of the side (the line the
    /// stations lie nearest to, by least absolute distance), not through its two ends:
    /// the ends are the sheet's corners, where a lifted corner's depth is the least sure,
    /// and a line through them reads their error into every fold between. What the side
    /// then says at its last station is carried on to the net's end. (`--ends-and-folds`)
    public var sideReliefWhole = false
    // MARK: Physics: fixed (2)
    /// How much a string of the net may change length, meters.
    public var stretchSigma = 0.00004
    /// How large a second difference between neighbouring nodes is ordinary, meters.
    public var bendSigma = 0.0005
    // MARK: Sensor facts: measured once (8)
    /// Only where what lies just past the outline there is at least this much further
    /// from the camera than the sheet carried on (meters): an edge that rests on the
    /// table has nothing below it to mix with.
    public var edgeDrop = SensorFacts.edgeDrop
    /// One depth point's error along the normal, meters. Larger than the scatter of the
    /// stacked points, because their errors are not independent: the sensor's error is
    /// smooth over a centimetre or so, and a net that trusted each point would follow it.
    /// (Tried on real pages: 0.5 mm bent printed lines more than the quick pass does;
    /// 4 mm lost sharp shapes.)
    public var dataSigma = SensorFacts.depthPointSigma
    /// A depth point further off than this pulls with a constant force, not a growing one.
    public var dataHuber = SensorFacts.depthPointHuber
    /// Pixel of the picture the print is traced in, meters.
    public var linePixel = 0.0002
    /// Depth points within reach of traced print count this much (1: as elsewhere).
    public var depthNearPrint = SensorFacts.depthNearPrint
    /// With one depth reading only, a depth point's error is taken this many times larger.
    public var singleReadingSigma = SensorFacts.singleReadingSigma
    /// Depth points where the net is raised by `reliefDeaf` or more count this much.
    public var reliefDeaf = SensorFacts.reliefDeaf
    public var reliefDepthShare = SensorFacts.reliefDepthShare
    // MARK: Weights: limits and terms of a score or an energy (46)
    /// How far beyond the quick pass's outline the sheet may be found, meters.
    public var growMargin = 0.06
    public var endReach = 0.02
    public var endReachClear = 0.003
    /// Second differences beyond this many sigmas cost in proportion, not by the square:
    /// a crease is cheap, a wobble is not.
    public var bendHuber = 1.5
    /// Bending is this much freer (in sigma) at the creases the quick pass found.
    public var creaseFreedom = 8.0
    /// How far a node may sit from where it began, meters: only to hold still what
    /// nothing else holds.
    public var anchorSigma = 0.03
    /// A side of the page moves to where the paper's edge is seen in the flat picture
    /// only when that is at least this far from the quick pass's side, meters.
    public var sideHysteresis = 0.003
    /// How far a traced point of print may sit off its line, meters.
    public var lineSigma = 0.00015
    public var lineHuber = 0.0006
    /// The same for a point on the paper's edge, when the sides are only held to a
    /// rectangle: loosely, for the edge is seen to a millimetre and the net beyond the
    /// outline has little else to hold it.
    public var sideSigma = 0.001
    public var sideHuber = 0.001
    public var namedSideSigma = 0.0005
    public var namedSideHuber = 0.002
    /// The share of the difference the sides' places give up each round is pull / (1 + pull).
    public var sizePull = 3.0
    /// A shape further than this share from the paper's is not pulled at all.
    public var sizeReach = 0.06
    /// How far a line's end may sit off the margin, meters: looser than a point of a
    /// line, for letters begin at different places in their boxes.
    public var marginSigma = 0.00015
    public var marginHuber = 0.0003
    /// A paper named by the outline's shape pulls only when the sides the photo shows
    /// are already this near its shape (each pair's share of the difference): further off, either the name or a side is wrong.
    public var shapeReach = 0.015
    /// Print within this far of a node speaks for it fully; beyond `gateFar`, not at all. Meters.
    public var gateNear = 0.012
    public var gateFar = 0.03
    /// Depth points that stand off the quick pass's surface by less than `gateQuiet` on
    /// average over a patch are within noise; by `gateLoud` or more, they are not. Meters.
    /// How firmly a node with no evidence is held to the quick pass's surface, meters.
    public var gateSigma = 0.0005
    /// With this share of the page's patches loud or fewer, the hold is whole; with
    /// `gateManyLoud` or more, there is none.
    public var gateFewLoud = 0.07
    public var gateManyLoud = 0.12
    public var gateQuiet = 0.0005
    public var gateLoud = 0.001
    /// Shortest line of print that counts, meters.
    public var lineMinLength = 0.06
    /// The least height that counts, meters: at the first look, and at the later ones.
    public var reliefMinHeight = 0.002
    public var reliefMoreHeight = 0.001
    /// No point of print is believed to stand further off than this, meters.
    public var reliefMost = 0.025
    /// A point of print speaks for the net this far along its line and across it, meters.
    public var reliefAlong = 0.003
    public var reliefAcross = 0.012
    /// With less said than this (levers squared, summed), the height is taken smaller.
    public var reliefPrior = 0.02
    /// A height under this is the noise of a traced line: nothing is raised. Meters.
    public var reliefQuiet = 0.0007
    /// The least height that counts, meters: at the first look, and at the later ones.
    public var sideReliefMinHeight = 0.003
    public var sideReliefMoreHeight = 0.0015
    /// A height under this is the noise of a traced side. Meters.
    public var sideReliefQuiet = 0.001
    /// A station of a side speaks this far along it, meters.
    public var sideReliefAlong = 0.008
    /// A side whose sight lines slant less than this across it says nothing.
    public var sideReliefLever = 0.1
    /// The share of a side, at each end, that its straight line is laid through.
    public var sideReliefEnds = 0.12
    /// The two sides' heights must go together at least this well (correlation, 0…1).
    public var sideReliefAgree = 0.6
    /// A later look at the sides counts only if it finds less than this share of the one before.
    public var sideReliefSettle = 0.6
    /// The sides' height is taken this share of what they say, and no more than `sideReliefMost`, meters.
    public var sideReliefGain = 1.0
    public var sideReliefMost = 0.025
    /// A fold need not cross the sheet square: the two sides then see it at different
    /// places along themselves, and by more the further along where the folds fan. With
    /// `sideReliefWhole` the two sides are compared, and the height is run from the one
    /// to the other, along lines that lean: by `sideSlantMost` of the way across at
    /// most, by an amount that changes evenly from the first station to the last. The
    /// lean that makes the two sides go together best is taken, a lean of one station
    /// at an end having to earn `sideSlantCost` of agreement.
    public var sideSlantMost = 0.12
    public var sideSlantCost = 0.01
    /// All that print and sides together may raise the net at one place, meters: depth
    /// does not miss more than this, and a larger figure is the print itself being odd.
    public var reliefSum = 0.012
    // MARK: Method: a step size, a count or a grid of the arithmetic (16)
    /// Distance between nodes, meters.
    public var spacing = 0.006
    /// Depth readings this many depth pixels or fewer from the rim of the paper found
    /// beyond the outline are left out: at a lifted edge the sensor mixes paper and table.
    public var rim = 3
    public var endDropNear = 0.015
    public var endDropClear = 0.04
    /// Rounds of "match the depth points to the net, then move the net".
    public var iterations = 40
    /// Steps of the linear solver in each round.
    public var solverSteps = 60
    /// No node moves further than this in one round, meters.
    public var maxStep = 0.004
    /// Each round holds every node to about this far from where it stood, meters, as
    /// strongly as one firm measurement would: nodes that the depth says nothing about
    /// then follow their neighbours instead of running ahead.
    public var roundReach = 0.002
    /// Stop when no node moved more than this, meters.
    public var tolerance = 0.00003
    /// The strings start this many times slacker and tighten round by round: a net
    /// that may stretch a little at first finds its place sooner.
    public var slackAtStart = 1.0
    /// Rounds over which the strings tighten.
    public var tightenRounds = 10
    /// Rounds of settling on depth alone before the photo is asked, of settling with the
    /// photo's lines, and how many times the lines are traced.
    /// Steps of the linear solver in the rounds on depth alone: a sharp shape the quick
    /// pass missed (a pucker) needs more of them there than the photo's rounds do.
    public var depthSolverSteps = 120
    public var depthRounds = 8
    public var photoRounds = 10
    public var traces = 1
    /// The lines are traced again, and what is left is raised, up to this many times in all.
    public var reliefPasses = 3
    // MARK: Derived: set by the driver from another stage (2)
    /// The paper's size, when the caller knows it (the user said, not the outline's
    /// shape: on the curled pages this is for, the shape names the wrong paper as often
    /// as the right one). Opposite sides are then held that shape apart, firmly.
    public var paper: (short: Double, long: Double)? = nil
    public var singleReading = false
    // MARK: Nested settings of the stages (not choices) (1)
    /// Place each crease by witnesses and fit it as a crease with bent flanks
    /// (CreaseWitness.swift), in place of the shapeless reading of the paper's sides.
    public var crease = CreaseWitnessOptions()
    // MARK: To remove or justify (4)
    /// A depth reading nearer the outline than this (meters), inside it or beyond, mixes
    /// paper with whatever lies past the paper's edge: at a lifted edge that is the table,
    /// further away, and the reading falls short of the paper. Such a reading still pulls
    /// the net toward the camera in full, but away from it only `edgeLow` as hard: it is
    /// a floor under the paper, not a measurement of it. 0: every reading counts both ways.
    public var edgeBand = 0.0
    public var edgeLow = 0.0
    public var endLow = 0.0
    /// Print each round's progress.
    public var verbose = false
    // MARK: Members that compute from the fields above
    /// Lifted ends and folds together (`--ends-and-folds`): `liftedEnds`,
    /// and `sideReliefWhole`, which are judged as one. Each alone shows the
    /// other's error: low ends made the paper's sides overstate the folds, which gave
    /// back the length the folds lose.
    public var endsAndFolds: Bool {
        get { liftedEnds && sideReliefWhole }
        set { liftedEnds = newValue; sideReliefWhole = newValue }
    }
    /// How far inside such an edge a reading is a floor only, for the drop measured there.
    func endReach(drop: Double) -> Double {
        guard drop >= edgeDrop else { return 0 }
        let f = max(0, min(1, (drop - endDropNear) / max(endReachValue1, endDropClear - endDropNear)))
        return endReach + f * (endReachClear - endReach)
    }
    public init() {}
}

/// What the fine pass did, for `flatten.json`.
public struct SheetMeshSummary: Codable, Equatable {
    public var nodes: Int
    public var spacingMM: Double
    public var rounds: Int
    /// Depth points from the stack, and those taken in beyond the outline.
    public var points: Int
    public var grownPoints: Int
    /// RMS distance of the depth points from the net along its normal, before (the quick
    /// pass's surface) and after.
    public var startRmsMM: Double
    public var residualRmsMM: Double
    /// The same for the points beyond the outline alone.
    public var grownStartRmsMM: Double?
    public var grownResidualRmsMM: Double?
    /// Largest change in length of any string of the net, percent.
    public var worstStretchPercent: Double
    /// How far nodes on the page moved from the quick pass's surface: RMS and most.
    public var movedRmsMM: Double
    public var movedMaxMM: Double
    /// How far the picture's content moves for it, in millimetres on the page: where a
    /// node on the page is seen in the photo, before and after.
    public var pictureShiftRmsMM: Double
    public var pictureShiftMaxMM: Double
    /// How far each side of the page moved outward (inward when negative), mm, in the
    /// order low s′, high s′, low t′, high t′. Zero for a side left as it was.
    public var sidesMovedMM: [Double]
    public var seconds: Double
    /// Lines of print the photo gave, and points on them; nil when the photo was not asked.
    public var printLines: Int? = nil
    public var printPoints: Int? = nil
    /// RMS distance of those points from their straight lines in the flat sheet, mm:
    /// on the net settled by depth alone, and at the end.
    public var printStartRmsMM: Double? = nil
    public var printEndRmsMM: Double? = nil
    /// Margins held (where lines begin or end), the line ends on them, and how far those
    /// sat off their straight lines, mm, before and after.
    public var margins: Int? = nil
    public var marginPoints: Int? = nil
    public var marginStartRmsMM: Double? = nil
    public var marginEndRmsMM: Double? = nil
    /// The paper the sheet's own outline was shaped like, when the size came from that.
    public var paperByShape: String? = nil
    /// Where the time went, seconds: settling on depth, drawing and tracing the photo,
    /// settling with the photo.
    public var depthSeconds: Double? = nil
    public var traceSeconds: Double? = nil
    public var photoSolveSeconds: Double? = nil
    /// Where on the page (mm from its low s′, low t′ corner) the picture moved most, and
    /// how far that is from the nearest traced point of print or edge, mm.
    /// Share of the net that went back to the quick pass's surface for want of evidence.
    /// Change in length of the strings between nodes on the page itself, percent: the
    /// worst, and RMS. (`worstStretchPercent` takes in the net beyond the page too.)
    public var pageStretchWorstPercent: Double? = nil
    public var pageStretchRmsPercent: Double? = nil
    public var gatedShare: Double? = nil
    /// Share of the page's patches where depth stands off the quick pass's surface.
    public var loudShare: Double? = nil
    /// How far the net was raised where the print showed paper the depth missed, at most. mm.
    public var printReliefMM: Double? = nil
    /// The same from the bend of the paper's own sides.
    public var sideReliefMM: Double? = nil
    public var pictureShiftMaxAtMM: [Double]? = nil
    public var pictureShiftMaxFromPhotoMM: Double? = nil
    /// Sides of the paper the photo gave, and the same two figures for their points.
    public var sidesSeen: Int? = nil
    public var sideStartRmsMM: Double? = nil
    public var sideEndRmsMM: Double? = nil
    /// Distance between opposite sides as the photo's edge points put it, mm (along s′,
    /// then along t′; 0 where a pair was not seen): on the depth-only net, and at the end.
    public var sideGapStartMM: [Double]? = nil
    public var sideGapEndMM: [Double]? = nil
    /// The paper's size the sides were pulled to, mm (along s′, along t′), when it has one.
    public var paperMM: [Double]? = nil
    /// How far the net stands toward the camera from the depth points beyond the outline,
    /// on average, mm: after depth alone, and at the end. Positive at the end: the photo
    /// put the paper nearer the camera than the depth read it.
    public var grownNetAboveStartMM: Double? = nil
    public var grownNetAboveEndMM: Double? = nil
    /// Seconds of the whole spent on the photo's part.
    public var photoSeconds: Double? = nil
    /// What the crease witnesses said and did, crease by crease, when they were asked.
    public var creases: [CreaseWitnessReport]? = nil
}

/// The net: nodes on a square grid in the flat sheet's turned coordinates
/// (s′ = s·cos + t·sin, t′ = −s·sin + t·cos, as in `FlattenLayout.rotation`).
public struct SheetMesh: Equatable {
    public var s0: Double
    public var t0: Double
    public var spacing: Double
    public var nx: Int
    public var ny: Int
    public var rotation: Double
    /// World positions, row by row: node (i, j) is at `nodes[j * nx + i]`.
    public var nodes: [Vec3]
    /// Creases the paper stands off the net at (CreaseLayer.swift). With any, the flat
    /// coordinates below are the paper's own, which is longer than the net across each
    /// crease; with none, the paper is the net.
    public var creases: [SheetCrease] = []
    /// Added to the creases' height everywhere (see `measureCreases`), meters.
    var creaseLevel = 0.0
    var cr: Double
    var sr: Double

    public init(s0: Double, t0: Double, spacing: Double, nx: Int, ny: Int, rotation: Double, nodes: [Vec3]) {
        precondition(nx >= 2 && ny >= 2 && nodes.count == nx * ny)
        self.s0 = s0; self.t0 = t0; self.spacing = spacing; self.nx = nx; self.ny = ny
        self.rotation = rotation; self.nodes = nodes
        cr = cos(rotation); sr = sin(rotation)
    }

    /// The net itself at its own turned flat coordinates. Beyond the net it carries on straight.
    @inline(__always)
    public func netPointTurned(_ sp: Double, _ tp: Double) -> Vec3 {
        let fx = (sp - s0) / spacing, fy = (tp - t0) / spacing
        let i = max(0, min(nx - 2, Int(fx.rounded(.down)))), j = max(0, min(ny - 2, Int(fy.rounded(.down))))
        let a = fx - Double(i), b = fy - Double(j)
        return nodes.withUnsafeBufferPointer { p -> Vec3 in
            let k = j * nx + i
            let p00 = p[k], p10 = p[k + 1], p01 = p[k + nx], p11 = p[k + nx + 1]
            let w00 = (1 - a) * (1 - b), w10 = a * (1 - b), w01 = (1 - a) * b, w11 = a * b
            return Vec3(w00 * p00.x + w10 * p10.x + w01 * p01.x + w11 * p11.x,
                        w00 * p00.y + w10 * p10.y + w01 * p01.y + w11 * p11.y,
                        w00 * p00.z + w10 * p10.z + w01 * p01.z + w11 * p11.z)
        }
    }

    /// The paper at turned flat coordinates: the net, and where it has creases, the
    /// paper standing off the net at them (see `SheetCrease`).
    @inline(__always)
    public func pointTurned(_ sp: Double, _ tp: Double) -> Vec3 {
        creases.isEmpty ? netPointTurned(sp, tp) : creasedPointTurned(sp, tp)
    }

    /// The surface at the flat sheet's own coordinates (s, t), as `FoldModel.surfacePoint`.
    @inline(__always)
    public func point(s: Double, t: Double) -> Vec3 {
        pointTurned(s * cr + t * sr, -s * sr + t * cr)
    }

    public func turned(_ s: Double, _ t: Double) -> (sp: Double, tp: Double) { (s * cr + t * sr, -s * sr + t * cr) }
    public func unturned(_ sp: Double, _ tp: Double) -> (s: Double, t: Double) { (sp * cr - tp * sr, sp * sr + tp * cr) }

    /// The quick pass's surface sampled on a grid that covers `bounds` (turned
    /// coordinates) and `margin` more on every side.
    public init(model: FoldModel, bounds: FlatBounds, rotation: Double, spacing h: Double, margin: Double) {
        let s0 = bounds.sMin - margin, t0 = bounds.tMin - margin
        let nx = max(2, Int(((bounds.length + 2 * margin) / h).rounded(.up)) + 1)
        let ny = max(2, Int(((bounds.width + 2 * margin) / h).rounded(.up)) + 1)
        let c = cos(rotation), sn = sin(rotation)
        var nodes: [Vec3] = []
        nodes.reserveCapacity(nx * ny)
        for j in 0..<ny {
            for i in 0..<nx {
                let sp = s0 + Double(i) * h, tp = t0 + Double(j) * h
                nodes.append(model.surfacePoint(s: sp * c - tp * sn, t: sp * sn + tp * c))
            }
        }
        self.init(s0: s0, t0: t0, spacing: h, nx: nx, ny: ny, rotation: rotation, nodes: nodes)
    }
}

// MARK: - Least squares

/// Rows of a sparse least-squares problem: minimise |J·x + r|² + damping·|x|².
struct SparseRows {
    var rowStart: [Int32] = [0]
    var col: [Int32] = []
    var val: [Double] = []
    var rhs: [Double] = []

    mutating func reserve(rows: Int, entries: Int) {
        rowStart.reserveCapacity(rows + 1); rhs.reserveCapacity(rows)
        col.reserveCapacity(entries); val.reserveCapacity(entries)
    }
    @inline(__always) mutating func put(_ c: Int, _ v: Double) { col.append(Int32(c)); val.append(v) }
    @inline(__always) mutating func end(_ r: Double) { rhs.append(r); rowStart.append(Int32(col.count)) }
    var rows: Int { rhs.count }

    /// Conjugate gradients on the normal equations, with the diagonal as preconditioner.
    ///
    /// The products with J and Jᵀ run in bands on the machine's cores. Jᵀ·(J·p) is
    /// gathered one unknown at a time, from its own entries taken in row order: each
    /// unknown's sum is made of the same terms added in the same order as when the rows
    /// were scattered one after another, so the answer is the same bit for bit however
    /// many cores there are. The sums over all unknowns stay in one pass, in order.
    func solve(unknowns n: Int, damping: Double, steps: Int, tolerance: Double = 1e-6) -> [Double] {
        let m = rows
        var x = [Double](repeating: 0, count: n)
        guard m > 0, n > 0 else { return x }
        // Jᵀ: each unknown's entries, row by row.
        let entries = col.count
        var tStart = [Int32](repeating: 0, count: n + 1)
        var tRow = [Int32](repeating: 0, count: entries)
        var tVal = [Double](repeating: 0, count: entries)
        var fill = [Int32](repeating: 0, count: n)
        rowStart.withUnsafeBufferPointer { rs in
            col.withUnsafeBufferPointer { cc in
                val.withUnsafeBufferPointer { vv in
                    tStart.withUnsafeMutableBufferPointer { ts in
                        tRow.withUnsafeMutableBufferPointer { tr in
                            tVal.withUnsafeMutableBufferPointer { tv in
                                fill.withUnsafeMutableBufferPointer { next in
                                    for e in 0..<entries { ts[Int(cc[e]) + 1] += 1 }
                                    for c in 0..<n { ts[c + 1] += ts[c]; next[c] = ts[c] }
                                    for i in 0..<m {
                                        for e in Int(rs[i])..<Int(rs[i + 1]) {
                                            let c = Int(cc[e]), t = Int(next[c])
                                            tr[t] = Int32(i); tv[t] = vv[e]
                                            next[c] += 1
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        var diag = [Double](repeating: damping, count: n)
        var g = [Double](repeating: 0, count: n)          // −Jᵀr − (JᵀJ + λ)x: the residual of the normal equations
        tStart.withUnsafeBufferPointer { ts in
            tRow.withUnsafeBufferPointer { tr in
                tVal.withUnsafeBufferPointer { tv in
                    rhs.withUnsafeBufferPointer { rr in
                        diag.withUnsafeMutableBufferPointer { dd in
                            g.withUnsafeMutableBufferPointer { gg in
                                concurrentBands(n, minBand: minBandValue2) { cols in
                                    for c in cols {
                                        var d = dd[c], s = gg[c]
                                        for t in Int(ts[c])..<Int(ts[c + 1]) {
                                            let v = tv[t], r = rr[Int(tr[t])]
                                            d += v * v
                                            s -= v * r
                                        }
                                        dd[c] = d; gg[c] = s
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        var z = [Double](repeating: 0, count: n)
        var p = [Double](repeating: 0, count: n)
        var ap = [Double](repeating: 0, count: n)
        var jp = [Double](repeating: 0, count: m)
        var gz = 0.0
        for c in 0..<n { z[c] = g[c] / diag[c]; p[c] = z[c]; gz += g[c] * z[c] }
        let start = gz
        guard start > 0 else { return x }
        for _ in 0..<steps {
            // ap = (JᵀJ + λ)·p
            rowStart.withUnsafeBufferPointer { rs in
                col.withUnsafeBufferPointer { cc in
                    val.withUnsafeBufferPointer { vv in
                        p.withUnsafeBufferPointer { pp in
                            jp.withUnsafeMutableBufferPointer { out in
                                concurrentBands(m, minBand: minBandValue4) { rows in
                                    for i in rows {
                                        var acc = 0.0
                                        for e in Int(rs[i])..<Int(rs[i + 1]) { acc += vv[e] * pp[Int(cc[e])] }
                                        out[i] = acc
                                    }
                                }
                            }
                            tStart.withUnsafeBufferPointer { ts in
                                tRow.withUnsafeBufferPointer { tr in
                                    tVal.withUnsafeBufferPointer { tv in
                                        jp.withUnsafeBufferPointer { jj in
                                            ap.withUnsafeMutableBufferPointer { out in
                                                concurrentBands(n, minBand: minBandValue5) { cols in
                                                    for c in cols {
                                                        var acc = damping * pp[c]
                                                        for t in Int(ts[c])..<Int(ts[c + 1]) {
                                                            let a = jj[Int(tr[t])]
                                                            if a == 0 { continue }
                                                            acc += tv[t] * a
                                                        }
                                                        out[c] = acc
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            var pap = 0.0
            for c in 0..<n { pap += p[c] * ap[c] }
            guard pap > 0 else { break }
            let alpha = gz / pap
            var next = 0.0
            for c in 0..<n {
                x[c] += alpha * p[c]
                g[c] -= alpha * ap[c]
                z[c] = g[c] / diag[c]
                next += g[c] * z[c]
            }
            if next <= tolerance * tolerance * start { break }
            let beta = next / gz
            gz = next
            for c in 0..<n { p[c] = z[c] + beta * p[c] }
        }
        return x
    }
}

// MARK: - Settling the net on the depth points

/// One depth point and where on the net it belongs.
struct MeshDatum {
    var p: Vec3
    /// Relative weight (1 for an ordinary stacked point).
    var w: Double
    /// Its place on the flat sheet, turned coordinates. Moves as the net settles.
    var sp: Double
    var tp: Double
    /// True for a point taken in beyond the quick pass's outline.
    var grown: Bool
    /// Set for a reading near the paper's edge: the unit direction from it to the camera.
    /// Such a reading may mix paper with the table beyond, so it says how low the paper
    /// may be, not where it is (see `SheetMeshOptions.edgeBand`).
    var up: Vec3? = nil
}

/// A straight thing on the paper as the photo shows it: a line of print, a rule, or one
/// of the paper's sides. Each point is a sight line from the camera; where it meets the
/// net is the point's place on the flat sheet, which moves as the net does.
struct MeshGuide {
    /// `margin`: where lines of print begin (or end), a straight line square to them.
    enum Kind { case print, side, margin }
    var kind: Kind
    /// True: it runs along s′ and so fixes t′. False: the other way.
    var alongS: Bool
    /// For a side: −1 the low one, +1 the high one.
    var outward = 0.0
    /// Unit directions of the sight lines, world.
    var rays: [Vec3]
    /// Where each meets the net, turned flat coordinates.
    var sp: [Double]
    var tp: [Double]
    /// Its straight line now: across = offset + slope · (along − mid).
    var offset = 0.0, slope = 0.0, mid = 0.0
    /// A line of print traced whole at the second look, where the first found pieces or
    /// nothing: kept from one tracing to the next, for its sight lines do not change.
    var whole = false

    /// True when most of `other`'s points lie on this guide, as both are placed now.
    func carries(_ other: MeshGuide) -> Bool {
        guard alongS == other.alongS, rays.count >= 2, !other.rays.isEmpty else { return false }
        let a = alongS ? sp : tp, c = alongS ? tp : sp
        let oa = other.alongS ? other.sp : other.tp, oc = other.alongS ? other.tp : other.sp
        let order = a.indices.sorted { a[$0] < a[$1] }
        var on = 0
        for i in oa.indices {
            guard oa[i] >= a[order.first!], oa[i] <= a[order.last!] else { continue }
            var k = 0
            while k + 2 < order.count, a[order[k + 1]] < oa[i] { k += 1 }
            let p = order[k], q = order[k + 1]
            let f = (oa[i] - a[p]) / max(carriesValue5, a[q] - a[p])
            if abs(c[p] + f * (c[q] - c[p]) - oc[i]) <= iLimit6 { on += 1 }
        }
        return 5 * on >= onLimit7 * oa.count
    }
}

struct MeshRelaxReport {
    var rounds = 0
    var startRms = 0.0, endRms = 0.0
    var grownStartRms: Double?, grownEndRms: Double?
    var worstStretch = 0.0
    var printStartRms: Double?, printEndRms: Double?
    var marginStartRms: Double?, marginEndRms: Double?
    var sideStartRms: Double?, sideEndRms: Double?
    /// Distance between opposite sides (along s′, along t′), 0 where not seen.
    var gapStart = [0.0, 0.0], gapEnd = [0.0, 0.0]
}

/// Moves the nodes of `mesh` to fit `data` while keeping the net's strings their length.
/// `creaseLines` are lines on the flat sheet, in the model's own (s, t), each as a place
/// on s: the creases of the quick pass, across which bending is free.
/// `guides` are the photo's straight things, seen from `eye`; `sideGap` is the distance
/// opposite sides should be apart (along s′, along t′) when the paper's size is known.
func relaxSheetMesh(_ mesh: inout SheetMesh, data: inout [MeshDatum], creaseS: [Double],
                    options o: SheetMeshOptions) -> MeshRelaxReport {
    var none: [MeshGuide] = []
    return relaxSheetMesh(&mesh, data: &data, creaseS: creaseS, guides: &none, eye: .zero, sideGap: nil, options: o)
}

func relaxSheetMesh(_ mesh: inout SheetMesh, data: inout [MeshDatum], creaseS: [Double],
                    creaseLean: [(tilt: Double, tMid: Double)] = [],
                    guides: inout [MeshGuide], eye: Vec3, sideGap: (s: Double, t: Double)?,
                    hold: (home: [Vec3], share: [Double])? = nil, bendFree: [Double]? = nil,
                    options o: SheetMeshOptions) -> MeshRelaxReport {
    var report = MeshRelaxReport()
    let nx = mesh.nx, ny = mesh.ny, n = nx * ny, h = mesh.spacing
    let start = mesh.nodes
    let wStretchEnd = 1 / o.stretchSigma, wAnchor = 1 / o.anchorSigma
    let cr = cos(mesh.rotation), sr = sin(mesh.rotation)

    // How free each node is to bend: 1, or `creaseFreedom` within a node of a crease.
    var bendScale = [Double](repeating: 1, count: n)
    if !creaseS.isEmpty {
        for j in 0..<ny {
            for i in 0..<nx {
                let sp = mesh.s0 + Double(i) * h, tp = mesh.t0 + Double(j) * h
                let s = sp * cr - tp * sr, t = sp * sr + tp * cr
                for (q, c) in creaseS.enumerated() {
                    let lean = q < creaseLean.count ? creaseLean[q].tilt * (t - creaseLean[q].tMid) : 0
                    if abs(s - c - lean) <= 1.0 * h { bendScale[j * nx + i] = o.creaseFreedom }
                }
            }
        }
    }

    if let f = bendFree, f.count == n { for k in 0..<n { bendScale[k] = max(bendScale[k], f[k]) } }

    // The strings: right, down, and the two diagonals of each square.
    var strings: [(a: Int32, b: Int32, rest: Double)] = []
    strings.reserveCapacity(4 * n)
    for j in 0..<ny {
        for i in 0..<nx {
            let k = j * nx + i
            if i + 1 < nx { strings.append((Int32(k), Int32(k + 1), h)) }
            if j + 1 < ny { strings.append((Int32(k), Int32(k + nx), h)) }
            if i + 1 < nx, j + 1 < ny {
                strings.append((Int32(k), Int32(k + nx + 1), h * 2.0.squareRoot()))
                strings.append((Int32(k + 1), Int32(k + nx), h * 2.0.squareRoot()))
            }
        }
    }

    /// Where each datum sits on the net now: its square, its weights, the normal there,
    /// and its distance along that normal. Also slides the datum to the nearest place.
    struct Foot { var k: Int; var a: Double; var b: Double; var normal: Vec3; var e: Double }
    func feet(_ nodes: [Vec3], slide: Bool) -> [Foot] {
        var out = [Foot](repeating: Foot(k: 0, a: 0, b: 0, normal: Vec3(0, 0, 1), e: 0), count: data.count)
        let sMax = mesh.s0 + Double(nx - 1) * h, tMax = mesh.t0 + Double(ny - 1) * h
        let mesh = mesh
        // Each datum is worked out alone and written to its own place: they run in
        // bands at once, the same bit for bit as one after another.
        data.withUnsafeMutableBufferPointer { data in
            out.withUnsafeMutableBufferPointer { out in
                concurrentBands(data.count, minBand: minBandValue8) { which in
                    for q in which {
                        var sp = data[q].sp, tp = data[q].tp
                        var foot = Foot(k: 0, a: 0, b: 0, normal: Vec3(0, 0, 1), e: 0)
                        for pass in 0..<(slide ? 3 : 1) {
                            let fx = (sp - mesh.s0) / h, fy = (tp - mesh.t0) / h
                            let i = max(0, min(nx - 2, Int(fx.rounded(.down)))), j = max(0, min(ny - 2, Int(fy.rounded(.down))))
                            let a = max(0, min(1, fx - Double(i))), b = max(0, min(1, fy - Double(j)))
                            let k = j * nx + i
                            let p00 = nodes[k], p10 = nodes[k + 1], p01 = nodes[k + nx], p11 = nodes[k + nx + 1]
                            let su = ((p10 - p00) * (1 - b) + (p11 - p01) * b) / h
                            let sv = ((p01 - p00) * (1 - a) + (p11 - p10) * a) / h
                            let on = p00 * ((1 - a) * (1 - b)) + p10 * (a * (1 - b)) + p01 * ((1 - a) * b) + p11 * (a * b)
                            let d = data[q].p - on
                            let nrm = su.cross(sv).normalized
                            foot = Foot(k: k, a: a, b: b, normal: nrm, e: -d.dot(nrm))
                            guard slide, pass < 2 else { break }
                            // The nearest point on the surface: one Newton step along its tangents.
                            let uu = su.dot(su), uv = su.dot(sv), vv = sv.dot(sv)
                            let det = uu * vv - uv * uv
                            guard det > detLimit9 else { break }
                            let ru = su.dot(d), rv = sv.dot(d)
                            var ds = (vv * ru - uv * rv) / det, dt = (uu * rv - uv * ru) / det
                            let len = (ds * ds + dt * dt).squareRoot()
                            if len > lenLimit10 * h { ds *= hFactor11 * h / len; dt *= hFactor12 * h / len }
                            if len < lenLimit13 { break }
                            sp = max(mesh.s0, min(sMax, sp + ds)); tp = max(mesh.t0, min(tMax, tp + dt))
                        }
                        if slide { data[q].sp = sp; data[q].tp = tp }
                        out[q] = foot
                    }
                }
            }
        }
        return out
    }
    func rms(_ f: [Foot], grown: Bool?) -> Double? {
        var ss = 0.0, w = 0.0
        for (q, x) in f.enumerated() where grown == nil || data[q].grown == grown! { ss += x.e * x.e; w += 1 }
        return w > 0 ? (ss / w).squareRoot() : nil
    }

    // The photo's straight things.
    struct Cell { var k: Int; var a: Double; var b: Double; var on: Vec3; var su: Vec3; var sv: Vec3 }
    let sHigh = mesh.s0 + Double(nx - 1) * h, tHigh = mesh.t0 + Double(ny - 1) * h
    func cellAt(_ nodes: [Vec3], _ sp: Double, _ tp: Double) -> Cell {
        let fx = (sp - mesh.s0) / h, fy = (tp - mesh.t0) / h
        let i = max(0, min(nx - 2, Int(fx.rounded(.down)))), j = max(0, min(ny - 2, Int(fy.rounded(.down))))
        let a = max(0, min(1, fx - Double(i))), b = max(0, min(1, fy - Double(j)))
        let k = j * nx + i
        let p00 = nodes[k], p10 = nodes[k + 1], p01 = nodes[k + nx], p11 = nodes[k + nx + 1]
        return Cell(k: k, a: a, b: b,
                    on: p00 * ((1 - a) * (1 - b)) + p10 * (a * (1 - b)) + p01 * ((1 - a) * b) + p11 * (a * b),
                    su: ((p10 - p00) * (1 - b) + (p11 - p01) * b) / h,
                    sv: ((p01 - p00) * (1 - a) + (p11 - p10) * a) / h)
    }
    /// Where each sight line meets the net now.
    func place(_ nodes: [Vec3]) {
        if !mesh.creases.isEmpty {
            // The sight lines meet the paper, which stands off the net at its creases.
            var paper = mesh
            paper.nodes = nodes
            for gi in guides.indices {
                for i in guides[gi].rays.indices {
                    let q = paper.meet(eye: eye, ray: guides[gi].rays[i], from: guides[gi].sp[i], guides[gi].tp[i])
                    guides[gi].sp[i] = q.sp; guides[gi].tp[i] = q.tp
                }
            }
            return
        }
        for gi in guides.indices {
            for i in guides[gi].rays.indices {
                var sp = guides[gi].sp[i], tp = guides[gi].tp[i]
                let d = guides[gi].rays[i]
                for _ in 0..<placeLimit14 {
                    let c = cellAt(nodes, sp, tp)
                    let r = c.on - eye
                    let pr = r - d * r.dot(d), pu = c.su - d * c.su.dot(d), pv = c.sv - d * c.sv.dot(d)
                    let uu = pu.dot(pu), uv = pu.dot(pv), vv = pv.dot(pv)
                    let det = uu * vv - uv * uv
                    guard det > detLimit15 else { break }
                    let ru = -pu.dot(pr), rv = -pv.dot(pr)
                    var ds = (vv * ru - uv * rv) / det, dt = (uu * rv - uv * ru) / det
                    let len = (ds * ds + dt * dt).squareRoot()
                    if len > lenLimit16 * h { ds *= hFactor17 * h / len; dt *= hFactor18 * h / len }
                    sp = max(mesh.s0, min(sHigh, sp + ds)); tp = max(mesh.t0, min(tHigh, tp + dt))
                    if len < lenLimit19 { break }
                }
                guides[gi].sp[i] = sp; guides[gi].tp[i] = tp
            }
        }
    }
    func middle(_ v: [Double]) -> Double { let s = v.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
    /// Each guide's straight line: print shares one direction (rows; columns square to
    /// them), the sides another; opposite sides are held the paper's size apart.
    func straighten() {
        for kind in [MeshGuide.Kind.print, .side] {
            var slopes: [(s: Double, w: Double)] = []
            for g in guides where g.kind == kind && g.rays.count >= 2 {
                let along = g.alongS ? g.sp : g.tp, across = g.alongS ? g.tp : g.sp
                let c = Double(along.count)
                let mx = along.reduce(0, +) / c, my = across.reduce(0, +) / c
                var sxx = 0.0, sxy = 0.0
                for i in along.indices { sxx += (along[i] - mx) * (along[i] - mx); sxy += (along[i] - mx) * (across[i] - my) }
                guard sxx > 0 else { continue }
                slopes.append((g.alongS ? sxy / sxx : -sxy / sxx, sxx.squareRoot()))
            }
            slopes.sort { $0.s < $1.s }
            let half = slopes.reduce(0) { $0 + $1.w } / 2
            var run = 0.0, common = 0.0
            for q in slopes { run += q.w; if run >= half { common = q.s; break } }
            for gi in guides.indices where guides[gi].kind == kind || (kind == .print && guides[gi].kind == .margin) {
                let g = guides[gi]
                let along = g.alongS ? g.sp : g.tp, across = g.alongS ? g.tp : g.sp
                let slope = g.alongS ? common : -common
                let mid = kind == .side ? 0 : along.reduce(0, +) / Double(max(1, along.count))
                guides[gi].slope = slope; guides[gi].mid = mid
                guides[gi].offset = middle(along.indices.map { across[$0] - slope * (along[$0] - mid) })
            }
        }
        // Opposite sides, the paper's size apart. Depth's scale is not sure to a few
        // percent, and the picture is brought to the paper's size at the end in any
        // case; so it is the paper's shape that is held, at the scale the net has, and
        // only when both pairs of sides are seen.
        var pairs: [(lo: Int, hi: Int, gap: Double, want: Double, slope: Double)] = []
        for alongS in [false, true] {
            guard let lo = guides.firstIndex(where: { $0.kind == .side && $0.alongS == alongS && $0.outward < 0 }),
                  let hi = guides.firstIndex(where: { $0.kind == .side && $0.alongS == alongS && $0.outward > 0 }) else { continue }
            let slope = guides[lo].slope
            let gapNow = (guides[hi].offset - guides[lo].offset) / (1 + slope * slope).squareRoot()
            // Sides along t′ are apart along s′.
            report.gapEnd[alongS ? 1 : 0] = gapNow
            if let want = sideGap.map({ alongS ? $0.t : $0.s }), want > 0, gapNow > 0 { pairs.append((lo, hi, gapNow, want, slope)) }
        }
        if pairs.count == 2 {
            let k = ((pairs[0].gap / pairs[0].want) * (pairs[1].gap / pairs[1].want)).squareRoot()
            for p in pairs where abs(p.gap / (p.want * k) - 1) <= o.sizeReach {
                let e = (p.want * k - p.gap) * (1 + p.slope * p.slope).squareRoot() * o.sizePull / (1 + o.sizePull)
                let n1 = Double(guides[p.lo].rays.count), n2 = Double(guides[p.hi].rays.count)
                guides[p.lo].offset -= e * n2 / (n1 + n2)
                guides[p.hi].offset += e * n1 / (n1 + n2)
            }
        }
    }
    func off(_ g: MeshGuide, _ i: Int) -> Double {
        g.alongS ? g.tp[i] - g.offset - g.slope * (g.sp[i] - g.mid) : g.sp[i] - g.offset - g.slope * (g.tp[i] - g.mid)
    }
    func guideRms(_ kind: MeshGuide.Kind) -> Double? {
        var ss = 0.0, c = 0.0
        for g in guides where g.kind == kind { for i in g.rays.indices { let r = off(g, i); ss += r * r; c += 1 } }
        return c > 0 ? (ss / c).squareRoot() : nil
    }

    var nodes = mesh.nodes
    var foot = feet(nodes, slide: false)
    report.startRms = rms(foot, grown: nil) ?? 0
    report.grownStartRms = rms(foot, grown: true)
    if !guides.isEmpty {
        place(nodes); straighten()
        report.printStartRms = guideRms(.print); report.sideStartRms = guideRms(.side); report.marginStartRms = guideRms(.margin)
        report.gapStart = report.gapEnd
    }

    let wData = 1 / o.dataSigma, wBend = 1 / o.bendSigma
    for round in 0..<o.iterations {
        report.rounds = round + 1
        let slack = pow(max(1, o.slackAtStart), max(0, 1 - Double(round) / Double(max(1, o.tightenRounds))))
        let wStretch = wStretchEnd / slack
        var rows = SparseRows()
        rows.reserve(rows: strings.count + 9 * n + 3 * n + data.count,
                     entries: entriesValue20 * strings.count + 30 * n + 3 * n + 12 * data.count)
        // Strings keep their length.
        for st in strings {
            let a = Int(st.a), b = Int(st.b)
            let d = nodes[b] - nodes[a]
            let len = max(relaxSheetMeshValue21, d.length)
            let u = d / len
            rows.put(3 * a, -wStretch * u.x); rows.put(3 * a + 1, -wStretch * u.y); rows.put(3 * a + 2, -wStretch * u.z)
            rows.put(3 * b, wStretch * u.x); rows.put(3 * b + 1, wStretch * u.y); rows.put(3 * b + 2, wStretch * u.z)
            rows.end(wStretch * (len - st.rest))
        }
        // Bending: second differences along the rows and the columns, and the twist of
        // each square. Each is three rows (x, y, z) sharing one weight.
        func bend(_ idx: [Int], _ coef: [Double], scale: Double) {
            var v = Vec3.zero
            for (k, c) in zip(idx, coef) { v += nodes[k] * c }
            let sigma = scale / wBend
            let size = v.length / sigma
            let w = (size > o.bendHuber ? (o.bendHuber / size).squareRoot() : 1) / sigma
            for axis in 0..<bendLimit22 {
                for (k, c) in zip(idx, coef) { rows.put(3 * k + axis, w * c) }
                rows.end(w * (axis == 0 ? v.x : (axis == 1 ? v.y : v.z)))
            }
        }
        for j in 0..<ny {
            for i in 0..<nx {
                let k = j * nx + i
                if i > 0, i + 1 < nx { bend([k - 1, k, k + 1], [1, -2, 1], scale: bendScale[k]) }
                if j > 0, j + 1 < ny { bend([k - nx, k, k + nx], [1, -2, 1], scale: bendScale[k]) }
                if i + 1 < nx, j + 1 < ny {
                    bend([k, k + 1, k + nx, k + nx + 1], [1, -1, -1, 1],
                         scale: max(max(bendScale[k], bendScale[k + 1]), max(bendScale[k + nx], bendScale[k + nx + 1])))
                }
            }
        }
        // A weak hold on where each node began.
        for k in 0..<n {
            let d = nodes[k] - start[k]
            rows.put(3 * k, wAnchor); rows.end(wAnchor * d.x)
            rows.put(3 * k + 1, wAnchor); rows.end(wAnchor * d.y)
            rows.put(3 * k + 2, wAnchor); rows.end(wAnchor * d.z)
        }
        // Where nothing speaks for a node, a firm hold on the quick pass's surface.
        if let h = hold {
            for k in 0..<n where h.share[k] > kLimit23 {
                let w = h.share[k] / o.gateSigma
                let d = nodes[k] - h.home[k]
                rows.put(3 * k, w); rows.end(w * d.x)
                rows.put(3 * k + 1, w); rows.end(w * d.y)
                rows.put(3 * k + 2, w); rows.end(w * d.z)
            }
        }
        // Depth points, along the normal.
        for (q, f) in foot.enumerated() {
            let size = abs(f.e)
            let robust = size > o.dataHuber ? (o.dataHuber / size).squareRoot() : 1
            var w = wData * data[q].w.squareRoot() * robust
            // A reading at the paper's edge that lies beyond the net, as the camera sees it.
            if let up = data[q].up, f.e * f.normal.dot(up) > 0 { w *= o.liftedEnds ? o.endLow : o.edgeLow }
            let ws = [(1 - f.a) * (1 - f.b), f.a * (1 - f.b), (1 - f.a) * f.b, f.a * f.b]
            let ks = [f.k, f.k + 1, f.k + nx, f.k + nx + 1]
            for c in 0..<relaxSheetMeshLimit24 {
                rows.put(3 * ks[c], w * ws[c] * f.normal.x)
                rows.put(3 * ks[c] + 1, w * ws[c] * f.normal.y)
                rows.put(3 * ks[c] + 2, w * ws[c] * f.normal.z)
            }
            rows.end(w * f.e)
        }
        // The photo's straight things: each sight line must meet the net on its line.
        // Moving the net by δ under a fixed sight line moves the meeting place on the
        // flat sheet by −(JᵀΠJ)⁻¹JᵀΠ·δ, J the net's two tangents and Π the projection
        // across the sight line.
        for g in guides {
            let sigma = g.kind == .print ? o.lineSigma : g.kind == .side ? o.sideSigma : o.marginSigma
            let huber = g.kind == .print ? o.lineHuber : g.kind == .side ? o.sideHuber : o.marginHuber
            for i in g.rays.indices {
                // (With creases, the guide's place is the paper's; the net's is under it.)
                let under = mesh.creases.isEmpty ? (sp: g.sp[i], tp: g.tp[i]) : mesh.netTurned(fromPaper: g.sp[i], g.tp[i])
                let c = cellAt(nodes, under.sp, under.tp), d = g.rays[i]
                let pu = c.su - d * c.su.dot(d), pv = c.sv - d * c.sv.dot(d)
                let uu = pu.dot(pu), uv = pu.dot(pv), vv = pv.dot(pv)
                let det = uu * vv - uv * uv
                guard det > detLimit25 else { continue }          // a sight line that grazes the paper
                let n0 = g.alongS ? -g.slope : 1, n1 = g.alongS ? 1 : -g.slope
                let grad = pu * ((vv * n0 - uv * n1) / det) + pv * ((uu * n1 - uv * n0) / det)
                let r = off(g, i)
                let size = abs(r)
                let w = (size > huber ? (huber / size).squareRoot() : 1) / sigma
                let ws = [(1 - c.a) * (1 - c.b), c.a * (1 - c.b), (1 - c.a) * c.b, c.a * c.b]
                let ks = [c.k, c.k + 1, c.k + nx, c.k + nx + 1]
                for q in 0..<relaxSheetMeshLimit26 {
                    rows.put(3 * ks[q], -w * ws[q] * grad.x)
                    rows.put(3 * ks[q] + 1, -w * ws[q] * grad.y)
                    rows.put(3 * ks[q] + 2, -w * ws[q] * grad.z)
                }
                rows.end(w * r)
            }
        }
        let step = rows.solve(unknowns: unknownsValue27 * n, damping: 1 / (o.roundReach * o.roundReach), steps: o.solverSteps)
        var worst = 0.0, worstAt = 0
        for k in 0..<n {
            let d = (step[3 * k] * step[3 * k] + step[3 * k + 1] * step[3 * k + 1] + step[3 * k + 2] * step[3 * k + 2]).squareRoot()
            if d > worst { worst = d; worstAt = k }
        }
        let scale = worst > o.maxStep ? o.maxStep / worst : 1
        for k in 0..<n {
            nodes[k] = nodes[k] + Vec3(step[3 * k], step[3 * k + 1], step[3 * k + 2]) * scale
        }
        foot = feet(nodes, slide: true)
        if !guides.isEmpty { place(nodes); straighten() }
        if o.verbose {
            var st = 0.0, stAt = 0
            for q in strings {
                let e = abs((nodes[Int(q.b)] - nodes[Int(q.a)]).length / q.rest - 1)
                if e > st { st = e; stAt = Int(q.a) }
            }
            print(String(format: "  mesh round %d: step %.3f mm at node (%d, %d) (limited ×%.2f), data rms %.3f mm, worst stretch %.2f%% at (%d, %d) of %d × %d, slack %.1f; print %.3f mm, sides %.3f mm, gaps %.1f × %.1f mm",
                         round + 1, worst * worstFactor28, worstAt % nx, worstAt / nx, scale, (rms(foot, grown: nil) ?? 0) * relaxSheetMeshFactor29,
                         st * stFactor30, stAt % nx, stAt / nx, nx, ny, slack,
                         (guideRms(.print) ?? 0) * relaxSheetMeshFactor31, (guideRms(.side) ?? 0) * relaxSheetMeshFactor32, report.gapEnd[0] * relaxSheetMeshFactor33, report.gapEnd[1] * relaxSheetMeshFactor34))
        }
        if worst * scale < o.tolerance && slack <= 1 { break }
    }
    mesh.nodes = nodes
    foot = feet(nodes, slide: false)
    report.endRms = rms(foot, grown: nil) ?? 0
    report.grownEndRms = rms(foot, grown: true)
    report.printEndRms = guideRms(.print); report.sideEndRms = guideRms(.side); report.marginEndRms = guideRms(.margin)
    for st in strings {
        let len = (nodes[Int(st.b)] - nodes[Int(st.a)]).length
        report.worstStretch = max(report.worstStretch, abs(len / st.rest - 1))
    }
    return report
}

// MARK: - A fold the depth missed

/// Paper that stands off the net, as the bending of the print shows it.
struct PrintRelief {
    /// The most the net was raised (toward its normal; negative, lowered), meters, and where.
    var height: Double
    var sp: Double, tp: Double
    /// Nodes raised, and the points of print that spoke.
    var nodes: Int
    var points: Int
    /// The lines that said so run along s′ (true) or t′.
    var alongS = true
}

/// Raises the net (and `home`, the surface that nodes with no evidence are held to)
/// where the lines of print say the paper stands off it. `guides` are as traced on `mesh`.
///
/// A point of paper standing e off the net along its normal is seen, along its sight
/// line d, at a place on the flat sheet that is off by e · (d·c)/(d·n) across the line
/// (c the net's tangent across the line, n its normal). So each point of a bent line
/// names a height, and names it the better the more its sight line slants. Print under
/// the camera says nothing, and is not moved by a height either. This is the solver's
/// own reading of a line, taken in one stride: the solver, a few millimetres a round
/// against a thousand depth points, does not get there.
func liftPrintRelief(mesh: inout SheetMesh, home: inout [Vec3], data: inout [MeshDatum], guides: [MeshGuide], eye: Vec3,
                     minHeight: Double, raisedSum: inout [Double], options o: SheetMeshOptions) -> (relief: PrintRelief, free: [Double])? {
    let prints = guides.filter { $0.kind == .print && $0.rays.count >= countLimit35 }
    let nS = prints.filter { $0.alongS }.reduce(0) { $0 + $1.rays.count }
    let alongS = 2 * nS >= prints.reduce(0) { $0 + $1.rays.count }
    let lines = prints.filter { $0.alongS == alongS }
    guard lines.count >= countLimit36 else { return nil }
    let h = mesh.spacing, nx = mesh.nx, ny = mesh.ny
    // Each line's own straight line: the slope they share, and its middle offset.
    var slopes: [(s: Double, w: Double)] = []
    for g in lines {
        let a = alongS ? g.sp : g.tp, c = alongS ? g.tp : g.sp
        let n = Double(a.count), ma = a.reduce(0, +) / n, mc = c.reduce(0, +) / n
        var sxx = 0.0, sxy = 0.0
        for i in a.indices { sxx += (a[i] - ma) * (a[i] - ma); sxy += (a[i] - ma) * (c[i] - mc) }
        if sxx > 0 { slopes.append((sxy / sxx, sxx.squareRoot())) }
    }
    slopes.sort { $0.s < $1.s }
    let halfW = slopes.reduce(0) { $0 + $1.w } / 2
    var run = 0.0, slope = 0.0
    for q in slopes { run += q.w; if run >= halfW { slope = q.s; break } }
    func middle(_ v: [Double]) -> Double { let s = v.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
    // What each point says: how far it is off its line, and its lever.
    struct Say { var sp: Double; var tp: Double; var r: Double; var lever: Double }
    var says: [Say] = []
    for g in lines {
        let a = alongS ? g.sp : g.tp, c = alongS ? g.tp : g.sp
        let off = middle(a.indices.map { c[$0] - slope * a[$0] })
        for i in a.indices {
            let d = h / 2
            let su = (mesh.pointTurned(g.sp[i] + d, g.tp[i]) - mesh.pointTurned(g.sp[i] - d, g.tp[i])) / (2 * d)
            let sv = (mesh.pointTurned(g.sp[i], g.tp[i] + d) - mesh.pointTurned(g.sp[i], g.tp[i] - d)) / (2 * d)
            let n = su.cross(sv).normalized, cross = alongS ? sv : su
            let dn = g.rays[i].dot(n)
            guard abs(dn) > dnLimit37 else { continue }
            let lever = g.rays[i].dot(cross) / (cross.dot(cross) * dn)
            let r = c[i] - off - slope * a[i]
            guard abs(lever) >= leverLimit38, abs(r) <= o.reliefMost * abs(lever) else { continue }
            says.append(Say(sp: g.sp[i], tp: g.tp[i], r: r, lever: lever))
        }
    }
    guard says.count >= countLimit42 else { return nil }
    // The height at each node: what the points near it say, each by its lever; with
    // little said, little is done.
    let reachAlong = o.reliefAlong, reachAcross = o.reliefAcross
    var num = [Double](repeating: 0, count: nx * ny), den = [Double](repeating: 0, count: nx * ny)
    for q in says {
        let ra = reachAlongFactor40 * reachAlong, rc = reachAcrossFactor41 * reachAcross
        let rs = alongS ? ra : rc, rt = alongS ? rc : ra
        let i0 = max(0, Int(((q.sp - rs - mesh.s0) / h).rounded(.up))), i1 = min(nx - 1, Int(((q.sp + rs - mesh.s0) / h).rounded(.down)))
        let j0 = max(0, Int(((q.tp - rt - mesh.t0) / h).rounded(.up))), j1 = min(ny - 1, Int(((q.tp + rt - mesh.t0) / h).rounded(.down)))
        guard i0 <= i1, j0 <= j1 else { continue }
        for j in j0...j1 { for i in i0...i1 {
            let ds = mesh.s0 + Double(i) * h - q.sp, dt = mesh.t0 + Double(j) * h - q.tp
            let da = (alongS ? ds : dt) / reachAlong, dc = (alongS ? dt : ds) / reachAcross
            let g = exp(-0.5 * (da * da + dc * dc))
            num[j * nx + i] -= g * q.r * q.lever; den[j * nx + i] += g * q.lever * q.lever
        } }
    }
    var lift = [Double](repeating: 0, count: nx * ny)
    var top = 0, raised = 0
    for k in 0..<(nx * ny) {
        let e = num[k] / (den[k] + o.reliefPrior)
        // Under the noise of a traced line nothing is raised.
        lift[k] = e > 0 ? max(0, e - o.reliefQuiet) : min(0, e + o.reliefQuiet)
        // No more in all, over the passes, than paper is believed to stand off the net.
        if raisedSum.count == lift.count {
            let room = max(0, o.reliefSum - abs(raisedSum[k]))
            lift[k] = max(-room, min(room, lift[k]))
        }
        if abs(lift[k]) > abs(lift[top]) { top = k }
        if lift[k] != 0 { raised += 1 }
    }
    guard abs(lift[top]) >= minHeight else { return nil }
    if raisedSum.count == lift.count { for k in lift.indices { raisedSum[k] += lift[k] } }

    let topSp = mesh.s0 + Double(top % nx) * h, topTp = mesh.t0 + Double(top / nx) * h
    let free = raiseNet(mesh: &mesh, home: &home, data: &data, lift: lift, said: den, alongS: alongS, options: o)
    return (PrintRelief(height: lift[top], sp: topSp, tp: topTp, nodes: raised, points: says.count, alongS: alongS), free)
}

/// Moves each node of the net (and of `home`) by `lift` along the net's normal, keeps
/// the nodes their distances apart along the lines that run along s′ (`alongS`) or t′,
/// quietens the depth points under what was raised, and returns where bending is free.
func raiseNet(mesh: inout SheetMesh, home: inout [Vec3], data: inout [MeshDatum], lift: [Double], said den: [Double],
              alongS: Bool, options o: SheetMeshOptions) -> [Double] {
    let h = mesh.spacing, nx = mesh.nx, ny = mesh.ny
    // Raise each node along the net's normal, then set the nodes back their own
    // distances apart along the lines: a ridge is more paper, not stretched paper.
    func raise(_ nodes: [Vec3]) -> [Vec3] {
        var out = nodes
        for j in 0..<ny { for i in 0..<nx where lift[j * nx + i] != 0 {
            let k = j * nx + i
            let su = nodes[j * nx + min(nx - 1, i + 1)] - nodes[j * nx + max(0, i - 1)]
            let sv = nodes[min(ny - 1, j + 1) * nx + i] - nodes[max(0, j - 1) * nx + i]
            out[k] = nodes[k] + su.cross(sv).normalized * lift[k]
        } }
        let fibres = alongS ? ny : nx, len = alongS ? nx : ny
        for f in 0..<fibres {
            func index(_ m: Int) -> Int { alongS ? f * nx + m : m * nx + f }
            var was = [0.0], now = [0.0]
            for m in 1..<len {
                was.append(was[m - 1] + (nodes[index(m)] - nodes[index(m - 1)]).length)
                now.append(now[m - 1] + (out[index(m)] - out[index(m - 1)]).length)
            }
            guard abs(now[len - 1] - was[len - 1]) > raiseLimit42 else { continue }
            let line = (0..<len).map { out[index($0)] }
            let m0 = len / 2
            var seg = 0
            for m in 0..<len {
                let want = now[m0] + was[m] - was[m0]
                while seg + 2 < len, now[seg + 1] < want { seg += 1 }
                while seg > 0, now[seg] > want { seg -= 1 }
                let span = max(raiseValue43, now[seg + 1] - now[seg])
                out[index(m)] = line[seg] + (line[seg + 1] - line[seg]) * ((want - now[seg]) / span)
            }
        }
        return out
    }
    // Depth that missed the paper by this much there has no more to say there.
    for q in data.indices {
        let i = max(0, min(nx - 1, Int(((data[q].sp - mesh.s0) / h).rounded()))), j = max(0, min(ny - 1, Int(((data[q].tp - mesh.t0) / h).rounded())))
        let share = min(1, abs(lift[j * nx + i]) / o.reliefDeaf)
        data[q].w *= 1 - share * (1 - o.reliefDepthShare)
    }
    mesh.nodes = raise(mesh.nodes)
    home = raise(home)
    // Bending is free where the raised net bends.
    var free = [Double](repeating: 1, count: nx * ny)
    for j in 0..<ny { for i in 0..<nx {
        let k = j * nx + i
        var bend = 0.0
        if i > 0, i + 1 < nx { bend = max(bend, (mesh.nodes[k - 1] + mesh.nodes[k + 1] - mesh.nodes[k] * 2).length) }
        if j > 0, j + 1 < ny { bend = max(bend, (mesh.nodes[k - nx] + mesh.nodes[k + nx] - mesh.nodes[k] * 2).length) }
        if bend > bendLimit44 * o.bendSigma, den[k] > 0 { free[k] = o.creaseFreedom }
    } }
    return free
}

/// Paper that stands off the net, as the bend of the paper's own sides shows it: the
/// height at each node (not yet applied), for the sides that run along s′ (`alongS`) or t′.
///
/// A sheet's side is straight on the flat sheet. Where the paper stands off the net, the
/// sight line to its edge meets the net to one side of that straight line, by the height
/// times the sight line's slant (see `liftPrintRelief`). Each side so names a height all
/// along itself; its straight line is laid through its two ends, where the net is taken
/// at its word. The two opposite sides are believed only when their heights rise and fall
/// together (a fold runs from side to side; a nick, a curl at one edge or a badly seen
/// edge does not), and between them the height runs evenly from the one to the other.
func sideRelief(mesh: SheetMesh, guides: [MeshGuide], alongS: Bool, minHeight: Double,
                options o: SheetMeshOptions) -> (lift: [Double], relief: PrintRelief)? {
    let sides = guides.filter { $0.kind == .side && $0.alongS == alongS && $0.rays.count >= countLimit45 }
    guard let lowSide = sides.first(where: { $0.outward < 0 }), let highSide = sides.first(where: { $0.outward > 0 }) else { return nil }
    let h = mesh.spacing, nx = mesh.nx, ny = mesh.ny
    let n = alongS ? nx : ny, a0 = alongS ? mesh.s0 : mesh.t0
    func profile(_ g: MeshGuide) -> (e: [Double], said: [Double], across: Double, points: Int)? {
        let a = alongS ? g.sp : g.tp, c = alongS ? g.tp : g.sp
        guard let lo = a.min(), let hi = a.max(), hi - lo >= loLimit46 else { return nil }
        // Its straight line, through its two ends.
        let reach = o.sideReliefEnds * (hi - lo)
        var m = 0.0, sa = 0.0, sc = 0.0
        var lows = 0, highs = 0
        for i in a.indices where a[i] <= lo + reach || a[i] >= hi - reach {
            m += 1; sa += a[i]; sc += c[i]
            if a[i] <= lo + reach { lows += 1 } else { highs += 1 }
        }
        guard lows >= lowsLimit47, highs >= highsLimit48 else { return nil }
        var ma = sa / m, mc = sc / m
        var saa = 0.0, sac = 0.0
        for i in a.indices where a[i] <= lo + reach || a[i] >= hi - reach {
            saa += (a[i] - ma) * (a[i] - ma); sac += (a[i] - ma) * (c[i] - mc)
        }
        guard saa > 0 else { return nil }
        var slope = sac / saa
        if o.sideReliefWhole {
            // The line the whole side lies nearest to, by least absolute distance: each
            // station weighs as one over its distance from the line last found.
            var w = [Double](repeating: 1, count: a.count)
            for _ in 0..<profileLimit49 {
                var sw = 0.0, swa = 0.0, swc = 0.0
                for i in a.indices { sw += w[i]; swa += w[i] * a[i]; swc += w[i] * c[i] }
                let na = swa / sw, nc = swc / sw
                var waa = 0.0, wac = 0.0
                for i in a.indices { waa += w[i] * (a[i] - na) * (a[i] - na); wac += w[i] * (a[i] - na) * (c[i] - nc) }
                guard waa > 0 else { break }
                ma = na; mc = nc; slope = wac / waa
                for i in a.indices { w[i] = 1 / max(profileValue50, abs(c[i] - mc - slope * (a[i] - ma))) }
            }
        }
        var num = [Double](repeating: 0, count: n), den = [Double](repeating: 0, count: n)
        var points = 0
        for i in a.indices {
            let d = h / 2
            let su = (mesh.pointTurned(g.sp[i] + d, g.tp[i]) - mesh.pointTurned(g.sp[i] - d, g.tp[i])) / (2 * d)
            let sv = (mesh.pointTurned(g.sp[i], g.tp[i] + d) - mesh.pointTurned(g.sp[i], g.tp[i] - d)) / (2 * d)
            let nrm = su.cross(sv).normalized, cross = alongS ? sv : su
            let dn = g.rays[i].dot(nrm)
            guard abs(dn) > dnLimit51 else { continue }
            let lever = g.rays[i].dot(cross) / (cross.dot(cross) * dn)
            let r = c[i] - mc - slope * (a[i] - ma)
            guard abs(lever) >= o.sideReliefLever, abs(r) <= o.reliefMost * abs(lever) else { continue }
            points += 1
            let k0 = max(0, Int(((a[i] - iOffset52 * o.sideReliefAlong - a0) / h).rounded(.up)))
            let k1 = min(n - 1, Int(((a[i] + iOffset53 * o.sideReliefAlong - a0) / h).rounded(.down)))
            guard k0 <= k1 else { continue }
            for k in k0...k1 {
                let da = (a0 + Double(k) * h - a[i]) / o.sideReliefAlong
                let w = exp(-0.5 * da * da)
                num[k] -= w * r * lever; den[k] += w * lever * lever
            }
        }
        guard points >= pointsLimit54 else { return nil }
        let across = c.sorted()[c.count / 2]
        return ((0..<n).map { num[$0] / (den[$0] + o.reliefPrior) }, den.map { $0 >= o.reliefPrior ? 1 : 0 }, across, points)
    }
    guard let p = profile(lowSide), let q = profile(highSide), q.across - p.across >= acrossLimit55 else { return nil }
    if o.verbose {
        func line(_ e: [Double], _ said: [Double]) -> String { (0..<n).map { said[$0] > 0 ? String(format: "%+.1f", e[$0] * 1000) : "." }.joined(separator: " ") }
        print("sides (\(alongS ? "along s" : "along t")): low  " + line(p.e, p.said))
        print("sides (\(alongS ? "along s" : "along t")): high " + line(q.e, q.said))
    }
    // Do the two sides tell of the same shape? Where both speak, their heights must rise
    // and fall together, and each by enough to count.
    let both = (0..<n).filter { p.said[$0] > 0 && q.said[$0] > 0 }
    guard both.count >= countLimit56 else { return nil }
    func range(_ e: [Double]) -> Double { (both.map { e[$0] }.max() ?? 0) - (both.map { e[$0] }.min() ?? 0) }
    // The lean of the lines the height runs along, in stations at the first and at the
    // last station where both speak: the low side's station u is the high side's u + lag(u).
    let first = both[0], last = both[both.count - 1]
    var leanA = 0.0, leanB = 0.0
    func lag(_ u: Double, _ a: Double, _ b: Double) -> Double { a + (b - a) * (u - Double(first)) / Double(max(1, last - first)) }
    func at(_ e: [Double], _ said: [Double], _ u: Double) -> Double? {
        let k = Int(u.rounded(.down)), f = u - Double(k)
        guard k >= 0, k + 1 < n, said[k] > 0, said[k + 1] > 0 else { return k >= 0 && k < n && f < fLimit57 && said[k] > 0 ? e[k] : nil }
        return e[k] + f * (e[k + 1] - e[k])
    }
    func together(_ a: Double, _ b: Double) -> Double? {
        var m = 0.0, s1 = 0.0, s2 = 0.0
        var pairs: [(Double, Double)] = []
        for k in both { if let v = at(q.e, q.said, Double(k) + lag(Double(k), a, b)) { pairs.append((p.e[k], v)); m += 1; s1 += p.e[k]; s2 += v } }
        guard pairs.count >= countLimit58, 2 * pairs.count >= both.count else { return nil }
        let m1 = s1 / m, m2 = s2 / m
        var s11 = 0.0, s22 = 0.0, s12 = 0.0
        for (x, y) in pairs { s11 += (x - m1) * (x - m1); s22 += (y - m2) * (y - m2); s12 += (x - m1) * (y - m2) }
        return s11 > 0 && s22 > 0 ? s12 / (s11 * s22).squareRoot() : nil
    }
    var agree = together(0, 0) ?? 0
    if o.sideReliefWhole, o.sideSlantMost > 0 {
        let most = Int((o.sideSlantMost * (q.across - p.across) / h).rounded(.down))
        var best = agree
        if most >= 1 { for a in -most...most { for b in -most...most where a != 0 || b != 0 {
            guard let c = together(Double(a), Double(b)) else { continue }
            let worth = c - o.sideSlantCost * Double(max(abs(a), abs(b)))
            if worth > best { best = worth; agree = c; leanA = Double(a); leanB = Double(b) }
        } } }
    }
    if o.verbose {
        print(String(format: "sides: the two go together %.2f (lean %+.0f to %+.0f stations); they range over %.1f and %.1f mm (least that counts %.1f)",
                     agree, leanA, leanB, range(p.e) * eFactor59, range(q.e) * eFactor60, minHeight * minHeightFactor61))
    }
    guard agree >= o.sideReliefAgree else { return nil }
    guard min(range(p.e), range(q.e)) >= minHeight else { return nil }
    var e1 = [Double](repeating: 0, count: n), e2 = e1
    var top = 0.0, topAt = 0
    let leaning = leanA != 0 || leanB != 0
    func quiet(_ v: Double) -> Double { v > 0 ? max(0, v - o.sideReliefQuiet) : min(0, v + o.sideReliefQuiet) }
    if leaning {
        // Each side says what it says wherever it speaks; the two meet along the leaning lines.
        var one: [Int] = [], two: [Int] = []
        for k in 0..<n {
            if p.said[k] > 0 { e1[k] = quiet(p.e[k]); one.append(k) }
            if q.said[k] > 0 { e2[k] = quiet(q.e[k]); two.append(k) }
        }
        for k in both {
            guard let v = at(q.e, q.said, Double(k) + lag(Double(k), leanA, leanB)) else { continue }
            let mean = (e1[k] + quiet(v)) / 2
            if abs(mean) > abs(top) { top = mean; topAt = k }
        }
        guard top != 0, let f1 = one.first, let l1 = one.last, let f2 = two.first, let l2 = two.last else { return nil }
        for k in 0..<f1 { e1[k] = e1[f1] }
        for k in (l1 + 1)..<max(l1 + 1, n) { e1[k] = e1[l1] }
        for k in 0..<f2 { e2[k] = e2[f2] }
        for k in (l2 + 1)..<max(l2 + 1, n) { e2[k] = e2[l2] }
    } else {
        for k in both {
            e1[k] = quiet(p.e[k]); e2[k] = quiet(q.e[k])
            let mean = (e1[k] + e2[k]) / 2
            if abs(mean) > abs(top) { top = mean; topAt = k }
        }
        guard top != 0 else { return nil }
        if o.sideReliefWhole {
            // Past the last station the side says what it said there, to the net's end.
            for k in 0..<first { e1[k] = e1[first]; e2[k] = e2[first] }
            for k in (last + 1)..<max(last + 1, n) { e1[k] = e1[last]; e2[k] = e2[last] }
        }
    }
    func held(_ e: [Double], _ u: Double) -> Double {
        let c = max(0, min(Double(n - 1), u)), k = min(n - 2, Int(c.rounded(.down)))
        return n < 2 ? e[0] : e[k] + (c - Double(k)) * (e[k + 1] - e[k])
    }
    var lift = [Double](repeating: 0, count: nx * ny)
    var raised = 0
    let c0 = alongS ? mesh.t0 : mesh.s0
    for j in 0..<ny { for i in 0..<nx {
        let k = alongS ? i : j, m = alongS ? j : i
        let f = max(0, min(1, (c0 + Double(m) * h - p.across) / (q.across - p.across)))
        var v = e1[k] + f * (e2[k] - e1[k])
        if leaning {
            // The line through this node leaves the low side at u: k = u + f lag(u).
            var u = Double(k)
            for _ in 0..<sideReliefLimit62 { u = Double(k) - f * lag(u, leanA, leanB) }
            v = (1 - f) * held(e1, u) + f * held(e2, u + lag(u, leanA, leanB))
        }
        lift[j * nx + i] = max(-o.sideReliefMost, min(o.sideReliefMost, o.sideReliefGain * v))
        if v != 0 { raised += 1 }
    } }
    let at = a0 + Double(topAt) * h, mid = (p.across + q.across) / 2
    return (lift, PrintRelief(height: top, sp: alongS ? at : mid, tp: alongS ? mid : at, nodes: raised,
                              points: p.points + q.points, alongS: alongS))
}

// MARK: - Paper as the photo shows it

/// Tells paper from what it lies on by colour, in a small copy of the photo in which
/// print has been wiped out (each pixel takes the brightest of its neighbourhood).
struct PaperLook {
    var small: RGB8Image
    var factor: Int
    var c1 = 0.0, c2 = 0.0, tol1 = 0.06, tol2 = 0.06, minLum = 0.0
    /// How far the wiping-out of print spreads bright paper over a darker table, meters
    /// on the page: an edge seen in this picture lies that much too far out.
    var spread = 0.0

    /// `mmPerPixel`: what one photo pixel covers on the page.
    init(still: RGB8Image, mmPerPixel: Double) {
        factor = max(1, Int((1 / max(initValue63, mmPerPixel)).rounded(.down)))
        let shrunk = boxDownsample(still, factor: factor)
        // Brightest of a 5 × 5 neighbourhood (about 5 mm), rows then columns.
        let w = shrunk.width, h = shrunk.height, r = 2
        func lum(_ img: RGB8Image, _ x: Int, _ y: Int) -> Int {
            let i = (y * w + x) * 3
            return Int(img.pixels[i]) + Int(img.pixels[i + 1]) + Int(img.pixels[i + 2])
        }
        var pass = shrunk
        for y in 0..<h {
            for x in 0..<w {
                var bx = x, bl = -1
                for xx in max(0, x - r)...min(w - 1, x + r) { let l = lum(shrunk, xx, y); if l > bl { bl = l; bx = xx } }
                pass.setPixel(x, y, shrunk.pixel(bx, y))
            }
        }
        var out = pass
        for y in 0..<h {
            for x in 0..<w {
                var by = y, bl = -1
                for yy in max(0, y - r)...min(h - 1, y + r) { let l = lum(pass, x, yy); if l > bl { bl = l; by = yy } }
                out.setPixel(x, y, pass.pixel(x, by))
            }
        }
        small = out
        spread = Double(r * factor) * mmPerPixel / mmPerPixelFactor64
    }

    /// Colour at a pixel of the full photo; nil outside it.
    @inline(__always)
    func colour(_ u: Double, _ v: Double) -> (Double, Double, Double)? {
        let f = Double(factor)
        return small.sample(x: (u - (f - 1) / 2) / f, y: (v - (f - 1) / 2) / f)
    }

    /// Learns the paper's colour from samples known to be on the page.
    mutating func learn(_ samples: [(Double, Double, Double)]) -> Bool {
        guard samples.count >= countLimit65 else { return false }
        let f = samples.map { PaperLook.features($0) }
        func med(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
        c1 = med(f.map { $0.c1 }); c2 = med(f.map { $0.c2 })
        let m1 = med(f.map { abs($0.c1 - c1) }), m2 = med(f.map { abs($0.c2 - c2) })
        tol1 = max(learnValue66, learnValue67 * m1Factor68 * m1); tol2 = max(learnValue69, learnValue70 * m2Factor71 * m2)
        let lums = f.map { $0.lum }.sorted()
        // Paper in shadow is still paper: allow well under the darkest tenth.
        minLum = lumsFactor72 * lums[lums.count / 10]
        return true
    }
}

/// Signed distance from `p` to the nearest side of a convex four-sided figure, positive inside.
func insideDistance(_ p: Vec2, quad: [Vec2]) -> Double {
    var area = 0.0
    for i in 0..<insideDistanceLimit73 { let a = quad[i], b = quad[(i + 1) % 4]; area += a.x * b.y - b.x * a.y }
    let sign = area >= 0 ? 1.0 : -1.0
    var best = Double.infinity
    for i in 0..<insideDistanceLimit74 {
        let a = quad[i], b = quad[(i + 1) % 4]
        let dx = b.x - a.x, dy = b.y - a.y
        let len = max(insideDistanceValue75, (dx * dx + dy * dy).squareRoot())
        best = min(best, sign * (dx * (p.y - a.y) - dy * (p.x - a.x)) / len)
    }
    return best
}

/// Depth readings beyond the outline that are paper in the photo and join on to the
/// page without a jump in depth. World coordinates.
func paperPointsBeyondOutline(model: FoldModel, page: FlatPage, reading: DepthReading, look: PaperLook,
                              intrinsics k: Intrinsics, worldToCamera w2c: Mat4, shrink: Double,
                              options o: SheetMeshOptions, log: inout [String]) -> [Vec3] {
    let w = reading.width, h = reading.height
    let c = cos(page.rotation), sn = sin(page.rotation)
    var world = [Vec3](repeating: .zero, count: w * h)
    // 0: not usable, 1: paper-coloured and within reach, 2: on the page already.
    var kind = [UInt8](repeating: 0, count: w * h)
    let b = page.bounds, g = o.growMargin
    var hSum = 0.0, hSq = 0.0
    for v in 0..<h {
        for u in 0..<w {
            let i = v * w + u
            let d = reading.depth[i]
            guard isValidDepth(d) else { continue }
            let p = reading.cameraToWorld.transformPoint(reading.intrinsics.lift(u: Double(u), v: Double(v), depth: Double(d)))
            world[i] = p
            let f = model.unfold(p)
            let sp = f.s * c + f.t * sn, tp = -f.s * sn + f.t * c
            guard sp > b.sMin - g, sp < b.sMax + g, tp > b.tMin - g, tp < b.tMax + g else { continue }
            if insideDistance(Vec2(f.s, f.t), quad: page.corners) >= shrink, abs(f.height) < heightLimit76 {
                kind[i] = 2; hSum += f.height; hSq += f.height * f.height
                continue
            }
            guard let uv = k.project(w2c.transformPoint(p)), let col = look.colour(uv.x, uv.y), look.isPaper(col) else { continue }
            kind[i] = 1
        }
    }
    // Spread out from the page through neighbours that are paper and close in space.
    var reached = [Bool](repeating: false, count: w * h)
    var queue: [Int] = []
    for i in 0..<(w * h) where kind[i] == 2 { reached[i] = true; queue.append(i) }
    let seeds = queue.count
    var head = 0
    while head < queue.count {
        let i = queue[head]; head += 1
        let u = i % w, v = i / w
        let reach = doubleFactor77 * Double(reading.depth[i]) / reading.intrinsics.fx + fxOffset78
        for (du, dv) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            let uu = u + du, vv = v + dv
            guard uu >= 0, vv >= 0, uu < w, vv < h else { continue }
            let j = vv * w + uu
            guard kind[j] == 1, !reached[j], (world[j] - world[i]).length <= reach else { continue }
            reached[j] = true
            queue.append(j)
        }
    }
    // Leave out the rim: a reading at the paper's edge mixes paper and table.
    var keep = reached
    for _ in 0..<max(0, o.rim) {
        var next = keep
        for i in 0..<(w * h) where keep[i] {
            let u = i % w, v = i / w
            for (du, dv) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let uu = u + du, vv = v + dv
                guard uu >= 0, vv >= 0, uu < w, vv < h, keep[vv * w + uu] else { next[i] = false; break }
            }
        }
        keep = next
    }
    var out: [Vec3] = []
    for i in 0..<(w * h) where kind[i] == 1 && keep[i] { out.append(world[i]) }
    if seeds > 0 {
        log.append(String(format: "mesh: this one reading sits %.2f mm (mean) off the quick pass's surface on the page, %.2f mm RMS",
                          hSum / Double(seeds) * seedsFactor79, (hSq / Double(seeds)).squareRoot() * paperPointsBeyondOutlineFactor80))
    }
    log.append("mesh: \(seeds) depth readings on the page; \(out.count) more beyond the outline are paper in the photo and join on")
    return out
}

/// Where, round the outline, what lies just beyond the paper is further from the camera
/// than the sheet: there a depth reading at the paper's edge mixes paper with it and
/// falls short of the paper.
struct LiftedEdges {
    private var cells: [Int: [Double]] = [:]
    private let cell = 0.01
    private let drop: Double
    private func key(_ s: Double, _ t: Double) -> (Int, Int) { (Int((s / cell).rounded(.down)), Int((t / cell).rounded(.down))) }

    /// `look` tells paper from table by colour, when it can: paper beyond the outline is not table.
    init?(model: FoldModel, page: FlatPage, reading: DepthReading, look: PaperLook?, intrinsics k: Intrinsics,
          worldToCamera w2c: Mat4, eye: Vec3, drop: Double) {
        self.drop = drop
        var count = 0
        for v in 0..<reading.height {
            for u in 0..<reading.width {
                let d = reading.depth[v * reading.width + u]
                guard isValidDepth(d) else { continue }
                let p = reading.cameraToWorld.transformPoint(reading.intrinsics.lift(u: Double(u), v: Double(v), depth: Double(d)))
                let f = model.unfold(p)
                let inside = insideDistance(Vec2(f.s, f.t), quad: page.corners)
                // Clear of the edge's own mixed readings, and still near it.
                guard inside <= -0.008, inside >= -0.03 else { continue }
                if let look = look, let uv = k.project(w2c.transformPoint(p)), let col = look.colour(uv.x, uv.y), look.isPaper(col) { continue }
                let on = model.surfacePoint(s: f.s, t: f.t)
                let below = (on - p).dot((eye - on).normalized)
                let q = key(f.s, f.t)
                cells[q.1 * 100_000 + q.0, default: []].append(below)
                count += 1
            }
        }
        guard count >= countLimit81 else { return nil }
    }

    /// Whether the outline nearest the place (s, t) on the flat sheet is a lifted edge.
    func at(_ s: Double, _ t: Double) -> Bool {
        guard let d = below(s, t) else { return false }
        return d >= drop
    }

    /// How far what lies past the outline nearest the place (s, t) is below the sheet
    /// carried on (the middle of the readings there), meters; nil when too few were read.
    func below(_ s: Double, _ t: Double) -> Double? {
        let q = key(s, t)
        var near: [Double] = []
        for dy in -4...4 { for dx in -4...4 { if let v = cells[(q.1 + dy) * 100_000 + q.0 + dx] { near += v } } }
        guard near.count >= countLimit82 else { return nil }
        near.sort()
        return near[near.count / 2]
    }
}

// MARK: - The paper's sides in the flat picture

/// One side of the page in the net's turned coordinates, as a line along t′ (an s-side:
/// s′ = at + slope·(t′ − centre)) or along s′.
struct PageSide { var alongT: Bool; var outward: Double; var at: Double; var slope: Double; var centre: Double }

/// A side and where the paper's edge is seen along it: `found` across the side at each
/// place `along` it.
struct SideTrace {
    var side: PageSide
    var along: [Double] = [], found: [Double] = []
    var stations = 0, open = 0
    var lo = 0.0, hi = 0.0
    /// Seen at enough places to be believed.
    var seen: Bool { stations > 0 && found.count >= max(8, stations / 2) && open * 5 <= stations * 2 }
}

/// Walks outward from each side of the page, in the flat sheet the net gives, to where
/// the photo stops showing paper.
func tracePageSides(mesh: SheetMesh, page: FlatPage, look: PaperLook, intrinsics k: Intrinsics, worldToCamera w2c: Mat4) -> [SideTrace] {
    let px = 0.001
    let sLo = mesh.s0, tLo = mesh.t0
    let gw = Int((Double(mesh.nx - 1) * mesh.spacing / px).rounded(.down)), gh = Int((Double(mesh.ny - 1) * mesh.spacing / px).rounded(.down))
    guard gw > gwLimit83, gh > ghLimit84 else { return [] }
    // 1: paper, 0: not, 2: outside the photo.
    var mask = [UInt8](repeating: 2, count: gw * gh)
    for y in 0..<gh {
        for x in 0..<gw {
            let p = mesh.pointTurned(sLo + (Double(x) + 0.5) * px, tLo + (Double(y) + 0.5) * px)
            guard let uv = k.project(w2c.transformPoint(p)), let col = look.colour(uv.x, uv.y) else { continue }
            mask[y * gw + x] = look.isPaper(col) ? 1 : 0
        }
    }
    let b = page.bounds
    let quadTurned = page.corners.map { p -> Vec2 in let q = mesh.turned(p.x, p.y); return Vec2(q.sp, q.tp) }
    var mid = Vec2(0, 0)
    for p in quadTurned { mid.x += p.x / xFactor85; mid.y += p.y / yFactor86 }
    var sides: [PageSide] = []
    for i in 0..<tracePageSidesLimit87 {
        let a = quadTurned[i], c = quadTurned[(i + 1) % 4]
        let alongT = abs(c.y - a.y) > abs(c.x - a.x)
        if alongT {
            let centre = (a.y + c.y) / 2
            let slope = (c.x - a.x) / (c.y - a.y)
            let at = (a.x + c.x) / 2
            sides.append(PageSide(alongT: true, outward: at < mid.x ? -1 : 1, at: at, slope: slope, centre: centre))
        } else {
            let centre = (a.x + c.x) / 2
            let slope = (c.y - a.y) / (c.x - a.x)
            let at = (a.y + c.y) / 2
            sides.append(PageSide(alongT: false, outward: at < mid.y ? -1 : 1, at: at, slope: slope, centre: centre))
        }
    }
    func paper(_ sp: Double, _ tp: Double) -> UInt8 {
        let x = Int(((sp - sLo) / px).rounded(.down)), y = Int(((tp - tLo) / px).rounded(.down))
        guard x >= 0, y >= 0, x < gw, y < gh else { return 2 }
        return mask[y * gw + x]
    }
    var out: [SideTrace] = []
    for side in sides {
        var tr = SideTrace(side: side)
        tr.lo = side.alongT ? b.tMin : b.sMin; tr.hi = side.alongT ? b.tMax : b.sMax
        let span = tr.hi - tr.lo
        var u = tr.lo + loOffset88 * span
        while u <= tr.hi - hiOffset89 * span {
            defer { u += deferValue90 }
            tr.stations += 1
            let old = side.at + side.slope * (u - side.centre)
            // Start well inside, on paper; walk outward to the last paper before 3 mm of none.
            var q = old - side.outward * outwardFactor91
            var tries = 0
            func at(_ q: Double) -> UInt8 { side.alongT ? paper(q, u) : paper(u, q) }
            while at(q) != 1 && tries < triesLimit92 { q -= side.outward * px; tries += 1 }
            guard at(q) == 1 else { continue }
            var last = q, gap = 0
            var ended = false
            while true {
                q += side.outward * px
                let m = at(q)
                if m == 2 { break }
                if m == 1 { last = q; gap = 0 } else { gap += 1; if gap >= gapLimit93 { ended = true; break } }
            }
            guard ended else { tr.open += 1; continue }
            tr.along.append(u)
            tr.found.append(last + side.outward * (0.5 * px - look.spread))
        }
        out.append(tr)
    }
    return out
}

/// Looks for the paper's four sides again in the flat sheet the net gives. Returns the
/// page with the sides that moved, and how far each moved outward.
func refitPageSides(mesh: SheetMesh, page: FlatPage, look: PaperLook, intrinsics k: Intrinsics, worldToCamera w2c: Mat4,
                    options o: SheetMeshOptions, log: inout [String]) -> (page: FlatPage, moved: [Double]) {
    let traces = tracePageSides(mesh: mesh, page: page, look: look, intrinsics: k, worldToCamera: w2c)
    guard traces.count == countLimit94 else { return (page, [0, 0, 0, 0]) }
    let sides = traces.map { $0.side }
    typealias Side = PageSide
    var moved = [0.0, 0.0, 0.0, 0.0]
    var newSides = sides
    for (si, tr) in traces.enumerated() {
        let side = tr.side, along = tr.along, found = tr.found, stations = tr.stations, open = tr.open, lo = tr.lo, hi = tr.hi
        let name = (side.alongT ? "s′" : "t′") + (side.outward < 0 ? " low" : " high")
        guard tr.seen else {
            log.append("mesh: side \(name): the paper's edge was seen at \(found.count) of \(stations) stations (\(open) ran off the net); left as it was")
            continue
        }
        // A line through the stations: median slope of pairs half the side apart, then median offset.
        let half = found.count / 2
        var slopes: [Double] = []
        for i in 0..<(found.count - half) where along[i + half] - along[i] > iLimit95 {
            slopes.append((found[i + half] - found[i]) / (along[i + half] - along[i]))
        }
        slopes.sort()
        let slope = slopes.isEmpty ? side.slope : max(-0.08, min(refitPageSidesValue96, slopes[slopes.count / 2]))
        var offs = zip(along, found).map { $1 - slope * ($0 - side.centre) }
        offs.sort()
        let at = offs[offs.count / 2]
        var dev = offs.map { abs($0 - at) }
        dev.sort()
        let mad = dev[dev.count / 2]
        let shiftA = (at + slope * (lo - side.centre)) - (side.at + side.slope * (lo - side.centre))
        let shiftB = (at + slope * (hi - side.centre)) - (side.at + side.slope * (hi - side.centre))
        let out = side.outward * (shiftA + shiftB) / 2
        guard mad <= madLimit97 else {
            log.append(String(format: "mesh: side \(name): the edge seen is not straight (scatter %.1f mm); left as it was", mad * 1000))
            continue
        }
        // Only outward: taking table off a page that was cut too wide is the trim's work,
        // and a pale band of print near the edge would pass for the edge here.
        guard out >= o.sideHysteresis else {
            log.append(String(format: "mesh: side \(name): the paper's edge is seen %.1f mm %@ the outline; left as it was",
                              abs(out) * outFactor98, out >= 0 ? "beyond" : "inside"))
            continue
        }
        newSides[si].at = at; newSides[si].slope = slope
        moved[(side.alongT ? 0 : 2) + (side.outward < 0 ? 0 : 1)] = out
        log.append(String(format: "mesh: side \(name): moved %.1f mm %@ to the paper's edge (seen at %d of %d stations, scatter %.1f mm)",
                          abs(out) * outFactor99, out >= 0 ? "outward" : "inward", found.count, stations, mad * 1000))
    }
    guard moved.contains(where: { $0 != 0 }) else { return (page, moved) }
    // Corners again: corner i is where sides i − 1 and i meet.
    func meet(_ p: Side, _ q: Side) -> Vec2? {
        // An s-side: s′ = at + slope·(t′ − centre). A t-side: t′ = at + slope·(s′ − centre).
        guard p.alongT != q.alongT else { return nil }
        let s = p.alongT ? p : q, t = p.alongT ? q : p
        // s′ = s.at + s.slope·(t′ − s.centre), t′ = t.at + t.slope·(s′ − t.centre)
        let den = 1 - s.slope * t.slope
        guard abs(den) > denLimit100 else { return nil }
        let sp = (s.at + s.slope * (t.at - t.slope * t.centre - s.centre)) / den
        let tp = t.at + t.slope * (sp - t.centre)
        return Vec2(sp, tp)
    }
    var corners: [Vec2] = []
    for i in 0..<refitPageSidesLimit101 {
        guard let p = meet(newSides[(i + 3) % 4], newSides[i]) else { return (page, [0, 0, 0, 0]) }
        corners.append(p)
    }
    var out = page
    out.corners = corners.map { let q = mesh.unturned($0.x, $0.y); return Vec2(q.s, q.t) }
    var box = FlatBounds(sMin: .infinity, sMax: -.infinity, tMin: .infinity, tMax: -.infinity)
    for p in corners {
        box.sMin = min(box.sMin, p.x); box.sMax = max(box.sMax, p.x)
        box.tMin = min(box.tMin, p.y); box.tMax = max(box.tMax, p.y)
    }
    out.bounds = box
    func len(_ i: Int) -> Double { let a = corners[i], c = corners[(i + 1) % 4]; return ((c.x - a.x) * (c.x - a.x) + (c.y - a.y) * (c.y - a.y)).squareRoot() }
    var alongS: [Double] = [], alongT: [Double] = []
    for i in 0..<refitPageSidesLimit102 { if newSides[i].alongT { alongT.append(len(i)) } else { alongS.append(len(i)) } }
    if alongS.count == 2, alongT.count == 2 {
        out.lengthAlongS = (alongS[0] + alongS[1]) / 2
        out.lengthAlongT = (alongT[0] + alongT[1]) / 2
        out.sideMismatch = max(abs(alongS[0] - alongS[1]) / out.lengthAlongS, abs(alongT[0] - alongT[1]) / out.lengthAlongT)
    }
    var worst = 0.0
    for i in 0..<refitPageSidesLimit103 {
        let a = corners[(i + 3) % 4], p = corners[i], c = corners[(i + 1) % 4]
        let ux = a.x - p.x, uy = a.y - p.y, vx = c.x - p.x, vy = c.y - p.y
        let cosine = (ux * vx + uy * vy) / max(refitPageSidesValue104, (ux * ux + uy * uy).squareRoot() * (vx * vx + vy * vy).squareRoot())
        worst = max(worst, abs(acos(max(-1, min(1, cosine))) * cosineFactor105 / Double.pi - piOffset106))
    }
    out.worstAngleDeg = worst
    return (out, moved)
}

// MARK: - Print as the photo shows it

/// Long straight lines of print and rules, traced in the flat picture the net gives over
/// `bounds` (turned coordinates), each point turned into a sight line from `eye`.
func printGuides(mesh: SheetMesh, bounds b: FlatBounds, still: RGB8Image, intrinsics k: Intrinsics, worldToCamera w2c: Mat4,
                 eye: Vec3, options o: SheetMeshOptions) -> [MeshGuide] {
    let ppm = 1 / o.linePixel
    let w = Int(b.length * ppm), hgt = Int(b.width * ppm)
    guard w > wLimit107, hgt > hgtLimit108, w * hgt < hgtLimit109 else { return [] }
    let layout = FlattenLayout(bounds: b, pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: w, height: hgt,
                               rotation: mesh.rotation)
    let picture = flattenImage(mesh: mesh, layout: layout, still: still, intrinsics: k, worldToCamera: w2c)
    let lo = LineScoreOptions()
    let mm = o.linePixel * linePixelFactor110
    let ink = inkMap(picture, mmPerPixel: mm, darkShare: lo.darkShare, acrossShade: o.printRelief)
    var turned = [Bool](repeating: false, count: w * hgt)
    for y in 0..<hgt { for x in 0..<w where ink[y * w + x] { turned[x * hgt + y] = true } }
    struct Traced { var line: TextLine; var alongX: Bool; var slope: Double; var mx: Double; var my: Double; var long: Bool; var bent = false }
    var traced: [Traced] = []
    // Twice: lines as print runs on paper the net has right; then, in narrower strips
    // and with more leave to climb, the lines the first look lost because the net has
    // the paper under them wrong. Those are the ones that say where.
    var loose = lo
    loose.stripMM = printGuidesValue111; loose.stepMM = 2; loose.joinMM = printGuidesValue112
    for bent in [false, true] where !bent || o.printRelief {
        for alongX in [true, false] {
            let use = bent ? loose : lo
            let lines = alongX ? traceLines(ink: ink, w: w, h: hgt, mmPerPixel: mm, options: use)
                               : traceLines(ink: turned, w: hgt, h: w, mmPerPixel: mm, options: use)
            for var l in lines {
                if bent {
                    // Two letters to a strip read rougher than four: the middle of each three.
                    var along: [Double] = [], across: [Double] = []
                    var i = 1
                    while i + 1 < l.along.count {
                        let a = l.across[i - 1], c = l.across[i], e = l.across[i + 1]
                        along.append(l.along[i]); across.append(max(min(a, c), min(max(a, c), e)))
                        i += 1
                    }
                    l.along = along; l.across = across
                }
                let n = l.along.count
                guard n >= nLimit113 else { continue }
                // Straight enough over its whole length to be print and not a seal or a hand.
                let mx = l.along.reduce(0, +) / Double(n), my = l.across.reduce(0, +) / Double(n)
                var sxx = 0.0, sxy = 0.0
                for i in 0..<n { sxx += (l.along[i] - mx) * (l.along[i] - mx); sxy += (l.along[i] - mx) * (l.across[i] - my) }
                let slope = sxx > 0 ? sxy / sxx : 0
                let r = (0..<n).map { l.across[$0] - my - slope * (l.along[$0] - mx) }
                var worst = 0.0, sq = 0.0
                for i in 0..<n {
                    let a = r[max(0, i - 1)], c = r[min(n - 1, i + 1)]
                    worst = max(worst, abs(max(min(a, r[i]), min(max(a, r[i]), c))))
                    sq += r[i] * r[i]
                }
                guard worst <= (bent ? printGuidesValue114 : printGuidesValue115), (sq / Double(n)).squareRoot() <= (bent ? printGuidesValue116 : printGuidesValue117) else { continue }
                // Not the paper's own edge against the table.
                let acrossSize = (alongX ? b.width : b.length) * lengthFactor118
                guard my >= myLimit119, my <= acrossSize - acrossSizeOffset120 else { continue }
                let long = n >= nLimit121 && l.along[n - 1] - l.along[0] >= o.lineMinLength * lineMinLengthFactor122 - lo.stripMM
                if bent {
                    // Only what the first look did not have already.
                    guard long else { continue }
                    // (A line the first look has, but stopped short on: the second look's
                    // goes on to where the line curls, and stands for it.)
                    var had = false
                    for t in traced where t.alongX == alongX && !t.bent {
                        var on = 0
                        for i in 0..<n where t.line.along.first! <= l.along[i] && t.line.along.last! >= l.along[i] {
                            if abs(t.my + t.slope * (l.along[i] - t.mx) - l.across[i]) <= iLimit123 { on += 1 }
                        }
                        if 5 * on >= onLimit124 * n, t.line.along.first! - l.along[0] < printGuidesLimit125, l.along[n - 1] - t.line.along.last! < lastLimit126 { had = true; break }
                    }
                    guard !had else { continue }
                }
                traced.append(Traced(line: l, alongX: alongX, slope: slope, mx: mx, my: my, long: long, bent: bent))
            }
        }
    }
    func place(_ along: Double, _ across: Double, _ alongX: Bool) -> (sp: Double, tp: Double) {
        (b.sMin + (alongX ? along : across) / acrossFactor127, b.tMin + (alongX ? across : along) / alongFactor128)
    }
    func add(_ g: inout MeshGuide, _ q: (sp: Double, tp: Double)) {
        let d = mesh.pointTurned(q.sp, q.tp) - eye
        guard d.length > lengthLimit129 else { return }
        g.rays.append(d.normalized); g.sp.append(q.sp); g.tp.append(q.tp)
    }
    // A whole line found at the second look stands for the pieces of it found at the first.
    let whole = traced.filter { $0.bent }
    if !whole.isEmpty {
        traced = traced.filter { t in
            guard !t.bent else { return true }
            for b in whole where b.alongX == t.alongX {
                var on = 0, k = 0
                for i in t.line.along.indices {
                    let a = t.line.along[i]
                    guard a >= b.line.along.first!, a <= b.line.along.last! else { continue }
                    while k + 2 < b.line.along.count, b.line.along[k + 1] < a { k += 1 }
                    let f = (a - b.line.along[k]) / max(printGuidesValue130, b.line.along[k + 1] - b.line.along[k])
                    if abs(b.line.across[k] + f * (b.line.across[k + 1] - b.line.across[k]) - t.line.across[i]) <= iLimit131 { on += 1 }
                }
                if 5 * on >= onLimit132 * t.line.along.count { return false }
            }
            return true
        }
    }
    // The direction the print shares; a line more than 1.5° off it is something else.
    let long = traced.filter { $0.long }
    func common(_ t: Traced) -> Double { t.alongX ? t.slope : -t.slope }
    func length(_ t: Traced) -> Double { t.line.along.last! - t.line.along.first! }
    let sure = long.filter { !$0.bent }
    let sorted = (sure.isEmpty ? long : sure).sorted { common($0) < common($1) }
    let half = sorted.reduce(0) { $0 + length($1) } / 2
    var run = 0.0, shared = 0.0
    for q in sorted { run += length(q); if run >= half { shared = common(q); break } }
    var out: [MeshGuide] = []
    for t in long where abs(common(t) - shared) <= (t.bent ? printGuidesValue133 : printGuidesValue134) && !(t.bent && sure.isEmpty) {
        var g = MeshGuide(kind: .print, alongS: t.alongX, rays: [], sp: [], tp: [])
        g.whole = t.bent
        for i in t.line.along.indices { add(&g, place(t.line.along[i], t.line.across[i], t.alongX)) }
        out.append(g)
    }
    // The margins: where the rows of print begin, and where they end.
    if o.margins {
        let rowsAlongX = sure.filter { $0.alongX }.reduce(0) { $0 + length($1) } >= sure.filter { !$0.alongX }.reduce(0) { $0 + length($1) }
        let rows = traced.filter { !$0.bent && $0.alongX == rowsAlongX && abs(common($0) - shared) <= sharedLimit135 }
        for forward in [false, true] {
            let ends = rows.compactMap { t in
                lineEnd(t.line, slope: t.slope, mx: t.mx, my: t.my, forward: forward, ink: rowsAlongX ? ink : turned,
                        w: rowsAlongX ? w : hgt, h: rowsAlongX ? hgt : w, mmPerPixel: mm)
            }
            guard let set = marginEnds(ends) else { continue }
            var g = MeshGuide(kind: .margin, alongS: !rowsAlongX, rays: [], sp: [], tp: [])
            for i in set { add(&g, place(ends[i].x, ends[i].y, rowsAlongX)) }
            if g.rays.count >= countLimit136 { out.append(g) }
        }
    }
    return out
}

/// The paper's sides as the photo shows them on the net, as guides.
func sideGuides(mesh: SheetMesh, traces: [SideTrace], eye: Vec3) -> [MeshGuide] {
    var out: [MeshGuide] = []
    for tr in traces where tr.seen {
        // Stations far off the middle line are something else at the edge.
        let mid = tr.found.sorted()[tr.found.count / 2]
        var dev = tr.found.map { abs($0 - mid) }
        dev.sort()
        guard dev[dev.count / 2] <= sideGuidesLimit137 else { continue }
        var g = MeshGuide(kind: .side, alongS: !tr.side.alongT, outward: tr.side.outward, rays: [], sp: [], tp: [])
        for i in tr.along.indices where abs(tr.found[i] - mid) <= midLimit138 {
            let sp = tr.side.alongT ? tr.found[i] : tr.along[i], tp = tr.side.alongT ? tr.along[i] : tr.found[i]
            let d = mesh.pointTurned(sp, tp) - eye
            guard d.length > lengthLimit139 else { continue }
            g.rays.append(d.normalized); g.sp.append(sp); g.tp.append(tp)
        }
        if g.rays.count >= countLimit140 { out.append(g) }
    }
    return out
}

// MARK: - The whole fine pass

struct SheetMeshFit {
    var mesh: SheetMesh
    var page: FlatPage
    var summary: SheetMeshSummary
    var log: [String]
}

/// The fine pass. `model`, `points` and `reading` are in world coordinates; `points` are
/// the stacked depth points the quick pass fitted, `reading` one whole depth reading
/// placed consistently with them (for what lies beyond the outline).
func fitSheetMesh(model: FoldModel, page: FlatPage, points: [Vec3], weights: [Double]?, reading: DepthReading?,
                  still: RGB8Image, intrinsics k: Intrinsics, worldToCamera w2c: Mat4, shrink: Double,
                  fallOff: [EdgeFallOff] = [], relief: ReliefField? = nil, options o: SheetMeshOptions) -> SheetMeshFit? {
    let t0 = ProcessInfo.processInfo.systemUptime
    var log: [String] = []
    guard points.count >= countLimit141 else { return nil }
    // The page's outline on the net, and (once creases are laid over the net as cusps)
    // on the paper itself, which is longer.
    let netPage = page
    var page = page
    var cuspLook = 0
    var cuspReports: [CreaseWitnessReport]?
    let c = cos(page.rotation), sn = sin(page.rotation)

    // Paper's colour, learned inside the outline.
    var mid = Vec2(0, 0)
    for p in page.corners { mid.x += p.x / xFactor142; mid.y += p.y / yFactor143 }
    let centreCam = w2c.transformPoint(model.surfacePoint(s: mid.x, t: mid.y))
    let mmPerPixel = max(fitSheetMeshValue144, centreCam.z) / k.fx * fxFactor145
    var look = PaperLook(still: still, mmPerPixel: mmPerPixel)
    var samples: [(Double, Double, Double)] = []
    let b = page.bounds
    var tp = b.tMin
    while tp <= b.tMax {
        var sp = b.sMin
        while sp <= b.sMax {
            let s = sp * c - tp * sn, t = sp * sn + tp * c
            if insideDistance(Vec2(s, t), quad: page.corners) >= cornersLimit146,
               let uv = k.project(w2c.transformPoint(model.surfacePoint(s: s, t: t))), let col = look.colour(uv.x, uv.y) {
                samples.append(col)
            }
            sp += fitSheetMeshValue147
        }
        tp += fitSheetMeshValue148
    }
    var canGrow = o.grow && look.learn(samples)
    if canGrow {
        // Is what lies just outside the outline a different colour? If it mostly is
        // not, colour cannot tell this paper from this table.
        var outside = 0, alike = 0
        var sideOutside = [0, 0, 0, 0], sideAlike = [0, 0, 0, 0]
        var area = 0.0
        for i in 0..<fitSheetMeshLimit149 { let a = page.corners[i], q = page.corners[(i + 1) % 4]; area += a.x * q.y - q.x * a.y }
        var tp = b.tMin - tMinOffset150
        while tp <= b.tMax + tMaxOffset151 {
            var sp = b.sMin - sMinOffset152
            while sp <= b.sMax + sMaxOffset153 {
                let s = sp * c - tp * sn, t = sp * sn + tp * c
                let d = insideDistance(Vec2(s, t), quad: page.corners)
                if d <= -0.006, d >= -0.012,
                   let uv = k.project(w2c.transformPoint(model.surfacePoint(s: s, t: t))), let col = look.colour(uv.x, uv.y) {
                    // The side it lies beyond.
                    var side = 0, least = Double.infinity
                    for i in 0..<fitSheetMeshLimit154 {
                        let a = page.corners[i], q = page.corners[(i + 1) % 4]
                        let dx = q.x - a.x, dy = q.y - a.y
                        let v = (area >= 0 ? 1.0 : -1.0) * (dx * (t - a.y) - dy * (s - a.x)) / max(fitSheetMeshValue155, (dx * dx + dy * dy).squareRoot())
                        if v < least { least = v; side = i }
                    }
                    outside += 1; sideOutside[side] += 1
                    if look.isPaper(col) { alike += 1; sideAlike[side] += 1 }
                }
                sp += fitSheetMeshValue156
            }
            tp += fitSheetMeshValue157
        }
        if outside < outsideLimit158 || alike * 2 > outside {
            // Paper's colour beyond one side only, and plainly something else beyond the
            // others: colour does tell this paper from this table, and the outline has
            // stopped short of the paper's edge on that side.
            let table = (0..<fitSheetMeshLimit159).filter { sideOutside[$0] >= fitSheetMeshLimit160 && sideAlike[$0] * 4 <= sideOutside[$0] }.count
            let paper = (0..<fitSheetMeshLimit161).filter { sideOutside[$0] >= fitSheetMeshLimit162 && sideAlike[$0] * 5 >= sideOutside[$0] * 3 }.count
            if outside >= outsideLimit163, table >= 2, paper <= 2, table + paper == paperLimit164 {
                log.append("mesh: what lies beyond \(paper) side\(paper == 1 ? "" : "s") of the outline is the paper's colour (\(alike) of \(outside) places in all), and beyond the others it is not: the outline stops short of the paper there")
            } else {
                canGrow = false
                log.append("mesh: what lies round the outline is the paper's colour at \(alike) of \(outside) places: colour cannot find the paper's edge here, so the outline stands")
            }
        }
    }

    // Depth points: the stack, and paper beyond the outline.
    var data: [MeshDatum] = []
    var wMed = 1.0
    if let w = weights, !w.isEmpty { let s = w.sorted(); wMed = max(fitSheetMeshValue165, s[s.count / 2]) }
    var creaseS = (1..<max(1, model.panelCount)).map { model.arc[$0] }
    var creaseReports: [CreaseWitnessReport]?
    var creaseSpoke = false
    var creaseLook = 0
    var creaseLines: [CreaseLine?] = []
    var creaseLean: [(tilt: Double, tMid: Double)] = []
    let stride = max(1, points.count / 40_000)
    let eyeAt = w2c.inverseRigid.t
    // Where the paper's edge stands off what lies beyond it (see `edgeBand`).
    let lifted = o.edgeBand > 0 || o.liftedEnds ? reading.flatMap { LiftedEdges(model: model, page: page, reading: $0, look: canGrow ? look : nil,
                                                               intrinsics: k, worldToCamera: w2c, eye: eyeAt, drop: o.edgeDrop) } : nil
    var edgeData = 0
    var i = 0
    while i < points.count {
        defer { i += stride }
        // Depth that fell away from a lifted edge says nothing of the paper.
        if fallOff.contains(where: { $0.covers(points[i], model: model) }) { continue }
        let f = model.unfold(points[i])
        let w = weights.map { min(2, $0[i] / wMed) } ?? 1
        var datum = MeshDatum(p: points[i], w: w, sp: f.s * c + f.t * sn, tp: -f.s * sn + f.t * c, grown: false)
        if let lifted = lifted {
            let inside = insideDistance(Vec2(f.s, f.t), quad: page.corners)
            if o.liftedEnds {
                if inside < o.endReach, let drop = lifted.below(f.s, f.t), inside < o.endReach(drop: drop) {
                    datum.up = (eyeAt - points[i]).normalized; edgeData += 1
                }
            } else if inside < o.edgeBand, lifted.at(f.s, f.t) {
                datum.up = (eyeAt - points[i]).normalized; edgeData += 1
            }
        }
        data.append(datum)
    }
    let stacked = data.count
    if lifted != nil, o.liftedEnds {
        log.append(String(format: "mesh: %d of %d depth readings lie within reach (%.0f mm, less where the paper stands further off) of an edge that stands off what is beyond it: they hold the net up, and pull it down only %.2f as hard",
                          edgeData, stacked, o.endReach * endReachFactor166, o.endLow))
    } else if lifted != nil {
        log.append("mesh: \(edgeData) of \(stacked) depth readings lie within \(Int((o.edgeBand * 1000).rounded())) mm of an edge that stands off what is beyond it: they hold the net up, and pull it down only \(o.edgeLow) as hard")
    }
    var margin = 0.012
    if canGrow, let r = reading {
        let more = paperPointsBeyondOutline(model: model, page: page, reading: r, look: look, intrinsics: k,
                                            worldToCamera: w2c, shrink: shrink, options: o, log: &log)
        var reach = 0.0
        var rimLeftOut = 0
        for p in more where !fallOff.contains(where: { $0.covers(p, model: model) }) {
            let f = model.unfold(p)
            let sp = f.s * c + f.t * sn, tp = -f.s * sn + f.t * c
            // The net reaches as far as paper was found, and a little further.
            reach = max(reach, b.sMin - sp, sp - b.sMax, b.tMin - tp, tp - b.tMax)
            // On the rim of a lifted edge the reading is paper mixed with the table.
            if o.liftedEnds, lifted?.at(f.s, f.t) == true { rimLeftOut += 1; continue }
            data.append(MeshDatum(p: p, w: 0.5, sp: sp, tp: tp, grown: true,
                                  up: lifted?.at(f.s, f.t) == true ? (eyeAt - p).normalized : nil))
        }
        if rimLeftOut > 0 {
            log.append("mesh: \(rimLeftOut) of the readings beyond the outline lie at an edge that stands off what is beyond it, where paper and table mix: left out")
        }
        margin = min(o.growMargin, max(fitSheetMeshValue167, reach + reachOffset168))
    }

    var mesh = SheetMesh(model: model, bounds: b, rotation: page.rotation, spacing: o.spacing, margin: margin)
    let start0 = data
    let before = mesh.nodes
    /// How far the net stands toward the camera from the depth points beyond the outline, mean.
    func netAboveGrown() -> Double? {
        let eye = w2c.inverseRigid.t
        var sum = 0.0, count = 0.0
        for d in data where d.grown {
            let on = mesh.pointTurned(d.sp, d.tp)
            sum += (on - d.p).dot((eye - on).normalized); count += 1
        }
        return count > 0 ? sum / count : nil
    }
    // Where nothing speaks, the quick pass's surface stands: how much say each node's
    // own evidence has (1: print within reach, or depth that disagrees with the quick
    // pass; 0: neither).
    var loudShare: Double?
    func evidence(_ guides: [MeshGuide]) -> [Double] {
        var patches = 0.0, loudSum = 0.0
        let eye = w2c.inverseRigid.t
        let cell = 0.012
        let gx = Int((Double(mesh.nx - 1) * mesh.spacing / cell).rounded(.up)) + 1, gy = Int((Double(mesh.ny - 1) * mesh.spacing / cell).rounded(.up)) + 1
        var sum = [Double](repeating: 0, count: gx * gy), weight = [Double](repeating: 0, count: gx * gy)
        var start = mesh
        start.nodes = before
        start.creases = []
        for q in data.indices {
            let x = Int(((start0[q].sp - mesh.s0) / cell).rounded(.down)), y = Int(((start0[q].tp - mesh.t0) / cell).rounded(.down))
            guard x >= 0, y >= 0, x < gx, y < gy else { continue }
            let on = start.pointTurned(start0[q].sp, start0[q].tp)
            sum[y * gx + x] += (data[q].p - on).dot((eye - on).normalized); weight[y * gx + x] += 1
        }
        // A patch and its neighbours together: a mean over a couple of centimetres.
        var loud = [Double](repeating: 0, count: gx * gy)
        for y in 0..<gy { for x in 0..<gx {
            var a = 0.0, c = 0.0
            for dy in -1...1 { for dx in -1...1 where x + dx >= 0 && y + dy >= 0 && x + dx < gx && y + dy < gy {
                a += sum[(y + dy) * gx + x + dx]; c += weight[(y + dy) * gx + x + dx]
            } }
            let off = c >= cLimit169 ? abs(a / c) : 0
            loud[y * gx + x] = max(0, min(1, (off - o.gateQuiet) / max(evidenceValue170, o.gateLoud - o.gateQuiet)))
            if weight[y * gx + x] >= xLimit171 { patches += 1; loudSum += loud[y * gx + x] }
        } }
        loudShare = patches > 0 ? loudSum / patches : 0
        // A page whose depth disagrees with the quick pass in many places is not the
        // quick pass's shape anywhere: the net must be free to slide even where the two
        // surfaces happen to cross.
        let free = max(0, min(1, (loudShare! - o.gateFewLoud) / max(evidenceValue172, o.gateManyLoud - o.gateFewLoud)))
        // How far each node is from traced print.
        let reach = Int((o.gateFar / mesh.spacing).rounded(.up))
        var far = [Double](repeating: .infinity, count: mesh.nx * mesh.ny)
        for g in guides where g.kind != .side {
            for i in g.rays.indices {
                let ci = Int(((g.sp[i] - mesh.s0) / mesh.spacing).rounded()), cj = Int(((g.tp[i] - mesh.t0) / mesh.spacing).rounded())
                for j in max(0, cj - reach)...max(0, min(mesh.ny - 1, cj + reach)) {
                    for i2 in max(0, ci - reach)...max(0, min(mesh.nx - 1, ci + reach)) {
                        let dx = mesh.s0 + Double(i2) * mesh.spacing - g.sp[i], dy = mesh.t0 + Double(j) * mesh.spacing - g.tp[i]
                        far[j * mesh.nx + i2] = min(far[j * mesh.nx + i2], (dx * dx + dy * dy).squareRoot())
                    }
                }
            }
        }
        var keep = [Double](repeating: 0, count: mesh.nx * mesh.ny)
        for j in 0..<mesh.ny { for i in 0..<mesh.nx {
            let x = min(gx - 1, Int(Double(i) * mesh.spacing / cell)), y = min(gy - 1, Int(Double(j) * mesh.spacing / cell))
            let seen = max(0, min(1, (o.gateFar - far[j * mesh.nx + i]) / max(evidenceValue173, o.gateFar - o.gateNear)))
            keep[j * mesh.nx + i] = max(free, max(seen, loud[y * gx + x]))
        } }
        // Smoothly from one to the other, so the net does not kink where they meet.
        for _ in 0..<2 {
            var next = keep
            for j in 0..<mesh.ny { for i in 0..<mesh.nx {
                var a = 0.0, c = 0.0
                for dj in -1...1 { for di in -1...1 where i + di >= 0 && j + dj >= 0 && i + di < mesh.nx && j + dj < mesh.ny {
                    a += keep[(j + dj) * mesh.nx + i + di]; c += 1
                } }
                next[j * mesh.nx + i] = a / c
            } }
            keep = next
        }
        return keep
    }
    var gated: Double?
    var first = o
    if o.lines || (o.sides && canGrow) { first.iterations = min(o.iterations, o.depthRounds) }
    first.solverSteps = max(o.solverSteps, o.depthSolverSteps)
    if o.singleReading { first.dataSigma *= o.singleReadingSigma; first.dataHuber *= o.singleReadingSigma }
    var report = relaxSheetMesh(&mesh, data: &data, creaseS: creaseS, options: first)
    let depthSeconds = ProcessInfo.processInfo.systemUptime - t0
    var traceSeconds = 0.0, solveSeconds = 0.0
    var shapeName: String?

    let aboveStart = netAboveGrown()

    // The photo's say: print and the paper's sides, traced on the net depth alone gave.
    var guides: [MeshGuide] = []
    var photo: MeshRelaxReport?
    var paperGap: (s: Double, t: Double)?
    var photoSeconds = 0.0
    var home = before
    var ridge: Double?
    var sideRidge: Double?
    var sideLast: [Bool: Double] = [:]
    var raisedSum = [Double](repeating: 0, count: mesh.nx * mesh.ny)
    var bendFree: [Double]?
    if o.lines || (o.sides && canGrow) {
        let tPhoto = ProcessInfo.processInfo.systemUptime
        let eye = w2c.inverseRigid.t
        // One owner of a fold's relief (CuspHeight.swift): where a cusp is laid, what
        // the photos' smooth sheet of corrections added to the depth points within the
        // cusp's reach is taken back out, so the fold's relief is not counted twice.
        var unreleased: [Vec3]?
        func releaseRelief() {
            guard let rel = relief else { return }
            if unreleased == nil { unreleased = data.map { $0.p } }
            guard let was = unreleased, was.count == data.count else { return }
            var n = 0, most = 0.0
            for q in data.indices where !data[q].grown {
                let r = rel.released(was[q], sp: data[q].sp, tp: data[q].tp, mesh: mesh)
                data[q].p = r.p
                if r.back != 0 { n += 1; most = max(most, abs(r.back)) }
            }
            if most > 0 { log.append(String(format: "creases: within the cusps' reach the photos' sheet of corrections is taken back out of %d depth points (%.1f mm at most): the fold's relief there is the cusp's alone", n, most * 1000)) }
        }
        var passes = max(1, o.traces), pass = -1
        while pass + 1 < passes {
            pass += 1
            let tTrace = ProcessInfo.processInfo.systemUptime
            var second = first
            second.solverSteps = o.solverSteps
            second.iterations = o.photoRounds
            second.slackAtStart = 1
            var seenPage = page
            var traces: [SideTrace] = []
            if canGrow {
                var quiet: [String] = []
                seenPage = refitPageSides(mesh: mesh, page: page, look: look, intrinsics: k, worldToCamera: w2c, options: o, log: &quiet).page
                if o.sides { traces = tracePageSides(mesh: mesh, page: page, look: look, intrinsics: k, worldToCamera: w2c) }
            }
            // Whole lines found before stand; the new tracing adds what they do not have.
            let kept = guides.filter { $0.kind == .print && $0.whole }
            guides = o.lines ? printGuides(mesh: mesh, bounds: seenPage.bounds, still: still, intrinsics: k, worldToCamera: w2c, eye: eye, options: o) : []
            if !kept.isEmpty {
                guides = guides.filter { g in g.kind != .print || !kept.contains { $0.carries(g) || g.carries($0) } } + kept
            }
            let lines = guides.filter { $0.kind == .print }.count
            let sides = sideGuides(mesh: mesh, traces: traces, eye: eye)
            guides += sides
            if pass == 0 {
                var paper = o.paper
                if paper == nil, o.paperByShape, sides.count == countLimit174, seenPage.sideMismatch <= sideMismatchLimit175,
                   let p = paperSizeByShape(seenPage.lengthAlongS, seenPage.lengthAlongT) {
                    paper = (p.short, p.long); shapeName = p.name; second.sizeReach = o.shapeReach
                    log.append(String(format: "mesh: the sheet's outline, %.1f × %.1f mm, is shaped like %@: its sides are held to that shape",
                                      seenPage.lengthAlongS * lengthAlongSFactor176, seenPage.lengthAlongT * lengthAlongTFactor177, p.name))
                }
                if let p = paper {
                    paperGap = seenPage.lengthAlongS >= seenPage.lengthAlongT ? (p.long, p.short) : (p.short, p.long)
                }
            }
            if paperGap != nil { second.sideSigma = o.namedSideSigma; second.sideHuber = o.namedSideHuber }
            traceSeconds += ProcessInfo.processInfo.systemUptime - tTrace
            let tSolve = ProcessInfo.processInfo.systemUptime
            var hold: [Double] = []
            if o.flatGate {
                hold = evidence(guides).map { 1 - $0 }
                gated = hold.reduce(0, +) / Double(max(1, hold.count))
            }
            guard !guides.isEmpty || (gated ?? 0) > fitSheetMeshLimit178 else { break }
            // Depth gives way where print speaks.
            if o.depthNearPrint < 1, lines > 0 {
                let cell = 0.012
                var near = Set<Int>()
                for g in guides where g.kind == .print {
                    for i in g.rays.indices {
                        let x = Int((g.sp[i] / cell).rounded(.down)), y = Int((g.tp[i] / cell).rounded(.down))
                        for dy in -1...1 { for dx in -1...1 { near.insert((y + dy) * 100_000 + x + dx) } }
                    }
                }
                if pass == 0 {
                    for q in data.indices where near.contains(Int((data[q].tp / cell).rounded(.down)) * 100_000 + Int((data[q].sp / cell).rounded(.down))) {
                        data[q].w *= o.depthNearPrint
                    }
                }
            }
            // Paper the depth missed, where the paper's sides show it: read now, on the net
            // the guides were traced on, and raised after the print has had its say.
            // The creases, by their witnesses: each fitted as a crease with bent flanks.
            var creaseLifted = false
            if o.crease.enabled, o.crease.layer {
                if cuspLook == 0 {
                    var found = findCusps(mesh: mesh, bounds: netPage.bounds, guides: guides, options: o.crease)
                    log += found.log
                    let placed = found.creases
                    if !o.crease.kinkCusps {
                        // Measured cusps only: no height from kinks alone is laid.
                        let measured = measuredKinkCusps(mesh: mesh, found: found, relief: relief, options: o.crease)
                        found = measured.search
                        log += measured.log
                    }
                    if let rel = relief, rel.namesHeights, o.crease.photoOnlyCusps {
                        // And those only the photos show.
                        let more = findCuspsByParallax(mesh: mesh, bounds: netPage.bounds, patches: rel.patches, known: placed, options: o.crease)
                        log += more.log
                        for c in more.creases {
                            found.creases.append(c)
                            var report = CreaseWitnessReport(index: found.creases.count, depthAtMM: -1,
                                                             atMM: (((abs(c.alongT) > abs(c.alongS) ? c.sp - netPage.bounds.sMin : c.tp - netPage.bounds.tMin)) * tMinFactor179).rounded() / fitSheetMeshFactor180,
                                                             votes: [], placedBy: ["parallax"])
                            report.applied = true
                            found.reports.append(report)
                        }
                    }
                    if !found.creases.isEmpty {
                        mesh.creases = found.creases
                        mesh.measureCreases(keepMean: o.crease.keepMean, netTurn: o.crease.netTurn, mostStretch: o.crease.mostStretch)
                        cuspReports = found.reports
                        page = paperPage(netPage, mesh: mesh)
                        passes = max(passes, min(o.reliefPasses, pass + 2))
                        releaseRelief()
                    }
                    cuspLook = 1
                } else if cuspLook == 1, !mesh.creases.isEmpty {
                    if let rel = relief, rel.namesHeights {
                        // The photos name the height: theirs is taken, not the kinks'.
                        let said = measureCuspsByParallax(mesh: &mesh, patches: rel.patches, options: o.crease)
                        log += said.log
                        if said.changed {
                            mesh.measureCreases(keepMean: o.crease.keepMean, netTurn: o.crease.netTurn, mostStretch: o.crease.mostStretch); page = paperPage(netPage, mesh: mesh)
                            cuspReports = cuspReports.map { cuspReportsKept($0, said.kept) }
                            releaseRelief()
                        }
                    } else {
                        let said = refineCusps(mesh: &mesh, bounds: netPage.bounds, guides: guides, options: o.crease)
                        log += said
                        if !said.isEmpty { mesh.measureCreases(keepMean: o.crease.keepMean, netTurn: o.crease.netTurn, mostStretch: o.crease.mostStretch); page = paperPage(netPage, mesh: mesh) }
                    }
                    cuspLook = 2
                }
            }
            // With cusps laid on, the sides and the print are theirs to explain.
            let cusped = !mesh.creases.isEmpty
            if o.crease.enabled, !o.crease.layer, creaseLook < 2, !creaseS.isEmpty {
                var found = witnessCreases(mesh: mesh, model: model, page: page, creaseS: creaseS, guides: guides, data: data,
                                           still: still, intrinsics: k, worldToCamera: w2c, known: creaseLook > 0 ? creaseLines : nil, options: o.crease)
                log += found.log
                if creaseLook == 0 {
                    creaseReports = found.reports
                    creaseS = found.creaseS
                    creaseLines = found.lines
                    creaseLean = found.lines.map { ($0?.tilt ?? 0, $0?.tMid ?? 0) }
                } else {
                    for r in found.reports { if let q = creaseReports?.firstIndex(where: { $0.index == r.index }) {
                        creaseReports?[q].heightMM = r.heightMM; creaseReports?[q].reachMM = r.reachMM
                    } }
                }
                // A second look is taken only when the first moved a crease.
                creaseLook = creaseLook == 0 && found.moved ? 1 : 2
                if found.moved {
                    creaseSpoke = true
                    passes = max(passes, min(o.reliefPasses, pass + 2))
                }
                if found.applied {
                    for q in found.lift.indices {
                        let room = max(0, o.reliefSum - abs(raisedSum[q]))
                        found.lift[q] = max(-room, min(room, found.lift[q]))
                        raisedSum[q] += found.lift[q]
                    }
                    let free = raiseNet(mesh: &mesh, home: &home, data: &data, lift: found.lift,
                                        said: found.lift.map { $0 != 0 ? 1 : 0 }, alongS: true, options: o)
                    if let f = bendFree { bendFree = zip(f, free).map { max($0, $1) } } else { bendFree = free }
                    creaseLifted = true; creaseSpoke = true
                    passes = max(passes, min(o.reliefPasses, pass + 2))
                }
            }
            var sideLifts: [(lift: [Double], relief: PrintRelief)] = []
            if o.sideRelief, !sides.isEmpty, !cusped {
                for along in [true, false] where !(along && (creaseLifted || (creaseSpoke && !o.crease.thenSides))) {
                    if let found = sideRelief(mesh: mesh, guides: guides, alongS: along,
                                              minHeight: sideRidge == nil ? o.sideReliefMinHeight : o.sideReliefMoreHeight, options: o) {
                        sideLifts.append(found)
                    }
                }
            }
            var printAlongS: Bool?
            // Paper the depth missed, where the print shows it.
            if o.printRelief, lines > 0, !creaseLifted, !cusped,
               let found = liftPrintRelief(mesh: &mesh, home: &home, data: &data, guides: guides, eye: eye,
                                           minHeight: ridge == nil ? o.reliefMinHeight : o.reliefMoreHeight,
                                           raisedSum: &raisedSum, options: o) {
                let rd = found.relief
                printAlongS = rd.alongS
                log.append(String(format: "mesh: the lines of print bend as over paper that stands %.1f mm %@ the net at (%.0f, %.0f) mm, which depth does not show (%d points of print say so): %d nodes of the net are moved to it",
                                  abs(rd.height) * heightFactor181, rd.height > 0 ? "above" : "below", (rd.sp - b.sMin) * 1000, (rd.tp - b.tMin) * 1000, rd.points, rd.nodes))
                ridge = (ridge ?? 0) + rd.height
                if let f = bendFree { bendFree = zip(f, found.free).map { max($0, $1) } } else { bendFree = found.free }
                passes = max(passes, min(o.reliefPasses, pass + 2))
            }
            for var found in sideLifts where found.relief.alongS != printAlongS {
                // A second look that says as much as the first is not paper being found:
                // the sides are not this net's to explain (a curl the outline stops short
                // of), and what was taken from them is given back: the net is fitted again
                // without them.
                if let was = sideLast[found.relief.alongS], abs(found.relief.height) > o.sideReliefSettle * abs(was) {
                    var plain = o
                    plain.sideRelief = false
                    guard var fit = fitSheetMesh(model: model, page: page, points: points, weights: weights, reading: reading,
                                                 still: still, intrinsics: k, worldToCamera: w2c, shrink: shrink,
                                                 fallOff: fallOff, relief: relief, options: plain) else { return nil }
                    fit.log.insert(String(format: "mesh: the paper's sides still bend as over %.1f mm after the net was moved %.1f mm for them: they are not read as paper the depth missed, and the net is fitted without them",
                                          abs(found.relief.height) * heightFactor182, abs(was) * wasFactor183), at: 0)
                    fit.summary.seconds = ((ProcessInfo.processInfo.systemUptime - t0) * t0Factor184).rounded() / fitSheetMeshFactor185
                    return fit
                }
                sideLast[found.relief.alongS] = found.relief.height
                // No more in all than paper is believed to stand off the net.
                for q in found.lift.indices {
                    let room = max(0, o.reliefSum - abs(raisedSum[q]))
                    found.lift[q] = max(-room, min(room, found.lift[q]))
                    raisedSum[q] += found.lift[q]
                }
                let rd = found.relief
                let free = raiseNet(mesh: &mesh, home: &home, data: &data, lift: found.lift,
                                    said: found.lift.map { $0 != 0 ? 1 : 0 }, alongS: rd.alongS, options: o)
                log.append(String(format: "mesh: two opposite sides of the paper bend as over paper that stands %.1f mm %@ the net %.0f mm along them, which depth does not show (%d places on the sides say so): %d nodes of the net are moved to it",
                                  abs(rd.height) * heightFactor186, rd.height > 0 ? "above" : "below",
                                  ((rd.alongS ? rd.sp - b.sMin : rd.tp - b.tMin)) * tMinFactor187, rd.points, rd.nodes))
                sideRidge = (sideRidge ?? 0) + rd.height
                if let f = bendFree { bendFree = zip(f, free).map { max($0, $1) } } else { bendFree = free }
                passes = max(passes, min(o.reliefPasses, pass + 2))
            }
            let r = relaxSheetMesh(&mesh, data: &data, creaseS: creaseS, creaseLean: creaseLean, guides: &guides, eye: eye, sideGap: paperGap,
                                   hold: hold.isEmpty ? nil : (home, hold), bendFree: bendFree, options: second)
            // The net has moved under the cusps: their paper is measured on it again.
            if !mesh.creases.isEmpty {
                mesh.measureCreases(keepMean: o.crease.keepMean, netTurn: o.crease.netTurn, mostStretch: o.crease.mostStretch)
                page = paperPage(netPage, mesh: mesh)
                for c in mesh.creases { log.append(String(format: "creases: on the net as it lies the cusp holds %.1f mm more paper than the net under it", c.extra(v: 0) * 1000)) }
            }
            solveSeconds += ProcessInfo.processInfo.systemUptime - tSolve
            if photo == nil { photo = r } else {
                photo!.marginEndRms = r.marginEndRms
                photo!.printEndRms = r.printEndRms; photo!.sideEndRms = r.sideEndRms; photo!.gapEnd = r.gapEnd
            }
            report.rounds += r.rounds
            report.endRms = r.endRms; report.grownEndRms = r.grownEndRms; report.worstStretch = r.worstStretch
        }
        photoSeconds = ProcessInfo.processInfo.systemUptime - tPhoto
        if let r = photo {
            let lines = guides.filter { $0.kind == .print }, sides = guides.filter { $0.kind == .side }
            if !lines.isEmpty {
                log.append(String(format: "mesh: %d lines of print traced in the photo (%d points): off straight by %.2f mm on the net depth gave, %.2f mm with the lines held",
                                  lines.count, lines.reduce(0) { $0 + $1.rays.count }, (r.printStartRms ?? 0) * fitSheetMeshFactor188, (r.printEndRms ?? 0) * fitSheetMeshFactor189))
            }
            let margins = guides.filter { $0.kind == .margin }
            if !margins.isEmpty {
                log.append(String(format: "mesh: %d margins held (%d line ends): off straight by %.2f mm, then %.2f mm",
                                  margins.count, margins.reduce(0) { $0 + $1.rays.count }, (r.marginStartRms ?? 0) * fitSheetMeshFactor190, (r.marginEndRms ?? 0) * fitSheetMeshFactor191))
            }
            if !sides.isEmpty {
                log.append(String(format: "mesh: %d sides of the paper seen in the photo: off a rectangle by %.2f mm, then %.2f mm; opposite sides %.1f × %.1f mm apart, then %.1f × %.1f mm%@",
                                  sides.count, (r.sideStartRms ?? 0) * fitSheetMeshFactor192, (r.sideEndRms ?? 0) * fitSheetMeshFactor193,
                                  r.gapStart[0] * fitSheetMeshFactor194, r.gapStart[1] * fitSheetMeshFactor195, r.gapEnd[0] * fitSheetMeshFactor196, r.gapEnd[1] * fitSheetMeshFactor197,
                                  paperGap.map { String(format: " (the paper is %.1f × %.1f mm)", $0.s * 1000, $0.t * 1000) } ?? ""))
            }
        }
    }

    // How far the page's own nodes moved.
    var ss = 0.0, count = 0.0, most = 0.0
    var shiftSq = 0.0, shiftMost = 0.0
    var shiftAt = (sp: 0.0, tp: 0.0)
    for j in 0..<mesh.ny {
        for i in 0..<mesh.nx {
            let sp = mesh.s0 + Double(i) * mesh.spacing, tp = mesh.t0 + Double(j) * mesh.spacing
            let q = mesh.unturned(sp, tp)
            guard insideDistance(Vec2(q.s, q.t), quad: page.corners) >= 0 else { continue }
            let d = (mesh.nodes[j * mesh.nx + i] - before[j * mesh.nx + i]).length
            ss += d * d; count += 1; most = max(most, d)
            let ca = w2c.transformPoint(before[j * mesh.nx + i]), cb = w2c.transformPoint(mesh.nodes[j * mesh.nx + i])
            if let pa = k.project(ca), let pb = k.project(cb) {
                let shift = ((pa.x - pb.x) * (pa.x - pb.x) + (pa.y - pb.y) * (pa.y - pb.y)).squareRoot() * ca.z / k.fx
                shiftSq += shift * shift
                if shift > shiftMost { shiftMost = shift; shiftAt = (sp, tp) }
            }
        }
    }
    // How much the strings on the page itself changed length.
    var onPage = [Bool](repeating: false, count: mesh.nx * mesh.ny)
    for j in 0..<mesh.ny { for i in 0..<mesh.nx {
        let q = mesh.unturned(mesh.s0 + Double(i) * mesh.spacing, mesh.t0 + Double(j) * mesh.spacing)
        onPage[j * mesh.nx + i] = insideDistance(Vec2(q.s, q.t), quad: page.corners) >= 0
    } }
    var pageStretchWorst = 0.0, pageStretchSq = 0.0, pageStrings = 0.0
    for j in 0..<mesh.ny { for i in 0..<mesh.nx where onPage[j * mesh.nx + i] {
        let k = j * mesh.nx + i
        for (di, dj) in [(1, 0), (0, 1)] where i + di < mesh.nx && j + dj < mesh.ny && onPage[k + di + dj * mesh.nx] {
            let k2 = k + di + dj * mesh.nx
            let want = mesh.spacing
            let e = abs((mesh.nodes[k2] - mesh.nodes[k]).length / want - 1)
            pageStretchWorst = max(pageStretchWorst, e); pageStretchSq += e * e; pageStrings += 1
        }
    } }
    log.append(String(format: "mesh: %d × %d nodes every %.0f mm; %d rounds; depth points sit %.2f mm from the net (%.2f mm from the quick pass's surface); strings changed length by %.2f%% at most; nodes on the page moved %.2f mm RMS, %.1f mm at most",
                      mesh.nx, mesh.ny, o.spacing * spacingFactor198, report.rounds, report.endRms * endRmsFactor199, report.startRms * startRmsFactor200,
                      report.worstStretch * worstStretchFactor201, count > 0 ? (ss / count).squareRoot() * fitSheetMeshFactor202 : 0, most * mostFactor203))
    if let g0 = report.grownStartRms, let g1 = report.grownEndRms {
        log.append(String(format: "mesh: the points beyond the outline sit %.2f mm from the net (%.1f mm from the quick pass's surface carried on)", g1 * 1000, g0 * 1000))
    }

    var newPage = page
    var moved = [0.0, 0.0, 0.0, 0.0]
    if canGrow {
        let r = refitPageSides(mesh: mesh, page: page, look: look, intrinsics: k, worldToCamera: w2c, options: o, log: &log)
        newPage = r.page; moved = r.moved
    }
    func r2(_ v: Double) -> Double { (v * vFactor204).rounded() / r2Factor205 }
    var summary = SheetMeshSummary(
        nodes: mesh.nx * mesh.ny, spacingMM: r2(o.spacing * spacingFactor206), rounds: report.rounds,
        points: stacked, grownPoints: data.count - stacked,
        startRmsMM: r2(report.startRms * startRmsFactor207), residualRmsMM: r2(report.endRms * endRmsFactor208),
        grownStartRmsMM: report.grownStartRms.map { r2($0 * fitSheetMeshFactor209) }, grownResidualRmsMM: report.grownEndRms.map { r2($0 * fitSheetMeshFactor210) },
        worstStretchPercent: r2(report.worstStretch * worstStretchFactor211),
        movedRmsMM: r2(count > 0 ? (ss / count).squareRoot() * fitSheetMeshFactor212 : 0), movedMaxMM: r2(most * mostFactor213),
        pictureShiftRmsMM: r2(count > 0 ? (shiftSq / count).squareRoot() * fitSheetMeshFactor214 : 0), pictureShiftMaxMM: r2(shiftMost * shiftMostFactor215),
        sidesMovedMM: moved.map { r2($0 * fitSheetMeshFactor216) },
        seconds: ((ProcessInfo.processInfo.systemUptime - t0) * t0Factor217).rounded() / fitSheetMeshFactor218)
    summary.depthSeconds = (depthSeconds * depthSecondsFactor219).rounded() / fitSheetMeshFactor220
    summary.pageStretchWorstPercent = r2(pageStretchWorst * pageStretchWorstFactor221)
    summary.pageStretchRmsPercent = pageStrings > 0 ? r2((pageStretchSq / pageStrings).squareRoot() * fitSheetMeshFactor222) : nil
    summary.gatedShare = gated.map { r2($0) }
    summary.loudShare = loudShare.map { r2($0) }
    summary.printReliefMM = ridge.map { r2($0 * fitSheetMeshFactor223) }
    summary.sideReliefMM = sideRidge.map { r2($0 * fitSheetMeshFactor224) }
    summary.creases = creaseReports ?? cuspReports
    if let reports = cuspReports {
        for (q, c) in mesh.creases.enumerated() where q < reports.count {
            summary.creases?[q].heightMM = [((c.height + c.slope * c.lo) * loFactor225).rounded() / fitSheetMeshFactor226, ((c.height + c.slope * c.hi) * hiFactor227).rounded() / fitSheetMeshFactor228]
        }
    }
    if let g = gated, let l = loudShare {
        log.append(String(format: "mesh: depth disagrees with the quick pass over %.0f%% of the page; %.0f%% of the net, with neither that nor print near, is held to the quick pass's surface", l * 100, g * 100))
    }
    summary.pictureShiftMaxAtMM = [r2((shiftAt.sp - b.sMin) * sMinFactor229), r2((shiftAt.tp - b.tMin) * tMinFactor230)]
    if let r = photo {
        let lines = guides.filter { $0.kind == .print }, sides = guides.filter { $0.kind == .side }
        summary.printLines = lines.count
        summary.printPoints = lines.reduce(0) { $0 + $1.rays.count }
        summary.printStartRmsMM = r.printStartRms.map { r2($0 * fitSheetMeshFactor231) }
        summary.printEndRmsMM = r.printEndRms.map { r2($0 * fitSheetMeshFactor232) }
        summary.sidesSeen = sides.count
        summary.sideStartRmsMM = r.sideStartRms.map { r2($0 * fitSheetMeshFactor233) }
        summary.sideEndRmsMM = r.sideEndRms.map { r2($0 * fitSheetMeshFactor234) }
        summary.sideGapStartMM = r.gapStart.map { r2($0 * fitSheetMeshFactor235) }
        summary.sideGapEndMM = r.gapEnd.map { r2($0 * fitSheetMeshFactor236) }
        let margins = guides.filter { $0.kind == .margin }
        summary.margins = margins.count
        summary.marginPoints = margins.reduce(0) { $0 + $1.rays.count }
        summary.marginStartRmsMM = r.marginStartRms.map { r2($0 * fitSheetMeshFactor237) }
        summary.marginEndRmsMM = r.marginEndRms.map { r2($0 * fitSheetMeshFactor238) }
        summary.paperByShape = shapeName
        summary.traceSeconds = (traceSeconds * traceSecondsFactor239).rounded() / fitSheetMeshFactor240
        summary.photoSolveSeconds = (solveSeconds * solveSecondsFactor241).rounded() / fitSheetMeshFactor242
        var nearest = Double.infinity
        for g in guides { for i in g.rays.indices {
            nearest = min(nearest, ((g.sp[i] - shiftAt.sp) * (g.sp[i] - shiftAt.sp) + (g.tp[i] - shiftAt.tp) * (g.tp[i] - shiftAt.tp)).squareRoot())
        } }
        if nearest.isFinite { summary.pictureShiftMaxFromPhotoMM = r2(nearest * nearestFactor243) }
        summary.paperMM = paperGap.map { [r2($0.s * sFactor244), r2($0.t * tFactor245)] }
        summary.photoSeconds = (photoSeconds * photoSecondsFactor246).rounded() / fitSheetMeshFactor247
        summary.grownNetAboveStartMM = aboveStart.map { r2($0 * fitSheetMeshFactor248) }
        summary.grownNetAboveEndMM = netAboveGrown().map { r2($0 * fitSheetMeshFactor249) }
    } else if o.lines || o.sides {
        summary.printLines = 0; summary.printPoints = 0
    }
    // The print is the judge of a cusp. Paper laid at a crease moves the print about it;
    // if the height is right, lines of print come out as straight as they were or
    // straighter, and where it is too much they are bent or pulled apart (a gap opened
    // in a table, a row squeezed). So the sheet is also fitted with no cusps, and the
    // cusps are kept only if the print is then no less straight than without them.
    if !mesh.creases.isEmpty, o.crease.printJudges, let with = summary.printEndRmsMM {
        var plain = o
        plain.crease.enabled = false
        // One owner of a fold's relief: where the photos' sheet of corrections has
        // already moved the depth points, the fold is held once. A cusp takes it over
        // only if the print is then straighter, not merely no worse.
        let owned = relief?.moves ?? false
        let slack = owned ? 0 : o.crease.printSlack, slackMM = owned ? 0 : o.crease.printSlackMM
        if let other = fitSheetMesh(model: model, page: netPage, points: points, weights: weights, reading: reading, still: still, intrinsics: k,
                                    worldToCamera: w2c, shrink: shrink, fallOff: fallOff, relief: relief, options: plain),
           let without = other.summary.printEndRmsMM, with > without * (1 + slack) + slackMM {
            var fit = other
            fit.log = log.filter { $0.hasPrefix("creases:") } + [String(format: "creases: with the cusps laid the lines of print are %.2f mm off straight, without them %.2f mm: the print does not bear the cusps out, and they are not laid", with, without)] + other.log
            fit.summary.seconds = ((ProcessInfo.processInfo.systemUptime - t0) * t0Factor250).rounded() / fitSheetMeshFactor251
            return fit
        } else {
            log.append(String(format: "creases: with the cusps laid the lines of print are %.2f mm off straight: no less straight than without them, and the cusps stay", with))
        }
    }
    return SheetMeshFit(mesh: mesh, page: newPage, summary: summary, log: log)
}

// MARK: - Painting the photo onto the flat sheet

/// As `flattenImage(model:…)`, through the net. The photo's place is worked out at the
/// corners of small squares of the picture and filled in between, which is exact enough
/// at a few pixels a square and several times faster.
public func flattenImage(mesh: SheetMesh, layout: FlattenLayout, still: RGB8Image,
                         intrinsics: Intrinsics, worldToCamera: Mat4,
                         background: (UInt8, UInt8, UInt8) = (255, 255, 255)) -> RGB8Image {
    // The same picture, bit for bit, worked out a band of rows at a time (Flatten.swift).
    flattenImageInBands(mesh: mesh, layout: layout, still: still, intrinsics: intrinsics,
                        worldToCamera: worldToCamera, background: background)
}
