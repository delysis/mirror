# Keeping smaller people visible in groups

Mirror 21.45 often detected all three people and still showed only two overlays. In a dim three-person replay the smaller person had 19 landmarks, shoulders 42 pixels apart and hips 75 pixels below the shoulders. At 720p the 43.2-pixel minimum rejected this fit before the renderer saw it. The old registration check accounted for 19 of 24 missing overlays during unobscured frames. The five other frames lacked a third observation.

[Registration](../Sources/Registration.swift) now accepts a smaller person in a [separated group](../Sources/Session.swift) when the nose, both hips and both shoulders have confidence of at least 0.4 and the torso passes the full geometry checks. The new floor is the larger of 26 pixels and 4% of the shorter image dimension. A partial view still needs the original 6% floor. Solo feeds and unresolved multi-person input keep their previous behavior. The [registration tests](../Tests/RegistrationChecks.swift) cover missing, weak and inconsistent landmarks. The [session test](../Tests/CrowdPlacementChecks.swift) moves a person through the old cutoff in both primary and guest roles.

## Offline Vision results

The [room replay](room-v21.46.csv) uses public pose fixtures, three exposure levels, warm light, blur and grain. A foreground person passes through a group of two, three or five. Both builds kept at least one rig on every frame. A background position counts as covered if a rig center falls within 80 horizontal pixels of the intended location.

| Metric | 21.45 | 21.46 |
| --- | ---: | ---: |
| Frames with at least two rigs | 211/216 | 213/216 |
| All background positions covered | 105/216 | 129/216 |
| Background positions covered during the pass | 278/420 | 292/420 |
| All three positions covered outside the pass | 6/30 | 25/30 |
| All two or all five positions covered outside the pass | 60/60 | 60/60 |

No previously covered position was lost. The smaller person appears in the three-person scene only, so the different group sizes are not directly comparable. A passerby can cover someone else’s position.

The [independent replay](distance-v21.46.csv) changed the positions, scale, crops, lighting and number of smaller subjects. Each scene has three regions. The codes are p for a smaller pose, b for a larger standing person, s for a smaller standing person, c for a cropped person and x for a distractor showing only lower legs. Coverage uses a rig center within 110 horizontal pixels. Varying the tolerance from 65 to 130 pixels did not change the totals.

* In 120 frames, complete groups increased from 92 to 106. Every frame retained at least one overlay. Coverage rose from 285 to 300 of 320 intended person appearances. No previously covered position was lost.
* Both builds produced identical observation IDs, centers and horizontal spans in 309 occupied positions. No ID changed within a region or moved to another occupied region. No extra rigs appeared, including on the 40 distractors. The actors do not cross in this test.
* Transitions from visible to missing fell from nine to six. The longest gap fell from five to three frames. Of 20 remaining misses, 11 had no supplied observation, seven had horizontal shoulder widths under 29 pixels and two were cropped.

These tests measure rig availability and approximate position before compositing. They cannot establish live detector recall, mask quality or individual joint accuracy. They use two source images.

## Projection and motion checks

The [distance sweep](range-v21.46.csv) moves a synthetic torso in depth from 5.2 to 10 m with lateral translation, roll and yaw. The 24 trajectories vary focal length, proportions, sampling rate and subpixel landmark noise at each of four image heights. Bands use the true projected span before noise, while registration uses the measured span. In the band between the new and old cutoffs, accepted group fits rose from 113 to 4,222 of 4,413 frames. The 95th percentile hip error among accepted fits was at most 4.81 pixels in this band. No accepted shoulder or hip center missed by over a quarter of the projected span. Noise near the new cutoff still caused 73 losses in the smaller band, where previously no fits were accepted. The solo, weak, missing-anchor and reversed-hip series were unchanged.

The [new paired matrix](hatha-v21.46.csv) scored 220,896 frames across 128 accepted courses out of 138. Mean 3D accuracy within 100 mm was 74.86% including failures. The worst error was still 978 mm at the left ankle on frame 817 of moving-without-optics. The largest planted-foot step was 261 mm. One failure lasted 62.4 seconds. No detached chains, socket intrusions or rib entries were found by the proxy checks. See the CSV for both cameras’ local, partner-only and hidden joints, absolute position, orientation, scale and motion errors. The three paired matrices, 14 targeted controls and the worst ankle trace matched the prior build. The [previous group controls](hatha-v21.45.md) retained their identity, placement and arm scores.

## Repeat

Use the [project setup](../README.md) and run the following commands from the repository root. The local synthetic report archive includes the independent scene generators, scripts and traces. No camera is required.

```sh
scripts/test.sh --render
for mode in --group --turns --hidden --swaps; do
  scripts/test-crowd.sh "$mode"
done
scripts/test-hatha.sh build/tests 214601
scripts/test-hatha.sh build/tests 214601 moving-without-optics
```
