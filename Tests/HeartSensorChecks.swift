import Foundation

/// Wire packets and a virtual monotonic clock only. No Bluetooth radio access.
func checkHeartSensor() {
    let sensor = HeartSensor()
    precondition(sensor.state == .off && sensor.bpm == nil && sensor.rmssd == nil)
    sensor.select(UUID())
    precondition(sensor.state == .off && sensor.selected == nil)
    sensor.stop()
    precondition(sensor.intensity(at: 0) == 0)

    // Both value widths, optional energy bytes, multiple RRs, and contact.
    let complete: [UInt8] = [0x1f, 60, 0, 12, 34, 0xfc, 0x03, 0x04, 0x04]
    let parsed = HeartMeasurement(Data([0] + complete).dropFirst())!
    precondition(parsed.bpm == 60 && parsed.intervals == [1020.0/1024, 1028.0/1024])
    precondition(HeartMeasurement(Data([0x00, 72]))?.intervals.isEmpty == true)
    precondition(HeartMeasurement(Data([0x02, 72]))?.bpm == 72) // Contact unsupported.
    precondition(HeartMeasurement(Data([0x08, 72, 1, 0]))?.bpm == 72)
    precondition(HeartMeasurement(Data([0x06, 72]))?.bpm == 72)
    for malformed: [UInt8] in [
        [], [0], [0, 0], [1, 80], [1, 80, 1], [4, 72], [8, 72, 1], [0, 80, 0, 0],
        [0x10, 72], [0x10, 72, 1], [0x10, 72, 1, 3, 4], [0x80, 60], [0x06, 221]
    ] {
        precondition(HeartMeasurement(Data(malformed)) == nil, "Accepted \(malformed)")
    }
    var rolling = HeartIntervals()
    for _ in 0..<29 { rolling.append(seconds: 1) }
    precondition(rolling.rmssd == nil)
    rolling.append(seconds: 1)
    precondition(rolling.rmssd == 0)
    rolling.append(seconds: 1.1)
    precondition(abs(rolling.rmssd! - 100 / sqrt(30)) < 0.0001)
    for _ in 0..<61 { rolling.append(seconds: 1) }
    precondition(rolling.rmssd == 0)
    let artifact = rolling.append(seconds: 0.6)
    precondition(!artifact && rolling.rmssd == nil)
    for value: Double in [0, -0.1, 2.1, .infinity, .nan] {
        let accepted = rolling.append(seconds: value)
        precondition(!accepted && rolling.rmssd == nil)
    }

    var timing = HeartTiming()
    // Uneven arrivals must not affect the interval differences.
    for index in 0..<15 {
        let t = Double(2 * index) + (index.isMultiple(of: 2) ? 0 : 0.15)
        timing.receive(Data(complete), at: t)
        precondition(timing.bpm(at: t) == 60)
        if index < 14 { precondition(timing.rmssd(at: t) == nil) }
    }
    precondition(timing.rmssd(at: 28) == 7.8125)
    precondition(timing.bpm(at: 31) == nil && timing.rmssd(at: 31) == nil)
    precondition(timing.rrDriven(at: 28) && !timing.rrDriven(at: 31))
    precondition(timing.intensity(at: 28.4 - 4.0 / 1024) == 1)
    precondition(timing.intensity(at: 31) == 0 && timing.intensity(at: 27) == 0)
    let one = Data([0x10, 60, 0, 4])
    for (packet, t, rate): (Data, Double, Double?) in [
        (one, 32, 60),                              // stale
        (one, 30, 60),                              // missed one notification
        (one, 27, 60),                              // clock discontinuity
        (Data([0, 60]), 29, 60),                    // bpm only
        (Data([0x10, 60, 0, 0]), 29, 60),          // zero RR
        (Data([0x10, 60, 0, 3, 0, 2]), 29, 60),    // implausible adjacent RR
        (Data([0x10, 60, 1]), 29, nil),            // malformed
        (Data([0x04, 60]), 29, nil)                 // contact lost
    ] {
        var changed = timing
        changed.receive(packet, at: t)
        precondition(changed.bpm(at: t) == rate && changed.rmssd(at: t) == nil)
        changed.receive(one, at: t + 1)
        precondition(changed.rmssd(at: t + 1) == nil)
    }
    // Every packet says 60 bpm, but successive RRs alternate by ~200 ms.
    // Under transport jitter the pulse peaks follow the reported intervals.
    let varied = Data([0x10, 60, 0x9a, 0x03, 0x66, 0x04])  // 922, 1126 ticks
    var light = HeartTiming()
    for i in 0..<5 {
        let t = Double(2 * i)
        light.receive(varied, at: t + (i.isMultiple(of: 2) ? 0 : 0.1))
        let first = t + 1.4 - 1126.0 / 1024
        let second = t + 1.4
        precondition(light.rrDriven(at: first) && light.rrDriven(at: second))
        precondition(light.intensity(at: first) > 0.999 && light.intensity(at: second) > 0.999)
        precondition(light.intensity(at: second - 1) < 0.25)
    }
    // Batches arriving too late for intact playback use continuous cadence.
    light.receive(Data([0x10, 60, 0, 4, 0, 4, 0, 4]), at: 11)
    precondition(!light.rrDriven(at: 11))
    light.receive(Data([0x00, 60]), at: 12)
    precondition(!light.rrDriven(at: 12) && light.intensity(at: 12) == 1)
    precondition(light.intensity(at: 12.5) < 0.001)
    // Repeated overfull batches cannot accumulate 30 s from 15 s of playback.
    var repeated = HeartTiming()
    for i in 0..<40 {
        repeated.receive(Data(complete), at: Double(i))
        precondition(repeated.rmssd(at: Double(i)) == nil)
    }
    print("Heart sensor checks passed (synthetic notifications)")
}

#if HEART_SENSOR_CHECKS
@main enum HeartSensorChecks {
    static func main() { checkHeartSensor() }
}
#endif
