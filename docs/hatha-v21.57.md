# Partially hidden crossings and distant groups

Mirror 21.57 for macOS keeps the two moving people on their own overlays more often when their shoulders disappear together. On the [Rivals paths](group-rivals-v21.57.csv), **46 identity transfers fell to 14**. In [dim group scenes](group-dock-v21.57.csv), 206 more frames had an overlay close to a person. **440 of 3,156 group frames still had no overlay** in that test. Distinct people at the same apparent size remain hard to separate.

All comparisons are against 21.56 on the same Mac. The tests used generated 3D motion and public image fixtures. No live camera or personal imagery was used. A rig counts when supplied to the renderer. The dim tests also check where the rig lands and whether a fresh detection supports it. Each test has its own population. The counts below overlap.

## Two people moving past a third

The stationary third person can make a frame look successful even if both moving people disappear. Excluding that person gives the following results over 144 clips.

| Rivals | 21.56 | 21.57 |
| --- | ---: | ---: |
| Frames with any moving rig, out of 8,603 | 8,501 | 8,501 |
| All visible moving people fitted | 7,930 | 7,930 |
| All visible moving people passing every check | 4,747 | 4,825 |
| Fitted samples, out of 16,046 | 15,286 | 15,286 |
| Losses after a fit | 289 | 289 |
| Fits with an ID first seen on the other actor | 1,030 | 375 |
| Episodes of borrowing lasting at least 200 ms | 49 | 18 |
| Heading error over 105° | 2,341 | 2,363 |
| Episodes of those errors lasting at least 200 ms | 92 | 95 |
| Passing ID, position, scale and heading | 10,835 | 11,180 |

A pass requires the first ID without borrowing, center error within 0.35 projected shoulder widths, scale error within 35% and heading within 45°. A correctly identified rig can still face the wrong way. In [576 additional clips](group-repeats-v21.57.csv) transfers fell from 220 to 79 and borrowed IDs from 4,529 to 1,918 over 64,156 target observations. Six lacked assignments in each build. Repeating an observation at the same time had no effect. Moving that repeat by one nanosecond changed later assignments 14 times before and zero times after.

### Why people exchanged overlays

At a close approach, a prediction that both people will keep walking can point at the other person when both turn back. Comparing different shoulder subsets can reinforce that prediction. When neither shoulder pair is complete and no shoulder is common, the tracker now compares both possible assignments on the same measured neck and waist points. It scores predicted midpoint motion and gives four times the weight to a change in projected torso length. Both assignments must pass the existing gates. An older track can only compete with a newer track this way after both have been absent for over 110 ms.

In a controlled sweep of rates, separation, approach speed and visible side, 288 of 432 braking clips exchanged IDs before the change. All 432 passed afterward. Of 432 interrupted crossings with reversed labels, 79 failed before and zero afterward. All 432 uninterrupted passes succeeded in both versions.

The [independent projection tests](group-crossing-v21.57.csv) shuffle the detections, then recover the track IDs from returned landmark dictionaries. Only detected people enter this comparison. It measures assignment before fitting. An ID counts as wrong when it differs from the actor's first ID or originated on the other walker.

| Test | Moving observations | Transfers | Wrong ID samples | Rejected, both versions |
| --- | ---: | ---: | ---: | ---: |
| Nine paths, 432 clips | 44,720 | 344 → 118 | 7,322 → 1,982 | 0 |
| Wider variation, 432 clips | 58,835 | 361 → 331 | 9,991 → 7,877 | 13 |

The second set changes camera roll and pitch, distance, body proportions, timing, speed, noise and visibility of central landmarks. The longest uninterrupted error still lasts 1,084 ms. The noisy approach regressed from 66 to 84 transfers. The simple walk regressed from zero to four, spanning two wrong assignments.

In a [further 432 clips](group-depth-v21.57.csv), holding motion and sample timing fixed while varying noise and physical size isolated a limit. For two equal bodies at different depths, clips with a wrong ID fell from 110 to 26 of 216. Scaling the farther body to match projected torso length increased affected clips from 135 to 151 of 216 and rejected samples from 9 to 42. Both versions failed every matched-size braking clip. Repeated switches increased from 436 to 678 across matched-size paths. A prior smoothed length, a tolerance based on recent change and the interval between the two estimates each reduced these switches, but all three increased wrong samples on the original nine paths. None shipped.

