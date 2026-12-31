//! Final GL pass. Layout and hit regions share the same logical rectangles.
//! Two typefaces share a persistent coverage atlas, including the practice text.
mod study;
use crate::{focus::Focus, rig::Facing};
use fontdue::{Font, FontSettings};
use glam::{Vec2, vec2};
use glow::HasContext;
use std::{
    collections::HashMap,
    f32::consts::{PI, TAU},
    path::PathBuf,
};

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Action {
    Plate(usize),
    Camera,
    Pause,
    Reset,
    Pan(bool),
    Zoom(f32),
    Opacity(f32),
    Explore,
    Angle(usize),
    Whole,
    Isolate,
    Browse(bool),
    Search,
    Clear,
    Select(usize),
    Row(isize),
    Step(usize),
    Practice,
    Prev,
    Next,
    Chapter(i32),
    Voice,
}

const TOOLBAR_HEIGHT: f32 = 46.;
const FOOTER: f32 = 53.;
pub fn footer(practice: bool) -> f32 {
    FOOTER + if practice { 70. } else { 0. }
}

type Color = [u8; 4];
const TOOLBAR: Color = [10, 17, 22, 146];
const BAR: Color = [10, 17, 22, 255];
const LINE: Color = [37, 45, 49, 255];
const DIM: Color = [194, 191, 175, 255];
const CREAM: Color = [245, 238, 217, 255];
const MINT: Color = [115, 228, 207, 255];
const SELECTED: Color = [25, 45, 45, 255];
const GOLD: Color = [255, 199, 91, 255];
const CORAL: Color = [255, 127, 96, 255];
const PLATES: [&str; 10] = [
    "Torso", "Heart", "Breath", "Viscera", "Back", "Bones", "Whole", "Head", "Muscle", "Radiance",
];

const ATLAS: usize = 1024;
struct Glyph {
    origin: Vec2,
    size: Vec2,
    offset: Vec2,
    advance: f32,
}
struct Face {
    glyphs: HashMap<char, Glyph>,
    em: f32,
    cap: f32,
}

fn load_font(serif: bool) -> Option<Font> {
    let windows = PathBuf::from(std::env::var_os("WINDIR").unwrap_or_else(|| "C:\\Windows".into()))
        .join("Fonts");
    let paths: &[&str] = if serif {
        &[
            "georgia.ttf",
            "times.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf",
            "/usr/share/fonts/dejavu-serif-fonts/DejaVuSerif.ttf",
            "/usr/share/fonts/TTF/DejaVuSerif.ttf",
            "/usr/share/fonts/truetype/liberation2/LiberationSerif-Regular.ttf",
            "/System/Library/Fonts/Supplemental/Georgia.ttf",
        ]
    } else {
        &[
            "seguisb.ttf",
            "segoeui.ttf",
            "arial.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
            "/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf",
            "/usr/share/fonts/TTF/DejaVuSans.ttf",
            "/usr/share/fonts/dejavu/DejaVuSans.ttf",
            "/usr/share/fonts/truetype/liberation2/LiberationSans-Regular.ttf",
            "/usr/share/fonts/liberation-sans/LiberationSans-Regular.ttf",
            "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
            "/usr/share/fonts/noto/NotoSans-Regular.ttf",
            "/usr/share/fonts/google-noto/NotoSans-Regular.ttf",
            "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
            "/System/Library/Fonts/Supplemental/Arial.ttf",
        ]
    };
    paths.iter().find_map(|path| {
        let file = if path.starts_with('/') {
            PathBuf::from(path)
        } else if cfg!(windows) {
            windows.join(path)
        } else {
            return None;
        };
        let data = std::fs::read(file).ok()?;
        let face = Font::from_bytes(data, FontSettings::default()).ok()?;
        (face.lookup_glyph_index('?') != 0).then_some(face)
    })
}

