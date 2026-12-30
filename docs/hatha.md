# Measuring Mirror against known motion

The same 62.4-second sequence runs through two independent virtual cameras and the app's paired session. The benchmark reads the skeleton sent to each renderer. It can catch two views that agree with each other while placing a hand or rib cage in the wrong place.

[Narrow turns and cropped arrivals](hatha-v21.66.md), [turning after a bystander leaves](hatha-v21.65.md), [staggered returns and partially hidden guests](hatha-v21.64.md), [identity after an obstruction](hatha-v21.63.md), [repeated detections and overlapping people](hatha-v21.62.md), [distant groups and the last person in view](hatha-v21.60.md), [distant people sitting and turning](hatha-v21.59.md), [keeping distant people visible](hatha-v21.58.md), [partially hidden crossings and distant groups](hatha-v21.57.md), [ownership during crossings and dim arrivals](hatha-v21.56.md), [partial profiles and returning group members](hatha-v21.55.md), [group turns behind another person](hatha-v21.54.md), [partly hidden group members](hatha-v21.53.md), [group turns and back-facing people](hatha-v21.52.md), [groups in low light and identities after gaps](hatha-v21.51.md), [moving groups and distant people in dim light](hatha-v21.50.md), [delayed detections after a crossing](hatha-v21.49.md), [tracking through a shared occlusion](hatha-v21.48.md), [small groups at the frame edge](hatha-v21.47.md), [Distant group members](hatha-v21.46.md), [arm ownership in groups](hatha-v21.45.md), [returning shoulders and hips](hatha-v21.44.md), [reversed labels in groups](hatha-v21.43.md), [group occlusions and off-axis poses](hatha-v21.42.md), [group placement and identity tests](hatha-v21.41.md) and [earlier handoff tests](hatha-v21.40.md) cover crossings and the effect of the camera’s person selection on this benchmark. Since 21.40 the replay runs the same local identity tracker during both enrollment and movement.

## Run

Use the Apple silicon development setup in the [README](../README.md). From the repository root, run the reference matrix, a second random seed, or a single trace.

```sh
./scripts/test-hatha.sh build/tests 21
./scripts/test-hatha.sh build/tests 22
./scripts/test-hatha.sh build/tests 21 mac-1080-phone-ultra13-r-stress
```

The runner reuses a current test executable. Six workers write to `build/tests/hatha-<seed>/`. See `summary.csv` for one row per scenario, including rejected scans. The third command writes a subdirectory named after the case, with a per-joint CSV and one summary row. The trial name and the **run seed** reproduce a result. The seed in an individual row initializes that trial's noise generator.

For a quick check, the combined render suite already runs the six reference courses and writes `hatha.csv` plus a trace per course. The matrix exercises the tracker without opening either camera.

To compare a new sweep against the same conditions, run the comparison on a matching seed.

```sh
python3 scripts/compare-hatha.py docs/hatha-v21-seed-21.csv build/tests/hatha-21/summary.csv
```

The tool checks the trial names and recorded conditions before comparing rates and peak errors. A rejected scan has zero accuracy. It cannot earn an improvement in peak error by producing no samples. Review the largest regressions even when the mean improves. Keep the trajectory and scoring definitions fixed across comparisons.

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
- **Bend continuity** counts missing chest axes and errors above 32° separately for each view. A run of 450 ms loses an entire pose hold. The six reference courses and four specific oblique and moving-camera trials fail if either view misses over 5% of the samples or loses a whole hold.
- **Knee reversals** use a separate 400 mm threshold to identify gross depth errors. The report gives the lowest hit rate across the four knee and camera combinations and the longest continuous failure including missing observations. Both moving-crop regressions require 90% per knee and view, a gap under two seconds and peak error below 800 mm. The main accuracy score still uses 100 mm.
- **Attachment** checks active parent and child links through wrists and ankles, including hands and feet when rendered. A missing limb can lower coverage without creating a detached bone. Separate tests check finger motion, leg recovery, arm contact with a simplified rib volume and the Metal projection.
- **Evidence in each view** uses the raw inputs before the session can relabel or infer joints. A joint is local if detected in that feed within 100 ms, partner if recently detected only by the other camera, or hidden otherwise. Each group has its own count and hit fraction. An empty fraction means no samples. These labels describe which measurements were available. They cannot tell which ones the solver used.
- **Per-view continuity** scores chest-relative joint error below 100 mm, requires a live rig with positive opacity and a displayed frame at most 100 ms old, and excludes either endpoint of an arm link that enters the rib proxy. The longest miss continues across changes of evidence. A whole-body shift can pass this check. A tracked joint can also lie outside the crop. Read it alongside the world and pixel errors.
- **Rib crossings** count arm segments per camera per frame. The [audit](../Tests/HathaSupport.swift) finds the closest point of each rendered segment in a moving ellipsoid scaled by the fitted chest width, depth and length. A normalized distance below 0.999 counts, including a shoulder already inside. The separate `inside_sockets` count records these starts. The `rib_entries` count includes every forearm intrusion and an upper arm only when it travels more than 0.001 farther inward than its starting radius or the surface, whichever is smaller. A buried socket that moves deeper counts in both columns. The proxy does not measure individual mesh surfaces.
- **Hip direction** measures the directed 3D axis from the right hip socket to the left. An exact swap measures 180°. The report counts errors above 20°, absent axes and unusable exposures as misses. The angle percentile uses only available axes. Rotation about that axis, including front-to-back pelvic rock, is unobservable from the two sockets alone.

The [regression limits](../Tests/HathaMetrics.swift) apply per reference course. The runner also checks completeness, attachment, linking and mean accuracy of the standard camera configurations. The harder combinations are diagnostic. Their failures stay in the report even when those gates pass.

## Mirror 21.0 results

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

The largest misses in 21.0 included the right ankle at frame 855 of `mac-center-phone-ultra13-r-stress` with seed 22 (1.29 m) and frame 1278 of `mac-720-phone-main24-l-field` with seed 21 (1.23 m). The close reference also recorded an 8.05-second run of missed right wrist readings. These are diagnostic failures to reproduce before relying on performance in deep bends, difficult crops or occlusion.

## Mirror 21.1 results

The first two ankle errors followed a loss of torso pitch. In one replay, relabeling the arms separated a visible shoulder from its same-side hip. The solver can now recover bend direction from that original observation without using it to reassign limbs. In the other, a heading estimate disqualified a usable side view. A level front shoulder pair can now support another attempt at the calibrated side angle.

| Trial | Joint and frame | Largest error across both views before | After | Torso error at the 95th percentile over the trial |
| --- | --- | ---: | ---: | ---: |
| Seed 21, `mac-720-phone-main24-l-field` | Right ankle, plank 1278 | 1,227 mm | 537 mm | 103.9° → 24.2° |
| Seed 22, `mac-center-phone-ultra13-r-stress` | Right ankle, left lunge 855 | 1,291 mm | 172 mm | 103.0° → 19.3° |
| Seed 23, `mac-center-phone-main26-l-stress` | Left knee, low cobra 566 | 1,343 mm | 296 mm | 8.6° → 8.6° |
| Seed 23, `mac-center-phone-main26-l-field` | Left knee, low cobra 570 | 1,305 mm | 283 mm | 8.4° → 8.4° |

The first two baselines are from 21.0. The last two are from an intermediate replay after the first two corrections. Seed 23 exposed another failure when the ankle and side knee left the image. Two possible knee depths fit the same front pixel. The solver now checks the side crop and whether the implied thigh doubles back against the torso. During a brief loss of the profile hip, the last measured bend selects the depth branch of the front hip ray. An inferred pose cannot renew that time window.

Across frames 490–596 in those two moving trials, mean left knee error dropped from 743 to 137 mm and from 756 to 118 mm respectively. Each comparison has 188 located samples out of 214 before and after. All 26 absent samples still count as misses. Both trials now have their largest remaining error at the right wrist in frame 353.

Counting missing axes revealed a separate 467 ms profile loss near the start of the ultra-wide trial. An arm hid the hip as the subject moved away. The old shoulder span became too large to sample the chest. The profile can now check shoulder-to-knee distance against visible head spacing. A counterexample with fixed head and chest initially shrank the model 16.6% when the knees moved. Requiring the head spacing to favor the new scale brought that drift to zero in the fixture on both sides.

### Coverage and open failures

Four runs used seeds 21, 22, 23 and [20261217](hatha-v21.1-seed-20261217.csv). There were 552 trials, including repeated controls, 38 rejected scans, 887,328 scored frames and no detached active links. Each row below gives trials equal weight. The standard configurations are identical across seeds and shown once.

| Setup | Linked | Hip reference | Joints within 100 mm | All joints within 100 mm together |
| --- | ---: | ---: | ---: | ---: |
| Standard configurations | 36/36 | 36/36 | 98.74% | 86.36% |
| Hard motion after clean enrollment | 134/144 | 134/144 | 56.92% | 3.39% |
| Hard motion and difficult enrollment | 115/144 | 41/144 | 42.27% | 0.87% |

On the original 276 matched trials, 46 joint hit rates improved and three declined by at most 0.04 percentage points. Among comparable trials, peak joint error fell in 20 and rose in none. Continuity still regressed in places. The longest uninterrupted miss in seed 21’s plank case went from 45.87 s to 55.30 s. The largest planted ankle step in seed 22’s ultra-wide case went from 197 to 218 mm. The four focused tests cover specific failures. Passing them does not establish reliable full-body tracking.

The held-out seed 20261217 exposed a 1,351 mm left knee error in `mac-720-phone-crop-l-field`, frame 582, during the transition from low cobra to tabletop. The profile disappears before the error. At frame 590 the Mac projection is within one pixel but the world error is still 700 mm and the phone projection is 435 pixels off. Reproduce with `./scripts/test-hatha.sh build/tests 20261217 mac-720-phone-crop-l-field`. Keep this exposure gap separate from the shorter seed 23 crop when evaluating recovery.

### Body size diagnostic

The [size experiment](hatha-size-study.csv) isolates the scale assumed when evaluating chest-relative atlas coordinates. It leaves the tracker and all official scores unchanged. Each build ran at middle distance in all three outfits. The first 32 frames form the neutral hold. The following 1,216 frames per run provide the evaluation samples. Each percentage is a mean across outfits.

| Build | Original world score | With known shoulder width | With neutral camera rays | Triangulated |
| --- | ---: | ---: | ---: | ---: |
| Standard | 98.97% | 98.97% | 98.97% | 98.95% |
| Compact | 94.02% | 100% | 100% | 100% |
| Tall | 93.02% | 97.38% | 97.38% | 97.39% |
| Broad | 68.40% | 97.94% | 94.80% | 96.82% |

For the known-width comparison, multiply every rendered offset from the chest by the reference shoulder span divided by 320 mm. For the neutral estimate, take the median ratio of triangulated shoulder separation to shoulder separation in the Mac rig during the first hold. Freeze this multiplier for all later frames. In both calculations add back the unchanged triangulated chest position, count absent samples as misses and compare with the known world joints. The last column uses the two rendered rays per joint directly.

The known-width calculation uses privileged body dimensions. The neutral estimate requires known camera positions in millimeters. Neither is available from lens intrinsics alone. With the broad build, the neutral multiplier changed from 1.19 to 1.27 between the base and loose outfits. This points to checking independent metric information from the companion’s depth stream before making a live scale adjustment.

## Mirror 21.2 results

### Depth recovery

In seed 20261217, `mac-720-phone-crop-l-field`, the profile hip went out of view during low cobra. The last signed measurement expired after 450 ms. Mirror lost the forward bend even as the Mac continued to measure both shoulders and hips. Once the knee hold expired, a single returning knee could take the opposite depth solution. The Mac image alone could make that choice look correct.

The profile now establishes the sign of the bend and a personal reference for the relative widths of the hips and shoulders. Front-only measurements can extend the hold when the change in apparent hip width independently supports the bent solution. Only paired measurements can update the reference. Tests put the hips on the same image ray at upright and 48.46° bent, with a brief gap, both phone positions, three hip widths and a 10% detection bias after returning upright. Using a fixed atlas width in the first attempt could leave the entire 48.46° error after standing up.

A knee observed first by the Mac can now use both intersections of its viewing ray with the fixed thigh-length sphere. With both views available, a clear crop in the other camera can distinguish the two solutions at an oblique angle. The table reports the phone view on identical inputs.

| Frame and quantity | 21.1 | 21.2 |
| --- | ---: | ---: |
| 582, chest direction error | 50.96° | 0.96° |
| 582, left knee error | 1,351 mm | 190 mm |
| 590, left knee projection error | 435 px | 65 px |
| 1,315, right ankle error | 1,060 mm | 235 mm |
| 1,332, right knee error | 992 mm | 138 mm |

All 156 knee observations in frames 582–620 were locatable in both versions. Their mean error fell from 492 to 229 mm and the peak fell from 1,351 to 401 mm. The full trial still contains an 834 mm left ankle error at frame 510. At frame 1,269, during plank, the phone's hip axis is still 51.5° off while the chest is within 1.5°. A correct chest does not guarantee correct pelvic orientation.

### Arm regression controls

Changing the bend exposed an elbow depth error in seed 21, `mac-1080-phone-crop-r-field`. The wrist vanished from both rigs for 32 frames in an intermediate build. When a single elbow reading would put the wrist beyond reach, the tracker now tests the other elbow depth against a wrist triangulated from both feeds. The wrist stayed within 60 mm in both views throughout frames 749–780 in 21.1 and the final patch.

A more permissive correction reversed the elbow in both forward folds in two seed 23 trials. One used measurements 25 ms apart. The other treated an apparently shortened forearm as evidence of a reversed elbow. The final correction requires observations within 20 ms and excessive reach. Both trials now check the left elbow throughout both affected windows. A third test covers a wrist triangulated past full arm extension in seed 21, `mac-1080-phone-ultra13-r-stress`. Excluding that measurement from elbow depth selection kept peak elbow error under 92 mm during the following lunge and plank. These limits are empirical. The replays exercise the paired solver and rendered rig and provide no live-camera validation.

### Next reproducible failure

Seed 20261218, `mac-1080-phone-sensor26-r-stress`, exposes a different loss of depth during the move from low cobra to tabletop. The knee has no fresh detection in either camera. The ankle returns to the Mac first. Both 21.1 and 21.2 miss the left ankle by 1,755 mm in the Mac rig and 1,767 mm in the phone rig at frame 577. The Mac projection misses by just 21 pixels, compared with 597 pixels in the phone view. The first inferred knee can become the next frame's depth reference. Check the first ankle-only reconstruction near frame 562 and its subsequent use as a prior. A real deep knee bend must remain possible.

```sh
./scripts/test-hatha.sh build/tests 20261218 mac-1080-phone-sensor26-r-stress
```

### Matched trials

The six seeds were 21, 22, 23, 20261217, [20261218](hatha-v21.2-seed-20261218.csv) and 3121709. I ran the same synthetic inputs against 21.1 production sources and 21.2. The earlier sources with the expanded scoring reproduced the archived comparison metrics on all four previous seeds. The matrix included 828 trials per version with repeated controls, 53 rejected scans, 1,338,480 scored frames and zero detached active links. Scan outcomes and the 36 standard camera configurations stayed unchanged.

| Setup | 21.1 joints within 100 mm | 21.2 joints within 100 mm | 21.2 whole frames within 100 mm |
| --- | ---: | ---: | ---: |
| Standard camera configurations | 98.74% | 98.74% | 86.36% |
| 216 difficult trials after clean enrollment | 58.92% | 58.98% | 3.25% |
| 216 difficult trials with field enrollment | 43.35% | 43.38% | 0.75% |

Among the 775 completed trials, the peak knee error improved in 22 and increased in one by 17.5 mm. World hit rates improved in 105 and dropped in 24. The largest drop was 0.68 percentage points in seed 23, `mac-720-phone-sensor26-r-field`. Whole-frame accuracy there fell from 11.16% to 7.64%. The longest miss in seed 22, `mac-1080-phone-crop-l-stress`, grew from 10.5 to 12.6 seconds. Planted-ankle peaks, scale and hip-axis percentiles were unchanged. The largest planted step was still 641 mm. The largest velocity error was 28.3 m/s.

Each view had 386 proxy contacts. Every contact began with a socket inside the proxy. There were no additional inward entries. There were 967,856 joint samples per camera without recent detections on either feed. About 30.4% of those in the Mac rig and 29.2% in the phone rig passed the per-view check, compared with 85.0% and 82.0% when detected locally. These percentages pool samples and use the rounded per-trial rates. No displayed frame exceeded 100 ms in these trials. Stale-image rejection has a separate synthetic check.

