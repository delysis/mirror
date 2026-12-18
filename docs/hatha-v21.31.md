# Mirror 21.31 · The elbow as the arm comes down

With the same synthetic body lowering its arms, shifting one camera by a millisecond could put the right wrist on the opposite side of the shoulder. At 20 Hz, the two estimates at 8 and 9 ms of phone lead differed by **983 mm** at the same moment. That difference fell to **43 mm**. Across all 33 leads the worst wrist error against the mannequin fell from 949 to 350 mm. A rapid second lift with the arm hidden in profile still fails.

These are deterministic camera-free comparisons against [21.30](hatha-v21.30.md). They test the solver with projected landmarks and simulated tracking failures. They do not validate live camera detection. The two views can share an erroneous depth or chest origin. We score segment directions as well as absolute and projected positions.

## One wrong sign

A ray through the detected elbow can intersect the sphere of possible elbow positions twice. When the side view loses the elbow, both points can look right from the front. The wrist can still rule one out. If a candidate elbow is more than a forearm length from the nearest point on the wrist ray, the hand cannot reach that ray. Two reachable candidates score equally.

At 8 ms the earlier solver found the correct direction on the preceding phone update. Its motion limit left the elbow just 2.23 mm short of crossing the depth boundary. On the next Mac update, 0.26 mm of predicted depth grew to 82.45 mm. The provisional arm already favored the wrong solution. Using that arm to check the direction of bend rejected the correction. In chest coordinates the transported direction was −0.325, the provisional direction +0.00042 and the alternative −0.757. At 9 ms the prediction had crossed zero and the same movement worked. The revised solver corrects the provisional +82.45 mm to −55.70 mm within the existing motion limit. The [one-decision intervention](hatha-v21.30.md#two-distinct-timing-failures) had previously reversed these outcomes.

[SharedLimbs.swift](../Sources/SharedLimbs.swift) now checks the alternative against the last arm direction transported into the current chest frame. It keeps the previous provisional check when the transported forward component is within 4% of an upper-arm length of zero. This uses the existing fit allowance as a dead band. An arm almost in the plane of the shoulders gives weak evidence of which way it will come down.

Two controls affected that design.

* **A real reversal.** Using the transported direction even near zero raised peak error from 469 to 550 mm at 8 ms and from 515 to 595 mm at 29 ms in the earlier cropped-phone stress case. The transported component was only −0.023 or −0.020. The guarded solver restored every wrist error in both protected windows to its 21.30 value. The residual errors remain large. Neither existing ceiling changed.
* **Uncertain lengths.** At 25 ms one root exceeded reach by 36.40 mm and the other by 9.49 mm. The old forearm allowance was 9.22 mm. Combining 4% allowances for both link lengths in quadrature gives 14.50 mm here. These tolerances are empirical. We have no measured distribution of link errors. We keep the stricter forearm margin for comparing solutions and checking a visible side wrist. Changing the direction test alone raised this case's peak from 450 to 499 mm. With both changes it fell to 255 mm.

This reach test still requires an overhead arm, a front wrist, no side elbow, and no stronger paired wrist solution. A visible profile wrist must independently support the proposed depth. The motion limit, bone lengths, body scale and existing checks on the cropped and opposite arms are unchanged. No timing, seed or reference pose enters the production decision.

## Same motion, different clocks

The [full exposure ledger](hatha-v21.31-overhead.csv) records 1,584 comparisons across two sequences, three phone rates, 33 leads, two arms, two segments and two views. We score every submitted frame against the newest exposure, including phone updates between Mac frames. The field window covers ticks 1040–1088 and stress covers 1804–1853. Every segment endpoint in those windows was available in the output in world and image coordinates. All timings use the same 30 Hz Mac. Different phone rates draw different noise streams.

| Phone | Field right wrist peak, mm | Stress right wrist peak, mm | Stress left wrist peak, mm |
|---|---:|---:|---:|
| 15 Hz | 183 → 183 | 340 → 340 | 237 → 237 |
| 20 Hz | 949 → 350 | 302 → 302 | 182 → 182 |
| 30 Hz | 147 → 147 | 261 → 261 | 191 → 165 |

The field left wrist peaks stayed at 167, 141 and 129 mm respectively. At 20 Hz the field right forearm exceeded 90° of direction error 34 times before and zero times after the change. The upper arm went from 53 such observations to zero. Peaks across all timings for this arm are below.

| Output | Elbow, mm | Wrist, mm | Upper arm | Forearm | Wrist image, px |
|---|---:|---:|---:|---:|---:|
| Mac | 510 → 272 | 946 → 346 | 157° → 45° | 154° → 27° | 124 → 32 |
| Phone | 515 → 274 | 949 → 350 | 158° → 45° | 154° → 29° | 313 → 121 |

There were 5,346 right-wrist observations across both views at 20 Hz. The worst new error was 349.93 mm, just below a 350 mm cutoff. Several other measures show what changed.

| Right wrist | 21.30 | 21.31 |
|---|---:|---:|
| Median absolute position error | 81.9 mm | 79.7 mm |
| 95th percentile | 233.5 mm | 140.3 mm |
| 99th percentile | 566.8 mm | 215.1 mm |
| At least 200 mm off | 307 | 77 |
| At least 300 mm off | 208 | 10 |
| At least 350 mm off | 192 | 0 |
| At least 100 mm change in error between submissions | 106 | 60 |
| Worst change in error between submissions | 244 mm | 206 mm |
| Peak error in the image at that view's own exposure | 313 px | 104 px |

The longest run at least 350 mm off lasted 625 ms before the change. Of the new estimates, 233 improved by at least 100 mm and none worsened by that much. The largest loss was 96 mm. A lower peak across all timings can hide local regressions. One timing's peak step increased by 49 mm and one image peak by 3 px.

At the 3,234 Mac display checkpoints, the worst step in wrist error fell from 279 to 225 mm. Peak wrist velocity error fell from 8.36 to 6.75 m/s and the count above 5 m/s fell from 45 to 8. Adjacent camera messages can arrive much closer together than display ticks. We count steps even at equal timestamps and skip the 32 zero-duration intervals in the input velocity calculation. The raw input peak remained 215 m/s. It describes an abrupt correction over a tiny timestamp gap. It cannot be interpreted as a physical speed.

The sensitivity test subtracts the two world errors at the same display instant for each pair of adjacent leads. The shared reference trajectory cancels. Among 32 pairs, 49 ticks and two views, the number of wrist differences at least 100 mm fell from 146 to 46. The worst remaining pair is 21 and 22 ms at tick 1066, where the wrist estimates differ by 371 mm.

At 39.500 s the 21 ms run already estimates −112 mm of elbow depth. At 22 ms it proposes +52 mm. The wrist rays miss by 118 mm and the proposed forearm length misses by 16 mm. Both exceed the existing profile limits. One Mac tick later the profile wrist is absent and the front view supports a correction. The correction reaches only −3 mm on that update. This is a case to test against the earlier failures before changing how the tracker handles contradictory views.

## Independent challenges

These samples are correlated across time, views and repeated trials. Each test counts its own opportunities. We did not pool them into a single accuracy figure.

* **Reversals.** The 32 sessions cover four body and camera arrangements, both sides and phone rates of 17, 19, 24 and 28 Hz. In 159,744 observations per joint, errors of at least 350 mm fell from 231 to 167 at the elbow and 2,685 to 1,833 at the wrist. None were newly introduced at this threshold. The 190 missing wrists and 629 mm peak wrist miss remain. Wrist error steps of at least 200 mm increased from 282 to 286. In six trials the elbow still took the wrong direction for up to 1.07 s during a second lift with the profile elbow and wrist hidden. In one, the elbow error increased from 10 to 247 mm while the wrist error fell from 329 to 248 mm.
* **Different bodies and camera rates.** All 20 sessions fitted and linked. Among 467,264 elbow and wrist observations in both views, hits within 100 mm rose from 344,157 to 344,227 and hits within 25 px from 409,487 to 409,550. Missing output stayed at 18,574. Errors of at least 350 mm fell from 1,395 to 1,345. Error steps of at least 100 mm fell from 1,207 to 1,176, including two new steps during one fast wrist movement. The 1,015 runs of misses lasting at least half a second did not improve.
* **Arrival order.** We delayed phone receipt by 25 ms without changing exposures. This reordered 42 courses and left eight controls unchanged. We compared both versions after all messages for a tick had arrived, keeping the reference at the Mac exposure. The delayed field window's worst right wrist error fell from 940 to 214 mm. After that window at tick 1093 and 17 ms of lead, elbow error rose from 4.5 to 147 mm and wrist error from 15 to 135 mm even as the Mac wrist projection improved from 7.9 to 5.1 px. The 24 additional timing cases showed no solver benefit. In one, changing receipt order alone still moved an elbow estimate by 518 mm and a wrist by 537 mm.

### Varying measurement noise and timing

**One arm or both.** We repeated the field movement with 12 noise seeds, four leads and three arm histories at 15 Hz. All 144 sessions fitted and linked. The same noise seeds were used during development, so these are regression checks. Each joint had 28,224 opportunities over both sides and both views, including 16 missing in both versions.

| Across 144 sessions | Elbow | Wrist |
|---|---:|---:|
| Within 100 mm | 21,677 → 22,128 | 15,058 → 15,456 |
| At least 350 mm off | 537 → 40 | 697 → 105 |
| Change in error over 100 mm | 203 → 172 | 561 → 369 |
| Velocity error over 5 m/s | 7 → 12 | 207 → 86 |
| Link reversed by over 90° | 505 → 40 | 342 → 30 |

The left arm and both single-arm controls were unchanged. On the right wrist, 20 of 48 two-arm trials improved the Mac peak by over 100 mm, and two worsened it by that much. With noise seed 1585612561 and simultaneous exposure, the Mac error at tick 1070 rose from 107 to 562 mm. With the same noise at 18 ms lead, the worst error across the window fell from 949 to 169 mm. The worst wrist step on the panel rose from 344 to 356 mm.

**Six additional noise seeds.** We then used three staggered timings per seed at each of six rates. All 108 sessions fitted and linked. The 21.30 solver used the same rate-capable driver as 21.31. For both versions we checked that the reference joints, visibility, exposure ages and non-arm records matched throughout ticks 1010–1138. This panel includes the interval immediately after the original test ends. The 60 Hz setting is a synthetic stress test. It does not imply support for that frame rate on a particular phone.

| Display ticks | Arm observations | Within 100 mm | At least 350 mm off | Error steps over 100 mm |
|---|---:|---:|---:|---:|
| 1010–1039 | 25,920 | 18,776 → 18,776 | 0 → 0 | 22 → 22 |
| 1040–1088 | 42,336 | 31,078 → 31,571 | 1,106 → 467 | 651 → 539 |
| 1089–1138 | 43,200 | 34,976 → 34,672 | 32 → 22 | 158 → 110 |

The later interval **lost 304 hits within 100 mm** despite fewer severe errors. In the delayed-camera test the previous direction persisted too long. The counts alone cannot establish the cause in each of these sessions. There were no missing arms on this panel. The combined peak stayed at 962 mm.

| Phone rate | At least 350 mm off | Velocity errors above 5 m/s |
|---|---:|---:|
| 12 Hz | 560 → 111 | 113 → 59 |
| 15 Hz | 41 → 0 | 46 → 14 |
| 20 Hz | 255 → 186 | 18 → 16 |
| 24 Hz | 177 → 87 | 10 → 8 |
| 25 Hz | 0 → 0 | 2 → 2 |
| 60 Hz | 105 → 105 | 0 → 0 |

### Residual failures worth repeating

We selected the largest regression and the largest remaining error **after** looking at the additional rates. The [two additional timing sweeps](hatha-v21.31-offsets.csv) cover all 33 offsets. Each row counts 98 right-wrist observations over ticks 1040–1088 in the two views. The delta columns give the largest increase in error at a single tick, with positive values denoting a loss. The step and velocity columns use thresholds of 100 mm and 5,000 mm/s respectively. The six overlapping trials reproduced their earlier scores. These targeted replays are excluded from the panel totals.

| Noise seed | Phone | Right wrist errors ≥350 mm | Error steps >100 mm | Peak across views |
|---|---:|---:|---:|---:|
| 561004733 | 12 Hz | 746 → 367 | 410 → 312 | 946 → 941 mm |
| 913181172 | 20 Hz | 460 → 351 | 228 → 160 | 964 → 964 mm |

* At 12 Hz, **12 leads worsened by over 100 mm** on peak wrist error and 12 improved by over 100 mm. At 14 ms the Mac wrist error at tick 1070 rose from 93 to 569 mm. A 15 ms lead showed the same problem. Before the correction, two updates had a visible profile wrist that failed the geometry checks. When it disappeared the remaining front view supported a different depth, but the bounded correction reduced +85 to +29 mm without changing sign. At 25 ms the same motion improved from a 942 mm peak to 230 mm across views.
* At 20 Hz and 7 ms, the 962 mm error remained. On three updates the profile wrist missed the proposed forearm length by 10.4, 12.8 and 11.7 mm, just beyond a 9.2 mm margin. By the time the wrist disappeared the transported direction had changed sign. Across offsets no peak worsened by over 100 mm and 11 improved that much.

Use the field course with seed 2317029, the noise seed in the table and the corresponding rate and lead. Separate the sign chosen before the motion limit from the sign that survives the limit. The late recovery and the second lift need different checks from the first drop.

### Separate experiment for the next round

The paired wrist still uses the narrower forearm margin in 21.31. We tested applying the combined length allowance there too, in a separate diagnostic executable. In 48 selected field trials across four noise and rate combinations, right-wrist errors of at least 350 mm fell from 244 to 107, and elbow errors at that threshold went from 124 to zero. For noise seed 913181172 at 20 Hz and 7 ms, the peak right-wrist miss fell from 962 to 180 mm. All 118 existing focused cases passed.

In the 32 reversal sessions this experiment removed 467 more severe errors. All of the gains came from four related trials with the same compact body and 28 Hz phone. The other 28 trials and the 20 varied camera sessions showed no change. The second-lift failure remained. This experiment needs independent timing and contact checks before release. Its scores are excluded from every 21.31 result above.

## Full regression matrix

The [complete results by test group](hatha-v21.31.csv) cover 20 seeds with 138 courses each. Both versions scored 4,489,056 paired ticks. The same 162 of 2,760 courses failed to enroll. Those contribute zero to the mean course hit rate. Percentiles are averaged over enrolled courses, visibility splits count individual joint opportunities, and maxima cover all scored courses. World hits require absolute error below 100 mm. The triangulated score reconstructs a point from the two rendered projections. The visibility rows use chest-relative error below 100 mm, exclude torso contact from hits, and require a visible overlay. Step error uses the change in chest-relative error, while velocity error includes the movement of the chest.

| Measure | 21.30 | 21.31 |
|---|---:|---:|
| World hits | 75.13492% | 75.13844% |
| Triangulated hits | 84.76551% | 84.76949% |
| When visible in this view, Mac / phone | 86.3436% / 83.5256% | 86.3491% / 83.5272% |
| When visible only in the other view, Mac / phone | 52.3247% / 64.7489% | 52.3251% / 64.7651% |
| When hidden in both, Mac / phone | 32.3814% / 31.8966% | 32.3817% / 31.8968% |
| Missing joints / unlocated world positions | 4,350,305 / 4,849,954 | 4,350,305 / 4,849,954 |
| Detached chains / rib crossings in Mac / phone | 0 / 0 / 0 | 0 / 0 / 0 |
| Mean p95 world error / anchor error, mm | 136.9662 / 43.9918 | 136.9150 / 43.9918 |
| Mean p95 projected error, px | 33.7075 | 33.6929 |
| Mean p95 thorax / hip axis / shoulder axis error, degrees | 6.925 / 6.994 / 10.232 | 6.925 / 6.994 / 10.232 |
| Mean p95 scale error | 11.529% | 11.529% |
| Mean p95 chest-relative step error, mm | 17.55202 | 17.54349 |
| Mean course peak velocity error, m/s | 4.27589 | 4.26301 |
| Peak velocity error, m/s | 13.436 | 13.436 |
| Peak planted ankle step, mm | 348.48 | 348.48 |
| Worst position error, mm | 1502.35 | 1502.35 |
| Longest sustained miss, seconds | 62.40 | 62.40 |

Of the 2,760 course summaries, 124 changed. The world hit rate rose in 102, stayed the same in 15 and fell in 7. The largest gain was 0.370 percentage points. The largest decline was 0.140 points.

### Replaying every changed course

We replayed all 124 enrolled courses with any difference in their summary. A matching summary elsewhere can still hide a short-lived error. Each full replay had to reproduce its original summary. Wrist truth, visibility and image age had to match between versions.

| Wrists across both views | 21.30 → 21.31 |
|---|---:|
| Located out of 928,512 | 856,484 → 856,484 |
| Under 100 mm | 548,568 → 550,363 |
| At least 400 mm off | 4,872 → 3,463 |
| Over 100 mm error step | 6,075 → 5,327 |
| Velocity error over 5 m/s | 1,070 → 874 |
| Forearm direction over 90° off | 3,443 → 3,184 |
| At least 400 mm off with image error ≤5 px | 1,277 → 1,203 |

At individual display ticks the largest improvement occurred for seed 218306-noise-482671 in `mac-center-phone-ultra13-r-stress` at 1843 on the Mac. The left wrist error went from 991.7 to 12.2 mm. The largest regression in these courses occurred for seed 2430817515-noise-510986535 in `mac-center-phone-crop-r-field` at 1816 on the phone. The left wrist error went from 33.7 to 227.8 mm. In this subset, 2,640 wrist observations improved by over 100 mm and 66 worsened by over 100 mm.

The independent collision check compares upper arm and forearm segments against volumes around the reference torso and pelvis. It subtracts the reference arm's own penetration from each estimate. Across 1,857,024 segment opportunities, 21.30 had 337,912 positive contacts with 105,684 unavailable and 110.43 mm maximum excess. The corresponding 21.31 count was 338,107 positive contacts with 105,684 unavailable and 110.43 mm maximum excess. These approximate volumes can reveal problems missed by the tracker's own rib check. They cannot establish that the rendered surfaces never intersect.

The longest run of wrist errors of at least 400 mm stayed at 119 display ticks. The longest run of reversed forearms stayed at 58 ticks. These sequences count only observed errors. Missing positions do not extend them.

### More overlap with the reference torso

The arm can get closer to the correct wrist and still cross the reference torso. Of 16,507 changed, measurable segment positions, 235 acquired positive excess penetration and 40 lost it. For 23 the excess newly exceeded 50 mm. One fell below that threshold. There were 38 changes with an unavailable endpoint. The tracker’s own rib check reports zero crossings in both builds. It operates on a different volume in the fitted body.

As a diagnostic, we aligned the same four estimated shoulders and hips to the reference at each tick. Both versions had identical torso anchors. We used a proper rotation and translation first, then a single uniform scale. None of these transformations went into tracking or the primary scores.

| Treatment of the fitted torso | Positive excess, old → new | Largest increase |
|---|---:|---:|
| Original placement | 3,022 → 3,217 | 68.82 mm |
| Match location and orientation | 2,519 → 2,639 | 27.80 mm |
| Also match scale | 1,543 → 1,523 | 7.11 mm |

In the largest increase, seed 211258 with noise 639205 on `mac-720-phone-sensor-r-field`, the right forearm in the phone view acquired 68.82 mm of excess at tick 1853. The wrist error fell from 379 to 202 mm. The fitted torso center was 96 mm off and matching the four anchors called for a rotation of 18.8° and a scale factor of 1.19. Applying the rigid correction left 14.33 mm of excess. Adding the scale correction removed it. All 23 new cases above 50 mm dropped to zero excess after both corrections. This implicates torso registration as well as arm depth. The uncorrected overlap is still a regression against the reference.

### Regression controls

All 118 focused cases passed their existing assertions. The world hit rate rose in 25, fell in 2 and was unchanged in the other 91. Mean course p95 world error went from 205.23 to 204.85 mm.

The adjacent timing, Cat, Chair, ankle, leg timing, reversal, phone depth and separate wrist control CSVs matched 21.30 byte for byte. In the leg recovery and extension trials only the whole-body hit rates and worst errors changed. Their mean course maxima fell from 874 to 854 mm and 891 to 837 mm respectively. The 198 occlusion rows retained identical missing counts and peak position errors. Fifty left-wrist rows changed in step size, velocity or averages. Across all rows the mean of peak error steps increased from 42.79 to 42.82 mm. The largest individual peak-step change was under 0.19 mm.

The wrist challenge still counted 3,053 large steps in 321,408 reach opportunities and 579 in 107,136 gap opportunities. Both independent salute motions ran at 17 and 18 ms. The suite also passed 11 Python tests, collision self-checks, ten anatomy views, five reference fixtures and nine window layouts. All 252 integration file digests matched before and after the checks and packaging.

## Reproduction

From the project root on macOS, run either of the first two commands for the original timing pair. The last two exercise the older stress cases that rejected the unguarded revision.

```bash
MIRROR_HATHA_NOISE_SEED=8930145 scripts/test-hatha.sh build/tests 2317029 mac-center-phone-sensor26-l-field-fps-20-lead-8
MIRROR_HATHA_NOISE_SEED=8930145 scripts/test-hatha.sh build/tests 2317029 mac-center-phone-sensor26-l-field-fps-20-lead-9
MIRROR_HATHA_NOISE_SEED=10912367 scripts/test-hatha.sh build/tests 4117315 mac-720-phone-crop-l-stress
MIRROR_HATHA_NOISE_SEED=10912367 scripts/test-hatha.sh build/tests 4117315 mac-720-phone-crop-l-stress-lead-29
```

For the full timing comparison vary the suffix `-fps-20-lead-8` over 15, 20 and 30 Hz and leads of 0 through 32 ms. Use the same suffixes on `mac-center-phone-sensor26-l-stress` with seed 566687046 and noise 3560165385. The stock field matrix includes the two 20 Hz probes without adding them to the original 138 rows. The solver receives no test settings. The optional rate changes the virtual camera schedule and the noise sequence. The named 20 Hz field cases require complete coverage and apply limits to both views. We separately checked all 1,584 segment summaries against the instrumented builds.

The local *Mirror 21.31 synthetic reports.zip* includes the seed summaries, timing traces, controls and independent challenges. No live camera was used. For a short live check with both views linked, raise and lower both arms once. Then reverse the movement halfway through lowering them. Watch for the elbow changing sides or the wrist jumping through the chest, especially during the second lift.
