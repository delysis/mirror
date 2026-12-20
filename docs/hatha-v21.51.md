# Groups in low light and identities after gaps

Mirror 21.51 reduced blank frames from **71 to 25 of 266** on the darker group replay. The number of frames with an overlay on everyone rose from 72 to 126. These are macOS Vision and session results from public photographs in simulated scenes. Live performance in a bar is unmeasured.

## Exposure and placement

The [detector](../Sources/Camera.swift) meters a sparse sample of a BGRA frame. It raises exposure for inference when the 98th percentile of brightness is below 36 out of 255 and at least nine levels above the 20th percentile. This ignores isolated highlights and leaves flat black frames alone. The maximum lift is 3.5 stops. A one-level margin for consecutive dark frames keeps the detector from switching paths on quantization noise. It expires after half a second. The display and color sampler keep the original pixels. There is no extra detector pass.

| Occupied frames | At least one rig | All people covered | Occupied positions covered | Losses | ID breaks |
|---|---:|---:|---:|---:|---:|
| Nominal, 224 | 224 → 224 | 149 → 161 | 485 → 501 of 574 | 18 → 16 | 11 → 12 |
| Darker, 266 | 195 → 241 | 72 → 126 | 298 → 409 of 574 | 32 → 30 | 18 → 16 |
| Textured rooms, 249 | 242 → 247 | 202 → 234 | 535 → 573 of 589 | 12 → 4 | 0 → 0 |
| Alternating light, 285 | 255 → 283 | 145 → 244 | 469 → 649 of 695 | 4 → 1 | 1 → 1 |
| Threshold oscillation, 144 | 0 → 95 | 0 → 7 | 0 → 172 of 432 | 0 → 0 | 0 → 0 |

Each arrow compares 21.50 with 21.51. A hit requires the projected chest in the correct region. A separate 45 px check against the current shoulder midpoint improved from 274 to 389 of 574 darker placements, gaining 119 and losing four. Against an approximate anchor derived independently from the photograph it improved from 274 to 387. These composites reuse two photographs. They measure placement before final compositing and cannot establish identity during crossings.

* Alternating brightness between 35 and 36 kept a rig in 24 of 24 frames. Alternating contrast between eight and nine acquired on the second frame and held for 23 of 24. Two very low contrast scenes still stayed blank. Zero losses can also mean zero acquisitions.
* All 434 negative regions on the darker set, 72 noise or empty controls and 205 empty frames outside the exit fade stayed clear. Better acquisition also meant more frames with a fading rig just after exit, 28 → 52 on alternating light. The longest hold stayed at 12 frames at 30 Hz.
* A separate 216-frame room replay kept someone covered in all frames and filled 594 → 612 of 720 background positions. With a foreground passer absent, all three positions were covered in 25 → 30 of 30 frames. The number of detections changed in 17 frames over the whole replay. A grid of five produced five rigs and a grid of six produced five.
* Detector time under different concurrent loads was 37 → 53 ms median and 48 → 69 ms at the 95th percentile. These runs do not isolate the cost of the filter.

## Identity when two people reappear

[Two source regressions](../Tests/CrowdGroup.swift) fail on 21.50 at frames 3 and 21. In one, a detector rebound put both correct assignments outside the ordinary movement limit. In the other, two people turned back while hidden and the predictor continued them across each other.

For a rebound, an otherwise rejected assignment can now participate only in a reciprocal exchange between two already assigned people. Both must have a recent prediction from the same gap, strong shape support and contradictory torso lengths in their current assignments. Neither can take an unassigned detection this way. When people return almost exactly in place, both head heights relative to their torsos can help distinguish a stop from a crossing. The first sample requires less than 0.04 apparent body widths of movement, with up to 0.15 as they start moving again. Allowing 0.15 on the first frame introduced 14 regressions in the independent review with new entrants. The stricter version cleared those regressions and recovered fewer reversals.

[Full session measurements](session-v21.51.csv) use projected joints from independently moving subjects. Only image coordinates, confidence, timing and frame size reach the tracker. The scorer matches observations to the generator's subjects. Close placement means within 0.35 shoulder widths. Nine suites share some trajectories. Reversing the observation order produced identical results in 76,624 frames per version, including 69,511 actual permutations.

