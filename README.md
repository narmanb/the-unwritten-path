# The Unwritten Path

A first-person medieval fantasy exploration prototype, a sister project to The Unseen Hand. Play as a mortal; no god powers in the current scope.

## First milestone
Original procedural artwork in Godot 4.3, with an explorable forest valley, river, lake and castle courtyard. No imported/generated image assets. The Compatibility renderer, low-resolution nearest-neighbor viewport, instanced vegetation and simple water are deliberately selected for mobile GPUs. RP5 performance is a target, not a measurement.

## Controls
WASD / left stick: move. Mouse / right stick: look. Shift / gamepad south button: sprint. Touch: drag left side to move, right side to look. Quality button changes internal resolution. Desktop F11 toggles fullscreen. Android immersive landscape by default.

## Build
Open project.godot in Godot 4.3 stable. Android export uses ARM64 and a debug signature. Actions builds an APK and publishes a direct APK prerelease when permissions allow. CI caches a development signing key; reinstall if the cache is lost and signature changes. No release signing credentials in the repository.

## Limitations
This is a rendering and walking prototype, not a full RPG. No combat, quests, interiors beyond the courtyard, swimming, or religion mechanics. Water is shallow traversal, not a swimming system. Visual quality and device FPS require real device feedback.

## v0.2 – Painted woodland
- Original HTML-style palette and wrapped, layered 64px brush textures with mipmaps.
- Spherical baked cloud panorama, irregular tree boughs and actual blade clusters.
- Castle paving directly on terrain, eliminating overlapping floor geometry.
- 144/180/240/270/360/480/540/720/900/1080p, aspect-preserving internal resolution and inset touch targets.
- Original synthesized medieval woodland music. Run `python3 tools/compose.py` before opening Godot when building locally (CI generates it automatically).

## v0.3 – Two art styles
- Default Classic uses the original HTML's 13 palette tiles, seed/LCG, noise and brush/brick/roof/water algorithms; nearest atlas sampling without mipmaps, hand-assigned face shading, and its distance/height fog. The current valley geography, terrain collision and stable v0.2 panoramic sky are retained.
- Classic uses ported cone/bough/crown, grass and rock geometry, plus distant angular mountains and castle roofs. Shared instanced batches switch mesh/material; no duplicate forests or extra collision objects.
- Modern switches back to v0.2 materials and geometry without moving the player. Style button, controller X or F3. Quality and music controls remain independent.
- Visual parity and mobile performance require on-device testing.

## v0.4 – Painted vistas
Based on the supplied Hollowmere recording: preserve near-field brush artwork and create long-distance composition through real geometry. The shared castle sits on a wooded hill with a gently rising road and a higher keep; the road-to-castle view corridor is opened. Classic adds continuous textured mountain ridges, distant evergreen clusters, and progressive blue-gray aerial perspective. Modern shares the new playable terrain, not the Classic-only backdrop. No screen filter, new imported images, dynamic shadows or extra scenic physics. Visual parity and FPS remain unverified until Android testing.

## v0.5 – Full-scene painted mode
Default Painted mode replaces the world materials with a 13-tile, coherent six-color brush atlas, discrete hand-authored surface lighting, warm/cool pigment ramps, painted water, sky, irregular opaque foliage lobes, baked canopy shadows and castle detail. All marks are attached to world surfaces rather than screen pixels. The v0.4 terrain and collisions are unchanged. Style button / X / F3 cycles Painted, Classic, Modern for direct A/B comparison. Quality controls and soundtrack retained. Distant meshes remain low-poly; the richer nearby foliage and extra texture samples may cost some FPS. No device benchmark or visual parity claim until tested.

Painted foliage uses higher-detail meshes only in nearby batches; distance-based mesh switching uses hysteresis (62/76m) and keeps the same painterly materials.

## v0.6 – Artistic reconstruction
A separately selectable full-screen effect inside the 3D viewport. Default Soft Painted, stronger Dreamy, and Off (original image) are independent of the existing Painted/Classic/Modern world styles and 144–1080p quality. Touch Art button, controller LB/L1, or desktop F4. Uses a single pass, 9 color and 9 depth samples per pixel, four overlapping variance-weighted paint regions, depth/color edge rejection, reference-resolution brush footprints and gentle luminance grouping. The foreground receives larger brush footprints. The effect is reduced at very low internal resolutions and the UI is not filtered. Off hides the quad completely. This is experimental: visual quality and GPU cost are not yet verified on Android. The effect uses Godot 4.3 reverse-Z OpenGL depth conventions and does not require the unavailable Compatibility normal-roughness buffer.

