//! Controls and written pointers for steady, self-paced atlas study.
use super::*;
use crate::focus::{ANGLES, Focus, SIDEBAR, STEPS};

impl Frame {
    pub(super) fn pill(&mut self, font: &Face, label: &str, r: Rect, active: bool, action: Action) {
        self.hits.push((r, action));
        if active {
            self.rect(r, 8., SELECTED);
        }
        self.text(font, label, r.center, 13., if active { MINT } else { DIM });
    }

    fn pager(&mut self, x: f32, y: f32, dir: f32, action: Action) {
        let r = Rect::new(x, y, 34., 34.);
        self.hits.push((r, action));
        self.chevron(r.center, dir, 5., CREAM);
    }

    fn wrapped(
        &mut self,
        font: &Face,
        text: &str,
        point: Vec2,
        room: f32,
        size: f32,
        color: Color,
    ) {
        let (size, a, b) = font.caption(text, room, size);
        let offset = if b.is_empty() {
            Vec2::ZERO
        } else {
            Vec2::Y * size * 0.67
        };
        self.text(font, a, point - offset, size, color);
        if !b.is_empty() {
            self.text(font, b, point + offset, size, color)
        }
    }

    pub(super) fn study(
        &mut self,
        sans: &Face,
        serif: &Face,
        size: Vec2,
        focus: &Focus,
        marker: Option<Vec2>,
        opacity: f32,
    ) {
        self.hits.clear();
        self.verts.clear();
        self.slider = None;
        let (w, h) = (size.x, size.y);
        let rule = 1. / self.scale;
        let mid = (w + SIDEBAR) * 0.5;
        let room = w - SIDEBAR;
        if let Some(p) = marker {
            let p = p / self.scale;
            self.disk(p, 10., [15, 23, 28, 180]);
            self.disk(p, 8., GOLD);
            self.disk(p, 6., BAR);
            self.disk(p, 3.5, MINT);
        }
        self.rect(Rect::new(w / 2., 23., w, 46.), 0., TOOLBAR);
        self.rect(Rect::new(w / 2., 46., w, rule), 0., LINE);
        self.pill(
            sans,
            "Explore",
            Rect::new(56., 23., 94., 32.),
            true,
            Action::Explore,
        );
        self.chevron(vec2(22., 23.), -1., 4., MINT);
        let pitch = ((w - 570.) / ANGLES.len() as f32).min(66.);
        let edge = 110. + pitch * ANGLES.len() as f32;
        for (i, name) in ANGLES.iter().enumerate() {
            self.pill(
                sans,
                name,
                Rect::new(110. + (i as f32 + 0.5) * pitch, 23., pitch - 1., 32.),
                focus.angle == Some(i),
                Action::Angle(i),
            );
        }
        self.pill(
            sans,
            "Whole",
            Rect::new(edge + 36., 23., 62., 32.),
            focus.whole,
            Action::Whole,
        );
        self.pill(
            sans,
            "Isolate",
            Rect::new(edge + 102., 23., 66., 32.),
            focus.solo,
            Action::Isolate,
        );
        self.tools(w - 318., 23., opacity);

        // Keep the library separate from the projection. The selected name and
        // all practice words are repeated in full above and below the model.
        let half = SIDEBAR * 0.5;
        self.rect(Rect::new(half, (h + 47.) / 2., SIDEBAR, h - 47.), 0., BAR);
        self.rect(Rect::new(SIDEBAR, (h + 47.) / 2., rule, h - 47.), 0., LINE);
        self.pill(
            sans,
            "Tour",
            Rect::new(74., 72., 120., 34.),
            !focus.library,
            Action::Browse(false),
        );
        self.pill(
            sans,
            "Library",
            Rect::new(198., 72., 120., 34.),
            focus.library,
            Action::Browse(true),
        );
        let field = Rect::new(half, 115., SIDEBAR - 28., 34.);
        self.rect(field, 8., if focus.editing { SELECTED } else { LINE });
        self.disk(vec2(31., 114.), 6., DIM);
        self.disk(
            vec2(31., 114.),
            4.,
            if focus.editing { SELECTED } else { LINE },
        );
        self.stroke(vec2(35., 118.), vec2(39., 122.), 1.5, DIM);
        let label = if focus.query.is_empty() && !focus.editing {
            "Search"
        } else {
            &focus.query
        };
        let term = sans.shortened(label, 13., 165.);
        let width = sans.width(&term, 13.);
        self.text(
            sans,
            &term,
            vec2(49. + width / 2., 115.),
            13.,
            if focus.query.is_empty() { DIM } else { CREAM },
        );
        if focus.editing {
            self.rect(Rect::new(52. + width, 115., 1.5, 16.), 0., MINT);
        }
        self.hits
            .push((Rect::new(118., 115., 208., 34.), Action::Search));
        if !focus.query.is_empty() || focus.editing {
            let x = vec2(241., 115.);
            for i in [-4., 4.] {
                self.stroke(x - vec2(4., i), x + vec2(4., i), 1.6, DIM);
            }
            self.hits
                .push((Rect::new(x.x, x.y, 32., 32.), Action::Clear));
        }

        let n = ((h - 193.) / 46.).floor().max(1.) as usize;
        for (i, (index, item)) in focus.rows(n).enumerate() {
            let y = 165. + i as f32 * 46.;
            let selected = focus.row == index;
            let r = Rect::new(half, y, SIDEBAR - 20., 44.);
            self.hits.push((r, Action::Select(index)));
            if selected {
                self.rect(r, 8., SELECTED);
            }
            let details = format!("{}  ·  {}", item.region, item.kind);
            for (text, sz, dy, color) in [
                (
                    item.name.as_str(),
                    13.,
                    -7.,
                    if selected { MINT } else { CREAM },
                ),
                (details.as_str(), 11., 10., DIM),
            ] {
                let clipped = sans.shortened(text, sz, SIDEBAR - 50.);
                self.text(
                    sans,
                    &clipped,
                    vec2(24. + sans.width(&clipped, sz) / 2., y + dy),
                    sz,
                    color,
                );
            }
        }
        self.rect(Rect::new(half, h - 46., SIDEBAR, rule), 0., LINE);
        if focus.len() > 0 {
            self.pager(32., h - 23., -1., Action::Row(-1));
            self.pager(SIDEBAR - 32., h - 23., 1., Action::Row(1));
            self.text(
                sans,
                &format!("{} / {}", focus.row + 1, focus.len()),
                vec2(half, h - 23.),
                13.,
                DIM,
            );
        } else {
            self.text(sans, "0", vec2(half, h - 23.), 13., DIM);
        }

        self.rect(Rect::new(mid, 79., room, 64.), 0., [10, 17, 22, 185]);
        self.rect(Rect::new(mid, h - 54., room, 108.), 0., BAR);
        self.rect(Rect::new(mid, h - 108., room, rule), 0., LINE);
        let Some(item) = focus.current() else {
            return;
        };
        self.navigation(sans, w, 111.);
        self.orientation(sans, focus.facing(), vec2(SIDEBAR, 111.), vec2(w, h - 108.));
        self.wrapped(serif, &item.name, vec2(mid, 79.), room - 36., 21., CREAM);
        let y = h - 84.;
        self.pager(mid - 169., y, -1., Action::Prev);
        self.pager(mid + 169., y, 1., Action::Next);
        for (i, name) in STEPS.iter().enumerate() {
            self.pill(
                sans,
                name,
                Rect::new(mid + (i as f32 - 1.) * 96., y, 92., 30.),
                focus.step == i,
                Action::Step(i),
            );
        }
        self.wrapped(
            serif,
            &item.steps[focus.step],
            vec2(mid, h - 36.),
            (room - 46.).min(1070.),
            18.,
            CREAM,
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn headers_rows_and_cues_have_distinct_hit_areas() {
        let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../Resources");
        let mut focus = Focus::load(&root, usize::MAX).unwrap();
        focus.open = true;
        let (sans, serif, _) = typefaces().unwrap();
        let mut frame = Frame::default();
        for size in [
            vec2(850., 420.),
            vec2(850., 520.),
            vec2(1180., 780.),
            vec2(1920., 1080.),
        ] {
            for dpi in [1., 1.25, 2.] {
                frame.scale = dpi;
                for library in [false, true] {
                    focus.browse(library);
                    focus.editing = library;
                    focus.select(focus.len() - 1);
                    frame.study(&sans, &serif, size, &focus, None, 0.9);
                    assert!(
                        frame
                            .hits
                            .iter()
                            .any(|(_, a)| *a == Action::Select(focus.row))
                    );
                    for (i, &(rect, action)) in frame.hits.iter().enumerate() {
                        assert_eq!(
                            frame.hit(rect.center.x * dpi, rect.center.y * dpi),
                            Some(action)
                        );
                        for &(other, second) in &frame.hits[i + 1..] {
                            let gap =
                                (rect.center - other.center).abs() - (rect.size + other.size) * 0.5;
                            assert!(gap.max_element() > 0., "{action:?} overlaps {second:?}");
                        }
                    }
                    for v in frame.verts.iter().filter(|v| v.radius < 0.) {
                        let p = Vec2::from_array(v.p) / dpi;
                        assert!(p.cmpge(Vec2::ZERO).all() && p.cmple(size).all(), "{p:?}");
                    }
                }
            }
        }
    }
}
