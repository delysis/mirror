# Mirror 21.23 • Keeping a forward bend through a hip crop

Mirror 21.22 could straighten a horizontal torso in midair while the shoulders stayed in view. Two synthetic transitions exposed the same failure on different Mac lenses. Varying the relative camera timing across 33 phases per transition produced **540 left ankle errors over a meter**. The revised solver eliminated those errors on the same 1,496 located samples. It still lacked an absolute position for 5,764 samples during the crop.

## What changed

In the first case the profile loses its last hip at the image edge. The frontal camera sees the shoulders and eyes, with both hips hidden until tick 1267. A front fit can be live through that gap, yet the shoulder line alone says almost nothing about pitch. The short history expired, the local upright solution took over and the reconstructed pelvis moved the leg to the wrong depth. At tick 1271 the Mac ankle missed by **5.8 pixels and 1,272 mm**. Both numbers describe the same estimate.

A previously measured deep bend can now survive on two independent observations. The eyes stay close to the shoulder row in front, while the near eye projects forward from the shoulder in profile. Both feeds must be fresh, with a single person, in-frame landmarks, a usable frontal baseline and no contradictory hip observation. This evidence can sustain an existing fold. It cannot start one. The older exposure dates the support. After 450 ms the measured pitch fades over 1.5 s toward horizontal, preserving the sign while both views continue to support it. Fresh hip geometry takes precedence. A hard expiry at 1.5 s introduced a false return to vertical during a sustained Tabletop hold. In the 108-course challenge that variant left 1,254 large chest errors, compared with 864 after fading the pitch.

Correcting the torso exposed a second failure in the previous Plank regression. A foreshortened shin may point away with the thigh still nearly vertical. The Mac can now test that flexed solution when the feet are on similar rows during a fold. It must pass link length, direction and knee flexion checks. Near tangency, small pixel errors produce large depth changes. The solver projects the previous knee onto the current ray and increases the new depth's influence with the radial slope. The old extension check remains separate. The tucked heel, short step and partial step controls still run.

## Reacquisition

Each row compares the same displayed tick and the absolute positions in the two independently reconstructed views. The angle is the error of the superior thorax axis. Distances are rounded to mm.

| Case and tick | Camera | Thorax before → after | Left ankle before → after | Ankle pixels before → after |
|---|---|---:|---:|---:|
| 79 at 1271 | Mac | 75.3° → 1.8° | 1,272 → 326 | 5.8 → 33.3 |
| 79 at 1271 | Phone | 79.1° → 5.6° | 1,299 → 324 | 737.8 → 119.9 |
| 103 at 1269 | Mac | 81.5° → 8.7° | 1,568 → 136 | 215.7 → 15.0 |
| 103 at 1269 | Phone | 75.3° → 3.8° | 1,480 → 145 | 780.8 → 43.1 |

The [timing table](hatha-v21.23-reentry.csv) spans ticks 1229–1283 and separately reports 1271–1274. It includes all integer phone leads from 0 to 32 ms, matching world positions, support, time and range across versions. The first case still has a 413 mm maximum left ankle error. Peak left ankle velocity error fell from 5.43 to 3.73 m/s there and from 5.82 to 3.43 m/s in case 103. At the intervening phone submissions and Mac updates combined, the largest available chest error was 12.64°. The Mac retained its axis throughout. The phone lacked a drawable axis for 2,718 of 3,598 updates in case 79 and 2,074 of 3,598 in case 103.

A counterexample branches from the same planted lunge and rises in 850 ms with both hips hidden. The front thorax settled to within 4.1° during ticks 1260–1270. Two consecutive missing, perforated or widened mask frames did not change that result. Across the additional rises the slowest transition briefly missed by 41.23°. Bowing just the head while rising could still mislead this cue.

## Transfer

[All 380 paired courses](hatha-v21.23-cases.csv) retain the scene, noise, course name and results for both versions. These sets reuse the same 39 poses. They vary bodies, clothing, lens geometry, side, pitch, timing, arm use, motion, crop and interruptions. Each accepted run contains 1,872 Mac ticks. Each camera contributes its own errors against Cartesian truth. The table averages each fitted course's 95th percentile. A rejected course contributes zero hits to the absolute joint score.

| Set | Fitted | Thorax angle | Step error, mm | Absolute joints within 100 mm |
|---|---:|---:|---:|---:|
| Earlier varied cameras | 63/80 | 11.22° → 7.73° | 28.75 → 27.80 | 53.308% → 53.343% |
| Earlier crops | 98/120 | 12.55° → 11.38° | 27.25 → 26.97 | 50.302% → 50.313% |
| New challenge | 102/108 | 14.34° → 13.98° | 27.95 → 27.82 | 52.175% → 52.185% |
| Held out after the solver change | 61/72 | 15.38° → 14.88° | 28.13 → 28.08 | 45.248% → 45.256% |

The held-out set crosses four builds, three outfits and two phone sides with platform movement, moving cameras and interruptions. All 11 rejected trials used the ultra-wide lens and reported `closer`. Only one of 12 ultra-wide trials enrolled. The first 108-course challenge excluded that profile. Neither set establishes performance on a physical phone.

