# Keeping a group visible through a turn

Mirror 21.52 for macOS. The most revealing test put everyone back to the camera together. Mirror 21.51 lost every overlay on all 1,560 frames. The new fit showed at least one person on every frame and placed 5,403 of 5,460 expected rigs. These are synthetic landmark replays. The separate public-photo tests below include Vision.

## What changed

The association tracker could keep a person's ID while the renderer lost the body. Once shoulders spread out again after passing through profile, the fit handed the person back to a front-only estimator even when the shoulders and hips were both reversed. The pelvis also had an independent forward-facing limit.

Each group member now has a signed torso estimate. Shoulder and hip order determine the hemisphere. A continuous, wide torso resists a sudden label reversal for at most 940 ms from the last agreeing observation. Narrowing through profile releases that constraint. The heading follows the short arc around 180°. The single-view pelvis follows a supported rear turn when there is no independent depth estimate. This approximates pelvic rotation. It cannot measure an independent twist from a single ambiguous image.

When a new rear pose conflicts with a frontal face, the fit waits up to 210 ms for evidence. Fresh front-facing eyes, nose, shoulders and hips can override a stale double reversal without changing who owns the detection. A single shoulder can use the neck as its center. At small sizes the new acquisition path requires both shoulders, both hips and two plausible knees. The existing solo and paired solvers keep their previous limits.

## Group motion

The [simultaneous turn replay](group-turns-v21.52.csv) has 72 clips at 22 Hz, two to five people and no guaranteed frontal subject. Each clip includes 65 occupied frames and 16 empty frames. Truth and slot labels are used only by the scorer. Rig position comes from each rendered chest transform.

| Measure | 21.51 | 21.52 |
| --- | ---: | ---: |
| At least one rig in 4,680 occupied frames | 2,510 | 4,676 |
| All actors covered | 1,551 | 4,450 |
| Actor samples within 12 px of target, out of 16,380 | 6,676 | 16,080 |
| Correct chest direction on 15,708 clear views | 5,936 | 15,495 |
| Wrong direction / absent on those views | 256 / 9,516 | 2 / 211 |
| Visible actor lost a previously drawn rig | 43 | 113 |
| Identity transfers / jumps over 50° | 0 / 0 | 0 / 0 |

Clear views have absolute cosine of the expected heading above 0.70. The two wrong directions were during staggered turns. Of the 113 losses, 106 followed coverage the old build lacked. Fades after exit persisted briefly in both builds. None remained at empty frame 14.

A second replay gave one target 17 courses, two turning directions, four projected sizes, missing joints and reversed labels. Both group sizes had at least one rig throughout 20,128 frames. Complete coverage rose from 14,173 to 19,849. The target dropped 47 times, down from 60. Across 19,168 unambiguous views, wrong chest directions fell from 1,335 to 236, missing targets from 5,630 to 65, and the longest wrong streak from 31 to six frames. Some fast turns regressed on the way back. All 80 midpoint rear holds and all 80 final returns were correct. The solo control was unchanged, including its failure to acquire some rear poses.

## Ownership, entrances and distance

[Session results](session-v21.52.csv) count physically visible actors independently of detector output. A strict placement requires the original ID and a projected chest center within 0.35 shoulder widths. A loss means the same visible actor had a rig on the immediately preceding frame. A sustained swap requires reciprocal ID exchange for at least 200 ms.

| Nine pooled courses | 21.51 | 21.52 |
| --- | ---: | ---: |
| Any rig in 42,083 frames | 42,080 | 42,080 |
| All people drawn | 40,532 | 40,862 |
| Everyone with their initial ID | 38,239 | 38,549 |
| Everyone with strict placement | 33,735 | 36,373 |
| Strict actor samples out of 125,088 | 113,877 | 117,591 |
| Losses / handoffs / sustained swaps | 696 / 125 / 27 | 672 / 125 / 27 |
| Position errors over one shoulder width | 605 | 335 |
| Change in position error over half a width | 295 | 222 |

Doorway crossings with shared occlusion are scored separately. Strict placements improved from 61,567 to 70,046 of 75,467. All 80 sustained exchanges remain. A fit improvement cannot resolve ambiguous identities on its own.

