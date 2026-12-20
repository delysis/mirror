# Keeping moving people in their own skeletons

Across nine offline group tests, Mirror 21.50 put the right skeleton near **everyone in 33,719 frames**, up from 32,228 on 21.49. At least one rig remained in 42,080 of 42,083 frames on both builds. A stationary bystander can satisfy that last check even when the walkers disappear. We score ownership and position separately for that reason.

## Three failures and fixes

* Two people reversed while out of sight. The [tracker](../Sources/Camera.swift) expected them to pass through one another and exchanged their IDs. In the Partners lunge at 24 Hz, seed 45, the result was 68 wrong observations lasting 1.422 seconds per walker. In Circuit glare at 42 Hz, seed 28, a displaced first reading and missing landmarks led to 154 wrong observations. Both fell to zero. During an ambiguous return, the tracker limits the cost of deviating from predicted motion only when both torso shapes agree closely with one pairing and disagree with the other. It can also use the earlier path with partial evidence on the following frame. A complete torso keeps the tighter distance limit. Widening it unconditionally let 10 more newcomers inherit other people's IDs on a stalled stream.
* A small walker could outrun the [center filter](../Sources/Stability.swift). After two consecutive limited movements on a full group track, an independently advancing hip midpoint can now let the center catch up by up to 0.60 shoulder widths. A single bad observation or repeated stationary offset does not qualify. Two false readings moving in the same direction can still mimic acceleration. On that test, close fits fell from 204 to 198 of 216. A real launch with the same initial observations improved from 170 to 210.
* In two dim frames, [registration](../Sources/Registration.swift) rejected everyone even though one distant person had a clear torso and legs. For very small upright bodies, the longer shoulder-to-hip axis can set scale if both legs and independent facial landmarks support it. The added path passed 150 positive examples and rejected all 5,100 damaged examples. These tests cover full bodies, with no new fallback for an isolated head or shoulder.

The source regressions cover [reversals and distorted returns](../Tests/CrowdGroup.swift), [moving and stationary guests](../Tests/StabilityChecks.swift) and [distant people](../Tests/RegistrationChecks.swift). The previous binary's source fails the lunge and displaced-return tests at frames 5 and 4 respectively, and rejects the small full body.

## From detection to projection

[Session results](session-v21.50.csv) cover a simulated Mac camera. The solver sees only image coordinates, confidences, image dimensions and times. The scorer separately uses scene identities and the projected shoulder centers. A close fit is within 0.35 unrotated shoulder widths. Ownership requires the first observed ID even after expiry. Reversed detector ordering gave identical results across 47,789 frames per build. Suites share trajectories, so their counts describe these tests only.

| Nine suites | 21.49 | 21.50 |
|---|---:|---:|
| All visible people fitted, of 42,083 frames | 40,532 | 40,532 |
| All with original IDs | 38,206 | 38,223 |
| Individual correct, close fits, of 125,088 visible person-frames | 110,925 | 113,845 |
| Losses between consecutive visible frames | 696 | 696 |
| Changes of owner on a detector ID | 147 | 129 |
| Reciprocal exchanges lasting at least 200 ms | 30 | 29 |
| Position errors over one width | 1,782 | 605 |
| Such errors lasting at least 200 ms | 107 | 34 |
| Changes in error over half a width per step | 308 | 295 |

In 108 additional clips using fresh seeds, the two moving people alone improved from 4,510 to 5,407 correct close fits in 7,896 visible observations. Across all actors, position error at the 95th percentile fell from 0.817 to 0.617 widths. Faster corrections raised the corresponding velocity error from 3.64 to 4.54 widths per second. Nine transfers and 161 visible losses remained. The hardest dim sequence still had a 95th percentile yaw error of 95.19°. Heading deserves a separate check.

In the earlier quarter-width test, 94 placements recovered and seven regressed. Of 87,682 held-out observations, 137 remained missing and 200 were too far away, down from 287. The swapped-label replay recovered 15 placements with no regressions. The 294 solo frames, arm endpoints and existing group, hidden, turn and label-swap tables were unchanged.

## Public photo fixtures through Vision

The following counts use projected rig centers in known slots before final silhouette clipping. They cannot establish final pixel visibility or prove identity in live camera footage.

