# Mirror 21.35 • A wrist jump after a held camera pair

A phone update during a descending reach changed the right wrist's 3D position error by **318 mm in one update**. The same transition now peaks at **164 mm**. At the 30 Hz Mac display ticks the largest change in chest-relative wrist error in this window fell from **319 to 183 mm**. Both numbers come from a known synthetic trajectory.

There is a cost. The wrist was already 487 mm off before the correction. It remains 327 mm off at tick 86, compared with 180 mm before this change. It catches the earlier estimate on tick 87. The original depth ambiguity remains. Across the full test matrix the mean hit rate held near 75.14%. Among courses with changed summaries, wrist error steps over 100 mm increased from 33,548 to 33,804, while velocity errors over 5 m/s fell from 7,780 to 7,552.

## Reproduction

From the Mirror repository on an Apple silicon Mac, run these commands.

```sh
scripts/test-hatha.sh build/tests 2155522564 sleeve-fps-15-lead-5
python3 scripts/audit-sleeve.py build/tests/check --verify
```

The first command checks both views after each submission during ticks 85 through 101. The second repeats the earlier elbow ambiguity at 19 Hz, including a one-microsecond change of phase. The matrix also runs the new guard alongside the existing overhead reach on scene 2317029 with noise seed 8930145.

### Where the jump came from

The Mac ran at 30 Hz and the phone at 15 Hz with a 5 ms lead and simulated timing jitter. Mirror kept the previous matched pair on Mac tick 85. The next phone image arrived 28.75 ms later, but the selected observations advanced by 62.08 ms. A wrist budget of 5,500 mm/s allowed 341 mm of correction at once. The next Mac sample followed just 4.58 ms later.

A first experiment divided the correction into two pieces. The largest step passed the distance check, yet peak error velocity rose from 11.05 to 35.84 m/s. The second update had spent another full frame of travel. The regression now checks velocity at every positive-time transition and verifies that catch-up finishes. A tie still counts toward the step maximum. We avoid dividing by zero.

| Right wrist in the Mac view | 21.34 | First experiment | 21.35 |
|---|---:|---:|---:|
| Largest world error step on any submission, mm | 317.74 | 168.27 | 163.76 |
| Peak world error velocity on any submission, m/s | 11.05 | 35.84 | 5.70 |
| Actual estimated travel from Mac tick 85 to 86, mm | 355.48 | 355.48 | 214.86 |
| Reference travel between those ticks, mm | 43.06 | 43.06 | 43.06 |

### What changed

Mirror now gives both lenses a single intermediate 3D pose for a large wrist correction. The pose estimate used to interpret the next camera observations stays separate. The display path transports the previous arm with the turning torso, interpolates the upper arm and relative elbow rotations together, then rebuilds the bones at the fitted lengths. It refines the fraction when the wrist's arc overshoots, checks the ribs again and carries the palm and fingers rigidly with the corrected forearm. A missing chain stays missing.

The first correction gets one exposure of the faster stream, bounded between 33.3 and 67 ms, or the elapsed time if greater. The following updates get only elapsed time. A previously selected pair can stay on screen while the pending arm catches up. Redrawing a window never advances the correction. The clock follows the high-water mark of the incoming capture timestamps before selecting a pair. This is a reproducible approximation of display timing. Network delay, render coalescing and physical monitor refresh can all differ.

The travel target is relative to the moving shoulder in chest coordinates. Rib clearance takes priority. A rotating torso, translating shoulder or correcting elbow can still produce a larger world or screen movement. There is no independent display limit on elbow travel. The same clearance check uses a rib volume and bone centerlines, so outer muscle meshes can still overlap.

The direct arm test checks both sides, unequal fitted lengths, a turning torso, curled fingers, a missing fingertip, missing and reacquired links, rapid successive samples, convergence, and clearance along an interpolated reach whose endpoints both clear the ribs. A modest reach must pass unchanged. The test also checks unrelated trunk, leg and foot transforms.

### Return timing and trajectory controls

The [timing sweep](hatha-v21.35-offsets.csv) holds the four-second trajectory and random streams fixed. We tested all 33 integer leads from 0 through 32 ms plus quarter steps from 4 through 10 ms and the two leads a microsecond apart. The lead shifts the exposure clock. The actual age difference also depends on frame rate and jitter. A new observation can land on either side of a display tick.

