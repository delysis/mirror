# Mirror 21.34 • A disappearing elbow during a forward reach

A one-microsecond change to the simulated phone clock moved the estimated elbow by **341 mm** at the same point in the same movement. After the change, the two estimates differed by less than 0.001 mm at that tick. The larger error against the known elbow position fell from **363 to 46 mm**. These numbers measure one reproducible failure on a simulated detector stream.

The effect is local. The full matrix stayed at 75.14% of joint estimates within 100 mm, averaged by course. The hand can still jump when the tracker corrects a large error after holding a pose. The change improves where several of those corrections land. It does not guarantee a smooth path to that position.

## What went wrong

In the original independent replay the Mac saw the elbow while the phone lost it. Both views saw the wrist. The hand appeared slightly beyond the reach of the two fitted bones. A single elbow observation admits two possible depths. Keeping the previous bend put the arm on the wrong side of the shoulder.

Mirror already had a way to check an extended arm. It finds the point one upper-arm length from the shoulder in the direction of the triangulated wrist. It checks how closely that point fits the measured elbow ray and how much the estimated reach exceeds the combined bone lengths. The two discrepancies share a single error allowance.

A timing check outside that calculation admitted the wrist when the local elbow contradicted the previous bend. A second check inside the calculation discarded it if the two exposures were more than 20 ms apart. At phone update 55, the timestamps differed by 20.000696 ms in one run and 19.999743 ms in the other. Both runs suggested almost exactly the same local elbow depth of −128 mm. The previous estimate was about +63 mm. The second check alone switched which side of the shoulder the tracker chose.

## What changed

The existing 20 ms path for close exposures is unchanged. Between 20 and 50 ms, a wrist that passes the normal two-view fit can now corroborate a forward reach. The local elbow and the elbow inferred from the extended arm both have to reverse the carried depth sign by a clear margin. This is measured along the surviving camera’s optical axis, with the shoulder as origin. The extended arm must also reach clearly forward in the moving chest frame. Each margin is one fifth of the upper-arm length. These are conservative engineering thresholds. The wrist and elbow share a camera, so their errors can be correlated.

The broader alternatives explained why the forward check matters. In two lunge replays, accepting every sign reversal let an apparent extension behind the head change a subsequent elbow return. With that alternative, the worst new errors increased by 242 and 198 mm. Checking the direction in the chest frame kept both trajectories unchanged. An experiment that also accepted slightly bent arms failed two existing regression checks. It is excluded from the implementation.

## A reproducible test

The four-second fixture has fixed but asymmetric arm lengths, a staggered raise and return, moving cameras 86° apart, smooth wrist observation bias, partial occlusion and a missing profile elbow. The Mac runs at 30 Hz. The phone normally runs at 19 Hz with deterministic clock jitter. Independent random streams prevent an exposure reordering from changing the other camera’s landmark noise. Each camera sees the pose at its own time. The solver sees detector observations only. The reference pose stays in the test harness.

The 21.33 comparison uses the previous tracker with this new fixture and its assertions disabled. The Swift guards on 21.34 run as part of the existing seed 2317029, noise 8930145 regression course. They also run when the four named cases are requested directly. They require complete chains in both views, bound their placement, projection, angles and steps at every camera submission in ticks 85–101, and check absolute recovery during ticks 93–98.

The companion check compares the two **world vectors** for each right elbow and wrist at ticks 93–98, separately in each view. It requires identical reference trajectories, finite positions, small separation, accurate placement and limited velocity error including the transition into tick 93. Over all these comparisons the maximum separation fell from 341.2035 to 0.0079 mm for the one-microsecond pair and from 341.1433 to 0.7388 mm for the quarter-millisecond pair.

Run from the project root on an Apple silicon Mac with the project toolchain. The commands use synthetic observations and temporary CSV files.

