"""Exercise the real TLS framing with local file descriptors and disposable credentials."""
from pathlib import Path
import base64, hashlib, os, socket, ssl, struct, subprocess, sys, tempfile, threading
root=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/'Sources'))
import android_wifi as wifi

def frame(tag,x=0,y=0):
    return struct.pack('<Bff',tag,x,y)
def check_session(server,client,pin,auth,key,prefix=None,payload=b'',expected=None):
    left,right=socket.socketpair()
    left.settimeout(3.0)
    right.settimeout(3.0)
    events=[]
    failures=[]
    def run():
        try:
            with server.wrap_socket(left,server_side=True) as tls:
                try:
                    auth.session(tls,events.append)
                except EOFError:
                    pass
        except BaseException as exc:
            failures.append(exc)
    th=threading.Thread(target=run,daemon=True)
    th.start()
    with client.wrap_socket(right,server_hostname='bolinpad.local') as tls:
        assert hashlib.sha256(tls.getpeercert(binary_form=True)).digest()==pin
        tls.sendall(key[:5])
        tls.sendall(key[5:])
        if prefix:
            assert wifi.exact(tls,len(prefix))==prefix
            tls.sendall(payload[:3])
            tls.sendall(payload[3:])
        else:
            # Python 3.15 / OpenSSL may write a close alert while reading
            # the already closed, deliberately rejected socket pair.
            try:
                assert tls.recv(2)==b''
            except (BrokenPipeError, ConnectionResetError):
                pass
    th.join(4)
    assert not th.is_alive() and not failures,failures
    assert events==(expected or []),(len(events),len(expected or []))

with tempfile.TemporaryDirectory() as d:
    folder=Path(d)
    key,cert=folder/'key.pem',folder/'certificate.pem'
    subprocess.run(['/usr/bin/openssl','req','-new','-newkey','ec','-pkeyopt','ec_paramgen_curve:prime256v1','-pkeyopt','ec_param_enc:named_curve',
                    '-nodes','-x509','-sha256','-days','1825','-config',str(root/'Sources/mobile.cnf'),
                    '-keyout',str(key),'-out',str(cert)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    server,fields=wifi.context(str(folder))
    ads=dict(kv.split('=',1) for kv in fields)
    assert ads['host']=='bolinpad.local' and ads['v']=='3'
    assert max(map(len,fields))<255 and sum(len(x)+1 for x in fields)<=1250
    der=base64.b64decode(''.join(ads[f'c{i}'] for i in range(len(fields)-2)),validate=True)
    assert der==ssl.PEM_cert_to_DER_cert(cert.read_text())
    pin=hashlib.sha256(der).digest()
    client=ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    client.load_verify_locations(str(cert))
    client.minimum_version=ssl.TLSVersion.TLSv1_2
    token=os.urandom(32)
    for invalid in [b'', token[:31], token+b'?', token+os.urandom(32)]:
        try:
            wifi.Authorization(invalid)
        except ValueError:
            pass
        else:
            raise AssertionError('Invalid credential size accepted')
    auth=wifi.Authorization(token)
    def run(*args):check_session(server,client,pin,auth,*args)
    run(os.urandom(32))
    run(token,b'OK',frame(8),[frame(8),wifi.OFFLINE])
    run(os.urandom(32))
    messages=[frame(i) for i in range(1,21) if i!=9]+[frame(22,1,0),frame(21,49,2),frame(24,55),frame(24,13),frame(25,13),frame(25,55),frame(22),bytes([23,1,2])+bytes(6)]
    messages.append(struct.pack('<BII',8,0xc5000000 | (0x123456789abc >> 23),
                                0x45000000 | (0x123456789abc & 0x7fffff)))
    messages.extend(bytes.fromhex(data) for data in [
        '1a80e4bda0e5a5bdef','1a01bc8c4d616320e5','1a02928c204c696e75','1a0378efbc81f09f8c','1a4490000000000000'])
    run(token,b'OK',b''.join(messages),messages+[wifi.OFFLINE])
    for bad in [frame(9),frame(26),frame(240),frame(0),frame(1,float('nan')),frame(1,float('inf')),frame(1,-4097),frame(24,34,1),frame(22,0,1),bytes([23,7])+bytes(7),frame(1)[:4]]:
        run(token,b'OK',bad,[wifi.OFFLINE])
    client.maximum_version=ssl.TLSVersion.TLSv1_2
    run(token,b'OK',frame(8),[frame(8),wifi.OFFLINE])
    print('PASS: Bonjour cert, TLS 1.2 and default, USB-only credentials, reconnect, unknown token, fragmented and combined events, invalid packets, disconnect')
