//! wgpu renderer: facts pass (what each cell sees) -> character pass (cells,
//! grass, trees) -> print the character grid -> UI.

use crate::ui::{self, UiVertex};
use crate::world::{World, MAX_BLOBS, MAX_PROPS, MAX_TREES, TreeKind, HM_RES};
use crate::worldmap::{self, MAX_LAKES, SLOPE_RES, WM_RES};
use bytemuck::{Pod, Zeroable};
use glam::{Mat4, Vec2, Vec3, Vec4};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

/// character columns across the screen, and what the setting calls them
pub const COLS: [u32; 5] = [100, 130, 170, 220, 300];
pub const COLS_NAMES: [&str; 5] = ["huge", "big", "medium", "small", "tiny"];
pub const QUALITY_NAMES: [&str; 3] = ["Low", "Medium", "High"];

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum View {
    World,
    Material,
}

impl View {
    pub const ALL: [View; 2] = [View::World, View::Material];
    pub fn name(self) -> &'static str {
        match self {
            View::World => "ASCII world",
            View::Material => "Material codes",
        }
    }
}

#[derive(Clone, Debug)]
pub struct Settings {
    /// index into COLS
    pub char_size: usize,
    pub quality: usize,
    pub view: View,
    pub motion: bool,
    pub overlay: bool,
    /// a small frames-per-second counter in the corner
    pub show_fps: bool,
    /// animation strength indices into ANIM_LEVELS: wind, sky, float, water, clouds
    pub anim: [usize; 5],
    /// characters on black, nothing painted behind them (off: tinted cells)
    pub black: bool,
    /// planted grass tufts and flowers
    pub grass: bool,
    /// 0 none, 1 few, 2 some, 3 lots
    pub cloud_cover: usize,
    /// the on-screen buttons stay hidden until the top-right corner is tapped
    pub hide_hud: bool,
}

pub const CLOUD_NAMES: [&str; 4] = ["none", "few", "some", "lots"];

pub const ANIM_LEVELS: [f32; 6] = [0.0, 0.5, 1.0, 2.0, 3.0, 4.0];
pub const ANIM_NAMES: [&str; 5] = ["Wind", "Sky", "Float", "Water", "Clouds"];

impl Default for Settings {
    fn default() -> Self {
        Self { char_size: 2, quality: 1, view: View::World, motion: true, overlay: false, show_fps: false, anim: [2, 2, 2, 2, 2], black: true, grass: true, cloud_cover: 2, hide_hud: false }
    }
}

/// planting grid: 64 x 64 spots at each of 5 ranks (see vs_grass)
const GRASS_INSTANCES: u32 = 64 * 64 * 5;
/// how far trees are drawn as objects (m)
const FLORA_FAR: f32 = 900.0;
/// the plant list is kept while the camera moves less than this (m) and
/// turns less than this (radians); culling has a margin to cover it
const FLORA_REGATHER_MOVE: f32 = 1.5;
const FLORA_REGATHER_TURN: f32 = 0.05;

const FLORA_FRAILEJON_R: f32 = 260.0;
const FLORA_MAX: usize = 30_000;

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct FloraInst {
    a: [f32; 4],
    b: [f32; 4],
}

pub struct QualityParams {
    pub steps: f32,
    pub max_dist: f32,
    pub reflections: bool,
}

pub fn quality_params(q: usize) -> QualityParams {
    match q {
        0 => QualityParams { steps: 100.0, max_dist: 3000.0, reflections: false },
        1 => QualityParams { steps: 150.0, max_dist: 4500.0, reflections: true },
        _ => QualityParams { steps: 220.0, max_dist: 6000.0, reflections: true },
    }
}

#[derive(Clone, Copy)]
pub struct Camera {
    pub pos: Vec3,
    pub yaw: f32,
    pub pitch: f32,
    pub fov_y: f32,
}

impl Camera {
    pub fn basis(&self) -> (Vec3, Vec3, Vec3) {
        let fwd = Vec3::new(self.yaw.sin() * self.pitch.cos(), self.pitch.sin(), -self.yaw.cos() * self.pitch.cos());
        let right = fwd.cross(Vec3::Y).normalize();
        let up = right.cross(fwd);
        (fwd, right, up)
    }
}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct Globals {
    view_proj: [[f32; 4]; 4],
    cam_pos: [f32; 4],
    cam_fwd: [f32; 4],
    cam_right: [f32; 4],
    cam_up: [f32; 4],
    res: [f32; 4],
    sun: [f32; 4],
    q: [f32; 4],
    s: [f32; 4],
    arch_c: [f32; 4],
    mono_c: [f32; 4],
    castle_c: [f32; 4],
    island: [f32; 4],
    anim: [f32; 4],
    clouds: [f32; 4],
    trail: [[f32; 4]; 4],
    ring: [f32; 4],
}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct TreeData {
    a: [f32; 4],
    b: [f32; 4],
    c: [f32; 4],
    d: [f32; 4],
}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct WorldData {
    trees: [TreeData; MAX_TREES],
    blobs: [[f32; 4]; MAX_BLOBS],
    /// w = number of props
    misc: [f32; 4],
    /// bushes then boulders: centre xyz, radius (negative = boulder)
    props: [[f32; 4]; MAX_PROPS],
    /// world lakes: centre xz, reach, level (count in misc.z)
    lakes: [[f32; 4]; MAX_LAKES],
}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct PresentU {
    screen: [f32; 4],
    cell: [f32; 4],
}

#[derive(Default, Clone, Copy, Debug)]
pub struct FrameStats {
    pub objects: u32,
    pub draw_calls: u32,
    /// character columns, rows
    pub cells: (u32, u32),
}

/// Non-blocking GPU timestamp reader (ring of readback buffers).
struct GpuTimer {
    set: wgpu::QuerySet,
    resolve: wgpu::Buffer,
    readback: Vec<(wgpu::Buffer, Arc<AtomicBool>, bool)>,
    next: usize,
    period_ns: f32,
    /// facts, characters, print+ui in milliseconds
    pub last: Option<[f32; 3]>,
}

const N_TS: u32 = 6;

