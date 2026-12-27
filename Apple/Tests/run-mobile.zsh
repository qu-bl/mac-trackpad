#!/bin/zsh
set -eu
cd "${0:A:h}/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 -B Tests/TestMobileWiFi.py
python3 -B Tests/replay-usb.py
swiftc -parse-as-library Sources/{Wire,Wireless,NativeUSB}.swift Tests/NativeUSBChecks.swift -o "$tmp/native"
"$tmp/native"
swiftc -parse-as-library Sources/{ControllerUSBRegistry,Wire,Wireless,NativeUSB}.swift Tests/ControllerSlots.swift -o "$tmp/slots"
"$tmp/slots"
swiftc -parse-as-library Sources/{ControllerUSBRegistry,Wire,Wireless,NativeUSB,RemoteKeyboard,MobileFrames,MobilePairing}.swift Tests/MobileBLE.swift -o "$tmp/mobile-ble"
"$tmp/mobile-ble"
swiftc -parse-as-library Sources/{Wire,Wireless}.swift Tests/RoutingSmoke.swift -o "$tmp/apple-routing"
"$tmp/apple-routing"
swiftc Sources/InputArbiter.swift Tests/Unified/main.swift -o "$tmp/arbiter"
"$tmp/arbiter"
python3 -B Tests/replay-keyboard.py
swiftc Sources/{RemoteKeyboard,Wire,MobileFrames}.swift Tests/Frames/main.swift -o "$tmp/frames"
"$tmp/frames"
sh Tests/panel-artwork.sh
swiftc Sources/{Wire,RemoteKeyboard}.swift Tests/Keyboard/main.swift -o "$tmp/keyboard"
"$tmp/keyboard"
if [[ -d Artwork/KeyboardReference ]]; then
    cp Artwork/KeyboardReference/AppleMagicKeyboard-MXCK3.png "$tmp/"
    swiftc -parse-as-library Sources/RemoteKeyboard.swift Tests/Keyboard/Masks.swift -o "$tmp/masks"
    "$tmp/masks"
fi
