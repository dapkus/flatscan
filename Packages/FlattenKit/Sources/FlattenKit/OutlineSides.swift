import Foundation

// The judge's say on one side (docs/STAGES.md section 6, "A side the fine net would move is the judge's to weigh").
//
// After the search has chosen the outline, the fine net looks for the paper's sides again: it walks outward
// from each side to where the photo stops showing the paper's colour, and moves the side there
// (`refitPageSides`, SheetMesh.swift). That is one witness of where the sheet ends, and on its own it takes the
// first leaves under a book's page block, or pale things beside a sheet, for the sheet going on. The judge has
// the other witnesses, measured across each side: the edge under it, what lies beyond it, the step in height.
// So the net's move of a side is put to the judge's terms for the sides, in the picture of the search that gave
// the outline, and does not stand where they say plainly less for the outline with the side moved. No new
// evidence and no new weight: the same measures, asked of the outline before and after one side moves.
//
// One thing is held against a move besides (0.49). Where the surface steps up going out across the side as it
// stands, what lies beyond stands on or above the sheet: it is not the sheet going on, whatever its colour. The
// step does not go away when the side moves past it, it is inside then, and is charged as such
// (`SideSay.stepPassedOver`).
//
// And the side is weighed at its best (0.50). It may stand a millimetre or two inside the paper, where its terms are
// poor for the paper just beyond it alone; so the move is weighed against the best place within `SideSay.wanderMM`
// of the side, not against the side to the millimetre. The place it would move to is weighed the same way (0.55): the
// judge counts a step of 3 mm and not one of 2.9, and a net a tenth of a millimetre other held a side or let it go.

extension OutlineEvidence {
    /// The terms of the score that are measured across the sides: how well each is supported as an edge, what
    /// lies beyond it, the step in height across it. The rest (size, the rim's one colour, steps inside,
    /// squareness, agreement, a sheet held) are about the whole outline, and had their say when it was chosen.
    static let sideTerms: Set<String> = ["meanSideSupport", "worstSideSupport", "outsideDiffers", "paperGoesOn",
                                         "sideStepsUp", "sheetRunsOn"]
    /// The part of the judge's number that the sides give, when a side is to be moved. Between two outlines a side the photo
    /// does not show is no word against either; but nothing speaks for moving a side to where the photo does not show it, so
    /// here such a place counts as no edge (`sideUnseen`).
    var sideScore: Double {
        var e = self
        e.sideUnseen = [0, 0, 0, 0]
        return e.terms.reduce(0) { OutlineEvidence.sideTerms.contains($1.name) ? $0 + $1.value * $1.weight : $0 }
    }
}

/// What the judge says of an outline laid on the paper: of its four sides, and whether it holds an open book.
struct SideSay {
    /// The part of the one score that the sides give (`OutlineEvidence.sideScore`).
    var score = 0.0
    /// For each side: the step in height going outward across it, mm (positive: down); nil where it is not known.
    var stepDownMM: [Double?] = [nil, nil, nil, nil]
    /// `OutlineEvidence.isASpread`: a valley runs along its middle.
    var isASpread = false

    /// How far a side of real paper wanders from the line it is taken for, mm (the judge's own allowance when
    /// it looks for the edge under a side): two places of a side nearer than this are one place to the judge.
    static let wanderMM = 3
    /// What moving side `i` outward adds to the score of the outline moved, for a step up it passes over: the
    /// step keeps the charge it had at the side, and is a step inside besides, along a whole side. 0 where the
    /// surface does not step up there.
    func stepPassedOver(_ i: Int) -> Double {
        guard let step = stepDownMM[i], step <= -OutlineWeight.stepUpMM else { return 0 }
        return OutlineWeight.sideStepsUp + OutlineWeight.stepsInside
    }
}

// Page left beyond a side (0.52). An outline that stops at the gutter of an open book has as much page again beyond
// that side: laid over again across it, it is filled with the page's own paper. Beyond the last side of a page lies
// the table. The mark says so (`page-beyond`, PageEvidence.swift); it is not a term of the judge. Only a side where the
// paper may go on is asked: one in a valley of the heights, or one with the page's own colour just beyond it (a book that
// lies flat shows no valley). A second sheet that lies clear of the page is neither.

/// The paper may go on beyond a side that is a gutter along this share of it or more.
private let gutterAlongShare = 0.25
/// Or that has the page's own colour just beyond it along this share or more.
private let paperAlongShare = 0.5

extension OutlineScene {
    /// The share of the outline, laid over again beyond a side where the paper may go on, that is the page's own paper in
    /// some light; the most of such sides, and 0 when there is none. What the photo does not show counts as no paper.
    func pageBeyondASide(ring: [Vec2]) -> Double {
        guard let grid = regions else { return 0 }
        let (e, sides, paper) = examine(ring: ring)
        var most = 0.0
        for (i, s) in sides.enumerated() where e.sideAtAGutter[i] >= gutterAlongShare || e.paperBeyond[i] >= paperAlongShare {
            let beyond = ring.map { p -> Vec2 in
                let d = 2 * (s.nx * (p.x - s.a.x) + s.ny * (p.y - s.a.y))
                return Vec2(p.x - d * s.nx, p.y - d * s.ny)
            }
            most = max(most, grid.paperShare(inside: beyond, paper: paper))
        }
        return most
    }
}

extension SideSay {
    init(_ e: OutlineEvidence) { self.init(score: e.sideScore, stepDownMM: e.stepDownMM, isASpread: e.isASpread) }
}
