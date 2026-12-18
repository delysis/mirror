# Mirror 21.26 • Arm depth through a change of camera timing

During the transition into Downward Dog, shifting the phone exposure by 1 ms could move the drawn wrist **197 mm** at the same instant. That pair now differs by **89 mm**. Across three approaches to the pose, the number of differences over 100 mm fell from **152 to 4**. A second correction stabilizes the arm when a raised wrist leaves the phone image. Some fast reaches and partial occlusions still cause large misses. All results here come from offline synthetic motion.

## What changed

Both cameras can see a joint even when one camera cannot build a plausible local arm. In the 2–3 ms comparison, both detectors reported 0.95 confidence. The local upper arm measured 485 mm in one run and 443 mm in the other, straddling the 480 mm rejection limit. A wrist estimated 375 mm from the elbow could then pull on a 238 mm forearm.

The discrepancy accumulated well before the floor pose. In a diagnostic build, two earlier profile updates at ticks 1120 and 1122 occurred on only one side of a shoulder projection threshold. Suppressing just those two in the 2 ms replay reduced the later wrist discrepancy from 121.5 to 0.6 mm. A frontal heading correction helped this example but broke eight of 102 adversarial controls. The release leaves heading unchanged. Earlier heading drift can still affect the fit.

The paired solver retains a valid absolute intersection. When the rays give incompatible heights, it can now also estimate **the direction of the link**. Each view measures the target relative to its own parent detection at the fitted parent's depth. The solver finds the closest points on those two displaced rays, then tests their midpoint at the fitted bone length. This removes an offset shared by adjacent detections.

The new estimate needs one person in each feed, a calibrated pair within 50 ms, adequate shoulder, elbow and wrist confidence, and unambiguous arm labels. The rays must meet at an angle with squared sine above 0.25. Their separation must improve, with both gap and length error below 30% of the link length. Both endpoints must project in front of the cameras and the proposed link must point into the same half-space as the current estimate.

An unconditional midpoint produced a new error of nearly 400 mm during development. The final blend is weighted by improvement in squared ray separation and the cost of imposing the link length. It allows 15% length tolerance before intervening. At the elbow, it compares the residual of the current direction with that of the candidate. At the wrist it only relieves excess reach. The existing bend, length, collision and motion constraints still apply. The production solver has no access to the course, lead or synthetic reference.

## Three approaches, 33 timings each

The synthetic Mac runs at 30 Hz, the phone at 15 Hz. The names left-low and right-low describe which arm stayed down during an earlier overhead reach. Each history has its own fixed motion. The [adjacent timings](hatha-v21.26-pairs.csv) compare the same world time at consecutive integer leads from 0 to 32 ms across ticks 1537–1580. There are 33,792 comparisons across both elbows and wrists in both views. Each physical event can contribute to both views.

| History | Shifts over 100 mm, 21.25 → 21.26 | Peak right wrist difference | Peak right elbow difference |
|---|---:|---:|---:|
| Both raised | 72 → 0 | 196.79 → 98.69 mm | 188.82 → 89.99 mm |
| Left low | 72 → 0 | 196.78 → 98.69 mm | 188.81 → 90.00 mm |
| Right low | 8 → 4 | 125.32 → 124.86 mm | 77.29 → 66.29 mm |

All points were available. The left wrist peak stayed at 82.33 mm. The remaining four shifts are at the right wrist on the 17–18 ms comparison, peaking at tick 1546. The earlier right-low 2–3 ms window worsened from 66.78 to 79.60 mm at its peak. The bilateral 2–3 ms difference at tick 1561 improved from 121.51 to 80.28 mm.

At tick 1560 with both arms previously raised, changing the lead from 14 to 15 ms moved the Mac wrist by 196.79 mm in 21.25 and 89.39 mm in 21.26. At 14 ms, **the Mac pixel error was 0.78 px in both versions**. Yet absolute Mac wrist error fell from 171.85 to 104.97 mm. Phone error fell from 153.06 to 92.07 mm and from 53.80 to 43.18 px. Independently triangulating the two drawn projections reduced the measured miss from 153.62 to 100.58 mm. The second view reveals error hidden along the first viewing ray.

### Accuracy and continuity

The [right arm records](hatha-v21.26-wrist.csv) score absolute positions at Mac ticks and direction after each submission, including phone updates in between. World error uses recovered chest placement plus the rendered offset transformed with the known camera extrinsics. The reference positions enter the scorer only. Camera coordinates alone cannot determine a person's absolute size. The atlas length scale contributes to world error.

