# FlattenKit

The math for FlatScan: the flattening the phone app runs, the scorers that
measure it, and `flatscan-analyze`, the command-line tool that analyses and
scores captures. Pure Swift, no dependencies, no Apple-only imports in the
library. It builds and tests on Linux and macOS.

Read `docs/SPEC.md`, `docs/PLAN.md` and `docs/CAPTURE_FORMAT.md` first.
`docs/PLAN.md` says which steps are on in the app and which are off.

There are three targets. `FlattenKit` is the library the app links.
`FlattenEval` holds the scorers for the printed dot target; it is evaluation
only and the app does not link it. `flatscan-analyze` is the tool.

## What is here

`Sources/FlattenKit` — the library.

| File | Job |
|------|-----|
| `Geometry.swift`, `Random.swift` | `Vec3`, `Mat3`, `Mat4`, Jacobi eigen-solver, linear solve, seeded random numbers |
| `Capture.swift` | `capture.json` model and the depth and confidence file loaders |
| `Camera.swift` | Intrinsics, scaling from the reference size, lift and project |
| `Plane.swift` | Least-squares and RANSAC plane fits, residual statistics |
| `PageRegion.swift` | Which depth pixels are the page: a given rectangle, or the dominant surface near the centre |
| `PageEdges.swift` | The page's outline from the photo and the depth together: the photo redrawn from straight above the page's plane, line candidates, the four-sided outline, its check in the unfolded page |
| `FoldModel.swift` | Flat panels at parallel creases, and the unfold map both ways |
| `FoldFit.swift`, `SmoothProfile.swift` | Fit that surface to noisy points and choose the number of panels, or a smooth curve across the bend |
| `Stacking.swift` | Merges a burst into a height field, fine-aligns frames, checks for page motion, noise-against-frames curve |
| `SheetMesh.swift` | The net: a mesh settled on the depth, then on the photo's print lines and the paper's sides; the app flattens through it |
| `CreaseWitness.swift`, `CreaseLayer.swift` | Creases placed by several witnesses, and their shape. Off in the app |
| `CuspHeight.swift` | A crease's cusp height, measured between the capture's photos. Off in the app |
| `ParallaxRelief.swift` | Fine relief from how print shifts between the capture's photos. Off in the app |
| `Image.swift`, `Flatten.swift` | RGB image, bilinear sampling, PPM, the flatten-to-image resampler, and `concurrentBands`, which runs work in bands of rows on every core with the same output as one core |
| `Trim.swift` | Trim to the paper's edge, square the page, snap to a common paper size |
| `Shading.swift`, `SeamLight.swift` | Even the light panel by panel and across fold seams |
| `EdgeStraighten.swift`, `LinePolish.swift` | Move trimmed sides onto straight lines; straighten leftover wobble by the print's own lines |
| `Wrinkles.swift` | Report whether fine wrinkles look to be left |
| `PageLook.swift` | Page looks made from the flattened picture: Original, Clean colour, Greyscale, Black & white |
| `ScanQuality.swift`, `SheetCondition.swift`, `GuidedSweep.swift` | After-scan verdict, flat / bent / crumpled from one frame, and the phone's sweep after the photo (records photos only) |
| `ReadingOrder.swift` | Reading order from line boxes: the pages of a spread, columns, a side panel after the text beside it; tables and forms keep their rows |
| `TextLayout.swift` | Headings, paragraphs, lists, tables and chart labels from where read text sits on the page, column by column |
| `Synthetic.swift` | A virtual folded sheet and LiDAR phone, with known answers; the sheet alone, on a desk, or on a notice board among other sheets |
| `Pipeline.swift` | Steps shared by the report and the app path: load, judge the pose, find the page, bring frames into the page frame |
| `LightMap.swift` | Luminance of every pixel, and the mean light in a window round each |
| `LineScore.swift` | A yardstick for any printed page: how straight and how parallel its lines of print are, and how straight its margin |
| `Analysis.swift` | The whole measurement for one capture, and the report |
| `Spread.swift` | Whether a flattened picture is a bound book's two pages, where the gutter runs, and the two page pictures cut from it |
| `FlattenCapture.swift` | `flattenCapture`, the lean path the phone app runs: one capture and one photo in; the flattened picture, the single-plane picture, numbers and warnings out |

`Sources/FlattenEval/TargetScore.swift` is the other yardstick: it finds the dots
of the printed target (`docs/target`) in a picture and says how far each lies from
where it was printed; it holds the target's geometry and the photo-only baseline.

