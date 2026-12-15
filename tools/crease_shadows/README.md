# Crease shadows: what was tried and what it measured

Evaluation only. Nothing here is linked into the app or FlattenKit.

The question: on crumpled pages the flattened paper's white runs from about 175 to 255
where a flat page holds 239–247. Can the shadows of the creases be taken out without
erasing faint print or flattening a grey step wedge?

The answer: partly. `crease_shadows.py` (ported as `CreaseShadows.swift`, off by default)
evens the light wherever it changes gradually and leaves alone whatever has an edge all
round. It passed the checks below on all fourteen pages but one point: two lines on
the flat sheet D page read worse in Tesseract (see Reading). It does not take out a shadow
with a hard edge (a facet between sharp creases): by the picture alone that cannot be
told from a block of grey print, and every variant that removed such shadows also
whitened the wedge.

## What the numbers are, and are not

- Fourteen flattened pages of the four test sheets (docs/target/v2), 2026-12-14, about
  11.3 pixels a millimetre: four flat (one of each sheet), ten crumpled. They are the
  app's **output JPEGs**, with the shipped shading already applied and levels above paper
  white already squeezed toward 255. They are not the pipeline's working pictures. One
  room, one light.
- Reading is scored with **Tesseract**, which is not the app's reader (Apple Vision).
  Tesseract's own layout step fails on these crumpled pages (27–53% error untouched), so
  its gains say "this reader copes better", not "a person reads better".
- The Swift was never run on these pages: there is no Swift toolchain where this was
  done. The Python does the same steps with the same numbers, and
  `CreaseShadowTests.testMatchesThePrototype` holds the Swift to the Python's output on
  drawn pages (within one grey level; green in CI on Linux and macOS).
- Not run in the app, not judged by a person, not tried on colour print, photos, pencil
  or real receipts.

## The measures

| Measure | How |
|---|---|
| Paper | 2 mm cells of bare paper, chosen once on the untouched page (level nearly even in the cell, not ink; on sheet D not the wedge, ramp, grey bars or line pairs). 5th / 50th / 95th percentile of the cells' level; share at 255; tint = mean of \|blue/red − 1\|. |
| Faint lines (D) | Sheet D's seven 9 pt lines, black down to 10% grey, placed by matching the page to the rendered sheet. In windows about 3 mm long: how far the strokes lie below the paper right beside them (closed over 1.2 mm), as a share of that paper. Middle window, 10th-percentile window, share of windows under 3% ("wiped"). |
| Wedge, ramp (D) | Middle level of each of the 11 steps, and of 22 places along the ramp. Steps out of order; least difference between neighbours. |
| Reading (B, D) | `tools/read_score.py`'s reader and measures; each page read 9 times, at 1.0× down to 0.8×; mean ± spread of the readings. Two controls that cannot matter (the whole page 1% darker; 0.8% brighter) show what a change of nothing does. |
| A, C | The sheets' own scorers: corners found on A, patches matched on C. |

## Result: `crease_shadows.py`, all fourteen pages

Paper (5th / 50th / 95th percentile), share at 255, tint. "c" = crumpled.

| Page | Before | After | At 255 | Tint |
|---|---|---|---|---|
| p-000 A | 233 / 240 / 244 | 236 / 241 / 243 | 0.6% → 0 | 0.5% → 0.5% |
| p-001 B | 236 / 240 / 243 | 236 / 240 / 242 | 0.1% → 0 | 0.5% → 0.4% |
| p-002 C | 237 / 240 / 243 | 237 / 241 / 242 | 0 → 0 | 0.8% → 0.6% |
| p-003 D | 237 / 240 / 243 | 237 / 240 / 242 | 0.4% → 0 | 0.4% → 0.4% |
| p-004 A c | 199 / 226 / 251 | 209 / 241 / 245 | 3.2% → 0 | 14.5% → 7.5% |
| p-005 A c | 209 / 238 / 253 | 226 / 242 / 245 | 2.1% → 0 | 7.1% → 2.9% |
| p-006 B c | 186 / 236 / 254 | 200 / 240 / 245 | 4.6% → 0 | 6.6% → 4.6% |
| p-007 C c | 216 / 240 / 252 | 223 / 241 / 244 | 1.6% → 0 | 4.4% → 3.0% |
| p-008 C c | 192 / 237 / 249 | 221 / 240 / 244 | 0.3% → 0 | 9.5% → 4.0% |
| p-009 C c | 192 / 235 / 249 | 223 / 240 / 244 | 0.3% → 0 | 10.7% → 4.1% |
| p-010 C c | 194 / 237 / 249 | 222 / 240 / 244 | 0.3% → 0 | 9.3% → 3.8% |
| p-011 C c | 209 / 239 / 249 | 226 / 240 / 244 | 0.4% → 0 | 6.4% → 3.3% |
| p-012 D c | 185 / 237 / 253 | 220 / 240 / 245 | 2.3% → 0 | 5.9% → 3.3% |
| p-013 D c | 183 / 236 / 253 | 219 / 240 / 245 | 2.7% → 0 | 5.9% → 3.1% |

