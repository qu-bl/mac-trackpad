#!/usr/bin/env bash
# Offline build, using only the Android SDK, JDK and ZXing Core.
set -euo pipefail
cd "$(dirname "$0")"
sdk_root="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
studio_root="${ANDROID_STUDIO_ROOT:-/Applications/Android Studio.app/Contents}"
export JAVA_HOME="${JAVA_HOME:-$studio_root/jbr/Contents/Home}"
export PATH="$JAVA_HOME/bin:$PATH"
platform="${PAD_ANDROID_JAR:-$sdk_root/platforms/android-35/android.jar}"
tools="${PAD_BUILD_TOOLS:-$sdk_root/build-tools/35.0.0}"
zxing="${ZXING_CORE:-$studio_root/plugins/android/lib/core-3.5.0.jar}"
for need in "$tools/aapt2" "$tools/d8" "$tools/apksigner" "$tools/zipalign" "$platform" "$zxing"; do
    [[ -r "$need" ]] || { echo "缺少构建依赖 $need" >&2; exit 1; }
done
[[ "$(shasum -a 256 "$zxing" | cut -d' ' -f1)" = '9be8c1e5d2d2a155da6f64d3071128bb54d2c7725913079a3f7ca530bc9baedc' ]] ||
    { echo '需要 ZXing Core 3.5.0 原始构件。' >&2; exit 1; }
assets=../shared
for required in index.html app.js app.css motion.js keyboard.js gestures.js keyboard.css hand.js hand-data.js icon.png; do
    [[ -s "$assets/$required" ]] || { echo "缺少 $assets/$required" >&2; exit 1; }
done
if find "$assets" -type l | grep -q .; then echo '请使用普通资源文件。' >&2; exit 1; fi
out="${PAD_ANDROID_OUT:-$PWD/build}"
mkdir -p "$out"
out="$(cd "$out"; pwd)"
tmp="$(mktemp -d "$out/.build.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp"/{classes,dex,res/drawable-nodpi,assets}
cp -R res/. "$tmp/res/"
for item in "$assets"/*.js "$assets"/*.css "$assets"/index.html "$assets"/*.png "$assets"/*.txt; do
    cp "$item" "$tmp/assets/"
done
python3 support/package.py "$tmp/assets"
cp -R notices "$tmp/assets/"
cp "$assets/icon.png" "$tmp/res/drawable-nodpi/ic_pad.png"
"$tools/aapt2" compile --dir "$tmp/res" -o "$tmp/resources.zip"
"$tools/aapt2" link -I "$platform" --manifest AndroidManifest.xml -A "$tmp/assets" \
    -o "$tmp/unsigned.apk" "$tmp/resources.zip"
javac --release 8 -encoding UTF-8 -Xlint:-options -cp "$platform:$zxing" \
    -d "$tmp/classes" src/io/bolin/trackpadusb/*.java
jar cf "$tmp/pad.jar" -C "$tmp/classes" .
"$tools/d8" --min-api 26 --lib "$platform" --output "$tmp/dex" "$tmp/pad.jar" "$zxing"
(cd "$tmp/dex"; zip -q -j ../unsigned.apk classes*.dex)
"$tools/zipalign" -f -p 4 "$tmp/unsigned.apk" "$tmp/aligned.apk"
if [[ -n "${PAD_KEYSTORE:-}" ]]; then
    # Provide the existing test-keystore password via stdin, never place it in the source.
    signer=(--ks "$PAD_KEYSTORE" --ks-pass stdin)
else
    # The disposable development key lives outside the project tree.
    debug="${PAD_DEBUG_DIR:-$HOME/.android/bolin-pad}"
    mkdir -p "$debug"
    if [[ ! -e "$debug/debug.p12" ]]; then
        (umask 077; keytool -genkeypair -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 3650 \
            -storetype PKCS12 -keystore "$debug/debug.p12" -storepass android -keypass android \
            -dname 'CN=Android Debug,O=Android,C=US')
    fi
    signer=(--ks "$debug/debug.p12" --ks-pass pass:android)
fi
apk="$out/MinimalTrackpad-1.0-130-debug.apk"
"$tools/apksigner" sign "${signer[@]}" --v4-signing-enabled false --out "$tmp/signed.apk" "$tmp/aligned.apk"
"$tools/apksigner" verify --verbose "$tmp/signed.apk"
"$tools/zipalign" -c -p 4 "$tmp/signed.apk"
mv -f "$tmp/signed.apk" "$apk"
shasum -a 256 "$apk"
