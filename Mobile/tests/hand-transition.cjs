// Exercise the real mesh decoder and animation clock. The GL stub records draw
// calls and uniforms only. Confirm shader output on a device separately.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs'), vm = require('node:vm'), path = require('node:path');
const {frame} = require('../shared/gestures.js');
function stub(){
  const state={frames:0,programs:0,deleted:0,u:{}};
  const gl=new Proxy({
    NO_ERROR:0, getError:()=>0, getShaderParameter:()=>true, getProgramParameter:()=>true,
    getUniformLocation:(_,name)=>name, createProgram(){return ++state.programs},
    deleteProgram(){state.deleted++},
    texImage2D(...a){state.texture=[a[3],a[4],a[8].length]},
    bufferData(_,v){state.maxIndex=Math.max(...v)},
    uniform4fv(k,v){state.u[k]=Array.from(v)},
    uniform4f(k,...v){state.u[k]=v},
    uniform1fv(k,v){state.u[k]=Array.from(v)},
    drawElements(_,n){state.frames++;state.indices=n}
  },{get:(o,k)=>k in o?o[k]:()=>{}});
  return {gl,state}
}
module.exports=stub;
if(require.main!==module)return;
function exercise(dir,ios){
  const {gl,state:s}=stub(), pending=new Map(), events={};
  let serial=0,time=0;
  const canvas={dataset:{},addEventListener:(k,f)=>events[k]=f,getContext:k=>k==='webgl2'?gl:null};
  const document={hidden:false,querySelector:()=>canvas,addEventListener:canvas.addEventListener};
  const cx=vm.createContext({document,addEventListener:canvas.addEventListener,atob,devicePixelRatio:3,
    requestAnimationFrame:fn=>{pending.set(++serial,fn);return serial},cancelAnimationFrame:id=>pending.delete(id)});
  cx.window=cx;
  const script=name=>vm.runInContext(fs.readFileSync(path.join(dir,name),'utf8'),cx,{filename:name});
  script('hand-data.js');script('hand.js');
  const bytes=Buffer.from(cx.PadPoseData,'base64');
  const vertices=bytes.readUInt32LE(0);
  const mesh={5004:[29952,2000],5138:[30816,2050]}[vertices];
  assert(mesh,'unexpected hand mesh');
  const [indices,rows]=mesh;
  assert.equal(bytes.readUInt32LE(4),indices);
  function sampleWeights(i,sec){
    const start=24+12*i,duration=bytes.readUInt32LE(start)/120;
    const offset=bytes.readUInt32LE(start+4),n=bytes.readUInt32LE(start+8);
    const f=Math.min(1,sec/duration)*(n-1);
    const base=24+19*12+((offset+Math.floor(f))*52+28)*4;
    return Array.from({length:24},(_,j)=>{
      const a=bytes.readFloatLE(base+4*j);
      return Math.fround(a+(bytes.readFloatLE(base+4*j+52*4)-a)*(f%1))
    })
  }
  let player;
  if(ios)script('stage.js');else player=cx.PadHand.create(canvas,()=>{throw Error('hand initialization failed')});
  function set(i,w=844,h=390,reduced=false,active=true){
    const r=frame(i,w,h);
    if(ios)cx.setHand([i,+active,+reduced,r.x,r.y,r.width,w,h]);
    else {player.show(i,reduced);player.layout(r,w,h);if(active)player.play();else player.pause()}
  }
  function tick(ms=16){
    assert.equal(pending.size,1);
    const [id,cb]=pending.entries().next().value;pending.delete(id);const prev=s.frames;
    cb(time+=ms);
    assert.equal(s.frames,prev+1);assert.equal(s.indices,indices);
    assert.equal(s.u['weight[0]'].length,24);assert.equal(s.u['dots[0]'].length,20);
    assert(Object.values(s.u).flat().every(Number.isFinite));
    assert(s.u.view[0]>0 && s.u.view[1]>0);
    assert(Math.abs(Math.hypot(...s.u.pose)-1)<1e-5);
    assert(canvas.width*canvas.height<=2904000)
  }
  for(let i=0;i<19;i++){
    const before=s.u['weight[0]'];
    set(i);tick();
    assert.equal(canvas.dataset.pose,String(i));
    if(before)assert.deepEqual(s.u['weight[0]'],before);
    for(let n=0;n<5;n++)tick(82);
    assert(sampleWeights(i,.41).every((x,k)=>Math.abs(x-s.u['weight[0]'][k])<1e-6),'clip '+i);
    assert.equal(s.programs,2);
    if(i===2){
      set(i,390,844);tick();assert(canvas.width<canvas.height);
      set(i,390,844,false,false);assert.equal(pending.size,0);
      set(i,3000,2000);tick(3000);
    }
  }
  let count=0;while(pending.size&&count++<80)tick(90);
  assert(!pending.size);assert(s.maxIndex===vertices-1);assert.deepEqual(s.texture,[128,rows,128*rows*4]);
  set(1);tick();events.webglcontextlost({preventDefault(){}});assert(!pending.size);
  events.webglcontextrestored();tick();assert.equal(s.programs,4);
  set(18,390,844,true);tick();assert(!pending.size);
  if(player){
    player.stop();assert.equal(canvas.width,1);assert.equal(s.deleted,2);
    assert.throws(()=>player.show(19));set(0);tick();player.stop();assert(!pending.size)
  }else{
    document.hidden=true;events.visibilitychange();assert(!pending.size);
    document.hidden=false;events.visibilitychange();tick()
  }
  assert.notEqual(document.title,'render-error');
  console.log('PASS',ios?'iOS stage':'shared hand',s.frames,'draws, 19 poses, continuity, viewport, lifecycle, GPU context recovery')
}
exercise(path.resolve(__dirname,'../shared'),false);
if(process.argv[2])exercise(path.resolve(process.argv[2]),true);
