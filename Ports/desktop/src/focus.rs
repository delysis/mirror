//! The same authored tour, landmarks and triangle ranges as the mobile and Mac apps.
//! Coordinates are in the undistorted atlas. A joint marker need not lie on a vertex.
use crate::rig;
use glam::{Mat4, Vec2, Vec3};
use std::{collections::HashSet, path::Path};

pub const TOUR: usize = 24;
pub const SIDEBAR: f32 = 272.;
pub const STEPS: [&str; 3] = ["Locate", "Inhabit", "Integrate"];
pub const ANGLES: [&str; 6] = ["Front", "Left", "Back", "Right", "Above", "Below"];

pub struct Item {
    pub region: String,
    pub kind: String,
    pub name: String,
    pub ranges: Vec<(i32, i32)>,
    pub center: Vec3,
    pub radius: f32,
    pub steps: [String; 3],
    pub view: usize,
    terms: String,
}

impl Item {
    fn parse(line: &str, indices: usize, ids: &mut HashSet<String>) -> Option<Self> {
        let f: [&str; 13] = line.split('\t').collect::<Vec<_>>().try_into().ok()?;
        let [
            id,
            region,
            kind,
            name,
            spans,
            x,
            y,
            z,
            radius,
            locate,
            inhabit,
            integrate,
            view,
        ] = f;
        if f.iter().any(|v| v.trim().is_empty()) || !ids.insert(id.into()) {
            return None;
        }
        let mut ranges = Vec::new();
        for r in spans.split(',') {
            let (start, len) = r.split_once(':')?;
            let first: usize = start.parse().ok()?;
            let n: usize = len.parse().ok()?;
            let end = first.checked_add(n)?;
            if n == 0
                || !n.is_multiple_of(3)
                || !first.is_multiple_of(3)
                || end > indices
                || end > (i32::MAX / 4) as usize
            {
                return None;
            }
            ranges.push((first as i32, n as i32));
        }
        let center = Vec3::new(x.parse().ok()?, y.parse().ok()?, z.parse().ok()?);
        let radius = radius.parse::<f32>().ok()?;
        if !center.is_finite() || !radius.is_finite() || radius <= 0. {
            return None;
        }
        Some(Self {
            region: region.into(),
            kind: kind.into(),
            name: name.into(),
            ranges,
            center,
            radius,
            steps: [locate.into(), inhabit.into(), integrate.into()],
            view: ANGLES.iter().position(|&name| name == view)?,
            terms: format!("{region} {kind} {name} {id}").to_lowercase(),
        })
    }
}

#[derive(Default)]
pub struct Focus {
    pub open: bool,
    pub library: bool,
    pub editing: bool,
    pub query: String,
    items: Vec<Item>,
    visible: Vec<usize>,
    pub row: usize,
    pub step: usize,
    pub angle: Option<usize>,
    pitch: f32,
    yaw: f32,
    pub solo: bool,
    pub whole: bool,
}

impl Focus {
    pub fn load(root: &Path, indices: usize) -> Result<Self, String> {
        let data = std::fs::read_to_string(root.join("Focus.tsv")).map_err(|e| e.to_string())?;
        if data.lines().next()
            != Some(
                "id\tregion\tkind\tname\tranges\tx\ty\tz\tradius\tlocate\tinhabit\tintegrate\tview",
            )
        {
            return Err("Invalid focus table".into());
        }
        let mut items = Vec::new();
        let mut ids = HashSet::new();
        for (i, line) in data.lines().skip(1).enumerate() {
            items.push(
                Item::parse(line, indices, &mut ids)
                    .ok_or_else(|| format!("Invalid focus target on line {}", i + 2))?,
            );
        }
        if items.len() < TOUR {
            return Err("Incomplete focus tour".into());
        }
        Ok(Self {
            items,
            visible: (0..TOUR).collect(),
            ..Self::default()
        })
    }

    pub fn current(&self) -> Option<&Item> {
        if !self.open {
            return None;
        }
        self.visible.get(self.row).map(|&i| &self.items[i])
    }

    // Check the packed coordinates against every target in the distributed
    // table. A joint selects neighboring bones which can extend past the joint.
    pub fn verify(&self, atlas: &rig::Atlas) -> Result<(), String> {
        let vertices = &atlas.mesh[8..atlas.split];
        let indices = &atlas.mesh[atlas.split..];
        for item in &self.items {
            let mut touches = false;
            for &(first, count) in &item.ranges {
                let bytes = &indices[first as usize * 4..(first + count) as usize * 4];
                for i in bytes.chunks_exact(4) {
                    let n = u32::from_le_bytes(i.try_into().unwrap()) as usize * 16;
                    let point = vertices.get(n..n + 6).ok_or("Missing focus vertex")?;
                    let xyz = Vec3::from_array(
                        [0, 2, 4]
                            .map(|k| i16::from_le_bytes([point[k], point[k + 1]]) as f32 / 16.),
                    );
                    let inside = xyz.distance_squared(item.center) <= (item.radius + 0.01).powi(2);
                    if !inside && item.kind != "Joint" {
                        return Err(format!("Outside target bounds: {}", item.name));
                    }
                    touches |= inside;
                }
            }
            if !touches {
                return Err(format!("Missing target: {}", item.name));
            }
        }
        Ok(())
    }

