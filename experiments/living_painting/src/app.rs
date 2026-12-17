//! winit application: window/surface lifecycle, input routing, frame pacing.

use crate::game::{Action, Game, Key, TouchPhase, FRAME_CAPS};
use crate::platform;
use crate::render::Renderer;
use crate::world::World;
use glam::Vec2;
use std::sync::Arc;
use std::time::{Duration, Instant};
use winit::application::ApplicationHandler;
use winit::event::{ElementState, MouseButton, WindowEvent};
use winit::event_loop::{ActiveEventLoop, ControlFlow};
use winit::keyboard::{KeyCode, NativeKeyCode, PhysicalKey};
use winit::window::{Window, WindowId};

struct Gfx {
    instance: wgpu::Instance,
    device: wgpu::Device,
    queue: wgpu::Queue,
    renderer: Renderer,
    format: wgpu::TextureFormat,
}

pub struct App {
    game: Game,
    gfx: Option<Gfx>,
    window: Option<Arc<Window>>,
    surface: Option<(wgpu::Surface<'static>, wgpu::SurfaceConfiguration)>,
    last: Instant,
    last_present: Instant,
    cursor: Option<Vec2>,
}

impl App {
    pub fn new() -> Self {
        let world = Arc::new(World::build());
        Self { game: Game::new(world), gfx: None, window: None, surface: None, last: Instant::now(), last_present: Instant::now(), cursor: None }
    }

    fn configure(&mut self) {
        let (Some(gfx), Some(window), Some((surface, config))) = (&self.gfx, &self.window, &mut self.surface) else { return };
        let size = window.inner_size();
        if size.width == 0 || size.height == 0 {
            return;
        }
        config.width = size.width;
        config.height = size.height;
        surface.configure(&gfx.device, config);
        self.game.screen = Vec2::new(size.width as f32, size.height as f32);
    }

    fn frame(&mut self) {
        let now = Instant::now();
        let dt = (now - self.last).as_secs_f32();
        let cap = FRAME_CAPS[self.game.frame_cap].0;
        if cap > 0 {
            let min = Duration::from_secs_f32(1.0 / cap as f32 - 0.0015);
            if now - self.last_present < min {
                return;
            }
        }
        self.last = now;
        self.game.record_frame((now - self.last_present).as_secs_f32() * 1000.0);
        self.last_present = now;
        self.game.safe = platform::safe_insets();
        platform::set_immersive(self.game.immersive);
        self.game.update(dt);

        let (Some(gfx), Some((surface, config))) = (&mut self.gfx, &mut self.surface) else { return };
        let frame = match surface.get_current_texture() {
            wgpu::CurrentSurfaceTexture::Success(f) | wgpu::CurrentSurfaceTexture::Suboptimal(f) => f,
            wgpu::CurrentSurfaceTexture::Outdated | wgpu::CurrentSurfaceTexture::Lost => {
                surface.configure(&gfx.device, config);
                return;
            }
            _ => return,
        };
        let view = frame.texture.create_view(&wgpu::TextureViewDescriptor::default());
        let ui = self.game.build_ui();
        let tick = if self.game.settings.motion { self.game.tick() } else { 0.0 };
        let stats = gfx.renderer.render(&gfx.device, &gfx.queue, &view, config.width, config.height, &self.game.cam, self.game.time, tick, &self.game.settings, &ui);
        gfx.queue.present(frame);
        gfx.renderer.poll(&gfx.device);
        self.game.last_stats = stats;
        self.game.gpu_ms = gfx.renderer.gpu_times();
    }

