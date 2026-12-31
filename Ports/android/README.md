# Transparency Mirror for Android

This standalone APK runs offline from Android 8.0. Kotlin owns the native Activity, gestures, study catalog, lesson navigation, narration, camera lifecycle and controls. The Java Camera2, MoveNet and OpenGL ES 3 backend renders the same indexed anatomy used on the Mac. No account is required.

## Study without a camera

Tap **Study** for the guided tour of 24 locations. Study stops capture if the camera is on. Leaving Study keeps the camera off. The written cues are self-paced. **Locate** shows the structure in its neighborhood, **Inhabit** moves closer, and **Integrate** widens the view. The arrows step through all 72 prompts. **Tour** starts again from the heel.

**Library** searches 1,136 targets, including bones, muscles and 101 joint neighborhoods. Filter by region or search words together, such as `right psoas`. Tap a match to open that location with its own three prompts. Arrows then continue through the library. The joint marker identifies the approximate center on the reference body. It makes no claim about a person's measured joint position.

Each location opens at its own teaching angle. Choose **Front**, **Left**, **Back**, **Right**, **Above** or **Below** along the angle row. Choose **Spin** to orbit or **Pan** to move the view with one finger. Your angle carries through all three prompts for that location. Pinch to zoom, pan with two fingers and double tap to recenter in **Front**. **Solo** hides neighboring structures. Close with **×**.

The study index comes from `Resources/Focus.tsv`. Selection draws the referenced index runs from `mesh.bin` in gold over a muted neighborhood, with separate depth for the selection. A spherical falloff limits joint highlights to the ends of the participating bones. Orbit, scale and the joint marker share a pivot in atlas millimetres.

## Build and install

Use JDK 21, Python 3.9 or later, and an Android SDK with platform 35 and build tools 36.1.0. Set `JAVA_HOME` and `ANDROID_HOME` to the JDK home and SDK directory. On macOS or Linux, from the repository root run

```sh
cd Ports/android
./build.sh
"$ANDROID_HOME/platform-tools/adb" install -r build/TransparencyMirror-debug.apk
```

The app requires Android 8.0 (API 26) or later and OpenGL ES 3. Devices can install the APK directly through the system package installer. The package is `org.unlatching.mirror`. The build creates a **debug signing key** in the ignored build directory. Retain that key for subsequent local updates. Production distribution needs its own signing configuration.

The build downloads the official Kotlin 2.2.21 compiler, two pinned LiteRT archives and the MoveNet model into `build/deps` and verifies each SHA-256. Only the Kotlin standard library enters the APK from the compiler bundle. Subsequent builds reuse them. The build reads the atlas, anatomical credits, score and audio from the repository. Override `MIRROR_ROOT` only when building outside this checkout. `AAPT2` and `ZIPALIGN` optionally select standalone copies of those SDK tools.

## Use

- The atlas opens in **Whole** with room above the head and below the feet. **Spin** and **Pan** change the one-finger drag. Pinch to zoom, move two fingers to pan, double tap to reset, or use the reset arrow. Swipe across the lower row for the other views. The opacity slider changes the blend. **Scan** isolates a moving anatomical slice.
- The mint **Mirror** frame marks a reflected view. **Back** shows the body from behind with the anatomical left on your left. In the atlas and Study the frame clears at profile and stays off through the rear half of the orbit.
- **Start** requests camera access. Keep both shoulders and hips visible when turning. The front camera switches to a direct view when the app recognizes your back. If the device only has a rear camera, that camera always shows a direct view. **Stop** and leaving the foreground both end capture. Frames are kept in memory. The APK requests only camera access.
- **Practice** opens the chapter menu. The arrows move among cues in a chapter. The player stops at its end. **Planes** drives the depth, height, lateral and rotating slices from cue timing. **Opening** lights the column and the broad crown fan. The glow is animated and independent of measured heart rate.

## Scope

The atlas has 1,423,273 vertices in 175 groups and 2,839,850 triangles. The viewer uses the full geometry. The live Android fit runs [MoveNet SinglePose Lightning](https://www.kaggle.com/models/google/movenet/tfLite/singlepose-lightning-tflite-float16/1) through [LiteRT](https://ai.google.dev/edge/litert/android/java) on the device. Input and output use the [17-keypoint model format](https://www.tensorflow.org/hub/tutorials/movenet). Both components are distributed under Apache 2.0. The app's info button includes credits and licenses.

Tracking uses a **single camera**. The fitted atlas follows shoulders, the hip midpoint, eyes, elbows, wrists, knees and ankles. Wrist and ankle transforms carry the fingers and toes. Shoulder and hip labels must agree for three consecutive frames to switch sides during a turn. Ambiguous frames keep the last orientation. Cropped hips or reversed joint labels can delay or misidentify a turn. The app holds detections briefly through gaps, then falls back to reference limb positions or fades the overlay if it loses the shoulders. This first port has no independent finger or jaw capture, segmentation, second camera, cross-view 3D solution, personalized Sweep, pulse sensor or HRV. Deep bends, profile turns, overlapping people and camera occlusion can produce poor alignment. The viewer shows illustrative anatomy.

## Checks

`build.sh` runs Kotlin tests of catalog integrity, mesh ranges, search, filters and lesson traversal, then Java tests of sensor rotation, mirrored and unmirrored fit, joint anchoring, arm motion, occlusion and scan directions. It also checks the signed package, native 16 KB alignment, camera-only permission, the exact mesh, model and bundled recordings. Two optional camera-free smoke tests read the actual APK after building.

```sh
# Run in a Python environment containing numpy and ai-edge-litert.
python3 tests/model.py
# Use a matching pair of host GLES 3 and EGL libraries supporting pbuffers.
python3 tests/graphics.py /path/to/libGLESv2 /path/to/libEGL
```

The second test links the packaged shaders and draws the full atlas in an offscreen buffer. It checks anatomical left and right from both hemispheres, compares camera and atlas transforms, checks the cut plane, and exercises the crown effect and eight YUV display orientations using a synthetic chart. It draws each target from six angles and rejects empty or repeated views. It also checks neighboring anatomy, isolation and the center marker. These host tests leave on-device UI, camera permissions, performance, thermal behavior, audio playback and live pose accuracy to device testing.
