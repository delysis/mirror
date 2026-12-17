# One body, two views

**Tracking goals · Mirror 9 baseline**

A person facing the Mac turns toward the phone, pauses halfway, then finishes facing the phone. Through the whole movement, both panes must show the same person in the same pose from their respective viewpoints. The camera with the clearest view of each joint changes continuously. The body keeps its calibrated dimensions.

## Mirror 21

Each camera can now carry its own [lens calibration](camera-profiles.md).
The solver and renderer use the same focal lengths and image center. They
can combine two wrist or ankle observations in the chest frame. The GPU
projects the bones and the CPU projects the guides with the same depth
correction. When only the face remains in a view, registration accounts
for the eyes being closer than the chest. An inferred calibration keeps
its original timestamp through reuse and fades out after a short gap.

A profile view can drive a forward bend when the front view loses the
torso. Recent orientation helps locate the center of the pelvis from one
hip. A rejected outline can fade visually without influencing the next
pose. Sweep can recover its neutral reference from steady centered samples.
The fit, camera link and hip reference are separate results.

When a knee or elbow disappears, the nearest plausible bend depends on
the observed endpoint, the two segment lengths and the last bend relative
to the moving body. Arms are checked against an approximate rib volume.
An unsupported hand or foot can still disappear. Invisible joints remain
estimates, and the collision check covers bone axes, not every surface.

The [Hatha replay](hatha.md) measures placement, orientation, visibility
and motion over an entire sequence. It also reports how often all twelve
joints are accurate in both views at the same instant.

## Mirror 20

The [paired close-up replay](../Tests/PairedCloseChecks.swift) moves the
head and chest toward the Mac while the phone sees lateral travel.
At close range the nearer face occupies more pixels per unit of length
than the chest. Projecting both with the chest scale left the rendered
eyes too close together. Mirror now estimates the difference from eye
spacing and face height when the face is near frontal and fully in frame.
It applies a bounded correction to that camera's projection of the skull
and jaw about the top of the neck. The two views retain one world pose,
one set of skull dimensions and one jaw hinge. This approximates local
perspective without a calibrated focal length for either camera.

The [arm sweep](../Tests/ArmSweepChecks.swift) moves each arm across,
behind and above the body, including a hand near the temple during a
brief loss of face landmarks. With the Mac alone, a reliable pair of
eye points supported by the head outline can preserve the scale. With
both cameras, the close-up correction can persist for up to 360 ms
while the body detector still sees the eyes. The test measures the rib
and skull axes across the sweep and checks a real approach and return.

The [Level replay](../Tests/MacLevelChecks.swift) checks the line through
the rendered hip sockets. When a broad frontal pair stays almost flat,
two distinct, consistent spatial observations can supply a lift. Both
cameras use the same vertical evidence in the paired solve. Repeated
copies of one depth estimate cannot confirm a lift.

The [Rock replay](../Tests/MacRockChecks.swift) changes only the shape
of the lower back in profile, with no visible seam. The Mac can now learn
this reference from accepted side samples during a full single-camera
scan. The paired solve uses the contour or waistband measurement from
the time-matched phone frame, even if the front view loses the hips.
Rock estimates change relative to that side hold. A frontal image alone
cannot establish this angle.

## Mirror 19

In the Mac-only [reach replay](../Tests/ForwardReachChecks.swift), two
open palms remain visible while their elbows are missing. Mirror 18 drew
the hand from the palm tracker even when the body fit had dropped the
whole arm. Mirror 19 uses an enlarged palm and a tracked shoulder to
estimate a forward reach. The elbow lies on the intersection of two
spheres centered on the shoulder and wrist, with radii taken from the
upper arm and forearm lengths. Recent elbow motion guides the bend.
The hand stays attached at the tracked wrist. One camera cannot determine
the exact elbow position in this pose. The estimate stays out of the
paired solve.

When an elbow drops below the Mac crop, the wrist detector can still
supply an endpoint. The fit preserves that measurement even when it
cannot trace the sleeve. A nearby lower edge and evidence from a hand,
sleeve or recent upper arm allow the same two-link solve at ordinary palm
size. As the palm approaches, the solver blends the estimated depth
and bend direction before placing the elbow. The replay checks a hand
beside the head, a moving wrist by the ribs, a short dropout and the
measured arm on the other side.

