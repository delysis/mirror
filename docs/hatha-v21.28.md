# Mirror 21.28 · Wrist stability with one visible elbow

In the Cat replay, a wrist moving 10.4 cm traveled **2.82 m** on the Mac overlay in two thirds of a second. Alternating between two depth estimates caused nearly all of that travel. The corrected overlay traveled **16.7 cm**. Across 80 fresh camera and timing trials, false wrist jumps fell by **15.4%**. Large absolute errors remain, including a separate failure as an arm comes down from overhead.

All measurements below use deterministic synthetic inputs. The tests exercised the Swift tracker and rig in the combined checker. They do not measure live detector accuracy or certify a particular Mac and phone pairing.

## Why the wrist oscillated

One camera sees the right elbow and both see the wrist. With a bent arm and conflicting wrist rays, the tracker can form a local wrist estimate and another transported from the previous pose. In 21.27 the carried estimate could miss the second ray by more than 38% of forearm length because of disagreement in height. A secondary check rejected the carried estimate if either point was too far from the first ray. In Cat, even the *local* fit could violate that test.

On the first two affected updates the carried point missed the second ray by 92.6 and 79.7 mm. Both were closer than the local point, at 191.0 and 195.0 mm. The old threshold was 88.6 mm. Local misses on the first ray exceeded the 35.0 mm tolerance on both updates. The previous choice fed the next estimate. The decision alternated 19 times in 20 ticks.

### What changed

For two usable views, let u be the viewing direction from the camera seeing the elbow and v the other wrist direction, both unit vectors. The component d = u − v(u · v) isolates the part of depth along u that the second view can distinguish. A displacement perpendicular to both rays has no effect on this component.

1. Project each wrist candidate relative to the second camera origin onto d. Call the signed values x for the transported wrist and y for the local wrist.
2. When the signs bracket zero, interpolate along the segment at x / (x − y). Keep the existing preference for a strong carried fit. The arm solver still enforces link lengths.
3. A bearing just beyond the transported endpoint could abruptly select the far end. Keep that endpoint only if it also wins on full second-ray distance and lies within a quarter forearm of the crossing along the measured direction. Never extrapolate beyond the two candidates.

The segment test requires a time difference at most 50 ms, length of d above 0.48 and separation in the measured component greater than a quarter forearm times the length of d. Otherwise the direct distance comparison applies. Near-straight reaches keep their previous rule. No motion label, body dimensions from the test oracle, specific camera type or frame number enters the tracker.

## The original failure

Seed 216513, noise 671503, `mac-720-phone-crop-l-stress`, 8 ms phone lead. Frames 639–658 at 30 Hz, with frame 638 for the first step. Reference motion was 4.50–5.94 mm per tick. Exposure age, support, pose and truth agreed between releases.

| Right wrist, Mac / phone | 21.27 | 21.28 |
|---|---:|---:|
| Steps with ≥100 mm change in position error | 20 / 20 | 0 / 0 |
| Path length, mm, reference 104.46 | 2,821 / 2,822 | 167 / 161 |
| Peak absolute error, mm | 194.24 / 146.96 | 65.84 / 69.92 |
| Peak image error, px | 16.66 / 55.90 | 5.14 / 24.07 |
| Peak velocity error, m/s | 4.810 / 4.835 | 0.333 / 0.328 |
| Missing right wrists across the full course | 309 / 309 | 309 / 309 |

The [timing sweep](hatha-v21.28-cat.csv) replays the complete history at every whole millisecond from 0 to 32. Each view has 660 right-wrist samples in the scored window, all located in both versions. Absolute hits under 100 mm rose from 233 Mac and 239 phone to all 660 in each. Error steps of at least 100 mm fell from 594 to zero per view. Raw jumps of at least 100 mm with under 20 mm of real movement fell from 595 to zero per view. Adjacent lead settings disagreed by at least 100 mm 13 times in each view before and zero afterward. The worst excess path over 200 ms fell from 900.92 to 29.92 mm. The maximum remaining 1 ms split was 11.85 mm.

## Independent camera and timing trials

The [80-case ledger](hatha-v21.28-independent.csv) records matched results for both release checkers. The final source, scoring rules and cases were fixed before scoring. Forty fresh pairs varied sensors, pose history, noise, timing and drift. They included three virtual Mac and six phone profiles on both sides, four body builds and three garments. Of 72 ordinary trials, 24 used programmed occlusion. Another eight used Salute and Salute with drift. All 40 scenario seeds and 40 noise seeds were distinct from development draws.

