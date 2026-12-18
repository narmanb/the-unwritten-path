//! Platform-independent game state: walker, input, settings panel, overlay.

use crate::render::{Camera, FrameStats, Settings, View, ANIM_LEVELS, ANIM_NAMES, CLOUD_NAMES, QUALITY_NAMES, RES_PRESETS};
use crate::ui::UiBuilder;
use crate::world::{smoothstep, World, EYE_HEIGHT};
use glam::{Vec2, Vec3};
use std::collections::{HashMap, HashSet, VecDeque};
use std::sync::Arc;

pub struct Viewpoint {
    pub name: &'static str,
    pub x: f32,
    pub z: f32,
    pub yaw: f32,
    pub pitch: f32,
}

pub fn yaw_to(dx: f32, dz: f32) -> f32 {
    dx.atan2(-dz)
}

pub fn viewpoints() -> Vec<Viewpoint> {
    vec![
        Viewpoint { name: "Start of the path", x: 6.6, z: 58.0, yaw: yaw_to(-0.35, -1.0), pitch: -0.06 },
        Viewpoint { name: "Near ground", x: -2.6, z: 35.0, yaw: yaw_to(-0.5, -1.0), pitch: -0.62 },
        Viewpoint { name: "Foliage (hero tree)", x: -5.4, z: 29.4, yaw: yaw_to(-4.6, 2.6), pitch: 0.12 },
        Viewpoint { name: "Lake", x: 15.5, z: 1.0, yaw: yaw_to(1.0, -0.15), pitch: -0.1 },
        Viewpoint { name: "Impossible arch", x: 3.4, z: -33.5, yaw: yaw_to(-0.18, -1.0), pitch: 0.1 },
        Viewpoint { name: "Monolith & castle", x: -12.0, z: -2.0, yaw: -0.42, pitch: 0.1 },
        Viewpoint { name: "Floating island", x: 14.0, z: -24.0, yaw: 0.965, pitch: 0.3 },
        Viewpoint { name: "Horizon", x: 30.0, z: 30.0, yaw: 1.75, pitch: 0.02 },
        Viewpoint { name: "Cliff", x: -6.0, z: 31.0, yaw: yaw_to(-23.0, -8.0), pitch: 0.14 },
        Viewpoint { name: "Castle gate", x: -12.4, z: -59.0, yaw: yaw_to(-0.1, -1.0), pitch: 0.22 },
        Viewpoint { name: "Courtyard", x: -14.0, z: -74.0, yaw: yaw_to(0.1, -1.0), pitch: 0.24 },
        Viewpoint { name: "Rockies valley", x: -88.0, z: -420.0, yaw: yaw_to(0.0, -1.0), pitch: 0.08 },
        Viewpoint { name: "Alpine lake", x: -60.0, z: -710.0, yaw: yaw_to(-0.1, -1.0), pitch: 0.06 },
        Viewpoint { name: "Canyon", x: -228.0, z: -660.0, yaw: yaw_to(-0.45, -0.89), pitch: 0.16 },
        Viewpoint { name: "Paramo lagoon", x: 655.0, z: 140.0, yaw: yaw_to(1.0, -0.12), pitch: -0.08 },
        Viewpoint { name: "Volcano view", x: 700.0, z: 250.0, yaw: yaw_to(0.91, -0.41), pitch: 0.08 },
        Viewpoint { name: "Forest", x: -380.0, z: 120.0, yaw: yaw_to(-0.6, 0.8), pitch: 0.0 },
    ]
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Hash)]
pub enum Key {
    Forward,
    Back,
    Left,
    Right,
    TurnLeft,
    TurnRight,
    LookUp,
    LookDown,
    Run,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Action {
    ToggleMenu,
    QuickCompare,
    CycleView,
    CycleLayers,
    ToggleMotion,
    ToggleFinish,
    CycleRes(i32),
    CycleQuality,
    ToggleOverlay,
    ToggleFps,
    ToggleHideHud,
    NextViewpoint,
    Reset,
    TogglePause,
    ToggleImmersive,
    CycleFrameCap,
    CloseMenu,
    CycleAnim(usize),
    ToggleNear,
    CycleCloudCover,
}

#[derive(Clone, Copy, PartialEq)]
enum TouchRole {
    Move(Vec2),
    Look,
    Button,
}

struct TouchState {
    role: TouchRole,
    last: Vec2,
}

pub struct Button {
    pub rect: [f32; 4],
    pub action: Action,
}

/// how long hidden buttons stay up after the corner is tapped (s)
const HUD_SHOW_SECS: f32 = 5.0;

pub const FRAME_CAPS: [(u32, &str); 3] = [(60, "60 FPS"), (30, "30 FPS"), (0, "Display rate")];

pub struct Game {
    pub world: Arc<World>,
    pub settings: Settings,
    pub cam: Camera,
    pub time: f32,
    pub paused: bool,
    pub menu_open: bool,
    pub immersive: bool,
    pub frame_cap: usize,
    pub viewpoint: usize,
    pub safe: [f32; 4],
    keys: HashSet<Key>,
    touches: HashMap<u64, TouchState>,
    stick: Vec2,
    pad_stick: Vec2,
    pad_seen: f32,
    look_delta: Vec2,
    mouse_down: bool,
    mouse_last: Option<Vec2>,
    pub buttons: Vec<Button>,
    frame_ms: VecDeque<f32>,
    pub last_stats: FrameStats,
    pub gpu_ms: Option<[f32; 3]>,
    pub has_gpu_timer: bool,
    pub backend: String,
    pub total_strokes: usize,
    pub screen: Vec2,
    pub toast: Option<(String, f32)>,
    /// with "Hide buttons" on: seconds the buttons stay up after a corner tap
    hud_timer: f32,
}

impl Game {
    pub fn new(world: Arc<World>) -> Self {
        let mut g = Self {
            world,
            settings: Settings::default(),
            cam: Camera { pos: Vec3::ZERO, yaw: 0.0, pitch: 0.0, fov_y: 62f32.to_radians() },
            time: 0.0,
            paused: false,
            menu_open: false,
            immersive: true,
            frame_cap: 0,
            viewpoint: 0,
            safe: [0.0; 4],
            keys: HashSet::new(),
            touches: HashMap::new(),
            stick: Vec2::ZERO,
            pad_stick: Vec2::ZERO,
            pad_seen: 0.0,
            look_delta: Vec2::ZERO,
            mouse_down: false,
            mouse_last: None,
            buttons: Vec::new(),
            frame_ms: VecDeque::new(),
            last_stats: FrameStats::default(),
            gpu_ms: None,
            has_gpu_timer: false,
            backend: String::new(),
            total_strokes: 0,
            screen: Vec2::new(1280.0, 720.0),
            toast: None,
            hud_timer: 0.0,
        };
        g.go_to_viewpoint(0);
        g
    }

