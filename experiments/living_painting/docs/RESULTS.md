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
* Walking 5 s along the path at 30 fps, 960×540 output, mean temporal second
  difference |f(t) − (f(t−1)+f(t+1))/2| (higher = more frame-to-frame change):

  | preset | underpainting only | full painting | pixels changing > 0.08 (under / painting) |
  |---|---|---|---|
  | 360p | 0.0071 | 0.0085 | 0.97 % / 0.57 % |
  | 540p (default) | 0.0062 | 0.0123 | 1.29 % / 1.35 % |

  At 540p the strokes roughly double the frame-to-frame change, but a per-pixel
  map of it follows the radial motion flow (strongest on the fast-moving near
  ground, then the horizon detail and tree crowns) with no horizontal bands or
  fixed screen pattern, and the share of strongly toggling pixels is about the
  same as the plain underpainting. This is motion of detailed paint, not
  shimmer, by these measures; it still needs your eyes on the device. A
  centre-column kymograph shows continuous diagonal stroke tracks.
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

## Update 2 — floating hill fix and "alive" motion

**Floating hill (owner report).** Cause, confirmed with the material-ID view: the
terrain ray-march ran out of steps on grazing rays beyond roughly 60–80 m, so
the ground between the meadow and the rim hills fell through to sky and the
hills appeared to float. Fix: distance-proportional march steps, a fallback hit
when the march ends just above the surface, and more steps per preset
(Low 72, Medium 96, High 136). Verified in local captures at Low and Medium:
the ground is continuous up to the hills.

**Motion added (all gated by the Motion toggle; Motion off is still static):**
- Wind gusts roll across the meadow: irregular world-space noise bends upright
  grass blades downwind and slightly brightens them.
- Stronger tree sway plus per-leaf flutter.
- The floating island bobs slowly (about ±0.7 m); its tree rides along.
- The floating arch piece bobs (±0.35 m).
- Sky currents drift faster and the whole sky turns very slowly.

**Walk flicker check (540p, same 150-frame walk):** mean temporal second
difference 0.0120 (before 0.0123); pixels toggling > 0.08: 1.23% (before 1.35%).
No regression measured. Not yet verified on a phone.

## Update 3 — crisp near ground and on-screen animation controls

**Soft strokes near the camera.** The prebuilt meadow and path strokes are
0.4–1.6 m long. Right under the camera they grew into huge, soft smears, with
the smooth underpainting showing between them. A new *near detail* pass draws
0.12–0.24 m marks on a world-snapped grid around the camera (128×128 cells,
two marks per cell, generated in the vertex shader, no extra memory). Each
mark is hashed from its world cell, so it stays put as you walk; it fades out
at 4.5 m (Low), 6.5 m (Medium) or 7.2 m (High). It can be toggled with
*Settings → Near detail* for A/B testing.

**Animation controls**, under the Settings button; tap to cycle
off → 0.5x → 1x → 2x → 3x → 4x:
- *Wind*: tree sway, leaf flutter and meadow gusts (strength and speed).
- *Sky*: speed of the sky currents.
- *Float*: how far the floating island and the arch piece bob.
- *Brush*: how much each stroke's angle and tone shimmers on the 10 Hz tick.

**Walk flicker check (540p, same 150-frame walk):** mean temporal second
difference 0.0138 (before 0.0120); bottom 40% of the screen 0.0199 (before
0.0155); pixels toggling > 0.08: 1.41% (before 1.23%). Most of the rise is
expected from the much finer detail in the foreground, but some of it may be
visible shimmer — to be judged on the phone. Not yet verified on a phone.

## Update 4 — swaying underpainting, castle, irregular crowns

- **Still "ghost" behind wind-blown trees (owner report).** The strokes swayed
  but the underpainting tree under them did not, so at high Wind the static
  base shape showed through. Both now use one shared sway function
  (`tree_wind`): the underpainting tree is sheared by exactly the same amount
  as its strokes. Checked in local renders at Wind 4x: no static shape showed.
- **Castle (owner report).** Removed the floating rock with the upside-down
  tower, and gave the castle a flat hilltop (the terrain is flattened within
  9–15 m of it).
- **Round tree crowns.** Each one is now different: a lopsided two-part core,
  lobes at uneven angles with one heavier side, its own stretch or squash, and
  added large-scale lumpiness.

## Update 5 — cliff, bushes, flowers; build cache

- **Rocky cliff** left of the path (about 7 m tall): tilted rock masses of
  different heights with rounded edges, horizontal strata and weathering
  noise. Its strokes follow the strata on the faces and run downhill on top.
  It is a solid object for the walker. New viewpoint: *Cliff & bushes*.
