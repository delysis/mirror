# Partial profiles and returning group members

Mirror 21.55 for macOS fixes a reproducible reversal of a stationary person's torso, follows more turns behind a bystander and reduces mistaken identity after some gaps. The largest gain was in four simulated courses with an entire side hidden. **Chest errors over 105° fell from 12,669 to 9,305** on the same 55,874 fitted observations. In the darkest photographic scenes the gain was smaller. Three more group frames kept a rig and 63 still went blank.

These are camera-free comparisons against 21.54. A rig is a fitted body exposed to the renderer. Visibility, identity, position and orientation are scored separately. Adjacent observations and matched motion variants are correlated. Counts describe these tests only.

## When a stationary person turned around

In clip 26 the second person stopped in mid-stride, with a shoulder and hip obscured. Their projected shins measured 42.336 and 41.996 px. Reversing the labels on the elbows, wrists, knees and ankles for frames 38–46 reversed the apparent length differences. The chest rotated from −90° to +90° and stayed there for all 21 clean frames afterward. The ID was correct throughout.

When both torso widths are narrow, Mirror now checks both knees against the lines from the pelvis to the ankles. It vetoes the perspective vote if both bends clearly oppose it. Renaming both legs leaves that check unchanged. A simpler rule using the midpoint between hip and ankle lost 51 correct observations during sustained turns with a leg rotated outward.

In 114 matched clean and disturbed clips, the swap changed **25 previously correct samples to wrong in 21.54 and zero in 21.55**. Both versions had 91 correct, 15 incorrect and eight missing at the initial check. Both people also kept their original rigs through all 2,880 frames in 48 separate stationary controls.

## Following a turn with one whole side hidden

A far arm and leg can vanish together. Without a usable face, depth or paired limb comparison, a backward elbow and forward knee on the same visible side can give a direction. Mirror requires three consecutive qualifying observations, checks projected limb proportions and allows for sideways thigh motion. Changing the visible side or losing support resets the vote.

An early correction took the shortest angular path and sometimes rotated through the back as a person turned toward the camera. Switch trial 43 exposed this at frames 25–34. A prediction from the last two signed shoulder widths now chooses the direction of a large correction. This reduced new front or rear errors from 163 in the rejected implementation to 18 in this set. The longest new run was four samples, 187 ms. Switch informed the correction, so we tested separately at other frame rates.

The [occlusion results](group-occlusion-v21.55.csv) include four retained controls and four new tests. Each new test has 192 clips with three people, 14,208 occupied frames and 3,072 empty frames. The tracker sees projected landmarks and camera parameters. The evaluator keeps the subject and pose keys. A pass requires horizontal error below 0.35 shoulder widths, scale error at most 35% and yaw error at most 45°. Missing targets fail.

| Hidden-side scenario | Target fits | Passes, 21.54 → 21.55 | Mean yaw error | Errors over 105° |
| --- | ---: | ---: | ---: | ---: |
| Hinge, flexion and leg rotation | 14,198 | 10,234 → 11,464 | 46.05° → 29.92° | 3,349 → 1,921 |
| Reach, asymmetric arms and leg swaps | 14,208 | 10,260 → 10,896 | 45.71° → 37.26° | 3,359 → 2,608 |
| Pressure, camera pitch, range and joint errors | 14,208 | 9,435 → 10,070 | 49.34° → 41.87° | 3,391 → 2,701 |
| Switch, changing obstruction side | 13,260 | 8,859 → 9,457 | 46.94° → 40.64° | 2,570 → 2,075 |

Both versions kept someone visible in all 56,832 occupied frames, everyone in 55,874, and 169,538 of 170,496 individual overlays. The target lost a rig 117 times and changed ID 11 times. No ID transferred to a different person. The same five jumps over 45° occurred when a new ID followed an obstruction change. No rig lingered into the last three empty frames of a clip.

Across the four scenarios the 95th percentile position error moved from 3.62 to 3.64 px and scale error stayed at 18.35%. Correct lateral directions rose from 13,335 to 16,471 of 28,128. Confidently wrong front or back readings rose from 212 to 230 of 29,136. Both tests use a true absolute sine or cosine of at least 0.70, with overlapping populations near 45°. Output directions require an absolute sine of at least 0.33 or absolute cosine of at least cos(75°), respectively. Severe errors lasting at least a second fell from 249 runs to 149. Mean angular velocity error rose from 101.0 to 106.1°/s. Shutter, Flicker, Blind and Parallax retained their earlier coverage and combined scores.

## Independent 3D motion and timing

In the [four primary motion sets](group-motion-v21.55.csv), someone had an overlay on every frame. Everyone retained their own rig on 43,880 of 48,696 frames. Requiring the target's ID, projected center within 0.35 shoulder widths, size within 35% and a 3D chest axis within 45° gave 32,804 → 33,233 passes. With one shoulder and the corresponding hip hidden, 14,027 → 14,330 of 24,044 strong profiles faced the right way. Both versions missed 2,600. This independent test requires an absolute sine of local yaw of at least 0.82 and an output magnitude over 0.30. Removing the rest of that side in a separate 264-clip replay gave 3,658 → 3,825 correct of 9,556, with 1,869 absent.

Of 624 real turns in the simulator, 278 → 286 reached two consecutive estimates within 30° of the moving reference after crossing 45°. One previously successful turn took another 99 ms. The median among catches changed from 163 to 164 ms. A separate near-center test lost one previously timely reversal. The hardest primary set still had a 173.45° chest error at the 95th percentile.

**Held-out timing test.** Eight new movements ran in both directions at 15, 21, 24, 30, 45 and 60 Hz, with either side obscured or all body landmarks available. No face cues were supplied. At least one rig remained in all 29,436 frames and all actors kept their rigs in 29,004. Higher rates contribute more samples.