    pub fn tick(&self) -> f32 {
        (self.time * 10.0).floor()
    }

    pub fn go_to_viewpoint(&mut self, i: usize) {
        let vps = viewpoints();
        let v = &vps[i % vps.len()];
        self.viewpoint = i % vps.len();
        let h = self.world.height(v.x, v.z);
        self.cam.pos = Vec3::new(v.x, h.max(0.0) + EYE_HEIGHT, v.z);
        self.cam.yaw = v.yaw;
        self.cam.pitch = v.pitch;
    }

    pub fn clear_input(&mut self) {
        self.keys.clear();
        self.touches.clear();
        self.stick = Vec2::ZERO;
        self.pad_stick = Vec2::ZERO;
        self.mouse_down = false;
        self.mouse_last = None;
    }

    pub fn key(&mut self, k: Key, down: bool) {
        if down {
            self.keys.insert(k);
        } else {
            self.keys.remove(&k);
        }
    }

    pub fn act(&mut self, a: Action) {
        let s = &mut self.settings;
        let msg: String = match a {
            Action::ToggleMenu => {
                self.menu_open = !self.menu_open;
                return;
            }
            Action::CloseMenu => {
                self.menu_open = false;
                return;
            }
            Action::QuickCompare => {
                s.view = if s.view == View::Underpainting { View::Painting } else { View::Underpainting };
                s.view.name().to_string()
            }
            Action::CycleView => {
                let i = View::ALL.iter().position(|v| *v == s.view).unwrap_or(0);
                s.view = View::ALL[(i + 1) % View::ALL.len()];
                s.view.name().to_string()
            }
            Action::CycleLayers => {
                s.layers = match s.layers {
                    3 => 1,
                    1 => 2,
                    _ => 3,
                };
                layer_name(s.layers).to_string()
            }
            Action::ToggleMotion => {
                s.motion = !s.motion;
                format!("Pigment motion {}", on_off(s.motion))
            }
            Action::ToggleFinish => {
                s.finishing = !s.finishing;
                format!("Finishing {}", on_off(s.finishing))
            }
            Action::CycleRes(d) => {
                s.res_index = ((s.res_index as i32 + d).rem_euclid(RES_PRESETS.len() as i32)) as usize;
                format!("Resolution {}p", RES_PRESETS[s.res_index])
            }
            Action::CycleQuality => {
                s.quality = (s.quality + 1) % 3;
                format!("Quality {}", QUALITY_NAMES[s.quality])
            }
            Action::ToggleOverlay => {
                s.overlay = !s.overlay;
                return;
            }
            Action::ToggleHideHud => {
                s.hide_hud = !s.hide_hud;
                self.hud_timer = HUD_SHOW_SECS;
                if s.hide_hud { "Buttons hide: tap the top-right corner to show them".to_string() } else { "Buttons always shown".to_string() }
            }
            Action::ToggleFps => {
                s.show_fps = !s.show_fps;
                return;
            }
            Action::NextViewpoint => {
                self.go_to_viewpoint(self.viewpoint + 1);
                viewpoints()[self.viewpoint].name.to_string()
            }
            Action::Reset => {
                self.go_to_viewpoint(0);
                "Reset".to_string()
            }
            Action::TogglePause => {
                self.paused = !self.paused;
                if self.paused { "Paused".into() } else { "Resumed".into() }
            }
            Action::ToggleImmersive => {
                self.immersive = !self.immersive;
                format!("Immersive {}", on_off(self.immersive))
            }
            Action::CycleAnim(k) => {
                s.anim[k] = (s.anim[k] + 1) % ANIM_LEVELS.len();
                if !s.motion && s.anim[k] > 0 {
                    s.motion = true;
                }
                format!("{} {}", ANIM_NAMES[k], anim_label(s.anim[k]))
            }
            Action::CycleCloudCover => {
                s.cloud_cover = (s.cloud_cover + 1) % CLOUD_NAMES.len();
                format!("Clouds: {}", CLOUD_NAMES[s.cloud_cover])
            }
            Action::ToggleNear => {
                s.near_detail = !s.near_detail;
                format!("Near detail {}", on_off(s.near_detail))
            }
            Action::CycleFrameCap => {
                self.frame_cap = (self.frame_cap + 1) % FRAME_CAPS.len();
                format!("Frame cap {}", FRAME_CAPS[self.frame_cap].1)
            }
        };
        self.toast = Some((msg, 1.6));
    }

