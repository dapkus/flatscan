# FlatScan: Backlog

**The rule.** Finish work in the pull request that starts it, or write what is
left here in the same pull request. Nothing stays half done without an entry.
Delete an entry in the pull request that finishes it.

This is the one list. [PLAN.md](PLAN.md) says what is true now,
[PRD.md](PRD.md) section 9 what matters most, [HISTORY.md](HISTORY.md) what was
tried. Gathered 2026-12-29, at version 0.56, from the docs, code comments,
issues, pull requests and branches. Entries are grouped by kind, not ranked.
Sizes: S, M, L. Numbers are case numbers or issue and PR numbers.
"Unconfirmed" means the repository did not settle it.

## Half-done

Started and not finished. Each says what finishes it.

- **H1. Outline by one score** (L). The judge chooses only where its first
  choice is a spread or the old rules are not sure; elsewhere the rules still
  choose. Step 3's test never passed, and the surface fit does worse with a
  better outline on 083612 and 083624.
  *Finish:* the judge chooses everywhere and the rules it replaces are deleted
  (STAGES steps 4 to 6, with the Vision masks as proposers), or write that the
  rules stay and stop. Close draft PR 154 either way.
  *Tried, 2026-12-30:* Apple's subject mask as a proposer (HISTORY, same day). No gain: 124 of 160 before
  and after, 2 mended (100824, 122121), 2 broken (191026, 162312; the second loses print). The mask is right
  where we are wrong on 13 of 36, but nothing the judge measures tells those from the books where the mask
  takes in the cover or the page block, and where rules are sure the judge is not asked at all. Not built.
  *Wanted before a second try:* (1) a term that tells a sheet's own edge from the edge of what lies under it,
  on all candidates. Tried and too weak: the step in depth at the side, the rise of the surface inside it, the
  share of the mask left out or taken in, the side running along the mask's rim. Untried: the depth fitted
  inside each candidate (how far the part one has and the other lacks stands off the other's surface), and the
  mask's own outline rather than its hull (a fanned page block is ragged, a sheet's side is not).
  (2) The judge asked everywhere: with the mask in the pool it gets about 117 (4 mended, 11 broken), so the
  mask does not mend the judge's faults. (3) A guard for a mask on the wrong thing: on 100942 it lies on a dark
  thing beside the note and the judge prefers it once asked; on 142125 it holds 62 % of the page.
  (4) A round item (100957) wants the smallest rectangle, which is right on 89 of 160 against 101 for the
  4-corner cut; both were proposed. The capture sidecars `subject_mask.json` stay as an input for this.
  From: STAGES.md section 6; STOCKTAKE.md section 4; PR 154; issue 105.
- **H2. One answer to "is this paper"** (M). The variants were gathered in
  `PaperModel.swift` but never made to agree, because that changes pictures.
  *Finish:* one paper mask, used by search, trim and light, scored on dev.
  From: PLAN_DIARY.md "Cleanup"; STOCKTAKE.md section 1.
- **H3. Stage cleanup leftovers** (M). Limits still unnamed, some 15 option
  fields that no code reads, the edge sensing done twice, `trim` still inside
  the driver, and no per-stage tests as issue 96 asks.
  *Finish:* do them with no picture changed, then close issue 96; or close it
  and delete the dead fields only.
  From: STAGES.md lines 230 to 245 and 1530;
  `Stages/Unroll.swift:30` ("stay there for now"); issue 96.
- **H4. Parallax and the guided sweep** (L). A rescan may ask the person to
  slide the phone, and flattening uses the photos only if "Sharpen creases from
  all photos" is on. It is off: no clear gain on mail, and it stretched print
  on one sweep.
  *Finish:* prove it and turn it on, or remove the sweep, the switch,
  `ParallaxRelief` and what only they use.
  From: `FlattenCapture.swift:101`; HISTORY.md 2026-12-22 (code deleted);
  PLAN_DIARY.md.
- **H5. A clean default look** (M). Tried twice; the default is still
  Original. Clean still pales a hatched disc (094301) and a lilac panel
  (100333), adds a light veil on 114130, and Vision reads numbers worse as
  paper gets whiter. A yellow cast and hard shadows stay.
  *Finish:* Vision reads Clean no worse than Original, then make it the
  default; or drop that aim and fix only the lost tints.
  From: PLAN.md (e) before this file; HISTORY.md 0.41; PRD D4.