```sh
scripts/test-hatha.sh build/tests 43984107 sleeve-lead-6.906
python3 scripts/audit-sleeve.py build/tests/check --verify
```

### How sensitive was the return?

The [timing sweep](hatha-v21.34-offsets.csv) holds the four-second trajectory and random streams fixed. We tested all 33 integer leads from 0 through 32 ms plus quarter steps from 4 through 10 ms and the two leads a microsecond apart. The lead shifts the exposure clock. The actual age difference also depends on frame rate and jitter. A new observation can land on either side of a display tick.

The table gives the distance between the two *estimated* elbow positions in the phone view at display tick 93. Both runs have the same true elbow position at this tick. The last two columns give the larger absolute error of the two estimates and the worst elbow or wrist error over both views at ticks 93–98.

| Lead pair in ms | Split in mm | Elbow error in mm | Return peak in mm |
|---|---:|---:|---:|
| 6.75 / 7 | 341.1432 → 0.1057 | 363.3 → 46.3 | 426.9 → 123.2 |
| 6.906 / 6.907 | 341.2033 → 0.0005 | 363.3 → 46.3 | 427.6 → 123.2 |

We also varied the seed 24 times after selecting the change. Each seed changes the motion, landmark noise, wrist bias and profile timing jitter. For each, the simulated phone ran at 15, 19 and 24 Hz with four different leads. The cameras and body proportions stayed the same. These are related challenges, so the counts below describe the fixture, with no claim about user-level incidence.

| All four seconds | 53 leads | 288 additional runs |
|---|---:|---:|
| Runs with a completed fit | 53 | 288 |
| Completed but unlinked | 0 | 0 |
| Runs with a changed trace | 17 | 83 |
| Arm joint samples | 50,880 → 50,880 | 276,480 → 276,480 |
| Under 100 mm | 35,503 → 35,917 | 209,857 → 211,630 |
| At least 350 mm off | 1,345 → 845 | 10,861 → 8,621 |
| Unavailable position | 0 → 0 | 0 → 0 |
| Chest-relative error step over 100 mm | 2,218 → 2,091 | 8,397 → 8,173 |
| Chest-relative error step over 200 mm | 222 → 222 | 871 → 963 |
| Velocity error over 5 m/s | 680 → 722 | 2,465 → 2,367 |
| Rib contact flags | 0 → 0 | 0 → 0 |
| Longest miss in seconds | 1.333 → 1.333 | 1.533 → 1.533 |
| Peak error in mm | 500.1 → 500.1 | 1021.2 → 1021.2 |

Each display tick contributes both elbows and wrists in both views. A missing position cannot count as a hit and continues a miss streak. Unavailable positions are counted separately from measured errors of at least 350 mm. A step is the change in chest-relative error. Velocity error includes chest motion. Contacts use the tracker audit’s rib proxy.

Here are the independent checks after each camera update within ticks 85–101. A joint could be off for a single phone update and recover before the next Mac tick.

| All camera updates in the window | 53 leads | 288 additional runs |
|---|---:|---:|
| Direction over 90° off | 127 → 33 | 4,624 → 3,810 |
| Missing link | 0 → 0 | 0 → 0 |
| Unlocated endpoint | 0 → 0 | 0 → 0 |
| Missing projection | 0 → 0 | 0 → 0 |
| Worst angle in degrees | 98.8 → 98.8 | 160.7 → 160.7 |
| Largest world error step in mm | 256.0 → 256.0 | 353.1 → 353.1 |
| Peak endpoint error in mm | 500.1 → 500.1 | 1021.2 → 1021.2 |
| Peak projection error in pixels | 139.9 → 139.9 | 237.3 → 237.3 |

The largest new error increase in the additional runs was 26.0 mm on the right wrist at tick 94 in the phone view. It used seed 32745179, 19 Hz and a 7 ms lead.