In the separate distant group test, at least one rig remained on 18,896 of 18,912 frames in both builds. All actors were drawn on 9,317 frames, up from 5,464. Losses rose from 375 to 565. When both builds had a fit on the previous frame, the new version prevented 101 losses and introduced six. Distant scale is still difficult. Neither version acquired the 21 and 26 pixel cohorts. On the distant target alone, the 95th percentile width error rose from 10.0% to 20.9% as coverage broadened, while the 95th percentile center error fell from 0.382 to 0.155 shoulder widths. The scorer reran 96,028 frames per version in reversed detector order. The 88,539 actual permutations produced no discrepancies.

## Independent checks

* The [independent heading replay](heading-v21.52.csv) varied body proportions, depth, missing faces, misleading facial landmarks, dropped samples and rotation at 12 and 24 Hz. The 9,000 target samples include a reliable second person who earns no credit. Visible targets rose from 5,666 to 8,898. Both chest and pelvis were within 40° on 8,795, up from 4,924. Missing samples count against success. Twists over 75° fell from 42 to zero. Steps over 45° rose from eight to twelve, all twelve following gaps.
* An additional 4,500 rear samples challenged the fit with false faces and bilateral label reversals. The old version drew 464 targets, all facing the wrong way. An intermediate change drew all 4,500 but made 1,776 errors above 90°. A false face could leave the pose pinned. The bounded hold reduced these errors to 792 and put 3,636 within 40° on both axes. The remaining large errors occur when the very first observation is reversed without a face. The wrong orientation can last almost two seconds. The archived conflicts rows use separate seeds and overlap neither the initial heading runs nor the 72 group clips.
* Across 87,682 held-out placements, missing or distant fits fell from 337 to 206, with no previously successful sample lost. On 26,275 label-swap samples the same count fell from 119 to 60. The 3,780 solo rows were byte-identical. The separate arm check gained 36 accurate joint samples and lost none at the quarter-width threshold.
* The independent association-only comparison scored 2,584,498 returned detections. There were no changes in priority, IDs or arm alignment. Both versions still recorded 20,008 transfers and 54 fragments there. In contrived double failures a false frontal face plus reversed torso labels gave 108 newly wrong raw corrections. This motivated testing the final motion output with the separate conflicts replay.

## Image and 3D controls

Public photographs composited at different exposures went through Vision and the group solver. In 266 darker occupied frames, any coverage held at 241, full coverage went from 126 to 129, rig losses from 30 to 29 and visible placements from 409 to 421. Nominal losses rose from 16 to 18. The quantized-light challenge improved from 95 to 144 of 144 with at least one placement, and from seven to 23 with everyone. There were no false rigs on 72 empty or noise controls. A 216-frame room replay retained a rig throughout. Composited people do not provide live video evidence of turns or crowd performance.

All [414 paired 3D course summaries](hatha-v21.52.csv), 14 focused trials and two ankle traces matched 21.51. The 389 completed courses contributed 672,048 frames. Including 25 rejected starts, mean course fractions within 100 mm were 73.78%, 74.06% and 74.51% on seeds 215001, 215201 and 923631. There were 741,681 missing and 816,736 unlocated samples. Neither view reported detachments, rib entries, crossings or sockets inside the ribs. Missing samples can hide collisions.

Across those seeds the averages of course 95th percentiles ranged from 137.2 to 138.6 mm for world error, 33.1 to 34.6 px for image error, 10.6% to 12.5% for scale error, 6.88° to 7.39° for thorax error and 17.09 to 18.05 mm for step error. Mean peak velocity error ranged from 4.10 to 4.25 m/s. On seed 215001 locally observed joint scores were 86.93% for Mac and 83.75% for phone, falling to 32.32% and 30.58% with both views blind. The worst error was the 1,120.64 mm right ankle miss at frame 1324 of mac-1080-phone-main26-l-field.

## Reproduce

The permanent group test in Tests/CrowdPlacementChecks.swift starts with two backs, adds a false face and reversed labels, then separately rotates two people in opposite directions. It checks ownership, location, chest and hip transforms through the full session. The previous source lost the first frame. The local Mirror 21.52 synthetic reports ZIP contains additional generators, scoring, hashes and replay instructions. All tests were offline. No personal media, camera or screenshot was used.

```sh
scripts/test.sh --render
for mode in group turns hidden swaps; do
  scripts/test-crowd.sh "--$mode"
done
for seed in 215001 215201 923631; do
  scripts/test-hatha.sh build/tests "$seed"
done
```
