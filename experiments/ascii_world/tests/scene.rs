//! Deterministic checks of the scene data and the WGSL shaders.

use glam::Vec3;
use ascii_world::world::*;

fn validate(name: &str, parts: &[&str]) {
    let src: String = parts.concat();
    let module = naga::front::wgsl::parse_str(&src).unwrap_or_else(|e| panic!("{name}: {}", e.emit_to_string(&src)));
    let mut v = naga::valid::Validator::new(naga::valid::ValidationFlags::all(), naga::valid::Capabilities::empty());
    v.validate(&module).unwrap_or_else(|e| panic!("{name}: {e:?}"));
}

#[test]
fn shaders_validate() {
    let common = include_str!("../shaders/common.wgsl");
    let scene = include_str!("../shaders/scene.wgsl");
    validate("facts", &[common, scene]);
    validate("ascii", &[common, scene, include_str!("../shaders/ascii.wgsl")]);
    validate("present", &[include_str!("../shaders/present.wgsl")]);
    validate("ui", &[include_str!("../shaders/ui.wgsl")]);
}

#[test]
fn world_is_sane_and_deterministic() {
    let w = World::build();
    // the lake is below the water line, the path start is dry
    assert!(w.terrain.height(LAKE_CENTER.x, LAKE_CENTER.y) < WATER_Y - 1.0);
    assert!(w.terrain.height(6.6, 58.0) > WATER_Y + 0.2);
    assert!(w.terrain.heights.iter().all(|h| h.is_finite()));
    let b = World::build();
    assert_eq!(w.terrain.heights, b.terrain.heights);
    assert_eq!(w.map.heights, b.map.heights);
}

#[test]
fn walker_collides_with_trunks_and_stays_dry() {
    let w = World::build();
    let t = &w.trees[0];
    let inside = Vec3::new(t.base.x + 0.1, t.base.y + 1.6, t.base.z);
    let out = w.collide(inside, 0.45);
    let d = ((out.x - t.base.x).powi(2) + (out.z - t.base.z).powi(2)).sqrt();
    assert!(d > t.trunk_r + 0.2, "pushed to {d}");
    let mut p = Vec3::new(LAKE_CENTER.x - 20.0, 1.6, LAKE_CENTER.y);
    for _ in 0..200 {
        p = w.walk_step(p, p + Vec3::X * 0.1, 0.45);
    }
    assert!(lake_r(p.x, p.z) > 0.85, "walked into the lake: {}", lake_r(p.x, p.z));
}

#[test]
fn walker_cannot_climb_the_cliff_face() {
    let w = World::build();
    // stand in front of the middle of the face and walk straight at it
    let (a, b) = (CLIFF_A, CLIFF_B);
    let t = (b - a).normalize();
    let side = glam::Vec2::new(-t.y, t.x);
    let start = a + t * 22.0 - side * 8.0;
    let h0 = w.terrain.height(start.x, start.y);
    let mut p = Vec3::new(start.x, h0 + 1.6, start.y);
    for _ in 0..300 {
        p.x += side.x * 0.1;
        p.z += side.y * 0.1;
        p = w.collide(p, 0.45);
    }
    let climbed = w.terrain.height(p.x, p.z) - h0;
    assert!(climbed < 4.0, "climbed {climbed} m up the cliff");
    // and the plateau behind really is high
    let top = a + t * 22.0 + side * 10.0;
    assert!(w.terrain.height(top.x, top.y) - h0 > 7.0, "no plateau behind the face");
}

/// Walk in a straight line, following the ground like the game does.
fn walk(w: &World, from: glam::Vec2, dir: glam::Vec2, steps: usize) -> Vec3 {
    let mut p = Vec3::new(from.x, w.height(from.x, from.y) + EYE_HEIGHT, from.y);
    for _ in 0..steps {
        p = w.walk_step(p, p + Vec3::new(dir.x, 0.0, dir.y) * 0.1, 0.45);
        p.y = w.height(p.x, p.z) + EYE_HEIGHT;
        assert!(p.is_finite());
    }
    p
}

