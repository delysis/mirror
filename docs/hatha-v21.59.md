# Keeping distant people in view when they sit or turn

Mirror 21.59 for macOS recovered the overlay in [14 previously blank images](group-distant-v21.59.csv). In one dim group sequence with 789 distinct images, **the number of frames with nobody covered fell from 24 to 14** at the original cadence. All 789 included at least two people. Everyone had a rig on 246 frames, up from 245. More people still need coverage.

These results compare the same camera-free inputs with [21.58](hatha-v21.58.md). The photographic scenes use Apple's Vision detector on moving cutouts from public fixtures. The 3D tests start with generated observations and measure the result of registration, tracking and rendering separately from image detection. No live camera, recording or personal image was used.

## Why the last rig could vanish

In Pass 24, ticks 2–5, Vision found the shoulders, hips and face, but the person looked to the side. In Single 1, Single 3 and Shadows 3 a near-horizontal thigh also failed the standing test. The [registration code](../Sources/Registration.swift) rejected the entire observation. That matters in a group when only one person has enough visible joints for a fit.

* A seated person's thighs can appear very short. The tracker now checks whether the left-to-right hip vector repeats at the knees and feet, with the pelvis centered under the shoulders.
* A wide stance can have one outward thigh nearly level. The foot must be below that knee and both legs must be observed.
* For that stance or a head turn that fails the usual eye test, a visible ear must support the face position. A side-on torso can also move the eyes sideways. The new path requires a projected pelvis at least 80% as wide as expected for the torso length. Narrower cases keep the existing profile behavior.

The last check came from an independent test. Without it, a person turning into view got stuck facing forward for 13 observations in each of two group sizes. The gate restored all 26 previously adequate orientations. [Regression tests](../Tests/RegistrationChecks.swift) cover both sides, missing and borrowed joints, impossible shins and the oblique control. The old code failed 28 new checks, the intermediate version failed eight, and the release passed 459 checks including the eight image-derived JSON fixtures.

## What reached the screen

The fixed-observation test replayed 1,848 calls. It added 34 fits and lost none. On the 14 target images, the complete session placed the rendered origin within 15.81 px of the expected center. Across all 26 rows including alternative timings, the worst error was 21.54 px. The torso and pelvis started at zero yaw in those rows. These checks establish position. They do not establish the correct 3D angle of the lunge.

| Test and measure | 21.58 | 21.59 |
| --- | ---: | ---: |
| [Dock](group-dock-v21.59.csv), at least one rig in an occupied lane, 3,156 group frames | 3,057 | 3,097 |
| Dock, every occupied lane covered | 978 | 985 |
| Dock, placed within 45 px, 11,268 person appearances | 8,000 | 8,049 |
| [Dock with current support](group-direction-v21.59.csv), at least one close rig above half opacity | 3,037 | 3,077 |
| [Counter](group-night-v21.59.csv), at least one rig, 642 group frames | 604 | 605 |
| Counter, everyone covered | 122 | 122 |
| Counter, sole person covered, 126 frames | 93 | 113 |
| Night, at least one rig, 214 group frames | 208 | 208 |
| Night, sole person covered, 42 frames | 35 | 42 |
| [Seated and moving groups](group-stance-v21.59.csv), at least one fresh rig, 2,016 frames | 1,655 | 1,670 |
| Seated and moving groups, both fresh | 635 | 686 |
| Low chair, fresh rig, 928 solo frames | 252 | 546 |

Dock reuses each image across four replay clocks. Its detector inputs were unchanged. The four clocks gained 49 close placements with no losses, zero ID transfers and 100 ID changes, unchanged. The frontal standing cutout still had 42 close but backward chest estimates. Counter gained one close group placement. After a previously missed entrance, ten more frames showed a fading rig in an empty lane, six above half opacity. None lasted beyond 430 ms.

Across [six additional seeds](group-dock-extra-v21.59.csv), original-cadence frames with any coverage rose from 1,548 to 1,549 of 1,578. Full coverage rose from 497 to 500. Across the other clocks two individual placements disappeared. Rail 102 at tick 13 lost a close fit during jitter. Hide 213 at tick 8 lost a fit already off by 72 px at 48 Hz. Three and two other people respectively retained rigs.

