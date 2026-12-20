# Mirror 21.63 · Keeping the right person after an obstruction

In one public composite, the two people approached each other, slowed and turned back. Apple Vision saw one narrowed shoulder pair, then several fragments. When the larger person came back alone, the tracker gave them the smaller person's ID. Both people stayed switched for the last 16 separated frames. On the same images, the new tracker keeps both IDs.

## What changed

- [Association](../Sources/Camera.swift) gives more weight to torso geometry when several missing walkers have exactly one plausible return between them. Each contender must have more than 100 ms without an update and at least five weighted points in common with the observation. If anyone has a distinct second choice, recent observation or alternate recovery path, the usual costs apply. This affects ranking inside the existing motion gate. It never authorizes a longer jump or prolongs a track.
- Two overlapping crops can each omit a different landmark. The tracker compares all shared positions and requires eight confident matches including a shoulder and a lower-body landmark. With neither shoulder pair intact it tightens the RMS tolerance from 1.6 to 1.2 pixels at 720 lines. A disagreement over 1.5 times the applicable radius still vetoes the merge. A recent crossing can protect two walkers. The duplicate filter keeps one of the supplied observations intact.
- [Session](../Sources/Session.swift) used to erase every guest's motion history when another guest became primary. Promotion now consumes just that person's history. The remaining people still need new observations. Guest histories expire on the ordinary 450 ms schedule. The [three-person test](../Tests/RenderChecks.swift) changes the primary while a third person loses one shoulder for seven frames, then checks the rendered positions and that an exit removes the overlay. Without this fix, the guest disappears during that gap.

## What the counts mean

We compare against 21.62 at `f835637`. All results are offline. The image tests exercise the detector on public cutouts. The landmark tests isolate tracking and fitting with synthetic observations. Scores use separate denominators because a tracker ID, a fitted rig and a visible overlay near the right person are different outcomes. Frames from the same clip are correlated.

### Public images

In [Pass](group-vision-pass-v21.63.csv), the incorrect handoff followed three fragmentary exposures. On the first usable return the old, lower-is-better cost favored the wrong body by about 0.03. Its predicted motion was closer, even though its normalized torso error was 0.224 against 0.082 for the correct body. Removing the last narrowed observation alone also cleared the original switch. The numbers come from a rounded landmark trace. The complete image replay independently checks the outcome.

Across 624 frames, borrowed IDs fell from 32 actor-frames to zero and transfers from two to zero. Both rigs passed the position, ID, size and heading checks in 463 of 464 separated frames, up from 447. The injected repeat variant retained 463. The 32 actor-frames came from **one crossing**, so this result supports that fix without establishing live crowd accuracy.

[Visible group coverage](group-vision-v21.63.csv) requires the displayed rig center within 45 pixels of the expected shoulder center, or 0.8 shoulder widths in Pass. Tests with opacity data also require opacity over 0.5. A loss follows a near placement while the person stays visible. A transfer moves an observed ID from one unambiguous owner to another. The subset rows overlap the ordinary total. The same source images appear at multiple timings.

| Images | Group frames | At least one near | All near | Near per person | Losses | Transfers |
|---|---:|---:|---:|---:|---:|---:|
| All ordinary images | 5,138 | 5,010 → 5,011 | 1,954 → 1,953 | 12,384 → 12,401 of 17,121 | 617 → 608 | 2 → 0 |
| Night subset | 214 | 208 | 111 | 581 → 583 of 762 | 24 → 23 | 0 |
| Counter subset | 642 | 597 → 598 | 130 | 1,352 → 1,364 of 2,286 | 94 → 87 | 0 |
| Pass subset | 464 | 464 | 464 | 928 of 928 | 0 | 2 → 0 |
| With injected repeats | 1,454 | 1,417 | 675 → 676 | 2,817 → 2,830 of 4,040 | 125 → 116 | 0 |
| Separate Dock seed 87 | 1,052 | 1,044 | 330 | 2,673 of 3,756 | 157 | 0 |

