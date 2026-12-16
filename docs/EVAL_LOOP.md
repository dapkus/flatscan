# The evaluation loop

One command scores a build of FlattenKit on a fixed set of captures and prints a table.
Think of it as a bathroom scale: step on before a change, step on after, read the difference.

```bash
tools/eval_loop.py --captures ~/flatscan-captures
```

## What it does

1. **Unpacks** each capture once (best photo and the depth readings) into a cache. A variant
   that compares a capture's photos (`--parallax`, `--crease-witnesses`, `--photo-relief`) gets
   every photo, from a cache of its own (`cache-photos`), and so does a build whose default may
   use them (the analyser answers `--uses-other-photos` with `yes`; a build that predates the
   question is taken as no); on a Mac every photo is always kept. Check the run's
   `log.txt` for its `parallax:` line before trusting a number from such a variant.
2. **Builds** the analyser from this checkout, in Docker (`swift:6.0-noble`). The binary is kept
   under a name made from the contents of `Packages/FlattenKit`, so an unchanged kit is not
   rebuilt and an edited one always is, committed or not.
3. **Runs** it on each capture as the app does: best photo, net flattening, 300 dpi, 10 megapixel
   cap, default shading (`--lean --mesh --dpi 300 --max-pixels 10000000`).
4. **Scores** the flattened page and prints a table by page condition.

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
```

```bash
tools/eval_loop.py --captures DIR --cases 142125,083612       # named cases (endings will do)
```

Other flags: `--repo DIR` builds another checkout's kit; `--summary` prints group means only; `--no-app-reader` skips the app's reader on a Mac;
`--out DIR` moves the caches, results and baselines; `--rebuild` forces a build.

## The sets

- `dev` (default, 71 cases): every printed test sheet not held out (including the build-50
  sweep scans, groups `thirds-sweep` and `crumpled-sweep`), and the real scans listed in `MAIL`:
  flat, curled and zigzag mail, receipts, handwriting, and the groups `on-object` (paper on a 3D
  object), `booklet` and `small` (cards, notes, a coaster).
- `quick`: ten dev cases, one or two per condition. For a fast look while working.
- `heldout` (39 cases): every second capture of each test sheet, and the real scans listed in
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
| `key` | Share of the number-bearing words (amounts, dates, IDs) read exactly, %. | high |
| `bend` | RMS distance, mm, of text lines from straight, by the analyser's own line scorer. | low |
| `sec` | The analyser's own time for the case, seconds. Four run at once, so it is rough. | low |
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

## Comparing

`--against NAME` adds a `vs base` line under each case that changed, and under each group mean:
`✓` better, `✗` worse, `·` within noise.

What counts as a change:

- Geometry and line bend: more than 0.03 mm (0.06 for `p95`, 0.3 for `step`). The analyser gives the same answer
  each run, so these have no noise of their own.
- `cer`, `key`: more than twice the standard error of the two five-reading means, and at least
  0.3 points of `cer` or 1.5 of `key`. One reading of a receipt is worth ±5 points; five tame it.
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

## Where things go

Under `--out` (outside this repository; the default is a scratch folder):

- `cache/` unpacked captures, `bin/` analysers by kit hash, `build/` the Swift build folder
- `runs/<kit>[-variant]/<case>/` `flattened.jpg` to look at, `flatten.json`, `log.txt`, `result.json`
- `results/` every run's table and JSON, and `latest.json`
- `baselines/NAME.json`

Results name private captures and the pictures show them. Keep them out of this repository.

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

Two switches choose what the `v` columns score (Mac only; each makes a run of its own, so the default's
cache is left alone, and `--against` an `ours` baseline compares them):

- `--reader ours|apple|auto|hybrid`. `ours` (default) is the app's reader as above. `apple` is Apple's document
  reader (`RecognizeDocumentsRequest`, macOS 26), its paragraphs, lists and tables turned into our blocks
  by FlattenKit's `DocumentReading`; it has no read-back, so `vcer0` is not given. `auto` reads with both
  and keeps one per reading by FlattenKit's `ReaderChoice` (Apple's only where the two read the same
  characters; untuned); the JSON keeps `vkept`, `vtrial` (agreement, each reader's seconds) and the words
  only one read (`vapple_only`, `vours_only`, `vapple_only_figures`). `hybrid` takes the structure from
  Apple's reader and the characters from ours (FlattenKit's `HybridReading`, untuned); `vhybrid` counts, for
  the first reading, Apple's lines kept (`appleLines`), Apple's lines given our text (`oursForApple`), our
  lines added to Apple's parts (`oursAdded`), our lines in no part, kept as figure blocks (`oursUnassigned`),
  our lines not used (`oursUnused`), figure blocks, and all our lines. Sheet D is read by ours always.
- `--score-text lines|shown`. `lines` (default) scores the reader's lines in reading order, as before.
  `shown` scores the text the person sees in the Text tab and Copy text (`TextLayout`'s plain text:
  paragraphs joined, hyphens closed, table rows one to a line with tabs, list items with their marks),
  each line of it one scored line. False paragraph breaks, kept hyphens, joined list lines and empty
  table cells show there and not in `lines`.

`vsec` in the JSON, and the headline, give the reader's seconds a page. `vkinds` counts the blocks of
each kind in the first reading (text a reader put in no paragraph, list or table, such as a chart's labels,
is `line` or `figure`), and `vprose_table` the readings whose layout has a table of running prose
(`ReaderChoice.tableOfProse`: lines of a paragraph cut into "cells", a wrong table).

A Mac run also keeps every photo of a capture as the phone's JPEG, decoded by ImageIO as on
the phone, in `cache-jpeg`. Linux keeps only the best photo, as PPM. That is why `--parallax`
does its work only on a Mac, and why Mac and Linux scores differ.

Tesseract's `cer` and `key` are filled only where `tesseract` is installed. Sheet D pages are
scored by `tools/sheets/score_d.py`: smallest type read, faintest ink read, receipt, grey wedge and
ramp. Their figures stay apart from sheet B and mail and show at the end of each D row.
Mac results are cached apart from Linux ones (the build key ends in `-mac`), and the default
`--out` there is `~/Library/Caches/flatscan-evalloop`.

    tools/eval_loop.py --captures ~/flatscan-captures --save-baseline mac-02ed59a
    tools/eval_loop.py --captures ~/flatscan-captures --against mac-02ed59a

The current Mac baselines are `mac-main-c0057a9` (dev, 71 cases) and
`mac-main-7bf0a13-heldout` (held-out, 33 cases: it predates the six held-out scans of
15 December, which a run against it lists as new).
