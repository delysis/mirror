# Mirror 21.36 • Holding a reach

In the paired sleeve replay the mannequin stopped moving, but its wrist could still jump nearly 20 cm when one elbow went out of view. With only one usable arm chain, the second camera could still see the wrist. A tiny error that put that point just beyond full arm length discarded its direction entirely. The remaining view could place the hand at a very different depth.

The solver now brings the last arm forward with the chest for up to 100 ms. At the fitted elbow it compares two endpoints at the actual forearm length. It gives the paired direction weight only when this reduces the change from the previous wrist. Excess reach and recent elbow and wrist movement reduce the weight. Suspected side swaps, old observations and missing arm history bypass this correction. This changes the final aim, leaving the elbow fit and segment lengths alone.

## Reproduce the stationary case

Run from the project root on the Mac. The motion control uses the same seed and exposure schedule without stopping the mannequin.

```sh
for lead in 6.75 6.906 6.907 7; do
    scripts/test-hatha.sh build/tests 43984107 "sleeve-hold-lead-$lead"
    scripts/test-hatha.sh build/tests 43984107 "sleeve-lead-$lead"
done
```

The synthetic subject and both cameras stop at 1.90 s. The clocks, visibility changes and observation noise continue. The hold test checks frames 60 through 120, including the intermediate phone updates. Each of the four reference schedules has 61 Mac and 38 phone submissions. The previous solver failed the hold on each schedule. Both the hold and moving checks now pass at all four leads.

| Right wrist, worst across the four holds | 21.35 | 21.36 |
|---|---:|---:|
| Mac step error | 198.63 mm | 40.51 mm |
| Phone step error | 198.37 mm | 40.58 mm |
| Mac position error | 218.29 mm | 34.61 mm |
| Phone position error | 233.34 mm | 53.67 mm |
| Mac forearm angle error | 55.08° | 7.42° |
| Phone forearm angle error | 55.46° | 7.73° |

## How often the fix helps

The [wrist table](hatha-v21.36-wrists.csv) pairs 373 schedules with their moving controls. It covers 53 offsets on the original trajectory, 24 other trajectories at three frame rates and four offsets, and 32 additional trials from 12 to 60 Hz. Each comparison requires matching joint truth, timestamps and support data. The arm totals count both wrists and elbows at Mac display cadence in both views. A residual step measures the change in position error after accounting for real motion. The final columns for peak step, position, angle and image error use the right forearm at exposure cadence.

| Arm samples at display cadence | Opportunities | Under 100 mm, before → after | Steps over 100 mm, before → after |
|---|---:|---:|---:|
| Stationary portion | 182,024 | 117,729 → 125,051 | 4,914 → 198 |
| Moving, full four seconds | 358,080 | 271,669 → 278,022 | 11,044 → 6,656 |

No sampled arm joint was missing in this panel. The largest errors remain substantial. At exposure cadence, 76 of the 373 holds still had a right wrist step above 100 mm, including eight of the 32 additional trials. Seed 768961170 at 15 Hz and 2.5 ms lead reached 196.42 mm. The four passing reference schedules alone overstate stability.

A separate 136-session set varied camera update order and geometry over 24 seconds. At interleaved submissions, 1,001,782 → 1,014,545 of 1,279,456 arm opportunities landed within 100 mm. Both versions missed 5,184. No additional rib penetration was measured by this panel's segment proxy. That check does not prove mesh clearance.

## Independent challenges

- A frozen set of 96 sessions scored 963,072 arm samples on the displayed rig at interleaved submissions. Hits within 100 mm rose from 608,320 to 623,575. Errors of at least 350 mm fell from 4,181 to 2,355. Residual steps of at least 100 mm fell from 12,113 to 5,911. All 3,056 missing samples came from the broad, loose-clothing preset in both versions.
- The largest new loss came during a reversal in `b3sl2x0` at 10.694 s. The phone wrist had dropped out. Depth stayed on the previous side as the true hand came forward. The error rose from 101.9 to 413.9 mm despite a 6.1 px miss in the Mac image. This remains a regression.
- A separate 160-pair reversal test scored 112,080 wrist samples. Hits rose from 57,319 to 57,549. Residual steps of at least 100 mm fell from 2,900 to 2,854, including 24 newly introduced jumps and 70 removed. The largest individual loss was 6.13 mm.
- In `2lp_g1d-1` at 4.161 s both versions missed the wrist by 407.6 mm in the Mac solution and 351.0 mm in the phone solution. Both cameras saw the wrist, but the phone lacked a shoulder anchor for projection. Restoring just the near shoulder in simulation reduced those errors to 215.5 and 110.8 mm. A future correction must handle the actual missing anchor and avoid assuming that the camera has stayed still.

## Broader coverage

The [full matrix](hatha-v21.36.csv) includes all 2,760 trials across 20 seeds, including 162 rejected fits in each version. Over 4,489,056 display frames the mean course score within 100 mm moved from 75.13934% to 75.14781%. Of the course scores, 478 improved, 52 fell and the remainder tied at the reported precision. The count of missing joints, the count of unlocated joints, torso angle and scale stayed the same. No detached chains were recorded.

We reran all 880 courses whose summary rows changed with both executables. Across 6,589,440 wrist opportunities (two sides, two views), the count within 100 mm went from 3,780,157 to 3,790,726. Steps over 100 mm fell from 38,632 to 33,962. The largest loss in this set was the left wrist in a forward fold at frame 396, from 89.1 to 347.9 mm. The largest gain was in Chair at frame 1,748, from 567.3 to 81.8 mm. Separately, all 119 adverse replays ran successfully. Their mean score within 100 mm rose from 67.526% to 67.545%.

An independent segment test found 53 more samples of excess penetration into the reference torso proxy in world coordinates. The maximum increase at any changed sample was 30.30 mm. For 124,199 changes with sufficient landmarks, aligning the estimated shoulders and hips to the reference by a rigid transform reduced the peak increase to 5.88 mm. Permitting uniform scale brought it to 1.26 mm. These alignments are diagnostic only. They use ground truth unavailable at runtime and cannot replace the original world score. Another 371 changes lacked support for the aligned comparison.

The matrix and special panels are camera-free simulations of the paired Swift solver. The observations enter after image detection. The course scores include correlated frames and repeated viewpoints. They do not measure live accuracy or the single-camera pose models shipped on Windows, Linux and Android.
