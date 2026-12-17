import Combine
import CoreBluetooth
import Foundation

/// Bluetooth SIG Heart Rate Measurement, little-endian fields in wire order.
struct HeartMeasurement {
    let bpm: Double
    let intervals: [Double] // Oldest first, in seconds.

    init?(_ data: Data) {
        // Use the data's real start index, including when passed a slice.
        var bytes = data[...]
        func uint16() -> Int? {
            guard let lo = bytes.popFirst(), let hi = bytes.popFirst() else { return nil }
            return Int(lo) + (Int(hi) << 8)
        }
        guard let flags = bytes.popFirst(), flags & 0xe0 == 0,
              flags & 0x06 != 0x04 else { return nil } // Contact supported but lost.
        let rate = flags & 1 == 0 ? bytes.popFirst().map(Int.init) : uint16()
        guard let rate, (30...220).contains(rate) else { return nil }
        bpm = Double(rate)
        if flags & 8 != 0, uint16() == nil { return nil } // Skip energy expended.
        var rr: [Double] = []
        if flags & 16 != 0 {
            guard !bytes.isEmpty else { return nil }
            while !bytes.isEmpty {
                guard let ticks = uint16() else { return nil }
                rr.append(Double(ticks) / 1024)
            }
        }
        guard bytes.isEmpty else { return nil }
        intervals = rr
    }
}

/// A bounded window of consecutive measured intervals, ordered oldest first.
/// The caller detects gaps in the source and resets on discontinuities.
struct HeartIntervals {
    private var rr: [Double] = []
    private var duration = 0.0

    mutating func reset() {
        rr.removeAll(keepingCapacity: true)
        duration = 0
    }

    @discardableResult
    mutating func append(seconds: Double) -> Bool {
        guard (0.30...2.0).contains(seconds),
              rr.last.map({ abs(seconds / $0 - 1) <= 0.25 }) ?? true else {
            reset()
            return false
        }
        rr.append(seconds)
        duration += seconds
        while duration > 60 { duration -= rr.removeFirst() }
        return true
    }

    /// Short-window root mean square of successive differences, milliseconds.
    /// No rhythm classification or clinical interpretation.
    var rmssd: Double? {
        guard duration >= 30, rr.count >= 20 else { return nil }
        let sum = zip(rr, rr.dropFirst()).reduce(0.0) { value, pair in
            let delta = pair.1 - pair.0
            return value + delta * delta
        }
        return 1_000 * sqrt(sum / Double(rr.count - 1))
    }
}

/// Kept independent of CoreBluetooth to exercise packet loss, time and rhythm
/// in deterministic tests. Never manufacture intervals from bpm or arrivals.
struct HeartTiming {
    static let lifetime = 3.0
    private var lastTime: Double?
    private var rate = 0.0
    private var phase = 0.0 // Turns, anchored to last notification.
    private var intervals = HeartIntervals()
    private var expectedEnd: Double?
    // Schedule the relative rhythm, never present notification arrival as
    // the moment of a beat. The absolute lag of the first batch is unknown.
    private static let delay = 1.4
    private static let halfWidth = 0.145
    private var beats: [Double] = []

    private mutating func clearIntervals() {
        intervals.reset()
        expectedEnd = nil
        beats.removeAll(keepingCapacity: true)
    }

    private func age(at now: Double) -> Double? {
        guard let lastTime else { return nil }
        let age = now - lastTime
        return age >= 0 && age < Self.lifetime ? age : nil
    }

    mutating func receive(_ data: Data, at time: Double) {
        guard time.isFinite, let measurement = HeartMeasurement(data) else {
            self = HeartTiming()
            return
        }
        let elapsed = age(at: time)
        if let elapsed, elapsed > 0 {
            // A packet isn't a beat. Keep the glow continuous across batches.
            phase = (phase + elapsed * rate / 60).truncatingRemainder(dividingBy: 1)
        } else {
            self = HeartTiming()
        }
        lastTime = time
        rate = measurement.bpm

        let batch = measurement.intervals
        guard !batch.isEmpty else { clearIntervals(); return }
        let span = batch.reduce(0, +)
        // The standard has no counter or source timestamps. Detect gross
        // omissions/repeats by comparing elapsed RR time with monotonic time.
        let budget = min(1.5, max(0.75, 60 / rate + 0.25))
        if let elapsed, elapsed > 1.75, elapsed - span > 0.65 {
            clearIntervals()
        } else if let expectedEnd, abs(expectedEnd + span - time) > budget {
            clearIntervals()
        }
        guard span <= Self.lifetime + budget else { clearIntervals(); return }
        for interval in batch {
            guard abs(interval * rate / 60 - 1) <= 0.35,
                  intervals.append(seconds: interval) else {
                clearIntervals()
                return
            }
        }
        let end = expectedEnd.map { $0 + span } ?? time
        expectedEnd = end
        var next = end - span + Self.delay
        // If even the leading edge is late we cannot play this batch intact.
        // Leave the valid RR history alone and revert to a rate-based light.
        guard next + batch[0] >= time + Self.halfWidth else {
            beats.removeAll(keepingCapacity: true)
            return
        }
        beats.removeAll { $0 < time - Self.halfWidth }
        for interval in batch {
            next += interval
            beats.append(next)
        }
    }

