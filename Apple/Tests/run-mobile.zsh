#!/bin/zsh
set -eu
cd "${0:A:h}/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 -B Tests/TestMobileWiFi.py
swiftc -parse-as-library Sources/{ControllerUSBRegistry,Wire,Wireless,NativeUSB}.swift Tests/ControllerSlots.swift -o "$tmp/slots"
"$tmp/slots"
swiftc -parse-as-library Sources/{ControllerUSBRegistry,Wire,Wireless,NativeUSB,RemoteKeyboard,MobileFrames,MobilePairing}.swift Tests/MobileBLE.swift -o "$tmp/mobile-ble"
"$tmp/mobile-ble"
swiftc -parse-as-library Sources/{Wire,Wireless}.swift Tests/RoutingSmoke.swift -o "$tmp/apple-routing"
"$tmp/apple-routing"
swiftc Sources/InputArbiter.swift Tests/Unified/main.swift -o "$tmp/arbiter"
"$tmp/arbiter"
python3 -B Tests/replay-keyboard.py
