# Mirror 21.22 • When a leg points along the camera ray

At tick 1344 in Low Cobra, the Mac drew the left ankle **0.68 pixels** from the target in both builds. Its reconstructed position was **1,690 mm** off in 21.21 and **8 mm** off in 21.22. In the phone view the error fell from 1,729 to 210 mm, or from 845 to 64 pixels. The phone still shows a substantial miss. The similar Mac images illustrate why we check both views and absolute 3D position.

## Where the depth went wrong

**An ankle without a knee.** At the default 8 ms lead, the Mac ankle returned at 1312 and the hip at 1328. Neither knee was available. The local ankle inherited hip depth. At 16.2% of leg length, this estimate just cleared the solver's 16% reach threshold. The resulting deep fold put the knee on the wrong side. Subsequent motion limits carried the error forward.

On first acquisition, Mirror now checks both full-length intersections of the ankle ray with the sphere around the hip. Extension away from the chest needs a short local estimate, an axis close to the ray, little sideways deviation, and recent calibrated views. The other view must crop that endpoint, keep the opposite one comfortably inside, and still include the midpoint toward the cropped endpoint. The existing test against a foot pointing inward runs first. A failed lens projection supplies no crop evidence to this test. The midpoint check rules out some tucked heels. There are still many intermediate bends consistent with one pixel.

**A knee and ankle without a frontal hip.** Earlier in Plank, the right thigh first appeared about 88 mm long in a fit expecting 484 mm. Only the Mac had a usable projection. A short shin image is compatible with either an extended leg or a real lunge. When restarting, Mirror requires both a collapsed thigh and a second ankle on a similar image row. Once tracked, the prior ankle must already lie well behind the hip. The solver tests the farther intersection along each measured ray, rejects a reversal or excessive knee bend, then applies both rotation and total travel limits in camera coordinates. This keeps an inferred change in pelvis pitch from adding another leg swing. The other ankle only corroborates the restart. It never supplies the new leg's position.

All thresholds are empirical. These decisions use the current landmarks, camera calibrations, body fit and limited history. The Swift tracker has no access to the synthetic motion, timing labels, expected joint positions or test identifiers.

## Timing and opposing motions

The [timing table](hatha-v21.22-timing.csv) uses phone leads of 0 through 32 ms in 1 ms steps, with the two views scored at each display tick. Each number below is the largest available ankle error in the interval across all leads. Missing positions count separately. The wider intervals in the CSV overlap these windows.

| Motion and ticks | Mac peak mm | Phone peak mm | Missing in both views combined, each build | Peak ankle velocity error, m/s |
| --- | ---: | ---: | ---: | ---: |
| Plank, right 1269–1314 | 1,242 → 377 | 1,312 → 410 | 2 / 3,036 | 5.15 → 4.45 |
| Low Cobra, left 1328–1353 | 1,693 → 81 | 1,731 → 250 | 30 / 1,716 | 3.97 → 1.05 |
| Earlier return, left 568–583 | 1,487 → 119 | 1,498 → 189 | 0 / 1,056 | 2.84 → 0.86 |

The first two rows use scene 4050290423 with noise 174236390, a tall moving body, and the phone 100° to the right. The third uses scene 3630361793 with noise 2637904321, loose clothes, a different Mac lens and 96° separation. The first scene came from the previous build's fresh trial. The second was found during development in case 54 of the varied set.

In the two left-leg returns, all 33 timings also check every intermediate phone exposure from 1329–1353 and 568–583. The maximum link errors were 49.36° and 31.62°, with peak ankle step errors of 34.77 and 24.95 mm. The missing samples occur at 1269 for the 18 ms lead and 1328 for leads 18–32 ms. They count in the wider score. The Plank display check starts at 1270. The first tick of each scored window has no within-window velocity pair.

Four synthetic controls run at the original timing. They keep the calibrated body, cameras, and continuing pose history.