| Sequence | At least one | All expected | Covered positions | Visible losses |
|---|---:|---:|---:|---:|
| Dim and cropped, 224 frames | 222 → 224 | 149 → 149 | 478 → 485 of 574 | 18 → 18 |
| Darker and shifted, 266 positive frames | 179 → 195 | 59 → 72 | 274 → 298 of 574 | 30 → 32 |

Neither set produced a duplicate rig or an ID crossing slots. Same-slot ID breaks remained at 11 and 18. Requiring a current shoulder match within 45 px, everyone matched in 148 and 56 frames, up from 111 and 44. There were no rigs on 499 negative placements. The separate low-light control retained a rig in 108 of 108 frames, with at least two in 104. In 216 room frames one rig always remained. During a foreground pass, background positions covered within 80 px rose from 292 to 299 of 420, but complete background coverage fell from 44 to 40 of 126 frames. A foreground person can account for a nearby center.

## Crossing tests and remaining risks

[Assignment trials](group-motion-v21.50.csv) count supplied observations before fitting. The scorer traces each assigned detection back to its source and counts consecutive foreign IDs lasting 250 ms. In 4,800 Partners clips those episodes fell from 5,990 to 3,380. Wrong-owner observations fell from 153,269 to 86,505 of 1,033,545. Wrong-owner time improved in 1,383 clips and worsened in 14. Across 864 earlier five-person clips, transfers fell from 103 to 77, with no missing assignments. Both entrance tests kept the same number of new arrivals borrowing IDs, 138 on Lane and 140 on Stall. [Replacement controls](cohort-v21.50.csv) include indistinguishable arrivals.

* Of 8,640 additional three-way challenges, 212 improved on wrong-owner time and 23 worsened. Transfers fell from 8,707 to 8,275. New IDs on previously seen people rose from 2,969 to 2,979. There were still 143 empty frames.
* [Timing and movement](transfer-v21.50.csv) included 83,136 clips. Wrong assignments fell from 245,000 to 244,650, but rose from 81,084 to 81,132 on the 25,920 clips with seed 181979. Both versions assigned all 11,201,140 supplied observations.
* In NovelCircuit bounce at 23 Hz, seed 118, two bad detections in opposite directions drove both correct candidates outside the movement limit. The clean frame arrived just beyond the alternate path's tolerance. Total foreign time increased from 100 to 3,302 person-ms despite fewer transfers. An experimental two-person recovery reduced it to 68 person-ms. That rule still needs a check that the final assignments support both sides of the exchange. It is excluded from this build.

## Paired motion and packaging

The [paired 3D table](hatha-v21.50.csv) covers 675,792 frames across 391 completed courses and retains 23 rejected starts. Mean course scores within 100 mm including those starts were 74.35%, 73.78% and 77.00% for seeds 214901, 215001 and 328971. On the first seed, mean 95th percentiles were 142.36 mm in world space, 35.96 px in the images, 12.5% scale error, 6.87° thorax error and 17.27 mm step error. Local visible hits were 85.42% on Mac and 83.33% on phone, falling to 25.35% and 27.46% with neither camera seeing the joint.

Four of 414 summaries changed and reproduced on both binaries. Three improved within-100-mm scores and one stayed level. A planted step worsened from 261.89 to 264.91 mm on the left sensor stress case. No measured detachments, rib crossings, entries or inside sockets occurred. Missing joints can evade these checks. The largest miss was a hidden right ankle in low cobra, 1,120.64 mm in both builds at frame 1324 of seed 215001, mac-1080-phone-main26-l-field. The earlier 1,067 mm ankle failure also persists. Of 14 targeted stress and wrist controls, 13 matched exactly and one changed three measurements by less than 0.005 in their native units.

All ten anatomy views, five camera fixtures and nine layouts passed offline. No live cameras or personal media were used. The local 21.50 report archive includes generators, scoring rules, source digests, original measurements, direct comparisons and replay instructions. The baseline is e80af6b5ee73d44ec12c2a5c881593b65d07444a.

```sh
scripts/test.sh --render
for mode in group turns hidden swaps; do
  scripts/test-crowd.sh "--$mode"
done
for seed in 214901 215001 328971; do
  scripts/test-hatha.sh build/tests "$seed"
done
```
