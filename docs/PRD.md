# FlatScan: Product Requirements

What we are trying to build and why, drawn from the owner's requests and
decisions. [SPEC.md](SPEC.md) has the design in detail, [PLAN.md](PLAN.md)
what is true now and what comes next, [HISTORY.md](HISTORY.md) what was tried.
Where this page and an older one disagree, this page states the intent and the
older one should be brought into line.

Written 2026-12-28, at app version 0.54.

## 1. The problem

Paper does not lie flat. Mail arrives folded in three and springs back up. A
book curls into its spine. A receipt has been crumpled in a pocket. Ordinary
scanner apps photograph the page and stretch its four corners to a rectangle,
which is right only for a sheet that is already flat: on bent paper the lines
of print stay bent, the folds stay shaded, and small print near a crease blurs
or is lost.

An iPhone Pro carries a LiDAR sensor that measures the shape of what the
camera sees. FlatScan uses that shape to undo the bends: like pressing the
page under glass, but done in arithmetic after the photo is taken.

## 2. Who it is for

One person first: the owner, scanning his own papers on his own iPhone Pro.
Wider release may follow, and nothing should be built that only works for one
phone or one desk, but no feature is justified by other users yet.

## 3. What it is for

Two uses, set by the owner:

1. **Recovering the text** of a document.
2. **A good archival image** of a document that will then be thrown away.

The papers, in rough order of weight:

- Folded mail: letters, bills, notices, forms.
- Books and bound documents, as open spreads. The owner likes scanning books.
- Receipts and small slips, cards, handwritten notes.
- Paper bent in harder ways: curled, rolled, crumpled.

## 4. What "good" means

Three aims, in this order:

1. **Readable by eye.** A person can read the picture itself, including what
   a reader program cannot: handwriting, signatures, stamps, tables, logos.
2. **Readable by OCR.** The right text and numbers come out.
3. **Looks like a flat clean sheet.** Square, straight lines, even paper.

A change ships if it makes pages read better, or look flatter and cleaner
without reading worse. Three guards:

- It must never erase faint ink or cut content.
- It should avoid inventing or smearing detail. Anything that can make things
  up is measured like any other step and what it made up counts against it.
- The untouched photo is always kept beside the scan.

## 5. Requirements

Status: **Done** (in the app and measured), **Partly** (works, with known
faults), **Planned**, **Held** (recorded, not to be built until the owner says).

### 5.1 Capture

| # | Requirement | Status |
|---|---|---|
| C1 | Scan a page quickly: point, the app finds the page and takes it, or the person presses the button. | Done |
| C2 | Show a live outline of the page that is steady and right, so the person knows what will be taken. | Partly: can flicker or pick one page of a spread |
| C3 | Work hand-held, in ordinary room light, on an ordinary table. | Done |
| C4 | Offer the torch when light is poor. | Done |
| C5 | Work in portrait and landscape. | Done |
| C6 | A manual mode for when the automatic one will not take the page. The tab is named "Manual". | Done |
| C7 | Never lose a page silently: if the photo or the depth is unusable, take another or say so. | Partly |
| C8 | Hands-free book scanning on a stand, taking each page as it is turned. | Held |

### 5.2 Flattening

| # | Requirement | Status |
|---|---|---|
| F1 | Flatten a sheet folded once or several times, with rows of print level across each fold. | Partly: a row at a fold can still come out tall or arched |
| F2 | Flatten curved and rolled pages. | Partly |
| F3 | Do what can be done for crumpled paper; it may take longer. | Partly |
| F4 | Find the paper's true edge and cut there: no table, no blank strip, no content lost. | Partly |
| F5 | Bring a sheet of a known paper size to that size and shape. | Partly |
| F6 | Even out the light across folds and shade without tinting the paper or washing out print. | Partly |
| F7 | Turn the page upright. | Partly |
| F8 | Run on the phone. Many seconds in the background is acceptable; the person keeps scanning meanwhile. | Done |
| F9 | Flatten in the cloud for harder paper. | Planned, later |

A non-rectangular result must remain possible (not every item is a rectangle),
but a sheet that the sensor says is nearly parallel to the phone must not come
out with sharp, skewed corners.

### 5.3 Books

| # | Requirement | Status |
|---|---|---|
| B1 | Point at an open book: take the whole spread and split it into two pages at the gutter. | Partly: 61 of 66 marked gutters within tolerance |
| B2 | Take the facing page only, out to its own edge; not the block of leaves beneath, the cover or the jacket. | Partly |
| B3 | Flatten the curl into the spine so print near the gutter reads. | Partly |
| B4 | Warn when a page of a spread was left out. | Done (0.52) |
| B5 | Right-to-left books in the right page order. | Planned |

### 5.4 Telling the person how it went

