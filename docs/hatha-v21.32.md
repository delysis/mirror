# Mirror 21.32 · Keeping the hand on the right side of the shoulder

One camera saw the wrist but lost the elbow as the mannequin lowered its arms. In [21.31](hatha-v21.31.md), the right wrist missed its target by almost a metre. It stayed at least 35 cm away for 25 consecutive display frames in one view. The same replay now peaks at **18 cm**. Moving the phone exposure by one millisecond still produces a short error of **36 cm**.

These tests use synthetic landmarks, masks, occlusions and timing. They exercise the Swift tracking and projection code. They cannot tell us how often a live camera would make the same detection errors.

## Why the hand went the wrong way

In the front view, two elbow depths can project to the same pixel with the correct upper-arm length. [SharedLimbs.swift](../Sources/SharedLimbs.swift) checks whether a forearm from either point can reach the front camera’s wrist ray. If the phone sees the wrist, the tracker also checks the point on that ray nearest the phone ray.

The two checks used different margins. The first combined the 4% allowances of the two segments in quadrature. The second allowed only 4% of the forearm length. A returning phone wrist could veto a sound correction on several successive updates.

| Front exposure, s | Excess reach to front ray, current / alternative | Wrist distance mismatch, current / alternative | Previous check | New check |
|---:|---:|---:|---|---|
| 39.400 | 17.13 / 3.07 mm | 23.43 / 14.68 mm | Reject | Reject |
| 39.433 | 26.25 / 8.60 mm | 57.45 / 10.45 mm | Reject | Accept |
| 39.467 | 30.36 / 7.65 mm | 73.21 / 12.76 mm | Reject | Accept |
| 39.500 | 43.28 / 11.67 mm | 154.92 / 11.73 mm | Reject | Already recovering |

The table follows the old branch. Both checks now use the same **14.59 mm** absolute allowance in this case. The alternative must still improve front reach by more than one forearm margin, **9.23 mm** here. We kept the limits on motion, ray separation, sample age, prior direction and competing observations. The solver gets no course identifiers, true poses or timing overrides.

This is an empirical fit allowance. At the first changed decision the wrist rays miss by 94 mm. They share the front measurement with the reach test. Propagating link length errors alone at that angle would give about 9.25 mm. The improvement establishes that the previous veto caused this failure. It does not establish a calibrated uncertainty model.

## Counting what happens between frames

The new [regression test](../Tests/HathaMatrix.swift) covers frames 1040–1105, including 17 frames past the earlier test. It checks both views and both arms after each of 66 Mac and 43 phone submissions at each of two leads. The original 138-course schedule and its random draws stay intact. The wider window also checks the velocity error of the right wrist and elbow on the display clock. We compared the full traces and summaries of the instrumented runs to the uninstrumented binaries before interpreting individual decisions.

| Right arm at 20 Hz, 7 ms lead | 21.31 | 21.32 |
|---|---:|---:|
| Worst wrist error at a display frame | 961.9 mm | 179.8 mm |
| Worst wrist error after either camera update | 966.4 mm | 179.8 mm |
| Worst projected wrist error after either update | 316.4 px | 61.3 px |
| Worst upper arm / forearm angle error | 158.7° / 152.5° | 30.2° / 24.1° |
| Upper arm / forearm observations over 90° off | 69 / 47 | 0 / 0 |
| Largest wrist error step between updates | 144.2 mm | 84.2 mm |
| Wrist observations under 10 cm at display frames | 36 / 132 | 85 / 132 |
| Wrist observations at least 35 cm off at display frames | 50 / 132 | 0 / 132 |

At 8 ms the profile mismatch reaches 30.97 mm, then the front reach excess alone is 16.02 mm. Both exceed the new allowance. The correction waits for the next phone observation, when the wrist has disappeared. The displayed wrist error still peaks at 356.8 mm and the largest display step is 246.4 mm. At identical ground-truth positions, the maximum separation of the two timing runs falls from 937 to 372 mm. The number of frame and view pairs differing by over 100 mm falls from 56 to 12. The remaining peak is at frame 1067.

## Repeating the motion at different camera timings

At 20 Hz, we varied the phone lead from 0 through 32 ms in 1 ms increments. In the extended window, all 528 link summaries matched the expected camera counts with no missing locations or projections. We compared every full diagnostic trace to the corresponding release checker. The change affected leads 0 through 7. Across the 33 timings, the worst wrist error after either submission dropped from **968 to 377 mm**. Right upper arm observations over 90° off fell from 463 to zero and forearm observations over 90° off from 318 to zero. The largest wrist error step stayed at 227 mm. Orientation improved more than smoothness.

For a direct comparison to the previous tests, the next table scores the shorter 1040–1088 display window. Each row has 3,234 right wrist observations across both views, with none lost.

