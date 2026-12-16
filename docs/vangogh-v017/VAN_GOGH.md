# Van Gogh style test (v0.17.0, experimental)

Branch `experimental/v017-van-gogh`, started from the Astra test at 0.16.3 (`e6b07ab`, Motion Even 2 by
default). `main` and every other branch are unchanged.
APK: package `com.narmanb.unwrittenpath.exp.vangogh`, label "Unwritten Path - Van Gogh Test", 0.17.0 (20).
It installs beside the main game and the Astra test.

## What it is

A fourth entry on the Style button: Painted → Classic → Modern → **Van Gogh**. The game still starts
on Painted. Van Gogh draws the same Painted world, with two changes:

1. **Swirling stroke sky** (`vangogh_sky.gdshader`). The sky is painted from short, slightly curved
   brush strokes in two overlapping layers. Each stroke points along a flow field: a slowly turning
   base flow, four spiral eddies, and circles around the sun, which also gets concentric yellow rings.
   Colours run from cream at the horizon through cobalt to ultramarine, with white/cream clouds and
   rare yellow or green accent strokes. Each stroke has a slightly darker edge so it reads as a
   separate mark. The strokes are fixed to the sky, not the screen, and the field drifts and turns
   very slowly. A stereographic mapping keeps stroke size similar from horizon to zenith. Reflections
   and radiance get a cheap static gradient. Ambient light is a fixed colour, so scene lighting is
   unchanged.
2. **Van Gogh colour pass** (`art_canvas.gdshader`, `van_gogh` uniform). Richer colour (saturation
   ×1.35); shadows pushed toward ultramarine and violet; light pushed toward chrome yellow and orange;
   slight contrast. It is an exact 1:1 pass at the game's internal resolution, so the pixel grid is
   unchanged. It stays on with every Art preset.

Leaving the style restores the painted panorama sky and turns the pass off; `tools/test_vangogh.gd`
checks this (run in CI).

![Painted (left) vs Van Gogh (right), toward the sun and on the trail](painted-vs-van-gogh.png)

![Van Gogh sky looking up](van-gogh-sky-looking-up.png)

Captures: real OpenGL (Mesa llvmpipe), 180p internal resolution, Art Close Grain, shown at 2×.

## Not done yet

- Strokes that follow the shape of things (along the path, flame-like in trees) on the ground and
  trees; the world keeps the Painted grain.
- Dark blue broken outlines; impasto highlights.
- Not measured on Android. The sky shader evaluates 18 candidate strokes per sky pixel; at 180p that
  is at most about 70,000 pixels.

## Owner test

1. Install the APK from the release and open "Unwritten Path - Van Gogh Test".
2. Tap Style three times so it reads "Style: Van Gogh".
3. Look toward the sun and straight up, then walk the trail. Tap Style once more to return to Painted
   and compare.