This mainly tests new viewing conditions. Of 76 enrolled trials, 72 reused an exact world trajectory from development. Two configurations per pair and two displays of one rig are correlated. Four of 44 field scans failed in both versions. All 36 reference enrollments succeeded. Every failed scan contributes all planned positions as misses and has no fabricated motion. Blank error maxima in the ledger denote missing evidence.

| Right and left wrists across both views | 21.27 | 21.28 |
|---|---:|---:|
| Scheduled positions | 599,040 | 599,040 |
| Missing | 87,708 | 87,708 |
| Under 100 mm | 333,681 | 334,184 |
| At least 350 mm off | 6,078 | 6,084 |
| Located p95 absolute / depth error, mm | 185.1 / 135.5 | 184.4 / 134.9 |
| Quiet-motion jumps, Mac / phone | 1,083 / 1,073 | 917 / 908 |
| Two-step out and back | 147 | 61 |
| Position error steps ≥100 mm | 2,919 | 2,571 |
| Fast-motion matches out of 28,314 | 17,532 | 17,532 |
| Sustained forearm reversal / depth inversion episodes | 99 / 185 | 99 / 185 |
| Worst absolute error, mm | 992.53 | 992.53 |

A quiet-motion jump counts ≥100 mm of estimated travel against <20 mm of true travel. An out-and-back requires two such steps and less than 50 mm net estimated travel. Fast movement exceeds 1 m/s and a match requires a positive dot product and half to twice true speed. A sustained episode lasts at least six ticks. Forearm reversals exceed 90°. Depth inversions require opposite signed projections along the camera axis with both magnitudes at least a quarter of link length. All measurements use original display timestamps.

Of 2,156 quiet-motion jumps, 349 disappeared and 18 new ones appeared, leaving 1,825. Counts fell on 25 trials, increased on none and held on 55. Absolute hit counts increased on 27 and decreased on five. The gains were concentrated where a recent detection existed in the scored view. Hits with only partner support fell by one. With both views blind they remained at 1,492 of 47,208. Across the 24 timing pairs, output splits of at least 100 mm fell from 136 to 130. Both outputs were accurate on 106,714 of 179,712 comparisons, up from 106,532.

The largest individual loss was 75.03 mm in p38a. Six newly severe samples occurred in p03a/b, a broad body in Cat with heavy occlusion. At ticks 644–646 the right wrist reached 355 mm error. In p39b, a drifting Salute course, a right-lunge wrist jumped on both displays at ticks 1218, 1220 and 1222. The independent results preserve these failures unchanged.

### A harder Cat replay

A follow-up sweep on p03a/b across all 33 leads exposed a limit of the fix. Over the same 20 ticks, the Mac had recent right-elbow support on only 99 of 660 samples. The phone had none, though it retained wrist support on all 660. At 23 ms the Mac lost both shoulder and elbow support at 642. Its elbow position improved at 645 from 90 to 68 mm off, while the wrist worsened from 315 to 352 mm off.

Both versions missed 413 right-wrist positions per view. Mac samples at least 350 mm off increased from 48 to 62. Phone samples at least 350 mm off fell from 78 to 77, with zero phone hits under 100 mm on either version. The worst error step fell from 167 to 109 mm in both views, but large quiet-motion jumps stayed at 15 per view. This post hoc test is separate from the 80 trials. It is a priority case for retaining wrist support when neither camera sees the elbow.

## Development and adversarial checks

An earlier 80-course set exposed a flaw in the first interpolation rule. With a nearly stationary wrist in c12a, a small bearing change moved the crossing outside the segment. The pilot jumped 111.87 mm on the Mac at tick 430. Over ticks 420–435, the final rule held the largest step to 15.97 mm, with peak errors of 58.14 mm on Mac and 92.06 mm on phone. In z20, ticks 427–449, the largest Mac step went from 258.98 mm in 21.27 to 238.28 mm in the pilot and 30.45 mm in 21.28. The regression checks include both 5 and 6 ms leads for c12 and three intervals for z20.

The earlier 80 courses informed the release. Over 599,040 wrist opportunities, counts of quiet-motion jumps went from 2,273 to 2,156 in the pilot and 2,048 after the endpoint change. Out-and-back counts were 58, 56 and 24. The corrected development build removed three sustained depth inversions and introduced one in c28a. In that course the Mac right wrist was 337 mm off at 1839, up from 142 mm. On the previous release’s 76 development trials the final combined checker reduced jumps from 1,644 to 1,529 with 111,812 missing positions unchanged.

