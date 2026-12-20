#![forbid(unsafe_code)]
// Build with rustc --edition 2021 -O pack.rs -o pack
use std::{
    collections::BTreeMap,
    env, fs,
    io::{self, BufWriter, Write},
    path::Path,
};

type Point = [f64; 3];
const LAYERS: usize = 175;
fn difference(a: Point, b: Point) -> Point {
    std::array::from_fn(|i| a[i] - b[i])
}

fn cross([x, y, z]: Point, [u, v, w]: Point) -> Point {
    [y * w - z * v, z * u - x * w, x * v - y * u]
}

type Face = [u32; 3];
#[derive(Default)]
struct Mesh {
    positions: Vec<Point>,
    normals: Vec<Point>,
    faces: Vec<Face>,
    // Group-relative index runs for the posterior arm plate.
    back: Vec<[usize; 2]>,
}

fn dot(a: Point, b: Point) -> f64 {
    a.iter().zip(b).map(|(x, y)| x * y).sum()
}
fn length(a: Point) -> f64 {
    dot(a, a).sqrt()
}
fn scale(a: Point, s: f64) -> Point {
    a.map(|x| x * s)
}
fn add(a: Point, b: Point) -> Point {
    std::array::from_fn(|i| a[i] + b[i])
}
fn normalized(a: Point) -> Option<Point> {
    let l = length(a);
    (l > 1e-12).then(|| scale(a, 1. / l))
}

fn append_obj(obj: &str, group: usize, legacy: bool, file: &str, target: &mut Mesh) {
    // Many source files split vertices at normal seams. Weld exact positions
    // within this part only, before quantization. Adjacent bones stay independent.
    // Four labelled right-side sources include tiny disconnected islands
    // across the midline. Refuse to cut across any connected triangle.
    let islands = match file {
        "FMA49012" | "FJ1588" => 8,
        "FJ1595" | "FJ1599" => 20,
        _ => 0,
    };
    let mut omitted = 0;
    let mut unique = BTreeMap::new();
    let mut remap = Vec::new();
    let mut points = Vec::new();
    let mut faces = Vec::new();
    for line in obj.lines() {
        if let Some(s) = line.strip_prefix("v ") {
            let mut words = s.split_whitespace();
            let mut p = std::array::from_fn(|_| words.next().unwrap().parse::<f64>().unwrap());
            if islands > 0 && p[0] > 0. {
                remap.push(u32::MAX);
                continue;
            }
            if legacy {
                p = register_legacy(group, p);
            }
            assert!(p.iter().all(|x| x.is_finite() && x.abs() < 2047.));
            if (10..=21).contains(&group) {
                assert_eq!(p[0] > 0., group % 2 == 1);
            }
            let key = p.map(|v| if v == 0. { 0 } else { v.to_bits() });
            let id = unique.entry(key).or_insert_with(|| {
                let i = u32::try_from(points.len()).unwrap();
                points.push(p);
                i
            });
            remap.push(*id);
        } else if let Some(s) = line.strip_prefix("f ") {
            let mut indices = s
                .split_whitespace()
                .map(|v| v.split('/').next().unwrap().parse::<usize>().unwrap() - 1);
            let face: Face = std::array::from_fn(|_| remap[indices.next().unwrap()]);
            assert!(indices.next().is_none(), "non-triangular input face");
            if face.contains(&u32::MAX) {
                assert_eq!(face, [u32::MAX; 3], "island crosses a connected surface");
                omitted += 1;
            } else {
                faces.push(face);
            }
        }
    }
    assert_eq!(omitted, islands);
    append_surface(&points, faces, target);
}

