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

OFFLINE = bytes(9)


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
    if tag == 26:
        index, last = data[1] & 63, data[1] & 64
        if index >= 48 or (index == 0) != bool(data[1] & 128):
            return False
        if not last:
            return index < 47 and 0 not in data[2:]
        return data[2] != 0 and 0 not in data[2:].rstrip(b'\0')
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
    def __init__(self, token):
        if len(token) != 32:
            raise ValueError('Expected a single USB-provisioned credential')
        self.token = token

    def session(self, tls, sink):
        """A TLS connection can prove possession of the USB key, never enroll a client."""
        if not hmac.compare_digest(exact(tls, 32), self.token):
            return
        tls.sendall(b'OK')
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
    auth = Authorization(sys.stdin.buffer.read(33))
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
            while os.getppid() != 1:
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
