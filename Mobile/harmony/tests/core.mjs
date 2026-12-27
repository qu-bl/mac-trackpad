// Node 22.13+ runs the platform-independent ArkTS source directly.
// These checks do not stand in for compiling or running a HAP.
import { strict as assert } from 'node:assert';
import { stripTypeScriptTypes } from 'node:module';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const {layout} = require('../../shared/keyboard.js');
function source(name) {
  return readFileSync(new URL('../entry/src/main/ets/' + name + '.ets', import.meta.url), 'utf8');
}
function run(module) {
  const js = stripTypeScriptTypes(module, {mode:'transform'});
  return import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'));
}
const wire = await run(source('core/Wire'));
const {posture,split} = await run(source('core/Display'));
const box = (x,y,width,height) => ({x,y,width,height});
const typed = ['move','scroll','leftDown','leftUp','click','rightClick','release','heartbeat',
  '', 'zoom','rotate','smartZoom','page','notifications','lookup','desktop','apps','mission',
  'appExpose','spaces','keyboardTap','keyboardVisible','','keyboardDown','keyboardUp'];
for (const [i,key] of typed.entries()) {
  if (!key) continue;
  const [x,y]= i===21 ? [1,0] : i>=20 ? [12,0] : [12.5,-0.25];
  const frame = wire.command(key, x, y);
  assert.equal(frame.length, 9);
  assert.equal(frame[0], i+1);
  assert.equal(Buffer.from(frame).readFloatLE(1),x);
  assert.equal(Buffer.from(frame).readFloatLE(5),y);
}
for (const key of ['enrolled', 'test', '', 'toString', 'padEvent']) assert.equal(wire.command(key), null);
for (const x of [NaN, Infinity, -4096.1, 'bad']) assert.equal(wire.command('move', x), null);
for(const bad of [['keyboardDown',128,0], ['keyboardUp',32,1], ['keyboardTap',10,16],['keyboardVisible',0,1]])
  assert.equal(wire.command(...bad),null);
for (let i=0;i<350;i++) {
  const points=Array.from({length:i%6},(_,k)=>({x:((i*31+k*41)%64)/63,y:((i*7+k*13)%64)/63}));
  const expected=Buffer.alloc(9);
  expected[0]=23;
  const bits=points.reduce((w,p,k)=>w+(BigInt(Math.round(p.x*63)) << BigInt(3+12*k))+
    (BigInt(Math.round(p.y*63)) << BigInt(9+12*k)),BigInt(points.length));
  expected.writeBigUInt64LE(bits,1);
  assert.deepEqual(Buffer.from(wire.contacts(points)),expected);
}
for (const invalid of [null,[{x:0,y:Infinity}],[{x:-1,y:0}],new Array(6).fill({x:0,y:0}),[{}]])
  assert.equal(wire.contacts(invalid),null);