| Right arm, both views | 21.25 | 21.26 |
|---|---:|---:|
| Wrist under 100 mm / 8,712 | 6,922 | 7,970 |
| Mean wrist error, Mac / phone | 93.51 / 73.64 mm | 78.08 / 60.49 mm |
| Worst wrist error | 182.08 mm | 171.01 mm |
| Mean elbow error | 44.33 mm | 45.88 mm |
| Worst elbow error | 152.50 mm | 88.90 mm |
| Peak chest-relative wrist error step at Mac ticks | 150.30 mm | 129.89 mm |
| Peak wrist velocity error at Mac ticks | 4.47 m/s | 3.40 m/s |
| Peak absolute wrist error step across submissions | 146.87 mm | 89.58 mm |
| Peak absolute wrist velocity error across submissions | 83.21 m/s | 54.41 m/s |

An error step measures change in the error vector so that correct motion does not count against the tracker. Submissions can arrive only 1.33 ms apart while the represented camera times advance farther. The high instantaneous rates expose discontinuities. Neither right arm link was lost or more than 45° off in 13,068 updates per link in either build.

The 24 detailed repeats cover leads 0, 2, 3, 14, 15, 17, 18 and 32 for all three histories. At identical truth, support and image age, the average triangulated right wrist miss fell from 71.76 to 59.55 mm. Mac image error fell from 23.83 to 18.89 px and phone error from 28.20 to 27.81 px. Across 8,448 upper arm and forearm samples per version, the independent torso volume check had zero unknowns. Peak excess penetration stayed at 42.76 mm, with mean 13.71 mm in both. This checks the bone segment against coarse volumes after subtracting contact in the reference pose. Mesh clearance remains unproven.

## When a raised wrist leaves the phone image

An independent 32-course test used a continuous asymmetric reach. It turns the elbow around the shoulder-to-wrist axis and preserves both bone lengths and floor hand contacts. It covers four bodies, camera placement on either side, two phone leads per pair and a control for correlated landmark drift. The first revision improved average placement but amplified an elbow jump during the rise from Chair. The phone lost the wrist at the top of the image. Both views still saw the elbow at 0.95 confidence.

At phone update 1804 the inferred elbow heights disagreed by 69.16 mm against a 51.14 mm tolerance. At 1806 the discrepancy dropped to 43.19 mm. Switching out of stereo for that one sample changed elbow depth by 68 mm and then back. The earlier wrist solution controlled how much of that change reached the hand. An independent rebuild reproduced two left wrist steps of 221 and 164 mm in the first revision. The reference moved only 15.85 and 11.92 mm.

The second revision checks the two-camera elbow when only one wrist is available. It requires consistent labels, an active prior arm and torso, strong paired elbows and a sufficiently close pair of exposures. The candidate also has to preserve the sign of the depth along the remaining elbow ray. The improvement in endpoint travel must exceed the height disagreement. The wider candidate must improve **both** the upper arm length and the change of direction after carrying the prior arm with the chest. At the failing update, length error fell from 32.05 to 19.05 mm and the endpoint step at fixed length from 101.01 to 11.54 mm. The final replay reduced the wrist steps to 59 and 19 mm. The turn in its direction of travel still reached 71.6°, compared with 3.5° in the reference.

The [salute timing sweep](hatha-v21.26-salute.csv) compares the original release, the first draft and the final code. It repeats the moving tall mannequin at 33 timings with ordinary noise and with coherent drift of the phone arm landmarks. On the ordinary 18 ms run, the first of the two Mac wrist steps fell from 391 mm in 21.25 to 53 mm. The four focused 17 and 18 ms runs check both images and every intervening phone update, with a 100 mm error-step ceiling, a 25° forearm direction limit and a 175 mm absolute position limit at Mac ticks. Their full course summaries match the independent test after accounting for course names.

Across ticks 1784–1832 with both views and all 66 courses, 3,220 of 6,468 left wrist samples were within 100 mm in 21.25. The release reached 4,522, with no missing positions. Error steps of at least 100 mm fell from 562 to 172. The largest remaining miss in this window was 215.87 mm. The matched 17–18 ms controls kept all wrist error steps under 56 mm at ticks 1802–1806.

### Transfer beyond the original pose

The 32 courses informed the second change and now serve as regression cases. The counts below use the 30 Hz Mac clock for both views, including misses in the denominator.

