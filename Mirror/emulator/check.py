"""Exercise the actual service, socket, guard and scrcpy on one CI Android emulator."""
import os
import ctypes as C
from pathlib import Path
import re
from xml.etree import ElementTree
import shutil
import subprocess
import sys
import threading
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


def heartbeat(guard, done):
    # adb/dumpsys and UI Automator can block longer than the guard's 2.2 s lease.
    # Keep the simulated controller alive independently of those observations.
    while not done.wait(.25):
        try:
            guard.stdin.write(b'.')
        except BrokenPipeError:
            return


def click_home():
    # A real desktop mouse event in the scrcpy window, not an adb input command.
    tree = subprocess.check_output(['xwininfo', '-root', '-tree']).decode(errors='replace')
    win = next(line for line in tree.splitlines() if 'Android' in line)
    wid = int(win.split()[0], 16)
    lib = C.CDLL('libX11.so.6')
    test = C.CDLL('libXtst.so.6')
    lib.XOpenDisplay.restype = C.c_void_p
    d = C.c_void_p(lib.XOpenDisplay(None))
    assert d.value
    lib.XSetInputFocus(d, C.c_ulong(wid), 2, 0)
    lib.XWarpPointer(d, 0, C.c_ulong(wid), 0, 0, 0, 0, 60, 90)
    lib.XSync(d, 0)
    for pressed in (1, 0):
        test.XTestFakeButtonEvent(d, 2, pressed, 0)
        lib.XSync(d, 0)
    lib.XCloseDisplay(d)


def exercise(remove_task, stop_button=False):
    shell('am', 'start', '-W', '-n', pkg + '/.PadActivity')
    # First launch can show Android's immersive-mode tutorial. Confirm only that
    # tutorial, exactly as a user would. Never click a permission prompt.
    time.sleep(2.5)
    for _ in range(8):
        focus = next((line for line in shell('dumpsys', 'activity', 'activities').splitlines()
                      if 'mCurrentFocus=' in line), '')
        print('Android focus', focus, flush=True)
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
        done = threading.Event()
        writer = threading.Thread(target=heartbeat, args=(guard, done))
        writer.start()

        def wait_step():
            assert guard.poll() is None, 'Guard terminated, exit %s' % guard.returncode
            time.sleep(.2)
        try:
            for _ in range(65):
                wait_step()
                if visible():
                    break
            assert visible(), 'scrcpy has not created an X11 window'
            assert 'isForeground=true' in shell('dumpsys', 'activity', 'services', pkg)
            def current_focus():
                return next((line for line in shell('dumpsys', 'activity', 'activities').splitlines()
                             if 'mCurrentFocus=' in line), '')

            # There is no Home key or mouse input until the app backgrounds itself.
            for _ in range(25):
                wait_step()
                focus = current_focus()
                if 'launcher' in focus.lower():
                    break
            print('Focus after automatic background:', focus, flush=True)
            if 'launcher' not in focus.lower():
                for line in shell('logcat', '-d', '-s', 'ActivityTaskManager:I').splitlines():
                    if 'HOME' in line or 'PadActivity' in line or 'moveTaskToBack' in line:
                        print(line, flush=True)
                raise AssertionError('App did not background itself')
            assert visible(), 'Background transition closed mirroring'
            shell('am', 'start', '-n', pkg + '/.PadActivity')
            for _ in range(8):
                wait_step()
            assert pkg in current_focus(), 'Reopened status did not stay in the foreground'
            if remove_task:
                shell('am', 'broadcast', '-a', pkg + '.TEST_RECREATE', '-p', pkg)
                for _ in range(12):
                    wait_step()
                assert 'reattached' in shell('logcat', '-d', '-s', 'MirrorCheck:I')
                assert pkg in current_focus() and visible(), 'Recreation disconnected mirroring'
                print('PASS Activity recreation keeps the original session')
            # The guard requires a heartbeat while UI Automator waits for the view to settle.
            with subprocess.Popen([adb, '-s', 'emulator-5554', 'shell', 'uiautomator', 'dump',
                                   '/sdcard/mirror.xml']) as dump:
                for _ in range(50):
                    if dump.poll() is not None:
                        break
                    wait_step()
                if dump.poll() is None:
                    dump.kill()
                assert dump.wait() == 0, 'Could not inspect the mirror status'
            xml = ElementTree.fromstring(shell('cat', '/sdcard/mirror.xml'))
            assert any(n.get('content-desc') == '处于镜像模式中，无法使用触摸板和键盘。'
                       for n in xml.iter('node'))
            assert any(n.get('text') == '停止镜像' and n.get('clickable') == 'true'
                       for n in xml.iter('node'))
            assert pkg in current_focus() and visible()
            print('PASS Automatic background, re-open notice and visible stop action')
            if stop_button:
                action = next(n for n in xml.iter('node') if n.get('text') == '停止镜像'
                              and n.get('clickable') == 'true')
                x, y, u, v = map(int, re.findall(r'\d+', action.get('bounds')))
                wait_step()
                shell('input', 'tap', str((x+u)//2), str((y+v)//2))
                # No further actions in the phone UI. Stopping should restore
                # the original pad and a new ticket, without opening a window.
                deadline = time.monotonic() + 4
                while guard.poll() is None and time.monotonic() < deadline:
                    time.sleep(.1)
                assert guard.wait(timeout=1) in (0, 25)
                fresh = None
                for _ in range(25):
                    fresh = decode(shell('run-as', pkg, 'cat', 'files/beat', binary=True))
                    if fresh and fresh != ticket:
                        break
                    time.sleep(.15)
                assert fresh and fresh != ticket, 'No fresh heartbeat after Stop'
                assert pkg in current_focus() and not visible()
                assert 'isForeground=true' not in shell('dumpsys', 'activity', 'services', pkg)
                shell('uiautomator', 'dump', '/sdcard/pad-after-stop.xml')
                restored = ElementTree.fromstring(shell('cat', '/sdcard/pad-after-stop.xml'))
                assert not any(n.get('text') == '停止镜像' for n in restored.iter('node'))
                assert any(n.get('class') == 'android.webkit.WebView' and n.get('package') == pkg
                           for n in restored.iter('node')), 'Touch surface not visible after Stop'
                assert not visible() and pkg in current_focus()
                print('PASS Stop restores the pad, renews the ticket and leaves mirroring off')
                return
            click_home()
            for _ in range(14):
                wait_step()
            focus = next((line for line in shell('dumpsys', 'activity', 'activities').splitlines()
                          if 'mCurrentFocus=' in line), '')
            print('Focus after desktop mouse input:', focus, flush=True)
            assert 'launcher' in focus.lower(), 'Mouse input did not reach Android'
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
                time.sleep(.1)
            assert guard.wait(timeout=.6) == 25, 'Lost phone must stop the session'
            assert time.monotonic()-began < 2.2, 'App stop was not detected promptly'
            assert not visible(), 'Orphan scrcpy window'
            print('PASS Home keeps mirroring, %s closes scrcpy' %
                  ('remove task' if remove_task else 'force-stop'), flush=True)
        finally:
            done.set()
            writer.join()
            guard.stdin.close()


exercise(False)
exercise(True)
exercise(False, stop_button=True)
