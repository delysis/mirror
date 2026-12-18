# Mirror 21.27 • Preserving arm depth when a shoulder disappears

The most useful live check is a slow raise and turn with both cameras linked, followed by a forward reach and a pause. Look for a wrist that jumps toward the ribs or lags as a shoulder disappears and returns. All results below use synthetic observations. The two displays share one fitted body, so their counts are correlated.

## What moved the wrist

In the [21.26 Chair failure](hatha-v21.26.md), the Mac lost the right shoulder while it still saw the left shoulder, elbow and wrist. The phone saw both elbows and neither wrist. Losing the Mac chest midpoint discarded the perspective correction for the entire left arm. One submission earlier the wrist changed from (522, 78, −245) to (211, 135, −548) mm when its depth was corrected. On the next submission the solver passed (534, −18, −266) to the motion limiter. A speed limit alone could leave the hand in the wrong place for several frames.

The surviving shoulder now supplies an origin for that arm only. Mirror projects the fitted socket at its estimated depth and translates the lens anchor to agree with the observation. It leaves the torso, other arm and camera calibration intact. This requires a prior upper arm, one person in each frame, a usable arm and matching elbows, recent compatible optics, at most 50 ms of skew, and well separated viewing directions. The shift must be smaller than the larger of 12 pixels and the projection of 65 mm. Suspected label reversals, portrait estimates and duplicate single-camera rigs are excluded.

| Original course, left wrist | 21.26 | 21.27 |
|---|---:|---:|
| 211266, tick 980, absolute error on Mac / phone, mm | 284.67 / 298.99 | 36.22 / 77.98 |
| Same tick, image error on Mac / phone, px | 121.72 / 39.04 | 14.78 / 43.45 |
| Same tick, change in Mac chest-relative error, mm | 327.21 | 73.84 |
| 217912, tick 989, absolute error on Mac / phone, mm | 335.22 / 282.65 | 16.94 / 157.24 |

The second course still loses the wrist for all 80 ticks from 992 through 1071. The regression check bounds the elbow through Chair, the wrist up to the gap and the first ten ticks after the wrist returns. The gap counts as missing.

### Moving the phone exposure one millisecond at a time

The [paired Chair sweep](hatha-v21.27-chair.csv) reruns both full histories for 33 leads from 0 through 32 ms. It checks identical reference motion and optics across timings, scores both elbows and wrists at ticks 976–1002, and includes the step into the window. Each left wrist has 1,782 opportunities per course across the two views. Steps measure the change in world error. Timing splits compare two estimates for the same instant with adjacent leads. Missing positions count against coverage and hits and cannot supply a difference.

| Left wrist | 211266, before → after | 217912, before → after |
|---|---:|---:|
| Located | 1,782 → 1,782 | 1,088 → 1,088 |
| Under 100 mm, Mac | 244 → 634 | 148 → 544 |
| Under 100 mm, phone | 317 → 478 | 4 → 0 |
| Worst error, mm | 410.73 → 201.02 | 392.14 → 212.01 |
| Peak velocity error, m/s | 9.91 → 5.37 | 4.85 → 1.32 |
| Steps ≥100 mm | 218 → 51 | 233 → 0 |
| Timing splits ≥100 mm | 8 → 24 | 40 → 0 |
| Worst timing split, mm | 136.19 → 150.55 | 355.70 → 83.37 |

The first course is still sensitive to camera timing around tick 988. Its left elbow lost one hit. All right arm scores were unchanged. The second course's phone still misses every wrist target in this window at the 100 mm threshold.

## Disambiguating a bent elbow

One camera can see a wrist while missing its elbow. A local wrist estimate can then describe the arm at its previous elbow depth. The old rule stopped considering the prior depth as soon as total reach dropped below 95%. The new rule also considers it when the local wrist would require a forearm longer than 1.38 times its fitted length. On a bent arm the alternate must improve the other camera's ray residual by more than a quarter forearm and fit within 0.38 forearm lengths. A height disagreement can be discounted only when both candidates fit the first ray within 0.15 lengths and the second ray can resolve depth.

An independent pinhole test rotates a rigid forearm while the phone wrist is 100 mm too high. Two starting angles cross or start below the old threshold. The old solver missed by up to 304 mm. The test requires under 8 mm for the wrist, under 5 mm for the elbow and rib clearance throughout. Freezing the hand would miss over 23 mm of travel per tick.

## How much occlusion evidence is enough?

