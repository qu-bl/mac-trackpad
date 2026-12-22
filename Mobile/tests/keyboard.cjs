'use strict';
// node tests/keyboard.cjs  — no DOM, WebView, network or native device needed.
const assert = require('node:assert/strict');
const { create, layout, keys, hit } = require('../shared/keyboard.js');
const phone = {width: 402, height: 874, insets: {top:62, bottom:34}};
const base = layout(phone), cases = [base];
const right = r => r.x + r.width, bottom = r => r.y + r.height;
const inside = (p, r) => p.x >= r.x && p.y >= r.y && p.x < right(r) && p.y < bottom(r);
const center = (code, id = code, rect = base.keyboard) => {
  const key = keys.find(k => k.code === code);
  return {id, x: rect.x + (key.x + key.width / 2) * rect.width / 1142,
    y: rect.y + (key.y + key.height / 2) * rect.height / 477};
};
assert.equal(keys.length,78);
assert.equal(new Set(keys.map(k=>k.code)).size,78);
assert.equal(keys.filter(k=>k.code>=0).length,76);
assert.equal(base.mode, 'phone');
assert.equal(base.keyboard.width, 402);
assert.equal(base.keyboard.y, 62);
assert.equal(base.pad.y, bottom(base.keyboard));
assert.equal(bottom(base.pad), phone.height);
for (const cameraOnLeft of [true, false]) {
  const side = {width:874,height:402,insets:{left:62,right:62,bottom:21},cameraOnLeft};
  const d = layout(side);
  assert.equal(d.keyboard.width,804);
  assert.equal(d.keyboard.x,cameraOnLeft ? 62 : 8);
  assert(d.pad.height>44);
  const cutout = {x:cameraOnLeft ? 0 : 812,y:145,width:62,height:112};
  const real = layout({...side,cameraOnLeft:!cameraOnLeft,occlusions:[cutout]});
  assert.equal(real.keyboard.width,802);
  assert(real.keyboard.x >= right(cutout) || right(real.keyboard)<=cutout.x);
  cases.push(d,real);
}
for (const [width,height] of [[1024,768],[1194,834],[1366,1024],[820,1180],[744,1133],[480,720],[640,320]]) {
  const tab = {width,height,tablet:true,insets:{top:24,bottom:20}};
  const d = layout(tab), keyboard = create();
  keyboard.resize(tab); keyboard.setVisible(true);
  assert.equal(d.mode,'tablet');
  assert(d.keyboard.y<=32 && d.pad.y>bottom(d.keyboard));
  assert.equal(d.pad.x+d.pad.width/2, width/2);
  assert(d.pad.width<width*0.8 && d.corner>0);
  assert(!keyboard.inPad(20,d.pad.y+d.pad.height/2));
  assert(!keyboard.inPad(d.pad.x+1,d.pad.y+1));
  assert(keyboard.inPad(width/2,d.pad.y+d.pad.height/2));
  keyboard.setVisible(false);
  assert(keyboard.inPad(20,d.pad.y+d.pad.height/2));
  cases.push(d);
}
for (const platform of ['android','harmony']) {
  for (const fold of ['flat','half']) {
    for (const thickness of [0,16,44]) {
      const common = {platform,fold,width:820,height:728,tablet:true};
      const seam = {x:410-thickness/2,y:0,width:thickness,height:728};
      const hinge = {x:0,y:364-thickness/2,width:820,height:thickness};
      const upright=layout({...common,division:seam}), book=layout({...common,division:hinge});
      assert.equal(upright.mode,'sideBySide');
      assert.equal(book.mode,'stacked');
      assert.equal(upright.pad.x, right(seam)); assert.equal(right(upright.pad),820);
      assert.equal(book.pad.y,bottom(hinge)); assert.equal(bottom(book.pad),728);
      assert(bottom(book.keyboard)<=hinge.y && right(upright.keyboard)<=seam.x);
      assert(!inside({x:200,y:24},upright.pad));
      assert(!inside({x:20,y:20},book.pad));
      if (thickness) {
        assert(!inside({x:410,y:21},upright.pad));
        assert(!inside({x:300,y:364},book.pad));
      }
      assert.equal(layout({...common,fold:'closed',division:seam}).mode,'phone');
      cases.push(upright,book);
    }
    for (const [width,height] of [[820,728],[728,820],[728,728]]) {
      const device = {platform,fold,width,height,tablet:true};
      const fallback = layout(device);
      assert.equal(fallback.mode,width>=height?'sideBySide':'stacked');
      assert.equal(fallback.pad.width*fallback.pad.height,width*height/2);
      const stale = layout({...device,division:{x:2400,y:0,width:1,height:800}});
      assert.deepEqual(stale,fallback);
      cases.push(fallback);
    }
  }
}
for (const d of cases) {
  assert(d.pad.height>0 && d.pad.width>0 && d.keyboard.width>0);
  assert(Math.abs(d.keyboard.height / d.keyboard.width - 477/1142)<1e-10);
  for (const key of keys) {
    const p = center(key.code,1,d.keyboard);
    assert.equal(hit(d.keyboard,p.x,p.y),key.code);
    assert(!inside(p,d.pad));
  }
}
console.log('PASS: 77 keys + local hide control in '+cases.length+' layouts, including HarmonyOS folded/expanded/half and both axes');

