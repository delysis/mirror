import sys
from pathlib import Path

out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("build/tests")
out.mkdir(parents=True, exist_ok=True)
src = Path("Sources/Camera.swift").read_text()
src = src.replace("AVCaptureDevice.authorizationStatus(for: .video)", "Probe.status").replace("AVCaptureDevice.requestAccess(for: .video)", "Probe.request")
a = src.index("    func startSession() {")
b = src.index("    func captureOutput(",a)
src = src[:a] + """    func startSession() { if !isCancelled { Probe.didStart() } }
    func stopSession() { Probe.didStop() }

""" + src[b:]
for banned in ("startRunning(", "requestAccess(", "AVCaptureDeviceInput(", "DiscoverySession("):
    assert banned not in src
timing = """
func checkCaptureTiming() {
    let host=CMClockGetHostTimeClock()
    func stamp(_ seconds:Double)->CMTime {CMTime(seconds:seconds,preferredTimescale:60000)}
    var mac=CaptureTiming(),phone=CaptureTiming()
    let a=mac.measurement(stamp(80),clock:host,delivery:80.015)
    let b=phone.measurement(stamp(80),clock:host,delivery:80.126)
    precondition(a==80 && a==b)
    let duplicate=phone.measurement(stamp(80),clock:host,delivery:80.158)
    precondition(duplicate==80.158)
    var previous=duplicate
    for n in 1...8 {
        let exposure=80+Double(n)/30
        let time=phone.measurement(stamp(exposure),clock:host,delivery:exposure+0.158)
        precondition(time>previous && time<=exposure+0.158)
        previous=time
    }
    precondition(abs(previous-(80+8.0/30))<0.00001)
    precondition(mac.measurement(stamp(79.99),clock:host,delivery:80.04)==80.04)
    precondition(mac.measurement(stamp(80.06),clock:nil,delivery:80.07)==80.07)
    var epoch=stamp(80.09)
    epoch.epoch=1
    for bad in [CMTime.invalid,.indefinite,.positiveInfinity,epoch,stamp(0.1),stamp(81)] {
        var stream=CaptureTiming()
        precondition(stream.measurement(bad,clock:host,delivery:80.1)==80.1)
        precondition(stream.measurement(.invalid,clock:host,delivery:80.1)>80.1)
    }
    print("PASS shared host timestamps, unequal latencies, invalid and repeated PTS, monotonic recovery")
}
checkCaptureTiming()
"""
(out / "main.swift").write_text(src + "\n" + timing + Path("Tests/CameraProbe.txt").read_text())
