#!/bin/zsh
set -eu
cd "${0:A:h}/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -warnings-as-errors Sources/MirrorDisplay.swift Tests/MirrorDisplayTests.swift -o "$tmp/display"
"$tmp/display"
for name in MirrorSelection MirrorTransfer MirrorDrag; do
    swiftc -warnings-as-errors Sources/Mirror{Drag,Selection,Transfer,Destination,Display}.swift "Tests/${name}Tests.swift" -o "$tmp/test"
    "$tmp/test"
done
swiftc -warnings-as-errors Sources/Mirror{Control,Stream}.swift Tests/MirrorProtocolTests.swift -o "$tmp/protocol"
"$tmp/protocol"
swiftc -target "$(uname -m)-apple-macosx26.6" -swift-version 5 -warnings-as-errors \
    Sources/Mirror*.swift Tests/MirrorWindowTests.swift -o "$tmp/window"
"$tmp/window"