Flat pages are left as they were. On crumpled pages the dark end rises by 7 to 36 levels
and the tint about halves; what is left is the hard-edged facets. Paper that was at 255
comes to paper white (245 or under): it was burnt out before and is not brought back.

Faint lines on sheet D, depth of the strokes as a share of the paper (middle window;
10th-percentile window in brackets), by ink:

| Page | | 100% | 70% | 50% | 35% | 25% | 15% | 10% |
|---|---|---|---|---|---|---|---|---|
| p-003 | before | 52.8 (42.4) | 44.0 (34.5) | 36.8 (29.6) | 26.4 (18.9) | 22.2 (18.5) | 15.4 (11.5) | 9.5 (6.7) |
| | after | 52.9 (42.4) | 43.7 (34.6) | 36.7 (29.6) | 26.3 (19.0) | 22.3 (18.7) | 15.4 (11.5) | 9.4 (6.7) |
| p-012 c | before | 39.1 (35.9) | 33.8 (29.7) | 27.2 (23.5) | 19.3 (12.9) | 17.5 (13.9) | 11.2 (8.4) | 6.9 (6.0) |
| | after | 39.1 (35.9) | 33.6 (29.8) | 27.1 (23.5) | 19.4 (13.0) | 17.5 (14.2) | 11.3 (8.3) | 6.9 (6.0) |
| p-013 c | before | 54.2 (47.5) | 43.6 (37.3) | 35.3 (29.2) | 24.0 (17.0) | 20.8 (17.4) | 13.5 (11.4) | 8.5 (7.1) |
| | after | 54.4 (47.6) | 43.6 (37.3) | 35.3 (29.3) | 24.1 (16.9) | 21.0 (17.4) | 13.4 (11.6) | 8.5 (7.2) |

No line lost depth; the share of wiped windows did not rise on any line. Nothing was
gained either: the letters burnt out on p-012's palest lines stay burnt out.

Wedge (steps 0% to 100% ink) and the light half of the ramp:

| Page | | Wedge | Out of order |
|---|---|---|---|
| p-003 | before | 240 210 180 156 131 103 79 64 46 32 26 | 0 |
| | after | 236 207 177 154 134 103 76 62 45 31 26 | 0 |
| p-012 c | before | 233 202 154 169 122 89 78 71 50 35 30 | 1 (a shadow lies across the 20% step) |
| | after | 237 200 153 165 120 87 76 70 49 35 29 | 1 (the same one; −11 where it was −15) |
| p-013 c | before | 234 201 156 174 127 86 76 73 50 36 28 | 1 |
| | after | 237 197 152 169 127 86 77 71 49 36 28 | 1 |

Ramp on p-003, first ten of 22 places: 224 209 198 184 173 162 156 147 131 121 before,
230 213 200 185 174 162 157 147 129 120 after. Text on the grey bars kept its depth
(61.7 → 61.7%, 61.1 → 61.0%, white on black 64.5 → 64.1%) and the bars their level
(182 → 179, 135 → 131, 27 → 26).

Reading, character error % (mean ± spread of 9 readings; lower is better):