Across the 100 runs with changed traces we checked the 4,996 changed arm segments against an ellipsoid representing the reference ribs. After subtracting contact in the reference pose, there was no excess penetration before or after the fix. The result was the same when we aligned the shoulders and pelvis rigidly. Allowing uniform scale during that diagnostic alignment yielded eight positive contacts on each version. Alignment was for analysis only. This does not measure clearance between the full muscle and rib surfaces.

### Why the larger corrections matter

We replayed all 100 changed traces to classify the steps. Among the 288 additional runs, 150 elbow or wrist samples gained a world error step over 200 mm and 50 lost one. At all 150 newly flagged samples the new estimate was closer to the reference, by at least 82 mm. At 146 it was still closer three ticks later. Larger corrections are visible even if they reduce the error. Across the 53 timing cases there were no newly gained or lost world error steps over 200 mm.

In seed 2155522564 at 15 Hz with a 5 ms lead, the peak Mac wrist error step on the right during the exposure window rose from 170 to 318 mm. On tick 85 the display still had the pair from tick 84. When the next phone update arrived, the selected pair had advanced by 62.08 ms. The display had advanced by 28.75 ms since tick 85. The solver allowed about 341 mm of movement at its 5.5 m/s wrist limit. The subsequent rib clearance check left the wrist unchanged. Treating those two elapsed times as interchangeable makes the visible return too abrupt.

To reproduce the larger step, inspect the Mac right forearm row in the exposure audit.

```sh
scripts/test-hatha.sh build/tests 2155522564 sleeve-fps-15-lead-5
```

Two experiments tried spending only the time elapsed since the latest available camera timestamp on each new correction. Limiting the whole arm solver this way cut the 318 mm step to 144 mm. Across the 83 additional runs that changed between releases, the number of chest-relative steps above 200 mm dropped from 405 to 2, but errors of 350 mm or more rose from 2,769 to 3,193. Applying the extra limit only to extended arms produced 311 such steps and 3,412 severe errors. Both experiments also failed the velocity bound for the return at tick 93. Neither is in the app.

## Independent checks

An independent 24-second sequence showed the same reversal. At tick 93, changing the lead from 6.906 to 6.907 ms changed the elbow by 340 mm on 21.33 and about 0.001 mm on 21.34. That replay biases the profile lens only. The shorter permanent test biases both lenses by −5.5%, so the absolute figures differ slightly.

In 104 timing and delivery schedules on the longer replay, 25 changed. Errors of at least 350 mm fell from 31,988 to 30,930 out of 978,432 endpoint samples at camera arrivals. The largest miss stayed at 699 mm. Of 278 new movements of at least 100 mm, none corresponded to that much true motion. Median true motion was 16 mm and median drawn motion was 124 mm. All 278 ended closer to truth, but 274 increased the instantaneous movement error. The tracker also removed 210 such movements. The net increase of 68 is a visible stability cost.

Across 112 independent adverse courses, four traces changed. At 30 Hz Mac updates, 143 severe errors cleared, no new severe errors appeared, and the count of unavailable positions stayed at 752. These counts cover both views.

A separate intervention moved one phone exposure from 19.7 to 20.3 ms after the preceding Mac exposure while holding all other timings fixed. On display ticks, **11 of 32 pairs** had at least one position differing by 100 mm or more in 21.33. **Zero of 32** did in 21.34. This comparison measures sensitivity to timing. We scored absolute position separately. A phone-only update still differed by 216 mm before the following display tick. In this independent suite, 128 additional rapid-reach controls gave the same results on both versions. They check for unintended changes but do not show that the new branch improved those motions.

### Remaining cases

