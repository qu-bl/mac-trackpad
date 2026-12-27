// Use the real ArkTS state machines with in-memory, deterministic Kit adapters.
// This test never touches a phone, network socket, Mac receiver or real credentials.
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { createHash, createHmac, createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
function source(name) {
  return readFileSync(new URL('../entry/src/main/ets/core/' + name + '.ets', import.meta.url), 'utf8')
    .replace(/^import .*;$/gm, '');
}
const modules = ['Wire','Credential','Discovery','Bluetooth','Link'].map(source).join('\n');
const preload = 'const { preferences, common, mdns, socket, util, cryptoFramework, asset, usbManager, fs, canIUse, abilityAccessCtrl, ble, constant } = globalThis.Kit;\n';
const src = stripTypeScriptTypes(preload + modules, {mode:'transform'});
const next = () => new Promise(resolve => setImmediate(resolve));
const sha = data => createHash('sha256').update(data).digest();
const cert = new Uint8Array([48, 3, 0, 5, 20, 24]);
const pin = sha(cert);
const saved = Buffer.alloc(32,0x51);
const stored = Buffer.concat([pin, saved]);

const usbWrites = [], wifiWrites = [];
let list = [];
let currentBrowser, currentSocket, peer;
function advertised(der) {
  const attr = (key, value) => ({key, value:[...Buffer.from(value)]});
  const c = Buffer.from(der).toString('base64');
  return {serviceName:'Mac',host:{ address:'192.168.1.1' }, port: 12345,
    serviceAttribute: [attr('v','3'),attr('host','bolinpad.local'),attr('c0',c.slice(0,4)),attr('c1',c.slice(4))]};
}
const persisted = [];
const service='533dca70-f64b-4e22-9b69-0e2f7cb91c30';
const channel='533dca72-f64b-4e22-9b69-0e2f7cb91c30';
let asked=0, scanned=0, granted=false, found, device, badProof=true, mtu=23;
const packets=[], received=[], challenges=[];
const crypto={
  createRandom:()=>({async generateRandom(n){return {data:new Uint8Array(randomBytes(n))}}}),
  createSymKeyGenerator(algorithm) {
    assert.ok(['HMAC','AES256'].includes(algorithm));
    return {async convertKey(blob){return Buffer.from(blob.data)}};
  },
  createMac(algorithm) {
    assert.equal(algorithm,'SHA256');
    return {async init(key){this.hash=createHmac('sha256',key)},async update(blob){this.hash.update(blob.data)},
      async doFinal(){return {data:this.hash.digest()}}};
  },
  CryptoMode:{ENCRYPT_MODE:0},
  createCipher(name) {
    assert.equal(name,'AES256|GCM|NoPadding');
    return {async init(mode,key,params){
      assert.equal(mode,0);assert.equal(params.aad.data.length,0);
      this.cipher=createCipheriv('aes-256-gcm',key,params.iv.data);
    },async doFinal({data}){
      return {data:Buffer.concat([this.cipher.update(data),this.cipher.final(),this.cipher.getAuthTag()])};
    }};
  }
};
const ble={
  GattWriteType:{WRITE:1}, ScanDuty:{SCAN_MODE_BALANCED:1},
  on(type,callback){assert.equal(type,'BLEDeviceFind');found=callback},
  off(type,callback){assert.equal(found,callback);found=null},
  startBLEScan(filters){assert.equal(filters[0].serviceUuid.toLowerCase(),service);scanned++},
  stopBLEScan(){},
  createGattClientDevice(id){
    const server=randomBytes(16);
    let client,fragments=[],seq=0;
    const derive=label=>createHmac('sha256',saved).update(label).update(client).update(server).digest();
    return device={
      on(type,callback){this[type]=callback},off(){},
      connect(){this.BLEConnectionStateChange({state:2})},disconnect(){this.disconnected=true},close(){this.closed=true},
      setBLEMtuSize(){if(mtu===23)throw Error('No negotiation');this.BLEMtuChange(mtu)},
      async getServices(){return [{serviceUuid:service,characteristics:[{characteristicUuid:channel}]}]},
      async readCharacteristicValue(){
        const proof=derive('pad1-auth').subarray(0,16);
        if(badProof) proof[0]^=1;
        return {characteristicValue:new Uint8Array(Buffer.concat([server,proof])).buffer};
      },
      async writeCharacteristicValue(item,type){
        assert.equal(type,1);assert.equal(item.characteristicUuid,channel);
        const b=Buffer.from(item.characteristicValue);
        assert.ok(b.length<=mtu-3);
        if(!client){
          assert.equal(b[0],1);assert.equal(b.length,17);
          client=b.subarray(1);challenges.push(client.toString('hex'));return;
        }
        assert.ok([2,3].includes(b[0]));packets.push(b[0]);fragments.push(b.subarray(1));
        if(b[0]===2)return;
        const sealed=Buffer.concat(fragments);fragments=[];
        const iv=Buffer.alloc(12);iv.writeUInt32BE(seq++,8);
        const decrypt=createDecipheriv('aes-256-gcm',derive('pad1-data'),iv);
        decrypt.setAuthTag(sealed.subarray(-16));
        const plain=Buffer.concat([decrypt.update(sealed.subarray(0,-16)),decrypt.final()]);
        assert.ok(plain.length>=9 && plain.length<=72 && plain.length%9===0);
        for(let i=0;i<plain.length;i+=9) received.push(plain[i]);
      }
    };
  }
};
const choices=new Map();
globalThis.Kit = {
  preferences:{getPreferencesSync:()=>({
    getSync:(key,fallback)=>choices.get(key)??fallback,
    putSync:(key,value)=>choices.set(key,value),
    async flush(){}
  })},
  ble,constant:{ProfileConnectionState:{STATE_CONNECTED:2,STATE_DISCONNECTED:0}},
  abilityAccessCtrl:{GrantStatus:{PERMISSION_GRANTED:0},createAtManager(){return {
    checkAccessTokenSync:()=>granted?0:-1,
    async requestPermissionsFromUser(){asked++;return {authResults:[granted?0:-1]}}
  }}},
  asset: {
    Tag: {ALIAS:0, RETURN_TYPE:1, SECRET:2, CONFLICT_RESOLUTION:3},
    ConflictResolution:{OVERWRITE:0}, ReturnType:{ALL:0},
    async add(obj) { assert.equal(Buffer.from(obj.get(0)).toString(),'mac-trackpad/usb/v2'); persisted.push(obj.get(2)); },
    async query(obj) {
      if (Buffer.from(obj.get(0)).toString() !== 'mac-trackpad/usb/v2') return [new Map([[2,stored]])];
      return persisted.length ? [new Map([[2,persisted.at(-1)]])] : []; }
  },
  util: {Base64Helper: class {decodeSync(raw){return new Uint8Array(Buffer.from(raw,'base64'))}},
    TextEncoder: class {encodeInto(value){return new TextEncoder().encode(value)}}},
  cryptoFramework:{ ...crypto,createMd(){return {
    async update(input){this.leaf=input.data}, async digest(){return {data:sha(this.leaf)}}}} },
  mdns: {
    createDiscoveryService(ctx,type) {
      assert.equal(type,'_bolinpad._tcp');
      return currentBrowser={on(key,fn){this[key]=fn},off(){},startSearchingMDNS(){},stopSearchingMDNS(){}};
    },
    async resolveLocalService(ctx,info){return info}
  },
  socket: { constructTLSSocketInstance() {
    return currentSocket = {on(key,fn){this["event"+key]=fn}, async bind(addr){assert.equal(addr.family,1)},
      async connect(opts){
      // MatePad Pro Max (HarmonyOS 7) did not retain pre-connect callbacks.
      for(const kind of ['message','error','close'])delete this['event'+kind];
      assert.equal(opts.skipRemoteValidation,false); assert.ok(opts.secureOptions.ca[0].includes('CERTIFICATE'))},
      async getRemoteCertificate(){return {data:peer}},async setExtraOptions(){},
      async send(data){wifiWrites.push(Buffer.from(data))}, async close(){this.stopped=true}};
  }},
  canIUse: () => true,
  usbManager: {getAccessoryList:()=>list,hasAccessoryRight:()=>true,openAccessory:()=>({accessoryFd:88}),closeAccessory:()=>{}},
  fs: {async read(fd,data){new Uint8Array(data).set(Buffer.concat([Buffer.from('PAD2'),stored]));return 68},
    async write(fd,data){usbWrites.push(Buffer.from(data));return data.byteLength}}
};
const api = await import('data:text/javascript;base64,'+Buffer.from(src).toString('base64'));
const messages = [], notices = [];
const makeLink = () => new api.Link({applicationInfo:{accessTokenId:1}},data=>messages.push(data),note=>notices.push(note));
const link = makeLink();
const accessory={manufacturer:'BolinLab',product:'MacTrackpadUSBProbe',version:'1'};
const search=async target=>{
  target.nextWiFi=0;target.nextBluetooth=0;target.tick();await next();
};
try {
  link.start();await next();
  await search(link);
  assert.equal(messages.at(-1).paired,false);
  assert.equal(currentBrowser,undefined);
  assert.equal(asked,0);assert.equal(scanned,0);
  list=[accessory];link.nextUSB=0;link.tick();await next();
  assert.equal(messages.at(-1).route,'usb');
  assert.deepEqual(Buffer.from(persisted.at(-1)),stored);
  assert.equal(usbWrites.shift()[0],8);
  assert.equal(asked,0);assert.equal(scanned,0);
  list=[];link.closeUSB();
  const priorRead = globalThis.Kit.fs.read;
  const recordsBefore = persisted.length;
  globalThis.Kit.fs.read=async(fd,data)=>{new Uint8Array(data).set(Buffer.from('QJLX'));return 68};
  list=[accessory];link.nextUSB=0;link.tick();await next();
  assert.equal(messages.at(-1).host,'Linux');assert.equal(messages.at(-1).paired,true);
  assert.equal(usbWrites.shift()[0],8);
  assert.equal(persisted.length,recordsBefore);
  assert(link.sendText(api.dictationFrames(Buffer.from('你好，Mac 和 Linux！🌐'))));await next();
  assert.deepEqual(usbWrites.splice(0).map(f=>f[0]),[26,26,26,26,26]);
  list=[];link.closeUSB();globalThis.Kit.fs.read=priorRead;
  await search(link);
  assert.equal(asked,1);assert.equal(scanned,0);
  // A fresh ability must not ask again after the user declined.
  assert.equal(await new api.BluetoothAccess().allowed({applicationInfo:{accessTokenId:1}}),false);
  assert.equal(asked,1);
  peer=cert;
  currentBrowser.serviceFound(advertised([48,1,2]));
  await next();
  assert.equal(currentSocket,undefined);
  peer=Uint8Array.of(48,7);
  currentBrowser.serviceFound(advertised(cert));await next();
  assert.equal(wifiWrites.length,0);assert.equal(currentSocket.stopped,true);
  await search(link);
  assert.equal(asked,1);assert.equal(scanned,0);
  peer=cert;
  currentBrowser.serviceFound(advertised(cert));await next();
  assert.deepEqual(wifiWrites.shift(),saved);
  currentSocket.eventmessage({message:Uint8Array.of(69,78).buffer});
  assert.equal(currentSocket.stopped,true);
  assert.equal(messages.at(-1).route,'offline');assert.equal(persisted.length,1);
  await search(link);
  currentBrowser.serviceFound(advertised(cert));await next();
  assert.deepEqual(wifiWrites.shift(),saved);
  for(const byte of Buffer.from('OK'))currentSocket.eventmessage({message:Uint8Array.of(byte).buffer});
  await next();
  assert.equal(messages.at(-1).route,'wifi');assert.equal(wifiWrites.shift()[0],8);
  link.send(api.command('keyboardDown',18,0));
  link.send(api.command('keyboardUp',18,0));await next();
  assert.deepEqual(wifiWrites.splice(0).map(f=>f[0]),[24,25]);
  link.stop();await next();
  assert.equal(messages.at(-1).connected,false);
  assert.equal(wifiWrites.shift()[0],7);

  const nextRun=makeLink();
  try {
    granted=true;
    nextRun.start();await next();await search(nextRun);
    assert.equal(scanned,1);
    found([{deviceId:'unknown'}]);await next();
    assert.equal(device.closed,true);
    assert.equal(messages.at(-1).route,'offline');
    assert.deepEqual(packets,[]);assert.deepEqual(received,[]);
    badProof=false;
    await search(nextRun);
    found([{deviceId:'unknown'},{deviceId:'Mac'}]);await next();
    assert.equal(messages.at(-1).route,'bluetooth');
    assert.deepEqual(packets.splice(0),[2,3]);assert.deepEqual(received.splice(0),[8]);
    for(let i=0;i<10;i++)nextRun.send(api.command('click'));
    await next();
    assert.deepEqual(received.splice(0),Array(10).fill(5));
    assert.equal(packets.splice(0).filter(n=>n===3).length,3);
    device.BLEConnectionStateChange({state:0});
    assert.equal(messages.at(-1).route,'offline');
    await search(nextRun);
    mtu=185;
    found([{deviceId:'Mac'}]);await next();
    assert.equal(messages.at(-1).route,'bluetooth');assert.equal(received.shift(),8);
    assert.deepEqual(packets.splice(0),[3]);
    nextRun.stop();await next();
    assert.equal(received.shift(),7);assert.equal(device.closed,true);
    assert.equal(new Set(challenges).size,3);
    nextRun.start();await next();await search(nextRun);
    mtu=23;found([{deviceId:'Mac'}]);await next();
    assert.equal(messages.at(-1).route,'bluetooth');
    currentBrowser.serviceFound(advertised(cert));await next();
    assert.deepEqual(wifiWrites.shift(),saved);
    currentSocket.eventmessage({message:Uint8Array.of(79,75).buffer});await next();
    assert.equal(messages.at(-1).route,'wifi');
    assert.equal(device.closed,true);
    device.BLEConnectionStateChange({state:0});
    assert.equal(messages.at(-1).route,'wifi');
    list=[accessory];nextRun.nextUSB=0;nextRun.tick();await next();
    assert.equal(messages.at(-1).route,'usb');
    assert.equal(currentSocket.stopped,true);
    currentSocket.eventmessage({message:Uint8Array.of(79,75).buffer});
    nextRun.send(api.command('leftDown'));await next();
    assert.deepEqual(usbWrites.splice(0).map(f=>f[0]),[8,3]);
    nextRun.stop();await next();
    assert.equal(usbWrites.shift()[0],7);
    assert.equal(messages.at(-1).route,'offline');
    assert.equal(persisted.length,1);
  } finally {nextRun.stop()}
} finally {link.stop()}
console.log('PASS USB-only enrollment, TLS pinning, untrusted host rejection, BLE permission, HMAC, AES-GCM, MTU 23/185, batch, reconnect, release, USB > Wi-Fi > BLE');