| Measure | 21.25 | First revision | Final |
|---|---:|---:|---:|
| Wrist under 100 mm / 239,616 | 162,836 | 163,022 | 163,086 |
| Missing wrist positions | 2,284 | 2,284 | 2,284 |
| Wrist error p95 | 157.05 mm | 155.99 mm | 155.81 mm |
| Forearm ≥90° from the reference | 119 | 119 | 119 |
| Wrist error steps ≥100 mm | 1,716 | 1,674 | 1,634 |
| Wrist moves ≥200 mm when truth moves <20 mm | 71 | 75 | 65 |
| Wrist differences ≥100 mm for adjacent leads | 294 | 304 | 274 |

The largest timing difference still reached 283 mm. The longest run of missing or ≥100 mm wrist errors lasted 11.67 seconds in all three versions. When both cameras saw the wrist, the count of very large slow-motion jumps rose from 41 to 43. Overall gains come mainly from the periods of partial visibility.

### Detector faults

In 148 perturbation trials, 32 used during development, the recovered right wrist was within 100 mm on 10,688 of 13,024 samples, up from 9,670. Missing positions stayed at 16. Errors of at least 400 mm fell from 137 to 115 and forearm direction errors above 90° across updates fell from 260 to 239. The largest angle worsened from 122.56° to 131.15°. A weak shifted landmark at tick 1563 made one phone wrist 219.61 mm worse. Confidence and ray geometry do not catch every bad detection.

### Two failures that ruled out a more permissive rescue

The first elbow rescue improved position and continuity in the asymmetric reach. Two other comparisons showed why a simple test for better arm length and shorter travel was insufficient.

* **One frame before the elbow disappears.** A close, broad mannequin at −74° separation lost its Mac wrist. The alternative elbow improved both metrics but reversed the signed depth along the phone ray. Then the Mac elbow dropped out too. At tick 1039 the phone wrist was 619.00 mm wrong, up from 71.25 mm. Merely testing for an out-of-frame wrist still gave 619 mm. The release requires the alternative elbow to stay on the same depth branch in the camera that still sees the wrist. The error returned to 71.25 mm. The full transition now has absolute position and velocity checks on both views.
* **A later wrist depth decision.** A second group of 24 courses varied the body proportions again, alternated arm motion, reflected the cameras and changed the phone lead by 1 ms. In one sequence the earlier elbow adjustment changed the carried wrist depth at phone update 258 from −0.07 mm at 3 ms to +3.52 mm at 4 ms. Those signs selected opposite solutions when the wrist became hidden. By tick 292 the paired runs put the Mac wrist 351.94 mm apart. The release also requires the reduction in elbow travel to exceed the disputed stereo height difference. At tick 292 the split returned to 0.75 mm. At tick 304 it returned from 289.29 to 3.02 mm, though both positions were still about 190 mm wrong. This guard removes a trigger. The wrist solver can still make a discontinuous choice near zero depth.

On the 24-course group, wrist positions within 100 mm rose from 126,457 to 126,838 of 179,712 at unchanged coverage. Error steps of at least 100 mm fell from 1,516 to 1,485. Adjacent-lead disagreements of at least 100 mm went from 16 in 21.25 to 108 in the rejected version and 12 in the release. In windows around 135 image exits, wrist hits increased from 1,889 to 1,905 of 3,232 with 84 missing positions in both. Large error steps stayed at 55. The overall maximum wrist miss was still 879.62 mm. The longest failure grew from 13.13 to 13.57 seconds.

## Independent check after freezing the solver

A final 20-course batch used four additional bodies, different upper and lower arm proportions on each side, continuously changing transition speed, detector losses and phone deliveries at 15, 18, 20, 24 and 30 Hz. These are test cadences. There was no further tuning. All comparisons checked for identical exposure times, motion and inputs. The full replay archive includes the frozen plan, metrics and the script to reproduce the comparison against commit b2aded1.

| Both arms and both views at Mac ticks | 21.25 | 21.26 |
|---|---:|---:|
| Wrist positions within 100 mm / 149,760 | 90,876 | 91,169 |
| Elbows within 100 mm / 149,760 | 120,699 | 121,065 |
| Missing wrists / elbows | 3,010 / 64 | 3,010 / 64 |
| Wrist position error p95 | 182.09 mm | 181.13 mm |
| Wrist velocity error p95 | 1.585 m/s | 1.551 m/s |
| Wrist error steps ≥100 mm | 1,662 | 1,584 |
| Wrist moves ≥200 mm when truth moves <20 mm | 54 | 62 |
| Forearm directions ≥90° from truth | 200 | 200 |
| Timing differences ≥100 mm / 74,880 | 232 | 230 |
| Worst timing difference | 413.97 mm | 413.97 mm |