The two solutions for a partly hidden arm can project to almost the same marker. In an occluded arm replay, moving the simulated phone exposure from 12 to 13 ms changed a projected overlap residual from 90.423 to 90.798 mm, crossing a cutoff of 90.671 mm. The two estimates subsequently separated by 414 mm. Mirror now tapers the depth correction across two mask samples, capped at 6% of link length. Current silhouette evidence, separation from the other arm and a projected improvement greater than 32% of link length remain mandatory.

Initially I tapered the improvement requirement too. That admitted a false occlusion in Downward Dog. At tick 1561 on course 57219831, a Mac wrist within one pixel of the marker missed in depth by enough to put it 457 mm from truth. Restoring the improvement requirement put it back within 35 mm. On the 75 courses selected for the first candidate, comparing the two candidates, the number of estimates at least 400 mm off fell from 2,287 to 2,155 and forearms pointing over 90° away from truth fell from 1,493 to 1,333. The stricter choice lost 53 wrist hits. The final matrix below independently selects its own worst cases. New guards cover two Downward Dog windows and one Low Cobra window.

### Repeatable timing failures

The 20 challenge courses from 21.26 now serve as development tests. Of 149,760 wrist samples across both displays, hits rose from 91,169 to 91,971. Missing positions stayed at 3,010. World error steps ≥100 mm fell from 1,584 to 1,415. Steps ≥200 mm while truth moved under 20 mm fell from 62 to 50. Differences ≥100 mm between paired exposure timings fell from 230 to 120, and differences ≥200 mm fell from 84 to 20. At 1,412 fast wrist instants with motion ≥1.5 m/s, the count with a large error step in either view rose from 52 to 54.

Two additional sweeps varied lead from 0 through 32 ms over identical trajectories. The table covers ±8 ticks around each incident, 1,122 wrist samples and 1,088 adjacent timing comparisons per row. No wrist sample was missing there.

| Case | Under 100 mm | At least 400 mm off | Peak error, mm | Splits ≥100 mm | Largest split, mm |
|---|---:|---:|---:|---:|---:|
| Occluded arm, s0re1 at 882 | 263 → 469 | 422 → 2 | 517 → 426 | 132 → 54 | 604 → 389 |
| Elbow lost, s2re3 at 1778 | 49 → 109 | 0 → 0 | 394 → 213 | 16 → 0 | 247 → 53 |

A smoother wrist can still be far from the target. At 1778, error steps ≥100 mm fell from 187 to zero, yet only 109 of 1,122 samples were within 100 mm.

### Transfer and selection

* **Staggered Chair and reaching.** Five camera and body setups, both sides and paired clean and interrupted sequences gave 38,400 wrist samples. An early candidate worsened 52 placements by over 100 mm. Requiring agreement with the first camera before discounting a height conflict removed those losses. Final hits rose from 20,486 to 20,568, missing positions stayed at 1,602, and fast matches rose from 4,083 to 4,095 out of 9,152. Jumps over 100 mm with truth travel ≤12 mm went from 164 to 156. One new jump reached 148 mm at s3l1 tick 378. An experimental weighting softened it but added 94 mm of error on reacquisition. That experiment stays out of the app.
* **Initial 20-course check.** After comparing candidates on these motions they became selection data. For the final code, false jumps fell from 727 to 576, with 198 removed and 47 added. Hits rose from 89,186 to 89,616 of 149,760. Two failed enrollments count among the 22,536 missing samples. Severe errors ≥350 mm stayed at 645. Fast matches stayed at 3,831 of 6,512. A 907 mm wrist error during v07 remained and was reproducible over five phone timings. In v09 and v11 the tracker gained hits but added 20 jumps in each of the five-timing sweeps. In v09 those included ten immediate reversals.

## Fresh comparison after freezing the code

The [76 course wrist results](hatha-v21.27-wrists.csv) use new scene seeds, new noise seeds and new exposure times. The test crosses three Mac formats with six phone profiles, both phone placements and two scan modes. It balances normal arm motion and independent right and left arm changes. Four extra Salute courses check 0 and 32 ms offsets with and without correlated drift. The plan, cases and scoring code were hashed before scoring. All 76 courses were retained. Six failed enrollment on each version.

