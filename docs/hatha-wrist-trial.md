# Wrist timing experiment after Mirror 21.18

We kept the 21.18 solver in the app. The experiment reduced the worst error in four targeted replays, but it increased the peak wrist error by up to 1.02 m in three other Half Lift replays.

In 21.18 an extended arm could carry its previous direction after a wrist pair failed triangulation. This helped when both wrists stayed put and noise moved one across the vertical tolerance. It also let a stale wrist preserve a straight arm through a change in direction. In the 15 Hz sensor replay of Chair, the phone still labelled the wrist as local at tick 1746. Its true depth was about zero in world coordinates, but the estimate was 847 mm away along that axis.

The experimental fallback required exposures no more than 20 ms apart. It checked a loose intersection of the wrist rays against the endpoint predicted from the last forearm and current elbow. Both the vertical tolerance and allowed distance to that prediction are 80% of the forearm length. This is a consistency check only. It never uses the loose intersection to place the wrist. The calibrated wrist solution, the elbow ray and the usual monocular path retain their existing roles.

[Motion windows](hatha-wrist-trial-motion.csv) show both views separately. [Phone timing](hatha-wrist-trial-timing.csv) repeats ten windows with 33 exposure leads each. The table gives peak 3D errors in millimeters over both views, first at the default 8 ms lead and then over all leads. Each row uses the same pose sequence, body, camera pair and noise in both versions. The table shows the largest error among available estimates. At the default timing, the occlusion trial is missing seven positions per view in both versions. The other listed wrist windows are complete.

| Replay | Ticks | 8 ms, 21.18 → Trial | 0–32 ms, 21.18 → Trial |
| --- | --- | ---: | ---: |
| Chair, 15 Hz sensor | 1734–1754 | 937 → 341 | 947 → 349 |
| Ultra-wide on the left | 1830–1848 | 773 → 375 | 808 → 425 |
| 15 Hz sensor, occlusion | 1523–1542 | 404 → 175 | 404 → 358 |
| 15 Hz sensor, return | 1580–1590 | 481 → 390 | 486 → 392 |
| Chair, noisy wrist height | 327–338 | 49 → 49 | 67 → 67 |
| Half Lift, main | 336–356 | 199 → 199 | 785 → 797 |
| Half Lift, ultra-wide | 336–356 | 161 → 161 | 590 → 590 |
| Downward Dog | 1560–1586 | 88 → 88 | 90 → 90 |

The 15 Hz Chair course improved its worst error across exposure timings from 947 to 349 mm. This includes 42 improvements and 24 regressions across the 66 individual timings and views. All 66 improved in the left ultra-wide case. The main-camera Half Lift is still sensitive to timing. Its highest wrist error rose from 785 to 797 mm and peak velocity error grew from 4.52 to 5.98 m/s. Chair with noisy wrist height retained its 67 mm peak. The Tabletop ankle windows were unchanged.

At the default timing of the 720p sensor occlusion replay, both versions lacked a left wrist estimate for ticks 1523–1529, even with recent observations of the wrist. The elbow was hidden. The motion and timing tables count the full interval. The regression check requires the wrist to be present in both views from the return at tick 1530 and limits position and velocity through tick 1542.

The reach benchmark scored 321,408 wrist samples and the gap benchmark scored 107,136. World accuracy moved from 68.893% to 68.867% on reach and 66.847% to 66.862% on gaps. Steps over 100 mm rose from 3,297 to 3,337 on reach and fell from 629 to 621 on gaps. In the first 250 ms of recovery they fell from 258 to 254. The two ankle challenge logs matched the 21.18 results byte for byte.

On 23 matched full traces, the same 80,286 world positions were unavailable in aggregate. Backward limb directions fell from 251 to 221 camera and joint ticks. Bilateral reversals stayed at 74. Peak excess travel over 200 ms fell from 721 to 697 mm and the largest change in velocity error fell from 11.74 to 10.83 m/s. The continuous score across 552 tracks slipped from 0.62062 to 0.62047. For both versions, the longest reach reversal lasted 1.4 s.

