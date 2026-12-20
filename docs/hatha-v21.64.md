# Mirror 21.64 · Staggered returns and partially hidden guests

Compared with [21.63](hatha-v21.63.md) at `6bb5fab`. All runs used public composites or generated inputs with capture off. The strongest improvement was in keeping the right owner when two people paused behind an obstruction. The broad group improvement was smaller.

## One missing observation

In Pass trials 3, 5 and 7 at 20 Hz, omitting tick 21 left the walkers with different last observation times. Both appeared again at tick 22. Continuing their previous velocities predicted a crossing, while the walkers had actually turned back. The previous tracker skipped the reciprocal correction, and in trial 7 the right match was 4.06 pixels outside the motion gate. Three exchanges lasted 16 separated frames each, affecting 96 person-frames.

[Association](../Sources/Camera.swift) now considers a stopped pair if either observation is over 110 ms old. A stopped prediction outside the moving gate cannot win a person on its own. The current assignments must both miss torso length by over 0.16 of the respective shoulder spans, both alternatives must fit within 0.10, and the stopped pair must improve the sum of squared normalized position errors. A shape-only prototype increased borrowed assignments in opposing forward folds from 906 to 1,290 and was rejected.

When just one detection could belong to either of two nearby people, an active track can yield to a recently hidden one. Both histories and the detection must have complete upper-body measurements. The returning track must fit more than twice as closely. A neck-to-root step must exceed both 5% of the previous length and twice the recent gap between raw and smoothed lengths. This guards against treating an ongoing approach to the lens as a change of person. The [regressions](../Tests/CrowdGroup.swift) vary arrival order and compare a handoff with genuine movement in depth.

[Pass timing](group-timing-v21.64.csv) replays the same 624 public composite outputs at five rates in both detection orders, intact or omitting one tick from 16 through 21. The scorer excludes 160 ambiguous outputs per sequence. Only measured joints and time go to the tracker. A transfer counts a change of owner, while borrowing counts every observed person-frame carrying another person's original ID.

| Timing | Observed person-frames | Transfers before → after | Borrowed before → after |
| --- | ---: | ---: | ---: |
| Intact, all rates and orders | 9,270 | 0 → 0 | 0 → 0 |
| Omit tick 21 at 20 Hz, detector order | 927 | 6 → 0 | 96 → 0 |
| All 70 conditions, including the above | 64,890 | 88 → 36 | 1,352 → 520 |

These are repeated exposures to the same scenes. The 61.5% reduction is specific to this timing experiment. Reverse-time Pass still had 308 borrowed assignments. On 864 held-out projections with new geometry and timing, 2,748 of 93,104 assigned person-frames were borrowed in both versions.

## Keeping a guest visible

When a returning person takes the lead, [Session](../Sources/Session.swift) tries a fresh fit for the former lead. If that fails and the former lead is still observed, only that person's previous group tracking state can rescue the fit. [Stability](../Sources/Stability.swift) lets a neck and both shoulders consistent with the recent torso support a cropped body. The 150 ms limit applies between samples. Continuous upper-body observations can sustain the fit for longer. The hips remain inferred. Without observations, guest history was available at 440 ms and expired by 451 ms.

The [three-person render regression](../Tests/RenderChecks.swift) checks the partially observed guest's position and subsequent exit. In [handoffs](group-demote-v21.64.csv) after two, five or eight missing frames, the affected person had a fit in 1,920 of 1,920 frames, up from 1,554.

| [13 group courses](group-sessions-v21.64.csv) · [totals](group-pooled-v21.64.csv) | 21.63 | 21.64 |
| --- | ---: | ---: |
| At least one fit / 103,825 frames | 103,604 | 103,605 |
| Everyone fitted | 92,116 | 92,198 |
| Everyone fitted with original IDs | 87,012 | 87,145 |
| Original ID and center within 0.35 shoulder spans / 298,487 visible person-frames | 273,109 | 273,351 |
| Fit losses | 1,988 | 1,930 |
| Transfers / sustained exchanges | 295 / 109 | 291 / 107 |
| Wrong side / large jumps / flips | 115 / 219 / 154 | 116 / 219 / 154 |