| Measure | 108-course challenge | 72 held out |
|---|---:|---:|
| Mac thorax samples over 32° | 1,543 → 704 | 584 → 471 |
| Phone thorax samples over 32° | 248 → 160 | 97 → 79 |
| Mac missing joint samples | 199,566 → 199,331 | 93,170 → 93,124 |
| Phone missing joint samples | 204,356 → 204,356 | 95,168 → 95,167 |
| No absolute position, both views combined | 457,246 → 457,246 | 209,710 → 209,708 |
| Leg direction errors over 90°, including intermediate updates | 6,527 → 5,584 | 4,072 → 3,972 |
| Joint velocity errors over 5 m/s | 1,730 → 1,724 | 1,354 → 1,352 |
| Planted foot steps over 100 mm | 1,812 → 1,812 | 998 → 998 |

Mean per-course 95th percentile chest anchor error stayed at 57.66 mm and 60.65 mm respectively. Scale errors stayed at 18.42% and 18.08%. When neither camera detected a joint in the held-out set, the within-100-mm rate went from 32.01% to 32.13% on Mac and 27.07% to 27.07% on the phone. The earlier varied set lost absolute positions for 26 samples and gained four. In the earlier crop set four leg samples newly exceeded 90° despite fewer large errors overall.

No scored course in these four sets had a detached link or triggered the renderer's rib crossing test. The independent arm-segment check still found excess penetration into simplified torso volumes. The worst Mac and phone values remained 97.5 and 92.6 mm on the challenge, 98.9 and 118.5 mm held out. Four segment peaks increased by up to 2.4 mm. This audit subtracts penetration already present in the simulated pose. Even the folded mannequin can intersect itself. The tests supply synthetic joint identities, camera calibration and generated outlines, without live pose detection.

## Wider checks

The [standard matrix](hatha-v21.23.csv) compares 2,760 courses per build over the same 20 configurations. The same 162 scans were rejected. The other 2,598 yielded 4,489,056 display ticks. Only ten course summaries changed. Mean within-100-mm accuracy went from 75.02027% to 75.02087%. Missing joints fell by 231 and absolute coverage stayed fixed. No course lost overall joint accuracy at report precision. One lost torso accuracy, from 58.65% to 58.39%. Two had larger peak planted-foot steps, the worse increase from 146.85 to 166.59 mm.

The release check included 82 targeted runs, 1,122 timing trials across six existing suites, wrist and ankle checks, 11 Python tests, the limb audit self-test, all ten anatomy views, five stored fixtures and nine layouts. The timing, reversal, occlusion and phone carry CSVs matched 21.22 exactly. The recovery suite changed 33 rows and the extension suite changed 66. All assertions passed.

The 380-course comparison kept the 21.22 replay harness on both sides so each course covered the same exposures. The 21.23 test executable adds shorter windows and the rise control. Full frame exports matched byte for byte on seven cross-checks and both trigger replays. All tests used synthetic inputs or existing fixtures. The package was signed locally and remained closed.

## Unresolved cases

In challenge 21 the ankle appears again after 62 missing ticks. The recovered thigh points over 145° away from truth even though the shin is within 12°. Phone ankle error exceeds a meter for 14 consecutive ticks. In case 96 the new torso path makes a cropped wrist choose the wrong depth during Downward Dog. The maximum Mac regression is 427 mm at tick 792, while the image misses by less than two pixels. The problem reproduced with phone leads of 16 and 17 ms. A trial change to bias flexion recovered those two timings but introduced a 238 mm regression during Half Lift. That change is excluded from this build.

Across 33 timings and ticks 760–860 of case 96, all 6,666 left wrist positions could be scored. Errors above 400 mm went from zero to 146. A second experiment required supporting depth evidence from the opposite wrist. It removed all 146 errors on this motion but increased instantaneous velocity error by up to 2.57 m/s in the broader challenge. We also rotated one bent arm about the upper arm by 25° or 55° on each side, alongside an unchanged control, at four camera timings. Moving the other arm by 25° brought the 678 mm peak back at both affected timings. This experiment stays out of the release. The next test should require independent arm motion without sacrificing temporal continuity.

## Replay

Run from the project root on the Apple silicon development setup. The first two commands exercise the new assertions, including a simulated rise in the first case. The third exercises the older tucked-knee checks. The last two isolate the remaining failures.

```sh
MIRROR_HATHA_NOISE_SEED=96974832 scripts/test-hatha.sh build/tests 1367111277 mac-center-phone-crop-r-field-lead-9
MIRROR_HATHA_NOISE_SEED=668150806 scripts/test-hatha.sh build/tests 4168267070 mac-1080-phone-crop-r-field-lead-17
MIRROR_HATHA_NOISE_SEED=174236390 scripts/test-hatha.sh build/tests 4050290423 mac-center-phone-crop-r-field-lead-8
MIRROR_HATHA_NOISE_SEED=91399041 scripts/test-hatha.sh build/tests 821510296 mac-center-phone-crop-r-field-lead-10
MIRROR_HATHA_NOISE_SEED=1675192644 scripts/test-hatha.sh build/tests 2145684592 mac-center-phone-crop-l-field-lead-16
```

To cover every timing for the two triggers, substitute each integer from 0 through 32 after `-lead-`. For other entries use the exact `scene`, `noise` and `course` from the cases table. The table uses the mean of rounded per-course rates. Counts from the raw exports can differ slightly after rounding.