`Sources/flatscan-analyze` — the command-line tool.

`Tests/FlattenKitTests` — XCTest suite. Everything runs on synthetic data.
`EvaluationIsolationTests` fails if the flattening code refers to the test
sheets or the target.

## Run the tests

On a Mac:

```
swift test
```

On Linux, or anywhere with Docker:

```
docker run --rm -v "$PWD":/pkg -w /pkg swift:6.0-noble swift test
```

CI runs it optimized, `swift test -c release -Xswiftc -enable-testing`, which takes
about two minutes; a debug build takes much longer.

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

Before measuring anything the tool cleans up three things real captures do:

- ARKit can repeat one depth map on consecutive frames. A frame whose depth
  bytes equal the previous kept frame's is dropped, and the report says how
  many were.
- In an ARKit capture, frames whose `trackingState` is not `normal` keep their
  per-frame noise figures but stay out of the stack. The report gives the
  count.
- If the capture says `settings.smoothedDepth` is true, the report opens with
  a line saying its noise figures are not valid. `warnings` from the capture
  are repeated in the report.

It also checks whether the capture can be believed, and says so at the top of
the report and in `report.json`:

- **Implausible tracking** (`poseImplausible`). ARKit can report `normal`
  tracking while the pose runs away; the first real capture, taken on an
  aircraft, moved 3.5 m in 0.5 s. The tool measures the camera path over the
  burst (through positions 0.1 s apart, so tracker jitter does not add up) and,
  above 0.5 m/s (`CaptureLimits.maxPlausibleCameraSpeed`), prints
  "tracking implausible: camera reported moving X m in Y s". The tracked pose
  is then not used: no "stacked with tracked pose" or "fine alignment" result
  is reported, and stacking with tracked pose cannot be assessed for that
  capture. Single-frame results are still reported.
- **Pose-free alignment** (`poseFreeAlignment`, `stackedFitPoseFree`). In that
  case the burst is stacked without pose: each frame is registered to the first
  by the plane of its page pixels in camera space, then fine-aligned, starting
  from no camera motion. On synthetic bursts with ordinary hand shake this gets
  the single-reading scatter and fold angles a good pose gives, and creases to
  about a millimetre. It cannot tell camera motion from page motion or from a
  depth offset that changes between frames, and it does not see sliding in the
  plane of a flat page. Only bursts of three or more frames are stacked.
- **Distance** (`pageDepth`, `distanceUnreliable`). The median page distance
  is reported. Under 25 cm or over 60 cm the report says LiDAR is unreliable
  there and the noise figures are not representative.
- **Depth jumps** (`depthUnstable`). The mean depth of the page region is
  listed per frame with its spread over the burst. A spread over 5 % of the
  distance is flagged as unreliable depth or motion.
- **Frames that could not be measured** (`framesWithoutFigures`). A frame with
  fewer than 50 points on the page has no noise figures and stays out of the
  medians. Such frames used to count as 0 mm, which made the medians read
  0.00 mm when the pose put most frames off the page.

The capture's optional `stats` block and `settings.stillsMode` are read if
present and not used.

Depth files are read in either encoding of the format doc: `Float32` meters
(version 1, no `depthEncoding` key) or `UInt16` units of 0.05 mm (version 2).
`Capture.depthMap` returns meters in both cases, with 0 for "no reading" in
the integer files. `SyntheticCapture.write(to:depthEncoding:)` writes either.

One open question for real captures: how the principal point should scale from
the reference image to the depth map. The format doc scales `cx, cy` by the
plain size ratio, and that is the default. If ARKit measures the principal
point with pixel centres at whole numbers, the right depth-map value differs
by about 0.4 depth pixels (0.8 mm on the page at 35 cm).
`--pixel-center-offset 0.5` switches to that reading (`0` is the default). Run
a real capture both ways and keep the one whose flattened photo lines up with
the creases.

Stills: JPEG is decoded on macOS (ImageIO) and the flattened page is written as
PNG. On Linux only PPM stills can be read, and the output is PPM; a JPEG still
is skipped and the report says so. Depth analysis is the same everywhere.

Run `flatscan-analyze --help` for the remaining options.

## Run what the app runs

```
swift run -c release flatscan-analyze <capture-folder> --lean [--out dir]
```