| Page | Untouched | 1% darker | 0.8% brighter | After |
|---|---|---|---|---|
| p-001 B | 1.3 ± 0.8 | 1.6 ± 0.9 | 1.3 ± 0.9 | 1.7 ± 0.7 |
| p-003 D | 30.7 ± 2.2 | 29.5 ± 1.5 | 29.3 ± 2.0 | 31.9 ± 2.0 |
| p-006 B c | 27.1 ± 4.1 | 28.7 ± 3.8 | 28.4 ± 4.4 | 29.0 ± 3.6 |
| p-012 D c | 53.0 ± 2.7 | 52.4 ± 2.2 | 52.0 ± 1.8 | **37.4 ± 1.5** |
| p-013 D c | 49.3 ± 2.2 | 48.7 ± 1.1 | 49.2 ± 1.7 | **33.2 ± 1.3** |

Key recall on the crumpled sheet D pages went from 21% to 35% and 38%. The two flat
pages were read 21 times as well: p-001 1.7 ± 1.1 untouched, 1.4 ± 0.9 and 1.7 ± 0.9 the
controls, 1.4 ± 0.9 after; p-003 30.7 ± 1.7 untouched, 30.5 ± 2.1 and 30.0 ± 1.6 the
controls, 31.5 ± 2.1 after.

So: clearly better on crumpled sheet D, no change on sheet B, and on the flat sheet D
page about one point worse than the untouched copies. On the crumpled pages the gain
is whole lines: seven lines of the type ladder at the top of p-013, under the big
shadow, went from 22–28 wrong characters each (of 45) to 0–3.

The one loss found, on the flat page: the white-on-black line went from 13 wrong
characters of 48 to 22, and the line on 20% grey from 15 of 50 to 21 (21 readings).
It is this step's doing, not noise: the whole page 2.5% darker, or under a gentle
4% gradient either way, leaves both lines where they were (11–13 and 13–18). Yet the
picture there looks the same: the block got a smooth gain of 0.96 to 1.00, the strokes
kept their depth (64.5 → 64.1%), the bar its level (27 → 26). The cause was not found.
On crumpled p-012 the same white-on-black line got better (32 → 23). Whether Apple's
reader minds is not known.

Sheets A and C: corners found 432 / 240 / 355 before, 432 / 239 / 353 after; the
controls give 432 / 239–240 / 353–355, so that is the scorer's own jitter. Sheet C:
1751 patches on every page; matched 1751 / 1751 / 1727 / 1750 / 1737 / 1743 before, the
same after when both copies are laid on the truth by the same markers (`eval/c_scores.py`).
The scorer as it stands gives 1729 for p-010 after, because one marker corner is found
two pixels off and the rough alignment moves with it.

## The variants

All read 5 times unless said. "Wedge" is p-003's first five steps (240 210 180 156 131
untouched).

| Variant | What | Paper 5th pct, p-012 | Wedge | Reading p-006 / p-012 / p-013 | Verdict |
|---|---|---|---|---|---|
| untouched | | 185 | 240 210 180 156 131 | 27.4 ± 5.1 / 53.9 ± 2.7 / 49.0 ± 2.1 | |
| `fine` | EvenLight.swift's steps as they stand: 2 mm cells, closed over 8 mm, cells of another tint taken for pictures | 196 | **234 234 230 225 223** | 27.1 / 48.6 / 45.3 | fails: steps 0–40% made one |
| `half` | the same at half strength | 191 | 237 221 204 187 171 | 31.0 / 52.8 / 46.4 | fails: steps squeezed to half |
| `coarse` | only light broader than 25 mm (closed over 25 mm) | 192 | 233 201 172 149 125 | 27.9 / 51.4 / 47.8 | safe, useless: the closing rides the glare, the page comes out darker (middle 226), no more even |
| `free4` | closed over 4 mm, everything lighter than half its surroundings taken for shadow | 226 | **236 234 232 229 224** | **11.3** / 38.5 / 33.4 | fails the wedge; shows what taking out hard-edged shadows would be worth to this reader |
| `oracle` | `fine` with sheet D's grey blocks marked from the answer key | 217 | 238 209 180 155 129 | – | not an algorithm; a bound |
| `follow4-07` | closed over 4 mm, then followed through steps of 7% | 225 | 236 206 176 153 133 | 22.1 ± 2.8 / 37.4 / 33.2 | fails: the ramp's light half made one (224 209 198 184 173 → 233 229 226 221 218) |
| `follow8-07` | the same closed over 8 mm | 216 | 234 206 176 153 133 | 29.2 / 37.5 / 32.7 (9 readings) | passes |
| `tint8-07` | follow8-07, and a sharp step taken for light when it brings the page's own change of tint | 216 | as follow8-07 | – | never switched on: the tint the shade brings is too scattered to learn from the followed paper (scatter 0.5 to 1.1 of its size) |
| `unsq4-07` | levels above 240 un-squeezed before dividing | 224 | as follow4-07 | – | one window in 25 of the 10% line came back on each crumpled page, nothing else moved; not kept: one level near 254 stands for twenty before the squeeze, so this belongs before the squeeze, in the pipeline |
| **`crease_shadows.py`** | follow8-07; starts from the page's own paper level, channel by channel; paper recentred on 240; bright pixels squeezed by one factor | 220 | 236 207 177 154 134 | 29.0 ± 3.6 / 37.4 ± 1.5 / 33.2 ± 1.3 (9 readings) | passes |

