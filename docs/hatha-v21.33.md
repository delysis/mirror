# Mirror 21.33 · Finding the wrist as a raised arm comes down

A hand can look close to the correct place in one view while following the wrong side of the shoulder in 3D. The largest errors in this round started as the profile camera lost the elbow but could still see the hand. A small disagreement between the two wrist observations could veto the correct elbow depth for most of the descent.

Across 84 timing trials, the worst wrist miss during the descent and recovery fell from **960 to 245 mm**. Of 125,664 arm link observations, 4,449 were more than 90° off in 21.32. None were in 21.33. These are repeated observations of one movement. In the full matrix the mean hit rate barely changed. Stale observations, incorrect wrist assignments and body scale still cause large errors.

## What the tracker uses

The Mac can see two possible points on the elbow ray at the fitted upper arm length. Each candidate must be able to reach the Mac wrist ray. This check compares the shortest distance to the ray with the forearm length. It works even if the wrist is much closer to the camera than the torso.

The earlier profile check chose the single point on the Mac wrist ray closest to the phone wrist ray. With different exposure times, noise or differences in camera pitch, the rays can miss. That point can be a poor estimate of hand depth. In the tracker’s shoulder-relative coordinates in the 12 Hz replay, the rays missed by about 80 mm. One elbow could reach the Mac wrist ray, the other was 18 mm short. The better elbow missed the estimated wrist by 28 mm against a 15 mm allowance. Moving the wrist about 30 mm along the same Mac ray would have made that elbow feasible.

We retained the existing test when the closest point works. When it fails, Mirror now checks a short segment along the Mac ray. The distance to the phone ray at offset *t* is √(gap² + t² sin² θ), where θ is the angle between the rays. We allow |t sin θ| up to half the gap. That increases the allowed distance to the phone ray by at most 11.81%. This fraction is an engineering choice. It accounts for disagreement between observations without treating a highly uncertain profile as precise depth.

The proposed elbow has to reach that segment within the existing length uncertainty, and the competing elbow has to fail. The shortest distance comes from the perpendicular projection clipped to the segment. The longest comes from the farther endpoint. Testing both limits rules out a forearm that would have to stretch or shrink. The new path also requires the proposed elbow to reach the simultaneous Mac wrist ray within 4% of forearm length. The old time limit of 50 ms, gap below half a forearm, ray separation, arm direction and side-label checks still apply. The tracker receives the measured rays and times. The expected pose and test identity stay in the test harness.

## Four regression cases and nearby timings

We repeated the same two-camera movement at three phone rates over the integer leads accepted by the replay tool, from 0 to 32 ms at 12 and 25 Hz and from 0 to 16 ms at 60 Hz. We included one extra 24 Hz case. These 84 trials share the same body and trajectory. Timing variants test sensitivity. They do not represent 84 different people. Each release checker reproduced the display traces and course summaries from its instrumented counterpart byte for byte. All rows for joints other than elbows and wrists matched between releases.

For ticks 1040–1138 we also scored every camera submission, including intermediate phone updates. Each number below is the maximum across both views. Position, projection and step refer to the right wrist. Angle is the right forearm error. Each pair reads 21.32 → 21.33.

| Phone | Lead, ms | Peak mm | Peak px | Peak degrees | Over 90° | Peak residual step, mm |
|---|---|---:|---:|---:|---:|---:|
| 12 Hz | 6 | 949.5 → 190.6 | 308.5 → 54.8 | 164.8 → 26.7 | 34 → 0 | 258.5 → 195.1 |
| 25 Hz | 31 | 947.4 → 160.0 | 310.3 → 51.4 | 156.2 → 25.9 | 52 → 0 | 117.5 → 101.5 |
| 60 Hz | 1 | 931.8 → 178.8 | 306.7 → 58.7 | 156.2 → 29.5 | 82 → 0 | 100.5 → 142.8 |
| 24 Hz | 9 | 260.0 → 177.7 | 87.0 → 57.3 | 27.3 → 24.4 | 0 → 0 | 174.2 → 78.1 |
| 12 Hz | 0–32 | 960.2 → 245.2 | 313.3 → 82.5 | 165.0 → 27.9 | 368 → 0 | 260.2 → 246.5 |
| 25 Hz | 0–32 | 947.4 → 195.1 | 310.3 → 68.1 | 156.6 → 28.3 | 247 → 0 | 183.5 → 127.9 |
| 60 Hz | 0–16 | 940.9 → 192.1 | 309.5 → 63.4 | 159.6 → 33.3 | 1082 → 0 | 132.5 → 144.0 |