// The three OpenEar Delta files share one local frame in millimetres. Keep
// their relative positions and size. Map lateral, posterior and superior to
// the corresponding axes of each temporal bone. Each chain is mirrored once.
fn append_ossicle(ply: &str, file: &str, target: &mut Mesh) {
    let (side, bone) = file.split_once('-').unwrap();
    let (x, sign) = match side {
        "R" => (-43.35, -1.),
        "L" => (42.00, 1.),
        _ => panic!("unknown side {side}"),
    };
    let (nv, nf) = match bone {
        "Malleus" | "Incus" => (2000, 3996),
        "Stapes" => (1000, 2000),
        _ => panic!("unknown ossicle {bone}"),
    };
    let mut lines = ply.lines();
    assert_eq!(lines.next(), Some("ply"));
    assert_eq!(lines.next(), Some("format ascii 1.0"));
    let header: Vec<_> = lines.by_ref().take_while(|&s| s != "end_header").collect();
    assert!(header.contains(&format!("element vertex {nv}").as_str()));
    assert!(header.contains(&format!("element face {nf}").as_str()));

    let mut points = Vec::with_capacity(nv);
    for line in lines.by_ref().take(nv) {
        let mut fields = line.split_ascii_whitespace();
        let p = std::array::from_fn(|_| fields.next().unwrap().parse::<f64>().unwrap());
        assert_eq!(fields.count(), 3); // original RGB
        let d = difference(p, [22.43652559, 23.99517521, 33.70280136]);
        let lateral = dot(d, [-0.13304150, 0.76394064, -0.63142273]);
        let posterior = dot(d, [-0.17098554, -0.64522515, -0.74461295]);
        let superior = dot(d, [0.97624992, -0.00889973, -0.21646452]);
        let position = [x + sign * lateral, -85.5 + posterior, 1503.5 + superior];
        assert!((35.0..46.0).contains(&(position[0] * sign)));
        assert!((-89.0..-80.0).contains(&position[1]));
        assert!((1503.0..1512.0).contains(&position[2]));
        points.push(position);
    }
    let mut faces = Vec::with_capacity(nf);
    for line in lines.filter(|s| !s.is_empty()) {
        let mut fields = line.split_ascii_whitespace();
        assert_eq!(fields.next(), Some("3"));
        let f: Face = std::array::from_fn(|_| fields.next().unwrap().parse().unwrap());
        assert!(fields.next().is_none() && f.iter().all(|&j| (j as usize) < nv));
        faces.push(f);
    }
    assert_eq!((points.len(), faces.len()), (nv, nf));
    append_surface(&points, faces, target);
}

fn append_surface(points: &[Point], mut faces: Vec<Face>, target: &mut Mesh) {
    // Establish locally consistent winding, even if an exporter flipped
    // isolated triangles. Non-manifold edges cannot determine sidedness.
    let mut edges = Vec::with_capacity(3 * faces.len());
    for (i, f) in faces.iter().enumerate() {
        for k in 0..3 {
            let (a, b) = (f[k], f[(k + 1) % 3]);
            if a != b {
                edges.push(((a.min(b), a.max(b)), i, a > b));
            }
        }
    }
    edges.sort_unstable();
    let mut links = vec![Vec::new(); faces.len()];
    for group in edges.chunk_by(|a, b| a.0 == b.0) {
        if let [(_, a, u), (_, b, v)] = group {
            if a != b {
                links[*a].push((*b, u == v));
                links[*b].push((*a, u == v));
            }
        }
    }
    let mut flip = vec![None; faces.len()];
    for start in 0..faces.len() {
        if flip[start].is_some() {
            continue;
        }
        let mut stack = vec![start];
        let mut component = Vec::new();
        flip[start] = Some(false);
        while let Some(i) = stack.pop() {
            component.push(i);
            for &(j, reverse) in &links[i] {
                if flip[j].is_none() {
                    flip[j] = Some(flip[i].unwrap() ^ reverse);
                    stack.push(j);
                }
            }
        }
        // Trust the majority of an island. This preserves cavity surfaces.
        if component.iter().filter(|&&i| flip[i] == Some(true)).count() * 2 > component.len() {
            for i in component {
                flip[i] = flip[i].map(|x| !x)
            }
        }
    }
    let centroid = scale(
        points.iter().copied().fold([0.; 3], add),
        1. / points.len() as f64,
    );
    let mut volume = 0.;
    for (face, rev) in faces.iter_mut().zip(flip) {
        if rev.unwrap() {
            face.swap(1, 2);
        }
        let [a, b, c] = face.map(|i| difference(points[i as usize], centroid));
        volume += dot(a, cross(b, c));
    }
    if volume < 0. {
        for face in &mut faces {
            face.swap(1, 2);
        }
    }
    // Corner angles weight the shared normals independently of which
    // diagonal the triangulator chose. Accumulate in millimetre precision.
    let mut normals = vec![[0.; 3]; points.len()];
    let mut fallback = vec![[0.; 3]; points.len()];
    for f in &faces {
        let p = f.map(|j| points[j as usize]);
        let cross_n = cross(difference(p[1], p[0]), difference(p[2], p[0]));
        let Some(n) = normalized(cross_n) else {
            continue;
        };
        let twice_area = length(cross_n);
        for k in 0..3 {
            let j = f[k] as usize;
            let a = difference(p[(k + 1) % 3], p[k]);
            let b = difference(p[(k + 2) % 3], p[k]);
            let angle = twice_area.atan2(dot(a, b));
            normals[j] = add(normals[j], scale(n, angle));
            fallback[j] = n;
        }
    }
    let start = u32::try_from(target.positions.len()).unwrap();
    for (i, &p) in points.iter().enumerate() {
        let n = normalized(normals[i])
            .or_else(|| normalized(fallback[i]))
            .unwrap_or([0., -1., 0.]);
        target.positions.push(p);
        target.normals.push(n);
    }
    target
        .faces
        .extend(faces.into_iter().map(|f| f.map(|i| i + start)));
}

