# ASCII World (experiment)

A first-person world drawn entirely in characters: Rust + wgpu + WGSL, Vulkan
on Android. It reuses the land, castle, lakes, walking and collisions of
`experiments/living_painting`, and none of its painting code.

It is **not a picture filter**. No picture of the scene is ever drawn. Rays ask
the world what each character cell is looking at, and the character is chosen
from the answer (material, slope, distance, which stone, which wave). On the
default black background, light and dark come from which character is used.

## Passes

1. **Facts** (`shaders/scene.wgsl`, `fs_facts`): 2 x 2 rays per cell. Each
   texel holds distance, material, object id and surface normal.
2. **Characters** (`shaders/ascii.wgsl`): one fragment per cell.
   - `fs_cells`: ground, rock, water, castle, round trees, clouds.
   - `vs_flora`/`fs_flora`: conifers, aspens and frailejones built from trunk,
     branch and leaf characters, with fuller forms as they get closer.
   - `vs_grass`/`fs_grass`: tufts and flowers planted at fixed world spots.
3. **Print** (`shaders/present.wgsl`): looks characters up in a 6 x 8 dot font
   (`src/glyphs.rs`), then draws the interface.

Marks and plants belong to world spots, and a plant snaps to the grid as one
piece, so it keeps its shape as you walk towards it.

## Run

    cargo run --release                                    # window
    cargo run --release -- capture out --views 0,3,9       # PNG stills
    cargo run --release -- walk out 60 --line 6.6,58,5.4,52.5
    cargo test --release

`--chars 0..4` sets the character size, `--black 0` the tinted background.

The Android build is `.github/workflows/android-ascii-world.yml`
(`com.unwrittenpath.asciiworld`, installs beside the other apps).

## Telling things apart on black

- **Trees**: a larger tree dims the plants behind it in the cells just outside
  its outline (`fs_flora_shade`, each cell once, by stencil). Greens vary a
  little per tree, and trees dim with distance.
- **Castle**: from afar only its shapes are drawn (battlements, sides, light
  and shade); stones take over patch by patch as they grow larger than a
  character. What stands behind it is dimmed a little (`castle_hush`).

## Not verified here

Captures use a software Vulkan driver. Frame rate, heat and how the motion
feels on a phone are unmeasured until it is tried on one.