    fn hit_button(&self, p: Vec2) -> Option<Action> {
        self.buttons
            .iter()
            .find(|b| p.x >= b.rect[0] && p.y >= b.rect[1] && p.x <= b.rect[0] + b.rect[2] && p.y <= b.rect[1] + b.rect[3])
            .map(|b| b.action)
    }

    /// true when the buttons are hidden (the "Hide buttons" option)
    fn hud_hidden(&self) -> bool {
        self.settings.hide_hud && !self.menu_open && self.hud_timer <= 0.0
    }

    /// the corner that brings hidden buttons back
    fn in_hud_corner(&self, p: Vec2) -> bool {
        let [_, st, sr, _] = self.safe;
        p.x > self.screen.x - sr - self.screen.x * 0.22 && p.y < st + self.screen.y * 0.2
    }

    /// a tap while the buttons are hidden: the corner shows them (and the tap
    /// is used up); anywhere else it is an ordinary touch
    fn reveal_hud(&mut self, p: Vec2) -> bool {
        if self.hud_hidden() && self.in_hud_corner(p) {
            self.hud_timer = HUD_SHOW_SECS;
            return true;
        }
        if self.settings.hide_hud && self.hud_timer > 0.0 {
            // any use of the buttons keeps them up a while longer
            self.hud_timer = HUD_SHOW_SECS;
        }
        false
    }

