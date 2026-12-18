//! wgpu renderer: underpainting pass -> stroke pass -> upscale/finish -> UI.

use crate::atlas;
use crate::strokes::{Stroke, StrokeSet};
use crate::ui::{self, UiVertex};
use crate::world::{World, MAX_BLOBS, MAX_PROPS, MAX_TREES, TreeKind, HM_RES};
use crate::worldmap::{self, MAX_LAKES, SLOPE_RES, WM_RES};
use bytemuck::{Pod, Zeroable};
use glam::{Mat4, Vec2, Vec3, Vec4};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

pub const RES_PRESETS: [u32; 7] = [144, 180, 240, 360, 540, 720, 1080];
pub const QUALITY_NAMES: [&str; 3] = ["Low", "Medium", "High"];

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum View {
    Painting,
    Underpainting,
    Depth,
    Material,
    Coverage,
}

impl View {
    pub const ALL: [View; 5] = [View::Painting, View::Underpainting, View::Depth, View::Material, View::Coverage];
    pub fn name(self) -> &'static str {
        match self {
            View::Painting => "Full painting",
            View::Underpainting => "Underpainting",
            View::Depth => "Depth",
            View::Material => "Material ID",
            View::Coverage => "Stroke coverage",
        }
    }
}

#[derive(Clone, Debug)]
pub struct Settings {
    pub res_index: usize,
    pub quality: usize,
    pub view: View,
    pub layers: u32,
    pub motion: bool,
    pub finishing: bool,
    pub overlay: bool,
    /// a small frames-per-second counter in the corner
    pub show_fps: bool,
    /// animation strength indices into ANIM_LEVELS: wind, sky, float, brush, clouds
    pub anim: [usize; 5],
    /// GPU-generated small marks on the ground near the camera
    pub near_detail: bool,
    /// 0 none, 1 few, 2 some, 3 lots
    pub cloud_cover: usize,
    /// the on-screen buttons stay hidden until the top-right corner is tapped
    pub hide_hud: bool,
}

pub const CLOUD_NAMES: [&str; 4] = ["none", "few", "some", "lots"];

pub const ANIM_LEVELS: [f32; 6] = [0.0, 0.5, 1.0, 2.0, 3.0, 4.0];
pub const ANIM_NAMES: [&str; 5] = ["Wind", "Sky", "Float", "Brush", "Clouds"];

impl Default for Settings {
    fn default() -> Self {
        Self { res_index: 4, quality: 1, view: View::Painting, layers: 3, motion: true, finishing: true, overlay: false, show_fps: false, anim: [2, 2, 2, 2, 2], near_detail: true, cloud_cover: 2, hide_hud: false }
    }
}

/// 128 x 128 world cells around the camera, two marks per cell (see vs_near)
const NEAR_INSTANCES: u32 = 128 * 128 * 2;
/// two cloud layers of 96 x 96 cells (see vs_cloud)
const CLOUD_INSTANCES: u32 = 96 * 96 * 2;
/// world ground rings: levels, each doubling the cell; base cell (m)
const RING_LEVELS: u32 = 8;
const RING_C0: f32 = 0.35;
/// flora distance tiers: outer radius (m) of each; a tier's mark budget is
/// the most marks a plant at its inner radius can have (see vs_flora), so the
/// GPU does not run vertices that would only be thrown away
const FLORA_TIERS: [f32; 10] = [30.0, 40.0, 52.0, 68.0, 90.0, 120.0, 160.0, 215.0, 290.0, 420.0];
const FLORA_NT: usize = FLORA_TIERS.len();
/// most marks any plant can have (conifer at full quality)
const FLORA_MARKS_MAX: u32 = 288;
/// the plant list is kept while the camera moves less than this (m) and
/// turns less than this (radians); culling has a margin to cover it
const FLORA_REGATHER_MOVE: f32 = 1.5;
const FLORA_REGATHER_TURN: f32 = 0.05;

/// marks budget for a flora tier (matches `st` in vs_flora for conifers, the
/// plant with the most marks), at quality scale `q`
fn flora_tier_marks(t: usize, q: f32) -> u32 {
    let inner = if t == 0 { 0.0 } else { FLORA_TIERS[t - 1] - FLORA_REGATHER_MOVE - 0.5 };
    let st = (280.0 * q * (30.0 / inner.max(30.0)).powf(1.4)).max(8.0);
    (st.ceil() as u32).min(FLORA_MARKS_MAX)
}
const FLORA_FRAILEJON_R: f32 = 160.0;
const FLORA_MAX: usize = 24_000;

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct FloraInst {
    a: [f32; 4],
    b: [f32; 4],
}