This calls `flattenCapture` and writes the flattened picture, the single-plane
picture and `flatten.json`, and prints the time per stage. On Linux a JPEG photo
cannot be decoded, so a gradient of the same size stands in; that is enough for
timing.

The tool's defaults are the library's, not the app's: the app also turns on the
net and asks for 300 dpi. To match it, add `--mesh --dpi 300` (and `--paper
letter` when the paper is known).

`flattenCapture` looks for the page's edges in the photo, fits the folds to the
depth readings inside the outline only, and crops both pictures to the page.
`flatten.json` then says the page was found, its size, the paper size if it is
close to a common one, a confidence, and the corners in the photo. When no
outline is found with confidence, the whole surface near the middle of the view
is used as before, and a warning says so.

```
swift run -c release flatscan-analyze <capture-folder> --lean --edge-debug edges.ppm
```

`--edge-debug` writes the picture the edges were looked for in: the photo as
seen from straight above the page's plane, 2 pixels per millimetre, with the
line candidates in colour and the outline in green (red when it was not
trusted). It also prints what the search saw. `--no-edges` turns edge finding
off. `--roi x,y,w,h` (depth pixels) also turns it off: the rectangle is taken
as the page.

### A book's two pages

After flattening, `findSpread` decides whether the picture is a bound book
open at two pages. It looks for one valley fold running the full height
between 35% and 65% of the long side, with paper on both sides, no other
strong fold, and in the picture a quiet band with no print across it where
the two pages meet. It splits only when every sign agrees; when unsure the
picture stays one page. `--lean` then also writes `flattened-page1` and
`flattened-page2` (left, then right) and `spread.json`, and prints the
decision on the `spread:` lines. The whole picture is written as before.
`--spread-off` turns the decision off; `--spread-opt name=value,...` changes
its thresholds for a trial (the names are in `SpreadOptions.set`).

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

`--scene desk` lays the sheet on a wooden desk; `--scene board` hangs it in
front of a notice board with other sheets of paper around and partly behind it
(`--others n`, `--standoff-mm x`). `empty-desk` and `empty-board` are the same
with no page. These are for testing edge finding.

`flatscan-analyze --sweep` prints accuracy tables over many synthetic
conditions. It takes several minutes.

## What the synthetic runs say

These come from `flatscan-analyze --sweep`: a US Letter sheet 35 cm from a
256×192 depth camera, 2 mm and 0.3° of hand shake, eight random seeds per row.
They say what the method does if LiDAR noise looks like the model. Only real
captures say what LiDAR noise looks like.

Two kinds of noise are modelled. *Independent* noise differs at every pixel.
*Correlated* noise is the same noise blurred over about 12 pixels (2 cm on the
page), as if the depth map were filled in from sparse dots, which is how the
sensor works. Both are independent from one frame to the next.

**Letter in thirds, folds of 30°.** Crease error is the largest distance
between a true crease line and the fitted one. Line error is how far a printed
straight line departs from straight after flattening. Median / worst of eight.

| Depth noise | Frames | Crease error (mm) | Fold angle error (°) | Line error (mm) |
|---|---|---|---|---|
| 2 mm independent | 1 | 0.26 / 0.47 | 0.10 / 0.13 | 0.04 / 0.05 |
| 2 mm independent | 60 | 0.07 / 0.09 | 0.01 / 0.02 | 0.01 / 0.01 |
| 5 mm independent | 1 | 0.70 / 1.32 | 0.25 / 0.39 | 0.10 / 0.14 |
| 5 mm independent | 60 | 0.24 / 0.27 | 0.04 / 0.06 | 0.03 / 0.04 |
| 2 mm correlated | 1 | 2.7 / 6.4 | 1.0 / 2.2 | 0.46 / 0.65 |
| 2 mm correlated | 60 | 0.52 / 0.94 | 0.15 / 0.31 | 0.18 / 0.30 |
| 5 mm correlated | 1 | 7.1 / 14.9 | 2.3 / 5.5 | 1.20 / 1.58 |
| 5 mm correlated | 60 | 1.30 / 2.51 | 0.34 / 0.83 | 0.45 / 0.71 |

All 64 runs found three panels.

- The size of the noise matters less than whether neighbouring pixels share
  it. A page covers about 17,000 depth pixels. If each errs on its own, one
  frame already places creases to a millimetre at 5 mm noise. If they err
  together, one frame holds only a few hundred independent readings and is
  good to about a centimetre.
- Stacking 60 frames cuts crease error by three to five times and fold-angle
  error by six or more. The noise of the stacked surface itself falls by
  nearly the full √60 ≈ 7.7 that independent frames allow.