The table gives the distance between the two *estimated* elbow positions in the phone view at display tick 93. Both runs have the same true elbow position at this tick. The next columns give the larger absolute error of the two estimates and the worst elbow or wrist error over both views at ticks 93–98.

| Lead pair in ms | Split in mm | Elbow error in mm | Return peak in mm |
|---|---:|---:|---:|
| 6.75 / 7 | 0.1057 → 0.1057 | 46.3 → 46.3 | 123.2 → 123.2 |
| 6.906 / 6.907 | 0.0005 → 0.0005 | 46.3 → 46.3 | 123.2 → 123.2 |

We also repeated the 24 trajectories from 21.34. These were available during development. Each seed changes the motion, landmark noise, wrist bias and profile timing jitter. For each, the simulated phone ran at 15, 19 and 24 Hz with four different leads. The cameras and body proportions stayed the same. These are related challenges, so the counts below describe the fixture, with no claim about user-level incidence.

| All four seconds | 53 leads | 288 additional runs |
|---|---:|---:|
| Runs with a completed fit | 53 | 288 |
| Completed but unlinked | 0 | 0 |
| Runs with a changed trace | 34 | 197 |
| Arm joint samples | 50,880 → 50,880 | 276,480 → 276,480 |
| Under 100 mm | 35,917 → 35,917 | 211,630 → 211,614 |
| At least 350 mm off | 845 → 845 | 8,621 → 8,612 |
| Unavailable position | 0 → 0 | 0 → 0 |
| Chest-relative error step over 100 mm | 2,091 → 2,091 | 8,173 → 8,111 |
| Chest-relative error step over 200 mm | 222 → 190 | 963 → 565 |
| Velocity error over 5 m/s | 722 → 714 | 2,367 → 2,251 |
| Rib contact flags | 0 → 0 | 0 → 0 |
| Longest miss in seconds | 1.333 → 1.333 | 1.533 → 1.533 |
| Peak error in mm | 500.1 → 500.1 | 1021.2 → 1021.2 |

Each display tick contributes both elbows and wrists in both views. A missing position cannot count as a hit and continues a miss streak. Unavailable positions are counted separately from measured errors of at least 350 mm. A step is the change in chest-relative error. Velocity error includes chest motion. Contacts use the tracker audit’s rib proxy.

Here are the independent checks after each individual camera update within ticks 85–101. A joint could be off for a single phone update and recover before the next Mac tick.

| All camera updates in the window | 53 leads | 288 additional runs |
|---|---:|---:|
| Direction over 90° off | 33 → 33 | 3,810 → 3,810 |
| Missing link | 0 → 0 | 0 → 0 |
| Unlocated endpoint | 0 → 0 | 0 → 0 |
| Missing projection | 0 → 0 | 0 → 0 |
| Worst angle in degrees | 98.8 → 98.8 | 160.7 → 160.7 |
| Largest world error step in mm | 256.0 → 188.2 | 353.1 → 210.1 |
| Peak endpoint error in mm | 500.1 → 500.1 | 1021.2 → 1021.2 |
| Peak projection error in pixels | 139.9 → 139.9 | 237.3 → 237.3 |

The largest new error increase in the sweep was 28.4 mm on the left wrist at tick 11 in the Mac view. It used seed 43984107, 19 Hz and a 6 ms lead.

The largest new error increase in the additional runs was 151.8 mm on the right wrist at tick 86 in the Mac view. It used seed 3361656435, 15 Hz and a 5 ms lead.

### Did the picture actually move less?

The 3D error measures can improve even when the picture moves by the same amount. Here the first column tracks the estimated joint itself between consecutive Mac ticks. The other two compare its displacement to the known motion. Both views contribute. Each cell counts newly introduced / eliminated steps over 200 mm.

| Group | Estimated movement | World error change | Chest-relative error change |
|---|---:|---:|---:|
| 53 leads | 0 / 0 | 0 / 38 | 0 / 32 |
| 288 additional runs | 0 / 33 | 0 / 387 | 0 / 398 |