- **Bushes**: 26 low shrubs gathered around the cliff, the trees and the path
  edge (not on the path, in the lake or against the landmarks). Each is a
  lumpy squashed sphere in the underpainting with dab and hook strokes on
  top; about a third carry pink, white or yellow blossom. The walker
  collides with them.
- **Flowers**: meadow patches from a shared noise field, in four colour
  families (poppy red, buttercup yellow, daisy white, cornflower violet).
  Flower dabs are prebuilt strokes out to 74 m, plus extra small heads in the
  near-detail layer so close-up flowers stay crisp. In the distance, the
  underpainting carries the patch colour.
- Total strokes: 425,844 (was about 390,000).
- **CI**: Maven/Google downloads are now cached for this branch (the Gradle
  action only writes its cache from the default branch), and the Gradle
  step retries twice after a 60 s wait if a download is refused.

## Update 6 — escarpment, boulders, moving clouds

- **Escarpment instead of the lone rock (owner feedback with a reference
  photo).** The cliff is now part of the terrain: a raised plateau west of
  the path whose eastern edge is a sheer, ledged face about 10–14 m high,
  wandering in and out with buttresses and recesses. At both ends it relaxes
  into grassy slopes, and the plateau behind runs back into the rim hills.
  Steep ground is painted as grey limestone (strata marks, vertical cracks),
  with bands of green clinging to it and a grassy fringe along the top. Extra
  strokes are added on the face in proportion to its extra surface area. The
  walker can't climb steep faces (`walker_cannot_climb_the_cliff_face` test).
- **Boulders**: 10 squat weathered stones, half as scree at the cliff foot,
  half out in the meadows. Bushes: 24.
- **Clouds**: two layers drifting with the wind, a low puffy one (7 m/s at
  1x) and a high streaky one (3.5 m/s, slightly different direction), so they
  move at different speeds. Each layer is painted with its own strokes,
  generated on the GPU on a grid that travels with the clouds, so each mark
  rides along with its cloud. The underpainting and the sky-current strokes
  carry the same clouds softly. Controls: the on-screen *Clouds* button (speed
  off → 4x) and *Settings → Cloud cover* (none / few / some / lots).
  Checked: a 10 s still-camera time-lapse at 3x shows steady drift; mean
  temporal second difference in the sky band 0.0053.

## Update 7 — no sky through the cliff top, clouds overhead, flowers move

- **Sky peeking through the cliff top and the castle hill (owner video).**
  Cause: the terrain march stepped half the height gap at a time. At a steep
  crest that step could carry a ray right through the top of the face and out
  above the plateau, so a frame-dependent sliver of the crest showed sky.
  Fix: the march now uses a precomputed slope bound (the steepest slope within
  3, 12 and 48 m of each point, built once at start-up). It steps only as far
  as the ground could possibly rise in that distance, so it can't jump through
  a crest, and it still takes long strides over open meadow.
  Checked in software at 960×540 (material view, walking straight at the
  cliff):
  - The old march lost up to 1,400 px of crest per frame to sky, a different
    amount each frame. The new one loses about 5 px, which is edge noise.
  - Walking at the castle hill, the only change is at the far world edge,
    where the old march painted a fake strip of ground once it ran out of
    steps.
  - The underpainting pass is faster than before (about 0.14 s vs 0.22 s per
    software frame).
  - Not yet checked on a phone.
- **Clouds overhead.** Cloud patches are now a few hundred metres across
  instead of 500–800 m, so some usually sit overhead, not only along the
  horizon. Cover levels are a little higher (few / some / lots). Looking up,
  separate cloud marks give way to the sky's own swirl strokes and the
  underpainting carrying the cloud colour, so overhead clouds read as soft
  painted masses instead of chips or shards. The low, horizon-ward clouds
  keep their puffy marks.
- **Flowers.**
  - They nod slightly downwind and bob a little, more in gusts; it stays
    small even at 4x wind.
  - Flowers and upright grass part around the walker: the renderer keeps
    where you are, where you'll be in a moment, and where you were 0.7 s and
    1.4 s ago. Stems lean away from those points and flower heads move up to
    about 0.4 m aside and dip. The older points fade over 2.5 s, so the
    meadow closes up again behind you.
  - Checked by walking through the poppy field at (-62, -74): a lane opens
    ahead with poppies pushed to both sides.
- Walk flicker (default path walk, 540p, mean temporal second difference):
  0.0163 → 0.0165 overall, 0.0228 → 0.0228 near the camera; unchanged.

