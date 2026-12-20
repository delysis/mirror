# Keeping the overlay on someone passing behind a neighbor

Mirror 21.53 for macOS. In 103,825 synthetic group frames the number of times a visible person lost a fitted overlay fell from 2,581 to 1,917. The largest gains were in dim landmark replays and in keeping a moving person's body centered. On the most difficult image test, Vision still missed half the people and the number of covered frames did not change.

## What broke

On a rear-facing walker, losing one shoulder had two effects. The tracker interpreted an unknown shoulder width as zero and turned the body toward profile. When the neck disappeared, the surviving shoulder became the chest center. Losing a hip then reduced the allowed speed enough that the overlay fell behind the walker.

The group solver now estimates the two signed widths from the visible shoulder and hip relative to the neck and waist. It checks that these give consistent geometry. A recent torso direction can help locate a hidden neck when the current waist and shoulder agree. A small body still requires both complete axes to start. Continuing one with only one shoulder requires a recent fit, neck, root and knee support. The same short reversal check covers both complete and partial views. Rapid travel with just one hip requires a coherent waist center and socket before it can use the higher movement limit.

A separate frontal fit used to fail when both the nose and one hip fell below threshold. Two clear eyes, a plausible root, one correctly placed hip and supporting shoulders can now admit that group member. Contradictory nose, neck or hip measurements can veto this route. A fit accepted this way remains partial.

## Group replays

The [session results](session-v21.53.csv) measure exposed bodies at the end of the Swift pipeline. The inputs contain unlabeled detections in changing order. The scorer keeps each actor's identity and unperturbed motion separate. The table sums the original nine-suite aggregate once plus Fresh, Doorway, Far and Dusk. Adjacent frames, reflected motions and repeated trajectories are correlated.

| Measure | 21.52 | 21.53 |
| --- | ---: | ---: |
| Group frames | 103,825 | 103,825 |
| At least one current fit | 103,544 | 103,601 |
| Everyone fitted | 90,134 | 91,214 |
| Everyone fitted under their original ID | 85,088 | 86,129 |
| Everyone under their original ID and near target | 79,146 | 82,447 |
| Visible person samples | 298,487 | 298,487 |
| Fitted | 283,984 | 285,281 |
| Fitted under original ID | 275,733 | 277,009 |
| Original ID within 0.35 shoulder widths | 267,563 | 272,162 |
| Visible person lost a fit | 2,581 | 1,917 |
| Detector ID transferred to a different person | 307 | 307 |
| Reciprocal identity swaps lasting at least 200 ms | 114 | 114 |
| More than one width off target | 835 | 212 |
| Such episodes lasting at least 200 ms | 49 | 10 |
| Residual position jumped by over half a width | 289 | 249 |

Loss requires a fitted preceding frame. A handoff counts use of a previous detector ID on a different actor, even without a rendered fit. A long absence can legitimately cost a first ID. The change acts downstream of association. Reversing detection order yielded identical results on both versions across 104,771 reordered frames per build. The original nine suites retained at least one fit on 42,080 of 42,083 frames. Two additional checks illustrate the effect on a single person.

* In Far, rear walker 18130 and its reflection 18131 each retained 68 fits in 69 visible frames. Near-target fits increased from 58 to 68 and peak error fell from 1.243 to 0.133 shoulder widths. At frame 19 the chest moved from x 1082.41 to 1030.06 against a target of 1024.35.
* In Dusk, moving subject 1 in clip 3112 peaked at 2.133 widths off target before and 0.909 after. The person was within 0.35 widths on 46 of 74 exposures, up from 27. The overlay still trails at frame 60. Across Dusk, any coverage rose from 15,650 to 15,695 of 15,912 and full coverage from 13,560 to 14,117. Of the 217 remaining blanks, 180 had no detection, two lacked a match and 35 had no fit. Size errors over 35% rose from 171 to 203 as more people were fitted. Dusk informed the changes and is a development test.

## Independent challenges and limits

The [occlusion trials](group-occlusion-v21.53.csv) each contain 128 clips of two or three people with 74 occupied frames, then 16 empty frames. A companion stayed visible throughout, so any coverage alone would miss every failure below. All three had zero cross-slot transfers and no overlays remaining after 13 empty frames. The combined test requires center error below 0.35 widths, size within 35% and camera-relative chest angle within 45°. Missing targets fail it.