- Rotate the left shin by 45° while keeping its length fixed. An experimental crop check reduced peak ankle error from 1,581 to 250 mm.
- Replace Low Cobra with Tabletop and tuck the heel. Testing only the two endpoints increased peak ankle error from 321 to 607 mm. Requiring the midpoint in frame restored 321 mm in the experiment.
- Shorten the right step from 1,012 to 325 mm and let its knee and ankle reappear at 1275. This guards against straightening a genuinely flexed knee.
- Use a 680 mm step and an earlier return at 1269. Without checking the opposite foot, the solver improved the first few frames but kept the knee over 600 mm off late in the transition. The test checks recovery from 1285 through 1296. The earlier transition still has large errors.

A separate sweep at 680 and 1,012 mm varied six timings and five additional noise seeds, for 22 replays. The shorter step had 685 right-knee or ankle errors over 400 mm in 21.21. Choosing the far roots alone raised that count to 869. The opposite-foot test restored 685. At full extension, the count fell from 429 to 137. Each step had eight missing positions among 1,232 expected positions in every variant. With five other noise seeds the single-lens correction never fired. That limits how far the improvement generalizes.

## Two adversarial sets

The [per-case schedule](hatha-v21.22-cases.csv) preserves scene, noise, device pairing, lead, rejected scans and matched measurements. The [aggregate data](hatha-v21.22-challenge.csv) cover both knees and ankles on both views, including hidden joints, at 1,872 ticks per accepted trial. Each count is a sample, so a sustained error counts repeatedly. A flip means an estimated link points more than 90° away from its expected direction. A velocity event is an error over 5 m/s. The planted-foot test counts jumps over 100 mm.

| Set | Accepted scans | Located estimates | Errors over 1 m | Flips | Velocity events | Planted jumps |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Varied | 63 / 80 | 820,544 → 820,620 | 718 → 50 | 4,063 → 2,578 | 202 → 198 | 295 → 295 |
| Cropped phone | 98 / 120 | 1,180,356 → 1,180,356 | 285 → 104 | 5,567 → 5,351 | 56 → 56 | 344 → 344 |

The longest run of errors over one meter fell from 31 to 6 ticks and from 34 to 18 ticks. Missing samples break these runs. The CSV also gives the longest run including misses and errors of at least 400 mm. No located sample disappeared. In the varied set the largest increase in position error was 9.05 mm. Individual velocity errors could still increase by 2.27 m/s. The share within 100 mm across all attempted trials, counting rejected scans as misses, rose only from 37.93% to 37.98% and stayed at 29.39% to two decimals. Only 12 varied cases and two crop cases changed by more than half a millimeter or gained a position.

Both versions used the 21.21 measurement harness for these two sets so intermediate exposure windows stayed identical. World positions, exposure timing, and input support were matched before comparison. The current test executable separately runs the new assertions. Full leg and angle counts include independent views of the same physical movement. The camera and noise schedules vary, but the 39-pose sequence repeats. The trials supply synthetic landmarks and masks. They leave live detector accuracy unmeasured.

## Wider checks

The [20 matched schedules](hatha-v21.22.csv) contain 2,760 trials in each build. Fifteen schedules repeat previous tests. One contains the original Low Cobra failure, two were used during development and two were held out (scene/noise pairs 1428007680/2433281241 and 1230529937/800460845). These schedules repeat controls and reuse the same motions across different conditions.

Both builds rejected the same 162 scans and scored 4,489,056 paired ticks. The mean fraction of expected joints within 100 mm, with rejected scans scored as zero, rose from **75.02013% to 75.02027%**. Only two saved course summaries changed. In the original failure course, the worst joint error fell from 1,729 to 855 mm. In scene 2317029 with noise 8930145 on `mac-720-phone-sensor-r-field` it fell from 984 to 828 mm. The two held-out schedules were unchanged at 75.57457%.

