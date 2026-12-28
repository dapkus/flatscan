import Foundation

// The light evening's check on itself.
//
// `evenShading` divides each panel of the page by a model of the light on it. Where the
// model is wrong the division adds shade the photo does not have: paper that lay evenly
// lit beside its neighbours comes out darker or lighter than them. That happens when a
// panel's boundary is not where the light really steps, so that a strip of one panel's
// paper is divided by the other's light, and where a panel's smooth surface is carried
// over paper it was never fitted to.
//
// The check does not ask why. It works on the same coarse grid as the model, on the paper's
// level in every cell (print falls below it) before and after the division:
//
//   1. Each cell is compared with its surroundings: the middle level of the cells within
//      `checkReach` of it. How far the cell stands out from that in the photo, and how
//      far it would stand out once divided.
//   2. A cell that was even with its surroundings in the photo (within `checkEven`, in
//      every channel) is paper in their light. Where the division would make it
//      stand out, by more than `checkMargin`, the model's light there is changed by just
//      the excess: the cell is left as even with its surroundings as the photo has it.
//
// So the evening may take a difference out of the paper's light, and may not put one in
// where the photo shows none. A cell that is print (a dark block, a picture, a tinted box)
// stands out from the paper round it in the photo already and is left to its own panel's
// light. The limit: a solid block that matches the paper of the panel beside it to
// `checkEven` in every channel, where that paper is most of its surroundings, cannot be
// told from that panel's paper, and is taken for it.

/// What the check did.
struct LightCheck: Equatable {
    /// Share of the paper measured (cells, by how much of each is page) where the model's
    /// light was changed by more than `changedBy`.
    var share = 0.0
    /// The largest change made, as a fraction of the light.
    var most = 0.0
    /// The least change counted in `share`, as a fraction of the light.
    static let changedBy = 0.01
}

