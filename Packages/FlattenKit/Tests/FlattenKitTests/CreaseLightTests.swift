import Foundation
import XCTest
@testable import FlattenKit

/// Creases placed by the light on the paper (CreaseLight.swift): the fit with creases
/// given, the rules for taking the light's word or not, and the whole pipeline with the
/// option on. The option is off by default; these tests pin what it does when on.
final class CreaseLightTests: XCTestCase {
    /// Depth points of a sheet, with noise of 0.3 mm across the paper.
    private func points(_ sheet: FoldedSheet, seed: UInt64 = 3) -> [Vec3] {
        var rng = SeededRNG(seed: seed)
        var out: [Vec3] = []
        let spec = sheet.spec
        for i in 0..<70 {
            for j in 0..<54 {
                let s = spec.length * (Double(i) + 0.5) / 70, t = spec.width * (Double(j) + 0.5) / 54
                let noise = 0.0003 * (Double.random(in: 0..<1, using: &rng) + Double.random(in: 0..<1, using: &rng)
                                      + Double.random(in: 0..<1, using: &rng) - 1.5) * 2
                out.append(sheet.point(s: s, t: t) + Vec3(0, 0, noise))
            }
        }
        return out
    }

    private let eye = Vec3(0.14, 0.11, 0.45)

    /// A line across the sheet at `s` metres from its start.
    private func line(_ sheet: FoldedSheet, at s: Double) -> (Vec3, Vec3) {
        (sheet.point(s: s, t: 0), sheet.point(s: s, t: sheet.spec.width))
    }

    private func photoCrease(_ l: (Vec3, Vec3), given: Int? = nil, step: Double = 0.05) -> PhotoCrease {
        PhotoCrease(a: l.0, b: l.1, given: given, step: step, allAcross: true)
    }

    /// Folds of one degree are below what depth alone will call a fold. Told where the
    /// creases are, the fit finds them and their angles.
    func testFitWithCreasesGivenFindsFoldsOfOneDegree() throws {
        let sheet = FoldedSheet(.letter(foldAnglesDeg: [1, -1]))
        let pts = points(sheet)
        let alone = try XCTUnwrap(fitFoldModel(points: pts, toward: eye))
        XCTAssertEqual(alone.creases.count, 0, "depth alone should not call one degree a fold")

        var opt = FoldFitOptions()
        opt.creaseLines = sheet.creaseLines
        let fit = try XCTUnwrap(fitFoldModel(points: pts, toward: eye, options: opt))
        XCTAssertEqual(fit.creases.count, 2)
        guard fit.creases.count == 2 else { return }
        let found = fit.creases.map { abs($0.foldAngleDeg) }
        for a in found { XCTAssertEqual(a, 1.0, accuracy: 0.3) }
        XCTAssertLessThan(fit.creases[0].foldAngleDeg * fit.creases[1].foldAngleDeg, 0, "one up, one down")
        // Each crease lies on a line given.
        for c in fit.creases {
            let d = sheet.creaseLines.map { l -> Double in
                let u = (l.1 - l.0).normalized
                let w = c.midpoint - l.0
                return (w - u * w.dot(u)).length
            }.min() ?? 1
            XCTAssertLessThan(d, 0.001)
        }
        XCTAssertLessThanOrEqual(fit.residuals.rms, alone.residuals.rms)
    }

    /// A line that would leave a sliver of a panel is left out.
    func testFitWithCreasesGivenLeavesOutALineAtTheEdge() throws {
        let sheet = FoldedSheet(.letter(foldAnglesDeg: [12]))
        var opt = FoldFitOptions()
        opt.creaseLines = sheet.creaseLines + [line(sheet, at: 0.008)]
        let fit = try XCTUnwrap(fitFoldModel(points: points(sheet), toward: eye, options: opt))
        XCTAssertEqual(fit.creases.count, 1)
        XCTAssertEqual(abs(fit.creases.first?.foldAngleDeg ?? 0), 12, accuracy: 0.5)
    }

    /// Jumps in brightness at folds too flat for depth to find: creases are added there.
    func testRefitAddsCreasesDepthConfirms() throws {
        let sheet = FoldedSheet(.letter(foldAnglesDeg: [1.2, -1.2]))
        let pts = points(sheet)
        let first = try XCTUnwrap(fitFoldModel(points: pts, toward: eye))
        XCTAssertEqual(first.creases.count, 0)
        let r = refitWithLight(first: first, creases: sheet.creaseLines.map { photoCrease($0) }, points: pts,
                               weights: nil, toward: eye, fold: FoldFitOptions(), options: CreaseLightOptions())
        XCTAssertEqual(r.added, 2)
        XCTAssertEqual(r.fit?.creases.count, 2)
    }

    /// The edges of a printed band are jumps in brightness too. The sheet does not bend
    /// there, so no crease is made of them.
    func testRefitMakesNoCreaseOfAPrintedBandOnAFlatPage() throws {
        let sheet = FoldedSheet(.letter(foldAnglesDeg: []))
        let pts = points(sheet)
        let first = try XCTUnwrap(fitFoldModel(points: pts, toward: eye))
        XCTAssertEqual(first.creases.count, 0)
        let band = [photoCrease(line(sheet, at: 0.10), step: 0.20), photoCrease(line(sheet, at: 0.14), step: 0.20)]
        let r = refitWithLight(first: first, creases: band, points: pts, weights: nil, toward: eye,
                               fold: FoldFitOptions(), options: CreaseLightOptions())
        XCTAssertNil(r.fit)
        XCTAssertEqual(r.added, 0)
        XCTAssertTrue(r.log.contains { $0.contains("taken out again") }, "\(r.log)")
    }

