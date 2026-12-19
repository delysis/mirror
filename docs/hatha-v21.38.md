# Mirror 21.38 • Wrist depth and identity

During a simulated forward fold, a barely supported wrist could pull the entire forearm toward the chest. The worst wrist error fell from **397 to 133 mm** in this window. A separate test swapped the two wrist labels during a reach toward the Mac. The worst error during the swap fell from **543 to 174 mm**. A subsequent loss of tracking remains visible in the scores.

These are camera-free comparisons with 21.37 (`d17604b`). All distances refer to the simulated body. The two views share a solution, so their scores are correlated.

## How the tracker uses the other view

* **Depth.** One camera can still see a usable wrist when it loses the shoulder on that side. Previously its estimate could contract a better-supported arm. When that happens the solver keeps the complete view's transverse coordinates. It limits the last connected shoulder-relative depth to the interval between the current estimates. Without a connected history it keeps the local wrist. A clear extension can still move the arm. This constrains one component in 3D and does not guarantee exact agreement in pixels.
* **Identity.** A detector can exchange just the wrists while the elbows are correct. Both views must report one person within 50 ms, both wrists must be visible in each, and only one camera may have lost both shoulders. The two wrist pairs must be well separated, mostly vertical and in opposite height order. A swap must substantially shorten the projected forearms at the observed elbows. Whole-arm reassignments take precedence. The correction follows the hand payloads on the working copy and leaves the calibration input alone.

## Reproducing the errors

Run from the repository root on an Apple silicon Mac. The first five cases belong to the ordinary full-motion matrix. The last case uses a separate motion and detector failure, with the same trial seed at each rate.

```sh
MIRROR_HATHA_NOISE_SEED=52731892 scripts/test-hatha.sh build/tests 57219831 mac-center-phone-ultra13-r-stress
MIRROR_HATHA_NOISE_SEED=10912367 scripts/test-hatha.sh build/tests 4117315 mac-center-phone-crop-r-field
MIRROR_HATHA_NOISE_SEED=394529 scripts/test-hatha.sh build/tests 219203 mac-center-phone-main26-l-stress
MIRROR_HATHA_NOISE_SEED=482671 scripts/test-hatha.sh build/tests 218306 mac-1080-phone-main26-r-field
MIRROR_HATHA_NOISE_SEED=8930145 scripts/test-hatha.sh build/tests 2317029 mac-center-phone-main26-r-stress
scripts/test-hatha.sh build/tests 243553499 wrist-identity
for hz in 12 13 14 15 20 24 27 30; do
    scripts/test-hatha.sh build/tests 243553499 "wrist-identity-fps-$hz"
done
```

[Occlusion measurements](hatha-v21.38-occlusion.csv) include one row per version, window, view and link. The position and image columns below are maxima over the two rendered wrists on the indicated side, including intervening phone submissions. Step measures the change in the 3D error vector over one update. The final column is the largest velocity error at display ticks, in m/s. The CSV also gives error at a specific frame, separate exposure velocity, forearm direction, missing links and unavailable positions. Extremely short intervals between cameras magnify the exposure velocity.

| Motion and display frames | Wrist | Position (mm) | Image (px) | Step (mm) | Velocity (m/s) |
|---|---|---:|---:|---:|---:|
| Forward fold 879–909 | Left | 397 → 133 | 162 → 35 | 130 → 102 | 3.93 → 3.08 |
| Return upright 1818–1850 | Left | 476 → 236 | 186 → 93 | 158 → 128 | 3.82 → 2.91 |
| Right lunge 1593–1624 | Right | 360 → 311 | 130 → 115 | 132 → 124 | 4.03 → 3.81 |
| Downward dog 1555–1587 | Left | 228 → 228 | 74 → 74 | 190 → 190 | 5.58 → 5.58 |
| Left lunge 410–459 | Left | 465 → 465 | 189 → 189 | 176 → 176 | 5.28 → 5.28 |
| Reversed wrists 173–190 | Right | 543 → 174 | 194 → 30 | 185 → 51 | 5.89 → 1.52 |

For the five existing motions the baseline checker and the 21.37 tracker inside the updated harness produced byte-identical display traces. The new motion uses the same synthetic inputs for both versions, with the new acceptance assertions disabled for the old tracker. The fold improved in both views at frame 892. The Mac error fell from 396 to 74 mm and the phone error from 340 to 86 mm. The lunge at frame 447 still misses by 427 mm on the Mac despite an image error of only 8 px.

## What happens between the checks