* **Same-direction return.** With a 24 Hz Mac and 15 Hz phone, a 0.25 ms phase change still separates the wrist estimates by 458 mm. The wrist points the same way as the previous elbow, so it cannot use the new reversal check. Bypassing both timing checks at one update reduces the separation to 6 mm. A large absolute error remains even when the runs agree.
* **Just short of extension.** A 12 Hz profile wrist with an 18-pixel bias leaves the observed span about 1.1 mm short of full extension. The wrist can still miss by 950 mm. The rejected bent-arm experiment helped this example but regressed other cases.
* **Bent return without wrist bias.** A separate 20 Hz trial with the profile elbow hidden still showed a 448 mm elbow discrepancy after a 0.6 ms change to the phone clock. Moving only phone exposure 54 reproduced the effect. The tracker paired that exposure with Mac tick 81 on the following phone update.
* **Delayed content.** Shifting the wrist measurement 90 ms into the past left a 198 mm split in the independent timing replay. A delayed measurement and an out-of-order camera delivery are different failure modes.

These checks use simulated landmarks, outlines and camera geometry. They do not validate live detection, fit on a particular person or the exact body position in a photograph. A future check should separate the time between selected exposures from the time a held pose was visible. It should also test the range of possible elbow depths when two camera observations only partly constrain the wrist.

### Controls from previous releases

The 84 wrist-ray cases from 21.33 had identical display traces. The prior [198 overhead timing trials](hatha-v21.34-overhead.csv) gave the same arm measurements on all 1,584 side, link and view combinations. We also compared the 108 previous noise and rate variants with 108 using fresh seeds, plus 144 combinations in which both arms or just one moved. Both releases gave the same endpoint errors in the scored windows. The 144 variants still included 32 missing samples and 55 errors of at least 350 mm. These are checks for regressions in related motions. The separate sleeve fixture exercises the new correction much more often.

## Full regression matrix

The [complete results by test group](hatha-v21.34.csv) cover 20 seeds with 138 courses each. Both versions scored 4,489,056 paired ticks. The same 162 of 2,760 courses failed to enroll. Those contribute zero to the mean course hit rate. Percentiles are averaged over enrolled courses, visibility splits count individual joint opportunities, and maxima cover all scored courses. World hits require absolute error below 100 mm. The triangulated score reconstructs a point from the two rendered projections. The visibility rows use chest-relative error below 100 mm, exclude torso contact from hits, and require a visible overlay. Step error uses the change in chest-relative error, while velocity error includes the movement of the chest.

| Measure | 21.33 | 21.34 |
|---|---:|---:|
| World hits | 75.13945% | 75.13949% |
| Triangulated hits | 84.77049% | 84.77056% |
| When visible in this view, Mac / phone | 86.3507% / 83.5277% | 86.3507% / 83.5277% |
| When visible only in the other view, Mac / phone | 52.3251% / 64.7679% | 52.3251% / 64.7681% |
| When hidden in both, Mac / phone | 32.3819% / 31.8968% | 32.3819% / 31.8968% |
| Missing joints / unlocated world positions | 4,350,305 / 4,849,954 | 4,350,305 / 4,849,954 |
| Detached chains / rib crossings in Mac / phone | 0 / 0 / 0 | 0 / 0 / 0 |
| Mean p95 world error / anchor error, mm | 136.9013 / 43.9918 | 136.9003 / 43.9918 |
| Mean p95 projected error, px | 33.6905 | 33.6902 |
| Mean p95 thorax / hip axis / shoulder axis error, degrees | 6.925 / 6.994 / 10.232 | 6.925 / 6.994 / 10.232 |
| Mean p95 scale error | 11.529% | 11.529% |
| Mean p95 chest-relative step error, mm | 17.54210 | 17.54201 |
| Mean course peak velocity error, m/s | 4.26179 | 4.26150 |
| Peak velocity error, m/s | 13.436 | 13.436 |
| Peak planted ankle step, mm | 348.48 | 348.48 |
| Worst position error, mm | 1502.35 | 1502.35 |
| Longest sustained miss, seconds | 62.40 | 62.40 |

Six course summaries changed. The world hit rate rose in four, stayed the same in one and fell in one. The largest gain was 0.060 percentage points. The largest decline was 0.040 points.