Reversing detector order left the scores unchanged over 147,034 frames including the [additional courses](group-extras-v21.64.csv). These use synthetic detector inputs and separate projected truth. The following probes overlap, so their totals should stay separate.

* [Public Vision controls](group-vision-v21.64.csv) had at least one nearby rig in 5,011 of 5,138 ordinary group frames in both versions. All were near in 1,953 → 1,955 frames. Nearby placements rose from 12,401 to 12,418 out of 17,121. Losses fell from 608 to 601. Both runs had zero transfers and 219 ID changes. Near means within 45 px or 0.8 shoulder widths in Pass and above half opacity where recorded. Night improved from 583 to 584 of 762. Solo remained 804 of 1,009. Held-out Dock 87 kept any rig in 1,044 of 1,052 and all in 330. [Separated Pass](group-vision-pass-v21.64.csv) placed both in 464 of 464, with both passing owner, width, yaw and freshness checks in 463.
* [Repeated proposals](group-echo-v21.64.csv) and [overlap](group-overlap-v21.64.csv) remain difficult. On public injected detections at least one nearby rig appeared in 1,417 → 1,419 of 1,454 frames. There were still 341 extras. In [symmetric exits](group-withdraw-v21.64.csv) the survivor had a fit in 1,488 → 1,536 of 1,536 contacts, at the cost of 1,004 → 1,040 surplus fits. Only 2,170 of 2,688 later frames had the original aligned fit. On [one sightline](group-sightline-v21.64.csv), a survivor could still inherit the other ID.
* In [independent returns](group-forks-v21.64.csv), a three-frame stagger before both returned raised all-original frames from 61 to 137 of 180. Borrowing fell from 128 to zero there. The relay set fell from 3,750 to 2,595 borrowed person-frames, with seven previously borrowed fits lost in a turn. A one-sample change in distance can produce the exact same observations as a replacement. One case gained 158 correct assignments while its indistinguishable counterpart lost 158. In the sustained approach and reach test, all 1,080 original-walker frames kept the correct ID and all 1,080 replacement frames took the wrong one.
* The remaining pivot case is particularly instructive. Of 180 turned-survivor reports, 98 produced a rig, only 34 were placed correctly, and 97 of those 98 faced the wrong way despite retaining the ID. The next comparison should separate genuine turns from temporary left/right detector reversals. The [braking controls](group-braking-v21.64.csv) and [retained tracker tests](group-controls-v21.64.csv) did not change.

## Paired motion and release checks

[All 276 course rows](hatha-v21.64.csv) matched the previous release exactly for seeds 216401 and 704827. Of these, 22 rejected calibration and count as failures. The remaining 438,048 paired frames had 435,900 missing joints and 472,634 unlocated samples. Neither view reported stale frames, detached chains or crossings of the rib proxy. The proxy cannot exclude surface contact.

Mean course 95th percentiles were 135.44 mm world error, 34.53 px projection error, 11.02% scale error, 6.70° chest, 6.55° hip axis, 9.61° shoulder axis, 17.56 mm step error and 27.57 mm second difference. Worst world error was 1,090.55 mm, worst planted step 287.14 mm and maximum velocity error 8.775 m/s. Chest-relative hits within 100 mm for visible here, visible only to the other camera and hidden from both were 86.25%, 50.94%, 29.70% on Mac and 85.28%, 65.88%, 31.15% on phone.

All five crowd modes matched the previous score logs. The release passed the tracking suites, 10 plates, five public fixtures, nine layouts and local signature verification. The local synthetic report archive contains the reproduction instructions and numerical traces. Live camera performance remains unverified.

Mac executable SHA-256 `80fabf69b86575c0c7c9de65c9d0c465d0752a31719a88ebc87b559cc45e85e0`.
