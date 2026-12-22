"""Exercise the real Mac helper with ephemeral local credentials and zero OS input."""
from pathlib import Path
import hashlib, json, os, socket, ssl, struct, subprocess, sys, tempfile, threading
here=Path(__file__).resolve().parent
mac=here.parents[2]/'Apple'
sys.dont_write_bytecode=True
sys.path.insert(0,str(mac/'HostTools'))
import android_wifi as wifi

with tempfile.TemporaryDirectory(dir=os.environ.get('TMPDIR')) as tmp, socket.socket() as server:
    cert=Path(tmp)/'certificate.pem'
    subprocess.run(['openssl','req','-new','-newkey','ec','-pkeyopt','ec_paramgen_curve:prime256v1',
      '-pkeyopt','ec_param_enc:named_curve','-nodes','-x509','-sha256','-days','1',
      '-config',str(mac/'Sources/mobile.cnf'),'-keyout',str(Path(tmp)/'key.pem'),'-out',str(cert)],
      check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    ctx, fields=wifi.context(tmp)
    pin=hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert.read_text())).hexdigest()
    secret,ticket=os.urandom(32),os.urandom(32)
    auth=wifi.Authorization(secret+ticket)
    server.bind(('127.0.0.1',0))
    server.listen(2)
    server.settimeout(10)
    sessions=[]
    def main():
        for i in range(2):
            conn,_=server.accept()
            sink=[]
            with conn:
                conn.settimeout(5)
                with ctx.wrap_socket(conn,server_side=True) as channel:
                    try: auth.session(channel,sink.append)
                    except (EOFError,OSError): pass
            sessions.append(sink)
    task=threading.Thread(target=main,daemon=True)
    task.start()
    data=dict(port=server.getsockname()[1],fields=fields,code='BP1:'+pin+':'+ticket.hex())
    subprocess.run([os.getenv('NODE','node'),str(here/'loopback.mjs')],input=json.dumps(data).encode(),check=True,timeout=15)
    task.join(5)
    def frame(t,x=0,y=0): return struct.pack('<Bff',t,x,y)
    expected=[frame(8),frame(1,3.5,-1),frame(5),frame(22,1),frame(24,55),frame(25,55),
      bytes([23,249,127])+bytes(6),frame(7),frame(0)]
    assert sessions==[[wifi.ENROLLED]+expected,expected], [[b[0] for b in a] for a in sessions]
    print('PASS real TLS loopback, ephemeral QR, reconnect, 2 byte-exact sessions from ArkTS through Node adapter to Mac helper')
