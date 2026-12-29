# Capture Format (v2)

FlatScanCapture writes this. The analysis tools read it. Change it
only by changing both, and bump `formatVersion`.

Version 2 adds `depthEncoding`, and the app now stores depth as 16-bit
integers. Nothing else changed. Readers must still read version 1 captures,
which have no `depthEncoding` and hold `Float32` depth.

One capture is one folder. One capture is one burst of one page.

```
<label>-<source>-<yyyyMMdd-HHmmss>/   (label "scan" when capture.json has none)
  capture.json
  depth_0000.bin      one per depth frame
  conf_0000.bin       one per depth frame, if the source gives confidence
  image_0000.jpg      one per still (fewer than depth frames)
  preview_0000.jpg    optional small video-frame image per depth frame
  motion.bin          optional, the phone's raw motion readings (see below)
  liveoutline.json    optional, what the live outline did before and during the scan (see below)
  outline_user.json   optional, the page's outline as the person drew it afterwards (see below)
```

## Binary files

- `depth_NNNN.bin` — row-major, `depthWidth × depthHeight` values, no header.
  Distance along the camera's optical axis (z-depth), not ray length. The
  top-level `depthEncoding` says how each value is stored, the same way for
  every depth file in the capture:
  - `"uint16_0.05mm"` — `UInt16`, little-endian, in units of 0.05 mm:
    `value = round(meters × 20000)`, so `meters = value / 20000`. `0` means
    no reading. Writers store `0` for any input that is not finite or not
    above zero, and `65535` (3.27675 m) for anything farther than that.
    Rounding moves a reading by at most 0.025 mm. This is what the app writes.
  - `"float32"`, or no `depthEncoding` key (version 1) — `Float32`,
    little-endian, meters. Invalid readings are `0` or `NaN`.

  Readers hand out meters either way and treat `0`, negative and non-finite
  values alike, as no reading. A reader that meets a `depthEncoding` it does
  not know must refuse the capture rather than guess.
- `conf_NNNN.bin` — `UInt8`, row-major, same size as the depth map.
  ARKit values: 0 low, 1 medium, 2 high.

All rasters are stored in the sensor's native orientation (landscape, as the
API delivers them). The app never rotates them.

## capture.json

```json
{
  "formatVersion": 2,
  "depthEncoding": "uint16_0.05mm",
  "source": "arkit",
  "notes": "",
  "createdAt": "2026-12-11T21:50:00Z",
  "deviceModel": "iPhone16,1",
  "systemVersion": "18.2",
  "depthFrames": [
    {
      "index": 0,
      "timestamp": 12345.678,
      "depthFile": "depth_0000.bin",
      "confidenceFile": "conf_0000.bin",
      "previewFile": "preview_0000.jpg",
      "depthWidth": 256,
      "depthHeight": 192,
      "intrinsics": [fx, 0, cx, 0, fy, cy, 0, 0, 1],
      "intrinsicsReferenceWidth": 1920,
      "intrinsicsReferenceHeight": 1440,
      "cameraToWorld": [16 numbers],
      "trackingState": "normal"
    }
  ],
  "stills": [
    {
      "index": 0,
      "timestamp": 12345.700,
      "imageFile": "image_0000.jpg",
      "imageWidth": 4032,
      "imageHeight": 3024,
      "intrinsics": [fx, 0, cx, 0, fy, cy, 0, 0, 1],
      "intrinsicsReferenceWidth": 4032,
      "intrinsicsReferenceHeight": 3024,
      "cameraToWorld": [16 numbers],
      "lensDistortionLookup": null,
      "lensDistortionCenter": null
    }
  ]
}
```

### Rules

- `source` is `"arkit"` or `"avfoundation"`. The app writes only `"arkit"`;
  `"avfoundation"` is in captures from older builds, which readers must keep
  accepting.
- `depthEncoding` is `"uint16_0.05mm"` or `"float32"`; absent means
  `"float32"`. See Binary files.