All four arm links remained present and projectable on both sides of this comparison. A fast correction can improve placement while increasing a single step. The 60 Hz case shows that tradeoff. The [two full lower-rate sweeps](hatha-v21.33-offsets.csv) list individual results at display ticks 1040–1088. The [earlier overhead controls](hatha-v21.33-overhead.csv) cover 198 timing trials at 15, 20 and 30 Hz in two other test settings.

## Sensitivity beyond the reproducer

These rows count world positions on display ticks for both elbows and wrists in each view. A hit requires less than 100 mm of error. Severe errors start at 350 mm. A step counts when the error vector changes by over 100 mm. Velocity error counts above 5 m/s. All figures are counts of observations, so a long failure can contribute many times.

| Test and tick range | Positions | Hits | Severe | Steps | Velocity | Missing |
|---|---:|---:|---:|---:|---:|---:|
| 66 leads · 1010–1039 | 15,840 | 11,678 → 11,678 | 0 → 0 | 0 → 0 | 0 → 0 | 0 → 0 |
| 66 leads · 1040–1088 | 25,872 | 17,524 → 18,611 | 1,302 → 0 | 685 → 597 | 144 → 45 | 0 → 0 |
| 66 leads · 1089–1138 | 26,400 | 21,124 → 20,161 | 52 → 0 | 156 → 94 | 42 → 6 | 0 → 0 |
| 108 repeated · 1010–1039 | 25,920 | 18,841 → 18,854 | 0 → 0 | 24 → 26 | 10 → 10 | 0 → 0 |
| 108 repeated · 1040–1088 | 42,336 | 32,054 → 32,490 | 435 → 71 | 473 → 433 | 74 → 64 | 0 → 0 |
| 108 repeated · 1089–1138 | 43,200 | 34,795 → 34,693 | 40 → 0 | 82 → 76 | 0 → 0 | 0 → 0 |
| 108 new · 1010–1039 | 25,920 | 18,772 → 18,812 | 0 → 0 | 38 → 38 | 20 → 20 | 0 → 0 |
| 108 new · 1040–1088 | 42,336 | 32,126 → 32,460 | 265 → 12 | 463 → 429 | 42 → 36 | 0 → 0 |
| 108 new · 1089–1138 | 43,200 | 34,693 → 34,593 | 15 → 0 | 82 → 78 | 8 → 8 | 0 → 0 |
| 144 arm variants · 1040–1088 | 56,448 | 37,763 → 37,784 | 56 → 55 | 501 → 489 | 80 → 76 | 32 → 32 |

The repeated and new sets each use six noise streams at 12, 15, 20, 24, 25 and 60 Hz, with three leads per setting. The 144 arm variants use twelve other streams, four leads and three motions at 15 Hz. Both arms move together or one arm stays low. The sets overlap in motion and some timings, so adding them would overstate coverage.

### What the averages hide

The 66-lead panel gains 1,087 hits during the movement and loses 963 in the following 50 ticks. All of that later loss is on the right side, 645 at the elbow and 318 at the wrist. At 12 Hz, lead 13 ms, the Mac elbow at tick 1092 went from 4.4 to 183.0 mm of error. In exchange, the later interval has zero remaining severe errors and 62 fewer large steps. The new 108 trials also lose 100 hits after the descent, despite gaining 334 during it. Preserving the correct depth sign should be followed by a check for delayed settling.

In a mixed 162-setting development panel, the descent had 1,799 severe errors before and 73 after. A larger fixed tolerance around the closest wrist point left 199. Omitting the tighter Mac test left only 43 here, but caused major errors on independent bends. This panel includes the cases used to design the change. It still misses the right wrist by 627 mm at 12 Hz, lead 14 ms, noise 3095406208, tick 1072, unchanged from 21.32.

