# Voxel Paint prototype (v0.18.0, experimental)

Branch `experimental/v018-voxel-paint`, started from the Van Gogh test at 0.17.1 (`6029dbe`). `main` and
every other branch are unchanged. APK: package `com.narmanb.unwrittenpath.exp.voxel`, label
"Unwritten Path - Voxel Paint Test", 0.18.1 (23).
0.18.0 (22) was built but left `trees.txt` and `dabs_index.txt` out of the APK (plain text files are not
exported unless listed), so its trees would not load on a phone. 0.18.1 exports them and the build now
fails if any map file is missing from the APK. It installs beside the main game and the other tests.

The app starts straight into the prototype (`res://voxel/voxel_main.tscn`). The old world's code is still
in the project (its tests still run in CI) but this app does not show it.

## Idea

A world with no terrain or tree models. Everything you see is painted:

- **Ground: voxel columns.** `voxel/terrain.gdshader` is one full-screen pass that casts a ray per pixel
  through a height map, column by column (exact grid walk), so every 0.25 m cell is a flat-topped column
  of painted colour. Farther away it walks coarser columns (mip levels) so a column stays about three
  pixels wide: nothing smaller than a few pixels, so nothing sparkles. Column sides take the ground
  colour; only real ledges and hillsides are shaded. It writes real depth, so trees sort against hills.
- **Painted maps.** `tools/gen_voxel_maps.py` paints the valley as images: `voxel/maps/color.png`
  (2048 x 2048, 0.125 m) is built from directional brush dabs with the light baked in: along the trail on
  the path, along contours on slopes, swirling on meadows, rippling on the lake, broad strokes on the
  far mountains, about one dab in five a pure accent colour (pink, violet, gold, teal) in the
  neo-impressionist way, violet-blue tree shadows. `height.f32` holds the 1024 x 1024 column heights
  (`height.png` is a viewable copy). The maps are ordinary images and can be repainted.
- **Trees: clouds of brush strokes.** Each tree is a few hundred dabs placed through a real 3D crown
  shape (umbrella pines with fanning strokes and lilac trunks, flame-like cypresses, bushes), coloured by
  where they sit in the crown (sunny side warm, inside cool and dark). `voxel/dabs.gdshader` turns each
  dab so its stroke follows its 3D direction on screen and keeps it at least two pixels wide. The dabs are
  precomputed (`voxel/maps/dabs.f32`, 119,550 dabs, 555 trees) and grouped in 32 m chunks for culling.
- **Sky:** the Van Gogh stroke sky from 0.17.

Walking: same controls as the game (left half of the screen moves, right half looks; WASD and mouse;
controller sticks), applied every displayed frame. The ground height is smooth for walking; trunks block
the way; the mountain rim is too steep to climb.

![Voxel Paint views: trail start, pine grove, lake, meadow](voxel-paint-views.png)

Captures: real OpenGL (Mesa llvmpipe), 180p internal resolution, shown at 2x.

## Motion

Walking the trail, 30 frames at the same 0.068 m step as the earlier tests, `best_shift_map` at 0.07:
share of the ground picture that changes between frames 0.075 (Painted 0.51, Van Gogh 0.17); stripe
amplitude 0.0028 (Painted 0.0085, Van Gogh 0.0068). No travelling bands in the kymograph.

## Checks

`tools/test_voxel.gd` (CI): maps and all dabs loaded, height mip levels present, starts on the ground at
eye height, walks about 4 m per second and follows the ground, pushed out of trunks, cannot climb the rim,
quality change updates the stroke size. The Astra, Van Gogh and smooth camera checks still pass.

## Not known yet

- **Speed on a phone.** Not measured. The terrain pass walks up to 420 cells for pixels near the
  horizon (most ground pixels stop within a few); the trees are about 120,000 small cards.
- Startup loads about 19 MB of maps and dabs.
- No castle, buildings, grass tufts or water movement yet; the old world's Art/Style buttons are not in
  this prototype.

## 0.18.2: same world at every Quality, soft distance

Owner feedback on 0.18.1 (phone screenshots from one spot at 144p, 480p, 540p
and 720p): the mountains changed with the Quality setting; the low-resolution
look was preferred, ideally with the near ground clearer than the distance.

