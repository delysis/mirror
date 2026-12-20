# Turning behind another person

Mirror 21.54 for macOS improves which way a partly hidden body faces. In 12,744 simulated profile observations, the number facing the correct way rose from **5,764 to 9,024**. The number missing stayed at 1,209. The same person can still be drawn backward when a whole side is hidden. The release also removes exact duplicate poses before assigning identities.

## Why the turn reversed

A person between the subject and camera can cover the nearer shoulder and hip together. Mirror interpreted both missing joints as evidence that the other side was closer. In the controlled development replay, every fitted target with the far side hidden turned correctly and every fitted target with the near side hidden turned incorrectly.

The group tracker now compares right and left forearm lengths in the image, then does the same for the shins. Perspective often enlarges both on the nearer side. The tracker smooths the two comparisons independently and requires agreement before overriding the visibility cue. This is an estimate. Different joint angles can shorten the projected bones.

A brief obstruction exposed a problem in an early revision. After a 35 ms gap in the Dusk range scene, seed 3103, one person's chest still faced −75° at frame 52 when the expected angle was +75°. The released tracker requires three consecutive qualifying observations of the same side with a neck and waist reference. It limits the speed of a correction and retains a confirmed direction while both torso widths remain narrow. The original and released trackers both report about +75° in that frame.

## Independent motion trials

The [motion results](group-motion-v21.54.csv) compare the exposed rigs with independent 3D projections. The app sees timestamps, anonymous 2D joint sets and, in some trials, lens intrinsics. The scorer keeps actor IDs, pose, occlusion side and expected angles separate. Each batch crosses both turn directions with both obstruction sides. Frames and related trajectories are correlated.

| Batch | Strong partial profiles | Correct in 21.53 | Correct in 21.54 | Gained | Regressed | Missing | Median 3D chest error |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Development | 2,952 | 1,434 | 2,661 | 1,265 | 38 | 84 | 57.3° → 8.8° |
| Separate bodies, camera tilt and label errors | 5,760 | 2,400 | 3,488 | 1,255 | 167 | 958 | 56.4° → 11.8° |
| Asymmetric legs and torso motion | 4,032 | 1,930 | 2,875 | 1,153 | 208 | 167 | 72.3° → 10.8° |

These rows require one obscured shoulder and hip and an absolute sine of local yaw of at least 0.82. An output with absolute sine at most 0.30 is undecided. Missing and undecided observations cannot pass. Angle percentiles use fitted bodies only. Across all 27,792 frames, someone was fitted throughout and everyone retained their own fit on 25,287 frames in both builds.

**The worst errors remain large.** The two harder batches have 95th percentile chest errors of 170.9° and 173.6°. Delaying the pelvis relative to the shoulders cost 64 previously correct observations without a gain in that subset. No new 65° jumps appeared between adjacent frames. During sustained profile motion, 145 slower changes corrected the direction and two made it worse. On the second batch the number of overlapping 350 ms windows with a motion error over 65° rose from 331 to 659 of 4,320. A correction can still look abrupt.

**Stationary controls matter.** A nine-frame swap of elbow, wrist, knee and ankle labels reversed 52 initially correct clips in an intermediate build. Across 114 paired clean and disturbed poses, the released tracker starts with 91 of 106 visible poses correct, up from 53. One swap still caused a reversal, compared with none in 21.53. In clip 26 a subpixel difference in projected shin lengths was enough for the body to turn and remain wrong for 21 clean frames. The simpler 48 stationary controls passed all 2,880 frames with both people fitted.

## Further occlusion and identity checks

The [four occlusion tests](group-occlusion-v21.54.csv) each have 9,472 occupied frames. A bystander kept an overlay throughout. A combined pass requires a target within 0.35 shoulder widths horizontally, size error at most 35% and yaw error at most 45°. A missing fit fails. The fitted count was unchanged in every set.