    pub fn touch(&mut self, id: u64, phase: TouchPhase, p: Vec2) {
        match phase {
            TouchPhase::Start => {
                if self.reveal_hud(p) {
                    self.touches.insert(id, TouchState { role: TouchRole::Button, last: p });
                    return;
                }
                if let Some(a) = self.hit_button(p) {
                    self.act(a);
                    self.touches.insert(id, TouchState { role: TouchRole::Button, last: p });
                    return;
                }
                if self.menu_open {
                    // tapping outside the panel closes it
                    self.menu_open = false;
                    self.touches.insert(id, TouchState { role: TouchRole::Button, last: p });
                    return;
                }
                let role = if p.x < self.screen.x * 0.42 && p.y > self.screen.y * 0.3 { TouchRole::Move(p) } else { TouchRole::Look };
                self.touches.insert(id, TouchState { role, last: p });
            }
            TouchPhase::Move => {
                if let Some(t) = self.touches.get_mut(&id) {
                    match t.role {
                        TouchRole::Look => self.look_delta += p - t.last,
                        TouchRole::Move(origin) => {
                            let r = self.screen.y * 0.13;
                            let v = (p - origin) / r;
                            self.stick = if v.length() > 1.0 { v.normalize() } else { v };
                        }
                        TouchRole::Button => {}
                    }
                    t.last = p;
                } else if p.x.abs() <= 1.05 && p.y.abs() <= 1.05 {
                    // Android joystick motion arrives through winit as a touch
                    // move with axis values in -1..1 and no start event.
                    self.pad_stick = Vec2::new(p.x, p.y);
                    self.pad_seen = 0.5;
                }
            }
            TouchPhase::End => {
                if let Some(t) = self.touches.remove(&id) {
                    if let TouchRole::Move(_) = t.role {
                        self.stick = Vec2::ZERO;
                    }
                }
            }
        }
    }

    pub fn mouse_button(&mut self, down: bool, p: Option<Vec2>) {
        if down {
            if let Some(p) = p {
                if self.reveal_hud(p) {
                    return;
                }
                if let Some(a) = self.hit_button(p) {
                    self.act(a);
                    return;
                }
                if self.menu_open {
                    self.menu_open = false;
                    return;
                }
            }
        }
        self.mouse_down = down;
    }

    pub fn mouse_move(&mut self, p: Vec2) {
        if self.mouse_down {
            if let Some(l) = self.mouse_last {
                self.look_delta += p - l;
            }
        }
        self.mouse_last = Some(p);
    }

    pub fn update(&mut self, dt: f32) {
        if self.hud_timer > 0.0 && !self.menu_open {
            self.hud_timer -= dt;
        }
        let dt = dt.clamp(0.0, 0.1);
        if let Some((_, t)) = &mut self.toast {
            *t -= dt;
            if *t <= 0.0 {
                self.toast = None;
            }
        }
        self.pad_seen -= dt;
        if self.pad_seen < 0.0 {
            self.pad_stick = Vec2::ZERO;
        }
        if !self.paused {
            self.time += dt;
        }
        // look
        let sens = 3.2 / self.screen.y.max(1.0);
        self.cam.yaw += self.look_delta.x * sens;
        self.cam.pitch -= self.look_delta.y * sens;
        self.look_delta = Vec2::ZERO;
        let turn = (self.keys.contains(&Key::TurnRight) as i32 - self.keys.contains(&Key::TurnLeft) as i32) as f32;
        let tilt = (self.keys.contains(&Key::LookUp) as i32 - self.keys.contains(&Key::LookDown) as i32) as f32;
        self.cam.yaw += turn * 1.8 * dt;
        self.cam.pitch += tilt * 1.2 * dt;
        self.cam.pitch = self.cam.pitch.clamp(-1.35, 1.35);
        if self.paused {
            return;
        }
        // move
        let mut mv = Vec2::new(
            (self.keys.contains(&Key::Right) as i32 - self.keys.contains(&Key::Left) as i32) as f32,
            (self.keys.contains(&Key::Forward) as i32 - self.keys.contains(&Key::Back) as i32) as f32,
        );
        mv += Vec2::new(self.stick.x, -self.stick.y);
        let pad = if self.pad_stick.length() > 0.18 { self.pad_stick } else { Vec2::ZERO };
        mv += Vec2::new(pad.x, -pad.y);
        if mv.length() > 1.0 {
            mv = mv.normalize();
        }
        // walk at 5 m/s; push the stick all the way out (or hold Shift) to run
        let push = mv.length();
        let run = if self.keys.contains(&Key::Run) { 1.0 } else { smoothstep(0.88, 0.99, push) };
        let speed = 5.0 + 5.0 * run;
        let f = Vec3::new(self.cam.yaw.sin(), 0.0, -self.cam.yaw.cos());
        let r = Vec3::new(-f.z, 0.0, f.x);
        let mut p = self.cam.pos + (f * mv.y + r * mv.x) * speed * dt;
        p = self.world.walk_step(self.cam.pos, p, 0.45);
        let ground = self.world.height(p.x, p.z).max(-0.2) + EYE_HEIGHT;
        let k = 1.0 - (-dt * 14.0).exp();
        p.y = p.y + (ground - p.y) * k;
        self.cam.pos = p;
    }

