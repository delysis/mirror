use crate::pose::Fit;
use glam::{Mat4, Quat, Vec2, Vec3};
use std::path::Path;
pub const GROUPS: usize = 175;
pub struct Group {
    pub pivot: Vec3,
    pub tip: Vec3,
    parent: Option<usize>,
    pub first: i32,
    pub count: i32,
}
pub struct Atlas {
    pub groups: Vec<Group>,
    pub mesh: Vec<u8>,
    pub split: usize,
}
impl Atlas {
    pub fn load(path: &Path) -> Result<Self, String> {
        let mesh = std::fs::read(path.join("mesh.bin")).map_err(|e| e.to_string())?;
        let read = |pos| u32::from_le_bytes(mesh[pos..pos + 4].try_into().unwrap()) as usize;
        if mesh.len() < 8 || mesh.len() != 8 + read(0) * 16 + read(4) * 4 {
            return Err("Invalid atlas".into());
        }
        let split = 8 + read(0) * 16;
        let table = std::fs::read_to_string(path.join("layers.tsv")).map_err(|e| e.to_string())?;
        let ranges = std::fs::read_to_string(path.join("groups.txt")).map_err(|e| e.to_string())?;
        let mut groups = Vec::new();
        let mut next = 0;
        for (entry, range) in table.lines().skip(1).zip(ranges.lines().skip(1)) {
            let fields = entry.split('\t').collect::<Vec<_>>();
            let indices = range
                .split_whitespace()
                .map(str::parse::<usize>)
                .collect::<Result<Vec<_>, _>>()
                .map_err(|e| e.to_string())?;
            if (fields.len() != 9 && !(fields.len() == 3 && groups.len() >= 131))
                || indices.len() != 5
                || fields[0].parse::<usize>() != Ok(groups.len())
                || indices[0] != groups.len()
                || indices[3] != next
                || indices[4] % 3 != 0
            {
                return Err("Atlas group mismatch".into());
            }
            let mut coords = fields[3..]
                .iter()
                .map(|v| v.parse::<f32>())
                .collect::<Result<Vec<_>, _>>()
                .map_err(|e| e.to_string())?;
            if coords.is_empty() {
                coords.resize(6, 0.);
            }
            let parent = fields[2].parse::<i32>().map_err(|e| e.to_string())?;
            if parent >= GROUPS as i32 {
                return Err("Atlas hierarchy".into());
            }
            groups.push(Group {
                pivot: Vec3::from_slice(&coords),
                tip: Vec3::from_slice(&coords[3..]),
                parent: usize::try_from(parent).ok(),
                first: next as i32,
                count: indices[4] as i32,
            });
            next += indices[4];
        }
        if groups.len() != GROUPS || next != read(4) {
            return Err("Incomplete atlas".into());
        }
        Ok(Self {
            mesh,
            split,
            groups,
        })
    }
}

