# External heart sensor

Use a nearby sensor that advertises the standard Bluetooth Low Energy **Heart Rate Service**. Select its advertised name in Mirror. A device that sends only heart rate can pace the light. For a rolling variability reading, choose a sensor that also transmits individual RR intervals. [Polar’s H10 SDK discussion](https://github.com/polarofficial/polar-ble-sdk/issues/343) documents one such option and its time units. Mirror uses the open Bluetooth service directly. Physical compatibility still needs a device test.

## What happens when enabled

Starting discovery creates an [Apple Core Bluetooth central](https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/PerformingCommonCentralRoleTasks/PerformingCommonCentralRoleTasks.html) and may request Mac Bluetooth permission. Only named advertisers of service 180D appear, and only an explicit selection initiates a connection. Names are supplied by devices and can coincide. If unsure which device is yours, turn off nearby transmitters before selecting. Mirror subscribes to characteristic 2A37 and neither reads device history nor changes device settings. It abandons an incomplete connection after 15 seconds. Disconnecting clears the reading and returns to discovery. Stopping clears the selection, drops the connection and stops scanning.

The [Bluetooth SIG assigned numbers](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/Assigned_Numbers/out/en/index-en.html) identify the service and characteristic. The [Heart Rate Service specification](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/HRS_v1.0/out/en/index-en.html) defines the flags, optional contact and energy values, batched measurements and lack of source timestamps. Mirror checks the flags, accepts little-endian 8-bit or 16-bit rate fields, skips the optional energy value, and reads every interval oldest first in units of 1/1024 second as specified in the [GATT Specification Supplement, Heart Rate Measurement](https://btprodspecificationrefs.blob.core.windows.net/gatt-specification-supplement/GATT_Specification_Supplement.pdf#page=120).

## What the light follows

A notification can contain several beats. With usable RR intervals, Mirror schedules the newest beat of the first batch 1.4 seconds after receipt. It places earlier beats by counting back from that anchor and subsequent beats by adding reported intervals. This small playback delay absorbs typical notification jitter. The initial sensor and transport delay is unknown, so the animation can reproduce a rhythm without establishing when a beat occurred on the wearer's own clock.

If a batch arrives too late to play intact, or only a rate is available, the light follows a steady cadence based on bpm. A late batch can still contribute to RMSSD if its intervals are otherwise valid. The light fades if the stream stalls. Any rate outside 30–220 bpm, explicit loss of contact, malformed message, disconnect, or three seconds without an update clears the displayed readings. The in-memory history stays local and is discarded on stop.

## How to read RMSSD

Mirror computes the root mean square of successive interval differences in milliseconds. It needs at least 20 intervals covering at least 30 seconds, and retains up to 60 seconds. The calculation uses only supplied beat intervals. Arrival times help detect discontinuities and never substitute for beat times.

These conservative checks can reduce coverage. A missing interval field, an interval outside 0.30–2 seconds, a sudden interval change greater than 25%, or a large disagreement with the current rate clears the variability window. A gross mismatch between accumulated interval time and elapsed time, or a suspicious gap, starts a new window. A usable rate can continue pacing the light while the window refills.

The Bluetooth service has no measurement timestamps or sequence counter, so smaller omissions and repeated measurements can escape detection. The app cannot identify ectopic beats. Filtering may also discard real variability. Treat the value as a short, exploratory measure, compare like conditions, and avoid using it as a goal or as evidence of any physical or contemplative state. [Muñoz and colleagues](https://pubmed.ncbi.nlm.nih.gov/26414314/) compared ultra-short and longer resting measurements. That study does not validate this implementation, a particular wearable or measurements during movement.

## Verification

Run the synthetic notification checks from the Mirror directory.

    xcrun swiftc -O -swift-version 5 -D HEART_SENSOR_CHECKS Sources/HeartSensor.swift Tests/HeartSensorChecks.swift -o /tmp/mirror-heart-sensor-checks
    /tmp/mirror-heart-sensor-checks

They exercise both rate formats, flag combinations, truncated data, contact loss, timing gaps, batch order and repeated bursts. Alternating 1,020 and 1,028 ticks produce an exact expected RMSSD of 7.8125 ms even with uneven packet arrivals. An independent playback check at constant 60 bpm alternates 922- and 1,126-tick intervals with 100 ms of arrival jitter. It verifies that the light reaches peak intensity at the expected times, dims where a fixed-rate light would peak, and switches to cadence for an unplayably late batch. Construction and an invalid selection leave discovery off.

A physical test should verify permission denial, explicit selection, no automatic reconnection, stop and restart, recovery after removing and replacing the strap, and return to discovery on disconnection. Compare a second reader’s raw RR log against Mirror over the same 60-second interval. A rate-only monitor should never populate RMSSD.
