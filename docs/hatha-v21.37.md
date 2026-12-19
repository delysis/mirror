# Mirror 21.37 • Reaching toward one camera

A wrist could move almost directly toward the phone while barely changing position in its image. The Mac had a good view of that movement. Once it lost the elbow, the local Mac arm could disappear. If the phone also lost its shoulder reference, the shared model took its wrist position from the phone alone. Both displays could then agree on the wrong arm.

In the original test (`2lp_g1d-1`, phone update 125), the Mac and phone rigs placed the wrist 408 and 351 mm from the target. The new errors are **222 and 88 mm**. The remaining front-view depth error matters even when the overlay looks good.

## What changed

When both cameras see the wrist but only one has a usable chest reference, the tracker can now use that camera's wrist ray even if only its partner sees the elbow. It keeps the local estimate of depth along the ray. If neither forearm is connected, it can use depth relative to the last connected shoulder and wrist. Both wrist detections must be current in the selected pair.

The solver rejects a ray that passes more than 1.38 forearm lengths from the elbow. It also checks total reach. A plausible correction to a local arm moves the elbow in proportion to the two link lengths before fitting the fixed-length chain. That contribution tapers to zero for tiny corrections and for displacement approaching a full reversal of the forearm. A carried depth gets no direct elbow correction.

## Reproduce on macOS

Run these from the project root. All cases use synthetic inputs. The named cases also run during the full matrix with scenario seed 2317029 and noise seed 8930145.

```sh
for side in axial axial-right; do
    for lead in 0 6 7 8 14; do
        scripts/test-hatha.sh build/tests 5197247 "$side-lead-$lead"
    done
done
scripts/test-hatha.sh build/tests 5197247 axial-mac-swap
scripts/test-hatha.sh build/tests 5197247 axial-phone-swap
```

The [exposure table](hatha-v21.37-axial.csv) compares the production solver from 21.36 in the new test harness with 21.37. Each 8-second run follows a noisy paired enrollment. A tall mannequin in loose clothing makes three increasingly fast reaches. The cameras run at 30 and 24 Hz with independent noise, exposure jitter and 74° of separation. The rig receives detections, masks, timing and optics. The evaluator alone sees the world coordinates. The stimulus hash covers the truth, cameras' ranges and focal lengths, and display times. The separate review panels also checked detector input hashes.

The test scores frames 45–236 in both rigs and samples the intervening phone updates. The ten ordinary runs include 1,920 Mac and 1,522 phone submissions. The maxima below include both update clocks. Step error measures the change in the position error vector after accounting for true motion.

| Reaching wrist, worst across ten runs | Mac 21.36 | Mac 21.37 | Phone 21.36 | Phone 21.37 |
|---|---:|---:|---:|---:|
| Absolute position, mm | 433.67 | 231.90 | 378.97 | 129.78 |
| Image error, px | 113.32 | 29.34 | 103.85 | 53.73 |
| Forearm angle, degrees | 82.37 | 24.97 | 79.67 | 19.96 |
| Step error, mm | 183.06 | 85.71 | 183.80 | 85.53 |

At display cadence, 232 of 3,840 wrist estimates previously missed by at least 350 mm. None did so after the change. Peak wrist velocity error fell from 7.55 to 2.61 m/s. The new 3 m/s test limit corresponds to 100 mm in one 30 Hz interval. The 14 ms timing offset exceeded a provisional 2.5 m/s bound while recovering from 130 to 44 mm of error in a single tick. The 100 mm step limit also applies between individual sensor updates.

**An important limit** is that all 1,920 Mac wrist estimates still missed by over 100 mm in this particular setup. The phone improved from 1,242 to 1,915 hits. The two rendered views can have different absolute registration errors even when their relative movements are coherent.

## Mislabeled wrists

Deliberately swapping the phone wrist labels while obscuring both phone shoulders used to remove the reaching forearm for 30 exposures in each rig. The same test now loses none. Worst position error fell from 546 to 292 mm. The forearm still briefly points more than 90° away from its target.

Swapping the Mac labels instead exposes the risk of trusting the wrong camera. An unguarded prototype reached 985 mm of error. The reach checks bring this back to the previous 432 mm. That case remains inaccurate. Independent checks with four builds and two arm directions found that both cameras swapping labels still caused 656 errors of at least 350 mm and 328 missing estimates.

## Independent comparisons

The first three panels score the reaching wrist in both renderers at each sensor submission after the initial raise. A hit is within 100 mm of ground truth. Missing estimates count against the hit rate. Position averages use located samples. A jump requires two comparable consecutive estimates. These panels share some motions and should be read separately.

| Panel | Opportunities | Hits, before → after | Missing | Errors ≥350 mm | Jumps ≥100 mm |
|---|---:|---:|---:|---:|---:|
| Prior 160 configurations | 112,080 | 57,549 → 81,009 | 0 → 0 | 655 → 5 | 2,854 → 627 |
| 120 shoulder-loss trials | 84,060 | 46,664 → 57,497 | 6,594 → 6,326 | 1,617 → 14 | 1,030 → 415 |
| 48 reserved trials | 33,138 | 16,625 → 17,612 | 3,894 → 3,820 | 810 → 473 | 326 → 274 |
| Separate 96 sessions, both wrists and elbows | 963,072 | 623,575 → 624,035 | 3,056 → 3,056 | 2,355 → 2,355 | 5,911 → 5,853 |

