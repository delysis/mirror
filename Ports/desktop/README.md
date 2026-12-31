# Transparency Mirror • Windows and Linux

Unpack the entire folder. Start **mirror.exe** on Windows or **./mirror** on Linux. Keep the model, mesh, tables and libraries beside the program. The atlas opens offline in **Whole** with the camera off. Choose **Spin** or **Pan** to change how dragging moves the view. Right drag always pans.

Windows needs a 64-bit PC with an OpenGL 3.3 driver and the Microsoft Visual C++ 2015–2022 x64 runtime. The Linux x86-64 archive targets Ubuntu 24.04 or a distribution with compatible glibc, OpenGL, X11 or Wayland and DejaVu or Liberation fonts. Use a local desktop session. Software rendering may be slow.

## Explore the atlas

Choose **Explore** or press **E**. This stops live capture and narration. Closing Explore leaves the camera off. **Tour** follows 24 structures in order. **Library** gives access to every target. Search by name, region, type or atlas ID. For example, try *left femur*, *ankle joint* or *soleus*. In the atlas and Explore, a teal frame and **Mirror** mark the frontal view. Rotate to **Profile** or **Back** for an unmirrored view. The frame follows the viewing angle, even on the Back layer. Left and Right refer to the model’s own sides.

Each structure opens at its teaching angle. Rotate it to explore another side. Your angle stays through all three cues until you switch structures or press **R** to restore the teaching angle.

The gold surface is the selected anatomy. A joint is marked at its reference point, with the neighboring bone ends lit. **Whole** locates a structure on the full figure. **Isolate** removes the surrounding layers. Each written practice moves from locating the structure to sensing the area and then including it in the rest of the body. Step through at your own pace.

| In Explore | Action |
|---|---|
| 1–6 | Front, left, back, right, above and below |
| Drag / Right drag | Orbit / Pan |
| Wheel | Zoom over the model or browse over the list |
| W / I | Whole / Isolate |
| Tab or / | Search the library |
| Up / Down | Previous or next structure |
| Page Up / Page Down | Move eight structures |
| Left / Right | Previous or next practice step |
| Space | Advance to the next step |
| Enter | Finish editing search |
| Esc | Leave search or close Explore |

## Mirror and practice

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

Keep shoulders and hips visible when turning. Live view uses their relative positions to switch the camera image and anatomy together between **Mirror** and **Back**. It starts mirrored and holds the last direction through uncertain detections. The fit uses seventeen landmarks and estimates remaining depth from the articulated model. You can adjust scale and position manually. Frames are processed in memory on this machine. Pause freezes the display and leaves the camera open. Use Stop to release it.

The native Rust desktop app includes the full anatomical mesh, ten views, local single-person tracking and all fourteen narrated chapters, illuminated cross-sections and the Opening lens. It does not include the Mac paired solver, scans, individual finger or jaw tracking, posture-gated effects or heart sensors. The glow is an animation.

## Building

Run the included package.py from the source project with Python 3.12+, curl and Rust 1.92 or newer. Windows requires the x64 MSVC build tools. Linux requires CMake, a C compiler, SDL video and camera development packages, and a display for the hidden graphics check. The repository's native desktop workflow lists the Linux packages and Xvfb invocation. Downloaded build inputs are pinned by digest.

Run `mirror.exe --self-test` on Windows or `./mirror --self-test` on Linux for a camera-free check of the distributed mesh, every target and its index ranges, blank-image inference and a synthetic rig. Use `--smoke` to add ten plates and 24 close-ups in a hidden OpenGL window. It requires visible gold pixels before any labels or joint markers are drawn. Use `--explore-smoke` to run the rendering and mesh checks without loading the inference engine. Use `--library-smoke` to verify visible pixels for every isolated target at all six angles at 850 × 520. All return a nonzero exit code on failure.

## Credits

See Voice.txt for the bundled narration. See Anatomy.txt for BodyParts3D and OpenEar credits, modifications and licenses. Pose estimation uses Google's MoveNet SinglePose Lightning, converted to ONNX by Xenova, Apache 2.0. The model file is unchanged.

https://huggingface.co/Xenova/movenet-singlepose-lightning/tree/ed0f314bb7356fd1dbf1e4f52c2d40791bf6534f

See Licenses for Apache 2.0, SDL, ONNX Runtime and Rust dependency notices.
