# Keeping a group visible near the frame edge

Mirror 21.47 restores **19 missing overlays** in the two offline Vision tests below without losing a previously covered person. Two frames still went blank in the darkest distant group. The checks measure the rigs sent to the renderer. They cannot certify the final transparency mask or live camera performance.

## Why people disappeared

* Two people in `bcc` frame 6 still had both eyes, nose and shoulders at 33 and 42 pixels of shoulder span. Their hips had gone below the frame. [Registration](../Sources/Registration.swift) formerly required both hips below 6% of the short image edge. Small crops can now use the measured shoulders when the pelvis could be below the image, no reliable hip, root or knee disagrees, and the face fits between the shoulders. The estimated torso remains marked partial.
* A more distant full torso can now use its projected length to clear the 4% scale check. Both shoulder and hip pairs must be strong, with independent face geometry when the shoulders alone fall short. The shoulder minimum stays at 26 pixels.
* In `ssc` frame 8 the detector still reported a group but only one body passed association. [Session](../Sources/Session.swift) now uses the same group status for frontal and profile registration. People who were never separated still cannot share a fit.
* [ProfileTracker](../Sources/TurnTracker.swift) used 35 pixels to start and continue a side view. A few noisy pixels could remove every rig at once. An existing group track can now follow a measured 26–35 pixel equivalent span with both shoulders and both hips, a profile observation less than 150 ms old and the normal motion checks. A new track still has to clear the original acquisition threshold. The earlier association filter also has a 3% size test, so the smallest sizes can be unavailable at high resolution.

## Public image checks

Each scene uses two public source photos with independent motion, scaling, clipping, color, blur and exposure changes. The tracker receives pixels without scene labels. Each horizontal region can contribute at most one hit. This measures availability in separated regions, with crossings tested separately.

| Replay | Measure | 21.46 | 21.47 |
| --- | --- | ---: | ---: |
| [Distance](distance-v21.47.csv) | At least one | 120/120 | 120/120 |
| | All intended people | 106/120 | 111/120 |
| | Occupied person positions | 300/320 | 307/320 |
| | Visible to missing transitions | 6 | 5 |
| [Edges and dim light](crops-v21.47.csv) | At least one | 218/224 | 222/224 |
| | All intended people | 142/224 | 149/224 |
| | Occupied person positions | 466/574 | 478/574 |
| | Visible to missing transitions in continuously visible regions | 19 | 18 |
| [Room](room-v21.47.csv) | At least one | 216/216 | 216/216 |
| | All background positions within 80 horizontal pixels | 129/216 | 129/216 |

Distance had 309 observed positions. In `xbb` frame 0 one observation differed by one pixel between runs, with identical rig centers. Varying the hit tolerance from 65 to 130 pixels preserved the totals. The longest missing run fell from three frames to two. The two remaining observed misses had horizontal shoulder spans of 27 and 20 pixels.

Edges used 16 scenes at 1280 × 720. The codes b, p and s select large standing, smaller posed and small standing figures. The c, d, l, r and t cases exercise bottom crops, bottom exits, side exits and top exits. The x region contains only lower legs. The exposure varied around −1.6 to −5.1 stops. Neither replay transferred IDs between occupied regions or put a rig on the 105 negative regions. Edges had 11 fragmented IDs in both builds. Fourteen of 33 ambiguous positions had a rig and were excluded from positive and negative counts. Of 96 missed positions, 50 lacked observations. Frames 4 and 5 of `ssp` still had no overlay.

Placement and orientation remain imperfect. The number within 45 pixels of the approximate shoulder target rose from 414 to 420. Two `ssc` samples worsened from 29 and 27 pixels to 50 and 49 as the earlier acquisition lagged a rapid translation. One tiny standing actor retained a near-90° profile estimate. Nine adjacent heading changes exceeded 30° in both versions, with 400 and 413 eligible comparisons respectively. Sprites have no absolute 3D angle labels. During the room pass, a foreground person can also cover a background position.