assert.equal(wire.enrollment(Buffer.alloc(68)),null);
const valid=Buffer.concat([Buffer.from('PAD2'),Buffer.alloc(64,38)]);
assert.equal(wire.enrollment(valid).length,64);
const ack=new wire.Response();
assert.equal(ack.accept(Buffer.from('O')),0);
assert.equal(ack.accept(Buffer.from('K')),1);
assert.equal(ack.accept(Buffer.from('OK')),-1);
assert.equal(new wire.Response().accept(Buffer.from('OK')),1);
assert.equal(new wire.Response().accept(Buffer.from('EN')),-1);
assert.equal(new wire.Response().accept(Buffer.from('OK ')),-1);
assert.equal(new wire.Response().accept(Buffer.alloc(34)),-1);
assert.equal(posture(false,1),'none');
assert.equal(posture(true,2),'closed');
for(const status of [1,3,11,12,13,21,22,23]) {
  const fold=posture(true,status);
  assert.ok(['half','flat'].includes(fold));
  for(const density of [1,2,2.75,3.5]) for (const w of [1000,1800,2456]) for(const h of [1240,2200]) {
    const win=box(0,0,w,h);
    for(const cut of [box(w/2,0,0,h),box(w/2-16,0,24,h),box(0,h/2,w,0),box(0,h/2-1,w,10),null]) {
      const division=split(fold,cut?[cut]:[],w,h,0,win,density);
      const deck=layout({width:w/density,height:h/density,division,fold,tablet:true,
        insets:{top:14,left:8,right:5,bottom:6}});
      const {keyboard:k,pad:p} = deck;
      if (cut ? cut.height>cut.width : w>h) {
        assert.equal(deck.mode,'sideBySide');
        assert.ok(p.x>=w/density/2-0.001);
        assert.ok(k.x+k.width<=w/density/2+0.001);
        assert.ok(k.x+k.width<=p.x+0.001);
      } else {
        assert.equal(deck.mode,'stacked');
        assert.ok(p.y>=h/density/2-0.001);
        assert.ok(k.y+k.height<=h/density/2+0.001);
        assert.ok(k.y+k.height<=p.y+0.001);
      }
      assert.ok(p.width>0 && p.height>0 && k.width>0 && k.height>0);
    }
  }
}
assert.deepEqual(split('flat',[box(904,0,32,2200)],2200,1840,1,box(0,0,2200,1840),2),box(0,452,1100,16));
// Two off-centre hinges use a half-screen fallback. Their axis must be
// normalized to the current rotation before selecting the fallback direction.
for (const rotation of [1,3]) {
  const cuts = [box(616,0,8,2460),box(1236,0,8,2460)];
  for(const fold of ['flat','half']) {
    const win=box(0,0,2460,1860);
    const d=split(fold,cuts,2460,1860,rotation,win,2);
    assert.deepEqual(d,box(0,465,1230,0));
    assert.equal(layout({width:1230,height:930,fold,division:d}).mode,'stacked');
    const horizontal=cuts.map(r=>box(r.y,r.x,r.height,r.width));
    const side=split(fold,horizontal,1860,2460,rotation,box(0,0,1860,2460),2);
    assert.deepEqual(side,box(465,0,0,1230));
    assert.equal(layout({width:930,height:1230,fold,division:side}).mode,'sideBySide');
  }
}
assert.deepEqual(split('flat',[box(0,0,0,0)],2400,1800,1,box(0,0,2400,1800),2),box(600,0,0,900));
assert.equal(split('closed',[box(456,0,0,1800)],912,1800,0,box(0,0,912,1800),2),null);
assert.equal(layout({width:432,height:915,fold:'closed',tablet:true}).mode,'phone');
assert.equal(layout({width:1024,height:768,fold:'none',tablet:true}).mode,'tablet');
console.log('PASS 960 open/half fold layouts, cover, rotation, tablet, wire tags, 350 touch frames, split TLS acknowledgment');
const ui=source('pages/Index'), lan=source('core/Discovery');
assert.ok(ui.includes("methodList: ['post']"));
assert.ok(ui.includes('blockNetwork(true)')&&ui.includes('fileAccess(false)'));
assert.ok(!ui.includes('innerHTML'));
assert.ok(lan.includes('skipRemoteValidation: false') && !lan.includes('skipRemoteValidation: true'));
assert.ok(lan.indexOf('matches(der(peer.data), pin)') < lan.indexOf('link.send(this.credential'));
console.log('PASS bridge, TLS pin ordering, local page restrictions');

const linux = Uint8Array.from([...Buffer.from('QJLX'), ...new Uint8Array(64)]);
assert(wire.linuxHello(linux));
assert.equal(wire.enrollment(linux), null);
linux[40]=1;assert(!wire.linuxHello(linux));
const frames26=wire.dictationFrames(Buffer.from('你好，Mac 和 Linux！🌐'));
assert.deepEqual(frames26.map(x=>Buffer.from(x).toString('hex')),[
  '1a80e4bda0e5a5bdef','1a01bc8c4d616320e5','1a02928c204c696e75','1a0378efbc81f09f8c','1a4490000000000000']);
assert.equal(wire.dictationFrames(Buffer.from('好'.repeat(112))).length,48);
assert.equal(wire.dictationFrames(Buffer.from('好'.repeat(113))).length,0);
console.log('PASS HarmonyOS UTF-8 dictation and USB-only Linux greeting');