The [matrix](hatha-wrist-trial.csv) includes 2,070 courses in 15 sets per version. It repeats the 13 previous sets and the separate check at 4117315 / 10912367. The last set uses previously unevaluated scene and noise seeds 7741363 / 3114929. Each build rejected 120 scans, scored as misses, and produced 3,369,600 frames.

| Measure | 21.18 | Trial |
| --- | ---: | ---: |
| Mean share of joints within 100 mm across all courses | 74.883% | 74.864% |
| Device profiles within 100 mm | 98.772% | 98.772% |
| Stress within 100 mm | 62.960% | 62.927% |
| Field calibration within 100 mm | 47.803% | 47.763% |
| Absent joints | 3,307,322 | 3,307,228 |
| Missing world positions | 3,691,448 | 3,691,354 |
| Worst joint error | 1,104 mm | 1,130 mm |
| Mean of peak joint errors | 424.5 mm | 427.4 mm |
| Mean 95th percentile chest orientation error | 6.96° | 6.96° |
| Mean 95th percentile scale error | 11.53% | 11.53% |
| Peak planted step | 326 mm | 326 mm |
| Peak velocity error | 13.44 m/s | 13.44 m/s |
| Mean longest failure | 15.29 s | 15.29 s |

**Decision** — Keep 21.18. World accuracy rose in 167 courses and fell in 297. Peak joint error fell in 58 and rose in 44. The worst three increases were all at tick 353 of Half Lift. Examining ticks 342–360 in both views, all three wrist tracks were present throughout. Each error grew despite the uninterrupted track.

| Scene and noise seeds | Course | Wrist | 21.18 peak | Trial peak |
| --- | --- | --- | ---: | ---: |
| 216513 / 671503 | mac-1080-phone-sensor-l-stress | Right | 110 mm | 1,130 mm |
| 216513 / 671503 | mac-1080-phone-sensor-l-field | Right | 116 mm | 1,129 mm |
| 217356 / 851287 | mac-center-phone-sensor26-r-stress | Left | 184 mm | 950 mm |

The three windows now have regression checks on both position and velocity. Keep these alongside the problematic Chair reach. A check that rejects older observations has to account for real wrist motion between the two exposures. The new seed set also showed a small decline in world accuracy, from 73.26% to 73.25%. The comparison is synthetic and starts with detected landmarks. No live recording was used to score it.

## Reproduce the failure windows

```sh
MIRROR_HATHA_NOISE_SEED=671503 scripts/test-hatha.sh build/tests 216513 mac-1080-phone-sensor-l-stress
MIRROR_HATHA_NOISE_SEED=671503 scripts/test-hatha.sh build/tests 216513 mac-1080-phone-sensor-l-field
MIRROR_HATHA_NOISE_SEED=851287 scripts/test-hatha.sh build/tests 217356 mac-center-phone-sensor26-r-stress
```

The following commands reproduce the four initial target motions and the extra matrix set. The trial patch and additional timing script are in the local experiment archive. Run the single-course checks below or use the timing harness in `checks/phone.py` in that archive with `build/tests/check --reversal` to collect all six additional windows. The four earlier timing windows remain in `scripts/audit-depth-phase.py --reversal`.

```sh
env -u MIRROR_HATHA_NOISE_SEED scripts/test-hatha.sh build/tests 217019 mac-center-phone-sensor-r-field
MIRROR_HATHA_NOISE_SEED=984251 scripts/test-hatha.sh build/tests 217912 mac-center-phone-ultra13-l-stress
MIRROR_HATHA_NOISE_SEED=394529 scripts/test-hatha.sh build/tests 219203 mac-720-phone-sensor26-r-field
MIRROR_HATHA_NOISE_SEED=482671 scripts/test-hatha.sh build/tests 218306 mac-720-phone-sensor-r-field
MIRROR_HATHA_NOISE_SEED=3114929 scripts/test-hatha.sh build/tests 7741363
```