## Keeping a rig through entrances and turns

Across the [13 session controls](session-v21.57.csv), at least one person had a rig on 103,604 of 103,825 group frames. Everyone had one on 91,229 frames, and everyone retained their first ID on 86,172. There were 285,303 fits for 298,487 visible observations and 1,922 losses after a fit. These totals held in both builds. Sum the 13 named rows once. The all row covers the first nine only.

The [ID origin audit](group-ownership-v21.57.csv) allows a fresh ID while penalizing a reused ID. Borrowed fits fell from 4,586 to 4,557 across the controls. [Changes by clip](group-changes-v21.57.csv) include one [arrival](group-arrivals-v21.57.csv) regression. In different_shadow 37505 the newcomer inherited a previous ID for 19 frames. In [Relay](group-relay-v21.57.csv), all 160 short returns preserved identity. Substitutions keeping the prior ID fell from 104 to 99 of 112. All 16 short replacements with identical cues inherited it.

When a torso gets shorter and wider in the image, an increasing nose-to-neck offset can support a fold. The tracker uses that change together with both torso widths and lengths. In the [shape comparison](group-hinge-v21.57.csv), unnecessary ID changes during genuine motion fell from 84 to 19 of 720 clips. Correct separation of newcomers rose from 183 to 315 of 360. There were nine newly split genuine clips and two newly missed substitutions.

A camera stall of 167 ms could overturn an established facing in one frame. The tracker now tests whether the apparent reversal could have covered the projected distance at the existing turn rate. Narrowing hips shorten that additional hold. In [nine three-person courses](group-evidence-v21.57.csv) both versions kept at least one rig on all 46,332 frames, and everyone kept their original rig on 45,801. No transferred IDs were observed. On 122,543 broad views, confidently wrong front or rear votes fell from 12,682 to 10,487. A broad view needs an absolute true yaw cosine of at least 0.70. A decisive vote requires an absolute estimated cosine of at least cos(75°). Total passes rose from 102,085 to 105,117 of 138,996 actor observations. Steps over 45° fell from 1,076 to 924. Angular velocity errors above 540°/s rose from 3,303 to 3,304.

Leading is scored separately. It tests fast pivots of broad bodies with the hips turning too. Label fault errors fell from 407 to 40, but wrong votes on genuine turns rose from 146 to 223. The worst wrong run rose from 556 to 667 ms. In clip 23, actor 1, axis error rose from 3.93° to 178.27°. An assumed shoulder width exaggerates required travel on some broad bodies. This remains a regression.

In [Door](group-door-v21.57.csv), errors over 105° fell from 1,944 to 1,631 and steps above 45° fell from 16 to zero. All 16 real replacements still inherited a previous ID for a total of 548 samples. The [eight obstruction controls](group-occlusion-v21.57.csv) retained any rig on all 94,720 occupied frames, all slots on 93,320, and 134 losses. In the [strong lateral control](group-motion-v21.57.csv) 14,330 of 24,044 directions were correct and 2,600 fits missing. All 48 stationary controls retained both rigs and the target's ID across 2,880 frames.

## Dim scenes with Apple Vision

A distant person can become the only detection in a crowded image. Two reversed pairs may still locate that torso. For an existing small fit, the tracker can follow the moving shoulder and hip centers if the measured separation is consistent with the previous projection. The extra cue requires motion along the torso. A sideways jump alone can occur when the visible shoulder changes. Omitting this check added 199 placements on a solo turn control, 154 facing the wrong way. The final code retained the previous placements without those additions.

[Nonoverlapping slots in Night and Counter](group-night-v21.57.csv) and [Dock](group-dock-v21.57.csv) use composites of public images with known positions. Near means within 45 pixels in the expected slot. A repeated image has no distinct physical identity, so the moving person tests above handle ownership. The numbers below exclude solo and empty scenes.

