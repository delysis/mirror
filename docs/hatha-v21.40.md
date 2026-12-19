# Mirror 21.40 · Following people through a crossing

Mirror uses the landmarks it can see on both frames to predict where each person will be. When two people cross and both were visible at the same time, it compares the two possible assignments. A person coming back from behind someone has less weight than a fresh observation. Only the assignment uses this prediction. Each body solver still receives the original measurements.

The old tracker could treat a shoulder disappearing as an abrupt change in body size. That could give even a lone person a new ID, erase their pose history and split the two-camera solution. A blank frame could also have the opposite effect, leaving the outgoing person's pose attached to the next person. The session now remembers the last measured ID through short gaps. A guest taking the lead keeps their own recent motion history, including when one shoulder is hidden.

## Crossings and handoffs

[Course results](crowd-v21.40.csv) count one observation per visible person per frame. A transfer assigns somebody else's ID. A fragment creates a new ID for the same person. Missing outputs are counted separately. Each clip starts with an empty tracker. A known trajectory drives an unlabeled landmark stream with alternating input order. The scorer recovers identities from the source coordinates after association. There are no camera images in this test.

| Projected scenes | Observations | Incorrect ID, 21.39 → 21.40 | Wrong primary | Wrong reappearance |
| --- | ---: | ---: | ---: | ---: |
| 1,792 clips | 409,126 | 29,287 → 14 | 11,070 → 7 | 11 → 0 of 512 |
| 3,584 additional clips | 699,925 | 52,810 → 14 | 20,749 → 7 | 7 → 0 of 1,024 |

Both versions returned all detections here. All 28 remaining errors involved noisy, cropped torsos. The longest incorrect assignment was 90 ms. The second set changes frame rates and seeds. Both sets informed the choice of motion filter. They measure repeatability on these inputs, with no assurance of equivalent accuracy in live video.

A separate 8,000-clip challenge included a disappearing person slowing, turning back or walking past another. In 911,920 visible observations, transfers fell from 2,627 to 295 and fragments from 3,130 to 2,188. At the end of each clip, 186 of 16,000 identities still differed from the starting IDs, down from 301. An abrupt reversal behind another person remains ambiguous.

## Dim scenes through Vision

A separate [image replay](vision-v21.40.csv) exercised the actual Vision detector and both generations of the session. Two copies of the public `male_full_height_hands.jpg` fixture moved inward over 12 frames. A third appeared halfway off-screen for four frames. The nine combinations used exposure offsets of −2.5, −4 and −5.5 stops, a warm color cast, and three levels of horizontal blur and seeded brightness noise. No live cameras were involved.

| Session reset between clips | 21.39 | 21.40 |
| --- | ---: | ---: |
| At least one skeleton | 107 / 108 | 108 / 108 |
| Both main skeletons within 40 px horizontally of the fixture centers | 104 / 108 | 104 / 108 |
| A third skeleton while the edge figure was present | 0 / 36 | 25 / 36 |

At the darkest, noisiest setting, frame 10 still had one detectable participant. Promoting that person used to discard the only useful motion history. The new rig landed at x = 362 px, two pixels from the observed shoulder midpoint. Keeping the session running while restarting the detector between clips produced the same skeleton counts but only 96 frames with both centers inside tolerance for each version. The sudden cut between clips accounts for the eight additional misses. Counts alone cannot certify correct identity or pose. The images share one body and do not reproduce real bar lighting, movement or crowd density.

## Independent views

Two cameras can each see one person and still be looking at different people. During a group interruption Mirror saves the most recent linked pair of local IDs. It requires both to match continuously for half a second before resuming fusion. A mismatch starts the wait again. Without a trusted pair, the views stay independent until a fresh paired scan. No cross-camera comparison of numeric IDs or biometric recognition is involved.

The combined renderer checks both phone positions, departures after 0, 1, 2, 5 and 9 blank frames, a remaining person with a missing shoulder, brief returns of the original pair during a switch, profile orientation, scan cancellation and deliberate relinking. An independent replay caught a single apparently clean frame unlocking fusion. That observation led to the continuous match requirement.

## What changed in single-person motion

The paired benchmark previously bypassed the camera's ID assignment. Both sides of this comparison run the same updated replay, with separate trackers in front of the Mac and phone sessions. The control runs the 21.39 product at `ac414fd` with just the new `Tests/HathaReplay.swift`. The new product also reproduced every summary row from the original benchmark that bypassed association, including the five [wrist cases and nine timing tests](hatha-v21.38.md).

[Per-trial measurements](hatha-v21.40.csv) retain rejected scans and both views. The world score gives each trial equal weight and counts each rejection as zero. Missing counts are joint observations across both views. A missing world position can also reflect loss of the body anchor.

| Run seed | Accepted of 138 | Within 100 mm | Missing | No world position | Arm segments crossing the rib estimate, Mac / phone |
| --- | ---: | ---: | ---: | ---: | ---: |
| 214001 | 131 | 74.39% → 74.74% | 271,164 → 247,045 | 298,323 → 272,216 | 8 / 48 → 0 / 0 |
| 8038773 | 127 | 74.43% → 74.98% | 236,954 → 202,798 | 250,282 → 213,492 | 116 / 29 → 0 / 0 |

Across 445,536 scored ticks, 28 trials improved in world hit rate and 248 stayed the same. Neither build detached a drawn link. The rib check compares arm centerlines to an ellipsoid and can miss surface overlap.

In `mac-center-phone-main24-r-stress` at seed 214001, the simulated broad subject changed IDs during a fold. The largest 3D error fell from 701 to 421 mm. Scale error at the 95th percentile changed only slightly, from 25.17% to 24.95%. The following per-view percentiles use the floor of 0.95 times the last available index. Peaks and percentiles exclude missing estimates.

| Measurement | Mac, before → after | Phone, before → after |
| --- | ---: | ---: |
| Missing joints | 2,161 → 105 | 2,226 → 105 |
| World error p95 (mm) | 224 → 219 | 219 → 218 |
| Pixel error p95 | 15.86 → 18.91 | 27.32 → 27.46 |
| Chest direction error p95 (degrees) | 7.71 → 7.71 | 7.49 → 7.55 |
| Peak change in error (mm) | 369 → 199 | 200 → 200 |
| Peak velocity error (m/s) | 11.02 → 6.09 | 6.13 → 6.13 |
| Longest failure (seconds) | 26.20 → 15.23 | 28.10 → 28.10 |

Coverage improved while some image errors grew. The long phone ankle failure and scale drift still need work. Neither the old nor the new view should be treated as ground truth.

## Reproduce

Run from the project root with the Apple silicon setup in the [README](../README.md). The first two commands run just the association regression gates. Passing a path to a different Camera.swift prints comparison scores without applying the new thresholds.

```sh
scripts/test-crowd.sh
MIRROR_CROWD_EXTENDED=1 scripts/test-crowd.sh
git show ac414fd:Sources/Camera.swift > build/old-camera.swift
scripts/test-crowd.sh build/old-camera.swift
MIRROR_CROWD_EXTENDED=1 scripts/test-crowd.sh build/old-camera.swift
scripts/test-render.sh
scripts/test-hatha.sh build/tests 214001
scripts/test-hatha.sh build/tests 8038773
scripts/test-hatha.sh build/tests 214001 mac-center-phone-main24-r-stress
```