fn write_mesh(meshes: &[Mesh], output: &Path) -> io::Result<()> {
    let vertices = meshes.iter().map(|m| m.positions.len()).sum::<usize>();
    let indices = meshes.iter().map(|m| m.faces.len() * 3).sum::<usize>();
    let mut out = BufWriter::new(fs::File::create(output)?);
    for n in [vertices, indices] {
        out.write_all(&u32::try_from(n).unwrap().to_le_bytes())?;
    }
    for (group, m) in meshes.iter().enumerate() {
        assert_eq!(m.positions.len(), m.normals.len());
        for (&p, &n) in m.positions.iter().zip(&m.normals) {
            let [x, y, z] = p.map(|x| (x * 16.).round() as i16);
            let [nx, ny, nz] = n.map(|x| (x * 32767.).round() as i16);
            for word in [x, y, z, group as i16, nx, ny, nz, 0] {
                out.write_all(&word.to_le_bytes())?;
            }
        }
    }
    let (mut base, mut offset) = (0u32, 0);
    for (group, m) in meshes.iter().enumerate() {
        assert!(!m.faces.is_empty());
        for &i in m.faces.iter().flatten() {
            assert!((i as usize) < m.positions.len());
            out.write_all(&(i + base).to_le_bytes())?;
        }
        println!(
            "{group:2}\t{base:7}\t{:7}\t{offset:8}\t{:8}",
            m.positions.len(),
            m.faces.len() * 3
        );
        base += m.positions.len() as u32;
        offset += m.faces.len() * 3;
    }
    out.flush()?;
    eprintln!(
        "{vertices} vertices, {indices} indices, {} triangles",
        indices / 3
    );
    Ok(())
}

