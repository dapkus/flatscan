# FlatScan — Product Spec

## Purpose

Scan paper that will not lie flat. Point the phone, tap, turn the page.
The app measures the page's shape with LiDAR and irons it out in software.

**First user:** someone opening mail. Letters come folded in thirds and spring
back up. Today you flatten them by hand or accept a warped scan.

## How it works, in one picture

A folded letter is a tent, not a tabletop. A normal scanner app assumes a
tabletop: it finds four corners and stretches the photo to a rectangle. The
folds stay bent, and text near them curves.

FlatScan instead builds a small 3D model of the page, then unrolls it — the way
you would peel a label off a bottle and press it flat. Paper bends but does not
stretch, so the unrolled shape is the true page.

## Goals

1. Flat, readable output from folded and curled pages.
2. Fast: about two seconds per page, hands mostly off the screen.
3. Easy rescan of any page.
4. Save anywhere: on device, iCloud Drive, Google Drive.
5. Save in several formats.
6. Grow toward parity with leading scanner apps.

## Non-goals (for now)

- Android, iPad-first layouts, Mac.
- Phones without LiDAR.
- App Store release and polish, until flattening is proven. Personal use
  first.
- Bound books (two-page spreads, gutter shadows). Possible later.
- Accounts, sync servers, or any backend of our own.
- Torn or crumpled paper reconstructed to perfection. We improve it; we do not
  promise to fix it.

## Devices

- **Required:** iPhone with LiDAR (Pro models, 12 Pro onward). Phones
  without it are not supported; other apps serve them.
- **OS:** iOS 17 or later.

## Page shapes we handle

| Tier | Shape | Example | Method |
|------|-------|---------|--------|
| 1 | Flat, tilted | Page on a desk | Four-corner correction |
| 2 | Creased into flat panels | Letter folded in thirds | Fit a plane per panel, unfold at the creases |
| 3 | Smoothly curved | Curled receipt, rolled page | Fit a curved surface, unroll it |
| 4 | Irregular | Wrinkled, bent corners, mixed folds | Fit a fine mesh, flatten it with minimal stretch |

Tiers 1–2 ship first. Tier 3 next. Tier 4 is the stretch goal.

## Core flow

1. **Open** — camera is live at once. No menu first.
2. **Frame** — the page outline appears over the live view, found from the
   photo and the depth together, so it holds on a white desk and ignores
   fingers and shadows. A cue shows when
   the page is found, in range, and steady.
3. **Capture** — tap the shutter, or let auto-capture fire when steady.
4. **Check** — within a second or two a quick, coarse result flashes up as
   a thumbnail with a verdict: good, check, or retake, and why in a few
   words. That is all you need to move on. No blocking review screen.
5. **Next page** — keep shooting. A page strip along the bottom shows what you
   have.
6. **Rescan** — tap a thumbnail, tap Retake. The new capture replaces that
   page in place.
7. **Finish** — name the document, pick format and destination, save.

Flattening runs in the background. Capture never waits on it.

### Two passes

The work is split so that scanning stays quick.

- **Quick pass, at once.** Find the page, flatten it coarsely, and judge the
  capture: was the page found, was the phone in range and steady, is the
  outline sure. Its only job is to tell you whether to move on or retake.
- **Fine pass, later.** Curves and puckers at creases, shading, exact trim,
  recognized text, and anything slow or learned. It runs in the background
  while you scan the next page, or after you finish, and replaces the quick
  result. Everything it needs is in the saved capture, so it can also be run
  again when the methods improve.

A verdict of "good" from the quick pass must mean the fine pass will
succeed: the quick pass judges the capture, not the finished picture.

## Handheld capture

Nobody holds a phone perfectly still, and the app should not ask them to.
During each capture it records a short burst — about half a second of photos
and depth readings — and tracks how the phone moved between them. It then
lines the readings up and stacks them.

Think of surveying a hill. One rough measurement tells you little. Fifty rough
measurements, each taken from a slightly different spot and plotted on the same
map, give a clean contour. Hand shake stops being a fault and becomes useful:
each reading samples the page at slightly different points, filling the gaps
between the sensor's coarse dots.

The same burst lets the app pick the sharpest photo, or merge several, so a
small tremor does not blur the text.

The page itself must hold still for that half second. If it springs or
slides, the app detects the mismatch and falls back to the best single
reading.

## Features

### v1 — the basics

- LiDAR capture and flattening, tiers 1–2.
- Motion-tracked burst capture: stacked depth, sharpest photo.
- Multipage documents with a page strip.
- Rescan, delete, reorder pages.
- Auto-capture and manual shutter.
- Manual edge adjustment when detection misses.
- Enhancement modes: color, grayscale, black-and-white, original photo.
- Shadow and uneven-lighting cleanup.
- Export as PDF, JPEG, PNG.
- Save to on-device storage, iCloud Drive, or any provider in the Files
  picker (which already includes Google Drive if its app is installed).
- Share sheet.
- Document library: list, rename, delete, reopen and add pages.

