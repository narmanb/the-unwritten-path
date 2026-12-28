//! The Unwritten Path - ASCII World renderer (experimental).

pub mod app;
pub mod game;
pub mod glyphs;
pub mod platform;
pub mod render;
pub mod ui;
pub mod world;
pub mod worldmap;

#[cfg(not(target_os = "android"))]
pub fn run_desktop() {
    let event_loop = winit::event_loop::EventLoop::new().expect("event loop");
    let mut app = app::App::new();
    event_loop.run_app(&mut app).expect("run");
}

#[cfg(target_os = "android")]
#[no_mangle]
fn android_main(android_app: winit::platform::android::activity::AndroidApp) {
    use winit::platform::android::EventLoopBuilderExtAndroid;
    android_logger::init_once(android_logger::Config::default().with_max_level(log::LevelFilter::Info).with_tag("AsciiWorld"));
    std::panic::set_hook(Box::new(|p| log::error!("panic: {p}")));
    let event_loop = winit::event_loop::EventLoop::builder().with_android_app(android_app).build().expect("event loop");
    let mut app = app::App::new();
    if let Err(e) = event_loop.run_app(&mut app) {
        log::error!("event loop ended: {e}");
    }
}