fn main() -> io::Result<()> {
    let args: Vec<_> = env::args_os().collect();
    assert_eq!(
        args.len(),
        4,
        "usage: pack PART_OF_DIR EXTRA_DIR OUTPUT_BIN"
    );
    let base = Path::new(&args[1]);
    let extras = Path::new(&args[2]);
    let mut meshes: [Mesh; LAYERS] = std::array::from_fn(|_| Mesh::default());
    verify_links();
    let mut cuts = vec![];
    let mut parts = [0usize; LAYERS];
    let mut teeth = [0; 2];
    let mut seen = std::collections::BTreeSet::new();
    for row in include_str!("manifest.tsv").lines().skip(1) {
        let mut fields = row.split('\t');
        let id: usize = fields.next().unwrap().parse().unwrap();
        let source = fields.next().unwrap();
        let file = fields.next().unwrap();
        let label = fields.next().unwrap();
        assert!(seen.insert(file), "duplicate mesh {file}");
        assert!(!label.is_empty());
        if label.ends_with(" tooth") {
            let lower = label.contains(" lower ");
            assert_ne!(lower, label.contains(" upper "));
            assert_eq!(id, if lower { 25 } else { 1 });
            teeth[usize::from(lower)] += 1;
        }
        cuts.push((id, file, meshes[id].faces.len() * 3));
        if source == "OpenEar Delta" {
            assert_eq!(id, 1);
            let (_, bone) = file.split_once('-').unwrap();
            let ply = fs::read_to_string(extras.join("OpenEar").join(format!("{bone}.ply")))?;
            append_ossicle(&ply, file, &mut meshes[id]);
            parts[id] += 1;
            continue;
        }
        let dir = match source {
            "4.0 PART-OF" => base.join("partof_BP3D_4.0_obj_99"),
            "4.0 IS-A" => extras.join("isa_BP3D_4.0_obj_99"),
            "3.0" => extras.join("BodyParts3D_3.0_obj_99"),
            _ => panic!("Unknown source {source}"),
        };
        let obj = fs::read_to_string(dir.join(format!("{file}.obj")))?;
        if source != "3.0" {
            let supplied = obj
                .lines()
                .find_map(|l| l.strip_prefix("# English name : "))
                .unwrap();
            assert_eq!(supplied, label, "label mismatch on {file}");
        }
        let before = meshes[id].faces.len();
        append_obj(&obj, id, source == "3.0", file, &mut meshes[id]);
        assert!(meshes[id].faces.len() > before, "empty OBJ {file}");
        // Preserve the source boundaries in the draw table. Selecting
        // anatomy by projected depth alone also reveals anterior flexors
        // around the edges, particularly when a forearm rolls.
        let part = file.trim_end_matches('M');
        let posterior = match id {
            135 | 136 => matches!(part, "FJ1467" | "FJ1513"), // acromial and spinal deltoid
            143 | 144 => matches!(part, "FJ1477" | "FJ1479" | "FJ1480"), // triceps
            145 | 146 => matches!(
                part,
                "FJ1472" | "FJ1485" | "FJ1487" | "FJ1489" | "FJ1490" | "FJ1492" | "FJ1505"
            ),
            147 | 148 => part == "FJ1509", // dorsal interossei
            _ => false,
        };
        if posterior {
            let end = meshes[id].faces.len() * 3;
            match meshes[id].back.last_mut() {
                Some(run) if run[1] == before * 3 => run[1] = end,
                _ => meshes[id].back.push([before * 3, end]),
            }
        }
        parts[id] += 1;
    }
    assert_eq!(
        &parts[10..30],
        &[1, 1, 2, 2, 8, 8, 1, 1, 3, 3, 7, 7, 5, 1, 1, 15, 1, 1, 1, 1]
    );
    assert_eq!(teeth, [14, 14]);
    assert_eq!(parts[1], 21 + 14 + 6); // skull without mandible, teeth, ossicles
    for side in ["R", "L"] {
        for bone in ["Malleus", "Incus", "Stapes"] {
            assert!(seen.contains(format!("{side}-{bone}").as_str()));
        }
    }
    assert!(parts[30..106].iter().all(|&x| x == 1));
    assert_eq!(parts[106], 1);
    assert!(parts[107..130].iter().all(|&x| x == 2));
    assert_eq!(parts[130], 3);
    assert_eq!(&parts[172..], &[2, 2, 1]); // paired scalp bellies and galea
    assert!(parts.iter().all(|n| *n > 0));
    println!("ID\t VStart\t VCount\t  IStart\t  ICount");
    let output = Path::new(&args[3]);
    write_mesh(&meshes, output)?;
    verify(output)?;
    // Record source boundaries before the 175 pose groups lose their object names.
    // Index offsets refer to the final packed triangle array, including repaired faces.
    cuts.sort_by_key(|row| row.0);
    let mut out = BufWriter::new(fs::File::create(output.with_file_name("surfaces.tsv"))?);
    writeln!(out, "id\tstart\tcount")?;
    let mut base = 0;
    for (i, &(group, file, start)) in cuts.iter().enumerate() {
        let end = match cuts.get(i + 1) {
            Some(&(next, _, offset)) if group == next => offset,
            _ => meshes[group].faces.len() * 3,
        };
        assert!(end > start);
        writeln!(out, "{file}\t{}\t{}", base + start, end - start)?;
        if end == meshes[group].faces.len() * 3 {
            base += end;
        }
    }
    out.flush()?;
    write_parts(&meshes, &output.with_file_name("parts.json"))
}

