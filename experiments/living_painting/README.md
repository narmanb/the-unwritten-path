# Living Painting renderer (experiment)

A standalone prototype that renders a walkable dream landscape as a living
painting. It lives entirely in this directory and does not touch the Godot game,
its assets or its release workflow.

* Rust + wgpu 31 + WGSL; winit 0.30 with Android NativeActivity (Vulkan on
  Android, Vulkan/GL/Metal/DX12 on desktop). Versions are pinned in
  `Cargo.toml` and the lockfile is committed.
* No mesh assets: terrain is a baked height function ray-marched per pixel,
  every other form is a signed distance function, and the sky is procedural.
* The picture is made of ~340k persistent world-space brush strokes generated
  once from fixed seeds and drawn as instanced cards with a procedural brush
  atlas (oil, dry brush, tapered, split bristle, dab, hook).

See `docs/ARCHITECTURE.md` for the pipeline and the reasons behind it.

## Run on desktop

```
cargo run --release                      # window: WASD/arrows, drag mouse to look
cargo run --release -- capture out       # deterministic viewpoints to PNG
cargo run --release -- walk out 90       # 3 s walk along the path, 30 fps frames
cargo test --release                     # scene + WGSL validation tests
```

Keys: Tab settings, Space underpainting/strokes, V view, C coarse/fine,
M pigment motion, F finishing, [ ] resolution, G quality, O timing overlay,
N next viewpoint, R reset, P pause, L frame cap, Q/E turn, Shift run.

## Android

`.github/workflows/android-living-painting.yml` builds an arm64-v8a debug APK
(`the-unwritten-path-living-painting.apk`) and publishes it as a prerelease.
It installs as a separate app (`com.unwrittenpath.livingpainting`).