| Test | Target fits | Combined passes | Mean absolute yaw error | Errors above 105° |
| --- | ---: | ---: | ---: | ---: |
| Shutter, nearer side covered during turns | 9,312 | 7,825 → 9,262 | 27.93° → 6.48° | 1,109 → 2 |
| Flicker, label reversals during obstruction | 9,240 | 9,036 → 9,033 | 6.58° → 6.52° | 0 → 0 |
| Blind, either side covered with varying confidence | 9,472 | 6,920 → 9,208 | 43.16° → 8.54° | 1,912 → 40 |
| Parallax, new bodies, lenses, gait and bends | 9,406 | 6,798 → 8,547 | 45.71° → 15.54° | 2,215 → 439 |

On Parallax, lateral errors fell from 2,344 to 484, with 146 undecided and 62 missing. When entire limbs disappeared, both versions still faced the wrong way on 269 lateral samples. The front and rear checks recorded 33 new opposite readings in Parallax and 16 in Blind. These tests use an absolute sine or cosine threshold of 0.70 and overlap near 45°.

The [13 retained group suites](session-v21.54.csv) replayed identically to 21.53, including genuine turns, crossings, entrances, exits, dim observations and detector permutations. Count the nine-suite aggregate once and add Fresh, Doorway, Far and Dusk. Of 103,825 group frames, 103,601 had someone fitted, 91,214 had everyone fitted and 86,129 had everyone fitted under their original IDs. Among 298,487 visible person observations, 277,009 had the original ID and 272,162 also met the 0.35-width placement threshold. There were 1,917 losses, 307 transfers and 114 sustained reciprocal swaps.

## Duplicate observations

The tracker collapses repeated joint sets and filters exact subsets of independently supported bodies. A composite requires both shoulders, a root and at least one hip. A unique coordinate or confidence value preserves the candidate. Equal priority and location now use a deterministic order. Ambiguous reciprocal copies survive.

Across 1,710 injected frames, spurious rigs fell from 1,404 to zero and all 3,762 real fits remained. On 4,608 uniquely observable transitions, identity changes fell from 257 to zero. Reversing detector order changed 864 of 5,589 mixed frames before and zero after. In the separate crossing replay, 714 extra overlays fell to zero. Near copies and reciprocal blends still produced 684 extra rigs each. Two real people with identical torso measurements still exchanged IDs 60 times.

In 1,195 pairs of public Vision detections, none naturally shared an exact supported torso measurement. The duplicate results measure deliberate faults. On 1,240 unmodified overlapping photo composites both versions covered at least one eligible person in 745 of 748 group frames, all clear people in 711, and 1,603 of 1,640 clear person observations. Injecting exact duplicates removed 726 surplus rigs but reduced apparent matches by six. A surplus rig can wrongly receive credit for a neighbor. The darker Night group controls still covered someone on only 148 of 214 frames and everyone on 42. All results are offline.

## Controls and reproduction

The solo replay matched exactly. The earlier quarter-width checks retained 206 misses on 87,682 placements and 60 on 26,275 label-swap placements. All ten plates, five public fixtures, nine layouts and the signed app's packaged group resources passed.

All [414 paired summaries](hatha-v21.54.csv), 14 focused trials and two ankle traces matched 21.53 on the same inputs. The 386 completed courses contained 666,432 frames. Mean fractions within 100 mm including rejected starts were 73.78%, 76.40% and 76.32%. The two streams recorded 649,624 missing and 702,594 unlocated samples. Neither view reported detached bones, rib entries, crossings or sockets inside the ribs. Gaps can hide collisions. Seed means of course 95th percentiles ranged from 129.3 to 137.2 mm world error, 31.3 to 33.1 px image error, 10.7% to 10.8% scale error, 6.50° to 7.39° thorax error and 17.46 to 17.84 mm step error. Mean peak velocity error ranged from 4.10 to 4.25 m/s. The worst miss remains the right ankle at 1,120.64 mm, frame 1324 on mac-1080-phone-main26-l-field, seed 215001.

The permanent tests cover duplicate and tied proposals, turns with either side hidden, a nine-frame label swap, and the return from profile. The accompanying local report archive contains replay code, scoring rules, failing examples and hashes in REPLAY.md and the suite folders.

```sh
scripts/test.sh --render
for mode in group turns hidden swaps; do
  scripts/test-crowd.sh "--$mode"
done
for seed in 215001 215401 795674; do
  scripts/test-hatha.sh build/tests "$seed"
done
```