The shoulder tests separate two effects. In the
[outline replay](../Tests/GirdleChecks.swift), fingertips extend the
silhouette above fixed shoulder markers. The tracker keeps the last
outline correction while the cap is covered. In the
[marker replay](../Tests/ForwardReachChecks.swift), a covered shoulder
also moves sideways in the detector. With the hips out of frame, a recent
clear shoulder span and eye spacing can constrain that lateral error.
The uncovered shoulder, changes in distance and vertical shrugs still
drive the model. The gold rings continue to show the original readings.

The [distance replay](../Tests/StabilityChecks.swift) varies shoulder
spacing below the arm-raise threshold. The cropped fit keeps separate
eye-spacing references for the face and body detectors and briefly
holds its last scale when their evidence disappears. With a frontal
face and cropped hips, the initial shoulder correction comes from the
saved scan or a neutral ratio. The shirt test changes the outline
after both a confidence dip and a tracking interruption.

The [temple replay](../Tests/CraniumChecks.swift) merges tracked hands
with the sides of a synthetic head. While fingers are near the temples,
the tracker bounds the silhouette estimate using eye spacing and ignores
upward scale corrections from those contaminated edges. This depends on
usable hand and eye landmarks.

## Mirror 18

### Why the pelvis could lock after Rescan

A controlled replay changed only the Mac shoulder labels on the final
scan frame. In Mirror 17 the chest initialized facing backward. The
tracker then interpreted correct shoulder labels as reversed to preserve
that heading. The raw hip heading remained near zero, but the twist limit
pulled the rendered pelvis toward the incorrect chest. Moving the bad
reading one frame later avoided the lock.

| Simulated phone angle | Mirror 17 chest | Mirror 17 displayed pelvis | Mirror 18 chest and pelvis |
|---|---:|---:|---:|
| −65° | 137.32° | 69.71° | 0.43° |
| −71° | 145.71° | 78.10° | 0.32° |
| +75° | −152.03° | −84.42° | −0.25° |
| +90° | 180.00° | 112.39° | 0.00° |

Both bones received the same camera rotation. The false twist stayed at
the 1.18-radian limit (67.61°) across these placements. The original live
capture lacked raw landmark history, so this replay identifies a mechanism
that matches the displayed angles without proving the exact live input.

[Paired heading](../Sources/PairedPose.swift) starts from the facing
direction established by a neutral scan. A short pause retains the last
heading as a prediction. After a gap near profile, the solver favors the
previous left and right assignments through a reversal. Sustained disagreement
can still correct a bad assignment when fresh pairs support the correction.
The [replay](../Tests/HeadingRecoveryChecks.swift) reads the chest and pelvis
transforms in both panes after a bad scan frame, a pause and a turn back
through profile. A long gap in both cameras during a reversal can still
leave the heading temporarily wrong.

When the hips leave the Mac picture, agreement between the change in eye
spacing and the change in shoulder width can establish a new distance.
This lets a [close approach](../Tests/CropContinuityChecks.swift) continue
even when the side view shows little lateral movement.

The [arm solver](../Sources/SharedLimbs.swift) can combine a palm seen in
one camera with an elbow seen in the other. It uses the forearm length to
place the wrist along the palm's viewing ray. Near a pocket, elbow support
can keep the last measured finger curl attached to the estimated wrist for
up to 0.55 seconds. Hidden fingers carry no new measurements.

## Mirror 17

The [arm fit](../Sources/Girdle.swift) measures the hand along three
directions relative to the scanned proportions. It uses the spacing of
the knuckles, the wrist-to-knuckle lengths and the first finger joints.
Three visible knuckles are required. Each camera filters its own estimate
and lets it decay when the hand disappears.

The [shared pose](../Sources/SharedBody.swift) keeps the arm lengths and
wrist position in one body. Each lens projects the arm with a gradual
change in magnification. The [vertex shader](../Sources/Mirror.metal)
pins the shoulder, elbow and wrist and interpolates distance between them.
A single-camera palm already fits the observed pixels. A paired palm gets
its magnification once, after the shared hand has been reconstructed.
The change is local to the arm and estimates relative distance. Turning
a hand edge-on or closing it can make the estimate less reliable.