| Nine suites | 21.50 | 21.51 |
|---|---:|---:|
| At least one rig in 42,083 group frames | 42,080 | 42,080 |
| Everyone fitted | 40,532 | 40,532 |
| Everyone with original ID | 38,223 | 38,239 |
| Everyone with original ID and close placement | 33,719 | 33,735 |
| Correct, close fits among 125,088 visible person-frames | 113,845 | 113,877 |
| Visible rig losses | 696 | 696 |
| ID transfers | 129 | 125 |
| Reciprocal exchanges lasting at least 200 ms | 29 | 27 |
| Position errors over one width | 605 | 605 |
| Changes in error over half a width per step | 295 | 295 |

Barrier reverse seed 196 and braking seed 198 recovered. The harder doorway set stayed unchanged with someone fitted in 22,485 of 22,485 multi-person frames and everyone fitted in 22,331. It still produced 80 sustained swaps, 68 during hidden reversals. In similar_back seed 8415 the exchange lasted 1.102 seconds. The separate fresh set held someone in 4,433 of 4,433 frames with 161 visible losses.

## Adversarial controls

* In [NovelCircuit](group-motion-v21.51.csv), bounce at 23 Hz, seed 118, wrong-owner observations dropped from 76 to zero. The two people previously spent 1.651 seconds each on the other's ID. At 37 Hz, seed 109, transfers increased from two to four while combined wrong-owner time fell from 3,199 to 65 ms. In the three-way challenge transfers fell from 8,275 to 8,020. The [cohort test](cohort-v21.51.csv) separates new entrants, braking and transport stalls.
* An independent review added 28,080 trials with incoming bystanders, abrupt reversals and noisy joints. Wrong-owner observations fell from 315,311 to 308,621 of 2,204,654. Wrong-owner time fell in 467 trials and increased in none. The hardest set produced four more fresh IDs. Trials with a continuous error of at least a second fell from 11,098 to 10,900. A continuously visible bystander makes blank frames an easy test here.
* The [timing and motion matrix](transfer-v21.51.csv) recorded 353,478 → 353,312 wrong assignments in 15,859,600 observations. The 34,560 clips reserved until the final source was fixed worsened by 34. One depth crossing at 40 Hz, seed 945003, added 66 wrong assignments, offset by 32 fewer elsewhere. At frame 8 both walkers returned near each other's old positions after changing depth, and their IDs stayed exchanged through frame 40. The report includes both traces. Geometry alone can be ambiguous here.
* Genuine turn, hidden face and detector swap controls each ran 1,080 clips with unchanged results. The separate 26,275-frame label swap test still has 65 missing and 54 distant fits. In a distant turn without a detector swap, 529 of 810 grouped target rigs appeared and 144 had clearly reversed laterality. A distant subject starting with their back turned never acquired. The 11,228 arm comparisons and solo placement control were unchanged.

## Paired 3D motion

All [414 paired course summaries](hatha-v21.51.csv), 14 focused trials and both ankle traces matched 21.50 exactly. The 390 completed courses supplied 673,920 frames. Including 24 rejected starts, mean course scores within 100 mm were 73.78%, 74.64% and 76.62% for seeds 215001, 215101 and 847319. There were 726,336 missing and 842,236 unlocated joint samples across the runs. We counted no detachments, rib entries, crossings or sockets inside the ribs in either view. Missing measurements can hide collisions.

For seed 215001, mean course 95th percentiles were 137.24 mm world error, 33.08 px image error, 10.8% scale error, 7.39° thorax error and 17.84 mm step error. Mean peak velocity error was 4.25 m/s. Locally visible joints scored 86.93% on Mac and 83.75% on phone. When neither view observed the joint, those rates fell to 32.32% and 30.58%. The largest remaining error was a 1,120.64 mm right ankle miss at frame 1324 of mac-1080-phone-main26-l-field.

All ten anatomy views, five public fixtures, nine layouts and fifteen tracking suites passed offline. No cameras, screenshots or personal media were used. The local Mirror 21.51 synthetic reports archive contains the generators, scoring, hashes, detailed results and replay instructions. Baseline commit ecf5e0bb7f82f654be5924ac8bd056351de00513.

```sh
scripts/test.sh --render
for mode in group turns hidden swaps; do
  scripts/test-crowd.sh "--$mode"
done
for seed in 215001 215101 847319; do
  scripts/test-hatha.sh build/tests "$seed"
done
```