fn typefaces() -> Result<(Face, Face, Vec<u8>), String> {
    let sans = load_font(false).ok_or("Install a system font such as DejaVu Sans or Segoe UI.")?;
    let serif = load_font(true);
    let mut image = vec![0u8; ATLAS * ATLAS];
    let (mut x, mut y, mut row) = (6, 6, 0);
    let mut pack = |font: &Font, em: f32| -> Result<Face, String> {
        let mut glyphs = HashMap::new();
        let charset = (' '..='~').chain('¡'..='ÿ').chain("…–—‘’“”−←→↑↓Δ•".chars());
        for ch in charset {
            if font.lookup_glyph_index(ch) == 0 {
                continue;
            }
            let (m, pixels) = font.rasterize(ch, em);
            if x + m.width + 6 > ATLAS {
                x = 6;
                y += row + 12;
                row = 0;
            }
            if y + m.height + 6 > ATLAS {
                return Err("Text atlas is full".into());
            }
            for r in 0..m.height {
                let idx = (y + r) * ATLAS + x;
                image[idx..idx + m.width].copy_from_slice(&pixels[r * m.width..(r + 1) * m.width]);
            }
            glyphs.insert(
                ch,
                Glyph {
                    origin: vec2(x as f32, y as f32),
                    size: vec2(m.width as f32, m.height as f32),
                    offset: vec2(m.xmin as f32, -(m.height as f32) - m.ymin as f32),
                    advance: m.advance_width,
                },
            );
            x += m.width + 12;
            row = row.max(m.height);
        }
        Ok(Face {
            glyphs,
            em,
            cap: font.metrics('H', em).height as f32,
        })
    };
    let controls = pack(&sans, 32.)?;
    let cue = pack(serif.as_ref().unwrap_or(&sans), 40.)?;
    Ok((controls, cue, image))
}

impl Face {
    fn glyph(&self, ch: char) -> &Glyph {
        let c = if ch.is_whitespace() { ' ' } else { ch };
        self.glyphs.get(&c).unwrap_or(&self.glyphs[&'?'])
    }
    fn width(&self, text: &str, size: f32) -> f32 {
        text.chars().map(|c| self.glyph(c).advance).sum::<f32>() * size / self.em
    }
    // Keep the entire authored practice cue. Split at the whitespace
    // nearest its optical midpoint, then fit the longer line if necessary.
    fn caption<'a>(&self, text: &'a str, room: f32, size: f32) -> (f32, &'a str, &'a str) {
        let s = text.trim();
        let width = self.width(s, size);
        if width <= room {
            return (size, s, "");
        }
        let mut x = 0.;
        let mut best = f32::MAX;
        let mut split = s.len();
        for (i, c) in s.char_indices() {
            let advance = self.glyph(c).advance * size / self.em;
            let delta = (2. * x + advance - width).abs();
            if c.is_whitespace() && delta < best {
                best = delta;
                split = i;
            }
            x += advance;
        }
        let (a, b) = s.split_at(split);
        let (a, b) = (a.trim_end(), b.trim_start());
        let span = self.width(a, size).max(self.width(b, size));
        (size * (room / span).min(1.), a, b)
    }
    fn shortened(&self, text: &str, size: f32, width: f32) -> String {
        if self.width(text, size) <= width {
            return text.to_owned();
        }
        let mut room = width - self.width("…", size);
        let mut s: String = text
            .chars()
            .take_while(|&c| {
                room -= self.glyph(c).advance * size / self.em;
                room >= 0.
            })
            .collect();
        s.push('…');
        s
    }
}

#[derive(Clone, Copy)]
struct Rect {
    center: Vec2,
    size: Vec2,
}
impl Rect {
    fn new(x: f32, y: f32, w: f32, h: f32) -> Self {
        Self {
            center: vec2(x, y),
            size: vec2(w, h),
        }
    }
    fn contains(self, p: Vec2) -> bool {
        (p - self.center).abs().cmple(self.size * 0.5).all()
    }
}

// Glyphs use texture coordinates. Rounded boxes, disks and strokes use
// signed distance in their own local coordinates, in physical pixels.
#[repr(C)]
#[derive(Clone, Copy)]
struct Vertex {
    p: [f32; 2],
    uv: [f32; 2],
    half: [f32; 2],
    radius: f32,
    ink: Color,
}
const _: () = assert!(size_of::<Vertex>() == 32);

