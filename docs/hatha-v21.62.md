# Keeping one overlay per person

Mirror 21.62 for macOS, compared with 21.61 at `8489f60`. All checks ran offline using projected 3D motion or public fixture composites. No personal images or live cameras were used.

**In the 54-clip group test with intermittent repeats, extra rigs fell from 1,006 to 192 and transfers of one person's ID to another fell from 53 to 14.** At least one person kept a fitted rig on all 2,594 eligible frames. Two people who line up almost exactly can still temporarily share one overlay.

## What changed

The old tracker required identical coordinates to recognize a repeat. Small shifts could start a second identity, occupy one of the five slots and later displace the original. Suppressing every close pair also failed. Two real people on converging paths lost a combined 252 actor-frames during short overlaps in an early trial.

[Camera.swift](../Sources/Camera.swift) compares the smaller set of joints as a whole, including hands and feet when available. At 720p the root mean square budget is 1.6 pixels and each point must be within 2.4 pixels. It can compare a complete reversal of side labels. It keeps one measured pose, preferring an eligible fit. For mixed proposals it checks for independent sources at different positions. A complete torso just below the size cutoff can briefly continue an existing ID under the weak measurement rules. The ordinary threshold for acquiring an ID still applies.

Two trajectories seen apart in the same recent frame can keep their own measurements as they converge. A sudden contradiction in arm position can rule out a proposed overlap. Only observations separated **before** duplicate removal can renew that evidence. Without this check, a single noisy wrist could establish an extra ID and each later copy could then justify keeping it. The [association tests](../Tests/CrowdGroup.swift) cover swapped labels, mixed proposals, opposing eye errors, an actual wrist difference, size boundaries, temporary overlap and a bystander during an exit. The [renderer test](../Tests/RenderChecks.swift) checks a distant subject with competing eye confidence through the full group fit.

## Coverage and identity

[Intermittent detections](group-echoes-v21.62.csv) use the same measurements with and without 1,169 perturbed copies. The unmodified cases are identical across versions. Each person is scored once per frame. The center must be within 0.35 projected shoulder spans for the last row.

| Measure | 21.61 with copies | 21.62 with copies | Both without copies |
|---|---:|---:|---:|
| At least one fitted, 2,594 frames | 2,593 | 2,594 | 2,594 |
| Everyone fitted | 2,110 | 2,134 | 2,141 |
| Everyone centered with original IDs | 842 | 1,585 | 2,018 |
| Centered on original ID, 7,150 person-frames | 4,517 | 6,045 | 6,542 |

Of the remaining 192 extras, 92 involved a missing hip, 79 a missing shoulder, 20 too few joints and one low confidence. In the [retained session controls](group-sessions-v21.62.csv), 13 courses kept identical coverage, including 103,604 of 103,825 eligible frames with a rig, 92,083 with every actor fitted, 86,978 with every original ID and 2,024 losses after a visible fit. Comparing all 16 streams including arrivals, rivals and relay, all 147,034 output rows kept the same rig placements. Reversing the observation order reproduced those placements. Far changed 462 rows of ID bookkeeping without a change to the rendered rigs.

[Small figures](group-copies-v21.62.csv) cover 2,496 frames. Repeated rigs fell from 786 to zero. Spliced fits fell from 266 to one in 384 mixed proposals. Any genuine fit rose from 2,298 to 2,459 frames. At the [acquisition boundary](group-overlap-v21.62.csv), 59 frames gained their only overlay and six lost it. The losses occurred on two successive frames repeated across three variants with both measured scales below 18 pixels.

### What the overlap tests can and cannot tell us

The [projected motion trials](group-overlap-v21.62.csv) feed anonymous timestamped observations into tracking and Session. Matching to actor and mixed-observation labels happens after inference. These tests can still supply observations for completely obscured people. The first run informed the fixes. After freezing the code, the second run changed the random seed, focal length, lateral placement, distances, noise, resolution and frame rate on the same pose families. It spans 540, 1080 and 2160 lines at 17–36 Hz. Each run has 18,000 frames, 17,568 with at least one genuine actor. A clean frame requires one rig per actor on its original ID and no extra, borrowed, unassigned or mixed fit.

