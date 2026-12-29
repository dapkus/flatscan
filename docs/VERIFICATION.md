# Verification

How we show, for each release, that the whole app still works. True as of
2026-12-29, at version 0.63. The plan it began as is carried out (section 7);
what is left is in [BACKLOG.md](BACKLOG.md).

## 1. The rule

**A fix for something that used to work ships with a test that fails without the
fix.** The pull request says that the test was seen to fail, and adds a line to the
table in section 4.

Where no automatic test is possible (the camera, the depth sensor, ARKit, a real
upload, the install), it adds a line to the phone checklist in section 6 instead,
and says why no test could do it.

## 2. What is checked, and when

The checks stand on two tiers. The fast ones run on every pull request and are all a merge
waits for. The slow ones run once a release, on the commit about to be sent.

### By itself, on every pull request and each push to `main` (about 10 minutes)

| Job | What it proves | What it does not |
|---|---|---|
| `flattenkit-linux`, `flattenkit-macos` | The kit's 635 tests pass, on drawn pages and made-up depth. | Anything in the app. Quality on real paper. |
| Drawn pages, in `flattenkit-linux` | Six drawn pages, flattened with the app's preset, come out within limits: outline, size, straight print, even light, the cut, the mark. | Quality on real paper: they are far cleaner than any scan. |
| The reader, in `flattenkit-macos` | The app's reader reads two printed pages, each lying all four ways. | How well it reads real paper. |
| `capture-app` | The app compiles for a phone. | That it runs. |
| `app-unit-tests` | 95 tests of documents, pages, exported files, the wait for unfinished pages, uploads, storage and recovery pass in the simulator, and the UI tests compile. | The screens, but for one test of the page screen's look. |
| `tools-tests` | The yardsticks measure what they claim; the rules of the train, its report and the bisect hold. | Any score on real scans. |

### By itself, on the release train (about 40 minutes)

Twice an hour the train looks at `main`. If the app or the kit changed, it takes the newest
commit, with every merge since the last build, and runs:

- the kit's tests again;
- the app's unit tests again, and its 23 UI tests in the simulator, in two halves on two Macs
  side by side (`app-screens.yml`). Half 1 is the tours of the screens and the simulated book
  (`ScreensUITests`, `SimBookUITests`); half 2 is all the rest: the simulated scans
  (`SimCaptureUITests`), the buttons (`ButtonsUITests`) and the unit tests. A new class
  goes to half 2; move one if the halves drift apart.

If all pass, a build is sent, with a report. If one fails, nothing is sent. The simulator runs a
Debug build with a made-up camera, not the build that is sent.

### Fast loop, slow proof

No pull request waits for the UI tests. Start them by hand on a branch (Actions, App screens, Run
workflow) for a change that moves controls or touches scanning. A failed UI test is run once
more, since the machine is sometimes starved, and the report names it.

What this trades: a fault that only the slow checks see gets onto `main`, and is found up to a
little over an hour later, as one of several merges. **A red train is mended or taken back before
other work merges.**

### Which merge broke it

When the train's tests fail on `main` and two merges or more could be to blame, it starts the workflow
**Bisect** (`bisect.yml`; the rules are in `tools/bisect_train.py`). That goes through the merges since
the last build by halves, runs only the tests that failed, and names the first bad merge in its summary.
Merges of docs and tools alone are passed over. A merge is named only if the check failed on it there
and passed on the candidate before it; if the failure does not come back, or the good commit fails
too, it says so and blames nobody. It only reports: mending or taking back is for a person. Of eight
merges it tries at most four: about an hour if one or two of the app's tests failed. To start it by hand:
Actions, Bisect, Run workflow.

### By hand, on real scans

`tools/eval_loop.py` scores outline, gutter, mark and reading on 160 real scans, against an earlier
build; `tools/same_bytes.py` says which pictures a change moved. CI cannot run them, for the scans are
private. The figures are kept in `tools/verified`, and each build's report shows those of its kit, or NOT RUN.

### Only by hand, on a phone

No simulator has these:

- the real camera, depth sensor and ARKit; Apple's page finder on what they see;
- the flashlight's lamp, a printer, the battery;
- what other programs do with a file: the share sheet, Files, iCloud, Google Drive;
- a real upload;
- installing, and updating over the last version;
- real books and mail, and whether the pages look right.

The list to go through is in section 6.