fn verify_links() {
    let rows: Vec<Vec<_>> = include_str!("layers.tsv")
        .lines()
        .skip(1)
        .map(|row| row.split('\t').collect())
        .collect();
    assert_eq!(rows.len(), LAYERS);
    for i in 0..LAYERS {
        let mut node = i as i32;
        let mut visited = [false; LAYERS];
        while node != -1 {
            let id = usize::try_from(node).unwrap();
            assert!(!visited[id], "parent cycle at {i}");
            visited[id] = true;
            node = rows[id][2].parse().unwrap();
        }
    }
    let link = |i: usize, j: usize| {
        assert_eq!(&rows[i][6..9], &rows[j][3..6], "discontinuity {i} to {j}");
    };
    for base in [30, 49, 68, 87] {
        for digit in [0, 3, 7, 11, 15] {
            let from = base + digit;
            let count = if digit == 0 { 3 } else { 4 };
            for i in from..from + count - 1 {
                link(i, i + 1);
            }
        }
    }
    for g in 107..=130 {
        link(g, g - 1);
    }
}

fn write_parts(meshes: &[Mesh], path: &Path) -> io::Result<()> {
    let mut out = BufWriter::new(fs::File::create(path)?);
    let mut rows = include_str!("layers.tsv").lines().skip(1);
    writeln!(out, "[")?;
    for (id, mesh) in meshes.iter().enumerate() {
        let line = rows.next().unwrap();
        let fields: Vec<_> = line.split('\t').collect();
        assert_eq!(fields[0].parse::<usize>().unwrap(), id);
        let name = fields[1];
        assert!(
            name.chars()
                .all(|c| c.is_alphanumeric() || " .-/()".contains(c)),
            "bad name {name}"
        );
        let parent: i32 = fields[2].parse().unwrap();
        assert!((-1..LAYERS as i32).contains(&parent) && parent != id as i32);
        let mut lo = [f64::INFINITY; 3];
        let mut hi = [f64::NEG_INFINITY; 3];
        for p in &mesh.positions {
            for j in 0..3 {
                let coord = (p[j] * 16.).round() / 16.;
                lo[j] = lo[j].min(coord);
                hi[j] = hi[j].max(coord);
            }
        }
        let (pivot, tip) = if fields.len() == 9 {
            let point =
                |n: usize| -> Point { std::array::from_fn(|i| fields[n + i].parse().unwrap()) };
            (point(3), point(6))
        } else {
            assert_eq!(fields.len(), 3);
            let center = scale(add(lo, hi), 0.5);
            (center, center)
        };
        let comma = if id + 1 == meshes.len() { "" } else { "," };
        let ranges = if matches!(id, 135 | 136 | 143..=148) {
            let count = match id {
                145 | 146 => 3,
                147 | 148 => 1,
                _ => 2,
            };
            assert_eq!(mesh.back.len(), count);
            format!(",\"back\":{:?}", mesh.back)
        } else {
            String::new()
        };
        writeln!(out,"{{\"id\":{id},\"name\":\"{name}\",\"min\":{lo:?},\"max\":{hi:?},\"pivot\":{pivot:?},\"tip\":{tip:?},\"parent\":{parent}{ranges}}}{comma}")?;
    }
    assert!(rows.next().is_none());
    writeln!(out, "]")?;
    out.flush()
}
fn verify(path: &Path) -> io::Result<()> {
    let data = fs::read(path)?;
    let read = |s: &[u8]| u32::from_le_bytes(s[..4].try_into().unwrap()) as usize;
    let (nv, ni) = (read(&data), read(&data[4..]));
    assert_eq!(data.len(), 8 + 16 * nv + 4 * ni);
    assert_eq!(ni % 3, 0);
    let (v, i) = data[8..].split_at(16 * nv);
    let mut labels = Vec::with_capacity(nv);
    let mut prev = 0;
    for rec in v.chunks_exact(16) {
        let [x, _, z, g, a, b, c, pad]: [i16; 8] =
            std::array::from_fn(|j| i16::from_le_bytes([rec[j * 2], rec[j * 2 + 1]]));
        assert_eq!(pad, 0);
        assert!((length([a, b, c].map(f64::from)) - 32767.).abs() < 1.);
        assert!(g == prev || g == prev + 1);
        prev = g;
        labels.push(g);
        match g {
            1 => assert!((1420 * 16..1640 * 16).contains(&z)),
            3 => assert!((1095 * 16..1400 * 16).contains(&z)),
            10..=21 | 26..=29 => assert_eq!(x > 0, g % 2 == 1),
            30..=48 | 68..=86 => assert!(x < 0),
            49..=67 | 87..=105 => assert!(x > 0),
            25 => assert!((1420 * 16..1507 * 16).contains(&z)),
            22 => assert!((1095 * 16..1360 * 16).contains(&z)),
            23 => assert!((1170 * 16..1270 * 16).contains(&z)),
            24 => assert!((1355 * 16..1485 * 16).contains(&z)),
            172 => assert!((1510 * 16..1550 * 16).contains(&z)),
            173 => assert!((1530 * 16..1606 * 16).contains(&z)),
            174 => assert!((1525 * 16..1640 * 16).contains(&z)),
            _ => {}
        }
    }
    let mut counts = [0usize; LAYERS];
    prev = 0;
    for face in i.chunks_exact(12) {
        let [a, b, c]: [i16; 3] = std::array::from_fn(|j| labels[read(&face[j * 4..])]);
        assert_eq!(a, b);
        assert_eq!(a, c);
        assert!(a == prev || a == prev + 1);
        prev = a;
        counts[a as usize] += 1;
    }
    assert!(counts.iter().all(|&n| n > 0));
    Ok(())
}