The reduction in ordinary jumps came with **eight more large movements while the real wrist barely moved**. There were no detached limbs. A wrist could still be missing or at least 100 mm off for 14.57 seconds continuously. The 414 mm timing difference occurred on the phone view of the left wrist at tick 882 of s0re1t13. That pair and the low-motion regressions deserve separate tests in the next pass.

The eight additional large movements came from four paired-view ticks. One example is the phone view of the right wrist in s2re3t05 at tick 1778. The true wrist moved 10.7 mm, but the drawn wrist moved 238.5 mm and ended 338.5 mm wrong. The old miss was 156.0 mm. At the neighboring 4 ms lead the problem already existed. The timing comparison can improve when both runs make the same mistake. This is why the absolute error and low-motion checks remain separate.

## Full regression matrix

The [complete results by test group](hatha-v21.26.csv) cover 20 seeds with 138 courses each. Both versions scored 4,489,056 paired ticks. The same 162 of 2,760 courses failed to enroll. Those contribute zero to the mean course hit rate. Percentiles are averaged over enrolled courses, visibility splits count individual joint opportunities, and maxima cover all scored courses. World hits require absolute error below 100 mm. Triangulation checks the two rendered projections independently. The visibility rows use chest-relative error below 100 mm, exclude torso contact from hits, and require a visible overlay. Step error uses the change in chest-relative error, while velocity error includes the movement of the chest.

| Measure | 21.25 | 21.26 |
|---|---:|---:|
| World hits | 75.09764% | 75.09699% |
| Triangulated hits | 84.71878% | 84.72974% |
| When visible in this view, Mac / phone | 86.2525% / 83.4592% | 86.2812% / 83.4925% |
| When visible only in the other view, Mac / phone | 52.3190% / 64.6265% | 52.3247% / 64.6307% |
| When hidden in both, Mac / phone | 32.3721% / 31.8925% | 32.3742% / 31.8923% |
| Missing joints / unlocated world positions | 4,351,117 / 4,850,766 | 4,351,101 / 4,850,750 |
| Detached chains / rib crossings in Mac / phone | 0 / 0 / 0 | 0 / 0 / 0 |
| Mean p95 world error / anchor error, mm | 137.1219 / 43.9918 | 137.0687 / 43.9918 |
| Mean p95 projected error, px | 33.8117 | 33.7747 |
| Mean p95 thorax / hip axis / shoulder axis error, degrees | 6.925 / 6.994 / 10.232 | 6.925 / 6.994 / 10.232 |
| Mean p95 scale error | 11.529% | 11.529% |
| Mean p95 chest-relative step error, mm | 17.62980 | 17.60150 |
| Mean course peak velocity error, m/s | 4.31647 | 4.30093 |
| Peak velocity error, m/s | 13.439 | 13.439 |
| Peak planted ankle step, mm | 348.48 | 348.48 |
| Worst position error, mm | 1502.35 | 1502.35 |
| Longest sustained miss, seconds | 62.40 | 62.40 |

Of 1,990 courses with any summary change, 807 improved on world hits and 240 worsened. The best gain was 1.470 percentage points. The largest drop was 1.640 points.

### Replaying the extremes

Each seed contributed up to five courses, chosen for its largest gain and loss in world hits, and its largest increases in peak velocity error, p95 step error and p95 world error. The 84 distinct courses are deliberately biased toward failures. Each full replay had to reproduce its original summary. Wrist truth, visibility and image age had to match between versions.

| Wrists across both views | 21.25 → 21.26 |
|---|---:|
| Located out of 586,560 | 538,694 → 538,694 |
| Under 100 mm | 343,277 → 339,812 |
| At least 400 mm off | 660 → 658 |
| Over 100 mm error step | 3,300 → 3,075 |
| Velocity error over 5 m/s | 561 → 566 |
| Forearm direction over 90° off | 352 → 350 |
| At least 400 mm off with image error ≤5 px | 186 → 186 |

The Mac contributed 1,697 → 1,584 error steps above 100 mm and the phone 1,603 → 1,491. On individual ticks, 492 wrist errors improved by over 100 mm and 44 worsened that much. The largest drop in accuracy occurred in Chair with the left wrist hidden from both cameras at tick 989 of seed 217912. Mac world error went from 12.35 to 335.22 mm. The largest gain was at tick 128 of seed 216513 in Crescent left. Mac world error went from 296.22 to 35.24 mm despite image error changing by less than a tenth of a pixel. The largest increase in a course's peak velocity error was 2.53 m/s in seed 211266. The new peak occurred at tick 980 in Chair with the Mac left wrist visible.

