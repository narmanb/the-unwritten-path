# Living Painting — architecture decision and pipeline

## Decision

**Rust + wgpu 31 + WGSL, winit 0.30 + android-activity (NativeActivity), a
20-line Java subclass for immersive mode and insets.** No engine.

Why:

* The look depends on controlling the pass structure and the per-stroke data
  directly (instanced cards reading the underpainting's depth/material target,
  copying the underpainting for water, timestamping each pass). wgpu gives that
  with Vulkan on Android and a desktop backend for fast iteration and headless
  screenshots, from one codebase.
* winit's NativeActivity path needs no Kotlin/Gradle plugin work beyond a stock
  Android Gradle project; GameActivity would add an AndroidX dependency without
  a visible benefit for this prototype.
* Bevy was not used: its renderer would have had to be bypassed for every pass
  that matters here. Godot was not used, so the experiment does not drift back
  to mesh rendering and does not touch the existing game.

Pinned: rustc 1.97.0, wgpu 31.0.1, winit 0.30.13, glam 0.34.3, bytemuck 1.25.2,
android_logger 0.15.1, cargo-ndk 4.1.2, AGP 8.7.3, Gradle 8.14.3, compileSdk 35,
minSdk 26, arm64-v8a only. `Cargo.lock` is committed.

## Code layout (scene, rendering, input and platform kept apart)

| File | Role |
|---|---|
| `src/world.rs` | Scene: terrain height function (baked to a 512² texture), path spline, lake, trees, SDF landmarks, collision. Pure CPU, no graphics types. |
| `src/strokes.rs` | Persistent stroke generation from fixed seeds; semantic orientation; 16 m spatial chunks with four ranges each (coarse/fine × ground/objects). |
| `src/atlas.rs` | Procedural brush atlas (6 masks × 128×64, full mip chain). |
| `src/render.rs` | wgpu passes, culling and ordering, GPU timestamps (non-blocking ring). |
| `src/game.rs` | Walker, collision use, touch/keyboard/controller mapping, settings panel and overlay layout. |
| `src/app.rs` | winit lifecycle: surface create/destroy on resume/suspend, resize, frame pacing. |
| `src/platform.rs` | JNI hooks for safe-area insets and immersive mode. |
| `shaders/*.wgsl` | `common` (uniforms, noise, SDFs mirrored from world.rs, palette), `scene`, `strokes`, `post`, `ui`. |

## Frame

1. **Underpainting / visibility** (internal resolution, one full-screen
   triangle). Per pixel: heightfield march of the terrain texture (bounded
   steps, bisection refine), then sphere tracing of only those SDF objects whose
   bounding spheres the ray hits (arch, monolith, castle, island, 15 trees),
   analytic water plane, analytic distant plain for a true horizon, procedural
   sky. Shading is a palette ramp per material (shadow → mid → light, warm/cool),
   soft analytic tree-crown shadows, warm rim light, distance haze, and
   world-anchored directional broken-colour marks whose amplitude fades with the
   pixel footprint. Outputs colour (RGBA8) and view depth + material + object id
   (RGBA16F). Water reflects sky and (Medium/High) a short secondary trace.
2. **Copy** of the underpainting (water strokes read it, so reflections show
   through the strokes).
3. **Strokes**: one instanced draw per visible chunk range, sky first, then
   coarse far→near, then fine far→near. Each instance is 64 bytes (anchor,
   orientation, normal, seed, material/object, layer, mask, extra). The vertex
   shader projects the world orientation to the screen, sizes the card from the
   world length (clamped near the eye), fades sub-pixel strokes and distant
   layers smoothly (no popping), tests the anchor against the underpainting depth
   with 5 taps (soft visibility), shades from the same palette as the
   underpainting, adds controlled accents, and applies motion. The fragment
   shader samples the brush mask, rejects fragments covered by a *different*
   nearer object, and lifts bristle ridges (impasto).
4. **Post** to the display: aspect-preserving upscale, optional canvas weave and
   vignette, or a diagnostic view (depth, material id, stroke coverage heat).
5. **UI** at native resolution (bitmap font, no assets).

## Temporal behaviour

* Strokes are generated once and never re-seeded. With pigment motion off, two
  frames of a still camera are bit-identical.
* Pigment motion runs on a 10 Hz counter, separate from camera rendering: each
  stroke re-touches itself (small angle/tone change) every 0.7 s, staggered by
  its seed. Sky strokes drift along the swirl field, water strokes slide along
  the lake with fade-in/out lives, foliage sways in world space.
* LOD is distance- and pixel-size-driven alpha, so there is no layer swap.

## Quality presets

| | Low | Medium | High |
|---|---|---|---|
| terrain march steps | 56 | 88 | 128 |
| max ray distance | 230 m | 300 m | 380 m |
| coarse ground strokes fade by | 70 m | 105 m | 150 m |
| fine ground strokes fade by | 17 m | 25 m | 34 m |
| stroke budget coarse / fine | 70% / 55% | 100% / 80% | 100% / 100% |
| water reflection trace | off | on | on |

Objects (trees, architecture) keep their strokes to 2.2× those distances.
Internal resolution (144p–1080p) is independent of the preset.
