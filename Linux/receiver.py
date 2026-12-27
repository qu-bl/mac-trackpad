#!/usr/bin/env python3
"""USB-only text receiver. No network listener, persistent pairing or input logs."""
import argparse
import contextlib
import ctypes as C
import fcntl
from pathlib import Path
import plistlib
import socket
import struct
import sys
import time

LINUX_HELLO = b'QJLX' + bytes(64)
APPLE_HELLO = b'\x52QJLX' + bytes(44)
SYS_USB = Path('/sys/bus/usb/devices')


class Decoder:
    """Type 26 is an ordered transaction, with seven UTF-8 bytes per fragment."""
    def __init__(self):
        self.pending = b''
        self.start = 0

    def consume(self, frame, now):
        if len(frame) != 9:
            self.pending = b''
            return
        if frame[0] != 26:
            if frame[0] not in (8, 23):
                self.pending = b''
            return
        index, last, first = frame[1] & 63, frame[1] & 64, frame[1] & 128
        data = frame[2:].rstrip(b'\0') if last else frame[2:]
        if first:
            self.pending = b''
            self.start = now
        if (bool(first) != (index == 0) or not data or b'\0' in data or
                index >= 48 or (index == 47 and not last) or now - self.start > 5 or
                len(self.pending) != index * 7):
            self.pending = b''
            return
        self.pending += data
        if last:
            raw, self.pending = self.pending, b''
            try:
                text = raw.decode('utf-8')
            except UnicodeDecodeError:
                return
            if text.strip() and not any(ord(c) < 32 or 127 <= ord(c) <= 159 or
                                        c in '\u2028\u2029' for c in text):
                return text


class Desktop:
    """Use the desktop's editable text interface, including on Wayland."""
    def __init__(self):
        import gi
        gi.require_version('Atspi', '2.0')
        from gi.repository import Atspi, GLib
        self.api = Atspi
        self.glib = GLib
        Atspi.init()

    def focused(self):
        api = self.api
        states = api.StateType
        root = api.get_desktop(0)
        # Query only the active window and stop once its focused editor is found.
        for i in range(root.get_child_count()):
            app = root.get_child_at_index(i)
            if not app:
                continue
            for j in range(app.get_child_count()):
                win = app.get_child_at_index(j)
                if not win or not win.get_state_set().contains(states.ACTIVE):
                    continue
                stack = [win]
                for _ in range(2048):
                    if not stack:
                        break
                    obj = stack.pop()
                    if not obj:
                        continue
                    flags = obj.get_state_set()
                    if flags.contains(states.FOCUSED) and flags.contains(states.EDITABLE):
                        if obj.get_role() == api.Role.PASSWORD_TEXT:
                            return None
                        if obj.get_editable_text_iface() and obj.get_text_iface():
                            return obj
                    count = min(256, obj.get_child_count())
                    stack.extend(obj.get_child_at_index(k) for k in reversed(range(count)))
        return None

    def insert(self, text):
        try:
            # A blocking USB read can leave the accessibility cache out of date.
            loop = self.glib.MainContext.default()
            for _ in range(128):
                if not loop.pending():
                    break
                loop.iteration(False)
            field = self.focused()
            if not field:
                return False
            view, editor = field.get_text_iface(), field.get_editable_text_iface()
            if not view or not editor:
                return False
            position = view.get_caret_offset()
            if position < 0 or view.get_n_selections() != 0:
                return False
            if not field.get_state_set().contains(self.api.StateType.FOCUSED):
                return False
            if not editor.insert_text(position, text, len(text.encode('utf-8'))):
                return False
            view.set_caret_offset(position + len(text))
            return True
        except self.glib.Error:
            return False


# The key deck sends macOS physical codes. Only printable keys are translated
# here. No key injection, shell, Enter or modifier shortcuts.
KEYS = dict(zip(
    [0,1,2,3,4,5,6,7,8,9,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,
     30,31,32,33,34,35,37,38,39,40,41,42,43,44,45,46,47,49,50],
    "asdfhgzxcvbqweryt123465=97-80]ou[iplj'k;\\,/nm. \x60"))