The [timing replay](group-timing-v21.63.csv) covers five clocks from 15 to 48 Hz, both detector orders and either no gap or a single omitted tick from 16 through 21. Across 70 correlated variants and 64,890 observed target slots, borrowed IDs fell from 2,488 to 1,352 and transfers from 164 to 88. All ten intact variants had zero borrowing in the new build. Omitting tick 21 at 20 Hz still produced 96 borrowed actor-frames across three clips in each order. That replay removes the isolated return before the second person emerges.

The 12,288 ordinary outputs include 1,009 solo frames, with an unchanged 804 near placements. In group frames 23 actor placements improved across the distance cutoff and six worsened. Keeping a guest's history can introduce lag. In Dock seed 17, stagger clock 2, frame 16, the measured shoulder center stayed near the expected (219, 303), but the new rig was at (205, 351), a 50 px error compared with 6.71 px before. On injected repeats, extra rigs were unchanged at 341. These results limit what we can infer from the much larger gains on the controlled duplicate tests.

For the accompanying data, base, reference and six denote 21.62. Scoped and latest denote 21.63. Noise indicates an injected fault.

### From measured joints to fitted rigs

Across [13 retained courses](group-sessions-v21.63.csv), 103,604 of 103,825 eligible group frames had at least one fit in both versions. [Pooled counts](group-pooled-v21.63.csv) use one opportunity per visible person. A strict fit requires the original ID and placement within 0.35 projected shoulder widths. Reversing the observation order across the 13 courses and three additional entrance, relay and rival controls changed no actor outputs in 147,034 frames.

| Measure | 21.62 | 21.63 |
|---|---:|---:|
| Everyone has a fit | 92,083 | 92,116 |
| Everyone on their original ID | 86,978 | 87,012 |
| Everyone with a strict fit | 83,279 | 83,262 |
| Strict fits of 298,487 visible actor-frames | 273,097 | 273,109 |
| Lost a previously visible fit | 2,024 | 1,988 |
| Ownership transfers | 297 | 295 |
| Sustained swaps | 109 | 109 |
| Sustained errors over one shoulder span | 10 | 12 |

In the separate handoff test, a partially obscured guest kept a fit through 440 ms and lost it at 451 ms. Promoting a guest to primary uses the existing 500 ms limit. After 510 ms, neither path kept a missing ID.

Each of 54 clips also ran with and without [1,169 injected repeats](group-echoes-v21.63.csv). At least one fit stayed visible on all 2,594 eligible frames. With repeats, surplus fits fell from 192 to 10 and transfers from 14 to 3. Original IDs centered within 0.35 shoulder widths rose from 6,045 to 6,508 of 7,150 opportunities. The intervention overlaps the other courses. These copies deliberately stress the association path. They do not measure the frequency of duplicates in live Vision.

### What still fails in a crowd

- On [one shared sightline](group-sightlines-v21.63.csv), both target rigs appeared in 324 of 360 overlap frames in both builds. After one person exited, the survivor kept a fit in 350 of 360 overlap frames, down from 360. On the following 560 frames there was always a fit, but aligned fits on the original ID fell from **490 to 364**. A nearby bystander can mask this failure if we count only frames with any fit.
- In [four independent suites](group-departures-v21.63.csv), at least one genuine overlay appeared in all 36,480 frames. Surplus overlays fell from 670 to 79. A second person lost coverage on 22 additional frames, 21 with asymmetric crops. A separate single-return test kept all visible targets in 750 of 768 return frames. Correct ownership without extras rose from 420 to 452, all gains on one seed. A prototype that restored a second rig when two of three reports had closely correlated errors produced 320 false doubles in 384 departure frames. We left it out.
- The [repeated projection tests](group-overlap-v21.63.csv) include overlapping people, departures, partial crops and mixed observations. Both 18,000-frame sets kept their original coverage. On the first, rendered mixed overlays fell from 1,727 to 1,700. In the separate 4,256-frame exit test, extra rigs rose from 82 to 91 and all original IDs fell from 3,496 to 3,478. Two people and one person with an extra detection can produce identical observations.