The [Metal replay](../Tests/ReachChecks.swift) compares two palm sizes at
fixed elbow and wrist locations. It checks forearm thickness, finger
tendon alignment and unchanged chest pixels. The [paired replay](../Tests/PairedReachChecks.swift)
projects the same reach from either side and compares both cameras'
reconstructed joints in the shared frame.

With hips below the crop, raising the arms can change the shoulder
measurement that also sets the estimated torso height. The
[distance filter](../Sources/Stability.swift) checks the change against
eye spacing when both are available, and holds the projection during
a raised arm when that check is unavailable. [The cropped replay](../Tests/StabilityChecks.swift)
includes missing face landmarks, an approach and a retreat.

## Mirror 16

Losing a stream used to remove the pelvis heading from the local joint fit
even while the surviving lens was still tracking it. With the wearer facing
away, that fit could mistake the reversed hip line for a missing hip and
infer a sideways lean. The active camera now carries its latest direction
into the next fit. The link stays off until both cameras contribute again.

With the same [synthetic rear turn](../Tests/RearTurnChecks.swift) and a
400 ms stall on each feed in turn, the largest change in rendered chest
orientation fell from 14.1° to under 3.5° between sampled frames. The check
also bounds absolute heading error so freezing the model cannot pass.

## Mirror 15

The calibrated mannequin now retains its last chest-centred pose and the
angular velocities of the head, chest and pelvis. [Session](../Sources/Session.swift)
updates this history when it selects a new camera sample. Drawing a second
pane, changing a plate or redrawing a frozen frame consumes no extra time.
A stall removes that camera's measurements. A fresh single view can keep
updating the common heading until the second view returns.

[PairedPose](../Sources/PairedPose.swift) predicts shoulder and hip directions
separately across the ±180° boundary. It tests four possible left/right
assignments against the recent direction and projected span. A broad,
nearly face-on baseline carries little information about small turns.
If the other baseline vanishes there, the filter continues recent motion
briefly. The accepted side assignment follows each limb to the hand or foot.

[SharedBody](../Sources/SharedBody.swift) limits angular speed and acceleration
before rebuilding the column. Twist and inclination have separate bounds
relative to the chest. The neck and trunk have bounded lengths and travel.
An early profile detection can guide the head if it agrees with the previous
pose. When a face vanishes, the head moves with the rib cage and gradually
returns toward neutral. [Limb motion](../Sources/SharedLimbs.swift) carries
an obscured joint with its parent for up to a quarter second. These are
kinematic tracking constraints. Neither camera measures internal joint forces.

[The rear turn replay](../Tests/RearTurnChecks.swift) crosses the rear heading
in both directions, looks over one shoulder, injects incorrect side labels,
briefly stalls each stream, then returns to the front. It checks the actual
render transforms in both panes, including every cervical link. Both the
final direction and the largest motion between frames matter. A smooth
half-turn in the wrong direction still fails. [The limb replay](../Tests/LimbMotionChecks.swift)
checks attachment, marker swaps, missed frames and responsive reaches.

[The heading replay](../Tests/AxisContinuityChecks.swift) moves an eleven-frame
failure across 75 points in a turn, in both directions and with four phone
placements. It tests swapped labels in both views and collapsed shoulder
and hip spans separately. A long swap in only one view near exact profile
can still be ambiguous because that camera sees the joints cross at the
same position.

## Mirror 14

[Session](../Sources/Session.swift) aligns the two views on the Mac clock. The slower feed supplies its latest frame. The other offers its current frame and up to two previous frames within 150 ms. Selected frames must be within 100 ms of one another. The selected images, masks and observations stay together. Stale or multiple-person observations cannot supply a shared pose.

After camera separation is established, [SharedBody](../Sources/SharedBody.swift) converts the two candidate fits into observations relative to the center of the chest. It solves in Mac coordinates with right, down and away axes. A horizontal image coordinate constrains X in the Mac and X cos φ − Z sin φ in the phone. Both vertical observations constrain Y. This assumes level cameras and weak perspective. Each camera retains its own pixels per atlas unit and image origin.