What could tell a shadow from grey print, by the picture alone, and did not:

- **Texture.** A laser's grey is dots, but at 11 pixels a millimetre they are not seen:
  fine-scale scatter 2.6–3.0 levels on the 10–20% steps, 2.4–2.9 on shaded bare paper.
- **Sharpness of the edge.** Print's edges are 3.1–3.6 pixels wide (middle), shading's
  4.7–5.0, but a quarter of the shading's are under 3.7 and a quarter of the print's over 5
  (and the shading sample takes in some edges of text).
- **Tint.** Here it separates well (blue/red 0.72–0.77 in the shade, 0.98–0.99 on 10–20%
  print) because two lights of different colour lit the room. Under one light it would
  not, and a pale yellow box would look like shade. Not used.

The flattener knows the sheet's shape, hence each facet's slope to the light. That is the
cue the picture lacks, and it could not be tried here: these are output pictures with no
depth, and the depth map is too coarse for facets a centimetre or two across.

## What the kept variant does not do

- A shadow with a hard edge all round stays. Most of what is left on the crumpled pages
  is that.
- A printed tint that fades into the paper with no edge, and is wider than 8 mm, is
  followed and evened like a shadow. Sheet D's ramp is 6 mm tall and is spared by the
  closing; a taller one would not be. Shading.swift makes the same assumption.
- Print within about 7% of the paper's level over a wide area cannot be told from light.
- Burnt-out paper is not brought back. In the pipeline the squeeze toward 255 happens
  in the shading step before this one; doing this first might save some faint print on
  bright facets. Not tried: it needs the working pictures.

## Why it is off by default

On these pages it gave cleaner paper, lost no faint line, kept the steps in order and
read much better on crumpled sheet D. It stays off until it has been run in the app on real
scans and looked at, because the evidence is fourteen pictures from one room, read by a
reader the app does not use, of sheets printed in grey only; and because of the two
lines on the flat sheet D page that Tesseract read worse for no reason that could be
found.

## Files

- `crease_shadows.py in.jpg out.png [--dpi 287]` — the kept variant; the same steps as
  `Packages/FlattenKit/Sources/FlattenKit/CreaseShadows.swift`.
- `selftest.py` — the drawn pages of `CreaseShadowTests.swift`, run through the Python;
  prints the numbers `testMatchesThePrototype` expects.
- `eval/` — the measuring as it was run: `variants.py` (the variants above),
  `measure.py` (paper, faint lines, wedge, ramp), `ocr.py` and `lines.py` (reading),
  `c_scores.py` (sheet C under one alignment), `lib.py`. They want the pages and the
  rendered sheets, which are not in the repository: `PAGES=… TRUTH=… python3 eval/measure.py NAME`
  from a folder holding `out/NAME/p-000.png …`. Needs numpy, OpenCV, Tesseract.