At the smaller threshold of 100 mm, the 288 additional runs had 72 new and 69 eliminated movements. A delayed correction can add a medium step on a later tick. The worst remaining movement in those runs was 300.4 mm for a true movement of 45.6 mm, at tick 33 of seed 3845979726 with a 19 Hz phone and 7 ms lead. Its earlier value was 300.5 mm.

### A remaining timing discontinuity

We found another boundary with the 19 Hz phone and seed 1149448047. The phone's 54th exposure landed **0.238 microseconds after** Mac tick 85 with a 6.751 ms lead, and **0.715 microseconds before** with 6.752 ms. Both versions put the Mac wrist 160.69 mm apart at tick 85 between those schedules. At tick 86 the difference was under 2 mm. This is the same true motion in both replays.

The two submissions can be much closer together than a screen refresh. Dividing the 160.82 mm correction by the 0.238 microsecond interval produces an enormous instantaneous velocity. We retain that measurement as evidence of sensitivity to submission order. It cannot tell us what speed a viewer saw. The first correction still gets a minimum budget, and a renderer can combine several submissions in a single refresh.

Reproduce from the same checkout by running these two trials and comparing `right_wrist` at frame 85. The synthetic report includes all eleven phases from 6.746 to 6.756 ms.

```sh
scripts/test-hatha.sh build/tests 1149448047 sleeve-fps-19-lead-6.751
scripts/test-hatha.sh build/tests 1149448047 sleeve-fps-19-lead-6.752
```

## What changes between the two camera updates?

An independent replay compared 336 prior sessions with 32 faster motion trials and 32 more with timing jitter and missing frames. A digest of the solved pose and time matched 21.34 on **all 504,016 submissions**. Only the displayed motion changed.

Each update contributes both wrists and elbows in both views. The second row below samples only at accepted Mac updates. These are overlapping measurements. A residual step measures the change in the error vector. A movement measures how far the model itself went. The image target is the true projection at the time of the selected image from that camera.

| Sampling clock | Samples | Under 100 mm | Missing | At least 350 mm off | Movement ≥200 mm | Residual step ≥200 mm | Image residual step ≥40 px | Image residual step ≥80 px |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Each update | 4,032,128 | 3,081,505 → 3,080,991 | 5,884 → 5,884 | 45,589 → 45,458 | 6,125 → 1,723 | 5,110 → 1,867 | 9,378 → 8,630 | 425 → 165 |
| Mac only | 2,257,920 | 1,694,775 → 1,694,694 | 3,826 → 3,826 | 26,984 → 26,939 | 7,384 → 7,286 | 4,477 → 4,229 | 8,777 → 8,797 | 404 → 323 |

No new residual steps reached 200 mm on the combined clock. At Mac cadence 260 disappeared and 12 appeared. Ten of those new ones were in the irregular timing trials. Neither version detached a link or entered its own rib proxy. An independent check with a 25 mm arm radius and a known reference torso still found 19 excess penetrations of at least 25 mm on the combined clock. Checking between frames found 20. Those counts were unchanged.

Two failures are especially relevant to a live test.

* **Fast return.** At 394p in `q4rv0t19`, both cameras saw the wrist. The hand moved at 3.38 m/s. The left wrist error in the Mac view grew from 153 to 355 mm even though the residual step fell from 353 to 179 mm. Both models agreed again within 54 ms.
* **Camera interruption.** At 666m in `w0rv2t19`, two intervening phone observations, an old wrist measurement and a hidden elbow still produced a 510 mm residual step between Mac samples for 38 mm of real travel.

### What a screen might show

A separate replay took six short motions through 104 exposure schedules. Over 978,432 endpoint observations the largest actual movement fell from 350 to 201 mm. The number of movements of at least 100 mm rose from 22,252 to 22,326. All 526 newly large movements occurred while both selected images were held. The model reached its original target each time. Of 55 new movements of at least 35 pixels in those held pairs, 52 took the phone projection farther from the corresponding image target. They came from two moments repeated with different timing.