/// Withdraws the division where it would leave paper that was even with the bare paper
/// round it standing out from it (see the head of this file). `field` is the model's
/// light, `level` the paper's measured level and `weight` how much of each cell was
/// measured, all as `evenShading` holds them: `[panel][cell * 3 + channel]` and
/// `[panel][cell]`.
func withdrawWhereLessEven(field: inout [[Double]], level: [[Double]], weight: [[Double]],
                           gw: Int, gh: Int, reach: Int, white: Double) -> LightCheck {
    let panels = field.count, cells = gw * gh
    guard panels > 0, cells > 0, reach > 0 else { return LightCheck() }
    // The change made so far, log of the factor on the light: [panel][cell * 3 + channel].
    var made = [[Double]](repeating: [Double](repeating: 0, count: cells * 3), count: panels)
    var before = made, after = made, change = made
    var midBefore = [Double](repeating: 0, count: cells * 3), midAfter = midBefore
    var known = [Bool](repeating: false, count: cells)
    var near: [Double] = [], nearAfter: [Double] = []
    for _ in 0..<ShadingLimits.checkRounds {
        for p in 0..<panels {
            for c in 0..<cells where weight[p][c] > 0 {
                let gains = shadingGains(field[p][c * 3], field[p][c * 3 + 1], field[p][c * 3 + 2], white: white)
                for ch in 0..<3 {
                    let l = max(1, level[p][c * 3 + ch])
                    let gain = ch == 0 ? gains.0 : (ch == 1 ? gains.1 : gains.2)
                    before[p][c * 3 + ch] = Maths.log(l)
                    after[p][c * 3 + ch] = Maths.log(l * gain)
                }
            }
        }
        // The surroundings of every cell: the middle level of what was measured near it,
        // before and after.
        for y in 0..<gh {
            for x in 0..<gw {
                let c = y * gw + x
                for ch in 0..<3 {
                    near.removeAll(keepingCapacity: true)
                    nearAfter.removeAll(keepingCapacity: true)
                    for ny in max(0, y - reach)...min(gh - 1, y + reach) {
                        for nx in max(0, x - reach)...min(gw - 1, x + reach) {
                            let n = ny * gw + nx
                            for p in 0..<panels where weight[p][n] > 0 {
                                near.append(before[p][n * 3 + ch])
                                nearAfter.append(after[p][n * 3 + ch])
                            }
                        }
                    }
                    known[c] = near.count >= ShadingLimits.checkLeast
                    guard known[c] else { break }
                    near.sort(); nearAfter.sort()
                    midBefore[c * 3 + ch] = near[near.count / 2]
                    midAfter[c * 3 + ch] = nearAfter[nearAfter.count / 2]
                }
            }
        }
        for p in 0..<panels {
            for c in 0..<cells {
                for ch in 0..<3 { change[p][c * 3 + ch] = 0 }
                guard weight[p][c] > 0, known[c] else { continue }
                // How far the cell stood out from its surroundings in the photo.
                var stood = 0.0
                for ch in 0..<3 { stood = max(stood, abs(before[p][c * 3 + ch] - midBefore[c * 3 + ch])) }
                // Fully even: the whole excess is withdrawn; at twice `checkEven`, none of it.
                let even = min(1, max(0, (2 * ShadingLimits.checkEven - stood) / ShadingLimits.checkEven))
                guard even > 0 else { continue }
                for ch in 0..<3 {
                    let was = before[p][c * 3 + ch] - midBefore[c * 3 + ch]
                    let comes = after[p][c * 3 + ch] - midAfter[c * 3 + ch]
                    let excess = abs(comes) - abs(was) - ShadingLimits.checkMargin
                    if excess > 0 { change[p][c * 3 + ch] = (comes > 0 ? excess : -excess) * even }
                }
            }
        }
        // A panel's light is also read a cell or two past its own paper (the division
        // mixes the four cells round a pixel): the change is carried there.
        for p in 0..<panels {
            var has = weight[p].map { $0 > 0 }
            for _ in 0..<2 {
                var next = change[p], nextHas = has
                for y in 0..<gh {
                    for x in 0..<gw where !has[y * gw + x] {
                        var sum = [0.0, 0.0, 0.0], n = 0.0
                        for ny in max(0, y - 1)...min(gh - 1, y + 1) {
                            for nx in max(0, x - 1)...min(gw - 1, x + 1) where has[ny * gw + nx] {
                                for ch in 0..<3 { sum[ch] += change[p][(ny * gw + nx) * 3 + ch] }
                                n += 1
                            }
                        }
                        guard n > 0 else { continue }
                        for ch in 0..<3 { next[(y * gw + x) * 3 + ch] = sum[ch] / n }
                        nextHas[y * gw + x] = true
                    }
                }
                change[p] = next; has = nextHas
            }
            for i in 0..<(cells * 3) where change[p][i] != 0 {
                // Less light in the model is more gain: what came out too dark is lifted.
                field[p][i] *= Maths.exp(change[p][i])
                made[p][i] += change[p][i]
            }
        }
    }
    var out = LightCheck()
    var all = 0.0, changed = 0.0
    for p in 0..<panels {
        for c in 0..<cells where weight[p][c] > 0 {
            let m = max(abs(made[p][c * 3]), abs(made[p][c * 3 + 1]), abs(made[p][c * 3 + 2]))
            all += weight[p][c]
            if m > Maths.log(1 + LightCheck.changedBy) { changed += weight[p][c] }
            out.most = max(out.most, Maths.exp(m) - 1)
        }
    }
    out.share = all > 0 ? changed / all : 0
    return out
}

/// One crease as the light evening used it (see `ShadingReport.creases`).
public struct ToneCrease: Codable, Equatable {
    /// Where it crosses the page's middle, mm across the page from its left or top side,
    /// in the flattened picture before it is cropped and sized.
    public var atMM: Double
    /// "model": where the fold model put it. "moved": moved to a jump in the paper's
    /// light. "added": a jump in the light the fold model has no crease for.
    public var source: String
    /// How far it was moved from the fold model's place, mm (0 unless moved).
    public var movedMM: Double
    /// The jump in the paper's light there, as a fraction (0 when none was seen).
    public var step: Double
    /// The farthest the light's boundary was put from this crease's straight line along
    /// its length, mm (0 when the panels were parted on the line; ShadingBoundary.swift).
    public var bentMM = 0.0
}

/// What the tone step did to the flattened picture, as flatten.json keeps it (`tone`).
public struct ToneReport: Codable, Equatable {
    /// False when the light was left as the photo has it; `why` then says why.
    public var applied = false
    public var why = ""
    /// Panels the page was treated as, and the creases between them.
    public var panels = 0
    public var creases: [ToneCrease] = []
    /// Fold lines the light showed across the fold model's direction, evened first.
    public var seams = 0
    /// Bare paper's level in each panel before, 0…255.
    public var paperLevels: [Double] = []
    /// The least and the most each panel's paper was scaled by.
    public var gainLow: [Double] = []
    public var gainHigh: [Double] = []
    /// Share of the paper where the evening was withdrawn because it would have left the
    /// paper standing out from its surroundings more than the photo shows, and the
    /// largest change that made to the light (a fraction). See ShadingCheck.swift.
    public var withdrawnShare = 0.0
    public var withdrawnMost = 0.0
    public var notes: [String] = []

    public init() {}
}