## Mirror 21.3 results

### When one ankle returns first

In seed 20261218, `mac-1080-phone-sensor26-r-stress`, the Mac saw the left ankle before either feed recovered that knee. The ordinary monocular leg needed a local hip and omitted the entire chain. Its later depth guess folded the leg toward the chest. That guess then influenced the next frame.

A single ankle pixel leaves many possible depths. When neither a previous knee nor a local ankle fit survives, Mirror can now use a second clue. Both cameras must see the opposite knee and ankle within 50 ms of each other. The missing leg must be farther from the camera that lost the ankle. The tracker finds the depth along the observed ankle ray that best explains a roughly parallel stance, bounded by the two link lengths. It checks the implied foot separation in both views and whether the visible shin can reach the other ankle. This is an initialization estimate. Similar projections can still conceal an asymmetric pose.

Two counterexamples changed the implementation. A straight-leg fallback put a real crouch 647 mm off at the knee. A later version accepted a single profile ankle outlier and kept a roughly 300 mm error for 25 ticks. [Mirrored controls](../Tests/LegContinuityChecks.swift) now exercise a crouch, a raised foot, timing disagreement and both signs of a false ankle observation. In the clean paired crouch, both joints returned within 1 mm. The tracker rejected both corrupted observations, then recovered on the following tick. Without opposite-leg evidence the local crouch stayed within 78 mm.

| Frame 577, left ankle | 21.2 world error | 21.3 world error | 21.2 image error | 21.3 image error |
| --- | ---: | ---: | ---: | ---: |
| Mac | 1,755 mm | 345 mm | 20.6 px | 1.9 px |
| Phone | 1,767 mm | 418 mm | 596.6 px | 138.2 px |

Across frames 542–585, each joint had 48 of 88 locatable observations in 21.2 and all 88 in 21.3. Peak knee error fell from 1,035 to 299 mm and peak ankle error from 1,767 to 430 mm. [The test](../Tests/HathaMatrix.swift) requires every sample in both views. Neither version located the ankle on frames 586–620. With field enrollment, frame 577 still missed by 611 mm and 602 mm. A close match in one image remains weak evidence of correct depth.

### Matched trials and tradeoffs

The 21.2 and 21.3 matrices used seeds 21, 22, 23, 20261217, 20261218, 3121709, 172313 and 214137. The last two add new camera, build and clothing combinations on the existing motion. Repeated controls are included. Each version attempted 1,104 trials with 75 rejected scans and 1,776,528 scored frames. No active link detached. The 100 mm world hit rate stayed at 98.74% for standard pairings. Difficult pairings averaged 58.69% with clean enrollment and 42.29% with field enrollment. These are camera-free simulations using projected landmarks and synthetic silhouettes.

[Joint-level comparisons](hatha-v21.3-joints.csv) cover the 13 trials whose reported metrics changed. There were 872 newly located joint observations and none lost. Only 304 of those additions landed within 100 mm and 15 were at least 400 mm off. Across new and previously located samples, 340 observations entered the 100 mm band and 10 left it. All ten losses occurred at frames 916–919 in seed 172313, `mac-center-phone-sensor26-r-field`. On the original low cobra trial the right knee in the Mac view got 193 mm worse at frame 588. The planted-step and peak velocity metrics stayed unchanged. Residual errors include a 1,522 mm right ankle miss at frame 1328 of the field variant, when the phone still saw the ankle, and a 1,388 mm knee miss after a tracking gap in seed 214137, `mac-720-phone-crop-r-field`, frame 582.

To audit one changed trial, run the same named case for each build in separate output directories and pass the two per-joint files to the comparison tool. It checks the ground truth and evidence on each row. A recovered sample has a new world position. A hit has less than 100 mm of world error. Peak increase uses only samples locatable in both builds.

```sh
trial=mac-1080-phone-sensor26-r-stress
trace=hatha-20261218/$trial/$trial.csv
python3 scripts/compare-joints.py "build/before/$trace" "build/after/$trace"
```

### Why a planted foot can still jump

The 21.3 motion limits use the previous active leg. At 15 Hz on the phone and 30 Hz on the Mac, the paired solver can advance twice between scored frames. Seed 23 reproduced the same loss of history during both lunges. In a diagnostic build, the first update expired the leg, then an ankle returned just 8 ms later. The second update had no previous thigh or shin against which to bound the motion. Comparing only the displayed rigs hides that intermediate missing leg.

| Trial | Frame | Released 21.3 | Diagnostic with 67 ms more hold |
| --- | ---: | ---: | ---: |
| `mac-720-phone-sensor26-l-stress` | 818 | 640.93 mm planted step, phone | 7.88 mm |
| `mac-1080-phone-sensor26-l-stress` | 1586 | 28.32 m/s velocity error, Mac | 1.41 m/s |

The instrumented replay reproduced the original peak step within 0.001 mm and the velocity error within 0.001 m/s. Changing only the expiration delay isolated the discontinuity. That experiment stayed out of the release. It leaves a 207 mm planted step elsewhere in the first course and a 930 mm absolute miss elsewhere in the second. The next test should vary camera phase through expiry and track the last measured direction separately from display lifetime. A hidden prediction must not refresh its own timestamp.

## Mirror 21.4

### Leg visibility and motion

The earlier diagnostic reproduced two abrupt ankle jumps during lunges. Extending the time a leg stayed on screen moved the failure to a different camera offset. The [shared solver](../Sources/SharedLimbs.swift) now lets an expired leg disappear on schedule. It keeps the last thigh and shin angles relative to their parents for up to 67 ms from the last active pose. A blank update spends that time. It cannot renew it or draw a limb. A returning observation uses the existing angular speed constraint. With a usable ankle and two possible depths, the recent pose can also disambiguate the ray.

Two further failures appeared when changing the relative camera timing.

* At 8 and 15 ms, an early candidate selected an ankle about 128 mm from the hip. The hinge solver needed at least 138 mm at the scanned link lengths. It dropped the knee and ankle in both views, which made the maximum velocity look better. The ray solver now checks candidates against the same reach test used to construct the knee.
* Near half a Mac frame of offset, the pair can use the preceding Mac exposure. The phone still saw an ankle, but lacked its hip. The Mac still had that hip. When the cropped views supply complementary evidence within 50 ms, the calibrated lens can now update the ankle along its measured ray using depth from an active prior. The observation must agree with shin length and the motion limit. A lone ankle cannot restore an expired shoe.

[Controlled tests](../Tests/LegContinuityChecks.swift) cover either side, both camera roles, a hidden shin with the knee still visible, a changed stance after a long gap, a real 120 mm lift and a false ankle on the wrong side. The stationary ankle's maximum step across five timing offsets fell from 487.33 mm to 0.44 mm. With a visible knee and only the shin hidden, the maximum step was 0.013 mm.

### Camera timing

Append `-lead-N` to a single trial name to shift the phone exposure N milliseconds earlier during motion. The range is 0–32 ms. The scan stays fixed. For the 30 Hz Mac and 15 Hz phone runs below, the order of exposure and the noise draws stay the same. The phone observes the actual pose at its new timestamp. The trial keeps the original regression checks.

```sh
for ms in 0 2 8 15 16 17 18 19 21 29 32; do
    for mac in 720 1080; do
        ./scripts/test-hatha.sh build/tests 23 "mac-$mac-phone-sensor26-l-stress-lead-$ms"
    done
done
```

### Hip span during a bend

A separate failure occurred when an oblique view cut off the profile hips during a sustained bend. With only the front view, the same hip midpoint can fit either a deep hinge or standing upright. Mirror uses hip width relative to shoulder width to help distinguish the two. A short burst of noisy measurements just before the crop biased that reference. The model straightened and chose the wrong knee depth.

[SharedBody](../Sources/SharedBody.swift) now takes the median of up to nine distinct Mac exposures with paired depth evidence. A rejected hip sample can leave the recent reference intact for up to 450 ms during a measured bend. It cannot add an observation. The [hinge controls](../Tests/HingeChecks.swift) cover both camera sides, three widths, straightening and sustained bends, repeated exposures, and weak or absent hips. The high-level movement is ambiguous again if neither camera provides useful evidence.

For seed 214137, `mac-720-phone-crop-r-field`, frame 582, left knee error fell from 1,312 to 239 mm in the Mac view and 1,388 to 264 mm in the phone view. The phone's chest error fell from 51° to 10°. Phone reprojection error fell from 820 to 96 pixels while the Mac error rose from 41 to 46 pixels. Both ankles were still missing.

### Timing results and limits

The [paired timing record](hatha-v21.4-phase.csv) compares the same seed 23 motion from 21.3 and 21.4 across 11 offsets per camera setup. In three seven-frame windows around the two lunges, missing observations fell from 120 to zero out of 924 scored knee and ankle projections. At frame 818 with the 720 camera, the largest planted right ankle step across offsets fell from 669 to 33 mm. At the original 8 ms offset the phone step fell from 641 to 4 mm. The foot was still 201 mm away from its true position. At frame 1586 with the 1080 camera the Mac's ankle velocity error fell from 28.32 to 1.55 m/s.

The ten-seed run added 193875 and 2572026 to the previous eight seeds. Each version attempted 1,380 camera-free trials with 90 rejected scans, 2,227,680 scored frames and zero detached links. The standard camera mean stayed at 98.7447% of joints within 100 mm. Difficult trials changed from 58.9095% to 58.9165% with clean enrollment and 42.1805% to 42.1856% with field enrollment. The number of unlocated joint observations fell by 9,480. Fully located frames increased by 1,311, but two fewer frames had every joint within 100 mm. Rib crossings stayed at 619 per view.

Remaining synthetic failures to reproduce include the following.

* Seed 22, `mac-720-phone-sensor-l-field`, frame 350. The peak planted step rose from 113 to 226 mm and the 95th percentile pixel error rose from 151 to 193. Only 19 of 560 newly visible knee samples across the full 22 timing traces landed within 100 mm.
* Seed 3121709, `mac-1080-phone-main26-r-stress`. There were 64 more missing observations and the longest failure increased from 13.23 to 14.03 s.
* Seed 20261218, `mac-1080-phone-sensor26-r-field`. Mac left ankle error rose from 123 to 386 mm in plank at frame 489. At frame 1328 the phone still missed the right ankle by 1,522 mm. A separate unpublished experiment using a single camera ray reduced this to 541 mm while the pelvis was still about 360 mm off. Check pelvic depth and both sides before extending the fallback.

## Mirror 21.7 — recovering a bend when the profile fit fails

In seed 20261218, `mac-1080-phone-sensor26-r-field`, a tall mannequin in loose clothing moves past a phone 73° from the Mac. During low cobra, the phone could see the shoulder and hip on one side. Its filtered body scale made that flank look too long and the projected shoulder gap too wide for a profile. Losing the pitch cue turned the chest upright. The ankle depth then reversed. A two-dimensional wrist or ankle match alone cannot establish depth.

The paired solver now checks the apparent shoulder span against the visible flank, correcting for the distance from the lens center. Recovery needs a fresh calibrated profile, nearly level front shoulders and no gross disagreement with measured frontal hip height. A rejected fit contributes only the direction of the bend. A separate leg fallback takes two projected link directions from a clear profile when neither local fit can reach the ankle. It retains the fitted segment lengths and rejects an impossible knee fold.

In the ordinary 8 ms run, the right ankle error at frame 1328 fell from 1,510 to 280 mm on the Mac and from 1,522 to 386 mm on the phone. Across frames 1325–1331 the worst hip-to-ankle direction error dropped from 93° to 5° on the Mac and from 97° to 20° on the phone. The ankle center had passed 444 mm below the virtual floor on the Mac and 521 mm below it on the phone. Both views now keep it above the floor through that window. The improvement in direction still leaves appreciable placement error.

### Planted feet and timing

Seed 22, `mac-720-phone-sensor-l-field`, lost the right knee during half lift. Intersecting a visible ankle ray with a sphere around the predicted knee could suddenly pick the other depth. When both leg offsets are upright and keeping depth explains the same pixel with less than half the motion, the solver rejects a jump greater than 0.32 shin lengths. With only an ankle check, seed 23, `mac-720-phone-crop-r-field`, deferred a correction to frame 887, increasing the peak step from 215 to 333 mm. Requiring the thigh to be upright too restored the 215 mm result. The test covers the return of the second camera's observation.

A second counterexample came from seed 23, `mac-720-phone-ultra13-r-stress`. In plank, using the phone direction alone moved the right foot 264 mm in one frame. Refusing every profile recovery when the Mac saw a knee solved that case but lost accuracy in low cobra at 14, 15 and 17 ms. The final check projects the proposed knee back into the other camera at the candidate depth. It rejects a miss greater than 0.32 thigh lengths. At frame 509 the Mac foot step returned to about 5 mm. The peak for the whole course was 194 mm.

The [timing comparison](hatha-v21.7-phase.csv) varies the phone lead by one millisecond from 0 through 32 ms. Each row combines whole-course measures with a window of right ankle samples per lens. Velocity is the change in world position error per second between consecutive display ticks in the window. A blank planted step indicates a moving target. Append `-lead-12` to a course name to reproduce the 12 ms variant.

In low cobra, frames 1325–1331, the right ankle was missing in 132 of 462 observations across the 33 timings and both lenses. All 462 are now present. Peak error across those observations fell from 1,547 to 457 mm. The longest uninterrupted thorax error over 32° in any of those runs fell from 5.27 to 0.67 seconds. In half lift, frames 349–370, peak planted step fell from 232 to 120 mm and peak right ankle error fell from 637 to 288 mm. The timing limits are empirical regression checks. At zero offset the Mac’s peak position error rose from 174 to 184 mm even as the peak step dropped. At the original 8 ms offset the Mac step at frame 350 fell from 226 to 10.5 mm. The ankle was still 281 mm off target.

### Checking placement independently of the fitted ribs

The previous collision correction could steer an arm around the ribs only after the socket was outside the rib envelope. The new correction rotates the collarbone and shoulder blade together around the sternum. The rigid links stay attached. A bilateral shoulder depression test checks socket clearance and collar motion through 324 samples with two moving torso shapes.

The solver and the original collision counter use the same ellipsoid. The [limb audit](../scripts/audit-limbs.py) also compares arm segments with the two torso capsules used to generate the mannequin's occlusion. Those capsules follow the true shoulders and hips, independently of the fitted torso. For each upper arm or forearm it reports the extra penetration in mm over that of the same oracle segment, clipped at zero. Missing endpoints count separately. This measures misplacement relative to the target body. Neither test checks full mesh intersections.

```sh
case_name=mac-1080-phone-sensor26-r-field
./scripts/test-hatha.sh build/tests 20261218 "$case_name"
trace="build/tests/hatha-20261218/$case_name/$case_name.csv"
python3 scripts/audit-limbs.py --self-test
python3 scripts/audit-limbs.py "$trace" --build tall --start 1325 --end 1331
```

In the low-cobra course the mean excess penetration over 14,000 located arm segments fell from 6.13 to 5.82 mm across the two views. Another 976 segments were missing in each version. The peak rose from 95.72 to 99.33 mm. At frame 769 in downward dog, the Mac left shoulder moved from 86 to 122 mm off target even though the chest direction error dropped from 43° to 5°. Check the absolute torso anchor alongside the relative pose on the next pass.

### Comparison set

The [summary](hatha-v21.7.csv) separates the ten earlier seeds (21, 22, 23, 20261217, 20261218, 3121709, 214137, 172313, 193875, 2572026) from a new run with seed 217019. For the 21.6 baseline, the two principal seeds 20261218 and 22 were rerun and matched the 21.4 summaries byte for byte. The other eight reused the previous tracking baseline. The intervening releases affected practice lighting. Seed 217019 ran directly against both 21.6 and 21.7.

Counts are sums. Course hit rates include a zero for rejected scans. Mean percentiles weight each scored course once. Support rates weight the rounded per-lens hit fractions by sample count. The reference and ordinary device rows repeat the same controls across seeds. They do not represent new independent hardware measurements. The synthetic tracker observes landmarks and silhouettes. No cameras were used.

Across 1,518 trials per version, both rejected 98 scans and scored 2,452,320 frames. No drawn chains detached. Fitted rib crossings fell from 627 per view to zero. The fraction of joints within 100 mm barely changed, from 72.22563% to 72.22807% on the ten repeat seeds and from 74.41188% to 74.41210% on the fresh seed. The worst position error fell from 1,522 to 1,283 mm. The remaining maximum is the left ankle at frame 515 of seed 20261217, `mac-720-phone-crop-r-stress`. Two other maxima persisted on that ankle. The Mac recorded a 477 mm planted step at frame 1318 of seed 23, `mac-center-phone-sensor26-r-stress`, and the phone recorded 16.83 m/s of velocity error at frame 1594 of seed 21, `mac-center-phone-sensor-r-stress`.

