# Mirror 21.30 · Lowering an arm when the phone sees only the wrist

During the return from Upward Salute to Mountain, the right forearm used to point more than 90° away from the intended motion. On the field calibration replay, the largest wrist error across both views fell **from 972 mm to 183 mm**. Fourteen of 33 camera timings showed at least one right arm segment more than 90° off. All 33 now stay below 32°. Both elbow and wrist had a world position on every scored update.

This corrects a specific handoff. The longer tests still contain large errors when joints disappear. All measurements here use deterministic camera-free inputs and reconstructed geometry. A live check is still needed.

## Why an extra wrist detection could make tracking worse

The [21.29 investigation](hatha-v21.29.md) found a second failure on seed 2317029, noise seed 8930145, in `mac-center-phone-sensor26-l-field`. At tick 1070 the right wrist missed by 633 mm, up from 157 mm in 21.28. The shoulder was only 9 mm off. The change first affected the elbow and wrist, with no change to the shoulder. The next Mac tick was worse still.

The phone lost the elbow before the wrist. While both cameras saw the wrist, their rays disagreed about height. The normal stereo fit rejected that point. The single-view reach test also skipped the arm because the phone still reported a wrist. The carried elbow depth then led the arm down the wrong side of the shoulder. When the phone lost the wrist as well, recovery could take several frames.

The fix keeps the two observations from the same Mac exposure together. The shoulder and known upper arm length normally allow two possible elbow positions on the Mac elbow ray. Mirror can challenge the current one if it cannot reach the Mac wrist ray and the other one can. The existing bend test, motion limits and forearm tolerance still apply.

* With the phone wrist hidden, the previous single-view rule is unchanged.
* With a visible phone wrist but no usable stereo point, the phone can corroborate the other elbow. Find the point on the Mac wrist ray closest to the phone ray. Its distance from the proposed elbow must match the forearm length within 4%. This point only tests a depth choice. It never becomes a new wrist measurement.
* A stereo observation deliberately held back for timing cannot enter through the fallback. The posture preference for an overhead arm still requires both profile markers to be missing.

For unit ray directions d and v and points o and q on the Mac and phone rays, let u = d − v(d · v). The closest Mac point is o + d((q − o) · u)/(u · u). Require u · u above 0.25, an exposure separation of at most 50 ms, and a closest approach smaller than half a forearm. These are working geometry and noise limits. The last limit allows a sizable disagreement, so the two independent forearm checks are important.

For example, with zero phone lead at Mac time 39.433 s and phone time 39.467 s, the wrist height disagreement was 114 mm. The fitted forearm was 227.50 mm. The carried elbow needed at least 17.06 mm of extra reach even for the closest possible wrist on the Mac ray. The other elbow could reach that ray. The point supported by the phone was within 0.97 mm of the required forearm length from that elbow. The wrist rays themselves missed by 95.05 mm. The time values include enrollment.

## Every camera update

The [exposure ledger](hatha-v21.30-overhead.csv) covers the new field case at ticks 1040–1088 and the original stress case at 1804–1853. The Mac runs at 30 Hz and the phone at 15 Hz. Each setting shifts the phone lead by 1 ms from 0 through 32. We replay the entire trajectory. Each field window scores both views after every sensor submission, including both updates at a shared timestamp. Across the 33 settings that gives 1,617 Mac and 793 phone submissions, including 25 tied pairs. Repeated views and neighboring times are correlated.

The baseline uses 21.29 production sources and a test driver with the extra field window. Its display metrics exactly match the released checker at all 66 case and timing combinations. Every stress window metric also matches the earlier checker at every input. The final numbers come directly from the new checker with regression assertions enabled.

| Right arm, Mac / phone | 21.29 | 21.30 |
|---|---:|---:|
| Peak wrist error in mm | 972.17 / 972.33 | 165.35 / 183.04 |
| Peak elbow error in mm | 536.99 / 541.29 | 158.63 / 166.82 |
| Peak wrist error in pixels | 140.38 / 321.02 | 49.12 / 64.35 |
| Peak elbow error in pixels | 96.33 / 184.85 | 25.73 / 58.65 |
| Peak upper arm error in degrees | 159.00 / 159.87 | 30.52 / 31.31 |
| Peak forearm error in degrees | 159.32 / 160.93 | 19.67 / 23.21 |
| Upper arm over 90°, count | 178 / 186 | 0 / 0 |
| Forearm over 90°, count | 243 / 236 | 0 / 0 |
| Peak wrist error step in mm | 319.75 / 318.33 | 155.92 / 156.17 |
| Peak elbow error step in mm | 189.56 / 189.14 | 96.84 / 95.99 |
| Unlocated wrists | 0 / 0 | 0 / 0 |
| Unlocated elbows | 0 / 0 | 0 / 0 |