The new test turns the reach toward the Mac with a broad torso, fitted clothing, 101° between cameras, a 30 Hz Mac and a 14 Hz phone with a 22 ms lead. It deliberately supplies both in-frame wrists, hides the reaching elbow on the Mac and hides both phone shoulders while keeping the reaching elbow on the phone. Only the phone wrist labels swap. No finger or spatial-pose payload tells the tracker which wrist is which. The synthetic silhouette is still available. This tests association given a particular detector failure. The test cannot measure how often a real detector produces that failure.

At 14 Hz, the worst forearm direction error in frames 173–190 fell from 176.8° to 29.8°. The reaching wrist was within 100 mm on 29 of 36 view-ticks, up from zero. Both versions produced world estimates throughout this window. The [rate sweep](hatha-v21.38-rates.csv) includes the elbow and wrist in both views. It scores the gap at frames 191–203 separately and includes the longer 45–236 interval. In that gap at 14 Hz each view lost 12 of 26 elbow and wrist locations on both builds. The phone's largest available error fell from 609 to 251 mm. An unavailable position counts as a miss. Velocity gaps are explicit and maxima use available measurements.

The main exposure checks in frames 173–190 apply at all eight rates. The original 14 Hz recovery limits in frames 204–215 are 210 mm and 2.8 m/s. Other rates have separate limits of 320 mm and 7 m/s. At 12 Hz recovery still reaches 302 mm and 6.51 m/s. Each camera exposure draws fresh noise, so rate changes also affect which noise samples coincide with a pose.

An independent timing sweep crossed those eight rates with leads of 0, 1, 4, 8, 14, 21, 23, 29 and 32 ms. Each combination used the same motion and inputs for both builds. Across 27,648 opportunities for the reaching wrist in frames 45–236, hits rose from 16,264 to 20,437. Errors of at least 350 mm fell from 6,146 to 242. Error steps over 100 mm fell from 2,133 to 732. Both versions still had 1,530 unavailable positions. The opposite wrist had just 1,105 hits in both versions, with a maximum located error of 145 mm.

The timing sweep found **674 unavailable positions out of 1,872** for the reaching wrist in frames 191–203. Even among available positions, the worst new error here was 409 mm at frame 196 with a 27 Hz phone and a 1 ms lead. Reproduce with `scripts/test-hatha.sh build/tests 243553499 wrist-identity-fps-27-lead-1`. These exploratory offsets report measurements without imposing the 22 ms recovery bounds.

## Independent challenges

A second harness varied which shoulder survived a detector failure, which side reached, clothing, camera geometry, timing and wrist labels. It enrolled 616 of 776 trial configurations. Ten camera configurations failed across 16 variants each. The table counts both wrists in both outputs at each camera submission on accepted runs. Missing 3D locations count against the hit rate, and cannot contribute a measured jump or angle.

| 863,488 wrist opportunities | 21.37 | 21.38 |
|---|---:|---:|
| Under 100 mm | 464,064 | 466,147 |
| At least 350 mm | 2,766 | 2,067 |
| No world position | 53,276 | 53,266 |
| Error step at least 100 mm | 5,292 | 5,104 |
| Forearm direction error over 90° | 1,075 | 574 |

The improvement is concentrated in large misses. Clean folds lost four hits and gained two jumps at camera submissions, with no increase in jumps at 30 Hz. One swapped-label trial accounted for all 29 new samples above the severe threshold. Its clean-label twin already missed by 357–370 mm at those times. The worst wrist miss in the panel remains 908 mm.

A separate crossing control enrolled 90 of 150 trials. All 90 produced identical results. The other 60 failed enrollment on all versions. A dropout test then removed six consecutive right wrist observations from the phone, starting at phone tick 83. Reversing the labels only as that wrist vanished still produced a 543 mm error at display frame 190. The remaining wrist can be assigned to the wrong arm even with clean history. At present the correction requires both wrists.

## Whole-body checks

The [matrix results](hatha-v21.38.csv) separate 20 repeated schedules from two new schedules. We ran 3,036 courses per version. Both rejected 182 scans and produced 4,930,848 display frames each. The generator varies four body builds, three clothing silhouettes, movement, visibility, timing and camera geometry. The same reference courses recur across seeds. A failed scan scores zero for course accuracy. Error percentiles use available measurements.

| Courses | Attempted | Rejected | Within 100 mm, 21.37 | Within 100 mm, 21.38 |
|---|---:|---:|---:|---:|
| Repeated · all | 2,760 | 162 | 75.15156% | 75.15156% |
| Repeated · standard camera pairs | 720 | 0 | 99.03861% | 99.03861% |
| Repeated · challenging poses and views | 720 | 30 | 63.25446% | 63.25447% |
| Repeated · challenging enrollment too | 720 | 132 | 48.30569% | 48.30567% |
| New · all | 276 | 20 | 71.88884% | 71.88877% |
| New · standard camera pairs | 72 | 0 | 99.03861% | 99.03861% |
| New · challenging poses and views | 72 | 7 | 55.62958% | 55.62958% |
| New · challenging enrollment too | 72 | 13 | 43.42347% | 43.42319% |

