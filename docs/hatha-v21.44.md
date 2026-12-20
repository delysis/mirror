# Keeping a torso attached when one side comes back

In a three-person crossing, the same person kept the lead ID throughout. One shoulder disappeared for three frames, then both the shoulder and hip labels came back reversed. Mirror 21.43 recognized the hip reversal but lacked the shoulder pair needed to confirm it. Its twist safeguard discarded the hip correction. The next clean frames then looked backwards. At frame 34, the torso center was 135.0 pixels off. Mirror 21.44 missed by 4.3 pixels on that frame (brief3, seed 22, 15 Hz, actor 1).

The [tracker](../Sources/Camera.swift) now checks whether the pair that stayed visible also reversed. Its midpoint measures translation regardless of label order. Over at most 100 ms, the surviving point must end close to the opposite label and far from its own before the tracker exchanges the returning pair. If either shoulder was unavailable, a hip reversal on a narrow axis is too ambiguous to trust. Raw measurements stay intact. The [permanent checks](../Tests/CrowdPlacementChecks.swift) exercise the lead and guest, missing left and right shoulders and hips, and a twist that projects the axes in opposite directions.

## Independent challenge

The [return data](returns-v21.44.csv) come from a separate perspective generator with two moving actors, variable body dimensions, depth, camera roll and pitch, shutter timing and landmark noise. The tracker gets only projected observations. The scorer joins the target by its original neck measurement after association and checks the labels used for fitting. An incorrect endpoint counts once per target frame. Wrong IDs and missing people have separate columns. The generator supplies detections and cannot measure detector recall.

| Both pairs reversed on return | Clips | Wrong frames in 21.43 | Wrong frames in 21.44 | Of those, after the detector recovered |
| --- | ---: | ---: | ---: | ---: |
| Development, seed 4000 | 320 | 4,695 | 231 | 3,895 → 188 |
| Repeat, seed 5280 | 320 | 4,696 | 189 | 3,896 → 157 |
| Fresh seeds starting at 125680 | 640 | 9,359 | 411 | 7,759 → 346 |

The fresh set included 33,152 visible target frames in this condition. One target ID error fell to zero. The six clean control families had zero incorrect adjustments, lost targets or changed IDs across 196,280 visible frames. The hardest contact case still had 2,546 wrong target IDs, unchanged. When just the returning pair reversed and the other stayed put, all 1,600 corrupt frames in the fresh series remained wrong. They did not cause further wrong frames after the detector recovered.

A less conservative candidate used the single visible point even when the other pair stayed put. When that point was itself mislabeled during a real turn, this candidate overrode 824 clean full-pair frames. The baseline and the final tracker both made zero such errors in 4,608 twist trials, including an aggressive 90° lag ceiling. The comparison scored only complete returns. A separate trial that trusted the other axis alone failed on 2,682 of 20,720 correct frames during a sustained twist. The final build passed that control.

## More than one person

[Group scores](crowd-v21.44.csv) compare 21.43 (7f8c146) and 21.44. Each set below contains 1,080 clips with three to five actors. Errors include a wrong identity, replacement ID or missing output for a supplied person. These tests isolate identity from downstream fit.

| Series | Person frames | Errors in 21.43 | Errors in 21.44 |
| --- | ---: | ---: | ---: |
| Standard | 460,904 | 2,303 | 2,303 |
| Independent head and arm motion | 432,616 | 3,238 | 3,238 |
| Intermittent face loss | 426,980 | 4,574 | 4,574 |
| Reversed labels with independent motion | 432,566 | 3,244 | 2,854 |
| Changed timing and face loss | 415,570 | 5,737 | 5,383 |
| Two simultaneous sources of label errors | 404,276 | 6,346 | 5,865 |
| Second two-person corruption series | 438,330 | 7,998 | 6,720 |

In the permanent swaps suite, primary errors fell from 573 to 509. The longest transfer still lasted 2.125 seconds. In a supplemental series without independent head motion, overall errors fell from 3,885 to 3,731 but primary errors rose from 698 to 739. The ordinary two-person and three original group control scores were unchanged.

A separate test read the transforms sent to the renderer. At least one rig remained on every one of 11,304 frames under label corruption. Frames with every observed person represented rose from 11,217 to 11,239. Frames with every torso center within a quarter of its projected shoulder width rose from 11,110 to 11,140. Five frames still had no torso that close. Across 26,275 person frames, missing rigs fell from 87 to 65, visible placement errors from 107 to 99 and peak step error from 136.6 to 56.5 pixels. Thirty failures recovered and no passing placement crossed the failure threshold. The longest continuous miss was still 733 ms.

Without injected label reversals, the placement logs were byte-identical for 87,682 held-out group observations, 21,968 development observations and 3,780 solo observations. At least one overlay remained in all 37,728 held-out group frames. Every observed subject had a rig on 37,591.

In 216 offline Vision frames with dim lighting, blur and a passing foreground figure, both builds kept at least one overlay on 216 frames, two or more on 211 and at least the expected background count on 130. This counts rigs and cannot prove that each belongs to the right person. These are composites of public fixtures. No live bar test was run.

The independent arm probe found all 11,228 clean elbow and wrist endpoints within a quarter shoulder span. With deliberate full-body swaps, sixteen additional endpoints recovered outside the faulty interval. During the fault, 690 of 860 endpoints were closer to the opposite side and 16 were missing. When the detector exchanged only arms between people, 1,427 of 1,720 endpoints were closer to the other person and 136 were missing. A correct torso ID alone does not establish limb ownership.

## Paired controls

The [paired results](hatha-v21.44.csv) cover two 138-course runs. Both summaries, 14 additional controls and the worst wrist trace were byte-identical across releases. Each had 130 accepted courses and 224,640 scored frames. The mean world hit rates within 100 mm were 74.79% and 77.90% including rejected courses. Both cameras had zero detected rib crossings, socket intrusions or detached chains in the proxy checks. The worst world misses remain large, including a 1,113 mm left wrist error at frame 355 and a 1,048 mm left knee error at frame 561. The largest planted ankle steps were 320 and 339 mm. A full 62.4 seconds of persistent failure was possible. See the CSV for the two views' local, partner-only and hidden joints, orientation, scale, position, speed and continuity. The [scoring notes](hatha.md) explain the reference and its limits.

## Reproduction

Use the macOS setup in the [README](../README.md). The local synthetic report archive includes additional generators, raw scores, hashes and replay instructions. No camera or personal image was used.

```sh
mkdir -p build/comparison
git show 7f8c146:Sources/Camera.swift >build/comparison/old-camera.swift
for mode in --group --turns --hidden --swaps; do
  scripts/test-crowd.sh "$mode" build/comparison/old-camera.swift
  scripts/test-crowd.sh "$mode"
done
scripts/test.sh --render
scripts/test-hatha.sh build/tests 214401
scripts/test-hatha.sh build/tests 91380117
scripts/test-hatha.sh build/tests 214401 mac-center-phone-sensor-r-field
```