    pub fn len(&self) -> usize {
        self.visible.len()
    }

    pub fn rows(&self, count: usize) -> impl Iterator<Item = (usize, &Item)> {
        let start = self
            .row
            .saturating_sub(count / 2)
            .min(self.len().saturating_sub(count));
        self.visible
            .iter()
            .enumerate()
            .skip(start)
            .take(count)
            .map(|(i, &id)| (i, &self.items[id]))
    }

    pub fn browse(&mut self, library: bool) {
        self.library = library;
        self.editing = false;
        self.query.clear();
        self.filter();
    }

    pub fn filter(&mut self) {
        let previous = self.visible.get(self.row).copied();
        let query = self.query.to_lowercase();
        let n = if self.library { self.items.len() } else { TOUR };
        self.visible = self
            .items
            .iter()
            .take(n)
            .enumerate()
            .filter(|(_, i)| query.split_whitespace().all(|word| i.terms.contains(word)))
            .map(|(index, _)| index)
            .collect();
        self.choose(0, previous);
    }

    pub fn select(&mut self, row: usize) {
        self.choose(row, self.visible.get(self.row).copied());
    }

    fn choose(&mut self, row: usize, previous: Option<usize>) {
        self.row = row.min(self.len().saturating_sub(1));
        self.step = 0;
        // Filtered row zero can denote a new structure on each keystroke.
        if self.visible.get(self.row).copied() != previous {
            self.reset_angle();
        }
    }

    pub fn reset_angle(&mut self) {
        if let Some(&id) = self.visible.get(self.row) {
            self.preset(self.items[id].view);
        } else {
            self.angle = None;
        }
    }

    pub fn facing(&self) -> rig::Facing {
        rig::Facing::at(self.yaw)
    }

    pub fn orbit(&mut self, delta: Vec2) {
        self.angle = None;
        self.yaw += delta.x;
        let limit = std::f32::consts::FRAC_PI_2;
        self.pitch = (self.pitch + delta.y).clamp(-limit, limit);
    }

    pub fn move_by(&mut self, delta: isize) {
        if self.len() > 0 {
            self.select((self.row as isize + delta).rem_euclid(self.len() as isize) as usize)
        }
    }

    pub fn advance(&mut self, next: bool) {
        if self.len() == 0 {
            return;
        }
        if next && self.step == STEPS.len() - 1 {
            self.move_by(1);
        } else if !next && self.step == 0 {
            self.move_by(-1);
            self.step = STEPS.len() - 1;
        } else {
            self.step = self.step.saturating_add_signed(if next { 1 } else { -1 });
        }
    }

    pub fn preset(&mut self, index: usize) {
        use std::f32::consts::{FRAC_PI_2, PI};
        self.angle = Some(index);
        // Atlas +X is anatomical left. Rotate it toward negative GL depth
        // for the left side, independently of the mirrored image axis.
        self.pitch = match index {
            4 => FRAC_PI_2,
            5 => -FRAC_PI_2,
            _ => 0.,
        };
        self.yaw = [0., -FRAC_PI_2, PI, FRAC_PI_2, 0., 0.][index];
    }

    // Center the same reference point between the heading and the practice score
    // at every angle. Fitting a sphere keeps long structures in frame during orbit.
    pub fn transform(&self, size: Vec2, dpi: f32, zoom: f32, pan: Vec2) -> Option<Mat4> {
        let target = self.current()?;
        let view = size - Vec2::new(SIDEBAR + 40., 219.) * dpi;
        let anchor = size * 0.5 + Vec2::new(SIDEBAR * 0.5, -3.) * dpi;
        let (center, radius) = if self.whole {
            (Vec3::new(0., -80., 800.), 920.)
        } else {
            (
                target.center,
                target.radius.max(2.) * [1.50, 1.05, 2.60][self.step],
            )
        };
        let scale = zoom * view.min_element().max(1.) * 0.47 / radius;
        Some(
            Mat4::from_translation((anchor + pan).extend(0.))
                * Mat4::from_scale(Vec3::splat(scale))
                * Mat4::from_rotation_x(self.pitch)
                * rig::orient(self.yaw)
                * Mat4::from_translation(-center),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reject_partial_faces_offsets_and_unknown_positions() {
        let row = "k\tHead\tBone\tSkull\t0:3,6:6\t3\t-2\t400\t32\tone\ttwo\tthree\tLeft";
        let mut ids = HashSet::new();
        assert_eq!(Item::parse(row, 12, &mut ids).unwrap().view, 1);
        for bad in ["", "left", "Side", "Front\tRight"] {
            assert!(Item::parse(&row.replace("Left", bad), 12, &mut HashSet::new()).is_none());
        }
        assert!(Item::parse(row, 12, &mut ids).is_none());
        for broken in [
            "1:3",
            "0:0",
            "0:4",
            "0:15",
            "-3:3",
            "18446744073709551615:3",
        ] {
            assert!(Item::parse(&row.replace("6:6", broken), 12, &mut HashSet::new()).is_none());
        }
        assert!(Item::parse(&row.replace("400", "NaN"), 12, &mut HashSet::new()).is_none());
    }
}
