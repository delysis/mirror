# Mirror 21.24 • Reading the visible end of a forearm

When one camera loses a wrist at the frame edge, the part of the forearm still in view can distinguish two possible depths. In the [Downward Dog replay](hatha-v21.24-wrist.csv), 21.23 turned the forearm backward for nearly two seconds at two camera timings. Mirror 21.24 kept its direction within 25° at every update across all 33 timings. The right forearm can still reverse on a different motion when both cameras see the right wrist.

## How the wrist flipped

The front wrist ray can intersect the forearm sphere twice. The tracker normally uses the previous forearm, transported by the upper arm, to choose between them. On reacquiring a stereo elbow, the upper arm's full correction can get applied repeatedly to the wrist while the elbow itself advances in smaller, rate-limited steps. At 16 ms phone lead the predicted depth along the ray went from −12 to +15 mm on consecutive updates around tick 756. The next ray came within a millimeter of tangency. As the intersections separated again, the tracker followed the wrong one.

At tick 785 the old and new Mac estimates both missed the actual wrist by **1.72 pixels**. The 3D estimates missed by **438 and 45 mm** respectively. On the phone the pixel error fell from 247 to 4. Accurate placement in one image can conceal an enormous depth error.

The new test for depth uses the measured elbow in the second view. Both candidate wrists must project past the same image edge. The alternate segment must stay inside the silhouette at four samples. The current prediction must cross clear background at two distances, each confirmed on both sides. Out-of-frame pixels give no vote. A single-person mask, consistent labels, a calibrated pair no more than 50 ms apart, a separated pair of exits and a weak depth sign are required. The correction moves at most 15% of a forearm length along the ray before the usual joint and speed constraints. There is no assumption about where the other hand is.

Capping upper-arm transport alone fixed this example but worsened 163 joint samples by over 100 mm in the earlier 108 trials. Testing the two full intersections at any supported edge worsened 114 samples. Restricting the challenge to the inner 20% of a link in signed depth reduced that to four. Testing the transported prediction against the alternate reduced it to two. This last choice also avoided a 181 mm regression as the hand returned from overhead in the development set. Neither the [challenge](hatha-v21.24-cases.csv) nor that return is held out.

## Regression and controls

Ticks 760–860 cover Tabletop, Downward Dog and the next transition. Each camera lead from 0 through 32 ms reuses the same body and noise. The per-tick comparison checks identical truth, timestamps, lens, support and image age. The old replay with intermediate scoring matched the existing 21.23 display traces byte for byte.

| Left wrist or forearm | 21.23 | 21.24 |
|---|---:|---:|
| Located positions out of 6,666 | 6,666 | 6,666 |
| Positions within 100 mm | 5,772 | 6,124 |
| Positions over 400 mm away | 146 | 0 |
| Peak world error, Mac / phone | 678 / 660 mm | 285 / 268 mm |
| Mean world error, Mac / phone | 76.9 / 75.1 mm | 60.9 / 60.1 mm |
| Forearm direction errors over 90° in 13,268 updates | 442 | 0 |
| Maximum forearm direction error | 123.1° | 24.8° |
| Largest display velocity error | 3.49 m/s | 3.49 m/s |

The 442 counts are updates across two views, including intervening phone submissions. They come from two timing variants of one motion. The worst intermediate step in wrist position error was still 131 mm. Near-simultaneous submissions produced an apparent error velocity as high as 131 m/s over one millisecond. Ties count toward step peaks and never enter the velocity denominator. Display-only scoring misses this problem.

A permanent control slides only the left support point backward, maintaining wrist height and both bone lengths. It recomputes the elbow, landmarks, occlusions and masks at the actual exposure times. At 1 ms lead this makes the opposite depth correct. Across 1, 16 and 17 ms the trailing hand's peak error fell from 468 to 101 mm. Across 36 controls including independent arm turns, elbow flare, translations and a missing opposite wrist, errors over 400 mm fell from 2,091 to 1,122 of 14,544 wrist samples. The same 908 were unlocated. The worst 230 mm step when a wrist returned without an elbow remained.

### What the mask contributes

The phone replay varies the lower portion of the mask at 1 and 16 ms, including erosion, dilation, missing bands, noise and shear. The high-resolution binary mask corrected 9 of 15 variants at 16 ms. The 256 × 144 mask corrected eight. The synthetic 960 × 540 companion packet with a 256 × 144 mask also corrected eight. The clean packet's peak error fell from 678 to 285 mm. Across both leads that packet test kept 6,420 of 6,480 positions and reduced errors over 400 mm from 1,095 to 511. The 1 ms control stayed unchanged.

Blank, fully filled and substantially displaced masks can leave the old error in place. The fixture exercises a wrist absent from the detector and a bottom crop. Even a weak reported wrist disables this correction. Synthetic wire encoding and decoding do not exercise Vision or real capture timing. The other image edges have less coverage.

## Wider tests

The [324 trials](hatha-v21.24-cases.csv) include 108 previous challenges, 72 previous transfer trials, 72 development trials and 72 new trials drawn after choosing the correction. Each new 72-row schedule contains 48 distinct placements and 24 timing repeats. Four body builds, three outfits, three Mac and six phone profiles vary with pitch, motion, occlusions and sampling frequency. The choreography, calibrated virtual lenses and known landmark labels remain shared. The last schedule enrolled 67 of 72, with average world accuracy within 100 mm increasing from 51.188% to 51.193% when rejected trials count as zero. The release changes a narrow part of the tracker.