## Mirror 21.8 — separating perspective from pelvic rotation

In the front view of a deep fold, the pelvis moves farther from the lens than the shoulders. In the planted-foot failure the camera saw about 74 px between hips. The solver expected 103 px at shoulder depth. With only one hip visible in profile, it interpreted that difference as roughly 44° of rotation and carried the leg sideways.

[PairedPose](../Sources/PairedPose.swift) now uses the same trunk direction as the rendered body. For forward bends it divides the expected frontal span by `1 + depth / range`. The depth fraction comes from the profile chord, torso proportions, shoulder scale and frontal focal length. A conflicting upright front view vetoes the adjustment. Losing one front shoulder alone no longer resets that correction. Hip level continues to use the vertical component of the socket line.

[Leg tracking](../Sources/SharedLimbs.swift) evaluates intermediate depths along a lone profile ray when the two sphere intersections diverge. With a held front torso and a live side fit, the front hip and leg can still establish direction. A link pointing against the image measurement can recover in the sagittal plane through the hip. An ankle direction alone preserves prior bend when available. If the knee is hidden but both ankle rays are fresh, a reachable stereo ankle can supersede the transported knee. This fallback allows a vertical disagreement up to the larger of the ordinary range allowance and 30% of shin length. It remains an estimate.

### What changed in the three largest failures

The values below are maxima over both views inside the listed windows at the usual 8 ms phone lead. The joint is the left ankle throughout. The movement column uses consecutive display ticks within the window.

| Seed and course | Frames | Position error, 21.7 → 21.8 | Movement, 21.7 → 21.8 |
| --- | --- | --- | --- |
| 23 `mac-center-phone-sensor26-r-stress` | 1312–1354 | 920 → 142 mm | Planted step 477 → 43 mm |
| 21 `mac-center-phone-sensor-r-stress` | 1588–1605 | 760 → 311 mm | Velocity error 16.83 → 4.87 m/s |
| 20261217 `mac-720-phone-crop-r-stress` | 488–562 | 1,283 → 556 mm | Velocity error 2.65 → 2.56 m/s |

The crop still loses 30 of the 75 ankle samples per view at this timing. The other two windows retain every sample. A separate [control](../Tests/HingeChecks.swift) holds a 78° fold and moves the foot 240 mm sideways, then turns the pelvis 24° with both feet planted. It runs on both sides with and without the profile leg. Another control moves a leg through 18° with a 90° knee bend, an inverted local ankle estimate and both knee measurements missing. This isolates recovery given an exact prior bend.

### Between display ticks

```sh
./scripts/test-hatha.sh build/tests 23 mac-center-phone-sensor26-r-stress-lead-8
python3 scripts/audit-leg-phase.py build/tests/check > build/tests/leg-phase.csv
MIRROR_HATHA_NOISE_SEED=97462 ./scripts/test-hatha.sh build/tests 218901
```

The [timing sweep](hatha-v21.8-phase.csv) varies the phone lead from 0 to 32 ms at 1 ms intervals for each window. Each named trace prints `HathaLeg` rows after scoring both rendered rigs at every submitted exposure, including the phone updates between Mac ticks. The three cases above use their named windows. Other named traces cover the whole motion. A tied timestamp counts toward displacement and direction peaks but contributes no duration or velocity. Missing endpoints break continuity and have separate counts.

In the CSV, fields before the first `mac_ankle` field describe the whole course. Within each lens and joint, `peak_mm`, `speed`, `step_mm` and `missing` refer to display ticks in the window. Blank planted steps indicate no eligible pair. Fields ending in `_n` and the angle and displacement maxima include intermediate updates. Knee angles measure directed thighs, ankle angles measure directed shins, and `step_max_mm` measures change in world position error. The comparison uses the new observer against the 21.7 solver before introducing the regression limits.

Across 33 timings, the crop produced 8,316 thigh and 2,480 shin directions more than 90° from truth in 21.7. Neither occurred in this window in 21.8. The counts sum both views of the shared estimate, including consecutive exposures, so they are correlated. Missing directions stayed at 36 for the thigh and 3,994 for the shin. The worst remaining thigh direction error was 87.33°. Across those same timings the peak planted jump in the seed 23 window fell from 490 to 92 mm. The seed 21 peak velocity error fell from 17.13 to 5.13 m/s.

Two pilot regressions have their own display checks at 8 ms. At frames 920–934 of seed 20261218, `mac-1080-phone-sensor-r-field`, losing the front shoulder baseline briefly reverted the expected hip width from 103 to 148 px. Keeping the profile correction brought the window's peak right ankle velocity error from 11.41 to 3.94 m/s. At frame 1559 of seed 217019, `mac-center-phone-sensor-r-stress`, both cameras saw the left ankle before the knee. A local fit rejected its shin and cost the pair the second ray. Recovering the stereo ankle cut that pilot error from 1,071 to 288 mm. The original 21.7 frame still did better at 186 mm. The full course peak fell from 673 mm in 21.7 to 654 mm in 21.8, now at frame 1211.

### Coverage and remaining errors

The [comparison](hatha-v21.8.csv) repeats the eleven 21.7 seeds and separately runs configuration seed 218901 with noise seed 97462. The original generator reused the configuration stream for pixel noise. The independent mode assigns a SplitMix64 seed to each placement, retaining identical motion noise for matched stress and field cases. The 21.7 source was replayed with that same new input generator. Historical windows remain tied to their original inputs. The cohorts share the same 39 poses and repeat the ordinary reference and device controls.

| Cohort | Frames per version | World joints within 100 mm | Mean per-course p95 world error | Mean per-course p95 hip axis error |
| --- | ---: | ---: | ---: | ---: |
| Eleven repeated seeds | 2,452,320 | 72.43 → 72.87% | 156.23 → 151.13 mm | 21.12 → 13.98° |
| Independent configuration and noise | 226,512 | 73.99 → 74.42% | 158.77 → 154.42 mm | 22.22 → 13.79° |

Across both cohorts, 105 of 1,656 scans were rejected in each version. Neither version detached a drawn link or crossed the rib proxy. The accepted trials still contain large misses. In the repeat set, the largest planted foot step is now 469 mm on the right ankle at frame 976 of 214137, `mac-1080-phone-sensor26-l-stress`. The new noise seed exposes a 1,820 mm right ankle error at frame 1273 of `mac-720-phone-crop-r-field`. In the repeat set, the right ankle in the Mac view also fails the accuracy or availability check throughout seed 172313, `mac-720-phone-main26-l-field`. These tests measure tracking against known synthetic landmarks and masks. They do not measure the camera detector or validate the model on a particular person.

The separate segment audit still finds proxy overlap and floor excursions. For example the largest below-floor distance on the four traced courses fell from 357 to 295 mm on the seed 20261218 trace, while the seed 23 trace went from 240 to 288 mm. The no-crossing result above describes the original benchmark's specific rib test. It does not establish clean contact over the complete anatomy.

## Mirror 21.9 — keeping a bend through camera handoff

In the moving plank, the right ankle missed by 1,820 mm in the phone view at frame 1273. The two shoulder-center rays passed within 2.6 mm and the right shoulder itself was within 13 mm. The error was already present relative to the chest. The first visible failure was in the Mac's thorax direction, while the phone had no torso anchor.

The last profile measurement at the ordinary 8 ms lead arrived at frame 1229. The Mac's first complete hip pair came later, so the previous filter had never learned the relative hip width during this bend. At frame 1243 its 450 ms history expired. It straightened the chest despite a projected shoulder-to-pelvis span of just 29 px against an expected length near 180 px. The pelvis and the hidden leg went with it.

The frontal hip ray intersects the sphere of possible pelvis positions twice. If both solutions require a deep bend, a fresh measurement can sustain the previously observed direction. The solver also tests the smaller scale supported by the visible shoulders. That check lets a shorter subject stand up even when the old fit overestimates scale by 25%. Ambiguous cases still require the independent hip width reference. At several exposure offsets neither camera saw both hips for a tick. The solver keeps the previous timestamp through that gap. A missing measurement cannot extend the deadline.

Two other failures were independent of the trunk.

* **Chair.** Two candidate leg positions exceeded the same movement cap. The old score treated a reversal of the shin like a smaller adjustment. Applying a logarithmic penalty to all travel fixed the chair but made an existing cropped leg test worse, from 139 to 619 mm. The final version keeps the translation cap and applies the extra penalty only to the change in the shin vector. The crop test returned to 139 mm. On frame 976 the planted right ankle's step fell from 469 to 83 mm.
* **Lunge.** An ankle returned from a single camera after the shared shin had expired. The solver had combined the retained knee with an ankle from a different depth origin. It now transfers the local depth difference from knee to ankle. The left ankle's error on frame 1224 fell from 1,212 to 513 mm in the phone view.

### Reproduce

```sh
MIRROR_HATHA_NOISE_SEED=97462 scripts/test-hatha.sh build/tests 218901 mac-720-phone-crop-r-field
scripts/test-hatha.sh build/tests 214137 mac-1080-phone-sensor26-l-stress
scripts/test-hatha.sh build/tests 172313 mac-center-phone-crop-l-stress
python3 scripts/audit-leg-phase.py build/tests/check --recovery > build/tests/recovery.csv
python3 scripts/audit-leg-phase.py build/tests/check > build/tests/prior-windows.csv
```

The [handoff comparison](hatha-v21.9-phase.csv) uses the same observer on both versions. The old solver was run with the new observation windows before applying the new limits. Each row uses a phone lead of 0 through 32 ms, with 8 ms as the ordinary setting. Both views share a pose and these timing variations are correlated. Peak angles include intermediate phone updates. Joint position errors and planted steps use Mac display ticks. Each peak spans both views and all 33 timings.

| Trial and frame range | Measure | 21.8 | 21.9 |
| --- | --- | ---: | ---: |
| Plank 1232–1278 | Peak thorax direction error | 80.46° | 11.78° |
| Plank 1232–1278 | Peak located right ankle error | 1,927 mm | 711 mm |
| Chair 966–990 | Largest planted ankle step | 477 mm | 90 mm |
| Chair 966–990 | Peak right ankle velocity error | 14.31 m/s | 2.70 m/s |
| Lunge 1210–1230 | Peak located left ankle error | 1,245 mm | 560 mm |

The Mac retained a measurable thorax through the plank. Absolute joint position still requires both shoulder anchors. Each view lacks a world-space ankle for 41 of the 47 display ticks in that interval in both versions. The lunge has 30 missing world-space ankle samples across both views and all timings in each version. The maximum plank ankle velocity error at display ticks increased from 2.94 to 3.94 m/s during recovery. The improvement in angular stability leaves a substantial unresolved depth ambiguity.

### Checking the recovery itself

The first revision improved the three target windows but increased the worst planted ankle jump in the repeat set to 503 mm. It postponed a depth correction until the thigh and shin rotated together. Each link obeyed its angular limit. Their endpoint still moved half a meter. For instance, at frame 1796 of the upward salute in seed 172313, the Mac's observations were the only ones constraining the knee and ankle. The earlier solver spread the correction over two updates. The first revision took almost all of it in one.

The final solver applies the existing ankle travel budget in the pelvis frame when one camera supplies both points and the previous and proposed legs point down. It tests reachability before applying the limit. A pilot that applied the budget to horizontal legs as well failed the low cobra test on seed 20261218. The budget is applied before projection back onto the two links, so it does not guarantee an upper bound on world motion.

These are the largest single steps for the specified planted ankle over the entire interval, taking the worse of both views at the ordinary 8 ms lead. Every position and every adjacent pair could be scored. Position and velocity checks on the first two intervals run in the matrix. The third is an adverse comparison.

| Course | Frames | Ankle | 21.8 | First revision | 21.9 |
| --- | --- | --- | ---: | ---: | ---: |
| 2572026 `mac-center-phone-sensor-l-field` | 292–322 | Right | 395 mm | 503 mm | 193 mm |
| 172313 `mac-center-phone-sensor-l-stress` | 1780–1812 | Right | 260 mm | 482 mm | 264 mm |
| 23 `mac-720-phone-sensor-r-field` | 1012–1030 | Left | 269 mm | 444 mm | 303 mm |

A shorter step can still be part of a large slide. The [independent limb audit](../scripts/audit-limbs.py) now measures the largest displacement between any two positions up to 200 ms apart. All intervening oracle positions must stay within 0.01 mm of one another. An unavailable estimate anywhere in an interval counts that interval as missing. This is endpoint distance at Mac ticks, including any movement of the common anchor. The two views are correlated. The audit also runs on a trace clipped to a single hold.

```sh
python3 scripts/audit-limbs.py build/tests/hatha-214137/mac-1080-phone-sensor26-l-stress/mac-1080-phone-sensor26-l-stress.csv --start 966 --end 990 --side right
```

At the ordinary lead in the chair regression (214137), the largest 200 ms displacement fell from 474 to 92 mm. Across the other three windows above, the corresponding changes were 395 to 344 mm, 564 to 477 mm and 428 to 471 mm. The last case regressed. At frames 1016–1022 the phone ankle depth error changed by 458 mm while the corresponding hip depth error changed by only 27 mm.

A separate diagnostic copied the visible phone knee and ankle coordinates to the corresponding missing joints during each of these three intervals. It changed only the confidence of those extra points. With the points absent, the observer reproduced the table above. On seed 172313 the largest 200 ms slide measured 358 mm at confidence 0.49 and 35 mm at 0.50. A joint can count toward the number of views at 0.25 but only supplies a ray at 0.50. The large change at the threshold shows how much depth information is available when the legs overlap in the side view. Copying coordinates is unsafe when the farther leg actually moves. The next comparison should include one foot stepping away while the other stays planted. These diagnostic substitutions were excluded from the release matrix.

### Full matrix

The [matched results](hatha-v21.9.csv) repeat all twelve 21.8 seeds. Two additional configuration and noise pairs were inspected before the last correction. A third pair was reserved for the final comparison. The held-out pair changes placement, body, clothing, trajectory and noise draws within the existing generator. It shares the pose sequence, control cases and body designs. The timing sweep changes the lead during motion after the neutral scan. The scan itself starts with the ordinary 8 ms offset.

```sh
MIRROR_HATHA_NOISE_SEED=661615 scripts/test-hatha.sh build/tests 219119
MIRROR_HATHA_NOISE_SEED=394529 scripts/test-hatha.sh build/tests 219203
MIRROR_HATHA_NOISE_SEED=804231 scripts/test-hatha.sh build/tests 219310
```

Each of the 138 trials per seed gets equal weight in the world hit rate, including zero for a rejected scan. The other columns average the per-trial statistics for trials with measurements. The CSV includes the number of trials that supply each motion peak. Per-view evidence rates pool the samples for that evidence group.

| Cohort | Frames per version | World joints within 100 mm | Mean p95 world error | Mean peak planted step | Mean peak velocity error |
| --- | ---: | ---: | ---: | ---: | ---: |
| Twelve repeats | 2,678,832 | 73.003 → 73.013% | 151.41 → 150.84 mm | 132.81 → 122.77 mm | 5.158 → 4.986 m/s |
| Two additional seeds | 449,280 | 72.914 → 72.923% | 152.72 → 152.34 mm | 128.90 → 119.47 mm | 5.154 → 4.998 m/s |
| Held out | 220,896 | 70.726 → 70.737% | 154.11 → 153.54 mm | 120.93 → 113.43 mm | 5.110 → 4.924 m/s |

Both versions rejected the same 131 of 2,070 trials and scored 3,349,008 frames. World accuracy changed little, from 72.84% to 72.85%. The number of missing joint observations increased by 74 to 3,270,551. World positions were unavailable for 3,648,010 samples, up 64. The repeat set's mean per-trial p95 scale error stayed at 11.378%. The 99 previous timing checks passed alongside the 99 new checks. In those earlier windows the worst available Mac ankle error still rose from 600 to 607 mm.

Of 1,739 trials with planted steps, 296 had a smaller maximum step and 42 had a larger one. The worst increase was 131 to 235 mm in seed 22, `mac-1080-phone-crop-r-stress`. The largest remaining step was 441 mm on the phone at frame 826 of seed 3121709, `mac-720-phone-sensor-l-stress`. The worst absolute miss in 21.9 was the right knee at frame 579 of 219203, `mac-720-phone-crop-r-stress`, at 1,280 mm in both versions. The worst wrist velocity error remained 16.09 m/s on the Mac at frame 1692 of 217019, `mac-center-phone-sensor-l-stress`. The held-out run also has a Mac right ankle failing the accuracy or availability test for the whole 62.4 seconds in `mac-720-phone-main26-l-stress`.

