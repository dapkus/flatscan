# FlatScan — Build Plan

Read [SPEC.md](SPEC.md) first.

Where this stands (2026-12-14): still Phase 0 by the checklist, with much of
Phases 1 and 2 built around it. The newest measurements are under
[Third round, 2026-12-14](#third-round-2026-12-14). Sections are dated; an
older section is left as written unless a note says otherwise.

## Approach

Prove the hard part before building the app around it. The risk is not the
camera screen or the PDF writer; those are well-trodden. The risk is whether
LiDAR depth is good enough to flatten a folded letter. Phase 0 answers that.

## What "good" means (set 2026-12-14)

The purpose is document and receipt capture. Three aims, in this order:

1. **Readable by eye.** A person must be able to read the picture itself,
   including what OCR cannot: handwriting, signatures, stamps, tables, logos.
2. **Readable by OCR.** The right text and data come out.
3. **Looks like a flat sheet.** Square, straight lines, even white paper.
   This matters too, but only where it costs nothing above.

So the rule for any step: it ships if it makes the page read better, or if it
makes the page look flatter and cleaner **without** reading worse. Reading is
measured with the OCR yardstick (answer keys, character error, key recall)
and by eye on side-by-side crops of the hard spots; looks by millimetre
error, line straightness, paper evenness and the same side-by-sides. A step
must never erase faint ink, cut content, or invent or smear detail. The
untouched photo is always kept beside the scan.

## Architecture

Swift and SwiftUI. Four modules, each a Swift package, so each can be built
and tested alone.

| Module | Job | Depends on |
|--------|-----|------------|
| `FlattenKit` | The math: depth points in, flat page out | Nothing Apple-specific |
| `CaptureKit` | Camera, LiDAR, page detection, auto-capture | AVFoundation, Vision |
| `DocumentKit` | Document model, on-disk storage, export | PDFKit, ImageIO |
| `StorageKit` | Destinations: local, iCloud Drive, Google Drive | FileManager, Drive API |
| App | Screens that tie it together | All of the above |

*As built (2026-12-14):* only `FlattenKit` is a package. Capture, documents,
export and upload all live in the app target, `App/FlatScanCapture`
(`ARKitRecorder.swift`, `ScanJudge.swift`, `DocumentStore.swift`,
`DocumentExporter.swift`, `S3Uploader.swift` and others). `CaptureKit`,
`DocumentKit` and `StorageKit` do not exist yet. Saving goes through the
system's Files picker; there is no Google Drive code. The package also holds
`FlattenEval`, the scorers for the dot target, which the app does not link.

`FlattenKit` is pure Swift with no device dependency. Its tests run on
synthetic pages — a virtual sheet folded in a known way — so the math can be
checked without a phone in hand, and on CI.

### Capture source

Two candidates. Phase 0 tries both and picks one.

| | ARKit | AVFoundation LiDAR Depth Camera |
|---|---|---|
| Phone motion tracking | Built in, every frame | None |
| Depth per frame | 256×192 | Up to 768×576 with a photo |
| Photo | High-resolution stills on request | Full quality, one shot |
| Suits | Stacking a burst | One clean shot |

**Chosen: ARKit.** Stacking works on real captures (see Phase 0 progress).
The reasoning at the outset:  Its depth is coarser per frame, but it reports
where the phone was for every frame, and that is what stacking needs. Sixty
coarse readings, well aligned, should beat one finer reading.

### Stacking a burst

1. **Record.** Depth and pose for every frame, plus a few high-resolution
   stills. First planned as half a second; as built, a scan runs 0.8 to 4 s
   and ends itself (see "Scan until good"), with five photos at most. The
   fixed burst in Manual mode is 0.5, 1 or 2 s.
2. **Align, coarse.** ARKit's pose places each depth frame in a shared 3D
   space.
3. **Align, fine.** ARKit's tracking is good to a few millimeters, which is
   the same size as the folds we want to see. So nudge each frame to fit the
   others, using the page itself as the reference — its outline and printed
   detail in the image, its shape in depth.
4. **Merge.** Combine the aligned points into one surface, discarding
   outliers. Hand shake spreads the samples, so the merged cloud is both
   cleaner and denser than any single frame.
5. **Check.** If frames disagree after alignment, the page moved. Use the
   best single frame instead.
6. **Photo.** Choose the sharpest still. *Built:* each photo's sharpness is
   measured and the sharpest is flattened. Merging several stills was tried
   and not adopted (second round, below).

### Flattening pipeline

1. **Find the page.** Use the photo and the depth together; see
   [Finding the edges](#finding-the-edges).
2. **Lift to 3D.** Turn each depth pixel inside the outline into a point in
   space, using the camera's calibration.
3. **Fit a surface.** Depth is noisy, so fit rather than trust each point.
   - Tier 2: find creases, fit one plane per panel.
   - Tier 3: fit a smooth curved sheet.
   - Tier 4: fit a fine mesh.
   Sharpen crease positions using the photo, where a fold shows as a faint
   line that depth alone would blur.
4. **Unroll.** Lay the surface flat while keeping distances along it
   unchanged. For planes this is a hinge; for a mesh it is a solve that
   minimizes stretch.
5. **Resample.** For each pixel of the flat output, look up where it sat on
   the 3D surface, then where that landed in the photo. Copy the color.
6. **Enhance.** Even out lighting, whiten the paper, sharpen text. See
   [Shadows and shading](#shadows-and-shading).

Steps 2–5 run on the GPU (Metal) once the CPU version is correct. *Not
done: everything runs on the CPU.*

*As built (2026-12-14):* the tiers have run together. The fold fit gives flat
panels or a smooth curve with kinks (`FoldFit.swift`, `SmoothProfile.swift`).
The app then always settles a fine net on the depth and the photo and
flattens through it (`SheetMesh.swift`); the library's own default leaves the
net off, and the app switches it on. After resampling come the trim
(`Trim.swift`), the shading (`Shading.swift`) and a straightening by the
print's own lines (`LinePolish.swift`). The app asks for 300 dpi.

### Finding the edges

Neither sensor is enough alone.

| | Photo | LiDAR |
|---|---|---|
| Sharpness | Fine: a fraction of a millimeter | Coarse: about 1.5 mm per dot at 35 cm, and blurred at edges |
| White page on a white desk | Fails | Works, if the page lifts off the desk |
| Shadows, print, clutter | Mislead it | Ignores them |
| Flat page on a flat desk | Works, given contrast | Fails: paper has no height |
| Fingers on the page | Hard to tell from the page | Easy: they stand above it |

So each does what it is good at:

1. **Depth finds the page roughly.** The page is the surface near the middle
   of the view. Its border is where depth steps down to the desk or the
   surface changes direction. This gives a band a few dots wide that must
   contain the true edge.
2. **The photo finds the edge exactly.** Search only inside that band for the
   strongest line. The band keeps the search from locking onto a shadow, a
   printed box, or the desk's edge.
3. **The flat shape checks both.** A folded page has a bent outline in the
   photo, so a four-corner detector is the wrong tool. But unrolled, the page
   must be a rectangle, and LiDAR gives its true size, so it should match a
   standard sheet. Fit the rectangle in the flat page, not in the photo. If
   the unrolled outline is not a rectangle, the surface fit is wrong; fix the
   surface and try again.
4. **Kinks mark creases.** Where the outline bends in the photo, a crease
   meets the edge. This locates creases more sharply than depth can.
5. **Stack.** Edge evidence from every frame in the burst is combined, as
   depth is.

When one sensor has nothing to say, the other carries on: photo alone for a
flat page on a contrasting desk, depth alone for a lifted page with no
contrast. When both fail, the user drags the corners.

Phase 0 records what this needs — depth, a preview image per depth frame, and
full stills — so the test set can be used to try it. Phase 0's own analysis
uses a simpler depth-only region, which is enough to measure noise and folds.

**Built so far** (`PageEdges.swift`, used by `flattenCapture`):

- Depth gives the plane near the middle of the view. The photo is redrawn as
  seen from straight above that plane, 1 pixel per millimeter, with each point
  put where the depth map says the surface is. Seen this way a folded page is
  still a rectangle, only shorter across the folds. So the four sides can be
  looked for as straight lines before any fold is fitted.
- The outline is the best four lines around the center. Sides are scored by
  edge pixels along them, one paper color inside, another outside. Depth
  confirms a side where it steps down, and stands in for the photo where white
  paper lies over white paper. Depth never places a side.
- The fold model is fitted to the depth readings inside the outline only. Each
  side is then found again in the unrolled page, in the full photo.
- The outline is dropped, and the old depth-only region used with a warning,
  when it is not a rectangle once unrolled, when the depth inside it does not
  fit one folded sheet, or when the page seems to go on beyond a side.
- Both pictures are cropped to the page. `flatten.json` gives the page's size,
  the paper size if it is close to a common one, a confidence, and the corners
  in the photo.
- The picture is turned square to the page's sides, the way up nearest the
  photo's. With no page found it keeps the photo's own orientation.

On synthetic pages on a desk or a crowded notice board, flat or with one to
three folds, the corners come out within 1 mm. On the four notice-board
captures of 2026-12-11, three flyers are outlined and one falls back.

**Not built yet:**

- Kinks in the outline are not used to locate creases (item 4).
- Edge evidence is not stacked over the burst (item 5). One photo and one
  depth reading are used.
- An edge that is white on white with no depth step is not found. If the page
  has strong printed lines the search falls back; it does not guess.
- A page overlapped by other sheets, or a wavy page, often falls back.
- A page that is not a rectangle (a torn corner, tear-off tabs) gets the
  rectangle around it.
- Lens distortion is not corrected.
- A side of the page at the rim of the photo used to pull the outline onto
  the table; fixed 2026-12-12. One capture (`154210`) still has a side
  placed inside the page.
- The user cannot yet drag the corners when the search fails.

### Shadows and shading

Two different things darken a page, and they need different cures.

- **Shading** is a panel turned from the light. It is smooth across a panel
  and changes at each crease. The fold model gives every panel's tilt, so
  the shading can be predicted and divided out.
- **Shadows** are cast by the phone, a hand, or a raised fold. They have
  edges and can fall anywhere.

Paper helps: most of a page is blank and one color. Estimate how bright the
blank paper appears at each point, ignoring the ink, and divide the photo by
that. Shading and soft shadows both go. Hard shadow edges need more care, so
that text crossing one is not smeared.

The better cure is to avoid the shadow. Because flattening corrects for
angle, the page can be shot from slightly to one side, where the phone and
hand no longer stand between the light and the paper. The capture screen can
say so when it sees a shadow near the middle of the page. The cost of an
angle is detail: the far edge of the page covers fewer pixels and may be
softer, so a small angle is the aim.

## Phases

### Phase 0 — Feasibility spike

*Goal: learn whether LiDAR can do this. Throwaway code is fine.*

- Bare app that records bursts to disk two ways: ARKit (depth, pose, stills)
  and AVFoundation (photo with depth), each with calibration.
- Capture a test set: flat page, tri-fold letter, half-fold, curled page,
  wrinkled page. Several distances and lighting conditions.
- Offline, measure: how large is depth noise against fold height? How well do
  fitted planes match the true fold angles?
- Measure stacking: noise against number of frames, with ARKit pose alone and
  with fine alignment. Compare the stacked result with one AVFoundation shot.
- Prototype tier-2 flattening on the captured data.

#### Progress

Code, written in the cloud session:

- [x] Capture format defined ([CAPTURE_FORMAT.md](CAPTURE_FORMAT.md))
- [x] Capture app written (`App/`); compiles on CI
- [x] `FlattenKit` tier-2 math and analysis tool written, tests pass on Linux
  (`Packages/FlattenKit/`)
- [x] CI builds the app and runs the tests on macOS

On the phone (through TestFlight; no Mac is needed to build):

- [x] Capture app builds and runs on a LiDAR iPhone. A GitHub workflow
  builds, signs and uploads each version to TestFlight. (The scheduled
  release train is merged but not yet in effect. See the third round.)
- [x] The app flattens on the phone and shows the result beside the plain
  version.
- [x] Captures reach the analysis three ways: a copy to an iCloud Drive
  folder, an upload to a private S3 bucket whose files expire after a week
  (the bucket and upload key are built into the TestFlight build), and the
  share sheet.
- [x] Real captures kept as test cases, 26 so far, in a private repository
  with the analyser's pictures and an index of what each one shows.
- [ ] Test set complete. Have: flat sheets, tri-folds lying flat, one tented
  tri-fold, flyers on a notice board. Missing: half-fold, curled, wrinkled.
  (As of 2026-12-13. Since then the dot target and the reading yardstick
  have added half folds, curls, zigzags and crumpled sheets, and the third
  round has tri-folded and crumpled test sheets. No count is kept here.)
- [x] Noise and stacking measured; capture source chosen (ARKit). See below.
- [ ] Tri-fold flattened from real data. One tented letter comes out as a
  readable rectangle, but with wavy edges at the creases, panels of uneven
  brightness and some blur. Not yet at the exit test. (2026-12-14: a
  tri-folded test sheet now comes out within 1.47 mm RMS, but short at each
  crease. See the third round.)
- [ ] Go or no-go decided

#### What the real captures have shown (to 2026-12-13)

- **Stacking works.** One depth reading is noisy by about 2 mm. A stack of
  30–120 fits a folded sheet to 0.5–1.2 mm on a table.
- **Tracking is good enough.** ARKit's phone positions line the readings up;
  the fine alignment moves them by under a millimeter.
- **Apple smooths the depth.** There are a few hundred true laser dots; the
  rest is filled in from the photo. A scene holds only some 120–160
  independent readings. Sharp creases are rounded off.
- **A letter lying open on a table is nearly flat.** Its creases bend by
  under 2° to about 10°, a few millimeters of height. Depth finds the larger
  ones. What the eye sees as a fold there is shading, not shape, so
  flattening alone does not remove it. Shading removal is the cure.
- **Edge finding carries the result.** Without it the whole table is taken
  for the page. With it, most pages are outlined within a few millimeters.
  Known misses are listed under "Finding the edges".
- **Size is not yet trustworthy.** Letter pages read from 268 to 293 mm
  long; the spec asks for 2%. The cause is not found.
- **Too close fails.** Under about 20 cm the depth jumps and the page is cut
  off. The app warns, in inches and centimeters.

**Exit test:** a tri-fold letter comes out with straight text lines across
both folds. If it passes, proceed. If it fails, fall back to one of:
(a) a longer, deliberate sweep over the page, merged the same way;
(b) lean on the photo — text lines and page edges — with depth as a guide;
(c) a learned dewarping model with depth as an extra input.

### Phase 1 — Core scanner (v1)

- `FlattenKit` tiers 1–2, with synthetic-page tests.
- Burst capture and stacking, using whichever source Phase 0 chose.
- Capture screen: live outline, steadiness cue, auto-capture, shutter.
- [x] Background flattening queue; page strip; rescan, delete, reorder.
  (Written 2026-12-14. Reorder is by buttons and by the document screen's
  list, not by dragging in the strip. Used on a phone since: the third
  round's 14 pages came from a PDF the app exported.)
- Enhancement modes and lighting cleanup. *Still missing: no colour, grey or
  black-and-white choice per page or per document.*
- Edge finding from photo and depth together.
- Manual edge adjustment. *Still missing: a page whose outline is wrong can
  only be rescanned.*
- Developer mode: keep raw bursts, export a page as a test case, debug
  overlay. Built from the Phase 0 capture code, which is therefore kept, not
  thrown away.
- [x] Document library and on-disk format. (Written 2026-12-14. Since then:
  select several documents, share their PDFs or delete them, #4.)
- [x] Export PDF and JPEG, and the text. Save through the Files picker
  (local, iCloud Drive, Google Drive). Share sheet for the PDF. *Still
  missing: PNG; sharing JPEGs or text; choosing a page size.*

**Exit test:** scan a ten-page stack of folded mail and save it as one PDF to
iCloud Drive in under a minute.

#### Scan until good (asked 2026-12-14)

A fixed 2 s burst is wrong both ways: too long for a flat page held
steady, too short for a shaky hand. The scan should end itself when it has
what it needs, keep going while it does not (up to about 4 s), and tell the
user what it is waiting for.

Checked live, each a light on the screen:

- **Page found**: an outline holds for several frames.
- **Sharp photo**: at least one still taken while the phone was nearly
  still (gyro rate and pose change during the exposure) and in focus.
- **Depth settled**: enough confident depth frames over the page.
- **Second view** (when the page is not flat): two more photos at least
  6 mm to the side, for crease sharpening.
- **Light**: not too dark; no large blown-out patch.

Cues are one short line at a time: "hold steady", "tilt a little", "move
closer", "more light". A ring fills as the lights come on; a tick and a
haptic tap end the scan. At the time limit the scan ends with what it has
and the verdict says what was missing. The sharpest still becomes the page
photo, not the first.

*Built 2026-12-14; shipped in build 29.* Two modes, switchable at any time:
**Scan** (the above) and **Manual** (every setting by hand; the fixed burst
or a self-ending scan with its limit varied). Every scan is kept and
uploaded in both, with a `scan` block in `capture.json` for tuning. Not yet
as designed: "page found" is depth in the middle of the view, not an
outline; "sharp" is estimated from motion, not focus; a bent page holds the
scan for a second view for 2 s only, unless "Sharpen creases" is on. All
thresholds are guesses. See `docs/DEVELOPING.md`.

*Feedback redesigned 2026-12-14, after build 29.* The
first user of the lights did not know the phone had to be still, and found
the lights and ring hard to read. In Norman's terms: the lights showed the
system's insides, not the user's goal; nothing on screen pointed at the page;
the instruction came only after the tap; the ring mapped to nothing the hand
does. Scan mode now has: the page's outline drawn on the page (Vision
document segmentation, generic, screen only); one large instruction, shown
before the tap ("Hold still, then tap"); a ring that fills while the phone is
held still and drains when it moves; a frozen frame with a tick at a good
end; and at the time limit one plain sentence with Retake and Keep. The
lights, now labelled, remain in Manual mode and under Details. "Page found"
is now the outline, with depth as the fallback. An optional "Start by itself
when the page is still" is off by default. Every scan is still kept and
uploaded, whatever the user chooses.

*Since then, same day:* each photo's sharpness is measured from its edges and
the scan ends once a sharp photo of the whole page is in hand; cues ask the
user to fill the frame from no nearer than 25 cm. The third round's scans
show what still gets through: a sheet saved as two partial pages, a page
saved upside down, a blurred page accepted. Warnings for these are in
progress on the `capture-guidance` branch.

*After the scan: how it was shot (2026-12-14; untried on a phone).* Fourteen
test pages showed four ways a poor capture got a "good": hard side light on
crumpled paper, a soft photo, a sheet that ran off the photo and came out as
two part pages, and print left bent. The verdict now looks at how the page was
shot as well as how it flattened (`ScanQuality.swift`), and the result screen
lists each as a warning:

- **Whole page in view.** A corner of the outline beyond the photo's border
  (by 1% of its size): retake. A corner within 1% of the border: check.
- **Sharp photo.** The phone's own measure of the chosen photo (edge width,
  `capture.json`): over 3.0 pixels retake, over 2.4 check. With no measure, a
  motion smear over 4 pixels: check. These are the capture screen's limits;
  in between it lets the motion estimate pass a photo, the verdict does not.
- **Light.** Hard side light: 40% of the blank paper shaded off its
  surroundings and the strong tenth by 5% or more (the wrinkle report's
  numbers). Flat and folded pages read 5–16% and about 1%; crumpled pages in
  ordinary light 54–63% and 4%; in hard side light 72% and 6–7%. Glare: 4% of
  the page in the photo blown out. Both: check.
- **Wrinkles left.** The wrinkle report's "likely" (shaded and print bent),
  unless the picture was ironed since: check.

All limits are first guesses from flattened pages, not from the phone. Not
done: a live warning for hard light (the live picture's shading has not been
measured on a phone), and asking for more side views of a crumpled page (the
other photos are only used when "Sharpen creases" is on, and the scan waits
for them then).

### Phase 2 — Harder paper, better files (v2)

- Tier 3 flattening. *Built early: a smooth curve in the fold fit, and the
  net.*
- Text recognition and searchable PDF. Use Vision's document recognition,
  which returns paragraphs, lists and tables rather than loose lines, and
  write Markdown from it. Check the current API before building. A first
  trial goes into the capture app early, as a Text tab on the flatten
  result, because it costs little and recognized text is a second measure of
  flattening: straighter pages read better. *Built: the Text tab, the
  searchable PDF and a plain-text export, on Vision's line reader
  (`VNRecognizeTextRequest`). Not built: document recognition, structure,
  Markdown. Structure is in progress on the `text-structure` branch.*
- HEIC, TIFF, plain-text export. *Plain text is built.*
- Direct Google Drive sign-in, default folder, auto-upload.
- Naming rules, default destination.
- Post-capture edit: rotate, crop, re-enhance, flattened/original toggle.
  *Built: rotate, and the page stood the way its print reads by itself (a v3
  item in the spec). The result screen shows flattened, plain and photo.*
- Move the pipeline to Metal if speed targets are missed.

### Phase 3 — Parity (v3)

- Tier 4 flattening.
- The rest of the v3 list in the spec, ordered by how often you reach for
  each. Decide the order after living with v2.

### Phase 4 — Ship (only if we decide to release)

Until then the app is for personal use, installed through TestFlight.

- Accessibility pass, localization hooks, App Store assets, privacy labels.
- TestFlight round with other people's mail.
- Licences before any paid release: UVDoc's code and weights are MIT, but
  its training data carries third-party terms (DTD textures, Doc3D
  sources). Check those terms, or retrain on clean data. Do the same for
  any model added later.

## Testing

- **Math:** synthetic folded and curved sheets with known answers. Assert
  flatness and stretch error.
- **Real captures:** the Phase 0 test set becomes a regression suite, and
  developer mode adds to it whenever a scan goes wrong. Each
  change to the pipeline is scored against it: text-line straightness, and
  characters recognized correctly.
- **App:** UI tests for the capture → rescan → export loop. *None written.*
- **Test sheets** (added 2026-12-14): four printed sheets, carried in the
  app, with their answers in `docs/target/v2`. `tools/sheets` scores shape
  on sheets A and C and the straightness of outlines; `tools/read_score.py`
  scores reading; `tools/judge` compares variants blind. The app must not
  know the sheets; `EvaluationIsolationTests` checks it.

## What needs a Mac and a phone

The app must run on a LiDAR iPhone; the simulator has no camera or depth
sensor. It is built by Xcode on a GitHub runner and installed through
TestFlight, so no Mac is needed at hand. A Mac helps for one thing: decoding
JPEG photos in the analyser (Linux reads PPM only). `FlattenKit` and `DocumentKit` logic can be written
and tested anywhere Swift runs.

## Risks

| Risk | Likelihood | Response |
|------|-----------|----------|
| Depth too coarse or noisy for shallow folds | Medium | Stacking is the first answer; Phase 0 measures it; fallbacks listed above |
| Tracking error blurs the stack | Medium | Fine alignment against the page; measured in Phase 0 |
| Page moves during the burst | Medium | Detect disagreement, use best single frame |
| Minimum LiDAR range forces a distant, softer photo | Medium | Use the 48 MP sensor; test the range in Phase 0 |
| Glossy paper confuses LiDAR | Low–medium | Detect bad depth, fall back to four-corner |
| Tier 4 flattening is slow | Medium | Coarse mesh first, Metal later |
| Google Drive app verification delays | Low | Files picker covers v1 |

## Measured with the dot target (2026-12-13)

Dot error after turn, shift and scale; RMS / worst, in mm. "Chain" is our
flattened picture, given a 4% white border, then passed through UVDoc (a
pretrained dewarping model; 0.1–0.2 s on a Mac CPU). The model's pictures and
scores are in the private captures repo under `experiments/uvdoc`.

| Sheet | Default | Net (`--mesh`) | Net + `--parallax` | Chain |
|---|---|---|---|---|
| Flat (145344) | 0.48 / 0.95 | 0.34 / 0.73 | 0.31 / 0.61 | 0.48 / 1.56 |
| Half fold (140630) | 2.15 / 5.95 | 1.97 / 5.56 | 0.95 / 1.78 | 0.90 / 1.66 |
| Ridge (145939) | 1.86 / 4.37 | 2.12 / 6.60 | 1.20 / 4.32 | 1.08 / 2.98 |
| Crumpled (141302) | 3.18 / 10.34 | 1.78 / 5.33 | 1.58 / 2.86 | 0.99 / 2.54 |
| Crumpled (141311) | 2.91 / 9.46 | 1.93 / 5.84 | 1.81 / 5.93 | 1.30 / 3.23 |
| Crumpled (150036) | 2.69 / 8.54 | 1.99 / 4.56 | 1.81 / 3.26 | 1.12 / 2.95 |

What this says:

- A flat sheet sets the floor: 0.3–0.5 mm.
- Depth misses most of a sharp gutter (85–95% on the half fold). Parallax
  between the capture's five photos gets it back; 2–3 cm of hand motion is enough.
- Depth cannot see wrinkles. The model can, and works best after our own
  flattening has removed the broad shape and set the scale.
- The model harms a page that is already flat, fails on an uncropped photo, and
  needs the white border. It must be gated on wrinkles being left.
- The dots read about 5% small on every scan, flat ones included, and the page
  about 2% big: likely the print is at 95% and depth reads 2% big. Unverified
  until the target is measured with a ruler.

Next for this line: a gate (the net's residual or the line scorer), then the
model in the app through Core ML, after checking its licence.

## The reading yardstick (2026-12-14)

Apple Vision on every case at 300 dpi; 27 captures of 7 documents have
answer keys read by eye (private test repo, `experiments/ocr`). Character
error %, lower is better; "key recall" is exact reads of amounts, dates
and IDs.

| Pages | Raw photo | Default | Net | Net + UVDoc |
|---|---|---|---|---|
| Flat (14) | 0.2–0.3 | same | same | same |
| Curled (5) | 1.18 | 2.87 | 1.16 | 1.03 |
| Zigzag (3) | 1.98 | – | 0.80 | 0.68 |
| Crumpled receipts (2) | 9.4 | 15.0 | 8.4 | 10.6–13.4 |
| Handwriting (2) | 29–33 | same | same | 42 |
| All (26) | 3.87 | 4.39 | 3.49 | 4.71 |

- Flattening does not matter on flat pages. On curls and folds the net
  helps, mostly on numbers (key recall 83–86 → 90–91%).
- The old default (no net) reads worse than the raw photo on curls.
- Parallax adds nothing measurable by reading. UVDoc is a wash: off.
- What fails, in order: tiny print, blur at capture, Vision dropping whole
  lines at random (rereading at 0.9× moves receipts by 5–15 points), the
  outline cutting a curled corner (083806), sloped lines on tight curls.
  No shadow or glare failures in this set.

So the work that pays: resolution and sharpness at capture, reading each
page more than once and merging, and never cutting content.

## Tried 2026-12-14 (judged by reading)

- **Fine evening of light and white point** (`--even-light`, off by default).
  Nine real captures, Tesseract at 300 dpi: confidently read words 1488 →
  1547 (+4%), mean confidence unchanged; better on 7, worse on 2. Too small
  and mixed to ship. The shading step we already ship does the real work
  (1233 → 1488), but it cost reading on one receipt (083208: 205 → 160
  words). That needs a look.
- **Crease-aware net** (after You, Matsushita and Sinha's multiview folded
  documents). Works on clean synthetic folds (0.22 → 0.07 mm) and changes
  nothing on real captures: within ±0.05 mm on the dot target, mixed on mail.
  The net already lets creases through; depth data is the limit. Not merged;
  commit 36a258d is kept in a worktree. Side finding: the net's eight
  settling rounds are not converged, and more rounds swing results both ways.
- **Scan until good** shipped in build 29. First two real scans: one never
  met "steady" in 4 s, the next ended in 0.5 s with one photo. Thresholds
  need tuning.

## Blind judge, first run (2026-12-14)

A reader who did not know which copy was which compared 68 panels from
nine real captures: the plain photo, the shipped shading, and shading
plus even-light.

| Copy | Reads best | Ties | Looks (1–5) | Stain or shadow flags |
|---|---|---|---|---|
| Plain photo | 1 | 57 | 2.30 | 51 |
| Shipped shading | 0 | 57 | 2.90 | 20 |
| Plus even-light | 0 | 57 | 2.90 | 22 |

Shading makes the page look cleaner and costs the reader nothing.
Even-light adds nothing a reader sees; it stays off. The judge also
caught the cut address block on 083806 in all three copies — the outline
fault, not a lighting one.

Distance: the main camera sees about 1.375 × distance across its long
side, so paper gets about 300 dpi at 25 cm, 250 at 30 cm, 215 at 35 cm.
25 cm is the nearest the lens and depth sensor work. Rule for the cues:
fill the frame, no nearer than 25 cm.

## Tried 2026-12-14, second round

- **Combining a scan's photos.** Picking the sharpest photo is what
  matters: within one burst single photos read from 3% to 75% error, and
  the sharpest was best or near it each time. A sharpness-weighted merge
  added little (mean 7.5% → 7.2% over five captures) for 12–27 s a page.
  Not adopted; `--stack-dump` and `tools/stack_merge.py` remain for later.
- **Shading on receipts.** The loss seen earlier was one noisy reading;
  over twelve it vanishes. One real fault fixed: paper brighter than paper
  white was cut at 255; it is now squeezed in under white (`softWhite`).
- **Net settling.** On curls the photo rounds never settle. Taking back a
  step that raises the cost calms the net (worst stretch 9% → 2%) but
  shows no gain in reading or accuracy. Kept on a side branch (`6f47a6e`).
- **Small print.** Apple's reader shrinks a big page by width, so 4–6 pt
  print reads badly. Reading each block of small lines alone fixes it
  (Mac: receipts 6.0 → 2.5% and 8.2 → 6.2%). In the app from build 34.
- **Outside models (Mac).** UVDoc, best of four turns with a keep rule,
  is the best looks candidate and safe for reading. DocRes is not safe:
  it crops text, bends rows, and takes 33 s a page.
- **Scoring lesson.** One Tesseract reading of a receipt is worth ±5
  points. `tools/read_score.py` now takes five readings and holds one
  turn per page.

## Third round, 2026-12-14

### Merged to `main`, by pull request

- **#2 Page screen.** The arrows under a document's page now turn pages;
  they used to move the page within the document. Swipe between pages. Page
  and result screens open full screen, so pinch-to-zoom is not taken by a
  sheet's swipe-to-close.
- **#3 Camera screen.** Label, paper, notes and test sheets fold behind one
  "Label and paper" row. The label only tags captures for testing; nothing
  in the flattening reads it.
- **#4 Documents list.** Select several, then share their PDFs or delete
  them.
- **#5 Launch.** A drawn scene after Abbott's *Flatland* instead of a blank
  white screen: a still picture for the system's launch screen, then the app
  draws and animates the same scene.
- **#9 Launch.** The app's name, a line saying what it is for, and "Built by
  Pete Dapkus and Claude" on that screen.
- **#6 `tools/sheets`.** Python scorers for sheet A (ChArUco corners), sheet
  C (dense speckle displacement) and outline straightness, with a first run,
  below.
- **#7 CI.** A release train: the TestFlight workflow looks at `main` twice
  an hour and builds only if `main` has moved since the last
  `testflight/N` tag. And an Auto-merge workflow that asks GitHub to squash
  a pull request in once its checks pass.

**The release train is not yet in effect.** It needs three settings on
GitHub that are not made: `main` as the default branch (it is still the
session branch `claude/sleepy-cerf-efr527`), "Allow auto-merge" switched on,
and a rule on `main` that requires the three CI checks. GitHub runs a
schedule from the default branch only, so until then the train does not run
from `main`. No `testflight/N` tag exists yet.
`docs/DEVELOPING.md` describes the train as it will be, not as it is.

What went wrong, for the record: with those settings absent there were no
required checks to wait for, so the Auto-merge workflow merged its own pull
request (#7) at once, untested by CI. A guard that makes the workflow do
nothing unless `main` is protected and auto-merge is allowed is in pull
request #8, open and not merged at the time of writing.

### Measured with the sheet scorers

The first full run: 14 flattened test pages from one exported PDF, print
scale 0.954. The table is in `tools/sheets/README.md`. Error is after a
turn, shift and scale; "local" is after a fit over 30 mm, the wrinkle part
alone.

- **Fine wrinkle error is small on most pages:** 0.15–0.3 mm local RMS.
- **Tri-folded sheet A:** 1.47 mm RMS, 3.25 mm worst over the whole page.
  Rows beside each crease are 8.3–9.1 mm apart where 9.54 mm is true. Paper
  is lost at the creases.
- **Crumpled sheet C, five scans:** 0.85 to 3.12 mm RMS (worst points 2.9 to
  12.8 mm). Three have patches 5–10 mm out.
- **Outlines:** 0.6–0.8 mm RMS off a rectangle on three of the four folded
  pages (2.5 on the fourth), and 0.9–3.8 mm on the crumpled ones.
- **Paper white:** on crumpled pages it runs from about 175 to 255 where a
  flat page holds 239–247, with clipped highlights.
- **Reading, by Tesseract, not by the app's reader:** the letter (sheet B)
  reads at 1.7% character error folded and 30% crumpled.
- **The text export has no structure:** no tables, headings or paragraphs.

Capture problems seen in the same run: a crumpled sheet captured as two
partial pages, one page saved upside down, one blurred page accepted.

The paper-white and Tesseract figures, and the count of pages with patches,
are from the day's working notes; the scorers in `tools/sheets` do not
produce them.

What this says: folds are close, and the error left on them is at the
creases and the edges. Crumpled paper is where flattening, light and reading
all fail together.

### In progress, on branches

Not merged. No results yet.

| Branch | Aim |
|---|---|
| `edge-straightening` | Pin the outline to a rectangle |
| `crease-length` | The paper lost at creases |
| `text-structure` | Headings, paragraphs, lists and tables in the text export |
| `capture-guidance` | Warnings for hard side light, blur, and a page not wholly in view |
| `crease-shadows` | Take out crease shadows without erasing faint print |

### Proposed only

Nothing new this round. Older proposals stand where they are written: the
gate for UVDoc, the quick pass, the trust model, and the leads from
published work under "Next step".

### Working method

One branch and one git worktree per change, merged to `main` by pull request
after CI. Before today all work went straight onto a session branch,
`claude/sleepy-cerf-efr527`, which is still the repository's default branch.

## Paper lost at creases (2026-12-14)

A tri-fold on the printed squares came out with the rows beside each crease
8.3–9.1 mm apart where the panels read 9.5–10: paper eaten at the crease,
3 mm at one and under 2 mm at the other, and the panels stretched to make
up the page. Synthetic sheets show the same thing (`CreaseLengthTests`):
marks every 10 mm down a letter whose creases stand as 60° ridges, the
paper rolling up to each over 3 cm, come out 9.0–9.5 mm apart beside the
ridge, 1.5–1.7 mm short at each crease.

Three things eat the paper, measured apart:

- **Our own smoothing, most of it.** With depth as sharp as the paper the
  quick pass still lost 1.5–1.7 mm. The curve picks one smoothing for the
  whole page (waves of 6 cm here), which is too stiff for paper that
  steepens toward its crease: it read the 60° ridge as 30°.
- **The net cutting the corner.** A string of the net across a crease was
  as long as the paper under it, so a node's width of paper took the
  straight line: 0.1–0.15 mm at a 30° fold, more at a sharper one. Where
  the net has no print near, it is also held to the quick pass's surface
  and repeats its loss.
- **The sensor's smoothing, which is not got back.** Depth smoothed over
  about 9 mm (the synthetic `depthSmoothingRadius` 2) adds 0.2 mm to the
  loss, over 16 mm 0.5 mm; and what is left after the fix below is mostly
  the sensor's.

Changed (on by default; `--flank 0` and `--mesh-opt creasestrings=0` give
the old behaviour):

- Beside each crease the curve keeps sharp, between 8 and 30 mm from it,
  the curve may follow waves of 15 mm, but only to steepen toward the
  crease. A vertex that would bend with the crease (which is what a
  rounded-off crease looks like) is held as before.
- A string of the net across a crease is the chord of the fold.

| Puckered thirds, mm short at each crease | Before | After |
|---|---|---|
| Sharp depth, quick pass | 1.66, 1.52 | 0.49, 0.38 |
| Sharp depth, net | 1.50, 1.40 | 0.51, 0.40 |
| Sharp depth, net free of the quick pass (a printed page) | 0.80, 0.84 | 0.53, 0.46 |
| Depth smoothed over 9 mm, quick pass | 1.85, 1.71 | 1.05, 0.95 |
| Depth smoothed over 9 mm, free net | 1.27, 1.19 | 1.07, 0.95 |
| Depth smoothed over 16 mm, quick pass | 2.14, 1.99 | 1.71, 1.60 |
| Depth smoothed over 16 mm, free net | 1.82, 1.69 | 1.69, 1.56 |

Flat panels at sharp creases lose nothing either way (under 0.05 mm), and
smoothed ones are as they were (0.25–0.3 mm at 16 mm).

Tried and dropped:

- **Fitting each side from clear of the crease and carrying it straight
  on to where the sides meet.** Right for flat panels (0.25 → 0 mm) and
  wrong for paper that rolls up to its crease, which is what real letters
  do: the straight line misses the steep part (1.66 → 2.47 mm).
- **Fitting the curve through the sensor's smoothing** (the shape which,
  smoothed by a given width, gives the depth read). With the right width
  it gets up to half the loss back; with one too large it makes paper up
  (6 mm assumed where there was none: 2.3–2.8 mm added at each crease). The
  sensor's width is not measured, and the free net pulls the result back
  onto the rounded depth. Needs the width measured on real captures first.

Not verified on a real capture: the raw captures were not at hand. On a
printed page the net is free, so the gain there is the smaller one in the
table, and the sensor's share stays. The same sheet should be scored
again with and without `--flank 0`. If the creases still read short, the
next thing to try is the paper's own size: on the synthetic sheet the net
sees the page 2.4 mm short of Letter across the folds, and only holds its
shape at the scale it has.

## Straight sheet edges, and a seam on a curled letter (2026-12-15)

Measured on the 52 dev captures with `tools/eval_loop.py` (Tesseract), against
`main` at c10439c. "Outline" is the edge straightening's own measure: how far,
RMS, the trimmed edge lies from the picture's straight side, over every side
whose edge was seen clearly (`EdgeStraightenReport.outlineMM`).

**Why the straight-piece trim cost reading.** The pieces cut bare bumps back,
and the page's corners were then read from the cut edge. So the squaring map,
the page's measured size and its snap to the paper size all moved: 28 of the 52
pictures came out a different size (one across sheet by 3 % each way, which also
cleared its scale flag and put its print 0.43 mm further off), placement on the
across sheets rose 0.13 mm, and a zigzag letter read 1.1 points worse. Nothing
printed was cut; the whole page was moved. Now the corners come from the edge
as found (`TrimSide.asFound`) and the pieces only decide what is painted. With
that, placement is the same on every sheet. One more fault followed: paper the
pieces cut back was found again as overhang and the picture padded for it
(8 pages); overhang is now followed from the edge as found. Fixed, the pieces
hardly change the outline (it moves the edge in, away from the picture's side),
so the option stays off.

**Edge straightening, on.** Unguarded (as merged in PR 14), it took the outline
from 0.5 to 2.9 mm down to 0.1 to 1.4 mm on 49 pages and changed no reading or
placement beyond noise. But where the trim had left table or shadow just inside
the edge (a notch at a fold, a curled bit) the shift spread it along the side:
on one folded sheet a notch of table at a fold came out twice as tall. A hold
that looked 12 mm in held nearly every side (print, shading); one that held
stretches 3 mm in and moved the rest bent the side at each hold, and a receipt
and a handwritten page read worse. As shipped, a side with anything but bare
paper within 3 mm inside its edge, at more than 3 % of its stations, is left as
it is; the other sides are moved. It moved sides on 34 of the 52 pages (outline
for example 2.50 to 1.13 mm, 1.83 to 0.92, 1.18 to 0.53, 0.51 to 0.14); no
group's placement or reading changed beyond noise. The folded sheets whose
sides show shadow along the edge are mostly held, so their edges are as before.

**The seam on a curled letter.** On a curled letter whose depth shows no fold,
the seam search (SeamLight.swift) looks both ways, and found three lines across
the page, parallel to its long side, with steps of 3.5 to 5.5 %: the curl's
shading and print set in columns, not folds (the letter's real folds run the
other way). Followed station by station they wandered 6 to 9 mm with the print.
Evening them scaled bands up to 5 cm wide by up to 13 %, lightening faint grey
print in some (up to 7 to 9 levels) and darkening it in others. The app's
reader misread 0.24 % to 0.92 % on that page. Two more curled letters with no
fold had the same kind of lines (3.9 to 6.3 %); folds on the test sheets step
9 to 60 %. Now a page with no crease in the model needs a step of 8 %
(`ShadingOptions.seamStepUnfolded`); pages with a crease are unchanged. With
Tesseract the three curled letters read as without seams: one 9.9 to 8.1 %
misread, two lost 4 and 10 points of numbers read (within their group's noise).

## Next step

Still Phase 0. This list was written on 2026-12-13 and predates the three
rounds of 2026-12-14; of its numbered steps, the Text tab (6) is built, and
the target scans (1) have been overtaken by the v2 test sheets. The work
now under way is listed under "In progress, on branches" above.

Done since the last list (to 2026-12-13, builds 19 to 24):

- Outline follows the paper's edge; the picture is squared and scaled to the
  named paper size. Shading is evened panel by panel.
- A verdict (good, check, retake) shows after each scan.
- Bursts taken with the phone moving are stacked. Before, phone motion was
  taken for page motion and all but one reading was dropped.
- A page may bend smoothly, with sharp creases where the data shows them.
- Two yardsticks: a printed dot-grid target (`docs/target/`) with a scorer,
  and a text-line straightness score. See `docs/DEVELOPING.md`.
- Defaults: 2 s burst, all stills.

What the measurements showed:

- **Page shape no longer limits folded mail.** Flat panels were within half
  a millimeter; the smooth curve changes real letters by a quarter
  millimeter. It matters for rolls and curls, tested only on synthetic
  sheets so far.
- **Puckers beside a crease are real** (ridges 4–5.5 mm, flanks curving over
  3 cm) and depth resolves them, but they add only 0.25 mm of paper length.
- **Motion steadies, it does not sharpen.** A moving stack cuts noise from
  0.13–0.20 mm to 0.01–0.07 mm and removes the 1 mm patch errors of a single
  reading. Creases stay 5–14 mm wide: the sensor's blur is the limit.
- **Photo parallax from previews is not yet usable.** Relief of 1–2 cm shows;
  precision is 2–3 mm of height, limited by pose error, not pixels.
- **Text lines cannot judge flattening on tri-folds.** Creases run with the
  print, so lines stay straight unflattened. Only the dot target can tell
  flattened from plain from photo-only.
- **Prompt Depth Anything** sharpens ridges the LiDAR already sees, does not
  help near-flat creases, and bows flat cards. Not adopted.
- **Brightness creases in the fold fit** moved geometry by 1.2 mm at most.
  Off by default.

In order:

1. Scan the printed target: flat, hard zigzag, diagonal fold, rolled,
   puckered; indoors and in daylight. Score flattened against plain and
   photo-only. This settles what depth buys and whether size error is a
   fixed gain.
2. Make the outline stable. Pixel noise of one level flips one page between
   259 and 280 mm; two more wobble. Any change must lower that count.
3. Find why page sizes read 5–8% big in daylight (needs step 1).
4. Small cards and tented cards. Retake at 30–40 cm; then make the finder
   prefer a card to the table it stands on.
5. Capture real rolled, curled and book pages.
6. Try the Text tab. Apple's `RecognizeDocumentsRequest` returns paragraphs,
   lists and tables, but needs iOS 26; older systems get plain lines.
7. Decide go or no-go against the exit test.

Capture by motion, not by the clock (idea, waiting on step 1): watch the
phone's path during the burst, flag motion fast enough to blur, and end the
capture when there is enough. Since motion does not sharpen creases, the
case for "enough motion" is weak; the blur warning stands on its own.

Two passes (see the spec). Built so far: a verdict (good, check, retake, with
a reason) from numbers the flatten already has, shown on the result screen.
To build: show it on the capture screen straight after the shutter; a quick
pass that skips shading, trim and the plain picture; a queue that runs the
fine pass in the background and when methods change.

Later, with a hundred or more captures labelled with their true paper size:
fit a small model (logistic regression or a tree) on numbers already in the
summary, to decide when to trust the shape. Compare it with the two-knob
rule on held-out captures and keep the better.

Leads from published work, not yet tried: text-line straightness as a cue
for flat creases; a mesh relaxed to keep distances, for curl and wrinkles;
Prompt Depth Anything to sharpen the depth map offline.

## Decisions, 2026-12-14 (the owner's)

- **Processing runs after the scan, in the background.** Many seconds a page is fine. Flat and folded pages should still finish in a few seconds; a hard page may take 15–20.
- **A poor result is flagged quietly.** A small mark on that page's thumbnail; tap it to see why and rescan. The app does not stop a batch to ask.
- **The slow sweep is asked for only on a rescan.** The first scan of any page is always quick. If the result is poor and the user rescans, the app may then ask for a slow slide of the phone.
- **Export waits.** Sharing shows "Finishing N pages…" and then proceeds with the finished versions; it does not export a rough version first.
- **Retake is the safety net.** After its best effort the app says plainly when a page is still poor; the user keeps it or scans again. The untouched photo is always kept.
- **There is a limit, and the app should say so.** Paper the camera cannot see cannot be flattened. Past that point the cue is to smooth the page by hand and scan again. A wider arc round the page is a possible later step, not a present goal.
- **Flattening in the cloud** may be discussed later; nothing built now should stand in its way.
- **Code is not reviewed by the owner.** Tests, the evaluation loop, and a second reader stand in; changes that could harm a page go in switched off until real scans prove them. Questions of trade-off and function still go to the owner.
