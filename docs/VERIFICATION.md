# Verification

How we show, for each release, that the whole app still works. Written
2026-12-29, at version 0.56. Sections 1 to 4 say what is true now; 5 to 8 say
what is to be built.

## 1. The rule

**A fix for something that used to work ships with a test that fails without the
fix.** The pull request says that the test was seen to fail, and adds a line to the
table in section 4.

Where no automatic test is possible (the camera, the depth sensor, ARKit, a real
upload, the install), it adds a line to the phone checklist in section 6 instead,
and says why no test could do it.

## 2. What is checked today

| Check | When | What it proves | What it does not |
|---|---|---|---|
| `flattenkit-linux`, `flattenkit-macos` | Each pull request, each push to main | 627 kit tests pass, on drawn pages and made-up depth. The Mac job also builds the evaluation's copy of the app's reader. | Anything in the app. Quality on real paper. |
| `tools-tests` | The same | The tests under `tools/` pass on made-up pages: the yardsticks measure what they claim. | Any score on real scans. |
| `capture-app` | The same | The app compiles for a phone. | That it runs. |
| `app-unit-tests` | The same | 29 unit tests of documents and pages (`App/FlatScanCaptureTests`) pass in the simulator, and the UI tests compile. | The screens, but for one test of the page screen's look. |
| `app-screens` | Pull requests that touch `App/` | Seven UI tests in the simulator: five tours of the screens, two simulated scans. | It is not required. When it fails, the run still shows green (`continue-on-error`). It never runs on `main` as merged. |
| TestFlight | Twice an hour, if `main` moved | Kit tests pass on `main`, then it uploads. | It does not wait for the app's UI tests or any score. It keeps no record beyond a tag and the log. |
| `tools/eval_loop.py` | By hand | Outline, gutter, mark and reading on 156 real scans, against an earlier build. | CI cannot run it: the scans are private. |
| `tools/same_bytes.py` | By hand | Which dev pictures a change moved. | Whether they moved for the better. |
| The phone | When the owner scans | Everything real. | There is no fixed list, and no record. |

Four weak points:

1. **A build can go out with the app's own tests failing.** Nothing stops it, and
   nothing in the build says so.
2. **A failure on the first try is hidden.** A failed UI test is run once more, and
   only the second result counts. Of the last 19 finished runs that passed, 6 had a test
   that failed first. In four it was "The Shape tab shows no shape"; in two, the
   sideways scan. We do not know whether the machine or the app is at fault.
3. **Quality is checked only when someone remembers.** The last changes were scored on
   Linux. HISTORY records no recent run of the held-out set, the app's own reader on
   the Mac, or the phone.
4. **`main` is not protected.** A pull request can be merged while its checks are red.

## 3. Coverage

**Kit** is a unit test in FlattenKit. **App** is a unit test of the app's own code. **Replay** is a kit test on the numbers logged by a
real scan. **UI** is a simulator test. **Eval** is the dev set, run by hand. **Phone** is
by hand. "Covered" means an automatic test would fail if it broke. Something only Eval or
Phone checks is "partly" at best.

### Capture

| Function | Verified by | State |
|---|---|---|
| Find the page live and follow its outline | Kit, Replay, UI with a drawn page | Partly: Apple's page finder on a phone is not tested |
| Cues: move closer, hold still, too near | Kit, Replay, UI | Covered |
| Start by itself, once a page | Kit, Replay, UI (two pages) | Covered for single sheets; no simulated book |
| Tap the shutter; end a scan early; Retake or Keep after time runs out | None | Not |
| Take the sharpest photo; refuse or mend a bad one | Kit | Partly: the app's own part is not tested |
| Flashlight and the offer to use it | Kit (when to offer), UI (the button is there) | Partly: never pressed |
| Portrait and landscape | UI | Partly: on a phone ARKit turns the picture, in the simulator our code does |
| Manual mode, its settings, the sweep | Kit (sweep), UI (screen opens) | Partly: no manual scan is made |
| Say so when the phone is full | None | Not |

### Flattening

| Function | Verified by | State |
|---|---|---|
| Find the outline | Kit, Eval | Partly: real paper by Eval only |
| Folds, curves, crumples | Kit, Eval | Partly: the same |
| Trim to the paper's edge; bring to paper size | Kit, Eval | Partly: the same |
| Even the light | Kit, Eval | Partly: the same |
| Cut a book at its gutter; each page to its own edge | Kit, Eval, UI (a made-up spread) | Partly: the app never cuts a scanned book in a test |
| Straighten the photo when no page is found | Kit | Covered |
| Turn the page upright by its print | Kit (the turning), Phone | Partly: finding the way up is not tested |
| Good, check or retake, and why | Kit, Eval | Partly: whether the mark is true, by Eval only |
| Flatten in the background, one at a time, within 60 s | UI (two pages) | Partly: with a lighter preset and a longer limit |
| Carry on after the app was closed mid-page | None | Not (issue 100) |

