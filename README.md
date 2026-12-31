# Mirror

A live anatomical mirror. Turn your head, open your jaw, lift a shoulder. The camera image and the fitted anatomy move together, with your left on the left. A light deep in the heart can turn toward the crown, back or pelvic floor.

![In Opening, a beam from the heart passes through a clear lens at the crown and spreads into a 160° cone](docs/opening.png)

## Native builds

All five platforms include the offline anatomy atlas and guided practices. The camera starts off.

| Platform | Build and run |
|---|---|
| macOS | [Apple silicon](#run-on-macos), including paired tracking and Sweep |
| iPhone and iPad | [Standalone Swift and Metal app](Ports/ios/README.md) for iOS 17 and later. Sign for a device in Xcode. |
| Android | [Native APK](Ports/android/README.md) with Camera2 and OpenGL ES 3 |
| Windows and Linux | [Native x64 builds](Ports/desktop/README.md) with Rust, SDL3 and OpenGL 3.3 |

The new ports use a single camera. The Windows, Linux and Android previews use a lighter pose model with coarser joint tracking. The controls and tracking tests below describe the Mac app.

## Study anatomy without a camera

On Mac, the atlas opens from head to toe. A wide window pairs the mint-framed front mirror with a direct back view. Use the split icon for one view, **Spin** to turn or tilt the body, **Pan** to move it, **+** or **−** to zoom, and **R** to reset. **Y** opens **Pelvis**. Compare bones and muscle from the same angle or look up at the pelvic floor.

Press **I** on Mac or tap the book on iPhone or iPad. [Realization++](docs/inhabit-order.md) guides you through 56 anatomical landmarks. With capture off, choose **Map** or press **M** on Mac. The [3D practice map](docs/study.md#your-practice-map) colors each structure by consistency across your check-ins. Select a bone or muscle to practice there without moving your bookmark. From Pelvis the book opens the 38 pelvic structures first.

All platforms include the [24-stop tour](docs/study.md) and 1,136 searchable atlas targets, including 101 joint neighborhoods. Choose **Study** on Android or press **E** on Windows. Try the left knee, look from below, then isolate the meeting surfaces.

## Run on macOS

Use macOS 14 or later with Xcode and its Metal toolchain installed.

```sh
git clone https://github.com/delysis/mirror.git
cd mirror
./scripts/build.sh
open "build/Transparency Mirror 21.app"
```

The atlas opens with the camera off. The app runs offline. Press **T** to try Camera Tech with the atlas, or **C** to start the mirror. **Q** takes a seated scan. **K** scans both angles together when paired, or starts a front, side and return scan with the Mac alone. The app keeps calibration values locally and uses camera frames in memory.

For a [group mirror](docs/guide.md#with-friends), press **C** and bring up to five people into the Mac camera's view. Each visible body can have its own overlay without a scan.

- **U** adds an iPhone [second angle](docs/guide.md#second-angle) through Continuity Camera. **C** starts or stops both views. Keep facing the Mac for a paired scan. The link in **G** means both views project [one solved 3D pose](docs/paired-tracking.md#mirror-14).
- **Shift K** starts [Sweep](docs/guide.md#sweep) after the paired scan. Follow the voice and seven targets through a slow turn each way, then face the Mac. **N** toggles Sweep audio. Both views use the fitted torso sections. See [how the fit works](docs/mannequin.md).
- **J** pairs [Mirror Sensor](docs/sensors.md) with up to three phones. Each phone processes its own view. LiDAR adds distance measurements on supported models. Video is optional.
- **D** opens the [standing check](docs/guide.md#standing). **Level** shows the higher hip. After a full scan, **Rock** estimates forward and backward pelvic tilt in profile. With the Mac alone, turn to the same side you used for the scan. A second camera also measures **Shift**.
- **6** shows the skeleton. **G** compares detected landmarks with the fit and shows scale and rotation. **Space** freezes a frame.
- **5** follows the muscles of the back through the nape to the temples and crown, and from the shoulder blades down the backs of the arms. **A** opens the adjustments, including shoulder blade spacing.
- **T → Focus** starts the [17-minute attention practice](docs/guide.md#from-the-palms-to-the-room). Choose **Planes** in the chapter menu for a moving cross-section of the anatomy. **L → Plane** positions it by hand.
- **L → Pulse** offers [experimental camera pulse rate, Bluetooth sensors and interval replay](docs/pulse.md). All start off. The light follows a rate or delayed beat intervals. Only measured intervals feed variability.
- **0** lights the heart. **L** opens the steering controls. **[** and **]** change brightness.
- In practice, **Space** pauses, **←** and **→** step through cues and **N** toggles speech. The chapter menu includes a separate Breastplate recitation.

[Guide and keyboard controls](docs/guide.md) · [Fit check](#try-a-fit-check) · [Anatomical model](Atlas/README.md)

## Try a fit check

Stand on a spot you can find again. Select **Bones** and press **G**. Face forward until **Scale** reads 100%. The readout measures the fitted projection before manual zoom. The arrows follow your reflection. A dash marks a missing measurement.

1. Keep the shoulders still. Turn the head both ways while opening and closing the jaw. Compare **Head** and **Chest**.
2. Step back, move closer than the start, then return to the same spot. Check the scale before resetting anything.
3. With both hips in view, turn the chest above a still pelvis. Reverse the movement and compare **Chest** and **Hips**.
4. Switch to **Back**. Roll each shoulder and compare the mint crosses with the inner edge and lower tip of each shoulder blade.
5. Bring one spread hand toward the lens, then draw it back. Watch the forearm widen toward the wrist while the rib cage stays steady. Compare **Back** with **Muscle**.

Press **Space** at the first bad frame. Tap **V** to compare the underlying view. **R** resets alignment and the scale reference while retaining the saved scan.

## Narration

The 20 sweep cues, 41 original practice cues, 48 additional attention cues and 10 recitation cues use [Kyutai Pocket TTS](https://huggingface.co/kyutai/pocket-tts) and the stock Alba prompt. The bundled 24 kHz clips play through AVAudioPlayer. Playback needs no microphone, speech service or model inference. Each filename comes from the exact cue text. The build checks every clip against its slot in the score.

To generate a different local voice, install `uv` and `ffmpeg`. Model downloads are needed on a fresh machine. For a WAV prompt, use a voice you have permission to use and a Pocket TTS checkpoint with voice conditioning.

```sh
mkdir -p build
./scripts/voice.sh --lines > build/score.txt
uv run --python 3.12 scripts/render-voice.py build/score.txt build/my-voice --voice /path/to/reference.wav
MIRROR_VOICE_DIR=build/my-voice ./scripts/build.sh
```

To replace the scan prompts, use `Resources/Sweep.txt` as the script and `MIRROR_SWEEP_DIR` for the generated directory. Omit `--voice` to regenerate Alba. Use `--offline` with cached model files. For a different take on one line, add `--only 29 --seed 23000`. The reference stays outside the app. The resulting app contains the generated speech. Keep custom packs in the ignored build directory.

## Tests

```sh
./scripts/test.sh
./scripts/test.sh --render
./scripts/test-voice.sh --playback
MIRROR_BACK_ONLY=1 ./scripts/test-render.sh
```

The first command checks the voice pack, registration, motion and camera lifecycle. The second adds checksum-verified public image fixtures, Vision, Metal and SwiftUI snapshots. The third exercises the device player at zero volume. The last checks five Back portraits and tests each scalp layer in isolation. Tests use no live camera. Python 3 is required for the camera mock.

Run `./scripts/test-hatha.sh build/tests 21` for a [camera-free motion benchmark](docs/hatha.md). It compares both rendered skeletons with a moving 3D reference, including missing joints and frame-to-frame jumps. The [camera catalog](docs/camera-profiles.md) explains the simulated optics and live calibration sources.

## Credits

The Swift and Metal application has no project license. The bundled assets retain their source attributions and terms. See [BodyParts3D and OpenEar](Resources/Anatomy.txt) and [Alba MacKenna, Kyutai and FluidInference](Resources/Voice.txt). The [Rust atlas packer](Atlas/pack.rs) can rebuild the geometry from the original datasets.
