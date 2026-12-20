# Keeping distant people visible in a wide shot

Mirror 21.58 for macOS recovers small figures that the full image detector missed or placed poorly. In the dim [Dock group test](group-dock-v21.58.csv), **blank frames fell from 440 to 99 out of 3,156**. All visible people had an overlay in 978 frames, up from 147. At least one non-faint overlay was close to a person with current detection support in 3,037 frames, up from 2,592.

These are camera-free comparisons with 21.57 on the same Mac. The image tests use Apple's Vision detector on public photos composed into moving scenes. The 3D tests feed synthetic observations into the tracker. Neither measures live performance at a venue.

## What changed

The old detector could report four people yet provide only one usable fit. One repeatable example uses four 190-pixel-tall figures at −4 EV on a 1,280 × 720 canvas. In the [permanent test](../Tests/RenderChecks.swift), the torso targets are at 160, 480, 800 and 1,120 pixels across. The new projected centers were 159.6, 479.5, 799.3 and 1,119.3. This compares the rigs delivered by the session, downstream of detection and registration.

On wide inputs, the detector now checks two overlapping views when the full view finds no pose, finds fewer poses than faces, or sees a small or unresolved torso. Each view covers 57.5% of the width. The overlap gives people near the center room on both sides. The detector maps the new measurements back into original, unmirrored coordinates before assigning identities once. It never stitches limbs from separate views together.

Only upright observations with four supported torso points can supplement the original set. A new observation too close to the artificial edge is ignored. A close match can replace a weaker small observation. A resolved foreground torso keeps its original fit. Repeated unsuccessful searches of a completely empty scene wait 150 ms. A full-frame face or pose can immediately trigger another search. The extra passes cost processing time. On the two-person crossing trial, median detector time went from 22.1 to 41.1 ms, and the 95th percentile from 28.7 to 46.7 ms. The timing run alternated the builds in A–B–B–A order and excluded the first two frames per clip, leaving 1,184 calls per build. It used offline, unoptimized runners and independently generated foreground cutouts. These figures measure detector time and exclude session fitting and rendering.

## Dim groups

Dock uses moving and partially obscured cutouts in separate horizontal lanes. Seeds 5, 17 and 24 give 789 distinct group images. Each detector result runs through four session clocks, so **3,156 is a count of replayed frames**. The association clock remains at 24 Hz. The session sees 24, 15, 48 Hz or jitter with gaps. The other populations below have their own denominators.

| Group measurement | 21.57 | 21.58 |
| --- | ---: | ---: |
| At least one occupied lane with a rig | 2,716 | 3,057 |
| All occupied lanes with rigs | 147 | 978 |
| Rigs in occupied lanes, out of 11,268 people | 5,116 | 8,148 |
| Center within 45 px | 4,943 | 8,000 |
| At least one within 45 px with current support and opacity above 0.5 | 2,592 | 3,037 |
| All people within 45 px with opacity above 0.5 | 139 | 929 |
| Lost after a non-faint close fit | 294 | 282 |
| Detection ID changes within a lane | 140 | 100 |
| IDs seen in another occupied lane | 0 | 0 |
| Center errors above 90 px | 12 | 15 |
| 95th percentile center error in pixels | 37.1 | 27.5 |
| Worst center error in pixels | 113.6 | 131.1 |

The first three rows count any supplied rig in its lane, including a fading one. The stricter [placement and direction check](group-direction-v21.58.csv) requires opacity above 0.5. Current support additionally requires a detection within 45 px of the target. Only the frontal standing cutout has a known forward orientation. Among 7,400 such group appearances, fits within 45 px and 60° of both chest and hip heading rose from 3,229 to 5,184. Backward chests at close placements fell from 91 to 42. None changed from a passing fit to a backward chest. Newly recovered people can still face the wrong way.

**Losses matter even when totals improve.** Across solo and group rows, 488 previously blank frames gained a rig and 24 went blank. In Pass 24, ticks 2–5, the closer view improved all four torso confidences but put the eyes farther to one side. The [small-body registration check](../Sources/Registration.swift) still rejects that head turn. At 48 Hz on Half 24, tick 19, the shoulder measurement was within 7 px but the rig missed by 131 px. On the original clock, Hide 5, ticks 15–17, the old placement lingered as the person moved. Solo coverage went from 132 to 255 of 348, with four errors above 90 px versus zero. The number of residual placements across all lanes after a person left rose from 1,642 to 1,795. None exceeded the 430 ms expiry check.

## Other lighting, positions and crossings

* In [Night](group-night-v21.58.csv), blank group frames fell from 56 to 6 of 214. In the three Counter sequences they fell from 289 to 38 of 642. All visible people were covered on 122 Counter frames, up from four. Fits within 45 px rose from 415 to 1,334 of 2,286. Losses after a fit rose from 43 to 88. The stricter heading test counted eight backward chests, up from one. Across group and solo frames, all ten newly blank Counter frames had a detected yoga figure rejected by the upright knee check.
* [Compass](group-compass-v21.58.csv) moves subjects across the crop boundary. It uses disjoint 75 px matching regions and excludes opacity below 0.2. Any matched rig rose from 282 to 314 of 314 group images. All people matched in 239, up from 108. All passed the 45 px and 60° placement and heading thresholds together in 214, up from 96. Across all 1,086 solo and group appearances, there were 280 newly passing placements and five losses. Near the seam, passes rose from 167 to 229 of 268. Backward chest samples rose from eight to ten. No rig appeared on the 98 never-occupied frames. Fading overlays after departure rose from 88 to 102.
* A [separate crossing test](group-pass-v21.58.csv) composites two segmented copies of the same figure at different sizes and exposures. The first timing run varied from the initial reference trace on 173 rows. To isolate the tracker, the scored test fixes the cutout mask and verifies the pixel digest of all 624 inputs before comparing builds. They pass through one another's line of sight or reverse before crossing. Both rigs were near their targets in all 464 clearly separated frames in each build. During 160 contested frames, at least one non-faint rig stayed near a target on 145 frames, up from 141. Ownership is unscored during the overlap. Both builds exchanged two IDs in trial 3 on reversal, affecting 32 subsequent observations. One additional ID change occurred in the new build. These images use predetermined paths and approximate shoulder centers. They do not establish exact joint depth.
* The hand-entered overlap checks also expose a remaining ambiguity. When two shoulder centers almost coincide and only one small torso is resolved, a clearer observation can displace its neighbor. Changing the order of two nearby detections can change which one survives. A threshold that keeps more neighbors also admits translated duplicates. Those experiments remain outside this release.