The independent torso check covered 1,173,120 upper arm and forearm segments, of which 66,572 could not be located in either run. Excess penetration relative to the reference pose rose from 331,351 to 332,591 segment samples. The largest excess was unchanged at 99.53 mm. This coarse test still finds possible overlap even where the renderer's own rib crossing count stays at zero.

### What can still go wrong

* **Body proportions.** On the broad figure in loose clothing at seed 217356 with noise 851287 and a cropped left phone, 407 left wrist samples on the Mac crossed from below 100 mm of error to 100 mm or more. All 407 had a local landmark. The mean forearm direction error on those ticks improved from 11.3° to 2.7° while wrist position error increased from 89.9 to 110.7 mm. The fitted upper and lower arm lengths in both versions averaged 224 and 191 mm against 286 and 241 mm in the reference. A more accurate direction cannot make up for that difference in reach. Over the entire course, the Mac left wrist image error improved from 5.06 to 4.77 px while its world error worsened from 111.23 to 116.61 mm.
* **Sustained errors.** On the same camera configuration at seed 57219831 with noise 52731892, the longest failure increased from 40.83 s to 62.40 s. The only phone left wrist hit previously dividing that interval, at tick 1077, changed from 99.27 mm to 100.66 mm. The mean miss barely changed at 182.98 → 182.97 mm. This course was already unreliable. The threshold exaggerated the deterioration.

### Additional controls

The forward reach and camera gap checks counted 3,282 and 610 wrist jumps above 100 mm, down from 3,313 and 625. Missing wrists stayed at 1,868 and 3,496 respectively. All 103 targeted adversarial courses completed with their checks enabled. The release also passed the limb scoring self-test, 11 motion and arm raise tests, 10 anatomy plates, five reference fixtures and nine window layouts. Both camera inputs stayed offline.

Across the 103 cases, mean world hits rose from 66.6980% to 66.7275%. Mean p95 step error fell from 31.10 to 31.02 mm. No chain detached. All 5,282 static and 1,946 moving ankle rows matched, as did the 264 reversal, 198 occlusion and 396 phone carry rows. The other 264 leg timing, recovery and extension rows passed. Their whole-body scores include the arms. In the extension group mean peak velocity error increased from 5.40 to 5.45 m/s, while the group maximum stayed at 6.63 m/s.

## Repeat the checks

Use a macOS checkout with the synthetic checker and existing render fixtures. The first command builds that checker. The arm audit compares 99 full runs and fails if either arm goes missing, any adjacent pair differs by more than 150 mm, or any 2–3 or 14–15 ms difference exceeds 100 mm anywhere in the window. The stricter criteria flag 16 rows from 21.25 and zero from the release. The 768-row comparison was repeated byte for byte.

```sh
MIRROR_BUILD_ONLY=1 scripts/test-render.sh build/tests/fixtures build/tests
python3 scripts/audit-arm-phase.py build/tests/check --workers 3 --verify > build/tests/arm-timing.csv
for lead in 2 3 14 15 17 18; do
    MIRROR_HATHA_NOISE_SEED=237551890 scripts/test-hatha.sh build/tests 3388549661 mac-720-phone-sensor26-r-field-lead-$lead
done
for lead in 17 18; do
    scripts/test-hatha.sh build/tests 821420183 salute-lead-$lead
    scripts/test-hatha.sh build/tests 821420183 salute-drift-lead-$lead
done
MIRROR_HATHA_NOISE_SEED=712483 scripts/test-hatha.sh build/tests 211266 mac-1080-phone-sensor26-l-stress
MIRROR_HATHA_NOISE_SEED=984251 scripts/test-hatha.sh build/tests 217912 mac-1080-phone-main26-l-stress
MIRROR_HATHA_NOISE_SEED=671503 scripts/test-hatha.sh build/tests 216513 mac-center-phone-sensor26-l-stress
MIRROR_HATHA_NOISE_SEED=712483 scripts/test-hatha.sh build/tests 211266 mac-center-phone-sensor26-l-stress
MIRROR_HATHA_NOISE_SEED=52731892 scripts/test-hatha.sh build/tests 57219831 mac-720-phone-crop-l-stress
MIRROR_HATHA_NOISE_SEED=851287 scripts/test-hatha.sh build/tests 217356 mac-720-phone-crop-l-stress
MIRROR_HATHA_NOISE_SEED=639205 scripts/test-hatha.sh build/tests 211258 mac-1080-phone-sensor-l-stress
```

The local synthetic reports archive contains both matrix summaries for every seed, solver and checker digests, interval measurements, detector injections and additional challenge scripts. It excludes camera imagery. All scores describe the solver with simulated detections and silhouettes. They do not measure live detector behavior, display latency or anatomical accuracy on a person.