| Group test | Any slot filled | Everyone fitted | Near placements | Frames with at least one near placement |
| --- | ---: | ---: | ---: | ---: |
| Night, 214 frames | 158 → 158 | 43 → 43 | 292 → 307 of 762 | 144 → 158 |
| Counter, 642 frames | 350 → 353 | 4 → 4 | 342 → 415 of 2,286 | 265 → 331 |
| Dock, 3,156 frames | 2,716 → 2,716 | 147 → 147 | 4,679 → 4,943 of 11,268 | 2,446 → 2,652 |

The three additional Counter frames came from brief holds. Requiring a same-frame detection in the slot, frames with at least one near placement rose from 249 to 297. One edge-on shoulder span rounded to 1 px instead of 0 in Counter 1, Lamplight frame 3. The ID, center and confidences stayed the same, with no rig in either run.

Dock uses three seeds and four timing patterns. All 7,104 reference and detector rows matched across versions. In groups, placement errors over 90 px fell from 60 to 12 and jumps in center error over 45 px fell from 13 to one. Requiring opacity above 0.5 and a current detection, frames with a nearby fit rose from 2,398 to 2,592. Empty scenes had seven more short fading samples. No fade survived the expiry check.

**Next failure to isolate** is Dock's 440 blank group frames. In 176, the detector produced no usable observation. In 212, at least one nearby detection had both shoulder and both hip confidences of 0.40 or better at recorded precision. The remaining 52 had only weak or distant detections. The first timing pattern alone includes 17 blank frames with one continuing detection over three ticks and an apparent span of at least 24 pixels. Check acquisition on these against mixed bodies and stale poses before lowering any thresholds.

## Paired motion and retained controls

The [paired 3D trials](hatha-v21.57.csv) cover 414 courses across three seeds. Of those, 388 completed with 670,176 frames. An equal-weight average including rejected starts put 75.44% of samples within 100 mm of their absolute world targets. There were 603,640 missing and 651,172 unlocated samples. The missing and unlocated counts can overlap. Neither view recorded a stale frame, detached link, arm entry or crossing through the rib proxy, or socket inside it. Missing limbs can hide contact.

Across completed courses the mean 95th percentiles were 134.96 mm absolute error, 33.27 px in the images, 10.92% scale error, 6.90° hip axis error, 10.20° shoulder axis error, 7.10° thorax error and 17.68 mm step error. Mean peak velocity error was 4.14 m/s. The largest position error was 1,120.64 mm at the right ankle during frame 1,324 of mac-1080-phone-main26-l-field on seed 215001. The largest planted step was 371.25 mm on seed 498221 in mac-720-phone-sensor-l-stress.

The separate chest-relative 100 mm check requires a current rig without rib contact. Sample-weighted success for local, partner-only and hidden joints was 87.18%, 53.56% and 34.31% on the Mac and 84.72%, 65.92% and 32.82% on the phone.

Of 414 full course summaries, 413 matched the reference exactly. The one change repeated in mac-center-phone-sensor-r-stress, seed 498221. Restoring only the previous Stability file reproduced the reference trace. Absolute error at the 95th percentile rose from 176.7693 to 176.7842 mm. No joint changed its 100 mm pass result. The largest individual improvement was 23.99 mm on the right knee during Chair. The largest worsening was 2.58 mm on the left elbow. Right ankle planted motion grew from 14.03 to 22.89 mm on frame 320. The 14 focused courses and both saved ankle traces matched exactly.

The solo placement table and prior group, turn, hidden and label-swap scores were unchanged. The moving room kept at least two overlays on 216 of 216 frames, with all five covered on all 30 frames with five complete detections. Both 108-frame continuous and restart controls retained at least one rig throughout. All ten plates, five public image fixtures, nine layouts and tracking suites passed. The local app is signed ad hoc.

## Reproduction

The tracked Swift checks include cropped reversals, genuine crossings, a return after a gap, a stationary torso after a stall and a distant moving person with reversed labels. The local synthetic reports ZIP includes REPLAY.md, scene generators, output tables, trace comparisons, variant scripts, source digests and the packaged executable digest.

```sh
scripts/test.sh --render
for mode in group turns hidden swaps; do
  scripts/test-crowd.sh "--$mode"
done
for seed in 215001 215701 498221; do
  scripts/test-hatha.sh build/tests "$seed"
done
```