    pub fn record_frame(&mut self, ms: f32) {
        self.frame_ms.push_back(ms);
        while self.frame_ms.len() > 240 {
            self.frame_ms.pop_front();
        }
    }

    pub fn frame_summary(&self) -> (f32, f32, f32) {
        if self.frame_ms.is_empty() {
            return (0.0, 0.0, 0.0);
        }
        let avg = self.frame_ms.iter().sum::<f32>() / self.frame_ms.len() as f32;
        let mut v: Vec<f32> = self.frame_ms.iter().copied().collect();
        v.sort_by(|a, b| a.partial_cmp(b).unwrap());
        let p95 = v[((v.len() as f32 * 0.95) as usize).min(v.len() - 1)];
        (1000.0 / avg.max(0.001), avg, p95)
    }

    /// Lay out the interface for this frame (native resolution, safe-area aware).
    pub fn build_ui(&mut self) -> Vec<crate::ui::UiVertex> {
        let mut ui = UiBuilder::default();
        self.buttons.clear();
        let (w, h) = (self.screen.x, self.screen.y);
        let [sl, st, sr, _sb] = self.safe;
        let bh = (h * 0.105).max(56.0);
        let scale = (bh * 0.36 / 7.0).floor().max(2.0);
        let pad = bh * 0.22;
        let text_c = [1.0, 0.97, 0.9, 1.0];
        let panel = [0.08, 0.07, 0.12, 0.72];

        // top-right: settings and quick compare
        let bw = bh * 3.0;
        let x0 = w - sr - pad - bw;
        let y0 = st + pad;
        let hidden = self.hud_hidden();
        if hidden {
            // only a faint corner mark says where the buttons are
            let m = bh * 0.32;
            ui.rect(w - sr - pad - m, y0, m, m * 0.22, [1.0, 0.97, 0.9, 0.28]);
            ui.rect(w - sr - pad - m * 0.22, y0, m * 0.22, m, [1.0, 0.97, 0.9, 0.28]);
        }
        if !hidden {
            self.add_button(&mut ui, [x0, y0, bw, bh], "Settings", Action::ToggleMenu, panel, text_c, scale);
            let label = if self.settings.view == View::Underpainting { "Show strokes" } else { "Underpaint" };
            self.add_button(&mut ui, [x0 - pad - bw, y0, bw, bh], label, Action::QuickCompare, panel, text_c, scale);

            // animation strength buttons, stacked under Settings (hidden while the menu is open)
            if !self.menu_open {
                let ah = bh * 0.8;
                let ag = pad * 0.45;
                for k in 0..ANIM_NAMES.len() {
                    let label = format!("{} {}", ANIM_NAMES[k], anim_label(self.settings.anim[k]));
                    let y = y0 + bh + pad + k as f32 * (ah + ag);
                    self.add_button(&mut ui, [x0, y, bw, ah], &label, Action::CycleAnim(k), panel, text_c, scale);
                }
            }
        }

        if self.settings.show_fps && !self.settings.overlay {
            // just the frame rate, small, in the top-left corner
            let (fps, _, _) = self.frame_summary();
            let l = format!("{fps:.0} FPS");
            let ts = (scale * 0.8).floor().max(2.0);
            let lw = UiBuilder::text_width(&l, ts) + 6.0 * ts;
            ui.rect(sl + pad * 0.5, st + pad * 0.5, lw, 11.0 * ts, [0.0, 0.0, 0.0, 0.55]);
            ui.text(sl + pad * 0.5 + 3.0 * ts, st + pad * 0.5 + 2.0 * ts, &l, ts, text_c);
        }

        if self.settings.overlay {
            let (fps, avg, p95) = self.frame_summary();
            let s = &self.last_stats;
            let mut lines = vec![
                format!("{:.1} FPS  frame {:.1} ms  p95 {:.1} ms (CPU frame interval)", fps, avg, p95),
                match (self.has_gpu_timer, self.gpu_ms) {
                    (true, Some(g)) => format!("GPU timestamps: scene {:.2}  strokes {:.2}  post+ui {:.2} ms", g[0], g[1], g[2]),
                    (true, None) => "GPU timestamps: waiting".to_string(),
                    _ => "GPU timestamps: not supported on this adapter".to_string(),
                },
                format!(
                    "Internal {}x{} ({}p) -> {}x{}  Quality {}",
                    s.internal.0, s.internal.1, RES_PRESETS[self.settings.res_index], w as u32, h as u32, QUALITY_NAMES[self.settings.quality]
                ),
                format!("{}  strokes submitted {} of {}  draws {}", self.backend, s.strokes_submitted, self.total_strokes, s.draw_calls),
                format!("{}  pos {:.1} {:.1} {:.1}", self.settings.view.name(), self.cam.pos.x, self.cam.pos.y, self.cam.pos.z),
            ];
            if self.paused {
                lines.push("PAUSED".into());
            }
            let ts = (scale * 0.7).floor().max(2.0);
            let lh = 9.0 * ts;
            let ow = lines.iter().map(|l| UiBuilder::text_width(l, ts)).fold(0.0, f32::max) + 2.0 * ts * 3.0;
            ui.rect(sl + pad * 0.5, st + pad * 0.5, ow, lh * lines.len() as f32 + 4.0 * ts, [0.0, 0.0, 0.0, 0.55]);
            for (i, l) in lines.iter().enumerate() {
                ui.text(sl + pad * 0.5 + 3.0 * ts, st + pad * 0.5 + 2.0 * ts + lh * i as f32, l, ts, text_c);
            }
        }

        if self.menu_open {
            let rows: Vec<(String, Action)> = vec![
                (format!("View: {}", self.settings.view.name()), Action::CycleView),
                (format!("Strokes: {}", layer_name(self.settings.layers)), Action::CycleLayers),
                (format!("Pigment motion: {}", on_off(self.settings.motion)), Action::ToggleMotion),
                (format!("Finishing: {}", on_off(self.settings.finishing)), Action::ToggleFinish),
                (format!("Near detail: {}", on_off(self.settings.near_detail)), Action::ToggleNear),
                (format!("Cloud cover: {}", CLOUD_NAMES[self.settings.cloud_cover]), Action::CycleCloudCover),
                (format!("Resolution: {}p", RES_PRESETS[self.settings.res_index]), Action::CycleRes(1)),
                (format!("Quality: {}", QUALITY_NAMES[self.settings.quality]), Action::CycleQuality),
                (format!("FPS counter: {}", on_off(self.settings.show_fps)), Action::ToggleFps),
                (format!("Hide buttons: {}", on_off(self.settings.hide_hud)), Action::ToggleHideHud),
                (format!("Timing overlay: {}", on_off(self.settings.overlay)), Action::ToggleOverlay),
                (format!("Frame cap: {}", FRAME_CAPS[self.frame_cap].1), Action::CycleFrameCap),
                (format!("Viewpoint: {}", viewpoints()[self.viewpoint].name), Action::NextViewpoint),
                ("Reset position".to_string(), Action::Reset),
                (format!("Pause: {}", on_off(self.paused)), Action::TogglePause),
                (format!("Immersive: {}", on_off(self.immersive)), Action::ToggleImmersive),
            ];
            // the panel always fits on screen: rows shrink to the height
            // left under the top buttons, and a third column opens up on
            // short, wide screens rather than squashing the rows too far
            let usable_w = w - sl - sr;
            let py = y0 + bh + pad;
            let avail_h = (h - _sb - pad - py).max(bh);
            let fit = |cols: usize| (avail_h / rows.len().div_ceil(cols) as f32 / 1.12).min(bh * 0.92);
            let mut cols = 2;
            if fit(2) < bh * 0.7 && (usable_w - pad * 4.0) / 3.0 >= bh * 4.6 {
                cols = 3;
            }
            let per_col = rows.len().div_ceil(cols);
            let rh = fit(cols);
            let gap = rh * 0.12;
            let row_scale = scale.min((rh * 0.5 / 7.0).floor()).max(2.0);
            let cw = ((usable_w - pad * (cols as f32 + 1.0)) / cols as f32).min(bh * 6.5);
            let total_w = cw * cols as f32 + pad * (cols as f32 - 1.0);
            let px = sl + (usable_w - total_w) * 0.5;
            let total_h = per_col as f32 * (rh + gap);
            ui.rect(px - pad * 0.5, py - pad * 0.5, total_w + pad, total_h + pad, [0.05, 0.04, 0.08, 0.6]);
            for (i, (label, a)) in rows.into_iter().enumerate() {
                let c = i / per_col;
                let r = i % per_col;
                let rect = [px + c as f32 * (cw + pad), py + r as f32 * (rh + gap), cw, rh];
                self.add_button(&mut ui, rect, &label, a, [0.16, 0.13, 0.22, 0.9], text_c, row_scale);
            }
        } else if self.touches.values().any(|t| matches!(t.role, TouchRole::Move(_))) {
            // draw the movement stick under the thumb
            for t in self.touches.values() {
                if let TouchRole::Move(o) = t.role {
                    let r = h * 0.13;
                    ring(&mut ui, o, r, [1.0, 1.0, 1.0, 0.25]);
                    let k = o + Vec2::new(self.stick.x, self.stick.y) * r;
                    ui.rect(k.x - r * 0.25, k.y - r * 0.25, r * 0.5, r * 0.5, [1.0, 0.95, 0.85, 0.35]);
                }
            }
        }

        if let Some((msg, t)) = &self.toast {
            let a = t.min(1.0);
            let tw = UiBuilder::text_width(msg, scale);
            let x = (w - tw) * 0.5;
            let y = h - _sb - pad - bh;
            ui.rect(x - pad, y, tw + 2.0 * pad, bh * 0.8, [0.05, 0.04, 0.08, 0.6 * a]);
            ui.text(x, y + (bh * 0.8 - 7.0 * scale) * 0.5, msg, scale, [1.0, 0.97, 0.9, a]);
        }
        ui.verts
    }