SHIFT = dict(zip("1234567890-=[]\\;',./\x60", "!@#$%^&*()_+{}|:\"<>?~"))


def receive(chunks, desktop):
    decoder = Decoder()
    pending = b''
    shown, held = False, set()
    for chunk in chunks:
        if chunk is None:
            # The phone may have suspended the accessory for a permission prompt.
            decoder = Decoder()
            pending = b''
            held.clear()
            shown = False
            continue
        pending += chunk
        while len(pending) >= 9:
            frame, pending = pending[:9], pending[9:]
            tag = frame[0]
            text = decoder.consume(frame, time.monotonic())
            if tag == 7:
                held.clear()
                shown = False
            elif tag in (22, 24, 25):
                _, x, y = struct.unpack('<Bff', frame)
                if tag == 22:
                    shown = (x, y) in ((1, 0), (1, 1))
                    if not shown or y:
                        held.clear()
                elif shown and y == 0 and x.is_integer() and 0 <= x < 128:
                    code = int(x)
                    if tag == 25:
                        held.discard(code)
                    elif code not in held:
                        held.add(code)
                        if code in KEYS and held.isdisjoint({54,55,58,59,61,62}):
                            text = KEYS[code]
                            if held.intersection({56,60}):
                                text = SHIFT.get(text,text.upper())
            if text and not (tag == 26 and held) and not desktop.insert(text):
                print("未输入。请聚焦支持辅助功能的普通文本框并取消选区。", file=sys.stderr)


def exact(conn, size):
    data = bytearray()
    while len(data) < size:
        chunk = conn.recv(size - len(data))
        if not chunk:
            raise EOFError('USB 已断开')
        data.extend(chunk)
    return bytes(data)


def mux(conn, request, **args):
    body = plistlib.dumps(dict(MessageType=request, ProgramName='TouchLinux', **args))
    conn.sendall(struct.pack('<4I', 16+len(body), 1, 8, 1) + body)
    length, version, msg, tag = struct.unpack('<4I', exact(conn, 16))
    if (version, msg, tag) != (1, 8, 1) or not 16 < length <= 524288:
        raise ValueError('usbmuxd 响应无效')
    return plistlib.loads(exact(conn, length-16))


def apple_socket():
    client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    client.settimeout(5)
    client.connect('/var/run/usbmuxd')
    return client


def apple():
    with apple_socket() as control:
        devices = mux(control, 'ListDevices').get('DeviceList', [])
        ids = [d['DeviceID'] for d in devices if d.get('Properties', {}).get('ConnectionType') == 'USB']
        if len(ids) != 1:
            raise ValueError('请只连接一台 Apple 移动设备')
    with apple_socket() as s:
        if mux(s, 'Connect', DeviceID=ids[0], PortNumber=socket.htons(49371)).get('Number') != 0:
            raise ValueError('请解锁设备并打开极简触控板')
        s.sendall(APPLE_HELLO)
        if exact(s, 9) != b'\x09' + bytes(8):
            raise ValueError('需要支持 Linux 的新版主控端')
        s.settimeout(None)
        yield from iter(lambda: s.recv(4096), b'')


# Linux usbfs UAPI, native-width pointers. Only touch the USB port selected
# by the user, including after Open Accessory re-enumeration.
class Control(C.Structure):
    _fields_ = [('kind', C.c_uint8), ('request', C.c_uint8), ('value', C.c_uint16),
                ('index', C.c_uint16), ('size', C.c_uint16), ('timeout', C.c_uint32),
                ('data', C.c_void_p)]


class Bulk(C.Structure):
    _fields_ = [('endpoint', C.c_uint32), ('size', C.c_uint32),
                ('timeout', C.c_uint32), ('data', C.c_void_p)]


def transfer(fd, op, packet):
    request = 0xc0005500 | op | (C.sizeof(packet) << 16)
    return fcntl.ioctl(fd, request, packet, True)


