# Keeping the right skeleton after a crossing

In a three-person scene, two walkers disappear behind someone closer to the camera. The detector briefly puts them where they were before crossing. In 21.48, the next **correct** measurement could make the walkers trade skeletons for the rest of the clip. Across seven offline group trials, 21.49 cut sustained exchanges from **60 to 29**. Everyone had their original skeleton close to them in **896 more frames**. There was no change in the number of visible people with a current fit.

## Failure and repair

At 27 Hz with five frames missing and the first observation displaced by 0.60 shoulder widths, the [crossing regression](../Tests/CrowdGroup.swift) fails on subject 2 at frame 4 on 21.48. An assignment based on the displaced torso can put the right candidate outside the next frame's distance limit. Across 405 combinations of speed, lane offset, displacement and zero to two disturbed frames, the count of person-frames with the wrong ID fell from 3,096 to 372. Neither version missed an ID in the undisturbed subset.

The [tracker](../Sources/Camera.swift) now retains the velocity from before the gap as a second possibility when two returning tracks compete for the same observation. Both must have last been seen together. The matched torso needs strong support and similar proportions, and its center must disagree with the earlier path by more than 0.36 widths. The earlier path can win a later match only within 0.14 widths including shape error and with a margin over the recent evidence. It expires within the original half-second lifetime, with at most 110 ms between updates. Only measured joints go to the fitter.

An early version let a distant bystander count as competition. After an interruption to the entire stream, a new arrival could then inherit a departing person's ID. The second regression rules this out. When the tracker recovers an ID, the [center filter](../Sources/Stability.swift) also needs to catch up. It uses elapsed time since the last reliable observation to approach within a third of a width when the movement budget allows. [Filter tests](../Tests/StabilityChecks.swift) cover the correction and limits on scale, solo, held and weak fits.

## Group visibility and ownership

[Group totals](reentry-v21.49.csv) count frames with at least two visible people, including frames when the detector missed them. Seven [session suites](session-v21.49.csv) generated 38,996 frames from independent 3D trajectories, with 33,808 eligible. The solver receives only projected observations and timing. The scorer associates the entire detected joint dictionary and timestamp with its source, then checks the projected shoulder center at the renderer input. A current fit needs a visible owner. An unmatched hold cannot fill an empty frame.

| Measure | 21.48 | 21.49 |
|---|---:|---:|
| Any current fit / 33,808 group frames | 33,805 | 33,805 |
| Every visible person fitted | 32,978 | 32,978 |
| Everyone fitted with their original ID | 30,623 | 31,453 |
| Everyone also within 0.35 projected shoulder widths | 28,090 | 28,986 |
| Fits / 100,455 visible person-frames | 99,413 | 99,413 |
| Fits with original ID | 96,192 | 97,374 |
| Original ID and within tolerance | 92,237 | 93,504 |
| Lost fit while still visible / 94,073 transitions | 316 | 316 |
| Detector ID transferred to a different person | 193 | 128 |
| Fitted with another person's original ID | 1,340 | 674 |
| Reciprocal exchanges lasting at least 200 ms | 60 | 29 |
| Center error changed by more than half a width | 269 | 218 |
| Adjacent yaw change above 45° | 9 | 9 |

The three empty frames had no observations. ID transfers include assignments suppressed before fitting. A new ID after expiry fails the original-ID test. Continuous exchanges require both people to remain fitted. Losing either interrupts the episode. Reversing every detection list produced identical results after undoing the permutation in all 77,992 comparisons across both builds. These are paired tests with shared trajectories and prescribed or approximate occlusions. They cannot predict accuracy in a bar.