pub struct QualityParams {
    pub steps: f32,
    pub max_dist: f32,
    pub coarse_fade: f32,
    pub fine_fade: f32,
    pub coarse_budget: f32,
    pub fine_budget: f32,
    pub reflections: bool,
}

pub fn quality_params(q: usize) -> QualityParams {
    match q {
        0 => QualityParams { steps: 90.0, max_dist: 3000.0, coarse_fade: 70.0, fine_fade: 17.0, coarse_budget: 0.7, fine_budget: 0.55, reflections: false },
        1 => QualityParams { steps: 120.0, max_dist: 4000.0, coarse_fade: 105.0, fine_fade: 25.0, coarse_budget: 1.0, fine_budget: 0.8, reflections: true },
        _ => QualityParams { steps: 160.0, max_dist: 5000.0, coarse_fade: 150.0, fine_fade: 34.0, coarse_budget: 1.0, fine_budget: 1.0, reflections: true },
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
struct PostU {
    screen: [f32; 4],
    mode: [f32; 4],
}

#[derive(Default, Clone, Copy, Debug)]
pub struct FrameStats {
    pub strokes_submitted: u32,
    pub draw_calls: u32,
    pub internal: (u32, u32),
}

/// Non-blocking GPU timestamp reader (ring of readback buffers).
struct GpuTimer {
    set: wgpu::QuerySet,
    resolve: wgpu::Buffer,
    readback: Vec<(wgpu::Buffer, Arc<AtomicBool>, bool)>,
    next: usize,
    period_ns: f32,
    /// scene, strokes, post+ui in milliseconds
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
    width: u32,
    height: u32,
    paint: wgpu::Texture,
    under: wgpu::Texture,
    paint_view: wgpu::TextureView,
    info_view: wgpu::TextureView,
    stroke_bg: wgpu::BindGroup,
    post_bg: wgpu::BindGroup,
}

pub struct Renderer {
    pub backend: String,
    pub adapter_name: String,
    linear_out: bool,
    globals_buf: wgpu::Buffer,
    post_buf: wgpu::Buffer,
    ui_buf_u: wgpu::Buffer,
    scene_bg: wgpu::BindGroup,
    scene_pipe: wgpu::RenderPipeline,
    stroke_pipe: wgpu::RenderPipeline,
    coverage_pipe: wgpu::RenderPipeline,
    near_pipe: wgpu::RenderPipeline,
    near_coverage_pipe: wgpu::RenderPipeline,
    cloud_pipe: wgpu::RenderPipeline,
    cloud_coverage_pipe: wgpu::RenderPipeline,
    far_pipe: wgpu::RenderPipeline,
    far_coverage_pipe: wgpu::RenderPipeline,
    flora_pipe: wgpu::RenderPipeline,
    flora_coverage_pipe: wgpu::RenderPipeline,
    flora_buf: wgpu::Buffer,
    /// plants per 64 m bucket (copied from the world map)
    flora: Vec<Vec<FloraInst>>,
    flora_scratch: Vec<(f32, FloraInst)>,
    flora_index: wgpu::Buffer,
    /// (camera position, forward, quality) of the cached plant list
    flora_key: Option<(Vec3, Vec3, usize)>,
    flora_tiers: [(u32, u32); FLORA_NT],
    anim_clock: [f32; 3],
    last_time: Option<f32>,
    /// recent walker positions (time, x, z), for flowers parting around you
    trail: Vec<(f32, Vec2)>,
    post_pipe: wgpu::RenderPipeline,
    ui_pipe: wgpu::RenderPipeline,
    stroke_bgl: wgpu::BindGroupLayout,
    post_bgl: wgpu::BindGroupLayout,
    ui_bg: wgpu::BindGroup,
    atlas_view: wgpu::TextureView,
    atlas_samp: wgpu::Sampler,
    lin_samp: wgpu::Sampler,
    instance_buf: wgpu::Buffer,
    ui_vbuf: wgpu::Buffer,
    ui_vcap: u64,
    targets: Option<Targets>,
    set: StrokeSet,
    timer: Option<GpuTimer>,
    world_consts: [[f32; 4]; 5],
    pub total_strokes: usize,
}

const SCENE_FMT: wgpu::TextureFormat = wgpu::TextureFormat::Rgba8Unorm;
const INFO_FMT: wgpu::TextureFormat = wgpu::TextureFormat::Rgba16Float;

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
        let t0 = std::time::Instant::now();
        let set = StrokeSet::build(world);
        log::info!("generated {} strokes in {:?}", set.strokes.len(), t0.elapsed());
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
        // four corners per flora mark, two triangles each (a strip would join
        // the cards; a plain list would shade every corner 1.5 times)
        let fidx: Vec<u16> = (0..FLORA_MARKS_MAX as u16).flat_map(|k| [0u16, 1, 2, 2, 1, 3].map(|c| 4 * k + c)).collect();
        let flora_index = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("flora index"),
            size: (fidx.len() * 2) as u64,
            usage: wgpu::BufferUsages::INDEX | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        queue.write_buffer(&flora_index, 0, bytemuck::cast_slice(&fidx));
        let lin_samp = device.create_sampler(&wgpu::SamplerDescriptor {
            label: Some("linear"),
            mag_filter: wgpu::FilterMode::Linear,
            min_filter: wgpu::FilterMode::Linear,
            address_mode_u: wgpu::AddressMode::ClampToEdge,
            address_mode_v: wgpu::AddressMode::ClampToEdge,
            ..Default::default()
        });

        // ---- atlas
        let levels = atlas::generate();
        let atlas_tex = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("brush atlas"),
            size: wgpu::Extent3d { width: atlas::W as u32, height: atlas::H as u32, depth_or_array_layers: atlas::LAYERS as u32 },
            mip_level_count: levels.len() as u32,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba8Unorm,
            usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
            view_formats: &[],
            texture_binding_view_dimension: None,
        });
        for (mip, (w, h, data)) in levels.iter().enumerate() {
            queue.write_texture(
                wgpu::TexelCopyTextureInfo { texture: &atlas_tex, mip_level: mip as u32, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
                data,
                wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(w * 4), rows_per_image: Some(*h) },
                wgpu::Extent3d { width: *w, height: *h, depth_or_array_layers: atlas::LAYERS as u32 },
            );
        }
        let atlas_view = atlas_tex.create_view(&wgpu::TextureViewDescriptor { dimension: Some(wgpu::TextureViewDimension::D2Array), ..Default::default() });
        let atlas_samp = device.create_sampler(&wgpu::SamplerDescriptor {
            label: Some("atlas"),
            mag_filter: wgpu::FilterMode::Linear,
            min_filter: wgpu::FilterMode::Linear,
            mipmap_filter: wgpu::MipmapFilterMode::Linear,
            address_mode_u: wgpu::AddressMode::ClampToEdge,
            address_mode_v: wgpu::AddressMode::ClampToEdge,
            ..Default::default()
        });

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
        let post_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("post"),
            size: std::mem::size_of::<PostU>() as u64,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let ui_buf_u = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("ui uniform"),
            size: 16,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let instance_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("strokes"),
            size: (set.strokes.len() * std::mem::size_of::<Stroke>()) as u64,
            usage: wgpu::BufferUsages::VERTEX | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        queue.write_buffer(&instance_buf, 0, bytemuck::cast_slice(&set.strokes));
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
        let stroke_bgl = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("stroke bgl"),
            entries: &[
                bgl_entry(0, vf, tex_ty(false, wgpu::TextureViewDimension::D2)),
                bgl_entry(1, wgpu::ShaderStages::FRAGMENT, tex_ty(true, wgpu::TextureViewDimension::D2Array)),
                bgl_entry(2, wgpu::ShaderStages::FRAGMENT, wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering)),
                bgl_entry(3, vf, tex_ty(false, wgpu::TextureViewDimension::D2)),
            ],
        });
        let post_bgl = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("post bgl"),
            entries: &[
                bgl_entry(0, wgpu::ShaderStages::FRAGMENT, tex_ty(true, wgpu::TextureViewDimension::D2)),
                bgl_entry(1, wgpu::ShaderStages::FRAGMENT, tex_ty(true, wgpu::TextureViewDimension::D2)),
                bgl_entry(2, wgpu::ShaderStages::FRAGMENT, wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering)),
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
        let scene_mod = shader(device, "scene", &[common, include_str!("../shaders/scene.wgsl")]);
        let stroke_mod = shader(device, "strokes", &[common, include_str!("../shaders/strokes.wgsl")]);
        let post_mod = shader(device, "post", &[include_str!("../shaders/post.wgsl")]);
        let ui_mod = shader(device, "ui", &[include_str!("../shaders/ui.wgsl")]);

        let scene_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: None, bind_group_layouts: &[Some(&scene_bgl)], immediate_size: 0 });
        let scene_pipe = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("scene"),
            layout: Some(&scene_layout),
            vertex: wgpu::VertexState { module: &scene_mod, entry_point: Some("vs_full"), compilation_options: Default::default(), buffers: &[] },
            primitive: wgpu::PrimitiveState::default(),
            depth_stencil: None,
            multisample: Default::default(),
            fragment: Some(wgpu::FragmentState {
                module: &scene_mod,
                entry_point: Some("fs_scene"),
                compilation_options: Default::default(),
                targets: &[Some(SCENE_FMT.into()), Some(INFO_FMT.into())],
            }),
            multiview_mask: None,
            cache: None,
        });

        let stroke_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: None,
            bind_group_layouts: &[Some(&scene_bgl), Some(&stroke_bgl)],
            immediate_size: 0,
        });
        let attrs = wgpu::vertex_attr_array![0 => Float32x4, 1 => Float32x4, 2 => Float32x4, 3 => Float32x4];
        let inst_layout = wgpu::VertexBufferLayout { array_stride: std::mem::size_of::<Stroke>() as u64, step_mode: wgpu::VertexStepMode::Instance, attributes: &attrs };
        let strip = wgpu::PrimitiveState { topology: wgpu::PrimitiveTopology::TriangleStrip, ..Default::default() };
        let flora_attrs = wgpu::vertex_attr_array![0 => Float32x4, 1 => Float32x4];
        let flora_layout = wgpu::VertexBufferLayout { array_stride: std::mem::size_of::<FloraInst>() as u64, step_mode: wgpu::VertexStepMode::Instance, attributes: &flora_attrs };
        let list = wgpu::PrimitiveState::default();
        let mk_stroke = |fs: &str, blend: wgpu::BlendState, vs: &str| {
            let near = vs != "vs_stroke";
            let flora = vs == "vs_flora";
            let inst = [Some(if flora { flora_layout.clone() } else { inst_layout.clone() })];
            device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
                label: Some(fs),
                layout: Some(&stroke_layout),
                vertex: wgpu::VertexState {
                    module: &stroke_mod,
                    entry_point: Some(vs),
                    compilation_options: Default::default(),
                    buffers: if near && !flora { &[] } else { &inst },
                },
                primitive: if flora { list } else { strip },
                depth_stencil: None,
                multisample: Default::default(),
                fragment: Some(wgpu::FragmentState {
                    module: &stroke_mod,
                    entry_point: Some(fs),
                    compilation_options: Default::default(),
                    targets: &[Some(wgpu::ColorTargetState { format: SCENE_FMT, blend: Some(blend), write_mask: wgpu::ColorWrites::ALL })],
                }),
                multiview_mask: None,
                cache: None,
            })
        };
        let stroke_pipe = mk_stroke("fs_stroke", wgpu::BlendState::ALPHA_BLENDING, "vs_stroke");
        let near_pipe = mk_stroke("fs_stroke", wgpu::BlendState::ALPHA_BLENDING, "vs_near");
        let cloud_pipe = mk_stroke("fs_stroke", wgpu::BlendState::ALPHA_BLENDING, "vs_cloud");
        let additive = wgpu::BlendState {
            color: wgpu::BlendComponent { src_factor: wgpu::BlendFactor::One, dst_factor: wgpu::BlendFactor::One, operation: wgpu::BlendOperation::Add },
            alpha: wgpu::BlendComponent::OVER,
        };
        let coverage_pipe = mk_stroke("fs_coverage", additive, "vs_stroke");
        let near_coverage_pipe = mk_stroke("fs_coverage", additive, "vs_near");
        let cloud_coverage_pipe = mk_stroke("fs_coverage", additive, "vs_cloud");
        let far_pipe = mk_stroke("fs_stroke", wgpu::BlendState::ALPHA_BLENDING, "vs_far");
        let far_coverage_pipe = mk_stroke("fs_coverage", additive, "vs_far");
        let flora_pipe = mk_stroke("fs_stroke", wgpu::BlendState::ALPHA_BLENDING, "vs_flora");
        let flora_coverage_pipe = mk_stroke("fs_coverage", additive, "vs_flora");

        let post_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: None, bind_group_layouts: &[Some(&post_bgl)], immediate_size: 0 });
        let post_pipe = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("post"),
            layout: Some(&post_layout),
            vertex: wgpu::VertexState { module: &post_mod, entry_point: Some("vs_post"), compilation_options: Default::default(), buffers: &[] },
            primitive: wgpu::PrimitiveState::default(),
            depth_stencil: None,
            multisample: Default::default(),
            fragment: Some(wgpu::FragmentState { module: &post_mod, entry_point: Some("fs_post"), compilation_options: Default::default(), targets: &[Some(out_format.into())] }),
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
        let total_strokes = set.strokes.len();
        Self {
            backend: format!("{:?}", info.backend),
            adapter_name: info.name.clone(),
            linear_out,
            globals_buf,
            post_buf,
            ui_buf_u,
            scene_bg,
            scene_pipe,
            stroke_pipe,
            coverage_pipe,
            near_pipe,
            near_coverage_pipe,
            cloud_pipe,
            cloud_coverage_pipe,
            far_pipe,
            far_coverage_pipe,
            flora_pipe,
            flora_coverage_pipe,
            flora_buf,
            flora,
            flora_scratch: Vec::new(),
            flora_index,
            flora_key: None,
            flora_tiers: [(0, 0); FLORA_NT],
            anim_clock: [0.0; 3],
            last_time: None,
            trail: Vec::new(),
            post_pipe,
            ui_pipe,
            stroke_bgl,
            post_bgl,
            ui_bg,
            atlas_view,
            atlas_samp,
            lin_samp,
            instance_buf,
            ui_vbuf,
            ui_vcap,
            targets: None,
            set,
            timer,
            world_consts,
            total_strokes,
        }
    }

    pub fn gpu_times(&self) -> Option<[f32; 3]> {
        self.timer.as_ref().and_then(|t| t.last)
    }

    pub fn has_gpu_timer(&self) -> bool {
        self.timer.is_some()
    }

    fn ensure_targets(&mut self, device: &wgpu::Device, w: u32, h: u32) {
        if let Some(t) = &self.targets {
            if t.width == w && t.height == h {
                return;
            }
        }
        let mk = |label: &str, fmt: wgpu::TextureFormat| {
            device.create_texture(&wgpu::TextureDescriptor {
                label: Some(label),
                size: wgpu::Extent3d { width: w, height: h, depth_or_array_layers: 1 },
                mip_level_count: 1,
                sample_count: 1,
                dimension: wgpu::TextureDimension::D2,
                format: fmt,
                usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_SRC | wgpu::TextureUsages::COPY_DST,
                view_formats: &[],
                texture_binding_view_dimension: None,
            })
        };
        let paint = mk("paint", SCENE_FMT);
        let under = mk("underpainting copy", SCENE_FMT);
        let paint_view = paint.create_view(&Default::default());
        let under_view = under.create_view(&Default::default());
        let info_view = mk("info", INFO_FMT).create_view(&Default::default());
        let stroke_bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("stroke bg"),
            layout: &self.stroke_bgl,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: wgpu::BindingResource::TextureView(&info_view) },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&self.atlas_view) },
                wgpu::BindGroupEntry { binding: 2, resource: wgpu::BindingResource::Sampler(&self.atlas_samp) },
                wgpu::BindGroupEntry { binding: 3, resource: wgpu::BindingResource::TextureView(&under_view) },
            ],
        });
        let post_bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("post bg"),
            layout: &self.post_bgl,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: wgpu::BindingResource::TextureView(&paint_view) },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&info_view) },
                wgpu::BindGroupEntry { binding: 2, resource: wgpu::BindingResource::Sampler(&self.lin_samp) },
                wgpu::BindGroupEntry { binding: 3, resource: self.post_buf.as_entire_binding() },
            ],
        });
        self.targets = Some(Targets { width: w, height: h, paint, under, paint_view, info_view, stroke_bg, post_bg });
    }

    /// Internal resolution for a preset: aspect-preserving, never above the output.
    pub fn internal_size(settings: &Settings, out_w: u32, out_h: u32) -> (u32, u32) {
        let h = RES_PRESETS[settings.res_index].min(out_h).max(32);
        let w = ((h as f64) * out_w as f64 / out_h.max(1) as f64).round().max(32.0) as u32;
        (w, h)
    }

    #[allow(clippy::too_many_arguments)]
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
        let (iw, ih) = Self::internal_size(settings, out_w, out_h);
        self.ensure_targets(device, iw, ih);
        let qp = quality_params(settings.quality);
        let aspect = iw as f32 / ih as f32;
        let (fwd, right, up) = cam.basis();
        let view = look_to(cam.pos, fwd, right, up);
        let proj = perspective(cam.fov_y, aspect, 0.05, 8000.0);
        let vp = proj * view;
        let sun = Vec3::new(0.62, 0.42, -0.58).normalize();
        let view_mode = match settings.view {
            View::Painting => 0.0,
            View::Underpainting => 1.0,
            View::Depth => 2.0,
            View::Material => 3.0,
            View::Coverage => 4.0,
        };
        let m = if settings.motion { 1.0 } else { 0.0 };
        let lv = settings.anim.map(|i| ANIM_LEVELS[i.min(ANIM_LEVELS.len() - 1)]);
        // wind and sky run on their own clocks so changing their speed never jumps
        let dt = match self.last_time {
            Some(t0) if time >= t0 => (time - t0).min(0.25),
            _ => 0.0,
        };
        if self.last_time.is_none() {
            // start each clock where it would be had it always run at this speed
            self.anim_clock = [time * (0.4 + 0.6 * lv[0]) * m, time * lv[1] * m, time * lv[4] * m];
        }
        self.last_time = Some(time);
        self.anim_clock[0] += dt * (0.4 + 0.6 * lv[0]) * m;
        self.anim_clock[1] += dt * lv[1] * m;
        self.anim_clock[2] += dt * lv[4] * m;
        let cover = [-1.0, -0.02, 0.1, 0.22][settings.cloud_cover.min(3)];
        let fl = lv[2] * m;
        let island_bob = fl * (0.55 * (time * 0.33).sin() + 0.15 * (time * 0.81).sin());
        let arch_bob = fl * 0.35 * (time * 0.52 + 1.0).sin();
        let near_r = if settings.near_detail { [4.5, 6.5, 7.2][settings.quality.min(2)] } else { 0.0 };
        let g = Globals {
            view_proj: vp.to_cols_array_2d(),
            cam_pos: [cam.pos.x, cam.pos.y, cam.pos.z, time],
            cam_fwd: [fwd.x, fwd.y, fwd.z, tick],
            cam_right: [right.x, right.y, right.z, (cam.fov_y * 0.5).tan()],
            cam_up: [up.x, up.y, up.z, aspect],
            res: [iw as f32, ih as f32, 1.0 / iw as f32, 1.0 / ih as f32],
            sun: [sun.x, sun.y, sun.z, lv[0]],
            q: [qp.steps, qp.max_dist, if settings.motion { 1.0 } else { 0.0 }, view_mode],
            s: [settings.layers as f32, qp.coarse_fade, qp.fine_fade, if qp.reflections { 1.0 } else { 0.0 }],
            // .w slots carry the slow surreal motions: island bob (castle_c.w),
            // floating arch piece bob (mono_c.w), index of the island tree (arch_c.w)
            arch_c: [self.world_consts[0][0], self.world_consts[0][1], self.world_consts[0][2], self.world_consts[3][3] - 1.0],
            mono_c: [self.world_consts[1][0], self.world_consts[1][1], self.world_consts[1][2], arch_bob],
            castle_c: [self.world_consts[2][0], self.world_consts[2][1], self.world_consts[2][2], island_bob],
            island: [self.world_consts[3][0], self.world_consts[3][1] + island_bob, self.world_consts[3][2], self.world_consts[3][3]],
            anim: [self.anim_clock[0], self.anim_clock[1], lv[3], near_r],
            clouds: [self.anim_clock[2], cover, 0.0, 0.0],
            trail: self.update_trail(time, cam.pos),
            ring: [ring_n(settings.quality) as f32, RING_C0, [0.6, 0.8, 1.0][settings.quality.min(2)], 0.0],
        };
        queue.write_buffer(&self.globals_buf, 0, bytemuck::bytes_of(&g));
        let post = PostU {
            screen: [out_w as f32, out_h as f32, 1.0 / out_w as f32, 1.0 / out_h as f32],
            mode: [view_mode, if settings.finishing { 1.0 } else { 0.0 }, if self.linear_out { 1.0 } else { 0.0 }, 0.0],
        };
        queue.write_buffer(&self.post_buf, 0, bytemuck::bytes_of(&post));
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

        // ---- chunk culling and far-to-near ordering (CPU, cheap: ~150 spheres)
        let planes = frustum_planes(&vp);
        let mut vis: Vec<(f32, usize)> = Vec::new();
        for (i, c) in self.set.chunks.iter().enumerate() {
            let p = Vec4::new(c.center.x, c.center.y, c.center.z, 1.0);
            if planes.iter().all(|pl| pl.dot(p) > -c.radius) {
                vis.push(((c.center - cam.pos).length(), i));
            }
        }
        vis.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap());

        // ---- flora: gather plants in range, cull, order far to near and split
        // into distance tiers (each tier is one draw with its own mark budget)
        let flora_on = settings.layers & 2 != 0 && matches!(settings.view, View::Painting | View::Coverage);
        let regather = match self.flora_key {
            Some((p, f, q)) => q != settings.quality || (p - cam.pos).length() > FLORA_REGATHER_MOVE || f.dot(fwd) < FLORA_REGATHER_TURN.cos(),
            None => true,
        };
        if flora_on && regather {
            self.flora_key = Some((cam.pos, fwd, settings.quality));
            let far = FLORA_TIERS[FLORA_NT - 1];
            let c = Vec2::new(cam.pos.x, cam.pos.z);
            let nb = worldmap::FLORA_BUCKETS as i32;
            let bs = worldmap::FLORA_BUCKET;
            let lo = ((c - Vec2::splat(far) + worldmap::EXT_HALF) / bs).floor();
            let hi = ((c + Vec2::splat(far) + worldmap::EXT_HALF) / bs).floor();
            let sc = &mut self.flora_scratch;
            sc.clear();
            for bj in (lo.y as i32).max(0)..=(hi.y as i32).min(nb - 1) {
                for bi in (lo.x as i32).max(0)..=(hi.x as i32).min(nb - 1) {
                    for f in &self.flora[(bj * nb + bi) as usize] {
                        let h = f.a[3];
                        let d = (Vec3::new(f.a[0], f.a[1], f.a[2]) - cam.pos).length();
                        let lim = if f.b[0] > 1.5 { FLORA_FRAILEJON_R } else { far };
                        if d > lim + FLORA_REGATHER_MOVE {
                            continue;
                        }
                        // the margin keeps plants that the cached list may
                        // need once the camera has moved or turned a little
                        let mid = Vec4::new(f.a[0], f.a[1] + 0.5 * h, f.a[2], 1.0);
                        let margin = 0.6 * h + 1.0 + FLORA_REGATHER_MOVE + d * (FLORA_REGATHER_TURN * 1.3);
                        if !planes.iter().all(|pl| pl.dot(mid) > -margin) {
                            continue;
                        }
                        sc.push((d, *f));
                    }
                }
            }
            sc.sort_unstable_by(|a, b| b.0.partial_cmp(&a.0).unwrap());
            if sc.len() > FLORA_MAX {
                let cut = sc.len() - FLORA_MAX;
                sc.drain(..cut);
            }
            let insts: Vec<FloraInst> = sc.iter().map(|x| x.1).collect();
            queue.write_buffer(&self.flora_buf, 0, bytemuck::cast_slice(&insts));
            // tiers from far to near; the list is sorted far to near
            let mut start = 0u32;
            for t in (0..FLORA_NT).rev() {
                let inner = if t == 0 { 0.0 } else { FLORA_TIERS[t - 1] };
                let n = sc[start as usize..].iter().take_while(|x| x.0 >= inner).count() as u32;
                self.flora_tiers[t] = (start, start + n);
                start += n;
            }
        }
        let tier_ranges = if flora_on { self.flora_tiers } else { [(0, 0); FLORA_NT] };
        let flora_q = [0.6f32, 0.8, 1.0][settings.quality.min(2)];

        let mut stats = FrameStats { internal: (iw, ih), ..Default::default() };
        let targets = self.targets.as_ref().unwrap();
        let mut enc = device.create_command_encoder(&wgpu::CommandEncoderDescriptor { label: Some("frame") });
        {
            let mut pass = enc.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("underpainting"),
                color_attachments: &[
                    Some(wgpu::RenderPassColorAttachment {
                        view: &targets.paint_view,
                        depth_slice: None,
                        resolve_target: None,
                        ops: wgpu::Operations { load: wgpu::LoadOp::Clear(wgpu::Color::BLACK), store: wgpu::StoreOp::Store },
                    }),
                    Some(wgpu::RenderPassColorAttachment {
                        view: &targets.info_view,
                        depth_slice: None,
                        resolve_target: None,
                        ops: wgpu::Operations { load: wgpu::LoadOp::Clear(wgpu::Color::BLACK), store: wgpu::StoreOp::Store },
                    }),
                ],
                depth_stencil_attachment: None,
                timestamp_writes: self.timer.as_ref().map(|t| t.writes(0)),
                occlusion_query_set: None,
                multiview_mask: None,
            });
            pass.set_pipeline(&self.scene_pipe);
            pass.set_bind_group(0, &self.scene_bg, &[]);
            pass.draw(0..3, 0..1);
        }
        let draw_strokes = matches!(settings.view, View::Painting | View::Coverage);
        if draw_strokes {
            enc.copy_texture_to_texture(
                targets.paint.as_image_copy(),
                targets.under.as_image_copy(),
                wgpu::Extent3d { width: iw, height: ih, depth_or_array_layers: 1 },
            );
        }
        {
            let coverage = settings.view == View::Coverage;
            let mut pass = enc.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("strokes"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: &targets.paint_view,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations {
                        load: if coverage { wgpu::LoadOp::Clear(wgpu::Color::BLACK) } else { wgpu::LoadOp::Load },
                        store: wgpu::StoreOp::Store,
                    },
                })],
                depth_stencil_attachment: None,
                timestamp_writes: self.timer.as_ref().map(|t| t.writes(2)),
                occlusion_query_set: None,
                multiview_mask: None,
            });
            if draw_strokes {
                pass.set_pipeline(if coverage { &self.coverage_pipe } else { &self.stroke_pipe });
                pass.set_bind_group(0, &self.scene_bg, &[]);
                pass.set_bind_group(1, &targets.stroke_bg, &[]);
                pass.set_vertex_buffer(0, self.instance_buf.slice(..));
                // sky first, then coarse far->near, then fine far->near
                pass.draw(0..4, self.set.sky_start..self.set.sky_start + self.set.sky_count);
                stats.strokes_submitted += self.set.sky_count;
                stats.draw_calls += 1;
                if settings.cloud_cover > 0 && settings.layers & 1 != 0 {
                    // clouds over the sky currents, both layers in one draw
                    pass.set_pipeline(if coverage { &self.cloud_coverage_pipe } else { &self.cloud_pipe });
                    pass.draw(0..4, 0..CLOUD_INSTANCES);
                    stats.strokes_submitted += CLOUD_INSTANCES;
                    stats.draw_calls += 1;
                }
                // the world's ground, far level first; inside a level the
                // instance order runs from the outer ring in
                pass.set_pipeline(if coverage { &self.far_coverage_pipe } else { &self.far_pipe });
                let kk = ring_n(settings.quality) / 2;
                for level in (0..RING_LEVELS).rev() {
                    let bit = if level >= 2 { 1 } else { 2 };
                    if settings.layers & bit == 0 {
                        continue;
                    }
                    let k0 = if level == 0 { 0 } else { ((0.4 * kk as f32) - 1.0).ceil().max(0.0) as u32 };
                    let n = 4 * kk * kk - 4 * k0 * k0;
                    pass.draw(0..4, (level << 20)..(level << 20) + n);
                    stats.strokes_submitted += n;
                    stats.draw_calls += 1;
                }
                pass.set_pipeline(if coverage { &self.coverage_pipe } else { &self.stroke_pipe });
                for (k, (bit, fade, budget)) in [
                    (1u32, qp.coarse_fade, qp.coarse_budget),
                    (1, qp.coarse_fade * 2.2, qp.coarse_budget),
                    (2, qp.fine_fade, qp.fine_budget),
                    (2, qp.fine_fade * 2.2, qp.fine_budget),
                ]
                .into_iter()
                .enumerate()
                {
                    if settings.layers & bit == 0 {
                        continue;
                    }
                    for (d, i) in &vis {
                        let c = &self.set.chunks[*i];
                        let (start, count) = c.ranges[k];
                        if count == 0 || d - c.radius > fade {
                            continue;
                        }
                        let n = ((count as f32) * budget).ceil() as u32;
                        pass.draw(0..4, start..start + n);
                        stats.strokes_submitted += n;
                        stats.draw_calls += 1;
                    }
                }
                // the wider world's flora, far to near, over all the ground
                pass.set_pipeline(if coverage { &self.flora_coverage_pipe } else { &self.flora_pipe });
                pass.set_vertex_buffer(0, self.flora_buf.slice(..));
                pass.set_index_buffer(self.flora_index.slice(..), wgpu::IndexFormat::Uint16);
                for t in (0..FLORA_NT).rev() {
                    let (a, b) = tier_ranges[t];
                    if b > a {
                        let marks = flora_tier_marks(t, flora_q);
                        pass.draw_indexed(0..6 * marks, 0, a..b);
                        stats.strokes_submitted += (b - a) * marks;
                        stats.draw_calls += 1;
                    }
                }
                if near_r > 0.0 && settings.layers & 2 != 0 {
                    // near detail: drawn last (it is always the nearest ground)
                    pass.set_pipeline(if coverage { &self.near_coverage_pipe } else { &self.near_pipe });
                    let n = NEAR_INSTANCES;
                    pass.draw(0..4, 0..n);
                    stats.strokes_submitted += n;
                    stats.draw_calls += 1;
                }
            }
        }
        {
            let mut pass = enc.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("present"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: target,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations { load: wgpu::LoadOp::Clear(wgpu::Color::BLACK), store: wgpu::StoreOp::Store },
                })],
                depth_stencil_attachment: None,
                timestamp_writes: self.timer.as_ref().map(|t| t.writes(4)),
                occlusion_query_set: None,
                multiview_mask: None,
            });
            pass.set_pipeline(&self.post_pipe);
            pass.set_bind_group(0, &targets.post_bg, &[]);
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

/// world ring grid cells per side, by quality
fn ring_n(quality: usize) -> u32 {
    [96, 128, 128][quality.min(2)]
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