- **Matrices are row-major.** `intrinsics` is 3×3, read left to right, top to
  bottom. `cameraToWorld` is 4×4 the same way, so the translation is elements
  3, 7 and 11. Apple's `simd` types are column-major: transpose on write.
- `intrinsics` are in pixels at the reference size given beside them. To use
  them on a raster of another size, scale `fx, cx` by `width / referenceWidth`
  and `fy, cy` by `height / referenceHeight`. The depth map covers the same
  field of view as the reference image.
- Camera axes follow the image: +x right, +y down, +z forward into the scene.
  A depth pixel `(u, v)` with depth `d` lifts to
  `((u − cx)·d/fx, (v − cy)·d/fy, d)`.
- `cameraToWorld` maps that camera space to the session's world space. ARKit's
  own camera space has +y up and +z toward the viewer; the app converts
  (flip y and z) before writing, so readers need no special case.
- `cameraToWorld` is `null` when the source does not track motion
  (old `avfoundation` captures). `trackingState` is then `"none"`.
- `timestamp` is seconds on the source's own clock. Compare only within one
  capture.
- `lensDistortionLookup` and `lensDistortionCenter` are filled when the source
  provides them (old AVFoundation captures; ARKit gives none), else `null`.
- `trackingState` is `"normal"`, `"limited"`, `"notAvailable"` or `"none"`.
- `lensDistortionLookup` is a flat array of radial magnification values, as
  AVFoundation gives them. `lensDistortionCenter` is `[x, y]` in pixels at the
  intrinsics reference size.
- A still's intrinsics reference size may differ from its `imageWidth` and
  `imageHeight`. Always apply the scaling rule.
- ARKit may repeat one depth map across consecutive frames. The app records
  every frame; readers that count independent readings must drop repeats.
- The folder timestamp is local time. `createdAt` is UTC.
- `label` is optional. Captures from app versions before 0.4 carry the
  label picked in the app (`flat`, `trifold`, `halffold`, `curled`,
  `wrinkled`, `other`); it was often left at `flat` and is not to be trusted.
  From 0.4 the app leaves it out, except for a Test sheets scan, where it is
  the step (`sheetB_thirds`). What a page looks like is labelled afterwards,
  from the photos, by the Mac session, in the captures repo's INDEX; readers
  must not need `label`, and the flattener never reads it or `notes`.
  `notes` is free text, for what a photo cannot show.
- Unknown keys must be ignored by readers.

## Optional extras

The app also writes these. Readers may use them but must not need them.

- Top level: `settings` (`burstSeconds`, `smoothedDepth`,
  `previewWidth`, `videoFormat`, `stillsMode`) and `warnings` (list of strings).
  `settings.smoothedDepth` true means ARKit's smoothed depth was recorded;
  noise measurements from such a capture are not valid. Old AVFoundation
  captures also carry `settings.photoCount`; the app no longer writes it.
- Top level: `stats`, with `medianCenterDepthMeters` and, for ARKit,
  `cameraPathMeters` and `burstDurationSeconds`. A path of more than half a
  meter per second means motion tracking failed, as it does in a moving
  vehicle.
- Top level: `paper`, the paper's size as the person capturing said it:
  "Letter", "A4", "Legal", "Half Letter" or "other". Absent when they left the
  picker on "auto". It is the answer key for the size the flattener measures.
- Depth frame: `trackingStateReason`, `exposureDuration`, `depthFiltered`,
  `depthAccuracy`, `depthQuality`.