The every-submission clock also highlights a limitation of the velocity metric. Across the 84 trials there are 1,184 link pairs at tied timestamps per release. We keep their steps and omit division by zero. Both versions also have a 69.92 mm step between timestamps about 3.8 microseconds apart in the 25 Hz, 20 ms case, tick 1077. Its enormous numerical derivative measures a correction between nearly coincident submissions. The velocity counts in the table use the regular display interval instead.

## Independent checks

Three separate test harnesses challenged the change. A camera submission, a tick shown on the Mac and a later reconstruction of that tick have different timing. The counts below use submissions unless a row specifies display ticks. They include both views. Consecutive samples from a single movement are correlated.

### Should an ambiguous wrist decide the elbow?

A preliminary version checked both shells without requiring the tighter Mac fit. In a new bend the suggested elbow fell inside the allowed reach by just 0.14 mm. It improved that frame, then left the arm just short of a separate recovery threshold on the following update. The resulting wrist miss exceeded 840 mm. The preliminary version also introduced 394 severe observations across 96 transfer trials. The extra Mac check prevents that decision. A profile disagreement alone cannot outweigh poor reach in the simultaneous image.

| Bend trials | Net change in hits | Severe fixed / introduced | Steps ≥200 mm fixed / introduced |
|---|---:|---:|---:|
| 96 repeat trials | +460 | 186 / 0 | 2 / 0 |
| 112 new trials | +573 | 640 / 0 | 2 / 10 |
| 18 adjacent timings | +1,207 | 1,108 / 0 | 16 / 0 |

The 96 repeat trials and 112 new trials retained 560 and 1,322 missing wrist outputs respectively. The new trials expose a remaining problem. With a misidentified phone wrist, moving the true wrist 1.6 mm coincided with a 238 mm change in the error vector. A different case with a 93 ms delay jumped while the arm was stationary. Some fast changes are useful corrections, but those two are visible regressions. The adjacent timings test nearby leads of 13–19 ms on both sides of 16 ms, excluding the known case. They share the original trajectory.

### Hidden wrists and body proportions

In 40 separate 24-second trials with planted feet, 84 of 371,712 arm position samples changed. All 84 moved closer to truth. World hits increased from 281,819 to 281,838. Steps of at least 100 mm decreased from 4,142 to 4,126, with 18 corrected and two introduced. On the Mac display they decreased from 3,088 to 3,076. At one display tick a wrist moved from 212 to 75 mm of position error while its error step grew from 83 to 132 mm. Both releases lacked 3,186 arm outputs in this panel.

Two other failures survived the change. Crossing a separate 20 ms cutoff by a quarter of a millisecond produced a 340 mm difference between elbow estimates. When both calls accepted the supported straight arm, their outputs differed by 0.11 mm and missed by about 47 mm. When both calls rejected it they agreed within a millimetre but missed by about 363 mm. This is why smoothness alone cannot establish accuracy.

On a broad-shouldered body, the median Mac scale was 1.272 times the reference and the phone scale was 1.295 times. The initial scale used 390.4 mm of shoulder spacing against a 320 mm nominal span. The ratio was already around 1.215 before clothing increased it to 1.284 in the personal fit. Changing only the outfit to fitted left it near 1.217. Distinguishing body width from distance needs independent evidence.

### Same exposures, different arrivals

The delivery-order experiment compares 41 distinct observation streams in four delivery schedules, with 4,091,136 arm endpoint observations per solver. Two additional streams repeated inputs where the intended perturbation had no effect. At receipt, errors of 350 mm or more fell from 6,893 to 3,410 and link errors over 90° from 3,204 to 610. Missing observations stayed at 16,544. The biggest individual loss was 171 mm at the elbow after the descent.

Across delivery schedules, opposite link directions at matched timestamps fell from 76 to zero in the unmodified 12 and 25 Hz cases. Including deliberately stale wrists, the total rose from 234 to 368. The change can fix a wrist with immediate delivery but still miss the same wrist by 936 mm with a stale measurement and alternating delays. At retrospective Mac ticks one stale-wrist sample also crossed the 350 mm threshold. That crossing was absent in the receipt count.

