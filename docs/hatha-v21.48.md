# Following people through a shared occlusion

When two walkers crossed behind a third person, Mirror could give each walker the other person's skeleton for the rest of the clip. Even a correct identity could leave the skeleton behind. In the [independent session replay](reentry-v21.48.csv), 21.48 reduced transfers from **71 to 51** and put the right rig near every visible person in **549 more frames**. These are offline solver results. They do not establish live performance in a crowded room.

## Two failures in the same crossing

1. In `Queue 12309 1 both`, 21.47 assigned 30 of 97 observations to the wrong person. The [tracker](../Sources/Camera.swift) stopped predicting motion after 220 ms, before the two walkers had passed. Extending constant velocity to the whole gap hurt reversals. Now, when two tracks were last seen together and both assignments are eligible, the tracker compares each return with the path between braking to rest and coasting. It still scores sideways error and torso shape. The original eligibility checks and initial assignment are unchanged. This replay now has zero incorrect assignments.
2. With the right IDs, the [center filter](../Sources/Stability.swift) could still allow only 100 ms of movement after a 400 ms absence. A returning group track with a full match can now use the elapsed time before the prior expires. Zoom, held and partial matches, and the solo filter retain the short step. Resetting the whole history instead lost 25 fitted samples and added a blank frame in the independent trial.

[Shared gap](../Tests/CrowdGroup.swift) reverses detector order and checks coasting, braking and turning back. [Center travel](../Tests/StabilityChecks.swift) exercises a one-width displacement over a third of a second with weak, held and solo controls. Both regressions fail on 21.47.

## Who keeps a rig

An independent perspective scene generator sends unlabeled observations in shuffled order. The scorer keeps the world trajectories and ownership separate. It checks the projected shoulder center at the renderer input. A current rig must match a visible actor, so an unattributed hold cannot rescue an empty frame. A correct placement requires the first track ID and an error within 0.35 projected shoulder widths. A transfer counts an assignment of a previously seen ID to a different actor, even if the fit is then suppressed.

| At least two visible people | 21.47 | 21.48 |
|---|---:|---:|
| Frames with any current rig / 10,288 | 10,285 | 10,285 |
| Every person has a rig | 10,012 | 10,012 |
| Every person keeps their original ID and rig | 8,965 | 9,071 |
| Every person also correctly placed | 6,963 | 7,512 |
| Current rigs / 29,895 visible person-frames | 29,574 | 29,570 |
| Rigs with original ID | 28,046 | 28,260 |
| Correct placements | 24,621 | 25,655 |
| Lost rig while still visible | 117 | 117 |
| ID transfers | 71 | 51 |
| Misplaced near a different person | 57 | 28 |
| Position error changes above half a width | 84 | 78 |
| Adjacent yaw changes above 45° | 7 | 7 |

Three frames had no detector input. The four lost assignments in the sparse crossing were already 0.45–0.81 widths off and about 90° wrong at 23 Hz, seeds 189 and 199. The 294 solo frames were unchanged.

Including intervals with just one person visible in a group clip, the 5,200 barrier frames improved from 0.607 to 0.048 widths at the 95th percentile. The slower 2,814-frame control improved from 0.400 to 0.356. The faster 3,234-frame set still had 2.177 widths of error at that percentile, down from 2.230, with two more placements near a rival. In `distant` seed 28 at 29 Hz the far person's ten-frame miss peaked at 76.4 px, up from 68.7 px.

The [earlier placement test](ownership-v21.48.csv) uses a tighter quarter-width tolerance. Of 87,682 held-out person-frames, 137 were missing in both versions and 371 → 287 were misplaced. Reversing detector labels recovered another 30 of 26,275 placements with 65 missing in both versions. Neither set lost a previously good placement. The solo control and 67,368 arm endpoint records matched exactly.

## Independent challenges

* [Five-person crossings and entrances](entry-v21.48.csv) test association before fitting. All 364,855 observations in 864 five-person clips were assigned in both versions. Original IDs returned 2,264 → 2,397 times out of 2,592. Transfers fell from 238 to 103 and observations with a foreign ID from 8,648 to 3,799. By transfer count 68 clips improved, 794 tied and two worsened at 12 Hz, `faster` seed 15 and `reverseStep` seed 14. The doorway and edge tests were unchanged. In deliberate substitutions 171 of 240 arrivals borrowed an old ID. At the edge, 29 of 40 replacements borrowed it and 29 of 40 true returns kept it. Some controls deliberately give the tracker identical observations for opposite identities.
* [Timing, motion and appearance changes](transfer-v21.48.csv) covered 57,216 clips. Wrong owners fell from 229,677 to 163,936 of 7,709,200 supplied observations. Both versions had 20,043 new-ID errors and zero unassigned observations. On the reserved seed 700511, 17,280 clips improved from 73,438 to 58,069 wrong owners. Bends still cause trouble. Adverse lean at 73280 rose from 4,924 to 5,388 and Novel hinge at 352413 from 9,673 to 10,296.
* [One faulty return frame](return-v21.48.csv) tests clean, shifted, stationary, swapped, turning and dim returns. With at least two people visible, all 4,704 frames retained a rig and 4,586 retained everyone. Correct group placements rose from 4,155 to 4,218, but original-ID coverage fell from 4,408 to 4,385. Transfers dropped from 70 to 54 while jumps rose from 45 to 54. In `behind` seed 653 at 27 Hz, the first returning observations trail by 0.68 widths. The next clean sample can swap the tracks through the end of the sequence. Fewer transfers can hide longer errors.
* [Public image fixtures through Vision](room-v21.48.csv) retained at least one fit in 216 of 216 frames and covered all background positions within 80 horizontal pixels in 129. The low-light test kept one in 108 of 108 and two in 104. A separate dim and cropped series kept one in 222 of 224 and everyone in 149, covering 478 of 574 positions with 18 visible losses. The two darkest `ssp` frames still went blank. These checks count positions, without inferring identity from repeated copies of a photograph.

## Controls and reproduction

The four association suites counted 2,303 → 2,221 wrong assignments of 460,904 in groups and 4,574 → 4,263 of 426,980 with hidden cues. Real turns were unchanged at 3,238 of 432,616, and swapped labels at 2,854 of 432,566 including 27 fragments. All ten anatomy views, five camera fixtures and nine window layouts passed offline.

[Paired 3D motion](hatha-v21.48.csv) matched 21.47 byte for byte in all three summaries and 14 targeted courses. The 414 courses included 24 rejected starts and 673,920 frame pairs. Mean course scores within 100 mm, including rejected starts, were 75.85%, 75.29% and 76.22% in seed order. No measured detachments or rib crossings occurred. The table preserves missing joints, local and partner visibility, hidden joints, scale, axis errors, velocity and foot movement. Seed 214801 still misses the right ankle by 1,067 mm at frame 1354 in `mac-720-phone-main24-l-field`. Group identity work leaves this paired depth error open.

```sh
scripts/test.sh --render
for mode in group turns hidden swaps; do
  scripts/test-crowd.sh "--$mode"
done
for seed in 214701 214801 587211; do
  scripts/test-hatha.sh build/tests "$seed"
done
```

The local Mirror 21.48 synthetic reports archive includes the independent probes, run instructions, raw comparisons and source hashes. The baseline is `4a84f1e9341a78266cd5c1c308857ed2534c4837`.
