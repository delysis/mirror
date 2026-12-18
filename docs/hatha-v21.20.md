# Mirror 21.20 • Wrist depth after an occlusion

A wrist can pass an image check in the Mac view while sitting on the wrong side of the elbow in depth. The clearest example here was Chair. With one elbow hidden, the previous reach direction won even after the returning phone wrist strongly contradicted it. The forearm pointed more than 90° away from its known direction on 15 of 31 updates in each view. That count fell to zero.

The [previous experiment](hatha-wrist-trial.md) tried a strict time cutoff and an absolute distance test. It rejected good estimates during Crescent and sent a wrist a meter off course during Half Lift. A phone update can arrive 25 ms after the last Mac frame even when it leads the next one by only 8 ms.

The new check compares two possible wrist targets against the ray in the camera that lost the elbow. One target carries the preceding forearm direction to the current elbow and uses the connected camera's wrist ray. The other is the existing local fit. Lens or pose error can make both miss. Mirror keeps the transported estimate unless the local fit is closer to the other ray by more than a quarter forearm length. This margin is empirical. The ray can veto a depth choice without supplying a new wrist position. The normal paired solve, the one-wrist path and the final joint constraints are unchanged.

## Known failures

These are the largest absolute wrist errors in millimeters across both views at the usual 8 ms lead. Each window includes the transition. [Display ticks](hatha-v21.20-motion.csv) and [individual camera updates](hatha-v21.20-updates.csv) are scored separately.

| Motion and frames | 21.18 | 21.20 | Peak change of position error between camera updates, mm |
| --- | ---: | ---: | ---: |
| Chair 1734–1754 | 937 | 339 | 242 → 164 |
| Left ultra-wide 1830–1848 | 773 | 375 | 197 → 108 |
| Occlusion 1523–1542 | 404 | 175 | 310 → 87 |
| Wrist return 1580–1590 | 481 | 380 | 346 → 233 |

Both versions missed frames 1523–1529 in both views. Position peaks use available estimates. The full score counts missing joints as misses. The camera-update check for this case begins when the wrist returns at 1530. The three earlier Half Lift failures remained at 110, 116 and 184 mm. The checks now also cover the earlier depth choices at 118–132 and 219–233. All seven cases check both views, including updates between display ticks. At those updates the ultra-wide case still had a backwards upper arm 12 times on the Mac and nine on the phone, down from 25 and 22.

The [timing sweep](hatha-v21.20-timing.csv) covers 33 leads from 0 through 32 ms. Chair's worst wrist error fell from 947 to 349 mm and the ultra-wide error from 808 to 425 mm. A separate main-camera Half Lift worsened from 785 to 797 mm and its peak velocity error rose from 4.52 to 5.98 m/s. The ankle timing and point checks stayed unchanged.

## Broader results

The [matrix](hatha-v21.20.csv) repeats the same 2,070 courses for both versions, including the last two seed sets from the [earlier trial](hatha-wrist-trial.md). Each version produced 3,369,600 display frames. Each course gets equal weight and the 120 rejected scans count as zero. Geometry summaries exclude rejected scans. The synthetic inputs begin at detected joints and silhouettes. These results do not measure a live detector.

| Measure | 21.18 | 21.20 |
| --- | ---: | ---: |
| Mean share of joints within 100 mm in world space | 74.883% | 74.892% |
| Mean peak joint error per completed course | 424.49 mm | 422.38 mm |
| Worst joint error | 1,104 mm | 1,104 mm |
| Mean peak velocity error per completed course | 4.438 m/s | 4.415 m/s |
| Mean 95th percentile chest orientation error | 6.96° | 6.96° |
| Mean 95th percentile scale error | 11.53% | 11.53% |
| Mean 95th percentile shoulder midpoint error | 44.29 mm | 44.29 mm |
| Missing joints | 3,307,322 | 3,307,322 |
| Unavailable world positions | 3,691,448 | 3,691,448 |

Accuracy improved in 251 courses and fell in 41 at the saved precision. Peak error fell in 48 and rose in two, one by less than 0.001 mm. The larger increase was 448 to 490 mm in scene 3121709, `mac-center-phone-sensor26-r-field`. Peak velocity error fell in 85 courses and rose in 23. The largest increase was 5.67 to 8.63 m/s in scene 217912 with noise 984251, `mac-720-phone-sensor26-r-field`. At tick 784, that faster correction reduced phone-view wrist error from 287 to 66 mm. A separate phone wrist lost a hit at 1076 in scene 211258 with noise 639205, `mac-center-phone-sensor26-r-field`, increasing the longest continuous miss from 13.90 to 15.67 s. Mean error for that wrist over ticks 995–1485 stayed near 178 mm.

