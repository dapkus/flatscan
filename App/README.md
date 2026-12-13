# FlatScanCapture

Phase 0 research tool. It records short bursts of LiDAR depth, camera pose and
photos of a sheet of paper, in the format described in
[`docs/CAPTURE_FORMAT.md`](../docs/CAPTURE_FORMAT.md). The interface is
throwaway; the recorded data is not.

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

Choose a mode, a label and, if you like, a note. Hold the phone over the page
so the yellow cross sits on the paper, check the distance, and press the red
button.

The distance to the page under the cross is shown large at the bottom of the
preview, in inches and centimetres. Green is good: 12–16 in (30–40 cm) is
best. Red means too close, under 10 in (25 cm), where LiDAR is unreliable;
the shutter button then gets a heavy red ring and a warning sign, but still
works. Orange means too far, over 20 in (50 cm).

- **ARKit** records every frame for the chosen burst length (0.5, 1 or 2 s; 2 s is the default):
  depth, confidence, pose, a 640-pixel-wide preview (JPEG quality 0.6), and
  high-resolution stills. *Stills* sets how many are kept: *First only*,
  *First and last*, or *All* (the default: start, every half second, and end).
  It is recorded in `settings.stillsMode` as `first`, `firstAndLast` or
  `all`. Each still adds 3–5 MB to the zip: with one still a half-second
  capture zips to about 7–9 MB, with two it can pass 10 MB, and the
  default (2 s, all stills, five in all) runs to about 25 MB. Depth is raw
  unless you turn on *Smoothed depth*.
- **AVFoundation** takes 1, 3 or 5 photos from the LiDAR depth camera, each
  with its own unfiltered depth map and lens calibration. There is no pose.

Only one of the two camera sessions runs at a time.

## Flattening on the phone

The app runs the FlattenKit package (`Packages/FlattenKit`) on each capture
when it is written. While it runs, the status text over the preview says
"Flattening…" and the stage. Then a result screen opens. *Flatten after
capture*, on by default, turns this off.

The result screen flips between three pictures of the first photo:

- **Flattened** has the folds found in the depth data unrolled.
- **Plain** is corrected as one flat plane, which is what an ordinary scanner
  app does.
- **Photo** is as taken.

Pinch to zoom, drag to move, double-tap to zoom in or out. The zoom stays when
you switch pictures, so you can compare one spot. Where Flattened and Plain
look the same, the depth added nothing.

Under the picture are the numbers in words (panels, fold angles, distance,
readings stacked, fit error, time), warnings in red, and the limits that
apply. Read the warnings before trusting the picture.

The results are saved in the capture folder as `flattened.jpg`, `plain.jpg`
and `flatten.json`, and go into the zip that is copied or shared. The two
pictures are saved turned a quarter turn clockwise from the sensor, so a page
shot with the phone upright is upright in the file. The turn button on the
result screen turns the view only. The capture's own files are not changed.

In the **Captures** list, the wand flattens an older capture and opens the
result. Once a capture has a result the button opens it, and **Redo** on the
result screen runs it again.

Limits of this first version:

- The page is found from depth alone. A page lying on a desk cannot be told
  from the desk, so the picture takes in what surrounds the page. Hold the
  page up, or fill the view with it.
- Folds are straight and parallel, four panels at most. Curl and wrinkles are
  not unrolled. Lens distortion is not corrected.
- The picture is squared to the folds found. If no real fold is found it may
  come out at a slant.
- Only the first photo is used. The app assumes the phone was upright.
- Flattening takes a second or two in a release build (TestFlight). A debug
  build run from Xcode is about ten times slower. After 60 s it is given up;
  the capture is still copied.

## Checks made on each capture

Each capture gets an optional top-level `stats` block in `capture.json`:
`medianCenterDepthMeters` (median of the centre-pixel depth over the depth
frames) and, in ARKit mode, `cameraPathMeters` (the distance the reported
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
`<label>-<source>-<yyyyMMdd-HHmmss>` (local time).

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
