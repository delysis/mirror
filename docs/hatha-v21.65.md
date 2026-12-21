# Mirror 21.65 · Turning after a bystander leaves

Compared with [21.64](hatha-v21.64.md) at `b007ff6`. Two failures looked similar on screen. In one, Mirror still recognized the remaining person but stopped following the turn. In the other, the detector reversed a front-facing person's shoulders and hips in dim light. These tests used known motion and public composites with the cameras off. Counts from different tests overlap.

## One person still in view

In [Fork, suffix.pivot.b](group-summary-v21.65.csv), the person still in view turns away after another walker exits. Mirror kept the right identity on all 98 frames it could fit, but only 34 of 180 frames were within 0.35 frontal shoulder widths of the correct position. The rear-facing pose lost the signed shoulder and hip information when the group became a single person.

[Session](../Sources/Session.swift) now keeps the signed turn calculation for an independently tracked Mac subject, including when the person is alone from the start. Linked views keep their shared orientation. The fit still needs current evidence. The change leaves subject retention and calibration deadlines intact. [ProfileTracker](../Sources/TurnTracker.swift) also avoids locking the direction of an entire turn to one missing shoulder when side visibility contradicts the head cue and there is no depth or established side.

The surviving walker now has **180 of 180 current fits with the original ID and correct placement**. Opposite chest directions away from edge-on dropped from 97 to one. Counting even near-profile sign errors gives two. Removing the face cues on the far side, then also hiding those limbs, left 180 current placements in both variants. The [permanent test](../Tests/CrowdPlacementChecks.swift) varies the lead person and turn direction, reverses detection order, injects bilateral label errors, then checks the second turn after any guest history would have expired.

### Checks against the known pose

| Test | Target frames | Visible before → after | Correct before → after |
|---|---:|---:|---:|
| [Moving turns](group-turn-v21.65.csv) | 21,780 | 19,724 → 21,664 | 16,271 → 19,568 |
| [Independent body and camera variations](group-course-v21.65.csv) | 21,122 | 16,628 → 21,122 | 12,039 → 19,304 |
| [Perspective turns, exits and label errors](group-rotation-v21.65.csv) | 86,184 | 79,505 → 86,167 | 70,664 → 79,645 |
| New seeds within the perspective test | 43,848 | 40,415 → 43,848 | 35,812 → 40,421 |

All three require the target's original ID, center within 0.35 frontal shoulder widths and correct chest direction. The moving test requires chest and pelvis within 30°. The independent test requires chest within 30° and reports pelvis separately. The perspective test requires both within 0.55 radians and scale within 30%. Only observations, times and intrinsics go into those replays. Scoring compares the rig's lateral axes with known camera-space directions. These tests inspect transforms before rasterization. A lateral axis cannot detect rotation around itself. The scale comparison uses frontal-equivalent width even when turning.