Neither version showed a detached link or a crossing of the fitted rib proxy. The independent audit on the six timing courses and the 20261218 low cobra course found up to 99 mm of excess arm intrusion into the oracle torso proxy and an ankle as far as 422 mm below the floor in both versions. These are synthetic landmark and silhouette trials. They leave substantial errors under occlusion and do not measure live detector accuracy.

## Mirror 21.10 — knee depth and foot placement through occlusion

The largest reproducible miss occurred as the profile disappeared during a deep bend. The solver was using the smoothed chest direction to decide whether the next frontal measurement could still be a bend. That direction could fall below the acceptance threshold during smoothing. The next visible knee then appeared on the other side of the hip.

The tracker now remembers the last measured trunk direction with its original timestamp. A frontal measurement still needs independent evidence to extend the history. When both depth solutions imply a bend, or the profile measures shoulders below the hips, the trunk and pelvis follow the same direction before their motion limits. Either camera can now supply the lone ray if its partner is live but lacks a supported shoulder origin.

Two additional constraints matter for the legs.

- On first reacquisition without an ankle, a knee folded toward the chest can be real. Without a crop, the tracker tests the extended alternative only when the visible profile knee on the other side supports a possible overlap. The new knee remains on its own measured ray. The lunge below was a counterexample to always preferring extension.
- A planted leg seen only from the front may have two widely separated depths. The solver also tries the point on that ray closest to the previous joint, provided the link length differs by less than 6%. An 18% allowance produced a 288 mm step in Chair with a 28 ms phone lead. The final rig still enforces the link length. When a knee is constrained by just one camera and the other camera sees the ankle, the shin aims from the knee after its motion limit.

### Reproduction and matched windows

Run the combined checks and the following four matrices. Each named course can also be supplied as the last argument to get the per-view joint CSV. The two phase audits cover 0 through 32 ms at one millisecond intervals.

```sh
scripts/test-render.sh build/tests/fixtures build/tests
MIRROR_HATHA_NOISE_SEED=394529 scripts/test-hatha.sh build/tests 219203
scripts/test-hatha.sh build/tests 217019
scripts/test-hatha.sh build/tests 3121709
MIRROR_HATHA_NOISE_SEED=127041 scripts/test-hatha.sh build/tests 211038
python3 scripts/audit-leg-phase.py build/tests/check
python3 scripts/audit-leg-phase.py build/tests/check --recovery
```

The largest world error in millimeters across both views is shown below. Each regression checks every display sample in the stated interval. Missing samples fail the check. Gaps before the returning leg enters the interval still count in the full course.

| Seed and course | Joint | Frames | 21.9 | 21.10 |
| --- | --- | --- | ---: | ---: |
| 219203 mac-720-phone-crop-r-stress | Right knee | 579–596 | 1,280 | 181 |
| 219203 mac-720-phone-crop-r-stress | Right knee | 1252–1260 | 81 | 81 |
| 217019 mac-1080-phone-crop-r-field | Left knee | 588–606 | 1,112 | 248 |
| 3121709 mac-720-phone-sensor-l-stress | Right ankle | 824–838 | 603 | 183 |

### Independent steps

[The step fixture](../Tests/LegOcclusionChecks.swift) supplies exact torso placement and scale to isolate leg recovery. A second set drops the far knee and ankle during swing or after landing when the feet can be 220 mm apart. Simply borrowing the near foot's profile position pulled the planted foot along with it. The fixture measures rendered positions in both panes, link attachment, and planted travel over intervals of up to 200 ms.

| Cases | 21.9 failing | 21.10 failing | Peak planted error | Peak 200 ms travel | Peak swing error |
| --- | ---: | ---: | ---: | ---: | ---: |
| 160 profile overlaps | 128 | 0 | 80 → 59 mm | 141 → 58 mm | 144 → 64 mm |
| 128 oblique dropouts | 80 | 0 | 105 → 81 mm | 175 → 81 mm | 114 → 85 mm |

The baseline counts come from replaying the fixture with the four error bounds collected instead of stopping on the first breach. These trials omit detector and body-fit errors. They do not establish real-world accuracy.

### Timing and remaining limits

All 198 timing variations met their existing limits. In the seed 21 lunge window the largest knee error dropped from 333 to 159 mm. In the 214137 Chair window the largest ankle step increased from 90 to 110 mm. The limit remains 175 mm. A separate occlusion control caught a 122 mm step when the knee returned one update before the full stereo leg. Re-aiming the shin from the constrained knee restored the course maximum to 95 mm. The existing 110 mm limit still applies.

Across eight deliberately difficult traces, the largest planted displacement over 200 ms fell from 547 to 524 mm. In the specific 3121709 return at frames 824–838 it fell from 547 to 114 mm. The same traces still reached 438 mm below the floor and 88 mm excess arm penetration into the independent torso proxy. A clean link-attachment check can miss large errors like these. Seed 217019, mac-center-phone-sensor-l-stress, still has a 16.09 m/s wrist velocity error near frame 1692. That wrist return and floor contact are priorities for another pass.

### Matched matrix

The [per-tier comparison](hatha-v21.10.csv) includes three repeated seeds and one withheld configuration and noise pair. The comparison uses the same 138 trials per seed, with rejected scans scored as zero for the joint hit rate. Other columns average the indicated per-course statistic over scored courses. This checkpoint covers a subset of the historical seeds.

| Cohort | Frames per version | World joints within 100 mm | Mean p95 world error | Mean p95 chest angle error | Mean peak velocity error |
| --- | ---: | ---: | ---: | ---: | ---: |
| Repeat | 675,792 | 73.77 → 74.18% | 150.57 → 142.75 mm | 7.14 → 7.10° | 4.99 → 4.93 m/s |
| Held out | 224,640 | 72.01 → 72.43% | 157.81 → 148.59 mm | 6.91 → 6.88° | 4.85 → 4.87 m/s |

Both versions rejected 31 of 552 trials and scored 900,432 frames. Missing joint samples went from 909,806 to 908,520. Samples without a world position, including lost camera anchors, went from 1,019,058 to 1,017,782. The CSV separates self-visible, partner-only and hidden samples for each lens. No camera input or personal recordings were used.

The mean p95 scale error was unchanged at 11.00% on repeats and 12.23% on the withheld seed. Neither build detached a link or reported a crossing of the fitted rib proxy. The largest increase in a course maximum was the right ankle in seed 3121709, mac-center-phone-main24-l-stress. The peak went from 489 mm at frame 1377 to 597 mm at frame 1571. Preserve both windows in the next comparison.

## Mirror 21.11 — keeping the chest oriented during a forward bend

A tilted shoulder line and a sloping spine are separate errors. In a paired fold, both views could agree to within 0.05° while placing the shoulders more than 34° off their known direction. The same error occurred after a six-angle Sweep ended with a hips warning and when the replay skipped Sweep entirely. This isolates a tracking failure independent of calibration completion. The tests do not identify which landmarks were lost in a particular live frame.

The solver now accounts for the viewing direction at each measured joint pair. With enough evidence, it reconstructs the shoulder line and the direction toward the hips together, then applies the usual motion limits to the resulting chest orientation. When the Mac sees only part of the torso, the profile can still supply the direction of the bend. The solver keeps the unobserved lateral displacement consistent with that bend. During a deep fold, the two projected body axes together provide a scale estimate even when the projected height approaches zero.

### Simulated movements

Run `scripts/test-render.sh` for the permanent checks. The paired reach tests place the phone on either side at 65°, 74°, 90° and 103°. They vary the timing of the crop and the shoulder errors, with a 10 or 38 ms offset between exposures. The Mac loses the hips and may see a narrow shoulder pair, then one shoulder. The phone loses the far shoulder and in some runs one hip. Two controls use real 62° turns with the face remaining toward the Mac.

The comparison uses the 21.10 solver and the new fixtures, with failure reporting in place of early termination for that baseline. A missing view counts as a missing pair. Angular and pixel maxima include only available measurements. The oblique tests cover five bends per side from 73° to 120°, with and without a failed Sweep. The settled measurements and the full motion have separate checks.

| Replay and measure | 21.10 | 21.11 |
| --- | ---: | ---: |
| Twelve cropped reaches, missing frame pairs out of 1,404 | 174 | 0 |
| Largest lateral step of a Mac spine guide point, 1280 × 720 | 43.6 px | 6.9 px |
| Largest chest transverse axis error during the reaches | 74.6° | 4.0° |
| Largest error in the phone's projected spine direction | 111.5° | 12.5° |
| Largest held or recovered error in the two real turns | 3.0° | 2.4° |
| Four off-axis bends, largest false shoulder roll | 88.2° | 4.5° |
| Twenty oblique bends, missing frame pairs out of 1,900 | 252 | 0 |
| Largest settled oblique shoulder axis error | 34.3° | 3.8° |
| Largest settled oblique spine axis error | 50.9° | 3.8° |

An additional asynchronous fold places the phone at −112° and samples its pose 31 ms earlier. Even with all four torso landmarks visible, a prototype lost 33 consecutive phone fits. Its first recovery jumped 15.2% in scale. The final check requires the paired view and both local fits at every tick, with less than a 10% step after accounting for actual travel toward each lens.

During the moving-camera plank transition, a knee and ankle could each project to the right Mac pixels on the wrong side of their depth ambiguity. In a near-level pose the other ankle can help choose between those solutions if its current ray still supports the previous position. The new regression bounds both joint errors in both views through frames 332–342.

### Generalization and limits

Two exploratory sweeps used 135 and 153 combinations of heading, camera separation and depth of fold. The second varied camera range and image offsets and advanced the mannequin separately at each exposure. All 288 kept both fits. The peak settled direction error across the two chest axes was 11.9°. During motion the superior axis still missed by as much as 24.2°, and the largest single scale step after removing real depth change was 14.7%. The specific −112° regression above now peaks at 8.1%. A held pose alone is a weak test of stability.

The [matched comparison](hatha-v21.11.csv) uses the four 21.10 configurations again. The fourth was held out in 21.10. All four are known inputs for this release. Both builds rejected 31 of 552 trials and scored 900,432 frames. No detached leg chains were recorded. A missing observation or chain is scored separately. The timing checks cover 198 variations in the leg and recovery tests.

| Cases | World joints within 100 mm | Mean p95 chest error | Mean p95 step error |
| --- | ---: | ---: | ---: |
| Three repeated seeds | 74.18 → 74.51% | 7.10 → 7.07° | 17.92 → 17.98 mm |
| Fourth configuration | 72.43 → 72.53% | 6.88 → 6.86° | 17.44 → 17.39 mm |

The broad improvement is small. The far field trial `3121709 mac-1080-phone-sensor26-r-field` regressed from 47.42% to 30.22% of joints within 100 mm. Its p95 chest orientation error remained 27.1°, while the p95 chest position error rose from 79.5 to 93.4 mm. Disabling the camera bearing correction for both joint pairs restored 47.42% on this input. Disabling it only for the hips left the score at 30.22%. The unresolved case is how to weight the shoulder correction when the view is distant and heavily occluded. These tests start with simulated observations. A live detector can make different errors.

## Mirror 21.12 — when a side view loses the far shoulder and hip

The 21.11 regression at `3121709 mac-1080-phone-sensor26-r-field` starts during the neutral scan. The cameras are 109° apart. The phone never supplies a complete shoulder or hip pair in the calibration window, so the old estimator repeatedly accepts a 90° profile. The resulting twist persists during ordinary movement. Replacing only the angle with the known answer in a diagnostic run brought absolute hits back to about 75%. That run is excluded from every comparison.

The new fallback checks the ankle span in both images, corrected for the camera bearing. It requires a near knee and a visible shoulder and hip on the same side. The difference in shoulder and hip widths gives an independent check on the direction of turn. Two visible knees must support the ankle estimate. At least three of five exposures must agree, with the previous profile estimate contributing one vote per exposure. This placed the cameras about 107–108° apart in the two calibration windows. Direct torso measurements retain priority. A verified Sweep can still refine the placement.

A second error appeared just after calibration. A single frontal span measured 5% too short implies an apparent turn of 18° in either direction. That first sample could override the neutral heading and keep the wrong sign for the rest of a hold. The filter now gives a recent heading seed the same protection near a width maximum as a running estimate. This can delay a small real turn while only one broad span is available. The new tests include both turn directions through reacquisition, interrupted scans, duplicate exposures, staggered feet, sparse leg detections and directly observed torso pairs.

### Reproduction

```sh
scripts/test-hatha.sh build/tests 3121709 mac-1080-phone-sensor26-r-field
MIRROR_HATHA_NOISE_SEED=97462 scripts/test-hatha.sh build/tests 218901 mac-720-phone-crop-r-field-lead-18
python3 scripts/audit-leg-phase.py build/tests/check --recovery
```

The new shoulder score compares the directed right-to-left socket line in each rendered view with the independently posed mannequin. It catches axial twist that leaves the upward direction of the chest unchanged. Angular p95 uses available axes. The failure clock includes missing, hidden or stale renderings and direction errors above 20°. In the 1,872-frame distant replay the test requires both axis failures to end within 1.5 seconds and at least 60% of all joint samples to land within 100 mm in absolute coordinates. Missing samples count against that percentage.

| Distant replay | 21.11 | 21.12 |
| --- | ---: | ---: |
| World joints within 100 mm | 30.22% | 74.59% |
| Chest position, p95 | 93.4 mm | 32.0 mm |
| Superior chest axis, p95 | 27.1° | 11.4° |
| Shoulder line, p95 / longest failure | 34.6° / 52.83 s | 18.7° / 0.73 s |
| Hip line, p95 / longest failure | 45.1° / 62.40 s | 13.0° / 0.00 s |
| Projected joint error, p95 | 42.5 px | 27.4 px |
| Scale error, p95 | 4.84% | 9.60% |
| Missing joint samples | 1,660 | 1,348 |
| Chest-relative step error, p95 | 32.5 mm | 33.2 mm |
| Largest planted ankle step | 322 mm | 227 mm |
| Peak world velocity error | 11.01 m/s | 6.81 m/s |

The recovery sweep caught a separate regression during development. With the phone leading by 18 ms, the knee was observed by both cameras while only the Mac saw the ankle. Two shin depths fit that image. Picking the wrong one before the dropout reversed the shin by 178° on return. When the previous shin was upright and the feet remain level, the other ankle's current ray can now help rank those depths. A deep fold also requires testing both knee depths when the other leg loses the phone view. The handoff test now checks the opposite thigh too. The right shin peaked at 33.7° in that replay. Across its 33 timing variants, peak right ankle error still reached 659 mm. Both cameras lose absolute placement for 41 of the 47 frames at 18 ms. Direction recovery alone cannot restore a missing depth anchor.

### How far it generalizes

The first four configurations in the [paired comparison](hatha-v21.12.csv) use 21.11 with the new scorer and 21.12 on identical inputs. The three repeated configurations are `217019`, `3121709` and `219203` with noise seed `394529`. The fourth, `211258` with noise seed `639205`, was new to this round and was scored before the final leg changes. Both builds rejected 31 of 552 scans. Rejections score zero for world hits. Across the 900,432 scored frames, missing joint samples fell from 845,065 to 842,017. The mean trial hit rate rose from 73.90% to 74.53%, including 44.63% to 47.06% in the field tier. The largest decline was 59.10% to 51.87% at `3121709 mac-center-phone-main26-r-field`, with the phone at 74° and both hips absent from the phone during calibration.

The [38 distant trials](hatha-v21.12-profiles.csv) vary timing, optics, body, clothing and side at camera separations of at least 105°. Each row gives the configuration seed, optional noise override and exact course argument. Mean absolute hits rose from 46.31% to 65.37%, including two rejected scans per build. The average p95 scale error rose from 10.23% to 11.23%. These cases deliberately concentrate on the failure geometry.

| Fresh rendered hits within 100 mm relative to chest, pooled across the 552 trials | Mac | Phone |
| --- | ---: | ---: |
| Joint recently observed here | 85.38 → 85.64% | 82.41 → 82.94% |
| Observed only by the partner | 50.66 → 51.46% | 61.42 → 62.28% |
| Neither camera in the last 100 ms | 33.73 → 34.24% | 32.20 → 33.31% |