| Both wrists in both views, all 291 fitted trials | 21.23 | 21.24 |
|---|---:|---:|
| Located out of 2,179,008 | 1,933,216 | 1,933,216 |
| Within 100 mm | 992,791 | 994,150 |
| At least 400 mm away | 13,066 | 12,793 |
| At least 400 mm away and within 5 pixels | 3,950 | 3,824 |
| Forearm direction errors over 90° with absolute positions | 8,051 | 7,642 |
| Changes of position error over 100 mm | 14,636 | 14,591 |
| Velocity errors over 5 m/s | 2,598 | 2,592 |
| Longest run at least 400 mm away | 124 ticks | 124 ticks |

Of the paired wrist positions, 1,306 improved by more than 100 mm and four worsened that much. The worst increase was 166 mm in fresh case 9 at tick 1065. The development trials gained two wrist steps over 100 mm even though the aggregate fell. No detached link or renderer rib crossing was reported. The independent arm-versus-torso volume check found no change in peak excess penetration on any changed trace. Simplified volumes still overlap. In the fresh set, mean per-course 95th percentile chest anchor, thorax direction and scale errors stayed at 56.32 mm, 14.83° and 18.27%.

The first three groups used the earlier replay harness to compare equal exposure windows. Every changed trace and three unchanged controls were reproduced byte for byte on the release test binary. The fresh group ran on the release test binary throughout. All input was synthetic or came from existing test fixtures.

### Standard comparison

The [twenty scene and noise combinations](hatha-v21.24.csv) each ran 138 courses. Both versions rejected 162 of 2,760 courses and scored the same 4,489,056 ticks. World accuracy within 100 mm rose from 75.021% to 75.097% with rejections scored as zero. The mean share of ticks with all 12 joints within 100 mm in both views rose from 37.99% to 38.85%. The per-joint course rate improved in 402 runs and decreased in two, by at most 0.04 percentage points. No course had a larger peak position error, longer failure or larger planted foot step. The mean of course peak velocity errors fell from 4.374 to 4.318 m/s. It rose in 81 courses, by as much as 0.712 m/s. The mean 95th percentile second difference of relative position error increased from 27.754 to 27.756 mm.

The counts of missing and unlocated joints stayed fixed. In the Mac view, accuracy with local, partner-only and hidden detections was 86.25%, 52.32% and 32.37%. In the phone view it was 83.46%, 64.63% and 31.89%. This is a modest change in overall placement. The hardest field group still averaged only 48.19% within 100 mm, including failed fits.

All 86 targeted cases and 1,122 timing checks passed. Across the timing checks, 20 rows changed in whole-body accuracy or peak velocity error. The per-leg measurements stayed identical. The separate ankle, moving-camera leg, wrist reach and gap comparisons were unchanged. The build passed 11 Python tests, the limb audit self-test, all ten anatomy plates, five camera fixtures and nine layout checks. The signed app remained closed. No live validation was attempted.

## Remaining reversal with the wrist visible

In development cases 31 and 63 the phone runs at 15 Hz. Changing the lead from 2 to 3 ms moves the estimated Mac wrist **405 mm** at tick 1561. Shoulder and elbow estimates differ by 3.3 and 2.6 mm. The Mac forearm angle errors are 119.7° and 1.9°. The phone shows 116.0° and 4.0°. In the worse run, the Mac misses its wrist target by just 2.84 pixels and the phone misses by 140. The Mac elbow itself is already 143 mm off. Both runs estimate a 238 mm link where the true forearm is 269 mm.

At tick 1544 both views give full confidence for the elbow and wrist, but both absolute point reconstructions fail. The phone has no active lower arm transform. The tracker uses the Mac ray with predicted signed depths of +2.8 and −21.2 mm in the two runs. The next test should separate disagreement about the torso origin from disagreement about the direction of a limb.

Across 33 timings at ticks 1537–1580 both releases have 594 of 2,904 right wrist samples at least 400 mm off, with a peak of 608 mm. An experimental comparison of the wrist relative to the elbow in the other image reduced the count to 180 with a 20 ms cutoff and zero with a 50 ms cutoff. The latter peaked at 226 mm. Neither experiment changed any of the 102 fitted traces in the earlier challenge. Those unchanged traces cannot establish safety during fast reaches, opposite turns, stale detections or asymmetric label errors. Both experiments are excluded from 21.24.

## Replay

From the project root, the first two commands exercise the crop regression and the trailing-hand control. The last two reproduce the remaining ambiguity. Each command matched the recorded trace byte for byte on the development Mac.

```sh
MIRROR_HATHA_NOISE_SEED=1675192644 scripts/test-hatha.sh build/tests 2145684592 mac-center-phone-crop-l-field-lead-16
MIRROR_HATHA_NOISE_SEED=1675192644 scripts/test-hatha.sh build/tests 2145684592 mac-center-phone-crop-l-field-lead-1
MIRROR_HATHA_NOISE_SEED=237551890 scripts/test-hatha.sh build/tests 3388549661 mac-720-phone-sensor26-r-field-lead-2-right-low
MIRROR_HATHA_NOISE_SEED=237551890 scripts/test-hatha.sh build/tests 3388549661 mac-720-phone-sensor26-r-field-lead-3-right-low
```

Replace the integer after `-lead-` with 0 through 32 to replay a timing sweep. The trailing-hand control runs automatically at 1 ms on the first scene. For other motions, use the scene, noise and course in the cases table.
