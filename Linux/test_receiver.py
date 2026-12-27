import io
import plistlib
import socket
import struct
import unittest
from unittest.mock import Mock, patch
import receiver as r


def command(kind, x=0, y=0):
    return struct.pack('<Bff', kind, x, y)


PARTS = [bytes.fromhex(x) for x in (
    '1a80e4bda0e5a5bdef', '1a01bc8c4d616320e5', '1a02928c204c696e75',
    '1a0378efbc81f09f8c', '1a4490000000000000')]
TEXT = '你好，Mac 和 Linux！🌐'


def answer(value):
    xml = plistlib.dumps(value)
    return struct.pack('<4I', 16 + len(xml), 1, 8, 1) + xml


class Stream(io.BytesIO):
    def __init__(self, responses):
        super().__init__(responses)
        self.sent = []

    def settimeout(self, value):
        self.timeout = value

    def sendall(self, data):
        self.sent.append(data)

    def recv(self, size):
        return self.read(min(size, 3))


class TestReceiver(unittest.TestCase):
    def collect(self, stream):
        messages = []
        desktop = Mock()
        desktop.insert = lambda text: not messages.append(text)
        r.receive(stream, desktop)
        return messages

    def test_frames(self):
        raw = b''.join(PARTS)
        for chunk in range(1, len(raw)+1):
            self.assertEqual(self.collect([raw[i:i+chunk] for i in range(0,len(raw),chunk)]), [TEXT])
        self.assertEqual(self.collect([PARTS[0],command(8),*PARTS[1:]]), [TEXT])
        self.assertEqual(self.collect([*PARTS, *PARTS]), [TEXT,TEXT])

    def test_aborted(self):
        for batch in [PARTS[1:], PARTS[:-1], PARTS[::-1], [PARTS[0], *PARTS[2:]],
                      [*PARTS[:3],command(7),*PARTS[3:]], [PARTS[0],PARTS[1], *PARTS[1:]]]:
            self.assertEqual(self.collect(batch), [])
        dec = r.Decoder()
        self.assertIsNone(dec.consume(PARTS[0], 0))
        for part in PARTS[1:]:
            self.assertIsNone(dec.consume(part, 6))
        self.assertEqual(self.collect([PARTS[0],*PARTS]), [TEXT])

    def test_invalid(self):
        for payload in [b'\xff',b'a\0b',b'\r',b'\n',b'\x08',b'\x1b',b'a\t',b'',b' ',b'\xf0\x9f']:
            self.assertEqual(self.collect([b'\x1a\xc0'+payload.ljust(7,b'\0')]),[])
        self.assertEqual(self.collect([b'\x1a\xc0abc123!']),['abc123!'])

    def test_usb_mux(self):
        devices = answer({'DeviceList': [
            {'DeviceID':1,'Properties':{'ConnectionType':'Network'}},
            {'DeviceID':2,'Properties':{'ConnectionType':'USB'}}]})
        main = Stream(devices)
        wire = Stream(answer({'Number':0}) + command(9) + b''.join(PARTS))
        with patch.object(r, 'apple_socket', side_effect=[main,wire]):
            self.assertEqual(self.collect(r.apple()), [TEXT])
        self.assertEqual(wire.sent[-1],b'\x52QJLX'+bytes(44))
        packet = plistlib.loads(wire.sent[0][16:])
        self.assertEqual(packet['DeviceID'],2)
        self.assertEqual(packet['PortNumber'],socket.htons(49371))
        self.assertEqual(r.LINUX_HELLO,b'QJLX'+bytes(64))

    def test_accessory(self):
        from pathlib import Path
        import tempfile
        with tempfile.TemporaryDirectory() as directory:
            port=Path(directory)/'3-1'
            face=port/'3-1:1.0'
            for name, values in [
                (port, dict(idVendor='18d1',idProduct='2d01',bDeviceClass='00',busnum='3',devnum='1')),
                (face, dict(bInterfaceClass='ff',bInterfaceSubClass='ff',bInterfaceProtocol='00',bInterfaceNumber='00')),
                (face/'ep_81',dict(type='Bulk',bEndpointAddress='81')),
                (face/'ep_02',dict(type='Bulk',bEndpointAddress='02'))]:
                name.mkdir(exist_ok=True,parents=True)
                for key,value in values.items():
                    (name/key).write_text(value)
            greetings=[]
            buf=iter([None, b''.join(PARTS)])
            def fake(fd,endpoint,payload=None):
                if endpoint==2:
                    self.assertEqual(payload,r.LINUX_HELLO)
                    greetings.append(payload)
                    return
                self.assertEqual(endpoint,129)
                data=next(buf)
                if data is None:
                    raise TimeoutError()
                return data
            with patch.object(r,'SYS_USB',Path(directory)),patch.object(r,'usb_node',return_value='/dev/null'), \
                 patch.object(r.fcntl,'ioctl'),patch.object(r,'bulk',fake):
                flow=r.mobile('3-1')
                self.assertIsNone(next(flow))
                self.assertEqual(self.collect([next(flow)]),[TEXT])
                self.assertEqual(len(greetings),2)
                flow.close()

    def test_resume(self):
        self.assertEqual(self.collect([*PARTS[:2],None,*PARTS[2:]]),[])
        self.assertEqual(self.collect([PARTS[0][:5],None,*PARTS]),[TEXT])
        self.assertEqual(self.collect([command(22,1),None,command(24,0)]),[])

    def test_keyboard(self):
        frames = [command(24),command(22,1),command(24,56),command(24,0),command(24,0),
                  command(25,0),command(25,56),command(24,36),command(24,55),command(24,8),
                  command(7),command(24),command(22,1),command(24,38)]
        self.assertEqual(self.collect(frames),['A','j'])

    def test_focused_only(self):
        desk = r.Desktop.__new__(r.Desktop)
        desk.api = Mock()
        desk.glib = Mock()
        desk.glib.MainContext.default.return_value.pending.return_value = False
        field=Mock()
        desk.focused=lambda:field
        field.get_text_iface.return_value=field
        field.get_editable_text_iface.return_value=field
        field.get_n_selections.return_value=0
        field.get_caret_offset.return_value=5
        field.get_state_set.return_value.contains.return_value=True
        self.assertTrue(desk.insert(TEXT))
        field.insert_text.assert_called_once_with(5,TEXT,len(TEXT.encode()))
        field.set_caret_offset.assert_called_once_with(5+len(TEXT))
        field.get_n_selections.return_value=1
        self.assertFalse(desk.insert(TEXT))
        self.assertEqual(field.insert_text.call_count,1)


if __name__ == '__main__':
    unittest.main()
