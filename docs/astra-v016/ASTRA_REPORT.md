# Astra v0.16 — moving texture bands: investigation and experiment

Baseline: `main` = `71c3752ba4019ed105fc6db8639972906f2d3c63` (v0.13, build #17), re-verified on 2026-12-15.
Branch: `experimental/astra-v016-band-investigation` (new). `main`, `experimental/v014-irregular-grain-gemini`,
`experimental/v014-pixel-reconstruction` and all other refs are untouched.
APK: package `com.narmanb.unwrittenpath.exp.astra`, label "Unwritten Path - Astra Test", 0.16.3 (19).
0.16.0 (16) was the first test build (Motion: Native / Even). 0.16.1 (17) added **Even 2** (§8).
0.16.2 (18) adds an opt-in **Camera: Smooth** setting (§9). 0.16.3 (19) makes **Motion: Even 2** the default
in this test app only, at the owner's request (§11); Native and Even stay selectable, main is unchanged.

Reference images the owner supplied are in `references/`. The motion videos (36 MB, and the owner's later
Even test video) are not committed.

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
Owner's phone test of Even (0.16.0): "Definitely better, it's still there but I think this is an improvement."
The owner's Even video measures about half the stripe strength of the earlier Native video (§8.1). The residual
is partly caused by Even's own offset pattern; Even 2 removes that cause (§8.2–8.4). Even 2 is **not verified on
the device**. Camera: Smooth (0.16.2, §9) targets the other half of the mechanism: the 60 Hz step shown twice on
a 120 Hz screen. The owner's phone video of 0.16.2 (§10) shows it drawing a new picture every frame. Native
then has one broad calm band instead of three, and Even or Even 2 with Smooth shows none.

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

**Correction (0.16.1):** this whole-versus-half comparison only sees calm stripes at whole-number flows.
Even's own offset pattern moves weaker calm stripes to other fractional flows, which this table cannot see,
so the Even column overstates the improvement. The flow-locked measure in §8.2 sees stripes at any phase.
The trail measure in §3.3 was not affected, and it showed roughly a halving, not removal.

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
* 0.16.1: `grain_motion` 2 = **Even 2** in all three shaders. It uses the same offset range, gate and layers,
  but takes the per-pixel offset from an independent hash (`fract` arithmetic on `FRAGCOORD`, no sine and no
  texture). `grain_motion > 0` enables the offset; values 0 and 1 render exactly as in 0.16.0.
* `valley.gd`: `set_grain_motion()`. `main.gd`: Motion button (touch; controller right-stick click; desktop
  F6) cycles Native / Even / Even 2. The status line shows "EVEN MOTION" or "EVEN 2 MOTION". Visible Art / Ground
  cycles are reduced as requested (ids unchanged).
* 0.16.2: `main.gd` Camera button (touch; controller Back/View; desktop F7): Standard / Smooth, default
  Standard. Standard runs exactly the old code path. Smooth makes the camera a top-level node that is redrawn
  every frame between the last two physics positions, and applies look input every frame (§9). The status line
  shows "SMOOTH CAMERA" when on.
* `export_presets.cfg`, `project.godot`: Astra package id, label, 0.16.2 (18).
* `tools/astra_capture.gd`, `tools/astra_analyze.py`, `tools/test_astra.gd`: harness, metrics and wiring test.
  `tools/test_smooth_camera.gd`: frame-by-frame camera motion check at a fixed 120 fps (also run in CI).
* `.github/workflows/android-astra-investigation.yml`: branch-only build, separate signing cache, package
  verification and a uniquely named prerelease. `.github/workflows/android.yml` is unchanged.

**To return to the preferred Native look:** leave Motion on Native and Camera on Standard (the defaults), or
simply open the normal app. The Astra build installs alongside it and does not replace it.

## 5. Validation

| check | result |
|---|---|
| Godot 4.3 import (headless) | no parse, script or shader errors |
| headless startup | same 142 dummy-renderer "Parameter m is null" messages as untouched v0.13 (pre-existing); no new errors |
| `tools/test_astra.gd` headless and real GL | PASSED (defaults, Native → Even → Even 2 → Native in all 3 styles, style re-apply, Art/Ground cycles, Scene flat round trip) |
| real-GL shader compile, Painted/Classic/Modern × Native/Even/Even 2 | no errors |
| Native bit-identical to v0.13 | yes, every capture compared (§3.4); re-checked in 0.16.1 (Close Grain, Fixed Grain, Art Off) |
| 0.16.1 Even bit-identical to 0.16.0 Even | yes (Close Grain, Fixed Grain, Art Off, 30 frames each) |
| 0.16.2 Native capture after the camera change | bit-identical (Close Grain, 10 frames) |
| `tools/test_astra.gd` camera checks | PASSED: default Standard, Smooth on/off, halfway interpolation, same view direction, Standard restored |
| `tools/test_smooth_camera.gd` (headless, fixed 120 fps, 60 Hz physics) | PASSED. Standard: the camera moved on 20 of 40 frames, 0.068 m each. Smooth: it moved on all 40 frames, 0.034 m each. Distance walked is the same (1.370 vs 1.367 m). Smooth lags the player's eye by at most 0.068 m (one physics step) |
| relative shader cost (llvmpipe, 1080p internal) | no measurable difference (≈60 s/60 frames either way; Even vs Even 2: 53.3–53.6 s per 40-frame run, both); **not** an Android measurement |
| Android | not run here; see CI run and owner test |

## 6. Limitations and open risks

* This is desktop software OpenGL, not an Android GPU. Driver precision and derivative behaviour on Adreno
  or Mali are not verified.
* Even does not remove shimmer; it makes it uniform. If the owner preferred the calm stripes' smooth look
  over the busy look, Even is the wrong direction. The opposite direction (make everything calm) needs
  temporally stable sampling and would change the distant boil the owner likes; it was not built.
* Art Off and other magnified base layers improve only partly, by design, to keep chunky edges crisp.
* Even 2 still leaves a small, measurable stripe in Close Grain (§8.3). Independent offsets cannot make every
  row's persistence identical for layers with only a few texels per pixel.
* World-anchored variation (stepped light, wash tile switching, canopy shadow, terrain slope) is untouched.
* The 60 Hz physics step shown at 120 Hz (each position twice) is part of the mechanism. Camera: Smooth (§9)
  addresses it without touching gameplay physics, at the cost of up to one physics step of view lag. On a
  60 Hz screen Smooth only adds that lag.
* Camera: Smooth was checked in one owner phone recording (§10). Its frame pacing looked even there (0–5% repeated
  pictures while walking), but no other device was tested.

## 7. Owner phone test (no tools needed)

1. Install the Astra APK. It appears as "Unwritten Path - Astra Test" next to the normal game.
2. Open it, then confirm the HUD reads Painted / Close Grain / Quality 180p / Ground Original / Motion Even 2 (from 0.16.3; earlier builds started on Motion Native).
3. Walk forward along the trail from the start for about 10 seconds. Watch the lower third of the screen for
   the calm and busy bands.
4. Tap **Motion** so it reads Even (the status line shows EVEN MOTION), then walk the same stretch again.
   Tap it once more for **Even 2** (EVEN 2 MOTION) and walk it a third time. Another tap returns to Native.
5. Repeat steps 3–4 with Art: Fixed Grain, then while looking down a little. If a controller is connected, also try sprinting (A). Touch has no sprint, but a shorter push of the move thumb walks slower, which also moves the bands.
6. Stand still and compare a screenshot in each mode (Native, Even, Even 2) at the same spot.
7. Tap **Camera** so it reads Smooth (the status line shows SMOOTH CAMERA), then repeat step 3 with Motion
   Native and then with Even 2. Also check that looking around and walking still feel right: Smooth is
   up to one physics step (about 17 ms) behind. Tap Camera again to return to Standard.

What the outcomes mean:

* **Bands much weaker or gone with Even, and the look is still right:** the diagnosis holds. Keep Even and
  tune it from there.
* **Bands gone, but Even looks too busy or too fine:** the diagnosis holds and the remaining question is
  taste. A narrower offset is possible, but it brings some stripes back.
* **No difference on the phone:** the device behaves differently from the desktop renderer, or something
  else dominates there. Please send a short Native vs Even video at the same spot.
* **In Native, the bands change spacing when sprinting or looking down:** that by itself confirms the
  motion-step mechanism on the device.

## 8. Follow-up: the owner's Even video, and Even 2 (0.16.1)

### 8.1 Owner's Even test video

The owner recorded a phone video of 0.16.0 with the HUD reading Painted / Close Grain / Ground Original /
Motion Even / 180p. The clip is 2340×1080, about 120 fps, 4.3 s long, and contains 240 distinct updates. It was
reduced to 180p and de-duplicated the same way as the first video. It contains three kinds of motion:

* looking down while walking (updates 10–60, about 3–5 px flow per update at the bottom of the screen);
* walking forward along the trail (95–160, about 3 px per update at the bottom);
* moving backward and sideways (180–235).

The first (Native) video walked forward at about 2 px per update. The two videos are not the same path or speed,
so only broad comparisons are fair.

Stripe amplitude in the path columns (152–242), using `best_shift_map` at the compressed-video threshold 0.07,
then `stripe_amplitude` on rows 112–166:

| clip | path centre | left bank | right bank |
|---|---|---|---|
| first video, Native, walking forward (updates 20–140) | 0.031 | 0.011 | 0.008 |
| Even video, walking forward (95–160) | **0.014** | 0.005 | 0.007 |
| Even video, looking down (10–60) | 0.008 | 0.006 | 0.005 |
| Even video, backward (180–235) | 0.006 | 0.005 | 0.004 |

`evidence/owner-video-kymographs.png` plots each screen row (down) against time (across). The Native video
shows sharp dark (calm) stripes in the lower screen. In the Even video they are much fainter but still traceable,
which matches the owner's "it's still there". `evidence/owner-video-native-vs-even-busy-map.jpg` shows where
pixels re-sample (white) or move cleanly (black). The curved calm arcs across the path and banks are much weaker
with Even but not gone.

### 8.2 Cause of the residual: Even's offset pattern repeats from row to row

Even (0.16.0) takes its offsets from an interleaved-gradient pattern. That pattern is built for smooth
dithering, so a pixel's offset differs from the offset of the pixel k rows below by almost the same amount
everywhere. Measured over the 390×180 screen:

* k = 2: 89% of pixels share one vertical difference (+0.11 px).
* k = 3: 93% of pixels share one horizontal difference (about −0.07 px).

At a flow of k plus that difference, most pixels again land on the same world points they showed before, so
weaker calm stripes come back at shifted flows. The whole-versus-half table in §3.2 could not see them. Even 2
uses an independent hash per pixel instead. For every k the differences spread smoothly over −1…+1 px, so no
flow brings the samples back into line.

The flat lab plane uses analytic flow, rows 96–175, so each band of flow ranges over different rows.
`flow_locked_amplitude` measures the part of the mismatch that repeats once per whole pixel of flow (lower =
weaker stripes):

| flow range (px per update) | 0.5–1.5 | 1.0–2.0 | 1.5–2.5 | 2.0–3.0 | 2.4–3.4 |
|---|---|---|---|---|---|
| Close Grain, Native | .211 | .107 | .059 | .134 | .150 |
| Close Grain, Even | .036 | .068 | .053 | .078 | .081 |
| Close Grain, Even 2 | .057 | .041 | .045 | .049 | .039 |
| Fixed Grain, Native | .106 | .103 | .101 | .091 | .088 |
| Fixed Grain, Even | .013 | .018 | .045 | .038 | .029 |
| Fixed Grain, Even 2 | .021 | .025 | .015 | .016 | .013 |

Even 2 roughly halves what Even leaves in the near field (the higher flows, lower on the screen), where the owner
sees the bands. In the far band (0.5–1.5) Even happens to sit slightly lower.

### 8.3 Real trail terrain, 0.16.1 (90 updates; stripe amplitude, rows 112–166)

Each cell gives path centre (columns 152–242) / right bank (242–362). These are wider columns than §3.3 used,
so the two tables' absolute values differ slightly. The left bank, at about 0.002–0.005 in every mode, shows the
floor of this measure.

| style / art | Native | Even | Even 2 |
|---|---|---|---|
| Painted Close Grain | .049 / .022 | .020 / .012 | **.016 / .005** |
| Painted Fixed Grain | .037 / .018 | .009 / .008 | **.004 / .003** |
| Painted Art Off | .021 / .011 | .014 / .009 | .014 / .008 |
| Painted Near Paint | .048 / .024 | .018 / .013 | **.013 / .007** |
| Classic Close Grain | .040 / .016 | .017 / .010 | .019 / .006 |
| Modern Close Grain | .046 / .021 | .016 / .011 | .015 / .008 |
| Modern Fixed Grain | .036 / .020 | .010 / .008 | .009 / .005 |

Other motion, rows 100–160, path centre / most of the width:

| case | Native | Even | Even 2 |
|---|---|---|---|
| sprint step, pitched down, Close Grain | .057 / .023 | .024 / .009 | **.018 / .006** |
| 30° yaw, Fixed Grain | .018 / .010 | .003 / .003 | .004 / .002 |
| walking backward, Close Grain | .048 / .024 | .021 / .010 | **.014 / .006** |

### 8.4 Look preservation (stills, trail, rows 95–175, 30 frames)

| art | mode | streak index | luminance s.d. | colour histogram L1 vs Native | equal-neighbour fraction across |
|---|---|---|---|---|---|
| Close Grain | Native | 0.57 | 0.160 | 0 | 0.133 |
| | Even | 0.23 | 0.160 | 0.005 | 0.096 |
| | Even 2 | 0.30 | 0.160 | 0.006 | 0.105 |
| Fixed Grain | Native | 0.13 | 0.123 | 0 | 0.059 |
| | Even | 0.05 | 0.123 | 0.005 | 0.039 |
| | Even 2 | 0.08 | 0.123 | 0.004 | 0.050 |

Even 2 keeps a little more of the horizontal stroke structure than Even and has the same palette and contrast.
In crops (`evidence/stills-close-grain-native-even-even2.png`, `evidence/stills-fixed-grain-native-even-even2.png`),
Even's mid-ground shows a faintly regular dither texture. Even 2's fragments are irregular, closer to the
existing brushwork.

### 8.5 Tested this round and not adopted

* **Offsets on magnified layers too** (gate `smoothstep(.3,.8)` instead of `(.75,1.5)`). No change for Close
  Grain or Fixed Grain. Art Off improved from .014 to .010, but chunky near strokes would get dithered edges.
  Not adopted.
* **Offset on the wash mask** (the world-anchored patch map that switches ground tiles). It changed 4% of pixels
  and had no measurable effect on the stripes. Not adopted.

### 8.6 Remaining options (not built)

* **Camera interpolation to every displayed frame.** Built in 0.16.2 at the owner's request; see §9.
* **Art Off near field:** see 8.5. It would cost some crispness of chunky near strokes.
* **Larger offset range:** this would further weaken the Close Grain residual, but it scrambles stills more.
  Not recommended under the look-first rule.

## 9. Camera: Smooth (0.16.2)

The owner asked for the camera interpolation from §8.6 as a separate on/off test.

**What it does.** Physics stays at 60 Hz: walking, collision, ledge steps and speed are unchanged. With Camera:
Smooth, the camera no longer rides the player body. Every frame it is drawn at the point between the player's
last two physics positions that the frame's timing calls for (`Engine.get_physics_interpolation_fraction()`). It
is therefore up to one physics step (about 17 ms) behind the body. Respawns snap without interpolation. Touch and
mouse look is applied every frame instead of at the next physics step. Controller look is integrated every frame
at the same rate per second. Camera: Standard (default) runs the unchanged code, and the capture tool's Native
output is unchanged.

**Why it helps.** On a 120 Hz screen Standard shows each 60 Hz position twice, so the image jumps by a whole
physics step every other frame. Smooth moves half as far every frame. Calm stripes sit at rows whose movement per
displayed frame is a whole number of pixels. At walking speed, the lower half of the screen moves up to about
3.4 px per step with Standard, which gives calm rows at 1, 2 and 3 px. With Smooth it moves up to about 1.7 px per
frame, so only the 1 px row is left.

Real trail, Painted, captured with 0.034 m per frame (Smooth at 120 fps) against 0.068 m per update (Standard).
Stripe amplitude, rows 112–166, each cell path centre / right bank:

| art / motion | Camera Standard | Camera Smooth |
|---|---|---|
| Close Grain, Native | .049 / .022 | **.026 / .011** |
| Close Grain, Even | .020 / .012 | .017 / .006 |
| Close Grain, Even 2 | .016 / .005 | **.014 / .004** |
| Fixed Grain, Native | .037 / .018 | **.015 / .014** |
| Fixed Grain, Even | .009 / .008 | .005 / .010 |
| Fixed Grain, Even 2 | .004 / .003 | **.003 / .002** |

The average busy level is unchanged (Close Grain centre .52 vs .54 Native), so the shimmer keeps its character.
`evidence/smooth-camera-busy-map-close-grain.png` shows three calm bands across the path with Native and the
Standard camera, one with Smooth, and a nearly uniform field with Even 2 plus Smooth.

On the flat lab plane, the flow-locked measure of §8.2 is unreliable when the flow is below one pixel per frame,
which is most of the screen with Smooth. It is not used for this comparison.

**Costs and risks.** The camera lags by up to one physics step. The view moves more smoothly, which changes the
feel of motion even with Native textures. The GPU renders the same number of frames as before. On the owner's
phone, frame pacing with Smooth looked even (§10). Other devices are untested.

## 10. Owner's phone video of 0.16.2 (Camera: Smooth)

The owner recorded a 21.5 s screen recording on the phone. It is 2340×1080 at about 120 fps; the recorder's
frame interval varies between 7 and 9.5 ms. Painted / Close Grain / Ground Original / 180p throughout, with
the settings changing as follows (read from the HUD):

| time | Motion | Camera |
|---|---|---|
| 0–7.0 s | Native | Smooth |
| 7.0–10.2 s | Native | Standard |
| 10.2–12.9 s | Native | Smooth |
| 12.9–18.1 s | Even | Smooth |
| 18.1–21.5 s | Even 2 | Smooth |

**Smooth works on the device.** The video was reduced to 180p and compared frame by frame. With Standard,
frames alternate between a full step (mean difference about 36) and a repeated picture. With Smooth, every frame
changes by about 15–16. While walking with Smooth, the share of repeated pictures was:

* 0–0.2% with Native;
* 1.6% with Even;
* 4.7% with Even 2. That stretch includes turning and stops, and some repeats may come from the recorder's
  timing.

**Bands.** Each row was scored with `best_shift_map` over the path columns (152–242) at the
compressed-video threshold 0.07, taking only frames with a new picture. Lower values = calmer.
"Wobble" is the standard deviation of the profile around a 25-row moving average, for rows 112–166.

| walking stretch | row 112 | 124 | 136 | 145 | 151 | 160 | 166 | wobble | calm bands |
|---|---|---|---|---|---|---|---|---|---|
| Native + Standard (7.3–8.4 s) | .59 | .26 | .48 | .17 | .33 | .21 | .37 | **.097** | three (rows ≈124, 145, 160) |
| Native + Smooth (2.9–6.8 s) | .55 | .55 | .43 | .27 | .28 | .35 | .38 | **.027** | one broad band (rows ≈142–151) |
| Even + Smooth (15.6–17.4 s) | .44 | .43 | .38 | .34 | .32 | .26 | .27 | **.011** | none; gradual fall toward the bottom |
| Even 2 + Smooth (20.6–21.4 s) | .47 | .50 | .49 | .47 | .47 | .39 | .35 | **.011** | none; level to row ≈150, then a gradual fall |

`evidence/owner-video-smooth-camera-kymograph.png` plots the whole recording as rows (down) against time
(across). The three dark calm stripes of Native + Standard and the single broad one of Native + Smooth are
plainly visible. The walking parts with Even and Even 2 show none.

This matches §9. Smooth turns Native's three calm bands into one, and Even or Even 2 then removes the remaining
one. What is left with Even / Even 2 + Smooth is a gradual calming toward the bottom of the screen, where texture
layers are magnified and deliberately left crisp. It is a gradient, not a band. Even 2 stays level further down
the screen than Even.

Limits: the stretches are at different places on the trail, at different speeds, and of different lengths. The
Even 2 stretch is under one second and includes turning before it. Owner's visual judgement: not yet received.

## 11. Owner feedback on 0.16.2 and Even 2 as the Astra default (0.16.3)

Owner's motion feedback (phone, 0.16.2):
- Could not tell Camera Standard from Smooth.
- Bands are least noticeable with Even or Even 2; no perceived difference between the two.
- "I still see a little something but it's not terrible." Owner asked for Even 2 as the default of this
  experimental build and does not want main changed yet.

Two further full-quality phone recordings (2340×1080, 120 fps, via Drive; not committed), measured with
`best_shift_map` at threshold 0.07 on frames scaled to 390×180, columns left of the HUD:

| Recording | Segment | Busy level | Wobble (rows 45–171, 25-row detrend) |
|---|---|---|---|
| Even 2 + Smooth, courtyard → trail | courtyard 0–3 s | 0.39 | 0.021 (static wall/ground edge, not travelling bands) |
| | courtyard 3–6 s | 0.41 | 0.007 |
| | trail 6–9 s | 0.24 | 0.007 |
| Castle wall, walking toward/away, Smooth | Native | 0.30 | 0.018 |
| | Even | 0.31 | 0.017 |
| | Even 2 | 0.30 | 0.018 |

For comparison, §10: Native + Standard 0.097, Native + Smooth 0.027, Even/Even 2 + Smooth 0.011.

Observations:
- Native shows a speckled flickering line at the base of the wall where it meets the grass; Even and Even 2
  remove it.
- Even and Even 2 are not distinguishable in these recordings (the lab difference in §8 is smaller than
  what the phone videos resolve).
- Close to the wall, a faint fan of thin calm/busy lines crosses its lower half in all three modes. The
  wall's texture is then near one texel per pixel, below the Even/Even 2 gate (0.75–1.5 texels/pixel), so
  it is the same aliasing on magnified texels that Even does not address. Weak; not reproduced in-engine.
  Left open unless the owner notices it in play.

0.16.3 change: `main.gd` starts with `grain_motion = 2` (Even 2). Shader uniform defaults stay 0, so any
material not driven by `main.gd` is unchanged. `tools/test_astra.gd` now checks the Even 2 default and that
Native is still one tap away. Camera default stays Standard. Headless checks: Astra checks PASSED, Smooth
camera checks PASSED; the 142 headless "Parameter m is null" messages are identical before and after.
