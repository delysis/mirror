# Keeping arms with the right person

A person can have the correct ID and still be drawn with a neighbor’s arms. In the 21.44 crossing replay, the torso IDs stayed correct while 1,427 visible elbow and wrist endpoints landed near a different person and 136 were missing. In the same fault window, 21.45 reduced those counts to 1,124 and 104. This is a partial recovery. The hardest exchanges still fool the tracker.

## How the correction works

[Group tracking](../Sources/Camera.swift) assigns the torsos first. Each established track keeps a short history of its four measured elbow and wrist positions. The tracker translates those points by the current torso motion and checks both elbow and wrist pairs. A left/right correction requires an implausibly long projected upper arm that the exchange shortens. An exchange between people must improve the pair’s combined reach and be each person’s only plausible match in both directions. Both participants receive the other’s current observations with their measured confidence. The raw detector records stay intact.

A gap over 100 ms, an incomplete set of endpoints, or a sudden move relative to the torso interrupts the reference. Ordinary corrections require 400 ms of consistent measurements. When the shoulders also reverse, the tracker waits for 700 ms of prior support, the lifetime of retained torso geometry. Corrections cannot refresh the reference and expire after half a second. An isolated missing wrist or a single exchanged elbow is outside this rule.

[Permanent tests](../Tests/CrowdPlacementChecks.swift) cover real crossed wrists, changes of detector order, two kinds of label reversal, inter-person exchanges, uncertain arrivals, partial data and recovery from an interruption. The earlier tracker failed at frame 28 of the arm reversal. Two candidates that passed that test failed later challenges.

* In one, each actor’s history supported the other’s arms when the detector recovered from a bad start. Continuity alone overrode 308 correct target endpoints across 96 two-person clips. Comparing both actors’ current reach eliminated those overrides while recovering 664 of 904 short-fault endpoints.
* A later candidate accepted recently corrected shoulders as support for another correction. After a gap at 12 Hz, seed 1654102 lost 20 correct labels over five recovery frames. A second case, seed 97442, lost 24. The final version preserved the recovered arms in both. A torso facing the wrong direction can still give the wrong physical pose.

## Rendered placement

The [bone transform results](arms-v21.45.csv) compare the same 384 clips, eight crossing courses at 15 and 30 Hz, with two or three independently moving bodies. Joint positions come from fixed-length 3D arms projected through a pinhole camera. The tracker receives only measurements. The scorer joins subjects by their original nose coordinate after the session computes the rigs. It counts an inactive bone or a projected endpoint over one quarter of a shoulder span from truth as an error. These are placement checks before rasterization.

| Directly affected endpoints | Samples | Errors in 21.44 | Errors in 21.45 | Missing in 21.45 |
| --- | ---: | ---: | ---: | ---: |
| Reversed arms | 860 | 706 | 382 | 2 |
| Reversed arms and torso | 860 | 706 | 386 | 8 |
| Arms traded between people | 1,720 | 1,563 | 1,228 | 104 |
| Elbows absent | 860 | 428 | 428 | 376 |
| Wrists absent | 860 | 236 | 236 | 188 |

Across the full 67,368 endpoint comparisons, 979 changed from incorrect to correct and none changed from correct to incorrect. All 11,228 clean endpoints were unchanged. The full reversal still lost 36 endpoints outside the fault window. The profile and crowded courses recovered no additional full reversals.

## Independent tests

The [label scores](arm-labels-v21.45.csv) separate identity, arm ownership and placement. The exchange and motion generators compare fitted labels with the original noisy measurements, using the untouched neck observation only after association. The exchange generator also measures pixel error against the clean projection. The overlap control uses one distinct motion. Its rejected rows are the candidate without the combined reach check. Empty fields mean a metric was unavailable.

After freezing the implementation, the two-to-five-person exchange run starting at 7800300 covered 1,024 clips per condition. There were 53,752 frames and 187,447 supplied actors per condition. The clean run preserved every ID. The reversal of both torso and arms gave 72 wrong actor IDs on 36 frames in both versions. No initially correct arm endpoint was relabeled incorrectly in this run.

