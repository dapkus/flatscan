# FlatScanCapture

The iPhone app: the scanner, and the harness that records raw captures for
testing. It began as a capture tool and the name stayed; the home-screen name
is "FlatScan Capture". The app has two modes.

- **Scan** is the product. One tap runs a scan until it has a sharp photo of
  the whole page, flattens it on the phone, reads the print, and adds the page
  to a document. Documents are saved as a PDF, JPEGs, PNGs or text.
- **Manual** shows every control and records one capture at a time, in the
  documented [capture format](../docs/CAPTURE_FORMAT.md), for testing. It
  joins no document.

[`docs/DEVELOPING.md`](../docs/DEVELOPING.md) is the full account of both
modes, how flattening and reading are wired, and the thresholds. This file is
the short guide. What is on and what is off is in
[`docs/PLAN.md`](../docs/PLAN.md).

## Build and run

You need a Mac with Xcode 16 or later and an iPhone with LiDAR (12 Pro or
later, Pro models) on iOS 17 or later. The simulator has no camera or depth
sensor.

```
brew install xcodegen
cd App
xcodegen
open FlatScanCapture.xcodeproj
```

In Xcode, select the `FlatScanCapture` target, open **Signing & Capabilities**
and choose your team. Then pick your phone as the run destination and press
Run. The project file and `Info.plist` are generated; change `project.yml`, not
them, and run `xcodegen` again.

## Use

**Scan mode.** Point at the page; the screen draws its outline and gives one
instruction at a time ("Hold still", "Move closer", "More light"). Tap the
shutter. A ring fills while the phone is held still; the scan ends when it is
good (at least 0.8 s, at most 4 s). If time runs out first, the screen says
what went wrong and offers **Retake** or **Keep**. Under the camera a strip
shows the pages. A spinner means the page is not flattened yet; a dot means
it should be checked (red for a clear fault, else amber). Tap a page to open
it; **Done** shows the document, with a Look picker (Original, Clean,
Grey, B&W), Save PDF, JPEGs, PNGs, text or Markdown through the Files picker,
and Share PDF. **Documents**, left of the shutter, lists past documents, from
which several can be shared or deleted at once. The gear opens Settings:
paper, a note, test sheets and storage, with the version and build at
the foot. "Start by itself" is off unless switched on.

**Sideways.** The app turns with the phone (portrait and both landscapes, not
upside down). Held sideways, the picture fills the long side and the controls
stand in a column at its trailing edge: the Scan/Manual picker and "Start by
itself" at the top, Documents above the shutter in the middle, Done and the
gear below it, then the page strip. The instruction stays at the top of the
picture, the flashlight and Details in its corners. A page, its text and its
shape show the picture beside the choices and notes. The scan is the same
however the phone is held: the photos and depth are kept in the sensor's own
frame and the page is turned upright as always; `capture.json` notes how the
screen stood (`interfaceOrientation`). Turning the phone mid-scan does not
stop the scan.

The app does not ask what the page looks like (flat, folded, crumpled) or
what the light is: a session on the Mac labels each uploaded scan from its
photos, into the captures INDEX. The note is only for what a photo cannot
show (e.g. "single overhead light").

**Manual mode.** Hold the phone over the page so the cross sits on the
paper, check the distance, and press the shutter. The row under the picker
shows how the next scan is taken (paper, burst, sweep); tap it to change
them, or to add a note.

The distance to the page under the cross is shown large at the bottom of the
preview, in inches and centimetres. Green is good: 12-16 in (30-40 cm) is
best. Red means too close, under 10 in (25 cm), where LiDAR is unreliable;
the shutter then gets a heavy red ring and a warning sign, but still works.
Orange means too far, over 20 in (50 cm).

The app records with ARKit and LiDAR depth, and needs a LiDAR iPhone or
iPad. On a device without LiDAR it shows a plain message saying so. ARKit
records every frame of a burst: depth, confidence, pose, a
  640-pixel-wide preview, and high-resolution photos (4032 x 3024, JPEG
  quality 0.9). With "End the scan when it is good" on, it behaves as Scan
  mode does, with a time limit of 2, 4 or 6 s. With it off, the burst is
  fixed: 0.5, 1 or 2 s (2 s is the default), and *Stills* sets which photos
  are kept: *First only*, *First and last*, or *All* (the default: start,
  every half second, and end). The choice is recorded in `settings.stillsMode`
  as `first`, `firstAndLast` or `all`. Each photo adds several MB to the zip;
  a scan is 20 to 75 MB while raw. Depth is raw unless you turn on *Smoothed
  depth*. *Sweep* asks for a slide of the phone after the photo, which records
  more photos for testing; flattening does not use them.
Older captures made with the removed AVFoundation recorder (one to five
photos, no pose) can still be opened and flattened.