The field case now checks every submission for link continuity, orientation, position and projected error. The display check also rejects excessive velocity error. The opposite arm in the field case and both arms in the original stress case have identical per-window results to 21.29. In the original stress case the worst wrist error remains 340 mm.

### Alternatives tested

A first-principles review pointed out that a damped direction and the two full-radius elbow possibilities can disagree about the sign of the bend. Using the full-radius directions throughout reduced the 8 ms field wrist peak, but restored the original 1,046 mm error in the stress case. Increasing the depth correction from 20% to 32% of upper arm length for reach evidence also improved the 8 ms case. It still allowed a 969 mm miss elsewhere in the timing sweep and introduced a 450 mm worsening in a different arm. Both changes were discarded.

Enabling Mac reach whenever stereo was absent and keeping the original flexion fallback restricted to hidden wrists solved the target timing sweep. But in a focused comparison of 25 previously sensitive courses, it introduced a 116 mm increase in wrist error on a different motion. Requiring the profile depth check and keeping the timing exclusion reduced the largest increase in those 25 courses to 14.3 mm. These courses informed the design. Their results alone cannot establish transfer to fresh inputs.

### Can a different noise sequence bring it back?

Yes. We froze the test before scoring 144 more variations of the same descent. All enrolled. The field setup used seed 2317029, phone leads of 0, 8, 18 and 27 ms, both arms moving or either arm held low, and twelve pixel noise seeds. Each seed is the first four SHA-256 bytes of `new-pixels-0` through `new-pixels-11`, interpreted as an unsigned big-endian integer. The Mac ran at 30 Hz and the phone at 15 Hz. The scorer used both arms in both views at the end of each Mac tick from 1040 through 1088. A missing joint cannot score a hit.

| Per 28,224 opportunities | Elbows, 21.29 → 21.30 | Wrists, 21.29 → 21.30 |
|---|---:|---:|
| Under 100 mm | 21,368 → 21,677 | 14,784 → 15,058 |
| Missing | 16 → 16 | 16 → 16 |
| Errors ≥350 mm | 732 → 537 | 965 → 697 |
| Error steps over 100 mm | 231 → 203 | 691 → 561 |
| Velocity errors over 5 m/s | 13 → 7 | 240 → 207 |
| Link directions over 90° off | 691 → 505 | 461 → 342 |

The right-arm-down controls had identical errors. For both arms moving at 18 ms, noise 3870067342 reduced the right wrist error by 956.82 mm on the phone at 1076. Noise 378973891 gave the largest regression at 1088 on the Mac, from 89.53 to 147.50 mm. The worst wrist error across the new noise cases is still 963.88 mm. The successful 33-lead sweep is specific to the original input.

## What happens at other phone frame rates?

The same camera placement and noise seed were replayed at 15, 20 and 30 Hz with all 33 leads. The Mac stayed at 30 Hz. The two builds saw matching inputs at each rate. Changing the number of exposures changes how the noise sequence is sampled, so comparisons across rates also include different noise realizations. An instrumented driver reproduced 264 endpoint, image and step peaks in the standard 15 Hz audit to within 0.01 mm or pixel. These statistics concern only the right wrist in the 49-tick field window.

| Phone | Right wrist observations, both views | Errors ≥350 mm | Steps over 100 mm | Peak error in mm | Worst displayed image error in px |
|---|---:|---:|---:|---:|---:|
| 15 Hz | 4,820 | 787 → 0 | 381 → 172 | 972 → 183 | 321 → 57 |
| 20 Hz | 5,346 | 515 → 192 | 144 → 106 | 949 → 949 | 314 → 313 |
| 30 Hz | 6,404 | 0 → 0 | 0 → 0 | 147 → 147 | 53 → 53 |

