# The evaluation loop

One command scores a build of FlattenKit on a fixed set of captures and prints a table.
Think of it as a bathroom scale: step on before a change, step on after, read the difference.

```bash
tools/eval_loop.py --captures ~/flatscan-captures
```

## What it does

1. **Unpacks** each capture once (best photo and the depth readings) into a cache. A variant
   that compares a capture's photos (`--parallax`) gets every photo, from a cache of its own
   (`cache-photos`); on a Mac every photo is always kept. Check the run's
   `log.txt` for its `parallax:` line before trusting a number from such a variant.
2. **Builds** the analyser from this checkout, in Docker (`swift:6.0-noble`). The binary is kept
   under a name made from the contents of `Packages/FlattenKit`, so an unchanged kit is not
   rebuilt and an edited one always is, committed or not.
3. **Runs** it on each capture as the app does: best photo, net flattening, 300 dpi, 10 megapixel
   cap, default shading (`--lean --mesh --dpi 300 --max-pixels 10000000`).
4. **Scores** the flattened page and prints two lines, one for each use of the scanner (below), a
   table by page condition, and under it the app's verdict, outline and edges, time, and the means
   by document.

Four cases run at once (`--jobs`). Runs of a build are cached: a second run of the same build and
flags is nearly free; `--fresh` forces a rerun.

## Needs

Python 3 with numpy, Pillow and OpenCV (4.7 or later, with `aruco`); `tesseract`; Docker, running.
The private captures repository, checked out, passed as `--captures`.

## Common runs

```bash
tools/eval_loop.py --captures DIR --set quick                 # ten cases, a few minutes
```

```bash
tools/eval_loop.py --captures DIR --save-baseline mybase      # keep this result
```

```bash
tools/eval_loop.py --captures DIR --against db5f558           # compare with a kept result
```

```bash
tools/eval_loop.py --captures DIR --variant "--no-polish" --against db5f558
tools/eval_loop.py --captures DIR --propose-documents    # which scans are one document: a first guess
tools/eval_loop.py --captures DIR --given-outline        # each case gets its marked outline as the person's own
```

```bash
tools/eval_loop.py --captures DIR --given-outline --against mybase     # a stage given its true answer: what the finder costs
tools/eval_loop.py --captures DIR --no-net --against mybase            # a stage switched off (never what the app does)
tools/error_budget.py figures OUT/results/latest.json                  # every headline figure with a 90 % interval, by document
tools/error_budget.py compare PLAIN.json outline=GIVEN.json --kinds    # what a substitution moves, with the interval of the change
tools/error_budget.py same A.json B.json                               # two runs of one build: every case that differs
tools/error_budget.py thresholds OUT/results/latest.json               # "outline right" at 90, 93, 95 and 97 %
tools/depth_ladder.py --captures DIR --out OUT --like GIVEN.json --result NODEPTH.json   # a page flattened with no depth at all
tools/error_budget.py ladder NODEPTH.json PLANE.json GIVEN.json        # what depth buys, rung by rung
```

These are how `docs/ERROR_BUDGET.md` was made: where the loss is, stage by stage, and how small a change the
set can show.

```bash
tools/eval_loop.py --captures DIR --cases 142125,083612       # named cases (endings will do)
```

Other flags: `--repo DIR` builds another checkout's kit; `--summary` prints group means only; `--no-app-reader` skips the app's reader on a Mac;
`--out DIR` moves the caches, results and baselines; `--rebuild` forces a build.

## The sets

- `dev` (default, 160 cases): every printed test sheet not held out (including the build-50
  sweep scans, groups `thirds-sweep` and `crumpled-sweep`), and the real scans listed in `MAIL`:
  flat, curled and zigzag mail, receipts, handwriting, and the groups `on-object` (paper on a 3D
  object), `booklet`, `book` (open books, thick and thin) and `small` (cards, notes, a coaster).
- `quick`: ten dev cases, one or two per condition. For a fast look while working.
- `heldout` (112 cases): every second capture of each test sheet, and the real scans listed in
  `MAIL_HELDOUT`. **For final checks only.** Do not tune on it, and do not look at its pictures
  to decide what to build. Run it once a change is finished, and report it apart from dev.
- `all`: both.

The test sheets' list comes from the private repository's `cases/INDEX.md` (sheet letter and
held-out mark); their page condition comes from when the sheet was scanned. The real scans are
named in `MAIL` and `MAIL_HELDOUT` in `tools/eval_loop.py`.

## The numbers

Sheets A and C carry printed points whose true places are known. Sheets B, D and the mail are
text.