We sampled the latest pose on hypothetical display clocks at zero phase and half a refresh later. At 60 Hz the number of residual speeds above 5 m/s fell by 212 and 206. At 120 Hz it rose by 2,098 and 2,219. A 42 mm change is enough to pass that speed at 120 Hz. The maximum decreased at both phases. A real display could present a different sequence of samples.

### Stationary arm control

We added 32 schedules covering slow cameras, fast cameras, repeated camera gaps and a stationary body. In the stationary interval, joint positions and image targets were fixed. The measured landmarks still contained noise, sleeve bias and occasional losses. **845 endpoint movements of at least 100 mm persisted.** In 795 of those movements, the observed landmark shifted less than 5 pixels in both views.

The clearest example was the right wrist in `still_7.00_0-17`, tick 95, event 3. The profile elbow returned. The Mac and phone wrist observations moved 1.31 and 2.32 pixels. The estimated wrist moved 200.48 mm, including 197.99 mm in depth. The phone projection moved 58.28 pixels. That movement actually brought the wrist closer to its true position.

A diagnostic used the Mac wrist ray and the phone's horizontal wrist coordinate on 421 affected episodes. With exact camera geometry the largest movement was 21.08 mm. The diagnostic used synthetic camera locations unavailable to the live tracker and ignored arm lengths. Its purpose was to test how much information remained when the two wrist heights disagreed. The next estimator test should preserve horizontal depth evidence through elbow loss and still follow a genuine rapid reach.

### Why the stationary wrist moves

In a follow-up experiment we held the two wrist measurements fixed. Changing only the vertical position of the Mac elbow by **0.02 pixels** changed wrist depth by **191 mm**. This is a separate estimator problem. It persists in 21.35.

With one elbow hidden, Mirror checks how well a straight arm would fit the observed elbow and the two wrist rays. At tick 93 the rays agreed on wrist depth. The apparent reach exceeded the fitted arm length by 45.47 mm and the implied elbow missed its ray by 36.26 mm. The combined discrepancy was 58.16 mm, just above the 54.30 mm limit. When the straight arm failed that test, the final aim also lost the paired wrist direction. Mirror fell back to a single-camera depth. The large movement at tick 95 corrected a decision made two ticks earlier.

In the same case, restoring just the final paired aim at tick 93 reduced wrist error from 180 to 8 mm. The later 200 mm correction fell to 17 mm. Hiding the returning elbow at tick 95 still left a 196 mm correction. A new elbow observation can coincide with the jump even when it did not cause the error.

We tested a simpler rule in an isolated build. With only one elbow observation and two usable wrist observations, aim the fitted forearm toward the paired wrist even if the hand is beyond the model's reach. The arm retains its fitted lengths. Across the eight stationary schedules large movements fell from 845 to 36. Across the 104 original schedules, placements within 100 mm rose from 770,026 to 791,252. Yet in one simulated phone interruption (`stall_7.00_1-0`, tick 90), left elbow error in the phone view rose from 44 to 502 mm. A second example without that interruption (`edge_none_7.00-0`, tick 442) went from 55 to 446 mm.

A second experiment chose the wrist direction closer to the previous forearm after accounting for upper arm rotation. It retained the stationary improvement. On the 104 schedules, the number of individual observations that worsened by at least 100 mm relative to 21.35 fell from 3,007 with the direct rule to 12 with the second rule. The second rule still increased error by up to 266 mm on the fast camera trials. Both experiments stay outside the app. These schedules informed the design, so a future change also needs new movements and camera setups.

## Overhead reaches

The [overhead results](hatha-v21.35-overhead.csv) include the two cameras, both arms and each segment for 198 schedules. In the 15 Hz stress trials the largest world error step fell from 337 to 189 mm. The peak absolute error stayed at 340 mm. In the 20 Hz field trials the step fell from 206 to 167 mm. No scored arm link was missing or reversed in those windows.

In 84 more profile timing trials, including a 12 Hz phone and a 60 Hz phone, the largest right wrist error step at 12 Hz fell from 246.5 to 170.5 mm. The peak error remained 245.2 mm. The other rates had unchanged right wrist peaks. The checker compared all non-arm traces against the control.

The next table covers both wrists and elbows at Mac cadence. Two groups varied frame rate from 12 to 60 Hz, timing and noise over ticks 1010–1138. A third used both arms together or one arm held low, over ticks 1040–1088. Missing samples count against the hit rate. The step column uses chest-relative error.

