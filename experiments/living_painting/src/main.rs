//! Desktop entry point. `living_painting` opens a window;
//! `living_painting capture <dir> [options]` renders deterministic viewpoints
//! headlessly to PNG files; `living_painting walk <dir> <frames>` renders a
//! fixed walk along the path for motion checks.

#[cfg(target_os = "android")]
fn main() {}

#[cfg(not(target_os = "android"))]
fn main() {
    env_logger::Builder::from_env(env_logger::Env::default().default_filter_or("info")).init();
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(|s| s.as_str()) {
        Some("capture") | Some("walk") => headless::run(&args),
        _ => living_painting::run_desktop(),
    }
}

#[cfg(not(target_os = "android"))]
mod headless {
    use glam::{Vec2, Vec3};
    use living_painting::game::{viewpoints, Game};
    use living_painting::render::{Renderer, Settings, View};
    use living_painting::world::{World, EYE_HEIGHT};
    use std::sync::Arc;

    fn opt(args: &[String], name: &str) -> Option<String> {
        args.iter().position(|a| a == name).and_then(|i| args.get(i + 1).cloned())
    }

    pub fn run(args: &[String]) {
        let out = args.get(2).cloned().unwrap_or_else(|| "captures".into());
        std::fs::create_dir_all(&out).unwrap();
        let (w, h) = opt(args, "--size")
            .and_then(|s| s.split_once('x').map(|(a, b)| (a.parse().unwrap(), b.parse().unwrap())))
            .unwrap_or((1280u32, 720u32));
        let mut settings = Settings::default();
        if let Some(r) = opt(args, "--res") {
            let r: u32 = r.parse().unwrap();
            settings.res_index = living_painting::render::RES_PRESETS.iter().position(|p| *p == r).expect("unknown preset");
        }
        if let Some(q) = opt(args, "--quality") {
            settings.quality = q.parse().unwrap();
        }
        if let Some(l) = opt(args, "--layers") {
            settings.layers = l.parse().unwrap();
        }
        settings.finishing = opt(args, "--finish").map(|v| v != "0").unwrap_or(true);
        settings.motion = opt(args, "--motion").map(|v| v != "0").unwrap_or(true);
        settings.near_detail = opt(args, "--near").map(|v| v != "0").unwrap_or(true);
        if let Some(c) = opt(args, "--clouds") {
            settings.cloud_cover = c.parse().unwrap();
        }
        if let Some(v) = opt(args, "--anim") {
            // e.g. --anim 3,2,3,2 (indices into ANIM_LEVELS for wind, sky, float, brush)
            for (k, x) in v.split(',').enumerate().take(5) {
                settings.anim[k] = x.parse().unwrap();
            }
        }
        if opt(args, "--view").as_deref() == Some("under") {
            settings.view = View::Underpainting;
        }
        if opt(args, "--view").as_deref() == Some("material") {
            settings.view = View::Material;
        }
        let time: f32 = opt(args, "--time").map(|v| v.parse().unwrap()).unwrap_or(3.0);

        let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle_from_env());
        let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions::default())).expect("adapter");
        let info = adapter.get_info();
        eprintln!("adapter: {} {:?}", info.name, info.backend);
        let (device, queue) = pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
            label: None,
            required_features: Renderer::required_features(&adapter),
            required_limits: wgpu::Limits::downlevel_webgl2_defaults().using_resolution(adapter.limits()),
            ..Default::default()
        }))
        .expect("device");
        let world = Arc::new(World::build());
        let fmt = wgpu::TextureFormat::Rgba8Unorm;
        let mut r = Renderer::new(&device, &queue, &info, fmt, &world);
        eprintln!("strokes: {}", r.total_strokes);
        let target = device.create_texture(&wgpu::TextureDescriptor {
            label: None,
            size: wgpu::Extent3d { width: w, height: h, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: fmt,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
            view_formats: &[],
            texture_binding_view_dimension: None,
        });
        let view = target.create_view(&Default::default());
        let mut game = Game::new(world.clone());
        game.screen = Vec2::new(w as f32, h as f32);

        let with_ui = args.iter().any(|a| a == "--ui");
        game.menu_open = args.iter().any(|a| a == "--menu");
        game.settings.overlay = args.iter().any(|a| a == "--overlay");
        game.backend = format!("{:?} {}", info.backend, info.name);
        game.total_strokes = r.total_strokes;
        game.has_gpu_timer = r.has_gpu_timer();
        let mut shoot = |game: &mut Game, s: &Settings, t: f32, name: &str, r: &mut Renderer| {
            let tick = if s.motion { (t * 10.0).floor() } else { 0.0 };
            let start = std::time::Instant::now();
            game.settings.view = s.view;
            game.settings.anim = s.anim;
            game.settings.near_detail = s.near_detail;
            game.settings.cloud_cover = s.cloud_cover;
            let ui = if with_ui { game.build_ui() } else { Vec::new() };
            let stats = r.render(&device, &queue, &view, w, h, &game.cam, t, tick, s, &ui);
            game.last_stats = stats;
            game.record_frame(start.elapsed().as_secs_f32() * 1000.0);
            r.poll(&device);
            game.gpu_ms = r.gpu_times();
            save(&device, &queue, &target, w, h, &format!("{out}/{name}.png"));
            eprintln!("{name}: {} strokes submitted, {} draws, {:.0} ms (software)", stats.strokes_submitted, stats.draw_calls, start.elapsed().as_secs_f32() * 1000.0);
        };

        if args[1] == "walk" {
            let frames: usize = args.get(3).and_then(|v| v.parse().ok()).unwrap_or(60);
            let fps: f32 = opt(args, "--fps").map(|v| v.parse().unwrap()).unwrap_or(30.0);
            let s0: f32 = opt(args, "--start").map(|v| v.parse().unwrap()).unwrap_or(0.06);
            let len = world.path.length();
            // --line x0,z0,x1,z1: walk straight from one point to another
            let line: Option<Vec<f32>> = opt(args, "--line").map(|v| v.split(',').map(|x| x.parse().unwrap()).collect());
            if let Some(l) = line {
                let (a, b) = (Vec2::new(l[0], l[1]), Vec2::new(l[2], l[3]));
                let d = (b - a).normalize();
                for f in 0..frames {
                    let t = time + f as f32 / fps;
                    let pos = a + (b - a) * (f as f32 / (frames.max(2) - 1) as f32);
                    game.cam.pos = Vec3::new(pos.x, world.height(pos.x, pos.y) + EYE_HEIGHT, pos.y);
                    game.cam.yaw = d.x.atan2(-d.y);
                    game.cam.pitch = opt(args, "--pitch").map(|v| v.parse().unwrap()).unwrap_or(0.05);
                    shoot(&mut game, &settings, t, &format!("f{f:04}"), &mut r);
                }
                return;
            }
            for f in 0..frames {
                let t = time + f as f32 / fps;
                let s = s0 + (f as f32 / fps) * 1.4 / len;
                let p = world.path.point(s);
                let ahead = world.path.point(s + 4.0 / len);
                let d = (ahead - p).normalize();
                let pos = Vec2::new(p.x + d.y * 1.2, p.y - d.x * 1.2);
                game.cam.pos = Vec3::new(pos.x, world.height(pos.x, pos.y) + EYE_HEIGHT, pos.y);
                game.cam.yaw = d.x.atan2(-d.y);
                game.cam.pitch = -0.08;
                shoot(&mut game, &settings, t, &format!("f{f:04}"), &mut r);
            }
            return;
        }

        let only: Option<Vec<usize>> = opt(args, "--views").map(|v| v.split(',').map(|x| x.parse().unwrap()).collect());
        let modes: Vec<(View, &str)> = match opt(args, "--mode").as_deref() {
            Some("all") => vec![(View::Painting, "paint"), (View::Underpainting, "under"), (View::Depth, "depth"), (View::Material, "material"), (View::Coverage, "coverage")],
            Some("paint") => vec![(View::Painting, "paint")],
            _ => vec![(View::Painting, "paint"), (View::Underpainting, "under")],
        };
        for (i, vp) in viewpoints().iter().enumerate() {
            if let Some(o) = &only {
                if !o.contains(&i) {
                    continue;
                }
            }
            game.go_to_viewpoint(i);
            if let Some(pv) = opt(args, "--pitch") {
                game.cam.pitch = pv.parse().unwrap();
            }
            for (v, tag) in &modes {
                let mut s = settings.clone();
                s.view = *v;
                let slug: String = vp.name.chars().map(|c| if c.is_ascii_alphanumeric() { c.to_ascii_lowercase() } else { '_' }).collect();
                shoot(&mut game, &s, time, &format!("{i}_{slug}_{tag}"), &mut r);
            }
        }
    }

    fn save(device: &wgpu::Device, queue: &wgpu::Queue, tex: &wgpu::Texture, w: u32, h: u32, path: &str) {
        let bpr = (w * 4).div_ceil(256) * 256;
        let buf = device.create_buffer(&wgpu::BufferDescriptor { label: None, size: (bpr * h) as u64, usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false });
        let mut enc = device.create_command_encoder(&Default::default());
        enc.copy_texture_to_buffer(
            wgpu::TexelCopyTextureInfo { texture: tex, mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
            wgpu::TexelCopyBufferInfo { buffer: &buf, layout: wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(bpr), rows_per_image: Some(h) } },
            wgpu::Extent3d { width: w, height: h, depth_or_array_layers: 1 },
        );
        queue.submit(Some(enc.finish()));
        buf.slice(..).map_async(wgpu::MapMode::Read, |_| {});
        device.poll(wgpu::PollType::wait_indefinitely()).unwrap();
        let data = buf.slice(..).get_mapped_range().unwrap();
        let mut px = Vec::with_capacity((w * h * 4) as usize);
        for row in 0..h {
            let s = (row * bpr) as usize;
            px.extend_from_slice(&data[s..s + (w * 4) as usize]);
        }
        let f = std::fs::File::create(path).unwrap();
        let mut enc = png::Encoder::new(std::io::BufWriter::new(f), w, h);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        enc.write_header().unwrap().write_image_data(&px).unwrap();
    }
}
