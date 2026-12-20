# Anatomy for the live mirror

The application loads the bundled `Resources/mesh.bin` and `Resources/parts.json` offline. Attribution lives beside them in `Anatomy.txt`. Rebuilding the binary is optional.

Run `./rebuild.sh` here with Rust, curl, unzip and shasum. The script downloads about 342 MB from the two dated BodyParts3D releases and the OpenEar Delta record into `sources/`, verifies the selected inputs and rebuilds the model. It verifies both output hashes before replacing the bundle resources. The atlas packer uses stable Rust with no dependencies. To run it manually against already unpacked sources, use the following commands.

```sh
rustc --edition 2021 -D warnings -O pack.rs -o sources/pack
sources/pack sources sources sources/mesh.bin > sources/groups.txt
```

The first directory contains the 4.0 PART-OF catalog and OBJ directory. The second contains the 4.0 IS-A and 3.0 OBJ directories and the OpenEar PLY directory. These can be the same folder. The Rust compiler embeds `manifest.tsv` and `layers.tsv` as build inputs. The former specifies each retained instance and its source file. The latter specifies names, parent indices and reference pivots. The packer writes the JSON beside the binary. The manifest selects 690 PART-OF surfaces, 280 IS-A surfaces, 59 surfaces from 3.0 and six middle-ear bones from three OpenEar surfaces.

## Individual structures

The packer records one contiguous index run per source surface in `surfaces.tsv`. Its 1,035 entries cover every triangle of the live atlas in order. The live layer boundaries stay intact. Rebuilding also runs `focus.py` to join these ranges, reference pivots and the 24 edited stops in `tour.tsv` into `Resources/Focus.tsv`. All four native clients read the same catalog.

Run `python3 Atlas/focus.py --check` from the repository root to compare the generated catalog with the bundled file without downloading geometry. Run it without `--check` to regenerate. Each range contains a start and a count in 32-bit indices. Positions and radii are in millimetres. Joint targets reuse bone ranges and limit illumination to the neighborhood of the center. Their centers are approximations on this atlas. See [Study](../docs/study.md) for limitations.

## Data layout

The 56,850,576-byte file is little-endian. It starts with two unsigned 32-bit integers giving the vertex count (1,423,273) and index count (8,519,550). There are 2,839,850 triangles.

Each 16-byte vertex consists of eight signed 16-bit integers. Divide x, y and z by 16 for millimetres. The fourth value is the unscaled group number. Divide the next three components by 32,767 to recover the outward unit normal. The last field is reserved and zero. The vertex array is followed by unsigned 32-bit indices into that array, three per triangle, with no padding. Both arrays are sorted into contiguous groups. In `groups.txt`, VStart and VCount are measured in vertices, IStart and ICount in indices. The object table in `manifest.tsv` lists all 1,035 retained instances.

Positive x points to the subject’s left, negative y is anterior and positive z is superior. A mirror image places the subject’s left on the viewer’s left.

For groups 135–136 and 143–148 the optional `back` field in `parts.json` records pairs of group-relative index offsets. Each run includes the first offset and excludes the second. The packer takes those boundaries from the original OBJ files, merging adjacent runs. Back draws the acromial and spinal deltoid, all three triceps heads, anconeus, brachioradialis, wrist and finger extensors, supinator and dorsal interossei. The other plates use the complete groups. The vertex and index buffers are identical for every view.

| Group | Anatomy |
|---|---|
| 0 | 24 ribs, sternum and costal cartilage |
| 1 | Cranium, facial bones, six auditory ossicles and 14 upper teeth |
| 2 | Cardiac cavities, valves, atrial walls, papillary muscles and coronary vessels |
| 3 | Trachea, bronchi and pulmonary branches |
| 4 | Diaphragm |
| 5 | Ascending aorta, aortic arch, superior vena cava and pulmonary trunk |
| 6 | Kidneys |
| 7 | Stomach |
| 8 | Liver segments |
| 9 | Levator scapulae and rhomboid muscles |
| 10 / 11 | Right / left humerus |
| 12 / 13 | Right / left radius and ulna |
| 14 / 15 | Right / left carpals, eight per hand |
| 16 / 17 | Right / left femur |
| 18 / 19 | Right / left tibia, fibula and patella |
| 20 / 21 | Right / left tarsals, seven per foot |
| 22 | Five lung lobes |
| 23 | Ventricular wall |
| 24 | Hyoid |
| 25 | Mandible and 14 lower teeth |
| 26 / 27 | Right / left clavicle |
| 28 / 29 | Right / left scapula |
| 30–48 / 49–67 | Right / left metacarpals and finger phalanges |
| 68–86 / 87–105 | Right / left metatarsals and toe phalanges |
| 106–112 | C1–C7 |
| 113–124 | T1–T12 |
| 125–129 | L1–L5 |
| 130 | Hip bones and the combined sacrum and coccyx |
| 131 / 132 | Right / left masticatory and suprahyoid muscles |
| 133 / 134 | Right / left neck muscles |
| 135 / 136 | Right / left deltoid |
| 137 / 138 | Right / left rotator cuff and teres major |
| 139 / 140 | Right / left pectorals |
| 141 / 142 | Right / left abdominal wall and psoas |
| 143 / 144 | Right / left upper arm |
| 145 / 146 | Right / left forearm |
| 147 / 148 | Right / left intrinsic hand muscles |
| 149 / 150 | Right / left gluteals, deep rotators and iliacus |
| 151 / 152 | Right / left thigh muscles |
| 153 / 154 | Right / left lower leg muscles |
| 155 / 156 | Right / left foot muscles |
| 157 / 158 | Right / left back muscles |
| 159 | Paired pubococcygeus, puborectalis, iliococcygeus and coccygeus |
| 160–165 | Pancreas, spleen, bladder, gallbladder, esophagus and tongue |
| 166 | Brain, 50 surfaces including gyri, cerebral white matter, cerebellum and brainstem |
| 167 / 168 | Right / left facial expression muscles |
| 169 | Orbicularis oris |
| 170 / 171 | Right / left temporalis |
| 172 | Occipitalis, paired posterior bellies |
| 173 | Frontalis, paired anterior bellies |
| 174 | Galea aponeurotica, the sheet joining the scalp bellies |

