# Mirror Sensor

For a quick test with one phone and no installation, use [Continuity Camera](guide.md#second-angle). Mirror Sensor is the Swift companion for depth and additional angles. It runs in the foreground on an unlocked phone.

## Set up

1. Open [MirrorSensor.xcodeproj](../Companion/MirrorSensor.xcodeproj) in Xcode. Select the MirrorSensor target, choose a development team under Signing & Capabilities, select a paired iPhone running iOS 17 or newer, and run the app. The phone needs AR world tracking. LiDAR adds range readings when ARKit supplies scene depth.
2. Put the Mac and phones on the same local network. In Mirror, press **J** to switch from Continuity Camera to Mirror Sensor. Each phone uses **Scan** to read the same code from the Mac. Allow Camera and Local Network access. Keep the code private for the duration of the session.
3. Choose **Left** or **Right** on the first phone, from your perspective facing the Mac. Set it sideways near a right angle, with the rear camera aimed at your torso. Keep shoulders and hips in frame. Tap **Stream**. For a second phone use the other side. A third can face your back. Use each position once. **Back** supplements a side view.
4. Close the popover. Press **C** to start the Mac camera if needed. Press **K** and face the Mac until the scan completes. **G** shows the linked angles. Rescan after adding or moving a phone. The first active side phone gets the second pane. Other phones contribute measurements. Only the displayed side pane uses optional video.
5. **Stop** on a phone ends that stream while keeping the link available. Leaving the app disconnects it. **C** on a running Mac stops capture and closes the links. The power button under **J** closes the links while leaving the Mac camera alone. Opening a new pairing session generates a fresh code.

## What travels

The phone samples the most recent camera exposure up to 15 times per second. Vision locates joints and creates a small foreground mask. On supported hardware, ARKit supplies [scene depth](https://developer.apple.com/documentation/arkit/arconfiguration/framesemantics-swift.struct/scenedepth). The phone rejects low-confidence and mixed depth patches before computing median distances at joints and the torso.

By default the stream contains a timestamp, lens calibration, body count, joint coordinates, confidence, available distances and a 256-pixel-wide silhouette. This can reveal body shape and motion. Enabling the video switch before streaming adds JPEGs. No microphone, raw depth map, cloud account or recording is involved. Each session uses an ephemeral QR key and an encrypted local connection. The receiver accepts three peers. It drops frames older than 150 milliseconds.

## What the Mac fits

The Mac and primary side phone supply the two silhouettes for a paired scan. At the same time Mirror estimates each other camera's horizontal orientation and shoulder scale. Depth provides a distance check for the side projection. An additional side or rear view can contribute shoulder and hip lines, including depth differences where the two joints are separated enough to sample independently. A weighted fit combines them in the Mac's coordinate system. Both panes render the same chest and pelvic angles when the link indicator is visible. Head and limb fits remain per view.

If a side stream disappears, the other side can take its place. The new view needs a fresh neutral pose. If the code is unavailable, check that the Mac has a private IPv4 address on Wi-Fi or Ethernet. Some guest networks isolate devices.

## Verification

Run from the repository root.

```sh
./scripts/test-sensor-link.sh
./scripts/test.sh --render
xcodebuild -project Companion/MirrorSensor.xcodeproj -scheme MirrorSensor \
  -configuration Release -destination generic/platform=iOS \
  -derivedDataPath build/SensorDerived CODE_SIGNING_ALLOWED=NO build
```

The loopback test checks authenticated links, the peer limit, time conversion, overload and teardown. The rendering suite replays a three-phone scan with video off, removes the hip markers from the two main views, and compares the rendered pelvis with the auxiliary observations. It also checks mask and JPEG orientation, QR decoding and expired frames. The unsigned build checks compilation for iPhone. Actual Wi-Fi delay, LiDAR alignment and sustained frame rates require a device test.
