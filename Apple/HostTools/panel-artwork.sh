#!/bin/sh
# TouchMac only. Stage both panel images before Xcode signs the bundle.
set -eu
src=${TOUCHMAC_PANEL_ARTWORK_DIR:-"$SRCROOT/Artwork/KeyboardReference"}
dst="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}"
case "$dst" in
    */TouchMac.app/Contents/Resources) ;;
    *) echo "error: Unexpected TouchMac resources directory" >&2; exit 1 ;;
esac
set -- AppleMagicKeyboard-MXCK3.png AppleMagicTrackpad-MXK93.png

# Clean checkouts can use the built-in drawing. Never silently ship it under
# the original identity or combine stale files with a partial image set.
if [ ! -d "$src" ] && [ -z "${TOUCHMAC_PANEL_ARTWORK_DIR:-}" ] &&
   [ "${PRODUCT_BUNDLE_IDENTIFIER:-}" != "io.bolin.minimaltrackpad.mac" ]; then
    for image do rm -f "$dst/$image"; done
    echo "TouchMac: using built-in panel drawings"
    exit 0
fi
for image do
    if [ ! -f "$src/$image" ]; then
        echo "error: Missing $src/$image. Both TouchMac panel images are required." >&2
        exit 1
    fi
    meta=$(/usr/bin/sips -g format -g pixelWidth -g pixelHeight "$src/$image")
    for field in 'format: png' 'pixelWidth: 1200' 'pixelHeight: 1200'; do
        echo "$meta" | grep -Fqx "  $field" || {
            echo "error: $image must be a 1200 x 1200 PNG" >&2
            exit 1
        }
    done
done
if [ "${PRODUCT_BUNDLE_IDENTIFIER:-}" = "io.bolin.minimaltrackpad.mac" ]; then
    # Keep the two approved crops together. Revalidate the key masks and the
    # contact area before changing the reference images.
    (cd "$src" && /usr/bin/shasum -a 256 -c - <<'SUMS'
05614a27b8fa58b52c89a531052b70975a5c7a3cb4db19d10e3d540dea56b235  AppleMagicKeyboard-MXCK3.png
67e2f3a8d1484ae8395b0f6cc984b001aa64556fe9f5eeb170e12efac735a2d5  AppleMagicTrackpad-MXK93.png
SUMS
    ) || { echo "error: TouchMac panel artwork does not match the approved pair." >&2; exit 1; }
fi
mkdir -p "$dst"
for image do
    /bin/cp -X "$src/$image" "$dst/$image"
    /usr/bin/cmp "$src/$image" "$dst/$image"
done
