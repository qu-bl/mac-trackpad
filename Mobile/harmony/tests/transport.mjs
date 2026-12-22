// Use the real ArkTS state machines with in-memory, deterministic Kit adapters.
// This test never touches a phone, network socket, Mac receiver or real credentials.
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { createHash } from 'node:crypto';
function source(name) {
  return readFileSync(new URL('../entry/src/main/ets/core/' + name + '.ets', import.meta.url), 'utf8')
    .replace(/^import .*;$/gm, '');
}
const modules = ['Wire','Credential','Discovery','Link'].map(source).join('\n');
const preload = 'const { common, mdns, socket, util, cryptoFramework, asset, usbManager, fs, canIUse } = globalThis.Kit;\n';
const src = stripTypeScriptTypes(preload + modules, {mode:'transform'});
const next = () => new Promise(resolve => setImmediate(resolve));
const sha = data => createHash('sha256').update(data).digest();
const cert = new Uint8Array([48, 3, 0, 5, 20, 24]);
const pin = sha(cert);
const ticket = Buffer.alloc(32,0x96), saved = Buffer.alloc(32,0x51);
const qr = 'BP1:' + pin.toString('hex') + ':' + ticket.toString('hex');
const stored = Buffer.concat([pin, saved]);
const creds = [];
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
globalThis.Kit = {
  asset: {
    Tag: {ALIAS:0, RETURN_TYPE:1, SECRET:2, CONFLICT_RESOLUTION:3},
    ConflictResolution:{OVERWRITE:0}, ReturnType:{ALL:0},
    async add(obj) { persisted.push(obj.get(2)); },
    async query() { return persisted.length ? [new Map([[2,persisted.at(-1)]])] : []; }
  },
  util: {Base64Helper: class {decodeSync(raw){return new Uint8Array(Buffer.from(raw,'base64'))}},
    TextEncoder: class {encodeInto(value){return new TextEncoder().encode(value)}}},
  cryptoFramework:{ createMd(){return {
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
const link = new api.Link({},data=>messages.push(data),note=>notices.push(note));
try {
  link.start(); await next();
  link.enroll(qr); await next();
  peer = cert;
  currentBrowser.serviceFound(advertised([48,1,2]));
  await next();
  assert.equal(currentSocket,undefined);
  peer = Uint8Array.of(48,7);
  currentBrowser.serviceFound(advertised(cert));
  await next();
  assert.equal(wifiWrites.length,0);
  assert.equal(currentSocket.stopped,true);
  assert.equal(persisted.length,0);
  link.enroll(qr); await next();
  peer = cert;
  currentBrowser.serviceFound(advertised(cert)); await next();
  assert.deepEqual(wifiWrites.shift(), ticket);
  const token = Buffer.concat([Buffer.from('EN'),saved]);
  for (let item of token) currentSocket.eventmessage({message:Uint8Array.of(item).buffer});
  await next();
  assert.deepEqual(Buffer.from(persisted.at(-1)),stored);
  assert.equal(messages.at(-1).route,'wifi');
  assert.equal(wifiWrites.shift()[0],8);
  link.send(api.command('keyboardDown',18,0));
  link.send(api.command('keyboardUp',18,0)); await next();
  assert.deepEqual(wifiWrites.splice(0).map(f=>f[0]),[24,25]);
  link.stop(); await next();
  assert.equal(messages.at(-1).connected,false);
  assert.equal(wifiWrites.shift()[0],7);
  const nextRun = new api.Link({},data=>messages.push(data),note=>notices.push(note));
  try {
    nextRun.start(); await next();
    currentBrowser.serviceFound(advertised(cert)); await next();
    assert.deepEqual(wifiWrites.shift(),saved);
    currentSocket.eventmessage({message:Uint8Array.of(79,75).buffer}); await next();
    assert.equal(messages.at(-1).route,'wifi');
    list=[{manufacturer:'BolinLab',product:'MacTrackpadUSBProbe',version:'1'}];
    nextRun.nextUSB=0; nextRun.tick(); await next();
    assert.equal(messages.at(-1).route,'usb');
    assert.equal(currentSocket.stopped,true);
    currentSocket.eventmessage({message:Uint8Array.of(79,75).buffer});
    nextRun.send(api.command('leftDown'));await next();
    assert.deepEqual(usbWrites.splice(0).map(f=>f[0]),[8,3]);
    nextRun.stop(); await next();
    assert.equal(usbWrites.shift()[0],7);
    assert.equal(messages.at(-1).route,'offline');
    assert.equal(persisted.length,1);
  } finally {nextRun.stop()}
} finally {link.stop()}
console.log('PASS mocked Kit adapters: both pin failures blocked, split EN, durable OK, USB priority, ordered keys, release, stale callbacks');