### Weak points

1. **Quality on real scans is checked only when someone runs it.** The held-out set has not been run
   lately (BACKLOG U5).
2. **`main` is not protected.** A pull request can be merged while its checks are red (section 8).
3. **`main` can be red for a while,** as above.

## 3. Coverage

**Kit** is a unit test in FlattenKit. **App** is a unit test of the app's own code.
**Replay** is a kit test on the numbers logged by a real scan. **UI** is a simulator test.
**Drawn** is the six drawn pages scored in CI. **Eval** is the dev set, run by hand. **Phone** is by hand. "Covered" means an automatic test would fail if it broke. Something only Eval or
Phone checks is "partly" at best.

### Capture

| Function | Verified by | State |
|---|---|---|
| Find the page live and follow its outline | Kit, Replay, UI with a drawn page | Partly: Apple's page finder on a phone is not tested |
| Cues: move closer, hold still, too near | Kit, Replay, UI | Covered |
| Start by itself, once a page | Kit, Replay, UI (two pages; an open book; a hand over the page; the phone swung away) | Covered |
| Tap the shutter; end a scan early; Retake or Keep after time runs out | UI | Covered |
| Take the sharpest photo; refuse or mend a bad one | Kit | Partly: the app's own part is not tested |
| Flashlight and the offer to use it | Kit (when to offer), UI (the button goes on and off) | Partly: a simulator has no lamp, so the light itself by hand |
| Portrait and landscape | UI | Partly: on a phone ARKit turns the picture, in the simulator our code does |
| Manual mode, its settings, the sweep | Kit (sweep), UI (a Manual scan, in Captures with its depth and photos, flattened and shared) | Partly: with the settings as they come |
| Say so when the phone is full | App (a full disk is known as such, and what was not written is counted) | Partly: the message is not tested |

### Flattening

| Function | Verified by | State |
|---|---|---|
| Find the outline | Kit, Drawn, Eval | Partly: real paper by Eval only |
| Folds, curves, crumples | Kit, Drawn (no crumple), Eval | Partly: the same |
| Trim to the paper's edge; bring to paper size | Kit, Drawn (the size), Eval | Partly: the same |
| Even the light | Kit, Drawn, Eval | Partly: the same |
| Cut a book at its gutter; each page to its own edge | Kit, Drawn (the cut), Eval, UI (a made-up spread; a simulated book scanned, cut and saved) | Covered for a clean drawn book |
| Straighten the photo when no page is found | Kit | Covered |
| Turn the page upright by its print | Kit (the turning), CI on a Mac (the way up, of two clean pages) | Covered for clean print |
| Good, check or retake, and why | Kit, Drawn (five good, one retake), Eval | Partly: whether the mark is true, by Eval only |
| Flatten in the background, one at a time, within 60 s | UI (two pages) | Partly: with a lighter preset and a longer limit |
| Carry on after the app was closed mid-page | App (the folder a stopped run leaves, and a new launch) | Covered, for pages of a document |
| Refuse a scan with missing or damaged files, and say why | App (14 kinds, through the flattener) | Covered |

### Documents and pages

