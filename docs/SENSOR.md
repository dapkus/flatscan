# What the depth sensor can and cannot see on paper

Measured 30 December 2026 on the 160 dev scans (one phone; no held-out scan was used), from the raw
depth and confidence maps, not from FlattenKit's surfaces. Rerun:

```bash
tools/sensor_study.py --captures ~/flatscan-captures --cache DIR
```

## In short

- On a flat sheet at 27–28 cm, one frame is **0.6–0.9 mm RMS** off a plane (95 % within 1.2–1.8 mm), in seven of eight scans; the eighth had a passing hole.
- **Averaging frames hardly helps.** Holding still and averaging 8–40 frames gives 0.6–0.8 mm. Only about 0.2–0.3 mm changes from frame to frame; the rest is the same each time.
- The error is smooth. The map has a reading every 1.5 mm, but an independent one only about every **12–17 mm**.
- **Smallest fold told from flat:** about **5°** with 50 mm arms where the crease is 100 mm long; about **2.6°** where it is 170 mm long.
- **Gentlest curl told from flat:** a radius of about **0.6 m** over 100 mm of paper, **0.2 m** over 40 mm.
- **Smallest step to believe:** about **2 mm**. Depth shows steps of 1.1 mm RMS (3.3 at worst) at the sides of single sheets, where the truth is 0.1 mm.
- No scan holds an object of known size, so scale and constant bias are **unknown**.

## The map

