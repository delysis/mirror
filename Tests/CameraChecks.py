from pathlib import Path
dir = Path("build/tests")
src = Path("Sources/Camera.swift").read_text()
src = src.replace("AVCaptureDevice.authorizationStatus(for: .video)", "Probe.status").replace("AVCaptureDevice.requestAccess(for: .video)", "Probe.request")
a = src.index("    func startSession() {")
b = src.index("    func captureOutput(",a)
src = src[:a] + """    func startSession() { if !isCancelled { Probe.starts += 1 } }
    func stopSession() { Probe.stops += 1 }

""" + src[b:]
for banned in ("startRunning(", "requestAccess(", "AVCaptureDeviceInput(", "DiscoverySession("):
    assert banned not in src
(dir / "main.swift").write_text(src + "\n" + Path("Tests/CameraProbe.txt").read_text())