The **20 Hz failure remains**. With an 8 ms lead, the wrist still misses by nearly a metre. At leads of 25–32 ms the Mac wrist also misses by more than 400 mm. Good results at 15 and 30 Hz would have hidden that.

The main image score uses the newest physical pose. The final column instead projects the reference body at each selected image's own timestamp with that image's lens. The two scores can differ when an older image is paired with a new one. Both measure submitted states. The screen may coalesce updates.

At 15 Hz, the largest change in wrist position error per second at Mac display ticks fell from 10.45 to 3.56 m/s. Counting each submission, the peak fell from 186.53 to 117.30 m/s. With a 32 ms lead the two input submissions around 1068p arrived 1.33 ms apart, but the newest selected exposure advanced 66.67 ms. The error changed by 156 mm. That very high rate measures catch-up in the tracker. It is not the hand's physical speed.

## Checks on different motion and camera inputs

The comparison scripts generated and froze the following trajectories before scoring the candidate. The scores cover different populations and clocks, so they are kept separate.

### Reversals and missing wrists

Six additional stock courses had identical arm positions and presence on all 44,928 display observations per joint. A separate driver replayed 18 interpolated approaches, pauses, descents and reversals using the same Swift tracker. It varied body proportions, outfits, optics, viewpoint, noise, timing and arm visibility. It starts with known calibration. That makes it a check of the solver under controlled geometry. Field calibration can be harder.

Only **one of the 18 sessions changed**. In d1re0t14, a broad build in loose clothing reversed direction late while moving. Both cameras still saw the left wrist when the phone lost the elbow. This is a transfer to a different body and movement, with the same kind of evidence loss as the original failure.

| All 85,824 updates per joint | Elbows, 21.29 → 21.30 | Wrists, 21.29 → 21.30 |
|---|---:|---:|
| Within 100 mm | 73,648 → 73,682 | 46,272 → 46,278 |
| Missing | 0 → 0 | 5,642 → 5,642 |
| Errors ≥350 mm | 1,116 → 1,106 | 2,051 → 2,023 |
| Error steps ≥100 mm | 182 → 174 | 1,296 → 1,284 |
| Direction errors ≥90° | 820 → 804 | 429 → 429 |
| Misses lasting ≥0.5 s | 149 → 147 | 243 → 243 |

The deliberately imposed phone blackouts were unchanged. In the 14,304 affected observations per joint there were still 2,626 missing wrists and 1,615 wrist errors at least 350 mm. The d2re1t23 left wrist was 1,112 mm off at 131p. This remains a separate failure.

### Fresh camera courses

The [paired course ledger](hatha-v21.30-independent.csv) includes 24 pairs with a 1 ms change in phone timing, 12 with different arm histories and four with drift. These use the three Mac and six phone profiles in the simulator. All 80 attempts count, including eight failed scans. The 72 linked courses contain repeated motions and share 13 distinct world trajectories. The ledger records both revisions so the lack of change is auditable.

The independent scorer found **identical outputs** across versions in all 640 pairs of retained arrays. There were 414,110 elbow hits and 280,301 wrist hits under 100 mm out of 599,040 scheduled observations per joint. Missing counts were 122,014 and 159,210 respectively. This set provides no evidence of a general improvement. The two versions share a 950 mm wrist error during a hidden return in g22b.

## Two distinct timing failures

**One depth decision.** At 20 Hz and 8 or 9 ms of lead, both runs correctly select the nearer elbow at 1065p. The movement limit places the elbow just 2.23 mm above or 0.88 mm below zero depth relative to the shoulder. On the next Mac frame, a prediction of +0.26 or −3.07 mm becomes +82.45 or −83.64 mm because the solver uses its sign to choose between the two elbow solutions.

An independent diagnostic reversed that sign once at 1065m. At 8 ms the worst wrist error went from 949 to 203 mm, removing 17 forearm reversals per view. At 9 ms it went from 196 to 949 mm, introducing 17. Without the intervention the instrumented results matched the original checks byte for byte. This experiment used the known failure time and is excluded from the candidate. A general fix should remember the chosen elbow depth while the motion limit catches up, and release it when new evidence contradicts the choice.

