# Living Painting — first prototype results

Baseline: branched from `main` at 71c3752. Nothing outside
`experiments/living_painting/` and `.github/workflows/android-living-painting.yml`
was changed.

## Verified (this environment: Linux, wgpu on lavapipe = CPU Vulkan)

* Desktop build, `cargo test --release`: 3 tests pass (all WGSL modules parse
  and validate with naga 31; stroke generation is deterministic and finite;
  the walker is pushed out of a trunk and cannot walk into the lake).
* Android cross-build in GitHub Actions: `cargo ndk -t arm64-v8a` + Gradle
  `assembleDebug` succeeds. APK 3.2 MB; contains
  `lib/arm64-v8a/libliving_painting.so` exporting `ANativeActivity_onCreate`,
  `android_main` and both JNI hooks; depends only on system libraries.
* All eight deterministic viewpoints render in every view mode
  (`docs/media/`). 389,874 persistent strokes are generated at start-up.
* Pigment motion off, still camera: frames 0.1 s and 0.5 s apart are
  bit-identical (no re-seeding, no hidden animation).
* Pigment motion on, still camera: per 10 Hz tick 8–11 % of pixels change by
  more than 2/255 but only 0.03–0.09 % by more than 0.1 (gentle re-touching,
  not flicker).
* Walking 5 s along the path at 30 fps (960×540, 540p preset): mean temporal
  second difference 0.0085 for the full painting vs 0.0071 for the
  underpainting alone; pixels toggling by > 0.08: 0.57 % (painting) vs 0.97 %
  (underpainting). The strokes add little temporal noise. A centre-column
  kymograph shows continuous diagonal stroke tracks, no horizontal bands.
* Changing internal resolution keeps the same strokes in the same places; only
  sharpness changes (stroke placement is in world space, not screen space).

Timings printed by the capture tool are CPU software-rasteriser times and say
nothing about phone performance.

## Not verified (no device here)

* Anything at runtime on Android: start-up, Vulkan adapter selection on Adreno,
  touch, immersive mode, insets, suspend/resume, frame rate, thermals.
* Controller support on Android: buttons and D-pad are mapped through winit key
  codes; the left analog stick uses winit's joystick-as-touch events. Not tested
  on the Retroid Pocket 5; the right stick is not available through winit 0.30.
* GPU timestamp support: the overlay says "not supported" when the adapter does
  not expose timestamp queries; otherwise it shows per-pass GPU milliseconds.

## Known problems

* Strokes very close to the eye are clamped in size and fade below 1 m; on the
  near-ground view the bottom edge looks soft and streaky rather than crisp.
* Overdraw is high in tree crowns (coverage view is white there: 8+ layers)
  and along the distant ground band. Fine on desktop; to be measured on the
  phone before tuning.
* The distant ground between ~100 m and the horizon falls back to the
  underpainting and reads as a pale band.
* Round tree crowns are still fairly regular in silhouette.
* No physical-controller right stick; Android analog left stick relies on a
  winit quirk.

## How to compare on the phone

Settings (top right) → every toggle; "Underpaint" (top right) flips instantly
between underpainting and full painting. View cycles Full painting →
Underpainting → Depth → Material ID → Stroke coverage. Strokes cycles
Coarse + fine → Coarse only → Fine only. Timing overlay shows FPS, mean and
p95 frame interval (CPU), GPU pass times (timestamps), internal resolution,
backend, strokes submitted. Viewpoint steps through the eight fixed views used
for the screenshots.
