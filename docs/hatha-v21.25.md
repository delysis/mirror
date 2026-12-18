# Mirror 21.25 • Reading arm depth when the two views disagree

Moving the simulated phone exposure by one millisecond used to shift the wrist by **405 mm** during Downward Dog. With the same inputs that difference is now **5.3 mm** on the Mac and **5.5 mm** on the phone. The wrist still misses its true position by about 100 mm. Losing the whole far arm in the phone is a separate unsolved case.

## Why the forearm reversed

The Mac runs at 30 Hz and the phone at 15 Hz. At the start of the failure, both cameras report the elbow and wrist at 0.95 confidence. The independent arm fit in one camera has dropped out and the two absolute rays disagree in height enough to fail triangulation. Mirror then follows the other camera's ray. That ray can intersect a sphere around the elbow twice, and a small change in the preceding motion can send the wrist down the wrong branch.

At tick 1561 with 2 ms phone lead, the Mac wrist in 21.24 was only 2.84 pixels from the marker, yet it missed by 576 mm in space and by 140 pixels in the phone image. With 3 ms lead the Mac shoulder changed by 3.3 mm and the elbow by 2.6 mm. The wrist changed by 404.9 mm. In 21.25 the 2 ms run misses by 5.54 pixels on the Mac, 44 pixels on the phone and 104 mm in the Mac reconstruction. Across the full window the largest Mac wrist discrepancy between these two timings fell from 405 to 67 mm.

The secondary camera can still measure the direction from shoulder to elbow or elbow to wrist. The solver now places the parent on that camera's observed parent ray at the fitted depth. It finds the point along the primary ray that brings the translated link closest to the secondary target ray. A shared displacement of the two markers then has much less influence. A triangulated wrist retains priority.

This check requires a calibrated pair, one person in each frame, at most 50 ms skew, no arm relabeling, and a complete chain with sufficient confidence. The wrist threshold excludes suspect palm estimates. The solver rejects poorly separated rays and inconsistent lengths or ray residuals. The new cue must propose a larger change in depth than the residual separation of the rays. This is a consistency check. It does not guarantee a better fit after the angular and length constraints. The solver limits the depth target to the primary intersections with a small allowance near tangency and limits each correction to 15% of link length. Normalization, articulation and motion constraints still apply. No test pose or camera label selects this behavior in the app.

## Direction, placement and time

The [timing sweep](hatha-v21.25-wrist.csv) covers ticks 1537–1580 with each integer phone lead from 0 through 32 ms. The main comparison follows the earlier right-low raise. The table counts both views. These are repeated measurements of one transition.

| Right arm | 21.24 | 21.25 |
|---|---:|---:|
| Wrist positions located out of 2,904 | 2,904 | 2,904 |
| Wrist positions within 100 mm | 1,291 | 2,350 |
| Wrist positions at least 400 mm off | 594 | 0 |
| Mean wrist error, Mac / phone | 230 / 205 mm | 92 / 74 mm |
| Peak wrist error, Mac / phone | 608 / 585 mm | 171 / 143 mm |
| Elbows within 100 mm | 2,590 | 2,904 |
| Reversed forearms in 4,356 updates | 1,130 | 0 |
| Peak forearm direction error | 121.66° | 36.39° |
| Largest wrist error step at a Mac tick | 341 mm | 133 mm |
| Largest wrist error velocity at a Mac tick | 10.04 m/s | 4.37 m/s |

The step at a Mac tick measures the change in chest-relative wrist error. Velocity uses absolute world positions. Per-submission and simulated display steps below also use absolute world positions.

The original baseline, instrumented to include intervening phone updates, reproduced all 33 earlier full traces byte for byte. The new test checks continuity, step and direction in both views after each submission. It also scores absolute error and velocity at every Mac tick. A second unilateral raise and the bilateral raise exercise different approach histories for the same floor transition. All 99 variants retain every right arm link. The largest forearm error with those other histories is 35.2°, and wrist error reaches 182 mm. The extra histories had no forearm reversals before the change.

