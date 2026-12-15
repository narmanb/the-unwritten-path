# Astra v0.16 — moving texture bands: investigation and experiment

Baseline: `main` = `71c3752ba4019ed105fc6db8639972906f2d3c63` (v0.13, build #17), re-verified on 2026-12-15.
Branch: `experimental/astra-v016-band-investigation` (new). `main`, `experimental/v014-irregular-grain-gemini`,
`experimental/v014-pixel-reconstruction` and all other refs are untouched.
APK: package `com.narmanb.unwrittenpath.exp.astra`, label "Unwritten Path - Astra Test", 0.16.0 (16).

Reference images the owner supplied are in `references/`. The motion video (36 MB) is not committed.

## 1. Summary

* The bands come from **time**, not from the paint. The game moves the camera in 60 Hz physics steps,
  and the owner's 120 fps recording shows every position twice. In each step a ground point moves down the
  180p screen by some number of pixels (its *flow*). That number changes smoothly from near 0 at the horizon
  to about 3 px at the bottom of the screen.
  * Where the flow is **a whole number of pixels** (≈1, 2, 3 px), every nearest-sampled pixel lands back
    on the same world point it showed before, shifted. Those rows look calm.
  * Everywhere else, sub-pixel paint is re-sampled at new texels and the region scintillates.
  * The result is alternating calm and intense stripes, two or three of them in the lower screen at
    walking speed. They move with pitch, terrain slope and speed. Close Grain and Fixed Grain make them much
    stronger, because they deliberately put sub-pixel detail close to the camera, where the flow is large.
* This explains the earlier observations without contradiction:
  * The bands appear in every style and with Art Off.
  * Scene Flat is clean, because untextured surfaces have nothing to scintillate.
  * Higher internal resolution weakens the stripes and packs them closer but does not remove them.
  * Earlier still-image fixes could not address a temporal effect.
* **Motion: Even** (opt-in) gives each screen pixel a fixed, never-changing offset for its texture sample,
  inside that pixel's own footprint. It is applied only where a texture layer is minified. Still frames keep
  the same palette, contrast and pixel statistics. In motion, a whole-number flow no longer re-hits the same
  points, so the calm stripes stop being special and the near field becomes as evenly fragmented as the
  distance. It uses no averaging, blur or frame-random noise, and changes no resolution, renderer, geometry
  or gameplay.

Status: strong evidence in real OpenGL captures, plus the same signature in the owner's phone video.
The improvement on the device is **not verified**. The owner's phone test is the acceptance test.

## 2. Method

* Godot 4.3 stable, real OpenGL 4.5 (Mesa llvmpipe) under Xvfb, 2340×1080 window giving a 390×180 viewport,
  the same as the owner's phone at 180p.
* `tools/astra_capture.gd` loads the real `main.tscn`, freezes player physics and moves the camera along a
  scripted, repeatable path. It uses either the real trail (straight walk toward −z from x=21, z=50) or a
  "lab" plane that uses the real painterly terrain material. It saves the raw 180p viewport every update.
  The step is 0.068 m per update (4.1 m/s at 60 Hz), matching the game.
* `painterly.gdshader` gained an `astra_diag` uniform (default 0, never in the UI). Values 1–9 peel the
  shader one ingredient at a time:
  * one texture;
  * plus the broad layer;
  * plus tile switching;
  * plus stepped light;
  * white-noise texels;
  * mip-filtered control;
  * lighting only;
  * texel-footprint view.
* `tools/astra_analyze.py` measures two things. *Change fraction* is the share of pixels whose colour changes.
  *Motion-compensated mismatch* is how much of a region still differs after the best whole-pixel shift between
  consecutive updates: low means it moved coherently (calm), high means it re-sampled (intense).
* The owner's video was reduced to native 180p (6×6 pixel blocks) and de-duplicated. It alternates real
  updates with repeated frames, with mean frame differences of about 18 and about 0.5.

## 3. Evidence

### 3.1 Same signature in the owner's video and in real-GL captures (Close Grain, Native)

Motion-compensated mismatch per screen row, path columns, walking forward (lower = calm):

| row | 119 | 125 | 131 | 137 | 143 | 149 | 152 | 158 | 161 |
|---|---|---|---|---|---|---|---|---|---|
| owner's phone video | .69 | .55 | **.33** | .43 | .47 | **.32** | **.22** | .34 | .38 |
| real-GL trail capture | .71 | .46 | **.30** | .54 | .52 | **.33** | .41 | .78 | .80 |

Both show calm minima near rows 131 and 149–152, separated by busier rows, with the distance uniformly busy.
For the default pitch, the geometry predicts a flow of 1 px per update at row ≈131 and 2 px at row ≈152.
The poses in the video and the capture are not identical, so only the pattern should be compared.

### 3.2 The stripes follow the flow's fractional part, not the paint (flat lab plane, analytic flow)

Mismatch at rows whose flow is near a whole number of pixels, against rows whose flow is near a half pixel,
for rows 120–175. The gap between them is the stripe strength.

| texture / mode | Native: whole / half → **gap** | Even: whole / half → **gap** |
|---|---|---|
| Close Grain | .27 / .69 → **.41** | .64 / .65 → **.01** |
| Fixed Grain | .43 / .83 → **.40** | .77 / .79 → **.02** |
| Art Off | .05 / .24 → **.19** | .12 / .24 → **.12** |
| one texture only (diag 1) | .03 / .18 → .15 | .09 / .17 → .08 |
| pure white-noise texels (diag 6) | .09 / .38 → .30 | .24 / .34 → .09 |
| sprint, pitched down, Close Grain | gap **.27** | gap **.06** |
| 30° yaw, Fixed Grain | gap **.39** | gap **.04** |

Pure white noise shows the stripes too, so they don't depend on the brush strokes. Mip-filtered sampling
(diag 7) moves smoothly; that look was rejected in v0.12. Even leaves the busy level where it was and raises
the calm stripes to match it, which is what makes the near field uniform. Art Off improves less, because its
near ground is magnified and Even deliberately leaves magnified layers crisp.

### 3.3 Real trail terrain: stripe amplitude (detrended row profile; lower = more uniform)

| style / art | Native | Even |
|---|---|---|
| Painted Close Grain | 0.044 | **0.022** |
| Painted Fixed Grain | 0.025 | **0.012** |
| Painted Art Off | 0.022 | **0.014** |
| Classic Close Grain | 0.035 | **0.019** |
| Modern Close Grain | 0.039 | **0.017** |
| Modern Fixed Grain | 0.028 | **0.012** |
| owner's phone video, Close Grain (reference) | 0.029 | — |

### 3.4 Look preservation (stills)

* Native output is **bit-identical to v0.13** in every capture compared:
  * Painted with Close Grain, Fixed Grain, Near Paint and Art Off (40–90 frames each);
  * Classic Close Grain;
  * Modern Close Grain and Fixed Grain.
* With Even, the colour histogram (L1) differs by at most 0.005 from Native and luminance contrast is unchanged
  (Close Grain 0.154 vs 0.154). Chunky near strokes keep crisp edges.
* The visible difference: in the minified mid-ground, horizontally stretched strokes break into finer
  fragments. The stroke-streak index falls from 0.50 to 0.21 for Close Grain and from 0.92 to 0.71 for
  Art Off. See `evidence/stills-*-native-vs-even.png` (same pose; Native left, Even right).

### 3.5 Hypotheses tested and rejected or set aside

* **Terrain facet creases.** The texel footprint jumps at every edge of the 2 m terrain triangles (see
  `evidence/footprint-faceted-terrain.png`). I rebuilt the trail area as a crease-free C1 surface through the
  same vertices (`smooth=0.25` in the capture tool; `evidence/footprint-smooth-terrain-diagnostic.png`).
  The zone metrics did not change (Art Off 0.171 vs 0.165, Close Grain 0.140 vs 0.142, Fixed Grain 0.062 vs
  0.067). This is real, but it is not the visible defect. No geometry change was made.
* **Row/column offsets.** This variant gave one fixed vertical offset per row and one fixed horizontal offset
  per column, which kept stills closer to Native. It weakened the stripes (gap 0.12 → 0.02 as the spread
  grew). However, it made rows shimmer differently from their neighbours: row-to-row roughness was
  0.041–0.050, against 0.015 for Native and 0.018 for Even. That is a static scan-line pattern in motion, so it
  was removed.
* Lighting steps, tile switching and the broad layer were not needed to reproduce the stripes: single texture
  and white noise already show them. They can still add world-anchored patches of their own, which Even does
  not change.
* Earlier approaches (averaging, reconstruction, mip filtering, octave warps) were not repeated.

## 4. What changed (files)

* `painterly.gdshader`, `classic.gdshader`: `grain_motion` uniform. When it is 1, every texture layer's
  coordinates get a fixed per-pixel offset inside the pixel footprint (`even_offset`, an interleaved-gradient
  pattern on `FRAGCOORD`). The offset is weighted per screen axis by `smoothstep(.75,1.5, texels per pixel)`,
  so magnified layers are untouched. No extra texture fetches. With 0, the code path is numerically identical
  to v0.13. Painterly also has the `astra_diag` diagnostic ladder (default 0).
* `surface.gdshader` (Modern): the same offset only on the explicit level-0 Close Grain / Fixed Grain detail
  samples. Modern's mipmapped base textures are untouched.
* `valley.gd`: `set_grain_motion()`. `main.gd`: Motion button (touch; controller right-stick click; desktop
  F6), status line shows "EVEN MOTION" when on, and visible Art / Ground cycles are reduced as requested
  (ids unchanged).
* `export_presets.cfg`, `project.godot`: Astra package id, label, 0.16.0 (16).
* `tools/astra_capture.gd`, `tools/astra_analyze.py`, `tools/test_astra.gd`: harness, metrics and wiring test.
* `.github/workflows/android-astra-investigation.yml`: branch-only build, separate signing cache, package
  verification and a uniquely named prerelease. `.github/workflows/android.yml` is unchanged.

**To return to the preferred Native look:** leave Motion on Native (the default), or simply open the normal
app. The Astra build installs alongside it and does not replace it.

## 5. Validation

| check | result |
|---|---|
| Godot 4.3 import (headless) | no parse, script or shader errors |
| headless startup | same 142 dummy-renderer "Parameter m is null" messages as untouched v0.13 (pre-existing); no new errors |
| `tools/test_astra.gd` headless and real GL | PASSED (defaults, Motion in all 3 styles, style re-apply, Art/Ground cycles, Scene flat round trip) |
| real-GL shader compile, Painted/Classic/Modern × Native/Even | no errors |
| Native bit-identical to v0.13 | yes, every capture compared (§3.4) |
| relative shader cost (llvmpipe, 1080p internal) | no measurable difference (≈60 s/60 frames either way); **not** an Android measurement |
| Android | not run here; see CI run and owner test |

## 6. Limitations and open risks

* This is desktop software OpenGL, not an Android GPU. Driver precision and derivative behaviour on Adreno
  or Mali are not verified.
* Even does not remove shimmer; it makes it uniform. If the owner preferred the calm stripes' smooth look
  over the busy look, Even is the wrong direction. The opposite direction (make everything calm) needs
  temporally stable sampling and would change the distant boil the owner likes; it was not built.
* Art Off and other magnified base layers improve only partly, by design, to keep chunky edges crisp.
* World-anchored variation (stepped light, wash tile switching, canopy shadow, terrain slope) is untouched.
* The 60 Hz physics step shown at 120 Hz (each position twice) is part of the mechanism. It was left as is to
  keep gameplay unchanged. Moving the camera every frame would shift the stripes but not remove them.

## 7. Owner phone test (no tools needed)

1. Install the Astra APK. It appears as "Unwritten Path - Astra Test" next to the normal game.
2. Open it, then confirm the HUD reads Painted / Close Grain / Quality 180p / Ground Original / Motion Native.
3. Walk forward along the trail from the start for about 10 seconds. Watch the lower third of the screen for
   the calm and busy bands.
4. Tap **Motion** so it reads Even (the status line shows EVEN MOTION), then walk the same stretch again.
5. Repeat steps 3–4 with Art: Fixed Grain, then while looking down a little. If a controller is connected, also try sprinting (A). Touch has no sprint, but a shorter push of the move thumb walks slower, which also moves the bands.
6. Stand still and compare a screenshot in each mode (Native, then Even) at the same spot.

What the outcomes mean:

* **Bands much weaker or gone with Even, and the look is still right:** the diagnosis holds. Keep Even and
  tune it from there.
* **Bands gone, but Even looks too busy or too fine:** the diagnosis holds and the remaining question is
  taste. A narrower offset is possible, but it brings some stripes back.
* **No difference on the phone:** the device behaves differently from the desktop renderer, or something
  else dominates there. Please send a short Native vs Even video at the same spot.
* **In Native, the bands change spacing when sprinting or looking down:** that by itself confirms the
  motion-step mechanism on the device.