The prior 160 configurations contain 144 unique observation streams. Counting each stream once gives 52,035 → 73,342 hits out of 100,872. The separate 96-session panel showed no change in shoulder scale or axis scores. It recorded 70 fewer jumps and 12 new ones. Its original 414 mm wrist error with one view missing (`b3sl2x0`) persists.

The 48 reserved trials varied clothing, body proportions, noise, camera separation from 69° to 114° and phone rate from 14 to 28 Hz. Mean error improved in 33, stayed unchanged in 10 and increased in five. There were 380 fewer severe errors at directly comparable timestamps, 19 new severe errors and another 24 severe estimates where the earlier build drew nothing. Jumps of at least 200 mm rose from four to six. No new crossings of the 25 mm rib proxy appeared at exposures or their sampled midpoints. That proxy cannot rule out all surface intersections.

Disabling just the carried-depth path removed the 36 newly severe estimates in `R23_wristSwap` and `R35_wristSwap`, including all 24 formerly absent ones. In both cases neither camera had a connected forearm. The phone supplied the only elbow and mislabeled the wrists. Restoring the old depth could place the newly visible hand half a metre away. This is the next failure to isolate. The local synthetic reports archive contains the input generators, paired hashes, branch controls and traces in `probes/review2137.zip`.

## Whole-body checks

The [20-seed matrix](hatha-v21.37.csv) includes all 2,760 courses and the same 162 rejected scans on both builds. The other courses produced 4,489,056 display frames. Mean course accuracy within 100 mm changed only slightly, from 75.14781% to 75.15156%. The rate rose in 182 courses and fell in 60. Missing outputs fell by 36. Neither build recorded a detached link or a crossing of the rig's rib envelope in this matrix.

| View and available joint detection | 21.36 hits, % | 21.37 hits, % |
|---|---:|---:|
| Mac, local | 86.35831 | 86.36071 |
| Mac, partner only | 52.32515 | 52.32585 |
| Mac, hidden | 32.38213 | 32.38235 |
| Phone, local | 83.54092 | 83.54571 |
| Phone, partner only | 64.77413 | 64.78522 |
| Phone, hidden | 31.89645 | 31.89616 |

Mean course 95th-percentile chest angle error stayed at 6.93° and relative scale error at 11.53%. Mean 95th-percentile step error moved from 17.516 to 17.517 mm. Mean maximum velocity error rose from 4,089 to 4,090 mm/s. Worst planted-foot movement remained 348 mm. Mean longest failure remained 15.21 s. These figures describe the whole sequence, including the difficult floor poses.

Two independent wrist checks showed a larger effect. In the reach set, the world hit rate rose from 69.487% to 71.922% over 321,408 samples. Steps above 100 mm fell from 3,000 to 2,738. In the gap set the rate rose from 67.251% to 68.566% over 107,136 samples. Jumps fell from 586 to 559, although stationary jumps increased from 68 to 70. The 5,282 ankle rows, 1,946 split-camera ankle rows and all 858 depth reversal, occlusion and phone-carry rows matched the previous build exactly.

### Where the correction can hurt

In the left lunge below, the Mac wrist is only 8 px from the detection at tick 447 but its world error is 427 mm. The phone error grew from 129 to 464 mm. At tick 435 the phone had improved from 311 to 40 mm. The difference is gone by tick 453. A second example occurs in the right lunge at tick 1611. In both cases switching on only the local arm correction reproduced the new traces exactly. Switching on only the previously connected wrist depth reproduced the older traces exactly. This separates the lunge failures from the two swapped-wrist failures above.

```sh
MIRROR_HATHA_NOISE_SEED=8930145 scripts/test-hatha.sh build/tests 2317029 mac-center-phone-main26-r-stress
MIRROR_HATHA_NOISE_SEED=394529 scripts/test-hatha.sh build/tests 219203 mac-center-phone-main26-l-stress
```

All ten plates, five fixture images, nine layouts, 119 targeted motion cases and the signed Mac package passed their checks. The first pass ran out of disk space during the fixture and trace tests. After sharing storage between byte-identical old synthetic reports, the same test executable passed the retry. No live camera was used. These experiments exercise the native Swift tracker with simulated landmarks and masks. They cannot establish the detector's reliability on a person.

## Changes outside the reach tests

We replayed all 386 courses whose summary changed with both versions. Across 2,890,368 wrist opportunities in both views, hits within 100 mm went from 1,656,416 to 1,659,871. Jumps over 100 mm fell from 17,495 to 17,366. Residual velocities over 5 m/s rose from 3,119 to 3,163 and forearm direction errors over 90° rose from 5,236 to 5,267.

The separate collision check compares the estimated arm and the true arm against the same ground-truth torso volume. Among 62,923 comparable changed samples, 173 gained excess penetration and 114 lost it. At the 25 mm threshold there were 40 new crossings and 34 removed. This measure includes whole-body registration error.

The largest local regression was a forward fold with an ultra-wide phone. Mac left wrist error increased from 49.6 to 396.3 mm on frame 892. The largest gain was in Downward Dog, from 508.6 to 44.2 mm on frame 1576. The local correction alone reproduced both, so the next test should distinguish these cases before changing its weight.

```sh
MIRROR_HATHA_NOISE_SEED=52731892 scripts/test-hatha.sh build/tests 57219831 mac-center-phone-ultra13-r-stress
MIRROR_HATHA_NOISE_SEED=482671 scripts/test-hatha.sh build/tests 218306 mac-1080-phone-main26-r-field
```
