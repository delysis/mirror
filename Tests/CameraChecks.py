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
(out / "main.swift").write_text(src + "\n" + Path("Tests/CameraProbe.txt").read_text())