| Challenge, 9,472 occupied frames each | Fits before → after | Combined passes | Losses |
| --- | ---: | ---: | ---: |
| Shutter, shoulder and hip obscured through turns | 8,192 → 9,312 | 4,035 → 7,825 | 32 → 4 |
| Flicker, labels also reversed during obstruction | 8,192 → 9,240 | 4,304 → 9,036 | 32 → 8 |
| Blind, independent obstruction and confidence | 8,000 → 9,472 | 4,664 → 6,920 | 32 → 0 |

**Direction remains ambiguous.** Shutter mean absolute yaw error on fitted targets fell from 57.10° to 27.93°. All 160 missing targets lacked a neck. Among 3,552 moving-turn frames, 1,109 still missed by more than 105°. Blind held the motion fixed and changed which side was hidden. With neutral confidence, all 263 decided lateral pairs reversed direction. In the 4,352 lateral samples, the new build had 2,120 right, 2,128 wrong and 104 uncertain. The CSV calls a lateral view strong at an absolute sine of at least 0.70 and a prediction uncertain below 0.33. The separate front/rear test uses absolute cosine of at least 0.70 and treats estimates within 15° of profile as uncertain. Do not add these overlapping populations. A proposed vote across arm and leg confidences made Blind worse, increasing errors over 105° from 1,912 to 2,058 across the whole suite. It was excluded.

**Borrowed landmarks can create an extra overlay.** On 11,632 coherent partial targets the independent review found 3,361 → 9,744 spatial passes, with no lost displays. On 3,440 cases with a neighbor's shoulder, spatial passes rose from 652 to 2,553 and width errors over 35% rose from 287 to 674. In a separate worst case a fabricated third observation reused exact points from two real bodies. Both real bodies stayed fitted. Extra overlays increased from 465 to 714 of 1,350 frames. That injected error has no measured live frequency.

**Image evidence is mixed.** The 266 darker public-photo composites retained any coverage on 241 and everyone on 129, unchanged. The new mixed-light, crop and slat challenge retained someone on 148 of 214 group frames, everyone on 42, with 298 of 762 slots covered and 380 lacking a detection. There were no false overlays on 1,108 inactive slots after the fade interval. A separate three-person photo replay covered all 960 slots before and after. Artificially reducing the nose and one hip confidence after detection exposed the fit failure. Coverage rose from zero to 452 slots. Four conflicting controls stayed at zero of 3,840. These are offline tests on composites, with no live bar or camera validation.

## Controls and reproduction

The solo comparison was identical. On 87,682 held-out placements and 26,275 label-swap placements the earlier quarter-width check retained 206 and 60 misses respectively with no new failures. All ten anatomy views, five public fixtures, nine layouts and the signed app's packaged group resources passed. The 216-frame room replay retained at least two rigs throughout.

All [414 paired course summaries](hatha-v21.53.csv), 14 focused trials and both ankle traces matched 21.52. The 387 completed courses contributed 668,304 frames. Mean fractions within 100 mm including rejected starts were 73.78%, 74.51% and 75.10% for the seeds below. There were 694,782 missing and 760,184 unlocated samples. Neither view reported detached bones, rib entries, crossings or sockets inside the ribs. Missing joints can conceal collisions. Seed means of course 95th percentiles ranged from 131.2 to 138.2 mm world error, 31.5 to 34.0 px image error, 10.8% to 12.1% scale error, 6.74° to 7.39° thorax error and 17.34 to 17.92 mm step error. Mean peak velocity error ranged from 4.11 to 4.27 m/s. The worst right ankle miss remains 1,120.64 mm at frame 1324 on mac-1080-phone-main26-l-field, seed 215001.

The tracked tests exercise the dim registration gate, rear walking with both role assignments and directions, a hidden side during label reversals, and alternating hips during motion and spikes. The local Mirror 21.53 synthetic reports ZIP includes comparison code, inputs by seed, score definitions, failure examples and hashes in REPLAY.md and the suite notes. It contains no personal images.

```sh
scripts/test.sh --render
for mode in group turns hidden swaps; do
  scripts/test-crowd.sh "--$mode"
done
for seed in 215001 215301 362657; do
  scripts/test-hatha.sh build/tests "$seed"
done
```
