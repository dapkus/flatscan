import Foundation

// The outline search: a closed set of proposers, one for each source of evidence that shows where a sheet ends,
// and one judge.
//
//   edges   the photo's straight edges: four-sided outlines whose sides are covered by edge pixels, along each
//           direction the picture's edges run in (EdgeOutlines.swift);
//   paper   the photo's colour: the four corners of the one paper that a leading outline lies on
//           (OutlineProposers.swift, `proposeRegions`);
//   first   in the second search only: the outline the first search gave, as it lies in this picture.
//
// The depth proposes nothing: at the depth map's grain it does not place a side, and on the dev scans the
// surface that holds the middle of the view never ended inside the depth map on all sides (a sheet lies on its
// table, a book runs out of view). It is evidence on every outline instead: a step down across a side, steps
// inside, the valley of a gutter (OutlineJudge.swift).
//
// No proposer chooses, and none is asked only when another fails. Every outline put up is measured with the
// same evidence and given one number (OutlineJudge.swift); the outline with the highest number is the page's,
// and how far it is ahead of the best different outline is how sure the search is of it. There is no rule
// that takes one outline in place of another. Whether there is a page at all is one question of the first
// outline: each of its sides must be an edge (`leastSideSupport`).

/// The page is given only when every side of the judge's first outline is supported as an edge, by the photo
/// or by a step down in the depth, along this share of it or more. Less, and a side is not where a sheet ends.
let leastSideSupport = 0.4

extension OutlinePool {
    static let edgeProposer = "edges"
    static let firstSearchProposer = "first-search"
}

/// Looks for the page in the rectified photo. `heights` is the depth laid over the same picture. `prior` is
/// the outline another search of the same scene gave (the first search, on the plane of the middle of the
/// view), as pixels of this picture: a candidate here like any other.
func searchForOutline(rect: RectifiedPhoto, heights: HeightMap?, options: PageEdgeOptions,
                      wantDebug: Bool, prior: [Vec2]? = nil) -> PageSearch {
    var result = PageSearch()
    guard let picture = readEdges(rect: rect, heights: heights, log: &result.log) else { return result }
    let scene = picture.scene
    result.scene = scene
    result.pool.pixelsPerMM = scene.pixelsPerMM

    // The proposers.
    var debugLines: [[(Double, Double, Double, Int, [Int8])]] = []
    var rings: [[Vec2]] = []
    for (i, direction) in picture.directions.enumerated() {
        var lines: [[(Double, Double, Double, Int, [Int8])]] = []
        let found = edgeOutlines(picture, rect: rect, direction: direction, smallSide: options.smallSide,
                                 log: &result.log, debugLines: &lines)
        rings += found.full + found.small
        if i == 0 { debugLines = lines }
    }
    var measured = [OutlineEvidence?](repeating: nil, count: rings.count)
    rings.withUnsafeBufferPointer { rs in
        measured.withUnsafeMutableBufferPointer { out in
            concurrentBands(rs.count, minBand: 8) { range in
                for i in range { out[i] = scene.evidence(ring: rs[i]) }
            }
        }
    }
    for (i, ring) in rings.enumerated() {
        result.pool.candidates.append(OutlineCandidate(proposer: OutlinePool.edgeProposer, ring: ring, evidence: measured[i]!))
    }
    if let p = prior, p.count == 4 {
        result.pool.candidates.append(OutlineCandidate(proposer: OutlinePool.firstSearchProposer, ring: p, evidence: scene.evidence(ring: p)))
    }
    result.pool.proposeRegions(scene: scene)

    // The judge.
    result.pool.judge()
    if wantDebug { result.debug = debugPicture(rect: rect, groups: debugLines) }
    guard let i = result.pool.best else {
        result.log.append("no proposer put up an outline")
        return result
    }
    let c = result.pool.candidates[i], e = c.evidence
    let confidence = OutlinePool.confidence(margin: result.pool.margin, least: PageEdgeLimits.leastJudgedConfidence)
    let planeCorners = c.ring.map { rect.plane(px: $0.x, py: $0.y) }
    // (The evidence has the sides going round; the page has them as two opposite pairs.)
    let page = CoarsePage(cornersPixel: c.ring, cornersPlane: planeCorners, cornersWorld: planeCorners.map { rect.world($0) },
                          confidence: (confidence * 100).rounded() / 100,
                          coverage: [e.edgeShare[3], e.edgeShare[1], e.edgeShare[0], e.edgeShare[2]],
                          depthConfirmed: e.stepDownMM.filter { ($0 ?? 0) >= OutlineWeight.stepDownMM }.count, score: c.score)
    let counts = Dictionary(grouping: result.pool.candidates, by: { $0.proposer }).map { "\($0.value.count) from \($0.key)" }.sorted()
    result.log.append("  outlines put up: " + counts.joined(separator: ", "))
    result.log.append("  the judge's first (from \(c.proposer)): "
                      + String(format: "%.0f × %.0f mm, the one score %.3f, ahead of the best different outline by %.3f",
                               e.sidesMM[0], e.sidesMM[1], c.score, result.pool.margin ?? 0))
    result.best = page
    let worst = e.worstSideSupport
    if worst >= leastSideSupport {
        result.page = page
    } else {
        result.log.append(String(format: "  its least supported side is an edge along %.0f%% of it: no page", worst * 100))
    }
    if result.debug != nil {
        drawPolygon(&result.debug!, page.cornersPixel.map { Vec2($0.x * debugScale, $0.y * debugScale) },
                    colour: result.page != nil ? (40, 255, 60) : (255, 60, 60), thickness: 3)
    }
    return result
}