- [The head](../Sources/PairedHead.swift) uses the clearer view of the jaw and combines compatible skull rotations. A close portrait registers its camera using the eyes when the other camera supplies the torso. An observed zero opening is a valid measurement.
- Both silhouettes can constrain the curve of one spine between the skull, upper thorax and pelvis. One rib cage carries the thoracic organs. Both views receive the same breathing excursion.
- [The limbs](../Sources/SharedLimbs.swift) use confidence at each joint. Fixed lengths constrain the collarbones and long bones. Each hand or foot uses the better observed distal chain attached at the shared wrist or ankle.
- The renderers receive two projections of that solution. A chain link confirms the shared model. Local projection and framing still differ. Without a camera baseline or a current fit for a pane, local tracking can continue without the link. A paired face can still supply jaw motion before camera calibration.

[The paired replay](../Tests/PairedHeadChecks.swift) injects a false profile opening, a cropped front camera, delayed frames and a conflicting arm. It compares every active transform in chest coordinates and checks that a phone-only arm raise changes the Mac wrist in height and depth. Agreement here measures internal consistency. Real registration accuracy also depends on landmark quality and camera calibration.

## Mirror 13

The [crop replay](../Tests/CropContinuityChecks.swift) checks the scale
shown during Hold and after the shoulders return. The distance filter now
keeps the projection accepted by the paired solve, including its vertical
scale. The last measured distance survives a shoulder dropout while both
pelvis centers and the opposite chest remain visible. The [thorax test](../Tests/RestShapeChecks.swift)
checks the actual bone transforms as live spine estimates change.
[Sweep](mannequin.md) refines the camera angle and torso sections across a turn.

## Mirror 12

The coupled distance check compares apparent zoom to lateral travel in the other camera. The roll estimate weights each image by the squared horizontal separation of the hip markers and their confidence. The same estimate drives Level and the rendered hip sockets. When the Mac loses the torso, the phone continues applying the atlas-to-camera rotation to the pelvis. Relative torso twist uses the shortest signed angle and a bounded range.

The [three-phone replay](../Tests/SensorSessionChecks.swift) passes synthetic [Mirror Sensor](sensors.md) packets through the production scan and pose filters. When both main hip lines disappear, the opposite side and rear still supply a signed hip direction. Joint measurements time out independently of the phone connection.

## Mirror 11

The cropped-view replay in [PairedChecks](../Tests/PairedChecks.swift) keeps the phone on the hips and gives the Mac only the nose and shoulders. The chest turns 42° while the pelvis stays still, then the pelvis turns 14°. The phone runs one frame behind. The replay repeats after clearing motion history while preserving calibration, then removes the Mac observations entirely and turns the pelvis 20° each way.

With a cropped Mac view, the solver recovers shoulder span from the measured shoulder line and the other camera’s independently scaled horizontal projection. Near profile the constraint becomes weak, so it keeps the recent span. A single hip line admits two yaw solutions. The solver chooses the one closest to recent hip motion, using the chest as a starting direction on acquisition. A camera near profile gives much stronger evidence than a frontal view. The same pelvis filter continues on the phone when the Mac loses the torso. These checks use synthetic landmarks and read the final rendered bone transforms.

## Mirror 10

[PairedPose](../Sources/PairedPose.swift) fits signed shoulder and hip axes in a common coordinate system. Both renderers draw the same chest and pelvis rotations from the two estimated angles. The link symbol in **G** marks a shared solution. The head and limbs still use camera-specific fits. A full joint-by-joint body solve and full camera calibration remain open.

[PairedChecks](../Tests/PairedChecks.swift) runs the two sessions from synthetic landmarks through the rendered bone transforms. It checks the change of camera roles during a quarter turn, a separate hip twist, the return, and missing landmarks as the wearer turns away.

## Mirror 9 rotation failure

In the live session, the wearer reported unstable anatomy on rotation. The saved arms-crossed frame documents a different issue, a forward lumbar curve in the phone view. It does not establish the size or timing of a rotation error.

In Mirror 9, each [session](../Sources/Session.swift) fits its own trunk. [StandingSample](../Sources/Standing.swift) then restricts which observations can contribute to the paired stance and pelvic correction. The [synthetic replay](mirror-9-rotation.csv) called the compiled Mirror 9 posture check with known angles and all four shoulder and hip markers visible. With cameras 90° apart, placing the phone on either side gave the same result. This isolates the angle cutoffs from detector noise.