impl GpuTimer {
    fn new(device: &wgpu::Device, queue: &wgpu::Queue) -> Self {
        let set = device.create_query_set(&wgpu::QuerySetDescriptor { label: Some("timestamps"), ty: wgpu::QueryType::Timestamp, count: N_TS });
        let size = (N_TS * 8) as u64;
        let resolve = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("ts resolve"),
            size,
            usage: wgpu::BufferUsages::QUERY_RESOLVE | wgpu::BufferUsages::COPY_SRC,
            mapped_at_creation: false,
        });
        let readback = (0..3)
            .map(|_| {
                (
                    device.create_buffer(&wgpu::BufferDescriptor {
                        label: Some("ts readback"),
                        size,
                        usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST,
                        mapped_at_creation: false,
                    }),
                    Arc::new(AtomicBool::new(false)),
                    false,
                )
            })
            .collect();
        Self { set, resolve, readback, next: 0, period_ns: queue.get_timestamp_period(), last: None }
    }

    fn writes(&self, begin: u32) -> wgpu::RenderPassTimestampWrites<'_> {
        wgpu::RenderPassTimestampWrites { query_set: &self.set, beginning_of_pass_write_index: Some(begin), end_of_pass_write_index: Some(begin + 1) }
    }

    /// Returns the slot to copy into this frame, if one is free.
    fn encode_resolve(&mut self, enc: &mut wgpu::CommandEncoder) -> Option<usize> {
        let slot = self.next;
        if self.readback[slot].2 {
            return None; // still in flight
        }
        enc.resolve_query_set(&self.set, 0..N_TS, &self.resolve, 0);
        enc.copy_buffer_to_buffer(&self.resolve, 0, &self.readback[slot].0, 0, (N_TS * 8) as u64);
        Some(slot)
    }

    fn after_submit(&mut self, slot: Option<usize>) {
        if let Some(slot) = slot {
            let flag = self.readback[slot].1.clone();
            self.readback[slot].2 = true;
            self.readback[slot].0.slice(..).map_async(wgpu::MapMode::Read, move |r| {
                if r.is_ok() {
                    flag.store(true, Ordering::Release);
                }
            });
            self.next = (self.next + 1) % self.readback.len();
        }
        for (buf, flag, in_flight) in self.readback.iter_mut() {
            if *in_flight && flag.load(Ordering::Acquire) {
                {
                    let Ok(data) = buf.slice(..).get_mapped_range() else { continue };
                    let ts: &[u64] = bytemuck::cast_slice(&data);
                    let ms = |a: usize| ts[a + 1].wrapping_sub(ts[a]) as f64 * self.period_ns as f64 / 1.0e6;
                    if ts[1] > ts[0] {
                        self.last = Some([ms(0) as f32, ms(2) as f32, ms(4) as f32]);
                    }
                }
                buf.unmap();
                flag.store(false, Ordering::Release);
                *in_flight = false;
            }
        }
    }
}

struct Targets {
    cols: u32,
    rows: u32,
    facts_view: wgpu::TextureView,
    ink_view: wgpu::TextureView,
    paper_view: wgpu::TextureView,
    depth_view: wgpu::TextureView,
    facts_bg: wgpu::BindGroup,
    present_bg: wgpu::BindGroup,
}

pub struct Renderer {
    pub backend: String,
    pub adapter_name: String,
    linear_out: bool,
    globals_buf: wgpu::Buffer,
    present_buf: wgpu::Buffer,
    ui_buf_u: wgpu::Buffer,
    scene_bg: wgpu::BindGroup,
    facts_pipe: wgpu::RenderPipeline,
    cells_pipe: wgpu::RenderPipeline,
    grass_pipe: wgpu::RenderPipeline,
    flora_pipe: wgpu::RenderPipeline,
    shade_pipe: wgpu::RenderPipeline,
    present_pipe: wgpu::RenderPipeline,
    ui_pipe: wgpu::RenderPipeline,
    flora_buf: wgpu::Buffer,
    /// plants per 64 m bucket (copied from the world map)
    flora: Vec<Vec<FloraInst>>,
    flora_scratch: Vec<(f32, FloraInst)>,
    /// (camera position, forward) of the cached plant list
    flora_key: Option<(Vec3, Vec3)>,
    flora_count: u32,
    anim_clock: [f32; 4],
    last_time: Option<f32>,
    /// recent walker positions (time, x, z), for flowers parting around you
    trail: Vec<(f32, Vec2)>,
    facts_bgl: wgpu::BindGroupLayout,
    present_bgl: wgpu::BindGroupLayout,
    ui_bg: wgpu::BindGroup,
    glyph_view: wgpu::TextureView,
    ui_vbuf: wgpu::Buffer,
    ui_vcap: u64,
    targets: Option<Targets>,
    timer: Option<GpuTimer>,
    world_consts: [[f32; 4]; 5],
}

const CELL_FMT: wgpu::TextureFormat = wgpu::TextureFormat::Rgba8Unorm;
/// full precision: characters are tied to world positions computed from it
const FACTS_FMT: wgpu::TextureFormat = wgpu::TextureFormat::Rgba32Float;
const DEPTH_FMT: wgpu::TextureFormat = wgpu::TextureFormat::Depth24PlusStencil8;

fn shader(device: &wgpu::Device, label: &str, parts: &[&str]) -> wgpu::ShaderModule {
    let src: String = parts.concat();
    device.create_shader_module(wgpu::ShaderModuleDescriptor { label: Some(label), source: wgpu::ShaderSource::Wgsl(src.into()) })
}

fn bgl_entry(binding: u32, vis: wgpu::ShaderStages, ty: wgpu::BindingType) -> wgpu::BindGroupLayoutEntry {
    wgpu::BindGroupLayoutEntry { binding, visibility: vis, ty, count: None }
}

fn uniform_ty() -> wgpu::BindingType {
    wgpu::BindingType::Buffer { ty: wgpu::BufferBindingType::Uniform, has_dynamic_offset: false, min_binding_size: None }
}

fn tex_ty(filterable: bool, dim: wgpu::TextureViewDimension) -> wgpu::BindingType {
    wgpu::BindingType::Texture { sample_type: wgpu::TextureSampleType::Float { filterable }, view_dimension: dim, multisampled: false }
}

impl Renderer {
    pub fn required_features(adapter: &wgpu::Adapter) -> wgpu::Features {
        adapter.features() & wgpu::Features::TIMESTAMP_QUERY
    }