| Function | Verified by | State |
|---|---|---|
| Documents lists them; a row opens | UI | Covered |
| Keep documents across a relaunch | App, UI (one document) | Covered |
| Open documents made by an older version | App (each shape a manifest has had), Kit (old captures) | Covered |
| Add, insert, reorder, rescan a page | App, UI (Add page, Rescan, Move down; Add page after up to the camera screen) | Covered |
| Delete a page | App, UI (a book's page) | Covered |
| Rename; name from the first line; delete a document | App, UI | Covered |
| Select several documents | UI (select, share, delete) | Covered |
| Rotate by hand | App (picture, numbers, text, thumbnail), UI | Covered |
| Process again | UI (the page is made once more) | Covered |
| Adjust edges, and Reset | Kit, UI | Covered |
| Flattened, Plain, Photo, Text, Shape | UI | Covered |
| Join and Split a book's pages | UI | Covered |
| Looks: Original, Clean, Greyscale, Black & white | App (kept, and stays on screen), Kit (pixels), UI (one chosen for a page, one for the document) | Covered |

### Reading and export

| Function | Verified by | State |
|---|---|---|
| Read the print (Apple Vision) | CI on a Mac (two clean pages), Eval on a Mac | Partly: real paper by Eval only |
| Reading order, paragraphs, tables, Markdown | Kit | Covered, given the lines |
| Save PDF | App (the file opened: pages, sizes, way up, look, searchable words in place), UI (the save sheet opens) | Covered |
| Save JPEGs, PNGs, text, Markdown; Share PDF, of one page or of several documents | App (the files opened), UI (each button hands its files to the system's sheet) | Covered, up to the sheet |
| Leave out what cannot be made, and say so | App | Covered |
| Wait for pages still being made; Cancel | App, UI (the line, Cancel, and the save sheet held back by an open page) | Covered |
| Save to Files, iCloud or Google Drive | Phone | By hand: another app's screen |

### Storage, upload and the rest

| Function | Verified by | State |
|---|---|---|
| Which captures to upload, and when | Kit, App (with a pretend server) | Covered |
| Sign, send, retry, show a failure | App (Amazon's published signatures; a pretend server) | Partly: a real upload is by hand ("Test upload") |
| What the zip of a scan holds | App (the zip opened) | Covered |
| Say that sharing is off | Kit (the words), App (the model says it) | Partly: not seen on the screen |
| Free up space; never remove a page in use | App, UI (asks, removes, then has nothing to remove) | Covered |
| Settings and the version line | UI | Covered |
| Large text | UI | Covered |
| Test sheets: print, share, tick off | Kit (the app does not use them), UI (the paper, the ruler, "Scan" and its note) | Partly: Print and Share are there and enabled, not pressed: a simulator has no printer, and no test opens the PDF |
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
| Scans uploaded before their page was made, older ones passed over (0.26) | 0.27 | `UploadQueueTests` has the rule, `UploadTests` the app's use of it; seen to fail without the fix | Kit, App |
| Scans stopped arriving because sharing was off, and nothing said so | 0.26 | **Partly:** `SharingNoteTests` has the words, `UploadTests` that the app says them; not seen on the screen | Kit, App |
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

Seventeen: thirteen covered, four partly. The last six are what "quality felt
regressed" was. Each was a gain on most pages and a loss on a few. A kit test guards the
cause we found. Only the dev set can find the next one, so its record (section 5)
matters most for quality.

### Faults that reached a build, not known to have worked before

| Fault | Fixed | Test now |
|---|---|---|
| A document that could not be deleted left the list, and was back at the next launch | PR 198 | `DocumentStorageTests`; seen to fail without the fix |
| A photo with a bad number made the scan unreadable | 0.19, 0.54 | `CaptureTests`, `StillCameraTests`; the app's guard: `RecoveryTests`, `testAPhotoWithBadNumbersIsKept` (UI) |
| A page whose making was cut short was shown as done at the next launch: no numbers or text, or a book's two pages gone | PR 207 | `RecoveryTests`; seen to fail without the fix |
| Exports dropped pages without a word, or saved empty text | 0.9 | `ExportTests`; seen to fail without the fixes |
| A JPEG's JFIF header gave its resolution without the unit (F28) | PR 202 | `ExportTests`; seen to fail without the fix |
| Sharing several documents said nothing of a page left out of one; a damaged page was saved as a JPEG that does not open | PR 202 | `ExportTests`; seen to fail without the fixes |
| Freeing space could have removed pages in use | 0.9 | `StorageTests`; seen to fail without the fix |
| An old scan made again lost its frames before it was sent again, and S3's whole copy was replaced by one without them | PR 206 | `StorageTests`; seen to fail without the fix |
| A deleted scan held up the uploads behind it; "retry" was offered with sharing off; the count of a queue went wrong when a page was scanned meanwhile; "Delete after upload" could take the newest scan | PR 206 | `UploadTests`, `StorageTests`; seen to fail without the fixes |
| Details drew over its own header | 0.15 | `testManualScanProcessAgainAndDetails` (UI): the notes are scrolled and its strip must not change; seen to fail |
| A scan too near the page ended "good" | 0.3 | `ScanDistanceTests` |
| A curled book waited 24 s to start | 0.10 | `ScanReplayTests` |
| The phone and the evaluation made different pictures | 0.23, 0.25 | `JPEGDecodeTests`, `MathsTests` |
| Half a spread came out, marked good | 0.52 | `OutlineJudgeTests`, `PageEvidenceTests` |
| A tap on Flattened, Text or Shape did nothing, now and then, with the camera running under the page | 0.57 | `checkEveryTapTakes`, in the two-page scan |
| Print turned toward a torn end, the page "like an open book" (000011, seen at 0.56) | 0.62 | `TrimTests.testATornEndDoesNotTurnThePrint`; seen to fail without the fix |

Looked into and not a fault: book shapes drawn inside out. The net agreed with the depth
([PLAN_DIARY.md](PLAN_DIARY.md)).

## 5. The proof each release carries

### Where it is

`tools/release_report.py` writes the report, and `tools/release_train.py` decides what is built.

Each build sent makes a **GitHub Release** on its tag, `testflight/N`. The report is the
release's text, so it opens on a phone. Attached are the same report as a file and the
simulator's screenshots (about 100 MB, all made-up pages). The report also stands in the
workflow's job summary, which is where to look when a build was stopped.

The repository is public, and so is the report. It holds only what is safe to publish.

### What must pass first

The upload waits for the kit tests and the app's tests. It does not wait for the drawn pages: each
pull request is held to those, and the report only shows them. If one of the tests fails, nothing is sent. The commit is marked as failed (the commit status
`release-train/tests`), so the train does not try it again every half hour; a hand-started run
does try again. Nor does the train try a later commit until something in `App/`, the kit or the
two workflows has changed since the red one. If the checks pass but the upload fails, or a
job breaks off with no test failed (GitHub loses the machine, say), the train tries that commit
once more, then waits for a newer one or a hand-started run (`release-train/upload`).

The train builds only when the app would differ from the last build: a change in `App/`, in the
kit's sources or `Package.swift`, or in `testflight.yml`. Docs, tools and tests alone wait for the
next change that does. A hand-started run with "force" builds whatever there is.

Only a run on `main` can send. A run started by hand on another branch is a trial: it makes the
checks and the report, and its upload job is skipped, so it sends nothing, tags nothing and
marks nothing. "dry_run" does the same on `main`.

### What it looks like

The figures below are made up.

```markdown
# FlatScan 0.57 (build 701), commit abc1234

**Sent to TestFlight.** Automatic checks: **passed**. Phone: not reported.

| Check | Result |
|---|---|
| Kit tests, macOS | 640 passed, 0 failed, 1 skipped |
| App unit tests | 48 passed, 0 failed |
| App UI tests, simulator | 9 passed, 0 failed; 1 only on the second try: testOnePageScansSideways |
| Drawn pages, flattened and scored | 6 of 6 within limits |

## Real scans

**On the Mac, with the app's reader: NOT RUN** for this kit (`db36d0ad4607`). Last record: 0.55, 2026-12-20, 156 scans.

**On Linux, without the app's reader**, kit `db36d0ad4607`:

| | This build | Build 690 |
|---|---|---|
| Scored | 0.56, 2026-12-29, 158 scans | 0.55, 2026-12-20, 156 scans |
| Outline right | 120 of 157 | 121 of 155 |
| ... | | |

- Wrong now, and not in build 690: outline 101010; gutter none. A scan new to the set counts too.

## Not checked in this build
- Real scans: what says NOT RUN above. The figures are of the kit, scored apart from this build.
- Camera, depth sensor, real upload, install: phone only.
- The app's tests run a Debug build in the simulator, not the build that was sent.

## Changes since build 690
- ...
```

"Not checked" is never left out. A test that needed a second try is named.

### The part only the Mac can run

The dev set shows private mail, so CI in this repository must not read it or print
anything from it. The Mac session runs it, and records numbers only. Linux can score all but
the app's own reader, so it may leave a record too; the report keeps the two apart, and says
NOT RUN for the one that is missing. The commands are in [EVAL_LOOP.md](EVAL_LOOP.md),
"Recording a run".

- **When:** on the pull request, before merging any change to `Packages/FlattenKit/Sources`
  or to the reader.
- **Recorded in** `tools/verified/<kit key>-mac.json` or `-linux.json`, committed with the pull
  request. Two files, because two sessions make them on different days and neither may write over
  the other's. The key
  is the one `eval_loop.py` already makes from the kit's sources, so it names the code that
  was scored and does not change on merging, unless another change to the kit went in
  between.
- **Holds:** version, date, platform, reader key, number of scans; outlines right; gutters in
  tolerance, and the worst; pages marked rightly and wrongly; share misread by the app's reader;
  how far printed rules bend; and the case numbers with a wrong outline, a wrong gutter or a crash.
  Where the run was set against an earlier kit, also the number of pictures changed and the case
  numbers that got worse. `tools/record_eval.py` writes from a fixed list of such fields and
  refuses any other, so page text, file paths and pictures cannot get in. CI's `tools-tests`
  holds every file in the folder to the same list.
- **In a release:** the workflow works out the key of the commit it builds. If there is a
  record, the report shows its figures beside those of the last release. If not, it says NOT
  RUN and names the last record. A build that changed only the app keeps the kit's record.
- **Late:** when a record reaches `main`, the workflow `late-record.yml` writes its figures into the
  text of the releases with that kit, among the newest 20. It rewrites the block "Real scans" and
  nothing else, and never makes or moves a tag. The `report.md` attached to a release stays as it was
  sent. It is a workflow of its own, not a step of the train: it runs at once, only when there is a
  record, and touches nothing that sends. If a record lands in the minute in which a release is being
  made, start it by hand on `main`.

A missing record does not stop a build, since the Mac is not always on. A record with a
crash, or with a lost outline or gutter that the pull request does not explain, stops the merge.

## 6. Phone checklist

Done by hand, by the owner, in under ten minutes. Nothing else can check these. Reply with the
build number and any line that failed; the session writes the answer into the release.

1. Update from TestFlight over the last build. It opens, Settings names the new build, and old
   documents are there.
2. Scan a folded letter with "Start by itself". The outline sits on the page.
3. Turn the phone sideways and scan another. The outline still sits on the page.
4. Scan an open book. It comes out as two pages.
5. In a dim room, turn the flashlight on and off. The lamp follows.
6. Open each page. It is upright and flat, and nothing is cut off.
7. Save a PDF to Files, and open it there.
8. The cloud under Documents gets its tick. The Mac session confirms the scans arrived.

[EVAL_TASKS.md](EVAL_TASKS.md) is a different list: things to try once, for a new feature
or a measurement.

## 7. How it was built

Fourteen steps, each a pull request, all done by 2026-12-29. [HISTORY.md](HISTORY.md) has the stories, the
faults found and what was broken on purpose to see each test fail.

| Step | What it gave | Where |
|---|---|---|
| 1 | The train waits for the app's tests; a report with each build | `release_train.py`, `release_report.py` |
| 2 | Why two UI tests failed on the first try: taps lost under the running camera (the app's fault), and the pretend camera's clock | `SimCaptureUITests` |
| 3 | Scores on real scans, recorded and shown | `record_eval.py`, `tools/verified`, `late-record.yml` |
| 4 | The tools' own tests in CI. Each `tools/**/test_*.py` is found by itself | `tools-tests` |
| 5 | Documents and pages (29 tests) | `DocumentEditingTests`, `DocumentStorageTests`, `RescanTests`, `PageLookScreenTests` |
| 6 | Exported files, opened and read back by other code than wrote them (17) | `ExportTests` |
| 7 | Export waits for unfinished pages (9) | `ExportRunTests` |
| 8 | Uploads and storage, with a pretend server (28) | `UploadTests`, `StorageTests` |
| 9 | Interrupted work and bad photos (12) | `RecoveryTests` |
| 10 | Six drawn pages, scored. Turning off the fold fit, the light step or the cut each failed it | `DrawnPagesTests`, `drawn_scores.py` |
| 11 | The app's reader on two printed pages. With the choice of turn off, the six turned pages failed | `reader_check.py` |
| 12 | The buttons pressed, each checked by what it brings about; the app's tests on two Macs | `ButtonsUITests` |
| 13 | A simulated open book, a hand over the page, the phone swung away | `SimBookUITests` |
| 14 | This page and the phone lists brought up to date; the search for the merge that broke the train | `bisect_train.py`, `bisect.yml` |

What the steps left undone: BACKLOG C1, C3, C4, C14, C15 and C16.

## 8. What only the owner can do

- **Make `main` the default branch.** GitHub runs scheduled workflows from the default branch, which is still
  a session branch. Today it stands at the same commit as `main`. If it falls behind, the train runs by
  its older copy of the rules, and Bisect cannot be started until it is there.
- **Protect `main`,** requiring the five CI jobs, so red work cannot be merged.
- **Run the phone checklist** on the builds that matter.