#[derive(Default)]
struct Frame {
    scale: f32,
    pan_mode: bool,
    verts: Vec<Vertex>,
    hits: Vec<(Rect, Action)>,
    slider: Option<(Rect, f32)>,
}
impl Frame {
    fn quad(&mut self, points: [Vec2; 4], uv: [Vec2; 4], half: Vec2, radius: f32, ink: Color) {
        for i in [0, 1, 2, 0, 2, 3] {
            self.verts.push(Vertex {
                p: (points[i] * self.scale).to_array(),
                uv: uv[i].to_array(),
                half: half.to_array(),
                radius,
                ink,
            });
        }
    }
    fn shape(&mut self, center: Vec2, size: Vec2, direction: Vec2, radius: f32, ink: Color) {
        let half = size * (self.scale * 0.5);
        let span = half + Vec2::ONE;
        let uv = [-span, vec2(span.x, -span.y), span, vec2(-span.x, span.y)];
        let pts = uv.map(|v| center + direction.rotate(v) / self.scale);
        self.quad(
            pts,
            uv,
            half,
            (radius * self.scale).min(half.min_element()),
            ink,
        );
    }
    fn rect(&mut self, r: Rect, radius: f32, ink: Color) {
        self.shape(r.center, r.size, Vec2::X, radius, ink)
    }
    fn disk(&mut self, p: Vec2, r: f32, ink: Color) {
        self.shape(p, Vec2::splat(2. * r), Vec2::X, r, ink)
    }
    fn stroke(&mut self, a: Vec2, b: Vec2, w: f32, ink: Color) {
        if let Some(dir) = (b - a).try_normalize() {
            self.shape((a + b) * 0.5, vec2(a.distance(b) + w, w), dir, w * 0.5, ink)
        }
    }
    fn text(&mut self, font: &Face, s: &str, center: Vec2, size: f32, ink: Color) {
        let k = size / font.em;
        let mut pen = center + vec2(-font.width(s, size), font.cap * k) * 0.5;
        pen.y = (pen.y * self.scale).round() / self.scale;
        for c in s.chars() {
            let g = font.glyph(c);
            if g.size.x > 0. {
                let corner = pen + g.offset * k;
                let uv = [Vec2::ZERO, vec2(g.size.x, 0.), g.size, vec2(0., g.size.y)];
                self.quad(
                    uv.map(|p| corner + p * k),
                    uv.map(|p| (p + g.origin) / ATLAS as f32),
                    Vec2::ZERO,
                    -1.,
                    ink,
                );
            }
            pen.x += g.advance * k;
        }
    }
    fn orientation(&mut self, font: &Face, facing: Facing, min: Vec2, max: Vec2) {
        let (label, ink) = match facing {
            Facing::Mirror => {
                let a = min + Vec2::splat(4.);
                let b = max - Vec2::splat(4.);
                let corners = [a, vec2(b.x, a.y), b, vec2(a.x, b.y)];
                for i in 0..4 {
                    let p = corners[i];
                    let q = corners[(i + 1) % 4];
                    let tip = (q - p).normalize_or_zero() * 16.;
                    self.stroke(p, q, 1.25, [115, 228, 207, 130]);
                    self.stroke(p, p + tip, 2., MINT);
                    self.stroke(q, q - tip, 2., MINT);
                }
                ("Mirror", MINT)
            }
            Facing::Back => ("Back", CREAM),
            Facing::Profile => ("Profile", CREAM),
        };
        let width = font.width(label, 13.) + 22.;
        let badge = Rect::new(
            min.x + 14. + width * 0.5,
            min.y.max(TOOLBAR_HEIGHT) + 27.,
            width,
            26.,
        );
        self.rect(badge, 13., [10, 17, 22, 224]);
        self.text(font, label, badge.center, 13., ink);
    }

    fn navigation(&mut self, font: &Face, right: f32, top: f32) {
        let center = vec2(right - 73., top + 31.);
        self.rect(
            Rect::new(center.x, center.y, 118., 34.),
            10.,
            [10, 17, 22, 224],
        );
        for (label, pan, dx) in [("Spin", false, -28.), ("Pan", true, 28.)] {
            let button = Rect::new(center.x + dx, center.y, 55., 29.);
            self.pill(font, label, button, self.pan_mode == pan, Action::Pan(pan));
        }
    }