| Column | Meaning | Good |
|---|---|---|
| `sim` | RMS distance, mm, of printed points from their true places, after sliding, turning and scaling the page as a whole. The honest "is it flat" number. | low |
| `hom` | The same, but a tilt of the whole page is also forgiven. | low |
| `local30` | The same within any 30 mm patch: wobble and steps, not slow drift. | low |
| `p95` | The worst twentieth of points (sheet C). | low |
| `found` | Corners read on sheet A, of 432. Fewer means blur or a damaged picture. A change under 4 is noise. | high |
| `step` | Sheet A's largest jump in placement error across a fold, mm. | low |
| `cer` | Share of the reference's characters Tesseract misread, %, mean of five readings; `±` is their spread. | low |
| `pcer` | As `cer`, with the picture's two halves read alone as well as the whole: each reference line is looked for in all three readings (full size, read once). Where the reader's layout of the whole page drops a column or one page of a spread, `cer` jumps by tens of points and `pcer` does not; where the picture itself is harder to read, both rise. | low |
| `key` | Share of the number-bearing words (amounts, dates, IDs) read exactly, %. | high |
| `bend` | RMS distance, mm, of text lines from straight, by the analyser's own line scorer. | low |
| `ovl` | The outline taken against the page marked by eye, in the photo: area shared over area covered by either, %. 95 or more is right. | high |
| `bg` | Background kept: share of the outline's area that is not page, %. | low |
| `cut` | Content cut: share of the page's area outside the outline, %. | low |
| `rag` | How far the finished picture's worst side strays from a straight line, mm RMS. | low |
| `sec` | The analyser's own time for the case, seconds. Several run at once, so it is rough. | low |
| `phone` | The phone's own time for that scan, seconds, from the `flatten.json` it sent. | low |
| `app` | The app's verdict: `good`, `check` or `retake`. | |
| `eye` | The mark made by eye: `good`, `look`, `poor` or `unsure`. | |
| `page` | The outline found, mm, and the paper size it was snapped to, if any. | |

Flags, in capitals at the end of a row:

- `NO-PAGE`: the outline was not found. `NO-NET`: the net did not run. `CRASHED`, `NO-PICTURE`.
- `NOT-SCORED`: the sheet's points could not be read at all.
- `CORNERS<90%`: fewer than nine in ten of sheet A's corners were read.
- `SIZE-OFF-n%`: the outline is more than 5 % from Letter (test sheets only).
- `SCALE-x`: the page came out at the wrong size by more than 2 %.
- `CER>10`, `VCER>10` (the app reader's), `UNREAD`: reading is poor, or almost nothing was read.

A case that is not scored is left out of its group's mean, so read the mean with the flag count.

Sheet D has no reference, so it shows `bend` only. Its reading proxies (`good`, `conf`) are in
the JSON.

## The two lines at the top

The scanner has two uses: recovering a document's text, and keeping a good picture of a document that
is then thrown away. The summary starts with one line for each, and they are never added up:

- `text`: the reading measures (`cer`, `key`, `ocer`, and on a Mac `vcer`, `vkey`, `vocer`), as means
  over the pages that have a reference.
- `image`: on how many marked pages the outline is right, background kept, content cut, raggedness
  (median and worst: a mean hides the one page that lost its edge), and the marks made by eye.
  `rag` is read on the whole picture; `prag` (scorer 12) is the same measure on the outer sides of the two pages cut
  from a spread, which are what the person gets.

The flatness of the test sheets (`sim` and the rest) stays in the table. Flattening a wholly blank
sheet is not a use, and nothing scores it.

## The app's verdict

The verdict is not a field of `flatten.json`: the app works it out each time it reads the file
(`FlattenSummary.verdict`). `tools/app_verdict` is a small program that links the kit being scored and
asks it the same question, so the column is the app's own answer and not a copy of its rule. The table
gives its counts by kind.

Since 0.31 the verdict is made from evidence terms (`PageEvidence.swift`; [STAGES.md](STAGES.md)
section 7): each term is found or not, and is `retake`, `check` or `told`. The tool prints them too
(`terms`: name and role), and a table "by evidence term" counts, for each, the pages it was found on
and how the eye judged those. That table is the place to see whether a term earns its role. A term
found on eye-good pages as often as on doubted ones should be `told`.

Where a case has a mark made by eye (`cases/<case>/eye_mark.json`: `mark`, `tags`), the two are set
against each other: a **hit** is a page both doubt, a **false alarm** one the app doubts and the eye calls
good, a **miss** one the app calls good and the eye does not, **quiet** good by both. `unsure` and pages
with no mark are not scored. A last table counts each sentence the app lists in Details, how often it
was the one the verdict was made from, and how the eye judged those pages.

Dev, 142 marked scans: 0.38 gives 33 hits, 27 false alarms, 16 misses, 66 good by both; 0.39 gives 33, 25, 16
and 68. With six pages marked again on upright pictures, 0.39 gives 31, 27, 14 and 70, and 0.40 gives 31, 19, 14 and 78.
Dev, 126 marked scans: 0.30 gave 32 hits, 41 false alarms, 15 misses, 38 good by both; 0.31 gives
32, 13, 15 and 66. Do not tune a limit to move single pages: score a change of rule leaving each
document out in turn (`cases/documents.json`), as STAGES.md section 7 does, and never against
held-out, which has no marks by eye. The marks belong to the pictures of the kit named in them:
after a change that moves pictures, mark those pages again before trusting this table.

## Outline and edges

`ovl`, `bg` and `cut` compare two four-cornered shapes **in the photo**: `pageCorners` of `flatten.json`
and the page marked in `outline_truth.json`, by the overlap of `tools/outline_judge.py`. They are not
measured in the finished picture, because `flatten.json` does not record how the photo's points map to
it. The mark is the photo's and no build's, so a change of the picture's size does not move it. So they do not see what happens after the outline: the trim, which moves each side by up to about a
centimetre and paints what it takes for table white, or a curled corner kept past the outline. Nor do
they see the bend of a curled page's side, since the mark is four corners. The photo's area
is not quite the paper's: a far edge counts for a little less than a near one. A page not found has no
outline to compare; it is listed apart and is in no median (it counts as wrong in the `image` line).

`rag` is measured in the finished picture. At every millimetre along each side, find where paper starts:
past the flat colour painted outside the page, and past anything more than 45 levels darker than the
page's paper, up to 15 mm in. Fit a straight line through those places; `rag` is the RMS distance from it,
on the worst of the four sides. A side where paper is met on fewer than three quarters of the stations
(a photo or a cover printed to its edge) is not measured. It counts a smooth bow and a jagged tear alike,
takes deep shadow in a crumple at the border for table, and does not see a straight but wrong cut.
On the dev set of 22 December the pages tagged `ragged-edge` by eye had a median of 1.9 mm and the others 1.2:
it goes the eye's way, but one page's number does not settle it.

**What is the page: the rule for an outline mark.** Every mark in `outline_truth.json` is made by it.

1. The page is the one sheet that faces the camera, out to its own edge. A head or a corner that is raised or curled is still page.
2. What lies under or beside it is not page: a fanned block of other leaves, a cover, a jacket.
3. On a spiral-bound book the margin with the holes counts; the coils beyond the paper's edge do not.
4. A corner that is rounded, dog-eared or hidden is marked where its two edges would meet.
5. A round item has no turn of its own. Its mark carries `"any_turn": true`, and it is counted apart until the scorer learns to read
   that key (it does not yet: such an item still counts in the numbers above).

By these marks the outline is right on 113 of the 149 dev scans at 0.49 and on 117 at 0.50 to 0.52. On the 155 the set then had, it is 120 at 0.51 and 121 at 0.52 and 0.53. With 193250 (a book) added, 122 of 156 at 0.54. With two more books (211149, 211207), 123 of 158 at 0.56.

## The gutter

Where a case has a gutter marked by eye (`cases/<case>/gutter_truth.json`), the cut of its spread is set against it
(`gutter_mark` in the row; `page_scores.gutter_scores`), and the `image` line counts the cuts within tolerance. A marked
spread that was not cut, or was cut the other way, is a miss. No flag is raised. FlattenKit never reads the file.

**The mark is made on the photo**, so it belongs to the scan and to no build:

```json
{"photo": "image_0003.jpg", "width": 4032, "height": 3024,
 "points": [[2101.4, 452.0], [2166.9, 2489.3]],
 "tol_mm": 2.4,
 "note": "marked by eye on the photo",
 "previous": {"top_pct": 52.9, "bottom_pct": 53.2, "tol_pct": 1.0}}
```

- `photo`: the still that is flattened, `bestStillIndex` in the capture's `capture.json`. Another photo of the burst was taken from another place, and a mark on
  it is not read.
- `points`: two places on the crease, near its two ends, in pixels of that file as it is stored: not turned, cropped or scaled; x to the
  right, y down, from the top left. Either order. Put them on the paper, some 5 % of the crease in from each end: past the paper the photo shows the table, which lies
  deeper. Where one page curls over the crease, mark the line at which the two pages meet in the photo.
- `tol_mm`: how far off a cut is as good, in millimetres on the page (2.4 when it is left out). More where the crease has no one place:
  a spiral binding, a gutter lost in shade.
- `previous`: the mark this one replaced, if any.

**The score.** For a spread it cuts, the analyser also writes `cut-in-photo.json` (`FlattenEval/CutInPhoto.swift`; the app does not have it): a grid on
the page round the cut, 33 rows from end to end and every 2 mm to 50 mm on either side (`acrossMM`), with the place of each node in the photo (`places`),
taken there through the same layout, net and camera the picture was made with. The tool reads the grid backwards, from each marked place in the photo to
its place on the page: `ends` is how far it lies from the cut, in mm, positive towards the second page (right, or lower, in the photo as stored),
and `off` the larger of the two. The width of the picture and which way up it was saved do not come into it. A build's own scale does, and its
shape of the paper by the gutter: a millimetre is that build's millimetre. So on a cut far off the crease the number itself differs from build to build; on a cut near it,
hardly. The straightening of sides and of print lines, after the net, is left out of the grid; the first does not reach across a gutter.

**The tolerance.** The older marks allow 0.6 % of the picture's width. The 62 marked pictures are 320 to 480 mm wide, median 394.5:
0.6 % of that is 0.006 x 394.5 = 2.37, so 2.4 mm. The wider ones are turned the same way: 1.0 % is 3.9 mm, 1.5 % 5.9, 1.8 % 7.1, 2.0 % 7.9.

**The older mark** is a percent of one build's picture: of its width at the top and bottom rows (`top_pct`, `bottom_pct`), or, for a spread that lies
sideways (`axis` "y"), of its height at the left and right columns (`left_pct`, `right_pct`), with `tol_pct`. It is still read, in percent, where the file has no `points`, and from `previous` where the build
scored is older than `cut-in-photo.json` (`--repo`). It is biased: when the picture gains a centimetre on one side, every percent moves, and a cut still
on the crease counts as a miss. A mark made on a picture as the tool saves it since scorer 11 should say how that picture stood: `"turns"`, the `stood` of
its row. Without it the mark is read on the unturned picture or, where only that has the mark's axis, on the picture as saved. Do not make new ones.

`prag` and `rag` have no marks: they are read from the finished picture alone. The marks by eye (`eye_mark.json`) are of one kit's picture and say so.

## Which way up

The kit's picture lies as the sensor has the photo. The phone saves it turned one quarter clockwise, for a phone
held upright, and further if its reader finds the print another way up. The tool's pictures lay as the kit's until
scorer 11, so mail and forms lay on their side, some books were upside down (five on dev by the phone's record), and the two pages of a book on its
side came in the other order. Now the tool saves what the phone saves: it takes the turn the phone recorded for
that scan (`quarterTurnsClockwise` in the `flatten.json` inside the capture; one turn where the phone sent none:
130929 on dev) and passes it to `flatscan-analyze --turns`. The turning, the numbers with it and the cut into pages are
one call in FlattenKit (`FlattenResult.saved(quarterTurnsClockwise:)`), which the app uses too. The row's `stood` is
the turn. The pixels are the same, only turned; Tesseract's own rotation (`turn`) is counted from the picture as
saved, and a baseline from before is carried over. Finding the way up needs the phone's reader, so a new scan
without a phone's `flatten.json` is not righted here. Eye marks tagged `upside-down` before scorer 11 are of the
tool's picture, not the phone's.

## By document

Several captures are one sheet scanned again. Five scans of one letter should not count five times, so the
summary gives each mean twice: over captures, and over documents (a document counts once, by the mean of its
captures). A test sheet in one condition is one document.

Which scans belong together is in a private file, `documents.json`: `{"documents": {case: id}}`. The loop
looks for `--documents FILE`, then `cases/documents.json` in the captures repository, then `documents.json`
in `--out`. A case it does not name is a document of its own.
`tools/eval_loop.py --captures DIR --propose-documents` writes a first proposal to `--out`, for dev, from
capture times and kinds only: loose paper of one kind scanned again within 90 seconds is taken for the same
sheet. Those are guesses, and the ids under `check` want a person's eye. Books, booklets, cards and objects
are left one scan each.

## Comparing

`--against NAME` adds a `vs base` line under each case that changed, and under each group mean:
`✓` better, `✗` worse, `·` within noise.

What counts as a change:

- Geometry and line bend: more than 0.03 mm (0.06 for `p95`, 0.3 for `step`). The analyser gives the same answer
  each run, so these have no noise of their own.
- `cer`, `key`: more than twice the standard error of the two five-reading means, and at least
  0.3 points of `cer` or 1.5 of `key`. One reading of a receipt is worth ±5 points; five tame it.
- `ovl`, `bg`, `cut`: more than 0.5 points. `rag`: more than 0.1 mm.
- `phone` is never judged: it is the time of whatever build made the scan.
- `sec`: shown when it moves by more than a quarter and a second, but never judged: the
  machine's load moves it. Time a build on a quiet machine if time is the point.
- A new flag makes a case worse whatever the numbers say.

Reading scores come from Tesseract, not the Apple engine the app uses. Compare them only with
other Tesseract scores.

Which way up Tesseract reads a page is judged on a small copy, and for pages it reads poorly
(handwriting) the four turns score close together, so a tiny change in the flattened picture could
flip a case from one turn to another and swing `cer` by tens of points. With `--against`, a case is
therefore read at the baseline's turn (kept in its `turn`), unless another turn scores more than
twice as well on that page. When that happens the row gets a `turn` line, `cer` and `key` are not
compared for it (and it is left out of the group's reading delta), and it is not counted as a loss.
A run without a baseline picks as before. A cached run is reused only for the same baseline turn.
Check it with `tools/eval_loop.py --captures DIR --selfcheck`: three cases are flattened and read twice
from scratch and must give the same turn and reading numbers (needs Docker and tesseract). The Mac
reader (`vcer`, `vkey`) picks its own turn and is unchanged.

## Ink lost by each look (part built; sheet D's score still a proposal)

**Built (0.32).** `flatscan-analyze --look clean|greyscale|blackAndWhite` makes a look by the call the app
makes: with `--lean` the pictures of the run are written in that look (so
`tools/eval_loop.py --variant "--look clean" --against NAME` scores how the look reads), and with
`--picture file --dpi n --out file.ppm` it is applied to one picture. `tools/look_scores.py` measures a
look on the flattened pictures of a dev run, with no sheet and no truth: how even the paper is before and
after, how much shade is left, faint strokes (4 to 15 % under their paper, 1.5 mm long or more) that went
weaker or were lost, bare paper that gained marks, colour kept, by kind of page, for the pages tagged
`shadow` or `dark` by eye, and by document. Its limits are in its head: on real pages most "faint strokes"
it finds are grain, show-through and crease relief, so `gone` is an upper limit and not a count of lost
ink; a wide pale mark cannot be told from shade by brightness. The drawn pages of `PaperLightTests` and
`PageLookTests` are where faint strokes, a highlight, a photo, a wide grey box and a pale tint are known
and must survive. What follows, the score on sheet D, is not built.

**Washout.** The column `washed` is the share of the picture's ink that the look turns white, in percent. Ink is a
pixel darker than 0.9 of the page's paper level (the 80th percentile of brightness), or one whose strongest and weakest
channels lie more than 40 grey levels apart. White is every channel at 240 or more. The report names the twenty pages with
the most, and with `--before FILE` (the `--json` of an earlier run) each page's figure before and now and how many went up
or down. It is a measure of change, not of fault: shade on bare paper counts as ink too, and turning that white is the
look's work, so a shaded page of text scores high and is right. Compare a page with itself, then look at it. Both builds
need a scored Original run in OUT; without one the tool flattens the pages itself and the two are not the same pictures.


The loop scores the flattened page as it comes out. What a person keeps may be one of the looks (Clean,
Greyscale, Black & white: `PageLook.swift`), and a look is where faint ink would be lost. Sheet D is
printed to show it: a ladder of text from black down to faint ink, a wedge of eleven grey steps, and a
continuous ramp, at places known from `layout-sheetD.json`.

**Score.** Per look, on the same flattened picture, with the untouched page beside it:

- *Ink kept*: for each wedge step, its contrast with the bare paper next to it, over the same contrast
  before the look. The score is the faintest printed step that still stands clear of the paper (by 2 L* and by
  twice the paper's own noise, so that amplified grain does not count as ink).
- *Ramp*: the ink level at which the ramp first leaves paper white, and the share of it that still falls.
  Black & white is meant to end the ramp early at its dark end; only the faint end counts against it.
- *Faint text*: the faintest line of the ladder still read, before and after.
- *Ink made up*: the share of bare paper darker than 2 L* after the look (grain, show-through).

A look fails if it loses a step or a line that the page before it shows. The numbers are given per look
and never averaged over them. Large grey patches are not strokes, and Black & white leaves wide areas in
grey by design, so the text ladder decides for that look and the wedge only informs.

**What would need to exist.**

1. A way to run a look from the command line: the kit has the code, the analyser has no flag for it (say
   `--look clean|greyscale|blackAndWhite`, writing one more picture). It must be the call the app makes,
   at the same size.
2. The sheet placed without the Mac's reader. `score_d.py` finds its place from the lines the app's
   reader reads; on Linux the same fit could use Tesseract's line boxes. Place it once on the untouched page
   and use that place for every look, so that a look cannot move its own yardstick.
3. A thin-stroke target. The wedge and the ramp are wide patches; the only faint strokes are the text ladder.
   Hairlines at known ink levels on the next printed sheet would measure pencil-like marks directly.
4. A ceiling: what the photo itself still shows of each step, so that ink the camera never saw is not
   charged to the look.

## Shade the tone step adds

`tools/shade_added.py --captures DIR --out OUT [--set dev | --cases 233141,161909] [--json FILE]`
flattens each case with and without `--no-shading` (the same build, so the same geometry) and
gives one line per case, in % of the paper cells: `added` (paper the photo lit evenly that the
step left more than 4 % darker than the paper within 30 mm), `lit` (the same, lighter),
`removed`, `left` and `left8` (shadow of the photo still there at more than 4 % and 8 %), and
how uneven the paper is before and after. It reuses an eval run of the same build and refuses
held-out cases. `--maps DIR` writes a light map per case; these show private pages.

## Drawn pages

Six pages that the kit's own generator draws, so their truth is known and nothing is private: flat, folded in three,
curled, an open book, uneven light, and one off the photo's edge. CI runs them on every pull request
(`flattenkit-linux`). By hand, from the repository's root:

```bash
(cd Packages/FlattenKit && FLATSCAN_DRAWN=/tmp/drawn swift test -c release -Xswiftc -enable-testing --filter DrawnPagesTests)
python3 tools/drawn_scores.py /tmp/drawn
```

`DrawnPagesTests` draws and flattens them with the app's preset (without `FLATSCAN_DRAWN` it is skipped; `FLATSCAN_DRAWN_ONLY=book`
makes one). `tools/drawn_scores.py` scores them with the yardsticks used here, prints a table, and fails if a page is outside a
limit or has no result. The limits are at the top of that file, each with what was measured and the margin. **A change that
must move one says why in its pull request.** They are set wide enough for other noise and another shake of the hand, so
a figure can get worse and still pass: look at the table too.

This guards the main path. It is no stand-in for real paper: only the dev set says whether a change is good.

## The reader in CI

`tools/reader_check.py READER` has the app's own reader read test sheet B and a made-up page of two columns, each lying all four
ways, and fails if more than 2 % of the characters are misread, if the order is more than 4 % off, or if the turn is wrong. CI
runs it in `flattenkit-macos`, with the table in the summary. On a Mac, READER is the `app_reader-*` that an eval run leaves in
`bin/` under `--out`; it needs `pip install pypdfium2==5.16.1` beside the usual packages. Clean print only: how well real pages read is `vcer`
of the dev set.

## Truth from outside

`tools/reference_set` scores a picture against a flatbed scan of the same printed sheet, for FlatScan and other apps alike.
What to print and scan is in [REFERENCE_SET.md](REFERENCE_SET.md). It is apart from this loop's sets and never tuned on.

## Recording a run

A run of the whole dev set, as the app flattens, can be kept as numbers in `tools/verified`. Each build's report
shows the record of its kit ([VERIFICATION.md](VERIFICATION.md), section 5). Do it on the pull request, before merging a change to
`Packages/FlattenKit/Sources` or to the reader; late is better than never.

On the Mac, in a checkout of the commit to be scored, with the captures up to date:

```bash
git -C ~/flatscan-captures pull
python3 -m venv .venv
.venv/bin/pip install numpy==2.5.3 opencv-python-headless==5.1.0.95 pillow==13.0.0
.venv/bin/python tools/eval_loop.py --captures ~/flatscan-captures --set dev --summary
.venv/bin/python tools/record_eval.py ~/Library/Caches/flatscan-evalloop/results/latest.json
.venv/bin/python tools/test_record_eval.py
git add tools/verified
```

Commit and merge that one file, `tools/verified/<kit key>-mac.json`. On Linux the same, with `--no-app-reader` and your `--out`; the file ends in
`-linux.json`. `latest.json` is the last run made, so record before running anything else.

- **Set against an earlier kit.** Score that kit first and keep it (`--save-baseline NAME`, with `--repo DIR` for another checkout), then add
  `--against NAME` to the run to be recorded. The record then also says how many pictures changed (scans whose pictures are not the
  same bytes, while both runs' pictures are still in `--out`) and which cases got worse: by the rule under "Comparing", or a gutter lost.
- **`--repo DIR`** on `record_eval.py` names the checkout that was scored, if it is another. The kit there must be the one scored, or nothing is written.
- **What it holds** is the list `FIELDS` in `tools/record_eval.py`: counts, measures, keys and case numbers. Anything else is refused, on writing, by CI, and
  by the report. The case numbers with a wrong outline or gutter are there so that two records alone show what was lost.
- Runs with a variant, of some cases only, or of held-out are not recorded.
- **Before merging**, read it: a crash, or a lost outline or gutter that the pull request does not explain, stops the merge. No check in CI does this.

## Where things go

Under `--out` (outside this repository; the default is a scratch folder):

- `cache/` unpacked captures, `bin/` analysers by kit hash, `build/` the Swift build folder
- `runs/<kit>[-variant]/<case>/` `flattened.jpg` to look at, `flatten.json` (its keys `confidenceCuts` and `folds` are the stage records, see `docs/STAGES.md`, "As built"; `outlineScore` and `outlineMargin` are the one judge's, section 6 there; `tone` is what the light evening did), `log.txt`, `result.json`
- for a book cut at its gutter, `flattened-page1.jpg`, `flattened-page2.jpg` and `flatten-page1.json`, `flatten-page2.json` beside them. The reading
  scores (`cer`, `pcer`, `ocer`, `key`) are then of the two pages, each read alone and in reading order (the turn is judged on the whole);
  the row holds `pages` (2), `gutter` (% of the width, at each end) and `app_pages` (the app's verdict of each page). `flatscan-analyze
  --spread-log` also writes `spread.json`: every candidate gutter with its evidence, for fitting the weights. `cut-in-photo.json` is where the
  cut falls in the photo ("The gutter")
- `results/` every run's table and JSON, and `latest.json`
- `baselines/NAME.json`

Results name private captures and the pictures show them. Keep them out of this repository.

## Even rows, level columns

`tools/evenness.py --captures DIR main=OUT/runs/KEY1 new=OUT/runs/KEY2` looks at every dev sheet that is not a book for the faults a net can
make at a fold and that no other score sees: a row taller (`tall`) or flatter (`short`) than the page's others, and a right-hand side that hangs lower
than the left (`hang`, mm). It needs no reference, prints the worst five on each build, and with `--moved` the five that got worse and better.
Run it whenever the net, the folds or the sides change. It says where to look: a page of several fonts, or one that lies crooked, scores high too.

`python3 tools/test_page_scores.py` tests the outline, raggedness, verdict, term, evenness and document measures on
made-up input.

## Printed rules on a book's page

A printer's rule is straight, so what bend it has on the flattened page is ours. The eval's last section, PRINTED RULES, says how straight long rules
come out on the pages of spreads cut in two (`rules` in the json), and `tools/straight_rule.py --captures DIR main=OUT/runs/KEY1` prints every
page. Any long thin dark line across the page counts: under the head, above the foot, the side of a figure's box, a table's. Text lines near the
spine are short or missing at a page's head and foot, so `bend` hardly sees a bend there; a rule runs right up to it.

- `bow`: the furthest the rule lies from its own best straight line, mm. `spine`: the same over the third of it nearest the spine, "-" when it ends
  more than 40 mm short. `to`: how far from the spine's edge the trace ends. A page is known by its worst rule. Read to about 0.1 mm.
- With two builds (`main=... new=...`) each rule is read again over the stretch both traces cover, for a trace that stops short of the bend reads
  straighter than one that does not. It lists what got worse and better by more than 0.1 mm.
- `--draw DIR` saves each rule with its trace on it. Those are private pictures.
- **It refuses rather than guess**, and says why: gaps (text, dashes), no bare paper on both sides (the paper's edge, a bar), along the picture's border,
  under 60 mm, a jump, a curve away from the spine (paper dives at the spine; a line that dives at its other end was drawn so). A page without a rule says "no rule", and is in no median.

On main at 0.54: a rule on 114 of 146 pages, median 0.54 mm, over 1 mm on 26, worst 3.81. Drawn and looked at by eye: each trace lay on a
printed rule (or a reader's ruled pen line). All 32 pages without were looked at too: 30 have no long rule; both pages of 182835 have one, too blurred and curled to follow.

FlattenKit and the app know nothing of rules, and must not: this is a yardstick.

`python3 tools/test_straight_rule.py` tests it on made-up pages, the refusals among them. CI runs it, and every other
`test_*.py` and `selftest.py` under `tools/`, in the job `tools-tests`, on each pull request and each push to main.
A new one is found by its name; it must run as `python3 <file>`, need no private captures, and fail with a non-zero exit.

To run them as CI does, use a venv with CI's versions (CI's `tools-tests` job pins them):
`python3 -m venv .venv && .venv/bin/pip install numpy==2.5.3 opencv-python-headless==5.1.0.95 pillow==13.0.0`,
then `.venv/bin/python tools/test_straight_rule.py` and so on. The made-up pages are set in the first font that
exists of `$FLATSCAN_FONT`, Liberation Sans, DejaVu Sans and the Mac's Arial (`tools/fonts.py`); CI has
Liberation, so its pages are as before, and on a Mac without it Arial is used. The tests pass with either.

## Rules

- The tool knows the test sheets. The app and FlattenKit must not: nothing here is linked into
  them, and `EvaluationIsolationTests` must keep passing.
- Tune on `dev`. Check on `heldout` once, at the end.
- A scan placed in held-out is not flattened or looked at, beyond its original still, before a
  final check.
- New real scans alternate between dev and held-out within each kind, dev first.
- Look at the pictures of the worst cases before believing a mean.

## On a Mac

`tools/eval_loop.py` builds the analyser natively there (no docker) and also reads every
reading page with the app's own text reader: `App/FlatScanCapture/TextReader.swift`, with the
two files it needs, built for Mac Catalyst as `tools/app_reader`. That adds three columns:

- `vcer`, `vkey`: misread % and numbers read, as `cer` and `key` but by the app's reader.
- `vcer0`: the same reader with the skipped-line read-back turned off, to show what the read-back buys.
- `vocer` (and `ocer` for Tesseract): reading order. `vcer` checks each line of print on its own, so a
  reading that runs two pages, or a page and its side panel, together line by line still scores well.
  `vocer` joins each paragraph of the reference (blank lines mark them; words broken by a hyphen at a
  line's end are joined) and asks for it whole, in order, somewhere in the reading. Given only for
  references that mark paragraphs.
- `vrows` (and `rows`): tables. `vocer` counts characters, so a short table row read out of order
  costs little. In the reference each row is one paragraph, cells one per line left to right, its
  first line marked `| `; `vrows` is the % of those rows found whole and in order (within 10 % edits).
  A list item is one paragraph with its marker; it needs no `| `. Sheet B's reference is generated one
  line per printed line, so its paragraphs and rows come from `docs/target/v2/sheetB-order.txt`, which holds
  the same lines marked by hand.

The analyser is given the photos as the phone wrote them (JPEG) and decodes them with
FlattenKit's own decoder (`RGB8Image(jpeg:)`, stb_image in `Packages/FlattenKit/Sources/StbJPEG`),
the same code the phone runs, so Mac, Linux and phone flatten the same pixels (since version
0.23; before it Linux decoded with Pillow into PPM, which differed from the phone's ImageIO by
up to 21 levels at colour edges and changed the outline on some books). A Mac run keeps every
photo of a capture, in `cache-jpeg`; Linux keeps only the best one, in `cache-jpeg-best`, and
every photo (in `cache-jpeg`) only for a variant that compares photos. Mac and Linux scores can
still differ where the Mac reads with the app's text reader.

The maths functions are shared the same way (since version 0.25): FlattenKit calls musl's
sin, cos, exp, log, pow and the rest (`Maths`, `Packages/FlattenKit/Sources/PortableMaths`),
never the platform's libm, whose last bits differ between Apple and glibc. Before that the
same build gave the same picture on the Mac and on Linux for only 87 of the 121 dev scans.

Tesseract's `cer` and `key` are filled only where `tesseract` is installed. Sheet D pages are
scored by `tools/sheets/score_d.py`: smallest type read, faintest ink read, receipt, grey wedge and
ramp. Their figures stay apart from sheet B and mail and show at the end of each D row.
Mac results are cached apart from Linux ones (the build key ends in `-mac`), and the default
`--out` there is `~/Library/Caches/flatscan-evalloop`.

    tools/eval_loop.py --captures ~/flatscan-captures --save-baseline mac-02ed59a
    tools/eval_loop.py --captures ~/flatscan-captures --against mac-02ed59a

The last Mac baselines kept are `mac-main-c0057a9` (dev, 71 cases) and
`mac-main-7bf0a13-heldout` (held-out, 33 cases). Both are old: the sets now hold
158 and 114, and a run against them lists the rest as new.

**The subject mask beside a capture.** `python3 tools/subject_mask_sidecar.py --captures DIR --work DIR` writes
`cases/<case>/subject_mask.json` for every case that has none: Apple's subject mask of the photo the eval uses,
as geometry only (hull, 4-corner cut, smallest rectangle, areas; photo pixels as stored). Run it after new
scans are added. It prints counts only, so held-out scans can be done unseen. The file is an input like depth,
not a mark of the truth. Nothing reads it yet: the trial of 2026-12-30 (HISTORY) found no safe gain.