Neither build registered detached chains or a centerline crossing of its own rib proxy. The independent mannequin clearance audit still finds arm intrusion. In the distant replay, peak excess increased from 13.5 to 35.3 mm on the Mac and decreased from 36.7 to 33.8 mm on the phone. Entire-course orientation failures remain in other placements, including `3121709 mac-1080-phone-crop-r-field`. All results use simulated measurements. They leave live detector behavior and surface contact unverified.

### Fresh check and next failure

After freezing the code, a fifth configuration (`211266`, noise `712483`) added 138 trials. Both builds rejected six and scored 228,384 frames. World hits rose from 73.62% to 74.42%. Mean p95 step error fell from 17.17 to 16.98 mm. Eight trials declined, most sharply `mac-1080-phone-sensor26-r-field` at 66.58% to 58.06%. Across the five configurations all 180 standard device trials linked. All 33 targeted replay checks and 198 timing variants passed their existing bounds and the new checks.

The 71° crop case above is a useful next test. Both ankles and both wrists are visible during the scan, but the phone lacks the near hip needed to confirm the stance. The profile fallback is 90°. The Mac passes the 20° shoulder and pelvis limits throughout, while the phone misses both for all 1,872 frames. In an isolated diagnostic, substituting 71° cleared both streaks and moved world hits from 58.64% to 83.39%. That substitution is excluded from scoring and from the app. An independent cue would need to tolerate staggered feet, moving arms and sleeves.

## Mirror 21.13 — keeping the torso centered when both hips disappear in profile

During the neutral scan in `3121709 mac-1080-phone-crop-r-field`, the side camera sees one shoulder and one knee but neither hip. Its actual separation from the Mac is 71°. Mirror 21.12 used 90° for the entire course. It also treated a lone shoulder as the center of the chest when the near hip disappeared. Even a motionless mannequin could be consistently misplaced.

The scan can now compare the projected spacing of the two ankles and the two relaxed wrists with their respective frontal spacing. It uses that evidence only without a direct torso pair or a usable shoulder-to-hip line. Held hands, raised arms, more than 80 ms between exposures, conflicting angles and a large apparent stagger on the floor disqualify the wrist cue. The floor check uses the frontal hip-to-ankle direction to tolerate camera roll. Three consistent observations in five exposures can adjust the profile estimate. The filter keeps its existing fallback if the cues disagree. During tracking the single visible shoulder is offset back to the midline using its viewing ray and the fitted shoulder width. A turn fit already supplies the center and gets no second correction.

### Reproduction

```sh
scripts/test-hatha.sh build/tests 3121709 mac-1080-phone-crop-r-field
MIRROR_HATHA_NOISE_SEED=639205 scripts/test-hatha.sh build/tests 211258 mac-center-phone-ultra13-r-stress
MIRROR_HATHA_NOISE_SEED=391810 scripts/test-hatha.sh build/tests 233009158 mac-1080-phone-crop-r-field-lead-1
```

The new torso score requires both shoulders and both hip sockets to land within 100 mm of their world positions in **both** rendered views on the same tick. Missing joints and invisible, idle or more than 100 ms old views fail. A stationary interval requires all four true sockets to move less than 0.01 mm since the previous tick. Moving arms and camera motion are allowed. The first tick enters the other group. The test requires at least 90% success in each group on the 71° replay, alongside independent limits on shoulder and hip direction. Only the scorer sees the true sockets.

| 71° profile at 2.6 m, 1,872 ticks | 21.12 | 21.13 |
| --- | ---: | ---: |
| All eight torso positions within 100 mm | 0 | 1,854 |
| Of which stationary | 0 / 541 | 533 / 541 |
| Remaining ticks | 0 / 1,331 | 1,321 / 1,331 |
| World joints within 100 mm | 58.64% | 84.27% |
| Chest position p95 | 93.3 mm | 54.1 mm |
| Shoulder and hip direction p95 | 27.9°, 24.2° | 17.5°, 7.4° |
| Longest miss over 20° on either axis | 62.4 s | 0 s |
| Image error p95 | 62.2 px | 44.4 px |
| Scale error p95 | 23.70% | 20.87% |
| Step error p95 | 21.2 mm | 19.4 mm |
| Largest planted step | 156.0 mm | 103.9 mm |
| Peak velocity error | 4.89 m/s | 4.03 m/s |

The wrist cue alone recovered 1,769 ticks, including 463 stationary ones. Centering the single shoulder recovered another 85 ticks. The 109° distant control with a visible flank kept 1,727 torso hits and 74.59% world accuracy. In the 71° case the Mac lost accuracy on joints seen only by the phone (82.29% to 62.67%). The independent mannequin clearance check found more peak arm intrusion on the Mac (25.8 to 39.3 mm) and less on the phone (50.7 to 39.8 mm). Neither result measures skin contact.

### Corrections during movement

The camera change exposed two abrupt corrections. The knee and shin could both rotate within their individual limits and still move an ankle over 300 mm in one tick. The same happened at the wrist. Mirror now measures the combined step from the current socket after carrying the previous chain with the pelvis or chest. If the step is excessive, both relative rotations advance by the same fraction before rebuilding the bones at fitted lengths and checking rib clearance. This soft limit allows short corrections when the other camera updates. It does not guarantee a world speed bound.

In the second replay above, the phone's right ankle velocity error at tick 16 fell from 9.85 m/s with the camera fix alone to 3.90 m/s. In the third, the right wrist at tick 1,408 fell from 9.60 to 6.09 m/s. Both still exceed 21.12 at those ticks (0.46 and 0.24 m/s). The wrist was stationary in the mannequin and still reached 267 mm error four frames later. Regression checks cover both views throughout ticks 14–20 and 1,406–1,412, including missing positions. A separate trial scaling the entire allowance strictly by elapsed time failed the existing low cobra test in seed `20261218` and was discarded.

### Stress tests and limits

[Forty profile trials](hatha-v21.13-profiles.csv) vary separation from 69° to 75° on both sides, exposure phase, motion, crop, body, outfit and occlusion. The selection uses the synthetic camera setup before scoring. Six trials revisit the original setup. Motion phase varies from 0 to 32 ms, while enrollment retains 8 ms. Separate tests inject 18 and 120 ms scan skew. To replay a row use its `config` and `course` as the last two arguments above and set the noise variable only for a nonempty `noise_input`.

Both versions rejected five scans. Counting rejected scans as zero, average joint accuracy rose from 48.74% to 58.89% and simultaneous torso accuracy from 14.14% to 47.34%. Of 35 accepted trials, 34 gained and one lost joint accuracy. Mean p95 step error rose from 22.57 to 23.06 mm even as mean peak velocity error fell from 6.24 to 5.66 m/s. Among 33 trials with planted samples, the mean largest planted step fell from 181 to 157 mm. The camera correction alone averaged 187 mm, so treating each link independently would have made the planted result worse.

Another 96 motion trials perturbed wrist position, foot stagger and detector visibility at ±71°, ±90° and ±109°. Each build accepted 94 and the all-trial mean rose from 71.54% to 72.18%. The neutral ±71° controls estimated +72.72° and −72.35°. In 498 enrollment-only challenges with correlated arm and foot motion, roll and body tilt, the floor check recovered all 10 neutral ±71° controls but only 9 of 48 with body tilt. At ±90° there was one false departure over 10° in 214 trials, down from five with an uncorrected camera vertical. At −90°, a 5° side bend with 25 mm stagger per foot produced −75.8°. At ±109° with **both** phone hips deliberately hidden, the scan stayed at ±90°. A nominal 90° setup can therefore look correct on fallback alone.

### Matched matrix

[Results by trial family](hatha-v21.13.csv) compare 21.12 rebuilt with the same scorer against 21.13. The first five configurations cover 690 trials. The sixth (`213719`, noise `881609`) was selected after the initial camera change, before the final handoff and limb changes. The six configurations use the same 39-pose program. They test generalization to other camera and body parameters, with no claim of independent live validation.

| Mean across trials, rejected scans count as zero | 21.12 | 21.13 |
| --- | ---: | ---: |
| Five configurations, world joints within 100 mm | 74.51% | 74.62% |
| Five configurations, simultaneous torso hits | 75.17% | 75.45% |
| Sixth configuration, world joints within 100 mm | 74.72% | 74.80% |
| Sixth configuration, simultaneous torso hits | 77.95% | 78.19% |

There were 47 rejected scans and 1,349,712 scored ticks per build. Across 781 accepted trials, 197 gained and 81 lost world accuracy. Mean peak velocity error fell from 4.92 to 4.61 m/s, with 244 lower and 23 higher peaks. Mean p95 step error rose from 17.60 to 17.63 mm. In 708 trials with planted samples, mean peak planted step fell from 121.4 to 114.8 mm. The limb change alone lowered 153 planted peaks and raised four, without changing any torso hit counts.

On the first five configurations missing joint samples rose from 1,121,146 to 1,121,222. Joint accuracy with neither detector seeing the joint in 100 ms remained low (32.47% Mac, 31.87% phone). The detector support breakdown in the CSV uses chest-relative placement in each view. Neither version detached a link or crossed its own rib proxy in the six configurations. Those tests cannot exclude a misplaced torso, surface overlap or simultaneous errors in both views.

### Remaining failures

Across 33 motion phases at integer leads from 0 to 32 ms, neither target joint disappeared in the two new windows. Worst velocity error across both views and all leads for the ankle was 1.75 m/s in 21.12, 9.88 with the camera change alone and 5.29 in 21.13. For the wrist those peaks were 0.41, 9.64 and 6.10 m/s. The corrections still select the wrong depth in these poses. Separate coverage included 37 targeted runs, 198 leg timing trials, all ten anatomy plates, five reference fixtures and nine layouts.

The largest remaining planted step is reproducible with the following command.

```sh
MIRROR_HATHA_NOISE_SEED=639205 scripts/test-hatha.sh build/tests 211258 mac-1080-phone-sensor26-l-stress
```

At tick 830 in left lunge on the broad body with loose clothing, the true right ankle is stationary. Its phone estimate moves 424 mm in 21.13, down from 585 mm. The right shoulder and hip errors also change by about 259 and 247 mm in **each** view. Investigate the common body transform before tightening the ankle limit further. Entire-course misses also remain in `217019 mac-720-phone-crop-r-field`. These simulations exercise fitting and rendering from synthetic observations. They leave live behavior unverified.

## Mirror 21.14 — keeping a held chest in place

At tick 830 of the left lunge below, only one eye returned on the Mac. The tracker still had a usable shoulder position, but the renderer treated its uncertain orientation as a missing chest. It moved the chest to match the face. Removing only that eye from that exposure reduced the discrepancy between the two chest rays from 408.4 to 24.1 mm on 21.13. A bad ray changes the shared origin used to reconstruct both views, so the sudden movement of the planted ankle was partly a torso error.

Only a projection built from the face now uses the eyes to establish the chest origin. Measured, held and face-only projections carry that distinction from construction to rendering. The forward-fold rescue also uses the same profile-angle test as the shoulder-to-hip measurement. This lets the frontal shoulders set the scale when the other camera sees a credible oblique fold.

### Reproduction

```sh
trial=mac-1080-phone-sensor26-l-stress
MIRROR_HATHA_NOISE_SEED=639205 scripts/test-hatha.sh build/tests 211258 "$trial"
python3 scripts/audit-limbs.py "build/tests/hatha-211258-noise-639205/$trial/$trial.csv" --build broad
MIRROR_HATHA_NOISE_SEED=442901 scripts/test-hatha.sh build/tests 533015488 "$trial-lead-16"
```

The new `HathaAnchor` rows measure the rendered chest origin in each image before triangulation. Subtract its true projection at the current exposure, retaining direction. Convert pixels to mm on the plane at the known chest depth and difference those residuals between consecutive renders. This measures image motion, without inferring depth. Missing origins break continuity. Simultaneous phone and Mac submissions count separately, including both renders at zero lead.

| Left lunge, ticks 824–838, worst across 33 integer phone leads from 0 to 32 ms | 21.13 | 21.14 |
| --- | ---: | ---: |
| Mac error step on the chest plane | 442.1 mm | 17.2 mm |
| Phone error step on the chest plane | 64.6 mm | 40.1 mm |
| Mac peak absolute error on that plane | 431.8 mm | 19.1 mm |
| Phone peak absolute error on that plane | 73.6 mm | 67.6 mm |
| Missing origins | 0 | 0 |

At the original 8 ms lead the largest Mac step fell from 267.0 to 5.5 pixels. At tick 830 the ray gap fell from 408.4 to 11.3 mm and the phone's planted ankle step from 423.6 to 66.0 mm. The ankle still missed by 244 mm in world space and the phone image error grew from 15.7 to 39.0 pixels. Across the course the registration correction alone cut the largest foot step to 236 mm. Adding the profile-angle change brought it to 214 mm.

### What the first correction broke

In the second replay above, the old outline followed raised sleeves when both shoulders disappeared. Previously, a face correction masked that drift. With only the registration and profile changes, handing off to the face-only view produced a 219.7 mm Mac step. When shoulder and neck measurements are absent, the final tracker limits how far the outline can pull the chest. It allows motion in the proposed direction corroborated by both eyes, plus 0.45 shoulder spans per second. Head motion alone cannot move the chest. The limit requires two recent eye pairs.

Across the same 33 timings in upward salute, ticks 63–92, the final Mac peak step was 52.6 mm, still higher than the original 35.7 mm. Peak position error fell from 52.4 to 42.5 mm. The phone peak step stayed at 71.3 mm. Neither view lost an origin.

Additional runs varied dropout duration from zero to 1.05 seconds and rotated the head through ±12° and ±25° around three axes during the gap. Each ran with and without the dense face and head box. Body eye landmarks could still be present. Across 20 duration trials and 30 head trials, including repeated neutral controls, the largest shared step in ticks 45–115 was 52.8 mm. The head trials still reached 175 mm absolute pelvis error in the Mac reconstruction. Real detector behavior, a fully hidden face and longer interruptions remain open questions.

### Independent motion checks

The [40 profile cases](hatha-v21.14-profiles.csv) use six variants of the original placement and 34 other trials chosen by camera and body parameters. At each Mac tick, subtract the true motion from the change at both shoulders and both hips in each view. Take the smallest component along the mean direction across all eight vectors, floored at zero. A single joint moving alone cannot score a shared jump. This score can miss rotation, a jump in just one view or a steady offset. The two reconstructions share a triangulated origin.

Both builds accepted the same 35 scans and scored 64,587 adjacent pairs, excluding 898 with missing coordinates. Shared jumps over 100 mm fell from **155 to 1**. In the 34 additional trials alone the count fell from 92 to 1. Across the second left lunge it fell from 31 to zero, with all 1,680 pairs present. The largest lunge step fell from 263.7 to 27.7 mm. Mean world joint accuracy within 100 mm was 38.4% then 42.6% among accepted trials. The remaining 103.3 mm jump at tick 984 of Chair is new. One shoulder disappeared and the Mac estimate drifted outward before the joint returned.

```sh
MIRROR_HATHA_NOISE_SEED=515245 scripts/test-hatha.sh build/tests 415004936 mac-1080-phone-sensor26-l-field-lead-29
```

An independent stepping control alternated planted feet on approach and return. Both builds accepted 13 of 14 trials with 1.021 mean depth gain over eight ticks, 99.9% direction agreement and 19.75 mm displacement RMSE. A separate challenge moved the Mac from 2.6 m to 1.15 or 1.5 m and back during six bends from 42° to 72° with the head raised. Both accepted 22 of 24 trials. Neither had a shared jump over 100 mm. Yet all-trial accuracy rose only from 46.47% to 46.55%, and mean p95 thorax error remained 14.25°. Substantial misalignment can persist through a smooth bend. These synthetic movements do not establish the cause of a failed live Sweep.

### Matched matrix and limits

[Results by trial family](hatha-v21.14.csv) compare the six previous configurations and an additional set of 138 placements from seed 214407 and noise 639907. The additional set was used during development of the eye-motion limit. All seven sets use the same 39 poses. Rejected scans count as zero for accuracy, with errors and visibility evaluated on accepted trials.

| Metric | 21.13 | 21.14 |
| --- | ---: | ---: |
| Previous 828 trials, world joints within 100 mm | 74.65% | 74.86% |
| Previous 828 trials, simultaneous torso hits | 75.91% | 76.26% |
| Previous 828 trials, mean p95 anchor error | 45.90 mm | 43.66 mm |
| Additional 138 trials, world joints within 100 mm | 73.65% | 73.88% |
| Additional 138 trials, simultaneous torso hits | 74.59% | 75.04% |

