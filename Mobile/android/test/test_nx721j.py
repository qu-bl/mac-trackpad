"""Offline tests: python3 -B Mobile/android/test/test_nx721j.py"""
import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

import nx721j as nx


def ui(mirror, package=nx.PKG):
    body = (f'<node package="{package}" content-desc="{nx.NOTICE}"/>'
            f'<node package="{package}" text="{nx.STOP}" clickable="true" '
            f'enabled="true" bounds="[10,20][70,60]"/>') if mirror else (
                f'<node package="{package}" class="android.webkit.WebView"/>')
    return (f'<hierarchy><node package="{package}" bounds="[0,0][100,200]">'
            f'{body}</node></hierarchy>UI hierarchy dumped to /dev/tty').encode()


class Checks(unittest.TestCase):
    def setUp(self):
        # Every test runs with subprocess dispatch disabled, even if adb is installed.
        runner = patch.object(nx, 'run', side_effect=AssertionError('unexpected external command'))
        self.run = runner.start()
        self.addCleanup(runner.stop)
        self.phone = object.__new__(nx.Phone)
        self.phone.adb = 'test-only'
        self.phone.serial = 'fixture'
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.apk = Path(self.tmp.name) / 'new.apk'
        self.apk.write_bytes(b'new')
        self.before = hashlib.sha256(b'old').hexdigest()
        self.after = hashlib.sha256(b'new').hexdigest()

    def test_focus_ui(self):
        self.assertEqual(nx.inspect_xml(ui(True), True), (40, 40))
        nx.inspect_xml(ui(False), False)
        for raw in [ui(True, 'other'), ui(True).replace(b'true', b'false'),
                    ui(True).replace(b'70,60', b'777,666'), ui(False), b'invalid']:
            with self.assertRaises(nx.CheckError):
                nx.inspect_xml(raw, True)
        with self.assertRaises(nx.CheckError):
            nx.inspect_xml(ui(True), False)

    def test_wrong_device(self):
        self.phone.usb_id = Mock(return_value='fixture')
        self.phone.shell = Mock(side_effect=[b'unexpected'])
        with self.assertRaises(nx.CheckError):
            self.phone.verify_device()

        self.phone.usb_id.return_value = 'new-phone'
        with self.assertRaises(nx.CheckError):
            self.phone.verify_device()

    def test_missing_display_info_is_not_a_successful_stop(self):
        self.phone.shell = Mock(side_effect=[b'yes', b'no', b''])
        self.assertTrue(self.phone.display())
        self.assertFalse(self.phone.display())
        with self.assertRaises(nx.CheckError):
            self.phone.display()

    def test_tty_fallback_only_when_still_in_our_app(self):
        p = self.phone
        p.focus = Mock(return_value=b'pad')
        p.active = Mock(return_value=True)
        p.shell = Mock(return_value=b'No tty')
        p.cmd = Mock(return_value=ui(True))
        self.assertEqual(p.ui(True), (40,40))
        p.cmd.assert_called_once_with('shell','-tt','uiautomator','dump','/dev/tty')
        p.focus.side_effect = [b'pad', b'other']
        with self.assertRaises(nx.CheckError):
            p.ui(True)
        self.assertEqual(p.cmd.call_count, 1)

    def test_reopen_with_launcher_intent(self):
        p = self.phone
        p.verify_device = Mock()
        p.focus = Mock(return_value=b'pad')
        p.cmd = Mock()
        p.open()
        args = p.cmd.call_args.args
        self.assertIn('android.intent.category.LAUNCHER', args)
        self.assertIn('0x10200000', args)
        self.assertEqual(args[-1], nx.PAD)

    def test_package_header(self):
        response = f"package: name='{nx.PKG}' versionCode='136' versionName='1.0'".encode()
        signer = b'Signer #1 certificate SHA-256 digest: ' + b'0' * 64 + b'\n'
        with patch.object(nx, 'tool', return_value='fake'):
            self.run.side_effect = [response, signer]
            self.assertEqual(nx.apk_identity(self.apk), (136, b'0'*64))
            for outputs in [[response.replace(nx.PKG.encode(), b'other')],
                            [response, signer+signer], [response, b'']]:
                self.run.side_effect = outputs
                with self.assertRaises(nx.CheckError):
                    nx.apk_identity(self.apk)

    def test_read_only_and_same_hash(self):
        self.phone.installed = Mock(side_effect=[self.before, self.after])
        self.phone.check_package(None)
        self.phone.check_package(self.apk)
        self.run.assert_not_called()

    def test_refuse_downgrade_mismatch_changed_or_active(self):
        self.phone.cmd = Mock()
        self.phone.verify_device = Mock()
        for version, signer, active, current in [(135, 'a', False, self.before),
                                                 (136, 'b', False, self.before),
                                                 (136, 'a', True, self.before),
                                                 (136, 'a', False, 'changed')]:
            self.phone.installed = Mock(side_effect=[self.before, current])
            self.phone.active = Mock(return_value=active)
            with patch.object(nx, 'apk_identity', side_effect=[(136,'a'), (version,signer)]):
                with self.assertRaises(nx.CheckError):
                    self.phone.check_package(self.apk)
        self.phone.cmd.assert_not_called()

    def test_verified_install_r_and_post_check(self):
        self.phone.verify_device = Mock()
        self.phone.active = Mock(return_value=False)
        for post in [self.before, self.after]:
            self.phone.cmd = Mock(return_value=b'Success\n')
            self.phone.installed = Mock(side_effect=[self.before, self.before, post])
            with patch.object(nx, 'apk_identity', return_value=(136, 'a')):
                if post == self.before:
                    with self.assertRaises(nx.CheckError):
                        self.phone.check_package(self.apk)
                else:
                    self.phone.check_package(self.apk)
            self.assertEqual(self.phone.cmd.call_count, 1)
            argv = self.phone.cmd.call_args.args
            self.assertEqual(argv[:2], ('install', '-r'))
            self.assertEqual(len(argv), 3)

    def test_no_tap_after_focus_loss(self):
        self.phone.focus = Mock(side_effect=[b'pad', b'other'])
        self.phone.active = Mock(return_value=True)
        self.phone.shell = Mock(return_value=ui(True))
        self.phone.cmd = Mock()
        with self.assertRaises(nx.CheckError):
            self.phone.ui(True)
        self.phone.cmd.assert_not_called()

    def test_mirror_scenarios(self):
        for existing, stop in [(True, False), (True, True), (False, True)]:
            p = self.phone
            state = {'mirror': existing, 'first': True}
            p.verify_device = Mock()
            def activity():
                if state['first']:
                    state['first'] = False
                    state['mirror'] = True
                    return existing
                return state['mirror']
            p.active = Mock(side_effect=activity)
            p.display = Mock(side_effect=lambda: state['mirror'])
            p.focus = Mock(side_effect=lambda: b'home' if not existing and p.open.call_count == 1 else b'pad')
            p.open = Mock()
            p.shell = Mock(side_effect=lambda cmd: ui(state['mirror']))
            def tap(*args):
                self.assertEqual(args, ('shell', 'input', 'tap', '40', '40'))
                state['mirror'] = False
            p.cmd = Mock(side_effect=tap)
            p.mirror_test(1, stop)
            self.assertEqual(p.cmd.call_count, int(stop))
            self.assertEqual(p.open.call_count, 1 if existing else 2)

    def test_changed_button_never_tapped(self):
        p = self.phone
        p.active = p.display = Mock(return_value=True)
        p.verify_device = p.open = Mock()
        p.ui = Mock(side_effect=[(40,40), (80,80)])
        p.cmd = Mock()
        with self.assertRaises(nx.CheckError):
            p.mirror_test(1, True)
        p.cmd.assert_not_called()


if __name__ == '__main__':
    unittest.main(buffer=True)