### Sensitivity to small timing changes

The [adjacent exposure audit](../scripts/audit-arm-phase.py) compares each lead with the next one, holding the reference world position and time fixed. All [33,792 comparisons](hatha-v21.25-pairs.csv) have two estimates. The rows below count the right wrist alone, in both views. Each shift compares two replays of the same instant. It is different from movement between consecutive frames of one replay.

| Earlier motion | Comparisons | Shifts over 100 mm, 21.24 → 21.25 | Largest shift, 21.24 → 21.25 |
|---|---:|---:|---:|
| Right arm held low | 2,816 | 76 → 8 | 409 → 125 mm |
| Left arm held low or both raised | 5,632 | 112 → 120 | 156 → 197 mm |

The right elbow had 80 shifts over 100 mm before the change and 24 after. Neither left joint exceeded 100 mm. The primary timing test passes. **The stricter check across all three histories still fails.** At the original 2–3 ms timing change the other histories improved from 146 to 122 mm on the Mac, still over the 100 mm goal. In the bilateral control, the 2 ms run calls the single-ray arm solver at that point. The 3 ms run bypasses it. The Mac wrist heights differ by 116 mm.

The largest new difference occurs at 14–15 ms with the bilateral raise, at tick 1560. The two runs disagree by 19 mm at the shoulder and 189 mm at the elbow. At 14 ms the second view misses the elbow ray by 95 mm, just outside the 91 mm limit. At 15 ms the miss is 83 mm. The second run accepts the correction, crosses zero depth relative to the shoulder and chooses the other side. The wrist is less than a pixel from its marker in both Mac images. This error would be invisible to a pixel-only test.

### Why a jump can remain

On the primary timing sweep the worst remaining instantaneous error velocity, 75.38 m/s, occurs at the phone submission for tick 1564 with 32 ms lead. The wrist position error changes by 100.6 mm in 1.335 ms of submission time. The true wrist moves just 0.35 mm. The tracker had reused a pair and then advanced both selected images by **66.67 ms**. Across both views 31 of 33 remaining steps above 100 mm follow a selected pair advancing more than 50 ms. The previous build had 126 such large steps, 122 following those advances. Tied exposures count as steps and never divide by zero. This measures discontinuity between estimates. An actual display may coalesce the updates.

To test what a viewer might see, a separate audit sampled the most recently submitted world estimate at 60 Hz. Four offsets at 1/8, 3/8, 5/8 and 7/8 of a refresh use the continuous mannequin trajectory at draw time. No future sample enters the estimate. The camera replays in this audit reproduced the full display traces exactly. This measures idealized presentation with no processing jitter, GPU delay or compositor buffering.

| Four simulated display phases, both views | 21.24 | 21.25 |
|---|---:|---:|
| Wrist positions within 100 mm out of 22,704 | 9,919 | 18,455 |
| Wrist positions at least 400 mm off | 4,751 | 0 |
| Mean wrist error | 221 mm | 83 mm |
| Error steps over 100 mm out of 22,440 | 510 | 148 |
| Peak error step | 340 mm | 144 mm |
| Peak error velocity | 20.38 m/s | 8.61 m/s |

Both builds repeated the same pair in 15,252 consecutive draw intervals. Image age averaged 34.18 ms and peaked at 81.25 ms. The depth correction improves the estimates while leaving that cadence unchanged.

I tried using the latest pair when the skew was at most 50 ms. I also tried doing that just when the Mac had a fresh frame and the usual selection would have repeated the previous pair. Both experiments gave the same aggregate result on this motion. Average image age fell to 26.15 ms and steps over 100 mm fell to 108, but the peak position error rose from 177 to 286 mm. There were 352 velocity errors over 5 m/s instead of 286. The release keeps the original exposure selection. A future test can extrapolate just the displayed position with a strict time limit and check abrupt stops, without feeding that prediction back into the next fit.