## Flattening on the phone

The app runs the FlattenKit package (`Packages/FlattenKit`) on each capture
once it is written; "Flatten after capture" turns this off in Manual mode.
While it runs, the status text says "Flattening..." and the stage. It then
reads the print with Apple Vision and saves the text. Flattening is given up
after 60 s; the capture is still kept. A release build (TestFlight) is about
ten times faster than a debug build run from Xcode.

The result screen flips between four tabs:

- **Flattened**: the page unrolled, trimmed to the paper and squared.
- **Plain**: the same photo corrected as one flat plane, which is what an
  ordinary scanner app does.
- **Photo**: as taken.
- **Text**: the print the phone read, to select, copy or share (Lines, Layout
  or Markdown), and a PDF of the page with the text laid over it unseen.

Pinch to zoom, drag to move, double-tap to zoom in or out. The zoom stays when
you switch tabs, so you can compare one spot. Under the picture are the
numbers in words, warnings in red, and the limits that apply. Read the
warnings before trusting the picture. **More**, then **Process again**, runs flattening again; the turn
button turns the page and reads it again.

The results are saved in the capture folder: `flattened.jpg`, `plain.jpg`,
`flatten.json`, `ocr.json` and `text.txt`. A page whose print reads another
way up is stored turned upright; `ocr.json` says by how much (`turnedBy`).
The photos as taken are never changed.

One option is off by default, in Settings under "After a capture" (Manual
mode): "Sharpen creases from all photos (experimental, slower)". What it does
is in DEVELOPING.md.

What it cannot do yet (the numbers are in PLAN.md): crumpled paper is not
flattened well, paper is lost at creases, and the page's size is not yet
trustworthy to 2%. Where a page's outline is wrong, open the page and tap
**Adjust edges** to move its corners.

In the **Captures** list (Manual mode), the wand flattens an older capture
and opens the result. Once a capture has a result the button opens it.

## Checks made on each capture

Each capture gets an optional top-level `stats` block in `capture.json`:
`medianCenterDepthMeters` (median of the centre-pixel depth over the depth
frames) and `cameraPathMeters` (the distance the reported
camera position travelled between consecutive depth frames) and
`burstDurationSeconds` (first depth frame to last).

Two checks add to the capture's `warnings`:

- The median distance was under 0.25 m or over 0.6 m.
- ARKit reported the phone moving faster than 0.5 m/s. ARKit can report
  normal tracking while its pose is wrong, for example in a moving vehicle;
  such a capture cannot be stacked.

After a capture, its warnings appear in red under the "Last:" line.

## Getting captures off the phone

Each capture is a folder in the app's `Documents/Captures/`, named
`scan-<source>-<yyyyMMdd-HHmmss>` (local time); a Test sheets scan starts
with its step instead of `scan` (e.g. `sheetB_thirds-arkit-…`). Older
captures start with the label once picked in the app (`flat`, `trifold`, …).

- **Finder:** connect the phone to the Mac, select it in the Finder sidebar,
  open the **Files** tab, and drag the `Captures` folder out of
  *FlatScan Capture*.
- **Files app:** On My iPhone › FlatScan Capture › Captures. From there you can
  AirDrop folders or copy them to iCloud Drive.
- The **Captures** list in the app has a share button per capture, which
  shares the capture as one zip file, and swipe-to-delete.

### Copying each capture to iCloud Drive

Under the capture settings, tap **Choose…** next to *Copy captures to* and
pick a folder in iCloud Drive. You do this once; the app remembers the folder.
From then on each capture is also copied there as a single file,
`<capture folder name>.zip`, and appears on a Mac signed in to the same iCloud
account, under iCloud Drive in Finder. The status text over the preview says
whether the copy worked. The capture in `Documents/Captures/` is kept either
way. **Clear** stops the copying.

In the **Captures** list, the folder button next to a capture copies it to
the chosen folder again.

### Uploading each capture to S3

Tap **Set up…** next to *Upload captures to S3* and fill in the bucket, the
region, and the uploader's access key ID and secret access key. **Test
upload** sends a tiny text file and says whether it worked. With *Upload after
each capture* on, each capture's zip is also uploaded to the bucket, as
`captures/<capture folder name>.zip`. The status text over the preview says
whether the upload worked. A failed upload does not affect the capture or the
copy. **Clear** removes the settings and the key from the phone.

The settings stay on the phone; the secret key is in the Keychain. How to make
the bucket is in [docs/DEVELOPING.md](../docs/DEVELOPING.md#uploading-captures-to-s3).

The picker also offers other storage providers, but some of them (Google
Drive, for example) may not let you choose a folder.

A folder without `capture.json` is a capture that was interrupted; the list
marks it as incomplete.