## Joint contract and inventory

The runtime JSON is an array indexed by group ID. Each row gives the ID, name, parent, minimum and maximum quantized bounds, pivot and tip. Vectors use atlas x, y and z in millimetres. A parent of −1 denotes a root. The parent field names the segment to which a surface is attached. For rigid regional overlays without an independent pivot the tip and pivot coincide at the region center.

Digit chains start at offsets 0, 3, 7, 11 and 15 from each hand or foot base. Each chain starts at its metacarpal or metatarsal, followed by proximal, middle and distal phalanges. Thumbs and great toes skip the middle phalanx. Every tip matches the next pivot within the chain. The initial joint was estimated from the nearest surface patches of the carpal or tarsal block and the metacarpal or metatarsal. Other joints use the paired adjacent bones. The terminal point averages the farthest tenth of the distal phalanx along its axis. Group 14 or 15 runs from wrist to middle-finger knuckle. Group 20 or 21 runs from ankle to the posterior calcaneus.

Each hand contains 8 carpals, 5 metacarpals and 14 phalanges. Each foot contains 7 tarsals, 5 metatarsals and 14 phalanges. The 24 mobile vertebrae are separate rigid groups. Each level from C2 through L5 carries its inferior disc, with FJ3211 assigned to T12–L1 by position. The inferior disc center is the pivot and the superior adjoining link is the tip. The pelvic tip meets L5 at the lumbosacral disc. There is no C1–C2 disc.

The conventional adult inventory of 206 bones is represented by 199 named BodyParts3D bones, the coccygeal portion of FJ3393 and six auditory ossicles. This count treats the three sternal components as one bone. The reference catalog calls FJ3393 “Sacrum”. Its posterior surface shows a narrow, segmented coccygeal tail below the sacral horns extending to z = 782.84. A connectivity check found a single continuous mesh. Group 130 retains the complete surface. The 28 teeth, 23 intervertebral discs and cartilage surfaces are counted separately. The muscle groups contain 319 component meshes, including individual heads of some muscles.

## Registration