## Stress tests

In the course and stress comparisons below, steps refer to changes in chest-relative position error. The velocity and distance thresholds still use world coordinates.

An independent test harness perturbed detections after visibility and jitter in 148 trials of the same placement. Missing, delayed, shifted, reflected, weak or swapped detections were scored against unchanged truth. Of 13,024 right wrist samples, 16 remained unlocated in each build. Errors of at least 400 mm fell from 1,486 to 137. Of those, 673 previously looked correct to within five pixels in one view, compared with 12 now. Reversed forearm updates fell from 2,683 to 260. Display steps over 100 mm fell from 820 to 566. The worst angle **increased** from 121.66° to 122.56°. The 30 label swap trials retained 94 large wrist errors. No result here establishes robustness to persistent mislabeling.

Another 81 trials changed floor contacts at both camera times. They swiveled one elbow 47° or moved one hand sideways, forward or back with fixed limb lengths and hand height. Across 606,528 wrist samples, 97,796 remained unlocated. Large errors fell from 2,542 to 2,289 and reversals from 1,586 to 1,305. More moderate jumps became more frequent. Steps over 100 mm rose from 3,582 to 3,724, while steps over 200 mm fell from 448 to 411. Velocity errors over 5 m/s rose from 1,048 to 1,057. No matched position worsened by over 100 mm. The largest altered hand path moved 919 mm from the control. The test constrains geometry and does not model balance under load.

An early correction without the full chain check caused a 272 mm regression in moving case 109. Bounding the target reduced that to 70 mm before adding the residual check. Refusing corrections altogether when the primary ray missed the sphere worsened 21 samples by over 100 mm in a 46-trial subset. On a separate 22-trial selection of the floor controls, halving the correction, blending with the single-ray result or halving the correction cap all produced more steps over 100 mm than the selected approach. These comparisons informed development.

### Choosing when to use the second camera

An intermediate version trusted the second view even when its disagreement with the first was larger than the proposed depth change. That decision helped the original floor transition. But in a Tabletop control at tick 741 it moved the Mac right wrist from 26 mm error to 221 mm. It was still within two pixels of its marker. With the additional residual check, the error at that tick is 103 mm. The peak over ticks 703–769 is 144 mm, still worse than the 81 mm peak in 21.24.

I replayed the same 45 courses whose summaries that intermediate version had changed. Relative to 21.24, the number of matched wrist positions that deteriorated by over 100 mm fell from 93 in the intermediate version to 7 with the check. Steps over 100 mm went from 2,507 in 21.24 to 2,776 in the intermediate version and 2,521 with the check. Gross errors went from 435 to 394 in both candidates. The cost was 85 fewer wrist positions within 100 mm on the primary timing sweep and a larger maximum between-update elbow step there, 92 mm versus 57 mm. This subset was selected during development. The full matrix below also counts changes outside this subset.

## Transfer to other bodies and placements

The [324 earlier trials](hatha-v21.25-cases.csv) include 291 fitted traces. Only 10 changed. Out of 2,179,008 wrist opportunities the same 1,933,216 were located. Positions within 100 mm increased from 994,150 to 994,504, gross errors fell from 12,793 to 12,775 and forearm direction reversals fell from 7,642 to 7,619. Steps above 100 mm rose from 14,591 to 14,601. The longest run of gross errors remained 124 ticks. All 10 changed trials went through an independent arm clearance test. In each view, 5,145 of 74,880 segments could not be assessed. Peak excess penetration of the torso proxy remained 93.56 mm in the Mac view and 89.74 mm in the phone view. This comparison subtracts the overlap already present in the reference pose. A zero count from the renderer's separate rib crossing test cannot rule out these collisions.

