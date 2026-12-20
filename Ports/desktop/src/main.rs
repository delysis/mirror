#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]
mod focus;
mod pose;
mod render;
mod rig;
mod ui;
use focus::Focus;
use glam::Vec2;
use glow::HasContext;
use pose::{Camera, Fit, Image, Model};
use rig::Atlas;
use sdl3_sys::everything::*;
use std::{
    ffi::{CStr, CString},
    path::{Path, PathBuf},
    time::Instant,
};
use ui::Action;

mod audio;
mod practice;
use practice::Practice;
struct Viewer {
    root: PathBuf,
    plate: usize,
    opacity: f32,
    zoom: f32,
    yaw: f32,
    pan: Vec2,
    practice: Practice,
    focus: Focus,
    time: f32,
    paused: bool,
    camera: Option<Camera>,
    model: Option<Model>,
    fit: Fit,
    frame: Option<Vec2>,
    age: f32,
    status: &'static str,
}
impl Viewer {
    fn new(root: PathBuf) -> Self {
        Self {
            root,
            plate: 0,
            opacity: 0.91,
            zoom: 1.,
            yaw: 0.,
            pan: Vec2::ZERO,
            practice: Practice::default(),
            focus: Focus::default(),
            time: 0.,
            paused: false,
            camera: None,
            model: None,
            fit: Fit::default(),
            frame: None,
            age: 0.,
            status: "Atlas",
        }
    }
    fn align(&mut self) {
        self.zoom = 1.;
        self.yaw = 0.;
        self.pan = Vec2::ZERO;
        self.fit = Fit::default();
        self.focus.reset_angle();
        self.focus.whole = false;
    }
    fn stop(&mut self) {
        self.camera = None;
        self.frame = None;
        self.paused = false;
        self.practice.pause(false);
        self.age = 0.;
        self.status = "Atlas";
        self.align()
    }
    fn frame_cue(&mut self) {
        self.paused = false;
        if let Some(cue) = self.practice.cue() {
            self.plate = cue.plate();
            if self.camera.is_none() {
                self.align();
                if self.plate == 9 {
                    self.zoom = 0.72;
                }
            }
        }
    }
    fn act(&mut self, action: Action) -> Result<(), String> {
        if !matches!(action, Action::Search | Action::Clear) {
            self.focus.editing = false;
        }
        match action {
            Action::Explore => {
                self.practice.stop();
                self.stop();
                self.focus.open = !self.focus.open;
            }
            Action::Angle(i) => {
                self.focus.preset(i);
                self.pan = Vec2::ZERO;
            }
            Action::Whole => {
                self.focus.whole = !self.focus.whole;
                if self.focus.whole {
                    self.focus.solo = false;
                }
                self.pan = Vec2::ZERO;
                self.zoom = 1.;
            }
            Action::Isolate => {
                self.focus.solo = !self.focus.solo;
                if self.focus.solo {
                    self.focus.whole = false;
                }
            }
            Action::Browse(library) => {
                self.focus.browse(library);
                self.pan = Vec2::ZERO;
                self.zoom = 1.;
                self.focus.whole = false;
            }
            Action::Search | Action::Clear => {
                if !self.focus.library {
                    self.focus.browse(true);
                }
                if action == Action::Clear {
                    self.focus.query.clear();
                    self.focus.filter();
                }
                self.focus.editing = true;
                self.pan = Vec2::ZERO;
            }
            Action::Select(i) => {
                self.focus.select(i);
                self.pan = Vec2::ZERO;
            }
            Action::Row(delta) => {
                self.focus.move_by(delta);
                self.pan = Vec2::ZERO;
            }
            Action::Step(i) => {
                self.focus.step = i;
            }
            Action::Next | Action::Prev if self.focus.open => {
                self.focus.advance(action == Action::Next);
                self.pan = Vec2::ZERO;
            }
            Action::Plate(i) => {
                self.practice.stop();
                self.plate = i;
                if self.camera.is_none() {
                    self.align()
                }
            }
            Action::Camera => {
                if self.camera.is_some() {
                    self.stop()
                } else {
                    if self.model.is_none() {
                        self.model = Some(Model::open(&self.root)?)
                    }
                    self.camera = Some(Camera::open()?);
                    self.align();
                    self.paused = false;
                    self.practice.pause(false);
                    self.status = "Starting";
                }
            }
            Action::Practice => {
                if self.practice.cue().is_some() {
                    self.practice.stop();
                    self.paused = false;
                } else {
                    self.practice.chapter(0);
                    self.frame_cue();
                }
            }
            Action::Prev | Action::Next => {
                self.practice.step(matches!(action, Action::Next));
                self.frame_cue();
            }
            Action::Chapter(dir) => {
                self.practice.chapter(dir);
                self.frame_cue()
            }
            Action::Voice => {
                self.practice.toggle_voice();
                self.practice.pause(self.paused)
            }
            Action::Pause => {
                self.paused = !self.paused;
                self.practice.pause(self.paused);
                if !self.paused {
                    self.fit = Fit::default()
                }
            }
            Action::Zoom(by) => self.zoom = (self.zoom + by).clamp(0.45, 3.),
            Action::Opacity(by) => self.opacity = (self.opacity + by).clamp(0.05, 1.),
            Action::Reset => self.align(),
        };
        Ok(())
    }
    fn tick(
        &mut self,
        dt: f32,
        gl: &glow::Context,
        render: &render::Renderer,
    ) -> Result<(), String> {
        if self.paused {
            return Ok(());
        }
        self.time += dt;
        self.practice.advance(dt);
        let Some(camera) = &self.camera else {
            return Ok(());
        };
        self.age += dt;
        self.fit.seen += dt;
        if self.age > 6.0 {
            return Err("Camera timeout".into());
        }
        if let Some(frame) = camera.grab()? {
            let p = self.model.as_mut().ok_or("No model")?.infer(&frame)?;
            self.fit.update(p, self.age);
            self.age = 0.;
            render.upload(gl, &frame);
            self.frame = Some(Vec2::new(frame.w as f32, frame.h as f32));
        }
        self.status = if self.fit.active() {
            "Live"
        } else {
            "Searching"
        };
        Ok(())
    }
    fn pose(&self, atlas: &Atlas, size: Vec2, dpi: f32) -> Option<[glam::Mat4; rig::GROUPS]> {
        if self.focus.open {
            return self
                .focus
                .transform(size, dpi, self.zoom, self.pan)
                .map(|t| [t; rig::GROUPS]);
        }
        if self.camera.is_some() {
            rig::live_pose(
                &atlas.groups,
                &self.fit,
                size,
                self.frame?,
                self.zoom,
                self.pan,
            )
        } else {
            Some(rig::static_pose(
                size, self.plate, self.zoom, self.yaw, self.pan,
            ))
        }
    }
}
fn key(code: SDL_Keycode, exploring: bool) -> Option<Action> {
    if exploring {
        return Some(match code {
            SDLK_E | SDLK_ESCAPE => Action::Explore,
            SDLK_TAB | SDLK_SLASH => Action::Search,
            SDLK_UP => Action::Row(-1),
            SDLK_DOWN => Action::Row(1),
            SDLK_PAGEUP => Action::Row(-8),
            SDLK_PAGEDOWN => Action::Row(8),
            SDLK_LEFT => Action::Prev,
            SDLK_RIGHT | SDLK_SPACE => Action::Next,
            SDLK_R => Action::Reset,
            SDLK_I => Action::Isolate,
            SDLK_W => Action::Whole,
            SDLK_EQUALS | SDLK_PLUS => Action::Zoom(0.1),
            SDLK_MINUS => Action::Zoom(-0.1),
            c if c.0 >= SDLK_1.0 && c.0 <= SDLK_6.0 => Action::Angle((c.0 - SDLK_1.0) as usize),
            _ => return None,
        });
    }
    Some(match code {
        SDLK_E => Action::Explore,
        SDLK_C => Action::Camera,
        SDLK_SPACE => Action::Pause,
        SDLK_R => Action::Reset,
        SDLK_T => Action::Practice,
        SDLK_N => Action::Voice,
        SDLK_LEFT => Action::Prev,
        SDLK_RIGHT => Action::Next,
        SDLK_UP => Action::Chapter(-1),
        SDLK_DOWN => Action::Chapter(1),
        SDLK_EQUALS | SDLK_PLUS => Action::Zoom(0.10),
        SDLK_MINUS => Action::Zoom(-0.10),
        SDLK_LEFTBRACKET => Action::Opacity(-0.05),
        SDLK_RIGHTBRACKET => Action::Opacity(0.05),
        SDLK_0 => Action::Plate(9),
        c if c.0 >= SDLK_1.0 && c.0 <= SDLK_9.0 => Action::Plate((c.0 - SDLK_1.0) as usize),
        _ => return None,
    })
}
struct Window {
    raw: *mut SDL_Window,
    context: SDL_GLContext,
}
impl Window {
    fn new(hidden: bool) -> Result<Self, String> {
        // SDL video is initialized on the main thread. No camera subsystem
        // or hardware is requested during startup, tests, or atlas browsing.
        unsafe {
            if !SDL_Init(SDL_INIT_VIDEO) {
                return Err(pose::error());
            }
            SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3);
            SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 3);
            // The underlying SDL enum has target-dependent signedness.
            #[allow(clippy::unnecessary_cast)]
            SDL_GL_SetAttribute(
                SDL_GL_CONTEXT_PROFILE_MASK,
                SDL_GL_CONTEXT_PROFILE_CORE.0 as i32,
            );
            SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, 24);
            let mut flags =
                SDL_WINDOW_OPENGL | SDL_WINDOW_HIGH_PIXEL_DENSITY | SDL_WINDOW_RESIZABLE;
            if hidden {
                flags |= SDL_WINDOW_HIDDEN
            }
            let raw = SDL_CreateWindow(c"Transparency Mirror".as_ptr(), 1180, 780, flags);
            if raw.is_null() {
                return Err(pose::error());
            }
            SDL_SetWindowMinimumSize(raw, 850, 520);
            let context = SDL_GL_CreateContext(raw);
            if context.is_null() {
                let e = pose::error();
                SDL_DestroyWindow(raw);
                return Err(e);
            }
            SDL_GL_SetSwapInterval(i32::from(!hidden));
            Ok(Self { raw, context })
        }
    }
    fn dimensions(&self) -> (Vec2, f32, f32) {
        unsafe {
            let (mut w, mut h) = (0, 0);
            SDL_GetWindowSizeInPixels(self.raw, &mut w, &mut h);
            let px = SDL_GetWindowPixelDensity(self.raw).max(1.);
            let scale = SDL_GetWindowDisplayScale(self.raw)
                .max(1.)
                .min(w as f32 / 850.)
                .min(h as f32 / 420.);
            (Vec2::new(w as f32, h as f32), px, scale)
        }
    }
}
impl Drop for Window {
    fn drop(&mut self) {
        unsafe {
            SDL_GL_DestroyContext(self.context);
            SDL_DestroyWindow(self.raw);
            SDL_Quit()
        }
    }
}