pub fn crop(window: Vec2, frame: Vec2) -> f32 {
    (window / frame).max_element()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Facing {
    Mirror,
    Profile,
    Back,
}

impl Facing {
    pub fn at(yaw: f32) -> Self {
        // A quarter turn in f32 can land on either side of zero.
        match yaw.cos() {
            c if c > 1e-5 => Self::Mirror,
            c if c < -1e-5 => Self::Back,
            _ => Self::Profile,
        }
    }
}

pub fn atlas_yaw(plate: usize, yaw: f32) -> f32 {
    // The Back plate starts facing away but can orbit freely.
    if plate == 4 {
        yaw + std::f32::consts::PI
    } else {
        yaw
    }
}

pub(crate) fn orient(yaw: f32) -> Mat4 {
    // Atlas +X is anatomical left. Reflect only the front hemisphere in
    // screen space so looking over the subject's shoulder preserves sides.
    let x = if Facing::at(yaw) == Facing::Mirror {
        -Vec3::X
    } else {
        Vec3::X
    };
    Mat4::from_cols(
        x.extend(0.),
        Vec3::Z.extend(0.),
        (-Vec3::Y).extend(0.),
        glam::Vec4::W,
    ) * Mat4::from_rotation_z(yaw)
}
pub fn static_pose(window: Vec2, plate: usize, zoom: f32, yaw: f32, pan: Vec2) -> [Mat4; GROUPS] {
    let (center, height) = match plate {
        // Mesh extent is -73 through 1639 mm. Reserve room around both
        // ends, even on a short window with a practice cue showing.
        4..=6 | 8 | 9 => (783., 1900.),
        7 => (1480., 444.),
        1 => (1220., 556.),
        3 => (1060., 835.),
        _ => (1195., 1140.),
    };
    let scale = (window.y / height).min(window.x / 800.) * zoom;
    let transform = Mat4::from_translation((window * 0.5 + pan).extend(0.))
        * Mat4::from_scale(Vec3::splat(scale))
        * orient(atlas_yaw(plate, yaw))
        * Mat4::from_translation(Vec3::new(0., 80., -center));
    [transform; GROUPS]
}

pub fn live_pose(
    groups: &[Group],
    fit: &Fit,
    window: Vec2,
    frame: Vec2,
    zoom: f32,
    pan: Vec2,
) -> Option<[Mat4; GROUPS]> {
    if !fit.active() {
        return None;
    }
    let factor = crop(window, frame);
    let shoulders = (fit.get(5)? + fit.get(6)?) * 0.5;
    let center = window * 0.5 + (shoulders - frame * 0.5) * factor + pan;
    let map = |j| fit.get(j).map(|v| center + (v - shoulders) * factor);
    let scale = fit.scale * factor * zoom;
    let spine = (|| Some((map(11)? + map(12)?) * 0.5 - center))();
    let lean = spine.filter(|s| s.length() > 120. * scale).map_or_else(
        || {
            let v = fit.points[6] - fit.points[5];
            v.y.atan2(v.x).clamp(-0.7, 0.7)
        },
        |v| (-v.x).atan2(v.y),
    );
    let anchor = (groups[10].pivot + groups[11].pivot) * 0.5;
    let base = Mat4::from_translation(center.extend(0.))
        * Mat4::from_rotation_z(lean)
        * Mat4::from_scale(Vec3::splat(scale))
        * orient(if fit.facing() == Facing::Back {
            std::f32::consts::PI
        } else {
            0.
        })
        * Mat4::from_translation(-anchor);
    let mut rig = [base; GROUPS];
    // Rotate each bone about its parent's actual attachment. Choose the depth
    // that keeps the link at atlas length when its image gets shorter.
    for (i, j, parent) in [
        (10, 8, 0),
        (11, 7, 0),
        (12, 10, 10),
        (13, 9, 11),
        (16, 14, 0),
        (17, 13, 0),
        (18, 16, 16),
        (19, 15, 17),
    ] {
        let g = &groups[i];
        let m = rig[parent];
        rig[i] = m;
        let Some(goal) = map(j) else { continue };
        let pivot = m.transform_point3(g.pivot);
        let prev = m.transform_vector3(g.tip - g.pivot);
        let d = goal - pivot.truncate();
        let dz = (prev.length_squared() - d.length_squared()).max(0.).sqrt();
        let lifted = d.extend(if i >= 18 { dz } else { -dz });
        if lifted.length() < 1. {
            continue;
        }
        let turn = Quat::from_rotation_arc(prev.normalize(), lifted.normalize());
        rig[i] = Mat4::from_translation(pivot)
            * Mat4::from_quat(turn)
            * Mat4::from_translation(-pivot)
            * m;
    }
    // Tilt the skull around the neck. The shoulder separation continues to
    // set scale even if the face is occluded.
    if fit.facing() == Facing::Mirror
        && let (Some(l), Some(r)) = (map(1), map(2))
    {
        let pivot = base.transform_point3(groups[1].pivot);
        let delta = ((r.y - l.y).atan2(r.x - l.x) - lean).clamp(-0.65, 0.65);
        rig[1] = Mat4::from_translation(pivot)
            * Mat4::from_rotation_z(delta)
            * Mat4::from_translation(-pivot)
            * base;
    }
    for i in 0..GROUPS {
        if matches!(i,0|1|10..=13|16..=19) {
            continue;
        }
        let mut id = i;
        for _ in 0..GROUPS {
            let Some(parent) = groups[id].parent else {
                break;
            };
            id = parent;
            if matches!(id,0|1|10..=13|16..=19) {
                rig[i] = rig[id];
                break;
            }
        }
    }
    Some(rig)
}
pub fn layer(plate: usize, i: usize) -> Option<(usize, [f32; 4])> {
    let heart = matches!(i, 2 | 23);
    let head = matches!(i,1|24|25|106..=112|131..=134|165..=174);
    let bone = matches!(i,0|1|10..=21|24..=130);
    let thorax = matches!(i,0|26..=29|112..=124);
    let muscle = matches!(i,9|131..=159|167..=174);
    let show = match plate {
        0 => thorax || matches!(i,2..=8|22|23|125..=130|160..=164),
        1 => thorax || heart || i == 5,
        2 => thorax || matches!(i, 3 | 4 | 22),
        3 => thorax || matches!(i,4..=8|125..=130|160..=164),
        4 => bone || matches!(i,9|133..=138|143..=158|172),
        5 => bone,
        6 => true,
        7 => head,
        8 => bone || muscle,
        _ => bone || heart || matches!(i, 3..=5 | 22 | 166),
    };
    if !show {
        return None;
    }
    let (pass, tint) = if heart {
        (
            2,
            if plate == 9 {
                [1., 0.70, 0.19, 1.]
            } else {
                [0.98, 0.37, 0.24, 1.]
            },
        )
    } else if bone {
        let alpha = match plate {
            5 => 1.,
            4 | 7 => 0.86,
            1..=3 => 0.29,
            8 => 0.41,
            _ => 0.59,
        };
        (0, [0.97, 0.88, 0.71, alpha])
    } else if muscle {
        (1, [0.90, 0.42, 0.29, 0.88])
    } else if i == 166 {
        (1, [0.84, 0.63, 0.74, 0.75])
    } else if matches!(i, 3 | 5 | 22) {
        (1, [0.24, 0.78, 0.77, if plate == 2 { 0.84 } else { 0.42 }])
    } else {
        (1, [0.88, 0.57, 0.28, 0.74])
    };
    Some((pass, tint))
}