#[test]
fn castle_gate_is_open_and_its_walls_are_solid() {
    let w = World::build();
    let c = w.marks.castle_c;
    // up the path and through the gatehouse into the courtyard
    let p = walk(&w, glam::Vec2::new(c.x, -58.0), glam::Vec2::new(0.0, -1.0), 260);
    assert!(p.z < c.z + 4.0, "stopped at z {} (gate at {})", p.z, c.z + 10.6);
    // the ground there is the plateau the castle stands on
    assert!((w.height(c.x, c.z + 10.6) - (c.y + 0.5)).abs() < 0.3);
    // walking at the curtain wall from outside: stopped at its face
    let q = walk(&w, glam::Vec2::new(c.x - 22.0, c.z - 2.0), glam::Vec2::new(1.0, 0.0), 150);
    assert!(q.x < c.x - 12.8, "walked through the west wall to x {}", q.x - c.x);
}

#[test]
fn home_valley_and_wider_world_agree() {
    let w = World::build();
    let mut worst = 0.0f32;
    for k in 0..360 {
        let a = (k as f32).to_radians();
        let (s, c) = a.sin_cos();
        // a point on the square at Chebyshev distance 95 (inside the blend)
        let r = 95.0 / s.abs().max(c.abs());
        let (x, z) = (c * r, s * r);
        worst = worst.max((w.terrain.height(x, z) - w.map.height(x, z)).abs());
    }
    assert!(worst < 0.6, "home and world maps differ by {worst} m at the seam");
}

#[test]
fn world_lakes_hold_their_water() {
    let w = World::build();
    for l in ascii_world::worldmap::lakes() {
        assert!(w.height(l.c.x, l.c.y) < l.level - 1.0, "lake at {:?} has no water", l.c);
        // round the edge of the reach the shader looks in, the shore (a
        // moraine where the ground dips) stands above the water
        for k in 0..72 {
            let a = (k as f32 * 5.0).to_radians();
            for d in [l.reach() - 0.5, l.reach() + 0.5, l.r * 1.24] {
                let q = l.c + glam::Vec2::new(a.cos(), a.sin()) * d;
                let h = w.map.height(q.x, q.y);
                assert!(h > l.level - 0.05, "lake at {:?} spills at {:?}: ground {h} level {}", l.c, q, l.level);
            }
        }
    }
}

#[test]
fn walker_stops_at_world_lake_shores() {
    let w = World::build();
    for l in ascii_world::worldmap::lakes() {
        // walk straight at the middle from outside the shore: stop dry
        let start = l.c + glam::Vec2::new(l.r * 1.6, 0.0);
        let p = walk(&w, start, glam::Vec2::new(-1.0, 0.0), (l.r * 1.6 * 10.0) as usize);
        assert!(w.water_depth(p.x, p.z) < 0.31, "waded {} m deep into the lake at {:?}", w.water_depth(p.x, p.z), l.c);
        // and you can always walk back out
        let q = walk(&w, glam::Vec2::new(p.x, p.z), glam::Vec2::new(1.0, 0.0), 100);
        assert!(q.x > p.x + 5.0, "stuck at the shore of the lake at {:?}", l.c);
    }
}

#[test]
fn flora_trunks_collide_and_the_world_has_an_edge() {
    let w = World::build();
    assert!(w.map.flora_count > 20_000, "{}", w.map.flora_count);
    let f = w.map.flora.iter().flatten().find(|f| f.kind == 0).expect("a conifer");
    let out = w.collide(Vec3::new(f.pos.x + 0.05, f.pos.y + EYE_HEIGHT, f.pos.z), 0.45);
    let d = glam::Vec2::new(out.x - f.pos.x, out.z - f.pos.z).length();
    assert!(d > f.trunk_r + 0.3, "pushed only {d} m from the trunk");
    // flora stays out of the home valley and off the lakes
    for f in w.map.flora.iter().flatten().step_by(37) {
        assert!(f.pos.x.abs().max(f.pos.z.abs()) > 100.0);
        for l in ascii_world::worldmap::lakes() {
            assert!(!((glam::Vec2::new(f.pos.x, f.pos.z) - l.c).length() < l.r * 0.8 && f.pos.y < l.level), "plant in a lake");
        }
    }
    let lim = ascii_world::worldmap::EXT_HALF - 120.0;
    let p = walk(&w, glam::Vec2::new(lim - 10.0, 0.0), glam::Vec2::new(1.0, 0.0), 300);
    assert!(p.x <= lim + 1e-3);
}

