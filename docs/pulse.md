# Bringing heartbeat into Mirror

**For the most useful single experiment, pair a chest strap that sends beat intervals.** A Polar H10 is a good candidate. If you already have an Apple Watch, try a Bluetooth heart-rate relay for the light before buying anything. For a camera-only practice, the experimental Video option can give the light a gentle tempo. If you own HeartMath gear, the supported path here is offline replay of exported intervals.

Press **L** or open the chevron beside the sun. **Pulse** starts at **Off**. Choosing a source brings up Radiance. You can also use it in a practice. Only a small area around the heart pulses. During the laser sweeps the sheet has the light to itself. Pulse keeps its own clock while the narration pauses. Select **Off** to stop the source and clear the readings. Ending the practice alone leaves the chosen source available in Radiance.

## What you can see

| Source | Light | Reading | What is required |
| --- | --- | --- | --- |
| **Video** | Estimated tempo and phase | Approximate bpm | Active Mac capture, stable frontal face and steady light |
| **Sensor** with **Pace** | Smooth rate-based pulse | bpm | A named Bluetooth LE Heart Rate Service advertiser |
| **Sensor** with **RR** | Measured spacing, delayed | bpm and rolling RMSSD when enough good intervals arrive | A compatible sensor that sends RR intervals promptly |
| **Replay** | Beats placed on a recorded time line | Rate from the last interval and rolling RMSSD | Local file of contiguous beat intervals in ms |

A beat has both a **time** and a **spacing from the previous beat**. A heart rate of 60 bpm does not say whether the last two gaps were 900 and 1,100 ms or both 1,000 ms. Only a series of measured intervals can distinguish these. A detector can also measure spacing accurately while reporting events late. A light with a delayed rhythm can be useful as an object of attention, but compare the felt pulse with the picture only if the delay is understood.

## Which hardware is worth trying

### Bluetooth LE and a chest strap

1. Put on the strap and wake it according to its instructions. If another app holds its only connection, disconnect that app first.
2. In Mirror choose **L → Sensor**, allow the Mac Bluetooth prompt, then choose the device by name. Discovery alone makes no connection. Keep the sensor near the computer. Check the name before selecting it.
3. Look for **RR**. The smoother **Pace** mode appears when Mirror can only use rate. A dash for RMSSD is normal during the first 30 seconds and after irregular data delivery. Choose **Off** when done.

The [Bluetooth SIG Heart Rate Service](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/HRS_v1.0/out/en/index-en.html) is public. Service 180D and measurement 2A37 are the useful pieces. RR is optional. Several intervals can arrive together and the service carries no absolute measurement time. The receiver in Mirror preserves the order, buffers about 1.4 seconds from the first batch, and follows the reported spacing when delivery allows it. It falls back to pace if the intervals would arrive too late. That buffer comes **in addition** to unknown sensor and transmission delay. [Decoder, timing policy and tests](heart-sensor.md).

