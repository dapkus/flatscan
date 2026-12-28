# FlatScan: Plan

What is true now, and what comes next. [SPEC.md](SPEC.md) says what the product
should be. [HISTORY.md](HISTORY.md) has what was tried, with numbers.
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
0.54 at this writing. **Phase 0 is complete: go** (owner, 2026-12-15). Much of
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

**Off, behind switches:** parallax from the other photos (app "Sharpen
creases", CLI `--parallax`), `--mesh-opt` settings. "Start by itself" is off unless
switched on. The guided sweep records photos that flattening does not use by
default.

**Not built:** pages split from a spread; HEIC and TIFF; direct Google Drive
sign-in; choosing a page size on export; a quick pass before the fine one.

**Testing.** FlattenKit has unit tests on Linux and macOS (508 passed on Linux
at 0.29). CI builds the app and tours its screens in the simulator, with a
simulated scan. The [evaluation loop](EVAL_LOOP.md) has 156 dev and 112
held-out cases. Its Mac baselines are old (71 dev cases, 33 held-out). HISTORY
records no held-out or phone run for the latest changes (0.23 to 0.29).

**Release.** `main` goes to TestFlight by a half-hourly train. The default
branch is still a session branch, "Allow auto-merge" is off and `main` is not
protected, so the Auto-merge workflow does nothing. Merge by hand.

## Open problems

1. **The outline.** Round things, paper on a 3D object, tented notes, deep
   gutters and curled letters still fail.
2. **The mark is not proven.** At 0.16 a thin outline margin flagged 5 of 25
   wrong outlines. The verdict's other limits are guesses.
3. **Paper is lost at creases** (1.2 to 3.2 mm a crease). Depth rounds off the
   fold.
4. **Crumpled paper** is not flattened well; depth cannot see fine wrinkles.
5. **Page size** is not yet good to the spec's 2%: depth scale, lost folds and
   lifted ends.
6. **Reading** fails on tiny print, blur, handwriting and lines Vision drops.
7. **Light:** cast shadows stay, most of all in open books.
8. **Battery.** The owner finds the app heavy on it, and nothing had been measured. Since 0.54 each capture says what
   it cost (`power`, CAPTURE_FORMAT.md). Next: a few sessions of ten minutes or more off the charger, read with
   `tools/power_report.py`, before anything is changed.
9. **A photo whose lens numbers are not numbers** (HISTORY, 2026-12-28). Since 0.54 it takes the video frame's;
   one whose pose is bad is still dropped and asked for again. Not seen on a phone yet: look for `stillFaults` and `cameraFrom` in new captures, and compare such a
   page with one from a sound photo. Whether a video frame's pose would also do is not measured: `stillFaults` keeps what it
   would have been, and every sound photo's pose can be set beside the depth frames nearest in time.

## Next, in order

**(a) Make the good / check / retake mark true.** Begun in 0.31: the mark is
made from evidence terms, not from any warning ([STAGES.md](STAGES.md), "The
mark from evidence"). On the 126 dev scans marked by eye, false alarms fell
from 41 to 13 and misses stayed at 15. On the 142 now marked, at 0.38: 27 false
alarms, 16 misses; at 0.39 25 and 16, since "outside the photo" asks whether the
page is seen on the photo's border. With six pages marked again on upright
pictures, 0.39 has 27 and 14 and 0.40 has 19 and 14: `outline-close` counts only where
the judge chose the outline (STAGES.md section 7). Two marks that were out of date (152701,
162257: "sideways", upright since 0.39) were made again and are good. At 0.45 the 142 had 80 good marked
good, 19 false alarms, 31 caught and 12 missed. **Now, at 0.45 on 149** (seven open books added): of 104
pages good by eye 83 are marked good and 21 are false alarms (the new two: 212942, 213029); of 45 the eye
doubts 33 are caught and 12 missed. The 12: cast shadow on an open book (4), a fault at the edge (4: 143058,
083143, 170948, 171421), smeared print on a crumpled sheet (2), a soft part (1), and 143837
(1: upside down, wavy squares).

Weighed and not built:

- *Which way up the print is.* It would catch one miss and newly mark two pages the eye calls
  good, so a half turn is not a fault to mark; if it matters, turn the page by the reader instead.
- *What lies along the picture's border* (HISTORY, 2026-12-25, "no better edge term"). No
  measure of ragged paint, table or dark specks parts the four edge misses from good pages:
  pages the eye calls good have the same scraps. Before another try, mark by eye again, side by
  side, the pages with scraps at the edge, and say how much is a fault. Since 0.45 most of the
  scraps are taken out of the picture (`EdgeScraps.swift`; STAGES.md, "The last of the table at the
  edge"): much less is left on 143058 and 171421, little changes on 170948, and 083143 is another fault
  (the paint cuts into the foot). The marks by eye are of the older pictures; make these four
  again. Left: glare brighter than the paper (162312), and grey strips in shade, which stay on
  purpose, since blank paper there looks the same.

- *Dropping `few-readings`, or stacking more readings* (HISTORY, 2026-12-25, "what few readings is
  worth"). Alone it makes 9 of the 21 false alarms, 212942 and 213029 among them, and holds 5 of the 33
  catches, by way of other faults: shadow 2, ragged edge 2, not-paper-kept 1. No form tried kept all 33.
  It can become told-only once terms exist for raggedness under the paint limit and extra material kept.
  Shadow has one since 0.47; with it, told-only gives 12 false alarms for 21 but 31 caught for 36.

Follow-ups from that trial, not done:

- *Wording.* "The phone or the page moved, so one depth reading was used" and "the page may not be quite
  flat" say more than the evidence carries. The check sees that readings disagree, not that something
  moved (on 160524 the phone stayed within 1 mm), and pages made from one reading did not measure clearly
  less flat (test sheets and line bend; not tested on pages that really moved).
- *Open question: the window's check.* `checkPageMotion` needs 8 readings. A window of 4 to 7 round the photo is
  taken unchecked; one of 8 or more is checked, and a near miss drops the page to one reading (windows of 9 to
  14 on 212942, 213029, 155315, 114521). Taking those windows lost catches, so this is not a fix.

**Three more terms since 0.50** (`dark-sides`, `uneven-tone`, `stepped-edge`; STAGES section 7): 85 good marked good, 20 false alarms, 31 caught, 13
missed. That is four caught fewer than at 0.49, whose ragged edges raised warnings of their own. Open: a strip of jacket or of other paper kept along one side
(171328, 123938) and a smear (233545), which no measure tried tells from good pages.

At 0.51: 85, 20, 30, 14. The one no longer caught is 154432: its light is now evened, so `uneven-tone` has nothing to say, and its smear and kept cover have no measure.

At 0.52 the same on the 149. On 155: 86, 23, 32, 14. `page-beyond` marks an outline that leaves more paper beyond a side (STAGES section 7); no dev outline asks for it now. At 0.53 the same.

**Left open at 0.53** (HISTORY, 2026-12-27 and 2026-12-28):

- *083143 and 144909 are still not brought to Letter.* Only three of their sides are seen, and the outline lies 8 to 10 mm out on one. The outline is to be put right, not the paper's limit.
- *084054's cured row stands on a narrow footing.* With its creases a millimetre from where they now are, the row can come out tall again.
- *170948*'s cut is 14.4 mm off, at the far side of the gutter's shade (tolerance 2.4), and *171822*'s 15.8, at another line. *170924* is cut again, 4.2 mm off, and *182010* for the first time, 7.8 off; no print is lost on either.
  Where a page curls over the gutter its edge is only a little sharper than the end of its shade. A straight cut cannot follow the bent creases of 170948 and 170924 either.
- *130903*: a page's outer edge is taken 15 mm in, inside the page block, and the true one is about 40 mm in. It scores enough to be cut at (4.71) but is 0.11 short of being as good as the best, for it pays more for lying far in.
  Taking that price out of the comparison mends it and cuts into a printed photo on 114521. Wanted: a sign that tells the leaves of a block from a page's own surface.
- *190800*: the left page's top outer corner is about 110 px low. The search's outline is about 60 px low there, and the net tilts the top side by the rest.
- *The scorer does not read `"any_turn"`* on the mark of a round item yet.

**Left open at 0.54:** *print bends by the spine of a book* (HISTORY, 2026-12-28; measured by `tools/straight_rule.py`). Depth reads the dive into the spine too shallow, and print guides stop 8 to 20 mm short of it.
Keeping a line's end strips straightens the rules (median 0.54 to 0.43 mm or better) but loses outlines and gutters, because the search for the sides and the choice of the gutter's line jump when the net moves a millimetre or two.
A second try (HISTORY, same day, "why pages are lost") settles most of it: both ends kept, both places of a side weighed at their best, `sharpWeight` 15 give 0.39 mm, 11 pages over 1 mm for 26, and no outline lost.
It still loses one gutter (120419), bends two rules more, and turns the evening of the light on 154432 and 114130. Next: hold the crease of a book straight in the net, and make the light's panels steady; then keep the ends.
A model of what depth reads in a valley is the other way in.

**A cast shadow has a term since 0.47** (`cast-shadow`; HISTORY, 2026-12-25, "a shadow lying across an open book"): on
the 149, 83 good marked good, 21 false alarms, 36 caught, 9 missed. The three it adds (171935, 172105, 172214) are one book in one
sitting, so scan other books under other light, with and without a hand's shadow, and mark them by eye. It reads only spreads cut at their
gutter (182010 is not), and the gutter's own shade (114405) still has no measure. Then check on held-out, once it has marks by eye.

**(b) Repair the test set and what the evaluation scores.** Weigh results by
the two uses above. Books are 77 of the 156 dev cases. Report by group and by
document, so that no one kind or document carries the mean. Refresh the Mac
baselines. Score what the person gets: the app's own reader, the pictures by
eye, the outline against its marks.
The gutter marks were a percent of an earlier build's picture width, so the score was biased against any change of
page width. Built (HISTORY, 2026-12-25, "the gutter score belongs to the scan"): a mark is two places on the crease in
the untouched photo, the analyser says where its cut falls there, and the miss is in millimetres on the page
([EVAL_LOOP.md](EVAL_LOOP.md), "The gutter"). The 62 dev marks are converted, looked at on the photo by the Mac session, and filed
(captures 9e8533d); eleven were made again by eye. Where the left page overhangs, the crease is at that page's visible
edge. Main 52eefc7 had 45 of 62. **Since 0.48: 56 of 62** (55 with each document left out). Left: 170948 (14.2 mm), 171822 (5.9), 172012 (5.2), 170924 (4.1), 121952 (4.0),
and 182010, not cut. Nine outline marks named the wrong photo and had loose corners; made again by eye (captures 3bd11d4), outline
right on 110 of 149 (111 by the loose marks).
Outline marks are places in the photo already; the raggedness numbers have no marks.
Nine outline marks name another photo of the burst than the one flattened, and the tool does not check it: to be looked at.

**(c) One paper mask, and finish the outline by one score.** Replace the many
readings of "is this paper" with one. Then let the judge choose for more
classes, switching each old rule off as it does ([STAGES.md](STAGES.md)
sections 4 and 6). Blockers: the surface fit does worse with a better outline
on two curled letters; no second try after a wrong first pick.
Done at 0.33: the judge weighs everything the search formed where the rules are
not sure. Done at 0.34: a side the fine net would move is held where the judge's
side terms say plainly less for it (93 of 126 right; 92 with the lead chosen
with documents left out). Left: the judge everywhere costs four right outlines
that the rules hold; so does the judge where the rules' sides bow (six), and
placing sides among the pool's twins (eight); the straight-edge proposer
doubles the page search's time (its own forming and weighing of outlines, not
the reading of the edges, which is now made once). Done at 0.49: a side does not move over a step up. Done at 0.50: the paper's
edge is read from the photo itself (it lay about 2 mm out on the table), and what stands out past the edge is asked by one score whether it is the sheet (117 right). Next, by
the count of causes (HISTORY, 2026-12-26): a dust jacket's flap taken for the page (six,
the right outline is in the pool and loses narrowly) and the head of a raised page block (seven).

**(d) Books as pages, and more real resolution.** Built at 0.35: an open book
is cut at its gutter into two pages (`Stages/SplitSpread.swift`; STAGES.md,
"Books as pages"). Since 0.48 the cut follows the line that runs from head to tail:
of 62 marked dev spreads 61 are cut, 56 at the marked gutter (60 and 55 with each document left out), and none of 76 other pages. Each
page is a page of the document with its own text, verdict and looks; "Join
pages" shows the spread whole again. The picture's details now say what the
photo gave (books about 225 DPI, drawn at 240; sheets about 260, drawn at
294). The app's reader (Vision, Mac) reads the 18 cut books better as pages:
misread 2.6 % to 0.9, out of order 7.0 to 2.4. Tesseract does not (8.5 %
whole, 10.5 as pages: one page read alone loses its print to that reader's
single threshold; see HISTORY.md). Since 0.42 a
page also ends at its own outer edge, not at the page block or the cover beyond
it (STAGES.md, "The outer edge of a page"); the outline and the whole picture
still take in the whole book. Left: where a page curls over the gutter, the far side of the
shade it throws is a stronger line than its own edge, and the cut goes there (four dev scans); a cut that
bends with the crease; the page's shape at the gutter is
still the depth's, not the print lines'; the two pages keep the gutter's
shadow; more photo pixels on each page.

**(e) A clean default look.** Not reached: the default is Original. Tried
twice, in 0.32 and after 0.40 (HISTORY, "a new curve for Clean colour, not
shipped"). By Tesseract, Clean read the test sheets worse because its tone
curve is steeper than the photo just under paper white and deepens the paper's
grain. A curve without that fault read better than Original by Tesseract on
every kind, but the app's own reader (Vision, on the Mac) read numbers worse
with it on sheets and mail, so it was withdrawn. The rule learnt: a look is
judged by the app's reader on the Mac before it ships; Tesseract alone does not
decide. Open, in order:

1. Clean, old curve and new, whitens pale parts of photographs and pale tints
   (with the old curve 41.9, 12.7 and 22.4 % of Original's ink on three dev
   pages). This is content lost, so it is the first thing to fix. Shipped in
   0.41 (HISTORY) after the Mac's check: with the new estimate 29.5, 4.8 and
   16.7 %; no text lost by eye; Vision level on books and sheets. Mail by
   Vision: numbers read 93.4 to 91.7 % by document, all from one page (094807)
   that is unstable from run to run (spread 16) on a picture that looks the
   same; order 2.2 to 2.4 % from one page (201103). Left: a pale hatched disc
   (094301) and part of a lilac panel (100333) are still too faint; a light
   cream veil is new at the top edge and gutter of 114130; 094807's unstable
   numbers.
2. Why Vision reads numbers worse as the paper gets whiter and the ink darker.
3. A yellow cast in gutter shadow, and hard shadows that are not lifted.

**Later:**

- **Layout stage** between flattening and reading: regions with a kind and an
  order; one block when unsure. PR 86 (Apple's reader beside ours) feeds it.
- **Book mode on a stand:** phone still, page turns seen, hands ignored.
- **Two-lens parallax** on a stand, for gutter and fold lengths.
- **Markdown export from the layout stage.** Today's Markdown comes from a
  geometry-only reader that is not tuned.
- **Motion polish.**
- **The live outline, next.** 0.36 follows one outline over time; 0.38 makes
  the spread of two pages Vision gave apart (HISTORY). Left: one corner of a
  page wanders; the drawing of a thick book that is followed often cuts a
  corner off it (since 0.43 "Move closer" no longer depends on that, but what
  is shown does; since 0.46 a new outline keeps the drawings of it already seen,
  and one page of a spread has the spread's span); "Move closer" is still said
  falsely, by the marks, on 185528 (0.7 s), 121334 (0.9), 160637 (0.8), 121134
  (0.4) and 160221 (0.1): on the first three the drawings are mostly up to 0.05
  of the view narrower than the mark; follow
  the outline in the room (the log keeps the pose and world corners from
  0.36); replay which shapes pass (needs depth in the log).
- **Real cast shadows:** tell a shadow from grey print by colour, grain or
  depth.
- **Small or non-paper objects** (the owner; say a round coaster, dev case
  100957): box the object and correct perspective when depth shows the camera
  tilted, never at the cost of rectangular documents. Manual capture is
  acceptable. Not a core use.
- **Inbox for agents** (the owner's idea, 2026-12-22; recorded, not to be acted
  on yet). An option to sync final scans to a place agents can read, to route
  them to an archive, extract context and act on them. Leaning: a Google Drive
  folder. Two files a document, one name: a searchable PDF (the archive) and a
  Markdown file (text in reading order under a short header: scan time, page
  count, PDF name, pages marked "check", pages saved as Plain or Photo without
  text, app version). The inbox is append-only and agents keep their own
  ledger, since a Drive connector may refuse to move or rename files it did not
  create. Open: the Files picker or the Drive API with sign-in (access only to
  files the app creates); fallback, iCloud by way of the Mac. Needs Markdown
  export first.

## Stop doing

- New special-case outline rules.
- New shape experiments.
- Byte-pinning as a goal.
- Tuning on a mean dominated by one document.