- **H6. Text layout** (M). Layout is the default, but its limits were never
  tuned against Vision. A paragraph does not cross columns, lists do not nest,
  and the `.txt` export is still one printed line a line.
  *Finish:* tune on the app's reader and fix those three.
  From: HISTORY.md 2026-12-15 (reading order); SPEC.md "Text"; README.md.
- **H7. Repair the test set and the scores** (M). Gutter marks were remade.
  Left: weigh results by the two uses; report by group and document; refresh the
  Mac baselines (71 dev, 33 held-out cases); score what the person gets; nine
  outline marks name another photo than the one flattened, unchecked.
  *Finish:* all five.
  From: PLAN.md (b) before this file.
- **H8. Release train settings** (S, the owner's). The default branch is a
  session branch and `main` is unprotected. The scheduled train reads its
  workflows from the default branch, so that branch must be brought up to
  `main` after every merge, and no rule stops a merge on red. The Auto-merge
  workflow, which did nothing, is deleted; merges are by hand.
  *Finish:* make `main` the default branch and require the five fast checks.
  From: DEVELOPING.md "The release train".
- **H9. Apple's document reader trial** (S). Built, off, never tuned; it failed
  "no page worse". Held for the layout stage (I4).
  *Finish:* close PR 86 and delete the branch; keep a note with I4.
  From: PR 86; PLAN_DIARY.md.
- **H11. Fold length from the paper's sides** (S). `--fold-length` was built and
  never scored; it is not on `main`.
  *Finish:* score it once, or delete its branch.
  From: PR 92 (closed, not merged); issue 107.

## Deferred fixes

Known faults, seen and left.

### Outline and edges

- **F1. Outlines still wrong** (L). About 33 of 156 dev outlines. Largest
  causes (counted at 0.48): a dust jacket's flap taken for the page (six), the head of a raised
  page block (seven), a side placed wrongly after a right search, curled
  letters, crumpled sheets. From: HISTORY.md 2026-12-26.
- **F2. No page found** (M). 160221, 171243, 095100. White paper on white with
  no step in depth is not found either. From: HISTORY.md 2026-12-26;
  PLAN_DIARY.md.
- **F3. 083143 and 144909 not brought to Letter** (M). Three sides seen; one
  lies 8 to 10 mm out. 143532 and 144909 also measure worse against the print
  than at 0.49. From: PLAN.md "Left open at 0.53"; HISTORY.md 0.51.
- **F4. 130903 cut 15 mm inside the page** (M). The fix tried cuts into a photo
  on 114521. Wanted: a sign that tells a block's leaves from the page. From:
  PLAN.md "Left open at 0.53".
- **F5. 190800 left page's top corner** (S). About 110 px low. From: PLAN.md
  "Left open at 0.53".
- **F29. Outline takes in the fanned block beside the top sheet** (M). 211149 and
  211207: overlap 90.9% and 86.4%, left corners 150 to 280 px outside the top
  sheet's edge. On 211207 the top left corner also sits low and clips a blank
  wedge (1.7% content cut). The page rule leaves the block out. From:
  EVAL_LOOP.md "What is the page".
- **F6. Traced edge lies on the table** (M). About 2 mm out on loose sides was
  mended at 0.50; 121134 and curled or raised sides still need the paper-kept
  stage to hold a tighter outline (unconfirmed how much is left). Curled ends
  keep table and wave, also with an outline drawn by hand. From: HISTORY.md
  2026-12-26; PLAN_DIARY.md.
- **F7. Things that are not flat rectangles** (L). Round things, paper on a 3D
  object, tented notes, a page that is not a rectangle. Flat ones: F35. From: PLAN_DIARY.md;
  STOCKTAKE.md.

- **F35. One outline does two jobs, and both assume a rectangle** (M). The four corners say where the paper is
  and also what frame to unroll it into. On a rectangle these are one thing. On a round item (100957) or a torn
  receipt (20261229-000011, 000052) they are not: the paper's rim is any shape, and the frame is a choice. Seen:
  a ragged or leaning side taken for a side of the rectangle (F32, and the squaring mended in 0.62), and the
  round item needing `any_turn` in its mark. *Wanted:* the two kept apart. The rim: the paper's own outline, any
  shape, from the photo (`subject_mask.json` is there; its outline, not its hull, is untried, see H1). The frame:
  a rectangle round the rim, turned by the print's lines or, without print, the rim's longest straight side;
  never squared to a side that is torn or curved. What lies in the frame and off the paper is left white or as
  photographed, not stretched to fill. A rectangle must come out as it does today: the rim enters as evidence
  and as a proposer, not as a rule before the others. *Evidence so far:* three scans of two things, so no limit
  can be set from the dev set. The reference set's two odd shapes (REFERENCE_SET.md section 4) give a first
  outside measure. Small and non-paper objects stay held as I2. From: owner, 2026-12-30.

### Books

- **F8. Two gutters outside tolerance** (S). 170948 (2.95 mm) and 170924 (3.1;
  2.4 allowed). The cut looks right; the marks are converted ones and want
  making again on the photo. From: HISTORY.md 0.56.
- **F9. Print bows by the spine** (L). Ten dev pages have a rule more than 1 mm
  off, worst 2.88; on 160458 p1, 131326 p2 and 182443 p2 no print guide reaches
  the spine. Depth reads the valley too shallow; a model of that is the way in.
  171822 p2 got worse at 0.55. From: HISTORY.md 2026-12-28; PLAN.md "Left open
  at 0.55".
- **F10. Light still has yes-or-no steps** (M). A millimetre of a crease can
  turn them. From: PLAN.md "Left open at 0.55".
- **F11. A book page's gutter side** (M). Page shape there is the depth's, not
  the print's; the gutter's shadow stays; few photo pixels (about 225 DPI).
  From: PLAN.md (d) before this file.
- **F12. Right-to-left books** (S). Pages come out in left-to-right order. From:
  PRD B5.
- **F13. Upside down or sideways** (M). 143837 and 130929. The order of pages
  of a book scanned upside down is not proven on a phone. A turn belongs to the
  reader. From: HISTORY.md 0.35; PLAN.md (a) before this file.

### Flattening

- **F14. Paper lost at creases** (L). 1.2 to 3.2 mm a crease; depth rounds the
  fold off. The off switches that half-mended it were deleted. A row at a fold
  can still come out tall (084054, on a narrow footing) or arched (143806).
  From: issue 107; PLAN.md "Open problems" before this file; HISTORY.md 0.51.
- **F15. Page size** (L). Not within the spec's 2%: depth scale, lost folds,
  lifted ends; pages whose sides disagree by over 1.5% are not stretched.
  From: PLAN_DIARY.md "Open problems" 4.
- **F16. Crumpled paper** (L). Depth cannot see fine wrinkles. From:
  PLAN_DIARY.md "Open problems" 2.
- **F31. A curl taken for a fold** (M). 20261229-000011, a curled till receipt with nothing folded, is fitted as two
  panels: a fold of 4.9°, from depth, 55 mm from the torn end, where the paper rolls up. 000052, the same receipt
  curled less, is one panel. The print is not turned by it (that was the squaring, mended in 0.62), and the mark says
  good. Depth does not tell the two apart at this size: the fit's score ties (curve 0.32 mm, panels 0.33), and a real
  crease reads through LiDAR as a turn 20 to 40 mm wide, as this roll does. On the 109 creases of the flat-panel fits
  of 63 dev scans, a turn rounded over 32 mm or more fits best on 63, among them 28 of the 50 steeper than 15°.
  *Wanted:* a sign from the photo that tells a crease (the light steps within a millimetre or two) from a roll (it
  changes over centimetres), weighed with the depth's turn. Same fault, from books: a curved page fitted as folds.
  *Tried, 2026-12-30:* the bend of print lines. It fails: on 14 of 15 loose dev pages the print runs along the
  fold or roll, so no line crosses it. The same kink-or-bend test on the paper's two sides, which do cross, told
  18 folds from 5 non-folds on 20 scans, but by a margin of 0.06 on labels made by one eye, and it is noise under
  about 4° of turn, where this receipt sits. Not built. Before any limit means anything, the dev set's creases
  (109 on 63 scans) need marks of fold or no fold. The light-step sign is untried.
  From: HISTORY.md 2026-12-29.
- **F32. A side a few degrees off still squares the page** (S). A side that leans 3 to 5.5° from the others is still
  taken for a side of the rectangle: 154432, 100824, 161909, 144909, 100957, 122121. So is any lean on a sheet the
  size of a common paper (083800, a curled letter, 6.7°). On most the outline or the unrolling is at fault there.
  Whether the print is turned by it was not looked at. From: STAGES.md "A torn end".
- **F33. A page cut by the photo's border and marked good** (M). Seen on drawn pages
  only. Where the border cuts a letter nearly parallel to its side, the outline's cut side can be
  laid about 1 cm inside the photo: `pageOnPhotoBorderMM` is 0 and a page missing about 3 cm
  is marked good. In `DrawnPagesTests`: `off-the-edge` with aside 480 and roll 3; aside 380
  and roll 20 with seed 3. The scene CI draws loses a corner instead, and is marked rightly.
- **F34. A book left whole for a second and third fold** (M). Seen on a drawn book only, with
  the same shade on both sides of its gutter: with some noise the fit finds three folds, not
  one, no gutter is found, and the uncut book is marked good. The scene CI draws is shaded on one
  side, and was cut in each of twelve drawings.
- **F17. Lens distortion is not corrected** (M). From: PLAN_DIARY.md.
- **F18. Cast shadows stay** (L). Telling shadow from grey print needs colour,
  grain or depth. Glare brighter than the paper stays too (162312). From:
  PLAN.md "Later" and (a) before this file.
- **F19. Reading** (L). Tiny print, blur, handwriting, lines Vision drops.
  083800 and 144808 read worse since 0.50; Vision's numbers on 094807 change from
  run to run. From: PLAN_DIARY.md; HISTORY.md
  0.50.
- **F20. Speed** (M). All on the CPU; the mesh solver and trim are still serial;
  the spec's 2 s a page is not met. From: SPEC.md "Output quality targets"; PR
  57.

### The mark, the scan screen and the app

- **F21. Verdict misses** (M). 171328 and 123938 (a strip of jacket or paper
  kept), 233545 and 154432 (a smear), 100304 (ragged edge); cast shadow and the
  gutter's own shade (114405); edge faults on 143058, 083143, 170948, 171421,
  whose marks by eye are of older pictures. 211149 and 211207 say "good": by
  eye, 211149's right page is soft and doubled over its outer half, and 211207
  keeps curl by the spine. From: STAGES.md section 7; PLAN.md (a) before this
  file.
- **F22. Verdict false alarms** (M). 22 good pages marked on the 156 dev cases. `few-readings`
  makes many; it can become told-only once terms exist for raggedness and extra
  material. `checkPageMotion` leaves windows of 4 to 7 readings unchecked. The
  other limits are guesses. From: PLAN.md (a) before this file.
- **F23. Words say more than the evidence** (S). "The phone or the page moved",
  "may not be quite flat". From: `PageEvidence.swift:276`,
  `ScanQuality.swift:445`.
- **F24. "Move closer" said falsely** (S). 185528, 121334, 160637, 121134,
  160221. From: HISTORY.md 0.46.
- **F25. Live outline** (M). One corner wanders; a thick book's drawing cuts a
  corner; it is not followed in the room; shapes cannot be replayed without
  depth in the log. From: PLAN.md "Later" before this file; PRD C2.
- **F26. Scan start and end** (S). "Move back a little" holds at 25 to 27 cm
  (the owner's call); flat pages end "good" on one photo; a wide page can show
  "Move back" with no page found. From: HISTORY.md 2026-12-15; PLAN_DIARY.md
  "App validation".
- **F27. Scans are lost when the app is deleted** (M). Whether to keep them in
  iCloud is an open question. From: PRD D5 and section 10.
- **F30. `exposureOffset` is -Infinity on a first still** (S). Seen on 0.52
  (222336) and 0.56 (211149, still 0). Cause unconfirmed. Find where it is
  written and whether anything reads it.

## Unverified

Built, and not shown to work where it matters.

- **U1. Nothing from 0.36 to 0.62 checked on a phone** (M), beyond the owner's
  remarks: live outline, book pages, looks, landscape, Adjust edges, the new
  marks, the time to read two book pages. From: HISTORY.md "Not run" lines.
- **U2. Older phone checks** (M). [EVAL_TASKS.md](EVAL_TASKS.md) lost on 2026-12-29 the
  lines that tests now cover. The rest was written up to 0.10 and not compared with today's
  screens. Do that, then run it.
- **U3. Power log and photo repair never run on a phone** (S). Look for `power`,
  `stillFaults` and `cameraFrom` in new captures. Whether a video frame's pose
  would serve for a bad one is not measured. From: HISTORY.md 0.54.
- **U4. Battery use not measured** (S). A few sessions of ten minutes or more
  off the charger, read with `tools/power_report.py`, before any change. The only
  power session so far is 0.6 minutes (0.56, 3 scans, CPU 1.83 s/s, 217
  searches, no charge drop, heat fair). From: PRD P2.
- **U5. The held-out set has not been run on recent versions** (M). It has no
  marks by eye. 28 book spreads filed after 15 December may still lack
  transcripts (unconfirmed). From: PRD section 7; PLAN_DIARY.md.
- **U6. The mark's newer terms** (M). `cast-shadow` rests on one book in one
  sitting. `page-beyond` rests on search candidates; no dev outline fires it.
  From: PLAN.md (a) before this file.
- **U7. Gutter and outline changes rest on few scans** (S). The faint-line cut
  wins on two; the step-up rule on two. The torn end (0.62) rests on two scans of one receipt, and its limit on
  the gap between them and a book whose outline is off. From: HISTORY.md 0.49, 0.56, 0.62.
- **U8. Measurements owed** (S). A ruler on the printed sheets, the notebook
  page and the letter; office paper beside coated; the Phase 1 test (ten pages
  to one PDF in a minute) never timed; the tri-fold straight-line check not
  formally passed. From: PLAN_DIARY.md; EVAL_TASKS.md D.
- **U9. Scans wanted** (S). Other books under other light, with a hand's
  shadow; a receipt, a plain letter, a long ruled table, two or three columns, a
  paperback scanned hands off. From: PLAN.md (a); PLAN_DIARY.md.
- **U10. A test that may skip** (S). `OutlineStabilityTests.swift:68` skips when
  its premise no longer holds. Unconfirmed whether it skips today.

## Held ideas

Recorded. Do not build until the owner says.

- **I1. Agent inbox** (M). A Drive folder; a searchable PDF and a Markdown file
  a document; append-only; agents keep their own ledger, since a Drive
  connector may refuse to move files it did not create. Open: Files picker or
  Drive sign-in; else iCloud by way of the Mac. Needs I3. PRD E7.
- **I2. Small or non-paper objects** (M). Box the object; correct perspective
  when depth shows tilt, never at the cost of documents. Say case 100957.
- **I3. Markdown view and export from the layout stage** (M). PRD E6.
- **I4. Layout stage** between flattening and reading (L). Regions with a kind
  and an order; one block when unsure. Uses PR 86.
- **I5. Book mode on a stand** (L). Phone still, page turns seen, hands
  ignored. PRD C8.
- **I6. Two-lens parallax** on a stand, for gutter and fold lengths (L).
- **I7. Motion polish** (S).
- **I8. Flattening in the cloud** (L). PRD F9, planned later.
- **I9. Depth error model, judging the result, fitted weights, learned paper
  mask** (L). Stages 2 to 4 of STOCKTAKE.md.
- **I10. Spec features not built** (L). HEIC and TIFF; Google Drive sign-in;
  choosing a page size; default folder and names; re-enhance; a quick pass
  before the fine one; debug overlay and one developer switch; discard
  originals; labelled values and addresses; a language-model pass; the v3 list
  (markup, merge and split, import, passwords, search, batch mode, card modes,
  Word export, shortcuts, more destinations). From: SPEC.md.
- **I11. Before anyone else uses the app** (M). Upload off or asked for; licence
  checks before a paid release; App Store assets, privacy labels, accessibility.
  From: PRD 5.8; PLAN.md "Standing rules"; PLAN_DIARY.md.
- **I12. Raw motion readings** (S). Kept in `motion.bin` to correct rolling
  shutter later; nothing reads them. Use them or stop recording. From:
  CAPTURE_FORMAT.md.

## Chores

- **C1. The app has few tests** (L). Documents and pages have unit tests
  (`App/FlatScanCaptureTests`), which cover issue 101, and most of 99; `ButtonsUITests` presses the buttons. Left:
  - issue 99 asks that a failed save names the change that was not saved; the
    app says only that the document could not be saved;
  - the test sheets' PDF, which no test opens;
  - of issue 102 (uploads, `UploadTests`): iOS itself pausing the app in the middle of a send,
    which the tests imitate; and a real bucket, which only "Test upload" on a phone tries;
  - of issue 100 (recovery, `RecoveryTests`): a scan stopped before it joined its document,
    or while Retake or Keep was asked, is kept in Captures but is no page; "Process again" or
    Adjust edges stopped before it began to write is not taken up again, and the old page
    stays; a Manual scan is not taken up again by itself;
  - replaying a recorded `scan.trace` through the player.
- **C3. A late record of real scans seen in a release** (S). The Mac has left records for the kits
  up to 0.63, and releases show those that came before the build. No record has yet come after its
  build, so the workflow Late record has not had to change a real release.
  *Finish:* when one does, see that its figures were written into the release.
- **C4. The tools' tests miss some yardsticks** (S). What counts as a right
  outline (`RIGHT_OVERLAP`) and as a right gutter where the mark does not say
  (`GUTTER_TOL_MM`) is now pinned in `test_page_scores.py`; what counts as shade
  (`SHADE`) in `test_drawn_scores.py`. Nine rules were loosened in turn: one still
  goes unseen, `PAPER_FLOOR` in `tools/shade_added.py`, which has no test file of its
  own. *Finish:* a test of `shade_added.py`, and try the rules not tried. From: PR 195.
- **C5. `tools/evenness.py` is not in the eval loop** (S). Run by hand.
- **C6. Scorer does not read `any_turn`** (S). Round items still count. From:
  EVAL_LOOP.md "What is the page".
- **C7. Marks to look at again** (S). 100957, 155904, 130810, 095100, 182010,
  121717, 160153, 131326, 134510, 182043, 122326, 161909. From: HISTORY.md
  2026-12-26.
- **C8. Benchmark against Apple Notes, four corners and one plane** (M).
  Issue 104.
- **C9. Issue 106, manual corners** (S). "Adjust edges" shipped in 0.29. Check
  the rest of its list, then close it.
- **C10. Stale words** (S). README.md and SPEC.md say a spread is not split;
  PLAN.md "Testing" counts are old; SPEC.md is "as of 2026-12-22";
  `SheetMesh.swift:3` calls the net off by default.
- **C11. Delete `claude/swipe-crash-before` and `claude/verify-step14-trial`** (S). Trials, marked
  not to be merged. A cloud session may not delete branches.
- **C12. Prune branches** (S). About 175 remain, many merged; check each before deleting.
- **C13. TODO comments in code** (S). Only in copied third-party files:
  `PortableMaths/__rem_pio2_large.c:414`, `StbJPEG/stb_image.h:1334`, `:1360`,
  `:1361` (and "for now" at `:4051`). Leave them.
- **C14. An export stalled once in CI** (S). `ExportTests.testMarkdownKeepsTheShapeOfThePage` waited out its 60 s
  on 2026-12-29 (job 162565125582), on a Mac that was not slow: the other 16 export tests took 38 s together. The commit
  had the reader's choice of turn off, which an export does not use. Not looked into. If it comes again, find
  what the export waits for; a longer limit would hide it. From: PR 213.
- **C15. A press on "Scan" or "Manual" is lost now and then** (S). In the simulator, with the simulated
  camera running: 6 of 80 presses, then 0 of 80 and 0 of 16. The guess was that the camera's
  readings redraw the switch between the press and its answer, as with the page's row of choices (0.57). Drawn
  again only when the mode changes, it still lost 2 of 240 and 1 of 240: fewer, but no proof, so the change and
  its test were left out. Not known whether a phone does it. The button tests do not press the switch; the
  tours do.
  *Finish:* find where the press goes (a log of touches, as for 0.57), mend it, and test it.
  From: `ButtonsUITests`, VERIFICATION step 12.
- **C16. Bisect started by a red train** (S). The search was run on CI from a trial branch with faults put
  in on purpose. Not seen yet: the train starting it, and a start by hand, which GitHub allows only once
  `bisect.yml` is on the default branch.
  *Finish:* at the first red train, see that the run Bisect started and that it named the right merge.
  From: VERIFICATION step 14.
- **C17. Build the app once for both halves** (S). Each half of `app-screens` builds the app for itself, 11 to 18
  minutes. Building once and sharing the build might bring each half under 25 minutes. Untried.
- **C18. A held press taken for a tap** (S). In the simulator a 1.2 s hold on a page's row once opened the
  page, not its menu: the app stood still for 1.07 s of the hold. The tests now hold for 5 s; three clean
  runs are thin proof against a fault seen once in six. What stalled the app was not traced (the runner's
  load was over 200). Not tried on a phone.
- **C19. The reference scorer without a flatbed** (S). With no twin, `score.py --set` takes the print scale as
  1.000 and refuses a book. Wanted: a print scale read from `notes.txt` (the ruler's measure), and a book page
  scored on words alone from `B02L.txt`. From: REFERENCE_SET.md section 2; the owner has no flatbed.
