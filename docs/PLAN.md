# FlatScan — Build Plan

Read [SPEC.md](SPEC.md) first.

## Approach

Prove the hard part before building the app around it. The risk is not the
camera screen or the PDF writer; those are well-trodden. The risk is whether
LiDAR depth is good enough to flatten a folded letter. Phase 0 answers that.

## Architecture

Swift and SwiftUI. Four modules, each a Swift package, so each can be built
and tested alone.

| Module | Job | Depends on |
|--------|-----|------------|
| `FlattenKit` | The math: depth points in, flat page out | Nothing Apple-specific |
| `CaptureKit` | Camera, LiDAR, page detection, auto-capture | AVFoundation, Vision |
| `DocumentKit` | Document model, on-disk storage, export | PDFKit, ImageIO |
| `StorageKit` | Destinations: local, iCloud Drive, Google Drive | FileManager, Drive API |
| App | Screens that tie it together | All of the above |

`FlattenKit` is pure Swift with no device dependency. Its tests run on
synthetic pages — a virtual sheet folded in a known way — so the math can be
checked without a phone in hand, and on CI.

### Capture source

Use AVFoundation's LiDAR Depth Camera, not ARKit. It delivers a full-resolution
photo with a matched depth map (up to 768×576) in one shot. ARKit's depth is
coarser (256×192) and its photos are harder to get at full quality. ARKit stays
in reserve if we later need to sweep the phone and merge several views.

### Flattening pipeline

1. **Find the page.** Vision's document detector gives the outline in the
   photo. Depth confirms it: the page is the surface nearest the camera.
2. **Lift to 3D.** Turn each depth pixel inside the outline into a point in
   space, using the camera's calibration.
3. **Fit a surface.** Depth is noisy, so fit rather than trust each point.
   - Tier 2: find creases, fit one plane per panel.
   - Tier 3: fit a smooth curved sheet.
   - Tier 4: fit a fine mesh.
   Sharpen crease positions using the photo, where a fold shows as a faint
   line that depth alone would blur.
4. **Unroll.** Lay the surface flat while keeping distances along it
   unchanged. For planes this is a hinge; for a mesh it is a solve that
   minimizes stretch.
5. **Resample.** For each pixel of the flat output, look up where it sat on
   the 3D surface, then where that landed in the photo. Copy the color.
6. **Enhance.** Even out lighting, whiten the paper, sharpen text.

Steps 2–5 run on the GPU (Metal) once the CPU version is correct.

## Phases

### Phase 0 — Feasibility spike

*Goal: learn whether LiDAR can do this. Throwaway code is fine.*

- Bare app that saves a photo, its depth map, and calibration to disk.
- Capture a test set: flat page, tri-fold letter, half-fold, curled page,
  wrinkled page. Several distances and lighting conditions.
- Offline, measure: how large is depth noise against fold height? How well do
  fitted planes match the true fold angles?
- Prototype tier-2 flattening on the captured data.

**Exit test:** a tri-fold letter comes out with straight text lines across
both folds. If it passes, proceed. If it fails, fall back to one of:
(a) sweep the phone and merge many depth frames;
(b) lean on the photo — text lines and page edges — with depth as a guide;
(c) a learned dewarping model with depth as an extra input.

### Phase 1 — Core scanner (v1)

- `FlattenKit` tiers 1–2, with synthetic-page tests.
- Capture screen: live outline, steadiness cue, auto-capture, shutter.
- Background flattening queue; page strip; rescan, delete, reorder.
- Enhancement modes and lighting cleanup.
- Manual edge adjustment.
- Document library and on-disk format.
- Export PDF, JPEG, PNG. Save to local, iCloud Drive, Files picker. Share
  sheet.
- Non-LiDAR fallback path.

**Exit test:** scan a ten-page stack of folded mail and save it as one PDF to
iCloud Drive in under a minute.

### Phase 2 — Harder paper, better files (v2)

- Tier 3 flattening.
- Text recognition and searchable PDF.
- HEIC, TIFF, plain-text export.
- Direct Google Drive sign-in, default folder, auto-upload.
- Naming rules, default destination.
- Post-capture edit: rotate, crop, re-enhance, flattened/original toggle.
- Move the pipeline to Metal if speed targets are missed.

### Phase 3 — Parity (v3)

- Tier 4 flattening.
- The rest of the v3 list in the spec, ordered by how often you reach for
  each. Decide the order after living with v2.

### Phase 4 — Ship

- Accessibility pass, localization hooks, App Store assets, privacy labels.
- TestFlight round with other people's mail.

## Testing

- **Math:** synthetic folded and curved sheets with known answers. Assert
  flatness and stretch error.
- **Real captures:** the Phase 0 test set becomes a regression suite. Each
  change to the pipeline is scored against it: text-line straightness, and
  characters recognized correctly.
- **App:** UI tests for the capture → rescan → export loop.

## What needs a Mac and a phone

The app must be built in Xcode and run on a LiDAR iPhone; the simulator has
no camera or depth sensor. `FlattenKit` and `DocumentKit` logic can be written
and tested anywhere Swift runs.

## Risks

| Risk | Likelihood | Response |
|------|-----------|----------|
| Depth too coarse or noisy for shallow folds | Medium | Phase 0 measures it; three fallbacks listed above |
| Minimum LiDAR range forces a distant, softer photo | Medium | Use the 48 MP sensor; test the range in Phase 0 |
| Glossy paper confuses LiDAR | Low–medium | Detect bad depth, fall back to four-corner |
| Tier 4 flattening is slow | Medium | Coarse mesh first, Metal later |
| Google Drive app verification delays | Low | Files picker covers v1 |

## Next step

Phase 0. It needs about a day of capture work on a LiDAR iPhone and settles
the main question.
