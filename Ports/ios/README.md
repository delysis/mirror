# Mirror for iPhone and iPad

This is the standalone iOS application. The separate [Mirror Sensor](../../Companion) app remains available as a second camera for the Mac.

## Study

Tap the book to open the [camera-free anatomy practice](../../docs/study.md). The route name switches between Realization++, Tour, Pelvis and Atlas. Tap the map to see your local check-ins on the 3D body. Choose a layer and tap a structure to practice there. The back arrow returns to the same angle. The list opens your inventory and the magnifier opens search. Choose a structure, use the layers icon to isolate it, then drag to orbit or pinch to zoom. Use the speaker for optional system narration. Opening Study stops camera capture. Closing it leaves capture off.

## Build

From an Apple silicon Mac with Xcode, its iOS SDK and Metal toolchain, and Python 3, run the following in `Ports/ios`.

```sh
./build.sh
python3 verify.py build/Mirror-iOS-unsigned.ipa
python3 verify.py build/Mirror-iOS-Simulator.zip
```

The two builds target arm64 iOS 17+ and arm64 iOS Simulator 17+. Use `./build.sh device` or `./build.sh simulator` for just one product. Set `MIRROR_ROOT` to the repository path to build outside the checkout.

The device IPA has an ad hoc code signature for integrity checking. It has no Apple distribution signature or embedded provisioning profile. **It requires provisioning before installation on an iPhone or iPad.** The simulator archive contains an app ready for Apple silicon Simulator.

## Install on a device

1. Run `./build.sh project`, then `open build/Mirror.xcodeproj`. This prepares a native Swift and Metal target with the current shared sources. Run the generator again after shared source changes. It regenerates the project settings.
2. In Xcode select the Mirror target, then **Signing & Capabilities**. Choose your development team and enable automatic signing. If the identifier is already registered to another team, enter a unique bundle identifier.
3. Select your connected iPhone or iPad, allow Xcode to complete device provisioning, and run the Mirror scheme. Camera access is optional.

## Install on Simulator

With an arm64 simulator already booted, extract the zip and install the app from the extraction directory.

```sh
ditto -x -k build/Mirror-iOS-Simulator.zip build/Simulator
xcrun simctl install booted build/Simulator/Mirror.app
xcrun simctl launch booted org.unlatching.transparencymirror.ios
```

Use Simulator for the atlas and guided practices. Test movement, orientation changes, lighting, optional heart sensors and camera permissions on hardware.

## Use

Mirror starts with capture and pulse off. The atlas opens head to toe. Choose **Spin** to turn it or **Pan** to move it horizontally and vertically. A mint frame marks a mirrored front view. The back view is direct, keeping anatomical left on your left. Pinch to zoom and double-tap to reset. The bottom menu selects any of the eleven anatomical views. The orbit menu offers six fixed angles. Pelvis adds five layer choices and opens the book at the hip sockets. The sparkles menu starts a narrated practice. Drag the slider in the slicing cues to move the plane manually.

Tap the camera icon to start the front camera. Tap the viewfinder for the front, side and return scan, or choose **Seated** in settings for a front-only fit. The scope reveals guides. The pause button freezes an incoming frame. Stop ends capture. Sending the app to the background stops capture and pulse, and pauses a running practice.

In settings, **Video** uses the shared camera pulse estimator when the camera is running. **Sensor** lets you choose a Bluetooth heart rate device. RMSSD requires measured beat intervals. See [pulse limitations](../../docs/pulse.md). The app keeps camera frames in memory. **Forget** removes the stored fit.

The iOS UI uses one front camera. It does not expose Mac-style second-camera pairing, Sweep, a sensor room, interval-file import or the desktop keyboard controls. It shares the Swift tracker, Vision inference, rig, mesh, Metal shaders, practice score and narration with the Mac. The Metal canvas caps its longest edge at 1,440 pixels. SwiftUI controls remain at display resolution.

## Verification

`./build.sh test` checks the staged shared code on macOS without opening a camera or UI. It tests idle framing across eleven views, five window shapes, four rotations and three zooms, then starts, pauses and closes all fourteen practice chapters with voice off.

`verify.py` checks the actual archive, Mach-O platform and architecture, minimum OS, framework links, bundle signature, privacy strings, shader entry points, anatomy resources and all 119 narration clips. It rejects unexpected payload files. These checks do not exercise camera capture, Metal presentation, Bluetooth or provisioning on a phone.

The build uses `Apple.patch` only in a temporary source directory. It preserves the Mac build and fails if the expected integration points change. Simulator and device builds each compile the native Swift application and their own Metal library.