| Phone rate and noise seed | Within 100 mm | At least 350 mm off | Step over 100 mm | Velocity error over 5 m/s | Peak miss |
|---|---:|---:|---:|---:|---:|
| 20 Hz · 913181172 | 1,754 → 2,080 | 351 → 30 | 160 → 76 | 39 → 27 | 964 → 377 mm |
| 12 Hz · 561004733 | 1,554 → 1,671 | 367 → 201 | 312 → 288 | 129 → 105 | 941 → 645 mm |

In the older field and stress replays at 15, 20 and 30 Hz, 32 of 1,584 link summaries changed. No peak endpoint error increased. No link reversed beyond 90°. The 20 Hz field peak remains 350 mm.

### Can a better descent hide a worse recovery?

Yes. We repeated 108 camera configurations from 21.31, then used six fresh noise streams for a second set of 108. Each combines six phone rates (12, 15, 20, 24, 25 and 60 Hz) with three timings for each stream. The table counts both elbows and wrists in both views. The two 108-run panels cover frames 1010–1138. The last panel varies unilateral and bilateral reaches at 15 Hz, four leads and twelve noise seeds on frames 1040–1088. The old scores in all repeated panels match the published 21.31 results exactly.

| Panel | Observations | Within 100 mm | At least 350 mm off | Step over 100 mm | Velocity error over 5 m/s | Missing |
|---|---:|---:|---:|---:|---:|---:|
| Repeat | 111,456 | 85,019 → 85,444 | 489 → 117 | 671 → 587 | 99 → 83 | 0 → 0 |
| Fresh noise | 111,456 | 85,335 → 85,690 | 700 → 475 | 668 → 579 | 122 → 84 | 0 → 0 |
| 144 arm variations | 56,448 | 37,584 → 37,763 | 145 → 56 | 541 → 501 | 98 → 80 | 32 → 32 |

During frames 1089–1138 the repeat panel lost 84 hits and the fresh one lost 55. Severe errors in those windows fell from 22 to zero and from 50 to 40 respectively. With fresh noise 2169045706 at 24 Hz and 9 ms lead, the initial wrist peak fell from 954 to 237 mm. At frame 1102 the Mac elbow error went from 15 to 126 mm. The worst elbow error across that return still fell from 381 to 141 mm. We count the local loss separately.

Two large misses survived. With noise 3146498491 at 12 Hz and 6 ms lead the right wrist missed by 944 mm. The two profile mismatches were 28.44 and 36.90 mm just before the prior lost its sign. At 25 Hz, 31 ms and noise 2169045706 the right wrist missed by 940 mm. The alternative missed the profile constraint by 19.35 mm against 73.06 mm for the current solution. These cases need different evidence to resolve the depth ambiguity.

### An alternative still under evaluation

A separate experiment allowed up to 15% of forearm length **only** when the alternative fit the phone wrist better by more than twice the combined reach tolerance. The front reach test stayed unchanged. This version is outside the shipped app.

Of the 207 comparisons, 108 used the fresh noise panel. In the narrower 1040–1105 window of that panel, severe errors fell from 475 to 41 across 57,024 endpoint observations, and the 25 Hz miss above fell from 940 to 200 mm. The 12 Hz miss in the separate repeat panel stayed at 944 mm. The largest local loss in the 207 comparisons was 133 mm at frame 1099 on a 60 Hz elbow return with noise 3095406208 and 1 ms lead. All 119 focused course summaries matched 21.32. The change needs independent assessment of wrong-wrist detections and rapid reversals before expanding the margin.

The diagnostic build had extended a reference-only assertion to unrelated noise seeds. It stopped eight 15 Hz runs. We reran all 18 affected settings with the original test windows in both builds, verified that the ten common runs agreed exactly, and included all 18 in the experimental totals. None were excluded or scored as successes by default.

## Three independent challenges

The panels use different motions and clocks. A hit requires absolute error under 100 mm. A severe error is at least 350 mm. Counts include each view separately, and the two views share a pose estimate. The panels overlap in purpose and should not be pooled as independent evidence.

