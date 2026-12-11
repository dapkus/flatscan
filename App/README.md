# FlatScanCapture

Phase 0 research tool. It records short bursts of LiDAR depth, camera pose and
photos of a sheet of paper, in the format described in
[`docs/CAPTURE_FORMAT.md`](../docs/CAPTURE_FORMAT.md). The interface is
throwaway; the recorded data is not.

## Build and run

You need a Mac with Xcode 15 or later and an iPhone with LiDAR (12 Pro or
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
so the yellow cross sits on the paper, check the distance in the status line,
and press the red button.

- **ARKit** records every frame for the chosen burst length (0.5, 1 or 2 s):
  depth, confidence, pose, a 640-pixel-wide preview, and high-resolution stills
  at the start, every half second, and at the end. Depth is raw unless you turn
  on *Smoothed depth*.
- **AVFoundation** takes 1, 3 or 5 photos from the LiDAR depth camera, each
  with its own unfiltered depth map and lens calibration. There is no pose.

Only one of the two camera sessions runs at a time.

## Getting captures off the phone

Each capture is a folder in the app's `Documents/Captures/`, named
`<label>-<source>-<yyyyMMdd-HHmmss>` (local time).

- **Finder:** connect the phone to the Mac, select it in the Finder sidebar,
  open the **Files** tab, and drag the `Captures` folder out of
  *FlatScan Capture*.
- **Files app:** On My iPhone › FlatScan Capture › Captures. From there you can
  AirDrop folders or copy them to iCloud Drive.
- The **Captures** list in the app also has a share button per capture, and
  swipe-to-delete.

A folder without `capture.json` is a capture that was interrupted; the list
marks it as incomplete.