In one bend, the true camera geometry put the wrist rays 2.48 mm apart. The tracker placed them 96.25 mm apart in its shoulder-relative coordinates. That difference points to a registration problem. In the wrong-wrist example the true rays were already over 180 mm apart. Treating these as the same failure risks letting an unrelated hand pull the elbow across the body.

Another 20 delivery schedules with vertical wrist perturbations produced 484,160 endpoint samples. Severe errors fell from 1,551 to 114. The case with 18 pixels of vertical bias at 12 Hz still missed by 944 mm. The solver failed before reaching the new test. In a separate stale-wrist example a single correction moved the arm toward the right depth, but the motion limit prevented it from crossing the shoulder plane in that update. The same phone observation then participated in the following decision and the correction was lost.

The order experiment verified the shipping branch directly on 30 primary and seven vertical cases. The rest used the identical path of the preliminary solver after checking every new decision against the tighter condition. The two other independent experiments replayed the final source directly.

### Why keep the tighter Mac check?

A smooth alternative reduced the allowable wrist shift as the Mac reach margin ran out. It left 43 severe observations in the 162 development trials and preserved the earlier bend corrections. It also caused a roughly 211 mm jump when a nearly stationary arm moved less than 2 mm. In 16 nearby timings with an incorrect wrist, it introduced 31 severe observations relative to the chosen version. The 16 matched controls were unchanged. These repeats measure timing sensitivity within one movement.

## Full regression matrix

The [complete results by test group](hatha-v21.33.csv) cover 20 seeds with 138 courses each. Both versions scored 4,489,056 paired ticks. The same 162 of 2,760 courses failed to enroll. Those contribute zero to the mean course hit rate. Percentiles are averaged over enrolled courses, visibility splits count individual joint opportunities, and maxima cover all scored courses. World hits require absolute error below 100 mm. The triangulated score reconstructs a point from the two rendered projections. The visibility rows use chest-relative error below 100 mm, exclude torso contact from hits, and require a visible overlay. Step error uses the change in chest-relative error, while velocity error includes the movement of the chest.

| Measure | 21.32 | 21.33 |
|---|---:|---:|
| World hits | 75.13883% | 75.13945% |
| Triangulated hits | 84.76988% | 84.77049% |
| When visible in this view, Mac / phone | 86.3496% / 83.5275% | 86.3507% / 83.5277% |
| When visible only in the other view, Mac / phone | 52.3251% / 64.7663% | 52.3251% / 64.7679% |
| When hidden in both, Mac / phone | 32.3819% / 31.8968% | 32.3819% / 31.8968% |
| Missing joints / unlocated world positions | 4,350,305 / 4,849,954 | 4,350,305 / 4,849,954 |
| Detached chains / rib crossings in Mac / phone | 0 / 0 / 0 | 0 / 0 / 0 |
| Mean p95 world error / anchor error, mm | 136.9107 / 43.9918 | 136.9013 / 43.9918 |
| Mean p95 projected error, px | 33.6918 | 33.6905 |
| Mean p95 thorax / hip axis / shoulder axis error, degrees | 6.925 / 6.994 / 10.232 | 6.925 / 6.994 / 10.232 |
| Mean p95 scale error | 11.529% | 11.529% |
| Mean p95 chest-relative step error, mm | 17.54295 | 17.54210 |
| Mean course peak velocity error, m/s | 4.26289 | 4.26179 |
| Peak velocity error, m/s | 13.436 | 13.436 |
| Peak planted ankle step, mm | 348.48 | 348.48 |
| Worst position error, mm | 1502.35 | 1502.35 |
| Longest sustained miss, seconds | 62.40 | 62.40 |

Only 24 course summaries changed. The world hit rate rose in 23 and stayed the same in one. The largest gain was 0.380 percentage points.

### Replaying every changed course

We replayed all 24 enrolled courses with any difference in their summary. A matching summary elsewhere can still hide a short-lived error. Each full replay had to reproduce its original summary. Wrist truth, visibility and image age had to match between versions.

