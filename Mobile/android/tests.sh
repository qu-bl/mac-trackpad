#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
studio_root="${ANDROID_STUDIO_ROOT:-/Applications/Android Studio.app/Contents}"
export JAVA_HOME="${JAVA_HOME:-$studio_root/jbr/Contents/Home}"
export PATH="$JAVA_HOME/bin:$PATH"
sdk_root="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
platform="${PAD_ANDROID_JAR:-$sdk_root/platforms/android-36/android.jar}"
zxing="${ZXING_CORE:-$studio_root/plugins/android/lib/core-3.5.0.jar}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
javac --release 8 -encoding UTF-8 -Xlint:-options -cp "$platform:$zxing" \
    -d "$work" src/io/bolin/trackpadusb/*.java test/io/bolin/trackpadusb/*.java
java -cp "$work:$platform:$zxing" io.bolin.trackpadusb.WireTest
python3 -B test/tls.py "$work:$platform:$zxing"
