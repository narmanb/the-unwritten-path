# Van Gogh style test (v0.17.0, experimental)

Branch `experimental/v017-van-gogh`, started from the Astra test at 0.16.3 (`e6b07ab`, Motion Even 2 by
default). `main` and every other branch are unchanged.
APK: package `com.narmanb.unwrittenpath.exp.vangogh`, label "Unwritten Path - Van Gogh Test", 0.17.1 (21).
0.17.0 (20) had the sky and colour pass only. 0.17.1 (21) paints the whole world in strokes (below).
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

3. **World strokes** (0.17.1, `painterly.gdshader`, `van_gogh` uniform). Every surface is repainted
   as brush strokes anchored to the world, so they stay put as you walk. Each stroke is one dab of the
   surface's own local colour (the material's colour at the stroke centre, slightly varied, leaning
   warm or cool, with a darker edge). Directions follow the form: along the trail on the path, rolling
   swirls in the grass, flame-like and rising in foliage, vertical on trunks, short and nearly
   horizontal on stone. Stroke size follows distance (about four pixels apart everywhere) in
   power-of-two world sizes that cross-fade, so strokes do not pop or shrink below a pixel. Fog is
   reduced to 55% in this style so distant strokes keep their colour.

Leaving the style restores the painted panorama sky and turns the pass off; `tools/test_vangogh.gd`
checks this (run in CI).

![Painted (left) vs Van Gogh (right), toward the sun and on the trail](painted-vs-van-gogh.png)

![Van Gogh sky looking up](van-gogh-sky-looking-up.png)

Captures: real OpenGL (Mesa llvmpipe), 180p internal resolution, Art Close Grain, shown at 2×.

![Van Gogh 0.17.1: whole world in strokes](van-gogh-world.png)

Walking the trail (real OpenGL, 180p, Motion Even 2, 30 frames, `best_shift_map` at 0.07): share of
the picture that changes between frames 0.51 in Painted vs 0.17 in Van Gogh; path-centre stripe
amplitude 0.0085 vs 0.0068. The strokes are larger than pixels, so they do not scintillate the way
fine grain does.

## Not done yet

- Dark blue broken outlines; impasto highlights.
- Water, and the Art presets other than the colour pass, are not stroke-painted.
- Not measured on Android. The sky shader evaluates 18 candidate strokes per sky pixel; at 180p that
  is at most about 70,000 pixels.

## Owner test

1. Install the APK from the release and open "Unwritten Path - Van Gogh Test".
2. Tap Style three times so it reads "Style: Van Gogh".
3. Look toward the sun and straight up, then walk the trail. Tap Style once more to return to Painted
   and compare.