| Fault | Corrupted labels | Restored | Large error steps before | After |
| --- | ---: | ---: | ---: | ---: |
| Arm labels | 22,940 | 3,956 | 9,503 | 8,180 |
| Torso and arm labels | 22,940 | 1,896 | 9,503 | 8,482 |
| Neighbor’s arms | 46,972 | 5,352 | 38,308 | 34,694 |

A large step is a change in projection error over one quarter shoulder span on consecutive observations. The second, independent motion generator varied proportions, yaw, pitch, timing, noise and arm trajectories. In 3,456 new clips per condition starting at 1948750 it restored 2,104 of 30,314 reversed arm labels and only 252 when the torso reversed too. The cost of requiring reliable shoulders is especially visible in these short sequences. In 256 additional close-overlap clips starting at 4827620, the final rule restored 1,784 of 2,424 short-fault target labels and caused zero false overrides after a bad start. The rejected rule caused 924.

## Coverage and remaining failures

* In 37,728 ordinary simulated group frames, at least one rig remained available throughout. All supplied people had rigs on 37,591 frames, and all centers were within a quarter span on 37,220. With torso labels deliberately reversed, at least one rig survived all 11,304 frames, all rigs survived 11,239, and every center met the threshold on 11,140. Five frames had a rig but no accurate center.
* The [group identity checks](crowd-v21.45.csv) were unchanged. The swaps series had 2,854 wrong or missing assignments among 432,566 supplied actor observations, including 509 primary errors. The longest transfer was 2.125 seconds. A separate stress test with opposing shoulder and hip turns preserved all 198,144 fully measured rows.
* In 216 offline Vision composites with warm dim lighting, blur, grain and a moving foreground person, at least one rig appeared in every frame, two or more in 211. The total rig count reached the background person count in 130 frames. Only 105 had a rig center within 80 horizontal pixels of every original background slot. A passerby can obscure or stand in for a subject. Outside the pass, all slots were covered in 30/30 two-person and 30/30 five-person frames, but only 6/30 three-person frames. Only the latter scene includes a smaller, different pose. In 19 of those 30 frames at least three observations survived association but fewer than three rigs appeared. The count and position probes cannot establish identity.
* Another 108-frame lighting test kept one rig throughout, two or more on 104 frames and both principal centers within 40 pixels on 96. Starting fresh between scenes raised the last count to 104. Neither lighting test improved over 21.44. No live camera footage was used.

## Solo and paired controls

The solo placement records matched 21.44. Both [138-course paired motion matrices](hatha-v21.45.csv), 14 targeted controls and the worst knee trace matched the previous version byte for byte. They yielded 228,384 and 222,768 scored frames across 132 and 129 accepted courses. Mean 3D joint accuracy within 100 mm was 75.42% and 73.67% including failed courses. The worst misses were a 1,037 mm left knee at frame 581 and a 978 mm left ankle at frame 817. The biggest planted-foot steps were 328 and 335 mm. No detached chains or rib or socket intrusions were detected by the proxy tests. See the CSV for orientation, changing scale, velocity, sustained misses and both views’ measured, partner-only and hidden joints. [Scoring details](hatha.md) explain the limits of those proxies.

## Repeat

From the Mirror repository on Apple silicon, use the [project setup](../README.md). The local synthetic report archive includes the independent generators, scorer scripts and numerical results.

```sh
mkdir -p build/comparison
git show c5a09fd:Sources/Camera.swift >build/comparison/old-camera.swift
for mode in --group --turns --hidden --swaps; do
  scripts/test-crowd.sh "$mode" build/comparison/old-camera.swift
  scripts/test-crowd.sh "$mode"
done
scripts/test.sh --render
scripts/test-hatha.sh build/tests 214501
scripts/test-hatha.sh build/tests 63312387
scripts/test-hatha.sh build/tests 214501 mac-1080-phone-ultra13-r-stress
```
