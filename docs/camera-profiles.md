# Camera profiles for Hatha

[HathaDevices](../Tests/HathaDevices.swift) exercises **delivered framing and cadence** at 1280 × 720. The profiles are synthetic. A hardware name, megapixel count or recording resolution cannot determine the focal length in delivered pixels.

## iPhone rear cameras

[Continuity Camera](https://support.apple.com/en-us/102546) supports one iPhone and one Mac over USB or wireless. Apple specifies iOS 16, macOS Ventura and an iPhone introduced from 2018 onward as minimums. This includes both XS sizes and XR. The [first SE](https://support.apple.com/en-us/108044) dates to 2016 and falls outside that range. [Mirror](../scripts/build.sh) requires Apple silicon and macOS 14 or later. The separate [Mirror Sensor companion](sensors.md) requires iOS 17 or later.

Rows group phones by the rear lenses relevant to Mirror. Millimetres are nominal equivalents. A dash means Apple’s linked specs omit that camera or LiDAR. Where Apple gives no equivalent, test the 24 and 26 mm cases for Main and add the 13 mm case for Ultra Wide as rough comparisons.

| iPhone family | Main | Ultra Wide | LiDAR | Hatha lens cases |
| --- | --- | --- | --- | --- |
| [XR](https://support.apple.com/en-us/111868), [XS](https://support.apple.com/en-us/111881), [XS Max](https://support.apple.com/en-us/111880) | 12 MP Wide, equivalent unspecified | — | — | Main only |
| [SE 2](https://support.apple.com/en-us/111882), [SE 3](https://support.apple.com/en-us/111866) | 12 MP, equivalent unspecified | — | — | Main only |
| [11](https://support.apple.com/en-us/111865), [11 Pro](https://support.apple.com/en-us/111879) and [Pro Max](https://support.apple.com/en-us/111878) | 12 MP Wide, equivalent unspecified | 12 MP, 120° | — | Main and Ultra Wide |
| [12](https://support.apple.com/en-us/111876), [12 mini](https://support.apple.com/en-us/111877), [13](https://support.apple.com/en-us/111872), [13 mini](https://support.apple.com/en-us/111873) | 12 MP, equivalent unspecified | 12 MP, 120° | — | Main and Ultra Wide |
| [12 Pro](https://support.apple.com/en-us/111875), [12 Pro Max](https://support.apple.com/en-us/111874), [13 Pro](https://support.apple.com/en-us/111871), [13 Pro Max](https://support.apple.com/en-us/111870) | 12 MP Wide, equivalent unspecified | 12 MP, 120° | Yes | Main and Ultra Wide |
| [14](https://support.apple.com/en-us/111850), [14 Plus](https://support.apple.com/en-us/111854) | 12 MP, 26 mm | 12 MP, 13 mm | — | 26 and 13 |
| [15](https://support.apple.com/en-us/111831), [15 Plus](https://support.apple.com/en-us/111830), [16](https://support.apple.com/en-us/121029), [16 Plus](https://support.apple.com/en-us/121030) | 48 MP, 26 mm | 12 MP, 13 mm | — | 26 and 13 |
| [16e](https://support.apple.com/en-us/122208), [17e](https://support.apple.com/en-us/126470), [Air](https://support.apple.com/en-us/125092) | 48 MP, 26 mm | — | — | 26 |
| [17](https://support.apple.com/en-us/125089), [Duo](https://support.apple.com/en-us/148588) | 48 MP, 26 mm | 48 MP, 13 mm | — | 26 and 13 |
| [14 Pro](https://support.apple.com/en-us/111849), [14 Pro Max](https://support.apple.com/en-us/111846), [15 Pro](https://support.apple.com/en-us/111829), [15 Pro Max](https://support.apple.com/en-us/111828) | 48 MP, 24 mm | 12 MP, 13 mm | Yes | 24 and 13 |
| [16 Pro](https://support.apple.com/en-us/121031), [16 Pro Max](https://support.apple.com/en-us/121032), [17 Pro](https://support.apple.com/en-us/125090), [17 Pro Max](https://support.apple.com/en-us/125091), [18 Pro](https://support.apple.com/en-us/148590), [18 Pro Max](https://support.apple.com/en-us/148591) | 48 MP, 24 mm | 48 MP, 13 mm | Yes | 24 and 13 |

[Apple’s model index](https://support.apple.com/en-us/108044) lists the 18 Pro pair and Duo. No separate base 18 profile was verified. The table omits telephoto and selfie cameras. [Apple’s Continuity controls](https://support.apple.com/en-us/111102) describe Main and Ultra Wide choices where available. A 2× option in the Camera app does not establish a corresponding webcam stream. LiDAR indicates hardware only. Mirror receives depth through the companion when ARKit supplies it.

## Apple silicon laptop cameras

The same three simulated Mac framings can exercise any row. The labels below indicate test starting points. Apple’s specifications give no calibrated horizontal field for the image Mirror receives.

| MacBook family | Built-in camera | Starting profile |
| --- | --- | --- |
| [Air M1](https://support.apple.com/en-us/111883) and 13-inch Pro [M1](https://support.apple.com/en-us/111893), [M2](https://support.apple.com/en-us/111869) | 720p FaceTime HD | `mac-720` |
| Air [M2 13-inch](https://support.apple.com/en-us/111867), [M2 15-inch](https://support.apple.com/en-us/111346), [M3 13-inch](https://support.apple.com/en-us/118551), [M3 15-inch](https://support.apple.com/en-us/118552) and [Neo A18 Pro](https://www.apple.com/macbook-neo/specs/) | 1080p FaceTime HD | `mac-1080` |
| 14- and 16-inch Pro, [M1 Pro/Max](https://support.apple.com/en-us/111902), [M2 Pro/Max](https://support.apple.com/en-us/111340), [M3](https://support.apple.com/en-us/117735) and [M3 Pro/Max](https://support.apple.com/en-us/117736) | 1080p FaceTime HD | `mac-1080` |
| 13- and 15-inch Air, [M4](https://support.apple.com/en-us/122209) and [M5](https://support.apple.com/en-us/126320) | 12 MP Center Stage, 1080p recording | `mac-center` |
| 14- and 16-inch Pro, [M4](https://support.apple.com/en-us/121552), [M4 Pro/Max](https://support.apple.com/en-us/121553), [M5](https://support.apple.com/en-us/125405), [M5 Pro/Max](https://support.apple.com/en-us/126318) including [PROLED XDR](https://support.apple.com/en-us/148301), and [14-inch M6](https://support.apple.com/en-us/148300) | 12 MP Center Stage, 1080p recording | `mac-center` |

## Simulation inputs

| Profile | Horizontal focal length in px | Horizontal field | Samples/s | Basis |
| --- | ---: | ---: | ---: | --- |
| `mac-720` | 1108.5 | 60° | 30 | Narrow stress case |
| `mac-1080` | 910 | 70.2° | 30 | Existing Hatha reference |
| `mac-center` | 640 | 90° | 30 | Wide stress case |
| `phone-main26` | 924.4 | 69.4° | 30 | 26 mm equivalent |
| `phone-main24` | 853.3 | 73.7° | 30 | 24 mm equivalent |
| `phone-ultra13` | 462.2 | 108.3° | 30 | 13 mm equivalent |
| `phone-crop` | 1155.6 | 58.0° | 30 | Keep the middle 80% of the 26 mm view |
| `phone-sensor` | 853.3 | 73.7° | 15 | 24 mm estimate at the companion timer limit |
| `phone-sensor26` | 924.4 | 69.4° | 15 | 26 mm estimate at the companion timer limit |

The narrow and wide cases bracket the original 910 px test by changing the visible width at fixed range by −18% and +42%. For the phone lens estimates we assume a 36 mm reference width and retain its horizontal extent during the 16:9 crop. Then `fx = 1280 × equivalent_mm / 36` and `horizontal_field = 2 × atan(640 / fx)`. Apple's 120° Ultra Wide listing does not specify a delivered horizontal angle. Distortion correction, stabilization, aspect conversion and framing can change the result.

## Capture behavior

- [MirrorCamera](../Sources/Camera.swift) selects the built-in wide camera and the [Continuity rear camera](https://developer.apple.com/documentation/avfoundation/supporting-continuity-camera-in-your-macos-app) separately. It requests 720p when available, disables mirroring when supported and drops late frames. It does not force 30 fps. Compare host-converted presentation timestamps. Measure skipped frames and jitter separately.
- [Center Stage](https://support.apple.com/en-us/111102) can reframe during motion. Apple lists iPhone 11 and later for this feature, excluding SE models. Use fixed landscape framing for a baseline. [Portrait placement narrows the field](https://developer.apple.com/videos/play/wwdc2022/10018/). Both fixed and moving crops are simulated. The moving cases vary magnification and image center without modeling Apple's control algorithm. [Desk View](https://developer.apple.com/videos/play/wwdc2022/10018/) remaps the image and is outside this model.
- The macOS 27 SDK marks the AVFoundation properties for [matrix delivery](https://developer.apple.com/documentation/avfoundation/avcaptureconnection/iscameraintrinsicmatrixdeliverysupported) and [format field of view](https://developer.apple.com/documentation/avfoundation/avcapturedevice/format/videofieldofview) unavailable on macOS. Mirror checks each [Core Media matrix attachment](https://developer.apple.com/documentation/coremedia/kcmsamplebufferattachmentkey_cameraintrinsicmatrix) when present. Otherwise a validated [Vision projection](../Sources/Spatial.swift) can supply an estimate for up to 320 ms. Missing evidence leaves optics unset. The estimate describes Vision's projection and can differ from the physical lens.
- [Mirror Sensor](../Companion/Capture.swift) polls at up to 15 Hz, scales the longer edge to at most 960 px, and sends [ARKit intrinsics](https://developer.apple.com/documentation/arkit/arcamera/intrinsics) in those pixels even when JPEG is off. The app requests [scene depth](https://developer.apple.com/documentation/arkit/arconfiguration/framesemantics-swift.struct/scenedepth) only after a [runtime support check](https://developer.apple.com/documentation/arkit/arconfiguration/supportsframesemantics%28_%3A%29). A frame without depth still carries 2D observations. Both synthetic 15 Hz cases test geometry and cadence only. Neither supplies simulated LiDAR measurements.
