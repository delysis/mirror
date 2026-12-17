#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/tests
swiftc -swift-version 5 -D SENSOR_LINK_LOOPBACK Sources/SensorLink.swift Tests/SensorLinkChecks.swift -o build/tests/sensor-link
build/tests/sensor-link