    pub fn new(device: &wgpu::Device, queue: &wgpu::Queue, info: &wgpu::AdapterInfo, out_format: wgpu::TextureFormat, world: &World) -> Self {
        let linear_out = out_format.remove_srgb_suffix() != out_format;
        let vf = wgpu::ShaderStages::VERTEX | wgpu::ShaderStages::FRAGMENT;

        // ---- world data
        let mut wd = WorldData::zeroed();
        let mut blob_i = 0usize;
        for (i, t) in world.trees.iter().enumerate().take(MAX_TREES) {
            let first = blob_i;
            for (c, r) in &t.blobs {
                if blob_i < MAX_BLOBS {
                    wd.blobs[blob_i] = [c.x, c.y, c.z, *r];
                    blob_i += 1;
                }
            }
            let kind = match t.kind {
                TreeKind::Round => 0.0,
                TreeKind::Cypress => 1.0,
                TreeKind::Spiral => 2.0,
            };
            wd.trees[i] = TreeData {
                a: [t.base.x, t.base.y, t.base.z, t.trunk_r],
                b: [t.top.x, t.top.y, t.top.z, kind],
                c: [t.bound_c.x, t.bound_c.y, t.bound_c.z, t.bound_r],
                d: [first as f32, (blob_i - first) as f32, t.height(), 0.0],
            };
        }
        let props: Vec<[f32; 4]> = world
            .bushes
            .iter()
            .map(|b| [b.c.x, b.c.y, b.c.z, b.r])
            .chain(world.boulders.iter().map(|b| [b.c.x, b.c.y, b.c.z, -b.r]))
            .take(MAX_PROPS)
            .collect();
        let lakes = worldmap::lakes();
        for (i, l) in lakes.iter().take(MAX_LAKES).enumerate() {
            wd.lakes[i] = [l.c.x, l.c.y, l.reach(), l.level];
        }
        wd.misc = [0.0, 0.0, lakes.len().min(MAX_LAKES) as f32, props.len() as f32];
        wd.props[..props.len()].copy_from_slice(&props);
        let world_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("world"),
            size: std::mem::size_of::<WorldData>() as u64,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        queue.write_buffer(&world_buf, 0, bytemuck::bytes_of(&wd));
        let m = &world.marks;
        let world_consts = [
            [m.arch_c.x, m.arch_c.y, m.arch_c.z, 0.0],
            [m.mono_c.x, m.mono_c.y, m.mono_c.z, 0.0],
            [m.castle_c.x, m.castle_c.y, m.castle_c.z, 0.0],
            [crate::world::ISLAND.x, crate::world::ISLAND.y, crate::world::ISLAND.z, world.trees.len().min(MAX_TREES) as f32],
            [0.0; 4],
        ];

        // ---- heightmap texture (rgba16f: height, path weight, meadow, path angle)
        let hm = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("terrain"),
            size: wgpu::Extent3d { width: HM_RES as u32, height: HM_RES as u32, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba16Float,
            usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
            view_formats: &[],
            texture_binding_view_dimension: None,
        });
        let hdata: Vec<u16> = world.terrain.texels.iter().flat_map(|t| t.iter().map(|v| f32_to_f16(*v))).collect();
        queue.write_texture(
            wgpu::TexelCopyTextureInfo { texture: &hm, mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
            bytemuck::cast_slice(&hdata),
            wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(HM_RES as u32 * 8), rows_per_image: None },
            wgpu::Extent3d { width: HM_RES as u32, height: HM_RES as u32, depth_or_array_layers: 1 },
        );
        let hm_view = hm.create_view(&Default::default());
        // steepest slope nearby, for safe terrain march steps (r16f)
        let slope_tex = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("terrain slope bound"),
            size: wgpu::Extent3d { width: HM_RES as u32, height: HM_RES as u32, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba16Float,
            usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
            view_formats: &[],
            texture_binding_view_dimension: None,
        });
        // steepest slope within 12 m (r), 3 m (g) and 48 m (b)
        let b12 = world.terrain.slope_bound(12.0);
        let b3 = world.terrain.slope_bound(3.0);
        let b48 = world.terrain.slope_bound(48.0);
        let sdata: Vec<u16> = (0..b12.len()).flat_map(|i| [f32_to_f16(b12[i]), f32_to_f16(b3[i]), f32_to_f16(b48[i]), 0]).collect();
        queue.write_texture(
            wgpu::TexelCopyTextureInfo { texture: &slope_tex, mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
            bytemuck::cast_slice(&sdata),
            wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(HM_RES as u32 * 8), rows_per_image: None },
            wgpu::Extent3d { width: HM_RES as u32, height: HM_RES as u32, depth_or_array_layers: 1 },
        );
        let slope_view = slope_tex.create_view(&Default::default());

        // ---- the wider world: height (f16 hi + lo, so 1 km of relief keeps
        // centimetre precision), normal x/z; biome weights; slope bounds
        let map = &world.map;
        let mk_tex = |label: &str, n: usize, format: wgpu::TextureFormat, bpp: u32, data: &[u8]| {
            let t = device.create_texture(&wgpu::TextureDescriptor {
                label: Some(label),
                size: wgpu::Extent3d { width: n as u32, height: n as u32, depth_or_array_layers: 1 },
                mip_level_count: 1,
                sample_count: 1,
                dimension: wgpu::TextureDimension::D2,
                format,
                usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
                view_formats: &[],
                texture_binding_view_dimension: None,
            });
            queue.write_texture(
                wgpu::TexelCopyTextureInfo { texture: &t, mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
                data,
                wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(n as u32 * bpp), rows_per_image: None },
                wgpu::Extent3d { width: n as u32, height: n as u32, depth_or_array_layers: 1 },
            );
            t.create_view(&Default::default())
        };
        let adata: Vec<u16> = (0..WM_RES * WM_RES)
            .flat_map(|k| {
                let h = map.heights[k];
                let hi = f32_to_f16(h);
                let lo = f32_to_f16(h - f16_to_f32(hi));
                let nn = map.normals[k];
                [hi, lo, f32_to_f16(nn[0]), f32_to_f16(nn[1])]
            })
            .collect();
        let world_a_view = mk_tex("world a", WM_RES, wgpu::TextureFormat::Rgba16Float, 8, bytemuck::cast_slice(&adata));
        drop(adata);
        let world_b_view = mk_tex("world b", WM_RES, wgpu::TextureFormat::Rgba8Unorm, 4, bytemuck::cast_slice(&map.aux));
        let wsdata: Vec<u16> = map
            .slopes
            .iter()
            // max height rounded up to the next f16 step, so it stays a bound
            .flat_map(|v| {
                let mut mh = f32_to_f16(v[3]);
                if f16_to_f32(mh) < v[3] {
                    mh += 1;
                }
                [f32_to_f16(v[0]), f32_to_f16(v[1]), f32_to_f16(v[2]), mh]
            })
            .collect();
        let world_slope_view = mk_tex("world slope", SLOPE_RES, wgpu::TextureFormat::Rgba16Float, 8, bytemuck::cast_slice(&wsdata));
        drop(wsdata);
        let flora: Vec<Vec<FloraInst>> = map
            .flora
            .iter()
            .map(|b| b.iter().map(|f| FloraInst { a: [f.pos.x, f.pos.y, f.pos.z, f.height], b: [f.kind as f32, f.seed, 0.0, 0.0] }).collect())
            .collect();
        let flora_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("flora"),
            size: (FLORA_MAX * std::mem::size_of::<FloraInst>()) as u64,
            usage: wgpu::BufferUsages::VERTEX | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let lin_samp = device.create_sampler(&wgpu::SamplerDescriptor {
            label: Some("linear"),
            mag_filter: wgpu::FilterMode::Linear,
            min_filter: wgpu::FilterMode::Linear,
            address_mode_u: wgpu::AddressMode::ClampToEdge,
            address_mode_v: wgpu::AddressMode::ClampToEdge,
            ..Default::default()
        });

        // ---- the art font: one row of 6 x 8 dot characters
        let glyph_tex = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("glyphs"),
            size: wgpu::Extent3d { width: ui::FONT_W, height: ui::FONT_H, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba8Unorm,
            usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
            view_formats: &[],
            texture_binding_view_dimension: None,
        });
        queue.write_texture(
            wgpu::TexelCopyTextureInfo { texture: &glyph_tex, mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
            &crate::glyphs::pixels(),
            wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(ui::FONT_W * 4), rows_per_image: None },
            wgpu::Extent3d { width: ui::FONT_W, height: ui::FONT_H, depth_or_array_layers: 1 },
        );
        let glyph_view = glyph_tex.create_view(&Default::default());

        // ---- font
        let font_tex = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("font"),
            size: wgpu::Extent3d { width: ui::FONT_W, height: ui::FONT_H, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba8Unorm,
            usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
            view_formats: &[],
            texture_binding_view_dimension: None,
        });
        queue.write_texture(
            wgpu::TexelCopyTextureInfo { texture: &font_tex, mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
            &ui::font_pixels(),
            wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(ui::FONT_W * 4), rows_per_image: None },
            wgpu::Extent3d { width: ui::FONT_W, height: ui::FONT_H, depth_or_array_layers: 1 },
        );
        let font_view = font_tex.create_view(&Default::default());
        let near_samp = device.create_sampler(&wgpu::SamplerDescriptor { label: Some("nearest"), ..Default::default() });

        // ---- buffers
        let globals_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("globals"),
            size: std::mem::size_of::<Globals>() as u64,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let present_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("present"),
            size: std::mem::size_of::<PresentU>() as u64,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let ui_buf_u = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("ui uniform"),
            size: 16,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let ui_vcap = 64 * 1024;
        let ui_vbuf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("ui verts"),
            size: ui_vcap,
            usage: wgpu::BufferUsages::VERTEX | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });

        // ---- layouts
        let scene_bgl = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("scene bgl"),
            entries: &[
                bgl_entry(0, vf, uniform_ty()),
                bgl_entry(1, vf, uniform_ty()),
                bgl_entry(2, vf, tex_ty(true, wgpu::TextureViewDimension::D2)),
                bgl_entry(3, vf, wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering)),
                bgl_entry(4, vf, tex_ty(true, wgpu::TextureViewDimension::D2)),
                bgl_entry(5, vf, tex_ty(true, wgpu::TextureViewDimension::D2)),
                bgl_entry(6, vf, tex_ty(true, wgpu::TextureViewDimension::D2)),
                bgl_entry(7, vf, tex_ty(true, wgpu::TextureViewDimension::D2)),
            ],
        });
        let scene_bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("scene bg"),
            layout: &scene_bgl,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: globals_buf.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 1, resource: world_buf.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 2, resource: wgpu::BindingResource::TextureView(&hm_view) },
                wgpu::BindGroupEntry { binding: 3, resource: wgpu::BindingResource::Sampler(&lin_samp) },
                wgpu::BindGroupEntry { binding: 4, resource: wgpu::BindingResource::TextureView(&slope_view) },
                wgpu::BindGroupEntry { binding: 5, resource: wgpu::BindingResource::TextureView(&world_a_view) },
                wgpu::BindGroupEntry { binding: 6, resource: wgpu::BindingResource::TextureView(&world_b_view) },
                wgpu::BindGroupEntry { binding: 7, resource: wgpu::BindingResource::TextureView(&world_slope_view) },
            ],
        });
        let facts_bgl = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("facts bgl"),
            entries: &[bgl_entry(0, wgpu::ShaderStages::FRAGMENT, tex_ty(false, wgpu::TextureViewDimension::D2))],
        });
        let present_bgl = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("present bgl"),
            entries: &[
                bgl_entry(0, wgpu::ShaderStages::FRAGMENT, tex_ty(false, wgpu::TextureViewDimension::D2)),
                bgl_entry(1, wgpu::ShaderStages::FRAGMENT, tex_ty(false, wgpu::TextureViewDimension::D2)),
                bgl_entry(2, wgpu::ShaderStages::FRAGMENT, tex_ty(false, wgpu::TextureViewDimension::D2)),
                bgl_entry(3, wgpu::ShaderStages::FRAGMENT, uniform_ty()),
            ],
        });
        let ui_bgl = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("ui bgl"),
            entries: &[
                bgl_entry(0, wgpu::ShaderStages::FRAGMENT, tex_ty(true, wgpu::TextureViewDimension::D2)),
                bgl_entry(1, wgpu::ShaderStages::FRAGMENT, wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering)),
                bgl_entry(2, vf, uniform_ty()),
            ],
        });
        let ui_bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("ui bg"),
            layout: &ui_bgl,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: wgpu::BindingResource::TextureView(&font_view) },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::Sampler(&near_samp) },
                wgpu::BindGroupEntry { binding: 2, resource: ui_buf_u.as_entire_binding() },
            ],
        });

        // ---- pipelines
        let common = include_str!("../shaders/common.wgsl");
        let scene = include_str!("../shaders/scene.wgsl");
        let facts_mod = shader(device, "facts", &[common, scene]);
        let ascii_mod = shader(device, "ascii", &[common, scene, include_str!("../shaders/ascii.wgsl")]);
        let present_mod = shader(device, "present", &[include_str!("../shaders/present.wgsl")]);
        let ui_mod = shader(device, "ui", &[include_str!("../shaders/ui.wgsl")]);

        let facts_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: None, bind_group_layouts: &[Some(&scene_bgl)], immediate_size: 0 });
        let facts_pipe = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("facts"),
            layout: Some(&facts_layout),
            vertex: wgpu::VertexState { module: &facts_mod, entry_point: Some("vs_full"), compilation_options: Default::default(), buffers: &[] },
            primitive: wgpu::PrimitiveState::default(),
            depth_stencil: None,
            multisample: Default::default(),
            fragment: Some(wgpu::FragmentState { module: &facts_mod, entry_point: Some("fs_facts"), compilation_options: Default::default(), targets: &[Some(FACTS_FMT.into())] }),
            multiview_mask: None,
            cache: None,
        });

        let ascii_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: None,
            bind_group_layouts: &[Some(&scene_bgl), Some(&facts_bgl)],
            immediate_size: 0,
        });
        let flora_attrs = wgpu::vertex_attr_array![0 => Float32x4, 1 => Float32x4];
        let flora_layout = [Some(wgpu::VertexBufferLayout { array_stride: std::mem::size_of::<FloraInst>() as u64, step_mode: wgpu::VertexStepMode::Instance, attributes: &flora_attrs })];
        // stencil: 1 = a plant's character, 2 = already in another's shadow
        let mk_cells = |vs: &str, fs: &str| {
            let full = vs == "vs_full";
            let shade = fs == "fs_flora_shade";
            let face = wgpu::StencilFaceState {
                compare: if shade { wgpu::CompareFunction::Equal } else { wgpu::CompareFunction::Always },
                pass_op: if shade {
                    wgpu::StencilOperation::IncrementClamp
                } else if vs == "vs_flora" {
                    wgpu::StencilOperation::Replace
                } else {
                    wgpu::StencilOperation::Keep
                },
                ..Default::default()
            };
            // the shadow multiplies the ink colour and keeps the character
            let dim = wgpu::BlendState {
                color: wgpu::BlendComponent { src_factor: wgpu::BlendFactor::Dst, dst_factor: wgpu::BlendFactor::Zero, operation: wgpu::BlendOperation::Add },
                alpha: wgpu::BlendComponent { src_factor: wgpu::BlendFactor::Zero, dst_factor: wgpu::BlendFactor::One, operation: wgpu::BlendOperation::Add },
            };
            // grass keeps the paper colour of the ground it grows on
            let paper_mask = if vs == "vs_grass" || shade { wgpu::ColorWrites::empty() } else { wgpu::ColorWrites::ALL };
            device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
                label: Some(fs),
                layout: Some(&ascii_layout),
                vertex: wgpu::VertexState { module: &ascii_mod, entry_point: Some(vs), compilation_options: Default::default(), buffers: if vs == "vs_flora" { &flora_layout } else { &[] } },
                primitive: wgpu::PrimitiveState { topology: if full { wgpu::PrimitiveTopology::TriangleList } else { wgpu::PrimitiveTopology::TriangleStrip }, ..Default::default() },
                depth_stencil: Some(wgpu::DepthStencilState {
                    format: DEPTH_FMT,
                    depth_write_enabled: Some(!shade),
                    depth_compare: Some(if full { wgpu::CompareFunction::Always } else { wgpu::CompareFunction::Less }),
                    stencil: wgpu::StencilState { front: face, back: face, read_mask: 0xff, write_mask: 0xff },
                    bias: Default::default(),
                }),
                multisample: Default::default(),
                fragment: Some(wgpu::FragmentState {
                    module: &ascii_mod,
                    entry_point: Some(fs),
                    compilation_options: Default::default(),
                    targets: &[Some(wgpu::ColorTargetState { format: CELL_FMT, blend: shade.then_some(dim), write_mask: wgpu::ColorWrites::ALL }), Some(wgpu::ColorTargetState { format: CELL_FMT, blend: None, write_mask: paper_mask })],
                }),
                multiview_mask: None,
                cache: None,
            })
        };
        let cells_pipe = mk_cells("vs_full", "fs_cells");
        let grass_pipe = mk_cells("vs_grass", "fs_grass");
        let flora_pipe = mk_cells("vs_flora", "fs_flora");
        let shade_pipe = mk_cells("vs_flora", "fs_flora_shade");

        let present_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: None, bind_group_layouts: &[Some(&present_bgl)], immediate_size: 0 });
        let present_pipe = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("present"),
            layout: Some(&present_layout),
            vertex: wgpu::VertexState { module: &present_mod, entry_point: Some("vs_present"), compilation_options: Default::default(), buffers: &[] },
            primitive: wgpu::PrimitiveState::default(),
            depth_stencil: None,
            multisample: Default::default(),
            fragment: Some(wgpu::FragmentState { module: &present_mod, entry_point: Some("fs_present"), compilation_options: Default::default(), targets: &[Some(out_format.into())] }),
            multiview_mask: None,
            cache: None,
        });
        let ui_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: None, bind_group_layouts: &[Some(&ui_bgl)], immediate_size: 0 });
        let ui_attrs = wgpu::vertex_attr_array![0 => Float32x2, 1 => Float32x2, 2 => Float32x4];
        let ui_pipe = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("ui"),
            layout: Some(&ui_layout),
            vertex: wgpu::VertexState {
                module: &ui_mod,
                entry_point: Some("vs_ui"),
                compilation_options: Default::default(),
                buffers: &[Some(wgpu::VertexBufferLayout { array_stride: std::mem::size_of::<UiVertex>() as u64, step_mode: wgpu::VertexStepMode::Vertex, attributes: &ui_attrs })],
            },
            primitive: wgpu::PrimitiveState::default(),
            depth_stencil: None,
            multisample: Default::default(),
            fragment: Some(wgpu::FragmentState {
                module: &ui_mod,
                entry_point: Some("fs_ui"),
                compilation_options: Default::default(),
                targets: &[Some(wgpu::ColorTargetState { format: out_format, blend: Some(wgpu::BlendState::ALPHA_BLENDING), write_mask: wgpu::ColorWrites::ALL })],
            }),
            multiview_mask: None,
            cache: None,
        });

        let timer = if device.features().contains(wgpu::Features::TIMESTAMP_QUERY) { Some(GpuTimer::new(device, queue)) } else { None };
        Self {
            backend: format!("{:?}", info.backend),
            adapter_name: info.name.clone(),
            linear_out,
            globals_buf,
            present_buf,
            ui_buf_u,
            scene_bg,
            facts_pipe,
            cells_pipe,
            grass_pipe,
            flora_pipe,
            shade_pipe,
            present_pipe,
            ui_pipe,
            flora_buf,
            flora,
            flora_scratch: Vec::new(),
            flora_key: None,
            flora_count: 0,
            anim_clock: [0.0; 4],
            last_time: None,
            trail: Vec::new(),
            facts_bgl,
            present_bgl,
            ui_bg,
            glyph_view,
            ui_vbuf,
            ui_vcap,
            targets: None,
            timer,
            world_consts,
        }
    }

    pub fn gpu_times(&self) -> Option<[f32; 3]> {
        self.timer.as_ref().and_then(|t| t.last)
    }

    pub fn has_gpu_timer(&self) -> bool {
        self.timer.is_some()
    }

    fn ensure_targets(&mut self, device: &wgpu::Device, cols: u32, rows: u32) {
        if self.targets.as_ref().is_some_and(|t| t.cols == cols && t.rows == rows) {
            return;
        }
        let mk = |label: &str, format: wgpu::TextureFormat, k: u32| {
            device
                .create_texture(&wgpu::TextureDescriptor {
                    label: Some(label),
                    size: wgpu::Extent3d { width: cols * k, height: rows * k, depth_or_array_layers: 1 },
                    mip_level_count: 1,
                    sample_count: 1,
                    dimension: wgpu::TextureDimension::D2,
                    format,
                    usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING,
                    view_formats: &[],
                    texture_binding_view_dimension: None,
                })
                .create_view(&Default::default())
        };
        let facts_view = mk("facts", FACTS_FMT, 2);
        let ink_view = mk("ink", CELL_FMT, 1);
        let paper_view = mk("paper", CELL_FMT, 1);
        let depth_view = mk("cell depth", DEPTH_FMT, 1);
        let facts_bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("facts bg"),
            layout: &self.facts_bgl,
            entries: &[wgpu::BindGroupEntry { binding: 0, resource: wgpu::BindingResource::TextureView(&facts_view) }],
        });
        let present_bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("present bg"),
            layout: &self.present_bgl,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: wgpu::BindingResource::TextureView(&ink_view) },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&paper_view) },
                wgpu::BindGroupEntry { binding: 2, resource: wgpu::BindingResource::TextureView(&self.glyph_view) },
                wgpu::BindGroupEntry { binding: 3, resource: self.present_buf.as_entire_binding() },
            ],
        });
        self.targets = Some(Targets { cols, rows, facts_view, ink_view, paper_view, depth_view, facts_bg, present_bg });
    }

    /// The character grid: columns, rows, and one cell's size in screen
    /// pixels (6 x 8 font dots). The last row may hang over the bottom edge.
    pub fn grid(settings: &Settings, out_w: u32, out_h: u32) -> (u32, u32, f32, f32) {
        // held upright, the same column count would make tiny characters
        let long = out_w.max(out_h).max(64) as f32;
        let cw = (long / COLS[settings.char_size.min(COLS.len() - 1)] as f32).max(3.0);
        let cols = (out_w as f32 / cw).round().max(8.0);
        let cw = out_w.max(1) as f32 / cols;
        let ch = cw * 8.0 / 6.0;
        (cols as u32, (out_h as f32 / ch).ceil().max(4.0) as u32, cw, ch)
    }

    /// Where the walker is, was, and is about to be: four points (x, z,
    /// strength) the flowers and upright grass bend away from. Older points
    /// lose strength over 2.5 s, so the meadow closes again behind you.
    fn update_trail(&mut self, time: f32, pos: Vec3) -> [[f32; 4]; 4] {
        let p = Vec2::new(pos.x, pos.z);
        self.trail.retain(|(t, _)| *t <= time && time - *t < 2.6);
        if self.trail.last().map_or(true, |(t, _)| time - *t >= 0.25) {
            self.trail.push((time, p));
        }
        let age_str = |age: f32| (1.0 - age / 2.5).clamp(0.0, 1.0);
        let pick = |want: f32| {
            self.trail
                .iter()
                .min_by(|a, b| ((time - a.0) - want).abs().total_cmp(&((time - b.0) - want).abs()))
                .map(|(t, q)| [q.x, q.y, age_str(time - t), 0.0])
                .unwrap_or([p.x, p.y, 0.0, 0.0])
        };
        // a lead point ahead of you while walking: the flowers in front part
        let back = pick(0.5);
        let dt = self.trail.iter().min_by(|a, b| ((time - a.0) - 0.5).abs().total_cmp(&((time - b.0) - 0.5).abs())).map_or(0.0, |(t, _)| time - t);
        let mv = p - Vec2::new(back[0], back[1]);
        let speed = if dt > 0.05 { mv.length() / dt } else { 0.0 };
        let lead = if speed > 0.2 { p + mv.normalize() * 0.9 } else { p };
        let lead_s = (speed / 1.2).clamp(0.0, 1.0);
        [[lead.x, lead.y, lead_s, 0.0], [p.x, p.y, 1.0, 0.0], pick(0.7), pick(1.4)]
    }

    pub fn render(
        &mut self,
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        target: &wgpu::TextureView,
        out_w: u32,
        out_h: u32,
        cam: &Camera,
        time: f32,
        tick: f32,
        settings: &Settings,
        ui_verts: &[UiVertex],
    ) -> FrameStats {
        let (cols, rows, cw, ch) = Self::grid(settings, out_w, out_h);
        self.ensure_targets(device, cols, rows);
        let qp = quality_params(settings.quality);
        // the grid is a little taller than the screen: widen the view to match
        let tan = (cam.fov_y * 0.5).tan() * rows as f32 * ch / out_h.max(1) as f32;
        let fov_y = 2.0 * tan.atan();
        let aspect = (cols as f32 * cw) / (rows as f32 * ch);
        let (fwd, right, up) = cam.basis();
        let view = look_to(cam.pos, fwd, right, up);
        let proj = perspective(fov_y, aspect, 0.05, 8000.0);
        let vp = proj * view;
        let sun = Vec3::new(0.62, 0.42, -0.58).normalize();
        let view_mode = if settings.view == View::Material { 2.0 } else { 0.0 };
        let m = if settings.motion { 1.0 } else { 0.0 };
        let lv = settings.anim.map(|i| ANIM_LEVELS[i.min(ANIM_LEVELS.len() - 1)]);
        // wind and sky run on their own clocks so changing their speed never jumps
        let dt = match self.last_time {
            Some(t0) if time >= t0 => (time - t0).min(0.25),
            _ => 0.0,
        };
        if self.last_time.is_none() {
            // start each clock where it would be had it always run at this speed
            self.anim_clock = [time * (0.4 + 0.6 * lv[0]) * m, time * lv[1] * m, time * lv[4] * m, time * lv[3] * m];
        }
        self.last_time = Some(time);
        self.anim_clock[0] += dt * (0.4 + 0.6 * lv[0]) * m;
        self.anim_clock[1] += dt * lv[1] * m;
        self.anim_clock[2] += dt * lv[4] * m;
        self.anim_clock[3] += dt * lv[3] * m;
        let cover = [-1.0, -0.02, 0.1, 0.22][settings.cloud_cover.min(3)];
        let fl = lv[2] * m;
        let island_bob = fl * (0.55 * (time * 0.33).sin() + 0.15 * (time * 0.81).sin());
        let arch_bob = fl * 0.35 * (time * 0.52 + 1.0).sin();
        let g = Globals {
            view_proj: vp.to_cols_array_2d(),
            cam_pos: [cam.pos.x, cam.pos.y, cam.pos.z, time],
            cam_fwd: [fwd.x, fwd.y, fwd.z, tick],
            cam_right: [right.x, right.y, right.z, tan],
            cam_up: [up.x, up.y, up.z, aspect],
            res: [cols as f32, rows as f32, 1.0 / cols as f32, 1.0 / rows as f32],
            sun: [sun.x, sun.y, sun.z, lv[0]],
            q: [qp.steps, qp.max_dist, if settings.motion { 1.0 } else { 0.0 }, view_mode],
            s: [if settings.black { 1.0 } else { 0.0 }, 0.0, 0.0, if qp.reflections { 1.0 } else { 0.0 }],
            // .w slots carry the slow surreal motions: island bob (castle_c.w),
            // floating arch piece bob (mono_c.w), index of the island tree (arch_c.w)
            arch_c: [self.world_consts[0][0], self.world_consts[0][1], self.world_consts[0][2], self.world_consts[3][3] - 1.0],
            mono_c: [self.world_consts[1][0], self.world_consts[1][1], self.world_consts[1][2], arch_bob],
            castle_c: [self.world_consts[2][0], self.world_consts[2][1], self.world_consts[2][2], island_bob],
            island: [self.world_consts[3][0], self.world_consts[3][1] + island_bob, self.world_consts[3][2], self.world_consts[3][3]],
            anim: [self.anim_clock[0], self.anim_clock[1], self.anim_clock[3], 0.0],
            clouds: [self.anim_clock[2], cover, 0.0, 0.0],
            trail: self.update_trail(time, cam.pos),
            ring: [0.0; 4],
        };
        queue.write_buffer(&self.globals_buf, 0, bytemuck::bytes_of(&g));
        let pu = PresentU { screen: [out_w as f32, out_h as f32, if self.linear_out { 1.0 } else { 0.0 }, 0.0], cell: [cw, ch, cols as f32, rows as f32] };
        queue.write_buffer(&self.present_buf, 0, bytemuck::bytes_of(&pu));
        queue.write_buffer(&self.ui_buf_u, 0, bytemuck::cast_slice(&[out_w as f32, out_h as f32, if self.linear_out { 1.0 } else { 0.0 }, 0.0]));
        let ui_bytes = (ui_verts.len() * std::mem::size_of::<UiVertex>()) as u64;
        if ui_bytes > self.ui_vcap {
            self.ui_vcap = ui_bytes.next_power_of_two();
            self.ui_vbuf = device.create_buffer(&wgpu::BufferDescriptor {
                label: Some("ui verts"),
                size: self.ui_vcap,
                usage: wgpu::BufferUsages::VERTEX | wgpu::BufferUsages::COPY_DST,
                mapped_at_creation: false,
            });
        }
        if ui_bytes > 0 {
            queue.write_buffer(&self.ui_vbuf, 0, bytemuck::cast_slice(ui_verts));
        }

        // ---- trees in range and in view (the list is reused while the camera
        // barely moves)
        let regather = match self.flora_key {
            Some((p, f)) => (p - cam.pos).length() > FLORA_REGATHER_MOVE || f.dot(fwd) < FLORA_REGATHER_TURN.cos(),
            None => true,
        };
        if regather {
            self.flora_key = Some((cam.pos, fwd));
            let planes = frustum_planes(&vp);
            let c = Vec2::new(cam.pos.x, cam.pos.z);
            let nb = worldmap::FLORA_BUCKETS as i32;
            let bs = worldmap::FLORA_BUCKET;
            let lo = ((c - Vec2::splat(FLORA_FAR) + worldmap::EXT_HALF) / bs).floor();
            let hi = ((c + Vec2::splat(FLORA_FAR) + worldmap::EXT_HALF) / bs).floor();
            let sc = &mut self.flora_scratch;
            sc.clear();
            for bj in (lo.y as i32).max(0)..=(hi.y as i32).min(nb - 1) {
                for bi in (lo.x as i32).max(0)..=(hi.x as i32).min(nb - 1) {
                    for f in &self.flora[(bj * nb + bi) as usize] {
                        let h = f.a[3];
                        let d = (Vec3::new(f.a[0], f.a[1], f.a[2]) - cam.pos).length();
                        // far off, a forest needs fewer trees to read as one;
                        // each tree has its own fixed distance to appear at
                        let own = 260.0 + (FLORA_FAR - 260.0) * f.b[1] * f.b[1];
                        let lim = if f.b[0] > 1.5 { FLORA_FRAILEJON_R } else { own };
                        if d > lim {
                            continue;
                        }
                        let mid = Vec4::new(f.a[0], f.a[1] + 0.5 * h, f.a[2], 1.0);
                        let margin = 0.6 * h + 1.0 + FLORA_REGATHER_MOVE + d * (FLORA_REGATHER_TURN * 1.3);
                        if !planes.iter().all(|pl| pl.dot(mid) > -margin) {
                            continue;
                        }
                        sc.push((d, *f));
                    }
                }
            }
            // near to far: hidden trees fail the depth test before shading
            sc.sort_unstable_by(|a, b| a.0.total_cmp(&b.0));
            sc.truncate(FLORA_MAX);
            let insts: Vec<FloraInst> = sc.iter().map(|x| x.1).collect();
            queue.write_buffer(&self.flora_buf, 0, bytemuck::cast_slice(&insts));
            self.flora_count = insts.len() as u32;
        }

        let mut stats = FrameStats { cells: (cols, rows), draw_calls: 4, objects: self.flora_count };
        let targets = self.targets.as_ref().unwrap();
        let mut enc = device.create_command_encoder(&wgpu::CommandEncoderDescriptor { label: Some("frame") });
        fn att(view: &wgpu::TextureView) -> Option<wgpu::RenderPassColorAttachment<'_>> {
            Some(wgpu::RenderPassColorAttachment {
                view,
                depth_slice: None,
                resolve_target: None,
                ops: wgpu::Operations { load: wgpu::LoadOp::Clear(wgpu::Color::BLACK), store: wgpu::StoreOp::Store },
            })
        }
        {
            let mut pass = enc.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("facts"),
                color_attachments: &[att(&targets.facts_view)],
                depth_stencil_attachment: None,
                timestamp_writes: self.timer.as_ref().map(|t| t.writes(0)),
                occlusion_query_set: None,
                multiview_mask: None,
            });
            pass.set_pipeline(&self.facts_pipe);
            pass.set_bind_group(0, &self.scene_bg, &[]);
            pass.draw(0..3, 0..1);
        }
        {
            let mut pass = enc.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("characters"),
                color_attachments: &[att(&targets.ink_view), att(&targets.paper_view)],
                depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment {
                    view: &targets.depth_view,
                    depth_ops: Some(wgpu::Operations { load: wgpu::LoadOp::Clear(1.0), store: wgpu::StoreOp::Discard }),
                    stencil_ops: Some(wgpu::Operations { load: wgpu::LoadOp::Clear(0), store: wgpu::StoreOp::Discard }),
                }),
                timestamp_writes: self.timer.as_ref().map(|t| t.writes(2)),
                occlusion_query_set: None,
                multiview_mask: None,
            });
            pass.set_bind_group(0, &self.scene_bg, &[]);
            pass.set_bind_group(1, &targets.facts_bg, &[]);
            pass.set_pipeline(&self.cells_pipe);
            pass.draw(0..3, 0..1);
            if settings.view == View::World {
                if self.flora_count > 0 {
                    pass.set_pipeline(&self.flora_pipe);
                    pass.set_vertex_buffer(0, self.flora_buf.slice(..));
                    pass.set_stencil_reference(1);
                    pass.draw(0..4, 0..self.flora_count);
                    if settings.black {
                        pass.set_pipeline(&self.shade_pipe);
                        pass.draw(0..4, 0..self.flora_count);
                    }
                }
                if settings.grass {
                    pass.set_pipeline(&self.grass_pipe);
                    pass.draw(0..4, 0..GRASS_INSTANCES);
                    stats.objects += GRASS_INSTANCES;
                }
            }
        }
        {
            let mut pass = enc.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("present"),
                color_attachments: &[att(target)],
                depth_stencil_attachment: None,
                timestamp_writes: self.timer.as_ref().map(|t| t.writes(4)),
                occlusion_query_set: None,
                multiview_mask: None,
            });
            pass.set_pipeline(&self.present_pipe);
            pass.set_bind_group(0, &targets.present_bg, &[]);
            pass.draw(0..3, 0..1);
            if !ui_verts.is_empty() {
                pass.set_pipeline(&self.ui_pipe);
                pass.set_bind_group(0, &self.ui_bg, &[]);
                pass.set_vertex_buffer(0, self.ui_vbuf.slice(0..ui_bytes));
                pass.draw(0..ui_verts.len() as u32, 0..1);
            }
        }
        let slot = self.timer.as_mut().and_then(|t| t.encode_resolve(&mut enc));
        queue.submit(Some(enc.finish()));
        if let Some(t) = self.timer.as_mut() {
            t.after_submit(slot);
        }
        stats
    }

    /// Call once per frame after submit so map callbacks can fire (non-blocking).
    pub fn poll(&mut self, device: &wgpu::Device) {
        let _ = device.poll(wgpu::PollType::Poll);
        if let Some(t) = self.timer.as_mut() {
            t.after_submit(None);
        }
    }
}

