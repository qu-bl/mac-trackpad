#!/usr/bin/env bash
# Offline build, using only the Android SDK and JDK.
set -euo pipefail
cd "$(dirname "$0")"
if [[ -f ../../Scripts/version.py ]]; then python3 ../../Scripts/version.py --check; fi
sdk_root="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
studio_root="${ANDROID_STUDIO_ROOT:-/Applications/Android Studio.app/Contents}"
export JAVA_HOME="${JAVA_HOME:-$studio_root/jbr/Contents/Home}"
export PATH="$JAVA_HOME/bin:$PATH"
platform="${PAD_ANDROID_JAR:-$sdk_root/platforms/android-36/android.jar}"
tools="${PAD_BUILD_TOOLS:-$sdk_root/build-tools/36.0.0}"
for need in "$tools/aapt2" "$tools/d8" "$tools/apksigner" "$tools/zipalign" "$platform"; do
    [[ -r "$need" ]] || { echo "缺少构建依赖 $need" >&2; exit 1; }
done
assets=../shared
for required in index.html app.js app.css support.css support.js motion.js keyboard.js gestures.js keyboard.css hand.js hand-data.js icon.png; do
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
python3 ../support.py "$tmp/assets"
cp "$assets/icon.png" "$tmp/res/drawable-nodpi/ic_pad.png"
"$tools/aapt2" compile --dir "$tmp/res" -o "$tmp/resources.zip"
"$tools/aapt2" link -I "$platform" --manifest AndroidManifest.xml -A "$tmp/assets" \
    -o "$tmp/unsigned.apk" "$tmp/resources.zip"
javac --release 8 -encoding UTF-8 -Xlint:-options -cp "$platform" \
    -d "$tmp/classes" src/io/bolin/trackpadusb/*.java
jar cf "$tmp/pad.jar" -C "$tmp/classes" .
"$tools/d8" --min-api 26 --lib "$platform" --output "$tmp/dex" "$tmp/pad.jar"
(cd "$tmp/dex"; zip -q -j ../unsigned.apk classes*.dex)
"$tools/zipalign" -f -p 4 "$tmp/unsigned.apk" "$tmp/aligned.apk"
name=$(python3 - <<'VERSION_PY'
import xml.etree.ElementTree as ET
manifest = ET.parse('AndroidManifest.xml').getroot()
ns = '{http://schemas.android.com/apk/res/android}'
print('MinimalTrackpad-' + manifest.attrib[ns+'versionName'] + '-' + manifest.attrib[ns+'versionCode'])
VERSION_PY
)
variant=-debug
if [[ "${PAD_RELEASE:-0}" == 1 ]]; then
    : "${PAD_KEYSTORE:?Provide a release keystore}" "${PAD_SIGNING_PASSWORD:?Provide the keystore password}" "${PAD_ALIAS:?Provide the key alias}"
    [[ "$PAD_ALIAS" != androiddebugkey ]] || exit 1
    signer=(--ks "$PAD_KEYSTORE" --ks-key-alias "$PAD_ALIAS" --ks-pass env:PAD_SIGNING_PASSWORD)
    variant=
elif [[ -n "${PAD_KEYSTORE:-}" ]]; then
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
apk="$out/$name$variant.apk"
"$tools/apksigner" sign "${signer[@]}" --v4-signing-enabled false --out "$tmp/signed.apk" "$tmp/aligned.apk"
"$tools/apksigner" verify --verbose "$tmp/signed.apk"
"$tools/zipalign" -c -p 4 "$tmp/signed.apk"
mv -f "$tmp/signed.apk" "$apk"
shasum -a 256 "$apk"

if [[ "${PAD_RELEASE:-0}" == 1 && -n "${BUNDLETOOL:-}" ]]; then
    bundle="$tmp/$name.aab"
    "$tools/aapt2" link --proto-format -I "$platform" --manifest AndroidManifest.xml -A "$tmp/assets" \
        -o "$tmp/proto.apk" "$tmp/resources.zip"
    mkdir -p "$tmp/base"/{manifest,dex}
    unzip -q "$tmp/proto.apk" -d "$tmp/base"
    mv "$tmp/base/AndroidManifest.xml" "$tmp/base/manifest/"
    cp "$tmp/dex/"*.dex "$tmp/base/dex/"
    (cd "$tmp/base"; zip -q -r ../base.zip manifest dex res assets resources.pb)
    java -jar "$BUNDLETOOL" build-bundle --modules="$tmp/base.zip" --output="$bundle"
    jarsigner -keystore "$PAD_KEYSTORE" -storepass:env PAD_SIGNING_PASSWORD -digestalg SHA-256 "$bundle" "$PAD_ALIAS"
    jarsigner -verify "$bundle"
    java -jar "$BUNDLETOOL" validate --bundle="$bundle"
    mv -f "$bundle" "$out/$name.aab"
    shasum -a 256 "$out/$name.aab"
fi
