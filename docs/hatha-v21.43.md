# Keeping each overlay with its person

Mirror 21.43 handles brief left-right detection errors during a crossing. This comparison uses 21.42 (`3c7dd8e`) as the baseline. All inputs were synthetic or public fixtures. The app applied no corrections to solo detections.

## What failed

In a four-person replay at 39 Hz, the detector exchanged one person's left and right labels for two frames. The tracker assigned two people each other's identities for the rest of the clip. Across 72 independent clips with label errors, this accounted for 124 of the 126 incorrect person-frames. The new build had two incorrect person-frames and no incorrect final identities in that set.

The tracker now compares the measured shoulder and hip axes with the preceding observation of each candidate. An abrupt reversal across a wide span can be a label swap. A narrowing pair before an interruption suggests a real turn. Corrections require both measured endpoints, a gap no longer than 400 ms and original evidence no older than the half-second track lifetime. A correction cannot renew that evidence. The lead and guest fits use the reordered torso measurements. Raw positions and confidence values remain available for verification.

A noisy first detection could also be backwards. In the low-light replay, the first solution kept two people's shoulders reversed after they came back into view. The detector found five people, but only three rigs remained. Replaying the same assignments with the correction disabled restored all five. The final guard rejects any correction that would make strongly agreeing shoulder and hip axes point against one another. A new test starts with reversed shoulders and almost edge-on hips, then supplies consistent front-facing detections.

A separate failure let a much closer entrant claim an existing ID in 25 ms. For short intervals with enough common landmarks, the tracker rejects a large change in their spread. In one five-person occlusion course the largest handoff between people fell from 2,107 to 617 mm. With turning and occlusion combined it still reached 1,619 mm.

## Group results

[Association results](crowd-v21.43.csv) count each visible person once per frame. A wrong identity, replacement ID or missing output counts as one failure. Visibility comes from the test input. These scores start after detection and do not measure detector recall.

| Projected 3–5 person crossings | Visible observations | Errors in 21.42 | Errors in 21.43 |
| --- | ---: | ---: | ---: |
| Group control | 460,904 | 2,303 | 2,303 |
| Moving arms and heads | 432,616 | 3,238 | 3,238 |
| Intermittent face loss | 426,980 | 4,574 | 4,574 |
| Brief reversed labels, independent movement | 432,566 | 12,752 | 3,244 |
| Reversed labels with different timing and face loss | 415,570 | 12,959 | 5,737 |
| Two people with label errors, fresh seeds after code freeze | 438,330 | 43,221 | 7,998 |

Each set has 1,080 clips. The permanent `--swaps` test covers the fourth row. Wrong primary observations fell from 2,211 to 573, and wrong primary at the end from 49 clips to 14. Clean crossings in this set stayed error-free. Crop errors fell from 3,680 to 469. Fast rotations with intermittent loss of one shoulder regressed from 52 to 522 wrong observations. The longest transfer in this set still lasted 2.125 seconds. Both two-person controls and all three original group score files were byte-identical across builds.

Testing genuine turns caught a flaw in the first solution. Comparing against the smoothed axes could lock a person backward after a turn. Even with unsmoothed axes, missing profile could lead to 2,428 incorrect adjustments in 215,640 visible observations. The final version left every correct label alone in those 3,840 clips and in 1,152 more turns with noise and intermittent detections. This checks labeling before pose fitting.

## Does anyone stay on screen?

A separate test followed the torso transforms supplied to the renderer during 11,304 frames with deliberately corrupted labels. Both versions kept at least one overlay in every frame. Frames with every observed person's torso center within one quarter of their projected shoulder width increased from 10,911 to 11,110. Frames with no center that close fell from 19 to five.

Across 26,275 person-frames, missing rigs increased from 83 to 87, while misplaced centers fell from 324 to 107. Changes in position error larger than 22% of shoulder width fell from 83 to 15. The worst one-frame change grew from 56.9 to 136.6 px. A separate 87,682-observation placement control without injected swaps remained unchanged, with 137 missing and 371 misplaced. Torso corrections do not repair simultaneous limb label mistakes. If the detector reports only one person during a crossing, the solo fit can still lose the group correction.

The worst jump followed a three-frame shoulder loss during a label reversal. In the three-person test at 15 Hz, seed 22, the lead retained its ID, but its torso missed by 135 px at frame 34 and snapped back to within 3 px at frame 35. In an earlier prototype, retaining a complete axis for a quarter second after one endpoint disappeared helped this case. It also reversed valid labels on 10,060 of 333,312 observations in a new partial-turn check. The shipped tracker made zero such changes in that check, so the extra retention was rejected.

The offline Vision grid produced five overlays for five people and four for six. With simulated dim lighting, blur and grain, both the continuous and reset tests produced at least one overlay in 108 of 108 frames and at least two in 104. Neither count changed from 21.42.

A harder test moved a foreground figure across groups of two, three and five under changing exposure and motion blur. Both versions kept at least one rig in all 216 frames and two or more in 211. The count reached the background group size in 130 frames. In the dimmest five-person sequence, all five overlays returned on frame 19 after the passerby left. A foreground figure can obscure or replace a background figure. These tests cannot establish performance in a live room.

## Paired motion controls

[Per-course measurements](hatha-v21.43.csv) include world and image errors, orientation, scale, velocity, missing joints, planted steps and collision checks in each view. Both 138-course summaries and 14 focused regression summaries matched the previous build byte for byte. Each seed ran 220,896 frames. Ten rejected calibrations per seed count as zero in the course mean.

| Seed | Within 100 mm, course mean | Missing relative joints | Missing world estimates | Mean of per-course 95th percentile world errors | Largest planted step |
| --- | ---: | ---: | ---: | ---: | ---: |
| 214301 | 73.72% | 256,731 | 287,798 | 135.3 mm | 265.9 mm |
| 31413173 | 75.26% | 171,330 | 187,052 | 134.1 mm | 348.4 mm |

The two views score 12 joints each per frame. Missing counts overlap. Neither run recorded a detached bone, stale frame or intersection in the rib proxy. The proxy checks cannot exclude mesh intersections. The largest world error was a right wrist at frame 1,841 of the 720/sensor replay below. The Mac missed by 42 px and 1,015 mm in 3D. The phone missed by 557 px and 904 mm. This depth error remains open.

## Reproduce

Use the Apple silicon setup in the [README](../README.md). The local synthetic reports archive includes the additional challenge scripts and per-frame scores.

```sh
scripts/test-crowd.sh
MIRROR_CROWD_EXTENDED=1 scripts/test-crowd.sh
mkdir -p build/comparison
git show 3c7dd8e:Sources/Camera.swift >build/comparison/old-camera.swift
for mode in --group --turns --hidden --swaps; do
  scripts/test-crowd.sh "$mode" build/comparison/old-camera.swift
  scripts/test-crowd.sh "$mode"
done
scripts/test.sh --render
scripts/test-hatha.sh build/tests 214301
scripts/test-hatha.sh build/tests 31413173
scripts/test-hatha.sh build/tests 214301 mac-720-phone-sensor-r-field
```