    fn sun(&mut self, p: Vec2, ink: Color) {
        self.disk(p, 4., ink);
        for n in 0..8 {
            let e = Vec2::from_angle(n as f32 * PI * 0.25);
            self.stroke(p + e * 6.3, p + e * 8.1, 1.5, ink);
        }
    }
    fn sparkle(&mut self, p: Vec2, r: f32, ink: Color) {
        self.stroke(p - Vec2::Y * r, p + Vec2::Y * r, r * 0.23, ink);
        self.stroke(p - Vec2::X * r, p + Vec2::X * r, r * 0.23, ink);
        self.disk(p, r * 0.39, ink);
    }
    fn plus_minus(&mut self, p: Vec2, size: f32, plus: bool) {
        self.stroke(p - Vec2::X * size, p + Vec2::X * size, 1.6, DIM);
        if plus {
            self.stroke(p - Vec2::Y * size, p + Vec2::Y * size, 1.6, DIM);
        }
    }
    fn tools(&mut self, x: f32, y: f32, opacity: f32) {
        for (i, sign) in [-1., 1.].into_iter().enumerate() {
            let z = vec2(x + 17. + i as f32 * 34., y);
            let p = z - Vec2::splat(1.5);
            self.hits
                .push((Rect::new(z.x, y, 33., 34.), Action::Zoom(sign * 0.10)));
            self.disk(p, 7.1, DIM);
            self.disk(p, 5.3, BAR);
            self.stroke(p + Vec2::splat(4.6), p + Vec2::splat(10.), 2., DIM);
            self.plus_minus(p, 2.7, i != 0);
            let a = vec2(x + 113. + i as f32 * 136., y);
            self.hits
                .push((Rect::new(a.x, y, 30., 34.), Action::Opacity(sign * 0.05)));
            self.plus_minus(a, 4., i != 0);
        }
        let eye = vec2(x + 84., y);
        for side in [-1., 1.] {
            let point = |i: f32| eye + vec2((i - 6.) * 1.5, side * 5.6 * (PI * i / 12.).sin());
            for n in 0..12 {
                self.stroke(point(n as f32), point(n as f32 + 1.), 1.4, DIM);
            }
        }
        self.disk(eye, 2.9, DIM);
        let alpha = opacity.clamp(0., 1.);
        let track = Rect::new(x + 181., y, 96., 24.);
        self.slider = Some((track, alpha));
        let a = track.center - Vec2::X * 48.;
        let b = a + Vec2::X * (alpha * 96.);
        self.stroke(a, a + Vec2::X * 96., 4., LINE);
        self.stroke(a, b, 4., MINT);
        self.disk(b, 6., CREAM);
        let reset = vec2(x + 287., y);
        self.hits
            .push((Rect::new(reset.x, y, 34., 34.), Action::Reset));
        let point = |i: f32| reset + Vec2::from_angle(-PI * 0.5 + TAU * 0.82 * i / 24.) * 7.;
        for i in 0..24 {
            self.stroke(point(i as f32), point(i as f32 + 1.), 1.7, DIM);
        }
        for s in [-1., 1.] {
            self.stroke(point(0.), point(0.) + vec2(3.2, 3.2 * s), 1.7, DIM);
        }
    }
    fn chevron(&mut self, p: Vec2, dir: f32, r: f32, ink: Color) {
        for side in [-1., 1.] {
            self.stroke(
                p + vec2(-dir * r * 0.5, side * r),
                p + vec2(dir * r * 0.5, 0.),
                1.9,
                ink,
            );
        }
    }
    fn speaker(&mut self, button: Rect, voice: bool) {
        let p = button.center;
        let ink = if voice {
            self.rect(button, 9., SELECTED);
            MINT
        } else {
            DIM
        };
        self.rect(Rect::new(p.x - 7., p.y, 4., 7.), 1., ink);
        for dy in [-1., 1.] {
            self.stroke(p + vec2(-5., dy * 3.), p + vec2(-1., dy * 6.5), 1.6, ink);
        }
        self.stroke(p + vec2(-1., -6.5), p + vec2(-1., 6.5), 1.6, ink);
        if voice {
            for r in [5., 9.] {
                let arc = |n: f32| p + Vec2::from_angle((n - 4.) * 0.19) * r;
                for n in 0..8 {
                    self.stroke(arc(n as f32), arc(n as f32 + 1.), 1.6, ink);
                }
            }
        } else {
            for dy in [-3., 3.] {
                self.stroke(p + vec2(3., dy), p + vec2(9., -dy), 1.6, ink);
            }
        }
    }
    fn hit(&self, x: f32, y: f32) -> Option<Action> {
        let p = vec2(x, y) / self.scale;
        if let Some((r, alpha)) = self.slider
            && r.contains(p)
        {
            return Some(Action::Opacity((p.x - r.center.x) / r.size.x + 0.5 - alpha));
        }
        self.hits
            .iter()
            .find(|(rect, _)| rect.contains(p))
            .map(|(_, a)| *a)
    }
}

