# FlatScan: Plan

Read [SPEC.md](SPEC.md) first. What was tried and dropped, with numbers, is
in [HISTORY.md](HISTORY.md). This file says what is true now.

**Phase 0 is complete: go (owner's decision, 2026-12-15).** LiDAR depth joined
with clues from the photos (parallax between views, shadows near a fold) gives
the shape of the page, and the photo is rendered flat from it. Which clues help
depends on the capture, and each technique must still earn its place in the
default path under the test below.

Where this stands (2026-12-22, version 0.29): much of Phases 1 and 2 is built.
The app flattens on the phone, reads the print, and builds multi-page
documents. Folded mail is close. Crumpled paper is still hard. Finding the
page's edge is the top quality problem. What comes next, in order, is under
[On resume, in order](#on-resume-in-order).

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
must never erase faint ink or cut content. It should avoid inventing or
smearing detail: a step that can make things up is judged by measurement
like any other, and counts what it made up against itself. The untouched
photo is always kept beside the scan.

## Standing rules

Kept word for word from where they were set.

- **The test sheets and the target are for scoring only.** From the test
  sheets section of this plan: "The app must not know the sheets;
  `EvaluationIsolationTests` checks it." From DEVELOPING.md: "The printed
  target is for evaluation only. The scorers live in `FlattenEval`, which the
  app does not link. Flattening may use printed marks only in a generic way
  (edges, lines, text rows, texture, parallax), never the target itself.
  `EvaluationIsolationTests` enforces this." From SPEC.md: "The printed test
  sheets are for scoring only. The app must not know them." From
  EVAL_LOOP.md: "The tool knows the test sheets. The app and FlattenKit must
  not: nothing here is linked into them, and `EvaluationIsolationTests` must
  keep passing."
- **Labels come from the images** (set 2026-12-15): labels come from the
  images, filled in by the Mac session into the captures INDEX; the app does
  not ask. The app writes no `label` or `lightLabel` (a Test sheets scan
  keeps its step as `label`); the person may type a note for what a photo
  cannot show. The flattener reads none of these.
- **Privacy** (SPEC.md): "All processing happens on the device. No analytics
  that include document content. Network use is limited to the storage service
  the user chooses." "Developer mode is the exception, by design: it sends raw
  captures of real mail off the phone, to the developer's own iCloud folder and
  storage bucket. Those captures show names, addresses and account numbers.
  They are kept in private storage only, never in the public repository."
  From DEVELOPING.md: "Never put either key, the bucket name or the account
  number in the repo, in an issue or in a chat. The repo is public." From
  EVAL_LOOP.md: "Results name private captures and the pictures show them.
  Keep them out of this repository."
- **Tune on dev, check on held-out once** (EVAL_LOOP.md): "Tune on `dev`.
  Check on `heldout` once, at the end." "Look at the pictures of the worst
  cases before believing a mean." "A scan placed in held-out is not flattened
  or looked at, beyond its original still, before a final check." "New real
  scans alternate between dev and held-out within each kind, dev first."
- **Licences before any paid release:** check the terms of any outside model
  or its training data, or retrain on clean data. The one model the app had,
  UVDoc (MIT code and weights, but training data with third-party terms: DTD
  textures, Doc3D sources), was removed on 2026-12-15 with its licence notes.

### Decisions, 2026-12-14 (the owner's)

- **Processing runs after the scan, in the background.** Many seconds a page is fine. Flat and folded pages should still finish in a few seconds; a hard page may take 15–20.
- **A poor result is flagged quietly.** A small mark on that page's thumbnail; tap it to see why and rescan. The app does not stop a batch to ask.
- **The slow sweep is asked for only on a rescan.** The first scan of any page is always quick. If the result is poor and the user rescans, the app may then ask for a slow slide of the phone.
- **Export waits.** Sharing shows "Finishing N pages…" and then proceeds with the finished versions; it does not export a rough version first.
- **Retake is the safety net.** After its best effort the app says plainly when a page is still poor; the user keeps it or scans again. The untouched photo is always kept.
- **There is a limit, and the app should say so.** Paper the camera cannot see cannot be flattened. Past that point the cue is to smooth the page by hand and scan again. A wider arc round the page is a possible later step, not a present goal.
- **Flattening in the cloud** may be discussed later; nothing built now should stand in its way.
- **Code is not reviewed by the owner.** Tests, the evaluation loop, and a second reader stand in; changes that could harm a page go in switched off until real scans prove them. Questions of trade-off and function still go to the owner.

Working method: one branch and one worktree per change, merged to `main` by
pull request after CI. A change that could harm a page lands switched off.

## Architecture as built

Swift and SwiftUI. Only `FlattenKit` is a package
(`Packages/FlattenKit`). It is pure Swift with no device dependency, so its
tests run on Linux and CI, on synthetic pages (a virtual sheet folded in a
known way). The package also holds `FlattenEval` (the scorers for the dot
target, which the app does not link) and the `flatscan-analyze` tool.
Capture, documents, export and upload live in the app target
`App/FlatScanCapture`. `CaptureKit`, `DocumentKit` and `StorageKit`, once
planned, do not exist. Saving goes through the system's Files picker; there is
no Google Drive code.

**Capture.** ARKit, because it tracks the phone and stacking needs that.
A scan records depth (256 x 192) and pose for every frame and up to five full
photos (4032 x 3024, JPEG quality 0.9). It runs 0.8 to 4 s and ends itself
once a sharp photo of the whole page is in hand. Each photo's sharpness is
measured from its edges; the sharpest is flattened. The screen draws the
page's outline (Apple Vision, screen only) and gives one instruction at a
time. Scan mode is the product; Manual mode shows every control and keeps
every setting for testing. Each capture is a documented folder
([CAPTURE_FORMAT.md](CAPTURE_FORMAT.md)). The aim is a page that fills the
view from no nearer than 25 cm: about 300 dpi at 25 cm, 250 at 30, 215 at 35.
Details of the screen are in [DEVELOPING.md](DEVELOPING.md).

**Stacking.** The phone's tracked pose puts every reading in one frame; each
is nudged to fit the others and they are averaged with outliers thrown out.
Bursts taken with the phone moving are stacked. If readings disagree, the page
moved: those nearest the photo that agree are kept. One reading is noisy by
about 2 mm; a stack fits a folded sheet to 0.5 to 1.2 mm on a table.

**Finding the page** (`PageEdges.swift`). Depth gives the plane near the
middle of the view. The photo is redrawn as seen from straight above that
plane and four straight sides are looked for there, scored by edge pixels
and paper colour. Depth confirms a side where it steps down to the desk and
stands in where white paper lies on white. Depth never places a side. The
fold model is fitted to depth inside the outline; each side is found again in
the unrolled page, in the full photo. The outline is dropped, with a warning,
and a depth-only region used when it is not a rectangle once unrolled, when
depth inside it does not fit one folded sheet, or when the page seems to go on
past a side. A leaning, crumpled sheet is taken whole; a block of print or a
printed rule is not taken for a side.

**The shape of the sheet.** Three models, coarse to fine:

1. *Folds* (`FoldFit.swift`, `SmoothProfile.swift`): flat panels at straight
   creases, or a smooth curve that may kink at a sharp crease; the fit chooses.
   A narrow steep panel at the end of the model is dropped as depth falling
   off a lifted edge.
2. *A net* (`SheetMesh.swift`): a mesh with a node every 6 mm settled on the
   depth, shaped by the photo's print lines and paper sides. Its strings keep
   their length; it resists bending a little and lets a sharp crease through.
   Where the paper's two opposite sides bend together, the net is raised
   between them (side relief); print and sides together may raise it at most 12
   mm. The app always flattens through the net (the library default leaves it
   off and the app turns it on).
3. *Parallax* (`ParallaxRelief.swift`), off. See below.

**Unrolling.** Each node of the net knows its place on the flat sheet, so
laying it flat is a lookup: for each pixel of the flat page find where it sat
in space, then where that landed in the photo, and copy the colour. The app
asks for 300 dpi and caps the picture at 10 million pixels. Everything runs on
the CPU; Metal was not needed. The slow steps (resampling, the net's solver,
stacking, trim, light and seam evening) run in bands of rows on every core and
give the same bytes as one core: 2.9 s a page down to 1.31 s on the Mac.

**After resampling.** Trim to the paper's edge, painting out table and the
rim (`Trim.swift`); square the page; snap to a common paper size when it is
close (within 4%, or 5% for a sheet that does not lie flat, so a page that is
not that size is not stretched); even the light panel by panel and across
fold seams (`Shading.swift`, `SeamLight.swift`); move each trimmed side onto
the picture's straight side where bare paper lies just inside it
(`EdgeStraighten.swift`); straighten leftover wobble by the
print's own lines (`LinePolish.swift`), undone if the lines are no straighter;
report whether fine wrinkles look left (`Wrinkles.swift`).

**Reading.** Apple Vision reads the flattened page on the phone. The page is
read at two sizes and the readings merged line by line, blocks of small print
are read again alone, and lines the reader skipped are read back from their own
strips. The way up is picked by reading a small copy at four turns, and the
page is stored upright. The result is a Text tab (Lines first), a plain-text
export and a searchable PDF.

**After the scan.** A verdict and a quiet page mark (`ScanQuality.swift`) say
whether the page was shot well (whole page in view, sharp photo) and flattened
well. Hard light and wrinkles left are advice only.

**Documents.** A scan is a page of a document: a folder naming its captures.
Add, insert, rescan, reorder, turn and delete pages; four page looks
(Original, Clean colour, Greyscale, Black & white) for the document or one
page, used by export; save PDF, JPEGs, PNGs or text through the Files picker;
share the PDF; select several documents to share or delete. Raw captures may
be uploaded to a private bucket for analysis; the key can only add files.
Phone storage is guarded and uploaded scans trimmed.

**Release.** `main` goes to TestFlight by a half-hourly train
(`.github/workflows/testflight.yml`); builds up to 75 have been sent. The
version is 0.4, shown at the foot of Settings with the build number, and is
bumped by the rule in DEVELOPING.md. The repository's default branch is still
a session branch, "Allow auto-merge" is off and `main` has no protection rule,
so the Auto-merge workflow does nothing until those are set (it checks
first). DEVELOPING.md describes the train.

## What is on, and what is off

Library defaults are in `FlattenOptions` (`FlattenCapture.swift`); the app's
overrides are in `App/FlatScanCapture/Flattener.swift`.

On by default in the app: everything under Architecture above, that is:
stacking; edge finding (skipped when the person has drawn the outline,
`outline_user.json`); fold fit; the net, at 300 dpi; edge fall-off and side
relief; trim with paper fill and clean rim; squaring and paper snap; panel
shading with seam evening (a page with no crease in the model needs a step of
8% to count a seam); edge straightening with its guards (a station with
anything but bare paper within 3 mm inside the edge is set aside with its
neighbours and the shift carried across it; a side is left as it is when more
than 30% of its stations are set aside, or when print running along it would
come out less straight); line polish; the wrinkle report; scan-until-good with sharp
photo measuring; the verdict and page mark; Vision reading with merge, small
print and read-back.

Behind a switch, and off:

| Feature | Switch | Why it is off |
|---|---|---|
| Parallax relief from the capture's other photos | App: "Sharpen creases from all photos (experimental, slower)"; CLI `--parallax` | No clear difference on ordinary mail; the other photos are taken at steady moments, so there is little baseline. Needs at least two other placed photos and 6 mm of motion |
| Parallax and measured cusps only where the photos can measure (two or more, the farthest 12 mm away) | CLI `--photo-relief` (`reliefWhenPhotosMeasure`) | Crumpled sweeps placed better (1.53 to 1.34 mm) and no group's placement worse, but on sweep 233141 the relief draws a line of text a third taller at a fold and it reads worse; with the strip guard that line is right, but crumpled sweep 233435 is placed worse (1.40 to 1.49 mm) and sweep 233408 reads worse by Tesseract |
| Readings beside a lifted edge raise the net only | CLI `--mesh-opt edgeband=20,edgelow=0.3` | The outline no longer lies past the paper, but placement is no better and a little worse on crumpled and folded sheets. Right ends alone cannot help: the low ends were offsetting the folds' lost length. To be judged only together with a fix for the folds; that pair is being built as one option |
| Ends and folds together: lifted-edge readings as floors with a band that follows the drop, the sides read against the whole side, folds that lean | CLI `--ends-and-folds` | Across 1.16 to 0.79 mm, folded 1.57 to 1.31, thirds 1.15 to 1.07 and the page's span comes right, but two thirds sheets place worse (143718 0.80 to 1.19, 143837 0.86 to 1.00) and mail-flat reads 0.5 points worse by Tesseract. It sets the ends right and does not give the folds their length (HISTORY, 2026-12-15) |
| Crease witnesses and the cusp layer where the photos cannot measure | CLI `--crease-witnesses` | Thirds and folded placement improve; reading gets worse on some pages. Cusps are now laid only where measured by photos: heights from kinks alone (`--crease-opt kink=1`) and cusps the photos alone show (`photoonly=1`) are for experiments |
| Cross folds | Removed (was CLI `--cross`) | No gain on real scans; a crumpled page went astray; 1 better, 1 worse on held-out |
| Structured text (tables, headings, paragraphs) | Text tab: Layout (now the default), Markdown | Thresholds not tuned against Vision. Columns, spreads and side panels are read one after another (`ReadingOrder`, 2026-12-15); the .txt export is still one printed line per line |
| Guided sweep | Manual "Sweep"; Scan mode on a rescan of a bent, crumpled or poor page | Records photos only. Flattening does not use them |
| Sheet condition | none | Recorded in `capture.json`; nothing acts on it |
| Start by itself | App switch | Off unless switched on |

Tried and removed from the code: fine light evening (`EvenLight`), crease
shadows (`CreaseShadows`), creases by light (`CreaseLight`), wrinkle ironing
(UVDoc), the non-LiDAR recorder, crease length (`--flank`, `creasestrings`),
the straight-piece trim (`--trim-straight`), the edge straightening's broad
part (`--edge-broad-move`), the depth multiplier (`--depth-scale`), a given
crease direction for the quick pass (`FoldFitOptions.creaseDirection`) and the
net's extra settling rounds. See HISTORY.md ("Dead ends pruned").

## Done since 14 December

By pull request number. The numbers behind each are in HISTORY.md or the pull
request.

- Page length measured; a sheet that does not lie flat may snap 5% to its
  paper, not 4% (53).
- Straighter edges: one speck no longer freezes a side, and a side is held
  where print runs along it (54). Outline error on 60 dev pages, 1.05 to
  0.68 mm RMS.
- Save PNGs (55).
- Steadier reading scores on Linux: a case is read at its baseline's turn (56).
- Speed: 2.9 s to 1.31 s a page on the Mac, the same bytes (57, 58).
- Measured cusps, and photo relief with a strip guard, merged off (59).
- The Done button keeps to one line (60).
- Lifted ends measured: the errors at the ends and at the folds cancel; only
  fixing both works (62).
- Version 0.2, shown in Settings, with a rule for bumping it (63).
- New eval groups from real use: booklet, on-object and small (61, 64). Dev
  now holds 71 cases, held-out 39. A "book" group (cookbook spreads) is
  being added.
- Scan start: no "good" while the phone is too near; "Start by itself" waits
  until the phone stops coming closer (66, version 0.3).
- Page finding banded: 1.31 s to 1.12 s a page on the Mac, the same bytes
  (67).
- Depth scale studied: the 2.5 to 3% oversize goes by the sheet, not the
  phone; `--depth-scale` was a test flag only (68; removed since, see
  HISTORY.md).
- Dead crease code and cross folds deleted (65).
- The app no longer asks what the page is; labels are read from the photos
  on the Mac (71, version 0.4).
- Page edges on real scans: a booklet's coloured band, a note on an envelope,
  a card on a glossy table and open books are found whole; a sign over a
  cone and a round coaster are not (version 0.7). The rules and their
  switches are in HISTORY, 15 December.

## State at the pause, 15 December

Work paused on the evening of 15 December: half the week's token allowance
went in half a day, most of it on seven helpers running at once. Main is at
version 0.8 (page edges on real scans; reading order is 0.7; scan rules in
FlattenKit, 0.6). Dead ends were pruned the same day (87, about 1,460 lines,
the same bytes). Nothing is running.

How to work from here (the owner agreed): one helper at a time; a strong
model for diagnosis and design only; full runs on all scans before a merge,
not during the work. `docs/STOCKTAKE.md`, section 6 (PR 91) says more.

Parked pull requests, none to be merged as they stand:

| PR | What | State |
|---|---|---|
| 83 | Simulated captures in the simulator | Test row query and clean store fixed. Read its checks, have the Mac confirm, merge. Simulator flatten speed is open. |
| 86 | Apple's reader beside ours (`ours`, `apple`, `auto`, `hybrid`) | Off by default. Hybrid is a trade, not a win; see below. |
| 89 | Split book spreads at the gutter | Draft. All four checks fail; never run. To be reshaped into the layout stage. |
| 90 | Scan-start wait | Draft. Cause found and fixed in replay; not tested end to end, checks not read. |
| 91 | Stock-take, rule switches, `tools/ablate.py` | Draft. The study is written; ablation run for 4 of 27 rules; byte check not run. |
| 92 | Fold length from the paper's sides (`--fold-length`, off) | Draft. Built, not measured. |

What the day's measurements said:

- **Hybrid reader** (Apple's structure, our characters), 84 dev scans, text
  as shown, ours to hybrid: reading-order errors on books 9.7% to 5.3%, on
  booklets 11.0% to 4.8%; but characters wrong on plain target sheets 0% to
  1.4-2.2%, receipts 7.7% to 11.5%, one mail table's rows whole 100% to 31%,
  and 1.0 s to 1.6 s a page. It fails "no page worse". Use it only where a
  page has figures, columns or two pages.
- **Scan-start wait** (41 s and 24 s on two book scans): not flatness. The
  "move closer" cue sat on its limits (about 10 photo pixels per mm, 80% of
  the view) and each brief clear restarted its patience. Depth counted only
  when the page check passed.
- **Do gains carry to scans never worked on?** Old build of 14 December
  against 0.8: outline error held out 1.54 to 1.24 mm (dev 1.59 to 1.46);
  pages not found, held out 4 to 2 (dev 7 to 3). Worse: crumpled dev 1.59 to
  1.75; handwriting dev characters wrong 27.3% to 30.8%. Neither is bisected.
- **Other finders of the page** (Apple's document outline and foreground
  mask): each is wrong on a known kind, but where the two agree they are
  right. That is the case for propose-and-judge.
- **The net is not inverted on books.** It agrees with raw depth to about
  5 mm; the gutter is a valley. One flaw: on 155315 a standing panel is 77 mm
  on the net, about 56 mm in raw depth.

## On resume, in order

**The order was fixed (the owner, 16 December): wrap up what was in flight,
then the cleanup, then new work.** The wrap-up and the cleanup are done (17
December); no new optimising of flattening or reading had started meanwhile.
**The work in hand is item 4 below, "outline by one score": steps 1 to 3 of six
are built (the pool, the judge and the record; outlines marked by eye and the
weights fitted to them; the margin marks "to check"; the terms "the sheet goes
on" and "one paper inside"), one proposer of step 5 (the paper's four
corners), the side model (a side bows where the heights say the sheet is
not flat), the gutter of a spread, and of step 4 one class: the judge chooses
the outline where its first is a spread (an open book; version 0.21).
Elsewhere the choice is still the rules'. Step 3's test is not passed, and six
scans are worse with the judge choosing everything, each taken to its cause,
so the rest of step 4 waits (`docs/STAGES.md` section 6).**

*Wrap-up* (done): PR 108 merged (three export and storage faults, version 0.9);
PR 91 merged (stock-take, a switch for each rule of the page search,
`tools/ablate.py`; the same bytes on 84 dev scans). Still open from that list,
none of it blocking: PR 83 (a simulated two-page scan test fails), PR 90 (start
wait), PR 92 (fold length, being scored), and scoring the 28 new book scans as
one batch. PR 86 and PR 89 are not finished as they stand; they feed the layout
stage.

*Cleanup* (done, rows 1 to 18 of `docs/STAGES.md`; the same bytes on the dev set
at every step):

- **Named stages with plain records between them**: find the page, stack the
  depth, fit the folds, judge the outline, settle the net, unroll, trim, clean,
  plain picture, summary. `flattenCapture` is a short list of calls; each stage
  can be tested, timed and replaced alone. Lay out and read are still to come
  (item 3 below).
- **Parameters sorted into four bins**: physics (fixed), sensor facts
  (measured once, one place, used by all), weights of a score (few, fitted
  by script), the person's choices (the app's settings). Each options struct is
  now written in those bins, with the switches, the settings of the method and
  the derived ones named apart. Turning the switches into names of the
  `without` set, and the method settings into constants, was not done where the
  analyser or tests set them (see "As built" in `docs/STAGES.md`).
- **One owner for each shared judgement** ("is this paper", "how sure is
  depth here", fold height): `PaperModel.swift`, `SensorFacts.swift`,
  `FoldModel.isFlat`. The variants are still separate; making them agree
  changes pictures and is scored work.
- **The count of bare limits** per file is recorded before and after
  (`tools/count_limits.py`). Limits are named by hand where the meaning is known
  (the page search's shade rules, the outline's cut thresholds, the unroll's
  turn and least DPI); the rest stay literals until a scored change touches
  them, and whoever knows what the number is for names it then. The ablation of
  the rules and switches is in `docs/STAGES.md`.
- The design, the records and the ordered list of pull requests: `docs/STAGES.md`.

*New work*, as numbered below. In hand is item 4, the outline by one score,
which shrinks the page search's rules; item 3 (the layout stage) is to be built
as the first stage with a clean boundary.

1. **Merge what is nearly done.** PR 83 after its checks; PR 91 after a byte
   check (it changes nothing by default); PR 90 after an end-to-end test on
   the Mac and one phone scan of a book.
2. **Score the new scans before any work on them** (the batch rule of the
   stock-take). The owner was asked for: numbered instructions or a form, a
   ruled table of ten or more rows, a two- or three-column page, a paperback
   on a bare table with and without charts (hands off the button), a receipt
   and a plain letter. Half go to held-out, unseen.
3. **A layout stage between flattening and reading** (the owner's idea). It
   takes the flat picture and the folds already measured and returns regions,
   each with a kind and an order: split into pages at a gutter (a measured
   fold with no print across it), split a page into blocks (text column,
   table, figure, caption), send each block to the reader that suits it
   (ours for plain text, hybrid where there are figures or columns), stitch
   in reading order. When unsure it returns one block and today's path runs.
   PR 89 is its first step and PR 86 supplies the readers; reshape both into
   this, do not finish them as they are.
4. **Stage 1 of the stock-take: the outline by one score.** All proposers in
   one pool (our line search, the two Vision masks), agreement as evidence,
   one judge, a thin margin marks "to check". Rules are switched off one at a
   time as the score takes over, with the ablation table as the test. No new
   finder rule in the old form meanwhile.
   *Step 1 is done (17 December):* each search's candidates go into a pool,
   one judge scores any four corners from the picture and the depth, and
   `flatten.json` carries `outlineScore` and `outlineMargin`. The rules still
   choose; every dev picture is the same bytes. The judge's best is the
   chosen outline on 89 of 97 dev pages. With the judge choosing, 4 scans got
   better (two books found, the dropped page of 162312, the sideways book
   191443) and 11 worse, so it does not choose yet. Missing: the evidence
   term "the sheet goes on", marked true outlines to fit and score against,
   and the Vision masks (not recorded in any capture, so no mask proposer
   yet). The five steps left, each with its test: `docs/STAGES.md` section 6.
   *Steps 2 and 3 are done (17 December, version 0.16):* every dev scan has its
   true outline marked by eye (captures repository). Against it the rules'
   outline is right (overlap 0.95 or more) on 72 of 105 dev scans: sheets A
   and C 14 of 21, sheet B 9 of 9, sheet D 4 of 4, real documents 45 of 71. A
   right outline is in the pool on 90. The judge, its weights now fitted to
   the marks, picks a right one on 78 to 80 (counted on the fifth left out).
   A margin under −0.10 now marks the page "to check": 5 of the 25 wrong
   outlines are flagged, against 3 before, and none of the 72 right ones. Two
   new terms, "the sides run on past a side" and "holds a smaller sheet",
   are in the score; a third, print beyond a side, fitted the wrong way and
   was taken out. The judge is still not right on 6 of the 15 scans the
   take-the-other rules decide (the band of 094826 among them), so it does not
   choose yet.
   *A proposer of the paper's four corners is built (17 December, no picture
   changes):* the region of one paper about each of the pool's best outlines,
   its hull cut to four corners. A right outline is now in the pool on 100 of
   105 dev scans (90 before). The judge did not move: right on 79 with the
   kit's weights, none of the ten new right outlines taken, step 3's test
   failing on the same six scans. With the judge choosing, 7 scans get better
   and 7 worse, so the rules still choose. Next: evidence, not candidates. A
   sheet's side that is not straight (curled, folded, crumpled) needs support
   that follows the paper's rim; a band at the sheet's own height belongs to
   it; a gutter is not a step between two things; and the path after the first
   search must carry the judge's outline (step 6). Each of these is one to
   three dev scans, so each needs made-up scenes first and more marked scans.
   *The side of a sheet that does not lie flat is built (17 December, version
   0.17, which changes only the mark "to check" (on 143550), no picture):* the heights along a side say how far it may bow; within
   that the side is the path of edge pixels between its corners, every
   measure across it is taken along the path, and a corner is held square
   only beyond the bow of its sides. The judge's best is right on 81 of 105
   (79 before; 81 against 75 on the fold left out) and takes four of the ten
   new right outlines. Step 3's test fails on 5 of 15 (6 before). With the
   judge choosing, 9 scans get better and 8 worse, so the rules still choose.
   Still missing, each one to three dev scans: the gutter of a spread, the
   band at the sheet's own height, the smaller sheet seen in the first search,
   a crumpled side pulled in without being lifted, and the path after the
   first search (step 6). Many of the judge's wrong picks are now an outline
   of 0.91 to 0.945 beside a right one of 0.96, within a few hundredths of
   score: more marked scans would say more than another term.
   *The judge's wrong picks are taken to their causes, and the gutter of a
   spread is built (17 December, version 0.18, no picture and no mark changes
   on dev; the margin behind the mark does on six scans):* the steps along a
   band across the middle of an outline are a spread's gutter and no longer
   count against it; `tableInside`, at weight 0, is taken out; each side is
   measured once (the page search 0.52 s to 0.40 s). The judge's best is right
   on 81 of 105 as before, and the count on the fold left out does not move
   (80 against 81; 78.2 and 78.2 over six ways of dealing the folds). With the
   judge choosing, 8 scans get better and 6 worse (9 and 8 before; both books
   are off the worse list), so the rules still choose. Step 3's test fails on
   the same 5 of 15. What is left of the six, in the order it should be taken:
   (a) the surface fit does worse with a better outline on two curled letters
   (083612, 083624), which is the fit's fault and blocks step 4 whatever the
   judge does; (b) after a wrong first pick nothing else is tried (083800;
   step 6); (c) evidence that a band at the sheet's own height is the sheet's
   (094826) and for a smaller sheet on a dark one (100942), each tried here in
   two or three forms that lost more pools than they won; (d) a step read
   across a bend (100824). Two of step 3's failures are under 0.01 from right
   by the mark (155315, 232750): a mark with a band of doubt, or more marked
   scans, before another term.
   *Open books: the judge chooses the outline of a spread (18 December,
   version 0.21, pictures change on 15 dev scans, all books):* 32 scans were
   added, most of them thick books (dev 121, held-out 84). The spread was in
   the pool; the rules lost it to a deep gutter (no page) or to the block of
   page edges at the fore-edge (one page). A gutter is now read as a valley in
   the heights, an outline with one along its middle is a spread, and where
   the judge's first outline is a spread and not the rules' it is taken. 12
   scans better, none worse, 3 the same; the outline chosen is right on 90 of
   121 (81 before; books 33 of 48 against 24). The judge's own count did not
   move (91 with the kit's weights, 89 on the fold left out). Left: two books
   with no page and a valley too short for the class (171243, 171347); a
   sheet beside a laptop's lid (123917); held-out, the Mac and the phone not
   run.
5. **Book mode on a stand** (the owner's idea). The phone lies still above
   the table: learn the bare table once, shoot when the scene is still and
   differs from the last scan, ignore hands, a sound for each page and
   another for a retake, run until stopped.
6. **Two lenses for parallax** (an experiment). On a stand there is no hand
   sweep. Shoot the wide and ultra-wide together and measure whether the
   gutter and fold lengths come out truer than with depth alone. A powered
   stand or slider is a later thought.
7. **Fold length** (PR 92): score it; carry the 155315 panel flaw.
8. **Bisect the two regressions** above (crumpled, handwriting).
9. **Landscape** (the owner's request). *Built in version 0.22, not yet
   tried on a phone:* the app turns with the phone (not upside down); the
   scan screen puts the picture on the long side and the controls in a
   column beside it; the page, its text and shape, Documents, Settings and
   the launch screen lay out sideways; the outline and the sweep's arrow are
   put into the view as the screen stands, and the scan rules read the same
   numbers whichever way it stands; `capture.json` notes the orientation.
   Landscape is in the simulator screen tour and a simulated scan. Open: a
   scan of an open book held sideways on the phone, to see the outline sit on
   the page there (the simulator cannot check ARKit's own turn) and the page
   come out upright.
10. **Markdown** (the owner's request). The layout stage's blocks written as
    Markdown: headings, paragraphs, lists, tables, a figure as a placeholder
    with its caption. In the app, a formatted view of it in the Text tab, and
    copy or share as a `.md` file, for a page or the whole document. It
    follows item 3.
11. **The live outline, judged in the world** (the owner's report: on the
    scan screen the outline jumped between a triangle across a book's left
    page, one page and the spread, and hints and the automatic start acted on
    the wrong one). *Built in version 0.24, not yet tried on a phone:* Vision
    offers several shapes a frame; each is lifted with the lens and a plane
    fitted to the depth inside it, and the one nearest a page-sized rectangle
    on one surface is shown (`LiveOutline` in FlattenKit). The spread is
    preferred to one of its pages, and the shown outline to a near-equal
    other. The leaning toward a rectangle is a prior, not a gate: a moderately
    off-square page keeps its outline; absurd corners, triangles and slivers
    lose. Degenerate shapes are refused. With no shape passing, the last
    good outline stands 0.45 s, then none, and no hint or start fires on a
    poor shape. Only the live screen changes; the scan's own outline is
    found by the pipeline as before. Open: the phone's own numbers (how often
    it jumps, Vision's extra cost per frame).

Scans filed since the pause (book group, labels from the image, not yet
scored or transcribed): 28 spreads from three more books, 14 dev and 14 held
out. New in them: a book upside down to the camera, text wrapped around
drawings, labelled diagrams, a figure holding a table, a tinted box filling a
page, lists and footnotes, highlighter and a handwritten mark, a hand on the
page, and shadows of the phone and hand. Still wanted: a receipt, a plain
letter, a ruled table of ten or more rows, a page of two or three columns, a
paperback scanned hands off.

## Next, in order (as it stood before the pause)

**Before more rules: [STOCKTAKE.md](STOCKTAKE.md)** (16 December). A count of
the rules and what each one moves, why the design keeps needing new ones, and
a staged path away from that: outlines chosen by one score over many proposed
candidates, a judge of the result in place of a classifier of the page, and one
model of depth's errors. Its measures (`tools/ablate.py`: scans moved per rule,
scans that flip under noise) are to be kept with every change to page finding.
Item 1 below is best done as its stage 1, not as more rules.

1. **Page edges, what is left.** Five of the morning's seven failures and the
   three book failures are fixed (HISTORY, 15 December). Left:
   - paper on a 3D object (095100, a sign over a cone) and a round coaster
     (100957): no page found. No four straight lines bound them. They need an
     outline that is not four lines: the region that stands clear of what is
     behind it in depth or colour, traced as it runs;
   - a note folded to a tent (100824): one face is found with a ragged piece
     of the other. Needs an outline that follows a sheet over a sharp ridge;
   - the note on an envelope (100942) is found, but the net's "move the side
     out to the paper's edge" step then takes in 10 mm of the envelope, lit
     pale, along one side: that step reads "paper" by colour alone;
   - an open book's outline takes in the cover boards and jacket flaps (430 to
     475 mm wide for a 380 mm page block). "Stop at the page block" conflicts
     with "carry on across a band of colour" unless the step in height at the
     block's edge decides it; not tried.
2. **Small items.** To fill the view they pull the phone inside 25 cm, where
   LiDAR is unreliable (100957 stayed at 23 cm the whole scan). They likely
   need a path led by the photo. Ties to 1. This takes in the old task of
   small cards and tented placards.
3. **App validation.** See [below](#app-validation).
4. **A smarter guard for measured folds**, one that tells a real ridge from a
   false step, so that photo relief can go on for crumpled sheets (open
   problem 3).
5. **The step across a lengthwise fold.**
6. **Use the slow sweep's photos in flattening.** The guided sweep records
   them; nothing reads them yet.
7. **Cleanup.** Paper brightness: the audit of 15 December (HISTORY) found
   nine readings of bare paper or ink, not three copies of one. Each answers
   its own question on its own picture; the two that were the same
   computation are now shared (an ink map found once for the polish and the
   wrinkle check; one percentile reading). What is left differs in method, so
   joining it would change the picture. Three experiments, none run:
   - *Light evening and the Clean look* both divide by the paper's light: in
     the app a look other than Original evens a picture already evened.
     `evenShading`: 8 mm cells, 80th percentile per channel, per panel a
     surface up to quadratic with print thrown out, its smoothed remainder
     put back; paper to 240. `PageLook` Clean: 1.5 mm cells, 90th
     percentile, closed over 3 mm, shadows grown cell by cell; paper to 255
     at its middle level, then a tone curve. Shading is better grounded for
     the light (it knows the panels and creases, and a fitted surface cannot
     follow print); Clean for fine shadow under 8 mm. Experiment: Clean on
     pictures made with `--no-shading` against Clean on the default, scored
     for paper evenness and app reading; if equal, the look needs no field of
     its own, or the flattening none finer than its panels.
   - *Creases by light and seams* (`creasesFromLight`, `findSeams`) read the
     same profile (1.5 mm bins, 64 levels, 80th percentile) with 8 strips
     and every pixel below 0.6 million against 12 strips and every second
     pixel, along any direction against the picture's two. Experiment: one
     profile (12 strips, every second pixel) for both; count creases moved
     and added and seams evened per capture, then placement and reading on
     the dev set.
   - *The share taken as paper*: 0.8 (light, seams found, wrinkles, trim
     fill), 0.85 (seam evening), 0.9 (Clean, glare), 0.75 (straighten's
     table check, crease witnesses, off). A small cell in text holds more
     ink, so a higher share there is not wrong. Only worth a sweep alongside
     the first experiment.

   Split the largest files: `SheetMesh.swift` 2,547 lines, `PageEdges.swift` 1,955,
   `FlattenCapture.swift` 1,541, `Trim.swift` 1,514; in the app
   `ScanJudge.swift` 1,427, `ContentView.swift` 1,351. The `analyze()` report
   mode is still called from about 25 places in the tests, so it cannot simply
   go.

Waiting on the user: the phone checks in [EVAL_TASKS.md](EVAL_TASKS.md); and
more test variety, which is still thin for colour beyond the booklet, window
light, and a single overhead light.

## App validation

The app, about 14,000 lines, has no tests of its own. CI only compiles it;
beyond that only the owner's phone checks it. The plan:

- Done: the scan judge's rules are in FlattenKit (`ScanRules.swift`:
  `ScanRun`, `ScanIdle`), and the eleven dev scans of 15 December replay
  through them (`ScanReplayTests`, `ScanRulesTests`). Next candidates for the
  same treatment: the guided sweep's run (`SweepRun`), the page finder's
  smoothing, the document model.
- Scans now record `scan.trace`, every reading the rules were fed, with the
  three seconds before the tap. Once new captures carry it, replay them
  exactly (decode the trace, feed `ScanTrace.reading` rows) instead of from
  hand-made traces.
- [x] Simulated captures: in a Debug simulator build, `-simCapture <script>`
  plays a made-up session (camera, depth, pose, photos) through the
  recorder's own code, and CI's App screens job runs a two-page session end
  to end: cues, starts by itself, the page turned, flattening, Documents,
  Save PDF ([DEVELOPING.md](DEVELOPING.md#simulated-captures)). Done
  2026-12-15. It cannot judge flattening quality or the phone's sensors.
- [x] Check the screens in the simulator at normal and large text sizes.
  Done 2026-12-15: CI's App screens job saves a screenshot of each screen at
  both sizes and checks the key buttons stay one line
  ([DEVELOPING.md](DEVELOPING.md#screens-in-the-simulator)).
- Open, from the 15 December answers (HISTORY.md): the 25 to 27 cm band where
  "Move back a little", once said, keeps standing (100213 held at 25.2 cm for
  4 s, five sharp photos); whether to reset it at the tap or narrow it is the
  owner's call. Flat pages end "good" at 0.8 s with one photo, by the rule as
  written; more photos would need the clock photo before the end. Why 100250
  needed a press waits on a capture with `scan.trace` (likely the same
  disarm as 114626). Vision's outline flipping between a whole spread and
  one page still flips the scan's page cue (114130); the 4 mm flat/bent line
  has no margin (114248).
- Version 0.6 (question (g)): "Start by itself" re-arms when a new page is
  in view (a page turned in place among them), forgives short outline
  breaks, starts after 3 s still with a page outlined, and the cue says what
  it waits for; crossed outlines are dropped; `scan.wait` records each wait.
  Check on the phone (a book, page after page, "Start by itself" on; the same
  page held a long while; a hand passing over) and read `scan.wait`. The
  thumbnail line (0.45) was set on preview frames, not on live idle frames.
- Version 0.10: a curled book waited 24 and 41 s to start by itself. Not
  flatness: "Move closer" for fine print sat at its limits (10 pixels to
  the millimeter, 80 % of the view), and each reading that cleared it
  started its patience over. Its patience now runs from its first saying
  for the page (2.5 s), depth is logged on its own, and the trace keeps the
  whole wait. Check with a curled paperback (EVAL_TASKS 22) and read
  `scan.wait.pageUnmetSeconds`.

## Open problems

Numbers are from the dev set unless stated; see HISTORY.md for how they were
measured.

1. **The step at a fold.** Folded sheets come out 1.2 to 3.2 mm short across
   each crease. Depth rounds off the crease; the loss is a 4 to 6 mm notch
   that depth does not show. Crease witnesses and cusps place the crease and
   reduce the step on most sheets but cost reading on a few. The quick pass
   puts creases 4 to 6 degrees off (twisted panels turn its one shared
   direction; depth cannot do better than about 3 degrees), but that is not
   the cause of the step: given the true crease lines, the steps stay (mean
   1.76 to 1.62 mm on six sheets; HISTORY.md, 2026-12-15). The cause is the
   height beside the crease. The cusp layer's length is about 2 mm too much
   at the first crease of the thirds sheets and 1 mm too little at the
   second. `--ends-and-folds` (off) sets the lifted ends right and reads the
   sides along leaning folds, but does not give the folds their length: the
   net is 3 mm short about the first fold of a thirds sheet and depth has no
   height to give it (it misses a 6 mm arch behind the fold and shows the
   second fold as 4 degrees). Next: a fold height from the photo, and a
   second fold found where depth shows only a few degrees.
2. **Crumpled paper.** 0.85 to 3.12 mm RMS on sheet C; Tesseract misread on
   sheet B near 30%. Depth cannot see fine wrinkles. Paper white runs from
   about 175 to 255 on crumpled pages. No flattening, light or reading step
   has solved it.
3. **Parallax.** The one measured route to the sharp gutter and creases
   depth blurs (dot target: half fold 2.15 to 0.95 mm RMS with parallax and
   the net). It needs photos taken while the phone moves. The guided sweep now
   records them (build 50: 17 scans, groups `thirds-sweep` and
   `crumpled-sweep` in the eval loop). Run only where the photos can measure
   (`--photo-relief`), with the paper held to 0.5% more length: crumpled sweeps
   placed 1.53 to 1.34 mm, nothing else's placement worse, but on sweep 233141
   the relief stretches a strip at a fold (one text line drawn about a third
   taller) and the page reads worse. A strip guard (no 5 mm strip drawn more
   than 10% longer than depth draws it) puts that line right but costs a
   crumpled sweep its placement gain (233435 sim 1.40 to 1.49). Next: a guard
   that tells a false step from a crumpled sheet's real ridges (Next, 4).
   Sheets folded in thirds and across rarely qualify (photos 1 to 10 mm
   apart).
4. **Page size.** Not yet trustworthy to the spec's 2%. Three causes, measured
   (HISTORY.md, 2026-12-15, "why folded sheets come out too long"): depth's
   scale, 2.5 to 3.1% large on flat sheets, which only the stretch to paper
   size removes (the depth sensor reads plain office paper about 2.5% too far
   and a coated letter and a notebook page true; it goes by the sheet, not by
   the day, the lens or the app, and nothing the phone records corrects it:
   HISTORY.md, 2026-12-15, "where the page's scale error comes from". Owed: a
   ruler on those two sheets, and office paper beside coated paper in one
   scan); folds losing length (problem
   1); and the outline lying 2 to 10 mm past the paper at lifted ends, because
   the net is 2 to 5 mm too low there (depth beside a lifted edge mixes paper
   and table). A sheet that does not lie flat is now allowed 5% to its paper.
   Still not stretched: pages whose two sides disagree by more than 1.5%
   (232738, 142125, 232919 and others), which is the lifted ends on one side
   only. The lifted ends were then measured against the paper's true shape
   (HISTORY.md, 2026-12-15, "lifted ends"): depth mixes with the table over
   the last 20 mm of an end that stands 8 to 15 mm up, and the points taken in
   "beyond the outline" lie on that rim, 5 to 20 mm low. With true height at
   the ends the page comes right (279.9 to 282.1 by 215.4 to 216.9) and
   placement gets worse on thirds sheets (1.08 to 1.24), because the low ends
   made the side relief overstate the folds, which gave back the folds' lost
   length. With true height everywhere placement is 0.2 to 0.6 mm. So an ends
   fix does not ship alone; `edgeBand` and the fold work of problem 1 are being
   built and scored together (first look, five sheets, with crease witnesses:
   page right, placement 0.90 to 0.87). Depth's own scale is studied apart.
   The test prints came out at 0.954 scale; a ruler check of the dot target is
   still owed.
5. **Edges.** Two problems. Finding the edge: the outline still fails on
   round things, paper over a 3D object and a tented note (Next, 1).
   Straightening it: since PR 54 a doubtful station no longer freezes a side,
   but crumpled and curled sides stay irregular, and a few pages keep one
   side wavier than 7 mm where the outline is unsure. The straight-piece trim
   is not the answer.
6. **Reading.** App reader on the dev set: receipts 7.2% misread, handwriting
   22.3%. What fails first: tiny print, blur at capture, Vision dropping lines.
   Three curled letters (083612, 083624, 083800) need a check with the app's
   reader after the seam change.
7. **Capture still lets bad scans through, and none of the capture work has
   been tried on a phone**: the after-scan checks, the page mark, the sweep arrow
   and timing, the new scan screen. Their thresholds are guesses. Use
   [EVAL_TASKS.md](EVAL_TASKS.md), and see [App validation](#app-validation).
8. **Not built.** (Dragging the corners when the outline is wrong is built:
   "Adjust edges", version 0.29. What is still wrong with an outline drawn by
   hand: a curled end keeps some table and some wave, and the trim cuts ragged
   sides on a sheet that hangs in the air.) HEIC and TIFF; choosing a page
   size; direct Google Drive sign-in; a quick pass that judges the capture at
   once, with the fine pass in the background (the verdict now comes with the
   finished page); lens distortion correction; a page that is not a rectangle
   gets the rectangle around it; white on white with no depth step is not
   found; an outline kink is not used to locate creases; edge evidence is not
   stacked over the burst.
9. **Phase status.** Phase 0 closed with a go on 2026-12-15. The tri-fold
   check (straight text lines across both folds) stays as a measure of
   quality; it is not formally passed and no longer gates anything. Phase 1's exit test (ten pages of mail
   to one PDF in iCloud Drive in under a minute) has not been timed. Phase 2
   items built: tier 3 curves, text recognition with searchable PDF, plain
   text, rotate and stand upright. Phase 3 (tier 4, the v3 list) and Phase 4
   (accessibility, App Store assets, privacy labels, other people's mail in
   TestFlight) have not begun.
10. **Later, with a hundred or more captures labelled with true paper size:**
    fit a small model on numbers already in the summary to decide when to
    trust the page's shape; keep it only if it beats the two-knob rule on
    held-out captures.
11. **GitHub settings** for the release train: `main` as default branch, "Allow
    auto-merge", a rule on `main` requiring `flattenkit-linux`,
    `flattenkit-macos` and `capture-app`.

## Testing

- **Math:** synthetic folded and curved sheets with known answers. Assert
  flatness and stretch error.
- **Real captures:** kept in a private repository with an index of what each
  shows. Developer mode adds to it whenever a scan goes wrong. Each change to
  the pipeline is scored against it.
- **The evaluation loop** (`tools/eval_loop.py`, see
  [EVAL_LOOP.md](EVAL_LOOP.md)) scores a build on a fixed set: geometry on
  sheets A and C, reading on sheets B and D and real mail, by group, with noise
  bands. `tools/sheets` scores shape; `tools/read_score.py` reading (five
  readings, since one Tesseract reading of a receipt is worth plus or minus 5
  points); `tools/judge` compares variants blind. Dev holds 121 cases and
  held-out 84. The Mac baselines are `mac-main-c0057a9` (dev, 71 cases) and
  `mac-main-7bf0a13-heldout` (33 cases, from before the six held-out scans of
  15 December).
- **Test sheets:** four printed sheets carried in the app, with their answers in
  `docs/target/v2`.
- **App:** no tests of its own; see [App validation](#app-validation).
- A Mac is needed to decode JPEG in the analyser and to score with the app's
  own reader; Linux reads PPM only. The app runs only on a LiDAR iPhone; CI
  builds it and TestFlight installs it.

## Lessons

Each is from the record in HISTORY.md.

- **Depth finds a fold's place, not its sharpness.** The sensor rounds a sharp
  crease to 5 to 14 mm wide and loses the notch at it. Stacking and phone
  motion steady the readings; they do not sharpen creases. The paper lost at a
  crease was mostly our own smoothing, then the sensor's.
- **A crease needs several witnesses.** Shading cannot be counted on: a lamp
  straight overhead, or many lamps, removes it, and what looks like a fold on a
  nearly flat letter is shading, not shape. The kinks of the paper's sides and
  of print are geometry and work under any light. Depth always speaks but is
  coarse. One witness alone is not believed.
- **Parallax needs photos taken while moving.** Relief of 1 to 2 cm shows between photos 2 to 3 cm apart;
  from preview frames, pose error limited precision to 2 to 3 mm. It also needs
  two other placed photos, or a flat sheet gets relief that is not there.
- **Most reading gains came from the outline and the page size, not from the
  light.** Reading moved when the outline did: the cut address block on a
  curled letter was an outline fault, not a lighting one, and held-out reading
  moved with a page 3 mm taller. Fine evening of light gained 4% in words read
  and the blind judge saw no difference between shading with and without it.
  Moving the page's corners moved its size, its paper snap and
  all its print: the straight-piece trim lost reading that way though it cut
  nothing. The one step that did change reading by light was evening real folds;
  without it 143058 misreads 18.9% instead of 2.5%.
- **Pick the sharpest photo; do not merge photos.** Single photos in one burst
  read from 3% to 75% error; merging added little for 12 to 27 s a page.
- **Read more than once.** Vision drops legible lines at random; a second reading
  at another size, small print read alone, and read-back of skipped lines each
  helped.
- **Synthetic wins are not real wins.** The crease-length change cut the loss
  from 1.5 mm to 0.4 mm on synthetic sheets and did nothing for real ones.
  Crease witnesses and the cross folds went the same way. Score on real scans
  with the app's own reader before turning anything on.
- **One reading of a receipt is noisy.** Several apparent reading losses
  vanished on rereading. Take five readings.
- **A guard beats a gain.** Edge straightening took the outline from 0.5 to 2.9
  mm down to 0.1 to 1.4 mm only after it learned to leave alone any side with
  shadow, print or a notch just inside its edge.
- **The user, not the system, is the target of the screen.** The first scan
  screen showed the checks and a ring that counted them; the first user could
  not read it. One instruction, an outline on the page, and a ring that fills
  while the phone is still worked better.
