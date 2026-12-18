# Mirror 21.29 · Lowering an arm when the second camera loses it

As the synthetic subject lowered a raised arm, the model sometimes kept the elbow on the wrong side of the shoulder. The hand ended up more than a meter from its target. The tracker now checks whether the forearm could reach the observed wrist from each possible elbow position.

On the original return, **neither arm segment reversed in any of the 33 camera timings tested**. The worst right wrist error across those timings fell from 1,064 to 340 mm. The correction can still arrive abruptly. In a separate set of 20 motion tests, wrist errors of at least 350 mm fell by 47%. The largest remaining error was 1.16 m.

These are camera-free measurements of the Swift tracker and the resulting geometry. Simulated lenses and known 3D motion let the tests measure depth even when one image looks correct. Real-world stability remains unverified.

## What went wrong

The [previous investigation](hatha-v21.28.md#where-the-arm-still-fails) isolated the return from Upward Salute to Mountain in course c33a. At tick 1841 the Mac shoulder missed by 11 mm, the elbow by 639 mm and the wrist by 1,046 mm. The shoulder-to-elbow vector was 168° off. A common translation or a uniform change in scale cannot produce that reversal.

With the phone missing both right-arm markers, the elbow pixel in the Mac view defines a line in space. The sphere of possible elbows around the shoulder generally intersects this line twice. Near tangency the two answers look alike, then diverge. Carrying the last depth can pick the wrong branch for the entire return.

For each intersection E, take the observed wrist line with point O and unit direction d. The shortest possible forearm to this line has length ‖(E − O) × d‖. Use the positive part of that distance minus the fitted forearm length as the excess. The two intersections must use their full shoulder radius even when the motion filter has damped the live estimate. Both reachable answers get zero cost.

At tick 1828, for a 253.49 mm forearm, the carried branch exceeded reach by 15.40 mm and the alternate by 0.93 mm. The 4% tolerance was 10.14 mm. In this situation the new test can challenge the carried depth. It requires the alternate to fall within tolerance and the improvement to exceed that tolerance. This limit was chosen in development. It has no special anatomical significance.

A second safeguard restricts this reach preference to depth estimates that agree on the direction of bend. The carried and alternate directions must put the elbow on the same side of the plane through the shoulders and the long axis of the chest. A wrist measurement alone can otherwise turn a forward descent into a backward swing.

The check applies to a previously raised arm with uncertain depth, a resolved pair of calibrated views, usable Mac elbow and wrist markers, no usable profile elbow or wrist and no stereo wrist solution. The existing motion bounds still limit the correction. If the test is inconclusive, the previous motion, visibility and flexion rules still apply. The production code has no access to reference poses, case identifiers or future observations.

## The original return at 33 timings

The [per-view ledger](hatha-v21.29-overhead.csv) covers ticks 1804–1853, a 30 Hz Mac, a 15 Hz phone, and leads of 0 through 32 ms in 1 ms steps. The tracker consumes the entire 1,872-tick course. Each timing contributes 50 Mac and 25 phone inputs in the window. Both views are scored after each input, including tied timestamps. The two views share one body. The observations are correlated.

| Across all submissions, Mac / phone | 21.28 | 21.29 |
|---|---:|---:|
| Upper arm over 90° off, count | 730 / 757 | 0 / 0 |
| Forearm over 90° off, count | 229 / 198 | 0 / 0 |
| Peak upper arm error | 168.78° / 159.11° | 42.56° / 35.26° |
| Peak forearm error | 158.60° / 168.51° | 52.22° / 43.19° |
| Peak elbow error, mm | 640.72 / 610.94 | 228.39 / 162.85 |
| Peak wrist error, mm | 1,063.60 / 1,029.29 | 340.49 / 229.07 |
| Peak wrist projection error against newest pose, px | 134.19 / 491.83 | 83.62 / 101.87 |
| Missing, unlocated or unprojected right elbow or wrist | 0 / 0 | 0 / 0 |
| Peak change in elbow error, mm | 134.81 / 137.23 | 223.05 / 223.54 |
| Peak change in wrist error, mm | 338.07 / 334.56 | 336.52 / 337.05 |

At the original 8 ms lead the Mac wrist peak fell from 1,045.64 mm at 1841 to 304.65 mm at 1845. The phone peak fell from 1,020.25 to 198.29 mm. At 30 Hz across all leads, mean wrist error fell from 373.77 to 96.31 mm on the Mac and from 378.79 to 122.30 mm on the phone. Peak changes in wrist error fell from 344.10 to 313.71 mm and from 339.35 to 313.62 mm respectively.

The regression checks both link directions, completeness, wrist steps, world and image peaks after every input, plus endpoint positions and velocity residuals on Mac ticks. The older solver was replayed with the same extra observations and without the new limits. All display-tick summaries from that driver matched the archived 21.28 checker. The outgoing checker also matched the measurements taken before adding the assertions.

## Transfer to other arm motions

Two development sets influenced this change. The initial algorithm rewarded the alternate elbow even when both solutions contradicted the wrist. That sometimes helped a forward reach but produced a reversal on the return behind the body. In 32 asymmetric courses, four failed enrollment in every version. Requiring the alternate to be feasible eliminated 275 newly missed elbow samples in the remaining 28. Large wrist steps still increased by 41 across all submissions. With the added bend check, errors of at least 350 mm fell from 1,356 to 1,075 elbows and 3,458 to 3,113 wrists relative to 21.28.

The first full comparison also revealed two new reversals in Mountain. With only the reach test, seed 1475283003 at tick 1073 went from 30 to 864 mm of left wrist error. In seed 4117315 at a 29 ms lead the right wrist went from 64 to 972 mm at tick 1076. At the first correction in the latter case the two bend coordinates were +0.13 and −0.67. A change between them would reverse flexion. The added check restored the original trajectory in these failing windows. Across all 33 leads in each case, the final guard restored every available 21.28 wrist error in ticks 1010–1110. The original errors remain, including a 985 mm peak in seed 4117315. Both cases have regression limits.

An independent reviewer froze **20 sessions** before the first full comparison. We reused them to assess the final bend check, so they are development evidence. Five 24-second two-arm motions varied proportions, pauses, direction changes, occlusions, phone rate, timing jitter and camera placement. All 20 fitted and linked. Each joint type contributed 98,304 arm-view samples across both clocks. The reference was identical for each matched comparison. Missing samples count as misses.

| All submissions | Elbow 21.28 | Elbow 21.29 | Wrist 21.28 | Wrist 21.29 |
|---|---:|---:|---:|---:|
| Within 100 mm | 70,207 | 71,904 | 29,600 | 30,162 |
| Within 100 mm during motion ≥900 mm/s | 577 / 1,008 | 605 / 1,008 | 2,200 / 11,744 | 2,329 / 11,744 |
| Missing | 0 | 0 | 6,186 | 6,186 |
| Error ≥350 mm | 2,076 | 1,001 | 3,857 | 2,041 |
| Link direction ≥90° off | 1,047 | 385 | 893 | 582 |
| Change in error ≥100 mm | 68 | 62 | 726 | 717 |

At 30 Hz, wrist steps of at least 100 mm fell from 712 to 662. Steps of at least 200 mm fell from 53 to 51. The simulator reported no detachment or rib crossing in these 20 sessions.

These improvements have a cost. In two timings of v1le1 the earlier reach-only variant corrected an inherited 1,157 mm wrist error. The bend check preserves the 21.28 trajectory throughout both of those sessions, including that failure. All ten newly severe elbow samples occurred in v4re2t27 and v4re2t28, two adjacent timings of the same broad build in loose clothing. At tick 428 the left elbow went from 92 to 355 mm off. The wrist improved from 489 to 411 mm.

### Why the new elbow error persisted

A separate diagnostic replay found the first difference well before the error peak. On phone submission 353p in v4re2t27, the two excesses were 16.35 and 2.55 mm against a 7.62 mm tolerance. The correction initially helped. At 392m the elbow error fell from 331 to 85 mm. Then the hand disappeared during a real reversal. When the roots separated again, **both** could reach the observed wrist. The new test had no reason to fire at 420p, 421p or 421m. Disabling it earlier restored both the old failure and the later recovery at both leads.

Both versions had the same 907 mm wrist error in v2le2t06. Restoring the hidden phone elbow alone brought that error down to 196 mm. This experiment changes the input and is excluded from the release scores. These cases are reasons to preserve competing depth estimates through a reversal.

## Exposure timing and what appears on screen

The main score compares both estimates with the newest physical pose. The app can display older paired images. An exploratory driver also reprojected the exact synthetic body at the timestamp of each displayed image, using that image's original lens pose. With the stock pairing policy it reproduced all 132 right-arm peak comparisons across both lenses at 15 Hz. It then compared 15, 20 and 30 Hz phone streams over the same 33 leads. These tests inspect submitted states. The renderer can coalesce updates before drawing.

At 15 Hz, changing the lead from 17 to 18 ms doubled the oldest displayed Mac image age from 33 to 67 ms. The tracker prefers a previous frame if it cuts skew by over 2 ms. The number of repeated pairs in 74 transitions rose from 25 to 49. The Mac wrist peak at Mac ticks rose from 201 to 340 mm. Even against the actual selected Mac image the peak rose from 31 to 54 px. Pairing contributes to a real overlay error.

The all-input peak wrist velocity error rose from 202 to 253 m/s. At the 32 ms lead, two submissions 1.33 ms apart selected pairs whose newest timestamps were 66.67 ms apart. The Mac wrist residual changed by 337 mm. The rate reflects how the solver catches up when the pair changes. At 30 Hz Mac ticks the highest wrist velocity error fell from 10.18 to 9.41 m/s.

In a diagnostic variant the tracker kept both newest inputs when they were within 33.34 ms. The table uses the right wrist in both views after every input. The last two columns give the worst image error at the displayed exposure.

| Phone | Steps ≥100 mm, stock | Steps ≥100 mm, variant | Stock Mac / phone, px | Variant Mac / phone, px |
|---|---:|---:|---:|---:|
| 15 Hz | 291 | 167 | 67 / 91 | 82 / 108 |
| 20 Hz | 244 | 200 | 54 / 99 | 70 / 113 |
| 30 Hz | 193 | 84 | 38 / 107 | 54 / 125 |

The variant reduced jumps while worsening peak alignment against the selected images at every cadence. Mirror 21.29 retains the original pairing policy.

## Unseen partial lifts and pauses

After freezing the bend check, a separate set of twelve 24-second sessions paired clear and difficult views of partial lifts and pauses. All twelve fitted. Each clock and both arms in both views contributed to 58,176 opportunities per joint type. The difficult conditions included staggered visibility and jitter. As in the other independent motion tests, the torso stayed at a fixed orientation.

| Across both views and clocks | 21.28 | 21.29 |
|---|---:|---:|
| Elbow within 100 mm | 49,874 | 49,912 |
| Wrist within 100 mm | 32,121 | 32,100 |
| Elbow errors ≥350 mm | 312 | 312 |
| Wrist errors ≥350 mm | 1,005 | 988 |
| Missing elbow / wrist | 354 / 3,780 | 354 / 3,780 |
| Changes in elbow / wrist error ≥100 mm | 80 / 741 | 78 / 739 |

Only one session changed. In k3le1t17, a compact body in loose clothing with the phone at −106°, the elbow gained 38 hits. The wrist gained 31 hits and lost 52. The largest worsening took the wrist from 62 to 148 mm off. At Mac ticks alone, severe wrist errors fell from 598 to 587. One wrist remained unreliable for nearly an entire 24-second session. This set supports a narrow correction and shows that the wrist can still lose accuracy.

## New camera configurations

An [independent scoring pass](hatha-v21.29-independent.csv) covered 80 additional synthetic courses generated after the final solver was fixed. All three Mac and six phone profiles were paired on both sides. Twenty-four pairs varied the phone lead by 1 ms, twelve changed the motion of one arm and four compared a controlled return with a drifting one. The generator varied distance, clothing, body proportions and visibility. Eight scans failed in both versions. Each contributes a complete course of missing positions to this table.

| At 30 Hz, 599,040 opportunities per joint type | Elbow 21.28 | Elbow 21.29 | Wrist 21.28 | Wrist 21.29 |
|---|---:|---:|---:|---:|
| Within 100 mm | 433,200 | 433,295 | 291,056 | 291,080 |
| Missing | 93,908 | 93,908 | 119,640 | 119,640 |
| At least 350 mm off | 3,586 | 3,526 | 2,452 | 2,381 |
| Link over 90° off | 2,860 | 2,808 | 956 | 952 |
| Changes in error ≥100 mm | 673 | 673 | 2,903 | 2,886 |
| Travel ≥100 mm while truth moved <20 mm | 480 | 480 | 1,802 | 1,802 |
| Correctly followed fast steps | 4,863 | 4,871 | 15,358 | 15,381 |

Fast steps exceed 1 m/s. A correct follow moves in the same half-space at half to twice the reference travel. The changes eliminated 71 severe wrist errors and 60 severe elbow errors with no new severe samples. Wrist hits increased in only one course. The result is sensitive to the test distribution. The knee and ankle counts were unchanged.

All eight flagged regressions occurred in p25a. The Mac right wrist error increased by 102–112 mm at ticks 1054–1057 during a hold and the start of the descent. At 1068 both views undershot the fast movement threshold, then overshot it at 1077. At both ticks, world placement improved substantially even as the velocity test failed. The same trial had the largest wrist improvement of 744 mm. The archive includes the exact events and the earlier 80-course pilot separately.

## Full regression matrix

The [complete results by test group](hatha-v21.29.csv) cover 20 seeds with 138 courses each. Both versions scored 4,489,056 paired ticks. The same 162 of 2,760 courses failed to enroll. Those contribute zero to the mean course hit rate. Percentiles are averaged over enrolled courses, visibility splits count individual joint opportunities, and maxima cover all scored courses. World hits require absolute error below 100 mm. Triangulation checks the two rendered projections independently. The visibility rows use chest-relative error below 100 mm, exclude torso contact from hits, and require a visible overlay. Step error uses the change in chest-relative error, while velocity error includes the movement of the chest.

| Measure | 21.28 | 21.29 |
|---|---:|---:|
| World hits | 75.12912% | 75.13455% |
| Triangulated hits | 84.75892% | 84.76494% |
| When visible in this view, Mac / phone | 86.3336% / 83.5235% | 86.3431% / 83.5254% |
| When visible only in the other view, Mac / phone | 52.3241% / 64.7222% | 52.3246% / 64.7478% |
| When hidden in both, Mac / phone | 32.3811% / 31.8967% | 32.3813% / 31.8966% |
| Missing joints / unlocated world positions | 4,350,305 / 4,849,954 | 4,350,305 / 4,849,954 |
| Detached chains / rib crossings in Mac / phone | 0 / 0 / 0 | 0 / 0 / 0 |
| Mean p95 world error / anchor error, mm | 137.0431 / 43.9918 | 136.9698 / 43.9918 |
| Mean p95 projected error, px | 33.7338 | 33.7090 |
| Mean p95 thorax / hip axis / shoulder axis error, degrees | 6.925 / 6.994 / 10.232 | 6.925 / 6.994 / 10.232 |
| Mean p95 scale error | 11.529% | 11.529% |
| Mean p95 chest-relative step error, mm | 17.56767 | 17.55311 |
| Mean course peak velocity error, m/s | 4.28352 | 4.27654 |
| Peak velocity error, m/s | 13.436 | 13.436 |
| Peak planted ankle step, mm | 348.48 | 348.48 |
| Worst position error, mm | 1502.35 | 1502.35 |
| Longest sustained miss, seconds | 62.40 | 62.40 |

Of 147 courses with any summary change, 130 improved on world hits and 8 worsened. The best gain was 0.450 percentage points. The largest drop was 0.020 points.

### Replaying the extremes

Each seed contributed up to five courses, chosen for its largest gain and loss in world hits, and its largest increases in peak velocity error, p95 step error and p95 world error. The 39 distinct courses are deliberately biased toward failures. Each full replay had to reproduce its original summary. Wrist truth, visibility and image age had to match between versions.

| Wrists across both views | 21.28 → 21.29 |
|---|---:|
| Located out of 292,032 | 275,308 → 275,308 |
| Under 100 mm | 185,163 → 186,144 |
| At least 400 mm off | 2,182 → 1,308 |
| Over 100 mm error step | 2,180 → 1,933 |
| Velocity error over 5 m/s | 304 → 288 |
| Forearm direction over 90° off | 942 → 741 |
| At least 400 mm off with image error ≤5 px | 398 → 365 |

The largest improvement was for seed 4050290423-noise-174236390 in `mac-center-phone-main24-r-field` at 1844 on the Mac. The left wrist error went from 996.5 to 9.3 mm. The largest regression in these selected courses was for seed 2317029-noise-8930145 in `mac-center-phone-sensor26-l-field` at 1070 on the Mac. The right wrist error went from 157.5 to 632.8 mm. The selection covers only the course-level extremes. A larger single-frame regression could exist elsewhere.

The independent collision check compares both upper arm and forearm segments against volumes around the reference torso and pelvis. It subtracts the reference arm's own penetration from each estimate. Across 584,064 segment opportunities, 21.28 had 110,861 with 24,482 unavailable and 99.82 mm maximum excess. The corresponding 21.29 count was 110,936 with 24,482 unavailable and 99.82 mm maximum excess. This test uses approximate volumes. It can detect a problem missed by the tracker's own rib check, and it cannot establish that the rendered surfaces never intersect.

### Regression controls

All 117 focused courses passed their assertions. Mirror 21.29 improved the world hit rate in 16 and reduced it in one. Mean course p95 world error went from 205.75 to 205.42 mm. Shoulder axis, thorax, scale, missing counts, unlocated counts and planted ankle peaks were unchanged.

The 768 adjacent-timing rows, 264 Cat rows, 528 Chair rows, ankle outputs, timing and leg recovery rows, reversal and phone-depth controls, and both wrist challenge summaries exactly matched 21.28. The extension test changed only five full-course hit rates. The occlusion window kept identical position and pixel peaks and changed peak steps by less than 0.005 mm. The separate wrist challenge still counted 3,053 large steps in 321,408 reach opportunities and 579 in 107,136 gap opportunities. The checker also passed all ten anatomy views, five saved fixtures and nine window layouts.

Temporary storage filled during development. The wrist test now releases each private trace after scoring. Earlier synthetic CSV traces in four local experiment directories were losslessly compressed and checked byte for byte. The full checks ran again on the final source. No camera was activated. No personal images are included in the reports.

## Reproduce

Run from the repository root on macOS with the Swift and Metal toolchains. The loop replays the full return at every lead. The last commands cover the two Mountain failures found during development and the wrist regression from trial p25a.

```sh
MIRROR_BUILD_ONLY=1 scripts/test-render.sh build/tests/fixtures build/tests
for lead in {0..32}
do
    MIRROR_HATHA_NOISE_SEED=3560165385 scripts/test-hatha.sh build/tests 566687046 "mac-center-phone-sensor26-l-stress-lead-$lead" || exit 1
done
MIRROR_HATHA_NOISE_SEED=4287289629 scripts/test-hatha.sh build/tests 1475283003 mac-1080-phone-crop-r-stress
MIRROR_HATHA_NOISE_SEED=10912367 scripts/test-hatha.sh build/tests 4117315 mac-720-phone-crop-l-stress-lead-29
MIRROR_HATHA_NOISE_SEED=164344813 scripts/test-hatha.sh build/tests 2536505542 mac-center-phone-main24-l-field-lead-24
```

The local synthetic reports archive contains the before and after course summaries, per-event ledgers, independent scoring code and hashes. The timing directory distinguishes pose lag from image alignment. The reversal directory includes both Mountain windows at all 33 leads. The probes directory includes the development comparisons, follow-up interventions and fresh partial lifts. The next useful test is a true reversal with the wrist briefly hidden, scoring both elbow branches through the entire loss and return.
