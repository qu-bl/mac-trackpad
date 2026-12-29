"""A loopback fake adb and a disposable subprocess. No real devices or adb are used."""
import json
import os
from pathlib import Path
import socket
import socketserver
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / 'Linux'))
import mirror

KEY = '123456789abc'
NAME = 'localabstract:io.bolin.trackpadusb.m1.' + KEY
BEAT = struct.pack('<BII', 8, 0xc5000000 | (int(KEY, 16) >> 23),
                   0x45000000 | (int(KEY, 16) & 0x7fffff))


class ADB(socketserver.StreamRequestHandler):
    def command(self):
        length = self.rfile.read(4)
        if len(length) != 4:
            raise EOFError
        return self.rfile.read(int(length, 16)).decode('ascii')

    def handle(self):
        s = self.server
        self.connection.settimeout(6)
        try:
            cmd = self.command()
            if cmd == 'host:devices':
                devices = s.devices.encode()
                self.wfile.write(b'OKAY%04x' % len(devices) + devices)
                return
            s.received.append(cmd)
            self.wfile.write(b'OKAY')
            target = self.command()
            if cmd != 'host:transport:right' or target != NAME:
                self.wfile.write(b'FAIL0000')
                return
            self.wfile.write(b'OKAY')
            if self.rfile.read(1) != b'P':
                return
            self.wfile.write(b'R')
            if self.rfile.read(1) != b'M':
                return
            if s.deny:
                return
            s.phone = self.connection
            self.wfile.write(b'Y')
            while self.rfile.read(1) == b'?':
                s.pinged.set()
                if not s.silent:
                    self.wfile.write(b'!')
        except (OSError, EOFError):
            pass


class Server(socketserver.ThreadingTCPServer):
    daemon_threads = True
    allow_reuse_address = True


class Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.temp.cleanup)
        cls.root = Path(cls.temp.name)
        cls.guard = cls.root / 'guard'
        subprocess.run([os.getenv('CXX', 'c++'), '-std=c++17', '-DPAD_GUARD_TEST',
                        '-Wall', '-Wextra', '-O2', str(HERE / 'guard.cpp'), '-o', str(cls.guard)],
                       check=True)
        cls.player = cls.root / 'scrcpy'
        cls.player.write_text('#!' + sys.executable + '\n' + """
import json, os, sys, time
with open(os.environ['MARK'], 'a') as f:
    print(json.dumps([os.getpid()] + sys.argv[1:]), file=f)
if 'EXIT_CODE' in os.environ:
    sys.exit(int(os.environ['EXIT_CODE']))
time.sleep(8)
""")
        cls.player.chmod(0o700)

    def setUp(self):
        s = self.server = Server(('127.0.0.1', 0), ADB)
        s.devices = 'bad\tunauthorized\nwrong\tdevice\nright\tdevice\n'
        s.received = []
        s.deny = s.silent = False
        s.pinged = threading.Event()
        self.mark = self.root / self._testMethodName
        threading.Thread(target=s.serve_forever, args=(0.05,), daemon=True).start()
        self.addCleanup(s.server_close)
        self.addCleanup(s.shutdown)

    def launch(self, key=KEY, exit_code=None, flags=()):
        env = dict(os.environ, MARK=str(self.mark))
        env.pop('EXIT_CODE', None)
        if exit_code is not None:
            env['EXIT_CODE'] = str(exit_code)
        p = subprocess.Popen([str(self.guard), '/bin/false' if Path('/bin/false').exists()
                              else '/usr/bin/false', str(self.player), str(self.server.server_address[1]),
                              *flags], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0, env=env)
        self.p = p
        def cleanup():
            p.stdin.close()
            p.wait(timeout=4)
            p.stdout.close()
        self.addCleanup(cleanup)
        if key is not None:
            p.stdin.write((key + '\n').encode())

    def live(self, mac_session=False):
        self.launch(flags=('--mac-session',) if mac_session else ())
        line = self.p.stdout.readline()
        self.assertTrue(self.server.pinged.is_set())
        for _ in range(100):
            if self.mark.exists() and self.mark.stat().st_size:
                break
            time.sleep(0.01)
        self.assertEqual(self.server.received, ['host:transport:wrong', 'host:transport:right'])
        args = json.loads(self.mark.read_text())
        self.assertIn('--serial=right', args)
        self.assertIn('--no-clipboard-autosync', args)
        self.assertIn('--no-power-on', args)
        self.assertIn('--no-audio', args)
        self.pid = args[0]
        self.assertEqual(line, ('live\t%d\tright\n' % self.pid).encode() if mac_session else b'live\n')

    def ended(self, status):
        self.assertEqual(self.p.wait(timeout=4), status)
        self.assertEqual(self.p.stdout.read(), b'')
        self.assertEqual(len(self.mark.read_text().splitlines()), 1)
        with self.assertRaises(ProcessLookupError):
            os.kill(self.pid, 0)

    def test_native_window_uses_host_pid_and_no_external_player(self):
        self.launch(flags=('--mac-native',))
        self.assertEqual(self.p.stdout.readline(), ('live\t%d\tright\n' % os.getpid()).encode())
        self.assertFalse(self.mark.exists())
        self.assertTrue(self.server.pinged.is_set())
        self.p.stdin.close()
        self.assertEqual(self.p.wait(timeout=4), 0)

    def test_app_process_killed(self):
        self.live()
        self.server.phone.shutdown(socket.SHUT_RDWR)
        self.ended(25)

    def test_desktop_closed(self):
        self.live()
        self.p.stdin.close()
        self.ended(0)

    def test_missing_controller_heartbeat(self):
        self.live()
        self.ended(25)

    def test_unresponsive_app(self):
        self.live()
        self.server.silent = True
        self.ended(25)

    def test_long_session_then_manual_stop(self):
        self.live(mac_session=True)
        for _ in range(12):
            time.sleep(.21)
            self.assertIsNone(self.p.poll())
            self.p.stdin.write(b'.')
        self.p.terminate()
        self.ended(0)

    def test_closing_window_does_not_restart(self):
        self.launch(exit_code=0)
        self.assertEqual(self.p.wait(timeout=4), 0)
        self.assertEqual(len(self.mark.read_text().splitlines()), 1)
        self.assertFalse(self.server.pinged.is_set())
        self.assertEqual(self.p.stdout.read(), b'')

    def test_startup_failure_does_not_background_phone(self):
        self.launch(exit_code=1, flags=('--mac-session',))
        self.assertEqual(self.p.wait(timeout=4), 24)
        self.assertTrue(self.mark.exists())
        self.assertFalse(self.server.pinged.is_set())
        self.assertEqual(self.p.stdout.read(), b'')

    def test_mac_session_requires_phone_ack(self):
        self.server.silent = True
        self.launch(flags=('--mac-session',))
        self.assertEqual(self.p.wait(timeout=4), 25)
        self.assertTrue(self.server.pinged.is_set())
        self.assertEqual(self.p.stdout.read(), b'')

    def test_unrecognized_flag(self):
        self.launch(key=None, flags=('--unknown',))
        self.assertEqual(self.p.wait(timeout=3), 20)
        self.assertFalse(self.mark.exists())
        self.assertEqual(self.p.stdout.read(), b'')

    def test_duplicate_serial(self):
        self.server.devices += 'right\tdevice\n'
        self.launch()
        self.assertEqual(self.p.wait(timeout=3), 22)
        self.assertFalse(self.mark.exists())

    def test_no_matching_app(self):
        self.launch('000000000aaa')
        self.assertEqual(self.p.wait(timeout=3), 22)
        self.assertFalse(self.mark.exists())

    def test_not_authorized(self):
        self.server.devices = 'bad\tunauthorized\nphone\toffline\n'
        self.launch()
        self.assertEqual(self.p.wait(timeout=3), 21)
        self.assertFalse(self.mark.exists())

    def test_app_refuses(self):
        self.server.deny = True
        self.launch()
        self.assertEqual(self.p.wait(timeout=3), 23)
        self.assertFalse(self.mark.exists())

    def test_malformed(self):
        self.launch('X23456789abc')
        self.assertEqual(self.p.wait(timeout=3), 23)
        self.assertFalse(self.mark.exists())

    def test_framing(self):
        self.assertIsNone(mirror.decode(b'\x08' + bytes(8)))
        self.assertIsNone(mirror.decode(b'\x01' + BEAT[1:]))
        self.assertEqual(mirror.decode(BEAT), KEY)
        import queue
        events = queue.Queue()
        lock = threading.Event()
        self.assertEqual(list(mirror.observe([BEAT[:4], BEAT[4:]], events, lock)), [BEAT])
        self.assertEqual(events.get_nowait()[1][0], KEY)
        lock.set()
        self.assertEqual(list(mirror.observe([BEAT], events, lock)), [None])

    def test_reconnect_never_launches_player(self):
        with patch.object(mirror.subprocess, 'Popen') as spawn:
            control = mirror.Control()
            control.beat(KEY, time.monotonic() - 5)
            control.toggle()
            control.beat(KEY, time.monotonic())
            control.tick()
            control.beat('111111111111', time.monotonic())
            control.tick()
            control.reset()
            spawn.assert_not_called()


if __name__ == '__main__':
    unittest.main()