## Independent geometry and identity

The [projection sweep](range-v21.47.csv) uses 24 moving trajectories per condition at each of four heights from 480 to 1440 pixels. It varies focal length, depth from 5.2 to 10 m, proportions, roll, yaw, lateral movement, sampling rate and landmark noise. Bands use true projected widths before noise. Of 4,441 small bottom crops, accepted fits increased from 137 to 3,864. The unobserved hip estimate still missed by over a quarter of a shoulder span in 2,190 accepted cases. A partial rig should not be used to measure pelvic position. Mid-frame missing hips, shifted neighboring faces, weak landmarks, inverted hips and solo controls were unchanged.

A [second projection test](edge-v21.47.csv) ran 23,328 frames through association and registration with people entering, disappearing and returning. Clear small crops went from 0 to 861 of 861, changing hip visibility from 362 to 824 of 863. A one-third-span eye midpoint tolerance allowed 61 of 863 mixed detections with another person's shoulders 0.45 spans away. The quarter-span limit rejected all of them, at a cost of 52 genuine yaw and 206 pivot samples versus that candidate. It retained 617/699 yaw and 480/699 pivot samples. Deliberately coincident paths still caused 10 ID reuses among accepted registrations. Abrupt replacements caused 36 in each of two scenarios. Counting only successful registrations can hide identity errors from a build that renders fewer people.

The [ownership audit](ownership-v21.47.csv) tests the complete session with known moving torsos. After fitting, the scorer matches the source observation to each exposed rig. A strict hit requires the initial ID and a center within a quarter of the actor's shoulder span, at least as close to that actor as to any other. On the held-out trajectories with two or three visible people, 37,588/37,588 frames kept at least one rig, 37,451 kept every rig and 37,063 met the strict test for every person. There were 38 losses from the preceding visible frame, 118 unassigned observations and 118 available centers closer to another person. The swapped-label replay retained at least one on 11,265/11,265 group frames and met the strict test for everyone on 11,097. Both sets were unchanged.

Association remains fallible. [Additional occlusions](transfer-v21.47.csv) reproduce an ID trade with seed 12309, course `both`, after a seven-frame gap. Allowing constant velocity to run longer than 220 ms reduced wrong-owner observations from 1,838 to 766 on 5,120 held-out crossing clips. A separate 5,120-clip set with stops, reversals and acceleration worsened from 11,897 to 21,711. The longer prediction was rejected. The [existing association suites](hatha-v21.45.md) were unchanged, including 2,854 wrong or missing assignments among 432,566 supplied observations in the swap suite.

## Controls and replay

The [paired results](hatha-v21.47.csv) cover 414 courses and 673,920 frame pairs across three seeds. Twenty-four courses failed to start tracking. Mean course accuracy within 100 mm was 74.86%, 75.85% and 75.06%, including failed starts. The tables retain missing joints, placement, angular, scale, step, speed, support and collision measures. No detached links or measured rib crossings were reported. A genuine unresolved depth failure remains at frame 563 of `mac-center-phone-main24-r-field` on seed 214701. The left ankle in low cobra missed by 1,053 mm in the Mac reconstruction and 1,030 mm on the phone. All three matrices, this trace, 14 targeted cases, solo trajectories and 67,368 arm endpoint comparisons matched 21.46.

The [registration](../Tests/RegistrationChecks.swift), [session](../Tests/CrowdPlacementChecks.swift) and [continuity](../Tests/HoldChecks.swift) checks keep the failing cases in the regular suites. The local 21.47 synthetic report archive contains the supplementary scene generators, scorer, raw numerical results and replay instructions. From the [project setup](../README.md), run

```sh
scripts/test.sh --render
for mode in --group --turns --hidden --swaps; do
  scripts/test-crowd.sh "$mode"
done
for seed in 214601 214701 27184479; do
  scripts/test-hatha.sh build/tests "$seed"
done
scripts/test-hatha.sh build/tests 214701 mac-center-phone-main24-r-field
```
