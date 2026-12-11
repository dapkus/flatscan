# FlattenKit

The math for FlatScan, and the tool that measures Phase 0 captures. Pure Swift,
no dependencies, no Apple-only imports in the library. It builds and tests on
Linux and macOS.

Read `docs/SPEC.md`, `docs/PLAN.md` and `docs/CAPTURE_FORMAT.md` first.

## What is here

`Sources/FlattenKit` — the library.

| File | Job |
|------|-----|
| `Geometry.swift`, `Random.swift` | `Vec3`, `Mat3`, `Mat4`, Jacobi eigen-solver, linear solve, seeded random numbers |
| `Capture.swift` | `capture.json` model and the depth and confidence file loaders |
| `Camera.swift` | Intrinsics, scaling from the reference size, lift and project |
| `Plane.swift` | Least-squares and RANSAC plane fits, residual statistics |
| `PageRegion.swift` | Which depth pixels are the page: a given rectangle, or the dominant surface near the centre |
| `FoldModel.swift` | Tier-2 surface (flat panels, parallel creases) and the unfold map both ways |
| `FoldFit.swift` | Fits that surface to noisy points and chooses the number of panels |
| `Stacking.swift` | Merges a burst into a height field, fine-aligns frames, checks for page motion, noise-against-frames curve |
| `Image.swift`, `Flatten.swift` | RGB image, bilinear sampling, PPM, and the flatten-to-image resampler |
| `Synthetic.swift` | A virtual folded sheet and LiDAR phone, with known answers |
| `Analysis.swift` | The whole measurement for one capture, and the report |

`Sources/flatscan-analyze` — the command-line tool.

`Tests/FlattenKitTests` — XCTest suite. Everything runs on synthetic data.

## Run the tests

On a Mac:

```
swift test
```

On Linux, or anywhere with Docker:

```
docker run --rm -v "$PWD":/pkg -w /pkg swift:6.0-noble swift test
```

The suite takes a little over a minute in a debug build.

## Analyze a capture

```
swift run -c release flatscan-analyze <capture-folder> [--roi x,y,w,h] [--out dir]
```

It prints a plain-text report and writes `report.json`, `report.txt` and, when
the capture has a still it can decode, a flattened page image. Output goes to
`<capture-folder>/analysis` unless `--out` says otherwise.

The report holds, per capture:

- noise of each depth frame (against one plane, pixel to pixel, and against
  the stacked model);
- the tier-2 fit from the first frame alone, from the stack as tracked, and
  from the stack after fine alignment: panel count, crease positions, fold
  angles, residual per panel;
- the stacking curve: residual against 1, 2, 4, 8, … frames, with and without
  fine alignment;
- whether the page moved during the burst.

`--roi` is a rectangle in depth pixels of the first frame. Without it the tool
takes the dominant surface near the image centre. Depth alone cannot separate
a page from the desk it lies on, so for a page on a desk either fill the frame
with the page or pass `--roi`.

Stills: JPEG is decoded on macOS (ImageIO) and the flattened page is written as
PNG. On Linux only PPM stills can be read, and the output is PPM; a JPEG still
is skipped and the report says so. Depth analysis is the same everywhere.

Run `flatscan-analyze --help` for the remaining options.

## Make a synthetic capture

```
swift run -c release flatscan-analyze --synthetic --out /tmp/trifold \
    --fold-angles 30,-30 --noise-mm 5 --corr-px 6 --frames 60 \
    --pose-error-mm 1 --pose-error-deg 0.1
swift run -c release flatscan-analyze /tmp/trifold
```

This writes a folder in the capture format (depth files, `capture.json`, a
still) for a US Letter sheet folded as asked, then analyzes it like a real one.
`--corr-px` blurs the depth noise across neighbouring pixels, which is closer
to real LiDAR depth than independent noise. `--move-at` makes the page move
part-way through the burst.

`flatscan-analyze --sweep` prints accuracy tables over many synthetic
conditions. It takes several minutes.

## What the synthetic runs say

SYNTHETIC_FINDINGS

## Limits to keep in mind

- The numbers above come from a noise model, not from a phone. The model
  assumes depth noise is independent from frame to frame. If ARKit smooths
  depth over time, stacking will gain less than shown. The stacking curve in
  the report measures exactly this on real captures.
- Tier 2 only: one set of parallel creases, at most four panels. A sheet
  folded both ways, or a curled one, is approximated by panels.
- The outer 6 mm of the page region is left out of every fit, because depth
  noise biases the rim. The flattened image extends the outer panels straight
  to cover it.
- Lens distortion of the still is not corrected.
- Depth cannot see a flat page sliding in its own plane, or any page sliding
  along its creases. Fine alignment leaves those directions alone, and the
  page-motion check cannot flag them.
- The ImageIO code path (JPEG in, PNG out) is not compiled on Linux, so the
  Linux test run does not cover it.