#[test]
fn hidden_buttons_come_back_from_the_top_right_corner() {
    use glam::Vec2;
    use ascii_world::game::{Game, TouchPhase};
    use std::sync::Arc;
    let mut g = Game::new(Arc::new(World::build()));
    g.screen = Vec2::new(1600.0, 720.0);
    g.safe = [0.0; 4];
    g.build_ui();
    assert!(!g.buttons.is_empty(), "buttons show by default");
    g.settings.hide_hud = true;
    g.update(6.0);
    g.build_ui();
    assert!(g.buttons.is_empty(), "hidden after the option is on");
    // a tap elsewhere doesn't bring them back
    g.touch(1, TouchPhase::Start, Vec2::new(800.0, 400.0));
    g.touch(1, TouchPhase::End, Vec2::new(800.0, 400.0));
    g.build_ui();
    assert!(g.buttons.is_empty());
    // the top-right corner does, without pressing what was under it
    g.touch(2, TouchPhase::Start, Vec2::new(1580.0, 20.0));
    g.touch(2, TouchPhase::End, Vec2::new(1580.0, 20.0));
    g.build_ui();
    assert!(!g.buttons.is_empty(), "corner tap shows the buttons");
    assert!(!g.menu_open);
    // and they go away again after a few seconds
    for _ in 0..60 {
        g.update(0.1);
    }
    g.build_ui();
    assert!(g.buttons.is_empty(), "hidden again after the timeout");
}

#[test]
fn settings_panel_fits_on_screen() {
    use glam::Vec2;
    use ascii_world::game::Game;
    use std::sync::Arc;
    let mut g = Game::new(Arc::new(World::build()));
    // the owner's phone in landscape, plus a short and a tall shape
    for (w, h) in [(2000.0, 923.0), (2340.0, 1080.0), (1600.0, 600.0), (1280.0, 800.0)] {
        g.screen = Vec2::new(w, h);
        g.safe = [0.0; 4];
        g.menu_open = true;
        g.build_ui();
        assert!(g.buttons.len() > 10, "menu rows present");
        for b in &g.buttons {
            let [x, y, bw, bh] = b.rect;
            assert!(x >= 0.0 && y >= 0.0 && x + bw <= w + 0.5 && y + bh <= h + 0.5, "{w}x{h}: {:?} off screen at {:?}", b.action, b.rect);
        }
    }
}

#[test]
fn art_font_covers_every_character_and_joins_up() {
    let px = ascii_world::glyphs::pixels();
    let w = ascii_world::ui::FONT_W as usize;
    let ink = |c: char, x: usize, y: usize| px[(y * w + (c as usize - 32) * 6 + x) * 4] > 0;
    // every printable character except the space has ink
    for c in 33u8..127 {
        assert!((0..6).any(|x| (0..8).any(|y| ink(c as char, x, y))), "{} is blank", c as char);
    }
    assert!((0..6).all(|x| (0..8).all(|y| !ink(' ', x, y))));
    // bars, slashes and underscores reach the cell edges so lines connect
    assert!(ink('|', 2, 0) && ink('|', 2, 7));
    assert!(ink('/', 5, 0) && ink('/', 0, 7));
    assert!(ink('\\', 0, 0) && ink('\\', 5, 7));
    assert!(ink('_', 0, 7) && ink('_', 5, 7));
}

#[test]
fn character_grid_fits_the_screen() {
    use ascii_world::render::{Renderer, Settings, COLS};
    for (w, h) in [(2400u32, 1080u32), (1080, 2400), (1280, 720), (720, 720)] {
        for k in 0..COLS.len() {
            let s = Settings { char_size: k, ..Settings::default() };
            let (c, r, cw, ch) = Renderer::grid(&s, w, h);
            assert!((c as f32 * cw - w as f32).abs() < 0.5, "columns fill the width");
            assert!(r as f32 * ch >= h as f32 - 0.01 && (r as f32 - 1.0) * ch < h as f32, "rows cover the height");
            assert!((ch / cw - 8.0 / 6.0).abs() < 1e-3, "square font dots");
        }
    }
}