impl Frame {
    #[allow(clippy::too_many_arguments)]
    fn paint(
        &mut self,
        control: &Face,
        prose: &Face,
        w: f32,
        h: f32,
        plate: usize,
        facing: Facing,
        camera: bool,
        paused: bool,
        opacity: f32,
        status: &str,
        cue: Option<&str>,
        chapter: &str,
        voice: bool,
    ) {
        self.verts.clear();
        self.hits.clear();
        self.slider = None;
        let top = TOOLBAR_HEIGHT;
        let bottom = FOOTER;
        let foot = h - bottom * 0.5;
        let head = top * 0.5;
        let rule = 1. / self.scale;
        // Keep the middle of the top edge clear, even at minimum width.
        self.rect(Rect::new(w - 198., head, 382., 36.), 10., TOOLBAR);
        self.rect(Rect::new(w * 0.5, foot, w, bottom), 0., BAR);
        self.rect(Rect::new(w * 0.5, h - bottom, w, rule), 0., LINE);

        let stop = Rect::new(w - 65., head, 102., 32.);
        let pause = Rect::new(w - 146., head, 36., 32.);
        let practice = Rect::new(w - 229., head, 108., 32.);
        self.hits.extend([
            (stop, Action::Camera),
            (pause, Action::Pause),
            (practice, Action::Practice),
        ]);
        self.rect(stop, 9., if camera { CORAL } else { MINT });
        let caption = if camera { "Stop" } else { "Camera" };
        let cx = stop.center.x - control.width(caption, 13.) * 0.5 - 5.;
        if camera {
            self.rect(Rect::new(cx, head, 10., 10.), 1.7, BAR);
        } else {
            self.rect(Rect::new(cx, head, 14., 10.), 2., BAR);
            self.rect(Rect::new(cx, head - 5., 6., 4.), 1., BAR);
            self.disk(vec2(cx, head), 3., MINT);
        }
        self.text(control, caption, stop.center + vec2(10., 0.), 13., BAR);
        let p = pause.center;
        if paused {
            self.rect(pause, 8., SELECTED);
            let tri = [p + vec2(-4., -6.), p + vec2(6., 0.), p + vec2(-4., 6.)];
            for pt in tri {
                self.verts.push(Vertex {
                    p: (pt * self.scale).to_array(),
                    uv: [0.; 2],
                    half: [1.; 2],
                    radius: 0.,
                    ink: MINT,
                });
            }
        } else {
            for sign in [-1., 1.] {
                self.rect(Rect::new(p.x + sign * 3., p.y, 3.8, 13.), 0.9, DIM);
            }
        }
        let accent = if cue.is_some() {
            self.rect(practice, 8., [45, 40, 30, 255]);
            GOLD
        } else {
            DIM
        };
        let star = practice.center + vec2(-33., 2.);
        self.sparkle(star, 6.2, accent);
        self.sparkle(star + vec2(6., -7.), 2.3, accent);
        self.text(
            control,
            "Practice",
            practice.center + vec2(11., 0.),
            13.,
            accent,
        );

        // Move the optics group up together before taking space from plate labels.
        let font_size = if w < 960. { 13. } else { 14. };
        let label_widths = PLATES.map(|name| control.width(name, font_size));
        let text_width = label_widths.iter().sum::<f32>() + 25.;
        let tools_on_top = w < text_width + 10. * 20. + 342.;
        let tool_x = if tools_on_top {
            w * 0.5 - 339.
        } else {
            w - 318.
        };
        let divider = tool_x - 8.;
        let room = if tools_on_top { divider - 39. } else { 160. };
        let status = control.shortened(&status.trim().to_uppercase(), 11.5, room);
        let left_width = if tools_on_top {
            tool_x + 300.
        } else {
            control.width(&status, 11.5) + 40.
        };
        self.rect(
            Rect::new(8. + left_width * 0.5, head, left_width, 36.),
            10.,
            TOOLBAR,
        );
        let tools_y = if tools_on_top { head } else { foot };
        self.tools(tool_x, tools_y, opacity);
        self.rect(Rect::new(divider, tools_y, rule, 20.), 0., LINE);

        let explore = Rect::new(practice.center.x - 110., head, 96., 32.);
        self.hits.push((explore, Action::Explore));
        self.rect(explore, 8., SELECTED);
        self.disk(explore.center - vec2(30., 0.), 6., MINT);
        self.disk(explore.center - vec2(30., 0.), 4.4, SELECTED);
        self.disk(explore.center - vec2(30., 0.), 1.9, MINT);
        self.text(control, "Explore", explore.center + vec2(9., 0.), 13., MINT);
        let signal = if paused {
            GOLD
        } else if camera {
            MINT
        } else {
            DIM
        };
        self.disk(vec2(21., head), 3.3, signal);
        self.text(
            control,
            &status,
            vec2(34. + control.width(&status, 11.5) * 0.5, head),
            11.5,
            DIM,
        );
        let available = if tools_on_top { w - 26. } else { divider - 26. };
        let pad = ((available - text_width) / 10.).clamp(4., 32.);
        let mut x = if tools_on_top {
            (w - text_width - 10. * pad) * 0.5
        } else {
            13.
        };
        for (i, (name, width)) in PLATES.iter().zip(label_widths).enumerate() {
            let sun = i == PLATES.len() - 1;
            let span = width + pad + if sun { 25. } else { 0. };
            let cell = Rect::new(x + span * 0.5, foot, span - 2., 34.);
            self.hits.push((cell, Action::Plate(i)));
            if i == plate {
                self.rect(cell, 9., SELECTED);
            }
            if sun {
                self.sun(cell.center - vec2(width * 0.5 + 4., 0.), GOLD);
            }
            let center = cell.center + vec2(if sun { 12.5 } else { 0. }, 0.);
            self.text(
                control,
                name,
                center,
                font_size,
                if plate == i { MINT } else { DIM },
            );
            x += span;
        }
        let stage_end = h - footer(cue.is_some());
        if !camera {
            self.navigation(control, w, top);
        }
        self.orientation(control, facing, Vec2::ZERO, vec2(w, stage_end));
        if let Some(text) = cue {
            let y = h - bottom - 35.;
            self.rect(Rect::new(w * 0.5, y, w, 70.), 0., [10, 17, 22, 246]);
            self.rect(Rect::new(w * 0.5, y - 35., w, 2.), 0., GOLD);

            // Keep navigation targets still when the chapter changes or a cue wraps.
            let chapter_bar = Rect::new(115., y, 202., 35.);
            self.rect(chapter_bar, 9., [45, 40, 30, 255]);
            for step in [-1, 1] {
                let dir = step as f32;
                let point = chapter_bar.center + vec2(dir * 83., 0.);
                self.hits
                    .push((Rect::new(point.x, y, 36., 35.), Action::Chapter(step)));
                for dx in [-3., 3.] {
                    self.chevron(point + vec2(dx, 0.), dir, 4.5, GOLD);
                }
            }
            let chapter_size = 13. * (126. / control.width(chapter, 13.).max(1.)).min(1.);
            self.text(control, chapter, chapter_bar.center, chapter_size, GOLD);
            for (x, dir, action) in [(w - 136., -1., Action::Prev), (w - 94., 1., Action::Next)] {
                self.hits.push((Rect::new(x, y, 38., 35.), action));
                self.chevron(vec2(x, y), dir, 6., CREAM);
            }
            self.rect(Rect::new(w - 64., y, rule, 22.), 0., LINE);
            let speaker = Rect::new(w - 32., y, 36., 35.);
            self.hits.push((speaker, Action::Voice));
            self.speaker(speaker, voice);

            let (left, right) = (230., w - 169.);
            let mid = (left + right) * 0.5;
            let room = (right - left).min(1010.);
            let (size, first, second) = prose.caption(text, room, if w < 960. { 16. } else { 18. });
            if second.is_empty() {
                self.text(prose, first, vec2(mid, y), size, CREAM);
            } else {
                self.text(prose, first, vec2(mid, y - 12.), size, CREAM);
                self.text(prose, second, vec2(mid, y + 12.), size, CREAM);
            }
        }
    }
}