[Continuous motion](group-stance-change-v21.59.csv) includes 480 clips at four frame rates. The 13,920 frames include 4,640 deliberately corrupted frames. On the same person and exposure, 462 fresh fits were gained and none removed. All 90 prior interruptions remained. Three new solo runs ended on exposures that both versions missed. Group losses remained at two with no new jumps or identity transfers. Both input orders gave the same result.

## Hard limits and counterexamples

* The direct tests accepted 1,200 of 1,200 supported lunge charts and none of 19,200 targeted corruptions. The [independent 3D checks](group-admission-v21.59.csv) are less forgiving. Of 39,240 genuine inputs, group registration gained 20 and solo gained 673. Among 117,720 altered charts the gate also admitted 41 more in groups and 426 more in solo. The extra altered charts kept the shoulder and hip centers within 0.10 reference widths and the scale within 20%. They can still contain a borrowed face or limb.
* In [96 more clips](group-floor-v21.59.csv) with a moving distant person and a second person, at least one close rig remained on all 4,272 two-person frames. Both were close in 2,272, with 22 losses after a fit, zero transfers and zero ID changes. A close rig requires an origin within a quarter of the true shoulder width. A missing target can stay missing for the entire 54-frame clip.
* The [exit test](group-exit-v21.59.csv) isolates a remaining failure. A small person stays behind as the larger one leaves. In 12 clips at about 21 px shoulder width, 51 of 120 post-exit frames retained a rig near the departed visitor. With the visitor absent throughout, or with the history reset at departure, the same remaining observations produced no rigs. Increasing only the last person's angular size by 15% restored association in all 120 but still produced no rig. At 65% larger, 112 were correctly placed. The tracker can lose the ID before it loses the old projection. Counting any rendered rig as a success hides this failure.
* [Crossing two cutouts](group-pass-v21.59.csv) gave the same results on 624 pixel-identical inputs in both versions. Both were placed on all 464 separated frames. At least one was close on 145 of 160 overlapping frames. There were two transfers and three ID changes. In the [13 retained session suites](session-v21.59.csv), 103,604 of 103,825 eligible frames had coverage. Everyone retained their own rig in 86,172. The 109 sustained swaps remain. [Replacement](group-relay-v21.59.csv), [similar bodies](group-rivals-v21.59.csv), [occlusion](group-occlusion-v21.59.csv), [arrival](group-arrivals-v21.59.csv), [turns](group-evidence-v21.59.csv) and [profile](group-motion-v21.59.csv) controls retain their prior limitations. Shortening the initial orientation lock helped some reversed entrances but hurt genuine turns, so that experiment is excluded.

## Paired motion

[All 414 course summaries](hatha-v21.59.csv), 14 targeted trials and two joint traces matched 21.58 on the same inputs. Of 414 starts, 388 completed and 26 failed. Across 670,176 scored frames there were 660,192 missing and 711,060 unlocated joint observations. These sets can overlap. No detached links, entries or crossings through the rib proxy, or sockets inside the proxy were recorded in either view. Missing data can hide collisions.

Giving each course equal weight including failed starts, 74.54% were within 100 mm. Rates for local, partner-only and hidden observations were 86.4%, 52.4% and 30.7% for the Mac and 84.0%, 65.0% and 30.9% for the phone. Mean per-course 95th percentiles over completed runs were 136.8 mm in world space, 33.1 px on screen, 11.6% scale error, 6.7° hip, 10.0° shoulder, 7.0° thorax and 17.5 mm step error. Worst joint error reached 1,120.6 mm, velocity error 10,047 mm/s and planted step 307.4 mm.

## Reproduction

The local synthetic report includes the public fixture runners, pose generators, replay scripts, score tables and manifests. The project checks run with the Apple silicon setup in the [README](../README.md).

```bash
./scripts/test.sh --render
./scripts/test-crowd.sh --group
./scripts/test-crowd.sh --turns
./scripts/test-crowd.sh --hidden
./scripts/test-crowd.sh --swaps
./scripts/test-hatha.sh build/tests 215001
./scripts/test-hatha.sh build/tests 215901
./scripts/test-hatha.sh build/tests 968347
```
