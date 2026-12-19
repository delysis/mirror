# Keeping track of people through an overlap

Mirror 21.42 preserves a person's place in a group when their face or one side of their torso disappears. It also handles a profile near the edge of the frame more accurately. The comparisons below use 21.41 (`5e22914`) as the baseline. All tests ran offline.

## When the visible side switches

In the five-person blind crossing at 35 Hz, seed 102, a person disappeared for frames 68–72. On return, the visible shoulder and hip had switched sides. Only the moving nose connected the two sets of measurements. A different person inherited the track, and the run included 63 observations with a new identity.

During group tracking, a hidden torso landmark now moves with the observed torso for matching purposes. Its age still starts at its last detection, with a limit of 700 ms. The nose has less influence when hips are available. The half-second limit for a lost person is unchanged. The tests compare every returned joint, coordinate and confidence with the original input after association. None of the remembered positions goes into the visible pose.

[Group results](crowd-v21.42.csv) count a person once per visible frame. A transfer, replacement ID or missing output counts as an error. A single prolonged swap can account for many errors.

| 1,080 clips per set, 3–5 people | Visible person-frames | Errors, 21.41 → 21.42 | Wrong on return | Wrong primary at end |
| --- | ---: | ---: | ---: | ---: |
| Group | 460,904 | 3,692 → 2,303 | 44 → 24 | 8 → 5 |
| Independent head and arm turns | 432,616 | 14,269 → 3,238 | 265 → 32 | 41 → 4 |
| Turns with faces hidden during crossing | 426,980 | 16,836 → 4,574 | 307 → 59 | 50 → 10 |

The last set withholds eyes and nose for 980 ms on alternate people, with distinct seeds and timing jitter. In its blind course, errors fell from 9,835 to 949. All three sets returned every supplied person in 21.42 with zero replacement IDs. Remaining errors were transfers. Both two-person controls still had 14 errors each, out of 409,126 and 699,925 observations.

**Limits.** Fast turns can still swap people. In the hidden-face set the fast-turn course went from zero to 304 incorrect person-frames. The longest transfer across that set was about 2.14 seconds. A separate reversal and dropout challenge improved from 1,349 to 609 errors overall but priority errors rose from 26 to 51 in 44,352 eligible frames. In a 499,200-observation test of partial detections, transfers increased from 815 to 1,238, with the same 4,612 omissions including 4,602 deliberately insufficient inputs. Similar-looking entrants can still inherit a departed person's track.

Removing each change separately exposed a tradeoff. Keeping the torso offsets was especially helpful when the face vanished, but also accounted for most of the regression on partial detections. Dropping group matching immediately when only one person was detected increased errors on the hidden-face blind course from 949 to 1,516.

| Matching rule | Turning errors | Hidden-face errors | Partial detection transfers |
| --- | ---: | ---: | ---: |
| Previous build | 14,269 | 16,836 | 815 |
| Less weight on nose alone | 11,378 | 14,235 | 816 |
| Retain torso offsets alone | 6,728 | 6,936 | 1,133 |
| Both changes | 3,238 | 4,574 | 1,238 |

## People near the edge

The projected shoulder span of an inward-facing profile can look wide enough to trigger a small, front-facing fit. Mirror now checks lateral position, head direction, hip span and the apparent frontal fit before accepting a wider profile. It also checks both shoulder and hip ordering when passing through profile.

A constant-yaw crossing used 2,096 observations of the first person. The 95th percentile error in orientation relative to the sightline fell from 52.85° to 10.76°, and scale error from 30.85% to 9.29%. Sightline errors above 40° fell from 322 to zero. Across all 87,682 observations in the larger placement replay, 137 overlays were missing and 371 chest centers were off by more than a quarter shoulder span. The previous build had 138 missing and 371 too far away.

A separate two-camera simulation varied distance, head direction, body width, exposure time and camera angle. It scored the two outer people in a group of three, with 5,760 observations per calibration condition. The table gives 95th percentiles from the transforms sent to the renderer.

| Error | 21.41 | 21.42 |
| --- | ---: | ---: |
| Worse of two virtual shoulder endpoints | 26.7 px | 6.1 px |
| Withheld point 115 mm in front of chest | 32.4 px | 20.3 px |
| Scale | 24.6% | 13.0% |
| Angle relative to sightline | 52.4° | 29.7° |
| Angle relative to camera axis | 77.5° | 51.0° |

The group overlay still uses a local orthographic approximation. Withholding camera calibration gave the same results here. The more difficult angle sweep still had a 76° camera-axis error at the 95th percentile. The endpoint test that uses individual joint transforms found 65 missing rigs in 9,216 observations before and zero afterward. Missing elbow and wrist endpoints fell from 212 and 234 to 23 and 44. Some inward-facing poses lost a little precision. A discarded global perspective change displaced a wrist by 81 pixels. The clean reach and profile cases are now permanent checks.

## Paired motion and solo continuity

A first attempt also carried hidden torso geometry through a solo turn. It hurt five paired motion cases. For example, seed 214201 in `mac-720-phone-ultra13-r-stress` fell from 75.07% to 57.52% within 100 mm. The final tracker requires a group observation in the last half second. This covers a brief overlap when only one person remains visible and restores the solo behavior.

[Paired motion summaries](hatha-v21.42.csv) cover two 138-course runs. The before and after CSVs matched byte for byte, as did 14 additional wrist cases and the trace of the largest joint error. The runs scored 224,640 and 217,152 ticks. The mean course scores were 73.98% and 73.04% within 100 mm, counting 8 and 12 rejected courses as zero. All 36 standard device courses linked in each run. No detached bones or tested rib crossings occurred. Collision checks cover approximate shapes.

The remaining worst error was the right knee at frame 581 of seed 9273577, `mac-center-phone-main26-l-field`, coming out of Low cobra into Tabletop. The Mac estimate was only 3 px off but 1,000 mm away in 3D. The phone relied on the partner view and missed by 485 px and 1,035 mm. In a separate stress course a planted foot jumped 337 mm and the peak velocity error reached 10.1 m/s. These failures remain open.

Offline Vision measured two to five people in public test fixtures. Two 108-frame runs with simulated low exposure, blur and grain each kept at least one overlay in all 108 frames and two or more in 104. Both expected centers were within 40 horizontal pixels in 96 frames with continuous tracking and 104 with resets. These counts were unchanged. Real crowded rooms still need live validation.

## Reproduce

Use the Apple silicon setup in the [README](../README.md). The local synthetic reports archive includes the larger diagnostic scripts and their results. The group scores start with projected landmarks and measure association separately from Vision detection.

```sh
scripts/test-crowd.sh
MIRROR_CROWD_EXTENDED=1 scripts/test-crowd.sh
mkdir -p build/comparison
git show 5e22914:Sources/Camera.swift >build/comparison/old-camera.swift
for mode in --group --turns --hidden; do
  scripts/test-crowd.sh "$mode" build/comparison/old-camera.swift
  scripts/test-crowd.sh "$mode"
done
scripts/test.sh --render
scripts/test-hatha.sh build/tests 214201
scripts/test-hatha.sh build/tests 9273577
scripts/test-hatha.sh build/tests 9273577 mac-center-phone-main26-l-field
```