## Update 8 — quick fixes before the world expansion

- Walking speed 3.4 → 5 m/s. Pushing the stick all the way out (or Shift on
  a keyboard) runs at up to 10 m/s (was 7.5, keyboard only).
- Clouds halfway up the sky: the soft overhead treatment now starts lower
  (about 8° above the horizon instead of 17°), so the round-blob look is
  limited to clouds near the horizon.
- Cliff shadow strokes are warm grey instead of blue-violet, which from a
  distance read as holes in the rock.
- Boulders sit deeper in the ground.

## Update 9 — the castle and the wider world (0.1.11)

- **The castle.** The castle is now a small walled castle on its hill:
  - a curtain wall (about 26 × 22 m) with battlements;
  - four round corner towers: the two at the back have conical roofs, the
    two at the front are crenellated;
  - a gatehouse facing the path, with two towers and a round-arched passage
    you can walk through into the courtyard;
  - a keep against the back wall, which still carries the old leaning tower,
    plus a stair turret;
  - a hall with a pitched roof along the west wall, and a well.

  The hill now has a long, gentle skirt, so the path climbs to the gate
  instead of meeting a 7 m step.
- **The world beyond the valley.** The home valley sits in the middle of a
  4 km square of terrain, built once at start-up:
  - **Rocky Mountains to the north and west.** Ridged peaks up to about
    1,050 m. Two U-shaped glacial valleys run up into them, with meadows on
    their floors, spruce and fir on the lower slopes, golden or green aspen
    groves, bare rock and talus above the treeline, and snow higher up.
  - **Lakes.** Three alpine lakes in the valleys, one at the head of the
    north valley under the peaks. Lakes are held in by a shore or a low
    moraine.
  - **A canyon.** One side valley is a canyon between sheer walls several
    hundred metres high.
  - **Páramo to the east.** Golden tussock grassland with frailejones (shaggy
    trunk, silver-green rosette, a few yellow flowers) and three small
    lagoons, rising to a snow-capped volcano.
  - **Foothills to the south**, with a foothill lake. A ring of high
    mountains closes the world, and you can't walk past it.
- **How it is painted.**
  - The ground everywhere gets strokes made on the GPU, on nested grids
    around you. Each level doubles the mark size and the distance, so far
    mountains are painted too, not left as bare underpainting. Levels hand
    over mark by mark, so there is no visible seam.
  - Trees and frailejones are placed once (about 95,000 plants); within
    420 m they are drawn as brush marks. The number of marks per plant falls
    off smoothly with distance, so trees don't pop. Trunks block the walker.
  - The underpainting march now reaches 3–5 km. Above the highest ground
    nearby it takes long strides, and late in its step budget it relaxes, so
    far mountains don't show sky holes.
- **Viewpoints added:**
  - Castle gate
  - Courtyard
  - Rockies valley
  - Alpine lake
  - Canyon
  - Páramo lagoon
  - Volcano view
  - Forest
- **Tests added:**
  - walking up the path goes through the gate into the courtyard;
  - the curtain wall stops you;
  - the home and world maps agree at the seam (under 0.6 m);
  - every lake is held in all round;
  - tree trunks block the walker;
  - you can't walk off the edge of the world.
- **Checked in software (4 desktop cores):**
  - Building the world map takes about 2.9 s, plus about 1.0 s for the
    home strokes as before.
  - A 540p software frame takes 0.4–0.6 s, in the same range as before.
- **Not yet checked on a phone:** start-up time (expected to be several
  seconds longer than 0.1.10) and frame rate. The world textures use about
  56 MB of GPU memory. Low quality uses smaller ground grids.

## Update 10 — fixes from the owner's 0.1.11 phone test (0.1.13)

- **Striped, terraced ground in the wider world (phone only).** Likely cause:
  the phone's GPU blends the half-float height texture at half precision,
  which rounds heights of 200–1,000 m into 0.1–0.5 m steps. The shaders now
  read the four nearest height texels exactly and blend them in full
  precision. Software rendering never showed the steps, so this fix is not
  yet confirmed on a phone.
- **Stuck in lakes.**
  - The old lake push fought the steep-slope push, so you could get stuck.
    Water is now a shore you stop at (no swimming yet).
  - Walking along the shore slides along it.
  - Starting in water, any step to shallower water is allowed, so you
    can't get trapped.
  - New test: walk at every lake, stop dry at the shore, walk back out.
