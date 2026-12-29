#!/usr/bin/env python3
"""Physical NX721J smoke test. Requires an unlocked, USB-authorized phone.

    python3 Mobile/android/test/nx721j.py
    python3 Mobile/android/test/nx721j.py --install /path/to/test.apk --launch
    python3 Mobile/android/test/nx721j.py --wait-mirror 60 --stop

Default is a read-only package fingerprint. Set ANDROID_HOME, JAVA_HOME or
PAD_BUILD_TOOLS if the SDK tools are not on PATH. Start mirroring explicitly
from the Mac when prompted. Keep the phone idle and do not accept any dialogs
on the script's behalf. No screen recordings, screenshots, UI files, device
IDs or input logs are retained. Only the test app's APK is staged temporarily.

A visible WebView proves that the Android surface returned. It does not prove
pointer delivery, support-page timing, a live video frame or file dragging.
"""
import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
from xml.etree import ElementTree

PKG = 'io.bolin.trackpadusb'
PAD = PKG + '/.PadActivity'
NOTICE = '处于镜像模式中，无法使用触摸板和键盘。'
STOP = '停止镜像'


class CheckError(Exception):
    pass


def require(condition, message):
    if not condition:
        raise CheckError(message)


def tool(name):
    sdk = Path(os.getenv('ANDROID_SDK_ROOT') or os.getenv('ANDROID_HOME') or
               (Path.home() / 'Library/Android/sdk'))
    if name == 'adb':
        candidates = [os.getenv('ADB'), shutil.which(name), sdk / 'platform-tools' / name]
    else:
        root = os.getenv('PAD_BUILD_TOOLS')
        candidates = [Path(root) / name] if root else [shutil.which(name)] + [
            d / name for d in sorted((sdk / 'build-tools').glob('*'), reverse=True)]
    for path in candidates:
        if path and os.path.isfile(path) and os.access(path, os.X_OK):
            return str(path)
    raise CheckError('Required executable unavailable: ' + name)


def run(args, timeout=12):
    # Do not include command arguments, device serials or tool output in errors.
    try:
        p = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           timeout=timeout, stdin=subprocess.DEVNULL, check=False)
    except (OSError, subprocess.TimeoutExpired):
        raise CheckError('Tool unavailable or timed out. Check USB, SDK and JDK.') from None
    if p.returncode and Path(args[0]).name == 'adb':
        error = p.stderr.lower()
        if b'operation not permitted' in error or b'cannot connect to daemon' in error:
            raise CheckError('无法连接这台 Mac 的 ADB 服务，请检查本机进程的访问权限。')
        if b'unauthorized' in error:
            raise CheckError('安卓尚未允许这台 Mac 调试，未对手机操作。')
        if b'no devices' in error or b'no device' in error or b'offline' in error:
            raise CheckError('未找到在线的 USB 调试设备。')
    require(p.returncode == 0, 'Tool failed. Check USB authorization, SDK and JDK.')
    return p.stdout


def apk_identity(path):
    manifest = run([tool('aapt2'), 'dump', 'badging', str(path)])
    header = re.search(rb"^package: name='([^']+)' versionCode='([0-9]+)'", manifest, re.M)
    require(header and header[1] == PKG.encode(), 'Wrong or unreadable package. Update refused.')
    signed = run([tool('apksigner'), 'verify', '--print-certs', str(path)], timeout=30)
    signers = re.findall(rb'^Signer #[0-9]+ certificate SHA-256 digest: ([0-9a-fA-F]{64})\s*$',
                         signed, re.M)
    require(len(signers) == 1, 'Expected exactly one verified APK signer.')
    return int(header[2]), signers[0].lower()


def fingerprint(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1 << 20), b''):
            digest.update(block)
    return digest.hexdigest()


def wait_for(condition, seconds, message):
    deadline = time.monotonic() + seconds
    while True:
        if condition():
            return
        require(time.monotonic() < deadline, message)
        time.sleep(.25)