def control(fd, request, index=0, value=b''):
    data = C.create_string_buffer(value, max(len(value), 2))
    n = transfer(fd, 0, Control(0xc0 if request == 51 else 0x40, request, 0, index,
                                2 if request == 51 else len(value), 2000, C.addressof(data)))
    if request == 51 and (n != 2 or data.raw[:2] == b'\0\0'):
        raise ValueError('设备没有响应 USB 配件模式')


def bulk(fd, endpoint, payload=None):
    size = 16384 if payload is None else len(payload)
    data = C.create_string_buffer(size)
    if payload is not None:
        data.raw = payload
    n = transfer(fd, 2, Bulk(endpoint, size, 4000, C.addressof(data)))
    if payload is not None and n != size:
        raise EOFError('USB 握手未完成')
    return data.raw[:n]


def attr(device, name):
    return (device / name).read_text().strip()


def accessory(device):
    return attr(device, 'idVendor') == '18d1' and attr(device, 'idProduct') in ('2d00','2d01')


def usb_node(device):
    return '/dev/bus/usb/%03d/%03d' % (int(attr(device,'busnum')), int(attr(device,'devnum')))


def ports():
    return {p.name:p for p in SYS_USB.glob('*-*') if (p/'idVendor').exists()
            and attr(p,'bDeviceClass') != '09' and attr(p,'idVendor') != '05ac'}


def mobile(port):
    device = ports().get(port)
    if not device:
        raise ValueError('请用 --list 查看设备端口')
    if not accessory(device):
        with open(usb_node(device), 'r+b', buffering=0) as f:
            control(f, 51)
            for i, value in enumerate([b'BolinLab', b'MacTrackpadUSBProbe', b'Minimal Trackpad',
                                       b'1', None, b'BolinTrackpadAOA']):
                if value:
                    control(f, 52, i, value+b'\0')
            control(f, 53)
        for _ in range(100):
            time.sleep(0.15)
            with contextlib.suppress(OSError):
                if accessory(device):
                    break
        else:
            raise TimeoutError('等待手机进入 USB 配件模式超时')
    for interface in device.glob('*:*'):
        if [attr(interface,n) for n in ('bInterfaceClass','bInterfaceSubClass','bInterfaceProtocol')] != ['ff','ff','00']:
            continue
        endpoints = [int(attr(p,'bEndpointAddress'),16) for p in interface.glob('ep_*')
                     if attr(p,'type').lower()=='bulk']
        incoming = next((ep for ep in endpoints if ep & 128), None)
        outgoing = next((ep for ep in endpoints if not ep & 128), None)
        if incoming is None or outgoing is None:
            continue
        with open(usb_node(device),'r+b',buffering=0) as f:
            number = struct.pack('I',int(attr(interface,'bInterfaceNumber'),16))
            fcntl.ioctl(f, 0x8004550f, number)  # USBDEVFS_CLAIMINTERFACE
            try:
                need_hello = True
                while True:
                    try:
                        if need_hello:
                            bulk(f, outgoing, LINUX_HELLO)
                            need_hello = False
                        data = bulk(f, incoming)
                        if data:
                            yield data
                    except TimeoutError:
                        yield None
                        need_hello = True
            finally:
                with contextlib.suppress(OSError):
                    fcntl.ioctl(f, 0x80045510, number)
    raise ValueError('未找到可用的 USB 配件接口')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument('--list', action='store_true', help='列出非 Apple 的 USB 端口')
    group.add_argument('--apple', action='store_true', help='连接一台已信任的 Apple USB 设备')
    group.add_argument('--mobile', metavar='PORT', help='选择 Android 或鸿蒙手机的 USB 端口')
    args = parser.parse_args()
    if args.list:
        for port, device in ports().items():
            print(port, attr(device,'idVendor')+':'+attr(device,'idProduct'), usb_node(device))
        return
    desktop = Desktop()
    print('等待 USB 连接。请先在电脑上聚焦普通文本框，按 Ctrl+C 停止。')
    receive(apple() if args.apple else mobile(args.mobile), desktop)


if __name__ == '__main__':
    try:
        main()
    except KeyboardInterrupt:
        pass
    except (OSError, ImportError, ValueError, EOFError) as error:
        sys.exit(str(error))
