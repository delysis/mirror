# Transparency Mirror • Windows and Linux

Unpack the entire folder. Start **mirror.exe** on Windows or **./mirror** on Linux. Keep the model, mesh, tables and libraries beside the program. The atlas opens offline with the camera off.

Windows needs a 64-bit PC with an OpenGL 3.3 driver and the Microsoft Visual C++ 2015–2022 x64 runtime. The Linux x86-64 archive targets Ubuntu 24.04 or a distribution with compatible glibc, OpenGL, X11 or Wayland and DejaVu or Liberation fonts. Use a local desktop session. Software rendering may be slow.

| Control | Action |
|---|---|
| 1–9 and 0 | Choose an anatomy view |
| Drag and wheel | Rotate the atlas and zoom |
| Right drag | Pan |
| C | Start or stop the first system camera |
| Space | Pause and resume |
| T | Start or stop practice |
| Up / Down | Change chapter |
| Left / Right | Change cue |
| N | Toggle narration |
| [ and ] | Change opacity |
| R | Reset placement |

Face the camera with your shoulders visible. Keep your hips in view when possible. The front-facing fit uses seventeen landmarks and estimates the remaining depth from the articulated model. You can adjust scale and position manually. Live view uses a mirrored rectangular camera feed. Frames are processed in memory on this machine. Pause freezes the display and leaves the camera open. Use Stop to release it.

This first desktop port includes the full anatomical mesh, ten views, local single-person tracking and all fourteen narrated chapters, illuminated cross-sections and the Opening lens. It does not include the Mac paired solver, scans, individual finger or jaw tracking, posture-gated effects or heart sensors. The glow is an animation.

## Building

Run the included package.py from the source project with Python 3.12+, curl and Rust 1.92 or newer. Windows requires the x64 MSVC build tools. Linux requires CMake, a C compiler, SDL video and camera development packages, and a display for the hidden graphics check. The repository's native desktop workflow lists the Linux packages and Xvfb invocation. Downloaded build inputs are pinned by digest.

Use `--self-test` for a camera-free atlas check, blank-image inference and synthetic rig checks. Use `--smoke` to add all ten plates in a hidden OpenGL window. Both exit with a nonzero code on failure.

## Credits

See Voice.txt for the bundled narration. See Anatomy.txt for BodyParts3D and OpenEar credits, modifications and licenses. Pose estimation uses Google's MoveNet SinglePose Lightning, converted to ONNX by Xenova, Apache 2.0. The model file is unchanged.

https://huggingface.co/Xenova/movenet-singlepose-lightning/tree/ed0f314bb7356fd1dbf1e4f52c2d40791bf6534f

See Licenses for Apache 2.0, SDL, ONNX Runtime and Rust dependency notices.