**Tracking error** (3 mm noise, 60 frames; pose error is per frame).

| Pose error | One reading's scatter, tracked → aligned (mm) | Fold angle error, tracked → aligned (°) | Line error, tracked → aligned (mm) |
|---|---|---|---|
| none | 2.81 → 2.80 | 0.02 → 0.02 | 0.01 → 0.02 |
| 1 mm, 0.1° | 2.98 → 2.80 | 0.03 → 0.02 | 0.23 → 0.03 |
| 3 mm, 0.3° | 4.11 → 2.80 | 0.23 → 0.03 | 0.70 → 0.06 |
| 6 mm, 0.6° | 6.55 → 2.80 | 0.89 → 0.04 | 1.22 → 0.10 |

- Tracking error hurts less than expected. Averaging shifted copies of a flat
  panel still gives a flat panel, so the fitted panels barely change. What
  suffers is the creases, which get rounded, and the match between the model
  and the photo: flattened lines bend by about a fifth of the pose error.
- Fine alignment removes nearly all of it. At 6 mm of pose error the stack as
  tracked found the wrong panel count in one run of eight; aligned, none.
- Crease positions in world coordinates still move by the average tracking
  error (0.6 mm at 3 mm). Panel widths, which do not depend on where the
  tracker puts the origin, stay within 0.2 mm.
- In one run with only four frames and correlated noise, fine alignment made
  the stack slightly worse, not better. It needs a real burst to work with.

**Shallow folds.** One crease across the middle of the page. Runs out of eight
that found exactly two panels, one frame | 60 frames. Relief is how far the
crease stands off the line joining the page ends.

| Fold | 2° | 3° | 5° | 8° | 12° | 20° |
|---|---|---|---|---|---|---|
| Relief | 1.2 mm | 1.8 mm | 3.0 mm | 4.9 mm | 7.3 mm | 12.3 mm |
| 2 mm independent | 8 \| 8 | 8 \| 8 | 8 \| 8 | 8 \| 8 | 8 \| 8 | 8 \| 8 |
| 5 mm independent | 8 \| 8 | 8 \| 8 | 8 \| 8 | 8 \| 8 | 8 \| 8 | 8 \| 8 |
| 2 mm correlated | 2 \| 8 | 5 \| 8 | 8 \| 8 | 8 \| 8 | 8 \| 8 | 8 \| 8 |
| 5 mm correlated | 0 \| 7 | 0 \| 7 | 2 \| 7 | 5 \| 7 | 8 \| 7 | 8 \| 7 |

- Folds under 1.5° are ignored by design (`minFoldAngleDeg`).
- With correlated 5 mm noise a single frame misses folds with less than about
  7 mm of relief. Sixty frames find folds down to about 1 mm.
- The 7 in the last row is one seed in which the stack added a false shallow
  crease (1.7° in the 20° case) beside the real one. A flat sheet was reported as one panel in all 64
  runs.

## Score a flattened picture

Two yardsticks put a number on how well a page was flattened, so that two
designs can be compared without squinting.

**The dot target.** Print `docs/target/flatscan-target-letter.pdf` at 100%
("actual size", not "fit to page") on US Letter. Check it with a ruler: from
the first dot to the last is 180 mm across and 240 mm down. If it is not, the
printer scaled it; print again. Then capture it as you would any page: flat,
folded hard, rolled, puckered.

```
swift run -c release flatscan-analyze <capture-folder> --score-target --out <dir>
```

This flattens the capture and scores three pictures of it:

- `flattened`: what the app makes.
- `plain`: the single-plane picture (depth finds the plane, nothing unfolds).
- `photo-only`: the photo with the page's four corners pulled to a rectangle.
  No depth at all; what an ordinary scanning app does.

For each it prints, in millimetres (RMS / median / max over the dots found):

| Column | What it means |
|--------|---------------|
| as it lies | Each dot against the true grid laid on the picture's middle at the picture's stated scale. Everything counts: size, skew, bend. |
| turn+shift+scale | The same after the best turn, shift and one scale. What is left is shape. `scale` is the picture's size against the truth: 1.03 is 3% too big. |
| flat-page fit | The same after the best projective map. A scanner that takes the page for flat can reach this and no further; what is left is the bend that only real flattening removes. |
| rows, cols | How far each row and column of dots is from a straight line. |
| gaps | The narrowest and widest gap between neighbouring dots against 20 mm, in percent, across the page and down it. `scores.json` says where. |