fn validate(root: &Path, atlas: &Atlas) -> Result<(), String> {
    let mut model = Model::open(root)?;
    let points = model.infer(&Image {
        w: 256,
        h: 192,
        pixels: vec![0; 256 * 192 * 4],
    })?;
    if points.iter().any(|p| !p.is_finite()) {
        return Err("Model output".into());
    }
    let mut pose = Fit::default();
    let p = std::array::from_fn(|i| {
        glam::Vec3::new(
            if i % 2 == 0 { 480. } else { 160. },
            80. + i as f32 * 42.,
            0.9,
        )
    });
    pose.update(p, 1. / 30.);
    let world = rig::live_pose(
        &atlas.groups,
        &pose,
        Vec2::splat(900.),
        Vec2::splat(800.),
        1.,
        Vec2::ZERO,
    )
    .ok_or("Test fit")?;
    if !world.iter().all(|p| p.is_finite()) {
        return Err("Invalid transform".into());
    }
    for id in [10, 11, 16, 17] {
        let g = &atlas.groups[id];
        let tip = world[id].transform_point3(g.tip);
        let next = world[id + 2].transform_point3(g.tip);
        if tip.distance(next) > 0.01 {
            return Err("Break in limb".into());
        }
    }
    pose.seen = 1.;
    if pose.active() {
        return Err("Stale pose".into());
    }
    // A front view puts the heart nearer the viewer, Back puts the
    // posterior muscle layer nearer. Compare the actual atlas landmarks.
    for plate in [0, 4] {
        let pose = rig::static_pose(Vec2::splat(900.), plate, 1., 0., Vec2::ZERO);
        let depth = |i: usize| pose[i].transform_point3(atlas.groups[i].pivot).z;
        if (depth(9) < depth(2)) != (plate == 4) {
            return Err("Front and back orientation".into());
        }
    }
    for plate in 0..10 {
        if !(0..rig::GROUPS).any(|i| rig::layer(plate, i).is_some()) {
            return Err("Empty view".into());
        }
    }
    Ok(())
}
// The gold mesh must contribute visible pixels inside the stage. Run before
// drawing any labels or joint marker so the UI cannot pass this test for us.
fn verify_target(gl: &glow::Context, size: Vec2, dpi: f32, i: usize) -> Result<(), String> {
    let origin = (Vec2::new(focus::SIDEBAR, 108.) * dpi).ceil();
    let dims = (size - origin - Vec2::Y * 111. * dpi).as_ivec2();
    let mut rgba = vec![0; (dims.x * dims.y * 4) as usize];
    unsafe {
        gl.read_pixels(
            origin.x as i32,
            origin.y as i32,
            dims.x,
            dims.y,
            glow::RGBA,
            glow::UNSIGNED_BYTE,
            glow::PixelPackData::Slice(Some(&mut rgba)),
        );
    }
    let count = rgba
        .chunks_exact(4)
        .filter(|p| p[0] > 90 && p[0] > p[2].saturating_add(30))
        .count();
    if count < 64 {
        return Err(format!("No target in focus view {i} ({count} pixels)"));
    }
    println!("Focus view {i}: {count} highlighted pixels");
    Ok(())
}