Two [new schedules](hatha-v21.25-transfer.csv) each vary 48 placements at three camera timings, with both phone sides, four body builds, three clothing profiles, three Mac and six phone profiles. Separations span 69° to 109°, with up to 9° of Mac pitch and 11° of phone pitch. The moving schedule informed development. The tilted schedule used new seeds, including occlusions, close and moving views, and translations. The tilted cases were initially reserved for evaluation. Their aggregate results for the intermediate version were available before I added the residual check. All schedules share the same synthetic camera model and choreography.

| Measure | Moving 21.24 | Moving 21.25 | Tilted 21.24 | Tilted 21.25 |
|---|---:|---:|---:|---:|
| Enrolled of 144 | 132 | 132 | 120 | 120 |
| Mean joint accuracy within 100 mm | 51.395% | 51.396% | 39.097% | 39.103% |
| Unlocated wrists | 99,306 | 99,306 | 143,856 | 143,848 |
| Wrist errors of at least 400 mm | 2,166 | 2,166 | 1,785 | 1,781 |
| Forearm direction errors over 90° | 1,726 | 1,726 | 698 | 694 |
| Wrist steps above 100 mm | 4,054 | 4,060 | 5,591 | 5,569 |
| Wrist velocity errors above 5 m/s | 880 | 880 | 1,410 | 1,396 |

The accuracy average scores rejected trials as zero. Wrist counts cover both sides and views on enrolled trials. The moving schedule rejected 12 ultra-wide runs. The tilted schedule rejected 12 ultra-wide and 12 cropped runs. At a 1 ms change in exposure timing the number of moving wrist estimates differing by over 100 mm fell from 913 to 869. The 24 differences over 300 mm remained. On the tilted schedule the corresponding counts stayed at 1,022 and 88.

This fix has narrow reach. Absolute torso placement, orientation and scale are unchanged in both schedules. The tilted runs still average 69 mm at the 95th percentile of anchor error, 17.68° for thorax angle error and 19.81% for scale error. Trials vary optics and synthetic silhouettes. They do not run the Apple detector on real clothing or establish accuracy on a physical device.


### When the side camera loses the far arm

Moving trial 99 still misses the right wrist by 720 mm on the Mac and 649 mm on the phone at tick 1570. The projected wrist misses the reference by just 1.64 pixels on the Mac and 174 pixels on the phone. The nearer arm hides the entire far arm in profile. There is no second elbow-to-wrist measurement to use. In an earlier control I rotated just the nearer elbow, which restored the sightline and reduced the Mac error to 72 mm on 21.24 with the same wrist path. Copying the nearer arm would assume that both arms always move together. Unilateral motions need to stay independent.

## Full regression comparison

The [20 matrices](hatha-v21.25.csv) cover 2,760 courses and 4,489,056 scored ticks. Both builds rejected the same 162 enrollments, scored as zero in the average. The mean share of world positions within 100 mm changed from 75.09666% to 75.09764%. Of the 39 courses with changed summaries, 26 improved on that measure and five declined. The largest decline was 0.08 percentage points. Mean 95th percentile world position error went from 137.126 to 137.122 mm.

| Both views across all matrices | 21.24 | 21.25 |
|---|---:|---:|
| Within 100 mm when seen locally, Mac / phone | 86.252% / 83.458% | 86.253% / 83.459% |
| Within 100 mm when seen only by partner, Mac / phone | 52.319% / 64.627% | 52.319% / 64.627% |
| Within 100 mm when hidden in both, Mac / phone | 32.372% / 31.893% | 32.372% / 31.893% |
| Missing joints | 4,351,117 | 4,351,117 |
| Unlocated world positions | 4,850,766 | 4,850,766 |
| Detached chains / rendered rib crossings | 0 / 0 | 0 / 0 |
| Mean 95th percentile anchor error | 43.99 mm | 43.99 mm |
| Mean 95th percentile thorax / hip axis error | 6.93° / 6.99° | 6.93° / 6.99° |
| Mean 95th percentile scale error | 11.53% | 11.53% |
| Mean 95th percentile relative step error | 17.628 mm | 17.630 mm |
| Mean peak world velocity error | 4.318 m/s | 4.316 m/s |
| Worst planted ankle step | 348 mm | 348 mm |
| Longest failure | 62.4 s | 62.4 s |