* **New trajectories.** In 96 sessions across eight setups, four body-space movements and six visibility or wrist conditions, nine sessions changed. Across 501,120 opportunities per joint type, elbow hits rose from 441,986 to 442,176 and wrist hits from 349,883 to 349,986. Forty severe observations cleared the threshold and one moved from 347 to 351 mm. Forty-six error steps of at least 100 mm cleared the threshold and 29 appeared. A rapid second lift in the compact 24 Hz setup still lost elbow accuracy for about half a second. At update 448m in `g2lv2t16` wrist error rose from 69 to 190 mm. In the same episode the mean elbow error fell from 184 to 111 mm.
* **Camera delivery order.** The same 21 inputs were replayed at zero, 8 and 25 ms of phone delay and with alternating 2 and 31 ms delays. Of 2,154,496 endpoint and view observations per build, severe errors fell from 2,779 to 2,160, reversed links from 351 to four, and steps of at least 100 mm from 8,341 to 8,223. Missing outputs stayed at 1,584. There were 1,033 gains and six losses of at least 100 mm. All six losses were on the returning right elbow at 24 Hz with 25 ms delivery delay. The worst went from 16 to 134 mm. Even when the two most recent exposures matched, changing delivery order could leave estimates 539 mm apart.
* **Moving arms and biased lenses.** Thirty runs varied the body, camera tilt, lens bias, elbow occlusion and coherent wrist drift. In 270,720 observations, only 40 positions changed. All improved, but only four crossed into the hit range. In 19 nearby settings including the original, 14 triggered the correction. No new 100 mm steps appeared, but each active correction added two sub-frame velocity errors of at least 5 m/s. The separate `s4r2` replay still put a hidden elbow 340 mm apart at 6.75 versus 7.00 ms of lead in both versions.

### How much of the timing effect comes from simulation?

The usual fixture draws noise in submission order. When the cameras trade places in the queue, their simulated errors can trade places too. A separate diagnostic assigned each camera the exact per-exposure random draws it received at 17 ms, then varied phone lead from 16 to 17 ms at 13 settings. Both noise schedules reproduced the full 17 ms trace byte for byte.

Across the 16.657 to 16.667 ms boundary, peak separation of wrist estimates at common display frames fell from 104.7 to 76.9 mm when the draws stayed with each camera. At 16.667 ms the simulated clock recorded 22 ties. The phone update at a tie comes first. Which data have arrived at a display frame matters even with controlled noise. The comparison cannot separate availability of a newer sample from solver history.

At 17 ms, two closely spaced submissions produced an apparent error velocity of 229.8 m/s. The largest velocity error on the regular display clock was 7.21 m/s. The former measures a correction divided by the interval between packets. It should never be interpreted as physical wrist speed. We retain the raw step at a tie and skip division by zero.

## Full regression matrix

The [complete results by test group](hatha-v21.32.csv) cover 20 seeds with 138 courses each. Both versions scored 4,489,056 paired ticks. The same 162 of 2,760 courses failed to enroll. Those contribute zero to the mean course hit rate. Percentiles are averaged over enrolled courses, visibility splits count individual joint opportunities, and maxima cover all scored courses. World hits require absolute error below 100 mm. The triangulated score reconstructs a point from the two rendered projections. The visibility rows use chest-relative error below 100 mm, exclude torso contact from hits, and require a visible overlay. Step error uses the change in chest-relative error, while velocity error includes the movement of the chest.

| Measure | 21.31 | 21.32 |
|---|---:|---:|
| World hits | 75.13844% | 75.13883% |
| Triangulated hits | 84.76949% | 84.76988% |
| When visible in this view, Mac / phone | 86.3491% / 83.5272% | 86.3496% / 83.5275% |
| When visible only in the other view, Mac / phone | 52.3251% / 64.7651% | 52.3251% / 64.7663% |
| When hidden in both, Mac / phone | 32.3817% / 31.8968% | 32.3819% / 31.8968% |
| Missing joints / unlocated world positions | 4,350,305 / 4,849,954 | 4,350,305 / 4,849,954 |
| Detached chains / rib crossings in Mac / phone | 0 / 0 / 0 | 0 / 0 / 0 |
| Mean p95 world error / anchor error, mm | 136.9150 / 43.9918 | 136.9107 / 43.9918 |
| Mean p95 projected error, px | 33.6929 | 33.6918 |
| Mean p95 thorax / hip axis / shoulder axis error, degrees | 6.925 / 6.994 / 10.232 | 6.925 / 6.994 / 10.232 |
| Mean p95 scale error | 11.529% | 11.529% |
| Mean p95 chest-relative step error, mm | 17.54349 | 17.54295 |
| Mean course peak velocity error, m/s | 4.26301 | 4.26289 |
| Peak velocity error, m/s | 13.436 | 13.436 |
| Peak planted ankle step, mm | 348.48 | 348.48 |
| Worst position error, mm | 1502.35 | 1502.35 |
| Longest sustained miss, seconds | 62.40 | 62.40 |

Only 20 course summaries changed. The world hit rate rose in 16, stayed the same in 3 and fell in 1. The largest gain was 0.160 percentage points. The largest decline was 0.010 points.

### Replaying every changed course

We replayed all 20 enrolled courses with any difference in their summary. A matching summary elsewhere can still hide a short-lived error. Each full replay had to reproduce its original summary. Wrist truth, visibility and image age had to match between versions.

