# Mirror 21.66 · Narrow turns and cropped arrivals

The tracking comparison uses [21.65](hatha-v21.65.md) at `3394732` and a frozen candidate changing [TurnTracker](../Sources/TurnTracker.swift) and [Session](../Sources/Session.swift). It predates the new anatomy controls. These are camera-free replays. Counts overlap between experiments.

## Three regressions to keep

The [Swift checks](../Tests/CrowdPlacementChecks.swift) run in `scripts/test-render.sh`. They exercise both directions with a blank pixel buffer and projected landmarks.

* **Turning through square.** A body with 84% of the reference shoulder width never got broad enough for the old fit to release its previous turn direction. With a measured lens, the tracker can compare how much the shoulder and hip lines converge on one side. It requires agreement over two samples and limits angular travel on a correction. With no face, knees or bystander history, the final twelve samples of each turn had 98.55° chest error before and 8.55° after.
* **Arriving at the edge.** Losing the neck and one shoulder made the visible shoulder the center of a zero-width chest. Paired ears and hips now supply a candidate center, checked against the remaining shoulder and pelvic widths. In a cold frontal start from either edge, the center error fell from 64 px to zero and the false 90° turn disappeared. In a separate moving doorway replay (seed 8423, 22 Hz, tick 29, actor 2), ID 3 changed from lead to guest. The center miss fell from 69.36 to 4.47 px and heading error from 98.30° to 8.30°. In partially hidden profiles the tracker can also use agreement of both knee bends while turn direction is uncertain.
* **A selected phone with no feed.** Selecting a phone had disabled independent Mac turns even before a second feed became live. [Availability checks](group-availability-v21.66.csv) with no phone frames improved solo turn visibility from 910 to 1,197 of 1,197 samples. Correct placements rose from 685 to 1,122. All reported counts in this experiment now match the phone-off control, including 1,197 correct stationary label swaps. A connected phone that stalls while still marked live is outside this test.

For availability, the initial ID must remain, the projected center must be within 0.35 frontal shoulder widths, both lateral axes within 0.55 radians and scale error below 30%. The first 180 ms are excluded. A visible rig needs opacity above 0.5. Missing targets count against correctness. The table separates solo, continuing pairs of people and seven bystander exit times. No phone camera is used in these cases.

## Motion and ambiguous evidence

In 72 repeated-turn clips with a bystander, all 3,312 scored target frames retained a rig. The test varies direction, lane and body width, including a turn back the way the person came and a glance against the turn. Among the 1,104 narrow samples, chest heading errors over 90° fell from 453 to zero and errors under 30° rose from 443 to 1,019. The other two widths had zero errors above 90° in either version. The separate moving-turn test kept 21,664 of 21,780 targets visible in each version. Correct ID, center and both axes within 30° rose from 19,568 to 19,783. Reversing detection order changed zero of 24,300 results, including warmup.

The [rotation table](group-rotations-v21.66.csv) compares the same inputs across versions. It includes a second set of seeds run after the changes were frozen. Fourteen motions vary range, torso proportions, camera focal length, timing, head motion, hip lag, detector noise, brief side swaps and blocked shoulders. Rates vary from 16 to 31 Hz. Each clip uses a 1280 × 720 pinhole projection. Targets enter scoring after 350 ms.

| Seeds | Side evidence | Target frames | Visible before → after | Correct before → after | Chest errors over 90° | Excess steps over 20° |
|---|---|---:|---:|---:|---:|---:|
| 17–56 | Visibility | 40,670 | 40,644 → 40,644 | 26,782 → 31,133 | 5,979 → 1,421 | 8 → 15 |
| 17–56 | Equalized | 40,670 | 37,458 → 37,460 | 19,323 → 26,879 | 8,312 → 2,375 | 10 → 26 |
| 67–82 | Visibility | 15,232 | 15,231 → 15,231 | 9,693 → 10,844 | 2,482 → 547 | 3 → 2 |
| 67–82 | Equalized | 15,232 | 13,576 → 13,576 | 7,126 → 9,103 | 3,030 → 849 | 4 → 2 |

Each row scores the target person. The rotation test requires opacity above 0.5, the initial ID, projected center error below 0.35 true frontal shoulder widths, relative scale error below 30% and both chest and pelvis azimuths within 30°. Azimuth alone cannot establish full 3D orientation. The table reports means and errors over 90° (`opp` and `hipOpp`) only on visible fits. `jump` and `flip` count adjacent fitted chest steps exceeding actual angular travel by over 20° and 45°. `worstMS` measures first to last consecutive chest errors over 90°. A gap breaks the streak. Body-width rows and motion rows subdivide the same totals.

The visibility condition lowers confidence on the far side. Equalized trials retain both arms and remove this deliberate directional confidence signal. Face visibility still depends on angle. The synthetic dark condition adds noise and omissions to landmarks. Neither condition measures live detector recall. In seeds 17–56 the longest equalized wrong-way interval grew from 1,579 to 1,842 ms. The narrow group still had 20.48% mean scale error in the visibility condition. In a separate replay using dim detection confidence patterns, chest headings within 30° slipped from 13,917 to 13,914 of 15,876. All 541 errors over 90° there occurred in trials with injected label swaps.

## Groups and paired controls

Across 13 retained courses, 103,605 of 103,825 group frames retained at least one fit in each version. Every target was fitted on 92,199 → 92,214 frames and every target retained its own ID on 87,146 → 87,158. Of 298,487 visible person-frames, 278,232 → 278,247 kept the original ID and 273,348 → 273,472 also met the 0.35-width center tolerance. Adjacent losses fell from 1,929 to 1,920. Transfers stayed at 291 and sustained exchanges at 107. Close overlaps remain unresolved. In a separate duplicate-report test, correctly positioned original IDs fell from 6,514 to 6,507 of 7,150. The five standard crowd logs matched their baselines byte for byte.

[Paired motion](hatha.md) with seeds 216501, 216601 and 704827 matched all 414 course summaries. The 29 enrollment rejections count as failures. The 385 accepted runs had 664,560 frames, 613,233 missing joint samples and 668,758 without a world location. Neither view reported stale frames, detached chains or crossings of the rib proxy. This segment test cannot rule out mesh intersections.

Mean per-course 95th percentiles on accepted runs were 131.94 mm world error, 33.45 px image error, 10.96% scale error, 6.71° thorax, 6.55° hip axis, 9.70° shoulder axis, 17.63 mm step and 27.80 mm second difference. Worst world error was 1,090.55 mm. A planted ankle jumped 394.31 mm and peak velocity error reached 11.83 m/s. The longest continuous joint failure lasted 62.4 s. Chest-relative hits within 100 mm for local, partner-only and hidden joints were 87.724%, 54.083% and 33.436% on Mac and 85.369%, 66.765% and 32.670% on phone.
