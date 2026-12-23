#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export SRCROOT="$tmp/clean" TARGET_BUILD_DIR="$tmp/build"
export UNLOCALIZED_RESOURCES_FOLDER_PATH=TouchMac.app/Contents/Resources
export PRODUCT_BUNDLE_IDENTIFIER=io.bolin.minimaltrackpad.mac
src="$SRCROOT/Artwork/KeyboardReference"
dst="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
keyboard=AppleMagicKeyboard-MXCK3.png
pad=AppleMagicTrackpad-MXK93.png
unset TOUCHMAC_PANEL_ARTWORK_DIR
stage() { /bin/sh HostTools/panel-artwork.sh; }
reject() {
    if stage >"$tmp/result" 2>&1; then
        echo "unexpected success for $1" >&2
        exit 1
    fi
    grep -q 'error:' "$tmp/result"
}
reject 'missing images'
mkdir -p "$src"
touch "$src/$keyboard"
reject 'incomplete bundle'
if [ -d Artwork/KeyboardReference ]; then
    cp "Artwork/KeyboardReference/$keyboard" "Artwork/KeyboardReference/$pad" "$src/"
    stage
    cmp "$src/$keyboard" "$dst/$keyboard"
    cmp "$src/$pad" "$dst/$pad"
    cp "$src/$pad" "$src/$keyboard"
    reject 'swapped image'
fi
export PRODUCT_BUNDLE_IDENTIFIER=example.local.pad.mac
mv "$src" "$tmp/images"
mkdir -p "$dst"
touch "$dst/$keyboard" "$dst/$pad"
stage
test ! -e "$dst/$keyboard" && test ! -e "$dst/$pad" || exit 1
export TOUCHMAC_PANEL_ARTWORK_DIR="$tmp/missing"
reject 'explicit directory missing'
echo 'PASS: complete reference pair, missing or mixed originals, clean self-build and explicit override'