## Additional seeds and overlap

The [second Dock comparison](group-dock-extra-v21.58.csv) uses the same scene generator, different lighting and different trajectories. The test split is visible in the [direction data](group-direction-v21.58.csv). Each pair covers 526 group images on four clocks. Mirror receives only the images and timing. The scorer keeps target locations separate.

| Seeds | Blank group frames | Everyone covered | Within 45 px out of 7,512 | ID changes | Chest reversed by at least 105° at a close placement |
| --- | ---: | ---: | ---: | ---: | ---: |
| 59, 102, previously used to inspect detections | 72 → 28 | 147 → 701 | 3,713 → 5,461 | 112 → 88 | 15 → 13 |
| 213, 491, first evaluated after freezing the source | 199 → 33 | 125 → 607 | 3,488 → 5,312 | 112 → 92 | 5 → 46 |

The last column uses the frontal cutout and excludes faint output. On the last two seeds, supported and correctly oriented placements rose from 2,388 to 3,321 of 4,636, while the new backward placements included seven runs reaching four consecutive frames. The largest change in position error between consecutive frames increased from 58.5 to 95.7 px. This is a remaining tradeoff. Higher detection confidence alone cannot establish orientation.

In a separate 748-frame test with overlapping silhouettes, frames with any rig rose from 745 to 746. Everyone was covered in 708 frames, down from 711. Stray placements increased from one to five. Four followed an outward-moving person just after a crossing in dim light. In another sequence with a foreground bystander and two to five people in the background, at least two rigs stayed on screen in all 216 frames. Background hits within 80 px rose from 612 to 613. Someone in the foreground can also occupy a target location.

## Controls and remaining limits

With identical observations supplied after the detector, the two builds preserved the same outputs. These checks prevent a change in detection from being credited as a better pose solver.

* Across the 13 named [session tests](session-v21.58.csv), 103,604 of 103,825 group frames had at least one rig, 91,229 had all and 86,172 kept all original IDs. There were 1,922 losses following a fit. The subtotal includes only the first nine suites. The [ID audit](group-ownership-v21.58.csv) had [no changed clips](group-changes-v21.58.csv). The controls include [entrances](group-arrivals-v21.58.csv), [replacements](group-relay-v21.58.csv), [folds](group-hinge-v21.58.csv), [repeated trials](group-repeats-v21.58.csv) and [matched crossings](group-rivals-v21.58.csv). Rivals still has 14 transfers.
* Across [eight occlusion tests](group-occlusion-v21.58.csv) all 94,720 occupied frames retained a rig. Everyone appeared on 93,320, with 134 target losses. [Door](group-door-v21.58.csv) still reports 548 observations with inherited IDs. [Turns and reversed labels](group-evidence-v21.58.csv) and [side-on tracking](group-motion-v21.58.csv) retain their earlier limitations. All 48 stationary controls kept both rigs and the target ID through 2,880 frames. The peak heading step was 0.085°.
* [Paired 3D motion](hatha-v21.58.csv) used 138 courses on each of three seeds. All 414 summaries, 14 targeted trials and two individual joint traces matched the previous build on the same inputs. There were 386 completed courses, 666,432 frames and 28 failed starts. With equal weight per course, including failed starts, 73.98% of samples fell within 100 mm. There were 717,637 missing and 796,132 unlocated observations. These sets can overlap. Neither view recorded a stale frame, detached link, arm entry or crossing through the rib proxy, or socket inside it. Missing observations can hide collisions.
* Averaging the per-course 95th percentiles over completed runs gives 136.0 mm absolute error, 33.7 px image error, 11.0% scale error, 6.9° hip axis error, 10.2° shoulder axis error, 7.1° thorax error and 17.5 mm step error. Worst joint error reached 1,120.6 mm, peak velocity error 10,197 mm/s and planted step 339.9 mm. Within-100-mm rates for local, partner-only and hidden joints respectively were 86.9%, 49.8% and 29.6% on the Mac side and 83.7%, 65.6% and 28.5% on the phone side.

### Reproduction

The [test harness](../Tests/RenderChecks.swift) includes the small group regression and deterministic overlap checks. The local synthetic report also includes the public fixture runners, camera-free scenes, measured inputs, scoring scripts and manifests.

```bash
./scripts/test.sh --render
./scripts/test-crowd.sh --group
./scripts/test-crowd.sh --turns
./scripts/test-crowd.sh --hidden
./scripts/test-crowd.sh --swaps
./scripts/test-hatha.sh build/tests 215001
./scripts/test-hatha.sh build/tests 215801
./scripts/test-hatha.sh build/tests 726835
```
