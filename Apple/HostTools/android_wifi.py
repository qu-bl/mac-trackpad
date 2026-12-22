#!/usr/bin/env python3
"""Mobile receiver for Android and HarmonyOS NEXT. Parent supplies keying data through a pipe."""
import base64
import hmac
import os
import signal
import socket
import ssl
import struct
import subprocess
import sys
import time

OFFLINE = bytes(9)
ENROLLED = b'\xf0' + bytes(8)  # helper -> Mac app only. Never accepted from a client.
TICKET_LIFETIME = 120


def exact(conn, n):
    b = bytearray()
    while len(b) < n:
        part = conn.recv(n-len(b))
        if not part:
            raise EOFError()
        b += part
    return bytes(b)


def emit(data):
    sys.stdout.buffer.write(data)
    sys.stdout.buffer.flush()


def valid(data):
    """Reject malformed envelopes and reserved tags here and again in Swift before posting."""
    if len(data) != 9:
        return False
    tag = data[0]
    if tag == 23:
        word = int.from_bytes(data[1:], 'little')
        count = word & 7
        return count <= 5 and not (word >> (3 + count * 12))
    if not 1 <= tag <= 25 or tag == 9:
        return False
    x, y = struct.unpack_from('<ff', data, 1)
    if not (abs(x) <= 4096 and abs(y) <= 4096):
        return False
    if tag in (21, 24, 25):
        return x.is_integer() and 0 <= x <= 127 and y.is_integer() and 0 <= y <= (15 if tag == 21 else 0)
    if tag == 22:
        return (x,y) in ((0,0),(1,0),(1,1))
    return True


def records(pem):
    blob = base64.b64encode(ssl.PEM_cert_to_DER_cert(pem)).decode('ascii')
    fields = ['v=3','host=bolinpad.local']
    fields.extend('c%d=%s' % (i//190, blob[i:i+190]) for i in range(0,len(blob),190))
    if sum(len(row)+1 for row in fields) > 1250:
        raise ValueError('Certificate exceeds the mobile Bonjour profile')
    return fields


class Authorization:
    def __init__(self, keys):
        if len(keys) not in (32,64):
            raise ValueError('Invalid credentials')
        self.token = keys[:32]
        self.ticket = keys[32:]
        self.deadline = time.monotonic() + TICKET_LIFETIME

    def expired(self):
        return bool(self.ticket) and time.monotonic() >= self.deadline

    def session(self, tls, sink):
        """Single active network controller. An enrollment ticket is never a reconnect token."""
        presented = exact(tls, 32)
        if self.ticket:
            if self.expired() or not hmac.compare_digest(presented, self.ticket):
                return
            # Consume before writing. If that write fails, allow only the durable key to reconnect.
            self.ticket = b''
            tls.sendall(b'EN' + self.token)
            sink(ENROLLED)
        elif hmac.compare_digest(presented, self.token):
            tls.sendall(b'OK')
        else:
            return
        try:
            while True:
                frame = exact(tls, 9)
                if not valid(frame):
                    return
                sink(frame)
        finally:
            sink(OFFLINE)


def context(folder):
    cert_path = os.path.join(folder, 'certificate.pem')
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(cert_path, os.path.join(folder, 'key.pem'))
    with open(cert_path, encoding='ascii') as f:
        fields = records(f.read())
    return ctx, fields


def main():
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    if len(sys.argv) != 2:
        return 2
    auth = Authorization(sys.stdin.buffer.read(65))
    tls, fields = context(sys.argv[1])
    with socket.socket(socket.AF_INET6,socket.SOCK_STREAM) as srv:
        srv.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
        srv.setsockopt(socket.IPPROTO_IPV6,socket.IPV6_V6ONLY,0)
        srv.bind(('::',0))
        srv.listen(5)
        srv.settimeout(1.0)
        name = '极简触控板 · 鸿蒙' if os.path.basename(sys.argv[1]) == 'HarmonyWiFi' else '极简触控板 · 安卓'
        advertise = subprocess.Popen(['/usr/bin/dns-sd','-R',name,'_bolinpad._tcp','local.',
                                      str(srv.getsockname()[1]), *fields],
                                     stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        try:
            while not auth.expired() and os.getppid() != 1:
                if advertise.poll() is not None:
                    return 4
                try:
                    conn,_ = srv.accept()
                except socket.timeout:
                    continue
                with conn:
                    conn.settimeout(2.5)
                    conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                    try:
                        with tls.wrap_socket(conn,server_side=True) as s:
                            auth.session(s, emit)
                    except (OSError,EOFError):
                        pass
        finally:
            advertise.terminate()
            try:
                advertise.wait(timeout=1)
            except subprocess.TimeoutExpired:
                advertise.kill()
                advertise.wait()
    return 0

if __name__ == '__main__':
    raise SystemExit(main())
