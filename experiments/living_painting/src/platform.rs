//! Small platform hooks. On Android the Java activity reports the display
//! cutout / system-bar insets and polls whether immersive mode is wanted.

use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};

static INSETS: [AtomicI32; 4] = [AtomicI32::new(0), AtomicI32::new(0), AtomicI32::new(0), AtomicI32::new(0)];
static IMMERSIVE: AtomicBool = AtomicBool::new(true);

pub fn safe_insets() -> [f32; 4] {
    [0, 1, 2, 3].map(|i| INSETS[i].load(Ordering::Relaxed) as f32)
}

pub fn set_immersive(on: bool) {
    IMMERSIVE.store(on, Ordering::Relaxed);
}

/// Called from Java: PaintActivity.nativeSetInsets(left, top, right, bottom)
#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_com_unwrittenpath_livingpainting_PaintActivity_nativeSetInsets(
    _env: *mut std::ffi::c_void,
    _class: *mut std::ffi::c_void,
    l: i32,
    t: i32,
    r: i32,
    b: i32,
) {
    for (i, v) in [l, t, r, b].into_iter().enumerate() {
        INSETS[i].store(v, Ordering::Relaxed);
    }
}

/// Called from Java: PaintActivity.nativeWantsImmersive()
#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_com_unwrittenpath_livingpainting_PaintActivity_nativeWantsImmersive(
    _env: *mut std::ffi::c_void,
    _class: *mut std::ffi::c_void,
) -> u8 {
    IMMERSIVE.load(Ordering::Relaxed) as u8
}
