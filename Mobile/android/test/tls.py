"""No desktop input, no Bonjour. All secrets and ports here are ephemeral test fixtures."""
from pathlib import Path
import hashlib, os, socket, ssl, struct, subprocess, sys, tempfile, threading
mac = Path(__file__).resolve().parents[3] / 'Apple'
sys.path.insert(0, str(mac / 'HostTools'))
import android_wifi as wifi

with tempfile.TemporaryDirectory() as scratch, socket.socket() as server:
    cert, key = [Path(scratch) / f for f in ('certificate.pem', 'key.pem')]
    subprocess.run(['openssl','req','-new','-newkey','ec','-pkeyopt','ec_paramgen_curve:prime256v1',
        '-pkeyopt','ec_param_enc:named_curve','-nodes','-x509','-sha256','-days','1','-config',
        str(mac/'Sources/mobile.cnf'),'-keyout',str(key),'-out',str(cert)],check=True,
        stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    ctx, _ = wifi.context(scratch)
    pin = hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert.read_text())).digest()
    token, ticket = os.urandom(32), os.urandom(32)
    auth = wifi.Authorization(token + ticket)
    server.bind(('127.0.0.1', 0))
    server.listen()
    server.settimeout(6)
    results = []
    def run():
        for idx in range(6):
            frames = []
            client, _ = server.accept()
            with client:
                client.settimeout(3)
                try:
                    with ctx.wrap_socket(client, server_side=True) as channel:
                        def collect(frame):
                            frames.append(frame)
                            if sum(f[0]==8 for f in frames) == 2:
                                channel.shutdown(socket.SHUT_RDWR)
                        try:
                            auth.session(channel,collect)
                        except (EOFError, OSError):
                            pass
                except ssl.SSLError:
                    assert idx == 0
            results.append(frames)
    thread = threading.Thread(target=run, daemon=True)
    thread.start()
    subprocess.run(['java','-cp',sys.argv[1],'io.bolin.trackpadusb.WifiTest'],
        input=struct.pack('>I',server.getsockname()[1])+pin+ticket,check=True,timeout=25)
    thread.join(5)
    def f(tag,x=0,y=0): return struct.pack('<Bff',tag,x,y)
    good = [f(8),f(5),f(22,1),f(24,55),f(25,55),bytes([23,249,127])+bytes(6),f(8),f(0)]
    assert results == [[],[],[wifi.ENROLLED]+good,[],good,[f(8),f(5),f(8),f(0)]], [[x[0] for x in row] for row in results]
    print('PASS Mac host received byte-exact click, key, contacts, idle heartbeat and disconnect events')