The chest and hip orientation metrics, projected scale and planted foot peaks were unchanged. Neither build detached a joint or put an arm centerline through the fitted rib ellipsoid. That collision test cannot establish clearance from the mesh. The worst miss was still the tall body's left ankle at frame 561 in scene 4117315 with noise 10912367, `mac-center-phone-sensor-r-field`.

For 26 paired traces with identical truth, optics and support labels, reversed reaches fell from 251 to 219 joint and view samples. Bilateral reversals stayed at 74. The worst excess travel over 200 ms fell from 721 to 697 mm. Both versions still had 83,750 unavailable positions across the 624 tracks. On the separate reach benchmark, jumps over 100 mm rose from 3,297 to 3,313 across 321,408 wrist samples. On the gap benchmark they fell from 629 to 625 across 107,136 samples. These tradeoffs and the persistent errors below limit the result to improving one type of wrist reacquisition.

## Did the wrists cross the body?

The [independent challenge](hatha-v21.20-crossing.csv) used two more scene and noise pairs, both phone sides, three Mac profiles and five timing offsets. It focused on Chair, Half Lift and Forward Fold. Of 132 cases, 120 used a 15 Hz phone feed. The same underlying movements recur. The baseline failures were known during development, so the independent check below uses a separate seed chosen after the solver was frozen.

In these poses the true hands stayed more than 100 mm to their own side of the shoulder midpoint. The scorer counts a false crossing when a fitted wrist is more than 50 mm past the fitted midpoint along **both** the true and estimated shoulder directions. Missing wrists or shoulders cannot earn a correct crossing decision. The general scorer can also flag a missed intentional cross. It ignores movements close to the midline. This diagnostic never constrains a live arm.

Across 278,784 expected wrist samples, four rejected scans and all missing wrists counted as misses. Each build located 230,628 samples. The count within 100 mm rose from 131,755 to 131,913. Errors above 400 mm fell from 1,591 to 1,469, and reversed shoulder-to-wrist directions fell from 161 to 145. False crossings stayed at 226. An independent count using the room X axis in these straight-on poses agreed with the new scorer on each side and view. Both versions still had a 1,042 mm miss in Chair and a 1,024 mm miss in Half Lift. One camera had already lost the arm and the upper arm was on the wrong depth branch. A check that requires two wrist rays cannot resolve those frames.

For a check after freezing the solver, the first two 32-bit words from the SHA-256 digest of `git rev-parse HEAD` at f399240, including its trailing newline, supplied scene 997393452 and noise 25516135. This added 138 courses with nine rejected scans. World accuracy rose from 74.706% to 74.718%. Fifteen courses improved and none declined at the saved precision. Peak velocity error improved in seven and worsened in two. The worst position error stayed at 1,089 mm. These are new camera and noise combinations on the same motion sequence.

The signed build passed ten anatomy views, five still fixtures and nine layouts. All 68 targeted replays passed. After adding checks between Mac frames, a clean checker build reproduced all 68 summaries and joint traces byte for byte, along with all 396 timing records from `--carry`.

## Reproduction

Use the project root and the synthetic checker. The first command builds it as needed. The two timing modes cover the six carry windows and four earlier reversal windows. The last command scores both wrists in a known false crossing.

```sh
env -u MIRROR_HATHA_NOISE_SEED scripts/test-hatha.sh build/tests 217019 mac-center-phone-sensor-r-field
MIRROR_HATHA_NOISE_SEED=984251 scripts/test-hatha.sh build/tests 217912 mac-center-phone-ultra13-l-stress
MIRROR_HATHA_NOISE_SEED=394529 scripts/test-hatha.sh build/tests 219203 mac-720-phone-sensor26-r-field
MIRROR_HATHA_NOISE_SEED=482671 scripts/test-hatha.sh build/tests 218306 mac-720-phone-sensor-r-field
MIRROR_HATHA_NOISE_SEED=25516135 scripts/test-hatha.sh build/tests 997393452
python3 scripts/audit-depth-phase.py build/tests/check --carry
python3 scripts/audit-depth-phase.py build/tests/check --reversal
case_name=mac-1080-phone-main24-r-stress-lead-8
MIRROR_HATHA_NOISE_SEED=7830119 scripts/test-hatha.sh build/tests 5620407 "$case_name"
python3 scripts/audit_motion.py --crossings --start 337 --end 360 "build/tests/hatha-5620407-noise-7830119/$case_name/$case_name.csv"
```