fn look_to(eye: Vec3, f: Vec3, r: Vec3, u: Vec3) -> Mat4 {
    Mat4::from_cols(
        Vec4::new(r.x, u.x, -f.x, 0.0),
        Vec4::new(r.y, u.y, -f.y, 0.0),
        Vec4::new(r.z, u.z, -f.z, 0.0),
        Vec4::new(-r.dot(eye), -u.dot(eye), f.dot(eye), 1.0),
    )
}

/// Right-handed perspective with depth in 0..1 (wgpu convention).
fn perspective(fov_y: f32, aspect: f32, near: f32, far: f32) -> Mat4 {
    let f = 1.0 / (fov_y * 0.5).tan();
    let r = far / (near - far);
    Mat4::from_cols(
        Vec4::new(f / aspect, 0.0, 0.0, 0.0),
        Vec4::new(0.0, f, 0.0, 0.0),
        Vec4::new(0.0, 0.0, r, -1.0),
        Vec4::new(0.0, 0.0, r * near, 0.0),
    )
}

fn frustum_planes(m: &Mat4) -> [Vec4; 5] {
    let r = |i: usize| m.row(i);
    let mut p = [r(3) + r(0), r(3) - r(0), r(3) + r(1), r(3) - r(1), r(3) - r(2)];
    for pl in p.iter_mut() {
        let n = Vec3::new(pl.x, pl.y, pl.z).length();
        *pl /= n;
    }
    p
}

fn f16_to_f32(h: u16) -> f32 {
    let sign = if h & 0x8000 != 0 { -1.0 } else { 1.0 };
    let exp = ((h >> 10) & 0x1f) as i32;
    let mant = (h & 0x3ff) as f32;
    if exp == 0 {
        return sign * mant * 2f32.powi(-24);
    }
    if exp == 31 {
        return sign * f32::INFINITY;
    }
    sign * (1.0 + mant / 1024.0) * 2f32.powi(exp - 15)
}

fn f32_to_f16(v: f32) -> u16 {
    let x = v.to_bits();
    let sign = ((x >> 16) & 0x8000) as u16;
    let exp = ((x >> 23) & 0xff) as i32 - 127 + 15;
    let mant = x & 0x7f_ffff;
    if exp <= 0 {
        if exp < -10 {
            return sign;
        }
        let m = (mant | 0x80_0000) >> (1 - exp);
        return sign | ((m + 0x1000) >> 13) as u16;
    }
    if exp >= 31 {
        return sign | 0x7c00;
    }
    // + (not |): a mantissa that rounds up carries into the exponent
    let r = sign as u32 | (((exp as u32) << 10) + ((mant + 0x1000) >> 13)).min(0x7c00);
    r as u16
}
