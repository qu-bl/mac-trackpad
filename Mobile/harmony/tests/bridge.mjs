// Run Index's non-visual ArkTS against local Kit stand-ins. This is not an ArkWeb runtime.
import {strict as assert} from 'node:assert';
import {readFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
const source=name=>readFileSync(new URL('../entry/src/main/ets/'+name+'.ets',import.meta.url),'utf8')
  .replace(/^import .*;$/gm,'');
const index=source('pages/Index').split('  build() {')[0]
  .replace('@Entry\n@Component\nstruct Index','export class Index')+'}';
const body=[source('core/Wire'),source('core/Display'),index].join('\n');
const tick=()=>new Promise(resolve=>setImmediate(resolve));
const notifications=[],opened=[],copied=[],frames=[],billing=[],keep=[],tickets=[];
const listeners=new Map();
const on=(name,fn)=>listeners.set(name,fn);
const off=(name,fn)=>{assert.equal(listeners.get(name),fn);listeners.delete(name)};
let fold=1, guide=false, releases=0, running=false, scanCount=0;
const ctx={eventHub:{on,off},async openLink(url){opened.push(url)}};
const rect={left:0,top:0,width:1840,height:2200};
const getInsets=kind=>({topRect:{height:kind===1?38:12},bottomRect:{height:kind===3?30:0},
  leftRect:{width:0},rightRect:{width:0}});
const kit={
  getContext:()=>ctx, deviceInfo:{deviceType:'tablet'},
  display:{on,off,getDefaultDisplaySync:()=>({...rect,densityPixels:2,rotation:0}),
    isFoldable:()=>true,getFoldStatus:()=>fold,getCurrentFoldCreaseRegion:()=>({
      creaseRects:[{left:912,top:0,width:16,height:2200}]})},
  window:{AvoidAreaType:{TYPE_CUTOUT:1,TYPE_SYSTEM:2,TYPE_NAVIGATION_INDICATOR:3},
    async getLastWindow(){return {on,off,getWindowProperties:()=>({windowRect:rect}),
      getWindowAvoidArea:getInsets,async setWindowKeepScreenOn(value){keep.push(value)}}}},
  preferences:{getPreferencesSync(){return {getSync:()=>guide, putSync(k,v){guide=v},async flush(){}}}},
  webview:{WebviewController:class {
    async runJavaScript(line){
      const match=line.match(/window\.padEvent\((\{.*\})\)\}$/);
      notifications.push(match?JSON.parse(match[1]):{type:'malformed'});
    }
  }},
  pasteboard:{createData:(_,v)=>v,getSystemPasteboard:()=>({async setData(v){copied.push(v)}})},
  scanCore:{ScanType:{QR_CODE:'QR'}},
  scanBarcode:{async startScanForResult(){scanCount++;await tick();return {originalValue:'local-test'}}},
  Store:class {resume(){} perform(op){billing.push(op)}},
  Link:class {
    constructor(ctx,event){this.event=event}
    publish(){this.event({type:'connection',connected:running,route:running?'usb':'offline'})}
    start(){running=true;this.publish()}
    stop(){if(running)releases++;running=false;this.publish()}
    enroll(value){tickets.push(value)}
    send(frame){if(frame&&running)frames.push(frame[0])}
  }
};
globalThis.mockKit=kit;
const header='const {'+Object.keys(kit).join(',')+'}=globalThis.mockKit;\n';
const js=stripTypeScriptTypes(header+body,{mode:'transform'});
const {Index}=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
delete globalThis.mockKit;
const page=new Index();
const post=(type,data={})=>page.port.post(JSON.stringify({type,...data}));
const last=type=>notifications.filter(e=>e.type===type).at(-1);
const root='https://github.com/qu-bl/mac-trackpad';
const pause=()=>listeners.get('padVisibility')(false),resume=()=>listeners.get('padVisibility')(true);
page.aboutToAppear();await tick();
post('send',{key:'click'});assert.deepEqual(frames,[]);
post('ready');await new Promise(r=>setTimeout(r,10));
assert.ok(running&&last('active').active&&keep.at(-1));
const d=last('device');
assert.equal(d.platform,'harmony');assert.equal(d.completed,false);
assert.equal(d.tablet,false);assert.equal(d.fold,'flat');
assert.deepEqual(d.division,{x:456,y:0,width:8,height:1100});
assert.deepEqual(d.insets,{top:19,bottom:15,left:0,right:0});
fold=2;listeners.get('foldStatusChange')(fold);
assert.equal(last('device').fold,'closed');assert.equal(last('device').division,null);
post('completed');assert.ok(guide);
fold=3;listeners.get('foldStatusChange')(fold);
assert.ok(last('device').completed);assert.equal(last('device').fold,'half');
for(const key of ['click','keyboardDown','keyboardUp','enrolled','unknown'])post('send',{key});
post('contacts',{points:[{x:0.1,y:0.2}]});assert.deepEqual(frames,[5,24,25,23]);
post('pair');post('pair');await tick();await tick();
assert.equal(scanCount,1);assert.deepEqual(tickets,['local-test']);
const download='https://raw.githubusercontent.com/qu-bl/mac-trackpad/main/downloads/TouchMac-0.1.94-88.zip';
for(const url of ['file:///foo','https://invalid.example',root+'-other',root]){
  post('link',{url});post('copy',{text:url});
}
assert.deepEqual(copied,[]);post('copy',{text:download});assert.deepEqual(copied,[download]);assert.deepEqual(opened,[root]);
post('restore');post('buy');post('unlocked');post('qianji');assert.deepEqual(billing,['restore','buy']);
pause();assert.ok(!running&&!keep.at(-1)&&!last('active').active);
post('send',{key:'click'});post('buy');post('copy',{text:root});post('pair');
assert.equal(billing.length,2);assert.equal(frames.length,4);assert.equal(copied.length,1);assert.equal(scanCount,1);
resume();assert.ok(running&&keep.at(-1));
page.port.post('{');page.port.post('x'.repeat(2049));
page.aboutToDisappear();assert.equal(listeners.size,0);
assert.ok(!running&&!keep.at(-1));assert.equal(releases,2);
assert.ok(!notifications.some(e=>e.type==='malformed'));
console.log('PASS simulated ArkTS bridge: ready, physical insets, folding, guide, key and touch frames, scan deduplication, links, store dispatch, background release and cleanup');
