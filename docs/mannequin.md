# One body from a moving scan

**Mirror 14** · [Try Sweep](guide.md#sweep) · [Two-camera tests](paired-tracking.md)

The strongest constraint is structural. Give the person a single set of dimensions. For each instant, estimate where those dimensions project into each camera. When the head leaves the picture, a projection above the frame is a valid answer.

## What changed

The paired neutral scan gathers at least 1.25 seconds of steady observations. It rejects movement. That is useful for measuring a steady reference, but many repetitions of one pose cannot reveal what a turn reveals.

**Sweep** adds an optional second pass with both ordinary cameras. It uses the live shoulder and hip detections and the two silhouettes. It keeps numerical measurements in memory and stores the fitted dimensions locally. Camera placement belongs to the current setup.

1. The [sweep solver](../Sources/TurnScan.swift) normalizes each view by its own measured shoulder-to-hip distance divided by the neutral torso ratio. This assumes a nearly upright turn. A hinge or a large twist is a poor calibration pose.
2. The signed shoulder baselines give two projections of one axis. If the observed horizontal components are a and b, and camera separation is φ, the other component is (a cos φ − b) / sin φ. The solver searches near the initial angle for the separation that keeps this axis length consistent across the turn. It checks the estimate on reserved samples.
3. Seven angular ranges cover both sides and center. Each needs at least four usable pairs. No range can contribute more than 16. The phone frame must be new and the two timestamps within 100 ms. A stationary return closes the measurement. The sweep times out at 30 seconds.
4. At 17 heights between the upper chest and pelvis, fit a cross section to the visible edges. The squared diameter of a rotated ellipse is W² cos² θ + D² sin² θ. The fit downweights large residuals, including arms that merge into a flank. Only rows with existing width and depth, enough coverage and improved reserved-sample error replace prior values. At least six rows must have a supported fit and the aggregate validation error cannot get worse.
5. Both views adopt the same fitted torso envelope. Head, limb and torso length measurements stay with the neutral scan. **Fitted** can mean that the existing dimensions already won the comparison. A canceled or unsuccessful sweep leaves them intact.

### Where the little skeleton came from

The camera-specific distance filter stored its own estimate *before* the paired correction. At the first loss of joint detections, that hidden estimate could suddenly become visible. A second path could promote a bad reading to the new reference after the shoulder line went missing.

[Stability](../Sources/Stability.swift) now retains the corrected scale and height. A continuing silhouette can transport the last scale through a hold. [PairedPose](../Sources/PairedPose.swift) preserves the distance reference through a shoulder gap when both pelvis centers and the other camera's trunk are still available. It retains the original position so a real step still counts.

There was also a separate stretch in the renderer. With a measured torso length, [the thorax](../Sources/Chain.swift) now uses that rest length at the current camera scale. The chest can rotate, the vertebrae can move, and [breathing](../Sources/Mirror.metal) can deform the lower ribs and diaphragm without live spine length stretching the heart and viscera.

## What the replays show

All numbers below come from synthetic observations. The two live captures showed tracking and a hold. The failure itself was reproduced in a replay.

| Check | Measured result |
|---|---|
| [Cropped head, false small landmarks, then Hold](../Tests/CropContinuityChecks.swift) | Before the history fix the rendered scale fell to 47.6% of the starting size. With the fix it held at 99.1%. |
| Missing shoulders, bad reacquisition, then clean frames | The last clean frame previously drew at 49.6%. It returned to 100.0% within rounding. |
| Same replay, real approach with the head out of frame | Expected 125%. Final scale 124.1%. Peak scale error through the sequence was 0.98%. |
| [Chest and organ transforms](../Tests/RestShapeChecks.swift) | 26 cases covering changed spine estimates, tilt, turns, zoom, manual trim and missing measurements. |
| [Production sweep](../Tests/TurnScanChecks.swift) | On clean synthetic silhouettes with the phone at ±75° and ±90°, a deliberately biased neutral waist measurement improved to within 0.005 shoulder spans of each target diameter. |
| [Session handoff](../Tests/SweepSessionChecks.swift) | Both renderers used the same fitted sections. Cancel and phone interruption preserved the previous shape. |

A separate [geometry experiment](../Studies/TurnScan.swift) compares equal budgets of 81 paired observations. With the simulated phone at 65°, a still pose admitted two equally good explanations, a depth of 0.661 shoulder spans at 65° or 0.758 at 90°. A varied turn recovered 65.5° and 0.661. Across 28 unseen poses, mean projected-width error fell from 9.44% for the right-angle assumption to 0.20% for the turn fit. This experiment supplies noisy yaw in training and true yaw at evaluation. Its baseline is an assumed right angle. The app already estimates a neutral camera angle, and the live sweep uses detected joints.

Reproduce with `swift Studies/TurnScan.swift` and `./scripts/test.sh --render` on the development Mac.

## Remaining calibration work

[The paired pose](paired-tracking.md#mirror-14) now drives both viewports. Its origin is the chest. The cameras still estimate their own image scale and translation. Further calibration can recover camera position and a persistent body trajectory across the room. Keep three kinds of state separate.

| Lifetime | Parameters | Update rule |
|---|---|---|
| Person | Paired limb lengths, skull and thorax dimensions, jaw hinge, pelvis socket spacing, spinal rest lengths, surface sections, atlas attachments | Solve across calibration poses. Freeze after validation. Save coverage and uncertainty with every dimension. |
| Camera setup | Lens and crop, distortion, 3D pose, clock offset and drift | Re-estimate on framing or equipment changes. Preserve the person. |
| Instant | Root position and orientation, pelvis, coupled vertebral rotations, girdles, jaw, limbs, hands, breathing | Fit every active view to the same pose at a common exposure time. |

**Timing first.** Mirror buffers recent frames and accepts pairs up to 100 ms apart. At one meter per second, that can be 10 cm of apparent disagreement. Estimate residual lag from a brief irregular hand sweep, and interpolate confident landmarks to a common time. Reject ambiguous periodic matches. Keep timestamps and uncertainty when forced to extrapolate. [Takahashi and colleagues](https://openaccess.thecvf.com/content_cvpr_2018_workshops/papers/w34/Takahashi_Human_Pose_As_CVPR_2018_paper.pdf) use human joint observations for spatial and temporal calibration. [OpenCap](https://journals.plos.org/ploscompbiol/article?id=10.1371/journal.pcbi.1011462) synchronizes keypoint motion before reconstructing the body.

**Decide how much geometry to measure.** A slow turn works with the present video setup in relative units. For a fixed room, offer a separate calibration with a rigid checkerboard of measured square size. Use several tilted observations spanning each lens, then shared stationary placements facing halfway between cameras to recover relative placement. Validate on withheld corners. A known distance sets metric scale. The board also supplies many point correspondences for lens and camera pose estimation. [Zhang's planar calibration method](https://www.microsoft.com/en-us/research/publication/a-flexible-new-technique-for-camera-calibration/) provides the starting point. Detect crop changes, because an automatically reframed camera can invalidate that fit.

**Spend the extra compute on varied poses.** After neutral and Sweep, add a diagonal step, arm reach, elbow and knee bends, gentle hip hinge and return. Select a small set of well-separated frames instead of giving long pauses more weight. Alternate per-frame pose fitting with shared camera and rest-shape updates. Minimize robust image-space joint error, visible silhouette distance, and changes in joint velocity. Use confidence and visibility per landmark. A clipped contour contributes no measurement of the missing edge. Hold out an entire motion and compare both cameras with the previous fit. [Anipose](https://pmc.ncbi.nlm.nih.gov/articles/PMC8498918/) combines reprojection, temporal consistency and segment-length constraints.

**Constrain motion by construction.** Use rigid transforms and fixed offsets down the limb chains. Give each shoulder girdle its own elevation and protraction. Preserve total spine arc length, distribute curvature over the chain and bound relative twist between pelvis and thorax. Attach the organs in local atlas coordinates with explicit respiratory motion. Keep the mouth's expression independent of the mandible. [SKEL](https://download.is.tue.mpg.de/skel/main_paper.pdf) is a useful example of driving surface and skeletal geometry from one articulated model. Mirror can keep its current atlas and Swift renderer.

**Handle weak observations explicitly.** Exterior video estimates the surface. Organ positions remain atlas placements. Shoulder and hip landmarks alone leave forward pelvic rock and lumbar flexion ambiguous, a limitation also discussed in [OpenCap](https://journals.plos.org/ploscompbiol/article?id=10.1371/journal.pcbi.1011462). Give a visible seam, back contour and independent depth observations separate confidence. Distinguish hip translation from pitch. During a dropout, propagate pose briefly, reduce uncertain motion and preserve the person's dimensions. Never fit a smaller body to the remaining rectangle.

**Acceptance test.** Replay a turn, approach, crop and hinge with unequal fields of view. Inject 25, 75 and 150 ms offsets, stale frames, missing joints and one camera moving. Compare held-out silhouette edges and joint reprojections in both views. Also measure bone lengths, socket separation and organ offsets in body coordinates before projection. Verify that true travel changes apparent size, a crop alone cannot change it, and the only reflection is the final image transform.
