# FlatScan history

A dated log of what was tried, what worked, what failed and why. It was
moved out of [PLAN.md](PLAN.md), which holds what is true now. Entries are
compressed; the numbers are the ones the plan gave at the time. Ideas that
failed or were dropped are marked **Dropped** or **Off**, with the reason.

Case numbers such as 143550 are times of day on the captures (private
repository). Sheets A to D are the printed test sheets in
`docs/target/v2`. "Tesseract" figures come from the Linux scorer; "app reader"
figures from Apple Vision on a Mac. The two are not comparable.

## 2026-12-11: spec, plan and first code

- Product spec and build plan written. Capture format defined
  ([CAPTURE_FORMAT.md](CAPTURE_FORMAT.md)). A bare Phase 0 capture app and CI
  written. `FlattenKit` begun: fold fitting, unfolding, stacking, tested on
  synthetic folded sheets.
- **Approach.** Prove the hard part first. The risk was never the camera
  screen or the PDF writer. It was whether LiDAR depth can flatten a folded
  letter.
- **Capture source.** Two candidates: ARKit (256 x 192 depth per frame, the
  phone's pose for every frame, stills on request) and the AVFoundation
  LiDAR depth camera (up to 768 x 576 depth with one photo, no pose).
  Chosen: ARKit. Its depth is coarser, but stacking needs the pose: sixty
  coarse readings, well aligned, should beat one finer reading.
- **Stacking plan.** Record depth and pose for every frame, plus a few
  stills (first planned as half a second). Place frames by ARKit's pose.
  Nudge each to fit the others, using the page itself (ARKit's few
  millimeters of error equal the folds sought). Merge, discarding outliers.
  If frames still disagree, the page moved: use the best single frame. Pick
  the sharpest still.
- **Flattening plan.** Find the page; lift depth pixels to 3D; fit a surface
  (tier 2 planes per panel, tier 3 smooth sheet, tier 4 fine mesh); unroll
  keeping distances; resample the photo; enhance. Steps 2 to 5 were to move
  to Metal once correct. Not done: everything runs on the CPU.
- **Edge-finding plan.** Photo is sharp but fooled by shadows, print and
  white on white. LiDAR is coarse (about 1.5 mm per dot at 35 cm) but ignores
  print and sees fingers. So: depth finds the page roughly (a band a few dots
  wide), the photo finds the edge exactly inside that band, and the unrolled
  shape must be a rectangle of standard size (fit it in the flat page, not
  the photo). Kinks in the outline mark creases. Edge evidence is stacked over
  the burst. When both fail the user drags the corners.
- **Shading plan.** Two things darken a page: shading (a panel turned from
  the light; smooth, changes at a crease, predictable from the fold model)
  and shadows (cast by phone, hand or fold; have edges). Paper is mostly blank
  and one colour, so estimate the blank paper's brightness at each point,
  ignoring ink, and divide it out. Better still, avoid the shadow: shoot from
  a slight angle, since flattening corrects for angle.
- **Phases.** 0 feasibility spike (capture app, test set, noise and stacking
  measures, tier-2 prototype); 1 core scanner; 2 harder paper and better
  files; 3 parity with leading apps; 4 ship, only if decided. Phase 0 exit
  test: a tri-fold letter comes out with straight text lines across both
  folds. If it fails, fall back to (a) a longer deliberate sweep merged the
  same way, (b) lean on the photo (text lines, page edges) with depth as a
  guide, or (c) a learned dewarping model with depth as input. Phase 1 exit
  test: scan a ten-page stack of folded mail and save it as one PDF to iCloud
  Drive in under a minute.
- **Risks listed at the start.** Depth too coarse for shallow folds (medium;
  stack, fallbacks above). Tracking error blurs the stack (medium; fine
  alignment). Page moves during the burst (medium; detect, use the best single
  frame). Minimum LiDAR range forces a soft photo (medium; 48 MP sensor).
  Glossy paper confuses LiDAR (low to medium; detect bad depth, fall back to
  four corners). Tier 4 slow (medium; coarse mesh, Metal later). Google Drive
  app verification delays (low; Files picker covers v1).

## 2026-12-12: first builds on a phone

- TestFlight builds worked. The app flattened on the phone and showed the
  result beside the plain version. Captures reached the analysis three ways:
  a copy to an iCloud folder, an upload to a private S3 bucket with a one-week
  expiry, and the share sheet.
- **Edge finding built** (`PageEdges.swift`). Depth gives the plane near the
  middle of the view. The photo is redrawn as seen from straight above that
  plane, 1 pixel per millimeter, each point put where depth says the surface
  is. A folded page is then still a rectangle, only shorter across the folds,
  so four straight sides can be looked for before any fold is fitted. Sides are
  scored by edge pixels with one paper colour inside and another outside.
  Depth confirms a side where it steps down and stands in for the photo where
  white lies on white. Depth never places a side. The fold model is fitted to
  depth inside the outline only, and each side is found again in the unrolled
  page. The outline is dropped, with a warning, when it is not a rectangle
  once unrolled, when depth inside it does not fit one folded sheet, or when
  the page seems to go on past a side. Both pictures are cropped to the page;
  `flatten.json` gives size, paper name, confidence and corners; the picture is
  turned square to the page's sides.
- **Result.** On synthetic pages (desk or crowded notice board, flat or one to
  three folds) corners came out within 1 mm. Of four real notice-board
  captures of 12-11, three flyers were outlined and one fell back.
- **Known gaps then.** Kinks in the outline did not locate creases. Edge
  evidence was not stacked over the burst. White on white with no depth step
  was not found. Overlapped or wavy pages often fell back. A page that is not
  a rectangle got the rectangle around it. Lens distortion was not corrected.
  A side at the rim of the photo pulled the outline onto the table (fixed
  12-12; one capture, 154210, still had a side inside the page). The user could
  not drag corners. Most of these still stand; see the plan.

## 2026-12-13: what the first real captures showed

Phase 0 checklist at the time: capture format, capture app, FlattenKit
tier 2, CI, phone builds, flattening on the phone, upload paths and 26 kept
captures were done. A complete test set (half-fold, curled, wrinkled missing),
a flattened real tri-fold at the exit test, and the go or no-go were not.

- **Stacking works.** One depth reading is noisy by about 2 mm. A stack of
  30 to 120 fits a folded sheet to 0.5 to 1.2 mm on a table.
- **Tracking is good enough.** ARKit's positions line the readings up; the
  fine alignment moves them by under a millimeter.
- **Apple smooths the depth.** A few hundred true laser dots; the rest is
  filled in from the photo. A scene holds some 120 to 160 independent
  readings. Sharp creases are rounded off.
- **A letter lying open on a table is nearly flat.** Creases bend by under 2
  to about 10 degrees, a few millimeters of height. Depth finds the larger
  ones. What the eye sees as a fold there is shading, not shape, so
  flattening alone does not remove it.
- **Edge finding carries the result.** Without it the table is taken for the
  page.
- **Letter pages read from 268 to 293 mm long** (spec: 2%). Cause not found
  then.
- **Too close fails.** Under about 20 cm depth jumps and the page is cut off.
- **Builds 14 to 24** added: outline follows the paper's edge, picture
  squared and scaled to the named paper size; shading evened panel by panel;
  a verdict (good, check, retake) after each scan; bursts taken with the phone
  moving are stacked (before, phone motion was taken for page motion and all
  but one reading was dropped); a smooth curve in the fold fit, with sharp
  creases where the data shows them; two yardsticks (printed dot target with a
  scorer, and a text-line straightness score); default 2 s burst, all stills.
- **Measurements of that day.**
  - Page shape no longer limits folded mail: flat panels were within half a
    millimeter; the smooth curve changes real letters by a quarter millimeter.
    It matters for rolls and curls (tested on synthetic sheets only).
  - Puckers beside a crease are real (ridges 4 to 5.5 mm, flanks curving over
    3 cm) and depth resolves them, but they add only 0.25 mm of paper length.
  - Motion steadies, it does not sharpen. A moving stack cuts noise from 0.13
    to 0.20 mm down to 0.01 to 0.07 mm and removes the 1 mm patch errors of a
    single reading. Creases stay 5 to 14 mm wide; the sensor's blur is the
    limit.
  - Photo parallax from the small preview frames was not usable: relief of 1
    to 2 cm shows, but precision is 2 to 3 mm of height, limited by pose
    error, not pixels.
  - Text lines cannot judge flattening on tri-folds: creases run with the
    print, so lines stay straight unflattened. Only the dot target tells
    flattened from plain from photo-only.
  - **Dropped.** Prompt Depth Anything: it sharpens ridges LiDAR already sees,
    does not help near-flat creases, and bows flat cards.
  - **Tried and removed.** Brightness creases in the fold fit (`CreaseLight`): moved
    geometry by 1.2 mm at most, made the picture no squarer, and put some
    creases at the edge of print.
- **Next-step list written that day** (overtaken since): scan the printed
  target in several shapes and light; make the outline stable (pixel noise of
  one level flipped one page between 259 and 280 mm); find why pages read 5 to
  8% big in daylight; small and tented cards; real rolled and book pages; try
  the Text tab; decide go or no-go. Also proposed: capture by motion, not by
  the clock (weak, since motion does not sharpen creases; the blur warning
  stands alone); a quick pass and a background fine pass (the spec's "two
  passes"); and, with a hundred or more captures labelled with true paper
  size, a small model on numbers already in the summary to decide when to
  trust the shape. Leads from published work, not tried: text-line
  straightness as a cue for flat creases; a mesh relaxed to keep distances;
  Prompt Depth Anything offline.

### The dot target, 2026-12-13

Dot error after turn, shift and scale; RMS / worst, mm. "Chain" is our
flattened picture, given a 4% white border, then passed through UVDoc (a
pretrained dewarping model; 0.1 to 0.2 s on a Mac CPU).

| Sheet | Default | Net (`--mesh`) | Net + `--parallax` | Chain |
|---|---|---|---|---|
| Flat (145344) | 0.48 / 0.95 | 0.34 / 0.73 | 0.31 / 0.61 | 0.48 / 1.56 |
| Half fold (140630) | 2.15 / 5.95 | 1.97 / 5.56 | 0.95 / 1.78 | 0.90 / 1.66 |
| Ridge (145939) | 1.86 / 4.37 | 2.12 / 6.60 | 1.20 / 4.32 | 1.08 / 2.98 |
| Crumpled (141302) | 3.18 / 10.34 | 1.78 / 5.33 | 1.58 / 2.86 | 0.99 / 2.54 |
| Crumpled (141311) | 2.91 / 9.46 | 1.93 / 5.84 | 1.81 / 5.93 | 1.30 / 3.23 |
| Crumpled (150036) | 2.69 / 8.54 | 1.99 / 4.56 | 1.81 / 3.26 | 1.12 / 2.95 |

- A flat sheet sets the floor: 0.3 to 0.5 mm.
- Depth misses most of a sharp gutter (85 to 95% on the half fold). Parallax
  between the capture's five photos gets it back; 2 to 3 cm of hand motion is
  enough.
- Depth cannot see wrinkles. The model can, and works best after our own
  flattening has removed the broad shape and set the scale.
- The model harms a page that is already flat, fails on an uncropped photo and
  needs the white border, so it must be gated on wrinkles being left.
- The dots read about 5% small on every scan, flat ones included, and the page
  about 2% big. Likely the print is at 95% and depth reads 2% big. (Later runs
  of the sheet scorers used a print scale of 0.954.)

## 2026-12-14: the reading yardstick and the first trials

### The reading yardstick

Apple Vision on every case at 300 dpi; 27 captures of 7 documents have answer
keys read by eye. Character error %, lower is better. "Key recall" is exact
reads of amounts, dates and IDs.

| Pages | Raw photo | Default | Net | Net + UVDoc |
|---|---|---|---|---|
| Flat (14) | 0.2 to 0.3 | same | same | same |
| Curled (5) | 1.18 | 2.87 | 1.16 | 1.03 |
| Zigzag (3) | 1.98 | – | 0.80 | 0.68 |
| Crumpled receipts (2) | 9.4 | 15.0 | 8.4 | 10.6 to 13.4 |
| Handwriting (2) | 29 to 33 | same | same | 42 |
| All (26) | 3.87 | 4.39 | 3.49 | 4.71 |

- Flattening does not matter on flat pages. On curls and folds the net helps,
  mostly on numbers (key recall 83 to 86 up to 90 to 91%).
- The old default (no net) reads worse than the raw photo on curls. This is why
  the app always uses the net.
- **Off.** Parallax: adds nothing measurable by reading. UVDoc: a wash.
- What fails, in order: tiny print, blur at capture, Vision dropping whole
  lines at random (rereading at 0.9x moves receipts by 5 to 15 points), the
  outline cutting a curled corner (083806), sloped lines on tight curls. No
  shadow or glare failures in this set.
- So the work that pays: resolution and sharpness at capture, reading each
  page more than once and merging, and never cutting content.

### Tried, judged by reading

- **Tried and removed.** Fine evening of light and white point (`EvenLight`). Nine real
  captures, Tesseract at 300 dpi: confidently read words 1488 to 1547 (+4%),
  mean confidence unchanged; better on 7, worse on 2. Too small and mixed.
  The shading step we ship does the real work (1233 to 1488 words) but cost
  reading on one receipt (083208: 205 to 160 words); later shown to be one
  noisy reading (see the second round).
- **Tried and removed (2026-12-15).** Crease shadows (`CreaseShadows.swift`, `--crease-shadows`,
  Python prototype `tools/crease_shadows`). Judged on the full dev set: 2 cases better, 2
  worse, 56 unchanged; crumpled numbers read fell 1.6 points; no group clearly better.
  Code, tests, flag and prototype deleted.
- **Dropped.** Crease-aware net (after You, Matsushita and Sinha's multiview
  folded documents). Works on clean synthetic folds (0.22 to 0.07 mm) and
  changes nothing on real captures: within 0.05 mm on the dot target, mixed on
  mail. The net already lets creases through; depth data is the limit.
  Commit 36a258d was kept in a worktree. Side finding: the net's eight
  settling rounds are not converged, and more rounds swing results both ways.
- **Scan until good** shipped in build 29. First two real scans: one never met
  "steady" in 4 s, the next ended in 0.5 s with one photo. Thresholds needed
  tuning.

### Scan until good, and its screen

A fixed 2 s burst is wrong both ways: too long for a flat page held steady,
too short for a shaky hand. Design: the scan ends itself when it has what it
needs, keeps going while it does not (up to about 4 s), and says what it
waits for. Five live checks (page found, sharp photo, depth settled, second
view when the page is not flat, light), one short cue at a time ("hold
steady", "tilt a little", "move closer", "more light"), and the sharpest still
becomes the page photo. Built as two modes, Scan and Manual, with a `scan`
block in `capture.json` for tuning.

First design: five lights and a ring that counted them. The first user did not
know the phone had to be still and found the lights hard to read. In Norman's
terms the lights showed the system's insides, nothing pointed at the page, the
instruction came only after the tap, and the ring mapped to nothing the hand
does. Redesign (after build 29): the page's outline drawn on the page (Vision
document segmentation, screen only), one large instruction before the tap
("Hold still, then tap"), a ring that fills while the phone is held still and
drains when it moves, a frozen frame with a tick at a good end, and at the
time limit one plain sentence with Retake and Keep. "Page found" became the
outline, with depth as fallback. An optional "Start by itself when the page is
still" is off by default.

Same day: each photo's sharpness is measured from its edges and the scan ends
once a sharp photo of the whole page is in hand; cues ask the user to fill the
frame from no nearer than 25 cm. A scan runs 0.8 to 4 s (the loosened steady
limit is 4 px).

Distance rule, from the lens: the main camera sees about 1.375 x distance
across its long side, so paper gets about 300 dpi at 25 cm, 250 at 30 cm, 215
at 35 cm. 25 cm is the nearest the lens and depth sensor work.

### After-scan checks (14 December, untried on a phone)

Fourteen test pages showed four ways a poor capture got a "good": hard side
light on crumpled paper, a soft photo, a sheet that ran off the photo and came
out as two part pages, and print left bent. The verdict (`ScanQuality.swift`)
now also judges how the page was shot:

- Whole page in view: a corner of the outline beyond the photo's border (by
  1%): retake; within 1%: check.
- Sharp photo: edge width over 3.0 px retake, over 2.4 check; with no measure,
  a motion smear over 4 px: check.
- Light: hard side light is 40% of the blank paper shaded off its surroundings
  and the strong tenth by 5% or more. Flat and folded pages read 5 to 16% and
  about 1%; crumpled pages in ordinary light 54 to 63% and 4%; in hard side
  light 72% and 6 to 7%. Glare: 4% of the page blown out. Both: check.
- Wrinkles left: the wrinkle report's "likely" (shaded and print bent),
  unless the picture was ironed since: check.

All limits were first guesses from flattened pages, not from a phone. Later
(PR 23) the checks were calmed: a corner counts only when off the photo or
within 2 px of its border (retake); glare is a hot spot (the largest patch of
touching blown blocks, at least 1% of the page, on paper that is otherwise 230
or darker); hard light and wrinkles are advice only and never change the
verdict. A quiet page mark (fine, look, poor with one plain sentence; red only
for part of the page outside the photo, a blurred photo, or a failed
flattening) shows as a dot on the thumbnail, with the reason and "Scan again"
on the page. Nothing blocks a batch or an export.

### Blind judge, first run

A reader who did not know which copy was which compared 68 panels from nine
real captures: the plain photo, the shipped shading, and shading plus
even-light.

| Copy | Reads best | Ties | Looks (1 to 5) | Stain or shadow flags |
|---|---|---|---|---|
| Plain photo | 1 | 57 | 2.30 | 51 |
| Shipped shading | 0 | 57 | 2.90 | 20 |
| Plus even-light | 0 | 57 | 2.90 | 22 |

Shading makes the page look cleaner and costs the reader nothing. Even-light
adds nothing a reader sees; it stays off. The judge also caught the cut
address block on 083806 in all three copies: the outline fault, not lighting.

### Second round of trials

- **Dropped.** Combining a scan's photos. Picking the sharpest photo is what
  matters: within one burst single photos read from 3% to 75% error, and the
  sharpest was best or near it each time. A sharpness-weighted merge added
  little (mean 7.5% to 7.2% over five captures) for 12 to 27 s a page.
  The dump option and merge script written for it are not in the repository.
- Shading on receipts. The loss seen earlier was one noisy reading; over
  twelve it vanishes. One real fault fixed: paper brighter than paper white
  was cut at 255; it is now squeezed in under white (`softWhite`).
- **Dropped.** Net settling by taking back steps that raise the cost. On
  curls the photo rounds never settle. It calmed the net (worst stretch 9% to
  2%) but showed no gain in reading or accuracy. Kept on a side branch
  (`6f47a6e`).
- Small print. Apple's reader shrinks a big page by width, so 4 to 6 pt print
  reads badly. Reading each block of small lines alone fixes it (Mac: receipts
  6.0 to 2.5% and 8.2 to 6.2%). In the app from build 34.
- Outside models (Mac). UVDoc, best of four turns with a keep rule, is the
  best looks candidate and safe for reading. DocRes is not safe: it crops
  text, bends rows and takes 33 s a page.
- Scoring lesson. One Tesseract reading of a receipt is worth plus or minus 5
  points. `tools/read_score.py` takes five readings and holds one turn per
  page.

### Third round: pull requests and the first sheet scorers

Merged by pull request: the page screen (arrows turn pages, swipe, pinch to
zoom, #2); a tidier camera screen with a "Label and paper" row (#3); selecting
several documents to share or delete (#4); a launch scene after Abbott's
*Flatland* (#5), then the app's name, purpose and credit on it (#9); the sheet
scorers in `tools/sheets` (#6); the TestFlight release train and an Auto-merge
workflow (#7).

**The release train incident.** The train needed GitHub settings that were not
made: `main` as the default branch, "Allow auto-merge", and a rule requiring
the three CI checks. With no required checks, Auto-merge merged its own pull
request (#7) at once, untested by CI. A guard (#8) makes the workflow do
nothing unless `main` is protected and auto-merge is allowed. Later (#26): a
scheduled run starts from the default branch, which here is a session branch,
so builds 42 to 45 had sent that branch's tip, not `main`. Both checkouts now
name `main` on a scheduled run. Builds up to 56 had been sent by 12-15.

**First full run of the sheet scorers** (14 flattened test pages from one
exported PDF, print scale 0.954; table in `tools/sheets/README.md`):

- Fine wrinkle error is small on most pages: 0.15 to 0.3 mm local RMS.
- Tri-folded sheet A: 1.47 mm RMS, 3.25 mm worst over the whole page. Rows
  beside each crease are 8.3 to 9.1 mm apart where 9.54 mm is true. Paper is
  lost at the creases.
- Crumpled sheet C, five scans: 0.85 to 3.12 mm RMS (worst points 2.9 to 12.8
  mm). Three have patches 5 to 10 mm out.
- Outlines: 0.6 to 0.8 mm RMS off a rectangle on three of four folded pages
  (2.5 on the fourth), and 0.9 to 3.8 mm on the crumpled ones.
- Paper white on crumpled pages runs from about 175 to 255 where a flat page
  holds 239 to 247, with clipped highlights.
- Reading by Tesseract: the letter (sheet B) reads at 1.7% character error
  folded and 30% crumpled.
- The text export had no structure.
- Capture problems seen: a crumpled sheet captured as two partial pages, one
  page saved upside down, one blurred page accepted.
- The paper-white and Tesseract figures and the patch count came from working
  notes, not the scorers.
- What it said: folds are close, and the error left on them is at the creases
  and the edges. Crumpled paper is where flattening, light and reading all
  fail together.

Five branches were then started: `edge-straightening`, `crease-length`,
`text-structure`, `capture-guidance`, `crease-shadows`. All were later merged
(see below). Working method from then: one branch and one git worktree per
change, merged to `main` by pull request after CI. Before this, all work went
straight onto a session branch.

### Paper lost at creases (14 December)

A tri-fold on the printed squares came out with the rows beside each crease
8.3 to 9.1 mm apart where the panels read 9.5 to 10: paper eaten at the
crease, 3 mm at one and under 2 mm at the other, the panels stretched to make
up the page. Synthetic sheets (`CreaseLengthTests`): marks every 10 mm down a
letter whose creases stand as 60 degree ridges, the paper rolling up to each
over 3 cm, came out 9.0 to 9.5 mm apart beside the ridge, 1.5 to 1.7 mm short
at each crease.

Three causes, measured apart:

- Our own smoothing, most of it. The curve picks one smoothing for the page
  (waves of 6 cm), too stiff for paper that steepens toward its crease: it
  read the 60 degree ridge as 30.
- The net cutting the corner. A string across a crease was as long as the
  paper under it, so a node's width of paper took the straight line: 0.1 to
  0.15 mm at 30 degrees.
- The sensor's smoothing, not got back. Depth smoothed over about 9 mm adds
  0.2 mm to the loss, over 16 mm 0.5 mm.

Change (written to be on by default; `--flank 15` and
`--mesh-opt creasestrings=1` are how it is switched on now): beside each
crease the curve may follow waves of 15 mm, but only to steepen toward the
crease; a string across a crease is the chord of the fold.

| Puckered thirds, mm short at each crease | Before | After |
|---|---|---|
| Sharp depth, quick pass | 1.66, 1.52 | 0.49, 0.38 |
| Sharp depth, net | 1.50, 1.40 | 0.51, 0.40 |
| Sharp depth, net free of the quick pass | 0.80, 0.84 | 0.53, 0.46 |
| Depth smoothed over 9 mm, quick pass | 1.85, 1.71 | 1.05, 0.95 |
| Depth smoothed over 9 mm, free net | 1.27, 1.19 | 1.07, 0.95 |
| Depth smoothed over 16 mm, quick pass | 2.14, 1.99 | 1.71, 1.60 |
| Depth smoothed over 16 mm, free net | 1.82, 1.69 | 1.69, 1.56 |

Flat panels at sharp creases lost nothing either way (under 0.05 mm).

**Dropped.** Fitting each side from clear of the crease and carrying it
straight on to where the sides meet: right for flat panels (0.25 to 0 mm),
wrong for paper that rolls up to its crease, which real letters do (1.66 to
2.47 mm). Fitting the curve through the sensor's smoothing: with the right
width it gets up to half the loss back; with one too large it makes paper up
(6 mm assumed where there was none: 2.3 to 2.8 mm added at each crease), and
the sensor's width was never measured.

**Verdict on real scans (PR 25).** Scored on real folded sheets with the
phone's decoding and the app's reader, the change left the shortfall at the
folds (steps 2.1 to 3.3 mm before, 2.4 to 3.2 after), made a thirds-folded page
that was already too large larger (311.6 to 314.4 mm; placement 2.84 to 3.07
mm), and handwriting misread rose from 22.3% to 30.4%. **Off** since: the
code and tests stay. Later work (PR 32) explained why: a blurred hinge loses
only about 0.2 mm of length; the loss is a 4 to 6 mm notch at the crease that
depth does not show at all.

### Decisions of 14 December

The owner's decisions are kept in [PLAN.md](PLAN.md) as standing rules.

## 2026-12-14 to 15: pull requests 10 to 40

Documents and tools:

- README and licence (#10, #11: PolyForm Strict). Plan and spec brought up to
  date.
- **PR 12 and 23** after-scan checks and quiet page mark (above).
- **PR 13 text structure.** A geometry-only layout reader (`TextLayout.swift`)
  finds tables, headings, paragraphs and lists from the boxes of the read
  lines and writes Markdown or aligned plain text; unsure, it leaves a plain
  line. Opt-in: the Text tab opens on Lines; "Save text as Markdown" carries
  the layout. Fixtures were Tesseract boxes, thresholds untuned against
  Vision. Not done: pages in two or more columns of running text.
- **PR 14 edge straightening, first form.** A short-reach warp pins a wavy
  outline to straight sides: at most 2.5 mm, fading out over 12 mm. On 14
  finished pages the prototype took outline wander from 0.8 to 1.9 mm down to
  0.13 to 0.44 mm on 9 folded or crumpled cases, with geometry and reading
  unchanged. Carrying the correction deeper into the page made print worse
  and was not shipped. Prototype and numbers in `tools/edge_straighten`.
- **PR 16 whole folded sheets, fold ridges, storage.** The outline no longer
  stops at a fold; the snap to paper size is bounded so it cannot stretch a
  page that is not that size. Where traced print shows depth missed a ridge,
  the net is raised there (rules beside a fold run straighter). A scan that
  cannot start or save says why; the app warns under 500 MB free and refuses
  under 150 MB; after upload it trims depth frames and spare photos.
- **PR 17 crease shadows** (`CreaseShadows.swift`, off by default; judged on dev and removed 2026-12-15). Evens shadows
  that fade in gradually on crumpled paper, keeping grey print, the step wedge
  and faint lines. On 14 finished pages (Python prototype, Tesseract): paper's
  5th percentile on crumpled pages rose from 183 to 216 up to 200 to 226,
  faint-line depth unchanged, crumpled sheet D read at 33 to 37% error from 49
  to 53%. Loss: two lines on the flat sheet D page read worse after it (13 to
  22 and 15 to 21 wrong characters over 21 readings); the cause was not found.
  Reasons it was off: that loss, and only finished pages were measured. Details
  in `tools/crease_shadows/README.md` (deleted with it; see "Tried, judged by reading").
- **PR 18 sheet condition** (`SheetCondition.swift`, recorded only). Tells a
  crumpled sheet from a flat or bent one, mostly from shading: print, folds
  and curl run along the page's edges, crumple creases run every way. Swift
  agreed with the tuned Python on 154 of 154 captures. Crumpled caught 17 of 17
  on tuning scans with 3 false alarms in 113; 15 of 17 with one session left
  out each time; 4 of 4 on held-out scans with no false alarms in 20. Flat
  versus bent is right about 80% of the time. Crumpled scans came from about
  five sessions in similar light. About 28 ms a frame.
- **PR 19 eval loop on a Mac.** Photos decoded as the phone does, reading
  scored with the app's own reader. Baseline on the 52-case dev set, app
  reader with read-back (without): B sheets flat, across and lengthwise 0.0%
  (0.0), crumpled 0.3% (0.3); mail flat 0.1%, curled 0.8%, zigzag 0.6%;
  receipts 7.2% (10.0); handwriting 22.3% (40.2). Sheet D misread: flat 4.1%,
  across 4.7%, lengthwise 7.4%, crumpled 13.5%. Folds come out 1.2 to 3.2 mm
  short across each crease with at most 0.5 mm sideways slip.
- **PR 20 parallax cross-check.** The relief now needs at least two other
  photos actually placed. Before, one pair gave a flat sheet (141413) 2 mm RMS
  of relief that is not there; now it gets none (sim and local30 back to
  0.36 and 0.042 from 0.39 and 0.082). The relief makes the surface longer,
  never shorter: 0.3 to 1.6% on crumpled sheets. Paper does not stretch, so
  most is real: crumpled paper is longer than depth's smooth surface. Noise
  share about 17 to 19% for one photo's field; the shipped field averages two
  or three photos, so independent noise is about 0.1% of length. On v1 dot
  sheets (similarity RMS, mm, base to full relief): 084227 1.73 to 1.26;
  084237 1.63 to 1.40; 084316 1.57 to 1.05; 084323 1.87 to 1.36. **Dropped.**
  A length cap (`--parallax-opt length=PCT`): at 0.15% it takes a book gutter
  from 4.4 mm to 1.15 mm deep and fails the unit test; off. The test of true
  scale waited for sharp wide-sweep scans of the v2 sheets. Parallax stays off
  in the app.
- **PR 22 outline fixes.** Four generic faults, each found on a real capture:
  outlines past 4 degrees lean (a crumpled sheet's corners lean 4 to 6) were
  never scored, so a squarer part of the sheet won and was cut at print (now
  scored up to 6 degrees, but only as a larger page around the one chosen);
  a block of print (speckle, picture, table) has four straight sides and
  scored within a hundredth of the page (a larger outline with a plain margin
  of the page's own paper and no table is now taken); a side drawn along a
  printed rule (the larger outline differing in that side alone is the page);
  a small patch standing off the sheet made the whole page count as two things
  and be thrown out. Dev set: flat line bend 0.09 mm better and the "no page"
  case gone; thirds placement 0.10 mm and p95 0.68 better; crumpled placement
  0.17 mm and p95 0.25 better. The same outline is chosen every time under
  noise of plus or minus 2 levels on the four problem cases. Worse: 144909
  placement +0.03 mm; held-out 142540 Tesseract misread 1.7% to 6.9% (page 3
  mm taller) and 143653 size 9% to 12% off. Not fixed: 143550 and 155315 still
  unfold too large (307 to 319 mm).
- **PR 24 integration** merged 12, 13, 14, 15 and 17 with their conflicts
  resolved.
- **PR 26** release train fix (above). **PR 27, 30** task list edits. **PR 31**
  records ARKit's light estimate, each still's exposure offset and an optional
  Light label with each capture; flattening never reads them.
- **PR 28 fold shape.** Edge fall-off: a narrow, steep panel at the end of the
  fold model is depth falling off a lifted paper edge, not paper. It is
  dropped. This was why pages folded in thirds unfolded 5 to 12% too long.
  Side relief: where two opposite sides of the paper bend together as over
  paper standing off the net, the net between them is raised; print and sides
  together may raise it at most 12 mm at one place. Dev set against main
  (1867dc8), 52 cases: across sim -0.34, hom -0.20, p95 -0.74; thirds sim
  -0.35, p95 -0.89, step -0.78, 7 fewer corners found of 432; folded sim -0.28;
  flat, crumpled and the other groups unchanged except mail-zigzag reading
  errors +0.33 points (one page 0.5 to 2.0% by Tesseract). 143550 unfolds
  309 x 224 to 283 x 222 mm (placement 2.25 to 1.30). Held-out, run once:
  across sim -0.67, thirds -0.71, folded -0.54. Worse: scale flag 1.022 on
  143837, 143747 and 143828; held-out 142540 reading +5.4 points. **Off.**
  Cross folds (`CrossFold.swift`, `--cross`): folds across the model's
  creases, found in depth's residual per strip. On the one page folded
  lengthwise it moved print by 0.01 mm, and on a crumpled page (144909) it
  found folds of mixed sign and placement went 0.84 mm astray. A removal of
  the step at a fold by print alone was tried and shelved: it found the place
  but moved 0.25 mm. The step remained at 1.6 to 2.3 mm.
- **PR 29 tone and trim.** Seam evening (`SeamLight.swift`): lines where the
  paper's own level steps are found and each side evened toward the line,
  fading over 5 cm; only across the fold model's creases (doing it along
  them bleached ink on a shaded crease in zigzag mail). Fold step 99/116 to
  3/6 levels on 142957, 76/98 to 2/4 on 143058; white share up. Table rim:
  the brown rim of table colour at the trim is painted out and the outside
  filled with the paper's own white (table colour in the 6 mm border 4.15% to
  0.16% on 142957). Dev eval, 7 cases better, 4 worse, 41 unchanged, no group
  worse (lengthwise cer -11.21, handwriting cer -11.22 and key +10 by
  Tesseract). Worse singly: 083800 cer +2.8, 201726 +0.95, key -5 on 201227 and
  084030. **Off.** Straight-piece trim (`TrimOptions.straighten`): fits each
  side with up to three straight pieces of 25 mm or more and cuts bare bumps
  back. It straightened wander (142630 0.90 to 0.29 mm, 142957 0.88 to 0.48,
  143058 1.45 to 1.01) but cost reading on zigzag mail (cer +2.7) and placement
  on across sheets (142738 +0.43 mm sim). Later fixed in part (see 12-15
  below) but still off.
- **PR 32 crease witnesses** (`CreaseWitness.swift`, **off**). Place each
  crease from independent witnesses (kinks of the paper's sides and of print
  lines crossing it; the shading step; the crease's own fine line; depth
  fitted through its known blur; parallax wired but fed nothing) and fit it as
  a set crease with elastic flanks. Two witnesses that disagree, or one alone
  more than 10 mm from depth's place, change nothing; a turn under 4 degrees is
  not asked about. Learned: the quick pass's crease direction is 3 to 8
  degrees off the true crease on most folded sheets (the kinks of both sides
  agree), so the net was free to bend only on the wrong line and rounded the
  crease toward the sides; with the net bent on the found line, the height left
  over is 1 to 5 mm, not 7 to 9. Dev set with the flag on: thirds sim
  1.18 to 1.06, p95 2.42 to 1.76; folded sim 1.57 to 1.04; across sim 1.16 to
  1.10. Worse: one across-fold page 1.3 to 6.0% misread, two flat mail pages
  +3.9 and +2.3 points, one zigzag page +3.5; local30 on two folded sheets
  (0.16 to 0.27, 0.14 to 0.20); one across-fold sheet lost 7 corners; fold
  steps better on two sheets, worse on three. Off because thirds placement
  improved but reading got worse on some pages.
- **PR 39 creases as cusps** (`CreaseLayer.swift`, **off**, behind
  `--crease-witnesses`). A net of nodes every 6 mm cannot hold a notch, so
  each crease is a line on the sheet with a height, a reach each side and a
  shape, laid over the net. Creases are found anywhere on the sheet as free
  lines (up to 7 degrees off square) from the kinks of the sides and print
  lines; no shading is used. On the half-folded sheet the quick pass had them
  50 mm from the fold. The paper a cusp holds is measured on the net as it
  lies: where the net is bent under the cusp, the paper's length differs by
  the height times the net's turn, as large as the notch itself (4 to 5 mm on
  the thirds sheets). That term was missing at the folds. A flat-page guard
  requires both sides to show the cusp, the same way up, with print between
  them agreeing. Synthetic test: a crease 6 degrees off square with a 5 mm
  notch found at 6.18 degrees, 0.01 mm from its place, step 0.91 mm on the net
  and 0.02 mm with the cusp. Dev, flag on (Tesseract): across sim 1.16 to 0.95
  but reading errors +3.4; thirds sim 1.18 to 1.05, found +6; mail-curled
  reading +1.8. Fold steps (mm): 142125 2.31 to 1.10, 143444 2.11 to 0.97,
  143718 1.66 to 0.61, 143837 1.60 to 1.28, 142150 0.96 to 0.00, but 143806
  1.92 to 3.46 (its first crease laid with 6.9 mm of extra paper). Worse:
  142518 reading +4.5, 083806 reading +9 and key numbers -11. Not done: the
  cusp length is about 2 mm too much at the first crease of the thirds sheets
  and 1 mm too little at the second (a free profile from each side's trace was
  tried and was too noisy); the quick pass's one shared crease direction is
  not fixed at its root; parallax and print foreshortening are not used.
  Held-out not run.
- **PR 34 scan screen.** Pinned controls and a settings sheet behind a gear.
  "Hold still to scan" is said only for a sheet: before, depth alone said
  "page in view" for a sofa and a knee. Depth stands in for a sheet only when
  the surface lies near one plane (12 mm RMS). Housekeeping keeps every scan
  while a document cannot be read.
- **PR 35 guided sweep, capture side** (`SweepGuide.swift`, `GuidedSweep.swift`).
  A short slide of the phone, guided by an arrow, records three to five photos
  from places at least 15 mm apart on the page's plane, so later work can
  recover fold height by parallax. Direction: a plane is fitted to the depth,
  then the structure tensor of the smoothed height gradient; one clear
  direction gives "across the crease", relief with no direction a diagonal,
  a crumpled verdict a diagonal, nothing clear the long side. Asked never on a
  first scan; in Scan mode only on a rescan of a page that was bent, crumpled
  or poor; in Manual mode by a "Sweep" toggle, with "Turn arrow" for the
  along-versus-across pair. Sweep photos are taken while the phone moves, kept
  by sharpness; one closing photo is taken at the far end when the slide ends
  short. Hand-slid scans (17) fixed these details. Flattening does not use any
  of it; parallax stays off. Direction thresholds (relief 1.5 mm, coherence
  0.45) were tuned on synthetic depth only. None of it had run on a phone when
  merged. **PR 36 and 40** add the build-50 sweep scans to the eval loop as
  `thirds-sweep` (sheet B) and `crumpled-sweep` (sheet C), and keep every photo
  as the phone's JPEG on a Mac so `--parallax` sees the other photos (before,
  it never had them).
- **PR 37** never pops the result over the camera; processing and to-check
  pages are marked beside Documents.

## 2026-12-15: straight sheet edges and the seam on a curled letter

Measured on the 52 dev captures with `tools/eval_loop.py` (Tesseract), against
`main` at c10439c. "Outline" is the edge straightening's own measure: how far,
RMS, the trimmed edge lies from the picture's straight side.

- **The straight-piece trim cost reading.** The pieces cut bare bumps back
  and the page's corners were then read from the cut edge, so the squaring
  map, the measured size and the snap to paper size all moved: 28 of 52
  pictures came out a different size (one across sheet by 3% each way, which
  also cleared its scale flag and put its print 0.43 mm further off),
  placement on the across sheets rose 0.13 mm, and a zigzag letter read 1.1
  points worse. Nothing printed was cut; the whole page moved. Fix: corners
  come from the edge as found (`TrimSide.asFound`) and the pieces only decide
  what is painted; with that, placement is the same on every sheet. Paper the
  pieces cut back was also found again as overhang and the picture padded for
  it (8 pages); overhang now follows the edge as found. Even fixed, the pieces
  hardly change the outline (154558 bend and 084030 numbers -5 still moved the
  wrong way), so the option stays **off**.
- **Edge straightening, on.** Unguarded (as merged in PR 14), it took the
  outline from 0.5 to 2.9 mm down to 0.1 to 1.4 mm on 49 pages and changed no
  reading or placement beyond noise. But where the trim had left table or
  shadow just inside the edge (a notch at a fold, a curl) the shift spread it
  along the side: on one folded sheet a notch of table at a fold came out
  twice as tall. A hold that looked 12 mm in held nearly every side (print,
  shading); one that held stretches 3 mm in and moved the rest bent the side
  at each hold, and a receipt with rules printed to its edge and a handwritten
  page read worse. Shipped (PR 38): a side with anything but bare paper
  within 3 mm inside its edge, at more than 3% of its stations, is left as it
  is; the others are moved. It moved sides on 34 of 52 pages (outline 2.50 to
  1.13 mm, 1.83 to 0.92, 1.18 to 0.53, 0.51 to 0.14; 083754 2.90 to 1.76,
  154558 1.36 to 0.48); no group's placement or reading changed beyond noise;
  held-out (24 cases, run once) 0 better, 0 worse. Folded sheets whose sides
  show shadow along the edge are mostly held, so 155315, 143806 and 143550 are
  barely straightened.
- **The seam on a curled letter.** On a curled letter whose depth shows no
  fold, the seam search found three lines across the page, parallel to its long
  side, with steps of 3.5 to 5.5%: the curl's shading and print set in
  columns, not folds (the letter's real folds run the other way). They wandered
  6 to 9 mm with the print. Evening them scaled bands up to 5 cm wide by up to
  13%, lightening faint grey print by 7 to 9 levels in some and darkening it in
  others; the app's reader misread 0.24% to 0.92% on that page. Two more
  curled letters with no fold had the same lines (3.9 to 6.3%); folds on the
  test sheets step 9 to 60%. Now a page with no crease in the model needs a
  step of 8% (`ShadingOptions.seamStepUnfolded`); pages with a crease are
  unchanged. Evening real folds is essential: 143058 without seams misreads
  2.5% to 18.9%. With Tesseract the three curled letters read as without
  seams: one 9.9 to 8.1% (later 9.3 plus or minus 1.6), two lost 4 and 10
  points of numbers read (083624 68 to 63, 083800 27 to 17), within their
  group's noise. These three pages still need a check with the app's reader.
  Eval of the whole change against c10439c: 0 cases better, 2 worse, 50
  unchanged in dev.

## 2026-12-15: the crease direction in the quick pass, and why fixing it does not shrink the step

Six sheet A captures (four of one sheet in thirds, two half folds). The true
crease lines were read off the raw photo, for measuring only: in each column
of the printed grid, straight lines through the two rows either side of a
crease meet at the crease. On the thirds sheet that gives creases 88.7 and
183.2 mm down the print, -0.6 and +0.1 degrees from square, the same in all
four captures to 0.2 degrees.

- **How far off.** The quick pass's creases lie 4.0 to 6.3 degrees from the
  true ones (143444 4.0 and 4.8; 143718 5.4 and 5.6; 143806 5.1 and 5.7; 143837
  6.3 and 6.3; 142150 4.5), all turned the same way, and 3 to 8 mm from their
  place at the page's middle. On 142125 (half fold) the quick pass has no
  crease at the fold at all: it has two, 50 and 80 mm away.
- **Why.** Not the 2 degree scan: the polish moves the direction freely, and
  the fit's error really is least where it ends (143444: 1.03 mm at its own
  direction, 1.19 mm two degrees off, 1.70 mm five degrees off). The model is
  a sheet that bends one way only, straight along its creases. Real folded
  panels are twisted: a far corner of the raised panel stands several
  millimetres higher than the other. Those far heights are the largest on the
  sheet, and one shared direction is turned to fit them; the crease's own line
  has little say. A fit of two free planes in a band 25 or 35 mm either side
  of the crease is no better (2 to 6 degrees off): depth near a crease is
  blurred and twisted too. The ridge of the depth's own curvature is nearer
  but scatters by 2 to 5 degrees. On the half folds depth shows a broad swell
  3 mm high and no line (0.48 mm error at the best direction, 0.50 mm four
  degrees off). So depth cannot name the direction to better than about 3
  degrees; only the photo (kinks of the sides and of print) or a prior can.
- **What the right direction would buy: tried with the true lines.** The true
  crease direction was handed to the quick pass (`FoldFitOptions.creaseDirection`,
  new; all else fitted as ever), which put its creases within 0.0 to 1.1
  degrees. Step at the fold, mm, main to true direction: 142125 2.31 to 2.30,
  142150 0.96 to 0.65, 143444 2.11 to 1.62, 143718 1.66 to 1.60, 143806 1.92 to
  1.87, 143837 1.60 to 1.69 (mean 1.76 to 1.62). Placement (sim): 1.26 to 1.28,
  0.68 to 0.70, 1.18 to 1.03, 0.80 to 0.80, 1.09 to 0.90, 0.90 to 0.99 (mean
  0.99 to 0.95). With the true lines given whole, place and direction
  (`creaseLines`): step mean 1.76 to 1.86 (143806 1.92 to 3.25), placement mean
  0.99 to 0.92. With crease witnesses on as well: step mean 1.24 to 1.24,
  placement 0.87 to 0.77.
- **Conclusion.** The direction is wrong and the cause is known, but it is not
  what makes the step: with the creases exactly right the steps stay. They sit
  where the paper stands off the net beside a crease (the second step on the
  thirds sheet is 10 to 14 mm from its crease, inside the middle panel), which
  is height, the cusp layer's business. **Dropped** as a fix for the step: no
  way of finding the direction was built, since the best one possible gains
  0.04 mm of placement on these six and nothing clear in steps. Kept: the
  option, and a test with a twisted panel that shows the fault.


## 2026-12-15: PNG export

- "Save PNGs…" beside "Save JPEGs…" on the document screen: one lossless PNG per page,
  same names, same page look, text-reading turn applied to the pixels. Grey looks are
  written as one grey channel; pixel size and resolution as in the page's picture. One
  page is decoded and written at a time. Not yet checked on a phone (EVAL_TASKS item 8).

- **2026-12-15: Done button label.** On the scan screen the blue Done button wrapped as "Don" / "e" on a phone; its label (and the Documents / Captures links) now stay on one line and shrink to 70% before wrapping. Not yet checked on a phone (EVAL_TASKS item 13).

## 2026-12-15: version numbers

The version had stood at 0.1 since the first build; only the build number
moved. It is now 0.2 and is bumped by hand in `App/project.yml` whenever a
pull request changes what the person sees or what a scan comes out as
(docs/DEVELOPING.md has the rule). Settings shows "Version 0.2 (74)" at its
foot, so a report can name the version it was made with.

## 2026-12-15: speed, and a docs refresh

- **Speed (PRs 57, 58).** Resampling, the net's solver, stacking,
  trim, and the light and seam evening run in bands of rows on every core.
  Each value goes through the same operations in the same order, so the
  picture is the same byte for byte. On the Mac a page went from 2.9 s to
  1.31 s.
- **Docs refresh.** README, App README, FlattenKit README, SPEC, PLAN,
  DEVELOPING, EVAL_LOOP and EVAL_TASKS checked against the code after PRs 53
  to 64. PLAN now holds what is running, the next tasks in order, and a plan
  for testing the app.

## Removed ideas

- **2026-12-15: "Iron out wrinkles" (UVDoc).** The experimental switch, `Ironing.swift`,
  the app's `Ironer.swift`, the 15.8 MB model and its licence notes are gone. It was
  off by default and never beat our own picture by reading ("a wash"); its keep rule
  (12 or more lines, spread under 0.6 of ours) is in the text above. Remove-only commit:
  revert it to get the code and weights back.
- **2026-12-15: the non-LiDAR recorder (AVFoundation).** `AVFRecorder.swift`, Manual mode's
  "Mode" picker, its preview and its photo-count setting are gone. The owner decided the app
  supports LiDAR phones only; the recorder was a comparison path (chosen against in
  `PLAN.md`: ARKit). The analyser, the flattener and the app still open old captures whose
  `capture.json` says `"source": "avfoundation"`. A device without ARKit scene depth shows a
  plain message that a LiDAR iPhone or iPad is needed. Remove-only commit: revert it to get
  the recorder back.

## 2026-12-15: why folded sheets come out too long

Letter is 279.4 by 215.9 mm; folded and crumpled test sheets came out 281 to
294 mm long. Where the length enters was measured on the dev set, for
measuring only, from the printed points of sheets A and C: the print's scale
along each side of the flat picture (before the stretch to paper size), and
where the picture's four sides lie in the print's own millimetres (the
"span": how much true paper the picture's outline holds). On sheet A the
paper's true shape in space was also rebuilt from the one photo (each printed
point lies on its sight line, neighbours a known distance apart) and compared
with the net.

- **Three things, two of them hiding each other.** Long side, mm, group
  means; short side in brackets:

  | group | depth scale | folds and wrinkles | outline past the paper |
  |---|---|---|---|
  | flat (2) | +8.3 (+6.4) | -0.8 | +0.4 (0.0) |
  | across (4) | +6.1 (+4.7) | -6.1 | +2.7 (+0.6) |
  | thirds (6) | +7.2 (+5.5) | -5.2 | +3.6 (+2.9) |
  | folded (1) | +4.8 (+3.7) | -10.9 | +7.7 (+2.6) |
  | crumpled (4) | +1.6 (+1.2) | -1.7 | +6.0 (+1.7) |
  | crumpled-sweep (3) | +3.2 (+2.5) | -3.0 | +4.0 (+1.9) |

  (On crumpled sheets the first two columns cannot be told apart: wrinkles
  lose length both ways.) Sheets B and D carry no points; their page sizes
  behave like their groups'.
- **Depth scale.** A sheet lying flat measures 288 by 221.6 mm with the print
  2.7 to 3.0% large both ways, and its outline holds exactly a Letter sheet
  (216.1 by 280.6 mm of print). The net lies 1.4 to 2.7% further from the
  camera than the paper rebuilt from the photo. It is not one number: the mail
  of 12/11 reads about 1.00, later scans 1.02 to 1.035, with the same lens
  numbers. So it cannot be calibrated out; the stretch to paper size is what
  removes it.
- **Folds lose length**, as known (the step at a fold): the long side's print
  scale is 1 to 5% below the short side's. On 143444 this is why the print is
  short (0.974 after the stretch) while the page is long.
- **The outline lies past the paper at lifted ends: 2 to 10 mm.** Not the
  outline in the photo: at the long end of 143444 it sits on the paper's edge,
  no shadow. Not length made by noise in the net. The cause is height: at
  lifted ends and corners the net is 2 to 5 mm lower than the paper (143444:
  +0.8 to +2.4 mm over the last rows, +4.5 mm at a corner), because depth
  readings beside a lifted edge mix paper with the table past it. Paper that
  stands h above the net is laid out h / d too far out, d the camera's
  distance, so the photo's true edge lands past the sheet's.
- **Why the stretch to paper size then refuses.** Scale and lifted ends add
  up to 4 to 5%, over the 4% allowed (143806 4.1 and 4.7%, 143837 4.0 and
  4.0, 084054 3.9 and 4.2, 083800 5.0 and 4.7, 232919 4.6 and 3.0), or the two
  sides disagree by more than 1.5% (232738 0.8 and 3.7; 142125; ten in all).
  Those are the pages that stay 284 to 294 mm.
- **Tried: readings beside a lifted edge may raise the net, not lower it**
  (`SheetMeshOptions.edgeBand`, `edgeLow`, `edgeDrop`; `--mesh-opt
  edgeband=20,edgelow=0.3`). Where what lies just past the outline is 4 mm or
  more below the sheet carried on, readings within 20 mm of that side pull the
  net toward the camera in full and away from it only `edgeLow` as hard. It
  does what the cause says: on the thirds sheets the outline's span goes from
  217.6 to 220.7 mm across down to 215.6 to 217.8 (true 215.9), and from 280.8
  to 284.4 long down to 280.4 to 282.6; a crumpled sheet 220.8 by 286.6 to
  217.6 by 283.4; flat and half-folded sheets are untouched. But placement
  does not follow. With `edgeLow` 0 the side relief finds much less at the
  creases once the ends are held up (143718: 8.5 mm below the net before,
  which the photo's shape confirms, 3.8 and 2.0 after) and the fold's loss
  returns: sim 0.84 to 1.35 on 143718, 1.09 to 1.43 on 143806. With 0.3:
  thirds 1.30, 1.83, 1.30, 0.84, 1.09, 0.90 to 1.28, 1.75, 1.44, 0.94, 0.91,
  0.95 (mean 1.21 to 1.21); crumpled 144909 2.36 to 2.53 (its short side, cut
  by the outline already, loses 2.7 mm more); folded 155315 1.94 to 2.04;
  nothing clearly better. **Off** (`edgeBand` 0): the outline is better and
  placement is not, and three groups' means are a little worse.
- **Shipped: a sheet that does not lie flat is allowed 5% to its paper, not
  4%** (`paperSnapAllowance`: relief of 3 mm RMS or more from one plane, or
  cusps laid). The other 1% is the height the net lacks at lifted ends, 2 to
  5 mm at 29 cm. Everything else in the rule stands: exactly one paper size
  must fit by shape (ratio within 5%, sides within 8%), the two sides must
  agree within 1.5%, and half sheets keep 2.5% and 1%. A receipt, a card or an
  odd size is shaped like no paper or misses by more than 5%, and is left
  alone (084030, a receipt read as near 4 by 6 in, misses by 8.1 and 5.0%).
  Dev eval against main (cd2829b; 60 cases): four pages change, 56 are the
  same to the last digit. 143806 291.2 by 226.6 to Letter, placement 1.09 to
  0.94 mm; 143837 291.2 by 225.0 to Letter, 0.90 to 0.86; zigzag letter 084054
  290.7 by 225.4 to Letter, Tesseract misread 10.9 to 6.9%, numbers read 44 to
  66%; curled letter 083800 stretched 4.7% (it took 5.0 and 4.7%), lines bend
  0.89 to 0.74 mm. What it costs: the print's scale goes from about 2% large
  to about 2% small on the two test sheets (143806 1.019 to 0.975, which now
  carries the scale flag; 143837 1.022 to 0.980, whose flag clears). The page
  is the right size and the folds' lost length shows as what it is. No group
  is worse; thirds placement 1.18 to 1.15 mm.
- **Not done.** Pages whose sides disagree stay unstretched (232738 281.8 by
  224.1, 232919 293.0 by 222.5, 143532, 143550, 142125, six letters). The
  height at lifted ends is still wrong in the net; the outline finder is not
  at fault and was not touched. Held-out not run.

## 2026-12-15: measured cusps only, and the photos when they can measure (tried as default, kept off)

The crease layer's gains came from cusps whose height the photos measured; its
losses all came from cusps whose height the kinks alone gave (the fixed tent):
232919 grew 13 mm, 143444 from scale 0.974 to 1.030, zigzag mail bent and read
worse. So:

- **Measured cusps only** (`CreaseWitnessOptions.kinkCusps`, off). The kinks
  still place a crease; the photos must then measure it on the net as it lies
  before it is laid (`measuredKinkCusps`). A crease the photos cannot measure
  is not laid. With no photos that name heights, the layer lays nothing.
- **Two witnesses for a cusp** (`photoOnlyCusps`, off). A cusp found in the
  photos' heights alone was the one cusp laid in the qualifying set: on zigzag
  letter 084054 an 80 mm wide bulge read as a 4.5 mm cusp, its text lines bent
  0.09 to 0.17 mm although the print judge let it stand.
- **The photos run when they can measure** (`FlattenOptions.reliefWhenPhotosMeasure`,
  CLI `--photo-relief`, off): two or more other photos with a tracked place, the farthest 12 mm or
  more from the photo flattened, by tracking (`photosCanMeasure`, before any
  photo is decoded), and still so once the photos are placed by their print
  (else nothing of them is used: 143532 is 13 mm by tracking, 10.9 mm placed,
  and the relief there cost sim 1.83 to 2.41). Then parallax relief runs and,
  with the net, the crease layer with measured cusps. Otherwise neither runs
  and the picture is byte for byte today's. On the dev set 14 captures
  qualify by tracking: the guided sweeps, three zigzag and receipt letters, a
  handwritten page, and a few sheets where the phone moved.
- **Paper does not stretch.** Relief from the photos may lengthen the surface
  by 0.5% at most (`ParallaxOptions.measuredLengthGain`; its heights are scaled
  down to that): the full relief drew crumpled sweeps 1.4% long (232750 scale
  0.976 to 1.014, 233435 1.003 to 1.015), and on 144808 lost numbers read
  (26.5 to 22.2%). And the sheet refitted on the relief, unrolled, may grow by
  what the relief adds plus 0.5%, and may not shrink by more than 0.25%
  (relief never makes paper shorter), or the relief is refused. That caught
  155315, where the refit dropped a crease, narrowed the unrolled sheet 0.5%
  and the outline went from 286 by 221 to 280 by 225 mm (sim 1.57 to 1.64).
  A first version measured the sheet along the fit's own axes, which turn
  between fits, and refused every sweep; it is measured along the unrolled
  points' own main axes.

Dev set (60 cases, Linux, Tesseract), candidate default against main at
9f56dfe with this branch's off switches: 6 cases better, 2 worse, 52 unchanged.
50 pictures are byte for byte the same: the 46 captures that do not qualify,
and four that qualify by tracking but where nothing of the photos is used
(141413 and 233220: a photo could not be placed; 143532: placed too near;
155315: refused by the stretch check). 10 pictures change.

| group | main | photos when they measure |
|---|---|---|
| flat (4), across (7), lengthwise (2), thirds (6), crumpled (6), folded (1) | | unchanged, but lengthwise bend 0.13 to 0.11 (142957 0.150 to 0.098) and crumpled 144808 cer 28.7 to 26.2, key 25.9 to 28.6 |
| crumpled-sweep (4) | sim 1.53, hom 1.18, p95 3.06 | sim 1.34, hom 1.04, p95 2.54 (232750 2.02 to 1.63, 233435 1.40 to 1.01) |
| thirds-sweep (4) | cer 1.06, key 79 | cer 4.71, key 70 (233141 1.55 to 15.8; 233408 0.38 to 0.67) |
| mail-zigzag (3) | cer 8.04, key 61 | cer 9.23, key 55 (084054 7.1 to 11.0, 084110 2.0 to 1.7) |
| receipts (2) | cer 28.3 | 23.7 |
| handwriting (2) | cer 68.6 | 60.6 |
| mail-flat (14), mail-curled (5) | | unchanged |

Rescored with the eval loop's fixed reading rotation (PR 56): 084054 cer 7.1
to 6.7, key 67 to 56 (its lines straighter, bend 0.096 to 0.080, the pictures
alike to the eye; Tesseract's numbers on this page swing with main's paper
snap); 233141 cer 1.6 to 13.3, key 71 to 38. 233141 is not Tesseract's
fault: at full size, the relief draws one text line at the fold about a third
taller than its neighbours, and the strip about it is smeared. The cusps there
were refused by the print judge (0.14 against 0.09 mm), so it is the relief
itself. The lines stay straight, so neither the print judge nor the length
checks see it. **Not made the default**: a page reads worse. Page lengths (long side, mm) where anything changed: 084054
289.4 to 288.6, 084110 285.7 to 285.0, 121717 274.7 (width 213.8 to 216.9),
142957 288.3 to 287.7, 144808 282.2 to 282.0, 232750 288.7 to 288.2 (still
snapped to Letter), 233141 281.7 to 281.1, 233408 284.1 to 286.2, 233435
283.6 to 283.9.

Time (Linux analyser, shared box, two runs each, decoding of the other photos
not counted): qualifying pages +2.1 to +5.8 s (084110 7.2 to 10.4, 144808 9.7
to 12.2, 232750 8.4 to 10.5, 233141 7.6 to 13.3, 233435 6.1 to 8.4; photo
matching 1.4 to 2.3 s, the rest the net and the crease layer); other pages
unchanged (within 0.2 s). The app decodes three or four more 12 MP photos on
qualifying pages only.

**Strip guard** (later the same day, on main at f483a82). `ParallaxOptions.maxStripStretch`
(off; `measuredStripStretch`, 10%, with `--photo-relief`; strips `stripWidth`,
5 mm, wide): where the relief would draw a strip of the page more than that
share longer than depth's own surface draws it, the heights about it are
scaled down (each node to the least its strips allow, spread and smoothed so
the scaling makes no step of its own). On 233141 the relief steps a few
millimetres at the fold: a 5 mm strip 27% longer. Held to 10% the line is
drawn as depth alone draws it, and the page reads as before (cer 1.55 to 1.99,
key 71 to 75). It is a narrow fix: 12% over 5 mm, and 8 to 12% over 10 mm
strips, all leave the line tall (cer 11 to 12). The worst 5 mm strip on the
qualifying pages is 3 to 27%, and the crumpled sweeps that gain sit within
it: 232750 25%, 233435 13%.

Dev set again, `--photo-relief` with the strip guard against main (f483a82),
Linux, Tesseract: 2 cases better, 4 worse, 54 unchanged, 50 pictures byte for
byte the same. The default build scores 60 of 60 unchanged against main.

| group | main | photos when they measure, strip guard |
|---|---|---|
| flat, across, thirds, crumpled, folded, mail-flat, mail-curled, handwriting | | unchanged by group (lengthwise 142957 bend 0.150 to 0.092; 144808 cer 28.7 to 26.9; 121717 cer 76 to 60, read at another turn) |
| crumpled-sweep (4) | sim 1.53, hom 1.18, p95 3.06 | sim 1.44, hom 1.04, p95 2.66 (232750 2.02 to 1.56; 233435 1.40 to 1.49, p95 2.77 to 2.51) |
| thirds-sweep (4) | cer 1.06, key 79 | cer 1.41, key 76 (233141 1.55 to 1.99; 233408 0.38 to 1.30, key 91 to 74) |
| mail-zigzag (3) | | unchanged by group (084054 cer 7.1 to 7.6, key 67 to 61; 084110 2.0 to 1.8) |
| receipts (2) | | unchanged by group (084030 cer 33 to 31, key 53 to 42) |

Page lengths where anything changed (long by short, mm): 084030 164.1 by 106.9
to 107.0; 084054 289.4 to 285.5; 084110 285.7 to 285.0; 121717 274.7 (213.8 to
216.9 wide); 142957 288.3 to 288.0; 144808 282.2 to 282.1; 232750 288.7 to
288.1 (still snapped to Letter); 233141 281.7 to 281.2; 233408 284.1 to 285.2;
233435 283.6 to 283.9. 233408's picture is alike to the eye; its numbers are
Linux Tesseract's.

Still not the default: thirds-sweep reads worse by Tesseract (233408), and
233435 loses the placement gain the relief gave it before the guard (sim 1.01
then, 1.49 now, against 1.40 without the photos), so a sheet's placement is
worse. What blocks: a guard that tells a false step from a crumpled sheet's
real ridges (a 5 mm strip limit is too tight for the one and only just tight
enough for the other), then the app's reader on 084054, 084030 and the sweeps.
Not done: the held-out set, time on a phone. The thirds and across sheets that gained from cusps (143444,
142125, 143806) take their photos 1 to 10 mm apart and do not qualify; their
folds stay as they were.

## 2026-12-15: cross folds not confirmed, dead code removed

- **Cross folds (`CrossFold.swift`, `--cross`): not confirmed, removed.**
  Judged today on the Mac with the app's reader, flag on against off. Dev set:
  1 better, 0 worse, 59 unchanged. Held-out set: 1 better, 1 worse, 31
  unchanged. One gain against one loss on held-out is not a gain, so the
  experiment is gone: the module, its tests, `--cross`, the `crossfree`,
  `crossgain`, `crossangle` and `crossstart` keys of `--mesh-opt`, and its
  hooks in `SheetMesh.swift` (`mesh.cross`, `crossFoldsDeg`, the net's
  free-bend places). Default output is byte for byte the same.
- **Removed, nothing used them.** `BlurredCreaseFit.deficit(at:blur:)` (no
  caller) and `FoldFitOptions.creaseLines` with the given-creases branch of the
  fold fit (nothing has set it since `CreaseLight` went). Default output is
  byte for byte the same.

## 2026-12-15: lifted ends, and why fixing them alone does not help placement

Asked: get the net's height right at lifted ends and corners so that placement
and page size improve together. Answer: the height can be got right, the page
size follows, and placement does not, on any route, until the folds in the
middle of the sheet are right too. No code is changed. Measured on four dev
sheets A (thirds 143444, 143718, 143806; crumpled 144735), kit as of main
9f56dfe. For measuring only, the paper's true shape was rebuilt from the photo
(each printed corner on its sight line, neighbours a known distance apart) and
the depth points were moved onto it in chosen zones through a scratch hook
that is not in the code ("true height" below).

- **What depth gets wrong, as a map.** One reading against the paper, inside
  the sheet and more than 30 mm from any edge: 2.5 to 3.0 mm RMS. It is not
  noise and not a blur of a few pixels (blurring the true shape by up to 22 mm
  explains a tenth of it). At a valley fold the reading is 6 to 8 mm too near
  the camera over a band 40 mm wide in the middle of the sheet, and right at
  the two sides. On 143718 depth does not show the second fold at all. Toward a
  lifted end it runs low.
- **At a lifted edge the reading mixes with the table over 20 mm, not 4**, when
  the table is 8 to 15 mm below: about 55% table at 4 mm inside the edge, 45%
  at 8, 35% at 12, 20% at 17. Where the paper stands 40 mm clear (the high end
  of the thirds sheets) the reading is clean to within 3 mm of the edge. So
  the stacked points, taken from 4 mm inside the outline, are 2 to 8 mm low over
  the last 20 mm of a low-lifted end.
- **The points "beyond the outline" are the worst of them.** On these sheets
  nearly all 600 to 1500 lie within 10 mm inside the true edge (the outline stops a few
  millimetres short and the colour test spreads paper outward, so three pixels
  of rim is not enough) and sit 5 to 20 mm below the paper. With true height
  given to every other point the net is still 10 mm low at the edge of 143444
  because of them, and the long side still measures 288.8 mm.
- **The net's height error at the edge** (within 8 mm, RMS, the four sheets):
  as built 6.0, 4.9, 7.3, 5.7 mm, corners up to 14.5 low; `edgeband=20,
  edgelow=0.3` 4.7, 2.6, 4.7, 3.4; `edgelow=0` 3.7, 3.1, 4.8, 3.3; true height
  within 30 mm of the edge and no rim points 1.0, 1.1, 1.7, 0.8.
- **What each would buy.** Placement (sim, mm) and the outline's span (how
  much true paper the picture holds; a flat sheet reads 280.6 by 216.1):

  | depth points | 143444 | 143718 | 143806 | 144735 | span, long by short |
  |---|---|---|---|---|---|
  | as built | 1.30 | 0.84 | 1.10 | 1.04 | 280.8 to 286.6 by 217.6 to 220.8 |
  | rim points left out | 1.30 | 0.81 | 0.87 | 1.15 | 280.6 to 285.8 by 216.5 to 218.5 |
  | true height within 30 mm of the edge, no rim points | 1.22 | 1.29 | 1.22 | 0.89 | 279.9 to 282.1 by 215.4 to 216.9 |
  | true height within 50 mm of the two ends, no rim points | 1.30 | 1.22 | 1.27 | 0.95 | 281.3 to 281.8 by 215.8 to 219.6 |
  | true height further in than 30 mm only | 0.63 | 0.83 | 1.40 | 1.49 | 281.1 to 288.1 by 217.9 to 221.6 |
  | true height everywhere, rim points kept | 0.52 | 0.40 | 0.21 | 1.56 | 281.3 to 288.8 by 217.3 to 219.9 |
  | true height everywhere, no rim points | 0.49 | 0.27 | 0.22 | 0.56 | 280.4 to 282.2 by 215.9 to 217.3 |

  Perfect ends give the right page and worse placement on the thirds sheets
  (mean 1.08 to 1.24). Perfect middle with the ends as they are is no better
  (143806 and 144735 worse). Only both together work, and then they work well:
  0.2 to 0.6 mm.
- **Why right ends make placement worse: two errors were cancelling.** The side
  relief lays each long side's straight line through its two ends "where the
  net is taken at its word". The ends are the lifted corners, where the net is
  4 to 14 mm low, so the sides seemed to dip far more at the folds than they
  do (143718: 8.5 mm said, 3.8 or less once the ends are right), and the net
  was pushed down all along each fold. That is too much at the sides (the net
  ends 6 to 8 mm low there) and still 5 mm short in the middle, but it gives
  back most of the length the folds lose. With the ends right the sides say
  under 3 mm, the side relief does not act, and the folds' loss shows whole:
  the print's scale along the long side falls to 0.998 to 1.000 against 1.022
  to 1.024 across (143718 as built 1.023 and 1.027). The side relief was not
  lost; what it found was never there at the sides. The missing height is in
  the middle of each fold, where neither depth nor the sides see it.
- **Tried: the net between the two sides brought onto the straight line from
  side to side wherever the sides tell of a fold** (a fold is straight across
  the sheet; the sides are where depth is right). With true ends it never
  acts, since the sides then tell of no fold; with `edgelow=0` it acts on what
  is left of the corner error and does harm (143718 1.66, 144909 4.94).
  Removed.
- **Crease witnesses with the edge band** (`--crease-witnesses`, and the same
  with `edgeband=20,edgelow=0.3`; 143444, 143718, 143806, 143837): placement
  0.89, 0.69, 1.10, 0.90 to 0.78, 0.94, 0.79, 0.95 (mean 0.90 to 0.87); long
  span 285.1, 279.4, 283.6, 282.7 to 281.5, 280.4, 281.4, 281.6. The page
  comes right and placement holds, which neither switch does alone. Folded
  155315: 1.22 to 1.25. Five sheets; not the dev set.
- **So.** Leave `edgeBand` off. Judge it together with whatever puts the
  folds' height in the middle of the sheet (cusps, photo relief), never alone:
  each alone exposes the other's error. When that day comes, also leave out
  the rim points at a lifted edge and make the band's reach follow the drop
  (20 mm at 8 to 15 mm, 3 mm at 40). The side relief's "ends at their word"
  should then be looked at again, for it will have nothing to offset.
- **Not done.** No code. Sheets C (144909, 155315) were scored only with the
  existing switches, since their true shape was not rebuilt. The full dev set
  and the held-out set were not run: nothing changes by default.

## 2026-12-15: where the page's scale error comes from

Flat Letter sheets come out 2.5 to 3.1% too large both ways before the stretch
to paper size. The earlier entry said it differs from scan to scan and cannot
be calibrated. This round looked for the cause in the captures themselves (173
of them, all one phone, iPhone16,1, one system version), with Python outside
the kit. The printed points of sheets A and C were used for measuring only.

**What it is not.**

- *Not the app's handling of intrinsics.* Every capture uses the same video
  format (1920 by 1440) and 4032 by 3024 photos. The photo's focal length is
  the video frame's times 2.1 to five digits, and the photo is the video frame
  itself, larger: matched features give a scale of 1.0000 (0.9998 to 1.0001 on
  five captures) with no change toward the corners. No crop, no zoom, no
  second format. The principal point stays within a few pixels.
- *Not the change of depth storage* (Float32 to 16-bit, 12/12): captures of
  the same letter read the same before and after it.
- *Not depth smoothing*: raw depth everywhere but four early wall captures.
- *Not focus breathing left out.* ARKit's focal length already moves with
  focus: 3015 - 251 x lens position (pixels at photo size; 192 photos, 4 px
  spread), about 2805 x (1 + 12 mm / distance): 2862 at 48 cm, 2921 at 28 cm,
  2995 at 20 cm. At far focus that is the lens's nominal 6.765 mm over 2.44
  micron pixels (2772). Two captures in which the lens hunted while the phone
  moved (183516, and 142141, a held-out capture used for this lens check only)
  let the change be tested against the picture: frame to frame, the picture's
  magnification follows ARKit's focal length with a factor of 0.9 +/- 0.05
  (0.89, 0.99, 0.82, 0.87 by two ways of taking the distance). So the reported
  focal length follows the lens. An error in it of the size and sign needed
  (the true value 2.7% above ARKit's at every focus) fits neither end.
- *Not lens distortion*: the printed points fit a plain pinhole to 3 px RMS in
  4032 (0.1%).
- *Not a fixed offset in depth* (a timing offset, or depth counted from the
  wrong point): that would fall off with distance. On sheet A the local scale
  (neighbouring printed corners 9.5 mm apart, lifted with depth) is 1.020 at
  269 mm, 1.023 at 277, 1.027 to 1.029 at 280, 1.021 to 1.028 at 297 to 302,
  1.025 to 1.027 at 325 to 335. Level or rising a little, not falling. The
  page's tilt from depth also agrees with gravity's (slope 0.997 +/- 0.014
  over 86 captures; a fixed offset or a focal error would give 0.973), though
  that alone is not firm.

**What is left: the depth reading itself.** Pixel size times depth over focal
length is too large, the pixels and the focal length hold up, so depth reads
the page about 2.5% too far at 25 to 35 cm (7 mm at 28 cm). One sign of it
needs no target: on the four flat test sheets the table beside the sheet reads
1.6 to 3.5 mm *nearer* than the paper lying on it.

**It does not go by session; it goes by the sheet.** With the present
outlines, the short side against 215.9 mm:

| what | when | distance mm | short side |
|---|---|---|---|
| one folded marketing letter, coated stock (7 scans) | 12/11 evening, 12/12 morning | 258 to 477 | 1.001 to 1.011 |
| handwritten page of a spiral notebook (2) | 12/14 noon | 263 to 266 | 0.990, 0.997 |
| bills, notices, statements on office paper (10) | 12/12 afternoon, 12/13 morning | 289 to 363 | 1.023 to 1.044 |
| test sheets A to D, flat (4) | 12/14 afternoon | 270 to 277 | 1.022 to 1.027 |
| test sheets, folded (20) | 12/14 afternoon and night | 271 to 323 | 1.009 to 1.042 |

The "12/11 mail reads 1.00" of the earlier entry is one sheet, the same
letter, and it reads 1.00 again the next morning in daylight after the storage
change, at any distance from 26 to 48 cm. Its long side over its short is
1.296 where it lies flattest (Letter: 1.294), so it is a Letter sheet and not
a smaller one that depth enlarges. The notebook page reads true two hours
before the test sheets read 2.5% large, same day, same phone. Nothing recorded
separates the two groups except the paper: lens numbers, distance, tilt, app
build and format do not. Every sheet that reads large is plain white office
paper lying alone on a table; the two that read true are coated stock and a
page on its pad. Why the depth sensor would read a thin white sheet far is not
shown here (the sensor is a pulsed infrared ranger whose map ARKit fills in
with a model; a guess is the sheet's brightness or what shows through it).
The size of that notebook page and of the letter were not measured with a
ruler: that check is owed, and it would turn "by the sheet" from likely to
sure.

**Nothing the phone records gives the true distance well enough to correct
it.**

- *Focus.* The lens position says how far the sharp plane is, but the same
  lens position goes with depths 8 to 12% apart from one sitting to the next
  (focal length 9 to 17 px under the fit on 12/11 and two other dim sittings).
- *The phone's own motion.* Depth from two photos and ARKit's poses does not
  depend on the depth sensor. Against it the sensor reads 1.025 in the median
  over 18 photo pairs of 12/14, which agrees with the printed points; but the
  pairs run from 0.98 to 1.08, and one flat capture (145344) gives 1.06 to
  1.12 on ten pairs where the paper says 1.02. Baselines were 10 to 29 mm (no
  sweep reached 50); ARKit's poses over one or two seconds are not good to 1%.
  Fitting the focal length from the same pairs gives 0.96 to 1.08.
- *Tilt against gravity* tells a fixed offset from a scale but not a scale
  from the truth.

So the earlier conclusion stands, with a different reason: the stretch to
paper size is what removes it, because the error belongs to the paper in
front of the sensor and not to the phone or the day.

**Changed.**

- `AnalysisOptions.depthScale` (`flatscan-analyze --depth-scale X`): every
  depth reading is multiplied as it is read. Default 1, and no value is built
  in; the app does not set it. It is for trials.
- The app records the phone's thermal state with each capture
  (`thermalState` in capture.json), the one cheap thing left untested.

**What would settle it** (scans, not code): a ruler on the marketing letter
and the notebook page; one scan with a sheet of office paper and a coated or
card sheet side by side, flat; the same office sheet alone on the table, on a
pad of paper, and on a dark and a light table; flat sheet A at 22, 28, 35 and
45 cm. If office paper reads the same 2.5% everywhere, a correction for
"plain white sheet" could be weighed; none is proposed now.

## 2026-12-15: a scan that started on the way in and ended too close

- **What happened (095100).** "Move closer" stood (it asks from beyond 28 cm,
  30 cm by the outline's area). The hand came in; "Start by itself" started
  the scan at the first acceptable frame, 25.7 cm, while the hand was still
  moving, and it carried on: the later photos were at 23.9 and 24.0 cm,
  inside the 25 cm near limit. "Move back a little" stood for the rest of
  the scan, yet it ended "good": the first photo was the page photo, and the
  near cue only held the page check, which the photo in hand already met.
- **Fix.** While "Move back a little" stands a scan does not end "good"
  (`ScanDistance.mayEndGood`); the cue now shows over "Hold still" too. A
  scan that stays near ends at the time limit or by hand, with `near` under
  `missing` and "The phone was too close to the page." "Start by itself"
  waits while the phone is still approaching: the page's distance fell by
  more than 8 mm in the last 0.5 s (`ApproachWatch`, `settleFallMeters`,
  `settleWindowSeconds`). That only holds back the start; the 0.6 s hold is
  not restarted, so a phone that stops starts within half a second.
- **Same change, from the morning's scans (wide pages).** On an opened
  booklet "Move closer" and "Move back a little" took turns. "Move closer"
  for a page small by area is no longer said when the page already spans
  80 % of the view one way (coming closer would cut it off), and the shown
  hint flips from one of the two to the other only after the new one has
  stood 0.4 s (`OppositeCueHold`, `cueFlipSeconds`; the checks are not held).
  The quiet band (25 to 28 cm) is unchanged.
- **Left for later.** A scan of a wide page showed "Move back a little" for
  the whole 4 s with the page never found (depth read nearer than the phone
  was held); whether to start or end a scan when the page fills the view
  but depth says near needs the captures. Six scans ended "good" at 0.8 s
  with one photo and no second view: thin for parallax, not changed here.
  Not tried on a phone; the app does not build on Linux.
- **Version 0.3.** The hints changed, so `MARKETING_VERSION` went from 0.2
  to 0.3.

## 2026-12-15: no labels asked in the app

- **Why.** This morning every scan was labelled "flat" in the app, and most
  were not: the label picker was left as it stood. The user decided: "Rather
  than collect the labels on the doc manually in the app, I'd rather have the
  Mac agent fill in the labels by looking at the images. I think it will be
  more accurate that way." From now on a separate session on the Mac labels
  each uploaded scan from its photos, in the captures repo's INDEX.
- **What went.** The label picker (flat, trifold, halffold, curled,
  wrinkled, other) in Settings → This scan, and Manual mode's Light picker.
  The Manual summary row under the picker now shows only how the scan is
  taken: paper, burst or time limit, sweep.
- **What stayed.** Paper size (the flattener uses it to hold the page's
  sides), the note (renamed to say it is for what a photo cannot show, e.g.
  "single overhead light"), "Start by itself", burst, stills, sweep and the
  other Manual controls, which change how a scan is taken. The app's own
  `sheetCondition` verdict is measured, not asked, and stays. Test sheets
  still name the next scan by its step (`sheetB_thirds`), since that is the
  instruction the tester followed and it keeps the checklist's ticks; the
  step's label and notes now apply to that one scan and are cleared after.
- **capture.json.** `label` and `lightLabel` are still read but no longer
  written (absent rather than a default like "flat", so a default is not
  mistaken for a fact). A capture with no label is filed as
  `scan-<source>-<time>`. FlattenKit already read a missing `label` as "";
  the flattener reads neither field, and the eval tools take labels from
  the INDEX, not from the app.
- **Version 0.4.** What the person sees changed, so `MARKETING_VERSION` went
  from 0.3 to 0.4. Not tried on a phone; the app does not build on Linux.

## 2026-12-15: the screens in the simulator

- **Why.** "Done" wrapped as "Don" / "e" on a phone at a large text size and
  nothing caught it. The app has no UI tests, and the owner's Mac cannot run
  the simulator (old Xcode), so CI does it.
- **What.** A CI workflow, App screens, runs a UI test target
  (`App/FlatScanCaptureUITests`) in an iPhone simulator on pull requests that
  touch `App/`. It tours the scan screen (Scan and Manual), Settings,
  Documents, a document, a page, its look menu, its text, the Look choices,
  the Save section and the Save PDF picker, at the default text size and at
  Accessibility XL, and keeps a screenshot of each as the run's
  `app-screens` artifact (14 days). It checks that Done, Documents and the
  Scan/Manual switch exist, can be pressed and are one line high.
- **How the app runs there.** In the simulator only, no AR session is started
  and a grey placeholder stands where the camera picture goes. The launch
  argument `-uiScreens`, read only in Debug simulator builds, writes a
  made-up two-page document (a drawn white page with grey bars, invented
  text). Phones are unchanged, so no version bump.
- **Not required for merging** (`continue-on-error`): a flaky simulator must
  not stop the train.

## 2026-12-15: a document opens from Documents again

- **What was wrong.** Tapping a document's row in Documents turned the row
  grey and opened nothing. Seen on the phone with a 12-page document, and in
  the simulator tour with the two-page sample (the tour did not check that
  the document opened, so it passed). The list's selection, added for Select
  (PR 4), was bound all the time, so the list took a tap on a row as a
  selection and the row's link never fired. Not a load problem: the
  document's screen does no heavy work before it shows, and thumbnails
  already load one by one with a spinner on pages still being made.
- **Fix.** The selection is bound only while selecting. Outside Select, the
  row is a button that pushes the document itself. The tour now fails when
  the Document screen, the page's Text tab, the way back or the save picker
  does not appear.
- **Not a fault.** The page strip went because the blue Done on the scan
  screen ends the open document on purpose before showing it; Documents
  does not end it. Restores intended behaviour, so no version bump.

## 2026-12-15: the screens at the largest text sizes

- **What was wrong.** The simulator tour at Accessibility XL showed controls
  cut to "…": "Docume…" and a bare "…" for Done beside the shutter,
  "Captures…" in Manual mode, Copy / Share / PDF as "C…", "S…", "P…" and
  "Res-/can", "Del-/ete" on a page. The instruction lay over the Details
  button and the top third of the page. Page numbers on thumbnails grew
  past the thumbnail. Settings opened at half height with most rows cut, and
  its Storage row was cut; at the default size the storage figures were
  shrunk to fit one line.
- **Fix.** At the accessibility text sizes Documents and Captures show a
  symbol and the count, and Done a tick; their spoken labels are the words.
  Rows that do not fit on one line are stacked instead (the page's footer,
  Settings' rows, the Select bar in Documents); Copy / Share / PDF fall back
  to their symbols. The instruction sits under the Details button and stops
  growing past the largest standard size; the "to check" caption and the
  thumbnail numbers do too. Settings opens full height at those sizes. On
  the Text tab the notes take less room there and the summary line wraps.
  At the default size only the Storage row changes: full-size figures, the
  button under them when both do not fit.
  Segmented controls keep the system's small fixed size, so at those sizes
  the page's Flattened / Plain / Photo / Text, the Text tab's Lines /
  Layout / Markdown and the document's Look become menus whose label grows
  with the text. The page's title shrinks to fit instead of being cut.
- **Left as is.** Scan mode's "Documents" and Manual mode's "Captures" are
  different lists: documents made of pages, and the raw test captures of
  the test harness. The look menu on a page is the system's; at the largest
  sizes it covers the footer and scrolls.
- **Tour.** It now checks that Documents, Captures and Done carry their
  whole words, are on screen and clear of the shutter and each other, and
  at the default size are drawn at full width; that the instruction does
  not touch Details and is under a quarter of the screen high; that Settings
  opens full height at large text, its storage figures and buttons are whole
  (wrapping allowed) and on screen; that Rescan, Delete, Copy, Share and PDF
  are whole and carry their words as labels; that at large text the page's
  tabs are a menu. The save picker is closed by Cancel, Close or a swipe
  down (iOS 27 shows neither button). It
  scrolls to the foot of Settings and keeps a screenshot of the version line.
- **Version 0.5.** Not only a restored behaviour: the person sees symbols
  in place of words, a taller Settings and a re-laid Storage row.

## 2026-12-15: one paper tone? An audit of the paper-brightness estimates

- **The claim.** PLAN said three estimates of the paper's brightness exist and
  should be one. Read against the code, there are nine readings of bare paper
  or ink, not three copies of one; each answers its own question, mostly on
  its own picture. In the app's flattening (`FlattenOptions.app`):
  `evenSeams` (fold lines along the picture's axes: 12 strips × 1.5 mm bins,
  64 levels, 80th percentile; then 4 mm × 2 mm cells per side, 85th, closed
  over five cells); `creasesFromLight` (8 strips × 1.5 mm bins along the
  creases' normal, 80th); the light field in `evenShading` (8 mm cells per
  panel, 80th per channel, surface up to quadratic, smoothed remainder);
  `inkMap` twice (the net's print guides on its own draft picture, across
  shade; the line polish on the finished picture: luminance below a share of
  the 4 mm mean, not a percentile); the wrinkle check's 1 mm blocks (80th of
  luminance, report only); and small ones beside the edge (`cleanRim`,
  straighten's table check at 75th). Outside flattening: the Clean look
  (`PageLook`, app only, after flattening: 1.5 mm cells, 90th, closed over
  3 mm), glare (90th per block of the photo) and crease witnesses (75th,
  off). `paperColour` (Trim, 80th) is the fill only when the light was not
  evened.
- **Time** (probe build, 32 dev captures across every group, `--lean --mesh
  --dpi 300 --max-pixels 10000000`, shared 4-core Linux box, mean 7.8 s a
  capture): the estimates proper take 0.21 s (seams 0.10, creases 0.06,
  light field 0.05); applying the light 0.47 s; ink maps 0.32 s (polish
  0.16, the net's 0.08, the wrinkle check's 0.09); the wrinkle blocks 0.25 s;
  edge readings 0.03 s. About a tenth of the whole, of which only the repeated
  ink maps were a copy.
- **Shared (same bytes).** The wrinkle check's `scoreLines` built the very
  ink map `inkMap` builds, one core, line for line: it now calls it, and
  takes the polish's map of the finished picture when the window and cell it
  would use are the same (12 of the 18 captures where it read lines; the
  others are stretched to paper size enough to change the window). The
  polish, after keeping a pass, traced the other direction from a new ink
  map of the picture it had just mapped. One reading of a level from a
  histogram (`paperBin`) replaces five copies in Shading, SeamLight and Trim.
  Saved: about 0.15 s on a page whose wrinkle check reads lines, and one ink
  map per kept polish pass; on the shared box the wall time moved within its
  noise. Proof: main against the branch on the 32 captures, sha256 of
  `flattened.ppm` and `plain.ppm` identical on all, `flatten.json` the same
  but for seconds.
- **Left, because joining it changes the picture.** The light evening and the
  Clean look both divide by the paper's light, with different cells,
  percentiles and whites; creases by light and seams read one profile with
  different strips and sampling; the share taken as paper runs from 0.75 to
  0.9. Experiments in PLAN (Next, 7).

## 2026-12-15: the scan rules in FlattenKit, and the morning's scans replayed

- **The move.** The scan judge's rules (which checks are met, the one cue,
  when to take a photo, when a scan ends and how, and before a scan the live
  cue and "Start by itself") moved unchanged from `ScanJudge.swift` and
  `ARKitRecorder.swift` into FlattenKit's `ScanRules.swift`: `ScanRun` for one
  scan, `ScanIdle` before one, `ScanRules` for the rules without memory. The
  thresholds stay in the app's `ScanTuning` and are passed in
  (`ScanTuning.rules`). The app keeps the measuring (depth, light, sharpness,
  motion from poses) and turns the rules' answers into the snapshot and
  `scan` record; the moved types keep their names through type aliases. Not
  built here; CI's capture-app job compiles the app.
- **Replays (ScanReplayTests).** Eleven dev scans of build 73 as number
  traces: the depth map's median and plane residual and the phone's motion,
  recomputed from each capture's depth maps and poses the app's way, sampled
  and joined by straight lines; each photo's time, sharpness, motion and
  place. Vision's outline, the light and the lens are not recorded per frame
  and are filled in from the record's summaries. Every recorded cue sequence
  and ending replays, and each photo's recorded smear, distance and checks
  come out the same. Where PR 66 changed the rules (095100, 100213, 100957)
  the tests say what the rules do now.
- **(a) Starts that needed a press.** Four of the eleven dev scans (100213,
  100250, 100333, 100957; a fifth, if there is one, is held out) record
  `autoStarted` false. Nothing before the tap is recorded, so the cause is
  inferred from the scan's first frames. 100213 and 100957: "Move back a
  little" stood (too near is not "page found"); 100957 also never had
  Vision's outline. 100333: Vision outlined the page on only 65 % of the
  frames, and "Start by itself" needs it on every reading for 0.6 s. 100250:
  nothing in the scan blocks it (26.7 cm, outline throughout, still). Left:
  disarmed since 100213 (after a scan the page must leave the view for a
  second before the next starts by itself; a booklet turned in view never
  does), or a tap within 0.6 s. ScanRulesTests show each of these.
- **(b) 100213.** The depth map read 25.0 to 25.3 cm for the whole scan
  (24.99 once), and the photos agree (11.6 photo pixels to the millimeter; the
  outline 3,278 pixels long, 282 mm). The phone was at 25 cm, not 28 to 38.
  The cue stood from the first frame at 25.17 cm, over the 25 cm limit: it had
  been said before the tap, and once said it clears only beyond 27 cm. The
  phone stayed in that 25 to 27 cm band, so it stood to the end, and with it
  the page check. Without the latch carried in from before the tap the same
  frames end "good" at 0.8 s (five sharp photos at 25.1 cm). Not changed:
  whether the band should be narrower, or the latch reset at the tap, is a
  choice about how far LiDAR is trusted at 25 cm.
- **(c) "Good" at 0.8 s with one photo.** Five dev scans (094807, 094826,
  100250, 100304, 100824; the sixth is held out). It is the rule as written: a
  flat page (residual under 4 mm) needs no second view, and the page photo,
  depth (30 frames, 0.48 s) and light are in before the 0.8 s minimum. One
  photo because the second is on a clock 0.8 s after the first was asked for,
  at the start, and the scan ends on that very frame (the end is checked
  first). Bent pages (100333, 100429, 100942) asked for the side, moved 1 to
  2 mm (6 are needed), and ended "good" at 2.0 s when the second view's
  patience ran out. Not changed.
- **`scan.trace`.** Captures did not record enough to replay a scan exactly:
  nothing before the tap, no outline, light or focus per frame. Each scan now
  writes what the rules were fed, frame by frame, with the last three seconds
  before it (docs/CAPTURE_FORMAT.md); `ScanTrace.reading` turns a row back
  into a reading. Recorded only, nothing the person sees.
- **(d) 114130 (build 76): "Move closer" and "Now move a little to the
  side" three times.** The page check flips because Vision's outline flips:
  some frames it outlines the whole spread, others one page of it (the last
  outline covered 27 % of the view, half its width). At 33 cm a spread gets
  8.8 photo pixels to the millimeter, under the 10 asked for, so a one-page
  outline (narrower than 80 % of the view) says "Move closer" for the
  first 1.5 s, and after that one under 30 % of the view does. The spread is
  bent (4.1 to 4.9 mm from one plane), so with the page met the next thing
  asked is the side. The page cue outranks the side, so each flip of the
  outline flips the words. The app already holds each shown cue 0.7 s, so on
  screen it was "Move closer", the side from 0.8 s, "Move closer" again from
  1.7 s, then "Hold still". Replayed in ScanReplayTests. Not changed in the
  scan: holding every cue longer would slow the true ones too; a steadier
  outline (below) is the cause to fix.
- **(e) 114211 (held out; its scan log only).** A spread small in the frame
  at 37 cm (8.0 pixels to the millimeter), bent (19 mm from one plane), the
  phone moving most of the time (1.9 s of the 4 s, 25 cm of path): "Too
  fast" four times, "Move closer" for the first 1.5 s (the pixel floor), the
  side, then "Point at the page" as the outline was lost near the end; the
  time limit with the page check unmet on the photos. The phone's motion,
  not a rule, decided it.
- **(f) 114248: "Hold still" and the side four times.** The plane residual
  (the median of the last 15 frames) hovered at 3.9 to 4.1 mm, on the 4 mm
  line between flat and bent, so "bent" (and with it the second view) came
  and went frame by frame; it ended "good" at 0.95 s on a frame where it read
  3.96. Not changed: a margin either side of 4 mm is a choice of its own.
- **(g) A spread that never started by itself (114626, held out; from the
  screen recording and its log numbers only).** For about 50 s the screen
  said "Hold still to scan" with breaks to "Move back to show the whole
  page", "Move closer", "Show the whole page" and "Focusing…", and the
  outline jumped between the whole spread, one page and a crossed shape; the
  person pressed at last, and every check passed at once. What "Start by
  itself" waits on: the page outlined, the page check, still, depth (which
  needs normal tracking and 60 % valid depth), not still coming closer, and
  armed. The last is the one the screen never showed: after a scan it stays
  off until the page has been out of view for a whole second, and a book
  whose page is turned under the phone never leaves the view. 114626 came a
  minute after 114521 on the same book, and 114248, started by hand, came
  after 114211 in the same way. The flickering outline was a second gate:
  any one reading without the page check met started the 0.6 s hold over.
  The crossed shape is Vision's: its four corners now and then come out of
  order (two sides crossing) or run together, and they were drawn and
  believed (the shoelace area of a crossed shape is wrong, so "Move
  closer"). A second recording on the Mac confirmed the disarm: later spreads
  started by themselves only when the camera was swung away between them.
  Changed, version 0.6:
  - After a scan, "Start by itself" re-arms when a new page is in view
    (FlattenKit's `PageChangeWatch`): no page for a second, as before; the
    picture inside the outline (a 16 × 16 grey thumbnail, brightness and
    contrast taken out, `PagePicture`) unlike the scanned page's for 0.5 s with
    the outline where it was (a page turned in place); the outline moved by
    8 % of the picture or its area by 25 %, settled there a second (a new page
    put down elsewhere); or the phone moving 0.7 s on end and then still
    (swung away and back). The same page, untouched and steady, is not scanned
    again however long it is held; a hand passing over it is not a new page,
    but one that stays over it half a second, the outline unmoved, re-arms it
    once. On the dev book spreads' preview frames the thumbnails of one page
    differ by 0.07 to 0.3 (up to 0.6 while the phone slides sideways in a
    scan, when the page is not compared), of two spreads by 0.5 to 1.1; the
    line is 0.45.
  - The cue says what the start waits for: "Hold still to scan" only while a
    start is coming; "Hold still" while the phone moves, "Reading depth…"
    while depth is unmet, and after a scan, until a new page is in view,
    "Scanned. Turn the page, or tap to scan again".
  - A break in the page check shorter than 0.4 s, with the phone still, no
    longer starts the hold over; and with the phone still and a page outlined
    for 3 s, the scan starts on the next reading with the page check met.
  - `PageQuad.isUsable` (FlattenKit): four corners that cross, run together,
    fold onto a side or bend inward are no page; the page finder drops them
    (the last outline stands until it lapses), and never smooths two outlines
    into one.
  - `scan.wait` records the wait before each scan: how long from the page
    first outlined, and how long each condition was unmet
    (docs/CAPTURE_FORMAT.md), so the next stall can be read from the log.
- **(h) No page, and "Move closer".** On a tiled floor the cue said "Move
  closer" for 8 s: with Vision seeing no page, the depth's distance cues
  still spoke (the floor was beyond 55 cm). Before a scan, with Vision
  looking and no page found, it now says "Point at the page" (or "Show the
  whole page" when something flat fills the view at a sane distance); the
  distance cues wait for a page.

## 2026-12-15: ends and folds together (`--ends-and-folds`, built, off)

One option, off by default, for the pair the "lifted ends" entry said must be
judged together. Dev set only; the held-out set was not run. True shape and
printed points of sheets A and C were used for scoring and diagnosis only,
with Python outside the kit.

**What the option does** (`SheetMeshOptions.endsAndFolds`, CLI
`--ends-and-folds`; each part also alone under `--mesh-opt`):

- *Lifted ends* (`ends=1`). Where what lies past the outline is 4 mm or more
  below the sheet carried on (`LiftedEdges`), depth readings inside the edge
  are floors only: they raise the net and do not hold it down. The band
  follows the drop measured there: 20 mm inside the edge up to a 15 mm drop,
  narrowing to 3 mm at 40 mm. The points grown past the outline at such an
  edge are left out (they read table).
- *The sides read against the whole side* (`sidewhole=1`). Side relief laid
  each side's straight line through its two ends, "the ends at their word".
  With the option the line is the one the whole side lies nearest to (least
  absolute distance), and what a side says at its last station carries on to
  the end of the net.
- *A fold may lean* (`sideslant`, 0.12 of the width at most). The two sides
  must rise and fall together to be believed. Compared station for station
  they did not on the thirds sheets (0.56 and 0.59 against the 0.6 asked),
  because a fold crosses the sheet at a slant and the folds fan: the second
  fold of 143444 is 24 mm further along on one side, the first is square.
  The sides are now compared, and the height run from one to the other, along
  lines whose lean changes evenly along the sheet; the lean that agrees best
  is taken (0.62 to 0.90 on the same sheets).

**Result** (71 dev cases, Linux, against main at 3b10f38; the default build
scores 71 of 71 unchanged and all 71 pictures are byte for byte the same).
With the option: 12 cases better, 18 worse, 41 unchanged.

| group (cases) | sim, mm | hom | p95 | cer % | key % |
|---|---|---|---|---|---|
| flat (4) | 0.38 to 0.39 | 0.30 to 0.31 | 0.64 to 0.64 | 0.5 to 0.6 | 89 to 88 |
| across (7) | 1.16 to 0.79 | 0.80 to 0.54 | 2.21 to 1.55 | 1.0 to 0.8 | 81 to 84 |
| lengthwise (2) | | | | 2.5 to 2.5 | 52 to 71 |
| thirds (6) | 1.15 to 1.07 | 0.81 to 0.79 | 2.42 to 1.98 | | |
| crumpled (6) | 1.43 to 1.41 | 1.07 to 1.09 | 2.84 to 2.73 | 28.7 to 33.3 | 26 to 18 |
| folded (1) | 1.57 to 1.31 | 0.96 to 0.84 | 2.45 to 2.13 | | |
| crumpled-sweep (4) | 1.53 to 1.52 | 1.18 to 1.17 | 3.05 to 3.03 | | |
| thirds-sweep (4) | | | | 1.1 to 1.3 | 79 to 80 |
| mail-flat (16) | | | | 4.6 to 5.1 | 74 to 75 |
| mail-curled (5) | | | | 19.3 to 18.5 | 53 to 53 |
| mail-zigzag (3) | | | | 8.0 to 8.3 | 61 to 56 |
| receipts (2) | | | | 28.3 to 31.4 | 40 to 40 |
| handwriting (2) | | | | 68.5 to 60.2 | 5 to 10 |
| booklet (5), on-object (1), small (3) | | | | unchanged | |

Sheets A and C, case by case (page is the outline before the stretch to paper
size; a flat Letter sheet comes out near 288 by 222 here, see the scale entry):

| case | sheet | group | sim, mm | p95 | page, mm |
|---|---|---|---|---|---|
| 142125 | A | across | 1.26 to 0.61 | 2.48 to 1.46 | 280.8 x 221.5, same |
| 142150 | A | across | 0.68 to 0.68 | 1.21 to 1.23 | 284.4 x 219.6, same |
| 142401 | C | across | 0.98 to 0.76 | 1.66 to 1.34 | 281.0 x 221.5 to 285.3 x 221.4 |
| 142738 | C | across | 1.72 to 1.12 | 2.76 to 1.77 | 279.3 x 220.2, same |
| 143444 | A | thirds | 1.18 to 0.90 | 2.94 to 2.29 | 289.0 x 220.4 to 285.2 x 220.3 |
| 143532 | C | thirds | 1.83 to 1.45 | 2.75 to 2.30 | 286.0 x 222.4 to 282.8 x 220.6 |
| 143550 | C | thirds | 1.30 to 1.03 | 2.10 to 1.67 | 283.0 x 221.7 to 283.0 x 219.7 |
| 143718 | A | thirds | 0.80 to 1.19 | 1.89 to 2.93 | 287.6 x 220.9 to 283.4 x 221.0 |
| 143806 | A | thirds | 0.94 to 0.86 | 3.42 to 2.41 | 283.8 x 224.9 to 283.7 x 221.9 |
| 143837 | A | thirds | 0.86 to 1.00 | 2.50 to 3.12 | 288.4 x 221.1 to 285.3 x 221.1 |
| 144735 | A | crumpled | 1.03 to 1.06 | 2.58 to 3.32 | 288.4 x 222.5 to 281.5 x 217.1 |
| 144834 | C | crumpled | 0.98 to 1.11 | 1.75 to 1.98 | 285.2 x 218.3, same |
| 144857 | C | crumpled | 1.36 to 1.34 | 2.46 to 2.42 | 281.7 x 214.1 to 277.8 x 214.0 |
| 144909 | C | crumpled | 2.36 to 2.11 | 4.31 to 3.80 | 279.5 x 209.1 to 279.1 x 209.1 |
| 155315 | C | folded | 1.57 to 1.31 | 2.45 to 2.13 | 286.1 x 221.0 to 286.9 x 221.8 |
| 232750, 233220, 233435, 233545 | C | crumpled-sweep | 2.01, 1.27, 1.39, 1.45 to 2.01, 1.31, 1.32, 1.44 | | 288.7 to 287.3 long on 232750, others same |

On sheet A the paper's own span, measured in the print's millimetres at each
side, comes right with the ends alone: long 284.4, 280.8, 283.6, 282.7, 286.6
on main (143444, 143718, 143806, 143837, 144735) to 280.1, 280.8, 282.5,
281.6, 281.9, against a true 280.6; short 217.9, 217.6, 219.2, 217.7, 220.8
to 216.9, 215.1, 217.3, 217.0, 216.8, against 216.1. Height error near
the paper's edge fell from 6.0, 4.9, 7.3, 6.6, 5.7 mm RMS to 3.2,
3.0, 5.1, 5.1, 3.1.

**What got worse.** Two thirds sheets place worse: 143718 (0.80 to 1.19;
its largest step across a fold 1.66 to 2.63 mm) and 143837 (0.86 to 1.00).
On 143718 the ends alone do it: the low ends were giving back the length the
folds lose, as the earlier entry found, and nothing in this option gives that
length back another way. On 143837 the sides do it (0.84 with the ends and
kink cusps and the sides left as they were).
Crumpled 144834 0.98 to 1.11, and sheet A's step on 144735 0.30 to 0.65.
Reading by Tesseract moved both ways on real mail, more down than up: 201103
7.0 to 10.2% misread, 154406 4.5 to 8.5, receipt 083208 23.7 to 29.8, sheet B
crumpled 144808 28.7 to 33.3, sweep 233141 1.6 to 3.0, zigzag 084054 numbers
67 to 53%; against 083143 3.5 to 1.9, 083624 7.5 to 4.8, 083754 15.1 to 12.9,
142630 1.0 to 0.3, lengthwise 143058 numbers 52 to 71%. The same mail cases
move the same way in the run with the ends and kink cusps, where the sides
are read as before, so the ends are the likely cause. The mail-flat
group reads worse by 0.5 points, so by the standing rule this cannot be the
default. The app's reader was not run (no Mac).

**What the measuring showed about the folds, which the option does not fix.**

- *The net does not stretch; it lies on the wrong surface.* Node spacing in 3D
  is 1.000 of its flat spacing everywhere. Print millimetres per net
  millimetre along the long axis of 143444, by 12 mm column: 1.10 and 1.03 at
  the high end, 0.955 to 0.966 on the first panel, 1.01, 1.09, 1.06, 1.01
  across the first fold, 0.98 to 0.99 on the middle panel, 1.02 and 1.03 at
  the second fold, 0.95 to 0.97 on the last panel. The net is about 3.2 mm
  short over the 48 mm about the first fold, 1.2 mm at the second and 2 mm at
  the high end. This is the placement error, and it is the same with and
  without the option.
- *Depth does not just round the crease.* On 143444 the paper rises 6 mm in
  the 20 mm behind the first valley and arches down to the second; depth
  reads a straight ramp from one valley to the other and shows the second
  fold as 3.65 degrees. The second valley reads 5 to 6 mm too near the camera
  in the middle of the sheet on both 143444 and 143718, the panels 2 to 4 mm
  too far. Not a gain error: scaling the paper's height above the table by
  1.2, or adding 4 mm to everything that stands off it (oracle hook, never
  shipped), moved placement on 143444, 143718, 143837, 144735 from 1.18,
  0.80, 0.86, 1.03 to 1.15, 0.72, 0.81, 0.97 at best, where true depth gave
  0.49, 0.27 and 0.56 on the first, second and last.
- *The valleys rest on the table, but that does not help.* A plane through
  the depth readings 10 to 45 mm past the paper puts the true valley creases
  at -1.5 to -3.3 mm, straight along the crease within 1 mm; the same plane
  under a flat sheet reads the paper at -4.5 to +1, so the true shape is not
  known in absolute height to better than about 3 mm. The net at the valleys
  stands only 1 to 2 mm above that plane. A rule that took a valley down to
  the table where both sides touch it found no place to act on the four
  thirds sheets (one side rests along 100 mm with no lowest place; the other
  stands 1 to 4 mm off) and is removed. So is a rule that held each row of
  the net across a one-way folded sheet to the chord between its two sides:
  the rows already bow less than 1 mm.
- *"Right at the two sides" was partly the measure.* The true shape past the
  printed grid (20 mm from each side) is carried on by a spline. The paper's
  sides in the photo say the net at the sides is 2.5 to 4.8 mm too near at
  the valleys, like the middle.
- *The sides, once they speak, do not add the length.* With the lean the two
  sides are believed on 143444 (2.2 mm at the first valley) and 143837
  (5.3 mm), and the net moves, but the long axis does not grow: their height
  is smooth over 8 mm and more, and the length is lost in a notch. On 143718
  the second look still read 1.4 mm after 1.2 mm was taken, and the sides
  were dropped as before.
- *Kink cusps add the length where the quick pass has the fold.* Ends with
  `--crease-witnesses --crease-opt kink=1` (60 cases, main at 049b995):
  thirds 1.15 to 0.99 (143444 0.72, its step 2.11 to 0.64; 143806 0.79;
  143837 0.84; 143718 1.19, no cusp at its folds), across 1.16 to 0.98
  (142125 0.52; 142738 1.82), crumpled 1.39, folded 1.57 to 1.92 (worse).
  Their cost in reading stands as before. The second folds of 143444 and
  143718, which depth shows as 4 degrees, get no cusp.

**Kept.** The option, off. Its three parts are each cheap and each has a
test: the band's reach, the whole-side line on a sheet whose end is off the
net, and a valley that leans 24 mm. The eval loop's build step no longer
passes a failed compile for a built binary (it copied the last good binary
under the new name when `swift build` failed behind a pipe).

**Dropped.** The valley-to-table rule and the row-chord rule (both built,
measured, removed). A depth gain about the table.

**Not done.** The fold itself: a height for the fold in the middle of the
sheet that depth does not have, from something other than depth. What is left
to try is the photo (the cusp measured where photos can, or shading), a
second fold found where depth shows a few degrees, and using the lean the
sides find to place the crease. The held-out set, the app's reader, time on
a phone.

## 2026-12-15: reading order, columns and spreads

- **Why.** On a cookbook spread the Text view read straight across both
  pages, so a line of the left page and a line of the right came out as one;
  a side box or ingredient list was woven into the text beside it line by
  line. Paragraphs and lists were lost in the Lines view.
- **What.** `ReadingOrder.swift` (FlattenKit, Foundation only) orders read
  lines from their boxes alone. A gap at least two characters wide that runs
  down through a stretch of rows is a gutter. The two sides are read one after
  the other (page by page, column by column) only on strong evidence: each
  side has three lines or more, they share at least half the shorter side's
  height, and either their rows do not pair up and one side is running text
  and the other words, not figures; or their rows pair up and both sides are
  prose (long lines) with a gutter of four characters or more, or one is
  running text and the other the cut edge of the next page (short word ends,
  mostly lower case, all different). Rows pair when their boxes overlap by
  0.4 of the smaller height or their middles are within 0.6 of it, so the
  test holds at any scale. Anything else (a table, a bill, a form, a receipt,
  labels beside figures, a line Vision cut in two at a curl) keeps the old
  row order exactly: in doubt, a table. A paragraph that runs on past the
  columns keeps its lines together; a footer under some of the columns comes
  after all of them. Inside a column, lines one above the other never share
  a row. With no columns found, the order is the old reader's, line for
  line. Lines are only reordered, never changed.
- **First try.** A looser version (columns whenever both sides were running
  text, or one a worded list, or a chart's labels) split unruled tables on
  real readings: an Item, Qty, Unit, Total table came out label column first,
  then the figures. The rules above replaced it; tests now cover such a table
  at five scales with jitter and a curve, a label block beside a figure block,
  a line cut in two, and that every character comes out once.
- **Where it is used.** The app's reader saves lines in this order (so the
  PDF's hidden text and `text.txt` follow it; old readings are reordered when
  shown or exported). The Lines view puts a blank line between columns.
  `TextLayout` lays each column out on its own; the Text tab opens on Layout.
  A word broken at a line's end is closed up without its hyphen when the
  phone's word list knows the whole word, kept otherwise. Plain-text tables
  have a tab between cells; list items keep the page's mark; rows of short
  scattered labels with figures (a chart) are one block, apart from the text.
- **Measured on saved Vision readings** (dev cases, reading-order score from
  PR 74, line order only): book spreads 114130 37 → 7 %, 114157 45 → 10 %,
  120328 42 → 0 %, 120419 12 → 1 %; booklet 100333 unchanged at 10.5 %;
  line scores unchanged. Of 21 saved readings, 13 keep the old order exactly. Not
  measured here: the receipt, bills, tables and letters without saved
  readings; the Mac scores them.
- **Version 0.7** (0.6 is another change's). What the person sees changed.
  Not tried on a phone.
- **Not done.** A paragraph that runs from the foot of one column to the top
  of the next is two paragraphs. Nested lists are not indented. Text wrapped
  round a box, a line Vision reads straight across a narrow gutter, columns
  of short lines on shared baselines, and a chart's labels beside text fall
  back to row order (inside a column, the labels are one block). A table
  read at the wrong turn (the loop keeps the first reading's rotation) is a
  separate matter, not touched here. Vision's RecognizeDocumentsRequest (iOS 26: paragraphs,
  lists, tables) was not used: the app targets iOS 17 and it cannot be tried
  here.

## 2026-12-15: page edges on real scans

- **Why.** One morning of real use gave seven outline failures (a postcard on
  a dark table, a booklet, a sign over a cone, a banknote alone and on an
  envelope, a coaster), and open cookbooks added three more. Each was
  diagnosed before anything was changed; the causes were not the ones guessed.
- **Causes, by case.**
  - 094807 (card on a dark glossy table, 208 × 231 mm of output for a 150 ×
    186 mm card): the outline was right. The trim's overhang step took the
    table for paper bowing past three sides: the table's colour was read where
    it is dark, and under a band of glare it is neither that colour nor much
    darker than "paper".
  - 094826, 100304 (booklet, half lost at a dark blue band): the white part
    alone has the cleaner rim and scored 0.02 to 0.08 higher than the whole;
    no rule could prefer the whole, since what lies between is not paper.
  - 100942 (note on an envelope): two nested outlines, the outer scores
    higher; and the note's short side was under the 70 mm least side.
  - 100824 (folded note on a wood table): the direction every outline is
    searched in came from the table's grain, so the note's sides were never
    proposed.
  - 114157, 120419, 114430 (open books): the step in height at the gutter, or
    a hand on the page's edge, was read as "two things" and every outline that
    held it was thrown out. The check that lets a small patch pass compares
    heights to the outline's middle height, which works only for a flat sheet.
  - 095100 (sign over a cone) and 100957 (round coaster): no four straight
    lines bound them. Not fixed.
- **Rules added** (`PageEdgeOptions`, each with a switch; the frozen copy of
  the old finder in the tests runs with all of them off):
  - *The sheet carries on across a band of colour.* A larger outline that
    differs in one side is taken when its far side is an edge, the two sides
    next to it run straight on as edges, the surface does not step at the
    line, and no table lies between.
  - *A sheet lying on a larger thing.* The inner of two outlines is the page
    when it holds the middle of the view, has an edge on all four sides, and
    the ring between the two is one plain colour darker than the sheet. Small
    outlines (a side of 50 to 70 mm) are taken only this way, never in their
    own right: on a board of other sheets many a small patch has four sides.
  - *Other directions.* When the commonest edge direction gives no page, up to
    three other peaks of the direction histogram are tried.
  - *Bound down the middle.* Steps in height along one line across the
    outline, from side to side and 35 to 65% of the way between the other
    two, do not make it two things.
  - *Steps in one patch.* Steps that all lie within 15% of the outline each
    way divide nothing.
- **Trim** (`overhangEndsAtADarkerStep`): on a sheet found flat (one panel,
  bulging under 5 mm), a station where the picture is under 0.8 as bright just past the
  trimmed edge as just inside it, and darker by 33 levels, is the page's end;
  no overhang is followed from it. Only flat sheets: on a folded one the
  paper past the outline can lie in a fold's shadow at half the brightness
  (201726 lost 8 mm of real paper to the rule before it was so limited).
- **Tried and dropped.** No overhang wherever the picture steps at the
  trimmed edge: cut a curled corner with print on it (083754). The same only
  on sides printed to the rim: did not cover the card. A least side of 50 mm
  for every outline: a gap between sheets on a board became a page, and a
  good page's confidence fell from 1 to 0.53 (144939) because small outlines
  crowded the 3000 kept; small ones now have their own 1500.
- **Results** (dev set, 82 cases, Linux, against the same build with every
  new rule switched off, which gives the same numbers as main):

  | case | before | after |
  | --- | --- | --- |
  | 094807 card on glossy table | page 150 × 186, picture 207 × 231 mm | picture 151 × 187 mm |
  | 094826 booklet front | 128 × 186, 13.1% misread | 149 × 186, 7.0% |
  | 100304 booklet outside | 128 × 183, 20.1% | 295 × 187, 14.9% |
  | 100942 note on envelope | envelope, 257 × 112 | note, 136 × 78 (67 wide plus a strip of envelope) |
  | 100824 folded note | no page | 66 × 85: one face and part of the other |
  | 095100 sign over a cone | no page | no page |
  | 100957 coaster | no page | no page |
  | 114157 book | no page | 475 × 234 |
  | 114430 book, hand on the edge | no page | 421 × 237 |
  | 120419 book | left page only, 222 × 237 | 464 × 237 |
  | 122121 book | no page | no page (edges score 0.4 to 0.6; not studied) |

  The four booklet scans that worked (100213, 100250, 100333, 100429) and all
  60 older dev cases are unchanged in every number. Of the other book
  scans, 114130 grew from 464 × 236 to 468 × 238 mm (the band rule takes a
  jacket flap's edge), and its misread share went from 3.1 to 4.4%. 114157
  reads worse by Tesseract as a spread (30.9%) than as the unflattened
  picture of everything (6.5%), though its lines are straight (bend 0.55 to
  0.13 mm): two pages and slivers of the flaps are read as one.
- **Version 0.8**: scans come out differently.

## 2026-12-15: dead ends pruned

The owner asked for code that is a dead end to go: experiments measured and not
adopted, options off by default that nothing turns on, measuring-only hooks no
tool uses. Each was removed whole (option, code, analyser flag, tests, doc
mentions). They are in the history if wanted again: check out the commit named
and look in the file named (each commit is the last that changed that file before
the removal; da45d0a, the `main` this was merged with, holds them all). The app's and the eval loop's output is byte for
byte the same (every dev picture, and `flatten.json` less its timings).

| Removed | Was | Why it was a dead end | Last in (commit, file) |
|---|---|---|---|
| Crease length: `FoldFitOptions.flankWavelength`, `flankReach`, `ProfileBins.solveFlanks`; `SheetMeshOptions.creaseStrings`, `foldedChord`; `--flank`, `--mesh-opt creasestrings`; `CreaseLengthTests.swift` | Off since PR 25 | On real folded sheets it left the shortfall, grew a page already too large, handwriting read worse ("Paper lost at creases") | 512cbb5 `SmoothProfile.swift`, 9668501 `FoldFit.swift`, e361be5 `SheetMesh.swift`, 1c3557c `flatscan-analyze/main.swift`, 48cbf53 `CreaseLengthTests.swift` |
| The net's extra settling rounds (`settleStretch`, `settleRounds`, `settleTimes` = 0) | Off | Cost half a second, seldom helped | e361be5 `SheetMesh.swift` |
| Straight-piece trim: `TrimOptions.straighten` and its five settings, `straightEdge`, `TrimSide.asFound`; `--trim-straight` | Off since PR 29 | Hardly straightened the outline, moved pages the wrong way (12-15, "straight sheet edges") | 7bf3cd1 `Trim.swift` |
| Edge straightening's broad part: `broadSmooth`, `broadMaxMove` (0), `broadFalloff`, `broadAboutLine`; `--edge-broad-move`, `--edge-broad-reach`, `--edge-broad-smooth`, `--edge-broad-about-picture`; `--edge-measure` (measuring only) | Off | Print 12 to 24 mm in does not follow the broad wander; it bent a rule 0.2 mm more. `EdgeStraightenReport.printShortened` stays (always 0) so `flatten.json` keeps its shape | 3d94bef `EdgeStraighten.swift`, 1c3557c `flatscan-analyze/main.swift` |
| A given crease direction for the quick pass: `FoldFitOptions.creaseDirection` and its test | Oracle hook, nothing set it | With the true direction the steps stayed ("the crease direction in the quick pass") | 9668501 `FoldFit.swift`, 0e9a888 `FoldTests.swift` |
| The depth multiplier: `AnalysisOptions.depthScale`, `Capture.depthMap(_:scale:)`, `--depth-scale` | Test flag, no value built in | The page's scale error goes by the sheet, not the phone ("where the page's scale error comes from") | 8aa94ab `Analysis.swift`, `Capture.swift`, `CaptureTests.swift` |
| `--mesh-dump`, `--parallax-dump`, `ParallaxRelief.table()` | Debug dumps for drawing | No tool reads them | 1c3557c `flatscan-analyze/main.swift`, 1196f59 `ParallaxRelief.swift` |
| `tools/edge_straighten` (Python prototype of the straight-sides step) | Evaluation only | The Swift step replaced it; its numbers are above (14 and 15 December) | 3bb0fe8 |

Kept, though off or used only for measuring, because something still turns it
on or work builds on it: parallax relief (the app's "Sharpen creases"
setting), `--photo-relief`, crease witnesses and the cusp layer (the ends and
folds work uses `--crease-opt kink=1`), `edgeBand` (its `edgeDrop` serves the
lifted ends), `--sweep`, `--sheet-condition`, `--score-target`, and the sheet
scorers in `tools/sheets`.

## 2026-12-16: export and storage faults (0.9)

- Text and Markdown export of a many-page document with no text at all now
  fails like a one-page one, instead of saving a file of page headings. With
  some empty pages it saves and says which had no text (#103).
- PDF, JPEG and PNG export say which pages could not be made and are missing,
  instead of dropping them silently (#95).
- If the documents folder exists but cannot be listed, freeing up space treats
  every capture as possibly in use and deletes none (#98).
## 2026-12-15: simulated captures

- **Why.** The scan flow (point, cue, start by itself, the page in the
  strip, turn the page, the next scan) could only be checked on the owner's
  phone. The simulator tour showed a seeded document; the recorder had no
  frames there.
- **What.** The recorder now reads frames and photos as `SourceFrame` and
  `SourceStill` (`FrameSource.swift`), from ARKit on a phone, or in a Debug
  simulator build from a player (`SimCapturePlayer.swift`, launch argument
  `-simCapture <script>`). Everything after the frame arrives is the same
  code. On a phone the values read are the same ones as before, taken from
  the same ARFrame fields.
- **The scene** (FlattenKit `SimCapture.swift`): a page drawn in code on a
  dark table, a depth map of the table plane with about a millimetre of
  noise, the camera's pose with a small tremor, and scripted moments (away,
  coming closer, held still, page turned in place, a hand, swung away and
  back). Each script is played through `ScanIdle` on Linux
  (`SimCaptureTests`); `two-pages` runs whole in CI's App screens job
  (`SimCaptureUITests`).
- **Vision in the simulator.** The first run outlined a tall band down the
  left of the view in every frame, page or no page, while the preview drawn
  from the same buffers was right: document segmentation's answer there
  says nothing. In the simulator the page finder starts with plain
  rectangles, its fallback on a phone.
- **Flattening the simulated pages.** The next run scanned both pages by
  themselves but marked both "needs a new scan". Flattening them on Linux
  as the app does (`SimFlattenTests`) made a good Letter page in 1.5 s
  optimised, and 70 to 100 s in a Debug build: in the simulator's Debug app
  each page ran past the Flattener's 60 s limit. Given 600 s, both pages
  came out good, but at 137 s and 263 s a page on a Mac's simulator and
  over five minutes on CI's, most of it the fine net; meanwhile the UI
  test's readings of the screen stalled. Simulated sessions now flatten
  with a lighter preset (100 DPI, no fine net) and a 240 s limit, and start
  from an empty library (an earlier run's "2 pages" document, and the
  camera screen's "Done, 2 pages" behind the Documents sheet, had caught
  the test's tap). Also, the player handed on one depth map for as long as the camera
  held still, so the flattener took the readings for one and stacked
  nothing ("the phone or the page moved"); it now draws the depth, with
  fresh noise, every frame. The UI test logs what the flattener said.
- **CI's slow runner.** There the test once failed ("Scanned. Turn the
  page" never said, page 2 seen during "page 1"), yet the scan names show
  both pages scanned 11 s apart and both flattened good: the test's
  readings of the screen stalled from 9 s to 45 s and missed the moments in
  between. The app now keeps its own record of the screen in a simulated
  session (moment, instruction, pages, scan running, each change with its
  time) and the test checks that, with the same limits.
- **Limits.** Synthetic depth is far cleaner than LiDAR, the picture has no
  blur, glare or shadow, the page is flat, and photos are 1920 × 1440. It
  tests the flow and the rules, not flattening quality.
- **Not done.** Replaying a recorded `scan.trace` through the player: the
  trace holds the rules' readings, not pictures, and `ScanReplayTests`
  already replays those through the rules.
- No version bump: nothing on a phone changes.

## 2026-12-16: a curled book that waited 24 and 41 seconds to start by itself

- **What happened.** Two scans of a curled paperback spread lying on another
  book, the first with `scan.wait`, both started by themselves but late:
  154222 after 23.7 s (55 breaks; page and depth unmet 17.4 s each, steady
  14.2, outline 5.8, armed 5.0, approaching 4.3) and 154156 (held out; its
  log only) after 41.1 s (page and depth 36.7 each, steady 34.0, outline 18.9,
  approaching 10.3). The "first met" times, the plane residual and the cues
  "Now move a little to the side" quoted for 154156 are the scan's own, from
  after the start, not the wait's.
- **Not flatness.** The thought was that a check before the start wants the
  page near one plane. None does once Vision outlines the page: the 12 mm
  sheet line (`sheetPlaneResidualMM`) only lets depth stand in for a page when
  there is no outline, and a start needs the outline anyway. 154222's depth
  map read 6.0 to 7.3 mm from one plane, 98 to 99.6 % valid, tracking normal.
- **Page and depth were one number.** Before the start, depth counted as met
  only on readings with the page check met, so `depth` repeated `page` in the
  log. Now it is depth alone: normal tracking and 60 % of the map valid.
- **The page check: "Move closer" for fine print, at its limits.** The trace
  keeps only the last 3 s of the wait. In them the page check failed only on
  the pixel floor: at 29.1 to 29.7 cm the spread had 9.82 to 10.07 photo
  pixels to the millimeter against the 10 asked, and spanned 79.3 to 80.0 % of
  the view against the 80 % beyond which the cue is not said. Both hover at
  their limits. Before a scan the cue has a patience (4 s), but any one
  reading that cleared it started the patience over, so at a limit it never
  gave way. The cue also makes the person move, which breaks steady and the
  3 s still-with-a-page clock. Replayed (ScanReplayTests), the 30 rows give
  the recorded cues and the recorded start to the row, once row -2.65 s is
  read as just under 80 % (the trace rounded it to 0.800; the recorded cue
  and `coarseSeconds` show it was under). Those rows held at the limit, with
  a moment's move every 2.5 s, never start on main (30 s: page and depth
  unmet 23.7 s, "Move closer" said 24 times), much as the log reads.
- **Steady.** Judged reading by reading from the phone's motion (smear under
  4 px); nothing about the page resets it. In the 3 s it was unmet only on
  three readings (4.1 to 4.5 px) while the person came 2 cm closer, as asked.
  What the other 14 s were cannot be told from 3 s of trace.
- **Changed, version 0.10.** "Move closer" for fine print, before a scan,
  counts its patience from when it was first said for the page; a clear
  shorter than 1 s (`coarseGraceSeconds`) does not start it over, and the
  patience is 2.5 s, not 4. Once said it now also clears only at a span of
  82 % of the view (`closerRoomClearShare`), not at the 80 % where it is no
  longer said: the held rows spanned 79.3 to 80.1 %, and every reading at
  80.0 % dropped the cue for the next to bring back ("Move closer", "Hold
  still to scan", "Move closer", three times over). The pixels already had
  theirs (clear at 5 % over 10 px/mm). The held rows now start at 3.4 s
  ("Move closer" from 0.3 s for 2.5 s, then the 0.6 s hold), with the cues
  "Hold still to scan", "Move closer", "Hold still to scan" and no more; the
  page lost for over a second and found again gets the cue afresh. Other
  limits already had their hysteresis (too
  near clears beyond 27 cm; the hold forgives breaks under 0.4 s; the
  fallback starts after 3 s still with a page outlined). Unchanged: a start
  still needs the page outlined, the page check, still, depth, not coming
  closer, and armed (the same page is not scanned twice). The eleven older
  dev scans' own readings, fed to "Start by itself", start when they did on
  main (nine at 0.6 s, 100333 at 0.7 s, 114130 at 1.1 s, 095100 and 100957
  never).
- **Recorded from version 0.10.** `scan.trace.idle` keeps up to a minute of
  readings, so a long wait can be replayed whole; `extent` is kept to 0.0001;
  `scan.wait.pageUnmetSeconds` says why the page check was unmet
  (`pixels`, `small`, `far`, `edge`, `near`, `noOutline`).
- **Not done.** The 20 s of 154222's wait before its trace, and all of
  154156, cannot be replayed; whether they were the same limit, Vision losing
  the curled page (outline unmet 5.8 and 18.9 s), or the hand, waits on the
  next capture. Not tried on a phone.

## 2026-12-16: cleanup 1 to 4, no change to any picture

- **Why.** `docs/STAGES.md` section 4 lays out twelve behaviour-preserving
  moves before the stages can be lifted out of `flattenCapture`. The first four
  are the ones that remove what blocked the rest: a check, options that stop
  changing, six loose log locals, and a function that called itself.
- **Done.** `tools/same_bytes.py` (hash list and compare) and
  `tools/count_limits.py` (the counts of section 5) with the dev-set list from
  main kept in `tools/baselines/`; the options no longer written inside
  `flattenCapture` (there were five writes, not four); `RunLog`; the restart
  as the driver's second call of a private `flattenOnce`.
- **Check.** Dev set, 98 scans, Linux, release: every `flattened.jpg` the same
  bytes as main; `flatten.json` the same with the timing fields left out (only
  `sheetMesh/*Seconds` and `sheetMesh/seconds` differ); 405 tests, none failing, as on main.

## 2026-12-16: cleanup 5 and 6, no change to any picture

- **Done.** The first-pass page search moved out of `flattenOnce` into
  `findPage` (returns `PageOutline`, in `Stages/FindPage.swift`); taking the
  page points, judging the page distance and lining the readings up moved into
  `stackDepth` (returns `DepthStack`, in `Stages/StackDepth.swift`). Code moved
  whole, in the same order; the one random stream (the page region's plane fit)
  is drawn in the same place. `parallaxOn` and `creaseOn` still ride along in
  the restart's options.
- **Left in place.** The gather step (load, choose frames, pose mode) stays in
  `flattenOnce`: the page search needs its results, and its warnings come first.
  The motion check stays in the fold-fit block, because the "readings nearest
  the photo" fallback is woven into it (row 7). The three hand-made
  `DepthReading`s were not merged: the last one is built from the reading's pose
  moved by the alignment, not the plain one, so `reading(band:)` waits for row 8/9.
- **Check.** Dev set, 98 scans, Linux, release: every `flattened.jpg` the same
  bytes as main (98 of 98); `flatten.json` the same with timings left out
  (98 of 98); 405 tests, none failing. `tools/count_limits.py`: bare limits in
  the driver 6, `flattenCapture` 26 lines; the stage-file limits are counted
  where they now live as before.

## 2026-12-16: motion readings kept with each scan

- **Why.** The sensor reads its rows one after another, so a moving hand bends the
  picture a little (rolling shutter). Correcting it needs the phone's motion, and a scan
  taken without it can never be corrected. So it is kept now and not used yet.
- **Done.** While a scan runs the phone's device motion is read at 100 Hz on its own
  queue (the last 120 s kept) and written as `motion.bin` beside the capture, named in
  `capture.json` as `motion`: rotation rate, user acceleration, gravity and attitude,
  on the same clock as the frame timestamps. FlattenKit reads it back (`Capture.motionSamples()`);
  nothing in the flattening uses it. It is in the zip with the rest and is kept when a
  scan's raw part is trimmed. No change to any picture.
- **Not tried.** Not built or run on a phone from here (no Xcode).

## 2026-12-16: Phase 0 decision recorded

- **Go.** The owner closed the feasibility question on 15 December: depth joined
  with evidence from the photos, parallax and shadows among it, can improve a
  scan substantially by modelling the paper's shape and rendering it flat.
- **What stays.** The tri-fold check remains a measure of quality, not a gate.
  Each technique still has to earn its place by measurement.
- First written up in PR 97, which had gone stale; this entry replaces it.

## 2026-12-17: cleanup 7, no change to any picture

- **Done.** Fitting the surface moved out of `flattenOnce` into `fitFolds`
  (returns `SheetSurface`, in `Stages/FitFolds.swift`): the burst check with its
  fall back to the readings nearest the photo or to one reading, the fold fit,
  placing the photo, and the optional photo relief (`photoRelief`). Code moved
  whole, in the same order. The two switches the relief turns (parallax relief,
  the crease layer) come back in the record and reach the restart and the net as
  before. The profile dump for `FLATSCAN_EDGE_VERBOSE` is a helper.
- **Where the record differs from `docs/STAGES.md`.** It holds the whole
  `FoldFitResult` in the page's frame, not a model, bounds and residuals apart:
  the model in the world's frame is made later, and rows 8 to 12 still read the
  fit. It carries the points, poses, times and alignment as the fit left them,
  and where the photo was taken from, because the fall back cuts them down
  after stacking. `folds` is worked out from the fit's creases and nothing reads
  it yet. The net, the page as the net left it, the plain model and `isFlat`
  come with rows 9 to 12.
- **Check.** Dev set, 98 scans, Linux, release: every `flattened.jpg` the same
  bytes as main (98 of 98); `flatten.json` the same with timings left out
  (98 of 98); 407 tests, none failing. Nine scans (folded, crumpled, thirds,
  sweeps, curled and zigzag mail, a book) run five more ways, with parallax
  relief, photo relief and the crease layer on, alone and together, on the
  commit before and on this one: 45 of 45 pictures and `flatten.json` the same.

## 2026-12-16: the Shape view (version 0.11)

- **What.** Each page made from now on keeps a small `shape.bin` (about 80 KB):
  72 by about 52 points laid over the flattened picture, each with where that
  paper point was in space, in meters. A new Shape tab on the page shows it as a
  white sheet to turn about, with the real height and no colour for depth. A
  switch puts the flattened picture on it.
- **How.** Points come from the fine net when the page was fitted with one,
  otherwise from the fold model: the same surface the picture was made through.
  The file is in the sheet's own frame, so a quarter turn of the saved picture
  only changes the texture, and the tab follows it. Old pages have no file and
  no tab. Tested in `PageShapeTests`; the drawing is SceneKit and was not run
  on a phone.
- **Seen in the simulator.** The sample page and a simulated two-page scan, on a
  402- and a 375-point-wide phone. Fixed there: Printed stopped the app (SceneKit
  was given the JPEG as loaded, in a pixel format Metal refuses; the picture is
  now always drawn afresh); the picture was upside down (no v flip is needed);
  a page saved turned showed sideways (the sheet now turns with its picture, so
  its top is at the far edge); and the key light is lower, as a 12 mm bow barely
  shaded before. Double-tap resets the view; the five tabs fit at 375 points.

## 2026-12-17: result screen tidy (version 0.13)

- **Rotate and Done were one button.** On iOS 26 the top bar draws one glass
  capsule round everything in a bar item, and the two buttons sat in one item.
  They are now two items with a fixed gap, each at least 44 points, labelled
  "Rotate" and "Done". The scan's name still gives way first.
- **One warning, once.** The same sentence showed in the banner, the orange
  "Check:" heading and again in red. The red line is left out when the heading
  already says it; other warnings still show.
- **Photo follows the page.** The Photo tab now turns the photo (in the view only, the file is kept as taken) by the page's saved quarter turns, so it matches Flattened.
- Not checked on a phone (no Xcode here): the UI tour now asserts both buttons
  exist apart.
- **Seen in the simulator** (a simulated scan, and the sample page given two
  warnings for the look, on 402- and 375-point phones). Two buttons with a gap,
  and the top row fits at 375 points. Fixed there: the photo was a quarter turn
  ahead of Flattened at every turn, as it is loaded already marked with the one
  turn every saved page gets when made; it is now turned by the turns beyond
  that one. And the red repeat is matched by name, not by text: the report
  names the warning the heading was made from, as a blur, glare or shadow
  heading words the same thing differently from its red sentence.

## 2026-12-17: cleanup 8 to 10, no change to any picture

- **Done.** Three more steps moved out of `flattenOnce`, one commit each, code moved
  whole and in the same order. Row 8: judging the outline on the unfolded sheet
  (`judgeOutline` in `Stages/JudgeOutline.swift`, returns `PageJudgement`); the driver
  still starts again when it does not hold. Row 9: settling the fine net (`fitNet` in
  `Stages/FitNet.swift`); the net and the page as it left it are now on `SheetSurface`.
  Row 10: unrolling the photo, up to the second unrolling where paper runs past
  (`unroll` in `Stages/Unroll.swift`, returns `FlatPicture`).
- **Where the records differ from `docs/STAGES.md`.** `PageJudgement` has no list of
  cuts and no one limit field: the cuts keep writing their warnings as before, and
  the limit is still `options.edges.minConfidence`. It keeps the confidence before
  rounding, for the restart's log line. `SheetSurface` takes the whole `SheetMeshFit`
  (`net`) rather than its mesh and summary apart, and `page`. `SheetSurface.folds` is
  left as it was: worked out from the fit's creases only, since nothing reads it and
  the net's creases would change nothing that is read. `FlatPicture` is the picture,
  layout, DPI, turn, the box shown and the page margin; the trim, clean, corners and
  fold lines wait for rows 11 and 12.
- **Seam for row 10.** It stops where the picture has been made and made again. The
  trim, shading and cleaning that follow in the driver belong to row 11
  (`finishPagePicture`) and are not touched; the driver unpacks the record into the
  locals they use.
- **Check.** Dev set, 98 scans, Linux, release: every `flattened.jpg` the same bytes
  as main (98 of 98); `flatten.json` and `log.txt` the same with timings left out
  (98 of 98 each); 412 tests, none failing. Nine scans run eight more ways (parallax
  relief, photo relief, the crease layer, the pairs of these, no page search, a small
  picture size cap, ends-and-folds) on the commit before and on this one: 72 of 72
  pictures, `flatten.json` and logs the same; whole verbose edge logs of 62 runs the
  same.
## 2026-12-17: a flashlight button (version 0.12)

- **What.** The scan screen has a flashlight button, top right beside Details,
  on phones that have a torch. It is never turned on by itself. When the light
  has been too dark for 1.5 s and the torch is off, the button lights up and the
  instruction reads "Low light. Turn on the flashlight?" in place of "More
  light". Switched off by hand, it is not offered again until the app returns
  from the background. It goes off when the screen goes away, the session
  pauses or the app leaves the foreground.
- **Why not automatic.** Light from the phone changes the picture: glare on
  gloss, and no fold shadows. The person decides.
- **How.** The torch is set through the capture device ARKit runs, at level 0.5
  (an untuned guess, to limit the hot spot on glossy paper). The offer is data in
  `ScanRules` (`ScanScreen.lowLight`, `TorchOfferWatch`, `offeringTorch`), tested in
  `TorchOfferTests`; the rules' own decisions and recorded scans are unchanged.
  Each photo records `torchOn` and `torchLevel` in capture.json; flattening does
  not read them.
- **Not seen on a phone.** The torch itself, the highlight and the level were
  not run on a device. The simulator shows the button as a state toggle only.

## 2026-12-17: cleanup 11 and 12, no change to any picture

- **Done.** Row 11: `finishPagePicture` (Trim.swift) is cut into three functions,
  called in the same order from the same function with the same signature:
  find the paper's edge and clean the rim (`findTrimAndCleanRim`, returns `TrimFound`),
  even the light (`shadePage`), and paint, crop, square and size the page
  (`paintAndSquarePage`). Shading stays inside the trim. Row 12: the clean, the plain
  picture and the summary are lifted out of `flattenOnce` into `cleanPage`
  (`Stages/CleanPage.swift`, returns `CleanPicture`), `makePlain` (`Stages/MakePlain.swift`,
  returns `PlainPicture`) and `summarise` (`Stages/Summarise.swift`). `flattenOnce` is now
  151 lines (was 350), a list of stages. Code moved whole, in the same order.
- **Where the records differ from `docs/STAGES.md`.** `CleanPicture` also holds the
  scale to paper, the squaring and the edge-straightening report, because the summary
  reads them; the wrinkle report is made in `summarise`, not in the clean, because it
  reads `pageFound` from the summary just built. It has no `foldLinesPixel` or
  boundary list (nothing reads them). `PlainPicture` is the three optional pieces
  as they were. `summarise` takes the stage records and a few loose values (the plane,
  the pose mode, the page confidence, the edge time), not one record of everything.
- **Baseline.** `tools/baselines/dev-main-f15e4b5.sha1` lists the 102 dev scans (four
  book scans were added to the dev set on 16 December). The old list of 98 is kept; the
  98 are the same bytes in both.
- **Check.** Dev set, 102 scans, Linux, release: the 98 old scans have the same
  `flattened.jpg` bytes as the old list and as the run of main before this change; all
  102 have the same `flattened.jpg`, `flatten.json` and `log.txt` (timings left out) as
  main; 417 tests, none failing. Plain pictures: 24 scans run through the analyser on
  main and on this build, `flattened` and `plain` both the same bytes. Nine scans run
  twelve ways (parallax, photo relief, crease layer, the two pairs, no page search,
  a small picture cap, ends-and-folds, no squaring, no shading, no line polish, no
  edge straightening): 108 of 108 the same in picture, `flatten.json` and log.

## 2026-12-17: result screen order (version 0.14)

The page screen was hard to read at a glance: three ways to scan again, the
warning twice, and "Done" lost among small buttons. Reordered; flattening is
not touched.

- **Done is the main button.** Filled, in the app's colour, top right.
- **One way to scan again.** The note's "Scan again" button is gone; "Rescan" in
  the bottom bar is the only one, and it takes the note's colour (amber, red for
  a clear fault) when the page is flagged.
- **Redo is now "Process again"**, in a More menu (the dots) at the top left.
  The look button ("Original" and the others) stays in the bottom bar: it is not
  a switch for the unprocessed photo (the Photo tab shows that), it picks how the
  page is shown and saved.
- **The title is "Page 2 of 5"**, not the capture's folder name. The bottom bar no
  longer repeats it; it says "Worth a look" or "Needs a new scan" only when the
  page is flagged.
- **The warning is said once**, in the note. The big "Check:" line is gone. The
  numbers, the text-reading line and any other warning are under a closed
  "Details" line below the picture; the picture has the room. The Shape tab keeps
  one short line of help.
- **Seen in the simulator** (iPhone 18 Pro and a 375 pt phone, default and
  accessibility XL text, with a temporarily flagged sample): it built as written.
  Fixed there:
  - A page with no note (opened from Captures, or a page whose mark is fine) had
    lost its verdict: "Check: …" or "Retake: …" now shows under the picture
    there, in its colour, and its warning is not told again under Details.
  - The note moved from above the page's bar to under it: above, at
    accessibility sizes, the bar was drawn over the picture choice.
  - At accessibility sizes, with a note, a failure line and Details open, the
    picture was squeezed to nothing. The picture keeps at least 80 pt there
    (140 pt otherwise), open Details at most 100 pt, the note shrinks then stops
    at three lines, a failure line at two (four otherwise).
  - The Shape tab's help is one line at every size: shorter words where the whole
    sentence does not fit.
## 2026-12-17: cleanup 13 to 15, no change to any picture

- **Done.** Row 13: the loose values of the driver now sit on records (the plane and the
  pose mode on `SheetSurface`, the trim options on `FlatPicture`, the confidence, its cuts
  and the page-search seconds on `PageJudgement`), and `flatten.json` gains two keys,
  `confidenceCuts` and `folds`. Row 14: the paper and table tests of six files are in
  `PaperModel.swift` as named functions, each the expression it was, none merged with
  another. Row 15: the depth sensor's figures are in `SensorFacts.swift`, and the driver's
  one-panel-and-bulge-under-5-mm test is `FoldModel.isFlat`.
- **Not the same test, so kept as two.** The 5 mm bulge test and `paperSnapAllowance`'s
  3 mm single-plane RMS both say "flat" but ask different questions; the second keeps its
  own named limit. In the page search the "paper in another light" test (0.12 of colour,
  0.35 to 1.3 of light) and the "paper in the same light" test (0.16) are two functions;
  likewise the runs-past test (`Double`, 0.16 of the page's own colour). No literal was
  used as `Float` in one place and `Double` in another, so no constant was split by type.
- **Where the records differ from `docs/STAGES.md`.** See "As built" there.
- **Check.** See the pull request: dev set (102), plain pictures, nine scans twelve ways,
  417 tests.

## 2026-12-17: cleanup 16 to 18, no change to any picture

- **Done.** Row 16: the limits whose meaning is known are named by hand, with their unit or
  share (`PaperModel.swift`, the cut thresholds of `JudgeOutline.swift`, the two-search choice,
  the turn and least DPI of the unroll, metres per inch). A first pass that named every literal
  with a script-proposed name (`gapLimit`, `xFactor`) was taken out again: the name said
  nothing the number did not. Unit conversions, roundings, guards and unexplained limits stay
  literals until a scored change touches them. Row 17: the fields of the 17 options structs
  are written in their bins; nothing renamed or removed. Row 18: the ablation table, in
  `docs/STAGES.md` section 5; `tools/ablate.py` counts the pictures that change as well as the
  outlines, and the scans each cut of the outline's confidence fired on.
- **Not done, and why.** Row 16: naming the other limits (they stay literals; the
  files of "the rest" are untouched). Row 17: switches as names of `without`, method fields as
  constants, choices in `FlattenOptions.choices`, derived fields out of the structs. The
  analyser's `--mesh-opt`, `--crease-opt`, `--parallax-opt` and `--page-opt` and the tests set
  almost every field. Of the 62 method fields, 15 that nothing outside the kit names are read by
  no code at all; they are left in place for a scored change.
- **Baseline.** `tools/baselines/dev-main-6cf2720.sha1` lists the 105 dev scans
  (three textbook scans were added to the dev set). The 102 old scans are the same
  bytes as in `dev-main-f15e4b5.sha1`.
- **Counts** (`tools/count_limits.py`, total with named and unnamed in brackets): stage
  files and `PaperModel` 195 (3, 192) to 192 (41, 151); everything else unchanged
  (PageEdges 626, SheetMesh 411, Trim 257, clean group 324, driver 6).
- **Check.** Dev set, 105 scans, Linux, release: every `flattened.jpg` the same bytes
  as the new baseline (105 of 105); `flatten.json` and `log.txt` the same as the run of
  main with timings left out (105 of 105 each, with `confidenceCuts` and `folds`
  compared); 417 tests, none failing. Plain pictures: 24 scans through the analyser on
  main and on this build, `flattened` and `plain` both the same bytes (24 of 24). Nine
  scans run twelve ways (parallax, photo relief, crease layer, the pairs, no page
  search, a small picture cap, ends-and-folds, no squaring, no shading, no line polish,
  no edge straightening): 108 of 108 the same in picture, `flatten.json` and log. Whole
  verbose edge logs of 63 runs (the five relief variants on nine scans, and 18 default
  runs) the same.
- **Ablation** (dev set, 105 scans; counts only). Of the 27 rules of the page search,
  4 change no picture (`cliff-patch`, `band`, `runs-past`, `check-rectangle`) and 14 move
  two outlines or fewer; the terms of the score move the most (`t-angle` 27 outlines,
  `t-depth` 15, `t-step-down` 13). `check-rectangle` fired on 28 scans and moved none.
  Of 17 other switches none changes no picture; six change pictures and no outline.
## 2026-12-17: Shape on self-flattened pages, Details clipped (version 0.15)

- **Shape tab, guarded.** The owner saw no Shape tab on book pages scanned on 0.10,
  before `shape.bin` existed; that is the expected gap for old pages ("Process
  again" writes it). The two-page simulator test now opens page 1 of the
  document it scanned and flattened itself, checks the Shape tab is offered and
  shows the shape, then closes the app, opens it again (without `-simCapture`,
  which would clear the captures) and checks again. The screen tour saw only
  the sample page, whose shape is written for it.
- **Details clipped.** On the phone, with Details open on the Text tab, a
  scrolled line was drawn half under the "Details" line. The notes' scroll area
  is clipped now; checked on all five tabs at default and accessibility XL
  text in the simulator.

## 2026-12-17: outline by one score, step 1 (no change to any picture)

The first new work after the cleanup. The plan is six steps (`docs/STAGES.md`
section 6); this is the first, and it changes no outline.

- **The frame.** Each page search puts its candidates into one pool
  (`OutlinePool`): the 400 best of each attempt of the line search, the 100
  best of its small sheets, and in the second search the outline of the first.
  One judge (`OutlineJudge.swift`) measures any four corners from the picture
  and the depth alone and scores them with eleven weighted terms; one of the
  terms is agreement between proposers.
- **The record.** `flatten.json` has two new optional keys: `outlineScore`,
  and `outlineMargin`, the chosen outline's score less that of the best
  candidate that is a different outline (negative when the judge would take
  another). `flatscan-analyze --outline-pool` writes the whole pool;
  `tools/outline_judge.py` reports on it and fits the weights.
- **Measured, 105 dev scans.** The judge's best is the chosen outline on 90 of
  100 searches and 89 of 97 pages found. Run as the chooser (a local patch,
  not in the code) it changed 17 scans: 4 better, 11 worse, 2 mixed. Better:
  two books with no page became the whole spread (reading errors 30.9 % to
  0.6 %, 4.9 % to 0.5 %), the dropped page of 162312 came back, the sideways
  book 191443 became the whole spread. Worse: three pages lost, sheets C
  143550 and 155315 cut short, three spreads cut to one page, the band of
  094826 cut off, the envelope taken for the note on 100942, the banknote
  100824 cut. Sheet B: none changed. So the rules still choose.
- **What is missing.** One evidence term, "the sheet goes on": the judge sees
  paper beyond a side only by the rim's own colour, not a band of another
  colour, the other page of a spread, or print running on. That is what the
  rules `carry`, `band`, `whole-sheet`, `print-block` and `leaning` decide.
  Also missing: marked true outlines (the weights are fitted to the rules'
  choices), and the Vision masks, which no capture records.
- **The margin.** Under 0 on 10 of 97 pages, under 0.05 on 15. Of four known
  wrong or doubtful outlines it is under 0.05 on all four; the present mark
  (confidence under 0.7) flags one. It misses a sheet 5 % too long (232919).
  The mark does not read the margin yet: without marked outlines its false
  alarms cannot be counted. That is step 2.
- **Checked.** Every dev `flattened.jpg` the same bytes as main; `flatten.json`
  the same but for the two keys and timings. The page search is about a
  quarter of a second slower a scan on the Linux machine. No app change, no
  version change. Not run: held-out, the Mac, the phone.

## 2026-12-17: outline by one score, steps 2 and 3; a thin margin marks "to check" (version 0.16)

Steps 2 and 3 of six (`docs/STAGES.md` section 6). No outline and no picture changes; the mark
"to check" changes on two dev scans.

- **Marked outlines.** Every dev scan's true outline was marked by eye in the captures
  repository (67 sheets, 38 spreads). Each pool records where its picture lies in the photo, and
  `tools/outline_judge.py truth` compares every candidate with the mark in the photo: overlap,
  and the worst corner in mm. FlattenKit does not read the marks.
- **Main, against the mark** (right: overlap 0.95 or more; no page is wrong): the rules' outline
  is right on 72 of 105. Sheets A and C 14 of 21, sheet B 9 of 9, sheet D 4 of 4, real documents
  45 of 71. Wrong: 8 with no page, 7 far off (the banknote, three spreads cut to one page, three
  books with their covers taken in), 18 near the line at 0.90 to 0.95 (curled letters, crumpled
  sheets C, books). A right outline is in the pool on 90.
- **Weights fitted to the marks**, not to the rules (five folds within dev, then on all, rounded
  to a twentieth). The judge's best is right on 79 with the step 2 terms, against 77 with the
  step 1 weights and 72 for the rules.
- **The mark.** A margin under −0.10 cuts the page's confidence by 0.6 (`thin-margin` in
  `confidenceCuts`, with a warning), which marks it "to check". On the 97 dev pages found the mark
  now flags 5 of the 25 wrong outlines (3 before: 083800, 100824, 162312; new: 162334, 191443) and
  none of the 72 right ones. The nearest right page is at −0.030 (120328); −0.05 would also flag
  143550 and 114130 but leaves little room on weights fitted to these same scans. The 18 outlines
  that are wrong by a little have wide margins: the margin does not see them.
- **New terms** (step 3): `sidesRunOn` (the sides that meet a side run on past it as edges, with
  no step down there; −0.25) and `holdsASheet` (the outline holds a smaller, lighter sheet lying
  on what its rim is: the note on the envelope; −0.15). Print on paper beyond a side was tried
  and taken out: it fitted as a reward (the page edges round books look like it). With them the
  judge is right on 78 to 80 of 105 counted on the fold left out. `tableInside` (step 1) now
  weighs 0, a candidate for removal.
- **Not the chooser yet.** On the 15 scans where a take-the-other rule fired, the judge is right
  on 9; not on the band of 094826 (cut off), 122121 (no page by the rules either), and four near
  the line (143550, 155315, 144909, 232750).
- **The judge as chooser** (one run, a local patch): 14 scans change, all real documents. Better
  by the mark on 8 (the banknote, 122121, five books: 172012 and 172247 found, reading errors 4.9
  to 0.5 % and 30.9 to 0.6 %; 162312, 162334 and 191443 the whole spread; 114130). Worse on 6: two
  curled letters (083800 loses its page), the band of 094826, the envelope for the note on 100942,
  and the spreads 114157 and 120419 cut to one page (reading errors 30.9 to 62.5 %, 13.0 to
  38.7 %). Sheets A, B, C and D: none changed. So the rules still choose.
- **Checked.** 425 tests pass. Every dev `flattened.jpg` is the same bytes as
  `tools/baselines/dev-main-6cf2720.sha1`; `flatten.json` differs by the score, the margin and, on
  four scans (100824, 162312, 162334, 191443), the confidence, its cuts and one warning. Not run:
  held-out, the Mac, the phone.

## 2026-12-17: outline by one score, a proposer of the paper's four corners (no change to any picture)

- **Why.** The pool held a right outline on 90 of 105 dev scans, so the judge could not pass
  step 3's test whatever its terms. The 15 without one were looked at one by one: two curled
  letters, three sheets C folded in thirds with their ends standing up, four crumpled sheets C,
  three open books, a spiral-bound cover, and two whose marks are in doubt (a sign with a hidden
  corner, a round coaster). In none was the right outline made and then dropped from the 400
  kept. On the sheets the sides are not straight in the search's picture (the lift falls short at
  a lifted rim), so four lines along them lie 2 to 30 mm inside the four corners, always inside;
  on the books the far side is an arch never traced as a line.
- **Built.** One proposer, `paper-region` (`OutlineProposers.swift`): the paper about each of the
  pool's four best outlines is grown as a region of one paper on 3 mm cells, and the four corners
  of its hull are a candidate. It is no witness for the others in the agreement term, and counts
  the witnesses of the outline it was made from. The rules do not read the pool.
- **The ceiling** rose from 90 to 100 of 105 (sheets A and C 14 to 20 of 21, real documents 63 to
  67 of 71). Still none on 095100, 100957, 122121, 171243, 233220 (0.948).
- **The judge did not move.** Top pick right on 79 with the kit's weights, as before (75 refitted
  and counted on the fifth left out, 75 on main's pool by the same fit). It takes none of the
  ten newly right outlines: the four corners of a bowed sheet have less of their sides on an edge
  and are 5 to 14° off square in the picture, and the evidence presumes straight sides that meet
  square. Step 3's test fails on the same six scans.
- **Tried and not kept** (in the script, on the dev marks): support from the paper's rim along a
  bowed side, the share of the paper beyond the outline, relief on `offSquare` where the rim
  follows. Gains of one to three scans on the fold left out, or losses; none trusted. A raised
  thing found from the height map alone (122121) was not built for one scan.
- **The fit** in `outline_judge.py truth` is now a smooth count held near the kit's weights; the
  logistic fit fell apart with unreachable right outlines in the pool (55 on the fold left
  out). On main's pool the new fit gives 75 where the old gave 78. No weight was changed.
- **The judge as chooser**, run again: 14 scans change, all real documents; 7 better (five books,
  122121, 114130), 7 worse (083624, 083800, 094826, 100942, 114157, 120419 as before, and now
  the banknote 100824, where the judge takes a region of part of the note). Right by the final
  outline 73 against the rules' 69. The rules still choose; version 0.16 stays.
- **Checked.** 431 tests pass. Every dev `flattened.jpg` is the same bytes as
  `tools/baselines/dev-main-6cf2720.sha1`; `flatten.json` differs by the margin of 100824 only
  (marked before and after); every `eval_loop` score is the same. The page search took 0.41 s a
  scan before and after. Not run: held-out, the Mac, the phone.

## 2026-12-17: outline by one score, the side of a sheet that does not lie flat (version 0.17; no change to any picture)

- **Why.** The judge took none of the ten right outlines the `paper-region` proposer had made
  available: the four corners of a curled, folded or crumpled sheet have no edge under the
  straight lines between them and are 5 to 14° off square in the search's picture. The evidence
  presumed straight sides that meet square.
- **Built** (`OutlineJudge.swift`): one change to how a side is measured. The heights just
  inside a side say how far it may bow: 2 mm for each mm they leave a straight line, 30 mm at
  most, nothing on a flat sheet. Within that reach the side is the path of edge pixels between
  its two corners, and the edge share, the colours inside and beyond, and the step in height are
  all read along that path. A corner counts as off square only beyond the turn that the bow of
  its two sides allows. A flat sheet's sides are measured exactly as before. No weight changed
  and no term was added.
- **The judge's top pick** is right on 81 of 105 dev scans with the kit's weights (79 before)
  and on 81 refitted and counted on the fifth left out (75 before): sheets A and C 16 (13),
  sheet B 9, sheet D 4, real documents 52 (53). Six picks become right (four of the ten new
  outlines: 143532, 143550, 171155, 171347; and 083624, 144909), four stop being right, each for
  an outline near the line (100942, 120419, 154432, 191253). Mean overlap of the pick 0.945 to
  0.952. Of the other six new outlines, four are now 0.03 to 0.12 of score behind a line outline
  they nearly coincide with (0.4 to 0.7 before); 083754 is still 0.41 behind; 083806 is no
  longer proposed in the search that gave the outline (the region's seeds moved).
- **Step 3's test still fails**: of the 15 scans a take-the-other rule decides, the judge is
  wrong on 5 (155315, 232750, 094826, 100942, 122121), 6 before.
- **The judge as chooser**, run a third time: 17 scans change; 9 better (171155 is new: no page
  to 0.96, reading errors 48 % to 4 %), 8 worse (083800, 094826, 100824, 100942, 114157, 120419
  as before; 083624 by less; 083612 new, by reading errors). Right by the final outline 74
  against the rules' 69. Eight worse by case, so the rules still choose; version 0.16 stays and
  there is no new baseline.
- **Tried and not built**: corners lifted into three dimensions by the height map (the same
  angles within a degree); one fixed reach for every side; the path with colours read across the
  straight line; 3 and 5 mm of bow per mm off flat. Not covered, and given no term each: the
  gutter of a spread (114157, 120419), the band of 094826, the note on the envelope, a crumpled
  side pulled in without being lifted (233435).
- **The mark "to check"** changes on one scan: 143550 is now flagged (margin −0.06 to −0.19).
  The search's outline there is wrong (0.91), the page's final outline right (0.98).
  The mark is something the person sees, so the version is 0.17: it changes only the mark, no
  picture, and there is no new picture baseline.
- **Checked.** 433 tests pass (two new). Every dev `flattened.jpg` is the same bytes as
  `tools/baselines/dev-main-6cf2720.sha1`; every `eval_loop` score is the same. The page
  search takes about 0.2 s a scan longer (0.36 s to 0.55 s, serial, on the Linux machine). Not
  run: held-out, the Mac, the phone.

## 2026-12-17: outline by one score, the judge's wrong picks taken to their causes, and the gutter of a spread (version 0.18; no change to any picture, none to any mark on dev)

The eight scans the judge as chooser made worse and the five of step 3's test it failed were
each taken to a cause; one cause was a fault in the evidence that could be put right by what a
spread is, and was. The rules still choose. `docs/STAGES.md` section 6 has the table.

- **The diagnosis.** Of the eight worse scans the judge picked wrong on six and right on two.
  Wrong evidence: the gutter of a book counted in full as steps inside (114157, 120419); a step
  read across the cut side of a sheet that does not lie flat (the banknote 100824). Missing
  evidence: nothing says a band at the sheet's own height is the sheet's (094826; `sheetRunsOn`
  does bite there, 0.73, but the band's one-colour rim outweighs it); nothing sees a smaller
  sheet lying on a dark one (100942). A stage after the choice: on 083612 and 083624 the judge's
  pick is right (0.95, 0.96; the rules' 0.91, 0.93) and the surface fit that follows takes four
  panels where it took a curve, and reads worse; on 083800 a wrong pick becomes no page because
  nothing else is tried (step 6). Of step 3's other failures two are within the mark's doubt
  (155315, 232750, each under 0.01 short of right) and one has no right candidate (122121).
- **A gutter is no step inside** (`stepsAtAGutter`): the steps in the one band across the
  outline, near its middle, that holds more of them than the strips beside it are a spread's
  gutter and are left out of `stepsInside`. No weight changed.
- **`tableInside` is taken out** with its measurement: at weight 0 since step 2, and it earns
  none (three pools fewer at −0.1 or −0.3; nothing on the fold left out in the fit).
- **Each side is measured once** for all the outlines that share it. Every dev pool is the same
  bytes with and without; the page search is 0.12 s a scan quicker (0.52 s to 0.40 s, serial,
  on the Linux machine; 0.36 s before the side model).
- **The judge's top pick**: right on 81 of 105 with the kit's weights (81 before) and 80 on the
  fold left out (81 before). The gutter does not move the fold-left-out count: over six ways of
  dealing the folds the mean is 78.2 before and after, over all 185 searches 135 and 135. It
  earns one pool of 185 with the kit's weights (142 against 141), the spread in place of a page
  on both books' first search, and a refitted weight of `stepsInside` with the right sign
  (−1.34; +0.2 before). Kept on those and on the trial below; said here so that nobody reads
  it as a gain on the held count.
- **Step 3's test still fails** on the same 5 of 15 with the kit's weights.
- **The judge as chooser**, run a fourth time: 14 scans change; 8 better, 6 worse (9 and 8
  before). Both books are off the worse list. 171155 is off the better list by the trial's
  rule (the judge's right pick is now within 0.9 of the rules' outline, so the rules' corners
  are kept, and they fail as before). Right by the final outline 73 against the rules' 69. Six
  worse by case, so the rules still choose and there is no new picture baseline.
- **Tried and not built**: `sheetRunsOn` counted only where what lies beyond is not the table,
  or across a step down; the rim's one colour side by side; `holdsASheet` in any light; a
  `paper-region` only where it covers its seed; every weight moved alone. None gained.
- **The version is 0.18 though no picture and no mark changes on dev.** The margin behind the
  mark "to check" changes on six scans (114430, 114521, 170924, 171822, and 162334 and 191443,
  flagged before and after), so the mark may change on a scan outside the dev set.
- **Checked.** 435 tests pass (two new). Every dev `flattened.jpg` is the same bytes as
  `tools/baselines/dev-main-6cf2720.sha1`; every `eval_loop` score, every confidence and every
  mark is the same. Not run: held-out, the Mac, the phone.

## 2026-12-17: a photo whose camera numbers are not numbers (version 0.19)

A scan on the phone could not be opened: "capture.json is not valid: … Expected value of type
Double. Path: stills[0].intrinsics[0]". ARKit's high-resolution still had come back with
intrinsics that were not finite; the app wrote the record as it was, its encoder turned the
numbers into the strings "NaN", and every reader refused the whole capture for it. Flattened
and Plain stayed empty, and Process again failed the same way. The Photo tab said the photo
could not be read because it finds the photo's file through capture.json: the file itself was
never the trouble.

- **At capture.** A photo whose calibration or pose holds a number that is not finite, whose
  focal length is not positive, or whose picture has no pixels is a failed photo: not written,
  counted and noted in the capture's warnings, and asked for again as a photo that failed with
  an error is. A scan left with no photo ends as one with none does ("The camera gave no
  photo …"). A video frame whose calibration or pose is not all numbers is not written either.
- **On reading.** FlattenKit leaves out a still record that does not decode or holds such
  numbers, says so in the capture's warnings (`skippedStills`), and uses the rest: another
  photo when there is one. With none left the error is "This scan's photo was not saved
  properly; scan the page again." The app's own reader takes "NaN" back as a number, so its
  Captures list no longer calls such a capture incomplete, and counts only the usable photos.
  The Photo tab shows the first `image_*.jpg` of the folder when capture.json names none that
  reads.
- **On a phone that already has such a scan**: Process again flattens it from another photo if
  the scan kept one; if not it says in those words to scan the page again, and the Photo tab
  shows the photo.
- **Checked.** 438 tests pass (three new: a still with "NaN" intrinsics is left out and the
  capture still reads; one with a zero focal length too; with no photo left the error is the
  plain sentence). Every dev picture is the same bytes as `tools/baselines/dev-main-6cf2720.sha1`
  (105 files, 0 cases differ). There is no unit-test target in the app, so the capture guard
  has none. Not run: held-out, the Mac, the phone; the app is built by CI only.

## 2026-12-18: open books, and the judge chooses the outline of a spread (version 0.21)

Thirty-two scans joined the set, most of them thick open books: 16 to dev (121 scans now, 48 of
them books) and 16 held out, not opened. On main three of the 14 new dev books came out as one
page or a loose outline marked "to check" and two as no page. Detail and tables:
`docs/STAGES.md` section 6.

- **Diagnosis.** The spread is in the pool on every new book (0.949 at worst) and on 45 of the
  48 books: no proposer was missing. The rules lose it in two ways. A deep gutter is a step in
  the heights inside the outline, which they hold for two things lying together, and refuse
  (no page). The block of page edges at the fore-edge is paper-coloured, so that side is
  discounted and the gutter is the strongest line (one page, or one page too weak to accept).
  The arching of the pages breaks nothing by itself.
- **Built: a gutter is a valley** (`gutterValley`). Along a line across the outline near its
  middle the heights lie 3 mm or more under both shoulders 20 to 40 mm away. An outline with
  such a valley along 0.75 of its middle is a spread (`isASpread`). It is evidence with no
  weight in the score: it names the class.
- **Built: a spread is the judge's to choose** (the switch `judge-spread`). Where the judge's
  first outline in a search is a spread and is not the rules' outline, it is the search's
  outline, with a confidence from its lead. This is step 4 of the path for one class of
  outline, told by a thing measured in the heights.
- **Result.** 15 of the 121 dev scans change, all books: 12 better, none worse, 3 the same by
  the outline. Five books go from no page to the spread (171155, 172012, 172247, 134519,
  182806; reading errors on the three with a text 48.4, 4.9 and 30.9 % to 3.2, 0.5 and 0.6 %)
  and five from one page to the spread (162312, 162334, 191443, 134555, 160524). The outline
  chosen is right on 90 of 121 by the mark (81 on main; books 33 of 48 against 24). The
  judge's own count did not move (no term or weight changed): 91 with the kit's weights, 89 on
  the fold left out. `eval_loop` counts one scan worse, 162312: its text lines bend 0.14 mm
  against 0.10, over the whole spread where it was one page. 134510 is now marked "to check"
  (0.94 by the mark before and after).
- **Tried and not built**: a spread proposer (not needed); a step down that rises again read
  as a valley's wall and no end of the sheet (no gain on the fold left out, fewer pools right).
- **Not put right**: 123917, a sheet beside a laptop's lid, taken in with the lid (the judge
  agrees with the rules; evidence that is missing). 171243 and 171347, books with no page and
  a valley too short for the class. Outlines at 0.93 to 0.94 that stop short of the block of
  page edges the mark takes in.
- **Checked.** 440 tests pass (two new). Of the 105 pictures of
  `tools/baselines/dev-main-6cf2720.sha1`, 97 are the same bytes and 8 differ, all books the
  judge now chooses (114130, 120328, 171155, 172012, 172247, 162312, 162334, 191443). New list
  of 121: `tools/baselines/dev-kit-82e3aeff30d0.sha1`. The page search is 0.02 to 0.04 s a scan
  slower. Not run: held-out, the Mac, the phone.

## 2026-12-18: landscape (version 0.22)

The owner scans open books and wants to hold the phone sideways. The app now turns with the
phone: portrait and both landscapes, never upside down, iPhone only.

- **The scan screen sideways.** The picture fills the long side at the sensor's own 4:3; the
  controls stand in a column at its trailing edge: the Scan/Manual picker, "Start by itself"
  and Manual's summary at the top, Documents above the shutter in the column's middle, Done
  and the gear below it, then the page strip and any message. What does not fit above or below
  the shutter scrolls there, so nothing is drawn over anything at the accessibility sizes. The
  instruction stays at the top of the picture (it stops growing at a smaller size sideways,
  where the picture is low); the flashlight and Details stay in the picture's corners. Upright
  the screen is as it was. One layout changes its axis, so the camera view is the same view
  either way: turning the phone mid-scan neither ends the scan nor runs the AR session again.
- **The outline and the cues.** The page finder kept its outline in the view, put there with
  ARKit's `displayTransform` for portrait whatever the screen did. It now keeps the outline in
  the sensor's picture and measures it there: a quarter or half turn of the unit square keeps
  the area, the margin at the edge and the extent, so "whole page in view" and the other scan
  rules read the same numbers however the phone is held (and as before upright). The recorder
  puts the outline into the view for each frame with `displayTransform` for the interface
  orientation and the view's shape (`ViewOrientation`), and notes which way the screen stood;
  the screen draws it only while it still stands so, for the moment a turn takes. The guided
  sweep's arrow is turned the same way, from the slide's line in the picture. "Now move a
  little to the side" needs any side, so its left-right symbol on the screen is right either
  way. Photos, depth, poses and previews stay in the sensor's frame, and the flattened page is
  stood upright by the reader's own turn as before; nothing in the flattening changed.
- **capture.json** has `interfaceOrientation` at the top level ("portrait", "landscapeLeft",
  "landscapeRight") when the scan began. Recorded only; FlattenKit reads past it (a test checks
  it decodes to the same capture whatever its value).
- **Other screens.** A page (Flattened, Plain, Photo, Text, Shape) puts the picture on the
  left at the full height and the choice, status and Details in a column beside it; its bottom
  bar folds its two rows into one when they fit. Documents, a document and Settings are lists
  and forms that already fit. The launch screen's name and line move to the corners beside the
  scene.
- **Checked in the simulator only.** The screen tour runs sideways at both text sizes (scan
  screen, Manual, Documents, a document, its page) with the portrait checks and more; a
  simulated session sideways checks the camera view is 4:3, the drawn outline is the finder's
  corners turned as the screen stands (sideways and upright), and page 1 scans by itself
  while the phone is turned back and forth every few seconds: a scan the phone turned during
  must still land its page. These are judged from the app's own record, which now also notes
  which way up the screen stood. In the simulator the turn is written out by hand
  (`ViewOrientation.pictureToView`); on a phone it is ARKit's own, which nothing here can
  check. Not tried on a phone: the camera view sideways, the outline on a real page, and an
  open book scanned sideways coming out upright.

## 2026-12-18: one JPEG decoder for the photo on every platform (version 0.23)

The phone and the Mac read a scan's photo with ImageIO; the Linux evaluation decoded it with
Pillow into a PPM. The two differ a little (0.25 levels on average, up to 21 at sharp colour
edges), and that was enough to change the outline on borderline books: on 182806 and 182443 the
Mac found no page where Linux found the spread, and the same Mac build given Pillow's pixels
gave Linux's answer. The Linux numbers were of a slightly different photo from the phone's.

- **Built.** One decoder inside FlattenKit, `RGB8Image(jpeg:)`: stb_image v2.34 (public
  domain or MIT; upstream commit and hash in `Sources/StbJPEG/README.md`), a C target built with
  JPEG only and no SIMD, so the same integer code runs on iOS, macOS and Linux. The app's
  `Flattener` (the photo it flattens and, with the fine pass, the others) and `flatscan-analyze`
  (every JPEG it reads) decode with it. Thumbnails, the Photo tab, the looks, the text reader and
  page turns read the saved pictures with ImageIO as before. `tools/eval_loop.py` no longer
  decodes with Pillow: the analyser gets the JPEG (cache `cache-jpeg-best`, or `cache-jpeg` with
  every photo; the old PPM cache is not reused).
- **Orientation and colour, checked.** The photos are written in sensor orientation with no
  EXIF orientation tag (`PixelBufferTools.jpegData`; six dev photos read: 4032 by 3024, no tag,
  4:2:0, baseline). They carry a Rec. 709 ("HDTV") profile. ImageIO's path drew the photo into a
  bitmap of its own colour space, so nothing was converted; Pillow's `convert("RGB")` ignores
  profiles. The new decoder does neither rotation nor colour management, which keeps that. The
  app still reads the photo's colour space (without decoding) to tag the flattened JPEG.
- **SIMD.** stb's SSE2 and scalar paths gave the same bytes on six dev photos. It is built with
  `STBI_NO_SIMD` all the same (NEON is on by default on arm64 and could not be checked here);
  that costs about 30 ms of 185 on a 12 MP photo.
- **Time.** About 0.18 s per 12 MP photo on Linux in the analyser (median of 21, three runs at
  once; 0.185 s alone in C); Pillow's PPM was read in 0.05 s. The phone and the Mac were not
  timed. In the simulator's Debug build the C is unoptimised: about 80 ms against 45 for a
  1920 by 1440 photo, measured in C on Linux.
- **Test.** `JPEGDecodeTests` decodes a made-up 301 by 203 JPEG (colour bars, dots, thin
  slanted lines, 4:2:0, an orientation tag of 6) and checks an FNV-1a hash of its pixels; the
  progressive copy must decode to the same. It passes on `flattenkit-linux` and
  `flattenkit-macos` with the same hash.
- **Result on dev, Linux.** Every one of the 121 pictures changes (new photo pixels; stb and
  Pillow differ by 0.04 levels on average, at most 3). Against the marks, the outline chosen is
  right on 87 of 121 (90 on main): 7 change class. 182806 (wrong, 0.949) and 182443 (right,
  0.971) now find no page, as on the Mac: the bench now says what the phone does. 083800 goes from
  wrong (0.904) to no page; 144857 (0.961 to 0.948), 114157 (0.961 to 0.929) and 123938 (0.99 to
  0.944) from right to wrong; 172214 from wrong (0.949) to right (0.976). No other outline
  moved by more than 0.02. The judge with the kit's weights is right on 93 (91 on main), on the
  fold left out 89 (89); the pool holds a right outline on 113 (114). Elsewhere the numbers move
  as noise of a level or two in the photo moves them: placement on the printed sheets by -0.06
  to +0.40 mm (across 1.16 to 1.42, crumpled 1.43 to 1.70, folded 1.57 to 1.97, thirds 1.15 to
  1.09), reading errors on mail 3.9 to 4.2 % (flat) and 19.3 to 24.9 % (curled), books 9.3 to
  10.1 %, sheet B sweeps 1.1 to 4.2 %. Nothing was tuned to win any of it back: the numbers are
  now of the pixels the phone flattens.
- **Checked.** 443 tests pass. New list of 121: `tools/baselines/dev-kit-32db58d4bb03.sha1`.
  Not run: held-out, the Mac, the phone.

## 2026-12-18: the live outline judged in the world (version 0.24)

- **The report.** On a 0.22 recording (an open textbook, phone sideways) the live outline never
  held still for two seconds: a triangle across the left page about 60% of frames, a box round
  the right page, now and then the spread. Hints and the automatic start acted on whichever was
  shown. The finder used the picture alone: one shape from Vision, kept if its sides did not
  cross; a corner turning as little as 6° passed, so a four-cornered shape could read as a
  triangle.
- **The change.** Vision's document finder and its rectangle finder (up to five shapes) both
  answer each read. Each shape is lifted: a plane is fitted to the LiDAR depth inside it, pulled
  in from its edge, and the corner rays meet that plane. The world shape is scored with a
  leaning toward a rectangle, a prior and not a gate (the owner: a page need not be square, but
  extremely acute corners while the phone is held parallel are absurd). Each corner counts by
  1 / (1 + (off / 35°)^4), flat near 90° and steep far from it, and the four multiply: corners
  of 75° and 105° (a bowed book page) keep 0.87, a 30° corner about 0.1 by itself. Opposite
  sides and the fill of the enclosing rectangle count the same smooth way; side lengths of paper
  or a book (5 to 70 cm) and how much of the inside lies near the plane (good from 75%) count
  too. Under 0.3 a shape is not shown. Shapes degenerate in the picture (a corner under about
  20°, corners run together, crossing or bent sides, a corner well past the picture, filling
  under 60% of the enclosing rectangle) and shapes whose plane the corner rays graze are
  refused. Among the rest the larger is preferred (one page loses to its spread) and the shown
  one keeps a small edge (up to 20%) against moving. A smaller shape inside the outline shown
  (a photo or a table printed on the page) does not replace it while the page itself passed in
  the last 1.5 s: the first screen-tour run showed why (the simulated form page has a dark photo
  box; with it chosen, the photos' sharpness was measured on the box and the scan of page 2 ran
  to its time limit). Too little depth: the shape faces the
  camera at the depth's median distance; no depth: at 30 cm, and its size is not judged.
- **Measured.** Unit tests with synthetic cameras: a Letter page seen 35° tilted beats the box
  that is square in the picture; a letter with edges curled 1.5 cm passes; a book spread with
  2.5 cm of curl passes, beats its own page, and stays chosen frame after frame; trapezoids
  with 75° and 105° corners pass and are shown; a 40° parallelogram seen from straight above, a
  diagonal sliver, a triangle, a table and a shape across a 15 cm step fail. On 16 dev captures (12
  books, 4 sheets; the marked outline carried from the photo into each depth frame by pose, 625
  frames) the marked outline passed in every frame, the triangle and a shape with one corner
  pulled 15% of the picture scored below it in every frame, and the spread beat one page in
  every frame. Vision is not on Linux, so the live finder itself could not be replayed: how
  often it now jumps on a phone is not measured. Judging six shapes on 256 × 192 depth takes
  about 0.2 ms on the Linux builder.
- **What did not change.** The capture and the flattener: FlattenKit only gained new functions,
  and the pipeline reads none of them.

## 2026-12-19: one maths library on every platform (version 0.25)

With the one JPEG decoder (0.23), the same build still gave the same picture on the Mac and on
Linux for only 87 of the 121 dev scans. Fused multiply-add was ruled out (Swift does not fuse).
A probe hashing a million results per function found sqrt the same on both, and sin, cos, tan,
atan, asin, acos, exp, log, pow and atan2 all different between Apple's libm and glibc in the
last bit. The outline's borderline decisions turn last bits into different pictures.

- **Built.** FlattenKit's own maths functions, `Maths.sin(x)` and the rest (Maths.swift), over
  musl 1.2.5's double routines vendored as the C target `PortableMaths` (MIT; release, tarball
  hash and the two small changes in `Sources/PortableMaths/README.md`): sin, cos, tan, asin,
  acos, atan, atan2, exp, log, pow and hypot, with the helpers they call (argument reduction,
  scalbn, floor). Every symbol carries an `fk_` prefix. The C is built with floating-point
  contraction off by pragma (clang fuses `a*b+c` by default on arm64, not on x86-64; checked: no
  fused instruction in the arm64 code), the fused paths in log and pow off, and fast-math an
  error. sqrt and fabs are the compiler's exact builtins. Every call in FlattenKit, FlattenEval,
  flatscan-analyze and the new LiveOutline goes through `Maths`. The three Float calls (the
  edge orientation field in PageEdges) work in Double and round to Float (`Maths.sinf`,
  `cosf`, `atan2f`). The app's own maths (launch animation, shape view, sweep guide, the
  motion gate in ScanJudge, the reader's line read-back) is left on the platform: none of it
  feeds the flattened picture, and it runs only on Apple's libm.
- **Tests.** `MathsTests` hashes a million fixed inputs per function (FNV-1a over the bits);
  `flattenkit-linux` and `flattenkit-macos` give the same eleven hashes. On Linux the results are
  checked against 80-bit long double: under one ulp everywhere sampled (worst 0.5 for exp, log
  and pow, 0.9 for acos and hypot), except atan2 at 1.33 (fdlibm takes atan of the rounded
  y / x; glibc's is 0.52). A source scan fails if any FlattenKit source calls a platform
  transcendental (`sin(`, `Foundation.exp(`, `powf(` ...) instead of `Maths`. 467 tests pass; no
  existing test's numbers moved.
- **Result on dev, Linux** (against main at 53a1c5b, which reproduces the 0.23 list exactly).
  75 of the 121 pictures change: glibc and musl differ in last bits. The page search's outline
  is the same in all 121 (overlap with the marks equal to the fourth decimal: right on 87, the
  judge 93, refitted 89, the pool holds a right one on 113, as before). After the search, one
  outline moved: on 191547 (a book spread) the net now moves one side by 26 mm, the page goes
  from 359 to 385 mm wide and the final outline from wrong (overlap 0.939) to right (0.970);
  final outlines right 82 before, 83 after. No other final outline moved by more than 0.003.
  Placement on the printed sheets did not change. Reading moved as noise moves it: mail
  curled 24.9 to 24.0 %, flat 4.2 to 4.3 %, receipts 23.1 to 21.4 %, books 10.1 to 10.3 %, sheet
  B sweeps 4.2 to 4.1 %. Against main: 2 cases better, 4 worse (three on reading error, and
  114430 now flagged UNREAD: Tesseract read 30 words of 44), 115 unchanged. Nothing was tuned to
  win anything back.
- **Time.** No cost: the analyser's own time per scan was 6.6 s before and 5.7 s after (mean of
  121, three at once on four cores; median 6.7 and 5.9). musl's routines are a little quicker
  than glibc's here. The phone and the Mac were not timed.
- **Also looked at** (not changed, no evidence of a difference yet): FlattenKit has no
  Accelerate or simd and no `#if os` beyond CGPoint's Equatable; `concurrentBands` splits by the
  processor count, and the calls read write each band's own rows or gather in index order. Two
  loops walk a Dictionary in hash order (which Swift seeds per process) into floating-point
  sums: the depth witness in CreaseWitness (off by default) and `columnFacts` in TextLayout (the
  reading's tables, not the picture).
- **Checked.** New list of 121: `tools/baselines/dev-kit-98be1909f690.sha1`. Not run:
  held-out, the Mac evaluation (so the Mac-against-Linux count is not yet measured), the phone.

Version 0.26: a quiet line when sharing is off; each capture records the app version; sharing, upload failures and retry show in Scan mode; all unsent captures are retried.

Version 0.27: a scan is uploaded only once its page is made (or given up on), and again when its results change; a small cloud under Documents shows sharing; each capture keeps a log of what the live outline did (`liveoutline.json`, `flatscan-analyze --outline-log`); "Start by itself" is hidden in Manual mode.

## 2026-12-20: shade the flattening added at folds (version 0.28)

The owner's complaint: the flattened page sometimes shows a band of shade where the photo has
none. Three scans were named: a trifold (233141), a book spread (161909) and a flat mailer
(201103).

- **A measure.** `tools/shade_added.py` flattens a case with and without the tone step and
  compares paper cells of 4 mm with the paper within 30 mm. "Added" is paper the photo lit
  evenly (within 2 %) that came out more than 4 % darker than its surroundings. On dev (119
  scored; 2 have too little paper) main adds shade on 0.29 % of the paper on average, on more
  than 0.5 % in 19 scans; the trifold is worst at 7.2 % (the Mac's own measure gave 7.7 %).
- **The cause**, the same in all three: the line where two panels' lights meet was not where
  the light steps. Paper between the two was divided by the wrong panel's light. Those cells
  sit more than 6 % under the panel's surface, so the fit threw them out as print; the step is
  sharper than the follow pass allows (7 % a cell); the surface was carried over them.
  - Trifold 233141: the fold model's one crease lay 5.3 degrees off the real fold and about
    25 mm from it at the middle. `creasesFromLight` found no jump to move it to: its strips must
    agree at one 1.5 mm bin, and along a line 5 degrees off they never do. A wedge 11 to 28 mm
    wide, 15 % of the bright panel, came out at 0.76 of its light.
  - Mailer 201103: the real folds step by about 26 % in brightness and by 0.10 to 0.16 in
    colour share, over the 0.06 limit that guards against coloured print, so they were
    refused. Lesser jumps of 4 to 7 %, 7 to 17 mm away, were taken instead, one of them in
    the middle of a panel. Bands 12 to 17 mm wide.
  - Book 161909: the gutter's creases were moved to partial jumps of 4 to 5 %; the shadow's real
    edge (a step of 24 %) lay 8 to 16 mm further.
- **The change.** Two rules, both read from the paper, neither keyed to a scan or a kind of
  document ([STAGES.md](STAGES.md), "The tone step"). (1) Once the light is modelled, the
  boundary between two panels follows the paper along the crease: thin slices that fit one
  panel's light and clearly not the other's say where it is. (2) A check: paper that was even
  with its surroundings in the photo may not stand out from them after; where it would, the
  division is withdrawn by the excess. The check alone, without its "was even in the photo"
  test, lifted a dark block by a fold (0.30 to 0.38) and was put right before any run.
  `flatten.json` gains `tone`: panels, creases and how far each boundary bent, per-panel gain
  range, the share of paper where the check acted, and a note when it did.
- **Result on dev, Linux** (against main at 4625aa5, which reproduces the 0.25 list exactly).

  | | before | after |
  |---|---|---|
  | shade added, mean % of paper | 0.29 | 0.18 |
  | scans with more than 0.5 % added | 19 | 14 |
  | paper made lighter than its surroundings, mean % | 0.12 | 0.09 |
  | cells further from their surroundings by 4 points, mean % | 0.85 | 0.49 |
  | paper's unevenness after the step, mean % (5.30 in the photo) | 3.80 | 3.57 |
  | shadow of the photo still over 8 %, mean % of paper | 5.73 | 5.44 |

  The three: trifold 7.16 to 0.40 % (unevenness 6.1 to 1.4), book 0.28 to 0, mailer 0.05 to 0;
  by eye the wedge and the bands are gone. The ten worst before: 233141 7.16 to 0.40; 170948
  2.30 to 1.76; 134510 1.88 to 1.05; 172012 1.74 to 0.86; 233220 1.59 to 1.56; 083208 1.57 to
  2.50; 144834 1.28 to 1.19; 171935 0.85 to 0.60; 094301 0.84 to 0.47; 114157 0.83 to 0.83.
  The boundary bent on 70 scans, by 5 mm or more on 37. The check acted on 89, over more than
  2 % of the paper on 19 and more than 5 % on 6 (most: 10 % on 154432).
- **Less even on five.** 083208 (a crumpled receipt half in shadow): a white band the old
  step painted across the shadow's edge (2.5 % of the paper) is gone; a thin dark line along
  that edge is left (added 1.6 to 2.5 %). Better by eye, worse by "added". 100942 (a banknote,
  not white paper): unevenness 3.4 to 4.1. 122100 (spiral-bound book): the binding's own shadow
  is left over 1.0 % of the paper, 0.5 before; unevenness 1.8 to 2.2. 162135: shadow left over
  2.0 %, 1.4 before. 134532: 0.7 % of the paper lighter than its surroundings, 0.1 before.
- **Reading and placement** (Tesseract, five readings). 98 of the 121 pictures change; in half
  of those under 1 % of the cells move by more than 2 %. With the tone step off all 121 are the
  same bytes as main's, and every outline, page size and crease in `flatten.json` is the same.
  Placement on the printed sheets did not change. Against main: 4 scans better, 0 worse, 117
  within noise. Sheet B sweeps 5.3 to 2.2 % misread (233141: 17.5 to 5.0 %, numbers 32 to
  57 %); mail zigzag 9.3 to 7.1 % (201726: 18.9 to 12.4 %); mail flat 4.3 to 4.2 %; books 10.3
  to 10.2 %; receipts 22.8 to 21.9 %. The largest moves the other way are inside the spread of
  the five readings: 201356 4.2 ± 1.7 to 5.4, 154406 3.5 to 4.6 ± 2.3, lengthwise 143058 2.2
  to 3.0 ± 1.8, 170924 0.7 to 1.4 ± 1.3, 172012 0.3 to 0.9 ± 0.8. After the tone step the line
  polish no longer moves 170924 and the edge straightening moves a second side of 100824.
- **Shadow left behind** (measured, not changed). Paper over 4 % darker than the page's paper
  in the photo and still over 8 % darker after: 5.4 % of the paper on average. By kind: books
  6.6 % (14 of 48 scans over 5 %), booklets 8.2, mail flat 6.2, mail curled 6.0, crumpled 4.9,
  the rest under 2 (banknotes and the page on an object aside: they are not white paper). The
  number is an upper limit: a pale tinted box counts as shadow. The step leaves a shadow when
  it is more than 14 % under the panel's surface with an edge sharper than 7 % a cell: by
  brightness alone that is a grey printed block, and the rule is never to lighten print. Only
  1.1 of the books' 6.6 points lie within 25 mm of a crease, so a steeper term along the
  gutter would reach about a sixth of it; most is cast shadow in the open page. Not built. What
  would tell cast shadow from grey print is colour and texture (a shadow keeps the paper's
  tint and grain) or the depth map (the page's own relief casts it); neither is measured yet.
- **Handwriting** (121717, 121740; Tesseract misreads 57 to 92 % of it, so this is a weak
  stand-in for the app's reader). Best of four turns, five readings: photo 57.2 and 57.0 %;
  plain 74.0 and 70.6; flattened with the photo's light 67.0 and 59.2; flattened 63.4 and
  58.8 before, 63.4 and 59.2 after. So the loss is between the photo and the geometry, not in
  the tone step. Stroke depth with and without the tone step, same geometry: faint strokes (6
  to 12 % deep) 7.4 to 6.9 % and 7.5 to 7.0 %, 98 % of them still over 4 %; dark strokes 37.8
  to 37.5 %. The half point is the squeeze of paper above white (`softWhite`), not the light
  model following strokes. Nothing was erased; nothing was changed for it.
- **Tests.** Nine synthetic pages in `ShadingCheckTests`: evenly lit paper with a fold and a
  dark block by it gets no band; a smooth shadow across a panel is still evened; a boundary
  5 mm off the fold does not paint one panel's light on the other (with the control that
  shows the band without the two rules); a fold at a slant is followed; the check withdraws
  what a boundary 15 mm off would add; print is never lightened; a block as dark as the next
  panel's paper does not pull the boundary round itself; the report. 500 tests pass.
- **Checked.** New list of 121: `tools/baselines/dev-kit-ce9fe6b50eee.sha1`. Not run:
  held-out, the Mac evaluation, the phone.

Version 0.28: the flattened page no longer gets a band of shade beside a fold where the photo has none.

## 2026-12-22: two dictionaries read in order of key

Swift seeds its hash anew in each process, so a dictionary's order of iteration changes from
run to run. Two loops let that order into sums of floating-point numbers, and a sum of the
same numbers in another order is other bits.

- **Where.** `CreaseWitness`: the depth profile's millimetre bins filled the points that
  `fitBlurredCrease` sums; its choice of place is a strict `<` between such sums. Off by
  default (`--crease-witnesses`). `TextLayout.columnFacts`: the order of a column's pieces fed
  the sum of their stray from the usual edge, which decides alignment and whether rows are a
  table. The app uses it for the reading's structure, not the picture.
- **Shown.** In three processes the bins' keys came in three orders; with
  `SWIFT_DETERMINISTIC_HASHING=1`, in one. The same 140 points in two orders gave fits whose
  `sse` and turn differ in the last bits (`…aa79` and `…aa7c`). The stray sums printed over the
  `TextLayoutTests` differed between processes and not with the seed fixed. No decision was
  seen to flip: with `--crease-witnesses`, seven runs of main gave the same 121 dev pictures
  (two runs of all; five more of 182509 and 233141, the only two the witnesses change). A flip
  needs a near tie.
- **The change.** Both loops go in sorted order of key; the depth loop is now `depthPoints`.
  Test: the same bins in two dictionaries filled in different orders give the same points and
  the same fit to the last bit (it failed before). 501 tests pass.
- **Checked.** Dev, default options: all 121 pictures the same bytes as
  `tools/baselines/dev-kit-ce9fe6b50eee.sha1` (kit hash now 82d422acf406; no new list). With
  `--crease-witnesses`, 182509 and 233141 the same bytes as before the change. Not run:
  held-out, the Mac evaluation, the phone.
## 2026-12-22: the person has the last word on the outline (version 0.29)

A page with the wrong outline, or none, could only be scanned again. Now its corners can be
moved, the page can be shown and saved as another picture, and a scan with no page found gives
a picture worth keeping. How it works: STAGES.md, "An outline given by hand".

- **Given outlines, tried off the phone** on 12 dev scans with the outlines marked by eye
  (`tools/eval_loop.py --given-outline`), pictures looked at. All 12 give a page, confidence 1, no
  warning about the outline. Of the eight dev scans where the search finds no page:

  | Scan | With the marked outline |
  |---|---|
  | 171243, 171347 (books) | clean spreads; misread 30.8 to 1.4 % and 27.7 to 5.3 % (Tesseract) |
  | 182443, 182806 (books), 122121 (book cover) | clean |
  | 095100 (a sign on a cone) | readable, misread 22 to 4.6 %; sides slightly curved |
  | 100957 (a round coaster) | usable; the rim is ragged where the trim cut it |
  | 083800 (curled letter) | readable, misread about 48 to 33.5 %; the curled end is still wavy with some table in it |

  The other four: 083612, 084054 and 114405 good; 100824 (a banknote standing off the table)
  comes out with jagged sides, as it does without help.
- **The trim** may look only 4 mm inside a given side. With its usual reach it took larger
  jagged bites from 100824 and 100957; some are left.
- **No page found.** Before, the photo warped onto the depth's plane with a grey wedge. Now the
  straightened photo cut to a clean rectangle when that keeps 85 % of it (100957, 122121), else
  the photo as taken (the other six).
- **Text and the other pictures.** Lines read on the flattened page lie elsewhere on the plain
  one and the photo. Reading each chosen picture again would double the reading and keep two
  texts; instead a page saved as Plain or Photo has no text layer in the PDF, and the export says so.
- **Checked.** Dev set, 121 scans: every scan that found a page is byte-identical to
  `tools/baselines/dev-kit-ce9fe6b50eee.sha1`; only the eight above differ. New list:
  `tools/baselines/dev-kit-12d09dfa7804.sha1`. 508 kit tests pass on Linux. The simulated
  session drags a corner, waits for the page to be made again, and resets it. Not run: held-out,
  the phone.

Version 0.29: Adjust edges by hand; save a page as Flattened, Plain or Photo; a plain picture when no page is found.

Version 0.30: three faults with the phone held sideways. The picture choice takes two rows there
("Flattened" was cut to "Flatt…"); Adjust edges puts its buttons beside the photo, which gets the
height; Details scrolls with the page's column (its own scroll view there never scrolled).

## 2026-12-22: code that outran its evidence is deleted

An outside review found code that was off by default, unproven, or a copy kept to prove an old
move. The rule from now on: an option that is off by default and unproven does not live in main;
git history keeps it (all of this is in 4ef298b).

- **Modules gone:** `CreaseWitness`, `CreaseLayer`, `CuspHeight`, with `--crease-witnesses` and
  `--crease-opt`. With them the off switches `--ends-and-folds`, `--photo-relief`
  (`reliefWhenPhotosMeasure`) and `--one-grow-rule`, the net's lifted ends and slanting sides,
  and `--uses-other-photos`. What each was measured to do is in the entries above and in PLAN_DIARY.md.
- **Kept, because a person can reach them:** `ParallaxRelief` (the "Sharpen creases from all
  photos" switch), `GuidedSweep` (the slow slide a rescan may ask for) and `SheetCondition` (its
  verdict decides whether the rescan asks).
- **Frozen copies gone:** the five `*BandsTests.swift` that held old code to prove "same bytes".
  Two checks of behaviour in them moved to `ConcurrentBandsTests.swift`.
- **Options nobody set:** folded into constants beside their struct (`TrimLimits` and the like;
  STAGES.md, section 2). Options a caller can set: 432 before, 144 after.
- **Lines of Swift:** the kit's sources 33,526 to 30,537, its tests 15,804 to 12,712.
- **Checked.** Dev, default options: all 121 pictures the same bytes as
  `tools/baselines/dev-kit-12d09dfa7804.sha1` (new list
  `dev-kit-b2a24e9ad7bc.sha1`). With `--parallax`, 233141 and 233435 the same bytes as before the
  change. 471 kit tests pass on Linux. Not run: held-out, the Mac evaluation, the phone.

## 2026-12-22: the page's mark is made from evidence (version 0.31)

Every dev scan was marked by eye (good, look, poor; 126 marks, five books added to the dev list to
match). Against them the 0.30 verdict had 32 hits, 41 false alarms and 15 misses: any warning made
"check", and the warnings about depth and about the unfolded rectangle were shown on most open books
whether or not the picture was good (depth readings disagree: eye doubts 20, eye good 16; not a clean
rectangle: 11 and 18; readings did not fit: 1 and 7).

- **The rule** (`PageEvidence.swift`; STAGES.md section 7). Terms with a role: retake, check or told.
  Kept as they were: page not found, page off the photo, blurred, too close (retake); soft photo,
  glare (check). Demoted to told: every other warning, and an outline confidence under 0.7.
- **New: `edgePaint`**, how much of the finished picture the trim painted where the page falls short
  of a straight side. 0.035 or more: the eye doubts 15 of 16 dev pages. It catches the ragged, slanted
  and cut-short pages that had no warning at all.
- **Narrowed: few readings.** "Depth readings disagree" marks only when fewer than six readings were
  left round the photo (12 doubted, 5 good, pages not found among them).
- **Result, dev:** 32 hits, 13 false alarms, 15 misses, 66 good by both. Books: false alarms 23 to 4,
  misses 7 to 9. Mail and other real paper: misses 6 to 2. Test sheets: false alarms 15 to 6, misses
  2 to 4. Leaving each document out in turn: with only the paint limit chosen again, 32, 15, 15, 64;
  with the choice of terms made again too, 24, 16, 23, 63 (soft photo and few readings fall out when
  their own documents are held back). The fall in false alarms holds; hits beyond "no page" and
  the paint are not proven.
- **Not fixed:** upside-down pages (the flattener does not know which way up print is), cast shadows
  in books, slightly ragged sides, smear on crumpled sheets, one page soft at one end. No measure tried
  told these from good pages; sharpness by region and stretch of the net were not built.
- **Also:** with the phone sideways, the Details column no longer scrolls under the rotate and Done
  buttons (one point of padding keeps it out of the bar's space; not seen on a phone).
- **Checked.** The 121 dev pictures of `tools/baselines/dev-kit-b2a24e9ad7bc.sha1` are the same bytes,
  and the five added books the same as main's kit makes them (new list of 126,
  `dev-kit-ed7dd63b93e6.sha1`). Only `flatten.json` gained a key, `edgePaint`. 485 kit tests pass
  on Linux. Not run: held-out (no marks by eye), the Mac evaluation, the phone.

## 2026-12-23: one estimate of the paper and its light for the looks (version 0.32)

Asked for: a clean default look from one paper-and-light estimate. Shipped: the estimate, and a
better Clean colour. Not shipped: Clean as the default (it does not pass "reads worse on no kind").

- **One estimate** (`PaperLight.swift`, `estimatePaperLight`). The paper grid that Clean colour,
  Greyscale and Black & white each built inside `PageLook.swift` is one struct now, asked by all three,
  on the flattened picture and the plain one alike. `evenShading` (the flattening's own light evening)
  is **not** merged into it: it models each panel from the fold model's creases, which a picture alone
  does not have. Black & white's own threshold grid and the seam light are as they were.
- **What the estimate takes for paper** changed. Before, a cell was paper if it was near the brightest
  within 40 mm, and paper grew by steps of up to 8% a cell; a grey box wider than 40 mm, a pale tint
  and a yellow cover flap were all taken for shade and divided away to white (seen on dev: a book's
  grey sidebar and flap, a mailer's pale blue ground, a wooden table). Now paper is followed from the
  sheet's clear paper, a change of level over 3% or of tint over 0.012 only along a slope (three
  changes in a row the same way), and a piece that meets brighter paper at a step along most of its
  outline is print. What is not paper takes its level from the paper round it. Tried and dropped on
  the way: following paper from the brightest cell of every 40 mm (it whitened wide blocks again).
- **Measured, dev, Clean colour on the flattened pictures** (`tools/look_scores.py`, 123 pages; before
  the change > after it). Strong colour that kept under half its strength: 21.0% > 8.7% of coloured
  cells (books 20.7 > 11.1, mail 19.7 > 5.7, test sheets 21.5 > 8.2); what is still lost is mostly warm light on white paper,
  which the measure cannot tell from colour. Paper unevenness, flattened > Clean: all 3.7 > 2.9
  before the change, 3.7 > 3.1 after; by document 4.2 > 3.5 and 4.2 > 3.6; the seven pages tagged
  shadow by eye 3.4 > 1.8 and 3.4 > 2.2. So it evens a little less and erases much less.
- **Reading (Tesseract, 60 scored pages; main's flattened picture > old Clean > new Clean).** Misread:
  all 11.1 > 12.5 > 10.2 (by document 10.8 > 13.3 > 9.6); books 10.4 > 9.3 > 7.5; mail 13.3 > 15.1 >
  13.3 (by document 13.0 > 19.1 > 14.0); test sheets 4.6 > 4.2 > 5.3; one page on an object 22 > 84 >
  26. Numbers read: all 65.8 > 67.0 > 66.6; sheets 69 > 64 > 63. New Clean reads better than old
  Clean overall and on books and mail, worse on the test sheets (one crumpled sheet 21.5 > 30.5) and
  on one book whose kept flap and box are now read as text (1.7 > 11.6). Against the flattened
  picture it is worse on sheets and on mail by document: hence no change of default. In the app text
  is read from the flattened picture whatever the look.
- **By eye** (before and after of every dev page; all seven shadow pages looked at). Cast shadows of
  a hand or phone and warm bands near the gutter are lifted and the paper comes out white, text and
  figures kept; photos, a grey sidebar, a pale tinted box and a yellow flap are kept. Worse: show-
  through and paper grain stand out more; warm light that was not followed stays as pale yellow
  patches beside white paper; a dark mailer photo comes out blotchy; a wooden table with no page is
  washed out; a shadow with a hard edge is left.
- **Faint ink.** The measure counts strokes 4 to 15% under their paper, 1.5 mm long or more: 1.9% went
  under half their depth and 1.2% under 2%. Looked at, those are grain and crease relief, not ink;
  the measure cannot tell them apart, so loss of real faint ink is neither shown nor ruled out on
  real pages. On the drawn pages of `PaperLightTests` faint strokes under a shadow stand as far under
  their paper after as before.
- **Tools.** `flatscan-analyze --look NAME` (with `--lean`, or on one `--picture`);
  `tools/look_scores.py`; EVAL_LOOP.md says what of "ink lost by each look" is built.
- **Checked.** The 126 dev flattened pictures are the same bytes as `dev-kit-ed7dd63b93e6.sha1`
  (`dev-kit-209f8f3e5ba7.sha1`): only the looks change. 491 kit tests pass on Linux. Not run:
  held-out, the Mac evaluation, the phone; Greyscale and Black & white were not measured apart
  (they are made from the same estimate and changed with it).

## 2026-12-23: the outline where the rules are not sure (0.33)

- **Trial, dropped** (draft PR 154): the old page search and its rules deleted, three proposers
  and the judge alone. Outline right on 92 of 126 dev scans (84), no page on 3 (8); four right
  outlines lost, new wrong pages marked good, four kit tests failed. The judge's weights refitted
  leaving each document out did worse than the weights as they were (89 against 94). A depth
  proposer proposed nothing on any dev scan.
- **What the trial showed.** On 33 dev scans with a wrong or missing outline, a right one was among
  the outlines the old search had formed: it returns at the first failure and never weighs them.
- **Built.** Where the rules find no page or are not sure, the judge's first of everything formed
  is the outline; the rules' choice and the outlines of every edge direction are candidates; an
  outline the rules turned down for a step inside is not taken. Right on 91 of 126 (58.6 of 82
  documents), also with each document left out; none from right to wrong; no page on 2. Mail the
  same count. Misread 10.2 % (11.1). 26 dev pictures change.
- **Tried and withdrawn:** the judge everywhere (90, four right outlines lost); the rules as a
  witness with its own weight; a heavier weight on steps inside.
- **The mark:** a term for an outline that leads the next by little ("to check").
- **Scorer:** `pcer`, the page read in halves as well as whole. The trial's worse reading on books
  was one spread the reader's layout dropped (the scorer) and one picture that came out greyer.
- **Not run:** held-out, the Mac evaluation, the phone.

## 2026-12-23: steadier App screens job

- **What failed.** 25 of 68 jobs that reached the tests since 15 Dec, with a second try for each
  failed test since 17 Dec. Some were real faults on their branches; the rest had these causes.
- **Page 2's scan beside page 1's flattening.** In 65 recorded sessions "Hold still to scan" to the page took
  3.3 s (median; most 5.6 s) for page 1, with nothing else running, and 5.6 s (most 46 s) for page 2;
  in 6, page 2's scan met the app's own time limit. The build was unoptimised, and both pages took
  about 90 s to flatten. The job now builds the Debug app with `-O`. The 9 s limit stands.
- **A line of the record read wrongly.** When a page lands, its line comes up to 0.03 s before the
  one that takes "Hold still to scan" down; the test timed that line against the next page.
- **The test's own questions.** Readings of the screen stalled for up to 90 s. The scan tests now ask
  nothing while a session runs.
- **Fixed pauses** before a button, a turned screen or a closed save picker was looked at are now
  waits for the thing itself. The save picker is opened once more if its controls never show.

## 2026-12-23: a side the fine net would move is the judge's to weigh (0.34)

- **What was wrong.** On at least five dev scans the outline chosen was right and the page given was not: the
  fine net moves a side outward to where the paper's colour ends, 20 to 35 mm on books, with no say
  from anything else.
- **Built.** The net's move of a side does not stand where the judge's terms for the sides say less
  for the outline moved by 0.10 or more (`sureMargin`, the lead the judge calls sure; no new
  constant). Right on 93 of 126 (60.6 of 82 documents), from 91; 92 (60.1) with the lead chosen with
  each document left out. Two books from wrong to right, none from right to wrong; two right outlines
  lose 0.1 and 0.3 points of overlap. Mail the same count. Misread 10.2 % (10.2); books 8.5 (8.3),
  within the scorer's noise, on two spreads wrong before and after. 8 dev pictures change.
- **One reading of the edges.** The search and the straight-edge proposer read the picture's edges
  once between them. Same bytes. 5.59 s a scan against 5.72 (21 scans, three rounds): the reading was
  not the cost; the proposer's own forming and weighing of outlines is (0.47 s of the page search's
  1.12 s), and is left.
- **Tried and withdrawn:** each side placed again among the pool's near-twins by the side terms (88
  right, eight lost); the judge weighing the pool where the rules are sure and a side bows (89, six
  lost).
- **The mark:** `outline-close` at 0.04 against 0.06 gives the same verdict against the eye; 0.06 stays.
- **Checked.** 494 kit tests pass on Linux, two new. New list: `tools/baselines/dev-kit-d6ed6b83ba97.sha1`.
- **Not run:** held-out, the Mac evaluation, the phone.

## 2026-12-23: books as pages (0.35)

- **What was wrong.** An open book came out as one wide picture, and its text as one page with
  the two pages' lines side by side.
- **Measured first** (51 dev spreads, gutters marked by eye for this work; the marks are not in
  the repository). The gutter is off the picture's middle by 0.8 % of the width at the median
  and by over 3 % on 10. At the mark: the depth's valley on 27, the fold model's crease on 21,
  the picture's darkest line on 30, any of them moved onto the line on 36 to 41, some candidate
  on 49.
- **Built.** A stage after the picture is finished (`splitSpread`): proposers of the gutter,
  evidence terms, one score, one threshold (STAGES.md, "Books as pages"). With each document
  left out in turn: 49 of 51 spreads cut, 47 at the mark, none of 73 other pages. Wrong place:
  114430 (the first letters of two caption lines land on the other page), 120328 (6 mm into a
  margin). Not cut: 170924, 182010. The whole pictures are main's bytes, all 126.
- **The app.** A cut spread is two pages of the document, in reading order, each with its own
  picture, text, verdict, looks and place in the PDF. "Join pages" on either shows the spread as
  one page again, "Split pages" brings the two back; the choice is kept with the scan. A rescan
  of either page replaces both. Plain and Photo are of the whole scan and are not offered on a
  page of a spread. Each page keeps its own look through Join and Split (joined, the whole takes
  the first page's). With one page of a spread deleted, the other is a page of its own: no
  "Join pages".
- **Reading, by the eval's reader (Tesseract), is not better.** Books with a reference (20 scans,
  20 documents; 18 cut): misread 8.5 % whole, 10.5 % as pages; halves read too 7.7 and 7.7; out
  of order 12.1 and 13.4. One scan is the whole loss: 114130, 3.0 to 55.7 %. Its text page read
  alone gives 94 words where the spread gave 452: that reader takes one threshold for a whole
  picture, and without the other page's dark photograph the threshold lands inside the gutter's
  shading. With a local threshold the same page gives 443. The 17 other cut scans: 8.0 to 7.2,
  halves 7.2 to 5.4, order 11.6 to 9.7; better past the noise on 154222 (41.5 to 23.0), worse
  on 171328 (3.3 to 3.5). A side check, not the eval's scorer: the same 18 cut
  scans read with a local threshold both ways give 7.1 % whole and 7.2 as pages, halves 6.1
  and 6.8, order 11.7 and 10.6. So cutting neither helps nor hurts this reader's reading much;
  what it changes is the order.
- **Reading by the app's own reader (Vision, the Mac evaluation of this branch): better.** The 18
  cut books: misread 2.60 % whole, 0.91 as pages; halves read too 0.90 and 0.54; out of order
  7.00 and 2.43; no scan clearly worse. The pictures there are the same bytes.
- **By eye** (the two pages of 6 spreads, and the joint of all 49 in an earlier build): each
  page stands alone and no print is cut but on 114430. What is left on a page: the gutter's
  shadow down its inner side; on deep gutters a stretched band of paper; whatever main's
  outline took beyond the book (a jacket flap, the page block's edge).
- **Real resolution.** `photoDPI` in the numbers: the photo's pixels to the inch of paper. Books
  226 at the median against a scale of 240; other pages 262 against 294. Details now say so.
- **Tried and withdrawn:** a term for a corridor clear of print (kept only as a proposer); the
  margin taken from the nearer side alone (cut a folded sheet, 142234); a V-shaped shadow as
  the line's evidence in the tests (real gutters step on one side).
- **Checked.** 509 kit tests pass on Linux, 15 new. New list:
  `tools/baselines/dev-kit-56973b8a42fd.sha1` (now with the page pictures).
- **Not run:** held-out, the phone. Not proven: a sheet folded in half with no print across or
  along the fold; the time of reading two more pictures on the phone; the order of the pages
  of a book scanned upside down (130929 and its like: the evaluation puts them in order from
  its own judging of the turn; on a phone the app's turn of the whole picture must do it).

## 2026-12-23: the live outline, measured from its logs and followed over time (0.36)

- **The report.** The owner: the live page boundary is flaky (jumps, finds the wrong thing,
  hard on books); the final outline is much better.
- **Measured.** Nine dev scans carry `liveoutline.json`: five open books (185514, 185528,
  121134, 121334, 121354), three of one folded form (152701, 162210, 162257) and a brochure
  (122326); 326 readings before the scans, six a second. The outline was compared with the
  mark by eye and with the kit's final outline in the photo (overlap of the two shapes, 1 is
  the same).
  - Books: no outline at 35 of 230 readings; a corner moved over 12 % of the picture from one
    reading to the next 37 times (about once a second), over 5 % 64 times; the outline
    changed between the spread and one page 16 times. Folded form: 5 and 6 in 79 readings,
    never without an outline. Brochure: 5 and 6 in 17.
  - Of 80 moves over 5 % (four of them across a gap with no outline): one corner alone
    wandered while three stood, 29; another shape elsewhere, 28; the spread to a page or
    back, 14; the same shape redrawn, 9. Of the 47
    over 12 %, 39 came while the phone moved (over 10 °/s or 30 mm/s) and 8 with it still.
  - At the scan's start, against the mark: books 0.86, 0.91, 0.44, 0.88, 0.93 (121134 showed
    the left page of the spread); folded form 0.96, 0.98, 0.95; brochure 0.94. The kit's
    final outline on the same scans: 0.95 to 0.98.
  - The wait before a start by itself: books 6, 3, 21, 104 and 9 s. On 121134, 10 s of it
    was "small" (one page outlined, so "Move closer") and 7 s "edge" (the spread, then at
    the picture's edge, so "Move back"). On 121334 and the brochure most of the wait was the
    too-near latch, not the outline.
- **Causes.** The two outlines are not made the same way. The final one is the kit's search
  in the 12-megapixel photo on the depth plane, judged by one score against a pool (1 to
  3.4 s here). The live one is Apple Vision's document and rectangle finders on the video
  frame, each shape judged in the world by depth (`LiveOutline`); none of the 0.33 and 0.34
  judge changes reach it. Vision offers a book's spread at some readings and only its pages
  at others, puts one corner of a page elsewhere now and then, and offers other shapes for
  a reading or two. The choice was made afresh at every reading: the outline shown counted
  for at most a fifth of the score, a shape on the page was held off only if it lay within
  2 % of the picture inside the outline (the pages of a spread stand up to a tenth of the
  picture past the spread's own outline), and a new shape was shown at once.
- **Changed.** One outline is followed over time (`LiveOutlineTracker`; STAGES.md, "The live
  outline is not a stage"): a shape near it moves it, a shape on it and smaller in the world
  leaves it standing, and any other shape must be the best at two readings before it is
  followed. The smoothing moved from the app into the kit. The log keeps the camera's pose
  and each shape's world corners (`cam`, `w`) for later work. No change to which shapes
  pass, to the hints' rules or to the flattener.
- **Replay** (`flatscan-analyze --outline-log --replay`: the recorded shapes through the new
  tracker; exact, since what Vision offers does not depend on the outline followed). Before
  to after, readings before the scan:

  | | readings | none | moves > 12 % | with the phone still | moves > 5 % | spread/page changes | median move | at the start, vs the mark | vs the kit's |
  |---|---|---|---|---|---|---|---|---|---|
  | books (5) | 230 | 35 → 41 | 37 → 11 | 8 → 2 | 64 → 32 | 16 → 5 | 2.5 → 1.4 % | 0.80 → 0.91 | 0.81 → 0.91 |
  | folded form (3) | 79 | 0 → 0 | 5 → 3 | 0 → 0 | 6 → 4 | 0 → 0 | 0.6 → 0.5 % | 0.97 → 0.97 | 0.97 → 0.97 |
  | brochure (1) | 17 | 0 → 0 | 5 → 3 | 0 → 0 | 6 → 3 | 0 → 1 | 2.3 → 1.1 % | 0.94 → 0.94 | 0.93 → 0.93 |

  121134 at the start: 0.44 → 0.90. Right (0.8 or more against the mark) over the last 2 s:
  87 → 94 of 108 readings. With each of the six documents left out in turn the moves over
  12 % fall from 35 to 42 to 14 or 15 and the overlap at the start does not fall. The cost:
  an outline that has truly moved is shown one reading (0.17 s) later, and the old one
  stands meanwhile (59 readings against 33). The tracker takes 5 µs a reading on Linux.
- **The start by itself, replayed** (the recorded readings through `ScanIdle` with each
  outline): the same moment on the seven scans whose recorded start replays; no earlier
  start on any. A replay cannot show a shorter wait: the person moved as the old hints
  asked.
- **Not done, and why.** The kit's own search at a live rate: it takes seconds, and the logs
  hold no pictures to replay it on. The live outline as a proposer for the final search: the
  final outline was the better on every scan. Following the outline in the room, by the
  camera's pose: the logs had no pose until now.
- **Tried and withdrawn.** "On the page" judged by area in the picture: when the phone drew
  back (121334) the page lay inside its own earlier outline and the old outline stood 1.8 s;
  the world area tells the two apart. A shape taken at its first reading with only the
  looser "on the page" test: moves over 12 % 47 → 42.
- **Rests on little.** Nine scans, six documents. The 0.8 overlap for "on the page" is
  needed by one book (121134: its pages lie 0.84 to 0.90 inside the spread; 0.9 loses it).
- **Checked.** 521 kit tests pass on Linux, 12 new. The dev pictures are main's bytes: all 246
  files of the 136 scans, the 224 of `tools/baselines/dev-kit-56973b8a42fd.sha1` among them.
- **Not run:** the phone, held-out. Version 0.36.

## 2026-12-24: one navigation bar for the page screen (0.37)

- **Fault.** The app stopped on the phone (0.35) while pages were swiped, after a book had been
  cut in two. Reproduced on 0.36 in the simulator, twice in two tries: a flattening ended, one
  page became two, and a swipe was under way. UIKit's words: "Layout requested for visible
  navigation bar … when the top item belongs to a different navigation bar".
- **Cause.** Each page of the pager had a navigation stack, so a bar and a title, of its own.
  Until books were cut, no page was ever put in while the pager was open.
- **Changed.** The page screen has one stack and one bar, for the page on screen. More and Rotate
  are handed to that page. A capture opened from Captures still has its own bar. The title
  changes when a swipe settles; it no longer slides with the page.
- **Checked.** `testPagesSplitWhileSwiping` cuts and joins the book 25 times, each during a
  swipe (docs/DEVELOPING.md, "Screens in the simulator").

## 2026-12-24: an open book is the spread, live and in the final outline (0.38)

- **The report.** Six new dev scans of open books (155743, 155828, 155904, 155943, 160135,
  160153). The owner: the live outline often sits on one page, flips between page and spread,
  and "spent more time switching between outlines before finally capturing even though the
  one was fairly steady". On 160135 the scan started by itself 0.65 s after an outline
  appeared, on one page, and the final outline was that page (186 × 236 mm) with the whole
  spread in view.
- **Causes.**
  - *Final outline, 160135.* The spread was in the pool (overlap with the mark 0.93), but the
    rules were sure of the left page and the judge's own first was the page too (2.287 to
    2.211): its side at the gutter counts as a full edge by depth (a step down of 24 to 27 mm)
    and nothing said the surface rises again beyond it. So `judge-spread` never fired.
  - *Live, 160135.* Vision gave the two pages as two rectangles at every reading and its
    document shape of the spread was refused each time (one corner on the gutter: shape 0.08
    to 0.10). No spread was ever on offer, so the tracker had nothing to hold. The previous
    scan had ended 1.25 s before; the page check was met throughout on the page, so the
    0.6 s hold ran straight through.
  - *Live, the switching.* On 155943, 160153 and 121354 two drawings of the same book
    alternate (the page block from the document finder, the covers from the rectangle
    finder, a few percent apart). Both count as the outline followed, and the larger was
    taken whenever it was offered, so the outline hopped between them.
- **Changed, final outline.** A thirteenth evidence term of the judge, `endsAtAGutter` (-0.15):
  a side of the outline lies along a valley whose two sides stand alike above it (STAGES.md,
  "One page of an open book"). No rule added; the judge's first on 160135 is now the spread
  and the existing choice takes it.
- **Changed, live.** (STAGES.md, "The live outline is not a stage".) A proposer makes the
  outline round two pages that Vision gave apart (`LiveOutline.spreads`). Of two drawings of
  the outline followed, the nearer is taken, not the larger. The tracker says when the
  outline followed is part of a larger shape seen in the last 1.5 s, and `ScanIdle` does not
  start after the 0.6 s hold then: it shows "Hold still", not "Hold still to scan", and the
  hold starts over once the outline has settled (the patient start, 3 s still with a page
  outlined, is not held back). All in FlattenKit; the app passes the flag through
  (`PageFinder`, `OutlineLogBook`). The log gains `union` shapes and `part`; the trace a
  `part` column; the wait a `settling` reason.
- **Final outline, dev, end to end** (142 scans; right is an overlap of 0.95 or more with the
  mark): 104 to 105 right, none right to wrong. Four outlines move, each toward its mark:
  160135 51.6 to 95.6 % (content cut 47.7 to 1.6 %; now cut into its two pages, 59 to 60
  spreads cut), 160524 96.4 to 97.7, 121334 95.6 to 96.5, 131326 93.8 to 94.0. They are four
  documents: with each document left out in turn the count never falls, and without
  160135's it is 104 of 141 both ways. 155904 (one page alone in the photo) is unchanged.
  No single sheet's outline moved.
- **Live, replayed** (`flatscan-analyze --outline-log --replay`, all 15 dev logs; readings
  before the scan; recorded → the 0.36 tracker → now). A shape counts as the spread at 0.72
  or more of the final outline's size in the world, so a book's page block often counts as
  a page.

  | | readings | spread | page | none | spread/page changes | moves > 12 % | moves > 5 % | at the start, vs the mark |
  |---|---|---|---|---|---|---|---|---|
  | open books (10) | 477 | 131 → 131 → 161 | 223 → 223 → 193 | 85 → 94 → 94 | 39 → 27 → 26 | 75 → 26 → 25 | 117 → 65 → 59 | 0.81 → 0.86 → 0.91 |
  | one page in view (155904) | 60 | 60 → 60 → 60 | 0 | 0 | 0 | 0 | 4 → 5 → 5 | 0.94 → 0.94 → 0.94 |
  | folded form (3), brochure (1) | 96 | 94 → 93 → 93 | 2 → 3 → 3 | 0 | 2 → 2 → 2 | 10 → 6 → 6 | 12 → 7 → 6 | 0.96 → 0.96 → 0.96 |

  160135: the spread at 7 of 7 readings (one page at 7 of 7 before), 0.51 → 0.94 against the
  mark at the start. 160153: the spread at 23 of 60 readings (8). 185528: 16 of 18 (11).
  The outline was held back as part of a larger shape at 15 book readings and at none on
  the single sheets.
- **The start by itself, replayed.** The same moment on 12 of the 15, the four single sheets
  among them (0.05 s before the recorded start on each). 160135: no start within its 0.65 s
  of readings where 0.36 starts on the page; the instruction is "Move back to show the whole
  page" (a corner of the spread is 1 % from the picture's edge, in the mark too). 155943: a
  start 0.07 s before the recorded one where the 0.36 replay has none. 121354: no start within
  the readings where the 0.36 replay starts 0.08 s before the recorded one: following the page
  block, steadier and a little smaller than the covers, "Move closer" (the page's pixels) came
  up 0.5 s before. That is a cost of the steadier choice on a book near that limit; the limit
  itself is not changed here. A replay cannot show a shorter wait: the person moved as the old
  hints asked. `--replay` now prints what the wait was for and the last instructions.
- **Sideways pages: measured, nothing to fix.** 160153 and the folded forms (152701, 162210,
  162257) are upright in the files the phone saved: the page pictures are portrait, the
  reader's quick look found 615 words at no turn against 4 and 7 at the quarter turns
  (116, 108 and 110 against 12 at most on the forms), and no turn was recorded. They lie
  sideways only in the eval loop's pictures, which are the kit's own (the sensor's raster):
  the app always turns that one quarter for a phone held upright. The gutter mark of 160153
  is therefore along `y`; `tools/eval_loop.py` now reads both forms of
  `gutter_truth.json` and counts the cuts within tolerance.
- **Tried and withdrawn.** The term with the valley's lowest height as its bottom and no
  condition on the shoulders: it read a thick book's fore-edge and two flat sheets as
  gutters, fixed 160135 and lost two books (185514 97.2 to 94.8, right to wrong; 155828 93.9
  to 91.7). The made spread followed at once in place of Vision's own: in the tracker's test
  of a flickering log the outline shown wandered 3 % of the picture between the two. A first sharing limit of 6 % of the picture
  for the two pages' common side: it missed 5 of 10 readings on 160135 (9 % takes them; no
  other pair of like shapes comes nearer than 11 %).
- **Rests on little.** The term's weight on one scan (160135); the two pages' sharing limit
  on ten logs; the single sheets on four logs of two documents. Two loose sheets laid edge
  to edge would be outlined live as one (the final outline is not affected).
- **Pictures.** Of main's 260 dev files (142 scans), 250 are the same bytes. Four scans change,
  the four above: 160135 (whole picture; its two pages are new), 160524, 131326 and 121334
  (whole picture and both pages each). The spread of 160135 has rougher edges than its one
  page had (ragged 1.1 to 5.3 mm, now the worst of the set). Reading scores are main's.
  New list: `tools/baselines/dev-kit-eba30516c8ea.sha1`.
- **Gutter marks.** 55 dev spreads have a gutter marked by eye. The cut is within the mark's
  tolerance on 39 on main and 38 here: 160524's outline moved (a wedge of table at the top
  is gone, background 2.4 to 0.6 %), the gutter now stands upright in the picture where the
  mark, made on the old picture, slants; by eye the cut lies on the gutter at both ends. The
  mark wants making again on the new picture. The four marked new spreads are within
  tolerance on both; 160135 has no gutter mark yet.
- **Checked.** 527 kit tests pass on Linux, 6 new (EvaluationIsolationTests among the 527).
  Three older tests were changed with the behaviour they describe: one page alone long after
  the spread is still taken, but two pages side by side now give the spread; a replayed log
  lists the made shapes after Vision's own; the trace's `armed` column is found by name now
  that `part` follows it. `tools/test_page_scores.py` passes, 3 new.
- **Not run:** the phone, held-out, the app's build (CI builds it). Version 0.38.

## 2026-12-24: "outside the photo" means the page crosses the photo's border (0.39)

- **Fault.** `outside-photo` marked three books retake that are good by eye (182405, 121134, 131326) and gave
  160135 a false reason. It counted outline corners past the border. The outline runs straight round a
  book's fanned pages, so its corner lay 9 to 53 pixels past the frame where the photo shows table; the
  pages marked by eye are all inside.
- **Change.** The term reads the photo's border inside the outline and asks how much of it shows the page
  (`pageOnPhotoBorder`); 20 mm or more is a page cut by the photo. The limit is from cuts made by script on 90
  scans (99 % of cuts that lose 12 mm are found), not from the marks. STAGES.md section 7 has the table.
- **Verdict against the eye**, 142 dev scans (good by eye: marked good / doubted; doubted by eye: marked good /
  doubted): 66 / 27 and 16 / 33 before, 68 / 25 and 16 / 33 now. With the limit set by the same rule and each document
  left out in turn: the same. No page the eye doubts became good. Two retakes became checks with other reasons
  (160135, 123917), and so did 131326, which the ragged-edge term still marks.
- **The tool's pictures stand as the phone's.** `tools/eval_loop.py` saved the kit's picture as the sensor has
  it; now it is turned as the phone turned that scan, and a book's pages are cut after the turn, so 160153's come in
  the phone's order. The turning is one call in FlattenKit, used by the app and the tool
  (`FlattenResult.saved`). EVAL_LOOP.md, "Which way up".
- **Tried and withdrawn (all on `outline-close`, none in the kit).** Counting only a rival outline that shares under 0.8 of
  the area; only one with print in the difference; only where the judge chose the outline. Each clears false alarms and
  each lets at least one page the eye doubts be marked good (numbers in STAGES.md). The term stays as it was.
- **Pictures.** The kit's are 0.38's: with `--turns 0` all 262 dev files (142 scans) are the same bytes. As the tool now
  saves them 58 scans are the same files and 84 are the old picture turned (79 by one quarter, 5 by two), checked by
  turning the old one; in five books the two pages change places. No reading, geometry or outline score moved by more
  than 0.3 but one page's raggedness (083143, 1.9 to 2.2 mm: the measure, on a turned picture). New list:
  `tools/baselines/dev-kit-3f10bdb940fd.sha1`.
- **Checked.** 528 kit tests pass on Linux, one new (EvaluationIsolationTests among them); `tools/test_page_scores.py`
  passes, one new.
- **Not run:** the phone, held-out, the Mac. The app's build is CI's.

## 2026-12-24: a thin lead counts only where the judge chose the outline (0.40)

- **Fault.** `outline-close` ("the page's edges are uncertain") was the largest source of false alarms. It read the judge's
  lead also where the rules were sure and their outline stood, and there the lead says little.
- **Change.** The term asks who chose the outline (`outlineJudgeChose`, a new optional key of `flatten.json`). The limit, 0.06,
  is as it was, and so is the rule for files saved before.
- **Marks.** Six pages tagged "upside-down" were marked again on the pictures as the phone saves them: four are good, two
  have a ragged edge.
- **Verdict against the eye**, 142 dev scans (good by eye: marked good / doubted; doubted by eye: marked good / doubted):
  70 / 27 and 14 / 31 before, 78 / 19 and 14 / 31 now; the same with each document left out in turn. Eight pages become
  good, all good by eye.
- **Withdrawn.** Counting only a rival with 0.5 % or more of the page's print in the difference: 73 / 24 and 14 / 31.
- **Left.** Three pages good by eye still have this mark alone (134510, 134519, 121334).
- **Pictures.** The full dev run (kit `b32174205559`) gives the same bytes as `tools/baselines/dev-kit-3f10bdb940fd.sha1`,
  262 files; that list still holds. The verdict counts above are those of this run. Seven more pages lose the term but not
  their grade: another term marks them.
- **Checked.** 529 kit tests pass on Linux, one new; `tools/test_page_scores.py` passes.
- **Not run:** the phone, held-out, the Mac. The app's build is CI's.

## 2026-12-24: a new curve for Clean colour, not shipped

A record of a trial (PR 166). Nothing in the app or the kit changed; the version stays 0.40.

- **Asked for.** Why Clean colour reads the test sheets worse than Original, and whether it can be the default.
- **Cause, by Tesseract.** Clean's tone curve, t^1.4 of the paper's level, is steeper than the photo just under paper white, so it
  deepens the paper's grain and the relief of creases. Nine scans of test sheet B, twelve readings each, only the curve
  changed, misread: Original 4.28 %; t^1.4 5.44; t^1.2 4.92; a straight line 4.59; a straight line made steeper only near
  white 4.90; darker ink with the photo's slope at white 3.43.
- **Tried.** The last of these, t - t(1 - t)^2, as the curve of Clean and Greyscale. Tesseract, full dev run, misread %,
  Original > Clean as it is > Clean with the new curve:

| Kind | by scan | by document |
|---|---|---|
| books (22 scans, 21 documents) | 11.0 > 6.7 > 6.2 | 10.8 > 6.2 > 5.8 |
| test sheets (9, 5) | 4.5 > 5.6 > 3.9 | 6.9 > 8.7 > 6.2 |
| mail (28, 10) | 12.0 > 11.6 > 11.4 | 12.0 > 11.8 > 11.5 |

- **Vision disagreed.** The Mac read the same dev pages with the app's own reader. By document, %, "-" where no figure was
  recorded, "equal" where Original and the new curve read alike:

| Kind | misread: Original | Clean as it is | new curve | numbers read: Original | Clean as it is | new curve |
|---|---|---|---|---|---|---|
| books | 2.56 | 2.49 | 2.35 | - | 86.4 | 86.8 |
| test sheets | equal | - | equal | 96.5 | 95.7 | 95.2 |
| mail | 0.46 | 0.49 | 0.51 | 94.0 | 93.4 | 91.9 |
| other | - | 9.9 | 10.3 | - | 88.5 | 84.2 |

  Against Clean as it is, the new curve reads fewer numbers, beyond noise, on 7 pages (a handwriting page 93.3 > 76.7, a mail
  page 100 > 86.7); its misread is worse beyond noise on none. It fails "worse on no kind", so it was withdrawn, and the
  default stays Original.
- **Content lost, by eye and by measure.** Clean whitens pale parts of full-page photos (114130, 114430) and a pale blue panel
  (100333). Share of Original's ink pushed to white, Clean as it is > new curve: 41.9 > 43.9 %, 12.7 > 13.5, 22.4 > 24.3. Also a
  yellow cast in a gutter's shadow (154222). No text was lost.
- **Rule learnt.** A look is judged by the app's reader on the Mac before it ships. Tesseract alone does not decide.
- **Open.** The list is in PLAN, item (e).
- **Not run:** held-out, the phone.

## 2026-12-24: Clean keeps pale parts of photographs (0.41), awaiting the Mac's check

Clean, Greyscale and Black & white change. The default stays Original. The app's own reader (Vision, on the Mac) has not
read these pages yet and must before this is merged.

- **Cause.** The paper's light (`estimatePaperLight`) takes pale parts of a picture for paper, and what is taken for paper is
  divided to white. A pale part is bright enough to be a start of paper and is followed down the soft slopes inside the
  picture; a picture that fades into its margin joins the margin there; and a pale piece bounded mostly by dark picture was
  never judged, since the test counted that border as "not the lesser".
- **Change.** The ground is cut at every level: a patch darker than a level with steps along 70 % of its outline is a printed
  thing with all that is in it. A piece is also judged by its meeting with paper alone. A page-size piece is a page.
- **Washout** (EVAL_LOOP.md), 138 dev pages, Clean before > now: 27 pages down, none up, mean 4.8 > 4.2. 114130 41.1 > 32.0,
  114430 14.3 > 6.8, 100333 22.3 > 16.2, 094301 22.2 > 19.5, 121354 22.6 > 4.6, 114521 19.8 > 7.7. By eye the pale
  hatched disc of 094301 is no better, and the lilac panel of 100333 comes back only in part.
- **Reading, Tesseract**, misread %, the loop's five sizes, Clean before > now. Books and test sheets read better, mail
  worse:

| Kind | by scan | by document |
|---|---|---|
| books (22 scans, 21 documents) | 6.65 > 5.91 | 6.24 > 5.45 |
| test sheets (9, 5) | 5.60 > 5.22 | 8.67 > 7.85 |
| mail (28, 10) | 11.63 > 12.03 | 11.77 > 12.95 |

  Numbers read, by document: books 76.2 > 76.7 %, test sheets 56.1 > 56.8, mail 61.2 > 59.8. Mail read at 21 sizes, misread:
  11.80 > 12.08 and 12.23 > 12.95. Most of the loss is one page with ten words beside a photograph (094807), which
  Tesseract loses at 5 of 21 sizes before and 8 of 21 now; the other 27 pages are about level by scan.
- **Cost.** Shade left on pages: 1.9 > 2.5 % of paper cells more than 8 % off. Some of it is the photographs kept.
- **Decision.** One page that Tesseract reads unsteadily does not hold back a fix for lost content. The app's reader decides.
- **Dropped on the way.** Judging page-size pieces like any other (gutter shade and crumpled facets stay grey). Counting a
  shift of tint as a step (the pale blue ground of 094807 was taken for a picture; misread 0.4 > 21.1).
- **Pictures.** Original does not use this estimate. All 262 dev files of the final build (kit
  `8374fc3bde9b`) are the same bytes as `tools/baselines/dev-kit-3f10bdb940fd.sha1`. Greyscale and Black & white use it and
  change; washout falls in both on the six pages measured. They were not scored for reading.
- **Checked.** 531 kit tests pass on Linux, two new; `tools/test_page_scores.py` passes, one new.
- **Not run:** the app's own reader (Vision, on the Mac), the phone, held-out.

## 2026-12-24: a book's pages end at their own outer edge (0.42)

Only the pages cut from spreads change. Outline, gutter, whole picture and every other scan are as they were.

- **Diagnosis.** On a thick book the outline takes in the page block. 160135: neither the proposers nor the judge is at
  fault. The pool holds the page's edge and the judge's choice lay on it (0 to 1 mm off on the left, 1 to 13 on the right);
  then the fine net moved the sides out by 11 and 25 mm, onto the block, whose paper is the page's colour. 121354: the
  judge. The right outline is in the pool and loses by a hair, 2.407 to 2.416, and the net then moves the sides on by 6 to 12
  mm. 130903: the block too; the outlines near the page score 2.09 against 2.32. 170948 does not share the cause: scraps of
  the table along its foot.
- **Why not the outline.** The outlines marked by eye take in the block on nearly every thick book, 5 to 10 % of the area, so
  an outline on the page's edge counts as wrong there; and a book's cover, if wanted, is in the whole picture. The page is what
  the person gets, so it is the page that is cut.
- **Depth cannot place the edge.** The height slopes smoothly over page edge and block (a clear step on one of the sides
  looked at). The picture can: STAGES.md, "The outer edge of a page".
- **Full dev run, 142 cases, before > now.** Outline right 105 > 105; spreads cut 60 > 60; gutters in tolerance 40 of 56 >
  40; no case changes in any of these. 88 outer sides of 55 books cut, none inside a page by the marks. Outer sides of the
  pages, straying from a line (`prag`, new in scorer 12), worst side: 160135 4.87 > 1.14 mm, 121354 1.45 > 0.90, 130903 1.76 >
  1.65, 170948 0.73 as before; all books, median 1.43 > 0.90, worst 4.87 > 3.05 (114521, where a printed photo runs to the edge).
  `rag`, read on the whole picture, cannot change: 160135 stays at 5.26.
  Pages with more paint inside their border than the app's mark allows (`edgePaint` over 0.035): 16 > 4 of 120.
- **Reading, Tesseract**, 18 books: misread 9.90 > 9.80 %, halves read too 6.92 > 6.49, numbers read 71.6 > 74.1, out of
  order 12.8 > 13.0. One book is worse beyond noise: 154222, misread 23 > 55 % while its halves read as before (13.9 >
  14.1): Tesseract's layout of a dark page, no print is lost.
- **Pictures.** 88 files change against `tools/baselines/dev-kit-3f10bdb940fd.sha1`, all of them pages of spreads; the new list is
  `tools/baselines/dev-kit-1b92d65500bb.sha1`. The flatten takes 0.2 to 0.4 s longer on a book here.
- **Checked.** 536 kit tests pass on Linux, five new; `tools/test_page_scores.py` passes, one new.
- **Open.** On 12 marked sides part of the block stays, on 3 all of it. Live, the page block and the covers are still two
  drawings, and "Move closer" still depends on which is followed.
- **Not run:** the app's own reader (Vision, on the Mac), the phone, held-out.

## 2026-12-25: "Move closer" asks about the whole book, not the drawing followed (0.43)

- **The report.** On a thick open book the live view says "Move closer" when the framing is fine (121354).
- **Diagnosis.** The message there is the fine-print one: under 10 photo pixels to the millimeter (9.2 at 31.6 cm) while
  the outline spans under 0.80 of the view (0.82 to clear). The pixels are the same whichever outline is followed; the span is
  not. The document finder's shape cuts a corner off the page block and spans 0.77 to 0.82, the rectangle finder's, round the
  covers, 0.88 to 0.89; the mark by eye spans 0.86. Since 0.38 the first is followed. So it is the *narrower* drawing that
  trips it, not the one that takes in the covers: measuring the top pages alone would say it more often. The judge of the final
  outline (2.407 to 2.416 on this scan) has no part in it: nothing of it runs live.
- **How common.** On five of the ten open books with a log it asks on readings where the mark leaves no room (121334, 121354,
  155943, 185514, 185528). Around the start the outline followed is 0.04 to 0.09 of the view narrower than the mark on four of
  them; on 185514 only before.
- **Changed.** `LiveOutlineTracker.extentShare`: the widest of Vision's drawings of the outline followed over the last 1.5 s,
  by its span in metres, seen from where the phone is now (STAGES.md). The limits and the rules are not touched, no number is new
  and nothing is fitted. The outline shown is the same at every reading.
- **Replayed**, all 15 dev logs, before (0.42) > now. "Full": the marked outline, put at each reading's distance, spans 0.80 or more;
  "room": less. Readings that ask for closer, before the scan / in its first 1.5 s:

  | scan | asked where full | asked where room | starts by itself, s from the recorded start |
  |---|---|---|---|
  | 121354 | 5 / 0 > 0 / 0 | 31 / 0 > 31 / 0 | none > -0.28 |
  | 121334 | 23 / 90 > 9 / 0 | 2 / 0 > 2 / 0 | -0.05 > -1.45 |
  | 155943 | 5 / 59 > 0 / 0 | 20 / 0 > 15 / 0 | -0.07 > -0.77 |
  | 185514 | 18 / 0 > 2 / 0 | none | -0.45 > -0.95 |
  | 185528 | 23 / 80 > 7 / 0 | none | none > -0.37 |
  | 155828 | none | 25 / 90 > 17 / 0 | -0.35 > -0.85 |
  | 121134 | 6 / 0 > 6 / 0 | 64 / 0 > 64 / 0 | -0.03 > -0.03 |
  | 155904 | none | 16 / 0 > 16 / 0 | none > none |
  | the other seven (three books, folded form, brochure) | none | none | as before |

  No scan newly asks. No start is later; six are earlier or come at all.
- **The cost, 155828.** Its mark spans 0.78, a hair under the limit, and the covers 0.80. It still asks before the scan (1.7 s, was
  2.5), no longer in it. A mark is good to about 0.02, so it cannot say which is right. No other scan with room loses the message.
- **Not covered.** 45 more dev scans keep the readings before the scan but not Vision's shapes; 37 of them said "Move closer".
  12 of the 82 older ones, with neither, said it too. None can be replayed with this change. 130903 is one of them; 160135 has a
  log and asks at no reading, before or now.
- **Tried and not taken.** The same with the ratio of the two drawings, taken at one reading, on the drawing followed: that drawing
  jitters, and the span came out up to 0.08 over the mark. The middle of the last drawings, not the widest: nearer the mark
  (0.02 off against 0.03) but 121334 and 185514 asked again. Leaving out the made outline round two pages where it is the one
  followed: 185528 asked at 22 readings, not 7.
- **Pictures.** Full dev run, kit `cc9c59d456aa`: all 262 files of the 142 scans are the bytes of
  `tools/baselines/dev-kit-1b92d65500bb.sha1`. Outline right 105, spreads cut 60, gutters in tolerance 40 of 56, as before.
- **Checked.** 540 kit tests pass on Linux, four new.
- **Not run:** the phone, held-out, the app's own reader (Vision, on the Mac).

## 2026-12-25: no better edge term for the mark (not built)

A record of a trial. Nothing in the app or the kit changed; the version stays 0.43.

- **Asked for.** Four pages the eye doubts for their edge are marked good (143058, 083143, 170948, 171421). Is there one measure of
  the finished picture's border that catches two or more of them, with no page good by eye newly marked, and could replace `edge-paint`?
- **The marks now.** Three were made again (captures `0543e06`): 152701 and 162257 are good, 143837 is upside down with wavy squares.
  142 dev scans, good by eye: marked good / doubted 80 / 19; doubted by eye: marked good / doubted 12 / 31.
- **What is at the edge.** 143058: scraps of table and a thin dark line along the top. 083143: no table; the paint cuts into the foot in
  square steps. 170948: a row of small dark specks at the foot, table at the top corners. 171421: scraps of table at the top corners, a dark
  strip on the left. Three different faults, and small: `edgePaint` 0.012, 0.027, 0.009 and 0.019, limit 0.035.
- **Why they do not part.** Good pages have the same: 162312 has like specks at the foot and table at the gutter, 134532 and
  161909 have scraps of table. At `edgePaint`'s own numbers 33, 5, 44 and 13 of the 80 good pages stand at or above the four.
- **Measured**, by script on the pictures of kit `cc9c59d456aa`: per side, the share of the border with table or dark before the paper and how
  deep it goes in mm; area and number of scraps, by three darknesses and by colour; loose islands in the paint; steps, turns and
  roughness of the page's outline at 2, 5 and 10 mm; `rag`, `prag`, `bg`. 74 numbers, with their versions per mm of edge. None alone
  catches two of the four with no new false alarm. Taken apart, loose sheets and books, still none.
- **One pair does, and was not believed.** 30 or more dark scraps and a loose island: 143058 (31 scraps) and 171421 (51), good pages up to 29,
  and the same with each document left out. But it is the best of 2,701 pairs; the same search splits two of four *good* pages, drawn
  at random, from the rest in 49 % of 300 draws; and with the grid, darkness, least area and depth moved a little it holds at
  21 of 135 settings. It would be a limit fitted to one page by two scraps.
- **`edge-paint` stays.** Its three false alarms (162334, 083624, 131326) are at 0.083, 0.063 and 0.037, among true ones; no higher limit
  clears them without losing pages.
- **Not run:** no kit build and no new dev run, since no code changed; held-out, the phone, the Mac.

## 2026-12-25: Photo and Shape back on a book's pages (0.44)

- **Asked for.** Since 0.37 every open book is cut in two, so the photo and the shape were seen only after "Join pages". The owner
  liked seeing both.
- **Done.** A page of a cut spread offers Photo and Shape again: those of the whole spread, with a line "The photo of both pages" or
  "The shape of both pages". To look at only: the page is still saved and shared as its own flattened picture, and Rotate is off
  there. Each is offered only if the spread has it. Plain and Adjust edges stay on the joined spread. Flattened pictures unchanged.
- **Not run:** the phone.

## 2026-12-25: the last of the table goes from the page's edge (0.45)

- **Asked for.** Take scraps of table, dark specks and thin dark lines along the edge out of the finished picture, at the cause.
- **Cause.** One for most: the trim and the rim's cleaning compare single lines of pixels with one table colour a side and
  stop at 0.4 mm of blur. 143058 and 162257: a blur of 1 to 2 mm. 170948: the foot found at 190 of 457 places, its shadow half
  cleaned. 171421: strips of a cover. 134532: a side laid 3 to 10 mm outside the paper. 161909, 162312: cover and glare.
  083143 is another fault (the paint cuts into the foot) and is not touched.
- **Done.** `clearEdgeScraps`, the end of the rim's cleaning (STAGES.md, "The last of the table at the edge"). No option.
- **Scraps left**, mm² within 1.5 mm of the paint, before > now: 143058 91 > 27, 162257 152 > 36, 171421 259 > 66, 134532 171 > 79,
  161909 151 > 121, 170948 72 > 64, 162312 75 > 70, 083143 40 > 37.
- **A first build was not taken.** It cleaned more (143058 to 7, 162257 to 4) but bit ragged holes in blank paper in shade (201103, 201151,
  172012, 172105, 182043, 201413, 171822), was 0.28 s slower at the median and lost a true doubt (100333). Newly painted area that
  looked like the paper behind it, all dev: 592 mm² then, 47 now, and what is left is edge line, table and page block. The price is
  scraps in shade that stay.
- **Looked at.** Every newly painted place of about 1 mm² or more: 681 in the whole pictures, 217 in the cut pages of the spreads that
  changed by 5 mm² or more. No print, photo or drawing is lost. Three cut pages change in width: 171421's first now ends at its own edge, not
  the cover's (7 mm narrower); two by 0.2 mm.
- **Scores**, full dev run, kit `911cff1af691`. Outline right 105, spreads cut 60, gutters in tolerance 40 of 56; good marked good 80, false alarms
  19, caught 31, missed 12: all as before. Tesseract misread 10.7 > 10.8 % (by document 10.8 > 11.0), halves read too 8.6 > 8.7, numbers 65.9 > 65.8
  (67.3 > 67.0); 13 pages better, 12 worse, 35 the same. 083208 and 083800, where the words come out most differently: the print's
  pixels hardly change, and as many words are found line by line; Tesseract cuts the page into other blocks.
- **Time.** 0.18 s more at the median of eight scans, 0.31 at most (Linux, best of four).
- **Pictures.** 258 of 262 files differ from `tools/baselines/dev-kit-1b92d65500bb.sha1`. New list:
  `tools/baselines/dev-kit-911cff1af691.sha1`.
- **Checked.** 547 kit tests pass on Linux, seven new.
- **Not run:** the app's own reader (Vision, on the Mac), the phone, held-out. The limits are set by hand, not with documents left out.

## 2026-12-25: seven more open books in the dev set, 149 cases (no version change)

- **Added** to `tools/eval_loop.py`, group `book`: dev 20261223-160221, -160612, -160637 and 20261224-212942, -213002, -213018, -213029;
  held out 20261223-160228, -160628, -160740 and 20261224-212956, -213012, -213022. The held-out ones were not opened. Dev is now 149
  cases (72 books), held-out 106. The kit and the app are not touched.
- **The seven**, on main `b8ac5f7` (0.45, kit `1bf82abbad66`): outline right on 6 (overlap 95.2 to 97.9 %; 160221: no page found); six
  spreads cut, five at the marked gutter (160637 is off by 0.67, 0.6 allowed). The mark: of five good by eye three are marked good and two
  "check" (212942, 213029); the two the eye doubts are caught (160221 retake, 160637 check). The same as the Mac reported.
- **All dev, 142 > 149.** Outline right 105 > 111; spreads cut 60 > 66; gutters in tolerance 40 of 56 > 45 of 62. The mark: good marked
  good 80 > 83, false alarms 19 > 21, caught 31 > 33, missed 12 > 12. The new ones have no reference text, so the reading numbers stay.
- **Pictures.** All 262 files of the 142 older scans are the bytes of `tools/baselines/dev-kit-911cff1af691.sha1`. The new list has 281:
  `tools/baselines/dev-kit-1bf82abbad66.sha1`.
- **Not run:** held-out, the app's own reader (Vision, on the Mac), the phone.

## 2026-12-25: "Move closer" remembers the book when the outline changes (0.46)

- **The report.** On scans made with 0.43 the message still came before the scan: 1.7 s on 212942, 1.7 s on 213002.
- **213002: false.** The fine-print rule: 31 cm, 9.2 to 9.4 pixels to the millimeter, span read as 0.799 to 0.819, about 0.83 by the
  mark. The tracker took a new outline, which emptied the 1.5 s of drawings, and one narrow drawing (0.799) set the message off; the
  0.82 to clear then held it. A wide drawing had been on offer 0.16 s before.
- **212942: three causes, none of them the fine-print rule.**
  1. 0.4 s with no outline: Vision gave no reading for 1.75 s as the camera started, and depth alone read 60 to 68 cm (limit 55). Stays.
  2. 0.9 s by area: 48 falling to 36 cm, area 0.22 to 0.24, span 0.67 to 0.76 (0.55 to 0.74 by the mark). True: the phone was still coming
     in. Stays; the message is not silenced while the phone approaches.
  3. 0.4 s by area: one page was followed in place of the spread (area 0.20, span 0.61). Wrong outline; gone.
- **Changed.** `LiveOutlineTracker`: a new outline starts with the drawings of it seen in the last 1.5 s; one page of a spread seen then has the
  spread's span; a spread made of two pages and not followed counts as seen (STAGES.md). The rules and limits are not touched and no number is new.
- **Replayed**, all 22 dev logs, 0.45 > now. Seconds of "Move closer" before the recorded start; "false": the marked outline, put at each
  reading's distance, spans 0.80 or more. The start by itself is at the same time on every log.

  | scan | said | of it false | starts by itself, s from the recorded start |
  |---|---|---|---|
  | 213002 | 1.8 > 0 | 1.8 > 0 | -0.05 |
  | 212942 | 1.7 > 1.3 | 0 (0.4 on the wrong outline > 0) | -0.05 |
  | 160221 | 0.5 > 0.1 | 0.5 > 0.1 | none |
  | 185514 | 0.2 > 0 | 0.1 > 0 | -0.95 |
  | 185528 | 0.7 > 0.7 | 0.7 > 0.7 | -0.37 |
  | 121334 | 1.1 > 1.1 | 0.9 > 0.9 | -1.45 |
  | 160637 | 0.8 > 0.8 | 0.8 > 0.8 | -1.08 |
  | 121134 | 6.6 > 6.6 | 0.4 > 0.4 | -0.03 |
  | 121354 | 3.1 > 3.1 | 0 | -0.28 |
  | 155828 | 1.5 > 1.5 | 0 | -0.85 |
  | 155904 | 1.6 > 1.6 | 0 | none |
  | 155943 | 1.5 > 1.5 | 0 | -0.77 |
  | 152701, 162210, 162257, 122326, 155743, 160135, 160153, 160612, 213018, 213029 | 0 | 0 | as before |

  The outline shown is the same at every reading, and no log newly has the message.
- **Still false:** 185528, 121334, 160637, 121134 and 160221. On the first three the drawings of the whole book are, at most
  readings, up to 0.05 of the view narrower than the mark. A mark is good to about 0.02, and the distance is the depth's median.
- **The cost.** A small sheet taken just after a larger shape round it can wait up to 1.5 s for the message. In tests a small sheet far off, and a
  small spread far off, get it at once, and a phone that drew back within 1 s.
- **Tool.** `--replay` prints every instruction before the scan. Before, it left out the wait for a new page, so 213002 read 0 s.
- **Pictures.** Full dev run, kit `af3117a0137b`: all 281 files of the 149 scans are the bytes of `tools/baselines/dev-kit-1bf82abbad66.sha1`.
- **Checked.** 552 kit tests pass on Linux, five new.
- **Not run:** the phone, held-out, the app's own reader (Vision, on the Mac).

## 2026-12-25: what "few readings" is worth, and one depth reading against a stack (not built)

Asked because 212942 and 213029, good by eye, are marked check only for `few-readings` (a burst of 12 or more, fewer than 6 used).
Nothing changed: no form tried keeps the 33 catches. 149 dev scans, kit `af3117a0137b`, Linux.

- **Raised on 19 scans:** 9 good by eye, 10 doubted. It alone marks 14, each another document: **9 false alarms** (084110, 143550, 155315, 114130,
  160645, 182835, 130929, 212942, 213029) and **5 catches** (114405, 114430, 114521, 160524, 172247). With one reading used 5 and 2; with
  4 or 5 used 4 and 3. The size of the movement does not part them: the catches show 0.37 to 0.48 mm, most false alarms more.
- **The catches look indirect.** Tags: shadow 2, ragged edge 2, not-paper-kept 1; none says "not flat". On 114430 and 114521 the ragged edge is
  still there with every reading stacked. Still, the eye doubts 5 of these 14 and 12 of the 95 pages with no mark.
- **Where the readings go.** None of the 19 lost one in `StackDepth.swift`. `checkPageMotion` flags the burst (over 2.0 times and 0.3 mm; 0.8 mm
  with the phone travelling) and `FitFolds.swift` keeps a window round the photo, or one reading. On 212942 and 213029 the window
  (9 and 11 readings) was flagged at 2.27 and 2.18 times; 114521, a catch, at 2.12, so no ratio frees those two and holds it.
- **Tried.** The first row is worked out from the terms; the other three were built and run on the scans concerned (10, 19 and 19), the rest
  taken as unmoved. A fourth build, the 0.8 mm floor on the whole burst, was stopped early and has no result.

  | change | good marked good | false alarms | caught | also |
  |---|---|---|---|---|
  | none | 83 | 21 | 33 | |
  | the term told only | 92 | 12 | 28 | loses all five |
  | a window under 0.8 mm is taken | 85 | 19 | 31 | loses 114521, 160524; 212942 gets `edge-paint` (0.061); outline right 111 > 109 (155315, 212942) |
  | a window of 6 where it was smaller | 89 | 15 | 30 | loses 114405, 114430, 172247; 182835 overlap 97.5 > 89.8; 083800 misread 28 > 40 % |
  | every reading stacked | 90 | 14 | 28 | loses all five; 182835 has no page (retake); 212942 gets `edge-paint` |

- **The same page both ways.** The 130 dev scans that use 6 readings or more, made again from the one nearest the photo:

  | measure | scans | stack | one reading |
  |---|---|---|---|
  | outline right | 130 | 101 | 106 |
  | the same, books | 60 | 44 | 48 |
  | `prag`, median mm | 55 | 0.90 | 0.74 |
  | `cer`, mean % | 54 | 10.0 | 10.3 |
  | `pcer`, mean % | 54 | 8.1 | 8.8 |
  | `key`, mean % | 53 | 66.6 | 67.7 |
  | `sim`, mean mm | 18 | 1.32 | 1.32 |
  | `local30`, mean mm | 18 | 0.206 | 0.199 |
  | `bend`, mean mm | 106 | 0.116 | 0.106 |
  | gutter in tolerance | 49 | 35 | 19 (biased, below) |

- **What it shows:** by these measures one reading is not clearly worse than a stack. **What it does not:** that stacking is of no use
  (reading is a little worse without it, the differences are small and were not tested), nor anything about pages that really moved, since most
  of these bursts were steady. `sim` and `local30` are test sheets only; no book's flatness was measured.
- **The gutter score is biased.** A gutter mark is a percent of the picture's width in an earlier build's picture, so a change of page width
  counts as a miss. With the wider window 212942, 213029 and 160524 scored 0.95 to 1.47 % off (tolerance 0.6), and by eye the cut was at the
  gutter on all three.
- **Not run:** held-out, the Mac's reader, the phone, the kit tests (no code changed).

## 2026-12-25: the gutter score belongs to the scan, not to a build (evaluation only)

A gutter mark was a percent of the picture's width in the build it was made on. A build that made the page wider missed its marks with the cut
still on the crease. No version change: the app writes and shows what it did.

- **The mark** is now two places on the crease in the untouched photo, with a tolerance in millimetres on the page (EVAL_LOOP.md, "The gutter").
- **The cut goes to the photo.** `flatscan-analyze` writes `cut-in-photo.json` for each spread it cuts: a grid on the page round the cut, with the
  place of each node in the photo, by the layout, net and camera of the picture (`FlattenEval/CutInPhoto.swift`). The tool reads the marked places back
  through it. Nothing written before was enough: `flatten.json` holds neither net nor layout.
- **Tried first: one scale at the cut** (pixels of photo per millimetre). Wrong far from it, since paper turning down into the gutter is seen ever more
  narrowly: 161909, 8.8 mm off, read as 18.4. Hence the grid. Where a page curls over the gutter a place in the photo is several on the page; the
  one nearest the cut counts, within 3 pixels.
- **62 marks converted**, none with a near build. Each names its kit; the four (`d6ed6b83ba97` 50 marks, `cc9c59d456aa` 6, `d7804bd67d61` 4, `eba30516c8ea` 2) were
  rebuilt and the marked line taken to the photo by that build's own mapping. The 52 pictures that have a byte list are the same bytes. On main, where
  58 of 60 cuts can be set against the older miss times the width, the two agree within 0.25 mm (the 59th, 182431, lies on such a curl: 2.0 for 0.4 at one end).
- **Tolerance:** 0.6 % of the marked pictures' median width, 394.5 mm, is 2.4 mm.
- **Main, both ways:** 45 of 62 by the older mark, 46 by the new. One changes: 162334, 1.87 % for 1.5, now 5.75 mm for 5.9. Its picture is narrower than most
  (338 mm), so its 1.5 % was 5.1 mm, and 5.9 is that of a typical one.
- **The bias is gone.** The same 62 on builds made for this only, by an edit of `FitFolds.swift` not kept, and on 0.36:

  | build | width moved over 1 mm | older mark | new mark |
  |---|---|---|---|
  | main (0.46) | | 45 | 46 |
  | a window under 0.8 mm is taken | 4 | 42 | 46 |
  | every reading stacked | 22 | 37 | 46 |
  | one reading for all | 49 | 28 | 47 |
  | 0.36 (`d7804bd67d61`) | 2 | 44 | 45 |

  The larger miss, main > window > every reading:

  | scan | width, mm | older, % | new, mm |
  |---|---|---|---|
  | 212942 | 395 > 413 > 405 | 0.29 > 0.95 > 1.17 (0.6) | 0.9 > 0.8 > 1.0 (2.4) |
  | 213029 | 378 > 386 > 385 | 0.17 > 1.39 > 1.49 (0.6) | 0.6 > 1.2 > 0.4 (2.4) |
  | 160524 | 403 > 406 > 404 | 0.20 > 1.47 > 1.20 (1.0) | 0.8 > 0.7 > 0.9 (3.9) |

  By eye, the cut drawn on the photo: at the crease on all nine. Of twelve others looked at, the eight that pass by the new mark are at it; of the four that miss, three are
  beside it (171935 with every reading, 171328 and 130929 with one) and 162312's mark is wrong.
- **It still moves where the cut does.** "One reading" gains and loses single scans both ways; 47 for 46 says nothing for it.
- **What the photo shows of the old marks.** Six are not where the pages meet, and are to be made again: 171822, 162312, 162334, 161909, 171155, 171328. On 171822 the cut is
  as far off (about 6 mm) and passes.
- **The other marks.** `outline_truth.json` is four places in the photo: not biased. `rag` and `prag` have no marks. The marks by eye are of one kit's picture, and
  say so. Found on the way: nine outline marks (162210, 162257, 122326, 155828, 155904, 155943, 160153, 185514, 185528) name `image_0000.jpg`
  where another photo is flattened, and the tool compares them without a word.
- **Filed, and the baseline (Mac session, captures 9e8533d and 3bd11d4).** 51 of the converted marks were on the crease by eye; eleven were made again: the six
  above, 182835, 182010, 130903, 171421, and 172012 (in the shaded band beside the left page's edge, as 171822 was). Rule where the left page overhangs: the crease
  is at that page's visible edge. Main 52eefc7: **45 of 62**. 171822 now misses by 15.0 mm and 172012 by 4.45 (3.9 allowed); both had passed on a mark that shared
  the cut's error. The nine outline marks now name the photo that is flattened; their corners were 30 to 130 pixels loose and were placed again by eye. Outline
  right on **110 of 149** (111 by the loose marks; 122326, 155828, 155904, 160153 miss).

## 2026-12-25: a shadow lying across an open book marks the page (0.47)

- **Asked for.** Measures of the faults that `few-readings` catches by luck (shadow, ragged edge, extra material kept), so that it can become told
  only. One was found: the cast shadow. `few-readings` stays as it was.
- **What it measures** (`CastShadow.swift`; STAGES.md section 7). A book's own shade runs along the gutter, a hand's shadow does not. With the
  middle level at each distance from the gutter taken away, the share of a page's bare paper where the light changes by more than 3 % over 6 mm
  along the gutter; 7 % or more on the worse page marks the spread, and in the app the page it lies on. It says "A shadow lies across the page."
- **Verdict against the eye**, full dev run, 149 scans, kit `40a2285f4ad0` (the kit merged differs from it in one comment):

  | | good marked good | false alarms | caught | missed |
  |---|---|---|---|---|
  | 0.46 | 83 | 21 | 33 | 12 |
  | 0.47 | 83 | 21 | 36 | 9 |
  | the limit chosen again with each document left out | 83 | 21 | 36 | 9 |
  | 0.47 with `few-readings` told only (not taken) | 92 | 12 | 31 | 14 |

  Three scans change, all good > check, all tagged shadow: 171935, 172105, 172214.
- **Was it luck?** In the script it was tried in, the same three were found, none false, with the settings and the limit both chosen without the document scored
  (162 settings: the margins, the printed step, the change, whole spread or worse page). The best of the 162 on five good spreads drawn at random parts three of
  them from the rest in 2 of 1,000 draws. Not all settings do as well: with the worse page 45 of 81 give three and none false, 15 raise one false alarm, seven
  of them on a page already marked.
- **Its weakness.** The three are of one book in one sitting. Good pages have the same shadow, fainter (212942, 172012, 171856, at 0.061 to 0.065 for a limit of 0.07).
  It needs other books and other light before it is called proven.
- **Tried first for shadow, no use:** how uneven the paper is, in any direction (12 to 60 mm round, steepness, spread of levels; 0.73 by rank at best, none over all good
  pages). Printed pictures, tints and crumples are more uneven than any shadow. A first form also put 114430 and 114521 on top, for their printed photographs:
  a catch for a wrong reason again, so a page of pictures now gives no number.
- **Ragged edge under the paint limit: nothing.** `prag` puts 114521 (3.05 mm) and 114430 (1.77) over every good spread (1.62 at most), but 114521's side is straight: the
  measure took a dark photograph for the edge. 114430's does waver, and so do 120419 and 130810, good by eye. Teeth and notches in the paint narrower than 2, 4 and 8 mm, in the exact
  paint: 0.60 to 0.64 by rank; at best 21 good pages stand at or above 114521 and 50 at or above 114430.
- **Extra material kept: nothing.** How much of the picture lies outside the pages' own edges: eight of the first ten are good by eye. Dark
  material that touches the border: 160524 is under all good pages, 160637 under 38 of them at the best darkness.
- **So `few-readings` cannot be told only yet:** it would lose 114405, 114430, 114521, 160524 and 172247, five for the three won.
- **Pictures.** All 281 files are the bytes of `tools/baselines/dev-kit-1bf82abbad66.sha1`; that list still holds.
- **Checked.** 564 kit tests pass on Linux, nine new; `tools/test_page_scores.py` passes.
- **Not run:** held-out, the Mac's reader, the phone. The app's build is CI's.

## 2026-12-25: the cut follows the line that runs from head to tail (0.48)

- **Asked for.** On main 17 of the 62 marked dev spreads were not cut within the mark's tolerance. Find why, by cause, and put the cut on the crease more often.
- **Diagnosed** by the cut and the mark drawn on the photo and the picture, and by the miss of every candidate line that was weighed:
  1. **A line in tolerance was a candidate and another won: 12.** 114430, 120328, 171347, 172012, 172214, 162135, 162334, 134555, 160637, 182431, 182734, 130903. On most of
     them the crease can be plainly seen. The winner was a place from the depth, the picture's middle or the edge of a photo, by the terms that are as good a few
     millimetres off (`margin`, `valley`). The term for the line was full at 60 levels in one pixel in the median band, whether or not the line went on to the page's ends.
  2. **No candidate was in tolerance: 5.** 121952, 170924, 170948, 171822, 182010. Each band's strongest column was taken by itself, so the line fell between the
     crease, a printed box, the coils of a spiral binding and the shade's far side.
- **One measure mends both:** the line from head to tail with the most step under it, followed from band to band, over bands' middle brightness. The strongest such line, with no
  other evidence, is within tolerance on 53 to 56 of the 62 for a step read over 0.5 or 0.75 mm and capped at 40 to 80 levels; one of the first three on 57 or 58. The page's outer edge was already found this way (0.42).
- **Changed** (`Spread.swift`; STAGES.md, "Books as pages"). The candidates are the four strongest such lines. Gone: the proposers from the depth's valley, the fold model's crease, the
  corridor, the middle and the four columns, the step that moved each onto a line near it, and the terms `valleyDepth`, `lineHeld`, `sideStep` and `offMiddle`. New: `lineEnds`.
  Seven terms for ten. The following of a line is one function for the gutter and the page's outer edge. A scan saved before 0.48 is read and cut as it was.
- **Dev, 149 scans**, kit `768be00f71ed`, against main abf10a9 (`d9bd08238f39`):

  | | 0.47 | 0.48 |
  |---|---|---|
  | gutters in tolerance, of 62 | 45 | 56 |
  | median miss, mm; within 1 mm | 0.63; 35 | 0.60; 43 |
  | worst miss, mm | 18.8 | 14.2 |
  | spreads cut | 66 | 67 (170924) |
  | outline right, of 149 | 110 | 110 |
  | good marked good, false alarms, caught, missed | 83, 21, 36, 9 | 83, 21, 36, 9 |
  | misread on the 19 cut books with a text, %; halves read too | 9.65; 6.16 | 9.48; 6.38 |
  | numbers read; out of order, % | 74.7; 12.4 | 74.0; 12.1 |

  The reading numbers are Tesseract's and move by 114130, 120419 and 171421, up and down: no gain or loss in reading is shown.
- **Each scan whose result changed**, mm: 114430 18.8 > 0.55, 162334 9.4 > 0.95, 120328 6.45 > 1.9, 172214 4.3 > 0.1, 162135 4.25 > 3.1 (3.9 allowed), 130903 3.8 > 1.05,
  182734 2.85 > 0.25, 171347 2.75 > 2.35, 134555 2.65 > 1.4, 160637 2.6 > 0.9, 182431 2.5 > 0.3. None of the 45 is lost.
  Nearer their limit than before: 171155 0.6 > 2.2, 171421 0.1 > 1.4.
- **Still wrong:** 171822 14.95 > 5.85, 121952 7.75 > 4.0 (3.9 allowed), 172012 4.45 > 5.2, 170924 not cut > 4.1, 170948 6.6 > 14.15 (worse), 182010 not cut. In the picture's margins by eye on those looked
  at (170948, 171822, 172012, 170924, 121952): no print is cut. 170924's pages come out "check" and "good".
- **Each document left out:** 55 in tolerance, 66 cut, no other page cut. Each day of scanning left out: 54, 65, none.
- **Found by a kit test, not by the dev set:** the first fit cut a made-up sheet with a strong fold and print across it. The dev set has one page with print
  across a fold, so `printCrosses` is set by that reasoning and not fitted.
- **A first build took the line's place from the 0.75 mm step.** It had 56 too, but the median miss rose to 1.0 mm, since that step is as strong anywhere beside a thin dark slit.
  Taking the sharpest column near the line put that right.
- **Tried, not built:** a cut that bends with the line: one more in tolerance (57 for 56 with nothing but the strongest line), for a new saved format.
- **Pictures.** No whole picture changes, and no file of a scan that is not a cut spread. The two pages of all 66 spreads cut before differ, and 170924 has two new ones. New list: `tools/baselines/dev-kit-768be00f71ed.sha1`.
- **Time:** the search for the gutter 0.08 > 0.09 s a scan on this machine (ten scans, best of three), of about 5.6 s in all.
- **Checked.** 570 kit tests pass on Linux, six new.
- **Not run:** held-out, the Mac's reader, the phone. The marks are one reader's.

## 2026-12-26: the 39 wrong outlines, by cause

- **Asked for.** On main (0.48) the outline is right on 110 of 149 dev scans (overlap 0.95 or more with the corners marked by eye). Find why the
  other 39 miss, by cause, with the found outline and the mark drawn on each photo, every candidate of the pool measured against the mark,
  and the outline followed from the search to the end.
- **Where it is lost.** The outline the search chose is right on 9 of the 39 and a later step spoils it. On 25 a right outline was in a pool and was not
  chosen; on 5 there was none (095100, 171243, 122121, 100957, 182010).
- **Causes:**

  | cause | scans | |
  |---|---|---|
  | the search is right, a side is placed wrongly after it | 9 | by the net's move outward: 100942, 154432, 182509, 131326, 160153, 182043, 144909; by the refining on the unfolded sheet: 121717, 161909 |
  | the head or the leaves' fan of a raised page block cut short or long; few right candidates | 7 | 130810, 155828, 160221 (no page), 130929, 134510, 182010, 171243 (no page) |
  | a dust jacket or its flap taken with the page; the right outline loses narrowly | 6 | 120419, 114405, 114157, 114521, 114430, 154222 |
  | a curled letter | 5 | 083754, 083800, 083806, 083612, 083624 |
  | a crumpled sheet whose sides bow | 4 | 233545, 233220, 233435, 144857 |
  | one of a kind | 8 | 095100 (a sign on a cone, no page), 100824 (half of a folded note), 123917 (another object), 122121 (a cover that is all picture), 100957 (a round thing), 155904, 122326 (a zigzag edge, 94.99), 123938 (a second paper under the edge) |

  Eleven of the 39 are at 94 % or more.
- **Marks to look at again on the Mac** (none moved, none tuned to): 100957 (round: the box's turn is arbitrary), 155904, 130810 and 095100 (noted unsure when made), 182010 (a corner seems to lie inside
  the curled page), 121717 (is the torn strip at the coil part of the page?), 160153, 131326, 134510 and 182043 (four corners cut the arch of a raised head), 122326 and 161909 (at the line).
- **Found on the way: the traced edge lies out on the table.** The net's walk to the paper's edge is made in the small photo with its print wiped out, which spreads bright paper over the table;
  `spread` takes back only a part. The sides so placed lie about 2 mm beyond the paper, 3.7 on books' fore-edges and 0.4 elsewhere (medians).
- **Tried for it, not taken: the edge read from the photo with its print.** From the last paper seen, back in to the first place nearer the paper's colour than that of what lies beyond; sides then moved
  from 1.5 mm, and weighed against the best place within 3 mm. Full dev run: outline right 117 (gained 100942, 154432, 182509, 123938, 182043, 144909, 233435, none lost; 117 too with each document left out
  for the 1, 1.5, 2 or 3 mm), gutters 56. But 138 of 149 cases' pictures change; the verdict against the eye falls to 82 good marked good, 22 false alarms, 32 caught, 13 missed;
  and on 121134 the stage that keeps paper bowing out past the outline now adds a blank strip 44 mm wide (170924 and 213029 grow by up to 10 mm). Tesseract's misread rises 10.7 to 11.8 %; the two largest rises are 154432
  and 114130, whose pictures look as good or better by eye. That stage has to hold with a tighter outline before this can go in.
- **Tried, no use:** the judge takes the choice where it leads the rules by 0.06 or more (one gained, two lost, 100942 to 34 % overlap); a net's move weighed by the whole score (107 to 110); a limit on the colour's drop at
  the rim (107 to 110); a larger least move (loses 155943 and others); sides pulled back by a fixed 0.5 to 3 mm (110 to 111); no refining on the unfolded sheet, or held by the judge (six gained, six lost);
  the gutter being in the middle, against jackets (marks are up to 5.5 % off it, the wrong outlines no more).

## 2026-12-26: a side does not move over a step up (0.49)

- **What.** Where the surface steps up by 5 mm or more going out across a side as it stands, what lies beyond stands on or above the sheet. The judge's side terms charged that step to the side as it stands
  and lost it once the side had moved past. It now keeps its charge and takes that of a step inside (STAGES.md, "A side the fine net would move is the judge's to weigh"). No new constant or weight.
- **Dev, 149 scans**, kit `0abbfe2e7c83`, against `768be00f71ed`:

  | | 0.48 | 0.49 |
  |---|---|---|
  | outline right | 110 | 112 (100942 84.7 > 97.6, 154432 93.0 > 96.8; none lost) |
  | gutters in tolerance, of 62; spreads cut | 56; 67 | 56; 67, the same |
  | good marked good, false alarms, caught, missed | 83, 21, 36, 9 | 83, 21, 35, 10 |
  | misread, %; halves read too (Tesseract) | 10.73; 8.78 | 10.72; 8.78 |

- **The one more "missed" is 100942.** Its mark by eye ("look": other things kept, content cut) was made on the old picture. The strip of the thing beside it is gone from the new one, and with it the ragged edge that
  raised the warning. Whether the new picture is good is for the eye to say; a few millimetres at one edge may still be cut.
- **Each document left out:** nothing is fitted; with or without the step chosen on the other documents, 112. By simulation a limit of 2, 4 or 5 mm gives the same two scans.
  The two are two documents: little evidence for how often this helps elsewhere.
- **Pictures.** 100942 and the three files of 154432 differ; the other 147 cases are the same bytes. New list: `tools/baselines/dev-kit-0abbfe2e7c83.sha1`.
- **Checked.** 571 kit tests pass on Linux, one new. Time a scan 8.14 > 8.08 s in full runs of three at a time: no change.
- **Not run:** held-out, the Mac's reader, the phone.

## 2026-12-26: what stands out past the edge is asked by one score, and the paper's edge is read from the photo (0.50)

- **Why.** The edge read from the photo itself won five outlines but was held back (the entry on the 39 wrong outlines): the stage that keeps paper beyond the outline then added a blank strip on some books.
- **The strip, on 121134.** The strip was no paper. `followOverhang` followed a flat grey thing beside the book, at one corner, for 9 mm of the side: 226 levels inside the edge, 112 outside, standing out 43 mm at once.
  The picture was then made again with 35 mm more room, nearly all blank. Two rules could have stopped it, and neither applied: the one for a darker step works only on a flat sheet, the one for a stretch that stands out over 8 mm only
  away from the corners. The older outline lay far enough out that the walk met the table at once: luck. The same fault was on main already, with other things: 100957, 114157, 123917, 123938, 154222, 162210, 162334, 171328 among them.
- **What, 1.** Both rules are replaced by one score for each stretch (`OverhangEvidence`): the step in colour across the edge over 20 levels, plus how far it stands out where it begins over 8 mm; under 1 it is the sheet. Both limits
  are the kit's old ones. The stretches kept on dev score 0.72 at most, those dropped 1.97 at least: any limit between gives the same pictures, so each document left out changes nothing. The option set from `isFlat` is gone, and `isFlat` with it.
- **What, 2.** The traced edge from the photo, a side moved from 1.5 mm (3 before), and the move weighed against the side's best place within 3 mm.
- **Dev, 149 scans**, first form (kit `279c36d74b4b`; the second is below), against `0abbfe2e7c83`:

  | | 0.49 | 0.50 |
  |---|---|---|
  | outline right | 112 | 117 (144909, 123938, 182509, 182043, 233435; none lost) |
  | gutters in tolerance, of 62; spreads cut | 56; 67 | 56; 67 |
  | good marked good, false alarms, caught, missed (marks of the old pictures) | 84, 21, 35, 9 | 85, 20, 28, 16 |
  | misread, %; halves read too (Tesseract) | 10.72; 8.78 | 11.81; 9.89 |
  | the same with the paper's light evened before reading | 9.59; 8.99 | 9.76; 9.29 |

- **Two counts are worse as they stand.** *Verdict:* seven pages marked "look" or "poor" lost the warning "ragged edge", because the strip or the ragged side that raised it is gone: 100333, 154432, 171328, 123917, 123938, 162210, 233545. The
  marks were made on the old pictures; they need fresh ones. 123917 is still the wrong thing, and was caught only by the strip. The one new false alarm, 170924, keeps 8 mm more of the page's real arch.
  *Reading:* the rise is not the reader's jitter (pictures cropped by 7 pixels or made 1.5 % smaller give it again: 10.27 and 10.68 against 11.94 and 11.86). On 154432, 114130, 083208, 120419 and 170924 the print is as sharp as it was, and Tesseract drops whole
  areas of darker paper along a line of shade; with the paper's light evened in both builds' pictures the difference goes, or nearly (083208 still 2.4 points worse). Left: 083800 (+11), a curled letter whose net settles otherwise, and 144808 (+3), a crumpled sheet.
  The app's own reader, asked since on the Mac: 2.2 > 2.1 %.
- **Found on the way: the light is evened or not by one limit on noise.** At most 15 % of the cells may be no paper (`Shading.swift`). 154222 went from 16.3 to 13.6 % and is now evened, with a yellow band by the gutter; 154432 went from 11.6 to 15.7 %, and has lost
  its band and its evening. 201151 is now evened and much the better for it; 120328 no longer is. Not touched here.
- **Each document left out** (94): 1.5 mm chosen among 1, 1.5, 2 and 3 on the others: 115 right, for 117 (each other value alone 116). The 3 mm of the judge's allowance against none: 116.
- **Pieces.** Without the 1.5 mm (3 kept): 116, and content cut over 2 % on 48 for 40. The new edge not used to hold the net: 115, and 170924 is no longer cut as a spread. The overhang score alone on 0.49 takes 170924's cut too.
- **Pictures.** 141 cases differ.
- **Checked.** 576 kit tests pass on Linux, five of them new and one rewritten. Time, ten scans, the two builds in turn, three rounds: 9.19 > 9.53 s, most of it on 114130 and 232919.
- **Not run:** held-out, the Mac's reader, the phone.

### Second form, the same day: three faults of the first

Fresh marks by eye left the seven lost warnings standing as real misses, and showed two faults in the pictures.

- **154222 kept a strip of blue jacket.** The outline now lies further out, on the jacket, and the best line for the page's outer edge was a line of gloss inside it (score 7.5, 48 of 3561 pixels in); the page's own edge
  scored 4.9, further behind than `asGoodAsBest` allows. Each line now also says whether what lies just inside it is the page's own paper (`offPaper`); one that has something else inside gives way to a good
  one further in that has paper. The outline's own side is found from where the paint ends, band by band. Three page edges move, each to the page's own edge by eye: 154222 page 1, 120419 page 1, 114405 page 2.
- **233408 had one table row 1.2 times too tall.** The fold fit has a crease of 3 degrees there, and the net was 8 times as free to bend along any crease, so the bending of a whole ridge gathered in one row.
  A crease is now as free as its own fold needs (`creaseFoldSigmas`). Against the printed sheet the row is 0.80 of true height, its neighbours 0.78 and 0.93 (first form 1.17; 0.49: 0.75).
  *The price:* on that sheet the first form, apart from the row, lay nearer the print (0.80 mm rms; now 1.29, 0.49 1.21), since the net now settles as it did at 0.49. *Tried:* a third of a sigma and a whole one. With a
  whole one 170924 is no longer cut as a spread; the outlines are the same. Without the quiet limit on side relief as well, 233408 is best of all (0.48 mm) but two outlines and a spread's cut are lost: **dropped**.
- **The seven warnings.** Three terms measure what is wrong on four: `dark-sides` (123917, the wrong thing), `uneven-tone` (162210, bands of tone; 154432, a page in shade), `stepped-edge` (100333, spikes along
  the head). 171328, 123938 and 233545 are not caught: what is wrong there measures no worse than on pages that are good (STAGES, section 7, with the numbers). 100304 is a new miss: its edge is still a little ragged, but less of it is blank.
- **Dev, 149 scans**, kit `d24dee835b3e`:

  | | 0.49 | first form | 0.50 |
  |---|---|---|---|
  | outline right | 113 | 117 | 117 (none lost) |
  | gutters in tolerance, of 62; spreads cut | 56; 67 | 56; 67 | 57; 67 |
  | good marked good, false alarms, caught, missed | 84, 21, 35, 9 | 85, 20, 28, 16 | 85, 20, 31, 13 |
  | misread, %; halves read too (Tesseract) | 10.72; 8.78 | 11.81; 9.89 | 11.4; 9.8 |

  **The verdict still catches four fewer than 0.49** (31 for 35). 0.49 caught most of them by a ragged edge that was its own fault.
- **Each document left out**, the three new limits chosen again: 31 caught, 21 false alarms.
- **Pictures.** 141 cases differ from 0.49, 51 from the first form. (Its list of pictures is replaced by the third form's.)
- **Checked.** 589 kit tests pass on Linux, 13 of them new in this form. Time, twelve scans, three builds in turn, two rounds: 6.50 s at 0.49, 6.66 first form, 6.84 now (before the steps were added, which add one comparison a pixel along the border).
- **Not run:** held-out, the Mac's reader on this form, the phone.

### Third form, the same day: rows level with the sides on a sheet of a known paper

- **Why.** By eye on the Mac two folded letters were worse than at 0.49: on 083127 the right-hand column sat half a row low, on 084054 one row at a fold was 1.4 times too tall.
- **The cause.** Both were in the first form already. Not the crease's freedom (084054's net is the same with and without it), not the page's outer edge (books only): the traced edge, where it holds the net. With the 0.49
  reading of the edge used for that alone both go; with it used only for moving a side both stay. At 0.49 the reading overstated how far the sides bow by a fold, and that happened to lift the paper about as far as it stood.
  With the edge in its true place the net's two halves settle at unlike heights, and the rows lean against the sides: they were held to one direction, the sides to another, and nothing tied the two.
- **What.** Where the sheet is of a known paper, print and sides share one direction, print's if print says more of it (`straighten`). No number is added, so none is left out in turn.
- **By a new measure**, `tools/evenness.py` (tallest row over the page's middle one; how far the right hangs below the left, rms):

  | | 0.49 | first form | second form | now |
  |---|---|---|---|---|
  | 083127 | 1.30; 0.95 mm | 1.36; 2.52 | 1.32; 2.37 | 1.34; 1.21 |
  | 084054 | 1.15; 1.05 | 1.43; 1.30 | 1.43; 1.30 | 1.17; 0.79 |
  | 233408 | 1.21; 2.88 | 1.51; 1.95 | 1.18; 2.49 | 1.13; 1.13 |
  | the middle of all sheets (48; 73) | 1.17; 2.19 | 1.23; - | 1.23; 2.35 | 1.21; 2.12 |

  By eye the columns and rows of all three are level. 083127 is still a little less level than at 0.49 by the measure.
- **Tried and dropped.** One spread for a whole side in place of an edge at each station (outline 113); the quiet limit on side relief by a curve, not a flat millimetre (best on 233408, 0.6 mm rms, but 114130's outline lost);
  walking on past shade to where the table begins (123938's outline lost); one direction from print and sides pooled (083127 at 0.48 mm, but 084054's tall row stays, 1.31).
- **Dev, 149 scans**, kit `705f83a05f26`: outline right 117, none lost; gutters 57 of 62; spreads cut 67; content cut over 2 % on 40 (41 at 0.49); verdict 85, 20, 31, 13, as in the second form; misread (Tesseract) 11.3 %, halves read too 9.6.
- **Still worse than 0.49, and open.** *143532 and 144909* (speckle sheets, against the printed sheet): 1.41 > 2.82 and 2.97 > 4.17 mm rms, both since the first form. A picture is brought to the size of Letter or not by a limit on its shape (`shapeReach` and those
  after it), and the true edge tips sheets over it both ways: 142401 (1.98 > 0.97) and 232738 gained by it. Not touched: a limit moved for two sheets would be fitted to them. *083208* (misread 23 > 36 %): the net differs by a fraction
  of a millimetre, but the evening of the light puts its step 11 mm to one side in place of 6 mm to the other, and leaves a third of the sheet brown. *Reading* on 154432 and 114130 as in the first form.
- **Noise, not pictures:** the numbers read on 171421, 094826 and 084030. The pictures lie within 0.1 mm of those of 0.49, and nine readings at nine scales give 87, 86; 25, 28; 47, 55 % (0.49, second form).
- **What the measure is worth.** It flags false things too: 144808 (a crumple's shade taken for a row; the pictures are alike) and 154622. It says where to look.
- **Pictures.** 23 cases differ from the second form, 141 from 0.49. New list: `tools/baselines/dev-kit-705f83a05f26.sha1`.
- **Checked.** 591 kit tests pass on Linux, two of them new in this form. Time, ten scans, three builds in turn, three rounds: 3.38 s at 0.49, 3.65 second form, 3.48 now.
- **Not run:** held-out, the Mac's reader on this form, the phone.

## 2026-12-27: three faults of the true edge: a tall row, a brown receipt, Letter lost (0.51)

- **Letter lost** (083143, 084110, 121717, 143532, 143806, 144909). *Cause:* the pages are not of another shape. The net leans when the paper is named, so opposite
  sides measure unequal, and a sheet whose sides differed by over 3 % was not named. Not named, it went on leaning. *Now:* named by shape and by reading its own size (`paperNamedBySides`, STAGES).
  Letter again: 084110, 121717, 143532, 143806. Against the print, mm rms: 143532 2.82 > 1.36, 143806 1.37 > 1.09, 143444 1.08 > 0.87, 144834 0.99 > 0.86, 233220 1.56 > 1.30; worse: 233435
  1.34 > 1.65, 144857 1.59 > 1.70. **Not fixed:** 083143 and 144909, where one side is not seen and the outline is 8 to 10 mm out. 130903, a book that had been stretched 5 % to Tabloid, no longer is.
- **The tall row** (084054; 083115 too). *Cause:* the crease stood where depth put it, not where the light shows the fold. Moving either of 084054's creases towards the light's step cures the row, and moving it away does not. *Now:* the
  net bends where the light steps (STAGES). By eye the row is its right height. `tools/evenness.py`: 083115 1.38 > 1.18, its right side hanging 2.71 > 0.58 mm.
  *The footing is narrow:* with the creases a millimetre elsewhere the row can still come out tall.
- **The brown receipt** (083208). *Cause:* the two panels are lit in two colours, so the tint steps by 13 % at the true fold, and a limit of 6 % threw that step out. What was left was 3 to 4 % and somewhere else. *Now:* no tint limit at a fold
  the model has. The wash is gone; misread 36 > 23 %.
- **The light on or off by a hair** (154222, 120328). *Cause:* two faults. The share of panels that are not white paper was 15.3 and 15.7 %, at a limit of 15; and such a panel was given its neighbour's light by a fit carried on far past its paper,
  which made the yellow and pink. *Now:* the light is carried on as it is at the last paper, and the limit is a half, in a gap from 46 to 93 %. 154222's bands are gone; on 120328 a faint yellow strip is left, as at 0.49.
- **Dev, 149 scans**, kit `a4bbf502e0a0`, against a fresh run of 0.50, whose pictures are its baseline's bytes:

  | | 0.50 | 0.51 |
  |---|---|---|
  | outline right | 117 | 117 (none lost) |
  | gutters in tolerance, of 62; spreads cut | 57; 67 | 57; 66 (170924) |
  | good marked good, false alarms, caught, missed | 85, 20, 31, 13 | 85, 20, 30, 14 |
  | content cut over 2 % | 40 | 39 |
  | misread, %; halves read too; numbers read (Tesseract) | 11.3; 9.6; 66.2 | 9.4; 8.2; 67.8 |
  | tallest row; right side hanging, mm (middle of the sheets) | 1.21; 2.12 | 1.21; 1.81 |

  **One warning fewer:** 154432. Its uneven tone was what was caught, and the light is now evened (misread 39 > 15 %). Its smear and kept cover are still there, unmarked.
- **Worse:** 170924 is no longer cut (the best line scores 8.94, under 10.75; at 0.50 it was cut 3.6 mm off, outside its tolerance). 170948's cut goes from 5.1 to 15.8 mm off, to the far side of the gutter's shade. 143806's rows arch over its lower fold.
- **Each document left out** (27 with a Letter page): no page of the one left out is refused, and the two curled pages are never called A4. The crease's error is 2.4 to 2.9 mm.
- **Tried and dropped.** *Half the difference of the sides added to the limits on shape and size:* names the curled 083612 A4 and doubles its print. *Three sides enough to name the paper:* nothing gained, 232738 lost. *Creases moved on books too:* 115 outlines, 56 gutters. *Telling a
  gutter by how the paper curls beside it:* many gutters show no curl but the creases themselves. *A node as free as its share of the fold:* now and then a row 1.5 to 1.7 times too tall.
- **Pictures.** 57 cases differ from 0.50. New list: `tools/baselines/dev-kit-a4bbf502e0a0.sha1`.
- **Checked.** 597 kit tests pass on Linux, six of them new. Time, ten scans, the two builds in turn, three rounds: 6.43 s at 0.50, 6.46 now.
- **Not run:** held-out, the Mac's reader, the phone.

## 2026-12-28: a page lost without a word (0.52)

- **Six new dev scans** (four books, two small) **and six held out** (five books, one small): dev 155, held-out 112.
- **191026** came out as the right page of its spread alone, marked good. *Cause:* the phone was aimed too far right and the left page's outer side lies on the photo's rim. The rules were sure of the right page. One proposer
  had the whole spread, and the judge put it second by 0.012, because it counted a side the photo does not show as a side with no edge. 191008, the same spread a moment before and well inside the photo, is right on both.
- **The outline.** A stretch of a side with no edge, and the photo's end just outside it, says nothing for or against (`sideUnseen`; STAGES section 6). No weight or limit added. 191026: overlap 49.9 > 95.3 %, content cut 47.9 > 0.1 %, cut in two at its gutter.
- **The mark.** `page-beyond`: the outline laid over again beyond a side is 22 % or more the page's own paper (STAGES section 7). With the change to the outline taken out, 191026 is marked to check by it.
- **The first form was worse on four books, and is withdrawn.** The net asks the judge's terms before it moves a side, and moved one of 120328 59 mm out to the photo's rim (94.7 > 85.3 %); a single pixel tipped 162312 (96.3 > 93.9 %, its gutter lost). Moving a side now takes an edge that is
  seen, and a stretch is 5 mm or more. The mark's limit was first set on the search's candidates (0.12) and would have fired on two good sheets, 084110 and 155315.
- **Dev**, kit `f2c9554bc80e`, against a fresh run of 0.51, whose pictures on the 149 are its baseline's bytes:

  | | 0.51, 149 | 0.52, 149 | 0.51, 155 | 0.52, 155 |
  |---|---|---|---|---|
  | outline right | 117 | 117 (none lost) | 120 | 121 |
  | gutters in tolerance; spreads cut at a marked gutter | 57 of 62; 60 | 57; 60 | 60 of 66; 63 | 61; 64 |
  | good marked good, false alarms, caught, missed | 85, 20, 30, 14 | the same | 86, 23, 31, 15 | 86, 23, 32, 14 |
  | content cut over 2 % | 39 | 39 | 41 | 40 |

- **Pictures.** Three scans differ from 0.51: 191026, 130903 and 182010. The last two move by under 0.1 % of overlap and look the same by eye; 130903's page edge measures more ragged (0.85 > 1.27 mm). Every sheet is the same bytes, so its evenness is too. New list: `tools/baselines/dev-kit-f2c9554bc80e.sha1`.
- **Causes found, not mended:** 143806, 170924, 170948, 190800 (PLAN, "Left open at 0.52"). The moved crease of 0.51 has no part in the first three: their pictures are the same bytes without it.
- **Tried and dropped.** *What lies beyond a gutter side as a term of the judge* (weight -0.15): no more outlines right.
- **Checked.** 599 kit tests pass on Linux, two of them new. Time, five scans, the two builds in turn, three rounds: 5.38 s and 5.39.
- **Not run:** held-out, the Mac's reader, the phone.

## 2026-12-28: the gutter's light, and sides that ask too much (0.53)

- **170924 not cut.** *Cause:* the light is evened across a gutter as across a fold (0.51), and the cut is read from the step that goes with it. The mend is to read the light before it is evened; what is a sheet's fold stays as it was.
  Read so and nothing else changed, 62 of 66 gutters are right and 170924 still scores 9.76, under 10.75. *Second cause:* the page stops short of the picture's head there, and the paint counted as a gutter with no line. Read over the paper alone it is cut.
- **The price of the second.** With paint left out, the end of the shade beat the page's edge on 171155 and 171347, and 170924 was cut 11.8 mm off. Of the lines that say there is a gutter the sharper now says where (`lineSharp`; STAGES, "The light of the gutter"):
  170924 4.2 mm off, 171155 right again, 171347 2.65 mm (tolerance 2.4; 0.65 at 0.52). With each scan left out the weight gains nothing (60 of 66 with it and without).
- **143806's rows.** *Cause:* not the hold to Letter's shape itself but what it did to a guard. The net was moved 14.6 mm for sides that bend by the outline's fault, and the second look, which should have found that out, looks at sides the net now follows. Sides that ask for more than depth can miss
  are no longer believed (STAGES, "Sides that ask for more than depth can miss"). Letter stays named. 144909, not named, had the same fault: a band of its print was smeared.
- **Dev, 155**, kit `3bd388a6a0c8` against `f2c9554bc80e`:

  | | 0.52 | 0.53 |
  |---|---|---|
  | outline right | 121 | 121 (none lost) |
  | marked gutters cut; in tolerance, of 66 | 64; 61 | 66; 61 (172012 gained, 171347 lost) |
  | miss of the 63 cut in both, mm: middle, mean | 0.55, 1.41 | 0.50, 1.32 |
  | good marked good, false alarms, caught, missed | 86, 23, 32, 14 | the same |
  | content cut over 2 % | 40 | 40 |
  | 143806: rows off straight; print off its place, mm | 1.64; 1.09 | 0.54; 1.11 |
  | 144909: print off its place, mm | 4.18 | 2.27 |

- **Worse:** 171347, above. 170924's reading errors go from 0.2 to 9.7 % (Tesseract) now that it is read as two pages; by eye no print is cut. 120419, 33 to 35 %. 143806's right side hangs 2.04 mm (1.81), 144909's 1.82 (0.73), and 144909 shows 1.0 % of table (0.2).
- **130903, cause found, not mended** (PLAN, "Left open at 0.53"). **190800** was not looked at.
- **Pictures.** Two whole pictures differ, 143806 and 144909. The pages of 72 spreads do, most because the cut moves by a fraction of a millimetre. New list: `tools/baselines/dev-kit-3bd388a6a0c8.sha1`.
- **Checked.** 603 kit tests pass on Linux, four of them new. Time, five scans, the two builds in turn, three rounds: 9.44 s and 9.63.
- **Not run:** held-out, the Mac's reader, the phone.

## 2026-12-28: what a scan costs the battery, and a photo without a lens (0.54)

- **Battery.** Each capture now has a `power` block (CAPTURE_FORMAT.md): the phone at the photo, and the scan screen's session so far. `flatten.json` has the whole job's wall and CPU
  seconds (`job`). The phone is read when the screen opens, on its own notices of heat and charger, and at a photo; never for a video frame. The sums are `PowerLog.swift`, tested on Linux.
  `tools/power_report.py` prints a line for each session. Nothing is measured yet.
- **The fault.** A scan on 0.52 logged "high-resolution still failed: its calibration is not all numbers (unusable photo 1)". That is the guard of 0.19 at work: one or more of the nine numbers of
  `ARCamera.intrinsics` on the frame from `captureHighResolutionFrame` was NaN or infinite. ARKit gave it so; the app only turns the rows. The log did not say which numbers, nor whether the pose was bad too (the lens is asked first).
- **Why ARKit does it is not known.** Apple's page says ARKit fills in the frame and that a failure gives an error; it says nothing of this. A guess, not tested: the frame is made outside the video's
  stream, and the lens matrix, which follows focus, was not ready for it.
- **What it cost.** There is no fall back to a video frame: the app threw the photo away, waited its usual gap and asked again, so the page came from a later photo, sharp or not. The lost photo also used up one of the five a scan may ask for.
- **Mended from the video** (`StillCamera.swift`). A photo with a sound pose is kept, with the lens of the video frame nearest in time scaled to its size. *It rests on* the photo being the video frame, larger, which
  was measured on 173 captures of one phone (2026-12-15: focal length by the ratio of the widths to five digits, features at 1.0000 to the corners). *It asks* a frame within 50 ms, the same shape of picture within
  0.5 %, and any focal length the photo does give to agree within 2 %. Otherwise the photo is refused as before.
- **A bad pose is not mended.** That a video frame's pose would do for the photo has not been measured, and a wrong one bends the page without a word. The photo is dropped and asked for again, whatever its lens. The log keeps the pose
  the video would have lent and how far it is from the last sound photo's.
- **Asked again at once.** The first photo refused is asked for again on the next frame the rules allow, does not count among the five, and is asked for once more where the scan would end with no photo.
- **The log** (`stillFaults`): which numbers, NaN or infinite, both matrices, and what became of the photo.
- **Checked.** 613 kit tests pass on Linux, ten of them new; three tests of the tool. CI builds the app and runs its screens; the simulator's photos are always sound, so the mending has not run in the app.
- **Not run:** the phone, for any of this. The flattening's code is not changed, so no dev run.

## 2026-12-28: a printed rule bends by the spine: a yardstick, the cause, and no mend yet

- **The finding.** On a softcover technical book the straight rule over the foot of a page comes out bent near the spine on some scans.
- **A yardstick.** `tools/straight_rule.py`, and a section in the eval (EVAL_LOOP, "Printed rules on a book's page"). At 0.54: a rule on 114 of 146 dev book pages, median bow 0.54 mm, over 1 mm on 26. The worst bends are not at the foot
  but at the head by the spine, 18 to 36 mm down: 185528 page 2 3.81 mm, 160645 page 1 3.38, 160458 page 1 3.32.
- **Cause, first half: depth reads a valley too shallow.** Held against nets that print holds, on some 70 dev book scans, paper 0.5 to 3 mm under its surroundings (15 mm about) is read 2.3 to 2.8 mm too high; flat paper is right to 0.35 mm.
  The readings there are many, smooth and wrong together, so weighing them one by one does not help.
- **Second half: print stops short of the spine.** `traceLines` drops a line's first and last strips, half filled with print, and the second look's median of three drops one more at each end. So the net has no print over a line's last 8 to 20 mm,
  and the wrong depth alone holds it where the paper dives. Where a print guide runs, a rule comes out straight to about 0.03 mm.
- **It is the cause by test.** With the end strips kept and nothing else changed, 160645 page 1 goes from 3.38 to 0.56 mm. 160458 page 1 hardly moves (3.32 to 2.98): no guide reaches it.
- **Dropped: keeping the end strips.** Both forms lose pages (dev, 156, open books only):

  | | 0.54 | both ends kept | the end at the spine only |
  |---|---|---|---|
  | bow, median, mm; pages over 1 mm | 0.54; 26 | 0.38; 11 | 0.43; 13 |
  | rules better, worse, by over 0.1 mm | | 97, 8 | 65, 10 |
  | outline right | 122 | 120 (114130, 121134, 182509 lost, 171328 gained) | 121 (182509, 191253 lost, 161909 gained) |
  | content cut newly over 2 % | | 114130, 121134 | 191253 (0.9 to 4.9 %) |
  | gutters in tolerance, of 67 | 62 | 60 (171155, 182431 lost) | 60 (120419, 182431 lost) |

  *Why:* the net moves by a millimetre or two, and what is read from it after is not steady under that. The search for the sides jumps to another edge (114130's side moves 36 mm, 191253's stops at 0 for 22), and the cut takes another line in the gutter.
  By eye no print is lost on 191253 (the edge of the page block is), 120419 or 182431.
- **Also tried, on the books alone:** trusting depth less near print, or everywhere on a book, and holding print tighter. Each makes more rules worse (14 to 34) than keeping the ends does (9).
- **Next** is in PLAN, "Left open at 0.54". The app and FlattenKit are unchanged: same pictures, no new version. 193250 joins the dev books (156 cases), and its three pictures the list in `tools/baselines`.
- **Not run:** held-out, the Mac's reader, the phone.

## 2026-12-28: why pages are lost when a line's ends are kept, and a second try that falls short

- **Asked.** The entry before this one: keeping the end strips of the lines of print straightens the rules, and loses outlines and gutters. Which near tie turns in each case, and can it be settled?
- **Four ties, found in the logs of each run.**
  - *The end of the net.* A side whose walk outward meets the net's end counts as not seen and stays put. The net ends 24 to 29 mm past the outline, on some books just where the paper does. With the spine's end kept, 81 of 103 stations of 191253's side ran off
    (on main all are seen, 22 mm out). On 182509 it is the other way: main sees none of 101, the trial sees them and moves the side 15 mm, and the tilted head and foot then run on wrongly.
  - *A step of 3 mm counts, one of 2.9 does not* (`stepDownMM` in the judge), and only the side as it stands was weighed at its best within `wanderMM`. On 121134 0.06 mm of height took 0.13 off the score of the place the side would move to. On 114130 the same jump holds or frees a wrong move of 36 mm.
  - *`sharpWeight`.* On 171155 the page's edge and the end of its shade come to 29.76 and 29.83.
  - *A crease that comes out crooked.* On 120419 it is an S where the print that holds the net stops, and a straight cut cannot follow it: 1.9 to 2.9 mm off in every run, 2.4 allowed. On 182431 (spine's end only) the cut moves 0.5 mm, but the net there is seen edge-on and the mark lands 6 mm off.
- **Tried, on all 156:** both ends kept on an open book, both places of a side weighed at their best, `sharpWeight` 15 (the dev spreads keep their lines from 11 to 25 on both nets; at 5 and 30 some do not, so "the same from 5 to 30" no longer holds).

  | | 0.54 | tried |
  |---|---|---|
  | rules: bow, median, mm; pages over 1 mm | 0.54; 26 | 0.39; 11 |
  | rules better, worse, by over 0.1 mm | | 91, 10 |
  | outline right | 122 | 123 (171328 gained, none lost) |
  | gutters in tolerance, of 67 | 62 | 61 (120419 lost, 2.05 to 2.9 mm) |
  | verdict: caught, false alarms | 32, 23 | 33, 22 |

- **Not taken.** A gutter is lost; two rules are worse by over 0.3 mm (190800 page 1 0.61 to 0.99, 121952 page 2 0.37 to 0.72); and by eye the evening of the light turns too. 154432 gets a yellow band by the spine (3 panels for 4),
  and 114130 is left as the photo has it ("too little bare white paper"). The panels or their creases changed on 12 books in all.
- **Also tried and dropped:** letting the walk go on past the net's end. It mends 191253 and 182509 and loses 182431, whose net is bent at a corner: the edge, straight in the photo, is read 10 mm out at the corner and 26 mm along the rest.
  Moving a side by its worse end only (114130 and 182431 lost). A wider net from an edge traced on the quick model (it reads 4 mm for 15).
- **App and FlattenKit are unchanged:** same pictures, no new version.
- **Not run:** held-out, the Mac's reader, the phone.

## 2026-12-28: the ends of a line of print are kept, the light is steadier, and the cut follows the crease (0.55)

- **Asked.** Mend what held back the try of the entry before this one: the evening of the light that turned on 154432 and 114130, the lost gutter of 120419, and two rules bent more.
- **Causes, the light.** The net moves by a millimetre or two, and the evening had steps that turn on that; most turn on main's net too when its creases are shifted by 1.5 mm.
  - *114130 left as the photo has it.* Whole panels were counted as white paper or not. A panel of gutter shade, 15 % of the page, lies by the limit of tint, and took the page from 46 to 51 % "not paper", with the limit at 50.
  - *154432's yellow band.* The fitted surface was carried on past the paper it was fitted to, each channel its own way; and the largest gain held back the blue alone.
  - *The creases took their jumps one after another*, the largest in reach, so a book's outer fold could take the gutter's.
  - *A fourth, met on the way: 114248.* The light is followed from cell to cell up to 7 % of change in any channel. Warm light turning white by the gutter goes over that by its blue, and the strip beyond was blown out. On main it goes just under.
- **Changed, the light** (STAGES, "The tone step"): the page is asked by its cells (30 % bare white paper); a panel's light stays within what its paper shows; the gains are held together; a panel without paper takes the light of the neighbour it is more like; the creases take their jumps together;
  a rise is asked of the brightness alone.
- **The gutter.** 120419's crease is an S in the flattened picture. The cut now follows the crease, by the share of its bend that is not wander (`wanderSigmaMM`, 1 mm). Where the bend is 1.5 mm or more the marks lie 0.31 mm from it, and 2.30 from the straight line.
- **The two rules.** *190800 page 1:* the rule is the top of a printed box, and the end strip holds the box's upright too, whose ink pulled the end down by 1 mm. An end is now read where its ink is densest (0.87 mm; 0.99 before this, 0.61 at 0.54).
  *121952 page 2:* the rule is straight; the measure runs on into the binding's wire.
- **Dev, 156**, kit `9e8dde77d96f` against `a45f9241ba64`:

  | | 0.54 | 0.55 |
  |---|---|---|
  | rules: bow, median, worst, mm; pages over 1 mm | 0.54, 3.81; 26 | 0.38, 2.88; 10 |
  | outline right | 122 | 123 (171328 gained, none lost) |
  | marked gutters in tolerance, of 67 | 62 | 62 (none lost) |
  | verdict: caught, false alarms | 33, 23 | 33, 22 (190823, good by eye, no longer to check) |
  | pages' outer edges, ragged, median, mm | 1.02 | 0.94 |

- **Reader (Tesseract).** 120419's errors fall from 19 to 10 %. The eval's five readings show nine pages worse by 0.8 points or more; read 17 to 41 times none is worse by more than 0.7. 114130 stays at 2 to 3 %.
- **Worse.** 171822 page 2: 0.75 to 1.22 mm on the stretch seen in both; the whole rule was 1.19 at 0.54. 182010's wrong cut is 9.1 mm off (7.8). More of the neighbouring cover shows at the left of 154432.
- **Tried and dropped.** An end placed at the middle of its ink (182431's gutter and 182509's outline lost). Weighing a jump by its distance (201151's crease moved, and a dark band came). Any rise taken as paper: with a crease a few millimetres off, the next panel's light was swallowed.
- **Pictures.** 291 of 302 files differ, most by a fraction of a millimetre. The light's panels or creases differ on 55 scans, all looked at. New list: `tools/baselines/dev-kit-9e8dde77d96f.sha1`.
- **Checked.** 623 kit tests pass on Linux. Time, five scans, the two builds in turn, three rounds: 8.12 s and 8.07.
- **Not run:** held-out, the Mac's reader, the phone.

## 2026-12-29: where the gutter is, when a page curls over it (0.56)

- **Asked.** Five of the 67 marked gutters were wrong at 0.55. Find why each is, and mend what can be mended on evidence.
- **Causes.** Where a page curls over the gutter there are two lines: its edge, narrow and often faint, and the end of the shade it throws, wide and strong.
  - *171347 (2.65 mm; tolerance 2.4) and 170948 (12.85).* The page's edge was among the lines, and the wrong one was taken. `lineSharp`, which was to tell them apart, was read in pixels, which are 0.12 to 0.25 mm from scan to scan, and was full at a step so soft that nearly every line had it.
  - *182010 (9.05) and 171822 (15.45).* The page's edge was never proposed. It is a step of 5 to 9 levels, lighter than what lies beyond on one stretch and darker on another. 171822 was cut along the printed rule of a box.
    On 182010 no letters were clipped, as had been thought: the last letters of the lines are narrowed by the curl. What was wrong is that a blank strip of the right page went with the left.
  - *170924 (3.1).* The cut follows the page's edge from head to tail. It is the mark that does not: converted from an old percent, its top lies in the shade and its bottom inside the right page. 170948's mark is of the same kind. Neither was moved.
- **Changed** (STAGES, "Where the gutter is"). Whether there is a gutter is decided as before. Where it is, is weighed by three terms that count alike: the step is as narrow as an edge of paper (in mm), the shade is beside it, and no print is sliced or shaved.
  And from each line that says there is a gutter, one more is looked for on the far side of its shade, by its colour, on bare paper. `lineSharp` and its weight are gone.
- **Dev, 156**, kit `db36d0ad4607` against `9e8dde77d96f`:

  | | 0.55 | 0.56 |
  |---|---|---|
  | marked gutters in tolerance, of 67 | 62 | 65 (171347, 171822, 182010 gained, none lost) |
  | the worst of them, mm off | 15.45 | 3.1 |
  | outline right | 123 | 123 (the same) |
  | verdict: caught, false alarms | 33, 22 | 33, 22 (the same) |
  | printed rules over 1 mm | 10 | 10 (the same) |

  mm off: 171822 15.45 > 0.5, 170948 12.85 > 2.95 (still counted wrong), 182010 9.05 > 1.65, 171347 2.65 > 0.3, 171328 2.25 > 0.75, 122100 3.05 > 1.7. Worse, within tolerance: 160645 0.45 > 2.1.
- **A cut the score did not see.** The first full run also had 65 of 67. But on 131326, which has no mark, the cut had gone 13 mm over, to the first letters of the right page's lines, and shaved them: no line of print ran far past it on both sides, so nothing counted as sliced.
  Hence `printCut` counts a page's lines that end right at a cut too, three of them or more, for on 161909 one stray mark lies by the true edge. 131326 is cut where it was at 0.55.
- **Pictures.** No whole picture changed. The two pages of 20 spreads did; on 8 the cut moved by more than 1 mm, all looked at: 122100, 130810, 160645, 170948, 171328, 171347, 171822, 182010. New list: `tools/baselines/dev-kit-db36d0ad4607.sha1`.
- **Reader (Tesseract).** No page with a reference is worse by over 0.4 points. The words read on the pages of those 8 are as many as before.
- **What it rests on.** Few books. The faint line wins on two scans, and the term for shaved print turns one. The nearest calls are 121952, 182010 and 162334.
- **Checked.** After the full run (kit `ef284bc378d8`) one comment in the kit was put right, hence the other key; the pictures of five scans are the same bytes. 627 kit tests pass on Linux. Time, four scans, the two builds in turn, three rounds: 7.31 s and 7.44, less apart than the rounds are.
- **Not run:** held-out, the Mac's reader, the phone.

## 2026-12-29: the train waits for the app's tests; taps on a page always take (0.57)

- **Asked.** Proof with each build that the app still works, and no build when a check fails; the working loop kept fast.
- **Two unsteady UI tests.** Each failed at the first try now and then, and a second try hid it.
  - *"The Shape tab shows no shape": the app's fault.* A page open over the camera was redrawn with each camera reading, about 15 a second. When a redraw fell between a tap on the row of pictures and the control's answer, the old choice was put back. A log of touches showed it: the finger landed on Shape, and the control answered "flattened" 0.2 s later. 15 of 32 taps were lost, and 7 of 24 runs failed. On a phone the camera runs on in the same way. Readings are now held while a sheet covers the camera, and shown when it closes.
  - *The sideways scan: the pretend camera's fault.* A scan needs 30 frames with depth in 4 s. A starved Mac gave fewer by the wall clock. The camera now has its own clock, which moves with its frames. Also mended: the outline log dropped an outline that stood still, and the test asked for a turn before the last was done.
- **Repeated on CI, no second try:** the page opened after a scan and its Shape tab, with eight more taps on the row, 20 of 20; the sideways scan 20 of 20; a scan on a slow machine 20 of 20. The first is the opening part of `testTwoPagesScanThemselves`; the whole test was run twice, and passed.
  With the two main mends undone, the Shape part and the slow-machine scan each failed 3 times of 3.
- **The train.** The kit's tests and the app's UI tests run on the one commit to be sent, and nothing is sent unless both pass. The run writes a report, which goes on the build's tag as a GitHub Release ([VERIFICATION.md](VERIFICATION.md), section 5).
- **Pull requests no longer run the UI tests**; CI checks that they compile.
- **Not seen yet:** a real build sent by the new rules, its Release, and the marks on a commit.

## 2026-12-29: the app's own code has unit tests; a failed delete is said (0.58)

- **Asked.** Proof on every change that documents and pages still work (VERIFICATION, step 5; issues 99 and 101).
- **Built.** `App/FlatScanCaptureTests`, 29 tests in the simulator on every pull request (job `app-unit-tests`), inside an empty app and on a library in a temporary folder. The app now asks one place, `AppFolders`, where its folders are.
- **Seen to fail.** Four things were undone in the app in one trial commit, and five tests failed: the page screen's look keyed on each load again (PR 52; the page was seen 13 times in its Original picture), a document taken off the list without asking whether it went, a late reading of a replaced scan allowed to name the document, and pages inserted one after another landing in reverse.
- **A fault found.** A document that could not be removed from disk left the list as if deleted, and was back at the next launch. It now stays in the list, and a message says so.

## 2026-12-29: exported files are opened and checked

- **Asked.** Proof on every change that what is saved or shared is right (VERIFICATION, step 6).
- **Built.** `ExportTests`, 17 tests: each kind of file made from a made-up document and read back. For a PDF: pages, order, sizes, way up, look, and the unseen words, in reading order and in place. For JPEGs and PNGs: number, format, pixels, turn, grey channel, resolution. For text and Markdown: the whole content. Also a book's two pages, a turned page, Plain and Photo, names, and what is said of pages left out.
- **Three faults found and mended.** *Sharing several documents* told only of those with nothing to share: a page missing from one of the others went unsaid. *A damaged page picture* was copied out as a JPEG that does not open, though the PDF and PNG named the page as missing. Now every kind names it. *The resolution tag of a JPEG* is the next line.
- **The resolution tag (backlog F28, closed).** A JPEG says it in two places. ImageIO wrote it rightly in the Exif block, but in the JFIF header left out the unit, so a program that reads only that header saw no resolution. The exported copy now says "to the inch" there too; the stored scan is as it was. PNGs, and the page sizes of a PDF, were right.
- **Seen to fail.** Two trial commits broke the exports in 17 places, the first two mends and the fixes of 0.9 among them, and each of the 17 tests failed in one or the other. The JPEG test failed before its mend.
- **Not opened:** the zip of a capture, and the test sheets' PDF.

## 2026-12-29: scores on real scans go with each build

- **Asked.** Proof with each release on real scans too, with nothing private in the public repository (VERIFICATION, step 3).
- **Built.** `tools/record_eval.py` keeps a dev run as counts, measures and case numbers in `tools/verified`, and refuses anything else. The release's report shows the record of its kit beside the last build's, or NOT RUN. A record that comes after the build is written into its release by the workflow Late record. The app's unit tests and UI tests have a line each.
- **First record.** Linux, kit `db36d0ad4607` (0.56 to 0.58), 158 dev scans: outline right on 123; gutter within tolerance on 67 of 69, worst 3.2 mm; the app marked 33 of the 49 pages the eye doubts and 22 of the 109 it calls good; printed rules on 118 of 150 pages, median bend 0.39 mm, over 1 mm on 11, worst 2.88; no crash.
- **Tried on CI.** A trial run of the train from the branch (sends nothing) passed; its report counted 29 unit tests and 8 UI tests apart.
- **Not seen yet:** a real release with a record, one updated late, and a record from the Mac.

## 2026-12-29: saving and sharing wait for unfinished pages (0.59)

- **Asked.** The owner decided on 14 December that an export can wait. The PRD said Done, but pages still being made were left out, with a line saying so.
- **Built.** Saving or sharing with pages unfinished says "Finishing 2 pages…", with Cancel beside it, and goes on by itself when they are done (`ExportRun.swift`). It is the same for several documents shared at once. What is saved is the document as it stands then: its order, its pages, and the name its first page gives it.
- **A page that cannot be made** does not hold up the rest. It is left out, and the line says which.
- **A page being made again** (Adjust edges, Process again) is waited for too; before, its old picture was saved. On the page's own screen, PDF is off meanwhile.
- **Files ready while a page is open** over the document are offered when it closes. Leaving the document ends the wait.
- **Seen to fail.** A trial commit took the wait out and let a cancelled export go on: all 9 new tests (`ExportRunTests`) failed.
- **Not seen yet:** the line and its Cancel button on a phone. The tests cover the wait, not the screens.

## 2026-12-29: uploads and storage are tested, with a pretend server; five upload and storage faults mended (0.60)

- **Asked.** Proof on every change that a scan is sent once, kept until it has arrived, and said to have failed when it has (VERIFICATION, step 8; issue 102).
- **Built.** `UploadTests` and `StorageTests`, 28 tests. A pretend server takes the uploads and answers as told: yes, a refusal, a dropped line, or nothing yet. Signatures are held against Amazon's published examples. The zip is opened and compared with the scan's files, and holds no key and no bucket name. The tests can reach neither the network nor a real key.
- **Five faults found and mended.** All restore what was meant, so the version stays.
  - *An old scan made again could lose its frames on S3 too.* With two of them waiting, the first one's arrival freed the frames of the second, which was then sent without them over the whole copy S3 had. Raw data now stays until S3 has the scan as it is.
  - *A deleted scan was still waited for:* its zip failed, and the uploads behind it stopped.
  - *"Retry" was offered with sharing switched off,* when nothing would be tried.
  - *"Sharing 2 of 2" went wrong* when a page was scanned while a queue was sent: that page was counted in.
  - *"Delete after upload" kept the scan just sent,* not the newest, as it says.
- **"Finishing 1 page…" seen on the screen (0.59).** A UI test saves a document whose last page is unfinished: the line, its Cancel, and the save sheet, which waits until an open page is closed.
- **Seen to fail.** Two trial commits broke uploads, storage and the held-back save sheet in fourteen places, the app's part of 0.27 and the five mends among them: 21 of the 28 tests failed, and the UI test. The other seven, the zip's among them, were not touched by what was broken.
- **Not tried:** a real bucket, and iOS itself pausing the app during a send.

## 2026-12-29: a page whose making was cut short is made again (0.61)

- **Asked.** Proof that the app, stopped at any point, loses no page, doubles none and shows none as done that is not (VERIFICATION, step 9; issue 100).
- **A fault found and mended.** The page's picture is written first, its numbers, text and a book's two pages after it. Stopped in between, the page was taken for done at the next launch: with no text or turn, or, when a book was made again, with its two pages gone. The scan's folder now holds a mark (`.being-made`) from the first file written to the last. At launch such a page is made once more; so is one whose picture does not open or whose numbers are missing. Freeing space leaves its frames alone.
- **Built.** `RecoveryTests`, 12 tests: stopped after the scan, while writing, and before the document knew; a book made again; a scan that is gone; a failed page processed or scanned again; 14 kinds of missing or damaged files, each a said failure and no page; a scan that cannot be written. One UI test: every photo comes with a focal length that is no number, and the page is kept.
- **Nothing found:** a photo cut short is refused by the kit's decoder, never shown half grey.
- **Seen to fail.** A trial broke recovery in ten places: 10 of the 12 tests failed. With the lens no longer taken from the video, the UI test failed too: the page was not kept.
- **Left (BACKLOG C1):** a scan stopped before it joined its document, and work asked for but not begun.

## 2026-12-29: a torn end is not a side of the page (0.62)

- **Asked.** A curled till receipt came out "like an open book" on 0.56 (20261229-000011). It was fitted as two panels, and the fold was taken for the cause.
- **The fold is false, and is not the cause.** The fold fit (`fitFoldModelOnce`) chose two panels by its score: a crease of 4.9° from depth, 55 mm from the torn end, where the paper rolls up. The smooth curve tied with it (0.32 mm against 0.33; score −884 against −884) and itself kept the kink, so the panels stayed. 000052, the same receipt curled less, came out as one panel (−245 against −273 for its curve). But held to one panel, 000011 slants the same; and 000052 slants too, less. With the squaring off both are level.
- **The cause.** The squaring pulls the four corners of the trimmed page to a true rectangle in one map. The receipt's torn end is 8.7° off its other three sides (7.0° on 000052). Squared by the tear, the print turns toward it, by more the nearer.
- **Changed.** Each side's lean from the direction the four sides name between them is measured. A side that leans more than the unrolling leaves (`sideLeanTheUnrollingLeavesDeg`, 5.5°) is not a side of the rectangle: a line square to the other three stands in its place, out at that side's furthest paper, and the page is squared by that. That side is not straightened, and the blank beside it is not counted as a page cut short. A sheet the size of a common paper keeps its four sides. STAGES, "A torn end is not a side of the rectangle".
- **Why depth cannot tell this curl from a fold.** Through LiDAR a real crease reads as a turn 20 to 40 mm wide (a 25° fold of the thirds sheets: 32 to 40 mm), and so does this roll (5° over about 30 mm). Of the 109 creases in the flat-panel fits of 63 dev scans, a turn rounded over 32 mm or more fits better than a sharp one on 63, among them 28 of the 50 steeper than 15°. No line by residual or by width parts the dev set's real folds from this curl. No change was made to the fold fit. The photo would have to say (BACKLOG F31).
- **Dev, 160 scans, Linux, main (kit `db36d0ad4607`) against this (kit `988b51b5e3f5`).**

  | | main | this |
  |---|---|---|
  | Pictures not the same bytes | | 2 (000011, 000052) |
  | Outline right | 124 | 124, none lost |
  | Gutters in tolerance | 67 of 69 | 67 of 69, none lost |
  | App's mark: caught / false alarm / missed / quiet | 33 / 22 / 17 / 88 | the same |
  | Printed rules bent over 1 mm | 11 of 118 pages | the same |
  | Tesseract, characters misread | 9.6 % | 9.6 %, every page the same |
  | Panel counts | | none changed |
  | Text lines the scorer finds on 000011, and their spread of angle | none found | 10 lines, 0.52° |
  | The same on 000052 | none found | 12 lines, 0.97° |

- **Pictures.** Both receipts looked at beside main's: the print is level from head to foot, the tear is whole, and the blank beside it is the fill. Neither is marked for its tear.
- **The baseline list** of kit `db36d0ad4607` had no rows for the two receipts (they were added to the set after it). They are added from a run of main; its other 308 rows came out the same bytes.
- **Tests.** `TrimTests.testATornEndDoesNotTurnThePrint`: a made-up strip torn at 8.5°, four rules printed square across. Without the change it fails (the rules lean 1.4 to 7.1 mm across the strip). `testAnEndALittleOffSquareIsStillSquared` and `testASheetOfAPapersSizeKeepsItsFourSides` hold the other side. `PageEvidenceTests.testTheBlankBesideATornEndIsNotAPageCutShort`. Kit tests: 631 pass.
- **Left.** The false fold on 000011 (BACKLOG F31); the app still marks that scan good, as before. Sides that lean 3 to 5.5° (F32). The limit rests on two scans of one receipt (U7).
- **Not run.** The Mac, the app's reader, a phone. Neither receipt has a reference text, so no reader scored them here.

## 2026-12-29: the buttons are pressed

- **Asked.** Press, in the simulator, the buttons no test pressed, each checked by what it brings about (VERIFICATION, step 12).
- **Built.** `ButtonsUITests`, 9 tests: the shutter and End scan; Retake and Keep; the flashlight's button, Rescan and Add page; a Manual scan, Process again, its zip shared, and Details under their header; Rotate, a look for a page and for the document, Move down and each way to save or share; Rename and Add page after; Select, share and delete; Free up space; the Test sheets screen. No app code that a phone runs was changed.
- **The system's save and share sheets** are other programs. In the simulator the app says which files it hands them, and the test asks for the sheet to be taken down.
- **Two Macs.** The app's tests run in two halves side by side, put together at the end by `release_report.py app --merged`. What the train reads is as before.
- **Seen to fail.** A trial broke nine buttons: 7 tests failed. The Details test did not: with the notes' clip taken out, today's disclosure group still cuts them off by itself. With the group replaced as well, it failed both tries. `testShutterAndEndScan` was not broken on purpose.
- **First tries that failed** while the tests were made, all by the tests' own doing: a swipe that flew past its row, a scan that became good where none should, a drag begun off screen, and 15 s to press End scan, too little on a slow machine (now 30).
- **Left (BACKLOG C15):** a press on Scan or Manual is lost now and then in the simulator.

## 2026-12-29: a simulated book, and a marked page opens when pressed (0.63)

- **Asked.** An open book, scanned by itself in the simulator, cut in two pages and saved; and the two scripts only the kit played (VERIFICATION, step 13).
- **Built.** The script `open-book`: a drawn book with a dip and a shadow at its gutter. Before the scan, one page is in view alone for about a second. The app must wait, scan the whole once, cut it, and hand over two pictures, each page about 130 x 190 mm; both pages are there after a new launch. A hand over a scanned page starts no scan; the phone swung away and back does. The player's clock waits for the page finder, so that a slow machine sees each moment.
- **A fault found and mended.** In a document, a page "worth a look" did not open when its row was pressed in the middle: only its picture and words took the press. Good pages opened. The whole row takes it now, and "Add page" too.
- **Seen to fail.** With the cut off: one page, not two. With the wait for the spread off: the scan started on the one page. With the watch for a new page always or never firing: the hand and the swing. With the row's mend out: the marked page did not open. Each failed both tries.
- **Not covered.** The drawn book is clean: no curl of the paper, no print through the gutter. Real books are the dev set's.
- The kit's sources changed only in `SimCapture.swift`; no picture changes. The kit's key is new all the same, so real scans read NOT RUN until they are scored again.

## 2026-12-29: the phone lists shortened, and a search for the merge that broke the train

- **Asked.** The last step of VERIFICATION (14), and a way to tell which merge of a batch broke the train's tests.
- **Built.** The workflow Bisect and `tools/bisect_train.py`: by halves through the merges since the last build, with only the tests that failed. The train starts it when its tests fail. It only reports.
- **A merge is named only on two runs made there:** the check failed on it, and passed on the candidate before it. So a failure that comes and goes, or a new Xcode that breaks every commit, blames nobody.
- **Tried on CI,** from the trial branch `claude/verify-step14-trial`: four commits, one with a fault put in a kit test and one with faults in a UI test and a unit test of the app. Each search named the right one in two runs. A run took 9 and 14 minutes for the app; the app's build took 4 and 8 of them.
- **The phone lists** lost what a test covers; the pull request names the test for each line.
- **Not seen yet (BACKLOG C16):** the train starting it, and a start by hand.

## 2026-12-29: Move down's test made steady

- **Asked.** `testRotateLooksMoveAndEverySave` failed both tries on train run 52587962611, and passed on the five runs before and the one after. Find why.
- **The test's doing, three times over.** No app code changed.
  - *A hold on a row behind the header.* One drag carried the list some 95 points further on that Mac than on the others (why is not known). Page 1's middle was then at 74, above the header's foot at 132. XCTest still called it pressable. Held there on purpose, no menu opened, 3 times of 3; at 140 and 171 it did.
  - *Reading words below the screen.* On the second try the drag back went to the very top. There "Greyscale" is just in view and the words under it, which the test reads, are not. It waited 60 s for them. Whether the page had moved could not be seen.
  - *A hold too short.* With the first two mended, 1 run of 6 still failed: the page opened instead of its menu. A log inside the app of touches, stalls and redraws showed it in a trial: the app stood still for 1.07 s of a 1.2 s hold, then saw the finger lift at once, and took a tap. Nothing was redrawn meanwhile, so it is not the fault of 0.57. The machine's load was over 200. The menu took 0.9 to 2.2 s to come. Of 12 holds of 1.2 s, 1 was lost; of 11 of 3 s, none.
- **Mended.** The tests scroll to the very thing they press or read, and only what is below the header counts (`inTheClear`). `hold` holds for 5 s; `testRenameAndAddAfter` uses it too.
- **On a phone** the same would need the app to stand still for most of a hold. Not seen there, and not tried.

## 2026-12-30: Apple's subject mask as a second outline for the judge. No safe gain; not built

- **Asked.** The Mac trial (PR 218) found the subject mask's hull, cut to 4 corners, right alone on 108 of 160 dev scans and on 15 of our 36 misses. Make it a proposer whose outline the judge weighs, and ship it only if the eval gains with no right outline spoiled.
- **Built for the trial, not merged.** The mask's hull came in as an optional input (the capture's `subject_mask.json`), was carried from the photo into the search picture over the lifted surface, and gave two outlines to the pool: the hull cut to 4 corners and the smallest rectangle round it. No rule was added; the judge's terms scored them like any other.
- **Result,** outline right at 95 % overlap, dev, 160 scans, analyser only:

  | | before | mask as proposer |
  |---|---|---|
  | outline right | 124 | 124 |
  | no page found | 3 | 3 |
  | mended | | 100824, 122121 |
  | broken | | 191026 (more background), 162312 (print cut 1.9 to 4.7 %) |
  | outline moved, same verdict | | 18 |

  Also 211149 went from a wrong page to none, and 171243 from none to a wrong page. One right outline made wrong with print lost fails the test by itself. The full eval was not run after this.
- **Why it does not gain.** In the search picture the 4-corner cut is right on 101, the rectangle on 89, either on 120, and one of them on 13 of the 36 misses. But the judge's terms rank a right mask outline under a line outline (less support along the sides, a rim of more than one colour, steps inside), and on most misses the rules are sure, so the judge is not asked.
- **Tried on the pools** (an estimate: outlines before the last refinement):
  - *The judge asked everywhere:* 117, 4 mended, 11 broken.
  - *The judge asked also where our outline and the mask's overlap under 93 %:* about 126, but 100942 broken to 33 % overlap (the mask lies on a dark thing beside the note) and 114248 too. At 85 and 90 %: 125.
  - *New terms for all candidates, with either gate:* overlap with the mask's hull, the share of the hull left out, the share taken in beyond it, the sides running along the hull's rim, the hull going on past a side with no step down in depth, the surface rising inside a side (a page block under a page). With the wider gate none gave more than one above today, and each broke 2 to 10 that are right. With today's gate one weight of one term (the hull going on past a side with no step) mended 190823 and broke none; at half the weight nothing moved, at half as much again 130903 broke. One scan at one weight is no proof. The best mended 9 (144857, 083624, 083754, 083800, 083806, 122326, 190823, 160221, 155828) and broke 9 (142125, 100942, 185528, 114130, 114248, 154432, 162135, 162334, 130810).
  - *All terms weighed together by a fit, each document held out in turn:* at best 13 mended for 8 broken.
- **What the numbers say.** Our outline and the mask's overlap 97 % or more on 69 scans (61 right today); 93 to 97 on 43 (40); 85 to 93 on 33 (16); under 85 on 15 (7). Where they differ, the mask is right on curled mail and crumpled sheets and wrong on most books (it takes in the cover or the fanned page block, overlap 85 to 88 %). The share of our outline outside the hull is the same for right and wrong (median 0.5 and 0.2 %). The share of the hull we leave out is larger when we are wrong (median 10 % against 3 %), but books that are right leave out as much.
- **Left.** BACKLOG H1 says what a second try needs. The sidecars stay with the captures; `tools/subject_mask_sidecar.py` writes them (EVAL_LOOP, "On a Mac"). Nothing in the kit, the app or the eval reads them. No version change.
