#!/usr/bin/env bash
# Disposable, isolated GitHub-hosted Linux runner only. Never target a user's devices.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]
cd "$(dirname "$0")/../.."
root=$PWD
work=$(mktemp -d)
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"
export ANDROID_AVD_HOME="$work/avd"
mkdir -p "$ANDROID_AVD_HOME" "$HOME/.android"
if ! command -v xwininfo >/dev/null || ! command -v Xvfb >/dev/null || ! python3 -c "import ctypes; ctypes.CDLL('libXtst.so.6')"; then
  sudo apt-get update -qq
  sudo apt-get install -y xvfb x11-utils libxtst6
fi
cleanup() {
  for child in "${emu:-}" "${screen:-}"; do
    if [[ -n "$child" ]]; then
      kill "$child" 2>/dev/null || true
      wait "$child" 2>/dev/null || true
    fi
  done
  rm -rf "$work"
}
trap cleanup EXIT
image='system-images;android-35;google_apis;x86_64'
if [[ ! -e /dev/kvm ]]; then echo "KVM unavailable"; exit 1; fi
if [[ ! -w /dev/kvm ]]; then
  if command -v setfacl >/dev/null; then
    sudo setfacl -m "u:$(id -un):rw" /dev/kvm
  else
    sudo chgrp "$(id -gn)" /dev/kvm
    sudo chmod g+rw /dev/kvm
  fi
fi
sdkmanager --install "emulator" "$image" </dev/null > "$work/install.log" || { tail -c 650 "$work/install.log"; exit 1; }
echo no | avdmanager create avd --name pad_mirror --package "$image" --device pixel_5 >/dev/null
adb start-server
emulator -avd pad_mirror -port 5554 -no-snapshot -no-audio -no-window -gpu swiftshader \
  -no-boot-anim -cores 2 -memory 3072 -accel on > "$work/emulator.log" 2>&1 &
emu=$!
export DISPLAY=:92 SDL_AUDIODRIVER=dummy SDL_VIDEODRIVER=x11
Xvfb :92 -screen 0 1280x1024x24 > "$work/x.log" 2>&1 &
screen=$!
bash Mirror/install-tools.sh
# Instantiate the actual panel in the empty virtual display. No device is selected.
cd Linux
/usr/bin/python3 -B - <<'PY'
import tkinter as tk
import mirror
loop = tk.Tk.mainloop
def check(root):
    root.update_idletasks()
    widgets = []
    def walk(parent):
        for child in parent.winfo_children():
            if child.winfo_class() == "TButton":
                widgets.append(child)
            walk(child)
    walk(root)
    names = {b.cget("text"): b for b in widgets}
    assert names["开启镜像"].instate(["disabled"]) and "连接" in names
    root.after(50, root.destroy)
    loop(root)
tk.Tk.mainloop = check
mirror.main()
print("PASS Linux desktop panel starts with mirroring disabled")
PY
cd "$root"
# The production tree and APK stay untouched. Only the copy gets a synthetic USB peer.
mkdir "$work/fixture"
cp -R Mobile "$work/fixture/"
app="$work/fixture/Mobile/android"
src="$app/src/io/bolin/trackpadusb"
cp Mirror/emulator/EmulatedCable.java "$src/"
python3 - "$src/Connections.java" "$app/AndroidManifest.xml" <<'PY'
import sys
from pathlib import Path
def insert(path, old, new):
    path = Path(path)
    text = path.read_text()
    assert text.count(old) == 1
    path.write_text(text.replace(old, new))
insert(sys.argv[1], '        running = true;', '''        running = true;
        usb = EmulatedCable.connect(activity, this);
        usbBegan = now();
        usb.start();''')
insert(sys.argv[2], '<application ', '<application android:debuggable="true" ')
insert(Path(sys.argv[1]).with_name('PadActivity.java'), '        super.onCreate(state);', '''        super.onCreate(state);
        getPreferences(MODE_PRIVATE).edit().putBoolean(INTRO, true).apply();
        IntentFilter tests = new IntentFilter("io.bolin.trackpadusb.TEST_REMOVE_TASK");
        tests.addAction("io.bolin.trackpadusb.TEST_RECREATE");
        registerReceiver(testActions, tests, Context.RECEIVER_EXPORTED);
        if (getLastNonConfigurationInstance() != null) android.util.Log.i("MirrorCheck", "reattached");''')
insert(Path(sys.argv[1]).with_name('PadActivity.java'), '    @Override protected void onDestroy() {', '''    private final BroadcastReceiver testActions = new BroadcastReceiver() {
        public void onReceive(Context c, Intent i) {
            if ("io.bolin.trackpadusb.TEST_RECREATE".equals(i.getAction())) recreate();
            else finishAndRemoveTask();
        }
    };
    @Override protected void onDestroy() {
        unregisterReceiver(testActions);''')
PY
PAD_ANDROID_OUT="$work/test" bash "$app/build.sh"
for i in $(seq 1 140); do
  if ! kill -0 "$emu"; then tail -30 "$work/emulator.log"; exit 1; fi
  if [[ "$(adb -s emulator-5554 shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then break; fi
  sleep 2
done
[[ "$(adb -s emulator-5554 shell getprop sys.boot_completed | tr -d '\r')" == 1 ]] || { tail -30 "$work/emulator.log"; exit 1; }
adb -s emulator-5554 shell input keyevent KEYCODE_WAKEUP
adb -s emulator-5554 shell wm dismiss-keyguard
# A fresh disposable AVD has no previously completed full-screen tutorial.
# Seed just that tutorial state, without changing any app or debug permissions.
adb -s emulator-5554 shell settings put secure immersive_mode_confirmations confirmed
adb -s emulator-5554 install "$work"/test/*.apk
python3 -B "$root/Mirror/emulator/check.py" || {
  adb -s emulator-5554 logcat -d -b crash | tail -40
  adb -s emulator-5554 logcat -d | grep -E 'connectto|startForeground|EmulatedCable|AndroidRuntime|scrcpy|trackpadusb' | tail -25 || true
  xwininfo -root -tree | head -25 || true
  adb -s emulator-5554 shell dumpsys activity activities | grep -E 'topResumedActivity|mResumedActivity|mCurrentFocus' | head || true
  exit 1
}
