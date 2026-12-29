#!/usr/bin/env bash
# Optional. Install upstream scrcpy/adb in a user-only directory, never in PATH.
set -euo pipefail
umask 077
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) platform=macos-aarch64
    sha=d17e8898825532316eb8b15fb1cd2a2c23059d621b1d5ff5918469c7b2ecf454 ;;
  Darwin-x86_64) platform=macos-x86_64
    sha=52abe47b42f851d0514c123fee6973e7973603a4f9fa61edadc77aac710daecc ;;
  Linux-x86_64) platform=linux-x86_64
    sha=b5a13b73dd82d39dd2816b68e28c2f1ef8944d116b29b21b7f0ffd4cda174a9d ;;
  *) echo '请从系统软件源安装 scrcpy 与 adb。' >&2; exit 1 ;;
esac
name=scrcpy-$platform-v5.2
base="$HOME/.local/share/minimal-trackpad"
dest="$base/scrcpy-5.2"
mkdir -p "$base"
if [[ -e "$dest" || -L "$dest" ]]; then
  echo "已存在 $dest，未覆盖。"
  exit 1
fi
tmp=$(mktemp -d "$base/.setup.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
curl --proto '=https' --proto-redir '=https' -fLsS --retry 2 \
  "https://github.com/Genymobile/scrcpy/releases/download/v5.2/$name.tar.gz" -o "$tmp/tools.tgz"
cd "$tmp"
if command -v sha256sum >/dev/null; then
  echo "$sha  tools.tgz" | sha256sum -c -
else
  echo "$sha  tools.tgz" | shasum -a 256 -c -
fi
tar -xzf tools.tgz
test -x "$name/adb" && test -x "$name/scrcpy" && test -s "$name/scrcpy-server" || exit 1
"$name/scrcpy" --version
mv "$name" "$dest"
echo "已安装到 $dest。"