`scores.json` holds all of it and every dot. `target-<picture>.ppm` shows the
dots found (green) and what the flat-page fit leaves, five times its size
(red). The ring and the square on the target tell the scorer which way up the
page is; any quarter turn will do.

**Lines of print.** For a page with no target (a letter, a bill):

```
swift run -c release flatscan-analyze <capture-folder> --score-lines --out <dir>
```

It finds the lines of text and ruled lines of 40 mm or more in the same three
pictures and reports how far they are from straight (mm), how far from
parallel (degrees), and how far the margin, where lines begin one under
another, is from straight. It is the weaker yardstick. It cannot see a page
stretched along its lines, and a crease that runs with the print (a letter
folded in thirds) leaves each line straight; only the margin and the line
directions can show it. Its floor is about 0.05 mm on clean synthetic print
and 0.1 mm on real photos.

To score one picture you already have: `flatscan-analyze --score-image
file.ppm --dpi 150`. To try the target without a printer:
`flatscan-analyze --synthetic --target --fold-angles 30,-30 --out <dir>`,
then score that folder.

What synthetic captures of the target say (Letter in thirds on a desk, phone
42 cm away and tilted 10°, 1512 × 1134 photo, RMS over 130 dots, mm):

| Folds | Picture | As it lies | Turn+shift+scale | Flat-page fit (RMS / max) | Columns bend |
|-------|---------|-----------:|-----------------:|--------------------------:|-------------:|
| flat | flattened | 0.13 | 0.04 | 0.01 / 0.02 | 0.01 |
| | plain | 0.16 | 0.02 | 0.01 / 0.02 | 0.01 |
| | photo-only | 0.51 | 0.25 | 0.01 / 0.02 | 0.01 |
| 4° | flattened | 0.11 | 0.03 | 0.01 / 0.02 | 0.01 |
| | plain | 0.57 | 0.26 | 0.23 / 0.60 | 0.18 |
| | photo-only | 0.67 | 0.47 | 0.23 / 0.61 | 0.18 |
| 30° | flattened | 0.13 | 0.04 | 0.01 / 0.03 | 0.01 |
| | plain | 5.13 | 2.68 | 2.02 / 4.85 | 1.32 |
| | photo-only | 3.13 | 2.39 | 2.02 / 4.85 | 1.33 |
| 60° | flattened | 0.16 | 0.06 | 0.02 / 0.05 | 0.01 |
| | plain | no score: 39 dots placed | | | |
| | photo-only | 16.2 | 11.0 | 5.43 / 14.4 (83 dots) | 2.18 |

The synthetic sheet is an ideal one (flat panels, sharp creases, the model
the flattener fits), so the flattened rows are the floor, not a forecast. The
rows stay straight in every picture because the creases run with them; the
columns show the bend. At 60° the unflattened pictures are bent so far that
the scorer loses its place in the grid (it follows the grid from dot to dot
and gives up on steps more than 6 mm off); fewer than 130 dots found is itself
the verdict.

## Limits to keep in mind

- The numbers above come from a noise model, not from a phone. The model
  assumes depth noise is independent from frame to frame. If ARKit smooths
  depth over time, stacking will gain less than shown. The stacking curve in
  the report measures exactly this on real captures.
- The quick pass fits one set of parallel creases, at most four panels, or a
  smooth curve. The net (`--mesh`) models more, but fine wrinkles are beyond what
  depth can show. A sheet folded both ways is not handled (the cross-fold experiment was removed).
- The outer 6 mm of the page region is left out of every fit, because depth
  noise biases the rim. The flattened image extends the outer panels straight
  to cover it.
- Lens distortion of the still is not corrected.
- The synthetic sheets are ideal ones. A gain on them has often failed to show on
  real scans; see the lessons in `docs/PLAN.md`.
- Depth cannot see a flat page sliding in its own plane, or any page sliding
  along its creases. Fine alignment leaves those directions alone, and the
  page-motion check cannot flag them.
- The ImageIO code path (JPEG in, PNG out) is not compiled on Linux, so the
  Linux test run does not cover it.

## Looking into an outline

Set `FLATSCAN_EDGE_VERBOSE=1` when running `flatscan-analyze --lean --edge-debug`
to print more of the search: every line candidate per side, the twelve best
outlines with the lines they use, and the measured height profile across the
folds beside the fitted one.