- In the 192 obscured clips, correct lateral signs increased from 3,070 to 4,722 of 6,220. Wrong front or rear votes increased from 10 to 73 of 12,538. The longest new run lasted 284 ms. All 192 settled. In clip 61 at 45 Hz, the obstruction switched sides just as the shoulder order changed. Predicting one frame ahead can still select the wrong arc at high rates.
- Both versions settled on 84 of 96 unobstructed controls. One broad build finished facing forward in all 12 quick turns away. Both measured widths were reversed on all 248 rear settling samples, while shoulder width exceeded the fit limit on 174. A separate check is needed before relaxing that limit.

## Entrances and exits

In [180 matched arrival clips](group-arrivals-v21.55.csv), a moving actor disappeared for a scheduled 100, 220, 340 or 660 ms while another person remained in view. A rejoin can now be rejected if another track updated during the gap, the shoulders and hips widened as the torso shortened or vice versa, their proportions changed and the relative nose position stayed stable. A slow camera by itself cannot trigger this check.

| Measure | 21.54 | 21.55 |
| --- | ---: | ---: |
| Same ID after a genuine return | 27/36 | 27/36 |
| Prior ID given to a replacement with different proportions | 27/36 | 13/36 |
| Prior ID given to any replacement | 108/144 | 94/144 |
| Fitted samples carrying the previous occupant's ID | 2,050 | 1,791 |
| Best one-to-one ID matches across whole clips | 10,895/13,140 | 11,131/13,140 |
| At least one overlay | 6,570/6,570 | 6,570/6,570 |
| Both overlays | 6,483/6,570 | 6,460/6,570 |

All 27 shorter genuine returns kept their IDs. In six clips the detector reversed the incoming person's labels. Mirror assigned a new ID immediately but took 196–225 ms to display it, costing 23 fitted samples. Returning actors and same-build replacements with identical observations cannot be distinguished. Whole-clip matching uses hindsight. In 5,373 separate association controls, the change prevented 65 of 702 transfers with no additional missed genuine returns.

The [thirteen retained sessions](session-v21.55.csv) had identical totals in both versions. The row named all pools the first nine suites only. Across all thirteen, 103,601 of 103,825 group frames had a rig, 91,214 covered everyone and 86,129 kept everyone's original ID. Of 298,487 visible person samples, 285,281 were fitted and 277,009 retained their original ID. There were 1,917 losses between consecutive visible frames, 307 detector handoffs, 308 handoffs between fitted people and 114 reciprocal swaps lasting at least 200 ms. Original ID counts penalize reacquisition beyond the half-second retention window. Reversing detector order did not change the results.

## Poor lighting

In low light, a recently seen group member can become the only detection. For up to half a second, if the ordinary fit fails, the same ID can qualify with the group criteria using current measurements. Solo frames cannot renew this allowance.

Night ran Apple Vision on 640 public photo composites with moving shadows, blur, obstructions and exposures down to −6.8 EV. In the 214 group frames, any coverage rose from 148 to 151, all stayed at 42, occupied slots rose from 298 to 301 of 762 and centers within 45 px rose from 280 to 284. Shadows frames 11–13 account for the three recovered frames. The location reference is an approximate photo anchor. Six ID changes, zero transfers and zero extra rigs outside the fade allowance on 1,108 inactive slots were unchanged. The crowded scene still missed all 16 occupied frames. These results cannot predict performance in a particular room.

## Other controls and reproduction

The solo replay was identical. Earlier placement checks retained 206 misses in 87,682 samples and 60 in 26,275 with labels swapped. Across 4,680 separate group frames with simultaneous turns, 4,678 retained someone, 4,490 retained everyone and 16,144 of 16,380 people were fitted. The ten anatomy views, five public fixtures, nine window layouts, 15 tracking suites and package resource checks passed. The Mac bundle is signed ad hoc. No live camera was used.

All [414 paired courses](hatha-v21.55.csv), 14 focused trials and two ankle traces matched 21.54 on the same inputs. The 385 completed courses contained 664,560 frames. Equal-weight course means for joints within 100 mm of absolute position, including rejected starts, were 73.78%, 76.80% and 73.77%. The two views recorded 652,110 missing and 732,910 unlocated samples. Neither logged stale frames, detached links, arm entries or crossings through the rib proxy, or sockets inside it. Gaps can hide collisions.

Seed means of course 95th percentiles ranged from 130.59 to 137.24 mm world error, 32.22 to 34.57 px image error, 10.8% to 10.9% scale error, 6.65° to 7.39° thorax error and 17.12 to 17.84 mm step error. Mean peak velocity error ranged from 4.05 to 4.25 m/s. The worst absolute miss was the right ankle at 1,120.64 mm on frame 1324 of mac-1080-phone-main26-l-field, seed 215001. The largest planted step was 281.00 mm on mac-center-phone-sensor26-r-stress, seed 514238.

The per-view check measures chest-relative placement within 100 mm, with a visible current rig and no rib contact. Sample-weighted rates for local, partner-only and hidden joints were 87.0%, 52.7%, 31.6% on Mac and 84.6%, 65.8%, 30.5% on the phone. A displaced chest can still pass this relative check.

The permanent Swift checks cover the swapped stationary stance, interrupted bend evidence, the direction through profile, the distant group member becoming the primary subject and identity after a gap. The local synthetic reports archive includes replay instructions in REPLAY.md, the separate scene generators, hashes, the rejected correction and per-clip diagnostics.

```sh
scripts/test.sh --render
for mode in group turns hidden swaps; do
  scripts/test-crowd.sh "--$mode"
done
for seed in 215001 215501 514238; do
  scripts/test-hatha.sh build/tests "$seed"
done
```