pub struct Ui {
    program: glow::Program,
    viewport: glow::UniformLocation,
    vao: glow::VertexArray,
    buffer: glow::Buffer,
    texture: glow::Texture,
    controls: Face,
    cue: Face,
    frame: Frame,
}

const VS: &str = r#"#version 330 core
layout(location=0) in vec2 position;
layout(location=1) in vec2 coords;
layout(location=2) in vec2 extent;
layout(location=3) in float radius;
layout(location=4) in vec4 color;
uniform vec2 viewport;
out vec2 uv;
flat out vec2 halfSize;
flat out float rounding;
flat out vec4 ink;
void main() {
    gl_Position = vec4((position / viewport * 2.0 - 1.0) * vec2(1.0,-1.0),0.0,1.0);
    uv=coords; halfSize=extent; rounding=radius; ink=color;
}
"#;

const FS: &str = r#"#version 330 core
in vec2 uv;
flat in vec2 halfSize;
flat in float rounding;
flat in vec4 ink;
uniform sampler2D atlas;
out vec4 result;
void main() {
    float coverage;
    if (rounding < 0.0) {
        coverage=texture(atlas,uv).r;
    } else {
        vec2 q=abs(uv)-halfSize+rounding;
        float d=length(max(q,0.0))+min(max(q.x,q.y),0.0)-rounding;
        coverage=clamp(0.5-d,0.0,1.0);
    }
    result=vec4(ink.rgb,ink.a*coverage);
}
"#;

