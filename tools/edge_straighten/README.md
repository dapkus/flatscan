# Straight sides for the flattened page: prototype and measurements

Evaluation only. Nothing here is linked into the app or FlattenKit. The Swift step
(`Packages/FlattenKit/Sources/FlattenKit/EdgeStraighten.swift`) follows this
prototype's rules and is on in the app. It adds a guard the prototype lacks: a side
with anything but bare paper within 3 mm inside its edge, at more than 3% of its
stations, is left as it is. Measures on the app's own pages are in
[docs/HISTORY.md](../../docs/HISTORY.md) (15 December).

The trim cuts a flattened page along the paper's edge as found, so error left by the
unfolding shows as a wavy outline. `straighten.py` reads the outline off a finished
page picture and moves each side onto the picture's straight side by a shift across
that side, fading into the page.

    python3 straighten.py OUT_DIR page.jpg [...] [max_move_mm=2.5 falloff_mm=12 ...]
    python3 outline.py page.jpg [...]
    python3 print_check.py LAYOUT.json SHEET_C_TRUTH.png PAGES_DIR [options]

Needs Python with OpenCV (with the aruco module) and NumPy. Reading was scored with
`tools/read_score.py` (Tesseract, five readings).

## What was measured (14 December 2026)

Fourteen flattened pages from the app, about 11.3 pixels per real millimetre: four
cleanly folded, ten crumpled. Two of the crumpled ones show only part of the sheet.
Nothing was run on a phone or on raw captures: the prototype works on the finished
JPEGs, and finds the outline by the white painted outside it.

Settings shipped: no place on the edge moves more than 2.5 mm, the shift is gone
12 mm into the page, the edge's wander is smoothed over 2 mm first.

Outline: distance from the smallest rectangle that holds it, mm (`outline.py`).

| page | sheet | RMS before | RMS after | worst before | worst after |
|---|---|---|---|---|---|
| 1 | A, tri-fold | 0.6 | 0.3 | 2.7 | 1.2 |
| 2 | B, folded | 0.8 | 0.3 | 2.9 | 0.7 |
| 3 | C, folded | 2.5 | 2.1 | 15.3 | 15.6 |
| 4 | D | 0.8 | 0.3 | 3.1 | 0.8 |
| 5 | A, crumpled, part of sheet | 2.7 | left alone | 9.7 | left alone |
| 6 | A, crumpled, part of sheet | 1.3 | left alone | 5.0 | left alone |
| 7 | B, crumpled | 2.8 | 2.2 | 11.2 | 11.1 |
| 8 | C, crumpled | 0.9 | 0.4 | 3.5 | 1.6 |
| 9 | C, crumpled | 3.8 | 3.2 | 15.7 | 15.7 |
| 10 | C, crumpled | 2.0 | 0.8 | 5.5 | 3.5 |
| 11 | C, crumpled | 1.8 | 0.8 | 6.4 | 4.4 |
| 12 | C, crumpled | 2.0 | 1.1 | 8.2 | 7.9 |
| 13 | D, crumpled | 2.9 | 2.4 | 16.2 | 16.1 |
| 14 | D, crumpled | 2.2 | 1.3 | 9.6 | 9.1 |

The worst points are tabs and notches many millimetres deep (a curled corner kept by
the trim, a torn or folded-over corner). The 2.5 mm limit leaves them, on purpose.

Print (the sheet A and sheet C scorers, pictures scored afresh, RMS mm):

| page | sheet | before | after |
|---|---|---|---|
| 1 | A | 1.47 | 1.47 |
| 3 | C | 0.85 | 0.85 |
| 8 | C | 0.85 | 0.85 |
| 9 | C | 3.09 | 3.11 |
| 10 | C | 1.50 | 1.50 |
| 11 | C | 3.12 | 3.07 |
| 12 | C | 2.99 | 2.99 |

`print_check.py`, which follows each scored point through the straightening's own
map instead of matching again, gives no change at all on any page: the nearest scored
print is 12 mm or more from the paper's edge and does not move. Sheet C's corner
markers (12 to 24 mm in): 3.67 mm RMS before and after, all read.

Reading (Tesseract character error, mean of five readings, ± their spread):

| page | sheet | before | after |
|---|---|---|---|
| 2 | B | 1.36% ± 0.77 | 1.41% ± 0.68 |
| 7 | B, crumpled | 27.36% ± 5.12 | 28.35% ± 3.87 |
| 4 | D | 30.92% ± 1.16 | 30.47% ± 2.23 |
| 13 | D, crumpled | 53.91% ± 2.74 | 53.18% ± 2.05 |
| 14 | D, crumpled | 49.00% ± 2.11 | 48.05% ± 1.72 |

All within the spread. So: the outline looks straighter on every whole page; print
and reading are as they were.

## What was tried and not kept

The hope was to carry the correction into the page. The pages do not support it.

- **A longer reach hurts print near the edge.** With a 5 mm limit fading over 25 mm
  the outline came out straighter still (page 10: 0.4 mm), but sheet C's corner
  markers went from 3.67 to 3.83 mm RMS over the six pages (page 9: 4.37 to 5.11,
  worst corner 8.4 to 11.5) and one marker on page 9 could no longer be read. Fading
  over 40 mm: 3.86. Only page 3 gained (1.62 to 1.58). Print 12 to 24 mm in does not
  stray the way the edge does.
- **A weak long tail** (30% of the shift reaching 100 mm in) moved the sheet C score
  by -0.04 to +0.01 mm a page, inside the scorer's own noise on crumpled pages, and
  made the middle of page 9 a little worse. Off (`tail=0`).
- **Laying new lines through the sides and squaring again** made page 9 worse
  (about 2.0 to 2.4 mm over its matched patches). Off (`square=0`).
- Across the sheet C pages, the print's error across a side against that side's
  wander has a slope of about 0.2 to 0.3 and a correlation of about 0.2 to 0.3 at
  every depth from 10 to 100 mm: a weak link, strong only on two sides that lean as
  a whole. Not enough to move print by.

## Limits of this evidence

- Fourteen pages, all of three printed test sheets and one letter, on one table.
- No scored print lies in the outer 12 mm, where the shift acts. A page printed to
  its edge would have print moved by up to 2.5 mm there; nothing here measures that.
- The prototype's guard for a sheet seen in part (print running into a border of
  the picture) is not the Swift one (the photo ending at the outline). The Swift
  step was run on the 52 development captures, not on these fourteen pages.