| Wrists across both views | 21.32 → 21.33 |
|---|---:|
| Located out of 179,712 | 172,180 → 172,180 |
| Under 100 mm | 111,028 → 111,248 |
| At least 400 mm off | 483 → 394 |
| Over 100 mm error step | 1,385 → 1,326 |
| Velocity error over 5 m/s | 270 → 256 |
| Forearm direction over 90° off | 352 → 344 |
| At least 400 mm off with image error ≤5 px | 157 → 147 |

The biggest gain was for seed 213719-noise-881609 in `mac-1080-phone-main26-r-field` at 345 on the Mac. The left wrist error went from 655.6 to 40.2 mm. The largest regression was for seed 213719-noise-881609 in `mac-center-phone-main26-l-stress` at 260 on the Mac. The right wrist error went from 62.9 to 150.1 mm. Across these replays, 393 wrist observations improved by more than 100 mm. None worsened by that much.

### Rib clearance

We compared each reconstructed upper arm and forearm with a proxy for the reference rib cage and subtracted any penetration already present in the reference motion. The raw comparison includes torso placement error. This stricter reference comparison can flag contact even when the arm clears the tracker’s own rib cage in the full matrix. In 21.32 we counted 52,446 positive contacts with 12,530 unavailable and 91.93 mm maximum excess. In 21.33 we counted 52,427 positive contacts with 12,530 unavailable and 91.93 mm maximum excess. These are segment observations. They do not count distinct events or test the complete outer mesh.

The table isolates the 3,032 changed segment observations. For each threshold it counts new crossings / resolved crossings. Rigid alignment fits the two shoulders and two hips back to the known torso. The last row also allows uniform scaling. These diagnostic transforms never enter the tracker or the absolute scores.

| Comparison | Scored | >0 mm | >5 mm | >10 mm | >25 mm | >50 mm | Worst increase |
|---|---:|---:|---:|---:|---:|---:|---:|
| Absolute | 3,032 | 5 / 24 | 4 / 31 | 2 / 28 | 0 / 25 | 0 / 0 | 4.6 mm |
| Rigid | 3,032 | 6 / 4 | 4 / 0 | 6 / 4 | 0 / 8 | 0 / 0 | 12.0 mm |
| Rigid plus scale | 3,032 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 | 0.0 mm |

### Controls

All 119 focused courses completed. The world hit rate rose in one and stayed unchanged in 118. The mean course p95 absolute error moved from 204.683 to 204.678 mm.

The 13 control sets for wrist reach and gaps, ankles, motion timing, occlusion, phone depth, Cat and Chair matched 21.32 byte for byte.

On the wrist controls, 3,053 large steps remained in 321,408 reach opportunities and 579 in 107,136 gap opportunities. Both salute motions ran at 17 and 18 ms. All 11 Python tests, the collision checks, ten anatomy plates, five reference fixtures and nine window layouts passed. The signed app and test binary used the same 252 checked inputs.

An out-of-space error interrupted part of the first run. We shared identical archived test inputs with copy-on-write clones and repeated the affected matrix group, focused controls and interrupted comparisons. Only completed results appear here.

## Reproducing the failures

Use a compiled combined checker on macOS. Run the same command on 21.32 and 21.33 in separate folders. The 21.32 checker exports the display traces for these inputs. The new checker also reports the intervening phone updates.

```sh
out=build/verify2133
MIRROR_BUILD_ONLY=1 scripts/test-render.sh build/tests/fixtures "$out"
while read -r noise hz lead; do
    dir="$out/wrist-$noise-$hz-$lead"
    mkdir -p "$dir"
    MIRROR_HATHA_NOISE_SEED="$noise" "$out/check" --hatha "$dir" 0 1 2317029 \
        "mac-center-phone-sensor26-l-field-fps-$hz-lead-$lead"
done <<'CASES'
3146498491 12 6
2169045706 25 31
3095406208 60 1
2169045706 24 9
CASES
```

The unfiltered 2317029 matrix with noise seed 8930145 also runs all four checks. Each probe draws its own stream, outside the normal 138-course results. Check both wrists and elbows on ticks 1040–1138, including the 50 ticks after the descent. Each view must locate both arm chains at every update. The gates cover position, projected error, direction, step and display velocity error.

These synthetic tests start from landmarks. They do not establish camera detection quality or verify the result on a wearer. Image overlap and shared tracker errors remain possible in both views.
