import argparse,json,os,plistlib,selectors,socket,struct,sys,time
def rec(s,n):
 b=b''
 while len(b)<n:
  t=s.recv(n-len(b))
  if not t: raise OSError('usbmuxd closed')
  b+=t
 return b
def mux():
 s=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM);s.settimeout(3);s.connect('/var/run/usbmuxd');return s
def ask(s,kind,**kw):
 b=plistlib.dumps(dict(MessageType=kind,ProgramName='TouchPadUSB',**kw))
 s.sendall(struct.pack('<4I',16+len(b),1,8,1)+b)
 n,v,m,t=struct.unpack('<4I',rec(s,16))
 if not (16<n<524288 and (v,m,t)==(1,8,1)): raise OSError('invalid usbmuxd response')
 return plistlib.loads(rec(s,n-16))
def scan():
 with mux() as s:
  ds=ask(s,'ListDevices').get('DeviceList',[])
 ids=[d['DeviceID'] for d in ds if d['Properties'].get('ConnectionType')=='USB' and (not a.udid or d['Properties'].get('SerialNumber')==a.udid)]
 if len(ids)!=1: raise OSError('connect exactly one trusted USB iPhone')
 return ids[0]
def usb():
 d=scan();s=mux()
 try:
  r=ask(s,'Connect',DeviceID=d,PortNumber=socket.htons(49371))
  if r.get('Number')!=0: raise OSError('phone USB port not waiting (code %s)'%r.get('Number','?'))
  return s
 except Exception:
  s.close();raise
def direct():
 if not a.udid: raise OSError("USB auto mode needs one trusted device")
 enrollment=sys.stdin.buffer.read(48) if a.enroll else b""
 if a.enroll and len(enrollment)!=48: raise OSError("USB enrollment input missing")
 parent=os.getppid()
 out=sys.stdout.buffer
 def frame(tag, data=b"\0"*9):
  out.write(bytes([tag])+data);out.flush()
 while parent>1 and os.getppid()==parent:
  up=False
  try:
   with usb() as s:
    # Physical USB + exact previously trusted iPhone only; do not open a TCP listener.
    s.sendall(bytes([0x51])+enrollment if a.enroll else bytes([0x50]))
    frame(1);up=True
    while os.getppid()==parent:
     frame(2,rec(s,9))
  except (OSError,ValueError):
   if up: frame(0)
   time.sleep(0.55)
def main():
 if a.list_usb:
  with mux() as s:
   items=ask(s,'ListDevices').get('DeviceList',[])
  print(json.dumps([{'serial':d['Properties']['SerialNumber']} for d in items if
      d.get('Properties',{}).get('ConnectionType')=='USB' and d.get('Properties',{}).get('SerialNumber')]))
  return
 if a.direct:
  direct();return
 scan()
 if a.probe:
  with usb(): print('PASS: actual USB tunnel reached TouchPhone app port',flush=True)
  return
 end=time.monotonic()+60*max(1,min(a.minutes,480))
 with socket.socket(socket.AF_INET,socket.SOCK_STREAM) as l:
  l.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1);l.bind(('127.0.0.1',49372));l.listen(1);l.settimeout(0.5)
  print('USB bridge listening (local only)',flush=True)
  while time.monotonic()<end:
   try: c,_=l.accept()
   except socket.timeout: continue
   try:
    with c,usb() as s,selectors.DefaultSelector() as sel:
     print('USB transport reached phone app',flush=True)
     c.settimeout(2);s.settimeout(2);sel.register(c,1,s);sel.register(s,1,c)
     live=True
     while live and time.monotonic()<end:
      for k,_ in sel.select(.5):
       b=k.fileobj.recv(4096)
       if not b: live=False;break
       k.data.sendall(b)
   except OSError as e: print(str(e),flush=True)
   finally: print('USB connection closed',flush=True)
p=argparse.ArgumentParser();p.add_argument('--udid');p.add_argument('--list-usb',action='store_true');p.add_argument('--probe',action='store_true');p.add_argument('--direct',action='store_true');p.add_argument('--enroll',action='store_true');p.add_argument('--minutes',type=int,default=180);a=p.parse_args()
try: main()
except OSError as e: print(str(e),flush=True);raise SystemExit(1)

