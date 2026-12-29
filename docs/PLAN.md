# FlatScan: Plan

What is true now. [BACKLOG.md](BACKLOG.md) lists what is left. [SPEC.md](SPEC.md)
says what the product should be. [HISTORY.md](HISTORY.md) has what was tried, with numbers.
[PLAN_DIARY.md](PLAN_DIARY.md) keeps the old plan's running notes.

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

## What the scanner is for

The owner, 2026-12-22. Two uses:

1. Recovering the text of a document.
2. A good archival image of a document that will then be thrown away.

So flattening a wholly blank sheet is not a use case and is not worth effort;
the blank margins of a printed page matter only as part of a good image. The
evaluation should weigh results by these two uses.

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

### Other standing rules

The owner agreed these at the pause of 15 December:

> How to work from here (the owner agreed): helpers in parallel as the token
> budget allows, each on its own branch; a strong model for diagnosis and
> design only; full runs on all scans before a merge, not during the work.
> `docs/STOCKTAKE.md`, section 6 (PR 91) says more.

(Until 22 December the first clause read "one helper at a time".)

- **A fix for something that used to work ships with a test that fails without it**, or a line on the phone
  checklist where no test can do it ([VERIFICATION.md](VERIFICATION.md); the owner, 2026-12-29).
- **Reply to every message from the Mac session, even if only to acknowledge
  it** (the owner, 2026-12-22).
- **New scans are scored once, before any work on them** (the batch rule,
  [STOCKTAKE.md](STOCKTAKE.md)).
- **The version-bump rule** (DEVELOPING.md): "The version (`MARKETING_VERSION`
  in `App/project.yml`) is set by hand. Bump the second number in any pull
  request that changes what the person sees or what a scan comes out as: a new
  screen or control, a changed hint, a flattening step turned on. Fixes that
  only restore intended behaviour, speed-ups with identical output, tools and
  docs do not bump it. The build number still counts by itself."

## Where it stands (2026-12-22)

The version is `MARKETING_VERSION` in [`App/project.yml`](../App/project.yml):
0.60 at this writing. **Phase 0 is complete: go** (owner, 2026-12-15). Much of
Phases 1 and 2 is built. Folded mail is close; crumpled paper is hard. Finding
the page's edge is still the top quality problem.

**Works:**

- Scan with one tap. Flatten on the phone: stacked depth, fold fit, a net,
  trim, even light, straighten by the print, 300 dpi, at most 10 million
  pixels.
- Read with Apple Vision. Text as Layout (the default), Lines or Markdown;
  searchable PDF.
- Multipage documents; four looks (Original by default, Clean colour,
  Greyscale, Black & white); save PDF, JPEGs, PNGs, text or Markdown; share.
- A page mark that says a page needs a look, and why.
- **Adjust edges** by hand; each page shown and saved as Flattened, Plain or
  Photo; a plain picture when no page is found (0.29).
- Landscape (0.22). A steadier live outline (0.24), a log of what it did
  (`liveoutline.json`, 0.27), one outline followed over time (0.36), and the two
  pages of an open book outlined as the spread, with no start by itself on one
  page while the spread was seen a moment ago (0.38); both proven by replaying
  dev logs, not on a phone. HISTORY records no phone check of landscape, the
  live outline or Adjust edges.

**The outline.** One judge scores a pool of candidates. It chooses where its
first choice is an open spread (0.21) and where the old rules find no page or
are not sure of theirs (0.33); elsewhere the rules choose. On the 126 dev
scans, against marks by eye (overlap 0.95 or more, Linux): right on 93 at 0.34
(91 at 0.33, 84 at 0.32), 92 with each document left out; no page on two (eight). A trial with
the rules deleted (draft PR 154) was right on 92 but lost four right outlines
and failed four tests, so the rules stay ([STAGES.md](STAGES.md) section 6). **Now, at 0.45 on 149 dev
scans:** right on 110 by the marks of 25 Dec (111 before nine were made again), no page on three (160221, a book, is new); spreads cut 66; gutters in tolerance 45 of 62 by the marks on the photo.
At 0.48: spreads cut 67, gutters in tolerance 56 of 62. At 0.49: outline right on 112 (113 by the marks as corrected since); at 0.50 and 0.51: 117, gutters 57. At 0.52 the same on those 149, and on the 155 the set then had: 121, gutters 61 of 66. At 0.53 the same counts, and all 66 marked gutters are cut (64). What counts as the page in a mark: [EVAL_LOOP.md](EVAL_LOOP.md), "Outline and edges". The 37 wrong at 0.49 are
grouped by cause in HISTORY (2026-12-26, "the 39 wrong outlines, by cause").

**The page's rectangle.** The trimmed page is squared by its four sides. Since 0.60 a side that leans more than 5.5° from
the other three (a torn end of a receipt) is not one of them: the page is squared by the three, and the tear is kept as it is
([STAGES.md](STAGES.md), "A torn end is not a side of the rectangle"). A curl can still be fitted as a fold (BACKLOG F31).

**Off, behind switches:** parallax from the other photos (app "Sharpen
creases", CLI `--parallax`), `--mesh-opt` settings. "Start by itself" is off unless
switched on. The guided sweep records photos that flattening does not use by
default.

**Testing.** FlattenKit has unit tests on Linux and macOS (508 passed on Linux
at 0.29). CI builds the app and tours its screens in the simulator, with a
simulated scan. The [evaluation loop](EVAL_LOOP.md) has 156 dev and 112
held-out cases. Its Mac baselines are old (71 dev cases, 33 held-out). HISTORY
records no held-out or phone run for the latest changes (0.23 to 0.29).

**Release.** `main` goes to TestFlight by a half-hourly train. The default
branch is still a session branch, "Allow auto-merge" is off and `main` is not
protected, so the Auto-merge workflow does nothing. Merge by hand.

## Backlog

All open, deferred and half-done work is in [BACKLOG.md](BACKLOG.md). Keep it
there, not here.

The order set for the larger work: make the good / check / retake mark true;
repair the test set and the scores; one paper mask, and the outline by one
score; books as pages and more real resolution; a clean default look.

Decided, and not to be tried again without new evidence (HISTORY.md, 2026-12-24
and 2026-12-25):

- Which way up the print is stays out of the mark: it would catch one miss and
  mark two good pages. Turn the page by the reader instead.
- No measure of the picture's border parts the four edge misses from good
  pages. Mark such pages again by eye before another try.
- `few-readings` stays, and readings are not stacked further.
- A look is judged by the app's reader on the Mac before it ships. Tesseract
  alone does not decide.

## Stop doing

- New special-case outline rules.
- New shape experiments.
- Byte-pinning as a goal.
- Tuning on a mean dominated by one document.