| Wrist measure | 21.26 | 21.27 |
|---|---:|---:|
| Samples across both views | 569,088 | 569,088 |
| Within 100 mm | 283,899 | 284,787 |
| Missing, including failed scans | 111,812 | 111,812 |
| At least 350 mm off | 2,385 | 2,370 |
| False jumps on Mac / phone | 934 / 936 | 823 / 821 |
| World error steps ≥100 mm | 2,632 | 2,387 |
| Fast responses out of 25,088 | 15,959 | 15,959 |
| 95th percentile of located wrist error, mm | 182.48 | 181.66 |
| Worst wrist error, mm | 887.09 | 887.09 |

A false jump means the model moved at least 100 mm while truth moved less than 20 mm. False jumps fell **12.1%** from 1,870 to 1,644. There were 323 removed and 97 new. Sixteen courses improved, five worsened and 55 stayed even. For true speeds above 1 m/s, the velocity must have a positive dot product with truth and speed between half and twice the target. Missing endpoints cannot earn a fast match. The two builds matched exactly the same fast steps.

Absolute placement improved by at least 100 mm on 510 samples and worsened by that much on 144. The largest loss was 277.66 mm in z72. Across all joints, 3,414,528 opportunities yielded 1,934,998 → 1,936,686 hits and 545,050 missing in each build. This test uses new draws from the same simulator and checks display ticks. It does not sample real people or detector output.

## Full regression matrix

The [complete results by test group](hatha-v21.27.csv) cover 20 seeds with 138 courses each. Both versions scored 4,489,056 paired ticks. The same 162 of 2,760 courses failed to enroll. Those contribute zero to the mean course hit rate. Percentiles are averaged over enrolled courses, visibility splits count individual joint opportunities, and maxima cover all scored courses. World hits require absolute error below 100 mm. Triangulation checks the two rendered projections independently. The visibility rows use chest-relative error below 100 mm, exclude torso contact from hits, and require a visible overlay. Step error uses the change in chest-relative error, while velocity error includes the movement of the chest.

| Measure | 21.26 | 21.27 |
|---|---:|---:|
| World hits | 75.09699% | 75.11874% |
| Triangulated hits | 84.72974% | 84.74924% |
| When visible in this view, Mac / phone | 86.2812% / 83.4925% | 86.3114% / 83.5113% |
| When visible only in the other view, Mac / phone | 52.3247% / 64.6307% | 52.3247% / 64.6996% |
| When hidden in both, Mac / phone | 32.3742% / 31.8923% | 32.3805% / 31.8967% |
| Missing joints / unlocated world positions | 4,351,101 / 4,850,750 | 4,350,305 / 4,849,954 |
| Detached chains / rib crossings in Mac / phone | 0 / 0 / 0 | 0 / 0 / 0 |
| Mean p95 world error / anchor error, mm | 137.0687 / 43.9918 | 137.0505 / 43.9918 |
| Mean p95 projected error, px | 33.7747 | 33.7479 |
| Mean p95 thorax / hip axis / shoulder axis error, degrees | 6.925 / 6.994 / 10.232 | 6.925 / 6.994 / 10.232 |
| Mean p95 scale error | 11.529% | 11.529% |
| Mean p95 chest-relative step error, mm | 17.60150 | 17.59477 |
| Mean course peak velocity error, m/s | 4.30093 | 4.28841 |
| Peak velocity error, m/s | 13.439 | 13.434 |
| Peak planted ankle step, mm | 348.48 | 348.48 |
| Worst position error, mm | 1502.35 | 1502.35 |
| Longest sustained miss, seconds | 62.40 | 62.40 |

Of 602 courses with any summary change, 442 improved on world hits and 32 worsened. The best gain was 1.750 percentage points. The largest drop was 0.330 points.

### Replaying the extremes

Each seed contributed up to five courses, chosen for its largest gain and loss in world hits, and its largest increases in peak velocity error, p95 step error and p95 world error. The 73 distinct courses are deliberately biased toward failures and overlap the initial 75-course selection. Each full replay had to reproduce its original summary. Wrist truth, visibility and image age had to match between versions.

| Wrists across both views | 21.26 → 21.27 |
|---|---:|
| Located out of 546,624 | 506,068 → 506,484 |
| Under 100 mm | 319,879 → 324,360 |
| At least 400 mm off | 2,254 → 2,244 |
| Over 100 mm error step | 4,324 → 4,523 |
| Velocity error over 5 m/s | 632 → 578 |
| Forearm direction over 90° off | 1,588 → 1,667 |
| At least 400 mm off with image error ≤5 px | 473 → 473 |

Across 1,093,248 upper arm and forearm segments in these selected courses, the independent torso check found 200,086 → 200,242 segments penetrating farther than the true arm into an approximate torso volume. The maximum excess was 107.43 mm. Another 55,196 → 54,400 segments could not be scored. This estimate uses the mannequin’s torso shape. The fitted rib check in the main matrix uses different geometry and measures a different failure.