* In 270 moving clips the 95th percentile chest error fell from 64.48° to 37.09°, pelvis from 64.27° to 37.63° and displacement of a point 115 mm in front of the chest from 32.56 to 13.80 px. Of the current fits, 29 in each version had the wrong ID. With a bystander present throughout these clips, correct frames rose from 3,869 to 3,899 of 4,356 and errors over 90° fell from 14 to zero. Stationary relabeling and head-only motion kept all 2,420 correct frames each.
* The independent [frame comparison](group-scorecard-v21.65.csv) found 7,338 newly correct frames and 73 newly incorrect ones. All 25,596 person observations now kept the initial ID. Chest errors over 90° fell from 1,330 to 33. Steps over 0.28 widths after removing true motion fell from 19 to zero. Chest steps exceeding real movement by over 10° rose from 185 to 232, none by over 20°. Repeated oscillation between 30° and 56° still scored only 431 of 808.
* Across the perspective test, 6,662 missing target frames returned. Of those, 4,838 met all criteria and 328 faced over 90° away from truth. On [timestamps fitted in both versions](group-common-v21.65.csv), mean center error fell from 2.92 to 1.16 px and mean chest error from 12.10° to 8.45°. Mean absolute scale error rose from 2.62% to 3.66%. The persistent two-person subset was unchanged at 8,797 correct of 9,576 and included the longest continuous wrong-way interval of 1.54 s. In this test, gains came from solo tracking and exits. The 17 remaining omissions each lasted one sample. The noisy subset had 454 → 293 severe errors on common frames, but 621 in total once recovered frames were included. The synthetic noise varies landmarks and confidence. Actual pixel changes are tested separately below.
* In [moving silhouettes](group-mask-v21.65.csv), target visibility went from 9,108 to 9,600 of 9,600. Both axes were within 30° on 7,734 → 9,408 samples, with no change in the 4,800 forward and shallow samples. Scale was within 15% on 8,526 → 9,594. Optimized and debug builds matched on all per-clip counts. These masks and face reports are idealized. The synthetic face supplies exact yaw when visible. The separate perspective test has no such face report and its missing-side variant always removes the far side.
* A [phone selected but never supplying a frame](group-phone-v21.65.csv) exposed an uncovered solo case. In 21.65 the exit test scored the same 7,405 of 8,379 with either setting. Starting alone with the phone unavailable gave 910 visible and 685 correct in 1,197 turn frames. Starting with the phone off gave 1,197 visible and 1,057 correct. A configured pair without evidence from the second view can still suppress the Mac-only turn path.

There are failures when visibility is misleading. [Removing joints on one side](group-occlusion-v21.65.csv) raised useful placements from 4,179 to 8,003 of 9,696, with all 486 remaining chest errors over 90° on near-side losses. [Oblique starts](group-edge-v21.65.csv) improved from 1,334 to 4,369 correct headings out of 6,480. [Looking against the turn](group-counter-v21.65.csv) still yielded 69 severe errors in 1,032 frames. [Repeated reversals](group-spin-v21.65.csv) still had 453 severe errors in 3,312 frames, all on the narrower body.

## Dim groups

In [Counter, seed 1](group-focus-v21.65.csv), actor 1 faces the camera. At tick 6 the detector changed the sign of both shoulder and hip separation in 42 ms. ID 4 returned facing 117°–180° away for ten frames. Lighter background patches had pushed the 98th luminance percentile to 46–47, disabling exposure compensation. The [inference meter](../Sources/Camera.swift) now uses the larger of the upper tercile and half that high percentile, preserving the contrast check, hysteresis and 3.5 stop ceiling. Only the detector's copy is brightened. [Tests](../Tests/RenderChecks.swift) check the threshold, flat inputs, held state and source bytes. The target now misses only tick 2 and stays within 13° on the remaining 15 samples.

[Public Vision comparisons](group-vision-v21.65.csv) measure fitted shoulder centers within 45 px, or 0.8 shoulder widths for Pass. A lost fit is a previously near actor still present but no longer near. One fit per target counts. These are edited public scenes, so they measure changes on controlled images rather than predicting performance in a particular room.

| Group inputs | At least one near | All near | Near person-frames | Lost fits | Transfers |
|---|---:|---:|---:|---:|---:|
| Ordinary | 5,011 → 5,054 / 5,138 | 1,955 → 2,164 / 5,138 | 12,418 → 12,895 / 17,121 | 601 → 507 | 0 → 0 |
| Separate Dock 87 | 1,044 → 1,051 / 1,052 | 330 → 365 / 1,052 | 2,673 → 2,781 / 3,756 | 157 → 127 | 0 → 0 |
| Injected duplicates, matched perturbations | 1,419 → 1,425 / 1,454 | 676 → 727 / 1,454 | 2,836 → 2,959 / 4,040 | 112 → 105 | 0 → 0 |