[Polar documents](https://github.com/polarofficial/polar-ble-sdk/blob/master/documentation/products/PolarH10.md) rate and RR, as well as a separate 130 Hz ECG stream for the H10. Mirror uses the standard service. It does not collect an ECG. For research on precise timing, the dedicated ECG stream is an attractive next reference, with a known sample rate, a clock mapping, and an independently checked beat detector. A standard service requires less integration and exposes less data. Other straps and optical armbands qualify on the same terms. [Garmin documents broadcasting on selected wearables](https://support.garmin.com/en-GB/navionics/faq/Zj1947s6pqAHzBCAhLhrC9/). Check the actual model and Bluetooth mode. ANT+ alone will not appear in this picker. A visible rate is never proof that a device transmits RR.

### Apple Watch and AirPods

For a live trial, an iPhone relay such as [HeartCast](https://apps.apple.com/us/app/heartcast-heart-rate-monitor/id1499771124) advertises a Bluetooth heart-rate broadcast from Apple Watch or supported AirPods. Start the relay on the phone and watch, keep the phone foregrounded for discovery, then look for it under **Sensor**. This is a compatibility route to test. Mirror has not been paired with that app. Budget for rate only unless the relay explicitly documents genuine beat intervals. A translator could synthesize equally spaced intervals. No generic Bluetooth receiver can prove their provenance. The relay has its own permissions, analytics and workout-recording behavior.

A first-party solution would require a signed watch app, user-approved HealthKit access, an iPhone companion and an authenticated relay into the Mac. [Apple's workout mirroring](https://developer.apple.com/videos/play/wwdc2023/10023/) connects a watch to its paired iPhone. It supports forwarding live workout data. Mirror has no HealthKit access and starts no workouts. Adding that infrastructure makes sense if people want to practice without wearing a separate strap and are comfortable starting a workout.

For historical analysis, [HealthKit heartbeat series](https://developer.apple.com/documentation/healthkit/hkheartbeatseriesquery) can represent individual events. A future exporter must split at gaps and retain source and units. Availability depends on the sample, and this is no guarantee of a continuous live feed. [Apple's HRV quantity](https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/heartratevariabilitysdnn) is SDNN, a different statistic. It cannot reconstruct individual beats or substitute for Mirror's RMSSD.

### HeartMath

HeartMath states that there is [no public sensor SDK or API](https://kb.heartmath.com/en/is-there-a-heartmath-sdk-or-api-for-developers) for Inner Balance, Coherence Plus and emWave hardware. Bluetooth on the package alone does not establish support for the standard service. Mirror has no proprietary driver or HeartMath coherence calculation.

For access to recorded intervals, use the [emWave Pro export](https://help.heartmath.com/emwave-pro/exporting-emwave-pro-session-data/). Choose **Live IBI**. [HeartMath distinguishes](https://kb.heartmath.com/en/emwave-pro/sampled-vs-live-ibi-data) one interval per detected pulse from its **Sampled** data taken every 500 ms. Resampled values do not preserve beat events. Export just one uninterrupted segment and check units. Convert seconds to milliseconds if necessary. Do not include a summary, gaps or unlabelled extra columns.

### Replaying intervals locally

In **L → Replay** choose UTF-8 text, CSV or TSV. The most portable format is a single column, one raw interval in milliseconds per line. For example,

```text
Live IBI (ms)
978
1025
993
```

A single numeric column also works without a header. Simple comma, semicolon or tab tables may include a single unambiguous RR or IBI column labelled in ms. Extra columns are ignored, including timestamps. Split the recording at source gaps yourself. The reader has no vendor-specific XML parser or ability to infer whether an unlabelled file is sampled. It rejects internal blank lines, malformed fields, values outside 300–2,000 ms, files larger than 2 MB and more than 100,000 beats. Replay ends automatically. Choose Replay again for another pass. The example is deliberately too short for HRV.

### Camera alone

Press **C** if the Mac camera is off, then **L → Video**. Sit still facing the camera for about ten seconds under even light. A dash means the detector has no usable rate. Moving out of frame or covering a cheek can require reacquisition. No extra camera opens. The estimator uses two small patches in the current frame. Changes in movement, lighting and even reflections of the display itself can look periodic. [Implementation and camera test plan](video-pulse.md) and [a webcam study](https://pmc.ncbi.nlm.nih.gov/articles/PMC11362249/) describe the relevant limitations. Video contributes no RR or HRV.

### Other possibilities

A timestamped ECG stream is the better experiment if absolute beat timing is essential. [OpenBCI's acquisition options](https://docs.openbci.com/Software/CompatibleThirdPartySoftware/LSL/) and [Lab Streaming Layer's clock model](https://labstreaminglayer.readthedocs.io/info/time_synchronization.html) offer a path for instrumented research. This would require external equipment, channel selection and validation of event detection and clock error. A phone fingertip measurement would occupy a hand during the palm practice. A microphone would introduce permissions and ambient sound into a silent practice. Cloud summaries are useful for retrospective trends but cannot drive this live effect. None is enabled here.

## Interpreting variability

Mirror reports the square root of the mean squared difference between neighboring accepted intervals, in milliseconds. The window needs at least 20 intervals and 30 seconds, and retains at most 60 seconds. It clears on suspect discontinuities. The engineering filters can reject a real change or accept an artifact. [Research on sensitivity to artifacts](https://pmc.ncbi.nlm.nih.gov/articles/PMC9157524/) and [measurement standardization](https://pmc.ncbi.nlm.nih.gov/articles/PMC7082649/) explain why the conditions matter. Compare similar quiet periods, in the same position and with similar breathing. Breath pacing can change the figure. Optical pulse intervals and electrical RR intervals can also differ. This is an exploratory readout. It cannot assess spiritual progress, diagnose a condition, or decide whether to advance the practice.

## Privacy and acceptance checks

Pulse is off on launch. No source, sensor identifier, replay path or pulse history is saved by Mirror. Radio discovery requires explicit selection of Sensor. Only Video uses the existing Mac capture. Neither archive material nor an online service is needed to use these features.

Software checks cover synthetic face pixels, Bluetooth notifications, file timing, known interval variation, stale data and rendered output. No live participants or hardware were used. The next meaningful test is a paired recording against an independent reference, with permission. Measure rate error, missing time, false locks, acquisition delay and recovery. For intervals compare individual gaps after alignment and report jumps, drops and drift separately from mean rate. Test the same sequence with the display dimmed, with heart light on, and under different lighting, skin reflectances and head rotations. A successful synthetic run alone cannot establish human accuracy.