- Still: `inverseLensDistortionLookup`, `trackingState`, `exposureDuration`.
- Still (ARKit): `motion` (`angularDegreesPerSecond`, `translationMMPerSecond`,
  and `blurPixels`, the estimated smear in the photo's own pixels),
  `scanSeconds` (time from the scan's start) and `checksMet` (names of the
  checks met by then). `sharpness`: `method` ("edgeWidth8"),
  `edgeWidthPixels` (the width of the photo's edges in its own pixels, the
  worse of `across` and `down`; 1 is crisp, lower is sharper) and `edges`
  (the edge pixels it rests on). Absent when the photo showed too little
  print to measure; that is not a verdict of "blurry". `lensPosition` (0
  near to 1 far, when the photo was asked for) and `iso`, when known.
  `distanceMeters` (the depth map's median when the photo came) and
  `pixelsPerMM` (the photo's pixels to the millimeter of paper there: focal
  length over distance; 11.8 is 300 dpi), in a scan that judged itself.
  `torchOn` (whether the phone's flashlight was on when the photo was asked
  for; absent when the phone has none) and `torchLevel` (0 to 1, only when
  on). Recorded only; the flattener does not read them. Old captures lack them.
- Top level (ARKit): `scan`, how the scan went. `mode` is "auto" or "manual";
  `endWhenGood` says whether the scan ended itself (then `maxSeconds` and
  `steadyOnlyStills` are given) or was a fixed burst. `durationSeconds`;
  `endedBy` ("good", "timeLimit", "user", "fixedBurst", "interrupted");
  `checks` (for each of `page`, `steady`, `depth`, `secondView`, `light`:
  `required`, `met`, `firstMetSeconds`); `missing`; `cues` (each line shown,
  with its time); `bestStillIndex`; `planeResidualMM` and `nonFlat`;
  `thresholds`. Also, when known: `heldSeconds` (steady time on the page);
  `outlineSeenShare` (share of the scan's frames in which the page's outline
  was found) and `pageAreaShare` (the outline's mean share of the view);
  `autoStarted` (the scan began without a tap); `afterTimeLimit` ("retake" or
  "keep", the user's choice after a Scan-mode scan that ran out of time).
  `pageLostSeconds` (time with the page not whole in view), `movingSeconds`
  (page in view, phone moving too fast) and `pagePhotoSeconds` (when a sharp
  photo taken with the whole page in view was first in hand; from then on
  the scan ends as soon as the other checks and the minimum time are met,
  whatever the hand does, unless "Move back a little" stands).
  `missing` may hold "hold": every check was met at the end, but no sharp
  photo was taken while the whole page was in view; or "focus", beside
  "steady": the phone was still but no photo measured sharp; or "near" (from
  2026-12-15): the scan ended, not good, with "Move back a little" standing. `sharpnessMethod`; `focusWaitSeconds` (time
  the ring waited for the lens); `liveEdgeWidthBest` and
  `liveEdgeWidthMedian` (the video picture's edge width, video pixels);
  `pagePixelsPerMM` (photo pixels to the millimeter of paper, from focal
  length and distance) and `pageLongPixels`, `pageShortPixels` (the page
  outline's sides in photo pixels). `scan.bestStillIndex` is the photo with
  the narrowest measured edges when two or more were measured, else the one
  with the least motion. `settings` gains `scanMode`, `scanUntilGood` and
  `steadyOnlyStills`; when the scan ended itself, `settings.burstSeconds` is
  the time limit.
- `scan.trace` (ARKit, from 15 December 2026, after build 76): what the scan's
  rules were fed, so that the scan can be replayed exactly through FlattenKit's
  `ScanIdle` and `ScanRun` (`ScanTrace.reading` turns a row back into a
  reading). `columns` names the numbers of every row, in order: `t` (seconds
  from the scan's start; negative before it), `meters` (the depth map's median
  over its middle), `validShare`, `residualMM` (distance from one plane),
  `outline` (null: the page finder had no answer; 0: it looked and saw no
  page; else the outline's share of the view), `extent` (the outline's larger
  side as a share of the view; from 0.43 the widest drawing of that outline in the last
  1.5 s, `LiveOutlineTracker.extentShare`), `edge` (1: a corner at the view's edge),
  `degPerS` and `mmPerS` (the phone's motion), `exposure`, `focal` (video
  pixels), `stillScale` (photo width over video width), `luma` and `blown`
  (light), `soft` (1: the lens was hunting or the picture soft), `near` (1:
  "Move back a little" stood, the latch that clears only beyond 27 cm),
  `tracking` (1: normal), `coarseSeconds` (before the scan: how long "Move
  closer" for the page's pixels had stood) and `armed` (before the scan, with
  "Start by itself" on: 1 while a start by itself was allowed, 0 while it
  waited for the page to leave the view after the last scan; null otherwise).
  A missing value is null. `idle` holds the last readings before the scan (at
  most 600, about a minute at ten a second, so a long wait is there whole; at
  most 30, three seconds, before version 0.10; none from before the previous
  scan ended); `idleCues` each change of the live cue then (`seconds`,
  `text`); `rows` every frame of the scan (at most 1,200); `stillRows`, for
  each photo in the order the rules heard of it, the row of the last frame
  before; `autoStartOn` true when "Start by itself" was on. Values are rounded
  (distance to 0.1 mm, shares to 0.001, `extent` to 0.0001 from version 0.10,
  so a value at the 0.80 limit shows which side it was on). About 30 KB for a
  4 s scan, up to about 60 KB more for a minute's wait. The
  `armed` column: 0 while waiting, after the last scan, for a new page (from
  version 0.6: out of view for a second, the picture inside the outline
  changed, the outline moved and settled, or the phone moved and came back;
  FlattenKit's PageChangeWatch). The `part` column (from version 0.38, the last; rows
  from before it are shorter): 1 where the outline was part of a larger shape seen in
  the last moments (one page of a spread), when no scan starts by itself.
- `scan.wait` (ARKit, from version 0.6): the wait before the scan, from the
  page first outlined (after the last scan) to the start or the tap.
  `seconds` is that time; `unmetSeconds` the seconds of it each start
  condition was unmet: `outline` (Vision saw no page), `page`, `steady`,
  `depth` (the checks; before version 0.10 `depth` was counted unmet whenever
  `page` was, so the two read the same; now it is depth alone: normal
  tracking and 60 % of the map valid), `armed` (a scan had just ended; waiting for another
  page), `approaching` (the phone still coming closer), `settling` (from 0.38: the outline
  was part of a larger shape seen in the last moments); `breaks` how many
  times a new set of conditions went unmet; `started` "auto" (the page check
  held 0.6 s, short breaks forgiven), "fallback" (the phone still with a page
  outlined for 3 s) or absent (a tap); `rearmedBy`, after the last scan, what
  showed a new page ("gone", "picture", "place", "moved"); `autoStartOn`.
  From version 0.10, `pageUnmetSeconds` splits `unmetSeconds.page` by why:
  `noOutline`, `near` ("Move back a little"), `edge` (not all in view), `far`,
  `small` (by area), `pixels` ("Move closer" for fine print: under 10 photo
  pixels to the millimeter), `other`. Absent when no page was
  outlined before the scan.
- Top level: `bestStillIndex`, the sharpest photo (`scan.bestStillIndex`),
  written when the scan ended itself. The app flattens from it; without it, from the
  first photo.
- Top level: `document`, written when the capture became a page of a
  document in Scan mode. `id` is the document's id, `page` the page's place
  when it was scanned (from 0; later reordering is not written back), and
  `replaces`, when present, the folder name of the capture this one was
  rescanned to replace. Ids only: nothing here describes the page.
  Pages can be inserted before or after others, moved and deleted later,
  so `page` may be stale; the document's own manifest (its ordered list of
  pages) says the order.
- Top level (ARKit): `light`, ARKit's light estimate over the recorded depth
  frames: `ambientIntensity` (median, lumens), `ambientIntensityMin` and
  `ambientIntensityMax`, `ambientColorTemperature` (median, kelvin) and
  `frames`. Each still also carries `exposureOffset` (EV) beside its
  `exposureDuration` and `iso`. Top level: `lightLabel`, the person's word for
  the lighting (Window, Ceiling lights, Overhead single, Desk lamp, Dim,
  Mixed), written only by app versions before 0.4, which had a Light picker;
  still read, absent from newer captures. Both are for evaluation only; the
  flattener reads neither. Old captures lack them.
- Top level (ARKit): `sheetCondition`, how crumpled the sheet looked while
  scanning (FlattenKit's `SheetCondition`). Up to 10 frames, at least 0.1 s
  apart, are measured on the 640-wide preview and the depth map; the values
  are the medians of the last `medianOf` of them (`frames` were measured).
  `share`: share of the blank paper's shading-gradient energy that runs 15-75
  degrees off the page's edges (print removed first; 0.667 for shading with no
  direction). `off`: the mean such gradient, in paper white per pixel of a
  320-wide picture. `rms1`: RMS distance of the page's depth points from one
  plane, mm. `verdict`: "crumpled" when `share` >= 0.47 and `off` >= 0.0029,
  else "bent" when `rms1` >= 3.5, else "flat" (leaving "crumpled" needs
  `share` < 0.44 or `off` < 0.0026). Recorded only: nothing acts on it.
  Absent when no frame could be measured. `flatscan-analyze --sheet-condition
  <folders>` computes the same from a capture's first half second.
- Top level (ARKit): `sweep`, written only when the scan asked for a guided
  sweep (Manual mode's Sweep switch, or a Scan-mode rescan of a page whose
  `sheetCondition` verdict was "bent" or "crumpled" or whose flattening came out
  poor). Once the scan's sharp page photo was in hand (Scan mode: when the scan
  was good; Manual mode: once a sharp photo was in hand and 0.8 s had passed)
  the person slid the phone the way an arrow showed, and photos were kept from
  places on the page's plane at least 15 mm from each other, each sharp by the
  scan's own rule (`sharpness`, else motion), 3 to 5 in all with the page photo.
  It ends when they span 50 mm, at five photos, after 4 s, after 2 s without
  5 mm of movement, or after 1 s without motion tracking; the scan then ends as
  it would have (`scan.endedBy` stays "good" or "fixedBurst"). Core fields:
  `asked` (true), `baselineMM` (largest distance between two kept photos on the
  page's plane), `direction` (the way asked for, a unit vector `[x, y]` in page
  coordinates: x along the page's long side, y along its short side; the sign
  carries nothing and is chosen with x >= 0; absent when the sweep never began),
  `stillCount` (photos of the sweep, the page photo included; 0 if it never
  began) and `reached` (they span 50 mm with at least 3). Extras: `reason`
  ("acrossCrease": the depth map's one clear crease or bend, slid across it;
  "crossingFolds": relief with no one direction, slid diagonally; "crumpled":
  the sheet looked crumpled, diagonally; "longSide": nothing clear, along the
  long side), `turned` (Manual mode's "Turn arrow": a quarter turn from the
  choice), `pageAxes` ("outline": the page outline's sides set x and y;
  "camera": no outline, the picture's long axis stood for the long side),
  `anchorStillIndex` (the page photo), `stillIndices` (every photo of the
  sweep), `endedBy` ("reached", "full", "time", "still", "tracking", "user",
  "interrupted", "notStarted"), `why` (for "notStarted": "noPhoto", "tracking",
  "scanNotGood"), `seconds`, `movedMM` (farthest the phone went from the page
  photo), `movedDirection` (the way the kept photos run, as `direction`),
  `rejectedStills` (taken but not kept: blurred, or too near another; their
  images are not written), `reliefMM` and `coherence` (the depth map's RMS
  height from one plane, and how far its slopes agreed in direction, 0-1).
  Sweep photos are taken while the phone moves (never only at steady moments;
  `steadyOnlyStills` does not apply to them), asked for by spacing and kept by
  sharpness. When the slide ends short (time, no movement, a tap) and the phone
  has gone at least 6 mm past the farthest kept photo, one closing photo is
  taken there and kept if sharp, so the far end of the slide is among them.
  Each kept sweep photo carries `sweepOffsetMM`, `[x, y]` from the page photo on
  the page's plane in the same coordinates, and `sweepDistanceMM`, its distance
  from the page photo; sweep photos are not shown to the
  scan's judge, so `bestStillIndex` stays a photo of the scan itself. During a
  sweep depth frames are kept at about ten a second. The flattener does not use
  any of this yet. Old captures lack it.
- Top level (ARKit, on a phone): `motion`, the raw motion readings kept beside the scan,
  for correcting rolling shutter later. Recorded only: the flattener does not read it. Absent
  in the simulator, in simulated sessions and in older captures. Keys: `file` ("motion.bin"),
  `requestedHz` (100; the real rate is in the timestamps), `sampleCount`, `fields`, `encoding`
  ("float64le_rows") and `clock`. `motion.bin` has no header: rows of 14 little-endian
  Float64 in the order of `fields`: `t` (seconds since the phone booted, the clock of
  `ARFrame.timestamp`, so the same as every depth and still `timestamp`), `rx ry rz`
  (rotation rate, rad/s), `ax ay az` (user acceleration, g), `gx gy gz` (gravity, g),
  `qw qx qy qz` (attitude). The last 120 s at most are kept.
- Top level (ARKit, 0.27 on): `liveOutline`, naming `liveoutline.json` beside the capture:
  `file`, `reads` (readings kept), `dropped` (left out because the scan ran long) and `bytes`.
  The file is the page finder's log (FlattenKit's `LiveOutlineLog`, read back by
  `flatscan-analyze --outline-log`, and played again through the present tracker with
  `--replay`): its readings over the 10 s before the scan and during it
  (at most 60, about 10 s), each with the time from the scan's start (`t`), the interface orientation
  (`o`), the Vision requests run (`req`), every shape offered (`cands`: its request `r`, corners
  `q` as x0,y0…x3,y3 in the picture as the sensor delivers it, 0…1 from its top-left; Vision's
  confidence `c`; a refusal `fault`; how it was lifted `lift`; the world corner angles `ang`,
  side ratio `side`, fill `fill`, shortest and longest sides `short`/`long` in m, area `area` in
  m², share near the plane `near`, shape score `shape` (it passes at 0.3), and for a shape that passed the steadiness
  term `move` and the score `score`; the size term follows from the areas), the choice `pick` and why (`why`), the outline shown after it
  (`shown`, smoothed) and whether it touches the edge (`edge`), and what keeping it cost (`us`,
  microseconds). From 0.36: each reading has `cam`, where the camera was (the top three rows of
  its camera-to-world matrix, row by row, 12 numbers; each row's last is the position in
  metres; ARKit's camera frame), and each lifted shape `w`, its four corners in that camera's
  frame (x, y, z of each, metres to the millimetre), so that an outline can be followed in the
  room when a log is replayed. From 0.36 `pick` is the shape the outline shown was taken from
  at that reading (none where it stood without one), and `why` may be "rival": another shape
  was the reading's best, not yet for long enough to be followed. From 0.38 `cands` may end with
shapes made here, not Vision's: `r` "union", the outline round two pages of an open book, with
`of` (the two shapes it was made of, by their place in `cands`), `q`, `area`, `shape`, `move` and
`score`; and a reading has `part` true where the outline shown was part of a larger shape of
the last moments (no scan starts by itself then). From 0.43 a reading has `extent`: how much
of the view the page spans, as the scan's rules were told (`shown`'s larger side, or a wider
drawing of the same outline from the last 1.5 s). `events` holds the instruction's changes (`hint`), the auto-start state
  (`auto`: off, armed, waiting, fired) and the end (`end`, with the outline held). Geometry and
  numbers only: no pixels, nothing read from the page. Recorded only; the flattener does not
  read it. Old captures, the simulator's first frames and scans with the outline off lack it.
- Top level (0.29 on): `userOutline`, naming `outline_user.json` beside the capture: `file`,
  `photo` (the photo it was drawn on) and `time`. Unlike the rest it is written after the
  capture, when the person moves the page's corners in Adjust edges, and both it and the file are
  removed by Reset. The file (FlattenKit's `UserOutline`) holds `version` (1), `photo`, `width` and
  `height` (that photo's size in pixels as stored), `corners` (four `[x, y]` in those pixels,
  sensor orientation, never turned; clockwise from the top left as the page was shown),
  `replaced` (the automatic outline it took the place of, in the same units; absent when none was
  found), `app` (version and build) and `time` (ISO 8601). `photo`, `width`, `height` and
  `corners` are named as in the test set's marked outlines, so each correction can be read as one.
  While the file is there the app flattens that photo inside that outline, "Process again"
  included. It is in the capture's zip, and a change to it sends the capture to S3 again.
- Still: `exposureOffset` is now written (it was measured but left out before).
- Top level: `appBuild` (the app's build number, from build 29) and `thermalState`, the phone's
  thermal state when the capture began: "nominal", "fair", "serious" or "critical". Recorded only: the
  depth sensor reads the page 2 to 3% too far (HISTORY.md, 2026-12-15, "where the page's scale error
  comes from"), and this is to tell whether that moves with a warm phone. Old captures lack it.
- Top level (app 0.22 and later): `interfaceOrientation`, how the screen stood when the scan
  began: "portrait", "landscapeLeft" or "landscapeRight" (the app's interface orientation; the
  app turns with the phone but never stands upside down). Recorded only: depth, photos, poses
  and previews stay in the sensor's own frame however the phone is held, and the flattener does
  not read it (FlattenKit reads past it). Old captures lack it; they were all portrait.

- Top level (app 0.54 and later): `power`, the battery and the heat (FlattenKit's `PowerRecord`). Recorded only.
  `photo` is the phone as the scan's last photo was asked for: `batteryLevel` (0 to 1), `batteryState` ("unplugged",
  "charging", "full" or "unknown"), `thermalState` (the words of the top-level `thermalState`), `lowPowerMode`,
  `brightness` (the screen's, 0 to 1), `torchOn` and `torchLevel` (as on a still).
  `session` is the scan screen from when it opened (the app came to the front) to the end of this scan:
  `openedAt` (seconds since 1970; the same in every capture of one session), `openSeconds`, `runSeconds` (of those, the
  seconds the ARKit session ran), `openBatteryLevel`, `charged` (a charger was seen in at some time), `dropPerMinute` (battery
  level lost a minute; 0.01 is one percent), `worstThermalState`, `searches` (live-outline searches run), `searchCPUSeconds` and
  `searchSeconds` (their CPU and wall seconds in all; the CPU is that of the thread each ran on, so work Vision hands
  to other threads, the GPU or the Neural Engine is not in it), `appCPUSeconds` (every thread of the app since the screen
  opened, flattening included) and `videoWidth`, `videoHeight`, `videoFPS` (the video ARKit runs).
  **The battery's level moves in steps of 0.01.** One step in a one-minute scan says nothing, so a drop per minute means
  something only over a session of several minutes: `dropPerMinute` is left out under five, and with a charger in. A key
  the phone could not answer is left out. `tools/power_report.py <folder>` prints a line for each session.
- Top level (app 0.54 and later): `stillFaults`, one entry for each photo whose camera numbers were not all numbers (or whose
  focal length was not above zero); absent when there were none. `request` (which photo asked for in the scan, from 1), `scanSeconds`, `badIntrinsics` and
  `badPose` (the places of the numbers that are not finite, row by row from 0), `infinite` (how many of them are infinite; the rest are NaN),
  `intrinsics` and `pose` (as ARKit gave them, its own axes, row by row, null where not finite), `referenceWidth`, `referenceHeight`,
  `trackingState`, `videoGapMS` (to the nearest video frame), `mended`, and when not, `why`. A photo with a bad pose is never
  mended ("badPose"); its entry also has `videoPose` (the nearest video frame's pose, in ARKit's axes, which was not used), `videoTrackingNormal`, and, when the
  scan had a sound photo before it, `fromLastPhotoMM` and `fromLastPhotoDegrees` (how far `videoPose` is from that photo's pose).
  For a sound photo the same question is answered by its `cameraToWorld` beside those of the depth frames nearest in time.
- Still (app 0.54 and later): `cameraFrom`, only on a photo mended so: "lens" (`intrinsics` are the nearest video frame's, scaled to the photo;
  `cameraToWorld` is the photo's own).

## A book's two pages (app 0.35 and later)

Results the app writes beside the capture; not part of the capture, and the
flattener does not read them back.

- `flatten.json` of an open book cut at its gutter holds `spread`: `split`
  (true), `axis` ("x": the gutter runs down the picture; "y": across it),
  `extent` (the picture's size along that axis, pixels), `gutter` (where the
  gutter crosses the picture's first and last row, or column, in pixels from
  the edge), `bend` (since 0.55: how far the gutter lies from the straight line between those two, pixels, at evenly
  spaced places from the first row to the last; without it the cut is straight), `score`, `source` ("line" since 0.48, or, since 0.56, "far side of the shade"; before 0.48, which proposer gave the place) and `evidence`
  (the terms weighed; since 0.48 `lineEnds` is new and `line` is measured another way, `valleyDepth`, `lineHeld`, `sideStep` and
  `offMiddle` are gone). A page that is not a cut spread has no `spread`.
- `spread-page1/` and `spread-page2/`, in the order the pages are read: each
  holds that page's `flattened.jpg`, `flatten.json` (its own size and
  `edgePaint`; `spreadPage` 1 or 2; no corners, outline or paper size, which
  belong to the whole), `ocr.json` and `text.txt`. `flattened.jpg` beside
  them stays the whole spread.
- `spread.json`: `{"joined": true}` when the person chose "Join pages" (the
  document shows the whole spread as one page), false after "Split pages".
  Absent until a choice is made. A new flatten that finds no spread removes it.
- `flatten.json` gains `photoDPI`: the photo's own pixels to the inch of paper
  on the page (focal length over the page's median distance). `dpi` is the
  picture's scale and sets its size on paper; where `photoDPI` is less, the
  picture holds the photo's detail and no more.
- `flatten.json` of a spread gains `castShadow` (app 0.47 and later): `pages`, for each page in
  order the share (0 to 1) of its bare paper that lies at the edge of a shadow cast across it, or
  null where the page is mostly pictures. In a page's own file it holds that page's number only.
- `flatten.json` gains `paperTone` (app 0.50 and later) where the page was found: `sides`, how light the picture is along its sides as
  a share of its lightest paper (of its three darkest sides the lightest; of a spread, the darker page's, without the gutter), and `dark`, the
  share of the picture that is bare paper of the page's colour and much darker than its lightest (of a spread, the darker page's). Each is null when the picture is too small to say.
  `edgePaint` gains `steps`: how much the page's edge jumps in and out, mm to the metre of the picture's border. A spread's `pageEdges` gain `evidence.offPaper`, how far the colour just inside the edge is from the page's paper.

- `flatten.json` gains `job` (app 0.54 and later): `wallSeconds` and `appCPUSeconds` of the whole job on the phone, reading the photo,
  saving and reading the text included. The CPU is the whole app's over that time, so the camera and the live outline
  are in it when they ran. `timings` has the flattening's own stages, in wall seconds.

The zip of a capture carries these folders along.

## Size

The app shares a capture as one zip. Rough sizes for a half-second ARKit
burst (about 31 depth frames of 256 × 192), measured on one capture:

| Part | On disk | Zipped |
|---|---|---|
| Depth, `uint16_0.05mm` | 3.0 MB | 1.6 MB |
| Depth, `float32` (version 1) | 6.1 MB | 4.6 MB |
| Confidence | 1.5 MB | under 0.1 MB |
| Previews | 1.9 MB | 1.9 MB |
| One full-size still (JPEG quality 0.9; 3.5 MB at 0.8 before) | about 5 MB | about 5 MB |

With one still that is about 7–9 MB zipped. Each further still adds about
5 MB (a Scan-mode scan keeps up to five); depth, confidence and previews grow with
the burst length.