| Wrists across both views | 21.31 → 21.32 |
|---|---:|
| Located out of 149,760 | 142,192 → 142,192 |
| Under 100 mm | 92,419 → 92,603 |
| At least 400 mm off | 313 → 248 |
| Over 100 mm error step | 1,093 → 1,051 |
| Velocity error over 5 m/s | 229 → 225 |
| Forearm direction over 90° off | 135 → 135 |
| At least 400 mm off with image error ≤5 px | 102 → 100 |

The biggest gain was for seed 216513-noise-671503 in `mac-center-phone-main26-r-field` at 1072 on the Mac. The left wrist error went from 594.9 to 82.5 mm. The largest regression was for seed 3121709 in `mac-720-phone-sensor-r-stress` at 1832 on the Mac. The left wrist error went from 171.2 to 324.9 mm. Across these replays, 259 wrist observations improved by more than 100 mm and 4 worsened by more than 100 mm.

### Rib clearance

We compared each reconstructed upper arm and forearm with a proxy for the reference rib cage and subtracted any penetration already present in the reference motion. The raw comparison includes torso placement error. In 21.31 we counted 53,610 positive contacts with 11,692 unavailable and 106.38 mm maximum excess. In 21.32 we counted 53,612 positive contacts with 11,692 unavailable and 106.38 mm maximum excess. We count segment observations. A single contact may span multiple frames. The check covers an approximate volume and can miss outer mesh overlap.

A second replay reproduced all 2,122 changed segment observations exactly. For each threshold it counts new crossings / resolved crossings. Rigid alignment fits the two shoulders and two hips back to the known torso. The last row also allows uniform scaling. These diagnostic transforms never enter the tracker or the absolute scores.

| Comparison | Scored | >0 mm | >5 mm | >10 mm | >25 mm | >50 mm | Worst increase |
|---|---:|---:|---:|---:|---:|---:|---:|
| Absolute | 2,122 | 2 / 0 | 1 / 0 | 1 / 0 | 0 / 0 | 0 / 0 | 4.5 mm |
| Rigid | 2,122 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 | 0.1 mm |
| Rigid plus scale | 2,122 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 | 0.0 mm |

### Controls

All 119 focused courses completed. The new noise stream also ran at the standard rate against the previous release. World hit rate rose in two courses and stayed unchanged in 117. The mean course p95 absolute error moved from 204.697 to 204.683 mm.

The adjacent timing, Cat, Chair, reach, wrist gap, ankle, mobile, leg timing, recovery, extension, reversal and occlusion outputs matched 21.31 byte for byte.

In the separate phone depth tests, 66 of 396 rows changed, all for the right wrist in `mac-center-phone-ultra13-l-stress` at seed 217912 and noise 984251. Both views improved their peak position and projected errors at all 33 leads. In 24 rows the peak error step increased, by up to 55.8 mm. Across all 396 rows the mean peak step fell from 114.31 to 112.30 mm.

The separate wrist controls still recorded 3,053 large steps in 321,408 reach opportunities and 579 in 107,136 gap opportunities. Both salute motions ran at 17 and 18 ms. All 11 Python tests, the collision self-checks, ten anatomy plates, five reference fixtures and nine window layouts passed. The signed app and test run used the same 252 checked input files.

## Reproduction

Run from the project root on macOS. The first two commands exercise the new guards. The third exercises the previous 20 Hz guard with the original noise stream.

```bash
MIRROR_HATHA_NOISE_SEED=913181172 scripts/test-hatha.sh build/tests 2317029 mac-center-phone-sensor26-l-field-fps-20-lead-7
MIRROR_HATHA_NOISE_SEED=913181172 scripts/test-hatha.sh build/tests 2317029 mac-center-phone-sensor26-l-field-fps-20-lead-8
MIRROR_HATHA_NOISE_SEED=8930145 scripts/test-hatha.sh build/tests 2317029 mac-center-phone-sensor26-l-field-fps-20-lead-8
```

For the [66 display comparisons](hatha-v21.32-offsets.csv), vary the lead from 0 through 32 ms at 20 Hz with noise 913181172 and at 12 Hz with noise 561004733. They cover the original 1040–1088 window. For the [1,584 segment comparisons](hatha-v21.32-overhead.csv), use 15, 20 and 30 Hz with noise 8930145 on the field course and noise 3560165385 with seed 566687046 on `mac-center-phone-sensor26-l-stress`. The stress window is 1804–1853. Compare with commit `60f6b6a7`. Timing changes also alter which noisy observations arrive, so only the before and after comparisons at a fixed setting isolate the solver.

The local *Mirror 21.32 synthetic reports.zip* contains the per-course comparisons, diagnostic probes and independent tests. The [matrix summary](hatha-v21.32.csv) is in the project. No camera was used during qualification.