Both builds rejected 57 of 966 scans and scored 1,570,608 ticks. World accuracy rose in 227 trials and fell in 32. Peak velocity error decreased in 96 trials and increased in 16. Unlocated joint samples fell from 1,734,026 to 1,732,784. On the previous six sets, mean p95 thorax error stayed at 6.99° and mean p95 scale error stayed near 11.44%. When both cameras missed a joint, accuracy on that subset was just 32.48% for Mac and 31.45% for phone.

There were zero detached chains or crossings of the fitted rib volume. The independent capsule check still found up to 71 mm of excess arm penetration against the true torso in the lunge course, down from 104 mm. This measures bone segments against a geometric proxy. The 39 selected regressions, 198 leg timing trials, both 33-lead chest sweeps, ten plates, five reference fixtures and nine layouts passed without live capture.

A separate camera-angle estimator normalized for body shape raised accuracy from 45.70% to 46.02% in 53 broad-body trials against the intermediate build. It also lengthened one failure by 11.1 seconds and added up to 29 mm to a planted step. It was excluded.

### Next depth failures

The largest remaining planted step is 351 mm at tick 1028 in upward salute. The left ankle lands within 8 pixels in both images while moving far too fast in depth. The largest world error is the left wrist in Chair at tick 1746. It misses the Mac target by just 3.7 pixels but the phone target by 420 pixels and the true location by 1.26 m. In both courses the common torso step stays below 40 mm.

```sh
MIRROR_HATHA_NOISE_SEED=712483 scripts/test-hatha.sh build/tests 211266 mac-1080-phone-sensor26-r-stress
MIRROR_HATHA_NOISE_SEED=881609 scripts/test-hatha.sh build/tests 213719 mac-center-phone-main24-r-field
```

## Mirror 21.15 — recovering depth when one camera loses a link

The 1.26 m wrist error started before the arm vanished. At tick 1736, the phone could see the left elbow. Its estimate of the hidden shoulder put that elbow 489 atlas mm away, past the 480 mm local limit. The phone dropped the arm. The Mac still supplied a joint, and the two detector confidences made the solver treat its depth as measured. Six ticks later the phone lost the arm markers too. By then the arm was extending away from the Mac.

Mirror now distinguishes a detected marker from a usable depth measurement. If both elbows are observed and labels agree, it tries the calibrated rays even when only one local arm survives. If that fails, the arm carries its remaining depth forward in the moving torso. A wrist too far from the elbow to form a plausible forearm falls back to the connected arm. This last check reduced large jumps under deliberate wrist label swaps from 1,315 in the intermediate build to 1,087.

When one elbow is hidden, the recovered wrist can aim the forearm after the elbow has been solved. Letting that wrist pull the elbow through the entire solve broke two existing forward-fold checks. A paired wrist can challenge the elbow depth within 20 ms, or up to 50 ms if the local upper arm also points across the shoulder plane with at least 20% of its length in depth. The existing reach and alternative-root checks still apply. General two-ray projection retains its own 90 ms ceiling.

The far ankle had a different ambiguity. Both legs could line up in the phone image and only one ankle remained visible there. For roughly level feet in the other view, the solver now mildly penalizes a root that requires **both** a large step and substantial separation from the visible ankle's ray. The penalty is capped. Removing the cap on travel alone left a 275 mm jump. An earlier version that penalized only separation interfered with deliberate steps. The final leg change matched all four baseline maxima in 2,160 additional staggered-step trials with longer gaps, both sides and five view angles.

### Reproducing the three windows

The standard 8 ms lead checks every target in both rigs, including missing positions. The [timing audit](../scripts/audit-depth-phase.py) repeats the same motion across 33 integer leads from 0 through 32 ms. Run from the repository root.

```sh
MIRROR_HATHA_NOISE_SEED=881609 scripts/test-hatha.sh build/tests 213719 mac-center-phone-main24-r-field
scripts/test-hatha.sh build/tests 217019 mac-720-phone-sensor26-r-field
MIRROR_HATHA_NOISE_SEED=712483 scripts/test-hatha.sh build/tests 211266 mac-1080-phone-sensor26-r-stress
python3 scripts/audit-depth-phase.py build/tests/check > build/tests/depth.csv
```

| Measured in both views at 8 ms | 21.14 | 21.15 |
| --- | ---: | ---: |
| Half lift to chair, peak left wrist error, ticks 1734–1754 | 1,260 mm | 531 mm |
| At tick 1746, Mac and phone projection errors | 3.7 and 420.0 px | 0.9 and 140.6 px |
| At tick 1746, Mac and phone world errors | 1,116 and 1,260 mm | 212 and 361 mm |
| Chair to half lift, peak left wrist error, ticks 324–355 | 882 mm | 170 mm |
| Peak wrist velocity error on that return | 11.61 m/s | 5.03 m/s |
| Upward salute, left ankle travel at tick 1028 | 351 mm | 83 mm |
| Largest planted step across ticks 978–1080 | 351 mm | 144 mm |
| Peak ankle position error in the same window | 408 mm | 292 mm |

[Both views across all timings](hatha-v21.15-timing.csv) retained every target in these windows. The worst wrist position improved at **all 33 leads in both transitions**. The respective peaks across leads fell from 1,262 to 533 mm and from 891 to 230 mm. The maximum planted step fell from 352 to 218 mm. At a 5 ms lead it rose from 204 to 211 mm. The first wrist's peak velocity error also increased at 16 and 17 ms, reaching 6.53 m/s. At the other 31 leads it fell. The audit records position and velocity in world coordinates. The separate step error removes chest translation. The three complete courses still reached 49, 19 and 30 mm of excess arm penetration against the independent torso proxy, unchanged to the nearest mm.

### Independent arm motions

The [wrist trials](hatha-v21.15-wrists.csv) use an additional 36.25-second trajectory. The mannequin reaches forward, crosses its hands at different heights, opens its arms, raises them overhead and translates relative to both cameras. Each of four body and lens configurations runs with the phone on either side. Each runs unchanged, with intermittent elbow loss, with wrist loss, and with intentionally exchanged wrist labels in one camera. Each camera gets a separate pose at exposure time. These tests informed the changes. They simulate detector inputs and silhouettes and do not test recognition from real pixels.

Across 243,456 wrist samples, world accuracy within 100 mm rose from 57.47% to 59.59%. Missing world positions stayed at 6,528. Steps in the position error vector over 100 mm fell from 3,727 to 3,431. In the clean crossing, peak position error fell from 334 to 20 mm and jumps fell from 16 to zero. The overall maximum step stayed at 384 mm. Stationary jumps rose from 292 to 295, and apparent wrist reversals from 452 to 458 among 117,164 eligible pairs. A reversal requires at least 120 mm of true separation and a summed improvement over 60 mm when both wrists score better under exchanged identities.

[Changing the body within each camera setup](hatha-v21.15-bodies.csv) raised mean wrist accuracy from 55.79% to 57.09% across 32 additional trials. The broad build still reached only 19.48%, even though intersecting its two rendered wrist rays gave 77.48%. A good screen position can hide errors in the scale or depth of an individual rig.

### A harder forward reach

After settling on the solver, a separate challenge combined a closing Mac view, a side phone and six bends of 39° to 67°. The gaze stays raised, the torso leans 10° to either side, and the arms exchange roles during each bend. Camera range moves from 2.6 m to 1.2 or 1.67 m and back. Phone lead is 26 ms. Both builds accepted 22 of 24 trials. Each missed 2,548 of 82,368 wrist locations per view. All-trial joint accuracy rose only from 49.77% to 50.01%. The peak shared torso step stayed at 81.5 mm. Mean p95 thorax error stayed at 10.94° and mean p95 scale error at 20.4%.

One **steady but misplaced** arm remains an important counterexample. With configuration 224318, noise 527984, the left-side sensor26 phone and 1.67 m near range, the phone lost the right arm during the first reach. At tick 81 the Mac shoulder missed by 11 mm, the elbow by 320 mm and the wrist by 647 mm. The Mac wrist was within 5 pixels while the phone missed by 213 pixels. The depth sign reversed with only 3 mm of change in the chest-relative error on that tick. This custom trajectory differs from the standard matrix. Both builds produced the same miss. The local synthetic reports include the generator and both traces. It remains possible for the mannequin to move smoothly on the wrong side of the shoulder plane.

### Matched matrix and remaining failures

[The full matrix](hatha-v21.15.csv) repeats the previous 966 trials and adds 138 from configuration seed 216513 with noise seed 671503. Both builds rejected the same 65 scans. Joint accuracy includes rejected trials as zero. Other errors use accepted trials. This is the same set of 39 poses under changing conditions, so repeated placements are correlated.

| Across 1,104 trials and 1,795,248 scored ticks | 21.14 | 21.15 |
| --- | ---: | ---: |
| World joints within 100 mm | 74.38% | 74.49% |
| Simultaneous torso hits | 75.50% | 75.50% |
| Mean p95 thorax angle error | 7.06° | 7.06° |
| Mean p95 scale error | 11.51% | 11.51% |
| Unlocated joint samples | 2,007,608 | 2,007,756 |
| Mean p95 step error relative to the chest | 17.67 mm | 17.76 mm |
| Mean of the largest planted steps | 109.04 mm | 108.00 mm |
| Single largest planted step | 351 mm | 349 mm |
| Mean of the longest failure intervals | 15.73 s | 15.66 s |
| Worst world position error | 1,260 mm | 1,135 mm |
| Peak velocity error | 11.61 m/s | 11.71 m/s |

World accuracy improved in 397 trials and declined in 25. Peak velocity error fell in 81 trials and rose in 45. There were zero detached chains or penetrations of the fitted rib volume in the matrix. Accuracy when both cameras missed a target was still only 31.69% in the Mac rig and 31.15% in the phone rig. The 42 selected regressions, 198 leg timing trials, ten plates, five reference fixtures and nine layouts passed. These results do not establish why a particular live Sweep failed.

The next cases are the right wrist at tick 568 in the additional set (11.29 to 11.71 m/s velocity error), the left ankle at tick 1598 (1,135 mm error on both builds) and the largest increase in peak velocity error, from 4.74 to 6.53 m/s. The first course also has a 349 mm planted step on both builds. Each can be replayed without capture.

```sh
MIRROR_HATHA_NOISE_SEED=671503 scripts/test-hatha.sh build/tests 216513 mac-1080-phone-sensor26-l-stress
MIRROR_HATHA_NOISE_SEED=639205 scripts/test-hatha.sh build/tests 211258 mac-1080-phone-main24-r-stress
MIRROR_HATHA_NOISE_SEED=712483 scripts/test-hatha.sh build/tests 211266 mac-center-phone-main24-l-field
```

## Mirror 21.16 — recovering an arm or leg after partial tracking loss

In Low Cobra, the first usable pair of wrist observations arrived before the phone could see the elbow. The Mac alone had placed the wrist about 555 model mm from an elbow with a 251 mm forearm. The paired estimate put it about 270 mm away. The old solver pulled the elbow toward the first point and used the second only to aim the forearm. By then the joint had moved.

The solver now checks whether the paired wrist fits the shoulder and elbow before constraining both links. A bent arm can have several plausible elbow positions. When the wrist lies within 90% of full reach, switching depth must also improve on the elbow carried forward with the shoulder. At greater extension a stale elbow can put a descending hand behind the body. Requiring the old elbow to agree there produced a new 1,014 mm miss during the return to Mountain. The final rule cut that case to 255 mm. The 90% boundary is an empirical choice. The three candidate rules were compared on the same noise and timing trials.

After the arm stops being drawable, a wrist seen by both cameras can keep the last parent-relative arm rotation for up to 67 ms. A blank observation cannot extend the interval. Preserving the rotation unconditionally added 132 wrong-depth samples when both cameras lost the arm.

The ankle correction handles a different order of return. Both cameras may see the ankle after the previous thigh direction expires. A reachable ankle can now initialize the two-link solve without a knee observation. In a deep fold one ankle ray can also use the other leg's profile geometry. When one camera sees only the knee and the other sees only the ankle, the fallback uses each marker's previous depth along its own ray, subject to length and timing checks.

### Previously failing windows

These are maxima across the two rigs at the standard 8 ms phone lead. Missing either target fails the corresponding test. Velocity is the change in world position error per second between display ticks.

| Window | 21.15 | 21.16 |
| --- | ---: | ---: |
| Low Cobra, right elbow error, ticks 562–580 | 227 mm | 62 mm |
| Right wrist velocity error, same window | 11.71 m/s | 6.07 m/s |
| Right wrist error, same window | 329 mm | 329 mm |
| Right wrist error, ticks 572–580 | 208 mm | 98 mm |
| Right wrist velocity error, second noise stream, ticks 562–590 | 5.18 m/s | 2.91 m/s |
| Planted right ankle step, ticks 1297–1344 | 349 mm | 238 mm |
| Left ankle error on return, tick 1598 | 1,135 mm | 335 mm |
| Left ankle error, ticks 1590–1608 | 1,135 mm | 518 mm |

The smaller planted step came with a cost. Mean absolute right ankle error over those 48 ticks rose from 307 to 316 mm. At the wrist, checking both exposures separately still catches a 197 mm change in error on the phone update before Mac tick 568. The intermediate forearm direction misses by as much as 83°. The right elbow and wrist remain measurable in both rigs throughout those windows.

### Reaching and losing an arm

[Wrist results](hatha-v21.16-reach.csv) cover a separate 37.2-second motion with fixed-length arms, alternating presses, cross-body retrieval, reaches behind the hips, and a low reach with the torso bent. Each of eight body, clothing and lens combinations runs with the phone on either side. In addition to the ordinary observations, the challenge removes elbows and briefly exchanges wrist labels. Six of 48 scans fail for the same cropped tall configuration on both builds. The table counts each wrist in each rig after every exposure of the 42 accepted runs. Two views of the same pose are correlated.

| Across 321,408 wrist samples | 21.15 | 21.16 |
| --- | ---: | ---: |
| Reconstructed within 100 mm | 67.43% | 68.36% |
| In-frame targets with a live, in-frame hit | 67.42% | 68.34% |
| Reconstructed by intersecting the two rendered rays, within 100 mm | 81.45% | 82.48% |
| Unlocated wrists | 1,868 | 1,868 |
| 95th percentile world error among located wrists | 232 mm | 225 mm |
| Changes in position error over 100 mm | 3,511 | 3,348 |
| Same changes with truth stationary | 487 | 473 |
| Wrong side of the shoulder in depth | 7,077 | 5,923 |
| Peak display-tick velocity error | 19.22 m/s | 11.69 m/s |

The display score requires the true wrist center within the 1280 × 720 source, a current exposure with positive opacity, the estimated center in frame, error under 100 mm and no contact with the fitted rib proxy. The world score also counts offscreen reconstructions. Missing positions count as misses, and break step adjacency. A depth sign error requires the true wrist to be over 140 mm ahead of or behind the shoulder along the scene's depth axis. The depth count includes repeated errors. The physical build, garment and lens change together across some configurations, so these trials cannot isolate an individual garment effect.

The gain is concentrated in low reaches (72.88% to 76.92%). Front-camera presses toward the lens stayed at 60.95% in the unmodified observations. At the other extreme, the largest wrist miss remained 895 mm. A separate 14-run test hides one elbow and wrist in both feeds for 246–400 ms with one feed sometimes masked for an additional 28 ms. Over 107,136 opportunities accuracy rose from 66.27% to 66.63%. In the first 250 ms after the earliest possible return it changed from 60.77% to 60.79% and jumps increased from 250 to 252. Visually convincing recovery during an actual occlusion remains unsolved.

```sh
MIRROR_BUILD_ONLY=1 scripts/test-render.sh build/tests/fixtures build/tests
python3 scripts/audit-wrists.py build/tests/check --verify > build/tests/reach.csv
python3 scripts/audit-wrists.py build/tests/check --gap --verify > build/tests/gap.csv
python3 scripts/audit-depth-phase.py build/tests/check --recovery > build/tests/recovery.csv
```

### Timing, absolute placement and remaining misses

[Recovery by lens](hatha-v21.16-timing.csv) covers 33 phone leads from 0 to 32 ms in each of four windows. Right wrist peak velocity error fell in both views at every lead for both noise streams. The worst values fell from 12.03 to 6.17 m/s and from 11.03 to 6.59 m/s. The maximum right ankle step fell from 373 to 288 mm. Position error at the returning left ankle fell at every lead, from a worst 1,136 to 518 mm. At leads 18–32 ms, both versions missed the first ankle sample in both views. Velocity peaks for that ankle rose in 22 of the 66 lens and timing combinations. The file records the largest peak, the mean of the 33 peaks and the mean of the 33 window means. Screen position uses source pixels. Step error is chest-relative. Velocity and planted steps include movement of the origin.