The exposure audit includes updates between Mac display ticks. On 20 trials with 256,576 wrist observations, steps of at least 100 mm in the error vector fell from 1,651 to 1,576. Position errors of at least 200 mm fell from 8,210 to 8,040. The high-speed slice regressed from 267 to 278 large error steps among 4,900 opportunities at 1.5 m/s or faster. In a separate 20-course transfer test with staggered reaches, the display count of large error steps fell from 764 to 750. Fast matches rose from 4,095 to 4,103 on display ticks and fell from 1,885 to 1,881 in the intermediate-inclusive audit. These tests use separate motion and timing criteria. The archive includes their protocols.

## Full regression matrix

The [complete results by test group](hatha-v21.28.csv) cover 20 seeds with 138 courses each. Both versions scored 4,489,056 paired ticks. The same 162 of 2,760 courses failed to enroll. Those contribute zero to the mean course hit rate. Percentiles are averaged over enrolled courses, visibility splits count individual joint opportunities, and maxima cover all scored courses. World hits require absolute error below 100 mm. Triangulation checks the two rendered projections independently. The visibility rows use chest-relative error below 100 mm, exclude torso contact from hits, and require a visible overlay. Step error uses the change in chest-relative error, while velocity error includes the movement of the chest.

| Measure | 21.27 | 21.28 |
|---|---:|---:|
| World hits | 75.11874% | 75.12912% |
| Triangulated hits | 84.74924% | 84.75892% |
| When visible in this view, Mac / phone | 86.3114% / 83.5113% | 86.3336% / 83.5235% |
| When visible only in the other view, Mac / phone | 52.3247% / 64.6996% | 52.3241% / 64.7222% |
| When hidden in both, Mac / phone | 32.3805% / 31.8967% | 32.3811% / 31.8967% |
| Missing joints / unlocated world positions | 4,350,305 / 4,849,954 | 4,350,305 / 4,849,954 |
| Detached chains / rib crossings in Mac / phone | 0 / 0 / 0 | 0 / 0 / 0 |
| Mean p95 world error / anchor error, mm | 137.0505 / 43.9918 | 137.0431 / 43.9918 |
| Mean p95 projected error, px | 33.7479 | 33.7338 |
| Mean p95 thorax / hip axis / shoulder axis error, degrees | 6.925 / 6.994 / 10.232 | 6.925 / 6.994 / 10.232 |
| Mean p95 scale error | 11.529% | 11.529% |
| Mean p95 chest-relative step error, mm | 17.59477 | 17.56767 |
| Mean course peak velocity error, m/s | 4.28841 | 4.28352 |
| Peak velocity error, m/s | 13.434 | 13.436 |
| Peak planted ankle step, mm | 348.48 | 348.48 |
| Worst position error, mm | 1502.35 | 1502.35 |
| Longest sustained miss, seconds | 62.40 | 62.40 |

Of 513 courses with any summary change, 259 improved on world hits and 50 worsened. The best gain was 1.250 percentage points. The largest drop was 0.260 points.

### Replaying the extremes

Each seed contributed up to five courses, chosen for its largest gain and loss in world hits, and its largest increases in peak velocity error, p95 step error and p95 world error. The 77 distinct courses are deliberately biased toward failures. Each full replay had to reproduce its original summary. Wrist truth, visibility and image age had to match between versions.

| Wrists across both views | 21.27 → 21.28 |
|---|---:|
| Located out of 576,576 | 527,788 → 527,788 |
| Under 100 mm | 291,121 → 294,604 |
| At least 400 mm off | 2,388 → 2,385 |
| Over 100 mm error step | 4,831 → 4,232 |
| Velocity error over 5 m/s | 735 → 704 |
| Forearm direction over 90° off | 1,609 → 1,609 |
| At least 400 mm off with image error ≤5 px | 555 → 555 |

The largest single wrist gain in that subset was the phone’s left wrist at tick 447 of Left lunge, seed 2317029 with noise 8930145. It went from 464 to 129 mm off. The largest loss was the Mac left wrist at tick 566 of Low cobra, seed 217356 with noise 851287. Error rose from 140 to 281 mm while the projected miss rose only from 2.0 to 3.2 px.

The rig reported no rib crossings or detached chains. A stricter check compared arm segments against an independently placed approximation of the reference torso. It subtracts any penetration already present in the reference movement. Across 1,153,152 segment opportunities, 67,184 were unscorable in each build. Positive excess penetration increased from 260,819 to 260,957, with peak depth unchanged at 83.42 mm. This check uses a coarse volume and centerlines. It cannot certify the clearance of the visible surfaces.

