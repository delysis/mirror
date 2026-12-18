# Mirror 21.21 • A raised arm returns to view

A wrist can project onto the hand in profile while the fitted arm reaches across the chest. At the first usable wrist sample in one replay, the phone missed by only a few pixels but the hand was more than half a meter away in 3D. The elbow had already returned on the wrong side. The fix distinguishes an arm returning after a gap from a tracked arm that has started moving the wrong way in depth.

- **Returning above the crop.** A single profile ray cannot tell how far the elbow lies along the shoulder line. With no prior upper arm, Mirror uses the direction above the same shoulder to choose between the two fixed-length solutions. This needs a clear upward reach, a nearly side-on phone and evidence that the front view crops the arm at the top. If the front torso fit is missing, the fallback needs a visible hip with the shoulders and nose absent. The usual tracking resumes as soon as there is history.
- **Losing the far arm.** At the point where a ray nearly grazes the sphere of reachable positions, small errors can send the arm to the wrong depth. The other camera can still rule out a position even if it has lost the elbow and wrist. Mirror checks both observed arm heights, triangulates the nearer joint, and tests the two candidate positions against the nearer arm and the other camera's foreground mask. At the shoulder, only a forward correction can use this cue. A forearm pointing down relative to the chest can turn either way. The candidate must project behind the near arm and inside the outline, with the carried estimate clearly outside it. A correction can change the chosen depth by at most 32% of one link length before the normal joint constraints. When both solutions fall inside the outline, the mask cannot break the tie.
- **Already overhead.** If the Mac sees the elbow and wrist and the phone sees neither, an arm reaching high in the plane running forward from the shoulder can appear to swing behind the head. In this narrow case Mirror favors the solution that stays overhead and in front of the torso. That preference can change depth by at most 20% of the upper arm length at a time.

The margins are empirical. The other arm supplies evidence about occlusion. Each arm still has its own measured ray and length. Neither check has access to the test poses, joint truth, trial labels or schedule.

## Reproduced failures

[Peak absolute left wrist errors](hatha-v21.21-returns.csv) across the two views in millimeters. The first two rows use an 8 ms phone lead with the main camera on the right. The last uses 26 ms with the slower sensor feed on the right. Peaks only count available positions. Missing estimates count against the full score.

| Pose and display ticks | Scene / noise | 21.20 | 21.21 |
| --- | --- | ---: | ---: |
| Half Lift 345–351 | 5620407 / 7830119 | 607 | 120 |
| Chair 1735–1754 | 191291093 / 43702161 | 1,042 | 136 |
| Half Lift 342–360, 15 Hz phone | 191291093 / 43702161 | 1,024 | 341 |

The Chair wrist is still unavailable for five preceding ticks in each view. Over the return, peak wrist velocity error fell from 4.45 to 1.00 m/s and peak projection error from 378 to 53 pixels. The [timing sweep](hatha-v21.21-timing.csv) moves phone exposure through 0–32 ms in 1 ms steps. Across all leads, the three peaks in the table changed from 609 to 121 mm, 1,046 to 493 mm and 1,025 to 342 mm. The number of missing samples stayed at 40, 30 and 198 respectively. Chair still had a peak velocity error of 4.59 m/s at the hardest timing, up from 4.57 m/s.

In the sensor case, the earlier salute was the key. The elbow had already gone behind the head before both cameras lost the arm. At tick 355, keeping the earlier upper arm on a more plausible path cut the Mac wrist error from 1,024 to 270 mm and the phone error from 1,003 to 191 mm. The wrist there is extrapolated. At 358–360 it is still missing in both views.

## Checks against false corrections

An unrestricted overhead restart interfered with real crossings. Restricting it to the upper crop preserved four synthetic crossing and side-raise traces byte for byte in an experimental check. A real crossing that also leaves the crop is still ambiguous. A separate 72-frame hold gives the two arms opposite angles, then removes one elbow and wrist from the phone for 0.48 s. Both views retain the arm. The largest error was 32 mm for one side and 26 mm for the other.

An early mask check tipped a raised arm backwards in two independent left-phone crop scenes. Requiring the correction to go toward the front of the torso restored both previous peaks in the following windows. This only limits the new correction. Measured backward reaches remain possible.

| Right wrist 1796–1849 | 21.20 peak | Unrestricted trial | 21.21 peak | 21.21 peak velocity error |
| --- | ---: | ---: | ---: | ---: |
| 216513 / 671503 | 220 mm | 915 mm | 220 mm | 2.04 m/s |
| 4117315 / 10912367 | 154 mm | 921 mm | 154 mm | 3.28 m/s |