- **See-through trees and "stick" frailejones.**
  - Plants get more marks up close: conifers 280 (was 200), aspens 260 (was
    170), frailejones 90 (was 48).
  - Conifer and aspen crowns have a layer of broad, mostly shaded "body"
    dabs under the leafy marks, so you can't see through them. From far
    away these dabs carry the tree's shape.
  - Frailejones have a solid trunk: one broad mark plus a shaggy skirt of
    drooping dead leaves, warmer grey-brown in colour, and bigger rosettes.
- **FPS counter:** a new Settings option (FPS counter on/off) shows the frame
  rate in the top-left corner. It went out first in 0.1.12.

## Update 11 — clouds, quieter sky, cliff and tree performance (0.1.14)

From the owner's 0.1.13 phone test. The cliff and background fixes below
were made from their description and software renders; the video was
studied in Update 12.

- **Clouds only on the horizon, and round "bokeh" blobs overhead.**
  - Overhead cloud marks were drawn at 20% strength as big round dabs. They
    are now long brush marks at full strength, laid along each cloud's
    contours (around its edge, like a painter modelling a cumulus) and
    along the wind.
  - Thin cloud is a veil of colour; only the dense parts go to full white.
  - Each cloud has more body, and every Cloud cover setting has a little
    more cloud.
  - Cells behind the camera or below the horizon are skipped before any
    noise is computed, which saves work.
- **Sky swirls toned down, not removed.** The swirl centres pull about 45%
  as hard as before. There are fewer and weaker light, blue and lavender
  accents, and less light/dark rhythm.
- **The cliff looked like a pale grey slab that "clips through".**
  - It isn't a regression: 0.1.10 rendered the same. Beyond the fine
    marks' range (about 25 m), the face had only sparse big marks.
  - It now has about 2.6× as many big rock marks (1.1–1.8 m), and they
    stay on twice as far, so the face reads as rock at every distance.
- **Trees cost too much (FPS dropped when looking at trees).**
  - Each flora mark used to run its vertex shader six times. It now runs
    four, using an index buffer.
  - Plants are split into ten distance bands instead of four. Each band
    reserves only as many marks as a plant at its near edge can have, so
    far fewer vertices are run only to be thrown away.
  - In the forest viewpoint, flora vertex work drops from about 500k to
    about 200k vertices per frame. That was counted in software; the
    phone FPS gain still needs your test.
  - The plant list is no longer rebuilt and re-sorted every frame. It is
    rebuilt when you move 1.5 m or turn about 3°, and culled with a margin
    that covers the gap.
  - Nothing about the trees' look changed: before and after renders match.
- **Trees "not drawn until you get close" in the background.** Plants used
  to vanish with a hard cut at the edge of their range (420 m, or 160 m
  for frailejones). They now fade out over the last 14% of it, where the
  distant-forest canopy dabs already overlap.
- **Distant frailejones looked like brown sticks.** With few marks, one
  goes to the column and most go to the silver rosette, which is drawn
  larger.
- Not yet confirmed on a phone: all of the above. Startup and memory are
  unchanged.

## Update 12 — the cliff from the owner's video, and a hide-buttons option (0.1.16; build 15 was cancelled by a docs push)

Update 11 couldn't use the owner's video (the Drive connector refused a
file over 10 MB); the direct Drive download works, and the video was
studied for this update.

- **The cliff looked like fog.** In the video the home cliff is a pale,
  see-through smear: ghostly swirls and soft green bands, with long
  streaks dragged down it. Rendering it layer by layer (underpainting
  only, big marks only, small marks only) showed:
  - The underpainting laid the meadow's brush texture and its violet and
    yellow accents over the bare rock too. Projected on a near-vertical
    face, that texture turns into the ghostly swirls. Bare rock now has
    only its own strata and cracks.
  - The home limestone was nearly white in the light, and the lavender
    haze washed it into the sky. It is now warmer and a little deeper in
    tone.
  - The world-ground marks (the rings) could land on the cliff face, at a
    mid-face height, from 50 m on Low quality. They now wait until the
    cliff's own big marks fade, at twice the old distance (Update 11).
- **Hide buttons (new Settings option).** When it's on, the buttons are
  hidden and only a faint corner mark shows where they are. A tap in the
  top-right corner brings them back without pressing anything. They hide
  again 5 seconds after the last tap, but never while Settings is open.
  A new test covers this.
- Not yet confirmed on a phone.

## Next (after 0.1.16)

- **Settings panel fits the screen.** On the owner's phone the last row
  (Quality, Immersive) ran past the bottom edge; nothing was missing. The
  rows now shrink to the height left under the top buttons, with a third
  column on short, wide screens. A test checks that every row is on
  screen at the phone's shape and three others.