// BodyParts3D 3.0 → 4.0, both in millimetres. Robust affine ICP on paired
// thoracic structures, centring both clouds at (0, −90, 1250). See README.
fn register_lung([x, y, z]: Point) -> Point {
    let y = y + 90.;
    let z = z - 1250.;
    [
        0.986497599 * x + 0.001498805 * y + 0.001085023 * z + 0.552127191,
        -0.000868652 * x + 1.004960800 * y - 0.005931032 * z + 0.477340146 - 90.,
        -0.000951928 * x - 0.039345079 * y + 0.980472450 * z - 17.8368675 + 1250.,
    ]
}

// Frozen affine fits on corresponding skeletal geometry. Each row maps
// source x,y,z,1 to a target coordinate in millimetres.
fn register_legacy(group: usize, [x, y, z]: Point) -> Point {
    let matrix = match group {
        22 => return register_lung([x, y, z]),
        131..=132 | 167..=174 => [
            [1.0585631888, -0.0001635565, 6.65953e-05, -0.1045147448],
            [0.0009171796, 1.0586198392, 0.0009972938, 14.0401781109],
            [0.0011469957, 9.01298e-05, 1.0594551889, -99.3690347102],
        ],
        159 => [
            [1.0785877606, -0.0047753866, -0.0013240775, 0.4308943152],
            [-0.0008035073, 0.9939629814, -0.0124453378, 22.4759648304],
            [-0.0014759508, -0.0036054198, 0.9935723825, -2.6242769712],
        ],
        141..=142 | 157..=158 => [
            [0.98179058, -0.0047472892, 0.000727074, -1.1143969589],
            [0.0013229671, 1.0037996903, -0.0274854267, 34.3072397711],
            [8.32529e-05, -0.0360296576, 0.9725210808, 13.1064011755],
        ],
        _ => panic!("Unknown legacy region {group}"),
    };
    matrix.map(|[a, b, c, d]| a * x + b * y + c * z + d)
}