One course’s longest miss rose from 15.17 to 17.50 seconds. In that course, seed 4117315 with noise 10912367, the phone right wrist was missing for 76 of the first 525 ticks on both versions. Eight samples had previously broken the streak between ticks 428 and 445. The best remaining estimate missed by 100.01 mm, just beyond the threshold. Another course, seed 3121709, improved from 25.23 to 21.57 seconds. The largest increase in peak velocity error was 0.600 m/s in seed 214407 with noise 639907. The phone right wrist reached 4.716 m/s of error in Forward fold. The extremes folder preserves aligned traces.

Across the 112 targeted replays, mean world hits increased from 66.638% to 66.674%. Twenty scores rose and three fell. Mean p95 step error fell from 30.852 to 30.774 mm. Counts of missing positions, unlocated positions, detached chains and planted-foot peaks were unchanged. Replays target known issues and overlap other test groups.

### Release checks

The final combined checker passed 112 targeted replays, four Salute controls, 10 anatomy plates and five saved camera fixtures. All nine layout checks and 11 Python unit tests passed. The 768 arm-phase rows were byte-identical. All shared fields of the 528 Chair records matched after adding the excess-travel and velocity-change columns. The 5,282 stationary and 1,946 mobile ankle records, 264 reversal, 198 occlusion and 396 phone records matched. In the 99 timing, 99 recovery and 66 extension checks, ankle-specific results held. The all-joint measures moved, including a rise in mean peak velocity error in the extension set from 4.819 to 4.848 m/s.

The separate wrist challenge includes intermediate updates. In 321,408 reach opportunities, large steps fell from 3,112 to 3,053 and depth flips rose from 5,439 to 5,455. Six scans still failed in the cropped setup. In 107,136 interrupted-reach opportunities, large steps rose from 575 to 579, with 3,496 missing positions unchanged. These counts use the challenge’s own step test.

## Where the arm still fails

The worst right wrist in the earlier development set missed by **1,045.64 mm** on the Mac as the arm descended from Salute. At tick 1836 the right elbow and wrist projections were within 5.83 and 4.79 px of their Mac markers but were 529 and 785 mm wrong in 3D. The phone had no recent right-arm detections.

Tracing the solver reproduced the original per-joint CSV byte for byte. The upper arm changed depth sign as it grazed the camera ray near tick 1804. By the time one candidate pointed behind the shoulder, the other was already outside the overhead test. Without independent observations, the wrong sign persisted.

An isolated replay negated the predicted right elbow depth component once at tick 1810. Mean Mac wrist error over ticks 1804–1853 fell from 413 to 69 mm. At 1841, error fell from 1,046 to 157 mm. Intervening at 1804 or 1828 failed. The successful intervention still produced velocity error above 9 m/s. It is diagnostic only and excluded from release scores. The next test should keep both plausible depth solutions through the grazing interval and compare genuine forward and backward descents. The archive’s followup folder preserves the intervention times, decisions and measurements.

## Reproduce

Run from the repository root on macOS with the Swift and Metal toolchains. The focused command uses the default phone timing. The next command sweeps the full timing range. The remaining commands exercise the two endpoint regressions, the new severe error and the overhead miss. Use 21.27 at ba91be9 as the comparison. Run its checker under the newer Python audit without `--verify` to see the original failures.

```sh
MIRROR_BUILD_ONLY=1 scripts/test-render.sh build/tests/fixtures build/tests
MIRROR_HATHA_NOISE_SEED=671503 scripts/test-hatha.sh build/tests 216513 mac-720-phone-crop-l-stress
python3 scripts/audit-chair.py build/tests/check --cat --verify > build/tests/cat.csv
MIRROR_HATHA_NOISE_SEED=152412647 scripts/test-hatha.sh build/tests 1428040500 mac-1080-phone-main24-l-field-lead-5-left-low
MIRROR_HATHA_NOISE_SEED=2572136598 scripts/test-hatha.sh build/tests 1677255262 mac-1080-phone-sensor-l-field-lead-29-right-low
MIRROR_HATHA_NOISE_SEED=160544266 scripts/test-hatha.sh build/tests 2940150386 mac-720-phone-main24-l-stress-lead-23-left-low
MIRROR_HATHA_NOISE_SEED=3560165385 scripts/test-hatha.sh build/tests 566687046 mac-center-phone-sensor26-l-stress-lead-8
```

The synthetic reports archive contains both versions’ stock summaries, camera test inputs, paired differences, focused timelines, hashes, control logs and independent scoring code. Its prospective folder includes the fixed plan and reproduction steps. In the independent ledger, 21.27 and 21.28 columns give counts or maxima for both wrists in both views. The new and gone columns compare individual timestamps. Error maxima use millimeters, run lengths use ticks and camera leads use milliseconds. Source and binary identities are in the archive. Synthetic scores can miss real tracking failures, especially if a real detector provides confidently wrong joint labels over multiple frames.
