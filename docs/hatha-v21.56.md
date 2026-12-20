# Keeping the same person in view

Mirror 21.56 for macOS reduces identity transfers when two people pass close together. It also fits some distant people behind an obstruction in low light. **A visible body can still get the wrong orientation.** The clearest remaining failures are a new arrival whose labels start backwards, a different person replacing someone in the same spot, and a moving figure whose only good observation is followed by a fade.

These comparisons use 21.55 as the reference. They are offline tests with generated motion or public test images. Visibility means a rig supplied to the renderer. The detector, assignment, fit, position, orientation and continuity checks answer different questions. Adjacent frames and repeated variants are correlated.

## Two moving people and a bystander

In the [crossing test](group-rivals-v21.56.csv) the third figure stays in view. The table **excludes that bystander** so an easy stationary fit cannot hide a failure on both moving people. The two paths have different depths. They include passing, reversing, pivoting, partial views, absences, new arrivals and intermittent incorrect labels. Timings vary from 12 to 60 Hz. The evaluator assigns credit from the known chart source after each frame has been processed.

| Measure | 21.55 | 21.56 |
| --- | ---: | ---: |
| At least one moving overlay, 8,603 eligible frames | 8,496 | 8,501 |
| All visible moving people fitted | 7,914 | 7,930 |
| All visible moving people passing every check | 4,508 | 4,747 |
| Fitted observations, 16,046 possible | 15,265 | 15,286 |
| Losses from a previous fitted frame | 299 | 289 |
| ID transfers between actors | 108 | 46 |
| Fits with an ID first seen on the other actor | 2,341 | 1,030 |
| Runs of such fits lasting at least 200 ms | 85 | 49 |
| Passing identity, position, scale and heading | 10,069 | 10,835 |
| Heading error over 105° | 2,317 | 2,341 |
| Runs of those errors lasting at least 200 ms | 84 | 92 |

A pass requires the actor's first ID, no borrowing, center error within 0.35 shoulder widths, scale error within 35% and yaw error within 45°. The original 12 seeds include a regression on the braking path, with 18 transfers becoming 20. In a separate 576-clip association test using another 48 seeds, braking transfers fell from 86 to 72. Across those clips, missing or non-original IDs fell from 9,398 to 4,587 of 64,156 moving observations, with transfers down from 447 to 220. Association alone cannot establish a good pose.

## What broke on the second frame

An unseen shoulder retained its previous offset from the torso. On return, the tracker could reject the entire person even when the neck and waist stayed in place. Giving that old offset less weight only during matching left a second failure. The smoothing step treated the old shoulder as if it had been visible one frame earlier and marked the blend as fresh. The next measurement then looked like a jump.

The match and the smoothing step now use the same time since the endpoint was seen. They only discount a returning shoulder or hip when both central landmarks agree. A change in the neck-to-waist vector restores more weight to body shape. The ID expiry time stays fixed. In 384 stationary tests at 20, 40, 53 and 60 Hz, 336 clips split the ID in 21.55. Discounting at match time alone left 95 failures. Updating both steps left zero.

Replaying an identical exposure with reversed detector order could also discard the stored offsets and recovery path. A repeated match at the same timestamp now keeps that history. In 16 full-session trials the repeat changed 48 of 384 subsequent IDs and caused 24 heading differences over 90° in 21.55. Both counts fell to zero. In the 576-clip test it changed 591 of 8,832 later IDs before the fix and zero after. With a 1 ns time advance, 14 later IDs differed in both versions.

## Turning and arriving behind other people

[Door](group-door-v21.56.csv) has 192 clips at 14, 23, 31 and 53 Hz. A subject enters between two others. The test alternates which side is hidden and varies label errors, turn timing and brief interruptions. Shoulder-center slots are separated and scored within 57 px horizontally. IDs are measured separately. Everyone remains fitted in 14,015 of 14,208 occupied frames and at least one person in all of them in both versions. There are 193 missing target fits and 62 losses on each run.

| Door target | 21.55 | 21.56 |
| --- | ---: | ---: |
| ID changes for a continuing actor | 113 | 0 |
| Yaw steps over 45° | 117 | 16 |
| Maximum yaw step | 180° | 54.87° |
| Errors over 105° | 2,745 | 1,944 |
| Confidently wrong front or rear | 1,656 | 851 |
| Mean absolute yaw error | 51.19° | 40.13° |
| Mean center error | 1.82 px | 1.84 px |
| Mean absolute scale error | 11.78% | 11.71% |

