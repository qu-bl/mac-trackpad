#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -f "$work/logos.zip" "$work/mark.png"; rmdir "$work"' EXIT
curl --fail --location --silent --show-error --max-time 30 https://brand.github.com/GitHub_Logos.zip -o "$work/logos.zip"
/usr/bin/unzip -p "$work/logos.zip" 'GitHub Logos/PNG/GitHub_Invertocat_White.png' > "$work/mark.png"
test -s "$work/mark.png"
cp "$work/mark.png" Sources/GitHub_Invertocat_White.png