Another 21 trials varied both noise and timing to compare the three elbow rules. Mean peak wrist error over the selected windows went from 314 to 295 mm. The worst case still put a wrist **958 mm** from its target. At tick 1072 it missed by just 15 pixels in the Mac view but 177 pixels in the phone view. The target was 479 mm forward of the scene origin. The Mac reconstruction was 464 mm behind it. The phone view was already 61 pixels off while its recent wrist evidence still counted. On a different course a hidden ankle regressed from 343 to 565 mm at tick 1574, with 12 missing samples in the surrounding 19 ticks across the two views on both builds. The previous 6.53 m/s wrist jump at tick 1594 also remains.

```sh
MIRROR_HATHA_NOISE_SEED=11033915 scripts/test-hatha.sh build/tests 213719 mac-1080-phone-main24-r-stress-lead-22
MIRROR_HATHA_NOISE_SEED=712483 scripts/test-hatha.sh build/tests 211266 mac-720-phone-sensor26-r-stress
MIRROR_HATHA_NOISE_SEED=712483 scripts/test-hatha.sh build/tests 211266 mac-center-phone-main24-l-field
```

The 99 earlier depth trials retained their peak position and velocity errors. All 198 leg timing checks passed, as did the 50 selected regression runs, ten anatomy views, five image fixtures and nine layouts. Across nine complete courses the independent mannequin torso check measured up to 61 mm of excess arm penetration, unchanged. This compares the arm centerlines with an approximation of the reference torso. A zero count against the fitted rig's own ribs does not guarantee clearance against the reference body.

### Full matrix

[Results by trial family](hatha-v21.16.csv) repeat the eight configurations from 21.15 and add 218306 with noise 482671 and 2317029 with noise 8930145. The first addition exposed a regression and became a development set. The second was reserved for validation. Accuracy there went from 75.10% to 75.16%. All sets share the same 39-pose sequence. The 1,380 runs include correlated camera placements and repeated controls. Both builds rejected the same 83 scans and scored 2,240,784 display ticks apiece. Rejections count as zero in trial accuracy. Error summaries use only runs that produced samples.

| Across all ten configurations | 21.15 | 21.16 |
| --- | ---: | ---: |
| World joints within 100 mm | 74.62% | 74.69% |
| Simultaneous torso hits | 76.03% | 76.03% |
| Mean p95 absolute chest anchor error | 43.89 mm | 43.89 mm |
| Mean p95 thorax angle error | 6.97° | 6.97° |
| Mean p95 hip axis error | 7.04° | 7.04° |
| Mean p95 relative scale error | 11.41% | 11.41% |
| Missing joint samples | 2,277,893 | 2,250,785 |
| Unlocated samples including absent anchors | 2,543,002 | 2,515,894 |
| Mean longest failure per course | 15.32 s | 15.19 s |
| Largest joint error | 1,175 mm | 1,175 mm |
| Largest planted step | 349 mm | 324 mm |
| Peak velocity error | 11.71 m/s | 11.62 m/s |

Joint accuracy increased in 368 trials and fell in 59. There were 27,108 fewer missing samples and no detached chains. Peak velocity error fell in 46 runs and rose in 27. Mean p95 step error rose from 17.71 to 17.74 mm. When neither camera had seen a joint recently, only 31.63% of Mac and 31.27% of phone samples fell within 100 mm of truth. These synthetic tests exercise the solver and rig after detection. They do not establish live pose accuracy.

The new validation set exposed the largest remaining miss. At tick 1336, the first return of the left ankle after a gap in Low Cobra, the Mac missed by only 10 pixels. The phone missed by 304 pixels and 1,175 mm in world space. Both versions chose the same wrong depth. In a separate right lunge at tick 1588 the wrist correction still reached 11.62 m/s. Preserve both cases for the next pass.

```sh
MIRROR_HATHA_NOISE_SEED=8930145 scripts/test-hatha.sh build/tests 2317029 mac-720-phone-sensor-r-field
MIRROR_HATHA_NOISE_SEED=8930145 scripts/test-hatha.sh build/tests 2317029 mac-center-phone-sensor26-l-stress
```

## Mirror 21.17 — choosing depth as a limb comes back into view

In Low Cobra a returning ankle landed within 10 px of the Mac marker while the other view placed it over a metre from the target. Neither camera saw the affected knee. A single ankle observation had inherited the hip's depth. The local hinge could fit this by folding the thigh back toward the chest. That guess then survived as a motion prior.

After the old thigh expires, the tracker tests extension away from the chest along the ankle ray. It requires a short local fit, a ray passing close to the hip, and a view of the nearer leg where both links agree with the projected candidate. The other leg supplies directional evidence. The endpoint stays on the original ray at the wearer's fitted reach. A first attempt that checked only the ray direction produced a 1,213 mm error on a tucked foot in Pigeon. Checking the full hip-to-endpoint direction and retaining the local fit requirement rejected that case.

Three related failures involved partial observations.

* In a lunge, the Mac could still see both shoulders when it lost both hips. A contradictory shoulder line on the phone then let the torso straighten in mid-bend. The shared fit now preserves the last supported hinge during this conflict with its original expiry. When one hip is hidden, the other hip and the projected pelvic width can still anchor a profile leg direction.
* During the rise from Tabletop, the Mac saw the knee and the phone saw the ankle. A near-tangent ray let the shin move across the other leg. A folded shin can now use the sagittal plane through the knee. During a subsequent gap a hidden bent leg no longer inherits unsupported pelvis pitch.
* A noisy wrist just beyond full reach could invalidate the depth of a straight arm. With exposures at most 20 ms apart, the tracker checks the combined excess reach and distance from the straight elbow to its observed ray. It accepts a residual below 15% of the upper arm length. These empirical gates cannot establish an unseen angle uniquely.

### Reproduction and outcomes

Peak absolute position errors in mm, including the chest anchor. Every sample in these four windows was located in both views before and after. The wrist trial uses a 22 ms phone lead and the others use 8 ms.

| Motion and ticks | Joint | Mac 21.16 → 21.17 | Phone 21.16 → 21.17 |
| --- | --- | ---: | ---: |
| Right lunge 1218–1236 | Left ankle | 1,056 → 481 | 968 → 358 |
| Low Cobra to Tabletop 1336–1355 | Left ankle | 1,142 → 92 | 1,175 → 211 |
| Downward Dog 1565–1577 | Left ankle | 565 → 55 | 514 → 48 |
| Returning wrist 1063–1076 | Left wrist | 958 → 197 | 909 → 106 |

The lunge's maximum chest angle error fell from 58.2° to 16.2°. The phone still missed the foot by up to 157 px in the Low Cobra window. At 33 phone timings, that window's worst position error fell from 1,177 to 365 mm. Peak velocity error increased from 2.26 to 3.64 m/s. Both versions missed 30 samples per view. The longer Downward Dog window also traded lower position error for higher peak velocity error, from 2.26 to 4.15 m/s. See [all timing windows](hatha-v21.17-timing.csv). Missing counts repeat across metrics. Motion requires two observations.

```sh
MIRROR_BUILD_ONLY=1 scripts/test-render.sh build/tests/fixtures build/tests
MIRROR_HATHA_NOISE_SEED=8930145 scripts/test-hatha.sh build/tests 2317029 mac-720-phone-sensor-r-field
MIRROR_HATHA_NOISE_SEED=712483 scripts/test-hatha.sh build/tests 211266 mac-720-phone-sensor26-r-stress
MIRROR_HATHA_NOISE_SEED=11033915 scripts/test-hatha.sh build/tests 213719 mac-1080-phone-main24-r-stress-lead-22
python3 scripts/audit-depth-phase.py build/tests/check --split > build/tests/split.csv
build/tests/check --ankles build/tests/ankles-raw.csv
python3 scripts/audit-ankles.py build/tests/ankles-raw.csv --verify > build/tests/ankles.csv
```

### Independent ankle returns

The [76 trials](hatha-v21.17-ankles.csv) force a long dropout with the same synthetic silhouette and fixed bone lengths. One ankle returns in the Mac view while the phone sees the opposite leg. Both reconstructed poses are scored on every exposure for 400 ms and for the next 300 ms after the mask on joint detections is removed. The 21.16 solver was rebuilt with just the added challenge and command entry point. The motion generator supplies the detections, and its world coordinates stay with the scorer.

Of 5,282 ankle samples, 1,133 → 1,501 landed within 100 mm and 829 → 592 missed by over 900 mm. Both versions lacked 1,076 positions. The gains came from six Cobra trials. Angles, floor clearances and missed detections remain material problems. A 30° straight leg lift still placed the ankle 1,457 mm from its target just after the phone saw it again.

In 13 complete courses the separate world-space audit found maximum hip-to-ankle direction error of 151° → 103° and below-floor error of 499 → 311 mm. Peak 200 ms planted travel stayed at 459 mm. Worst extra arm penetration into the reference torso stayed at 96 mm. This audit compares segments to the reference body's approximate volumes. A connected skeleton can still intersect the body. In the separate reach challenge, wrist hits rose from 68.36% to 68.70% and depth flips fell from 5,923 to 5,576. The gap challenge still found 252 jumps over 100 mm during the first 250 ms after a return.

### Matched courses and limits

The [matrix results](hatha-v21.17.csv) pair 21.16 and 21.17 on ten previous sets plus a new validation set with seed 217356 and noise 851287. No solver changes were made after scoring that set. The 1,518 courses include 90 rejected scans scored as misses in both versions. The remaining courses produced 2,467,296 display frames per version. The percentage within 100 mm gives each course equal weight.

| Measure | 21.16 | 21.17 |
| --- | ---: | ---: |
| World joints within 100 mm | 74.674% | 74.763% |
| New validation set within 100 mm | 74.543% | 74.630% |
| Torso within 100 mm | 76.0476% | 76.0474% |
| Mean p95 chest anchor error | 43.96 mm | 43.96 mm |
| Mean p95 thorax angle error | 6.97° | 6.96° |
| Mean p95 hip axis error | 7.03° | 7.03° |
| Mean p95 relative scale error | 11.48% | 11.48% |
| Mean p95 step error | 17.72 mm | 17.65 mm |
| Mean p95 image error | 34.72 px | 34.34 px |
| Missing joints | 2,468,153 | 2,467,609 |
| Unlocated joints including absent anchors | 2,750,078 | 2,749,534 |
| Mean longest failure per course | 15.27 s | 15.33 s |
| Peak planted step | 324 mm | 324 mm |
| Peak velocity error | 11.62 m/s | 11.62 m/s |

World accuracy rose in 459 courses and fell in 144. The worst joint error fell in 78 courses and rose in 28. Neither build detached a chain or detected an arm crossing its own fitted rib volume. With both views missing recent observations, only 31.70% of Mac and 31.22% of phone samples came within 100 mm in 21.17. These synthetic tests start after detection. They cannot establish performance on camera images.

The new set exposed a second depth reversal in Tabletop. At tick 1347 the Mac placed the left ankle 13 px from the target while the phone missed by 686 px. At tick 1349 support was gone in both views and both versions missed by 1,520 mm on the phone. This is the largest error across the eleven sets.

Peak velocity error fell in 44 courses and rose in 82. In Downward Dog with noise 712483 the peak rose from 4.14 to 5.73 m/s at the returning wrist. The largest increase in peak position error came in Half Lift at tick 348, where the phone estimate of the left wrist missed by 828 mm. That course previously peaked at 633 mm. With noise 671503 the longest failure in one course rose from 26.1 s to 62.4 s. Both versions lacked the Mac's right ankle for 1,453 of 1,872 frames. Its only three hits previously missed by 98–100 mm and now miss by 168–172 mm. Check the traces alongside the thresholded duration.

```sh
MIRROR_HATHA_NOISE_SEED=851287 scripts/test-hatha.sh build/tests 217356 mac-center-phone-crop-r-stress
MIRROR_HATHA_NOISE_SEED=712483 scripts/test-hatha.sh build/tests 211266 mac-1080-phone-main26-r-stress
scripts/test-hatha.sh build/tests 217019 mac-1080-phone-ultra13-r-stress
MIRROR_HATHA_NOISE_SEED=671503 scripts/test-hatha.sh build/tests 216513 mac-720-phone-sensor26-l-stress
```

## Mirror 21.18 — One visible joint can hide a depth reversal

In the cropped Tabletop replay, the Mac recovered one ankle after losing the knee and the previous thigh. The local fit gave the ankle the same depth as the hip. The resulting knee bend put the thigh through the upper body. Projecting the foot onto the Mac image concealed a large error along the viewing ray. At tick 1347 the old foot was 13 px from its target on the Mac and 686 px away on the phone.

The new test reconstructs the proposed knee and checks the thigh segment against the fitted rib ellipsoid with a 50 mm margin. For an ankle pointing back toward the chest, it tests the far intersection of the ankle ray with the reach sphere. Extension must run away from the chest and have a small component across the pelvis. This only runs on acquisition without a knee or a remembered thigh. The trunk-direction test protects a normal crouch. For the separate case of copying the direction of the visible leg, a foot already crossing toward the other hip in the source image rules out that shortcut.

A second failure showed up with one elbow observation and two wrist observations. A small change in vertical agreement could switch a straight arm between two depths on successive frames. For exposures within 20 ms the tracker can use a wrist pair with vertical disagreement up to 40% of forearm length when the observed elbow ray and total reach corroborate the estimate. The combined residual must be below 20% of upper arm length. When replacing a bend more than 35% of upper arm length away, the limit is 15%. If the pair fails and the carried reach exceeds 95% of full extension, use the wrist ray from the camera that sees the elbow and carry the previous forearm direction. Both checks use measured joints, fitted segments and recent motion. The simulator's truth enters only the audit.

### Movement and return

The [motion windows](hatha-v21.18-motion.csv) report peak absolute joint error and its tick, peak screen error, residual velocity, missing samples, excess travel and reversals in each projection. These windows use the usual 8 ms phone lead. The peak can move to a different tick.

| Motion | Ticks | Joint | Mac, mm | Phone, mm |
| --- | --- | --- | ---: | ---: |
| Tabletop, crop | 557–585 | left ankle | 1,493 → 211 | 1,516 → 376 |
| Tabletop, crop | 1325–1353 | left ankle | 1,494 → 200 | 1,520 → 373 |
| Tabletop, field scan | 557–585 | left ankle | 1,458 → 205 | 1,454 → 385 |
| Tabletop, field scan | 1325–1353 | left ankle | 1,459 → 195 | 1,452 → 371 |
| Downward Dog | 1560–1586 | left wrist | 329 → 44 | 352 → 88 |
| Half Lift, ultra-wide | 336–356 | left wrist | 788 → 96 | 828 → 161 |
| Right wrist, phone on left | 216–257 | right wrist | 868 → 868 | 880 → 880 |
| Half Lift, main | 336–356 | left wrist | 672 → 157 | 700 → 199 |
| Chair into Half Lift | 327–338 | left wrist | 248 → 29 | 269 → 49 |

At tick 1349 of the cropped Tabletop, both ankle observations had aged out. The Mac and phone errors fell to 94 and 291 mm at that tick. In Downward Dog the peak phone wrist velocity error fell from 5.73 to 0.84 m/s.

The [timing runs](hatha-v21.18-timing.csv) cover six windows at 33 phone leads from 0 to 32 ms. Across both views the largest Tabletop ankle error fell from 1,520 to 380 mm. In Chair every lead and view had a smaller position error but a larger peak velocity error. The worst position error fell from 270 to 67 mm while the worst velocity error rose from 0.58 to 1.52 m/s. In Half Lift with the main phone camera, 34 of 66 view and timing combinations improved in peak position error, 32 worsened. At a 32 ms lead, the phone error at tick 350 rose from 737 to 785 mm. The wrist was still moving toward the camera as the phone lost it. Missing counts repeat across metrics.

### Measuring reversals

The independent `scripts/audit_motion.py` reads all 24 joint and view combinations per tick. It checks truth agreement between views, time order and complete rows. Use `--match` on two traces to require identical time, pose, world target, focal length, camera range and support labels. These labels summarize recent observations and do not establish simultaneous exposure or identical detector pixels.