On common fits 1,016 severe errors cleared and 215 new ones appeared. When the initial labels were wrong, severe errors rose from 302 to 425. A new ID had sometimes bypassed angular limits and corrected the facing in one discontinuous step. All 16 actual replacements after a four-frame gap still reused the previous ID for a total of 548 observations. All 16 true returns also kept their IDs. This remains a limitation for entrances and exits.

[Switch](group-occlusion-v21.56.csv) had 11 ID changes and five steps over 45° before the fix, zero of either afterward. Frames with all three rigs rose from 13,260 to 13,276 of 14,208, and losses fell from 113 to 111. Severe errors fell from 2,075 to 2,051. Eight of the 16 additional fits still had severe errors. Combined position and heading passes fell from 9,457 to 9,450. Wrong lateral estimates rose from 2,451 to 2,462.

## How long to trust a facing

A single broad observation used to be able to hold a facing for 940 ms. A new facing now receives 100 ms, growing to 940 ms only through consecutive agreement. A contradiction cannot add time. A 160 ms continuity limit remains because a real turn can happen during a longer interruption.

[Three independently moving figures](group-evidence-v21.56.csv) test that decision. A broad view has an absolute true yaw cosine of at least 0.70. A confidently wrong vote points into the opposite half with an absolute estimated cosine at least as large as cos(75°). The placement check requires the original ID, a 3D chest-axis error within 45°, a center error within 0.35 widths and scale error within 35%.

| Course | Frames with all original rigs | Wrong broad votes, old → new | Placement passes, old → new |
| --- | ---: | ---: | ---: |
| Gather, paired clean and corrupted poses | 16,146 / 16,240 | 2,933 → 2,549 | 34,464 → 34,444 |
| Transfer, different onset times and rates | 3,452 / 3,452 | 399 → 419 | 8,513 → 8,420 |
| Boundary, small changes in interruption time | 3,740 / 3,740 | 1,020 → 940 | 9,895 → 9,759 |
| Gate, true turns across gaps and false reversals | 2,748 / 2,748 | 1,196 → 1,148 | 6,500 → 6,459 |
| Blind, independent label errors and one clean person at 13, 29 and 47 Hz | 3,917 / 3,946 | 796 → 590 | 8,454 → 8,599 |

Each course retained at least one rig in every frame and the same number of original rigs. Gather missed 112 of 48,720 actor samples. Some confident errors became uncertain while the chest turned back. In Gather, 331 wrong votes became correct and 55 correct votes became wrong. The 95th percentile yaw step rose from 11.14° to 17.59°. The hold was selected using Gather, Transfer and Door. Gate checked real turns across missed frames. Blind was held out until the tracker was frozen. In Blind, 182 wrong votes became correct and five correct votes became wrong. There were 29 missing fits and no transfers. Steps above 45° rose from 34 to 36 and the longest remaining wrong run lasted 1.846 s.

The 160 ms boundary still matters. Moving the same interruption from 159 to 161 ms caused 184 new wrong votes on 510 affected samples. Extending the hold across gaps cleared all 420 wrong votes in the stationary swap control, but genuine turns across gaps then produced 210 wrong votes instead of 22. That alternative was rejected.

## Group continuity

The [13 retained sessions](session-v21.56.csv) count frames with two or more actors. The CSV subtotal named `all` covers the first nine courses only. These totals include Fresh, Doorway, Far and Dusk once each.

| Measure | 21.55 | 21.56 |
| --- | ---: | ---: |
| At least one overlay, 103,825 eligible frames | 103,601 | 103,604 |
| Everyone fitted | 91,214 | 91,229 |
| Everyone with their original ID | 86,129 | 86,172 |
| Fitted observations, 298,487 possible | 285,281 | 285,303 |
| Fitted with original ID | 277,009 | 277,176 |
| Losses after a fit | 1,917 | 1,922 |
| Handoffs | 307 | 298 |
| Sustained reciprocal swaps | 114 | 110 |
| Center error over one shoulder width | 212 | 214 |
| Large jumps | 249 | 249 |

