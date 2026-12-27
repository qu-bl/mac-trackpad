// Run with node tests/gestures.cjs. Uses only synthetic touch samples and a fake monotonic clock.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs'), path = require('node:path');
require('../shared/gestures.js');
const {lessons, frame, create} = globalThis.PadGestures;
let checks = 0;
function eq(actual, expected, message) {
  ++checks;
  assert.deepEqual(actual, expected, message);
}
function ok(condition, message) {
  ++checks;
  assert.ok(condition, message);
}
function manualClock() {
  const timers = new Map();
  let time = 0, sequence = 0;
  return {
    now: () => time,
    setTimeout(fn, delay) {
      const id = ++sequence;
      timers.set(id, {due: time + delay, fn});
      return id;
    },
    clearTimeout: id => timers.delete(id),
    advance(end) {
      if (end < time) throw Error('Cannot rewind the sample clock');
      while (timers.size) {
        const [id, first] = [...timers].sort((a, b) => a[1].due - b[1].due)[0];
        if (first.due > end) break;
        time = first.due;
        timers.delete(id);
        first.fn();
      }
      time = end;
    },
    pending: () => timers.size,
  };
}
const point = (id, x, y = 300) => ({id, x, y});
const group = (n, dx=0, dy=0, gap=56) => Array.from({length:n},
  (_, i) => point(i, 175 + dx + (i - (n - 1) / 2) * gap, 300 + dy));
function fixture(lesson = -1, box = {width:390, height:844}) {
  const timer = manualClock();
  const f = {timer, holds: 0, haptics: 0, events: [], passed: [], contacts: []};
  const g = f.g = create({
    timer, size: () => box,
    send: (...event) => f.events.push(event),
    keyboard: () => { ++f.holds; },
    voice: phase => (f.voice ||= []).push(phase),
    haptic: () => { ++f.haptics; },
    contacts: (n, pts) => f.contacts.push([n, pts]),
    progress: i => f.passed.push(i)
  });
  f.keys = () => f.events.map(e => e[0]);
  f.at = (t, ps, ends) => { timer.advance(t); g.update(ps, t, ends); };
  f.tap = (start, n = 1, duration = 72) => { f.at(start, group(n)); f.at(start + duration, []); };
  f.swipe = (from, to, duration = 70) => { f.at(0, from); f.at(duration, to); f.at(duration + 15, []); };
  g.setLesson(lesson);
  return f;
}

eq(lessons.map(l => l.id), ['move','click','doubleClick','scroll','secondaryClick','smartZoom','zoom','rotate',
  'page','notifications','drag','lookup','mission','appExpose','spaces','desktop','apps','keyboard']);
ok(lessons.every(l=>l.title && l.detail && !('clip' in l)));
eq(new Set(lessons.map(l=>l.id)).size,18);
const data=fs.readFileSync(path.resolve(__dirname,'../shared/hand-data.js'),'utf8');
const mesh=Buffer.from(data.match(/PadPoseData='([^']+)'/)[1],'base64');
eq(mesh.readUInt32LE(16),19);
for(let i=0;i<19;i++)ok(mesh.readUInt32LE(24+12*i)>0);
for (const [w,h] of [[568,320],[750,382],[832,420],[915,412]]) {
  for (const [i, l] of lessons.entries()) {
    const rect = frame(i,w,h);
    ok(absDiff(rect.x + rect.width * l.center[0], w/2));
    ok(absDiff(rect.y + rect.height * l.center[1], h/2));
    eq(rect.width,rect.height);
    ok(rect.height >= h*2.8);
  }
}
function absDiff(a,b) {return Math.abs(a-b)<1e-7;}
for (const [w,h] of [[568,320],[750,382],[832,420],[402,796],[1024,768],[768,1024]]) {
  const rect=frame(18,w,h);
  eq(rect.width, rect.height);
  ok(absDiff(rect.x + rect.width/2, w/2));
  ok(rect.y + 0.048*rect.height > (h<460 ? 56:88));
  ok(rect.x + 0.197*rect.width > 0 && rect.x + 0.826*rect.width < w);
}