- **Mountains changing with Quality (bug, fixed).** The terrain pass picked
  column size from the screen pixel size, so at high Quality rays walked many
  more small columns and ran out of steps (420) before the far rim: the far
  mountains turned into sky. Column size (and the trees' minimum stroke size)
  now never gets finer than at 180p (`lod_pixel_angle`), and the step budget is
  520. Reproduced here at the owner's spot (-7, -11): before, 720p lost the
  mountains; after, 144p, 180p and 720p show the same ridges.
- **No more column walls at fixed distances.** Switching to coarser columns
  now waits until the ray is above the coarser column, so no ring of column
  sides appears where the size changes.
- **Distance softening** (`voxel/distance_soften.gdshader`, new). A full-screen
  pass after the world reads the real scene depth: up to 7 m the picture is the
  full render; from 7 to 26 m it fades into soft 2x2 pixel blocks, and from 45
  to 90 m into 3x3 blocks; the sky counts as 52 m away. Only far pixels feed a
  block, so a near tree against far hills keeps a clean edge. A **Distance**
  button (F3) switches it between soft and sharp.
- **Default Quality 240p** (was 180p): with softening on, the near ground is
  240p, the middle distance about 120p, the far distance about 80p.

Walking check (trail start, 30 frames, 0.068 m apart, `best_shift_map`; same
capture for each): row stripes 0.0065 (240p sharp) and 0.0077 (240p soft),
against 0.0100 for 180p sharp; no bands. The far area changes more per frame
with softening (0.46 vs 0.36 of the far band), as any low-resolution picture
does when it moves. Phone speed of the extra pass is unmeasured.

![0.18.2 comparison](voxel-0182-distance.png)

## 0.18.3: Soft button (Near, Even, Far, Sharp)

Owner feedback on 0.18.2: the request was the opposite. The near ground
looked clearer than the distance, and that difference was the problem;
softening only the distance made it bigger. The softening pass now has four
modes on one **Soft** button (F3):

- **Near** (default): close ground and trees get the biggest soft blocks
  (3x3 up to about 4-9 m, 2x2 up to about 14-34 m), far stays as rendered,
  which is already coarse; near and far end up at a similar level.
- **Even**: the whole picture in soft 2x2 blocks.
- **Far**: the 0.18.2 look (near sharp, distance soft).
- **Sharp**: no softening.

Blocks now blend only with pixels at a similar distance (depth-ratio weight),
so softening the near tree does not smear it into the hills behind.

Walking check (same capture as 0.18.2, 240p): row stripes 0.0095 (Near),
0.0094 (Even), 0.0076 (Far), 0.0065 (Sharp); 180p sharp was 0.0100. No bands.

![0.18.3 soft modes](voxel-0183-soft-modes.png)

## 0.18.4: steady ground

Owner report on 0.18.3: "a weird band thing ... only on the ground" (and the
question whether the ground is polygons: it is not; the ground is height-map
columns found by a ray per pixel, and the only polygon is the one full-screen
rectangle the pass is drawn on).

Measured (240p, sharp, trail start, 30 frames, 0.068 m apart, per-row
`best_shift_map`): the ground 5-9 m ahead changed far more per frame than the
ground just ahead, peaking at row 142 (about 7 m): 0.416 there against 0.13
at 3.5 m. Cause: ground seen at a shallow angle is squashed on screen. Columns
and paint were sized only by how wide they look, so a 0.25 m column or a
0.125 m paint texel there is less than about one pixel tall and flickers as it
moves; nearer, they are several pixels tall and calm.

Fix: columns and paint are also sized by how squashed the ground looks
(`graze_columns`, `graze_color`; half weight, 0.5, so the trail keeps its
strokes; full weight blurred the ground too much). Results:

| 240p, trail walk | mid ground (rows 125-175) mean | peak row |
| --- | --- | --- |
| original, Sharp | 0.291 | 0.416 (7 m bump) |
| steady 0.5, Sharp | 0.248 | 0.363 (no bump; rises smoothly with distance) |
| original, Soft Near | 0.430 | 0.541 |
| steady 0.5, Soft Near (default) | 0.357 | 0.463 |

Row stripes with the defaults: 0.0086 (0.0095 before). A **Ground** button
(F4) switches between steady (default) and the original ground.

## 0.18.5: Even+Near, bigger buttons

Owner feedback on 0.18.4: the steady ground is an improvement ("probably
tolerable"); Near looks best up close, Even is best overall; asked for a
setting that keeps Even for the distance and adds more softening close up,
and for bigger buttons.

- New Soft setting **Even+Near** (default): soft 2x2 blocks everywhere (as
  Even), plus soft 3x3 blocks close up, fully to 5 m and fading out by 14 m.
  The Soft button now cycles Sharp, Near, Even, Even+Near, Far.
- Buttons: Soft, Quality, Ground and Music are now one 2x2 grid of equal,
  larger buttons (each at least 78 px tall, 11.5% of the screen height; before,
  Quality was 9% and the others about 6%).

![Even (top) vs Even+Near (bottom)](voxel-0185-even-vs-evennear.png)

## 0.18.6: Near strength button

Owner request: put the Even+Near variations on their own button that appears
when Soft is on Even+Near. The **Near** button (F5) sits under Soft and
cycles the close-up softening on top of Even (3x3 and 4x4 soft blocks,
given as fully on up to / gone by, in metres):

| Near | 3x3 blocks | 4x4 blocks |
| --- | --- | --- |
| Light | 3 / 8 | - |
| Medium (default, = 0.18.5) | 5 / 14 | - |
| Strong | 8 / 22 | - |
| Wide | 12 / 35 | - |
| Bold | 8 / 22 | 3 / 8 |
| Boldest | 12 / 35 | 5 / 14 |

![Near strengths](voxel-0186-near-levels.png)

## 0.18.7: Far button, Smooth and Area buttons

Owner request: a second button for the distance, and other ways to smooth the
whole screen or parts of it.

**Far** (F6, next to Near, shown with Even+Near) changes the distance on top
of Even (metres: fully on by / starts at):

| Far | Effect |
| --- | --- |
| Even (default, = 0.18.6) | 2x2 soft blocks everywhere |
| Sharper | 2x2 blocks fade out from 25 to 60 m (distance at render resolution) |
| Soft | 3x3 blocks fade in from 40 to 90 m |
| Softer | 3x3 blocks fade in from 18 to 45 m |
| Hazy | Softer, plus 4x4 blocks from 45 to 100 m |

**Smooth** (F7) runs after the soft blocks, at render resolution
(`voxel/smooth.gdshader`, drawn through a second view of the same size; off
costs nothing):

- Soft: edge-keeping 3x3 blur (alike neighbours averaged, strong edges kept).
- Strong: the same over 5x5.
- Paint: oil-paint (Kuwahara) filter, four 3x3 corners, calmest wins.

**Area** (F8, shown while smoothing): All, Sky, Far (from about 15-40 m and the
sky), Near (to about 6-16 m). Areas are found from where the ground would be on
screen (camera pitch and field of view), not from depth, so a tall nearby tree
counts as the ground below it.

Buttons are a 4x2 grid (each at least 70 px, 10.5% of screen height).

![Far settings](voxel-0187-far-levels.png)

![Smooth and Area](voxel-0187-smooth.png)

## 0.18.8: better trees

Owner feedback: the trees with egg-shaped leaves look like leaves floating in
the air; you can see through them. (Retro Diffusion was discussed for later,
for painted leaf-stroke textures; this version is procedural only.)

Cause: each crown was one cloud of ~210 smooth oval strokes near the surface
of one squashed ball, so gaps went straight through; and strokes right at the
camera (standing beside a tree) grew into giant ovals.

- **Umbrella pines** (`pine_canopy` in `tools/gen_voxel_maps.py`): 5-8 leaf
  clumps forming a flat-bottomed dome, each on a bark branch from the trunk
  top. Each clump has three layers: 6 big dark core strokes (fill the gaps),
  26 surface strokes lit by the sun and the dome, 12 small bright top strokes
  with more accent colours.
- **Cypresses and bushes**: more deep strokes (24%), which are now 1.75x
  longer and darker: a solid dark core.
- **Stroke shape** (`voxel/dabs.gdshader`): leafy strokes have a ragged,
  lobed edge that differs per stroke instead of a smooth egg; bark stays
  smooth.
- **Near camera**: strokes shrink away from 2.2 m to 0.35 m from the camera.

Strokes: 155,690 (was 119,550); `dabs.f32` 12.5 MB (was 9.6 MB). Phone speed
not measured.

![Trees before and after](voxel-0188-trees.png)

## 0.18.9: cypresses and pine undersides

Owner request after 0.18.8: fix the cypresses (solid but plain) and the dark
blue pine undersides. (The 0.18.8 APK build failed three times on a Docker
Hub "429 Too Many Requests" while fetching the build image, unrelated to the
code; 0.18.9 contains all of 0.18.8.)

- **Pine undersides**: strokes facing down are pulled toward a cool shadow
  green (0.20, 0.38, 0.33) instead of the ramp's navy end, and about one in
  five gets warm light bounced up from the grass (0.55, 0.62, 0.32).
- **Cypresses**: darker base; light and dark tongues spiral up the flame
  (three bands around the tree, twisting with height, a different phase per
  tree); 36 longer highlight strokes per tree sit on the bright tongues and
  the sunny side (`cypress_highlights`). A first try with 60 short, bright
  highlights read as confetti and was dropped.

Strokes: 161,090; `dabs.f32` about 12.9 MB.

![Pine undersides and cypresses](voxel-0189-cypress-undersides.png)

## 0.18.10: wind in the trees

Owner request: animate the trees with wind.

- **Sway weight per stroke** (generator; stored in the stroke colour's alpha,
  so the file layout is unchanged): 0 at the trunk base, rising with height
  (height^1.6) and toward the crown's outer edge; bark 0.6x.
- **Motion** (`voxel/dabs.gdshader`, vertex only), times the sway weight:
  - lean downwind, 0.12-0.62 m at Breezy, driven by
  - gusts: broad waves travelling downwind across the valley, so nearby trees
    move together and gusts visibly pass through the grove;
  - rocking: two slow sine terms whose phase shifts along the wind;
  - flutter: a small fast shake per stroke (0.07 m), only within 12-30 m.
  - Distant trees fade out of the motion from 35 to 80 m (sub-pixel motion
    there would only shimmer).
- **Wind** button (F9): Off, Light (0.45), Breezy (1.0, default), Stormy (2.6).

Standing still on the trail (240p, 48 frames at 24 fps): pixels changing per
frame 1.7% (Breezy), 3.3% (Stormy 2.0 in the check; final Stormy is 2.6).
Phone speed not measured; the extra vertex work is small next to the strokes'
existing billboard maths.

![Stormy wind, 8 frames across 2 s](voxel-01810-wind-strip.png)

## 0.18.11: sky swirl and a real lake

Owner request: add the sky swirl and lake shimmer; the lake "didn't look like
a lake at all", it needs depth.

- **Sky swirl** (`vangogh_sky.gdshader`, `swirl` uniform, off by default so
  the polygon Van Gogh style is unchanged): every stroke glides along the
  flow field from half a cell behind to half a cell ahead on its own
  staggered 7 s cycle, painted over by fresher strokes as it fades. The sky
  keeps flowing around its eddies and the sun with no accumulating
  distortion and no holes. About 5% of sky pixels change per 1/8 s.
- **Lake** (`water_color` in `voxel/terrain.gdshader`):
  - The generator writes `voxel/maps/lake_depth.f32` (512 x 512, metres).
    The basin floor is clamped at 0 m, so the real depth is at most 0.7 m;
    for shading the depth is shaped as a bowl, up to about 4.6 m in the middle.
  - Colour by depth: sandy fringe at the shore, turquoise shallows, deep
    ultramarine in the middle; 15% of the old painted strokes kept.
  - Ripples: lens-shaped dashes in rows across the wind, rows waving and
    drifting downwind at slightly different speeds; faded out by 25-90 m.
  - Sky reflection, mostly at grazing angles (Fresnel-like).
  - Sun glints: on about half of the dashes, where the slightly tilted dash
    mirrors the sun, twinkling; not within 5 m (they read as white slabs up
    close).
- The **Wind** button drives these too: Off stills trees, sky and lake;
  Light / Breezy / Stormy speed up the lake ripples (0.78 / 1.0 / 1.64).

![Lake and sky swirl](voxel-01811-lake-sky.png)