The full course summaries show no increase in peak world position error, planted ankle travel, peak velocity error or longest failure. The relative step statistic worsened in 29 courses, at most 0.78 mm. Replaying the 39 changed summaries gave 273,052 located wrists out of 292,032. Wrist errors of at least 400 mm fell from 434 to 393 and reversals fell from 221 to 167. Steps over 100 mm rose from 2,211 to 2,225, while velocity errors above 5 m/s fell from 420 to 394. Of the matched wrists, 733 improved and seven deteriorated by over 100 mm. The largest deterioration was 120.49 mm at tick 705 on the Mac left wrist in scene 214407, noise 639907, course `mac-1080-phone-sensor-l-field`. Identical rounded course summaries elsewhere can hide smaller changes in individual frames.

All 102 focused runs passed. The established 1,122 timing rows, moving and stationary leg tests, reach and gap controls matched 21.24. The release checks included 11 Python tests, the limb audit self-test, 10 anatomy plates, five saved camera fixtures and nine layouts. All passed. The signed application was verified offline. No live camera or screen capture was used.

## Next experiment

The release compares the raw depth change to the ray residual. The component visible to the other camera is smaller at oblique angles. In a separate test, multiplying the depth change by the sine of the angle between rays reduced the maximum discrepancy in the two alternative approaches from 197 to 142 mm. Across the 45 development courses, it reduced wrist steps over 100 mm from 2,521 to 2,491 with the same 394 gross errors. It still missed the 100 mm goal for the 2–3 ms control. It also raised gross wrist errors from 137 to 143 across the 148 detection perturbations. I kept the version with fewer gross errors in that test. Separately, retesting the actual correction after length normalization left those same timing failures in place. A gradual transition near the residual threshold reduced the 14–15 ms discrepancy but pushed the primary peak from 171 to 201 mm.

The remaining 2–3 ms case is sensitive to which cameras produce local arm fits. In an experiment where the wrist alone switched to the larger-scale view when triangulation failed, the bilateral discrepancy fell to 47 mm. Across five development courses, wrist steps above 100 mm rose from 348 to 431. Doing this for both elbow and wrist increased the bilateral discrepancy to 514 mm. Preserve the second view's evidence when testing a shared treatment of conflicting or missing local fits. The angle and fallback experiments are outside the released tracker.

## Replay

The checker runs the synthetic sequence without starting either camera. The commands below use the same executable for all camera timings. The first audit checks the original failure. The second deliberately includes the unresolved control histories and returns a failure for them.

```sh
MIRROR_BUILD_ONLY=1 scripts/test-render.sh build/tests/fixtures build/tests
python3 scripts/audit-arm-phase.py build/tests/check --history right-low --verify > build/tests/right-low.csv
python3 scripts/audit-arm-phase.py build/tests/check --verify > build/tests/all-histories.csv
```

For the full trajectories, including the distinct Tabletop regression and the far-arm miss, run the following from the project root.

```sh
for lead in 2 3 14 15; do
    MIRROR_HATHA_NOISE_SEED=237551890 scripts/test-hatha.sh build/tests 3388549661 mac-720-phone-sensor26-r-field-lead-$lead-right-low
    MIRROR_HATHA_NOISE_SEED=237551890 scripts/test-hatha.sh build/tests 3388549661 mac-720-phone-sensor26-r-field-lead-$lead
done
MIRROR_HATHA_NOISE_SEED=8930145 scripts/test-hatha.sh build/tests 2317029 mac-center-phone-sensor26-r-stress
MIRROR_HATHA_NOISE_SEED=2134654000 scripts/test-hatha.sh build/tests 2945007191 mac-1080-phone-main26-l-field-lead-7-right-low
```
