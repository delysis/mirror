use glam::{Vec2, Vec3};
use ort::{session::Session, value::Tensor};
use sdl3_sys::everything::*;
use std::{ffi::CStr, path::Path, ptr};

pub fn error() -> String {
    // SDL owns this string for the calling thread.
    unsafe {
        CStr::from_ptr(SDL_GetError())
            .to_string_lossy()
            .into_owned()
    }
}

pub struct Camera(*mut SDL_Camera);
pub struct Image {
    pub w: i32,
    pub h: i32,
    pub pixels: Vec<u8>,
}
impl Camera {
    pub fn open() -> Result<Self, String> {
        // Opening a camera is confined to the user's Camera action.
        unsafe {
            if !SDL_InitSubSystem(SDL_INIT_CAMERA) {
                return Err(error());
            }
            let mut n = 0;
            let ids = SDL_GetCameras(&mut n);
            if ids.is_null() || n == 0 {
                SDL_free(ids.cast());
                SDL_QuitSubSystem(SDL_INIT_CAMERA);
                return Err("No camera".into());
            }
            let spec = SDL_CameraSpec {
                format: SDL_PIXELFORMAT_RGBA32,
                colorspace: SDL_COLORSPACE_SRGB,
                width: 960,
                height: 540,
                framerate_numerator: 30,
                framerate_denominator: 1,
            };
            let cam = SDL_OpenCamera(*ids, &spec);
            SDL_free(ids.cast());
            if cam.is_null() {
                let e = error();
                SDL_QuitSubSystem(SDL_INIT_CAMERA);
                Err(e)
            } else {
                Ok(Self(cam))
            }
        }
    }
    pub fn grab(&self) -> Result<Option<Image>, String> {
        // The frame is borrowed until release. Copy visible bytes only, respecting pitch.
        unsafe {
            if SDL_GetCameraPermissionState(self.0).0 < 0 {
                return Err("Denied".into());
            }
            let frame = SDL_AcquireCameraFrame(self.0, ptr::null_mut());
            if frame.is_null() {
                return Ok(None);
            }
            let (w, h) = ((*frame).w, (*frame).h);
            let stride = (*frame).pitch;
            let data = (*frame).pixels.cast::<u8>();
            if (*frame).format != SDL_PIXELFORMAT_RGBA32
                || data.is_null()
                || !(1..=16384).contains(&w)
                || !(1..=16384).contains(&h)
                || stride < w * 4
            {
                SDL_ReleaseCameraFrame(self.0, frame);
                return Err("Format".into());
            }
            let mut pixels = Vec::with_capacity((w * h * 4) as usize);
            for y in 0..h {
                pixels.extend_from_slice(std::slice::from_raw_parts(
                    data.add(y as usize * stride as usize),
                    w as usize * 4,
                ));
            }
            SDL_ReleaseCameraFrame(self.0, frame);
            Ok(Some(Image { w, h, pixels }))
        }
    }
}
impl Drop for Camera {
    fn drop(&mut self) {
        unsafe {
            SDL_CloseCamera(self.0);
            SDL_QuitSubSystem(SDL_INIT_CAMERA)
        }
    }
}

const N: usize = 192;
pub struct Model(Session);
impl Model {
    pub fn open(root: &Path) -> Result<Self, String> {
        let lib = if cfg!(target_os = "windows") {
            "onnxruntime.dll"
        } else if cfg!(target_os = "macos") {
            "libonnxruntime.dylib"
        } else {
            "libonnxruntime.so"
        };
        let path = root.join(lib);
        if !path.is_file() {
            return Err(format!("Missing {}", path.display()));
        }
        ort::init_from(&path)
            .map_err(|e| e.to_string())?
            .with_name("Mirror")
            .commit();
        let session = Session::builder()
            .map_err(|e| e.to_string())?
            .with_intra_threads(2)
            .map_err(|e| e.to_string())?
            .commit_from_file(root.join("pose.onnx"))
            .map_err(|e| e.to_string())?;
        Ok(Self(session))
    }
    pub fn infer(&mut self, frame: &Image) -> Result<[Vec3; 17], String> {
        let span = frame.w.max(frame.h) as f32;
        let margin = (Vec2::splat(span) - Vec2::new(frame.w as f32, frame.h as f32)) * 0.5;
        let mut input = vec![0_i32; N * N * 3];
        for (i, pixel) in input.chunks_exact_mut(3).enumerate() {
            let uv =
                Vec2::new((i % N) as f32 + 0.5, (i / N) as f32 + 0.5) * span / N as f32 - margin;
            if uv.x >= 0. && uv.y >= 0. && uv.x < frame.w as f32 && uv.y < frame.h as f32 {
                let k = (uv.y as usize * frame.w as usize + uv.x as usize) * 4;
                for (c, channel) in pixel.iter_mut().enumerate() {
                    *channel = frame.pixels[k + c] as i32
                }
            }
        }
        let tensor = Tensor::from_array(([1, N, N, 3], input.into_boxed_slice()))
            .map_err(|e| e.to_string())?;
        let out = self
            .0
            .run(ort::inputs![tensor])
            .map_err(|e| e.to_string())?;
        let (_, values) = out[0]
            .try_extract_tensor::<f32>()
            .map_err(|e| e.to_string())?;
        if values.len() != 51 || values.iter().any(|v| !v.is_finite()) {
            return Err("Unexpected landmarks".into());
        }
        Ok(std::array::from_fn(|i| {
            let p = Vec2::new(values[i * 3 + 1], values[i * 3]) * span - margin;
            Vec3::new(frame.w as f32 - p.x, p.y, values[i * 3 + 2])
        }))
    }
}

#[derive(Default)]
pub struct Fit {
    pub points: [Vec3; 17],
    pub scale: f32,
    pub seen: f32,
}
impl Fit {
    pub fn active(&self) -> bool {
        self.scale > 0.0 && self.seen < 0.38
    }
    pub fn get(&self, i: usize) -> Option<Vec2> {
        let p = self.points[i];
        (p.z > 0.23).then_some(p.truncate())
    }
    pub fn update(&mut self, p: [Vec3; 17], dt: f32) {
        let valid = |i: usize| p[i].z > 0.27;
        let length = |a: usize, b: usize| p[a].truncate().distance(p[b].truncate());
        let fresh = !self.active();
        let alpha = if fresh { 1.0 } else { 1.0 - (-dt * 20.).exp() };
        if fresh {
            self.points = [Vec3::ZERO; 17]
        }
        for (point, new) in self.points.iter_mut().zip(p) {
            if new.z > 0.27 {
                let xy = if point.z > 0.23 {
                    point.truncate().lerp(new.truncate(), alpha)
                } else {
                    new.truncate()
                };
                *point = xy.extend(0.43)
            } else {
                point.z -= dt
            }
        }
        if !valid(5) || !valid(6) || length(5, 6) < 15. {
            return;
        }
        let mut size = length(5, 6) / 324.;
        if valid(11) && valid(12) {
            let torso = ((p[11] + p[12] - p[5] - p[6]).truncate() * 0.5).length() / 504.;
            if torso > 0.05 {
                size = torso * 0.72 + size.clamp(torso * 0.75, torso * 1.25) * 0.28
            }
        } else if valid(1) && valid(2) {
            let eyes = length(1, 2) / 63.;
            size = 0.65 * size + 0.35 * eyes.clamp(size * 0.75, size * 1.25);
        }
        self.scale = if fresh {
            size
        } else {
            self.scale + (size - self.scale) * (1. - (-dt * 5.).exp())
        };
        self.seen = 0.;
    }
}
