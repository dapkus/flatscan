# Capture Format (v1)

The Phase 0 capture app writes this. The analysis tools read it. Change it
only by changing both, and bump `formatVersion`.

One capture is one folder. One capture is one burst of one page.

```
<label>-<source>-<yyyyMMdd-HHmmss>/
  capture.json
  depth_0000.bin      one per depth frame
  conf_0000.bin       one per depth frame, if the source gives confidence
  image_0000.jpg      one per still (fewer than depth frames)
  preview_0000.jpg    optional small video-frame image per depth frame
```

## Binary files

- `depth_NNNN.bin` — `Float32`, little-endian, meters, row-major,
  `depthWidth × depthHeight` values, no header. Distance along the camera's
  optical axis (z-depth), not ray length. Invalid readings are `0` or `NaN`.
- `conf_NNNN.bin` — `UInt8`, row-major, same size as the depth map.
  ARKit values: 0 low, 1 medium, 2 high.

All rasters are stored in the sensor's native orientation (landscape, as the
API delivers them). The app never rotates them.

## capture.json

```json
{
  "formatVersion": 1,
  "source": "arkit",
  "label": "trifold",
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

- `source` is `"arkit"` or `"avfoundation"`.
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
  (`avfoundation`). `trackingState` is then `"none"`.
- `timestamp` is seconds on the source's own clock. Compare only within one
  capture.
- `lensDistortionLookup` and `lensDistortionCenter` are filled when the source
  provides them (AVFoundation calibration data), else `null`.
- `trackingState` is `"normal"`, `"limited"`, `"notAvailable"` or `"none"`.
- `lensDistortionLookup` is a flat array of radial magnification values, as
  AVFoundation gives them. `lensDistortionCenter` is `[x, y]` in pixels at the
  intrinsics reference size.
- A still's intrinsics reference size may differ from its `imageWidth` and
  `imageHeight`. Always apply the scaling rule.
- ARKit may repeat one depth map across consecutive frames. The app records
  every frame; readers that count independent readings must drop repeats.
- The folder timestamp is local time. `createdAt` is UTC.
- Unknown keys must be ignored by readers.

## Optional extras

The app also writes these. Readers may use them but must not need them.

- Top level: `settings` (`burstSeconds`, `smoothedDepth`, `photoCount`,
  `previewWidth`, `videoFormat`, `stillsMode`) and `warnings` (list of strings).
  `settings.smoothedDepth` true means ARKit's smoothed depth was recorded;
  noise measurements from such a capture are not valid.
- Top level: `stats`, with `medianCenterDepthMeters` and, for ARKit,
  `cameraPathMeters` and `burstDurationSeconds`. A path of more than half a
  meter per second means motion tracking failed, as it does in a moving
  vehicle.
- Depth frame: `trackingStateReason`, `exposureDuration`, `depthFiltered`,
  `depthAccuracy`, `depthQuality`.
- Still: `inverseLensDistortionLookup`, `trackingState`, `exposureDuration`.
