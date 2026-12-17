//! Deterministic checks of the scene data and the WGSL shaders.

use glam::Vec3;
use living_painting::strokes::StrokeSet;
use living_painting::world::*;

fn validate(name: &str, parts: &[&str]) {
    let src: String = parts.concat();
    let module = naga::front::wgsl::parse_str(&src).unwrap_or_else(|e| panic!("{name}: {}", e.emit_to_string(&src)));
    let mut v = naga::valid::Validator::new(naga::valid::ValidationFlags::all(), naga::valid::Capabilities::empty());
    v.validate(&module).unwrap_or_else(|e| panic!("{name}: {e:?}"));
}

#[test]
fn shaders_validate() {
    let common = include_str!("../shaders/common.wgsl");
    validate("scene", &[common, include_str!("../shaders/scene.wgsl")]);
    validate("strokes", &[common, include_str!("../shaders/strokes.wgsl")]);
    validate("post", &[include_str!("../shaders/post.wgsl")]);
    validate("ui", &[include_str!("../shaders/ui.wgsl")]);
}

#[test]
fn world_is_sane_and_strokes_are_deterministic() {
    let w = World::build();
    // the lake is below the water line, the path start is dry
    assert!(w.terrain.height(LAKE_CENTER.x, LAKE_CENTER.y) < WATER_Y - 1.0);
    assert!(w.terrain.height(6.6, 58.0) > WATER_Y + 0.2);
    assert!(w.terrain.heights.iter().all(|h| h.is_finite()));
    let a = StrokeSet::build(&w);
    let b = StrokeSet::build(&w);
    assert_eq!(a.strokes.len(), b.strokes.len());
    assert!(a.strokes.len() > 100_000, "{}", a.strokes.len());
    for (x, y) in a.strokes.iter().zip(b.strokes.iter()).step_by(997) {
        assert_eq!(x.a, y.a);
        assert_eq!(x.d, y.d);
    }
    assert!(a.strokes.iter().all(|s| s.a.iter().chain(s.b.iter()).chain(s.c.iter()).all(|v| v.is_finite())));
    let ranged: u32 = a.chunks.iter().flat_map(|c| c.ranges.iter()).map(|r| r.1).sum();
    assert_eq!(ranged + a.sky_count, a.strokes.len() as u32);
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
        p.x += 0.1;
        p = w.collide(p, 0.45);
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