### Stopping and crossing

[The return trials](group-braking-v21.63.csv) compare the two walkers' first IDs with their IDs on the first six frames after both return. A third observation keeps tracking active. Both bodies follow time-dependent trajectories at different depths. Speed, braking, depth change, apparent shoulder angle, point noise, capture rate and interruption length vary. The reference actor and world trajectory stay with the scorer. Detection gaps are scripted. Each random draw runs four times, with either, both or neither person stopping.

| Run | Frames | Both observed tracks present | Both original IDs before → after | Actor-frames assigned to the other person before → after |
|---|---:|---:|---:|---:|
| 2,800 draws, fixed camera | 67,200 | 67,200 | 58,695 → 59,620 | 8,718 → 7,090 |
| 1,540 new draws with pan and partial views | 36,960 | 36,430 | 29,716 → 29,816 | 1,687 → 1,459 |

The second run includes 18 trials where the initial identity reference was already unreliable before the gap. We retained them. The number of frames with both original IDs rose in 158 trials in the first run and 17 in the second, with no decreases by that measure. Continuous through-movement was unchanged on both. The second generator shares the projection and scoring design. Its parameters changed after the broader shape rule was tried, so it is a sensitivity check.

The deliberately difficult 2D grid used to construct the [regression](../Tests/CrowdGroup.swift) still finds failures. In 23,520 trials per condition, clips with any incorrect or missing return fell from 11,848 to 11,667 when both reversed. They rose from 554 to 592 when one arrived first and both continued. All 233 simultaneous through failures remained. Those abrupt trajectories expose a real limit of choosing between plausible continuations from position alone.

An earlier change increased shape weighting for every well-observed group torso. It added 738 incorrect actor-frames across the four [group controls](group-controls-v21.63.csv). Restricting the change to one contested return recovered all four original reports. The 1,792-clip two-person control also retained its 14 errors in 409,126 visible observations. None of these five runs missed a submitted visible body. The label-swap control still contains 2,854 incorrect assignments in 432,566 opportunities.

### Paired 3D motion

The [full Hatha matrix](hatha-v21.63.csv) matched 21.62 on all 276 rows from seeds 216301 and 693813. Eighteen courses failed setup. Across 445,536 frames, 501,755 joint samples were missing and 561,736 lacked absolute placement. Both views recorded zero detached chains, stale rendered frames or penetrations of the tested rib proxy. These checks cover the modeled segments and proxy, not every mesh surface.

Mean course 95th percentiles for the accepted runs were 136.0 mm absolute placement error, 33.1 pixels projection error, 11.67% scale error, 6.69° chest orientation, 6.64° hip axis, 9.93° shoulder axis, 17.4 mm step error and 27.1 mm second difference. The worst absolute error was 1.102 m. A planted joint still jumped 346 mm in one step and the largest velocity error reached 10.38 m/s. These are limitations in paired motion, independent of the group tests.

| Observation source | Mac hit rate | Phone hit rate |
|---|---:|---:|
| Visible locally | 86.58% | 83.58% |
| Only the other view | 47.59% | 65.29% |
| Hidden from both | 28.87% | 29.52% |

The table uses chest-relative 100 mm hits weighted by sample count. The world score uses the independent evaluator's camera geometry. No metric establishes absolute distance from an uncalibrated live camera.

### Next failure to isolate

Hold the two prior paths constant, then vary whether the walker exits, returns alone, or returns with a companion. Score the first distinct frame and how long a wrong assignment persists. The missing tick in Pass and the original-ID loss after a departure are more informative than the overall percentage of frames with a rig.

All ten anatomy views, five public fixture checks, nine layouts and the tracking unit suites passed. The locally signed Mac executable has SHA-256 `bf8d8e1a6f4328bbdd945d8a485179234ef302bcbf41f4f730b6b9075c60b13a`. No cameras were activated. A live multi-person test remains outstanding.