* Each tick contributes its elapsed time times `1 / (1 + (error_mm / 100)^2)`. Missing world positions earn zero. This continuous score complements the fraction within 100 mm.
* Excess travel sums predicted path length minus true path length over complete 200 ms windows, floored at zero. Velocity change measures the difference between consecutive residual velocity vectors in m/s. Gaps invalidate the affected windows and triples. Return error measures the change in residual across a gap, with the duration recorded separately.
* `--links` counts a reversal when an estimated shoulder-to-wrist or hip-to-ankle vector points more than 90° from its true direction. `--pairs` requires each predicted joint to be closer to the opposite target than to its own. Both measures record absent pairs separately and break a run on missing data. A flag describes the reconstructed positions and cannot establish which input labels were wrong.

Across 19 matched pairs of complete traces, both versions had 74,528 missing world positions and 80,348 incomplete travel windows. The continuous score averaged over 456 joint and view tracks rose from 0.61332 to 0.61484. Peak excess travel over 200 ms fell from 829 to 721 mm. Peak change in residual velocity fell from 11.46 to 11.34 m/s. The largest change in error across a gap fell from 1,411 to 851 mm. A planted foot still travelled up to 459 mm in 200 ms in both builds. In Low Cobra the phone saw the right ankle while the Mac did not. Its position error fell from 512 to 211 mm during the slide at ticks 1299–1305. The error was already above 400 mm when tracking resumed in Plank. Rate limiting the later correction alone would leave the leg misplaced.

Backward reaches fell from 377 to 140 joint and view ticks. The right wrist on the left-side phone course still points the wrong way for 1.4 s. Bilateral reversals increased from 60 to 66 ticks. The six additional flags involve the phone knees in the cropped field scan as the leg returns, including ticks 1355–1357. The longest reversal remains the knees in the matching stress course at ticks 892–909. Both versions had 53,660 missing reach pairs and 51,646 missing bilateral pairs.

One development build passed the position checks but alternated between two wrist depths in Chair. At ticks 327–338 the phone's peak excess travel in 200 ms was 943 mm. Using the wrist ray on the elbow side reduced that to 128 mm. The released 21.17 wrist had only 15 mm of excess travel in the same interval, but remained misplaced by up to 269 mm. The new regression checks both position and velocity against truth.

### An ankle with no knee

The [ankle trials](hatha-v21.18-ankles.csv) score both rendered views after each camera exposure. The classic 76 cases test a long absence followed by the return of just the Mac ankle. The new 28 trials move the foot through a forward tuck or kick, reveal the Mac ankle at 0 ms, the phone knee at its next exposure from 200 ms, and restore both legs from 400 ms. Each setup checks fixed link lengths, knee and ankle height, and the imposed detection pattern. The 21.17 control uses the same new harness and unchanged 21.17 solver. Each sample contributes to the denominator even if no position was reconstructed.

| Trials | Samples per version | Missing ankles | Under 100 mm | Over 900 mm | Peak error |
| --- | ---: | ---: | ---: | ---: | ---: |
| Classic | 5,282 | 1,076 → 1,076 | 1,501 → 1,827 | 592 → 192 | 1,457 → 1,274 mm |
| Moving return | 1,946 | 508 → 520 | 431 → 663 | 56 → 0 | 1,172 → 782 mm |

The extra 12 missing ankle samples were in the oblique 25° tuck. Peak error on available samples there fell from 981 to 154 mm. Restoring detections still leaves the noisy 30° field kick badly misplaced. Both versions miss by up to 763 mm with all 28 estimates present and none within 100 mm. Presence after return is a weak test on its own.

A separate timing check added 10° and 20° tucks and shifted the first Mac ankle observation one frame earlier and later while keeping the knee and full-return times fixed. All three runs scored the same 700 ms interval. Each had 2,502 view samples and 56 → 0 errors over 900 mm, with 12 more missing samples. The reports archive includes the variant, source and raw measurements under `ankle-phase`.

### Wrist continuity

In the 321,408-sample reach challenge the percentage within 100 mm rose from 68.699% to 68.893% and jumps over 100 mm fell from 3,315 to 3,297. In the separate 107,136-sample gap challenge the score went from 66.766% to 66.847% while jumps rose from 624 to 629. The first 250 ms after return had 258 jumps compared with 252 previously, close to the ceiling of 260. Missing estimates stayed at 1,868 and 3,496 respectively.

### Overall results

The [full matrix](hatha-v21.18.csv) compares 11 previously measured sets plus two more with scene and noise seeds 217912 / 984251 and 57219831 / 52731892. All 1,794 courses have equal weight for world accuracy. Both builds rejected 106 scans, counted as misses, and produced 2,916,576 frames each.

| Measure | 21.17 | 21.18 |
| --- | ---: | ---: |
| All courses within 100 mm | 74.763% | 74.833% |
| Device profiles within 100 mm | 98.772% | 98.772% |
| Stress within 100 mm | 62.723% | 62.888% |
| Field calibration within 100 mm | 47.578% | 47.681% |
| Torso within 100 mm | 75.901% | 75.901% |
| Absent joints | 2,896,067 | 2,896,187 |
| Missing world positions | 3,233,200 | 3,233,320 |
| Worst joint error | 1,520 mm | 1,073 mm |
| Mean of peak joint errors | 430.3 mm | 423.0 mm |
| Mean 95th percentile chest orientation error | 6.97° | 6.97° |
| Mean 95th percentile scale error | 11.46% | 11.46% |
| Peak planted step | 326 mm | 326 mm |
| Peak velocity error | 11.62 m/s | 11.73 m/s |
| Mean longest failure | 15.34 s | 15.33 s |

World accuracy rose in 531 courses and fell in 130. The worst joint error decreased in 93 and increased in 57. Peak velocity error decreased in 170 and increased in 158. Missing world positions increased by 120 across both views. The longest failure improved in six courses and worsened in none. No chain detached and no arm crossed its own fitted rib envelope in either build. Those checks can miss displacement of the entire pose and overlap with the true body. The independent torso estimate still found up to 96 mm of excess penetration in the 19 traces.

The largest remaining error is a 1,073 mm right ankle miss, unchanged from 21.17, at tick 1327 in `mac-1080-phone-main26-l-stress`, seed 211258 with noise 639205. The largest regression in course peak error is in `mac-center-phone-sensor-r-field`, seed 217019 with the default noise. A left wrist miss at tick 1746 raised the course peak from 514 to 937 mm. Removing the fallback for a rejected wrist pair restored the previous peak. A separate experiment limiting it to observations within 20 ms also restored the previous peak. The same fallback prevents the Chair alternation reported above. Preserve both cases when evaluating alternatives. The highest velocity error in 21.18 occurs at the left wrist at tick 1588 in `mac-720-phone-sensor-r-field`, seed 218306 with noise 482671.

A separate set of 138 courses chosen after freezing the solver used seed 4117315 and noise 10912367. Accuracy went from 77.12% to 77.16%, with 43 increases and 13 decreases. That set is excluded from the table. The largest decline there was on a noisy cropped phone, from 58.17% to 55.78%. The synthetic inputs start after landmark detection. Camera images, local anatomy and subject motion still need a live check.

Both ankle suites, both wrist suites, 61 selected replays, six timing sweeps, 10 anatomy views, five still fixtures and nine layouts passed their checks. The extra two wrist timing probes are diagnostic. Neither their improved averages nor the motion gates guarantee continuous tracking in every pose.

### Reproduction

Run from the project root. The first command builds the offline checker if needed. The expanded timing comparison also uses the two cases in `checks/chair.py` in the reports archive. It applies the same scorer at leads 0 through 32 ms to Chair and the second Half Lift setup.

```sh
MIRROR_HATHA_NOISE_SEED=851287 scripts/test-hatha.sh build/tests 217356 mac-center-phone-crop-r-stress
MIRROR_HATHA_NOISE_SEED=851287 scripts/test-hatha.sh build/tests 217356 mac-center-phone-crop-r-field
MIRROR_HATHA_NOISE_SEED=482671 scripts/test-hatha.sh build/tests 218306 mac-1080-phone-crop-r-field
MIRROR_HATHA_NOISE_SEED=712483 scripts/test-hatha.sh build/tests 211266 mac-1080-phone-main26-r-stress
env -u MIRROR_HATHA_NOISE_SEED scripts/test-hatha.sh build/tests 217019 mac-1080-phone-ultra13-r-stress
env -u MIRROR_HATHA_NOISE_SEED scripts/test-hatha.sh build/tests 217019 mac-center-phone-main26-r-stress
build/tests/check --ankles build/tests/mobile.csv --split
python3 scripts/audit-ankles.py build/tests/mobile.csv --split --verify
python3 scripts/audit-depth-phase.py build/tests/check --reversal > build/tests/reversal.csv
python3 scripts/audit_motion.py --links --start 1325 --end 1353 build/tests/hatha-217356-noise-851287/mac-center-phone-crop-r-stress/mac-center-phone-crop-r-stress.csv
(cd scripts && python3 -B -m unittest test_motion)
```

### Follow-up on wrist timing

An [experiment with the age of wrist observations](hatha-wrist-trial.md) improved four targeted replays, but displaced the wrist by more than a meter in two other Half Lift trials. That change was withheld. Three additional regression windows now check the transition on both sides and after noisy calibration.

## Mirror 21.20 • Check wrist depth against the returning view

[Results, tradeoffs and replay commands](hatha-v21.20.md) cover seven wrist transitions at each camera update, a new false-crossing score, 2,070 repeated courses, 132 occlusion and timing challenges and 138 new scene trials. The worst Chair wrist error in the targeted 15 Hz replay fell from 937 to 339 mm. The false-crossing count stayed at 226 in the separate challenge.

## Mirror 21.21 • A raised arm returns to view

[Depth choices and replay commands](hatha-v21.21.md) cover a raised arm reappearing above a crop, an arm hidden by the nearer one, and a backward swing when both possible elbow positions fit the camera outline. In the 132-course synthetic challenge, false crossings fell from 226 to 96 wrist samples with the same number located. A separate moving-camera trial still misses a returning wrist by over a meter.

## Mirror 21.22 • A leg pointing toward or away from the camera

[Results and replay commands](hatha-v21.22.md) cover the Low Cobra depth error, a hidden hip in Plank and controls with tucked knees. Across two synthetic challenges, knee and ankle samples over a meter off fell from 1,003 to 154 without losing a previously located sample. Overall accuracy across the wider 2,760 trials changed very little. A lunge during a camera gap still produces a large error.

## Mirror 21.23 • When both views lose the hips

[Results and replay commands](hatha-v21.23.md) cover the transition from a forward lunge to Plank and an alternate rise. Across two crops and 33 camera timings each, left ankle misses over one meter fell from 540 to zero at identical coverage. In 72 held-out courses, large thorax errors fell from 681 to 550. A newly exposed wrist ambiguity and a separate ankle reversal remain.

## Mirror 21.24 • When only the elbow stays in frame

The [Downward Dog regression](hatha-v21.24.md) uses the visible part of a cropped forearm to check its depth. Across 33 camera timings, left wrist errors over 400 mm fell from 146 to zero with unchanged coverage. A different right forearm reversal remains when both cameras see the hand but cannot agree on its 3D location. The replay commands include both failures.

## Mirror 21.25 • Using the second view when absolute depth fails

In the [right forearm replay](hatha-v21.25.md), shifting the phone exposure by 1 ms moved the wrist by less than 6 mm at the failure frame, down from 405 mm. Errors of at least 400 mm fell from 594 to zero across 33 timings. When both arms rose earlier in the sequence, a separate 1 ms comparison worsened to 197 mm. The replay includes that open case and a large depth error when the entire far arm disappears.

## Mirror 21.26 • Keeping the arm steady as the wrist leaves one view

The [arm timing and cropped wrist tests](hatha-v21.26.md) caught a large change in elbow depth when a raised hand passed above the phone image. In the Downward Dog replay, moving the phone exposure by 1 ms caused 152 differences over 100 mm across the two views. That fell to four. In 20 unseen courses, wrist error steps of at least 100 mm fell from 1,662 to 1,584. Large jumps during almost stationary motion rose from 54 to 62. The report preserves the worst examples for follow-up.

## Mirror 21.27 • Arm depth when a shoulder disappears

The [Chair and reaching tests](hatha-v21.27.md) now check both views when a camera loses the far shoulder. In 76 fresh synthetic courses, false wrist jumps fell from 1,870 to 1,644. Six scans still failed on each build. The report also preserves a lunge where a wrist matched the Mac marker within two pixels but missed in depth by 36 cm, and a Cat pose where the wrist oscillated for 20 frames.

## Mirror 21.28 • Wrist stability in Cat

The [paired wrist tests](hatha-v21.28.md) caught two competing depth estimates alternating on every tick. Over 33 exposure timings of the original Cat case, both views now follow the slow right wrist without any 10 cm jumps. Across 80 fresh camera and timing trials, false wrist jumps fell from 2,156 to 1,825. A second Cat case with hidden elbows added six severe errors. The report preserves it and traces a separate meter-scale wrist miss to an upper arm changing depth direction on the way down from Salute.

## Mirror 21.29 • Lowering a raised arm

The [overhead return tests](hatha-v21.29.md) check both possible elbow depths against the wrist. The original arm reversal disappeared at all 33 camera timings, and peak wrist error fell from 1,064 to 340 mm. The wrist can still jump during a handoff. Reversing direction with the hand hidden remains difficult.

## Mirror 21.30 • When only the wrist stays visible in profile

The [overhead return replay](hatha-v21.30.md) now uses the phone wrist to check which elbow position is reachable. On the original field case, peak wrist error fell from 972 to 183 mm. All 33 timings at 15 Hz avoided arm reversals. Overall accuracy barely changed. The report isolates a remaining 20 Hz reversal and a broad-body case where wrist error improved but the arm moved farther into the reference torso.

## Mirror 21.31 • Lowering an arm between camera updates

The [20 Hz overhead replay](hatha-v21.31.md) caught a depth reversal when the two cameras were a millisecond closer together. At the original pair of timings, the largest difference between the two wrist estimates fell from 983 to 43 mm. Across 33 timings the worst wrist error fell from 949 to 350 mm. Fast reversals, short tracking gaps and errors in torso scale still matter. Additional trials showed larger misses at some 12 Hz timings and more forearm overlap with the reference torso.

## Mirror 21.32 • Lowering a hand as the profile returns

In the [paired wrist replay](hatha-v21.32.md), the two checks on elbow depth now share one reach allowance. Across 33 camera timings, the worst right wrist error after either camera update fell from 968 to 377 mm. This corrected the arm reversal in that sequence. The overall hit rate barely changed. A quick second lift, drops in the phone frame rate and near-simultaneous camera updates can still cause jumps.

## Mirror 21.33 • When the wrist rays disagree

The [profile wrist study](hatha-v21.33.md) follows the arm down from an overhead reach through the next 50 display ticks. Across 84 simulated timing cases the worst wrist miss fell from 960 to 245 mm. No arm link reversed in that window. A broader test still found errors when the phone reported an old or incorrect wrist. The elbow also sometimes settled less accurately after the descent.

## Mirror 21.34 • When a sleeve hides the elbow

A microsecond of camera timing could move the elbow by 341 mm during a forward reach. The [paired exposure test](hatha-v21.34.md) now checks both absolute placement and agreement between nearby timings. In 288 additional runs, arm errors of at least 350 mm fell from 10,861 to 8,621. The tracker still makes abrupt corrections after holding a pose. The full matrix remained at 75.14% within 100 mm.

## Mirror 21.35 • Wrist motion between camera updates

In the [held reach replay](hatha-v21.35.md) the largest change in wrist position error during the correction fell from 318 to 164 mm. Both views now draw the same intermediate arm pose. Fast reaches can lag. The full matrix stayed near 75.14% within 100 mm. A separate stationary test found that a 0.02-pixel change in the measured elbow could shift the wrist 191 mm in depth. The report includes the failed alternatives and their moving-arm controls.

## Mirror 21.36 • Holding a reach

A stationary sleeve test caught a wrist jumping almost 20 cm after one camera lost the elbow. The [four reference holds](hatha-v21.36.md) now stay under 41 mm. Wider trials still show errors during depth reversals and when the phone loses both shoulders.

## Mirror 21.37 • Reaching toward the profile camera

With one elbow hidden, the Mac could still see the wrist moving toward the phone. The [paired reach tests](hatha-v21.37.md) show the worst wrist jump falling from 184 to 86 mm across ten timing and direction combinations. Depth remains unreliable when the wrist labels swap, especially after both local forearms disappear.

## Mirror 21.38 • Wrist depth and identity

During a forward fold, one view could pull the other wrist estimate back toward the shoulder. A separate detector error traded the two wrists while both shoulders were hidden. The [occlusion and timing tests](hatha-v21.38.md) measure both failures, including the intervals when a missing camera reference prevents scoring a drawn wrist in 3D.
