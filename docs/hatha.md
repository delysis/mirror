# Measuring Mirror against known motion

The same 62.4-second sequence runs through two independent virtual cameras and the app's paired session. The benchmark reads the skeleton sent to each renderer. It can catch two views that agree with each other while placing a hand or rib cage in the wrong place.

## Run

Use the Apple silicon development setup in the [README](../README.md). From the repository root, run the reference matrix, a second random seed, or a single trace.

```sh
./scripts/test-hatha.sh build/tests 21
./scripts/test-hatha.sh build/tests 22
./scripts/test-hatha.sh build/tests 21 mac-1080-phone-ultra13-r-stress
```

The runner reuses a current test executable. Six workers write to `build/tests/hatha-<seed>/`. See `summary.csv` for one row per scenario, including rejected scans. The third command writes a subdirectory named after the case, with a per-joint CSV and one summary row. The trial name and the **run seed** reproduce a result. The seed in an individual row initializes that trial's noise generator.

For a quick check, the combined render suite already runs the six reference courses and writes `hatha.csv` plus a trace per course. The matrix exercises the tracker without opening either camera.

## What moves

[The reference skeleton](../Tests/HathaChecks.swift) is defined in millimeters. X points right, Y points down and Z points away from the frontal camera in its neutral position. The 39 poses include standing reaches and side bends, chair, half lift, forward fold, lunges on each side, plank, low cobra, tabletop, cat, cow and downward dog. Each interval lasts 1.6 seconds with 1.15 seconds of eased motion into the next position. The oracle checks link lengths and floor contacts independently of the tracker.

[Camera placement](../Tests/HathaReplay.swift) varies independently of the subject. The front and side views start 2.6 m away. Near moves to 1.33 and 2.22 m. Far moves both to 4.15 m. Moving changes the two ranges at different frequencies. Occlusion interrupts torso and limb observations at selected transitions. Walk translates the whole sequence on a level platform without simulating gait.

The cameras project at their own exposure times. The phone clock starts 8 ms before the corresponding Mac tick. Each score compares the current render with the world at the newest exposure. Errors from an older observation remain in the score.

## What the tracker receives

The input consists of projected landmarks, rasterized silhouettes, optional face observations and optional intrinsics. The reference coordinates and camera locations remain in the evaluator. The generator approximates sensor output. It skips the raw image detector, cloth physics, real device latency, lens distortion and depth sensors. The four body builds are synthetic changes in segment lengths, shoulder and hip widths, girth and head size. The app still uses its single anatomical atlas.

| Cases | What changes |
| ---: | --- |
| 6 | Reference courses at 20 Hz |
| 6 | Same courses without lens calibration |
| 12 | Standard, compact, tall and broad proportions, each with a base silhouette, fitted clothing and loose clothing |
| 36 | Three Mac framings, six phone configurations and both sides, with a neutral scan |
| 36 | Same pairings with random build, clothing, course, pitch, yaw, separation, joint noise and [self-occlusion](../Tests/HathaVisibility.swift) |
| 36 | Matched hard cases with noisy, partially hidden observations during the scan too |
| 6 | Two oblique placements, two moving crops and two biased focal lengths |

The [camera profiles](camera-profiles.md) approximate delivered images. They cover main, ultra-wide, cropped and slower companion streams. The default enrollment provides a clean neutral hold and can adjust range to put the body in view. In the field cases the cameras remain in place during enrollment. The evaluator removes the precise face pose and rectangle throughout those cases. The matrix records a saved fit, a camera link and a relative hip reference separately at the end of enrollment.

## Reading the scores

- **World accuracy** counts shoulder, elbow, wrist, hip, knee and ankle on each side in each render. The [evaluator](../Tests/HathaGeometry.swift) intersects the two rendered chest rays, then applies each rig's displacement from that anchor in world axes. It never optimizes a transform against the reference joints. A hit is strictly under 100 mm. A missing joint or unlocatable anchor is a miss.
- **Triangulated accuracy** independently intersects each pair of projected joint rays. This tests displayed placement without assuming the atlas millimeter matches the subject's. Both scores use the evaluator's known camera geometry. Neither demonstrates that the app measures absolute distance on uncalibrated hardware.
- **Frame accuracy** requires all 24 joint observations to pass simultaneously. Frame coverage only requires that they are present and locatable. A scan rejection contributes zero accuracy to the scenario mean. Percentiles of errors use available samples only.
- **Continuity** includes the largest jump of a planted ankle, peak velocity error, the longest uninterrupted miss for one joint and the worst joint, frame and error. Missing data breaks a pair of adjacent samples and counts toward miss duration. The step and second-difference columns are chest-relative millimeters per sample and per squared sample.
- **Attachment** checks active parent and child links through wrists and ankles, including hands and feet when rendered. A missing limb can lower coverage without creating a detached bone. Separate tests check finger motion, leg recovery, arm contact with a simplified rib volume and the Metal projection.

The [regression limits](../Tests/HathaMetrics.swift) apply per reference course. The runner also checks completeness, attachment, linking and mean accuracy of the standard camera configurations. The harder combinations are diagnostic. Their failures stay in the report even when those gates pass.

## Mirror 21 results

The [first matrix](hatha-v21-seed-21.csv) and [second matrix](hatha-v21-seed-22.csv) contain 445,536 scored frames in 276 trials, including repeats of the same controls. There were 18 rejected scans. No active joint failed the attachment check. Missing bones and large positioning errors still occurred.

| Reference course | World hit rate in 20 | World hit rate in 21 | All joints correct together in 21 | Largest planted ankle step in 21 |
| --- | ---: | ---: | ---: | ---: |
| Middle distance | 68.43% | 99.01% | 88.06% | 32 mm |
| Far | 58.97% | 100.00% | 100.00% | 34 mm |
| Near | 61.66% | 94.56% | 52.08% | 175 mm |
| Moving cameras | 53.12% | 98.00% | 82.69% | 166 mm |
| Occlusion | 59.23% | 98.00% | 81.49% | 84 mm |
| Translating subject | 65.99% | 98.06% | 92.15% | — |

The old solver came from commit `84e6f4f`. The same reference trajectory and scoring code ran with its affine display path and no calibration input, since 20 had no such interface. Across the six courses the world hit rate averaged 61.23% in 20, 91.07% in 21 with optics disabled, and 97.94% in 21 with optics enabled.

| Setup | Linked | Hip reference at scan end | World hit rate | All joints correct together |
| --- | ---: | ---: | ---: | ---: |
| Standard camera configurations, one copy | 36/36 | 36/36 | 98.74% | 86.36% |
| Hard motion after clean enrollment, both seeds | 69/72 | 69/72 | 56.42% | 3.11% |
| Hard motion and difficult enrollment, both seeds | 57/72 | 18/72 | 39.89% | 0.48% |

The broad build shows why both geometric measures matter. Across the three clothing settings, its triangulated hit rate was 96.90% but world accuracy was only 67.92%. Image alignment can mask an error in the assumed size of a body. A known lens alone cannot establish that size.

The largest remaining misses include the right ankle at frame 855 of `mac-center-phone-ultra13-r-stress` with seed 22 (1.29 m) and frame 1278 of `mac-720-phone-main24-l-field` with seed 21 (1.23 m). The close reference also recorded an 8.05-second run of missed right wrist readings. These are diagnostic failures to reproduce before relying on performance in deep bends, difficult crops or occlusion.