    fn keyboard(&mut self, code: PhysicalKey, down: bool) {
        let g = &mut self.game;
        match code {
            PhysicalKey::Code(c) => {
                let k = match c {
                    KeyCode::KeyW | KeyCode::ArrowUp => Some(Key::Forward),
                    KeyCode::KeyS | KeyCode::ArrowDown => Some(Key::Back),
                    KeyCode::KeyA | KeyCode::ArrowLeft => Some(Key::Left),
                    KeyCode::KeyD | KeyCode::ArrowRight => Some(Key::Right),
                    KeyCode::KeyQ => Some(Key::TurnLeft),
                    KeyCode::KeyE => Some(Key::TurnRight),
                    KeyCode::PageUp => Some(Key::LookUp),
                    KeyCode::PageDown => Some(Key::LookDown),
                    KeyCode::ShiftLeft | KeyCode::ShiftRight => Some(Key::Run),
                    _ => None,
                };
                if let Some(k) = k {
                    g.key(k, down);
                    return;
                }
                if !down {
                    return;
                }
                let a = match c {
                    KeyCode::Tab | KeyCode::Escape => Some(Action::ToggleMenu),
                    KeyCode::Space => Some(Action::QuickCompare),
                    KeyCode::KeyV => Some(Action::CycleView),
                    KeyCode::KeyC => Some(Action::CycleLayers),
                    KeyCode::KeyM => Some(Action::ToggleMotion),
                    KeyCode::KeyF => Some(Action::ToggleFinish),
                    KeyCode::BracketRight | KeyCode::Equal => Some(Action::CycleRes(1)),
                    KeyCode::BracketLeft | KeyCode::Minus => Some(Action::CycleRes(-1)),
                    KeyCode::KeyG => Some(Action::CycleQuality),
                    KeyCode::KeyO | KeyCode::F3 => Some(Action::ToggleOverlay),
                    KeyCode::KeyN => Some(Action::NextViewpoint),
                    KeyCode::KeyR => Some(Action::Reset),
                    KeyCode::KeyP => Some(Action::TogglePause),
                    KeyCode::KeyL => Some(Action::CycleFrameCap),
                    _ => None,
                };
                if let Some(a) = a {
                    g.act(a);
                }
            }
            // Android game-controller buttons arrive as native key codes
            PhysicalKey::Unidentified(NativeKeyCode::Android(code)) => {
                match code {
                    102 => g.key(Key::TurnLeft, down),  // L1
                    103 => g.key(Key::TurnRight, down), // R1
                    104 => g.key(Key::LookDown, down),  // L2
                    105 => g.key(Key::LookUp, down),    // R2
                    _ if down => {
                        let a = match code {
                            96 => Some(Action::QuickCompare),   // A
                            97 => Some(Action::CloseMenu),      // B
                            99 => Some(Action::NextViewpoint),  // X
                            100 => Some(Action::CycleView),     // Y
                            108 => Some(Action::ToggleMenu),    // Start
                            109 => Some(Action::ToggleOverlay), // Select
                            _ => None,
                        };
                        if let Some(a) = a {
                            g.act(a);
                        }
                    }
                    _ => {}
                }
            }
            _ => {}
        }
    }
}

impl Default for App {
    fn default() -> Self {
        Self::new()
    }
}

impl ApplicationHandler for App {
    fn resumed(&mut self, el: &ActiveEventLoop) {
        if self.window.is_none() {
            let attrs = Window::default_attributes().with_title("The Unwritten Path - Living Painting").with_inner_size(winit::dpi::LogicalSize::new(1280.0, 720.0));
            match el.create_window(attrs) {
                Ok(w) => self.window = Some(Arc::new(w)),
                Err(e) => {
                    log::error!("window creation failed: {e}");
                    el.exit();
                    return;
                }
            }
        }
        let window = self.window.clone().unwrap();
        if self.gfx.is_none() {
            let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_with_display_handle_from_env(Box::new(el.owned_display_handle())));
            let surface = match instance.create_surface(window.clone()) {
                Ok(s) => s,
                Err(e) => {
                    log::error!("surface creation failed: {e}");
                    return;
                }
            };
            let adapter = match pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
                power_preference: wgpu::PowerPreference::HighPerformance,
                force_fallback_adapter: false,
                compatible_surface: Some(&surface),
                apply_limit_buckets: false,
            })) {
                Ok(a) => a,
                Err(e) => {
                    log::error!("no adapter: {e}");
                    el.exit();
                    return;
                }
            };
            let info = adapter.get_info();
            log::info!("adapter: {} ({:?})", info.name, info.backend);
            let features = Renderer::required_features(&adapter);
            let limits = wgpu::Limits::downlevel_webgl2_defaults().using_resolution(adapter.limits());
            let (device, queue) = match pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
                label: Some("device"),
                required_features: features,
                required_limits: limits,
                ..Default::default()
            })) {
                Ok(d) => d,
                Err(e) => {
                    log::error!("device request failed: {e}");
                    el.exit();
                    return;
                }
            };
            device.on_uncaptured_error(Arc::new(|e| log::error!("wgpu error: {e}")));
            let caps = surface.get_capabilities(&adapter);
            let format = caps.formats.iter().copied().find(|f| f.remove_srgb_suffix() == *f).unwrap_or(caps.formats[0]);
            let renderer = Renderer::new(&device, &queue, &info, format, &self.game.world);
            self.game.has_gpu_timer = renderer.has_gpu_timer();
            self.game.backend = format!("{} {}", renderer.backend, renderer.adapter_name);
            self.game.total_strokes = renderer.total_strokes;
            let size = window.inner_size();
            let mut config = surface.get_default_config(&adapter, size.width.max(1), size.height.max(1)).expect("surface unsupported by adapter");
            config.format = format;
            config.present_mode = wgpu::PresentMode::Fifo;
            config.desired_maximum_frame_latency = 2;
            self.surface = Some((surface, config));
            self.gfx = Some(Gfx { instance, device, queue, renderer, format });
        } else if self.surface.is_none() {
            // resumed after suspension: the native window is new, the device survives
            let gfx = self.gfx.as_ref().unwrap();
            match gfx.instance.create_surface(window.clone()) {
                Ok(surface) => {
                    let size = window.inner_size();
                    let config = wgpu::SurfaceConfiguration {
                        usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
                        format: gfx.format,
                        width: size.width.max(1),
                        height: size.height.max(1),
                        present_mode: wgpu::PresentMode::Fifo,
                        desired_maximum_frame_latency: 2,
                        alpha_mode: wgpu::CompositeAlphaMode::Auto,
                        view_formats: vec![],
                        color_space: Default::default(),
                    };
                    self.surface = Some((surface, config));
                }
                Err(e) => log::error!("surface re-creation failed: {e}"),
            }
        }
        self.configure();
        self.last = Instant::now();
        el.set_control_flow(ControlFlow::Poll);
        window.request_redraw();
    }

    fn suspended(&mut self, _el: &ActiveEventLoop) {
        // Android destroys the native window: drop the surface, keep the device
        self.surface = None;
        self.game.clear_input();
    }

    fn window_event(&mut self, el: &ActiveEventLoop, _id: WindowId, event: WindowEvent) {
        match event {
            WindowEvent::CloseRequested => el.exit(),
            WindowEvent::Resized(_) => self.configure(),
            WindowEvent::RedrawRequested => self.frame(),
            WindowEvent::Focused(false) => self.game.clear_input(),
            WindowEvent::KeyboardInput { event, .. } => {
                if !event.repeat || event.state == ElementState::Released {
                    self.keyboard(event.physical_key, event.state == ElementState::Pressed);
                }
            }
            WindowEvent::CursorMoved { position, .. } => {
                let p = Vec2::new(position.x as f32, position.y as f32);
                self.cursor = Some(p);
                self.game.mouse_move(p);
            }
            WindowEvent::MouseInput { state, button: MouseButton::Left, .. } => {
                self.game.mouse_button(state == ElementState::Pressed, self.cursor);
            }
            WindowEvent::Touch(t) => {
                let p = Vec2::new(t.location.x as f32, t.location.y as f32);
                let phase = match t.phase {
                    winit::event::TouchPhase::Started => TouchPhase::Start,
                    winit::event::TouchPhase::Moved => TouchPhase::Move,
                    winit::event::TouchPhase::Ended | winit::event::TouchPhase::Cancelled => TouchPhase::End,
                };
                self.game.touch(t.id, phase, p);
            }
            _ => {}
        }
    }

    fn about_to_wait(&mut self, el: &ActiveEventLoop) {
        let (Some(w), Some(_)) = (&self.window, &self.surface) else { return };
        let cap = FRAME_CAPS[self.game.frame_cap].0;
        if cap > 0 {
            let next = self.last_present + Duration::from_secs_f32(1.0 / cap as f32 - 0.0015);
            if Instant::now() < next {
                el.set_control_flow(ControlFlow::WaitUntil(next));
                return;
            }
        }
        el.set_control_flow(ControlFlow::Poll);
        w.request_redraw();
    }
}
