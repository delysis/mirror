# Transparency Mirror for Android

This standalone Android app uses the system activity and view toolkit, Camera2, a local pose model and OpenGL ES 3. The APK contains the shared anatomical atlas, ten layer selections and all 99 narrated practice cues. No Mac, account or network connection is needed at runtime.

## Build and install

Use JDK 21, Python 3.9 or later, and an Android SDK with platform 35 and build tools 36.1.0. Set `JAVA_HOME` and `ANDROID_HOME` to the JDK home and SDK directory. On macOS or Linux, from the repository root run

```sh
cd Ports/android
./build.sh
"$ANDROID_HOME/platform-tools/adb" install -r build/TransparencyMirror-debug.apk
```

The app requires Android 8.0 (API 26) or later and OpenGL ES 3. Devices can install the APK directly through the system package installer. The package is `org.unlatching.mirror`. The build creates a **debug signing key** in the ignored build directory. Retain that key for subsequent local updates. Production distribution needs its own signing configuration.

The build downloads two pinned LiteRT archives and the MoveNet model into `build/deps` and verifies each SHA-256. Subsequent builds reuse them. The build reads the atlas, anatomical credits, score and audio from the repository. Override `MIRROR_ROOT` only when building outside this checkout. `AAPT2` and `ZIPALIGN` optionally select standalone copies of those SDK tools.

## Use

- Drag to rotate the atlas. Pinch to zoom, move two fingers to pan, double tap to reset, or use the reset arrow. Swipe across the lower row for the other views. The opacity slider changes the blend. **Scan** isolates a moving anatomical slice.
- **Start** requests camera access. Face the front camera with both shoulders visible. If the device only has a rear camera, the app uses that camera without mirroring. **Stop** and leaving the foreground both end capture. Frames are kept in memory. The APK requests only camera access.
- **Practice** opens the chapter menu. The arrows move among cues in a chapter. The player stops at its end. **Planes** drives the depth, height, lateral and rotating slices from cue timing. **Opening** lights the column and the broad crown fan. The glow is animated and independent of measured heart rate.

## Scope

The atlas has 1,423,273 vertices in 175 groups and 2,839,850 triangles. The viewer uses the full geometry. The live Android fit runs [MoveNet SinglePose Lightning](https://www.kaggle.com/models/google/movenet/tfLite/singlepose-lightning-tflite-float16/1) through [LiteRT](https://ai.google.dev/edge/litert/android/java) on the device. Input and output use the [17-keypoint model format](https://www.tensorflow.org/hub/tutorials/movenet). Both components are distributed under Apache 2.0. The app's info button includes credits and licenses.

Tracking uses a **single frontal image**. The fitted atlas follows shoulders, the hip midpoint, eyes, elbows, wrists, knees and ankles. Wrist and ankle transforms carry the fingers and toes. The app holds detections briefly through gaps, then falls back to reference limb positions or fades the overlay if it loses the shoulders. This first port has no independent finger or jaw capture, segmentation, second camera, cross-view 3D solution, personalized Sweep, pulse sensor or HRV. Deep bends, profile turns, overlapping people and camera occlusion can produce poor alignment. The viewer shows illustrative anatomy.

## Checks

`build.sh` runs host-side Java tests of sensor rotation, mirrored and unmirrored fit, joint anchoring, arm motion, occlusion and scan directions. It also checks the signed package, native 16 KB alignment, camera-only permission, the exact mesh, model and bundled recordings. Two optional camera-free smoke tests read the actual APK after building.

```sh
# Run in a Python environment containing numpy and ai-edge-litert.
python3 tests/model.py
# Use a matching pair of host GLES 3 and EGL libraries supporting pbuffers.
python3 tests/graphics.py /path/to/libGLESv2 /path/to/libEGL
```

The second test links the packaged shaders, draws the full atlas in an offscreen buffer, compares the camera and atlas transforms, checks cut-plane coverage, and exercises the crown effect and eight YUV display orientations using a synthetic chart. These host tests leave physical camera permissions, phone performance, thermal behavior, audio playback and live pose accuracy to device testing.