    #[allow(clippy::too_many_arguments)]
    fn add_button(&mut self, ui: &mut UiBuilder, rect: [f32; 4], label: &str, a: Action, bg: [f32; 4], fg: [f32; 4], scale: f32) {
        ui.rect(rect[0], rect[1], rect[2], rect[3], bg);
        ui.rect(rect[0], rect[1] + rect[3] - 3.0, rect[2], 3.0, [0.95, 0.72, 0.35, 0.8]);
        let mut s = scale;
        while s > 1.0 && UiBuilder::text_width(label, s) > rect[2] - 2.0 * s * 3.0 {
            s -= 1.0;
        }
        let tw = UiBuilder::text_width(label, s);
        ui.text(rect[0] + (rect[2] - tw) * 0.5, rect[1] + (rect[3] - 7.0 * s) * 0.5, label, s, fg);
        self.buttons.push(Button { rect, action: a });
    }
}

fn ring(ui: &mut UiBuilder, c: Vec2, r: f32, col: [f32; 4]) {
    let n = 28;
    for i in 0..n {
        let a = i as f32 / n as f32 * std::f32::consts::TAU;
        let p = c + Vec2::new(a.cos(), a.sin()) * r;
        ui.rect(p.x - 3.0, p.y - 3.0, 6.0, 6.0, col);
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum TouchPhase {
    Start,
    Move,
    End,
}

pub fn anim_label(i: usize) -> String {
    let v = ANIM_LEVELS[i.min(ANIM_LEVELS.len() - 1)];
    if v == 0.0 {
        "off".to_string()
    } else if v.fract() == 0.0 {
        format!("{}x", v as u32)
    } else {
        format!("{v}x")
    }
}

pub fn on_off(b: bool) -> &'static str {
    if b { "On" } else { "Off" }
}

pub fn layer_name(l: u32) -> &'static str {
    match l {
        1 => "Coarse only",
        2 => "Fine only",
        _ => "Coarse + fine",
    }
}