## v0.7 – Foreground Brushwork
The Art button now includes Brushwork, the new default. The existing Off, Soft Painted and Dreamy modes retain their earlier reconstruction settings. Brushwork increases the near-field sampling radius to 6.4 reference pixels (versus Dreamy's 4.32), blends stronger coherent paint regions, allows moderately more color/depth variation within nearby surfaces, uses softly anchored brush grouping, and preserves chroma during luminance quantization. Distant brush radius stays at 2.65 reference pixels. Painted terrain, vegetation, architecture and water now use a darker, less dense aerial haze, reducing the distant veil while preserving depth separation. This haze correction applies to all Art settings in Painted world style. Brushwork adds two texture taps to the previous reconstruction pass. Off still bypasses it. Android visual quality and GPU performance require device testing.

## v0.8 – Depth-adaptive foreground
Two new Art modes: Near 72p (default) and Near Paint. Both preserve the v0.7 Brushwork calculation beyond 30m of camera-space depth, with unchanged fog and base resolution. Near geometry is reconstructed from fixed virtual 72, 96 and 120-line grids, four depth-gated color samples per grid, blended at 3–10m and 10–19m, then faded to the original effect at 19–30m. This is a localized image reconstruction, not a separate low-resolution geometry render or a performance optimization. Near Paint also adds finer world-anchored pigment texture to nearby solid Painted-style surfaces, faded out by 26m of radial distance. All older modes remain selectable. The added sampling may affect performance, particularly at high base resolutions. Device visuals, motion stability and performance require testing.

## v0.9 – Close Grain and Calm Distance
Near Paint remains the default at 180p. All previous styles and Art settings remain available. Close Grain adds finer painted marks using a blend of fixed world-space frequencies selected by projected texture footprint; fades out by 28m. Calm Distance adds optional mipmapped distant pigment filtering beyond 26m to reduce texture shimmer, without changing fog, colors, or geometry. FX Check deliberately shows a magenta-to-cyan depth tint and a checker strip if the fullscreen shader works. It is diagnostic, not an art style. Headless startup cannot establish whether the screen/depth pass works on Android. Visual quality, motion stability, and GPU cost remain unverified on device.

## v0.10 – FX routing and seamless grain
Replaces the non-visible spatial post-process with an explicit ViewportTexture canvas filter in a separate 2D SubViewport matching the selected internal resolution. Soft Painted, Dreamy, Brushwork and Near 72p now use the common color-based pass in every style. Near 72p estimates ground distance from the viewing ray and camera height; it is not genuine per-object depth reconstruction. FX Check shows solid magenta/cyan halves and a black-and-white checker strip, independent of depth. Near Paint, Close Grain and Calm Distance now use style-specific solid-surface pigment processing for Painted, Classic and Modern. Near Paint retains the previous Painted material look; Close Grain matches local average pigment luminance and fades over 9–58m instead of 12–28m. Fog and landscape unchanged. The material presets bypass the new 2D pass to preserve their look and avoid extra rendering cost. Near Paint / Painted / 180p remains the default. Actual Android shader output, seam visibility and performance require device verification.

## v0.11 – Seamless Grain
New experimental default: Painted / Seamless Grain / 180p. All previous Art presets, including Close Grain and Near Paint, are retained unchanged. Seamless Grain blends all four fixed world-space frequencies using overlapping normalized log-frequency weights instead of selecting adjacent pairs. Each detail layer has its local average removed before mixing, retaining the underlying palette with contrast compensation to avoid smooth bands between grain scales. Terrain footprint uses world-space geometry derivatives, and the effect fades continuously over 7–62m; the separate Near Paint distance fade is disabled for this preset. No changes to fog, geometry, soundtrack, or the canvas FX pass. All three world styles support the new material mode on solid surfaces. The new preset adds texture samples near the camera and bypasses the 2D filter; actual seam removal, visual quality and device FPS remain to be tested.

## v0.12 – Terrain sampling investigation
User video shows uneven moving detail even with Art Off, so this is independent of Seamless Grain. Ground button / controller RB / F5 cycles Original (old texture sampling), Near (partial footprint-aware filtering within 48m, exact original sampling beyond), Stable (stronger terrain minification filtering throughout the world), and Flat test (solid-color terrain to isolate texture artifacts). Uses explicit continuous mip interpolation and two offset samples along the major pixel footprint, not a change to the viewport resolution or a fullscreen blur. Painted, Classic and Modern supported; only terrain material affected, not trees, architecture, sky or water. Default Painted / Close Grain / 180p / Ground Near. Original retains the former appearance. Stable may reduce desirable distance shimmer. Diagnostic is best used with Art Off. Actual cause and visual improvement remain unverified on device; extra texture taps may affect FPS. No global mipmap setting or fog changes.

## v0.13 – Fixed Grain and scene diagnostic
Default returns to Painted / Close Grain / 180p / Ground Original, after the Near and Stable filtering experiments reduced desirable texture detail. New Art: Fixed Grain applies two constant, world/material-anchored pigment scales (5.7x and 13.3x, rotated relative to each other) at fixed weights. It does not select texture detail based on distance, derivatives, or camera motion. Painted, Classic and Modern solid materials are supported; water and sky are unchanged in normal play. Because the extra detail is applied at all distances, it may change distant shimmer as well. Existing Art and Ground presets are retained. Ground: Scene flat temporarily overrides all geometry materials with distinct solid unlit colors, replaces the panoramic sky with a plain color, disables fog and bypasses canvas Art effects. Existing geometry, collision, and camera behavior are retained, including vegetation mesh LOD. Selecting any other Ground setting restores the materials and Art selection. This diagnostic is intended to distinguish texture aliasing from geometry/render/display artifacts. Visual correctness, band removal and Android GPU cost remain unverified.