def inspect_xml(data, mirrored):
    begin = data.find(b'<hierarchy')
    end = data.rfind(b'</hierarchy>')
    require(0 <= begin < end and len(data) <= 4 << 20 and b'<!' not in data,
            'Inaccessible phone UI. Check that the app is visible.')
    try:
        root = ElementTree.fromstring(data[begin:end + len(b'</hierarchy>')])
    except ElementTree.ParseError:
        raise CheckError('Unreadable phone UI.') from None
    nodes = list(root.iter('node'))
    require(nodes and all(n.get('package') == PKG for n in nodes),
            'Unexpected window or overlay. No input sent.')
    title = any(n.get('content-desc') == NOTICE for n in nodes)
    buttons = [n for n in nodes if n.get('text') == STOP]
    web = any(n.get('class') == 'android.webkit.WebView' for n in nodes)
    if not mirrored:
        require(web and not title and not buttons, 'WebView not restored after Stop.')
        return
    require(title and not web and len(buttons) == 1 and buttons[0].get('clickable') == 'true'
            and buttons[0].get('enabled') == 'true', 'Missing or ambiguous mirror notice or Stop.')
    def bounds(node):
        m = re.fullmatch(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', node.get('bounds', ''))
        require(m, 'Missing UI bounds.')
        return tuple(map(int, m.groups()))
    a, b, c, d = bounds(nodes[0])
    x, y, u, v = bounds(buttons[0])
    require(0 <= a <= x < u <= c <= 32768 and 0 <= b <= y < v <= d <= 32768,
            'Stop is outside the app.')
    return (x + u) // 2, (y + v) // 2


# Classify focus on-device. Never emit the name or contents of another app.
FOCUS = """f=$(dumpsys window | grep -m 1 'mCurrentFocus=')
case "$f" in
    *' io.bolin.trackpadusb/.PadActivity}'*|*' io.bolin.trackpadusb/.PadActivity '*|*' io.bolin.trackpadusb/io.bolin.trackpadusb.PadActivity}'*) echo pad ;;
    *launcher*|*Launcher*) echo home ;;
    *) echo other ;;
esac"""
SERVICE = """dumpsys activity services io.bolin.trackpadusb |
    grep -E 'ServiceRecord.*MirrorService|isForeground=true|ACTIVITY MANAGER SERVICES'"""
DISPLAY = """devices=$(dumpsys display | grep -F 'DisplayDeviceInfo{')
case "$devices" in
    *'DisplayDeviceInfo{"scrcpy"'*) echo yes ;;
    *'DisplayDeviceInfo{'*) echo no ;;
esac"""


class Phone:
    def __init__(self):
        self.adb = tool('adb')
        self.serial = self.usb_id()
        self.verify_device()

    def usb_id(self):
        serial = run([self.adb, '-d', 'get-serialno']).strip()
        require(re.fullmatch(rb'[a-zA-Z0-9._-]{1,128}', serial) and serial != b'unknown',
                'Connect one authorized physical USB device.')
        return serial.decode('ascii')

    def cmd(self, *args, timeout=12):
        return run([self.adb, '-s', self.serial, *args], timeout)

    def shell(self, command):
        return self.cmd('exec-out', command).strip()

    def verify_device(self):
        require(self.usb_id() == self.serial and self.shell('getprop ro.product.model') == b'NX721J'
                and self.shell('am get-current-user') == b'0',
                'Expected the same USB NX721J with primary user active.')

    def installed(self, destination):
        result = self.shell('pm path --user 0 ' + PKG).splitlines()
        require(len(result) == 1 and result[0].startswith(b'package:'),
                'Expected an existing single APK install. No action taken.')
        source = result[0][8:].decode('ascii', 'replace')
        require(re.fullmatch(r'/data/app/[A-Za-z0-9_./=~+-]+/base\.apk', source)
                and '..' not in source and PKG in source, 'Unexpected APK path.')
        self.cmd('pull', source, str(destination), timeout=45)
        return fingerprint(destination)

    def check_package(self, install):
        with tempfile.TemporaryDirectory(prefix='pad-apk-') as directory:
            folder = Path(directory)
            original = folder / 'installed.apk'
            before = self.installed(original)
            print('Installed SHA-256', before, flush=True)
            if install is None:
                return
            # Compare against the same private copy that will be passed to adb.
            candidate = folder / 'candidate.apk'
            shutil.copyfile(install, candidate)
            expected = fingerprint(candidate)
            if before == expected:
                print('PASS exact build already installed. Skipping update.')
                return
            old_version, old_signer = apk_identity(original)
            new_version, new_signer = apk_identity(candidate)
            require(old_signer == new_signer, 'APK signatures differ. Update refused.')
            require(new_version >= old_version, 'Downgrade refused.')
            self.verify_device()
            require(not self.active(), 'Stop the existing mirror before updating.')
            require(self.installed(folder / 'recheck.apk') == before,
                    'Installed package changed during preflight. Update refused.')
            outcome = self.cmd('install', '-r', str(candidate), timeout=120)
            require(b'Success' in outcome.splitlines(), 'In-place update failed. No retry attempted.')
            self.verify_device()
            require(self.installed(folder / 'result.apk') == expected, 'Updated APK hash mismatch.')
            print('PASS matching signature, in-place update (-r), SHA-256', expected, flush=True)

    def active(self):
        status = self.shell(SERVICE)
        require(b'ACTIVITY MANAGER SERVICES' in status, 'Unable to determine mirror service state.')
        # A service transitioning to/from foreground also blocks an update.
        return b'MirrorService' in status

    def display(self):
        result = self.shell(DISPLAY)
        require(result in (b'yes', b'no'), 'Cannot determine mirror display state.')
        return result == b'yes'

    def focus(self):
        return self.shell(FOCUS)

    def open(self):
        self.verify_device()
        # Use the launcher intent so re-opening brings the original task forward.
        self.cmd('shell', 'am', 'start', '-W', '--user', '0',
                 '-a', 'android.intent.action.MAIN', '-c', 'android.intent.category.LAUNCHER',
                 '-f', '0x10200000', '-n', PAD)
        wait_for(lambda: self.focus() == b'pad', 6, 'Pad not focused. Unlock manually or check for a dialog.')
        print('PASS PadActivity focused.', flush=True)

    def ui(self, mirrored):
        require(self.focus() == b'pad' and self.active() == mirrored, 'Focus or session changed.')
        data = self.shell('uiautomator dump /dev/tty')
        if b'<hierarchy' not in data:
            require(self.focus() == b'pad' and self.active() == mirrored, 'Focus or session changed.')
            # Some OS builds require an actual terminal for /dev/tty.
            data = self.cmd('shell', '-tt', 'uiautomator', 'dump', '/dev/tty')
        require(self.focus() == b'pad' and self.active() == mirrored, 'Focus or session changed.')
        return inspect_xml(data, mirrored)

    def mirror_test(self, seconds, stop):
        if not self.active():
            self.open()
            print('Waiting for “开启镜像” on the paired Mac. Keep the phone idle.', flush=True)
            wait_for(self.active, seconds, 'No active mirror. Automatic background not tested.')
            wait_for(lambda: self.focus() == b'home' and self.display() and self.active(),
                     12, 'Launcher, service and scrcpy display not confirmed together.')
            print('PASS phone returned to launcher while mirroring.', flush=True)
        else:
            print('SKIP automatic background. Session already active.', flush=True)
        require(self.active() and self.display(), 'No live phone mirror display.')
        self.open()
        x, y = self.ui(True)
        require(self.display(), 'Mirror display ended while inspecting notice.')
        print('PASS reopened mirror notice and enabled Stop control.', flush=True)
        if stop:
            self.verify_device()
            require(self.ui(True) == (x, y), 'Stop moved. No input sent.')
            require(self.focus() == b'pad', 'Focus changed before Stop.')
            self.cmd('shell', 'input', 'tap', str(x), str(y))
            wait_for(lambda: not self.active() and not self.display(), 8,
                     'Service or scrcpy display still active.')
            self.ui(False)
            require(not self.active() and not self.display(), 'Mirror unexpectedly restarted.')
            print('PASS Stop removed the service and display and restored the app WebView.')


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--install', type=Path, metavar='APK', help='Verified in-place update only.')
    parser.add_argument('--launch', action='store_true', help='Open PadActivity.')
    parser.add_argument('--wait-mirror', type=int, metavar='SECONDS',
                        help='Check an existing session or wait for the Mac to start one.')
    parser.add_argument('--stop', action='store_true', help='Tap the verified Stop button in the app.')
    args = parser.parse_args(argv)
    if args.stop and args.wait_mirror is None:
        parser.error('--stop requires --wait-mirror')
    if args.wait_mirror is not None and not 1 <= args.wait_mirror <= 600:
        parser.error('--wait-mirror accepts 1 to 600 seconds')
    if args.install is not None and not args.install.is_file():
        parser.error('APK not found')
    phone = Phone()
    phone.check_package(args.install)
    if args.wait_mirror is not None:
        phone.mirror_test(args.wait_mirror, args.stop)
    elif args.launch:
        phone.open()


if __name__ == '__main__':
    try:
        main()
    except CheckError as error:
        sys.exit('STOP ' + str(error))
    except OSError:
        sys.exit('STOP Could not read or stage APK.')