**Image selection.** In the 24 pairs of fresh camera courses, moving the phone from 17 to 18 ms accounted for all 1,693 elbow and 2,025 of 2,029 wrist position differences of at least 100 mm. This compares two estimates against each other at identical world poses. At that boundary 14,276 elbow and 18,698 wrist opportunities lacked at least one estimate, out of 89,856 each. The other pairs had different camera and enrollment patterns.

We repeated two courses with the left arm low at every lead from 12 to 22 ms. A test build changed only the improvement in time alignment needed to select an older frame. The production value is 2 ms. All four full trace hashes at 17 and 18 ms at that setting matched the release. Each table entry counts elbow and wrist position differences ≥100 mm together at the indicated shift, across both views.

| Required improvement | g05, stress, ultra-wide phone | g20, field, sensor phone |
|---|---:|---:|
| 0 ms | 62 at 16 → 17 | 206 at 16 → 17 |
| 2 ms | 160 at 17 → 18 | 196 at 17 → 18 |
| 4 ms | 159 at 18 → 19 | 196 at 18 → 19 |

The discontinuity moved with the threshold. Other jumps persisted, including 100 at 13 → 14 ms in g20 at all settings. Moving the threshold alone would leave the underlying sensitivity. The release preserves the original pairing rule. The ledger has the exact inputs for g05a and g20a.

## Full regression matrix

The [complete results by test group](hatha-v21.30.csv) cover 20 seeds with 138 courses each. Both versions scored 4,489,056 paired ticks. The same 162 of 2,760 courses failed to enroll. Those contribute zero to the mean course hit rate. Percentiles are averaged over enrolled courses, visibility splits count individual joint opportunities, and maxima cover all scored courses. World hits require absolute error below 100 mm. The triangulated score reconstructs a point from the two rendered projections. The visibility rows use chest-relative error below 100 mm, exclude torso contact from hits, and require a visible overlay. Step error uses the change in chest-relative error, while velocity error includes the movement of the chest.

| Measure | 21.29 | 21.30 |
|---|---:|---:|
| World hits | 75.13455% | 75.13492% |
| Triangulated hits | 84.76494% | 84.76551% |
| When visible in this view, Mac / phone | 86.3431% / 83.5254% | 86.3436% / 83.5256% |
| When visible only in the other view, Mac / phone | 52.3246% / 64.7478% | 52.3247% / 64.7489% |
| When hidden in both, Mac / phone | 32.3813% / 31.8966% | 32.3814% / 31.8966% |
| Missing joints / unlocated world positions | 4,350,305 / 4,849,954 | 4,350,305 / 4,849,954 |
| Detached chains / rib crossings in Mac / phone | 0 / 0 / 0 | 0 / 0 / 0 |
| Mean p95 world error / anchor error, mm | 136.9698 / 43.9918 | 136.9662 / 43.9918 |
| Mean p95 projected error, px | 33.7090 | 33.7075 |
| Mean p95 thorax / hip axis / shoulder axis error, degrees | 6.925 / 6.994 / 10.232 | 6.925 / 6.994 / 10.232 |
| Mean p95 scale error | 11.529% | 11.529% |
| Mean p95 chest-relative step error, mm | 17.55311 | 17.55202 |
| Mean course peak velocity error, m/s | 4.27654 | 4.27589 |
| Peak velocity error, m/s | 13.436 | 13.436 |
| Peak planted ankle step, mm | 348.48 | 348.48 |
| Worst position error, mm | 1502.35 | 1502.35 |
| Longest sustained miss, seconds | 62.40 | 62.40 |

Only 15 course summaries changed. The world hit rate rose in 14, stayed the same in 1 and fell in none. The largest gain was 0.260 percentage points. The overall change is very small.

### Replaying every changed course

We replayed all 15 enrolled courses with any difference in their summary. A matching summary elsewhere can still hide a short-lived error. Each full replay had to reproduce its original summary. Wrist truth, visibility and image age had to match between versions.

| Wrists across both views | 21.29 → 21.30 |
|---|---:|
| Located out of 112,320 | 106,614 → 106,614 |
| Under 100 mm | 53,423 → 53,560 |
| At least 400 mm off | 265 → 178 |
| Over 100 mm error step | 906 → 848 |
| Velocity error over 5 m/s | 201 → 177 |
| Forearm direction over 90° off | 138 → 130 |
| At least 400 mm off with image error ≤5 px | 72 → 66 |