// Build the real SVG against a small in-memory DOM and inspect each cap's own
// mask instead of approximating visual state from the outgoing commands.
function element(tagName) {
  const classNames = new Set();
  return {
    tagName, attrs:{}, children:[], callbacks:{}, ownerDocument:doc,
    dataset:{}, style:{setProperty(k,v){this[k]=v;}},
    classList: { toggle(name,bool){bool ? classNames.add(name) : classNames.delete(name);},
      contains(name){return classNames.has(name);} },
    setAttribute(k,v){this.attrs[k]=String(v);},
    appendChild(c){this.children.push(c);},
    addEventListener(name,cb){this.callbacks[name]=cb;},
  };
}
const doc = {createElement:element,createElementNS:(_,tag)=>element(tag)};
const root = element('div'), output = [];
let dismissCount = 0;
const kb = create({root,send:(key,x,y)=>output.push([key,x,y]),
  hide(){assert(!kb.held());dismissCount++;}});
kb.resize(phone);kb.setVisible(true);
const [guide,panel]=root.children;
const buttons=panel.children[0].children.filter(el=>el.attrs.role==='button');
const mask = el => el.children.find(child=>child.attrs.class==='pk-mask');
const pressed = () => buttons.filter(el=>el.classList.contains('pk-down')).map(el=>Number(el.attrs['data-code'])).sort((a,b)=>a-b);
assert.equal(buttons.length,78);
assert.equal(new Set(buttons.filter(mask).map(mask)).size,77);
assert.equal(guide.dataset.mode,'phone');
assert.equal(panel.attrs['aria-hidden'],'false');
function update(...codes){kb.update(codes.map(code=>center(code)),0);}
function check(events){assert.deepEqual(output.splice(0),events);}
const down = code=>['keyboardDown',code,0], up = code=>['keyboardUp',code,0];
for (const k of keys) {
  if (k.code < 0) continue;
  update(k.code); assert.deepEqual(pressed(),[k.code]);
  assert(kb.held());
  update(); assert(!kb.held()); assert.deepEqual(pressed(),[]);
  check([down(k.code),up(k.code)]);
}
update(8,55,56);
assert.deepEqual(pressed(),[8,55,56]);
for (let i=1;i<=200;i++) kb.update([center(8),center(55),center(56)], i*10);
update();
check([down(55),down(56),down(8),up(8),up(56),up(55)]);
kb.update([center(51,0),center(51,1)]);
kb.update([center(51,1)]);
kb.update([{id:1,x:200,y:730}]);  // sliding away keeps the original key
kb.update([center(0,1)]);
assert.deepEqual(pressed(),[51]);
update();
check([down(51),up(51)]);
kb.update([{id:0,x:6,y:10}]); kb.update([center(0,0)]); update();
check([]); // starting on a gap can never produce a late key
update(-1); assert.deepEqual(pressed(),[-1]); update();
check([['keyboardTap',49,2]]);
update(55,-1);update();check([down(55),up(55)]);
update(111,51);assert.deepEqual(pressed(),[51,111]);kb.reset();kb.reset();
check([down(111),down(51),up(51),up(111)]);
kb.update([center(-2,0)]);kb.update([center(51,0)]);update();
assert.equal(dismissCount,0);check([]);
update(56,8,-2);assert.deepEqual(pressed(),[-2,8,56]);update(56,8);
assert.equal(dismissCount,1);assert.equal(panel.attrs['aria-hidden'],'true');
check([down(56),down(8),up(8),up(56)]);
update(0);update();check([]);
kb.setVisible(true);update(51);kb.resize({...phone});
assert(kb.held());
const unfolded={width:820,height:728,platform:'harmony',fold:'flat'};
const u=kb.resize(unfolded);
assert(!kb.held());
assert(!kb.inPad(40,30) && kb.inPad(411,30));
kb.update([center(51,51,u.keyboard)]);update();
check([down(51),up(51)]);  // a rotating device cannot re-press a still-held key
kb.resize(phone);update(55,0);kb.setPractice(true);
check([down(55),down(0),up(0),up(55)]);
update();update(55,0,-1);assert.deepEqual(pressed(),[-1,0,55]);update();
update(-2);update();assert.equal(dismissCount,2);check([]);
kb.setPractice(false);kb.setVisible(true);update(59,58,49);kb.setVisible(false);
check([down(59),down(58),down(49),up(49),up(58),up(59)]);
console.log('PASS: per-key SVG masks, chords, hold, shared key ownership, drag-out, globe, cancellation, rotation, practice and release-before-hide');
