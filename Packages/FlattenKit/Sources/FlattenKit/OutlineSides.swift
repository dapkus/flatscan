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

extension OutlineEvidence {
    /// The terms of the score that are measured across the sides: how well each is supported as an edge, what
    /// lies beyond it, the step in height across it. The rest (size, the rim's one colour, steps inside,
    /// squareness, agreement, a sheet held) are about the whole outline, and had their say when it was chosen.
    static let sideTerms: Set<String> = ["meanSideSupport", "worstSideSupport", "outsideDiffers", "paperGoesOn",
                                         "sideStepsUp", "sheetRunsOn"]
    /// The part of the judge's number that the sides give.
    var sideScore: Double { terms.reduce(0) { OutlineEvidence.sideTerms.contains($1.name) ? $0 + $1.value * $1.weight : $0 } }
}