Applying the same forward-only restriction at the wrist increased the left wrist error from 446 to 649 mm in Downward Dog on scene 850315900 with noise 4213858095. Letting the correction go both ways at all wrist heights fixed this case but increased the peak in the first crop test to 407 mm. Restricting that exception to a downward forearm preserved both crop tests and reduced the Downward Dog peak at 770–840 to 313 mm. This scene became a regression test.

An independent check used 31 synthetic courses with arms low, opposed, reaching back or moving sideways. It compared the first forward-only candidate with the final solver, including its overhead preference. There were 498 additional elbow and wrist samples within 100 mm, counting repeated common sections once. No extra samples were lost. The largest individual loss was a Mac wrist during a side raise returning to Mountain, from 137 to 201 mm at tick 1074. The peak velocity error for the sensor return improved in both views, but one phone update at 310 got worse by 2.74 m/s. All 14 paired arm checks including actual front and back crossings passed.

### Move only one arm

In the [raise comparison](hatha-v21.21-raises.csv), one arm keeps its Mountain elevation during the Salutes, Crescents and Chair. Floor contacts, camera paths, torso, other arm and legs have identical targets. Occlusion can change. Two scene and noise pairs, two camera setups, two phone sides and three motions give 24 runs. The same field scan failed for all three motions, leaving seven complete sets.

We counted both views at ticks 49–384, 961–1104 and 1729–1872. The true wrist must be over 100 mm on its own side and the fitted wrist over 50 mm on the wrong side using both the known and fitted shoulder directions. Counts are samples, so a sustained error counts repeatedly.

| Wrist | Expected samples | Missing in each version | False crossings 21.20 → 21.21 | 95th percentile error 21.20 → 21.21 |
| --- | ---: | ---: | ---: | ---: |
| Both arms lifting | 17,472 | 4,664 | 22 → 0 | 237 → 201 mm |
| One arm lifting | 17,472 | 3,638 | 202 → 20 | 224 → 200 mm |
| Arm kept low | 17,472 | 924 | 0 → 0 | 155 → 155 mm |

A separate [comparison](../scripts/audit_raises.py) checks how much an unchanged joint moves between the two simulations when the other elbow or wrist moves by over 100 mm. Of 15,380 expected unchanged wrist samples, 10,728 were available in both simulations. Displacements over 100 mm fell from 1,312 to 1,222. The largest change fell from 999 to 771 mm. The remaining sensitivity to the other arm is substantial.

## Wider tests

In the [132-course challenge](hatha-v21.21-crossing.csv), both versions received identical synthetic targets, optics, exposure times and visibility across 5,750,784 joint rows. The original study used these scenarios to find failures. They are now regression tests. Four rejected scans count as misses. In Chair, Half Lift and Forward Fold, both versions located 230,628 of 278,784 expected wrist samples. The score within 100 mm rose from 47.32% to 47.79%. False crossings fell from 226 to 96, shoulder-to-wrist directions more than 90° from truth from 145 to 29, and wrist errors over 400 mm from 1,469 to 917. The worst error in those windows is still 923 mm.

Across the [2,070 matched courses](hatha-v21.21.csv), both builds rejected the same 120 scans. The mean fraction of expected joints within 100 mm rose from 74.89% to 74.97% with rejected scans counted as zero. All 540 standard device pairs linked, with 98.77% accuracy in both versions. The noisy stress group rose from 62.98% to 63.15% and field scans from 47.82% to 47.94%. For joints hidden in both images, the corresponding overall scores were just 32.07% in the Mac reconstruction and 31.71% on the phone.

The peak position error decreased on 109 courses and increased on five. The largest increase was 9 mm. Peak velocity error decreased on 86 and increased on 46. The largest increase was 3.38 m/s on `mac-center-phone-sensor-r-field` with scene 7741363 and noise 3114929. Across 3,369,600 display ticks, the mean per-course 95th percentile anchor error stayed at 44.29 mm. Chest orientation error stayed at 6.96° and scale error at 11.53% by the same measure. Neither version recorded a detached link or a crossing of the rib proxy. The worst planted step stayed at 326 mm. The [motion checks](hatha-v21.21-motion.csv) compare individual transitions in each view. All 77 targeted replays, 10 anatomy views, five still fixtures and nine layouts passed. Both ankle challenge exports were byte-identical to 21.20.