### Documents and pages

| Function | Verified by | State |
|---|---|---|
| Documents lists them; a row opens | UI | Covered |
| Keep documents across a relaunch | App, UI (one document) | Covered |
| Open documents made by an older version | App (each shape a manifest has had), Kit (old captures) | Covered |
| Add, insert, reorder, rescan a page | App | Partly: the document is tested, not the buttons |
| Delete a page | App, UI (a book's page) | Covered |
| Rename; name from the first line; delete a document | App | Partly: the document is tested, not the buttons |
| Select several documents | None | Not |
| Rotate by hand | App (picture, numbers, text, thumbnail), UI (the button is there) | Partly: the button is never pressed |
| Process again | None | Not |
| Adjust edges, and Reset | Kit, UI | Covered |
| Flattened, Plain, Photo, Text, Shape | UI | Covered, but the Shape check is unsteady |
| Join and Split a book's pages | UI | Covered |
| Looks: Original, Clean, Greyscale, Black & white | App (kept, and stays on screen), Kit (pixels), UI (menu opens) | Partly: none is chosen from the menu |

### Reading and export

| Function | Verified by | State |
|---|---|---|
| Read the print (Apple Vision) | Eval on a Mac | Partly: CI only builds it |
| Reading order, paragraphs, tables, Markdown | Kit | Covered, given the lines |
| Save PDF | UI (the save sheet opens) | Partly: the file is never looked at |
| Save JPEGs, PNGs, text, Markdown; Share PDF | None | Not |
| Leave out what cannot be made, and say so | None | Not |
| Wait for pages still being made | None | **Not built**, though the PRD says Done: they are left out, and a line says so |
| Save to Files, iCloud or Google Drive | Phone | By hand: another app's screen |

### Storage, upload and the rest

| Function | Verified by | State |
|---|---|---|
| Which captures to upload, and when | Kit | Partly: the app's use of the rule is not tested |
| Sign, send, retry, show a failure | None | Not (issue 102) |
| Say that sharing is off | Kit (the words) | Partly |
| Free up space; never remove a page in use | None | Not |
| Settings and the version line | UI | Covered |
| Large text | UI | Covered |
| Test sheets: print, share, tick off | Kit (the app does not use them), UI (the row) | Partly: the screen is never opened |
| Battery log | Kit, a test of the tool | Partly: the phone's readings by hand |
| Install, launch, and update over the last version | Phone | By hand |

## 4. What has regressed, and what would catch it now

### It worked, then broke

| What broke | Fixed | Test now | Kind |
|---|---|---|---|
| A row in Documents would not open | PR 73 | `ScreensUITests`, the tour | UI |
| "Done" broke over two lines; labels cut at large text | PR 60, 76 | The same | UI |
| Sideways: picture names cut, Details cut off, Adjust edges cramped (0.29) | 0.30 | The landscape tours | UI |
| Crash when swiping while a book was cut in two (0.35) | 0.37 | `testPagesSplitWhileSwiping`; seen to fail without the fix | UI |
| Photo and Shape gone from a book's pages | 0.44 | `checkWholeBookViews`, in the tour | UI |
| Scans uploaded before their page was made, older ones passed over (0.26) | 0.27 | **Partly:** `UploadQueueTests` has the rule, nothing tests the app's use of it | Kit |
| Scans stopped arriving because sharing was off, and nothing said so | 0.26 | **Partly:** `SharingNoteTests` has the words, not that they show | Kit |
| A page in a look flashed back to Original | PR 52 | `PageLookScreenTests`; seen to fail without the fix | App |
| The evaluation's reader did not build on a Mac | PR 48 | Built in `flattenkit-macos` | CI |
| "Move closer" said falsely of a thick book (since 0.38) | 0.43, 0.46 | `LiveOutlineTrackerTests` | Kit |
| Shade added beside a fold | 0.28 | `ShadingCheckTests` | Kit |
| A row at a fold too tall (0.50) | 0.51 | **Partly:** `CreaseFromPhotoTests`; 084054 rests on a millimetre | Kit, Eval |
| A receipt one third brown (0.50) | 0.51 | `ShadingTests` | Kit |
| Letter size no longer named (0.50) | 0.51 | **Partly:** `PaperShapeTests`; 083143 and 144909 still not named | Kit, Eval |
| Pages that needed a look lost their mark (0.50) | 0.50, in part | **Partly:** `PageEvidenceTests`, `PaperToneTests`; not all came back | Kit, Eval |
| A book no longer cut in two (170924, at 0.51) | 0.53 | `SpreadTests` | Kit |
| A cut moved off the gutter (171347, at 0.53) | 0.56 | `SpreadTests` | Kit |

Seventeen: twelve covered, five partly. The last six are what "quality felt
regressed" was. Each was a gain on most pages and a loss on a few. A kit test guards the
cause we found. Only the dev set can find the next one, so step 3 matters most for
quality.

### Faults that reached a build, not known to have worked before

| Fault | Fixed | Test now |
|---|---|---|
| A document that could not be deleted left the list, and was back at the next launch | PR 198 | `DocumentStorageTests`; seen to fail without the fix |
| A photo with a bad number made the scan unreadable | 0.19, 0.54 | Partly: `CaptureTests`, `StillCameraTests`; the app's guard has none |
| Exports dropped pages without a word, or saved empty text | 0.9 | **None yet** (step 6) |
| Freeing space could have removed pages in use | 0.9 | **None yet** (step 8) |
| Details drew over its own header | 0.15 | **None yet** (step 12) |
| A scan too near the page ended "good" | 0.3 | `ScanDistanceTests` |
| A curled book waited 24 s to start | 0.10 | `ScanReplayTests` |
| The phone and the evaluation made different pictures | 0.23, 0.25 | `JPEGDecodeTests`, `MathsTests` |
| Half a spread came out, marked good | 0.52 | `OutlineJudgeTests`, `PageEvidenceTests` |

Looked into and not a fault: book shapes drawn inside out. The net agreed with the depth
([PLAN_DIARY.md](PLAN_DIARY.md)).

## 5. The proof each release carries

### Where it is

Each build sent makes a **GitHub Release** on its tag, `testflight/N`. The report is the
release's text, so it opens on a phone. Attached are the same report as a file and the
simulator's screenshots (about 100 MB, all made-up pages). The report also stands in the
workflow's job summary, which is where to look when a build was stopped.

The repository is public, and so is the report. It holds only what is safe to publish.

### What must pass first

The upload waits for the kit tests, the app's tests and, once built, the drawn-page scores.
If one fails, nothing is sent. The commit is marked as failed so the train does not try it
again every half hour; a hand-started run does try again.

### What it looks like

The figures below are made up.

```markdown
# FlatScan 0.57 (build 701), commit abc1234

**Automatic checks: passed.** Mac evaluation: NOT RUN for this kit. Phone: not reported.

| Check | Result |
|---|---|
| Kit tests, macOS | 640 passed, 0 failed, 1 skipped |
| App unit tests | 48 passed, 0 failed |
| App UI tests, simulator | 9 passed, 0 failed; 1 only on the second try: testOnePageScansSideways |
| Drawn pages, against 0.56 | 6 of 6 within limits |
| Real scans, on the Mac | NOT RUN. Last record: 0.55, 156 scans |

## Not checked in this build
- Real scans: no record for kit db36d0ad4607.
- Camera, depth sensor, real upload, install: phone only.
- The app's tests run a Debug build in the simulator, not the build that was sent.

## Changes since build 690
- ...
```

"Not checked" is never left out. A test that needed a second try is named.

### The part only the Mac can run

The dev set shows private mail, so CI in this repository must not read it or print
anything from it. The Mac session runs it, and records numbers only.

- **When:** on the pull request, before merging any change to `Packages/FlattenKit/Sources`
  or to the reader.
- **Recorded in** `tools/verified/<kit key>.json`, committed with the pull request. The key
  is the one `eval_loop.py` already makes from the kit's sources, so it names the code that
  was scored and does not change on merging, unless another change to the kit went in
  between.
- **Holds:** version, date, reader key, number of scans; outlines right; gutters in
  tolerance; pages marked rightly and wrongly; share misread by the app's reader; crashes;
  number of pictures changed; the case numbers that got worse. The tool writes from a fixed
  list of number fields, so page text, file paths and pictures cannot get in.
- **In a release:** the workflow works out the key of the commit it builds. If there is a
  record, the report shows its figures beside those of the last release. If not, it says NOT
  RUN and names the last record. A build that changed only the app keeps the kit's record.
- **Late:** a record that comes after the build updates that release's text.

A missing record does not stop a build, since the Mac is not always on. A record with a
crash, or with a lost outline or gutter that the pull request does not explain, stops the merge.

## 6. Phone checklist

Done by hand, by the owner, in about ten minutes. Nothing else can check these. Reply with the
build number and any line that failed; the session writes the answer into the release.

1. Update from TestFlight over the last build. It opens, and old documents are there.
2. Settings shows the version and build you expect.
3. Scan a folded letter with "Start by itself". The outline sits on the page.
4. Turn the phone sideways and scan another. The outline still sits on the page.
5. Scan an open book. It comes out as two pages.
6. In a dim room, turn the flashlight on and off.
7. Scan with the shutter button.
8. Open each page. It is upright and flat, and nothing is cut off.
9. Save a PDF to Files. Open it and search for a word on the page.
10. Close the app while a page is being made. Open it again: the page finishes.
11. The cloud under Documents gets its tick. The Mac session confirms the scans arrived.

[EVAL_TASKS.md](EVAL_TASKS.md) is a different list: things to try once, for a new feature
or a measurement.

## 7. Building it

Each step is one pull request, complete when merged. The most useful come first.
Times added are estimates. They cost waiting, not money: GitHub's standard runners
are free for public repositories, five Macs at a time. Today a build takes about 14 minutes from
start to upload, and the app's tests about 25 to 40.

**1. The train waits for the app's tests, and each build has a report.** *Hard design.*
- Adds: the gate and report of section 5. `app-screens.yml` becomes callable, and loses
  `continue-on-error`. Every job builds the one commit the first job chose. A failed commit is
  marked and not retried by the schedule. The train skips merges that change nothing in the
  app: 8 of the last 39 builds were such.
- Files: `testflight.yml`, `app-screens.yml`, new `tools/release_report.py` and its test, DEVELOPING.
- Works when: a branch with a UI test made to fail sends nothing and says why; a good build has a
  release with its report.
- Time: a build goes from about 14 to about 45 minutes. Splitting the UI tests over two Macs would
  make that about 35.

**2. Find why two UI tests fail on the first try.** *Hard design (diagnosis).*
- Adds: the cause of "The Shape tab shows no shape" and of the sideways scan's misses, and the
  mend, in the app or in the test.
- Files: `SimCaptureUITests.swift`; perhaps `ShapeView.swift`, `FlattenResultView.swift`.
- Works when: each passes 20 times running on CI with no second try.
- Time: none.

**3. The Mac's scores are recorded and shown.** *Hard design.*
- Adds: `tools/record_eval.py`, `tools/verified/`, the lines in the report, the update of a release
  when a record comes late, and the first record, for the kit then on `main`, with the app's reader.
- Files: those, `release_report.py`, a small workflow, EVAL_LOOP.
- Works when: a build shows real figures; a changed kit shows NOT RUN; a test proves that a field not
  on the list is refused.
- Time: none on CI's Macs. Needs the Mac session.

**4. CI runs the tools' own tests.** *Chore.*
- Adds: a Linux job for `test_page_scores`, `test_straight_rule`, `test_power_report`,
  `judge/selftest` and step 1's and 3's tests.
- Files: `ci.yml`, EVAL_LOOP.
- Built: the job `tools-tests` finds every `tools/**/test_*.py` and `selftest.py`, so later tests need no edit.
- Works when: a yardstick broken on purpose turns the pull request red.
- Time: about 2 minutes on Linux; the four take 22 seconds here.

**5. App unit tests, and documents first.** *Well-specified building.* Issues 99, 101.
- Adds: a unit-test target, and a storage folder the tests can choose. Tests to add, insert, reorder,
  rescan, rename, rotate, set a look, delete, and open again from disk; a late result for a replaced
  page; a manifest that cannot be written; documents saved by older versions; and a look that stays
  put when another page finishes (PR 52).
- Files: `project.yml`, new `App/FlatScanCaptureTests/`, `DocumentStore.swift`, `CaptureLibrary.swift`,
  `FlattenResultView.swift`, `app-screens.yml`.
- Works when: undoing the fix of PR 52 fails a test, and the report counts the tests.
- Built: 29 tests, in the job `app-unit-tests` on every pull request; its summary has the count, and the artifact
  `app-unit-tests` the results. They are in the app's scheme, so `app-screens` runs them too. Undoing the fix of
  PR 52 fails one. Left (BACKLOG C1): a line of their own in the release's report.
- Time: the tests take 5 seconds. Building and starting the simulator make the job about 8 minutes, as long as
  `flattenkit-macos` beside it, so a pull request waits no longer if a Mac is free.

**6. Exports are opened and checked.** *Well-specified building.*
- Adds: tests that make each kind of file from made-up pages and read it back: number and order of
  pages, size, turn, look, a book's two pages, searchable text, "fi" and "fl"; pages left out are named;
  no text at all is a failure, not an empty file.
- Files: `App/FlatScanCaptureTests/`.
- Works when: undoing each fix of PR 108 fails a test.
- Time: 1 minute.

**7. Export waits for pages still being made.** *Well-specified building.*
- Adds: "Finishing N pages…", then the export, as the owner decided on 14 December. A page that fails
  does not hold it up. A version bump, since the person sees it.
- Files: `DocumentView.swift`, `LibraryView.swift`, `DocumentExporter.swift`, tests, PRD.
- Works when: a test exports with one page unfinished and gets every page.
- Time: under a minute.

**8. Uploads and storage.** *Well-specified building.* Issue 102.
- Adds: tests with a pretend server: signing against Amazon's published example, retries, a failure
  shown and retried, a scan marked sent only once it was, the page made first, the "sharing is off"
  line. Freeing space spares pages in use, and spares all when documents cannot be read.
- Files: `S3Uploader.swift` (a session the tests can replace), `AppModel.swift`, `Storage.swift`, tests.
- Works when: undoing the app's part of 0.27 fails a test. No test uses the network.
- Time: 1 minute.

**9. Interrupted work and bad photos.** *Well-specified building.* Issue 100.
- Adds: tests that stop after capture, while writing, and before the document is updated, then open the
  app's session again; and a simulated photo with bad numbers.
- Files: `DocumentSession.swift`, `Flattener.swift`, `SimCapturePlayer.swift`, tests.
- Works when: no page is lost, doubled or shown as done when it is not.
- Time: 2 minutes.

**10. Scores on drawn pages, in public CI.** *Hard design.*
- Adds: six scenes from the kit's own generator (flat, folded in three, curled, open book, uneven light,
  a page off the photo's edge), each flattened with the app's preset and scored: outline, size, straightness
  of print, evenness, gutter, mark. Limits are in the repository. A change that must move one says why.
- Files: `FlattenEval`, `flatscan-analyze`, a script, `ci.yml`, `release_report.py`.
- Works when: turning off the fold fit, the light step or the cut each fails it.
- Time: about 3 minutes on Linux, none on a Mac. It guards the main path; it is no stand-in for real paper.

**11. The reader is run in CI.** *Well-specified building.*
- Adds: the app's reader, which CI already builds, reads our printed test sheet B and a two-column page,
  drawn from the PDF, at all four turns. Limits on characters misread, order and the turn chosen.
- Files: `ci.yml`, `tools/app_reader`, a script.
- Works when: turning off the choice of turn fails it. First find out whether Vision runs on GitHub's Macs. If
  not, it goes into the Mac record of step 3.
- Time: 1 minute.

**12. Press the buttons nothing presses.** *Well-specified building.*
- Adds, in the simulator: shutter, End scan, Retake and Keep, Flashlight, Rotate, Rescan, Process again, a
  look, Add page, the other Save choices, Share, Select, Free up space, the Test sheets screen, a manual scan;
  and that Details stays under its header.
- Files: `App/FlatScanCaptureUITests/`.
- Works when: section 3 has no "never pressed" left.
- Time: 5 minutes.

**13. A simulated book.** *Well-specified building.*
- Adds: a script with an open book, scanned by itself, cut in two and saved; and UI runs of the two scripts
  that only the kit plays today (a hand over the page, the phone swung away).
- Files: `SimCapture.swift`, `SimCapturePlayer.swift`, `SimCaptureUITests.swift`.
- Works when: turning off the cut, or the wait for the spread, fails it.
- Time: 5 minutes.

**14. Shorten the phone lists.** *Chore.*
- Adds: `EVAL_TASKS.md` without what tests now cover. This page brought up to date.
- Files: docs.
- Works when: no line there repeats a test.
- Time: none.

After step 13 the app's tests take about 16 minutes more than now. Split them over two Macs by then.

## 8. What only the owner can do

- **Make `main` the default branch.** GitHub runs scheduled workflows from the default branch, which is still
  a session branch. Today it stands at the same commit as `main`. If it falls behind, the train runs the
  old rules, without the gate.
- **Protect `main`,** requiring the five CI jobs, so red work cannot be merged. The app's tests can be added after
  step 2, once they also run on pull requests that do not touch `App/`.
- **Run the phone checklist** on the builds that matter.