Reversing the order of detections in 112,756 frames, including 104,771 actual permutations, changed no outputs. The [180 arrival tests](group-arrivals-v21.56.csv) kept a rig on all 6,570 eligible frames and both on 6,460. In 94 of 144 replacements, the newcomer still inherited the old ID.

## Dim rooms and cropped bodies

When a person is small in the image and their feet are hidden, a knee and the opposite elbow can now support registration. This requires both shoulders and hips, a centered upright torso, a complete face check and plausible visible leg segments. The registration tests also cover contradictory limbs and weak or incomplete evidence.

The [low-light tests](group-night-v21.56.csv) run Apple Vision on composites of two public test photographs. The same people recur at different positions and scales. A near fit is within 45 px of its target. The last column requires both proximity and a detection in that slot on the current frame. A fading rig can count in the other columns.

| Group frames | At least one overlay | Everyone fitted | Fitted slots | Near slots | At least one near with a detection |
| --- | ---: | ---: | ---: | ---: | ---: |
| Night, 214 | 151 → 158 | 42 → 43 | 301 → 309 of 762 | 284 → 292 | 137 → 144 |
| Counter, 642 | 324 → 350 | 4 → 4 | 409 → 435 of 2,286 | 325 → 342 | 235 → 249 |

Night uses 640 frames including solos and empty scenes. The number of detected group slots stayed at 382. Ten additional fading samples appeared after a departure, up to 417 ms after exit. Three Counter variants cover another 1,920 frames with different crops, exposure, timing and obstructions. Losses rose from 41 to 44. In Counter 3, Rail gained 12 occupied slots but only three near fits. A rig kept fading while its subject moved. Neither set produced duplicate slots, transfers or overlays in long-empty slots. Detector misses still dominate these difficult scenes.

A separate moving room kept at least two overlays in all 216 frames. During the pass, 312 of 420 slots had a nearby fit. All five positions were covered in the 30 frames with five usable detections. Each 108-frame restart control kept one or more in 108 frames and two or more in 104.

## Controls and limits

The [profile controls](group-motion-v21.56.csv) retained the same scores. In the hardest set, 5,228 of 11,300 target directions were correct and 1,391 target fits were missing. All 48 stationary clips kept both overlays and the target's original ID throughout 2,880 frames. Solo placements and the previous crowd, hidden-side, turn and swap checks matched the reference. The ten anatomy plates, five public fixtures, nine layouts, tracking suites and package checks passed. The macOS app is signed ad hoc. No live camera was used.

[All 414 paired courses](hatha-v21.56.csv), 14 focused trials and two ankle traces matched 21.55 on the same inputs. Of these courses, 388 completed with 670,176 frames. Equal-weight course means within 100 mm of absolute position were 73.78%, 75.39% and 74.14%, including rejected starts. There were 584,126 missing and 645,822 unlocated samples. No stale frames, detached links, arm entries or crossings through the rib proxy, or sockets inside it were recorded. A missing limb can conceal a collision.

Across seeds, mean course 95th percentiles ranged from 137.24 to 140.78 mm of absolute error, 33.08 to 34.50 px in the image, 10.8% to 11.9% in scale, 6.75° to 7.39° for the chest and 17.71 to 17.89 mm for step error. Mean peak velocity error ranged from 4.10 to 4.25 m/s. The worst absolute miss was 1,129.98 mm on the left knee at frame 518 of mac-720-phone-crop-l-field. The largest planted step was 287.73 mm in mac-1080-phone-sensor26-r-field. Both occurred on seed 813179.

A separate sample-weighted check scores joints within 100 mm relative to the chest, with a current rig and no rib contact. Local, partner-only and hidden joints passed at 86.1%, 47.9% and 32.1% on Mac and 83.6%, 63.4% and 32.7% on the phone. A displaced chest can still pass that check.

## Reproduction

The Swift checks include reappearing limbs, duplicate observations, a reversed entry, true turns and diagonal evidence for a distant person. The local synthetic reports archive includes REPLAY.md, scene generators, per-clip results, source digests and alternative implementations.

```sh
scripts/test.sh --render
for mode in group turns hidden swaps; do
  scripts/test-crowd.sh "--$mode"
done
for seed in 215001 215601 813179; do
  scripts/test-hatha.sh build/tests "$seed"
done
```