The new schedules use scenario and noise seeds 877768034 / 379771708 and 779695657 / 2464953845. The table below pools joint opportunities across the repeated schedules by detector visibility. A reported joint may have the wrong label.

| View and available detection | Joint opportunities | 21.37 | 21.38 |
|---|---:|---:|---:|
| Mac, local | 45,151,413 | 86.36071% | 86.36186% |
| Mac, other camera only | 5,408,743 | 52.32585% | 52.32589% |
| Mac, neither camera | 3,308,516 | 32.38235% | 32.38235% |
| Phone, local | 42,186,636 | 83.54571% | 83.54539% |
| Phone, other camera only | 8,373,520 | 64.78522% | 64.78309% |
| Phone, neither camera | 3,308,516 | 31.89616% | 31.89620% |

On repeated schedules the means of the per-course 95th percentiles stayed at 6.925° of thorax error, 10.232° of shoulder-axis error, 6.994° of hip-axis error and 11.529% scale error. The largest planted-foot step remained 348.5 mm. Neither version recorded a detached link or a crossing of the rig's own rib boundary in either set.

We separately replayed all 163 courses with a changed summary. Across both wrists and views there were 1,220,544 display opportunities. This selection can miss compensating changes within a course whose summary stayed identical.

| Wrist measure | 21.37 | 21.38 |
|---|---:|---:|
| Located | 1,093,976 | 1,093,976 |
| Under 100 mm | 721,965 | 721,734 |
| At least 400 mm | 6,267 | 6,257 |
| Error step over 100 mm | 8,578 | 8,435 |
| Velocity error over 5 m/s | 1,542 | 1,523 |
| Forearm direction error over 90° | 1,680 | 1,672 |

The longest run of at least 400 mm error lasted 243 ticks before and 243 after. Missing measurements break a run. The direction and velocity counts also require usable estimates.

A separate test compares each arm segment against the same pair of ground-truth torso capsules and subtracts any penetration of the true arm. Of 31,081 changed segment samples, 175 lacked a usable endpoint. Among 30,906 comparable changes, 12 gained excess penetration and 56 lost it. At 25 mm there were 2 new crossings and 15 removed. After aligning the estimated shoulders and hips to the reference by rotation and translation, the counts were 0 new and 6 removed among 30,906 comparable changes. These proxies can miss surface collisions.

The largest increase in wrist error occurred during Downward Dog at frame 1571. The left wrist in the Mac view went from 80.8 to 352.5 mm while image error went from 18.6 to 2.9 px.

```sh
MIRROR_HATHA_NOISE_SEED=984251 scripts/test-hatha.sh build/tests 217912 mac-center-phone-sensor-r-stress
```

The largest reduction in wrist error occurred during Mountain at frame 1835. The left wrist in the phone view went from 440.2 to 105.9 mm while image error went from 171.3 to 44.9 px.

```sh
MIRROR_HATHA_NOISE_SEED=10912367 scripts/test-hatha.sh build/tests 4117315 mac-center-phone-crop-r-field
```

Isolating the changes reproduced both extremes above. With only the depth correction the traces matched 21.38. With only the identity correction they matched 21.37. Image agreement alone would have favored the worse result in Downward Dog.

Across all 3,036 comparisons, world accuracy rose on 55 courses and fell on 54. The largest course-level decrease was 84.99% to 84.47% on `mac-center-phone-ultra13-l-stress` with scenario seed 1230529937 and noise seed 800460845. Counts of missing and unlocated outputs stayed unchanged course by course.

The independent reach benchmark also shows a tradeoff. Over 321,408 observations the wrist hit rate fell from 71.922% to 71.909%. Jumps over 100 mm fell from 2,738 to 2,714 while wrists on the wrong side of shoulder depth rose from 4,229 to 4,290 samples. This count requires more than 140 mm true depth separation. Across 107,136 observations with interrupted tracking the hit rate went from 68.566% to 68.564% and jumps stayed at 559. The original ten axial reaches and two axial swaps retained their previous summary measurements.

All 124 targeted motion checks, ten anatomy plates, five camera fixtures and nine window layouts passed. After the full matrix run began, the test harness gained separate recovery checks for other phone rates. The final checker repeated the 124 targeted cases, six wrist comparisons, eight rates and the render suite with identical results on the common measurements. The packaged Mac app uses the same production code throughout. These checks use generated observations or existing fixtures and do not test live capture.