### Replaying every changed course

We replayed all 6 enrolled courses with any difference in their summary. A matching summary elsewhere can still hide a short-lived error. Each full replay had to reproduce its original summary. Wrist truth, visibility and image age had to match between versions.

| Wrists across both views | 21.33 → 21.34 |
|---|---:|
| Located out of 44,928 | 43,324 → 43,324 |
| Under 100 mm | 27,148 → 27,180 |
| At least 400 mm off | 155 → 107 |
| Over 100 mm error step | 340 → 340 |
| Velocity error over 5 m/s | 140 → 140 |
| Forearm direction over 90° off | 12 → 3 |
| At least 400 mm off with image error ≤5 px | 5 → 5 |

The biggest gain was for seed 219203-noise-394529 in `mac-center-phone-sensor26-l-stress` at tick 1073 on the phone. The right wrist error went from 765.9 to 135.6 mm. The largest regression was for seed 7741363-noise-3114929 in `mac-1080-phone-sensor26-r-stress` at tick 1076 on the phone. The left wrist error went from 61.3 to 203.7 mm. Across these replays, 98 wrist observations improved by more than 100 mm and one worsened by more than 100 mm.

In that last case, the left elbow was closer throughout ticks 1068–1077. The phone wrist was closer for the first eight ticks, then farther away by 142 and 88 mm on the last two. The estimates agreed again at 1078. The return at 1076 also had a smaller chest-relative error step, 171 instead of 298 mm. Scoring absolute error and motion separately caught the tradeoff.

### Rib clearance

We compared each reconstructed upper arm and forearm with a proxy for the reference rib cage and subtracted any penetration already present in the reference motion. The raw comparison includes torso placement error. In 21.33 we counted 22,008 positive contacts with 2,124 unavailable and 72.50 mm maximum excess. In 21.34 we counted 21,985 positive contacts with 2,124 unavailable and 72.50 mm maximum excess. These are segment observations. They do not count distinct events or test the complete outer mesh.

The table isolates the 730 changed segment observations. For each threshold it counts new crossings / resolved crossings. Rigid alignment fits the two shoulders and two hips back to the known torso. The last row also allows uniform scaling. These diagnostic transforms never enter the tracker or the absolute scores.

| Comparison | Scored | >0 mm | >5 mm | >10 mm | >25 mm | >50 mm | Worst increase |
|---|---:|---:|---:|---:|---:|---:|---:|
| Absolute | 730 | 0 / 23 | 0 / 32 | 0 / 29 | 3 / 21 | 0 / 0 | 2.2 mm |
| Rigid | 730 | 0 / 8 | 0 / 12 | 0 / 12 | 0 / 12 | 0 / 0 | 0.1 mm |
| Rigid plus scale | 730 | 0 / 4 | 0 / 4 | 0 / 4 | 0 / 4 | 0 / 0 | 0.2 mm |

### Controls

All 119 focused courses completed. World hit rate rose in one course and stayed unchanged in the other 118. The mean course p95 absolute error moved from 204.678 to 204.674 mm.

Test outputs matching 21.33 byte for byte included adjacent, cat, chair, reach, gap, ankles-raw, mobile, timing, extension, reversal, occlusion, phone.

Only two rows in the leg recovery sweep changed. The whole-course hit rate improved by 0.03 percentage points in each, at 8 and 9 ms for seed 214137. Every leg-specific value stayed the same.

On the wrist controls, 3,053 large steps remained in 321,408 reach opportunities and 579 in 107,136 gap opportunities. Both salute motions ran at 17 and 18 ms. All 11 Python tests, the collision checks, ten anatomy plates, five reference fixtures and nine window layouts passed. The signed app and test executable came from the same 252 checked inputs. After those checks, we added a comparison script and enabled fractional leads in the shell wrapper. The final verification covered those scripts and matched every other input and both binaries.