256 × 192 readings, raw (`smoothedDepth` false), mostly at 60 frames a second, stored to 0.05 mm. At
27–28 cm a reading falls every 1.45–1.51 mm; at 35 cm, about 1.9 mm. Consecutive maps are never identical.
[Published measurements](https://pmc.ncbi.nlm.nih.gov/articles/PMC10537187) put the laser at 576 dots
(64 emitters × 9). Spread evenly over our view at 28 cm that is one dot per 14 mm. This is not measured
here, but it agrees with the 12–17 mm above. The dots themselves do not show in the maps.

## 1. Noise on flat sheets

**Method.** Robust plane through the page, 10 mm in from its edge; height of each reading over it. The
eight sheets were picked by eye: four test sheets, two cards, two sheets on a laptop lid. The dev group
`mail-flat` is mostly letters with folds that stand up, so it cannot serve as a flat reference.
"No bow" also takes out a smooth quadratic. The paper's own bend is in all these figures, so they are
upper limits for the sensor.

| Case | Distance, mm | One frame, RMS / 95 % | Mean of n frames | One frame, no bow | Change in time |
|---|---|---|---|---|---|
| 141413 | 278 | 0.67 / 1.32 | 0.68 (32) | 0.49 | 0.26 |
| 141454 | 271 | 0.64 / 1.29 | 0.63 (8) | 0.50 | 0.24 |
| 141517 | 269 | 0.75 / 1.59 | 0.79 (32) | 0.51 | 0.33 |
| 141537 | 272 | 15.4 / 29.1 (a hole, below) | 1.64 (40) | 0.74 | 0.60 |
| 094807 | 280 | 0.86 / 1.71 | 0.77 (40) | 0.56 | 0.37 |
| 094826 | 277 | 0.82 / 1.67 | 0.65 (9) | 0.51 | 0.28 |
| 123917 | 279 | 0.84 / 1.83 | 0.80 (8) | 0.46 | 0.22 |
| 123938 | 282 | 0.61 / 1.17 | 0.59 (10) | 0.59 | 0.18 |

**Confidence** is worth obeying (3 mm or more inside the page, pooled):

| Confidence | RMS / 95 %, mm | Readings | Scans |
|---|---|---|---|
| 2, high | 0.87 / 1.84 | 168,729 | 8 |
| 1, medium | 3.4 / 6.8 | 1,184 | 3 |
| 0, low | 35 / 82 | 5,001 | 1 |

The low row is one event: in the first four frames of 141537 a patch of the flat page reads several
centimeters off. It is gone by the fifth frame, and the map marks it 0. The best photo falls in those frames.

**Near the paper's edge** (confidence 2, median of the eight scans):

| Inside the edge, mm | 0–5 | 5–10 | 10–20 | 20–40 | over 40 |
|---|---|---|---|---|---|
| RMS, mm | 1.7 | 1.5 | 1.1 | 0.8 | 0.5 |

Part of this is the plane fit, which leaves the edges out, and part may be paper lifting.

**Near the frame's border** the map bends toward the camera. Over 13 scans the median rise 6 readings
(9 mm) in from the border is 2.3, 1.8 and 3.3 mm on three sides of the sensor and −0.5 mm on the fourth;
by 24 readings (36 mm) it is 0.4, 0.1 and 0.4 mm, and −1.1 on the fourth. What lies there is mostly table.
Inside the page no pattern common to all scans is worth removing: taking out the other scans' mean
error helped four sheets and hurt four (one-off check).

**Distance.** The flat sheets all lie at 27–28 cm, so how page error grows with distance is **not known**.
Change in time, which every scan gives, is 0.19 mm under 26 cm, 0.23 at 26–28, 0.27 at 28–30 and 0.29
at 30–37 (6 to 38 scans each). 60 mm patches of table read 0.16–0.34 mm RMS off their own planes with
no trend, but only 16 scans have such patches.

**Ink.** Small and not settled. Under the 10 mm black and white squares of 141413 the depth ripples
by 0.10–0.15 mm at the squares' own pitch (amplitude). The fine error follows the paper, not the pixel, as the
phone moves, so print or the paper's shape causes part of it. The broad black parts of 141537 read 0.3 mm farther
than its white; with one sheet that is not proof. (One-off checks, not in the tool.)

## 2. White or smooth?

Smooth. For white noise, the mean of a 24 mm block would be 16 times steadier than one reading. The
part that changes in time gets only about 2 times steadier, as if readings were independent every 12–17 mm. The part
that does not change is smoother still. Averages over larger blocks go on improving more slowly, so
there is no single correlation length. This is an effective figure, not a count of laser dots.

Moving the phone does not fix it either: 40 frames of 141413 over 44 mm of travel, laid on each other
on the paper, average to 0.77 mm against 0.83 for one (one-off check).

## 3. Steps

**Method.** Head and tail edges of open books, only where the block's cut side faces away from the lens
(seen from the front it is a true ramp). Cuts are lined up on the edge the photo shows.

| Step | Sides | 10–90 % width, mm (quartiles) | 10–80 % | Half height, from the photo's edge |
|---|---|---|---|---|
| 20–30 mm | 8 | 10.3 (6.7–14.5) | 6.3 | 0.2 mm outside |
| 30–60 mm | 11 | 12.9 (5.6–22.0) | 4.2 | 0.7 mm outside |
| 5–20 mm | 1 | 36 | 29 | too few to say |

The place of a tall step is right to about a millimeter. Its top is rounded: 4 mm inside the edge the
depth shows 84–89 % of the height, at 8 mm 90–93 %, at 12 mm 95 %. On a 25 mm block that is 4 mm low at 4 mm in. Some
of the tail may be pages that truly droop. Low steps, the ones paper makes, are not covered; an earlier study
([HISTORY.md](HISTORY.md), "At a lifted edge") found mixing over 20 mm where the table is 8–15 mm below.

**Smallest step.** Against the error inside a page, a straight step of 0.5–0.9 mm with 100 mm of length
would show. A real side also changes material, and there depth invents steps: at 19 sides of single sheets
and cards the median is 0.56 mm, RMS 1.14, largest 3.29, in both directions. So: 2 mm is the least to
believe, 3–4 mm to be safe. One sheet of paper is never seen.

## 4. Folds and curls

**Method.** The shape is fitted, with a free plane, to every window of the eight real flat error maps.
That gives what flat paper itself appears to do. The figure is the size that beats 95 % of flat
windows and is found 95 times in 100, after blurring the shape as the sensor does (sigma 5 mm, from the
steps; 12 mm in brackets, for the 20–40 mm wide creases in BACKLOG F31). Place and direction are taken as known.

| Fold, 100 mm of crease | arms 20 mm | 30 | 50 | 70 | 90 |
|---|---|---|---|---|---|
| One frame | 6.1° (9.2) | 4.9° (6.3) | 5.0° (5.5) | 4.0° (4.2) | 4.1° (4.2) |
| Mean, phone still | 5.5° (8.4) | 4.6° (5.8) | 4.3° (4.8) | 3.8° (4.1) | 3.8° (3.9) |

| Curl over | 40 mm | 60 | 100 | 140 | 180 |
|---|---|---|---|---|---|
| One frame, largest radius | 220 mm | 390 mm | 600 mm | 1040 mm | 1280 mm |
| Mean, phone still | 240 mm | 410 mm | 700 mm | 1110 mm | 1380 mm |
| Rise in the middle, one frame | 0.9 mm | 1.1 mm | 2.1 mm | 2.4 mm | 3.2 mm |

- With 170 mm of crease and 50 mm arms the fold limit falls from 5.0° to 2.6°.
- When the crease's place is not known, one flat window in twenty shows a fold of 3.2–5.3°.
- Eight sheets is few. Leaving any one out moves the 50 mm fold limit between 3.7° and 5.9° and the
  100 mm curl between 530 and 835 mm.
- **Fold or curl?** This table is "bent or flat". Telling a fold from a roll of the same turn is harder and is not
  computed here; with 10 mm or more of blur, depth alone cannot tell a sharp crease from a tight roll.
- **More frames** are not independent: the changing part of one frame goes with the next frame's by 0.1–0.5 (correlation, one-off check), and most of the error never
  changes. No number of frames from one place gets much under these limits.

## 5. What only a reference can tell

| Unknown | Test |
|---|---|
| Error with distance, frame border, how much of the 0.6 mm is paper | A bare, matte, flat wall or a sheet of glass with paper taped flat to it, square on, at 25, 30, 35, 45 and 60 cm. Three scans each, the phone turned half round for one. |
| Scale and constant offset | The same wall with the phone on a stand; measure lens to wall with a ruler at 25, 35 and 50 cm. Only the differences are needed for scale. |
| Low steps | A closed hardback, thickness measured with a ruler, on a table; then stacks of cards or paper of about 2, 5 and 10 mm. White paper on top **and** under, so material does not change; once more on the bare table. |
| Ink | One sheet, half solid black and half white (laser print), and one with a gray ramp, taped to the glass. Scan, turn it half round, scan again: what turns with the sheet is ink. |
| Folds | Card creased to 5, 10 and 20° over a cut wedge, 50 mm arms; and the same card rolled over a tube of known radius. |
| Book gutter (light bouncing between pages) | Two boards taped into a V of 90 and 120°, white, then with one side covered in black paper. If the valley's depth changes, light bounces. |

The wall and the step come first: they settle most of the table.

## 6. Against FlattenKit's own figures

| Constant | Assumes | Measured | Verdict |
|---|---|---|---|
| `SensorFacts.depthPointSigma` | 1.5 mm a point, each on its own | 0.6–0.9 mm, shared over 12–17 mm | Too large for one point. As independent readings 1.5 mm apart it would still claim about 0.15 mm for a 15 mm patch, where the error is about 0.5: there it is too trusting. |
| `SensorFacts.singleReadingSigma` | one reading is 3 times worse than a stack | the same to within about a quarter (0.61–0.86 against 0.59–0.80 mm; 141537 left out) | **Disagrees.** |
| `Synthetic.noiseSigma` 3 mm, `noiseCorrelationRadius` 0; STOCKTAKE "2 mm a reading" | large and white | under 1 mm, smooth, mostly fixed | **Disagrees twice.** Averaging in the simulator helps far more than on a phone. |
| `SimCapture` noise | ±1.75 mm, white (1 mm RMS) | size about right, smooth | Wrong kind. |
| `FoldFitLimits.minFoldAngleDeg` | folds from 1.5° count | 2.6–5° | **Under the noise** when depth is the only witness. |
| `SensorFacts.outlineShrink` 4 mm, `AnalysisLimits.edgeMargin` 6 mm | the edge spoils 4–6 mm | 84–89 % of a tall step at 4 mm, 95 % at 12 mm | Short for lifted sheets; lying flat it matters little. |
| `FoldFitLimits.blockSize` 20 mm (and twice that) | errors shared within 20–40 mm | still shared at 36 mm | Right idea; may still count too many readings. |
| `SheetMesh` comment, "smooth over a centimetre or so" | 10 mm | 12–17 mm, with a longer tail | Slightly short. |
| `SheetMesh.gateQuiet` 0.5, `gateLoud` 1.0 mm | patch averages under 0.5 are noise | patch means spread 0.2–0.5 mm | Agrees. |
| `Spread.valleyDeepMM` 3, `heightStepM` 6, `bentRMS1MM` 3.5 mm | | all above the limits here | Agree. |

These are readings, not proposals: SheetMesh's comment says other values of its sigma were tried on real pages and were
worse. Any change needs the evaluation loop.