| Group | Trials | Samples | Under 100 mm | Missing | At least 350 mm off | Step over 100 mm | Velocity error over 5 m/s |
|---|---:|---:|---:|---:|---:|---:|---:|
| Original timings | 108 | 111,456 | 85,908 → 85,906 | 0 → 0 | 44 → 45 | 530 → 530 | 64 → 60 |
| New timings | 108 | 111,456 | 86,244 → 86,238 | 0 → 0 | 43 → 45 | 547 → 545 | 55 → 52 |
| One or both arms | 144 | 56,448 | 37,784 → 37,771 | 32 → 32 | 55 → 61 | 489 → 477 | 76 → 64 |

## Full regression matrix

The [complete results by test group](hatha-v21.35.csv) cover 20 seeds with 138 courses each. Both versions scored 4,489,056 paired ticks. The same 162 of 2,760 courses failed to enroll. Those contribute zero to the mean course hit rate. Percentiles are averaged over enrolled courses, visibility splits count individual joint opportunities, and maxima cover all scored courses. World hits require absolute error below 100 mm. The triangulated score reconstructs a point from the two rendered projections. The visibility rows use chest-relative error below 100 mm, exclude torso contact from hits, and require a visible overlay. Step error uses the change in chest-relative error, while velocity error includes the movement of the chest.

| Measure | 21.34 | 21.35 |
|---|---:|---:|
| World hits | 75.13949% | 75.13934% |
| Triangulated hits | 84.77056% | 84.77034% |
| When visible in this view, Mac / phone | 86.3507% / 83.5277% | 86.3506% / 83.5274% |
| When visible only in the other view, Mac / phone | 52.3251% / 64.7681% | 52.3249% / 64.7681% |
| When hidden in both, Mac / phone | 32.3819% / 31.8968% | 32.3819% / 31.8968% |
| Missing joints / unlocated world positions | 4,350,305 / 4,849,954 | 4,350,305 / 4,849,954 |
| Detached chains / rib crossings in Mac / phone | 0 / 0 / 0 | 0 / 0 / 0 |
| Mean p95 world error / anchor error, mm | 136.9003 / 43.9918 | 136.9009 / 43.9918 |
| Mean p95 projected error, px | 33.6902 | 33.6907 |
| Mean p95 thorax / hip axis / shoulder axis error, degrees | 6.925 / 6.994 / 10.232 | 6.925 / 6.994 / 10.232 |
| Mean p95 scale error | 11.529% | 11.529% |
| Mean p95 chest-relative step error, mm | 17.54201 | 17.54117 |
| Mean course peak velocity error, m/s | 4.26150 | 4.11137 |
| Peak velocity error, m/s | 13.436 | 11.485 |
| Peak planted ankle step, mm | 348.48 | 348.48 |
| Worst position error, mm | 1502.35 | 1502.35 |
| Longest sustained miss, seconds | 62.40 | 62.40 |

A total of 659 course summaries changed. The world hit rate rose in 16, stayed the same in 589 and fell in 54. The largest gain was 0.010 percentage points. The largest decline was 0.020 points.

### Replaying every changed course

We replayed all 659 enrolled courses with any difference in their summary. A matching summary elsewhere can still hide a short-lived error. Each full replay had to reproduce its original summary. Wrist truth, visibility and image age had to match between versions.

| Wrists across both views | 21.34 → 21.35 |
|---|---:|
| Located out of 4,934,592 | 4,337,144 → 4,337,144 |
| Under 100 mm | 2,785,417 → 2,785,267 |
| At least 400 mm off | 23,865 → 23,882 |
| Over 100 mm error step | 33,548 → 33,804 |
| Velocity error over 5 m/s | 7,780 → 7,552 |
| Forearm direction over 90° off | 12,140 → 12,129 |
| At least 400 mm off with image error ≤5 px | 7,369 → 7,364 |