const cases = [
  f => f.swipe(group(1),group(1,12)),
  f => f.tap(0),
  f => { f.tap(0); f.tap(150); },
  f => f.swipe(group(2),group(2,2,20)),
  f => { f.tap(0,2); f.timer.advance(347); },
  f => { f.tap(0,2); f.tap(150,2); },
  f => f.swipe(group(2),group(2,0,0,88)),
  f => f.swipe(group(2),[point(0,175,272),point(1,175,328)]),
  f => f.swipe(group(2),group(2,-68)),
  f => f.swipe(group(2,162),group(2,133),290),
  f => f.swipe(group(3),group(3,-30)),
  f => f.tap(0,3),
  f => f.swipe(group(4),group(4,4,-49)),
  f => f.swipe(group(4),group(4,6,54)),
  f => f.swipe(group(4),group(4,-54,2)),
  f => f.swipe(group(4),group(4,0,0,88)),
  f => f.swipe(group(4),group(4,0,0,32)),
  f => { f.tap(0,10,485); f.g.dismissKeyboard(); }
];
for (const [i, run] of cases.entries()) {
  for (let j = 0; j < cases.length; j++) {
    const f = fixture(j);
    run(f);
    // A completed double-click starts with an individually valid first single tap.
    const expected = i === j || (i === 2 && j === 1) ? [j] : [];
    eq(f.passed, expected, lessons[i].id + ' tried during ' + lessons[j].id);
    if (j === 17) eq(f.events, []);
    if (j >= 10 && (i === 4 || i === 5)) eq(f.events, []);
    f.g.reset();
    eq(f.timer.pending(), 0);
  }
}
for (let i = 0; i < 100; ++i) {
  let f = fixture();
  f.at(0, group(1)); f.at(35,group(1,1.2 + (i % 30) * 0.1)); f.at(80 + 10 * (i%20), []);
  eq(f.events,[['click',1,0]]);
  f = fixture();
  const trio = group(3);
  f.at(0, trio.slice(0,1));
  f.at(20, [point(0,trio[0].x+2.4)]);
  f.at(35, trio.slice(0,2));
  f.at(50, group(3,0,3.5).slice(0,2));
  f.at(70, trio);
  f.at(90, group(3,0,0.6));
  f.at(120, trio.slice(0,2));
  f.at(160, trio.slice(0,1));
  f.at(180+10*(i%18), []);
  eq(f.keys(),['lookup']);
}
{
  const f = fixture();
  [0,150,290,420,900].forEach(t=>f.tap(t));
  eq(f.events.map(e=>e[1]),[1,2,3,1,1]);
}
{
  const f=fixture();
  f.at(0,group(1)); f.at(42,[],group(1,18));
  eq(f.keys(),[]);
  f.at(100,group(1)); f.at(118,group(1,18)); f.at(136,group(1)); f.at(152,[]);
  eq(f.keys(),['move','move']);
}
{
  const f=fixture(10);
  f.at(0,group(3)); f.at(45,group(3,15));
  eq(f.passed,[]);
  f.at(57,group(3,15).slice(0,2));
  eq(f.passed,[10]);
  f.at(75,[]);
  eq(f.keys(),['leftDown','move','leftUp']);
}
for (const release of [true,false]) {
  const f=fixture(10);
  f.at(0,group(3)); f.at(45,group(3,15)); f.g.reset(release); f.at(75,[]);
  eq(f.passed,[]);
  eq(f.keys(),release ? ['leftDown','move','leftUp','release'] : ['leftDown','move','leftUp']);
}
for (const [down,up,duration,pass] of [
  [0,0,31,false], [0,0,32,true], [85,80,225,true], [86,25,155,false], [40,81,155,false],
  [55,62,135,false], [15,0,226,false], [0,0,225,true],
]) {
  const f = fixture();
  f.at(0,group(2).slice(0,1)); f.at(down,group(2));
  f.at(duration - up,group(2).slice(1)); f.at(duration,[]);
  f.timer.advance(duration + 274);
  eq(f.keys(),[]);
  f.timer.advance(duration + 275);
  eq(f.keys(),pass ? ['rightClick']:[]);
}
{
  const f=fixture();
  f.tap(0,2); f.tap(160,2); f.timer.advance(700);
  eq(f.keys(),['smartZoom']);
}
for (const i of [0,1,3,6,7,8,9,10,11,12,13,14,15,16,17]) {
  const f=fixture();
  f.tap(0,2);
  const at=f.at;
  f.at=(t,pts)=>at(t+110,pts);
  cases[i](f);
  f.timer.advance(2000);
  ok(!f.keys().includes('rightClick'), 'pending click superseded by '+lessons[i].id);
}
{
  const f=fixture();
  f.at(0,group(2)); f.at(70,group(2).reverse()); f.at(145,[]);
  f.timer.advance(500);
  eq(f.keys(),['rightClick']);
}
{
  const f=fixture();
  f.at(0,group(2,162)); f.at(100,group(2,144,4)); f.at(240,group(2,134,6));
  f.at(250,group(2,105)); f.at(270,[]);
  eq(f.keys(),['notifications']);
}
{
  const f=fixture();
  f.at(0,group(4)); f.at(50,group(4,50)); eq(f.keys(),[]);
  f.at(60,group(4,37)); f.at(72,[]);
  eq(f.events,[['spaces',1,0]]);
}
for (const points of [group(4,53,53), group(4,60,2,81), group(4,37),group(4,0,-32)]) {
  const f=fixture(); f.swipe(group(4),points);
  eq(f.events,[]);
}
{
  const f=fixture();
  f.at(0,group(4)); f.at(50,group(4,0,-57)); f.at(90,group(4)); f.at(110,[]);
  eq(f.events,[]);
}
{
  const f=fixture();
  f.at(0,group(4)); f.at(40,[],group(4,0,55));
  eq(f.events,[['appExpose',0,0]]);
}
for (const [count,duration,travel,expected] of [
  [4,800,0,0], [10,419,0,0], [10,420,18,1], [10,506,18.1,0], [10,1400,0,1], [6,700,0,0], [11,800,0,0]
]) {
  const f=fixture();
  f.at(0,group(count)); f.at(80,group(count,travel)); f.at(180,group(count)); f.at(duration,[]);
  eq(f.holds,expected); eq(f.events,[]);
}
{
  const f = fixture(17);
  eq(f.g.dismissKeyboard(),false);
  f.at(0,group(10)); f.timer.advance(420);
  eq(f.holds,1);
  eq(f.passed,[]);
  f.g.reset(false);
  eq(f.g.dismissKeyboard(),true);
  eq(f.g.dismissKeyboard(),false);
  eq(f.passed,[17]);
  f.tap(600,10,500);
  eq(f.holds,1,'do not reopen the practice keyboard during the OK transition');
}
{
  const f=fixture(17);
  f.at(0,group(10)); f.timer.advance(420); f.g.reset();
  eq(f.g.dismissKeyboard(),false);
  eq(f.passed,[]);
}
{
  const f=fixture();
  f.g.update(group(10),0); f.g.update([],440); f.timer.advance(800);
  eq(f.holds,1);
}
{
  const f=fixture();
  f.at(0,group(10)); f.at(90,group(10).slice(1)); f.at(125,[...group(10).slice(1),point(11,73)]);
  f.at(700,[]);
  eq(f.holds,0); eq(f.events,[]);
}
{
  const f=fixture();
  f.at(0,group(6)); f.at(15,group(6,1)); f.at(37,group(6,2)); f.at(62,[]);
  eq(f.contacts.map(e=>[e[0],e[1].length]),[[6,5],[6,5],[0,0]]);
  ok(f.contacts[0][1].every(p=>p.x>=0 && p.x<=1 && p.y>=0 && p.y<=1));
}
{
  const f=fixture(-1, {width:390,height:844,bounded:true,corner:18});
  f.at(0,[point(0,388)]); f.at(40,[point(0,392)]); f.at(80,[point(0,358)]); f.at(115,[]);
  eq(f.events,[]);
  f.at(130,[point(0,1,1)]); f.at(150,[]); eq(f.events,[]);
  f.at(220,group(3)); f.at(300,group(3,15));
  f.at(320,group(3,238)); f.at(400,[]);
  eq(f.keys(),['leftDown','move','leftUp']);
}
{
  // Five is hold-to-talk, never a keyboard alias. A release is not a delayed start.
  const f=fixture();
  f.tap(0,5,419);eq(f.voice,undefined);
  f.at(500,group(5));f.timer.advance(920);eq(f.voice,['start']);
  f.at(960,group(5).slice(1));f.at(970,[]);eq(f.voice,['start','finish']);eq(f.holds,0);
  f.at(1100,group(5));f.timer.advance(1520);f.g.reset();eq(f.voice.slice(-2),['start','cancel']);
  f.at(1800,group(6));f.at(2600,group(5));f.at(3300,[]);eq(f.voice.length,4);
  const lesson=fixture(17);lesson.tap(0,5,600);eq(lesson.voice,undefined);eq(lesson.holds,0);
}
for(const delay of [260,500]){
  const f=fixture(),ten=group(10,0,0,34);
  f.at(0,ten.slice(0,5));f.at(delay,ten.slice(0,6));f.at(delay+20,ten);
  f.at(delay+500,ten.slice(0,5));f.at(delay+1200,[]);
  eq(f.voice||[],delay>420?['start','cancel']:[]);eq(f.holds,1);eq(f.keys(),[]);
}
{
  // Compare the exact 120 Hz velocity filter output exported from the Swift TrackFeel.
  const f=fixture();
  let x=0,y=0;
  f.at(0,group(1));
  for(let i=1;i<=20;++i){
    x+=i<10 ? 7.25 : -6.75; y+=i<8 ? -1.35 : 0.75;
    f.at(i*1000/120,group(1,x,y));
  }
  eq(f.events.map(e=>e.slice(1)),[[15,-2],[24,-5],[27,-5],[28,-5],[29,-6],[30,-5],[29,-6],[30,0],
    [30,3],[-27,3],[-28,3],[-27,3],[-28,3],[-27,3],[-28,3],[-28,3],[-27,3],[-28,3],[-27,3],[-28,4]]);
}
{
  const f=fixture();
  f.at(0,group(2));
  for (let i=1;i<=3;++i) f.at(i*1000/60,group(2,i*4-1,i*10));
  f.at(60,[]); f.timer.advance(2000);
  // First three direct scroll deltas, then first three 16 ms integration intervals.
  const reference = [27.91621345527071,27.91621345527071,27.91621345527071,
    19.151421112056248,17.34279111543115,15.704965282400622];
  for (let i=0;i<6;i++) ok(absDiff(f.events[i][2],reference[i]));
  ok(f.events.every(e=>e[0]==='scroll'));
  for (let i=4;i<f.events.length;i++) ok(f.events[i][2]<f.events[i-1][2]);
  eq(f.timer.pending(),0);
}
{
  const f=fixture();
  f.swipe(group(2),group(2,0,18)); f.at(150,group(1)); f.at(213,[]);
  eq(f.keys().at(-1),'click');
  eq(f.timer.pending(),0);
}
{
  const f=fixture();
  f.at(0,group(2)); f.at(50,[]); f.g.reset();
  f.timer.advance(500);
  eq(f.keys(),[]);
  f.at(520,group(10)); f.g.reset();
  f.timer.advance(1100);
  eq(f.holds,0);
  eq(f.contacts.at(-1),[0,[]]);
  eq(f.timer.pending(),0);
}
{
  const f=fixture();
  f.at(0,group(1)); f.at(20,[point(0,NaN)]); f.at(55,[]);
  f.at(65,[point(0,45),point(0,53)]); f.at(100,[]);
  f.at(125,[point(0,125)]); f.at(151,[point(1,125)]); f.at(180,[]);
  eq(f.events,[]);
  f.tap(300);
  eq(f.keys(),['click']);
}
{
  const f=fixture();
  f.at(0,group(3)); f.at(50,group(3,25)); f.g.reset(); f.g.reset();
  f.at(80,[]);
  eq(f.keys(),['leftDown','move','leftUp','release']);
}
console.log('PASS '+checks+' checks, 18 lessons, 324 recognition pairings, 100 single and 100 three-finger taps, hold/dismiss, bounds, 120 Hz motion and inertial scroll');
