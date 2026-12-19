# Group continuity in Mirror 21.41

The most visible failure came **after** the tracker had matched the right person. A crossing or turn could narrow the shoulders enough to slow the overlay down or dismiss it as a prediction. A profile walking across the frame could leave its skeleton 163 pixels behind.

Mirror now checks the current chest and waist observations before allowing a group rig to follow faster travel. If the waist drops out too, an existing partial match needs agreement from the neck and surviving shoulder. This exception expires 350 ms after the last supported observation. It cannot create a new subject from a partial match or keep itself alive.

## Where the overlay landed

The separate placement replay uses two or three people at different depths in a 1280 × 720 view. For each supplied person, it compares the chest origin in the rig delivered to the renderer with the projection of the known 3D chest. It measures the rig before rasterization. Each missing rig is a failure. A present rig fails if its center error exceeds 25% of the nominal projected shoulder span. The paired comparison uses identical inputs for both versions.

| Held-out measure, 87,682 person-frames | [21.40](https://github.com/delysis/mirror/commit/b6a46d4c6e799a60da722db9fc5196503a314998) | 21.41 |
| --- | ---: | ---: |
| Missing rig | 1,166 | 138 |
| Present but outside tolerance | 5,339 | 371 |
| Combined | 6,505 | 509 |
| Longest continuous failure | 1.846 s | 0.750 s |
| 95th percentile center error on present rigs | 41.1 px | 6.0 px |
| One-frame change in center error over 22% of span | 98 | 22 |
| 95th percentile relative scale error | 7% | 7% |

Of the matched observations, 5,998 recovered and two regressed. The separate development set went from 1,532 failures to 84 across 21,968 observations. Removing both shoulders briefly or removing one shoulder and the waist produced 220 missing and 87 misplaced rigs in another 8,685 observations. The new run kept every rig within tolerance there. The 3,780 solo rows matched byte for byte.

Good centering can still hide an incorrect turn. On the constant-yaw profile trial the actor's 95th percentile yaw error was 8.0° near center and 53.2° when the absolute lateral displacement divided by depth exceeded 0.35. At those wider angles the scale error reached 32.35% at the 95th percentile. The 118 missing IDs in the sparse-torso trial persisted.

## Who kept their own skeleton

The previous two-person exception failed to handle crossings in larger groups. The tracker now compares pair exchanges for simultaneous matches, with at most ten pairs across five active tracks. It remembers the relative positions of torso landmarks, gives the nose less influence during head turns and separates changes in shape from translation. The body solver still receives the fresh landmarks. A disappeared subject has a half-second window to reclaim priority. No missing observation supplies cached joints.

[Group results](crowd-v21.41.csv) include each course, group size and aggregate. The synthetic camera observes three to five people in separate depth lanes, shuffles detection order and introduces noise, crops, occlusion or reversals. One person enters first. The scorer joins the returned raw observations back to the input using the unique nose point after tracking. It counts ID transfers, fragmentation and missing outputs as wrong. An ID error can persist for multiple frames. The maximum distance column measures separation between two people during a transfer.

| 1,080 clips per set | Observations | Wrong ID or missing, 21.40 → 21.41 | Wrong primary at end | Wrong on return |
| --- | ---: | ---: | ---: | ---: |
| Group | 460,904 | 12,640 → 3,692 | 87 → 8 | 70 → 44 of 1,278 |
| Turning | 432,616 | 18,476 → 14,269 | 93 → 41 | 261 → 265 of 1,284 |

The turning set varies frame rates, seeds, camera pose, body trajectories and independent head and limb motion. Both sets always supply a nose on visible observations. Both versions returned all supplied observations in these sets. Heavy occlusion remains difficult. The turning set's blind course alone regressed from 8,000 to 8,840 errors, including 63 fragmented observations. The longest transfer in that set lasted 2.114 seconds overall. Both two-person suites retained 14 errors each, out of 409,126 and 699,925 observations. The longest two-person transfer rose from 90 to 100 ms across the two suites.

A separate 499,200-observation challenge removes shoulders and hips. Omissions fell from 19,185 to 4,612, including 4,602 deliberately insufficient observations in each version. Transfers fell from 7,168 to 815. In abrupt replacement tests no weak newcomer acquired a prior ID. A newcomer with one shoulder and hips can still look like the previous person in motion and inherited that ID in 172 of 180 such replacements.

## Vision and paired motion

Offline Vision ran on public stills, including groups of two through five. In two 108-frame runs with reduced exposure, noise and blur, both versions kept at least one rig in every frame and two or more in 104. Both expected centers had a rig within 40 horizontal pixels in 96 frames during continuous capture simulation and 104 with resets between conditions. These checks do not establish live performance in a crowd.

The [paired motion results](hatha-v21.41.csv) are common to both versions. All 276 course summaries, the extra 14 regression cases and the full worst wrist trace matched byte for byte. The two matrices scored 220,896 and 228,384 ticks. Mean per-course fractions within 10 cm were 72.60% and 76.00%, including 10 and 6 unscored courses as zeros. No detached bones or tested rib crossings occurred. This checks the existing collision proxies, which do not cover every mesh surface.

The worst paired position miss still occurs in seed 214101, course `mac-720-phone-main26-l-field`, frame 1075. The right wrist was 991 mm off on the Mac and 1,040 mm off in the phone estimate, with 65 and 351 pixels of image error respectively. The phone relied on the other view for that wrist. This remains a separate depth failure.

## Reproduce

Run on Apple silicon from the repository root. The group tests score supplied landmarks. The render suite includes a small end-to-end group regression with one or both shoulders unavailable for 200 ms, including a waist crop and a three-person turn.

```sh
scripts/test-crowd.sh
MIRROR_CROWD_EXTENDED=1 scripts/test-crowd.sh
scripts/test-crowd.sh --group
scripts/test-crowd.sh --turns
mkdir -p build/comparison
git show b6a46d4:Sources/Camera.swift >build/comparison/old-camera.swift
scripts/test-crowd.sh --group build/comparison/old-camera.swift
scripts/test-crowd.sh --turns build/comparison/old-camera.swift
scripts/test.sh --render
scripts/test-hatha.sh build/tests 214101
scripts/test-hatha.sh build/tests 77180743
scripts/test-hatha.sh build/tests 214101 mac-720-phone-main26-l-field
```

The local synthetic reports archive includes the larger placement probe, paired scores, weak entrant tests, public-fixture Vision scripts, raw motion summaries and worst wrist trace. No live capture was used.