| # | Requirement | Status |
|---|---|---|
| V1 | Mark each page good, check or retake, quietly on its thumbnail. No pop-ups. | Done |
| V2 | The mark must be true: flag pages a person would doubt, and not cry wolf on good ones. | Partly: 32 of 46 doubtful pages caught, 23 false alarms on 109 good |
| V3 | Say in plain words what is wrong and what to do. Words must not claim more than the evidence shows. | Partly |
| V4 | Retaking is the safety net: a rescan is always one tap away and replaces the page. | Done |
| V5 | Let the person see the original photo and the measured shape of the page. | Done |

### 5.5 Documents and editing

| # | Requirement | Status |
|---|---|---|
| D1 | Multi-page documents: add, insert, reorder, delete and rescan pages. | Done |
| D2 | Adjust a page's corners by hand when the outline is wrong. | Done |
| D3 | Rotate a page. | Done |
| D4 | Looks: colour, a clean look, greyscale, black and white. | Done; the clean look as default is still being judged |
| D5 | A library of scanned documents that survives app updates. | Partly: scans are lost if the app is deleted |

### 5.6 Export and storage

| # | Requirement | Status |
|---|---|---|
| E1 | Export PDF with a text layer, and images. | Done |
| E2 | Save to local files, iCloud Drive and Google Drive, through the system Files picker. | Done |
| E3 | Share by the system share sheet. | Done |
| E4 | Export waits for processing to finish rather than sending a half-done page. It says how many pages are left and can be cancelled; a page that cannot be made is left out and named. | Done |
| E5 | Text in reading order with structure: columns, paragraphs, tables, lists. | Partly |
| E6 | Markdown view and export of a scan's text. | Held |
| E7 | An "inbox" folder in Drive where scans land as PDF and Markdown for an agent to pick up. | Held |

### 5.7 Performance and power

| # | Requirement | Status |
|---|---|---|
| P1 | The scan screen is ready quickly and the outline follows the page without lag. | Partly |
| P2 | A scanning session should not drain the battery or heat the phone unreasonably. | Not yet measured; each scan logs battery, heat and processor use since 0.54 |
| P3 | Use storage sparingly and never fill the phone. | Done, after one incident |

### 5.8 Privacy

- Scans are private papers. They stay on the phone and in the places the
  person chose.
- While the app is in development, each capture is also copied to a private
  bucket that expires, so faults can be studied. This is for the owner's own
  use and must be off, or asked for, before anyone else uses the app.
- No real scan, name, address or handwriting goes into the public repository.

## 6. Not in scope

- Phones without LiDAR.
- Flattening wholly blank sheets.
- Small objects that are not paper.
- An account, a server of our own, or sharing between people.
- Editing the content of a page (redaction, annotation, signing).

## 7. How we know it works

- **A fixed set of real scans**, half for development and half held out. The
  held-out half is used only for final checks and is not looked at before.
- **Marks made by eye** on each development scan: where the page's edges and
  gutter truly are, and whether a person would call the result good.
- **Two readers.** The app's own reader (Apple's Vision) decides; a second
  one (Tesseract) is reported but does not decide.
- **Looking.** Every change to pictures is looked at, page by page, before it
  ships. Numbers alone do not pass a change.
- **The phone wins.** What the owner sees on his phone outranks any replay.
- Printed test sheets with a known grid measure shape error in millimetres.

Where it stands at 0.54, on 155 development scans: outline right on 121; 61
of 66 book gutters within tolerance; misread by the app's reader about 2 % on
loose sheets. The held-out set has not been run on recent versions.

## 8. How we work

- The owner tests the built app and says what he sees; he does not review code.
- Changes arrive as pull requests, checked by tests, by scores and by eye, and
  are merged without waiting on him.
- Builds reach his phone through TestFlight, and the version number rises with
  every change he could see.
- The test scans are for judging only: the app must not be fitted to them.

## 9. What comes next

The items are in [BACKLOG.md](BACKLOG.md). In order of weight:

1. **Books.** The gutter cut on curled pages, the page's true outer edge
   against the block of leaves, missed corners.
2. **Folded mail.** Rows at folds, sheets seen on three sides only, curled
   letters.
3. **A truer mark.** Catch kept jacket strips, smears and soft patches; fewer
   false alarms.
4. **Power.** Measure a session's drain from the new log, then cut where the
   numbers point.
5. **A steadier live outline**, judged from the app's own log.
6. **The clean look as default**, once it is shown to read no worse.
7. **Housekeeping.** Run the held-out set; gate TestFlight on the scores;
   keep scans across reinstalls.

Held until the owner says: Markdown export, the layout stage for text, book
mode on a stand, the agent inbox, two-lens depth for the gutter, motion polish.

## 10. Open questions

- How good is good enough to stop tuning and use it daily? No target has been
  set for outline, gutter or reading scores.
- Is it for others too? That decides the upload, onboarding and App Store work.
- Should scans survive deleting the app (iCloud), and is that wanted?
- How much battery per session is acceptable?