    /// A steep fold stays where depth put it, whatever the light says.
    func testRefitLeavesASteepFoldWhereDepthPutIt() throws {
        let sheet = FoldedSheet(.letter(foldAnglesDeg: [20]))
        let pts = points(sheet)
        let first = try XCTUnwrap(fitFoldModel(points: pts, toward: eye))
        XCTAssertEqual(first.creases.count, 1)
        let off = photoCrease(line(sheet, at: sheet.spec.creasePositions[0] + 0.02), given: 0)
        let r = refitWithLight(first: first, creases: [off], points: pts, weights: nil, toward: eye,
                               fold: FoldFitOptions(), options: CreaseLightOptions())
        XCTAssertNil(r.fit)
        XCTAssertEqual(r.moved, 0)
    }

    /// A jump in the wrong place for a gentle fold: the second fit suits depth worse and
    /// the first stands.
    func testRefitKeepsTheFirstFitWhenDepthDisagrees() throws {
        let sheet = FoldedSheet(.letter(foldAnglesDeg: [5]))
        let pts = points(sheet)
        let first = try XCTUnwrap(fitFoldModel(points: pts, toward: eye))
        XCTAssertEqual(first.creases.count, 1)
        let off = photoCrease(line(sheet, at: sheet.spec.creasePositions[0] + 0.03), given: 0)
        let r = refitWithLight(first: first, creases: [off], points: pts, weights: nil, toward: eye,
                               fold: FoldFitOptions(), options: CreaseLightOptions())
        XCTAssertNil(r.fit)
        XCTAssertTrue(r.log.contains { $0.contains("depth disagrees") }, "\(r.log)")
    }

    /// A fold too flat for depth, with no jump in brightness, is dropped.
    func testRefitDropsAFlatCreaseTheLightDoesNotShow() throws {
        let sheet = FoldedSheet(.letter(foldAnglesDeg: [2.2]))
        let pts = points(sheet)
        let first = try XCTUnwrap(fitFoldModel(points: pts, toward: eye))
        try XCTSkipUnless(first.creases.count == 1, "depth did not find the fold of 2.2 degrees")
        var options = CreaseLightOptions()
        options.rmsSlackMeters = 0.001      // the question here is the rule, not the check on depth
        let unseen = photoCrease((first.creases[0].end0, first.creases[0].end1), given: 0, step: 0)
        let r = refitWithLight(first: first, creases: [unseen], points: pts, weights: nil, toward: eye,
                               fold: FoldFitOptions(), options: options)
        XCTAssertEqual(r.dropped, 1)
        XCTAssertEqual(r.fit?.creases.count, 0)
    }

    // MARK: The whole pipeline

    private func capture(folds: [Double], brightness: [Double]) -> SyntheticCapture {
        var cfg = SyntheticConfig()
        cfg.sheet = .letter(foldAnglesDeg: folds)
        var scene = SyntheticScene.desk()
        scene.panelBrightness = brightness
        cfg.scene = scene
        cfg.tiltDeg = 12; cfg.distance = 0.42; cfg.seed = 5
        cfg.frameCount = 6; cfg.noiseSigma = 0.003
        cfg.stillWidth = 1008; cfg.stillHeight = 756
        return makeSyntheticCapture(cfg)
    }

    private func flatten(_ cap: SyntheticCapture, light: Bool) throws -> FlattenSummary {
        var options = FlattenOptions()
        options.dpi = 100
        options.creasesFromLight = light
        let maps = cap.depthMaps
        let r = try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), stillIndex: 0,
                                   options: options, depth: { maps[$0.index] })
        for l in r.edgeLog where l.contains("by the light") || l.contains("jumps") { print(l) }
        return r.summary
    }

    /// A letter folded in three and pressed nearly flat (1.2°), its middle panel 6%
    /// darker. Depth alone: no three panels. With the light: three, creases near the thirds.
    func testTrifoldPressedFlatIsFoundByTheLight() throws {
        let cap = capture(folds: [1.2, -1.2], brightness: [1.0, 0.94, 1.0])
        let without = try flatten(cap, light: false)
        XCTAssertLessThan(without.panelCount, 3, "depth alone should not find folds of 1.2 degrees")
        let with = try flatten(cap, light: true)
        print("pressed trifold, by the light: \(with.plainWords)")
        XCTAssertEqual(with.panelCount, 3)
        guard with.creases.count == 2 else { return }
        let positions = with.creases.map { $0.positionMM }.sorted()
        // The light is no fine ruler: here it puts one crease 2 mm off and one 5 mm off.
        XCTAssertEqual(positions[0], 93.1, accuracy: 6)
        XCTAssertEqual(positions[1], 186.3, accuracy: 6)
        for c in with.creases { XCTAssertEqual(abs(c.foldAngleDeg), 1.2, accuracy: 0.6) }
        // The page is the same page.
        XCTAssertEqual(try XCTUnwrap(with.pageWidthMM), try XCTUnwrap(without.pageWidthMM), accuracy: 1.0)
        XCTAssertEqual(try XCTUnwrap(with.pageHeightMM), try XCTUnwrap(without.pageHeightMM), accuracy: 1.0)
    }

    /// A flat page with a grey band printed right across it: no crease, light or no light.
    func testFlatPageWithAGreyBandGetsNoCrease() throws {
        let cap = capture(folds: [0, 0], brightness: [1.0, 0.85, 1.0])
        let with = try flatten(cap, light: true)
        print("flat page with a band, by the light: \(with.plainWords)")
        XCTAssertEqual(with.panelCount, 1)
        XCTAssertTrue(with.creases.isEmpty)
    }
}