* In the four return suites, all 23,520 eligible frames had a fit. Sustained exchanges fell from 37 to 6. [Large corrections](jumps-v21.49.csv) fell from 191 to 140, including 7 to 3 that failed to reduce the error. The three other suites and 294 solo frames were unchanged.
* No individual fit that passed both ownership and placement lost that status. With the ID requirement removed, 142 placements improved past the threshold and 48 fell outside it. The 95th percentile error rose from 0.0904 to 0.0944 widths on return and from 0.1316 to 0.1394 with delayed detections. In the faster control, it remains 2.1864 widths. A corrected ID can still carry a displaced skeleton.
* The earlier quarter-width placement check retained the same 137 missing and 287 misplaced of 87,682 held-out observations. Reversed labels and arm endpoints also matched the previous results.

## Independent challenges

[Four motion tests](group-motion-v21.49.csv) measure assignment before fitting. These count a continuous foreign ID lasting 250 ms as a sustained error. In 2,160 Circuit clips, foreign observations fell from 34,362 to 28,236, sustained errors from 805 to 690 and total time on the wrong person from 1,357,970 to 1,166,137 ms. Duration improved in 58 clips and worsened in none. Transfers increased in 25 clips, including corrections, and fell in 33. Fresh IDs on previously seen people rose from 489 to 497. Both runs missed 77 supplied observations and produced 20 empty frames.

* Similar walkers remain difficult. Across 4,800 Partners clips, 153,269 of 1,033,545 observations still received a foreign ID, down from 153,889. Sustained errors fell from 6,008 to 5,990. The two 3,780-clip entrance tests with a braking or reversing walker, including whole-stream stalls, were unchanged. [Replacement controls](cohort-v21.49.csv) include identical observations with different ground truth. A fresh arrival can still inherit the previous person's skeleton.
* [Timing and movement](transfer-v21.49.csv) covered 83,136 clips. Foreign assignments fell from 246,694 to 246,674 of 11,200,840. New ID errors rose from 30,703 to 30,713. Both changes were in Adverse seed 73280. The 25,920 reserved clips were unchanged. The [previous five-person and doorway tests](entry-v21.48.csv) also matched, including 103 transfers across 864 five-person clips and 171 of 240 deliberate substitutions borrowing a prior ID.
* The group, hidden, genuine turn and swapped-label checks matched 21.48. Public fixtures through Vision retained at least one rig in 216 of 216 room frames and 108 of 108 low-light frames. Two rigs appeared in 104 low-light frames. The separate crop and dim test still had two blank frames in `ssp`, with everyone fitted in 149 of 224 frames, 478 of 574 positions covered and 18 visible losses. These tests check placement on known images. Identity over time is assessed separately.

## Paired and rendering controls

[Paired 3D motion](hatha-v21.49.csv) matched 21.48 byte for byte in three course summaries and 14 targeted checks. Of 414 starts, 390 ran for 673,920 paired frames. Mean course scores within 100 mm including rejected starts were 75.29%, 74.35% and 73.97% in seed order. For 214901, mean course 95th percentiles were 142.36 mm in world space, 35.96 px in the images, 12.5% scale error, 6.87° thorax error and 17.27 mm step error. Local visible hits were 85.42% on Mac and 83.33% on phone, falling to 25.35% and 27.46% when hidden from both.

The table preserves missing and unlocated joints, velocity, axis error, stance and per-view collision checks. No measured detachments, rib crossings or inside sockets occurred. These checks cover specific paths, and missing bones can evade them. Seed 214801 still misses the right ankle by 1,067 mm at frame 1354 in `mac-720-phone-main24-l-field`. All ten anatomy views, five camera fixtures and nine layouts passed offline. No live cameras were used.

```sh
scripts/test.sh --render
for mode in group turns hidden swaps; do
  scripts/test-crowd.sh "--$mode"
done
for seed in 214801 214901 258349; do
  scripts/test-hatha.sh build/tests "$seed"
done
```

The local Mirror 21.49 synthetic reports archive includes the independent generators, scoring rules, rerun instructions, original comparisons and hashes. The baseline is `31c3d8fc6544afffa00068c1ae7a0913cac32630`.