At individual display ticks the largest improvement occurred for seed 2317029-noise-8930145 in `mac-center-phone-sensor26-l-field` at 1070 on the Mac. The right wrist error went from 632.8 to 12.0 mm. The largest regression in these courses occurred for seed 216513-noise-671503 in `mac-720-phone-sensor-r-field` at 1077 on the Mac. The left wrist error went from 121.6 to 233.3 mm. In this subset, 260 wrist observations improved by over 100 mm and 2 worsened by over 100 mm.

The independent collision check compares upper arm and forearm segments against volumes around the reference torso and pelvis. It subtracts the reference arm's own penetration from each estimate. Across 224,640 segment opportunities, 21.29 had 49,694 positive contacts with 8,558 unavailable and 100.06 mm maximum excess. The corresponding 21.30 count was 49,705 positive contacts with 8,558 unavailable and 100.06 mm maximum excess. These approximate volumes can reveal problems missed by the tracker's own rib check. They cannot establish that the rendered surfaces never intersect.

### A regression hidden by lower wrist error

In `mac-center-phone-main24-r-field` with seed 1230529937 and noise 800460845, the phone's left wrist at 1092 improved from 204.0 to 170.5 mm error. At the same time the forearm entered the reference torso volume **54.4 mm farther**, from 15.7 to 70.1 mm. Across the 15 courses, 35 segments crossed above 50 mm of excess while five came back under that limit. We keep this penalty in the absolute results.

To isolate the contribution of torso placement, we repeated the comparison for all 1,982 segment observations whose endpoints changed. The two versions had identical shoulder and hip positions. At 1092, aligning those four landmarks to the reference with translation and rotation reduced the extra intrusion from 54.4 to 24.9 mm. Also fitting uniform scale required a 1.269× enlargement and reduced the difference to zero. Across all changed observations the greatest increase after this second adjustment was 2.57 mm. This diagnostic uses the answer and cannot count as tracking accuracy.

An independent check sampled 401 positions per bone against the left torso capsule. The closest point at 1092 was the elbow. Against a capsule built from the rendered shoulders and hips and scaled by their shoulder span, forearm clearance fell from 38.9 to 10.3 mm. The minimum left forearm clearance over both views at 1060–1135 was just 4.3 mm. The upper arm was closest at the shoulder socket, about 9 mm inside this capsule in both versions. The result points to a broad-body fit problem and leaves little clearance for the actual mesh. This case needs a separate check of torso scale and placement.

### Regression controls

All 118 focused courses passed their assertions. The world hit rate rose in 2 and was unchanged in the other 116. Mean course p95 world error went from 205.24 to 205.23 mm.

The adjacent timing, Cat and Chair, ankle, leg, reversal, occlusion, profile depth and separate wrist control CSVs matched 21.29 byte for byte. The wrist challenge still counted 3,053 large steps in 321,408 reach opportunities and 579 in 107,136 gap opportunities. Both independent salute motions ran at 17 and 18 ms. The test suite also passed 11 Python tests, collision self-checks, ten anatomy views, five reference fixtures and nine window layouts. All 252 integration file digests matched before and after the checks and packaging.

## Reproducing the two 15 Hz sweeps

Run from the project directory on macOS. The first command inside the loop exercises the new field regression. The second protects the earlier stress case. Each invocation writes a full trace, so each timing can also be run separately.

```bash
for lead in {0..32}
do
    MIRROR_HATHA_NOISE_SEED=8930145 scripts/test-hatha.sh build/tests 2317029 "mac-center-phone-sensor26-l-field-lead-$lead" || exit 1
    MIRROR_HATHA_NOISE_SEED=3560165385 scripts/test-hatha.sh build/tests 566687046 "mac-center-phone-sensor26-l-stress-lead-$lead" || exit 1
done
```

The local *Mirror 21.30 synthetic reports.zip* includes per-seed summaries, comparison logs and diagnostic experiments with their own drivers. The extra frame rates and sign intervention use those test drivers. The packaged application has no test-only switching logic. No cameras were activated for qualification.

For a live check with both views linked, raise both arms and lower them slowly to your sides. Repeat with just the right arm, keeping the left at your side. Watch whether the elbow flips or the wrist crosses the chest as the hand passes shoulder level. A small image error in one view can conceal a large depth error in the other.