fn run() -> Result<(), String> {
    let root = std::env::current_exe()
        .map_err(|e| e.to_string())?
        .parent()
        .ok_or("Missing app folder")?
        .to_path_buf();
    let mode = std::env::args().nth(1);
    let headless = mode.as_deref() == Some("--self-test");
    let library_smoke = mode.as_deref() == Some("--library-smoke");
    let explore_smoke = library_smoke || mode.as_deref() == Some("--explore-smoke");
    let smoke = mode.as_deref() == Some("--smoke") || explore_smoke;
    let atlas = Atlas::load(&root)?;
    let focus = Focus::load(&root, (atlas.mesh.len() - atlas.split) / 4)?;
    let mut practice = Practice::load(&root)?;
    if headless || smoke {
        focus.verify(&atlas)?;
        if !explore_smoke {
            validate(&root, &atlas)?;
            practice.test()?;
        }
        if headless {
            return Ok(());
        }
    }
    let window = Window::new(smoke)?;
    let gl = unsafe {
        glow::Context::from_loader_function(|name| {
            let n = CString::new(name).unwrap();
            SDL_GL_GetProcAddress(n.as_ptr()).map_or(std::ptr::null(), |f| f as *const _)
        })
    };
    let scene = render::Renderer::new(&gl, atlas)?;
    scene.clear_camera(&gl);
    let mut ui = ui::Ui::new(&gl)?;
    let mut state = Viewer::new(root);
    state.practice = practice;
    state.focus = focus;
    let mut last = Instant::now();
    let mut drag = 0;
    let mut test_plate = if library_smoke { 10 } else { 0 };
    'app: loop {
        let now = Instant::now();
        let dt = now.duration_since(last).as_secs_f32();
        last = now;
        let (size, px, scale) = window.dimensions();
        // Use the minimum supported window for repeatable full-library checks.
        let (size, scale) = if library_smoke {
            let minimum = Vec2::new(850., 520.);
            if !size.cmpge(minimum).all() {
                return Err("Insufficient GL test framebuffer".into());
            }
            (minimum, 1.)
        } else {
            (size, scale)
        };
        let mut input = None;
        let was_editing = state.focus.editing;
        if !smoke {
            // SDL's event discriminant determines which union field is valid.
            unsafe {
                let mut event = std::mem::MaybeUninit::<SDL_Event>::uninit();
                while SDL_PollEvent(event.as_mut_ptr()) {
                    let e = event.assume_init_ref();
                    match SDL_EventType(e.r#type) {
                        SDL_EVENT_QUIT => break 'app,
                        SDL_EVENT_KEY_DOWN => {
                            if state.focus.editing {
                                match e.key.key {
                                    SDLK_ESCAPE | SDLK_RETURN | SDLK_TAB => {
                                        state.focus.editing = false
                                    }
                                    SDLK_BACKSPACE => {
                                        state.focus.query.pop();
                                        state.focus.filter();
                                    }
                                    SDLK_UP => state.focus.move_by(-1),
                                    SDLK_DOWN => state.focus.move_by(1),
                                    _ => (),
                                }
                            } else if e.key.key == SDLK_ESCAPE && !state.focus.open {
                                if state.camera.is_some() {
                                    input = Some(Action::Camera)
                                } else {
                                    break 'app;
                                }
                            } else if !e.key.repeat {
                                input = key(e.key.key, state.focus.open)
                            }
                        }
                        SDL_EVENT_TEXT_INPUT if state.focus.editing && !e.text.text.is_null() => {
                            // SDL owns this UTF-8 string up to the next event poll.
                            let s = CStr::from_ptr(e.text.text).to_string_lossy();
                            let left = 96usize.saturating_sub(state.focus.query.chars().count());
                            state
                                .focus
                                .query
                                .extend(s.chars().filter(|c| !c.is_control()).take(left));
                            state.focus.filter();
                        }
                        SDL_EVENT_MOUSE_BUTTON_DOWN => {
                            let btn = e.button;
                            if let Some(action) = ui.hit(btn.x * px, btn.y * px) {
                                input = Some(action)
                            } else {
                                state.focus.editing = false;
                                if !state.focus.open || btn.x * px > focus::SIDEBAR * scale {
                                    drag = btn.button
                                }
                            }
                        }
                        SDL_EVENT_MOUSE_BUTTON_UP => drag = 0,
                        SDL_EVENT_MOUSE_MOTION if drag != 0 => {
                            let v = Vec2::new(e.motion.xrel, e.motion.yrel);
                            if drag == 1 && state.camera.is_none() {
                                if state.focus.open {
                                    state.focus.orbit(v * 0.009);
                                } else {
                                    state.yaw += v.x * 0.009;
                                }
                            } else {
                                state.pan += v * px
                            }
                        }
                        SDL_EVENT_MOUSE_WHEEL
                            if state.focus.open
                                && e.wheel.mouse_x * px < focus::SIDEBAR * scale =>
                        {
                            if e.wheel.y != 0. {
                                input = Some(Action::Row(-e.wheel.y.signum() as isize));
                            }
                        }
                        SDL_EVENT_MOUSE_WHEEL => input = Some(Action::Zoom(e.wheel.y * 0.09)),
                        SDL_EVENT_CAMERA_DEVICE_DENIED => {
                            state.stop();
                            scene.clear_camera(&gl);
                            state.status = "Denied"
                        }
                        _ => (),
                    }
                    // Apply mode changes before interpreting queued keys against
                    // the previous controls. Text entry must suppress shortcuts.
                    if matches!(
                        input,
                        Some(Action::Explore | Action::Search | Action::Clear)
                    ) {
                        break;
                    }
                }
            }
        } else if test_plate < 10 {
            state.plate = test_plate
        } else {
            if test_plate == 10 {
                state.act(Action::Explore)?;
                if library_smoke {
                    state.act(Action::Browse(true))?;
                }
            }
            let id = test_plate - 10;
            let views = focus::ANGLES.len();
            let row = id / views;
            state.act(Action::Select(if library_smoke {
                row
            } else {
                [0, 2, 3, 7][row]
            }))?;
            let view = state.focus.current().ok_or("Missing smoke target")?.view;
            if id.is_multiple_of(views) {
                if state.focus.angle != Some(view) {
                    return Err(format!("Wrong teaching angle for row {row}"));
                }
            } else {
                state.act(Action::Angle((view + id) % views))?;
            }
            state.focus.solo = library_smoke || !id.is_multiple_of(views);
        }
        let running = state.camera.is_some();
        let result = input
            .map_or(Ok(()), |a| state.act(a))
            .and_then(|_| state.tick(dt, &gl, &scene));
        if let Err(message) = result {
            state.stop();
            state.status = "Unavailable";
            eprintln!("{message}");
        }
        if was_editing != state.focus.editing {
            unsafe {
                if state.focus.editing {
                    SDL_StartTextInput(window.raw);
                } else {
                    SDL_StopTextInput(window.raw);
                }
            }
        }
        if running && state.camera.is_none() {
            scene.clear_camera(&gl)
        }
        if size.min_element() < 1. {
            std::thread::sleep(std::time::Duration::from_millis(100));
            continue;
        }
        let rig = state.pose(&scene.atlas, size, scale);
        let marker = state
            .focus
            .current()
            .filter(|item| state.focus.whole || item.kind == "Joint")
            .and_then(|item| {
                rig.as_ref()
                    .map(|m| m[0].transform_point3(item.center).truncate())
            });
        let cue = state.practice.cue();
        let mode = cue.map_or("", |c| c.mode.as_str());
        let opening = cue.is_some_and(|c| c.chapter == "Opening");
        scene.draw(
            &gl,
            size,
            state.frame,
            rig.as_ref(),
            state.plate,
            state.opacity,
            state.time,
            practice::section(
                if smoke && test_plate == 6 {
                    "down"
                } else {
                    mode
                },
                state.practice.phase(),
            ),
            if opening || smoke && test_plate == 9 {
                0.45 + 0.55 * state.practice.phase()
            } else {
                0.
            },
            &state.focus,
        );
        if smoke && state.focus.open {
            verify_target(&gl, size, scale, test_plate)?;
        }

        ui.draw(
            &gl,
            size.x as i32,
            size.y as i32,
            scale,
            state.plate,
            state.camera.is_some(),
            state.paused,
            state.opacity,
            state.status,
            cue.map(|c| c.text.as_str()),
            cue.map_or("", |c| c.chapter.as_str()),
            state.practice.audible,
            &state.focus,
            marker,
        );
        unsafe {
            if smoke {
                gl.finish();
                let error = gl.get_error();
                if error != glow::NO_ERROR {
                    return Err(format!("GL {error} on plate {test_plate}"));
                }
                test_plate += 1;
                let targets = if library_smoke { state.focus.len() } else { 4 };
                if test_plate == 10 + targets * focus::ANGLES.len() {
                    break;
                }
            }
            if !smoke {
                SDL_GL_SwapWindow(window.raw);
            }
        }
        if smoke {
            continue;
        }
        if state.focus.open && drag == 0 {
            // A still atlas has no timer. Wait for interaction or an expose
            // event without consuming it before the input loop can dispatch.
            unsafe {
                SDL_WaitEvent(std::ptr::null_mut());
            }
            last = Instant::now();
            continue;
        }
        let frame_ms = if state.camera.is_some() {
            30
        } else if state.plate == 9 || drag != 0 || cue.is_some() {
            32
        } else {
            72
        };
        std::thread::sleep(
            std::time::Duration::from_millis(frame_ms).saturating_sub(now.elapsed()),
        );
    }
    state.stop();
    state.practice.stop();
    ui.destroy(&gl);
    Ok(())
}
fn main() {
    if let Err(message) = run() {
        if std::env::args().len() == 1 {
            let text = CString::new(message.as_str()).unwrap_or_default();
            unsafe {
                SDL_ShowSimpleMessageBox(
                    SDL_MESSAGEBOX_ERROR,
                    c"Transparency Mirror".as_ptr(),
                    text.as_ptr(),
                    std::ptr::null_mut(),
                );
            }
        }
        eprintln!("{message}");
        std::process::exit(1)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use glam::Vec3;
    #[test]
    fn explorer_is_offline_and_uses_one_landmark_at_every_angle() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../Resources");
        let mut viewer = Viewer::new(root.clone());
        viewer.focus = Focus::load(&root, usize::MAX).unwrap();
        viewer.act(key(SDLK_E, false).unwrap()).unwrap();
        assert!(viewer.focus.open && !viewer.focus.library);
        assert_eq!(viewer.focus.len(), focus::TOUR);
        viewer.act(Action::Prev).unwrap();
        assert_eq!((viewer.focus.row, viewer.focus.step), (focus::TOUR - 1, 2));
        viewer.act(Action::Next).unwrap();
        assert_eq!((viewer.focus.row, viewer.focus.step), (0, 0));
        viewer.act(Action::Search).unwrap();
        viewer.focus.query = "FEMUR left bone".into();
        viewer.focus.filter();
        assert_eq!(viewer.focus.len(), 1);
        assert_eq!(
            viewer.focus.current().unwrap().name.to_lowercase(),
            "left femur"
        );
        viewer.focus.query = "not-a-target".into();
        viewer.focus.filter();
        viewer.act(Action::Next).unwrap();
        assert!(viewer.focus.current().is_none());
        viewer.act(Action::Clear).unwrap();
        assert!(viewer.focus.len() > 1_000);
        let size = Vec2::new(1700., 1040.);
        let dpi = 2.;
        let expected = Vec2::new(1122., 514.);
        for row in 0..viewer.focus.len() {
            viewer.act(Action::Select(row)).unwrap();
            assert_eq!(
                viewer.focus.angle,
                Some(viewer.focus.current().unwrap().view)
            );
            for (i, near) in [-Vec3::Y, Vec3::X, Vec3::Y, -Vec3::X, Vec3::Z, -Vec3::Z]
                .into_iter()
                .enumerate()
            {
                viewer.act(Action::Angle(i)).unwrap();
                let center = viewer.focus.current().unwrap().center;
                let transform = viewer.focus.transform(size, dpi, 1., viewer.pan).unwrap();
                assert!(transform.transform_vector3(near).z < 0.);
                assert!(
                    transform
                        .transform_point3(center)
                        .truncate()
                        .distance(expected)
                        < 0.1
                );
            }
        }
        viewer.act(Action::Whole).unwrap();
        viewer.act(Action::Isolate).unwrap();
        assert!(!viewer.focus.whole && viewer.focus.solo);
        assert_eq!(key(SDLK_C, true), None);
        viewer.act(key(SDLK_ESCAPE, true).unwrap()).unwrap();
        assert!(!viewer.focus.open && viewer.camera.is_none() && viewer.model.is_none());
    }

    #[test]
    fn teaching_angle_follows_the_structure_and_keeps_manual_orbit_between_cues() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../Resources");
        let mut viewer = Viewer::new(root.clone());
        viewer.focus = Focus::load(&root, usize::MAX).unwrap();
        viewer.act(Action::Explore).unwrap();
        assert_eq!(viewer.focus.angle, Some(3)); // Right calcaneus
        viewer.act(Action::Select(11)).unwrap();
        assert_eq!(viewer.focus.angle, Some(5)); // Diaphragm, below
        viewer.act(Action::Angle(1)).unwrap();
        viewer.act(Action::Next).unwrap();
        assert_eq!(viewer.focus.angle, Some(1));
        viewer.focus.orbit(Vec2::new(0.2, 0.1));
        viewer.act(Action::Next).unwrap();
        assert_eq!(viewer.focus.angle, None);
        viewer.act(Action::Next).unwrap();
        assert_eq!(viewer.focus.angle, Some(0)); // Sternum, front
        viewer.act(Action::Prev).unwrap();
        assert_eq!(viewer.focus.angle, Some(5));
        viewer.act(Action::Search).unwrap();
        viewer.focus.query = "left scapula".into();
        viewer.focus.filter();
        assert_eq!(viewer.focus.angle, Some(2));
        viewer.act(Action::Angle(4)).unwrap();
        viewer.focus.query.push(' ');
        viewer.focus.filter();
        assert_eq!(viewer.focus.angle, Some(4));
        viewer.act(Action::Reset).unwrap();
        assert_eq!(viewer.focus.angle, Some(2));
        viewer.act(Action::Angle(0)).unwrap();
        viewer.act(Action::Explore).unwrap();
        viewer.act(Action::Explore).unwrap();
        assert_eq!(viewer.focus.angle, Some(2));
    }

    #[test]
    fn no_camera_on_navigation() {
        let mut viewer = Viewer::new(".".into());
        for action in [
            Action::Plate(7),
            Action::Practice,
            Action::Pause,
            Action::Opacity(-0.15),
            Action::Zoom(0.5),
            Action::Reset,
        ] {
            viewer.act(action).unwrap();
            assert!(viewer.camera.is_none() && viewer.model.is_none());
        }
        assert_eq!(viewer.zoom, 1.);
        assert!((viewer.opacity - 0.76).abs() < 1e-5);
    }
    #[test]
    fn mirrored_fit_survives_short_gap_and_forgets_long_one() {
        let mut f = Fit::default();
        let mut p = [Vec3::ZERO; 17];
        p[5] = Vec3::new(100., 120., 0.9);
        p[6] = Vec3::new(424., 120., 0.9);
        f.update(p, 1. / 30.);
        assert!((f.scale - 1.).abs() < 1e-6);
        assert!(f.get(6).unwrap().x > f.get(5).unwrap().x);
        f.seen = 0.10;
        f.update([Vec3::ZERO; 17], 0.1);
        assert!(f.active() && f.get(5).is_some());
        f.seen = 0.45;
        assert!(!f.active());
        f.update(p, 0.05);
        assert!(f.active());
        assert!(f.get(7).is_none());
    }
    #[test]
    fn toggles_and_mirror() {
        for plate in 0..10 {
            let t = rig::static_pose(Vec2::new(1920., 1080.), plate, 1., 0., Vec2::ZERO)[0];
            // Back rotates the atlas a half turn about the vertical axis.
            let sign = if plate == 4 { 1. } else { -1. };
            assert!(t.transform_vector3(Vec3::X).x * sign > 0.);
            assert!(t.transform_vector3(Vec3::Y).z * sign < 0.);
            assert!(t.transform_vector3(Vec3::Z).y < 0.);
            assert!(rig::layer(plate, 1).is_some() || rig::layer(plate, 0).is_some());
        }
        assert!(rig::layer(5, 2).is_none());
        assert!(rig::layer(1, 2).is_some());
        assert!(rig::layer(8, 143).is_some());
        assert!(rig::layer(9, 2).is_some());
    }
}
