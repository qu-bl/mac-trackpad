"""Exercise the actual service, socket, guard and scrcpy on one CI Android emulator."""
import os
from pathlib import Path
import re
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
    return 'Android 镜像' in subprocess.check_output(['xwininfo', '-root', '-tree']).decode(errors='replace')


def exercise(remove_task):
    shell('am', 'start', '-W', '-n', pkg + '/.PadActivity')
    ticket = None
    for _ in range(60):
        ticket = decode(shell('run-as', pkg, 'cat', 'files/beat', binary=True))
        if ticket:
            break
        time.sleep(.2)
    assert ticket, 'No Android accessory heartbeat'
    time.sleep(1)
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
                    renew()
                except BrokenPipeError:
                    break
            assert guard.wait(timeout=.6) == 25, 'Lost phone must stop the session'
            assert time.monotonic()-began < 2.2, 'App stop was not detected promptly'
            assert not visible(), 'Orphan scrcpy window'
            print('PASS Home keeps mirroring, %s closes scrcpy' %
                  ('remove task' if remove_task else 'force-stop'), flush=True)
        finally:
            guard.stdin.close()


exercise(False)
exercise(True)
