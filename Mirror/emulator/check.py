"""Exercise the actual service, socket, guard and scrcpy on one CI Android emulator."""
import os
from pathlib import Path
import re
from xml.etree import ElementTree
import shutil
import subprocess
import sys
import time

if os.getenv('GITHUB_ACTIONS') != 'true' or os.getenv('RUNNER_ENVIRONMENT') != 'github-hosted':
    sys.exit('Requires a disposable hosted runner.')
base = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(base / 'Linux'))
from mirror import decode, GUARD
pkg = 'io.bolin.trackpadusb'
player = Path.home() / '.local/share/minimal-trackpad/scrcpy-5.2/scrcpy'
adb = shutil.which('adb')
assert adb and player.is_file()
assert subprocess.check_output([adb, 'devices']).decode().split()[4:] == ['emulator-5554', 'device']


def shell(*args, binary=False):
    data = subprocess.check_output([adb, '-s', 'emulator-5554', 'exec-out', *args], timeout=9)
    return data if binary else data.decode(errors='replace')


def visible():
    return 'Android' in subprocess.check_output(['xwininfo', '-root', '-tree']).decode(errors='replace')


def exercise(remove_task):
    shell('am', 'start', '-W', '-n', pkg + '/.PadActivity')
    # First launch can show Android's immersive-mode tutorial. Confirm only that
    # tutorial, exactly as a user would. Never click a permission prompt.
    time.sleep(2.5)
    for _ in range(8):
        focus = next((line for line in shell('dumpsys', 'window', 'windows').splitlines()
                      if 'mCurrentFocus=' in line), '')
        if 'ImmersiveModeConfirmation' in focus:
            shell('uiautomator', 'dump', '/sdcard/window.xml')
            xml = ElementTree.fromstring(shell('cat', '/sdcard/window.xml'))
            for item in xml.iter('node'):
                if item.get('text', '').strip().lower() in ('got it', 'got it!', '知道了'):
                    x, y, u, v = map(int, re.findall(r'\d+', item.get('bounds')))
                    shell('input', 'tap', str((x+u)//2), str((y+v)//2))
                    print('Dismissed first-run Android full-screen tutorial.', flush=True)
                    break
            else:
                raise AssertionError([item.get('text') for item in xml.iter('node') if item.get('text')])
        elif pkg in focus:
            break
        time.sleep(.5)
    else:
        raise AssertionError(focus)
    ticket = None
    for _ in range(60):
        ticket = decode(shell('run-as', pkg, 'cat', 'files/beat', binary=True))
        if ticket:
            break
        time.sleep(.2)
    assert ticket, 'No Android accessory heartbeat'
    time.sleep(1)
    ticket = decode(shell('run-as', pkg, 'cat', 'files/beat', binary=True))
    assert ticket
    with subprocess.Popen([str(GUARD), adb, str(player)], stdin=subprocess.PIPE, bufsize=0) as guard:
        guard.stdin.write((ticket + '\n').encode())
        def renew():
            assert guard.poll() is None, 'Guard terminated, exit %s' % guard.returncode
            guard.stdin.write(b'.')
            time.sleep(.2)
        try:
            for _ in range(65):
                renew()
                if visible():
                    break
            assert visible(), 'scrcpy has not created an X11 window'
            assert 'isForeground=true' in shell('dumpsys', 'activity', 'services', pkg)
            shell('input', 'keyevent', 'KEYCODE_HOME')
            for _ in range(12):
                renew()
            assert visible(), 'Home interrupted mirroring'
            if remove_task:
                # finishAndRemoveTask is invoked through the test-only package receiver.
                shell('am', 'broadcast', '-a', pkg + '.TEST_REMOVE_TASK', '-p', pkg)
            else:
                shell('am', 'force-stop', pkg)
            began = time.monotonic()
            for _ in range(14):
                if guard.poll() is not None:
                    break
                try:
                    guard.stdin.write(b'.')
                except BrokenPipeError:
                    break
                time.sleep(.1)
            assert guard.wait(timeout=.6) == 25, 'Lost phone must stop the session'
            assert time.monotonic()-began < 2.2, 'App stop was not detected promptly'
            assert not visible(), 'Orphan scrcpy window'
            print('PASS Home keeps mirroring, %s closes scrcpy' %
                  ('remove task' if remove_task else 'force-stop'), flush=True)
        finally:
            guard.stdin.close()


exercise(False)
exercise(True)
