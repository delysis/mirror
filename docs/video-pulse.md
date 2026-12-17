# Camera pulse in Mirror

A still participant facing the Mac under steady, diffuse light can sometimes provide a pulse **rate** through small color changes on both cheeks. The light can follow this estimated rhythm. Each flash is a prediction. Its timing is unsuitable for marking individual heartbeats or computing HRV.

## What the estimate uses

The input is the original BGRA camera frame, a fresh unmirrored face fit, and its monotonic timestamp. Mirror can reuse the frames processed for posture. No second camera or capture session is needed. The estimator keeps a rolling eight seconds of two cheek color averages, eye coordinates for motion checks, and acquisition times in memory. It saves no images or measurements. Reset when leaving capture, switching people or disabling the feature. Pass a missing face when tracking is ambiguous.

The method adapts [Wang and colleagues’ POS algorithm, Algorithm 1](https://pure.tue.nl/ws/files/31563684/TBME_00467_2016_R1_preprint.pdf). It resamples by timestamp to 20 Hz, normalizes RGB within overlapping 1.6-second windows and combines two color differences to suppress shared changes in brightness. It searches for a repeating signal independently on each cheek. Each must have a clear leading frequency in the 45–165 bpm acceptance band, agree within 4 bpm, have comparable phase and retain support during the last two seconds. Consecutive estimates must agree before the light starts, typically after about 8.5 seconds. Confidence is the weaker cheek’s fraction of signal energy at its leading frequency. It is a quality heuristic with no statistical calibration.

The cheek patches avoid the eyelids. If a blink disrupts landmarks, the same motion and missing-face gates apply. Large changes in exposure, clipped pixels, a profile view, lost landmarks or a gap over 220 ms interrupt the reading. A sustained frame rate below 10 fps also prevents locking. A stale light fades within one second of its last analysis. The acceptance limits are engineering choices for this effect.

## Limits and checks still needed

Camera light, skin reflectance, compression, low exposure, facial motion and competing people affect signal quality. [This multi-population study](https://www.nature.com/articles/s41746-021-00462-z) found motion and changing illumination among important sources of error. Mirror checks both patches for large periodic brightness swings, but changing screen color reflected on a face can still mimic a pulse. Keep the glow subtle. Test the same poses with the light off and on, and vary display brightness. In particular check for a rhythm that follows the display after an independent sensor changes rate.

The rate comes from several seconds of data. The fitted phase can drift with motion and camera processing. [An ECG comparison of video methods](https://pubmed.ncbi.nlm.nih.gov/29135450/) found interval-based measures such as RMSSD particularly sensitive to reduced video frame rates. No camera intervals enter the [sensor RMSSD path](heart-sensor.md).

Run the camera-free checks from the Mirror directory.

    xcrun swiftc -O -swift-version 5 -D VIDEO_PULSE_CHECKS Sources/SurfaceDetection.swift Sources/VideoPulse.swift Tests/VideoPulseChecks.swift -o /tmp/mirror-video-pulse-checks
    /tmp/mirror-video-pulse-checks

The test feeds synthetic BGRA frames through the real sampler. It checks known waves at 48, 63, 76 and 128.5 bpm with a 2 bpm error bound, several exposure levels, eyelid changes, irregular sample times and missing frames. It also checks conflicting cheeks, motion, brightness oscillations, clipping, a lost face, slow or repeated frames and a disappearing wave.

This establishes signal processing behavior on synthetic data only. A live validation should pair timestamps with an independent ECG strap, separate acquisition and recovery from stable tracking, and report both rate error and the fraction of time covered. Test stillness, speaking, gentle head movements, varying lighting and a range of complexions and camera distances. Low coverage and false locks both count as failures. No clinical interpretation is intended.