- In 21.22 the Mac and phone scored 86.17% and 83.46% within 100 mm when the local camera had observed the joint in the last 100 ms. With only partner evidence the scores fell to 52.30% and 64.19%. With neither they fell to 32.35% and 31.89%. Both builds recorded 4,351,348 missing joints and 4,850,766 samples without world positions. The latter includes missing joints.
- Each course retained the same torso score, fit status, focal parameters and 95th percentile errors for scale, position and body axes. Across accepted trials these percentiles averaged 11.529% for scale, 43.99 mm for the anchor, 6.93° for the thorax, 6.99° for the hip axis and 10.23° for the shoulder axis. Mean 95th percentile step error fell from 17.64667 to 17.64603 mm. The largest planted step (348.48 mm) and velocity error (13.44 m/s) remain problematic.
- There were zero detached chains or internal rib crossings in the matrix. Independently, `scripts/audit-limbs.py` compared arm segments against the known body's torso in all 161 accepted adversarial trials. Peak penetration beyond the reference arm reached 80.70 / 87.10 mm in the varied set and 92.47 / 87.60 mm in the cropped set (Mac / phone). These figures exclude 36,568 of 471,744 and 102,843 of 733,824 missing segment samples per view, respectively. The pelvis and arm penetration measurements matched across versions. An internally consistent arm can still intersect the true torso. Both checks approximate anatomy with line segments and volumes.

Validation included 79 named adversarial cases, 11 Python unit tests, the limb audit self-test, both ankle and wrist controls, 264 reversal, 198 occlusion and 396 phone timing runs, 99 leg timing and 99 recovery runs and 66 extension runs. The ankle, moving camera, wrist reach and gap, reversal, occlusion, original leg timing and phone timing CSVs matched 21.21 byte for byte. All ten render plates, five camera fixtures and nine layouts passed. The run checked 250 input hashes. The ad hoc signed 21.22 executable has SHA-256 `455c9d750baedcd61ab41bd8d3d1d124dbea3930eb36bd8b5e34c9650feb8d74`. No cameras were used.

## Remaining failures

**Varied case 79, Right Lunge.** Both hips disappear and the side view loses its shoulder-to-hip measurement at tick 1230. The solver retains a previous bend but stops applying it during this gap. The Mac thorax error grows from 7° at tick 1230 to 80° at 1241. When the phone recovers at 1271 the hip, knee and ankle are 614, 1,280 and 1,299 mm off. The thigh points the wrong way while the shin direction is close.

Holding the bend for 0.65 s lowered the course's 95th percentile thorax error from 24.99° to 8.98° and left the 1,299 mm peak intact. A 1.6 s hold reduced the error at that tick to 451 mm. Across 80 cases it added 193 newly flipped samples, lost 26 previously located positions and increased one right ankle error by 780 mm (Mac, case 0, tick 1298). Neither change shipped. A better test would distinguish loss of hip evidence from an actual return to upright using current observations.

**Cropped case 69.** At 440 the phone sees the knee and supplies the torso origin. Only the Mac sees the right ankle and there is no previous ankle. The knee is within 85 mm but the shin starts on the wrong depth solution. The ankle disappears at 449. At tick 462 the phone reconstruction misses it by 1,290 mm. Preferring flexion when the alternative would require hyperextension reduced the course peak to 636 mm. Across the 120 cropped trials, 131 estimates worsened by over 100 mm. The largest loss was 283 mm at tick 901 in case 36. This change also stayed out. The next check can use the original Mac ray with the known hip position when a shoulder is missing.

## Reproduction

From the project root, the first two commands replay the original and transfer failures. The timing audit tests all 33 leads on both courses. The last two commands reproduce the remaining failures above.

```sh
MIRROR_HATHA_NOISE_SEED=174236390 scripts/test-hatha.sh build/tests 4050290423 mac-center-phone-crop-r-field
MIRROR_HATHA_NOISE_SEED=2637904321 scripts/test-hatha.sh build/tests 3630361793 mac-1080-phone-crop-r-field-lead-23
python3 scripts/audit-leg-phase.py build/tests/check --extension
MIRROR_HATHA_NOISE_SEED=96974832 scripts/test-hatha.sh build/tests 1367111277 mac-center-phone-crop-r-field-lead-9
MIRROR_HATHA_NOISE_SEED=3361861372 scripts/test-hatha.sh build/tests 1786199441 mac-1080-phone-crop-r-field-lead-14
```