fn shader_program(gl: &glow::Context) -> Result<glow::Program, String> {
    unsafe {
        let program = gl.create_program()?;
        for (kind, src) in [(glow::VERTEX_SHADER, VS), (glow::FRAGMENT_SHADER, FS)] {
            let shader = gl
                .create_shader(kind)
                .inspect_err(|_| gl.delete_program(program))?;
            gl.shader_source(shader, src);
            gl.compile_shader(shader);
            if !gl.get_shader_compile_status(shader) {
                let error = gl.get_shader_info_log(shader);
                gl.delete_shader(shader);
                gl.delete_program(program);
                return Err(error);
            }
            gl.attach_shader(program, shader);
            gl.delete_shader(shader);
        }
        gl.link_program(program);
        if !gl.get_program_link_status(program) {
            let error = gl.get_program_info_log(program);
            gl.delete_program(program);
            return Err(error);
        }
        Ok(program)
    }
}

impl Ui {
    pub fn new(gl: &glow::Context) -> Result<Self, String> {
        let (controls, cue, pixels) = typefaces()?;
        let program = shader_program(gl)?;
        unsafe {
            let Some(viewport) = gl.get_uniform_location(program, "viewport") else {
                gl.delete_program(program);
                return Err("Missing UI viewport".into());
            };
            let vao = gl
                .create_vertex_array()
                .inspect_err(|_| gl.delete_program(program))?;
            let buffer = gl.create_buffer().inspect_err(|_| {
                gl.delete_vertex_array(vao);
                gl.delete_program(program);
            })?;
            let texture = gl.create_texture().inspect_err(|_| {
                gl.delete_buffer(buffer);
                gl.delete_vertex_array(vao);
                gl.delete_program(program);
            })?;
            gl.bind_vertex_array(Some(vao));
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(buffer));
            for (index, len, offset) in [(0, 2, 0), (1, 2, 8), (2, 2, 16), (3, 1, 24)] {
                gl.enable_vertex_attrib_array(index);
                gl.vertex_attrib_pointer_f32(index, len, glow::FLOAT, false, 32, offset);
            }
            gl.enable_vertex_attrib_array(4);
            gl.vertex_attrib_pointer_f32(4, 4, glow::UNSIGNED_BYTE, true, 32, 28);
            gl.bind_vertex_array(None);
            gl.bind_buffer(glow::ARRAY_BUFFER, None);
            gl.active_texture(glow::TEXTURE0);
            gl.bind_texture(glow::TEXTURE_2D, Some(texture));
            gl.tex_image_2d(
                glow::TEXTURE_2D,
                0,
                glow::R8 as i32,
                ATLAS as i32,
                ATLAS as i32,
                0,
                glow::RED,
                glow::UNSIGNED_BYTE,
                glow::PixelUnpackData::Slice(Some(&pixels)),
            );
            gl.generate_mipmap(glow::TEXTURE_2D);
            gl.tex_parameter_i32(
                glow::TEXTURE_2D,
                glow::TEXTURE_MIN_FILTER,
                glow::LINEAR_MIPMAP_LINEAR as i32,
            );
            gl.tex_parameter_i32(
                glow::TEXTURE_2D,
                glow::TEXTURE_MAG_FILTER,
                glow::LINEAR as i32,
            );
            gl.bind_texture(glow::TEXTURE_2D, None);
            Ok(Self {
                program,
                viewport,
                vao,
                buffer,
                texture,
                controls,
                cue,
                frame: Frame::default(),
            })
        }
    }
    pub fn hit(&self, x: f32, y: f32) -> Option<Action> {
        self.frame.hit(x, y)
    }

    /// Composite last with the output framebuffer bound and the context current.
    #[allow(clippy::too_many_arguments)]
    pub fn draw(
        &mut self,
        gl: &glow::Context,
        width: i32,
        height: i32,
        scale: f32,
        plate: usize,
        pan_mode: bool,
        facing: Facing,
        camera: bool,
        paused: bool,
        opacity: f32,
        status: &str,
        cue: Option<&str>,
        chapter: &str,
        voice: bool,
        focus: &Focus,
        marker: Option<Vec2>,
    ) {
        if width <= 0 || height <= 0 {
            self.frame.hits.clear();
            self.frame.slider = None;
            return;
        }
        let s = scale;
        self.frame.scale = s;
        self.frame.pan_mode = pan_mode;
        if focus.open {
            self.frame.study(
                &self.controls,
                &self.cue,
                vec2(width as f32, height as f32) / s,
                focus,
                marker,
                opacity,
            );
        } else {
            self.frame.paint(
                &self.controls,
                &self.cue,
                width as f32 / s,
                height as f32 / s,
                plate,
                facing,
                camera,
                paused,
                opacity,
                status,
                cue,
                chapter,
                voice,
            );
        }
        let verts = &self.frame.verts;
        unsafe {
            // Vertex is padding-free, with explicit offsets matching the VAO.
            let bytes = std::slice::from_raw_parts(
                verts.as_ptr().cast::<u8>(),
                std::mem::size_of_val(verts.as_slice()),
            );
            gl.viewport(0, 0, width, height);
            gl.disable(glow::SCISSOR_TEST);
            gl.disable(glow::DEPTH_TEST);
            gl.disable(glow::CULL_FACE);
            gl.enable(glow::BLEND);
            gl.blend_equation(glow::FUNC_ADD);
            gl.blend_func_separate(
                glow::SRC_ALPHA,
                glow::ONE_MINUS_SRC_ALPHA,
                glow::ONE,
                glow::ONE_MINUS_SRC_ALPHA,
            );
            gl.use_program(Some(self.program));
            gl.uniform_2_f32(Some(&self.viewport), width as f32, height as f32);
            gl.active_texture(glow::TEXTURE0);
            gl.bind_texture(glow::TEXTURE_2D, Some(self.texture));
            gl.bind_vertex_array(Some(self.vao));
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(self.buffer));
            gl.buffer_data_u8_slice(glow::ARRAY_BUFFER, bytes, glow::STREAM_DRAW);
            gl.draw_arrays(glow::TRIANGLES, 0, verts.len() as i32);
            gl.bind_vertex_array(None);
            gl.bind_buffer(glow::ARRAY_BUFFER, None);
            gl.bind_texture(glow::TEXTURE_2D, None);
            gl.use_program(None);
            gl.disable(glow::BLEND);
        }
    }
    pub fn destroy(self, gl: &glow::Context) {
        unsafe {
            gl.delete_texture(self.texture);
            gl.delete_buffer(self.buffer);
            gl.delete_vertex_array(self.vao);
            gl.delete_program(self.program);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn practice_hits_follow_layout_and_dpi() {
        let (controls, prose, _) = typefaces().expect("UI fonts");
        let mut frame = Frame::default();
        let cue = "Let the whole dome of the skull become a clear fish-eye lens. How wide can the view become?";
        let (size, a, b) = prose.caption(cue, 451., 16.);
        assert!(!b.is_empty());
        assert_eq!(format!("{a} {b}"), cue);
        assert!(prose.width(a, size).max(prose.width(b, size)) <= 451.001);
        for w in [850., 959., 960., 1024., 1080., 1280., 1920.] {
            for dpi in [1., 1.25, 1.5, 2.] {
                frame.scale = dpi;
                for practice in [Some(cue), Some("Rest."), None] {
                    let camera = practice.is_some();
                    frame.paint(
                        &controls,
                        &prose,
                        w,
                        520.,
                        9,
                        Facing::Mirror,
                        camera,
                        false,
                        0.81,
                        "Profile",
                        practice,
                        "WWWWWWWWWWWWWW",
                        practice == Some(cue),
                    );
                    for pan in [true, false] {
                        assert_eq!(
                            frame.hits.iter().any(|(_, a)| *a == Action::Pan(pan)),
                            !camera
                        );
                    }
                    for (i, &(r, action)) in frame.hits.iter().enumerate() {
                        if r.center.y <= TOOLBAR_HEIGHT {
                            assert!((r.center.x - w * 0.5).abs() > r.size.x * 0.5 + 24.);
                        }
                        assert_eq!(frame.hit(r.center.x * dpi, r.center.y * dpi), Some(action));
                        for (other, _) in &frame.hits[i + 1..] {
                            let gap = (r.center - other.center).abs() - (r.size + other.size) * 0.5;
                            assert!(
                                gap.max_element() > 0.,
                                "overlapping controls at {w} / {dpi}"
                            );
                        }
                    }
                    for action in [
                        Action::Chapter(-1),
                        Action::Chapter(1),
                        Action::Prev,
                        Action::Next,
                        Action::Voice,
                    ] {
                        assert_eq!(
                            frame.hits.iter().any(|&(_, a)| a == action),
                            practice.is_some()
                        );
                    }
                    assert_eq!(frame.hit(w * 0.5 * dpi, 250. * dpi), None);
                    assert!(frame.verts.iter().filter(|v| v.radius < 0.).all(|v| {
                        let p = Vec2::from_array(v.p) / dpi;
                        p.x >= 0.
                            && p.x <= w
                            && p.y >= 0.
                            && p.y <= 520.
                            && (v.ink != CREAM || p.y < 380. || (222.0..=w - 161.).contains(&p.x))
                    }));
                }
            }
        }
    }
}