After freezing the solver, the first two big-endian 32-bit words of the SHA-256 digest of `Sources/SharedLimbs.swift` supplied scene 4050290423 and noise 174236390. Nine of 138 scans were rejected in each version. The mean score rose from 76.18% to 76.22%, with 22 courses better and one worse at saved precision. Three peak position errors improved and three worsened. The largest increase was 376 to 445 mm on `mac-720-phone-main26-r-stress`. Missing counts and longest failure durations stayed the same. These are fresh combinations of scene and noise on the same underlying sequence.

The [transfer check](hatha-v21.21-transfer.csv) used six scene and noise pairs with four camera configurations on both sides at 3 and 24 ms exposure leads. The seeds are the first two big-endian 32-bit words of the SHA-256 digest of `mirror-21.21-crop-transfer-i` for decimal i from 0 through 5, with no trailing newline. The same 26 of 96 calibrations failed. The 70 accepted runs gave 131,040 display ticks. Across all courses, the mean within 100 mm rose from 45.08% to 45.25%. In the three wrist windows at 310–355, 1730–1754 and 1796–1849, 29,388 of 48,000 expected samples were available in each version. Errors above 400 mm fell from 417 to 313. Hits within 100 mm barely changed, from 15,964 to 15,965. This test saw intermediate builds during development.

### Remaining failures

Scene 3004156714 with noise 1747848373 reproduces a 1,096 mm wrist error in both versions during the descent from Upward Salute. This is a tall moving body with the phone 105° to the left, pitched 9°. The right wrist estimate is missing for 42 consecutive ticks from 1797 through 1838. The Mac still sees the elbow. At 1838 the Mac elbow projection is only 12 pixels off but its absolute position is 572 mm off. On return at 1839 the Mac wrist is 9 pixels off and 960 mm away in space. At 1844 the wrist is 1,096 mm off in the Mac reconstruction and 983 mm off in the phone reconstruction. The loss starts before a visible wrist can support the new overhead check.

The fresh scene 4050290423 exposed an even larger ankle error on `mac-center-phone-crop-r-field`. At the end of Low Cobra, tick 1344, the knee is hidden and only the Mac supplies the left ankle. The Mac ankle projects within one pixel of its target while sitting 1,690 mm away in 3D. The phone reconstruction misses by 845 pixels and 1,729 mm. Both builds produced identical hip, knee and ankle positions and errors across this entire course. This is an existing depth ambiguity that the wrist changes leave unresolved.

The checker exercises the paired Swift solver with synthetic landmarks, masks and lens data. Camera placements, timing, body proportions and occlusion change, but the underlying sequence repeats. The room coordinates and lens parameters used by the scorer are known. The detector on real video and live comfort remain untested in this round. Rib checks use modeled volumes and bone paths, so a clean collision count cannot exclude every surface overlap.

## Reproduction

Run from the project root. The first three cases differ only in the arm that stays down. The two crop tests guard the return from overhead. The last command checks all three wrist transitions at each phone lead.

```sh
name=mac-1080-phone-main24-r-stress-lead-8
for mode in "" -left-low -right-low; do
    MIRROR_HATHA_NOISE_SEED=7830119 scripts/test-hatha.sh build/tests 5620407 "$name$mode"
done
dir=build/tests/hatha-5620407-noise-7830119
python3 scripts/audit_raises.py "$dir/$name/$name.csv" \
    "$dir/$name-left-low/$name-left-low.csv" "$dir/$name-right-low/$name-right-low.csv"
MIRROR_HATHA_NOISE_SEED=43702161 scripts/test-hatha.sh build/tests 191291093 mac-1080-phone-main24-r-stress
MIRROR_HATHA_NOISE_SEED=671503 scripts/test-hatha.sh build/tests 216513 mac-720-phone-crop-l-field
MIRROR_HATHA_NOISE_SEED=10912367 scripts/test-hatha.sh build/tests 4117315 mac-720-phone-crop-l-field
MIRROR_HATHA_NOISE_SEED=43702161 scripts/test-hatha.sh build/tests 191291093 mac-center-phone-sensor-r-field-lead-26
MIRROR_HATHA_NOISE_SEED=4213858095 scripts/test-hatha.sh build/tests 850315900 mac-720-phone-main24-r-stress
MIRROR_HATHA_NOISE_SEED=174236390 scripts/test-hatha.sh build/tests 4050290423 mac-center-phone-crop-r-field
MIRROR_HATHA_NOISE_SEED=1747848373 scripts/test-hatha.sh build/tests 3004156714 mac-720-phone-crop-l-field-lead-24
python3 scripts/audit-depth-phase.py build/tests/check --occlusion
```