The biggest gain was for seed 1428007680-noise-2433281241 in `mac-center-phone-sensor26-l-field` at 1596 on the phone. The right wrist error went from 463.5 to 294.7 mm. The largest regression was for seed 2317029-noise-8930145 in `mac-center-phone-sensor26-l-field` at 1588 on the phone. The right wrist error went from 114.7 to 258.9 mm. Across these replays, 42 wrist observations improved by more than 100 mm and 134 worsened by more than 100 mm.

### Rib clearance

We compared each reconstructed upper arm and forearm with a proxy for the reference rib cage and subtracted any penetration already present in the reference motion. The raw comparison includes torso placement error. In 21.34 we counted 2,202,364 positive contacts with 864,012 unavailable and 113.63 mm maximum excess. In 21.35 we counted 2,202,364 positive contacts with 864,012 unavailable and 113.63 mm maximum excess. These are segment observations. They do not count distinct events or test the complete outer mesh.

The table isolates the 9,384 changed segment observations. For each threshold it counts new crossings / resolved crossings. Rigid alignment fits the two shoulders and two hips back to the known torso. The last row also allows uniform scaling. These diagnostic transforms never enter the tracker or the absolute scores.

| Comparison | Scored | >0 mm | >5 mm | >10 mm | >25 mm | >50 mm | Worst increase |
|---|---:|---:|---:|---:|---:|---:|---:|
| Absolute | 9,384 | 10 / 10 | 8 / 10 | 1 / 10 | 2 / 4 | 0 / 0 | 11.5 mm |
| Rigid | 9,384 | 0 / 4 | 4 / 6 | 0 / 4 | 4 / 4 | 0 / 0 | 5.7 mm |
| Rigid plus scale | 9,384 | 4 / 2 | 2 / 2 | 8 / 0 | 2 / 6 | 0 / 0 | 6.0 mm |

### Controls

All 119 focused courses completed. World hit rate rose in 4 courses, fell in 10, and stayed unchanged in 105. The mean course p95 absolute error moved from 204.674 to 204.671 mm.

The independent controls include brief wrist gaps, crossings, knee and ankle dropouts, chair and cat poses, and the transition from overhead reach. The table lists the controls whose CSV results changed. Some include whole-course measurements that also score the arms.

| Sweep | Changed rows | Total rows |
|---|---:|---:|
| chair | 12 | 528 |
| reach | 39 | 61 |
| gap | 13 | 20 |
| timing | 42 | 99 |
| phase | 62 | 99 |
| extension | 5 | 66 |
| occlusion | 4 | 198 |
| phone | 10 | 396 |

Identical files in the remaining controls include adjacent, cat, ankles-raw, mobile, reversal.

On the occlusion sweep only the left wrist changed, for seed 191291093 with a 14 or 15 ms lead. In both views its maximum error step decreased by about 1.6 mm. Its average error rose by less than 0.07 mm.

On the extended-arm sweep (phone), the left wrist changed for seed 218306 at leads from 6 to 10 ms. The largest error step across that sweep fell from 302 to 254 mm while mean absolute error increased by about 0.06 mm. The leg sweeps (timing, phase and extension) changed only in measures that cover the entire body.

Here are the two dedicated wrist sweeps. A smoother large correction can introduce a later movement above a lower threshold.

| Run | Opportunities | World hits % | Above 100 mm | Static jumps | Peak velocity error, m/s |
|---|---:|---:|---:|---:|---:|
| reach | 321408 | 69.285 → 69.27 | 3053 → 3145 | 409 → 437 | 11.689 → 10.501 |
| gap | 107136 | 67.194 → 67.186 | 579 → 596 | 68 → 68 | 11.988 → 11.988 |

Both salute motions ran at 17 and 18 ms. All 11 Python tests, the collision checks, ten anatomy plates, five camera fixtures and nine window layouts passed. The signed app and test executable came from the same 253 checked inputs. A temporary disk space failure interrupted two test writers. We recovered space by losslessly compressing 226 older local synthetic traces from 21.20–21.22 and verified every decompressed file against its original. We reran both complete groups with the same executable and checked the summary and input hashes. The recovery record is included in the synthetic reports.

These results apply to synthetic landmarks, silhouettes and reference fixtures. The tests do not establish live detector accuracy, camera synchronization on a specific device, or the exact refresh cadence of an individual display.