The separate reach and camera gap tests counted 3,282 → 3,112 and 610 → 575 wrist jumps above 100 mm. Depth reversals rose from 5,337 to 5,439 and 2,236 to 2,248 respectively. These are tradeoffs even where average placement improves.

The signed package passed verification. The combined checker passed all ten anatomy views and five reference fixtures. The package uses ad hoc signing for local testing. All nine window layouts and 108 focused regression courses passed. Stationary and moving ankle checks, leg and arm timing checks, paired depth checks and four Salute controls were included. The 768 Downward Dog timing rows matched 21.26 byte for byte.

### Cases to keep testing

* **A convincing image can hide incorrect depth.** In Left Lunge on 2317029, tick 463, the right wrist was 1.68 pixels from its Mac marker in both builds. World error grew from 25.07 to 364.74 mm. The depth component was 362.60 mm. Over leads of 5–11 ms, the new Mac error at that tick ranged from 361.6 to 368.8 mm. Removing the shoulder-based fallback restored the original answer. The same experiment isolated losses in 217356 at 556 and 217019 at 985. Rejecting height disagreement above 48 mm fixed two of those but increased the target Chair error from 36 to 209 mm. A stricter upper arm length check also lost a good recovery in 219203.
* **An arm can score more hits while shaking.** On 216513 with the cropped phone to the left, the Mac right wrist gained 170 hits but added 59 error steps over 100 mm. Twenty consecutive jumps in Cat at 639–658 repeated at all three leads from 7 to 9 ms. Truth moved 4.5–5.9 mm per tick. The model moved 119–162 mm. Two instrumented runs reproduced the entire release joint trace byte for byte. The local forearm was overextended on all 20 ticks, from 1.72 to 1.88 times its length. The decision to accept the alternate depth changed 19 times. Nine rejections came from the first camera check after exceeding the 0.38 residual cutoff, one from insufficient gain. Simply raising the stretch threshold would miss this feedback effect.

An experimental change blended wrist targets according to the two ray residuals. It removed all 20 jumps in the Cat interval at each of the three timings. Across the separate staggered reach test it lost 45 hits, added two false jumps, lost seven fast matches and worsened 11 placements by over 100 mm. On the 76 courses, the experimental blend would also have removed 85 net false jumps but lost 106 wrist hits. This version ships without the blend. The next test should score both depth choices after enforcing arm length and the motion limit, including the return to stereo. That would compare the two outcomes actually available to the renderer.

## Reproduction

From a Mac checkout with the test fixtures present, use the combined checker. The first two named cases have the Chair guards. The next three cover misleading overlaps. The last two reproduce remaining regressions. For the other scenarios use the seed, noise and course columns in the [wrist table](hatha-v21.27-wrists.csv).

```bash
MIRROR_BUILD_ONLY=1 scripts/test-render.sh build/tests/fixtures build/tests
MIRROR_HATHA_NOISE_SEED=712483 scripts/test-hatha.sh build/tests 211266 mac-center-phone-sensor26-l-stress
MIRROR_HATHA_NOISE_SEED=984251 scripts/test-hatha.sh build/tests 217912 mac-1080-phone-main26-l-stress
MIRROR_HATHA_NOISE_SEED=52731892 scripts/test-hatha.sh build/tests 57219831 mac-1080-phone-main26-r-field
MIRROR_HATHA_NOISE_SEED=482671 scripts/test-hatha.sh build/tests 218306 mac-1080-phone-sensor-r-field
MIRROR_HATHA_NOISE_SEED=881609 scripts/test-hatha.sh build/tests 213719 mac-1080-phone-sensor26-r-stress
MIRROR_HATHA_NOISE_SEED=8930145 scripts/test-hatha.sh build/tests 2317029 mac-center-phone-main26-r-stress
MIRROR_HATHA_NOISE_SEED=671503 scripts/test-hatha.sh build/tests 216513 mac-720-phone-crop-l-stress
python3 scripts/audit-chair.py build/tests/check --verify > build/tests/chair.csv
```

The local Mirror 21.27 synthetic reports archive contains the plans, score tables, failure flags, hashes and experimental comparisons. The solver only received simulated observations. The independent scoring path read the mannequin's Cartesian positions directly. Live detector errors, camera pairing, display latency and human anatomical fit still require a live test.
