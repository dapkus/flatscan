# Where the loss is

Measured on 30 December 2026, kit `4d0ce00e44da` (0.63, main `a873dcc`), the 160 dev scans (102 documents). Linux,
Tesseract. No held-out scan was opened. Nothing in the app or the kit was changed.

Every figure is marked:

- **ORACLE**: a stage was handed its true answer (a person's mark) and everything after it ran as shipped.
- **ESTIMATE**: a stage was switched off, or two kinds of page were compared. That says what a stage is worth or
  roughly what is left in it, not what a perfect stage would give.

The owner's two goals are a flat picture worth keeping and the page's text. Geometry leads each table; reading is
beside it. The reader here is Tesseract, a stand-in: the app reads with Apple's Vision, which misread 1.97 % of the
same 60 pages (Mac record of this kit) where Tesseract misreads 9.62 %. So most of the reading figure below is the
stand-in's own trouble, it forgives moderate warp, and it is a blunt gauge of geometry. None of the substitutions
could be read with Vision here (no Mac).

## What truth the dev scans have

| Measure | Truth behind it | Scans | Kinds of page |
|---|---|---|---|
| Printed points, mm (`sim`; pose taken out: `hom`; a 30 mm patch; fold step) | Where the points were printed. Real truth. | 21 | Test sheets A and C only: flat, folded, crumpled |
| Size, % | The printed points' known spacing. Real truth. | 21 | The same sheets |
| Printed rules, bow in mm | A printed rule is straight. Real truth, of one line. | 66 pages | Books that have rules |
| Lines of print, bend in mm | None. A proxy: lines of print are taken to be straight and level. Blind to a stretch along the line and to anything where there is no print. | 133 | All with print |
| Gutter, mm off | One person's mark. | 69 | Books |
| Outline: overlap, content cut, background kept | One person's mark (a second on 72). | 160 | All |
| Misread % | Transcripts. Tesseract, not the app's reader. | 60 pages | Mail, books, sheet B |

**No geometric truth at all**: real mail, the curled letter, receipts, handwriting, real crumpled pages, the object,
and every book page without a printed rule. There the picture's geometry rests on the bend of the lines of print
alone, and on reading. A known-size target has only ever been scanned flat, folded and crumpled, never curled and
never as a book.

## The budget, ranked by geometry

What is still lost at each stage. "Left" is the shipped figure; "with the stage's answer given" is the substitution.

| Rank | Stage | How measured | Geometry: shipped > with the answer given | Reading (Tesseract): shipped > given | Scans it touches |
|---|---|---|---|---|---|
| 1 | Surface (the shape: folds, curl, crumple, a book's bow) | ESTIMATE. No truth to hand in. What is left is read off the truth measures, against the flat sheet as the floor. | Printed points 1.21 mm on all sheets against 0.37 on the flat ones: about 0.8 mm left on folded and crumpled sheets (folded 1.0 to 2.0, crumpled 1.5 to 1.7). Fold step 1.24 mm. Rules: median bow 0.39 mm, 11 of 66 pages over 1 mm. Lines of print bend 0.245 mm on the curled letter against 0.107 on flat mail. | Curled letter 19.2 % against flat mail 2.9 % (5 scans of one letter; a comparison of kinds, not a substitution). | 21 sheets, 66 ruled pages, 5 curled |
| 2 | Outline (finding the page) | ORACLE: the marked outline handed in | Outline right 124 > 156 of 160. Page not found 3 > 0. Content cut 2.03 > 1.10 %, background kept 2.73 > 0.45 % (both by the same mark, so partly by construction). Lines bend 0.117 > 0.112 mm (interval −0.015 to +0.004: nothing). Printed points 1.21 > 1.48 mm and rule pages over 1 mm 11 > 22: **worse**, see the note. | 9.62 > 9.36 % (interval of the change −1.76 to +0.76: not told from none). All of the gain is two pages not found (22 > 0 and 31 > 2 %); the other 58 pages together read a little worse. | 7 scans grossly, 2 more in the picture only; see "The 36 misses" |
| 3 | Creases in the fine net | ESTIMATE: switched off (creases no freer to bend than the sheet, none taken from the photo) | What it buys: printed points 1.29 > 1.21 mm (interval of the change 0.03 to 0.15), fold step 1.53 > 1.24 mm. Rules and lines of print: nothing. | 9.57 > 9.62 %: nothing | 18 of 21 sheets moved |
| 4 | Gutter (where a spread is cut) | ORACLE: the pages cut again at the marked gutter | 67 of 69 within tolerance as shipped; median 0.55 mm off, worst 3.2 mm. | 5.24 > 4.91 % on 19 pages, nearly all one scan and inside that scan's own reading noise | 2 of 69 |
| 5 | Look (the light evened; the clean and black-and-white looks) | ESTIMATE: the 60 transcript pages made again with the light left as the photo has it, and in the two other looks | None: a look does not move the page (lines bend 0.122 > 0.124 mm with the light left alone). | Light left as the photo has it: 9.62 > 23.17 % (interval of the change +9.3 to +18.8; 50 of 60 pages worse). That is what evening the light already buys. Clean look in place of the plain one: 8.77 > 8.11 % (−1.71 to +0.16). Black and white: 9.62 > 9.45 % (−1.44 to +1.04), numbers read 68.2 > 64.0 %. | Nothing measurable left |

Notes.

- **The outline oracle has a side effect.** The marked outline goes in by the app's hand-set-corners path, which
  shortens the trim's reach, does not let the net move the sides and does not snap to a paper size. On the 124 scans
  whose outline was already right the reading went 7.62 > 8.08 % and the sheets' printed points got worse. That is the
  path, not the outline. So the oracle's geometry columns understate a perfect finder, and its reading gain is a lower
  bound. The honest reading of it: beyond the three pages not found and four pages taken wrongly, a better outline buys
  no measurable geometry and no measurable reading.
- **What the surface already buys** (ESTIMATE, under the marked outline: one plane in place of the shaped surface and
  the net). Printed points 1.48 > 2.50 mm, rule bow 0.47 > 2.96 mm (rule pages over 1 mm 23 > 87), lines bend
  0.112 > 0.307 mm (122 of 130 scans worse), misread 9.36 > 14.08 % (interval +2.4 to +7.2). The surface is by far the
  stage that does the most, and it is also where the most is left.

### The same, ranked by reading

| Rank | Stage | Misread points of the 9.62 it accounts for | Kind |
|---|---|---|---|
| 1 | The reader itself (Tesseract in place of Vision) | about 7.6 (9.62 against the app's 1.97 on the same pages) | not a stage of the kit |
| 2 | Outline: pages not found | 0.84 (two pages) | ORACLE |
| 3 | Surface: the curled letter | up to 1.4, if it read like flat mail | ESTIMATE |
| 4 | Gutter | 0.10 | ORACLE, inside noise |
| 5 | Creases | 0.05 | ESTIMATE, inside noise |
| | Look (clean in place of plain) | 0.66, inside noise | ESTIMATE |

Already bought, for scale (ESTIMATE, switched off): the shaped surface 4.7 points, evening the light 13.6 points. The
second is Tesseract's weakness with uneven light more than the app's; three book pages swing by 10 to 25 points
between looks with nothing else changed, which is the reader's layout, not the picture.

The two rankings differ at the top two. By geometry the surface leads: it is the only stage with millimetres still to
win on every kind of page that has truth. By reading the outline's pages not found lead, because a page that is not
flattened at all reads badly while a page left 1 mm out of true reads the same. The reader forgives the surface's
residue; a person looking at the picture does not. Six tenths of all the misreading is in ten pages: two of handwriting
(60 %), the curled letter, two receipts, a crumpled page, the two pages not found.

### By kind of page (shipped)

| Kind | Scans | Outline right | Geometry | Misread % (pages) |
|---|---|---|---|---|
| flat sheet | 4 | 4 | points 0.37 mm | 0.20 (1) |
| thirds | 6 | 6 | points 1.03 mm | |
| thirds-sweep | 4 | 4 | bend 0.086 mm | 1.63 (4) |
| across | 7 | 7 | points 1.03 mm | 0.24 (2) |
| lengthwise | 2 | 2 | bend 0.119 mm | 1.05 (1) |
| folded | 1 | 1 | points 1.96 mm | |
| crumpled | 6 | 5 | points 1.45 mm | 29.67 (1) |
| crumpled-sweep | 4 | 2 | points 1.66 mm | |
| mail-flat | 18 | 17 | bend 0.107 mm | 2.89 (16) |
| mail-zigzag | 6 | 6 | bend 0.096 mm | 6.15 (3) |
| mail-curled | 5 | 0 | bend 0.245 mm | 19.19 (5) |
| receipts | 4 | 3 | bend 0.093 mm | 22.39 (2) |
| handwriting | 2 | 2 | bend 0.092 mm | 60.17 (2) |
| small | 5 | 3 | bend 0.165 mm | |
| on-object | 1 | 0 | | 22.15 (1) |
| book | 79 | 57 | bend 0.117 mm; rule bow 0.39 mm | 8.04 (20) |
| booklet | 6 | 5 | bend 0.111 mm | 15.23 (2) |

Books carry 28 % of all the misreading, handwriting 21 %, the curled letter 17 %, flat mail 8 %, receipts 8 %.

## What depth buys

The same captures, flattened three ways from the same outline (the marked one, so finding the page is not compared):

- **no depth**: the photo's four corners warped to a rectangle; the rectangle's shape from the corners and the
  camera's focal length (`tools/depth_ladder.py`). There is no size without depth: millimetres were lent from the
  plane run so that bends could be given at all.
- **plane**: depth gives the plane's tilt and the true size; no fold, no curl (`--given-outline --no-net --variant
  "--max-panels 1"`).
- **full**: the surface as shipped (`--given-outline`).

All ESTIMATE (ablations). Means over the scans every rung has the measure for.

| Shape | Measure | Scans | No depth | Plane | Full |
|---|---|---|---|---|---|
| flat | printed points, mm | 2 | 0.36 | 0.40 | 0.41 |
| | size off % (shape of the rectangle off %, no depth) | 2 (4) | none (0.4) | 0.5 | 0.3 |
| | lines bend, mm | 26 | 0.207 | 0.192 | 0.105 |
| | misread % | 22 | 13.0 | 10.2 | 8.8 |
| folded | printed points, mm | 11 | 3.05 | 3.08 | 1.49 |
| | points with pose taken out, mm | 11 | 1.97 | 2.01 | 0.92 |
| | fold step, mm | 6 | 3.06 | 3.08 | 2.15 |
| | size off % (shape off %, no depth) | 11 (20) | none (3.5) | 1.1 | 1.3 |
| | lines bend, mm | 15 | 0.211 | 0.157 | 0.096 |
| | misread % | 10 | 14.3 | 2.4 | 2.4 |
| curled | lines bend, mm | 5 | 0.680 | 0.754 | 0.203 |
| | misread % | 5 | 33.8 | 34.5 | 17.5 |
| crumpled | printed points, mm | 7 | 2.22 | 2.23 | 1.78 |
| | size off % (shape off %, no depth) | 8 (10) | none (1.4) | 1.8 | 1.8 |
| | lines bend, mm | 2 | 0.320 | 0.298 | 0.164 |
| book | lines bend, mm | 82 | 0.542 | 0.344 | 0.110 |
| | misread % | 22 | 18.8 | 10.8 | 5.9 |

("flat" for bend and reading is the flat sheets, flat mail, receipts, small things and handwriting. Misread is the
figure that also reads each half alone, so that a spread not cut in two is not marked down for it.)

What each rung buys:

- **Pose: nothing.** Four corners and the focal length already give the tilt: the rectangle's shape is 0.4 % out on a
  flat sheet, and the printed points land as well with no depth as with the plane (0.36 against 0.40 mm; folded 3.05
  against 3.08). Knowing the plane's orientation from depth adds no geometry once the four corners are known.
- **Scale: only depth has it.** Without depth there is no size at all, only a guess at a paper size. With the plane the
  printed points' spacing is true to 0.5 % flat and 1 to 2 % folded or crumpled.
- **Shape: nearly everything.** Plane to full halves the error on folded sheets (3.08 > 1.49 mm), takes the curled
  letter's lines from 0.75 to 0.20 mm and a book's from 0.34 to 0.11 mm, and halves the misreading of the curled letter
  and of books. Crumpled gains least (2.23 > 1.78 mm).
- On a page that is bent, the four-corner rectangle is itself wrong in shape (3.5 % folded, up to 11 %): the corners of
  a bent page are not a flat rectangle's.

Not in this table: the plane rung keeps the kit's straightening of print by its own lines, which works from the photo
and not from depth; that, and the lower resolution of the plain warp, is most of the step from "no depth" to "plane" in
bend and reading on flat pages and books. And **depth's part in finding the page is not measured here**: with one
plane and no marked outline the kit's page search failed outright on the cases tried, so a rung "plane, own outline"
could not be built from flags. It would take an eval hook that runs the page search as shipped and then flattens on
one plane; that hook is inside the kit and was not written.

## The 36 outline misses, read one by one

Each was looked at: photo, depth, our outline, both marks, our page, and the page made from the marked outline.

| Cause | Scans | Cases | Does it cost the picture or the text? |
|---|---|---|---|
| No page found; the whole photo is kept, unflattened | 3 | 095100 171243 160221 | Yes, all 3. With the mark: 22 > 0 % and 31 > 2 % misread; 600 > 878 words read. |
| The wrong thing or only part of the page taken (the object under the page; one face of a note standing like a tent; a cover that is all picture) | 3 | 123917 100824 122121 | Yes, all 3: half or more of the page is lost, or the page is small in a picture of something else. |
| A side cut a little short | 4 | 155904 100957 122326 000052 | 1 in text (155904: the first letters of each line). 2 in the picture only (100957, a round thing whose rim is clipped; 122326, a decorative band). 000052, a torn end: nothing lost. |
| A book's jacket flap, cover or the fanned page block taken with the page | 13 | 114157 114405 114430 114521 120328 120419 154222 130929 131326 160153 190800 190823 211149 | No content lost. A strip of something else is kept beside the page (6 to 12 % of the picture on seven of them). Reading with the mark: better on two, worse on two, the same on the rest. |
| The marks themselves disagree at a raised or fanned leaf; ours is right by the second mark | 4 | 134510 182010 155828 211207 | No. |
| A curled or crumpled sheet whose sides are not straight, so no four corners can match the mark | 8 | 083612 083624 083754 083800 083806 144857 233220 233545 | No. With the marked outline the curled letter reads 19.2 > 21.1 % and looks worse. Its loss is the surface, not the outline. |
| Within 0.2 points of the line, no difference to see | 1 | 161909 | No. |

**7 of the 36 cost text or content. 2 more cost the picture only. 27 cost neither**, though 13 of those keep a strip
that a tidy archive picture would not have. Two of the misses are shapes that are not rectangles (the round thing, the
torn receipt): four straight sides cannot be right there whatever the finder does.

## The noise floor

### Intervals (90 %, bootstrap over the 102 documents, 10 000 draws)

| Figure | Value | Low | High |
|---|---|---|---|
| Outline right, of 160 | 124 | 114 | 134 |
| Page not found | 3 | 0 | 6 |
| Misread % (60 pages) | 9.62 | 6.27 | 13.57 |
| Misread, halves too % | 8.43 | 5.28 | 12.26 |
| Numbers read % | 68.2 | 61.9 | 74.6 |
| Lines of print bend, mm | 0.117 | 0.105 | 0.129 |
| Rule bow, median page, mm | 0.39 | 0.34 | 0.44 |
| Rule pages over 1 mm, of 66 | 11 | 6 | 16 |
| Gutter in tolerance, of 69 | 67 | 64 | 69 |
| Gutter off, median mm | 0.55 | 0.45 | 0.70 |
| Printed points off, mm (21 sheets) | 1.211 | 0.965 | 1.431 |
| The same, 30 mm patch | 0.190 | 0.124 | 0.246 |
| Sheet A fold step, mm | 1.24 | 0.00 | 1.84 |
| Edges ragged, median mm | 1.66 | 1.40 | 1.85 |
| Content cut, mean % | 2.03 | 1.42 | 2.84 |
| Background kept, mean % | 2.73 | 2.19 | 3.40 |
| App doubts the page | 55 | 44 | 66 |
| Verdict miss | 17 | 10 | 24 |
| Verdict false alarm | 22 | 15 | 29 |

These are intervals for "what would another 102 documents like these give". A before-and-after on the same scans is
paired and is tighter:

### The smallest change a paired run can show (about 90 %)

| Figure | Smallest change shown | From |
|---|---|---|
| Outline right | **4 documents mended with none broken**; 6 with 1 broken, 7 with 2, 9 with 3, 12 with 5 | sign test on the documents that change |
| Misread % (Tesseract, 60 pages) | **about 0.5 points** for a change that leaves outlines alone; **about 1.7 to 2.2 points** for one that moves outlines or the surface | spread of the change by document in the crease run (0.45), the outline run (1.72) and the plane run (2.16) |
| Lines of print bend | 0.002 mm (small change) to 0.012 mm (outlines moved) | the same runs |
| Printed points, 21 sheets | 0.07 mm (small change) to 0.19 mm | the same runs |

A change that mends one, two or three outlines, or moves reading by a few tenths of a point, cannot be told from no
change on this set. An experiment of that size will always come back "no gain".

### Determinism

The whole dev set was run twice from scratch (a second output folder, the same build). **160 of 160 scans gave the
same figures** (outline, sizes, points, bends, rules, gutter, verdict, and all five Tesseract readings), every
flattened picture kept is byte for byte the same, and the kit's summaries differ only in their timings. On one machine
and one build the eval has no noise of its own; all the noise is in which documents are in the set. (Across machines
is another matter and was not tested here: tools/ablate.py records one page whose outline came out two ways on two
machines.)

### The 95 % line

| Limit | Outlines right of 160 |
|---|---|
| 90 % | 146 |
| 93 % | 139 |
| 95 % | 124 |
| 97 % | 73 |

15 of the 36 misses are within 2 points under the line; 51 of the 124 rights are within 2 points over it. The count
moves by 15 between 93 and 95 and by 51 between 95 and 97: the line sits on the steep part.

### Two people marking the same page

A second, blind mark exists on 72 scans (the 36 misses and 36 rights). It is not truth and nothing scores against it
as truth; it measures how far two markers differ. (The marker's caveat: not perfectly blind.)

| | Scans | Ours right by first mark | by second | by either | by both | The two marks under 95 % with each other |
|---|---|---|---|---|---|---|
| All 72 | 72 | 36 | 31 | 40 | 27 | 17 |
| Books and booklets | 40 | 17 | 12 | 21 | 8 | 16 (median overlap 96.6 %) |
| Other sheets | 32 | 19 | 19 | 19 | 19 | 1 (median 99.4 %) |

- **Sheets**: the figure is sound. The two marks give the same verdict on all 32.
- **Spreads**: it is not. On 13 of 40 spreads the verdict depends on who marked. Of 17 sampled rights only 8 stay right
  by the second mark; of 23 sampled misses 4 turn right. Carried to all 85 books and booklets (62 right by the first
  mark), that is about 33 right by the second mark, 66 by either and 29 by both. The real uncertainty of "outlines
  right on spreads" is anywhere from about 30 to about 65 of 85, by whose mark is used and whether one or both must
  agree: wider than the sampling interval above and far wider than any change a build could make. On spreads, 95 % overlap is at the level of marker noise.
- **A measure less tied to which leaf was marked.** Counting the share of the page's dark print that falls outside our
  outline ("print cut") flips between the two marks on 2 of 38 spreads at a 1 % limit and on none at 5 %, against 13 of
  40 for 95 % overlap. Overlap itself is stable when loosened: no flips at 80 %, 3 at 85 %. So the stable statement on
  spreads is the gross one: 3 of the 40 (two pages not found, one cover cut at 40 %) are wrong by any mark, and the
  rest lose under 2.5 % of their print by either.
- **Does it separate good spreads from bad better?** Not much, and neither does overlap. Against the by-eye verdict on
  all 85 spreads, overlap ranks a flagged spread below a good one 56 % of the time and print cut 55 % (50 % is a
  coin). Of the 27 spreads flagged by eye, 16 have a right outline; their faults are ragged edges, shadow and things
  kept that are not paper, not the outline. Reading does separate the gross cases: the five missed spreads with a
  transcript average 17 % misread against 6 % for the 17 right ones, but that gap is one page not found and two
  jackets. For spreads the outline count should be replaced as the headline by "page not found or print cut over
  5 %" (stable under either mark), with the 95 % count kept for sheets.

## What was not done

- No substitution was read with the app's reader (Vision); all reading is Tesseract.
- The surface has no oracle. There is no true surface for any dev scan; the ruled sheets give its residue on flat,
  folded and crumpled paper only. Nothing with known geometry has been scanned curled or as a book.
- The gutter oracle is a re-cut of the finished picture by the eval tool, not a run of the kit with the gutter given
  (the kit has no such input). A control re-cut at the kit's own gutter is what it is compared with.
- The outline oracle goes through the hand-set-corners path (above).
- A plane-only run with the kit's own outline could not be built from flags (above), so depth's part in finding the
  page is unmeasured.
- Rules on book pages were not scored for the no-depth rung.
- The baseline run was cut off by the session's time limit at 78 of 160 scans and resumed; the 78 were reused from the
  cache of the same build.
- The net switched off on its own (`--no-net`, shipped outline) was started last and stopped for time; the flag is
  in the tool and tested by the plane run only.
- The no-depth rung was scored while another eval run was going, against the one-at-a-time rule; only run times,
  which are not reported, could be touched by that.
- Determinism was tested on this machine only.

## How to run it again

```bash
tools/eval_loop.py --captures DIR --out OUT --set dev --no-app-reader --save-baseline base
tools/eval_loop.py --captures DIR --out OUT --set dev --no-app-reader --against base --given-outline
tools/eval_loop.py --captures DIR --out OUT --set dev --no-app-reader --against base --variant "--mesh-opt photocrease=0,crease=1"
tools/eval_loop.py --captures DIR --out OUT --set dev --no-app-reader --against base --given-outline --no-net --variant "--max-panels 1"
tools/depth_ladder.py --captures DIR --out OUT --like GIVEN.json --result NODEPTH.json
tools/error_budget.py figures PLAIN.json
tools/error_budget.py compare PLAIN.json outline=GIVEN.json crease=CREASE.json --kinds
tools/error_budget.py ladder NODEPTH.json PLANE.json GIVEN.json
tools/error_budget.py thresholds PLAIN.json
tools/error_budget.py same PLAIN.json AGAIN.json
```

`--no-net` and `tools/depth_ladder.py` are for evaluation only. No source of FlattenKit or the app was changed, the
kit's hash is the same as main's, and the marks are read by the eval tools alone.