    func bpm(at now: Double) -> Double? { age(at: now) == nil ? nil : rate }

    func rmssd(at now: Double) -> Double? { age(at: now) == nil ? nil : intervals.rmssd }

    func rrDriven(at now: Double) -> Bool {
        guard age(at: now) != nil, let last = beats.last else { return false }
        return now <= last + 1.25 * 60 / rate
    }

    func intensity(at now: Double) -> Float {
        guard let elapsed = age(at: now) else { return 0 }
        let fade = min(1, Self.lifetime - elapsed)
        if rrDriven(at: now) {
            for beat in beats where abs(now - beat) <= Self.halfWidth {
                let u = (now - beat) / Self.halfWidth
                return Float(fade * (0.5 + 0.5 * cos(.pi * u)))
            }
            return 0
        }
        let wave = 0.5 + 0.5 * cos(2 * .pi * (phase + elapsed * rate / 60))
        return Float(fade * wave * wave * wave)
    }
}

/// Main-thread UI object. Construction never requests Bluetooth permission.
/// Scan only on explicit start, connect only to a selected named peripheral.
final class HeartSensor: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    struct Device: Identifiable {
        let id: UUID
        let name: String
    }
    enum State { case off, unavailable, scanning, connecting, connected }
    @Published private(set) var devices: [Device] = []
    @Published private(set) var selected: UUID?
    @Published private(set) var state: State = .off
    @Published private var timing = HeartTiming()
    private var manager: CBCentralManager?
    private var discovered: [UUID: CBPeripheral] = [:]
    private var target: CBPeripheral?
    private var measurement: CBCharacteristic?
    private var timeout, expiry: DispatchWorkItem?
    private static let service = CBUUID(string: "180D")
    private static let value = CBUUID(string: "2A37")
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var bpm: Double? { timing.bpm(at: now) }
    var rmssd: Double? { timing.rmssd(at: now) }
    var rrDriven: Bool { timing.rrDriven(at: now) }
    func intensity(at now: Double) -> Float { timing.intensity(at: now) }

    func start() {
        guard manager == nil else { return }
        state = .scanning
        manager = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func stop() {
        if manager?.isScanning == true { manager?.stopScan() }
        clearConnection()
        manager?.delegate = nil
        manager = nil
        state = .off
    }

    func select(_ id: UUID) {
        guard let manager, state == .scanning, manager.state == .poweredOn,
              let sensor = discovered[id] else { return }
        manager.stopScan()
        selected = id
        target = sensor
        state = .connecting
        sensor.delegate = self
        let task = DispatchWorkItem { [weak self, weak sensor] in
            guard let self, let sensor, self.target === sensor, self.state == .connecting else { return }
            self.scan()
        }
        timeout = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: task)
        manager.connect(sensor)
    }

    private func clearConnection() {
        timeout?.cancel()
        expiry?.cancel()
        timeout = nil
        expiry = nil
        if let target {
            target.delegate = nil
            if manager?.state == .poweredOn, target.state != .disconnected {
                manager?.cancelPeripheralConnection(target)
            }
        }
        measurement = nil
        target = nil
        selected = nil
        discovered.removeAll()
        devices = []
        timing = HeartTiming()
    }

    private func scan() {
        clearConnection()
        guard let manager else { return }
        guard manager.state == .poweredOn else { state = .unavailable; return }
        state = .scanning
        manager.scanForPeripherals(withServices: [Self.service])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        scan()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === manager, state == .scanning,
              discovered[peripheral.identifier] == nil,
              let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return }
        discovered[peripheral.identifier] = peripheral
        devices.append(Device(id: peripheral.identifier, name: String(name.prefix(64))))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === manager, peripheral === target else { return }
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if central === manager, peripheral === target { scan() }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        if central === manager, peripheral === target { scan() }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === target else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == Self.service })
        else { scan(); return }
        peripheral.discoverCharacteristics([Self.value], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === target, service.uuid == Self.service else { return }
        guard error == nil, let value = service.characteristics?.first(where: { $0.uuid == Self.value }),
              value.properties.contains(.notify) else { scan(); return }
        measurement = value
        peripheral.setNotifyValue(true, for: value)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral === target, characteristic === measurement else { return }
        guard error == nil, characteristic.isNotifying else { scan(); return }
        timeout?.cancel()
        timeout = nil
        state = .connected
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === target, characteristic === measurement, state == .connected else { return }
        expiry?.cancel()
        guard error == nil, let data = characteristic.value else { timing = HeartTiming(); return }
        timing.receive(data, at: now)
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.bpm == nil else { return }
            self.timing = HeartTiming()
        }
        expiry = task
        DispatchQueue.main.asyncAfter(deadline: .now() + HeartTiming.lifetime, execute: task)
    }
}