| Turn | Mac yaw magnitude | Phone yaw magnitude | Eligible for paired stance |
|---:|---:|---:|:---|
| 0° | 0° | 90° | Both |
| 25° | 25° | 65° | Both |
| 28° | 28° | 62° | Both |
| 29° | 29° | 61° | Mac only |
| 30° | 30° | 60° | Mac only |
| 38° | 38° | 52° | Mac only |
| 39° | 39° | 51° | Neither |
| 45° | 45° | 45° | Neither |
| 60° | 60° | 30° | Neither |

The phone check requires yaw magnitude above 1.08 radians. The Mac check requires less than 0.68 radians. The first cutoff is about 28.1° into this turn and the second is about 39.0°. Both cameras can still be drawing anatomy when the paired correction loses its inputs. [ProfileTracker](../Sources/TurnTracker.swift) also hands off when projected shoulder separation exceeds 68% of its estimated span. A visible skeleton in both panes tells us little about agreement.

## What the scan establishes

- Keep one subject model. Save bone lengths in a common unit, hip joint spacing, shoulder and trunk proportions, head dimensions and body contours. Record uncertainty and coverage for each measurement. Only a successful new calibration replaces these proportions.
- Estimate each camera’s projection, orientation and position relative to a common frame. Use available lens calibration, then check projections against corresponding landmarks across poses. If the stationary pose leaves the geometry ambiguous, collect a small turn and return. Keep absolute distance in body-relative units unless a metric reference is available.
- Keep camera placement separate from body shape. If the phone moves, reject its inconsistent observations until its placement is recovered. Preserve the subject model.

## What changes during motion

1. **Time.** Pair observations using capture timestamps mapped to a common clock. Estimate residual wireless delay from shared motion. Mirror 9 used delivery time. The [capture callback](../Sources/Camera.swift) now maps valid presentation timestamps to the host clock. A fresh arrival can still show an earlier pose. Buffer briefly, reject stale or repeated observations, and count each image once.
2. **Pose.** Maintain one persistent 3D root position, orientation, joint rotations and velocities. Predict from recent motion over the measured interval. Fit the projected joints and body outlines to both cameras together. Weight each observation by visibility, confidence, timing and agreement. Use a robust loss so one mistaken landmark has limited influence.
3. **Constraints.** Preserve bone lengths, shared joint centers, anatomical left and right, and connected vertebrae. Bound joint movement and penalize implausible acceleration. Allow independent head, jaw, shoulder girdle, chest and pelvis movement. Estimate the curve of the back from unobstructed contour samples with the scanned tissue depth. Reject arm and clothing edges that conflict with other views.
4. **Occlusion.** If one view loses a joint, keep the other view and connected bones in the solve. With neither view observing it, allow a short bounded prediction, reduce confidence, then hold or fade the unsupported part. Reacquire smoothly. Never let the previous subject’s state attach to another person.
5. **Display.** Project the same solved pose at the same time into both panes. Mirror each completed image once. Keep diagnostic landmarks independent of the fitted model. Report contribution and residual per camera so a visible but unused camera is detectable.

## Acceptance checks

| Replay or live check | Required behavior |
|---|---|
| Turn from 0° to 90° and back, phone on either side, then repeat at an oblique placement | No switch in body identity, left/right reversal, scale step or loss of a usable observation solely because of yaw. Inspect 28°, 29°, 38°, 39° and 45° explicitly. |
| Rotate hips under a still chest, then reverse the roles | Both panes agree on which segment moved and in which direction. Keep shift, roll, tilt and turn distinct. |
| Cross arms, raise them, then bend forward with the Mac hips cropped | Preserve torso and skull dimensions. Follow the back in profile and foreshorten the frontal torso. |
| Hide one shoulder or hip in one camera, delay the phone, disconnect and reconnect | The other camera continues to constrain visible joints. Old frames cannot pull the body back to a previous pose. |
| Step away and back repeatedly for one minute | Return to the starting projection at the same position. The stored proportions stay unchanged. |

For synthetic replays, log the known and recovered joint angles, projected landmark error in fractions of shoulder span, bone-length drift and worst frame-to-frame jumps. Compare against Mirror 9 on identical observations. Check that both pane renders reference one pose sample. For the live check, freeze the first mismatch and compare the raw rings with each projection. Keep personal camera frames out of the repository.