The [OpenEar Delta release](https://doi.org/10.5281/zenodo.4362584) supplies a malleus, incus and stapes in one coordinate frame. The packer retains their scale and relative placement, drops vertex colors and mirrors the chain for the opposite side. The six manifest IDs use a side prefix and the PLY basename. The source tympanic membrane centroid (22.43653, 23.99518, 33.70280) provides the reference origin. The superior axis points from that centroid to the midpoint of the malleus and incus heads, measured from vertices above source x = 28.75. The projected malleus-to-incus vector establishes posterior. The lateral direction points away from the stapes. The basis in `append_ossicle` places the two chains just medial to the canal impressions in FJ3386 and FJ3281, with respective membrane anchors at (−43.35, −85.5, 1503.5) and (42.00, −85.5, 1503.5). These six instances add 19,984 triangles. Each has positive signed volume and zero collapsed triangles after quantization.

The following approximate pivots were read from reference bone and eye geometry. In paired entries, the subject's right takes the negative x value. Joint pivots are estimates. The camera coordinates used by the renderer depend on its projection and tracking model.

| Landmark | x | y | z |
|---|---:|---:|---:|
| Corneal center | ±30 | −164 | 1518 |
| Iris center | −31.08 / +29.76 | −161.16 | 1517.74 |
| Vitreous center | −30.46 / +29.16 | −150.65 | 1518.06 |
| Mandibular hinge | −45.1 / +43.85 | −95.18 / −95.22 | 1500.55 / 1500.68 |
| Incisal edge, approximate | −0.6 | −179 | 1453 |
| Mandibular angle | ±42 | −110 | 1450 |
| Chin, inferior border | 0 | −166 | 1422 |
| Chin, anterior edge | −3 | −174 | 1443 |
| Nasal bridge | 0 | −179 | 1518 |
| C1 | 0 | −64 | 1472 |
| C7 | 0 | −56 | 1378 |
| Sternoclavicular joint | −17.12 / +16.22 | −137.31 / −137.13 | 1314.78 / 1315.17 |
| Acromioclavicular joint | −144.04 / +143.03 | −67.68 / −67.02 | 1346.83 / 1346.30 |
| Humeral head | −162.37 / +161.68 | −75.68 / −75.45 | 1315.47 / 1315.60 |
| Elbow | ±212 | −69 | 1040 |
| Wrist | ±252 | −116 | 810 |
| Third metacarpal center | ±262 | −128 | 753 |
| Femoral head | ±87 | −80 | 811 |
| Knee | ±73 | −82 | 374 |
| Ankle | ±74 | −74 | −3 |
| Third metatarsal center | ±116 | −149 | −45 |

The paired values above are ordered right then left. Estimates for the sternoclavicular and acromioclavicular joints average the two opposing patches of mesh within 4 mm of their closest approach. The humeral pivot uses a least-squares sphere fit to the proximal articular surface above z = 1300 and within 166 mm of the midline. Jaw pivots use centroids of the superior condylar regions. Their decimal places describe arithmetic on this specific model. The coordinates cannot establish the accuracy of a camera fit to an individual.

The 4.0 IS-A hierarchy supplies all 28 permanent teeth present under FMA12516, files FJ1254 through FJ1281. The PART-OF skeleton omits these teeth. The packer checks the upper and lower arch labels against the manifest and verifies 14 teeth per arch. The source has no separate third molars. Upper teeth move with group 1 and lower teeth move with group 25. Group 25 shares an axis through the mandibular condyles, with positive rotation about x opening the jaw. Groups 26 through 29 retain their original rest alignment in the thorax.

Release 4.0's PART-OF lung hierarchy describes branches without the lung shells. The IS-A archive supplies the additional ventricular wall, FJ2428. Five lobe surfaces from 3.0 are mapped to 4.0 by the fixed affine transform in `register_lung`. I fit it by iterative closest point registration on corresponding first, sixth and tenth ribs on both sides, manubrium, sternal body, T3, T5, T10 and diaphragm. Each iteration matched 160 sampled vertices per source structure to the nearest vertices of the same structure in 4.0, with reduced weight for distances above 4 mm. Both coordinate systems were centered on (0, −90, 1250) mm. The initial shift was −16 mm along z. The final fit after 20 iterations is approximate, especially at the diaphragm. The lobes are static reference surfaces.

The packer excludes ocular tissues and one duplicate hyoid, and omits FJ2041 and FJ2044. The source catalog assigns the latter two meshes to the right upper lung, while both sit entirely below the lung beside the kidney.

Additional 3.0 surfaces use three fixed affine fits in `register_legacy`. The head fit uses the mandible, frontal and occipital bones, and paired temporal, zygomatic, maxillary and parietal bones. The pelvic fit uses the hip bones, sacrum and L5. The trunk fit adds the sternum, paired sixth and tenth ribs, L1, L3, T10 and both clavicles. Initial least squares on bounding box landmarks was followed by 15 iterations of nearest-neighbor registration within the corresponding bones, sampling up to 220 distinct reference vertices per structure with reduced weights above 3 mm. The resulting median nearest-vertex distances for the sampled reference bones were 0.44 mm for the head, 2.12 mm for the pelvis and 2.52 mm for the trunk. These measure alignment between source releases.

## Scalp

The [BodyParts3D 3.0 catalog](https://dbarchive.biosciencedbc.jp/data/bodyparts3d/20110915/parts_list_e.txt) identifies FMA46761 and FMA46762 as right and left occipitalis, FMA46759 and FMA46760 as right and left frontalis, and FMA46768 as the aponeurosis of epicranius. The five original OBJ surfaces use the same head registration as the paired temporalis muscles. They form three skull-parented groups with independent materials. The aponeurosis spans the crown between the two muscle pairs. The highest scalp vertex is at z = 1638.5 mm, 2.25 mm above the highest point of the cranium. The existing vertices, normals, indices and group records for groups 0–171 are unchanged.

## Surface processing and verification

The packer welds coincident vertices within each OBJ before quantization. The OpenEar PLY files already use shared indices. It discards 56 isolated triangles on the opposite side of four right-side source muscles, FMA49012, FJ1588, FJ1595 and FJ1599. It asserts no connected triangle crosses the exclusion boundary. It reconciles winding across shared manifold edges, preserves the majority winding of each island and checks the signed volume of each object to orient it outward. It accumulates corner-angle-weighted normals from full-precision coordinates. All regional registrations precede normal calculation.

The verifier reads back the binary and checks its byte count, index bounds, triangle group consistency, group ordering, nonempty layers, unit normal lengths, limb sides and selected anatomical bounds. At 1/16 mm precision 6,311 of 2,839,850 triangles have zero area. The file retains these index triples for correspondence with the source. They generate no visible fragments. The packer verifies an acyclic parent graph, continuous digit and spinal links and the number of bones in each hand and foot. A frontal depth check of the original groups 0–171 found anterior-facing normals on 99.71% of visible whole-body pixels.
