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