### v2 — harder paper, better files

- Tier 3 flattening (curved pages).
- Text recognition that keeps the document's structure; Markdown export;
  searchable PDF.
- Export as HEIC, TIFF, plain text.
- Direct Google Drive sign-in with a default folder and auto-upload.
- Default destination and naming rules ("Scan 2026-12-11").
- Rotate, crop, and re-enhance after capture.
- Flattened/original toggle per page, so a bad unroll never costs you a scan.

### v3 — parity with leading apps

- Tier 4 flattening (irregular pages).
- Auto-detect page orientation and blank pages.
- Signatures and simple markup.
- Merge and split documents; import photos and PDFs.
- PDF password protection.
- Folders, tags, full-text search of the library.
- Batch mode for stacks; glare warnings.
- ID card, receipt, and business-card modes.
- Export as Word document and Markdown.
- Shortcuts actions, widgets, Action button launch.
- Dropbox, OneDrive, email-to-self presets.

## Text

The app reads the page and writes it out as a document, not as a heap of
fragments. A letter comes out as a letter: letterhead, date, address,
greeting, paragraphs, signature, in reading order. A bill keeps its table as
a table, and each amount stays beside its label.

What is kept:

- reading order, across columns and sidebars
- headings, paragraphs and lists
- tables, with rows and columns intact
- label-and-value pairs, such as "Amount due: $42.10"
- addresses, dates, phone numbers and links, marked as such

Output is Markdown, which is plain text that still shows structure, and can
be saved alone or laid invisibly behind the page image in a searchable PDF.

Reading happens on the phone. Flattening comes first, because text read from
a straightened page is more accurate than text read across a fold.

An optional second pass may send a page to a language model for a cleaner
result on hard layouts. It is off unless the user turns it on, since it sends
the page off the phone.

## Developer mode

A switch in Settings, off by default. When on:

- Each capture also keeps its raw burst — every depth frame, phone position
  and photo — in the [capture format](CAPTURE_FORMAT.md).
- A page can be exported as a test case: the raw burst, the flattened result,
  and a note on what went wrong.
- An overlay shows the fitted surface, crease lines and depth noise on the
  page.

Built so far, in the capture app: every capture keeps its raw burst, is
flattened on the phone and shown beside the plain version, and is sent on
its way as one zip: copied to a chosen folder (iCloud Drive), uploaded to a
private storage bucket whose files expire after a week, or shared by hand.
The overlay is not built.

A scan that flattens badly is the most useful thing the app can produce. This
mode turns it into a test the next version must pass.

## Output quality targets

- Resolution: at least 200 DPI equivalent on a US Letter page; 300 DPI target.
- Straightness: text lines within 1° of level and visibly straight across
  folds.
- Size: page proportions within 2% of the real sheet. LiDAR gives true scale,
  so we can label a page as Letter or A4 without guessing.
- Speed: capture under 0.5 s; flattened result within 2 s on the oldest
  supported device.

## Storage

Each document is a folder: original photos, depth data, flattened pages, and a
small metadata file. Originals are kept so pages can be re-flattened as the
method improves. A setting lets the user discard originals to save space.

Exports are plain files. Nothing is locked inside the app.

## Privacy

All processing happens on the device. No analytics that include document
content. Network use is limited to the storage service the user chooses.

Developer mode is the exception, by design: it sends raw captures of real
mail off the phone, to the developer's own iCloud folder and storage bucket.
Those captures show names, addresses and account numbers. They are kept in
private storage only, never in the public repository.

## Open questions

1. **Does LiDAR see a letter fold well enough?** The depth sensor is coarse
   (a few hundred points across) and noisy at the millimeter scale. This is the
   main risk. The plan tests it first.
2. **How close can the phone get?** LiDAR needs some distance; a sharp photo
   wants to be close. The sweet spot is likely 30–40 cm.
3. **How much does stacking help?** In theory noise falls with the square
   root of the number of readings. In practice tracking error sets a floor.

## Answers so far

From real captures; details in the [plan](PLAN.md).

1. LiDAR sees a fold of about 5° or more once a burst is stacked. Flatter
   creases are below what it can see, and they hardly bend the text. Their
   visible mark is shading.
2. 30–40 cm (12–16 in) works. Under about 20 cm the depth fails.
3. Stacking takes the noise from about 2 mm to under 1 mm. Apple's smoothing
   of the depth, not tracking error, sets the floor.

## Decided

- Personal use first. Polish and App Store work wait until flattening is
  proven.
- Google Drive in v1 goes through the Files picker. Direct sign-in is v2.
- LiDAR is required. No fallback for other phones.
- ARKit is the capture source: it tracks the phone, which stacking needs.
- The app is built in the cloud and installed through TestFlight.
- Test captures go to private storage: an iCloud folder, a storage bucket
  with a one-week expiry, and a private repository for the ones kept as test
  cases.
- Shading and shadow removal are part of the product, since nearly flat
  folds show as shading. Shooting from a small angle, which flattening
  allows, keeps the phone's shadow off the page.
