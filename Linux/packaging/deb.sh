#!/bin/sh
set -eu
binary=$1
out=$2
arch=${3:-$(dpkg --print-architecture)}
case "$arch" in
    amd64|arm64) ;;
    *) echo "Expected amd64 or arm64" >&2; exit 1;;
esac
read -r release build < ../VERSION
version="$release.$build-1"
stage=$(mktemp -d "$out/stage.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
chmod 755 "$stage"
mkdir -p "$stage/DEBIAN"
install -Dm755 "$out/mirror-guard" "$stage/usr/lib/minimal-trackpad/mirror-guard"
install -Dm755 "$binary" "$stage/usr/bin/minimal-trackpad"
if [ "$(dpkg --print-architecture)" = "$arch" ]; then
    strip --strip-unneeded "$stage/usr/bin/minimal-trackpad"
else
    case "$arch" in
        amd64) x86_64-linux-gnu-strip --strip-unneeded "$stage/usr/bin/minimal-trackpad";;
        arm64) aarch64-linux-gnu-strip --strip-unneeded "$stage/usr/bin/minimal-trackpad";;
    esac
fi
install -Dm644 packaging/minimal-trackpad.desktop "$stage/usr/share/applications/minimal-trackpad.desktop"
install -Dm644 packaging/minimal-trackpad.svg "$stage/usr/share/icons/hicolor/scalable/apps/minimal-trackpad.svg"
install -Dm644 packaging/69-minimal-trackpad.rules "$stage/usr/lib/udev/rules.d/69-minimal-trackpad.rules"
doc="$stage/usr/share/doc/minimal-trackpad"
install -Dm644 ../LICENSE "$doc/copyright"
install -m644 art/Rive-LICENSE art/OFL.txt README.md "$doc/"
cat > "$stage/DEBIAN/control" <<EOF
Package: minimal-trackpad
Version: $version
Architecture: $arch
Section: utils
Priority: optional
Maintainer: Minimal Trackpad <noreply@users.noreply.github.com>
Homepage: https://github.com/qu-bl/mac-trackpad
Installed-Size: $(du -sk "$stage/usr" | cut -f1)
Depends: libc6 (>= 2.38), libgcc-s1, libstdc++6 (>= 14), libglib2.0-0t64, libatspi2.0-0t64, libx11-6, libxtst6, libcairo2, libssl3t64
Recommends: at-spi2-core, udev
Suggests: adb, scrcpy, avahi-daemon, bluez, usbmuxd, libusbmuxd-2.0-7, xwayland, xdg-desktop-portal
Description: Minimal Trackpad receiver for the Linux desktop
 Control a Linux desktop with a phone or tablet over USB or a paired
 wireless connection. Includes a native Rive status panel.
EOF
dpkg-deb --root-owner-group -Zxz -z6 --build "$stage" "$out/minimal-trackpad_${version}_$arch.deb"