Ordinary group ID changes stayed at 219, off-target returns rose from 205 to 214 and ordinary solo placements rose from 804 to 809 of 1,009. [Frontal actors](group-orientation-v21.65.csv) facing at least 105° away dropped from 13 to three on Counter and 42 to zero on Dock. Counter had one new flip. [Displacement after removing true movement](group-drift-v21.65.csv) exceeded 20 px on 9 → 12 adjacent pairs on Dock 87. A separate [lighting sequence](group-flux-v21.65.csv) had 721 → 726 quality fits of 756. Its small mixed-light case still gave 9 → 11 backward poses. Its 50 empty frames remained empty.

[Pass](group-matched-pass-v21.65.csv) kept both actors correctly placed, sized, oriented and owned for 463 of 464 separated frames in both releases. The original duplicate generator consumed a different number of random values after detection counts changed. With this continuous stream, trial 13 had different perturbations on 35 of 39 exposures, two transfers and 28 borrowed person-frames. Matching noise per exposure restored 463 of 464 with no transfers. The continuous stream remains a real stress failure. Even with matched perturbations, surplus placements in the full duplicate test rose from 341 to 345.

## Identity through entrances and overlap

[Thirteen retained courses](group-pooled-v21.65.csv) kept at least one overlay on 103,605 of 103,825 group frames in both releases. Every target was fitted on 92,198 → 92,199 and all held their original ID on 87,145 → 87,146. Of 298,487 visible person-frames, 278,229 → 278,232 kept their own rig and 273,351 → 273,348 also met the center tolerance. Losses fell from 1,930 to 1,929. Reversing input order changed zero results across 147,034 frames including supplementary controls. Transfers stayed at 291 and sustained exchanges at 107.

[Course breakdown](group-retained-v21.65.csv) includes three extra controls outside those totals. Doorway added 35 measured yaw changes over 45° at a single repeated entrance, seed 8423 at 22 Hz, tick 29. Both versions fitted the same wrong +90° endpoint for a −8° target. Only 21.65 fitted the preceding solo sample. That also exposed 30 more position jumps over half a width. Another five crossed the threshold with a slightly different prior center. Checks added two jumps in dim light, while Dusk lost one jump and three correctly placed original IDs. The separate Fork test gained coverage but also added four scale jumps and four new transitions into loss while removing 17 others.

[Guest handoffs](group-demote-v21.65.csv), [intermittent duplicates](group-echo-v21.65.csv), [two-person masks](group-duo-v21.65.csv), [coincident projections](group-sightline-v21.65.csv) and [departures after overlap](group-withdraw-v21.65.csv) stayed unchanged. After a matched overlap, a survivor can keep an overlay yet have the correct position and original ID on only 364 of 560 frames. Identical reports can represent either a crossing or a reversal. No improvement in resolving these ambiguous identities is claimed.

## Solo and paired controls

All five standard crowd runs matched the previous logs, including the [four group modes](group-controls-v21.65.csv). The [paired 3D course results](hatha-v21.65.csv) matched every field across three seeds. Of 414 runs, 31 rejected calibration and count as failures. Across 660,816 accepted frames, 670,092 joint samples were missing and 725,276 lacked a world position. Neither view recorded stale frames, detached chains or arm paths crossing the rib proxy. These checks cannot rule out mesh intersections.

The mean of per-course 95th percentiles was 134.77 mm world error, 34.66 px image error, 11.01% scale error, 6.72° thorax, 6.59° hip axis, 9.73° shoulder axis, 17.48 mm step error and 27.43 mm second difference. Worst world error was 1,090.55 mm, planted step 287.14 mm, velocity error 8.775 m/s and sustained thorax failure 8.93 s. Chest-relative hits within 100 mm for joints seen here, seen only by the other camera and hidden from both were 86.78%, 51.95%, 30.64% on Mac and 84.94%, 66.02%, 31.05% on phone.

The Swift suites, 10 plates, five public fixtures, nine layouts and local signature verification passed. The separate synthetic reports archive contains replay instructions and numerical traces. Live performance is unverified.

Mac executable SHA-256 `ac0810e239358f9f0825f966cad6068080822db864b231406445dd123ef1aa76`.