| Measure | Initial 21.61 → 21.62 | After freeze 21.61 → 21.62 |
|---|---:|---:|
| At least one genuine fit | 15,372 → 15,372 | 16,104 → 16,104 |
| Everyone fitted | 15,096 → 15,096 | 15,651 → 15,651 |
| Clean frames | 8,732 → 13,976 | 8,917 → 14,547 |
| Extra rigs on the same person | 4,008 → 0 | 4,087 → 0 |
| Fits on mixed observations | 2,450 → 1,727 | 2,707 → 1,902 |
| Rigs using another person's initial ID | 720 → 720 | 792 → 792 |

An ID counted as present can coexist with a wrong duplicate. In 4,256 exit and overlap frames, clean frames rose from 374 to 3,414 and late duplicates fell from 2,496 to zero. Any coverage held on every frame. Everyone stayed visible in 4,035 frames, down from 4,256. All 221 losses came from the deliberately indistinguishable case of two bodies with the same projected pose and a third repeated proposal. Distinct raised arms preserved both people on all 304 frames of the matched control, though both kept their initial IDs on only 133. The simultaneous-separation test can also forget a pair when a bystander briefly appears with just one of them.

## Public image checks

[Unmodified Vision controls](group-control-v21.62.csv) held the same placement scores over 12,288 output rows including reused images across timing schedules. In 5,138 unambiguous group rows, 5,010 had a nearby rig and 1,954 had one for each person. We counted 12,384 of 17,121 nearby actor placements, 617 losses while present and two identity transfers. Solo coverage stayed at 804 of 1,009. A nearby rig is within 45 pixels of the expected shoulder center or 0.8 shoulder spans in Pass. Where available, opacity must exceed 0.5. A nearby held pose can count without fresh measurements.

[Adding a noisy repeat](group-pressure-v21.62.csv) after detection cut extra nearby rigs from 1,227 to 341, transfers from four to zero and losses from 132 to 125. There is a cost. At least one person was covered on 1,417 of 1,454 group rows, down from 1,419. Everyone was covered on 675, down from 677. Near placements changed from 2,825 to 2,817 of 4,040, with 24 gains and 32 losses. One remaining failure is the dark counter scene, seed 3, stumble ticks 9–13. The first frame has shoulder measurements but no fit. Several following frames have no measurements.

None of 2,410 natural proposal pairs sharing at least six landmarks agreed within three pixels on every shared point. The injected tests measure response to a fault whose frequency in real crowds is unknown. In the [tracker-only comparison](group-tracker-v21.62.csv), removing an ear from one observation and a wrist from the other leaves 1,868 extras. The current subset check cannot prove these reports belong together. A more confident reversed chart can also win. The raw observation count still determines group mode.

## Paired motion and release checks

Both builds produced identical [course summaries](hatha-v21.62.csv) for seeds 216201 and 758503. Seventeen of 276 scans were rejected. Counting those as zero, mean absolute joint hits within 100 mm were 99.04% across standard device pairs, 92.98% on reference motions, 63.66% in stress and 48.19% in field trials.

Across 447,408 frames, 528,757 joint samples lacked local coordinates and 599,006 lacked absolute placement. Mean course 95th percentiles over accepted trials were 131.3 mm absolute error, 34.6 px projection error, 11.27% scale error, 6.85° chest, 6.43° hip and 9.95° shoulder orientation error, 17.2 mm step error and 27.0 mm second difference. Chest-relative hit rates with local support were about 86.99% on Mac and 85.08% on phone. With partner-only evidence they were 54.31% and 66.93%. With both views missing the joint they were 28.63% and 28.74%. Neither view recorded a detached chain, stale frame or tested rib collision. The worst absolute miss reached 1,138 mm. Maximum planted step error reached 289 mm and velocity error reached 8,668 mm/s.

The ordinary crossing, group, turning, hidden-face and label-swap checks retained the 21.60 totals. The swapped-label run still reports 2,854 wrong assignments in 432,566 visible opportunities. All ten anatomy views, five fixture checks and nine window layouts passed. The signed Mac executable SHA-256 is `f0b4f04ab3b476601f41490eaa28e2189a27295328934b20afe266f5d8a830fb`. The local synthetic reports archive contains reproduction instructions, generators, measurements and source digests.
