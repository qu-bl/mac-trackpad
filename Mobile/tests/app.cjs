// Headless lifecycle regression for both target packages. No browser, host or device.
'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs'), os=require('node:os'), path=require('node:path');
const vm=require('node:vm'), {execFileSync}=require('node:child_process');
const root=path.resolve(__dirname,'..'), temp=fs.mkdtempSync(path.join(os.tmpdir(),'pad-ui-'));
const packaged=path.join(temp,'assets');
process.on('exit',()=>fs.rmSync(temp,{recursive:true,force:true}));
fs.mkdirSync(packaged);
const file=(folder,name)=>fs.readFileSync(path.join(folder,name),'utf8');
if(process.argv[2]){
  const names=execFileSync('unzip',['-Z1',path.resolve(process.argv[2])],{encoding:'utf8'}).split('\n');
  for(const n of ['assets/hand.js','assets/hand-data.js'])assert(names.includes(n));
  assert(!names.some(n=>/\.(mp4|webm|webp)$/.test(n)||/\/(lessons|fallback)\//.test(n)));
  execFileSync('unzip',['-q',path.resolve(process.argv[2]),'assets/*.js','assets/index.html','assets/*.css','-d',temp]);
}else{
  for(const name of fs.readdirSync(root+'/shared').filter(s=>/\.(js|html|css)$/.test(s))){
    fs.copyFileSync(root+'/shared/'+name,packaged+'/'+name)
  }
  execFileSync('python3',[root+'/support.py',packaged]);
}
function run(platform,completed=true){
  const folder=platform==='android'?packaged:root+'/shared';
  const html=file(folder,'index.html'), dom={}, messages=[], timers=new Map();
  let now=0,serial=0;
  function later(fn,ms,cycle=0){timers.set(++serial,{fn,due:now+ms,cycle});return serial}
  function tick(ms){
    let end=now+ms,limit=5000;
    while(limit--){
      const [id,timer]=[...timers].sort((a,b)=>a[1].due-b[1].due)[0]||[];
      if(!timer||timer.due>end)break;
      now=timer.due;timers.delete(id);
      if(timer.cycle)later(timer.fn,timer.cycle,timer.cycle);
      timer.fn()
    }
    assert(limit>0); now=end;
  }
  const doc={hidden:false,events:{},addEventListener(name,fn){this.events[name]=fn},
    getElementById:id=>dom[id],createElement:tag=>new El(tag),createElementNS:(_,tag)=>new El(tag)};
  const context=new Proxy({createLinearGradient:()=>({addColorStop(){}})},{get:(o,k)=>o[k]||(()=>{})});
  const {gl,state:render}=require('./hand-transition.cjs')();
  class El {
    constructor(tag,id,hidden=false){
      const classes=new Set();
      Object.assign(this,{tag,id,hidden,style:{setProperty(k,v){this[k]=v}},dataset:{},ownerDocument:doc,
        classList:{add:k=>classes.add(k),remove:k=>classes.delete(k),contains:k=>classes.has(k),
          toggle:(k,on)=>on?classes.add(k):classes.delete(k)},children:[],events:{},attrs:{},
        clientWidth:248,clientHeight:52,parentElement:null})
    }
    getContext(type){return type==='webgl2'?gl:context}
    setAttribute(k,v){this.attrs[k]=v}
    addEventListener(name,fn){this.events[name]=fn}
    appendChild(el){this.children.push(el);el.parentElement=this}
    closest(query){return query.split(',').includes(this.tag)?this:null}
    play(){this.playing=true} pause(){this.playing=false} load(){}
  }
  doc.documentElement=new El('html');
  for(const tag of html.matchAll(/<(\w+)[^>]*\sid="([^"]+)"[^>]*>/g)){
    const el=dom[tag[2]]=new El(tag[1],tag[2],/\bhidden(?![=-])/.test(tag[0]));
    const link=/data-link="([^"]+)"/.exec(tag[0]);
    if(link)el.dataset.link=link[1];
    if(el.id==='why')el.textContent=html.slice(tag.index+tag[0].length).split('</button>')[0];
  }
  dom.connectTitle.parentElement=new El('div');
  let cx=vm.createContext({atob,document:doc,innerWidth:390,innerHeight:844,devicePixelRatio:2,performance:{now:()=>now},
    matchMedia:()=>({matches:false}),
    PadNative:{post:s=>messages.push(JSON.parse(s))},setTimeout:later,clearTimeout:i=>timers.delete(i),
    setInterval:(fn,t)=>later(fn,t,t),clearInterval:i=>timers.delete(i),
    requestAnimationFrame:fn=>later(()=>fn(now),16),cancelAnimationFrame:i=>timers.delete(i),addEventListener(){}});
  cx.window=cx;
  for(const [,name] of html.matchAll(/<script src="([^"]+)"/g))vm.runInContext(file(folder,name),cx,{filename:name});
  assert.equal(messages.shift().type,'ready');
  const emit=cx.padEvent,active=value=>emit({type:'active',active:value}), device=(fold,division=null)=>
    emit({type:'device',platform,completed,fold,division,tablet:false,insets:{}});
  const connected=()=>emit({type:'connection',paired:true,connected:true,route:'usb'});
  const click=(id='surface')=>{assert(dom[id],id);doc.events.click({target:dom[id]})};
  const touch=(kind,ps,changes=ps)=>doc.events['touch'+kind]({target:dom.surface,type:'touch'+kind,
    cancelable:true,preventDefault(){},touches:ps,changedTouches:changes});
  device('none');connected();active(true);
  return {dom,render,emit,device,active,click,messages,connected,touch,tick,cx,shown:()=>!dom.support.hidden,
    foreground(){active(false);tick(20);active(true)},sent:type=>messages.filter(e=>e.type===type)}
}
const pts=(n,dx=0,dy=0,gap=56)=>Array.from({length:n},(_,i)=>({identifier:i,clientX:175+dx+(i-(n-1)/2)*gap,clientY:300+dy}));
function tap(f,n=1,duration=72,p=pts(n)){
  f.touch('start',p);f.tick(duration);f.touch('end',[],p)
}
function swipe(f,n,x,y,gap=56,start=pts(n),duration=70,finish=pts(n,x,y,gap)){
  f.touch('start',start);f.tick(duration);f.touch('move',finish);f.tick(15);f.touch('end',[],finish)
}
function intro(platform){
  const f=run(platform,false);
  f.emit({type:'connection',connected:false,paired:false,route:'offline'});
  for(const id of ['help','pair','offlinePair','scanHelp','replay'])assert(!f.dom[id]);
  f.click('begin');assert(!f.dom.welcome.hidden);
  f.tick(1500);f.click('privacy');
  assert.equal(f.sent('link').at(-1).url,'https://github.com/qu-bl/mac-trackpad/blob/main/docs/privacy.md');
  assert(!f.dom.welcome.hidden&&f.dom.cover.hidden);
  f.click('copy');
  assert.equal(f.sent('copy').at(-1).text,'https://qu-bl.github.io/mac-trackpad/downloads/TouchMac-1.0-136.dmg');
  assert.equal(f.dom.copyTitle.textContent,'已复制，在 Mac 上打开即可下载');
  f.click('begin');assert(!f.dom.connection.hidden);
  f.tick(12000);f.click();assert(!f.dom.connection.hidden);
  f.emit({type:'connection',connected:true,paired:false,route:'wifi'});
  f.tick(12000);f.click('learn');assert(!f.dom.connection.hidden);
  assert.equal(f.dom.connectTitle.textContent,'请用数据线连接电脑');
  f.connected();assert.equal(f.dom.connectTitle.textContent,'已连接');
  assert(f.dom.learn.classList.contains('ready'));
  f.emit({type:'connection',connected:false,paired:true,route:'offline'});
  assert.equal(f.dom.connectTitle.textContent,'正在重新连接');
  f.tick(12000);f.click();assert(!f.dom.connection.hidden&&!f.dom.learn.classList.contains('ready'));
  f.emit({type:'connection',connected:true,paired:true,route:'wifi'});
  assert.equal(f.dom.connectionState.textContent,'正在使用 Wi‑Fi。');
  f.click('learn');assert(!f.dom.lesson.hidden);
  f.emit({type:'connection',connected:false,paired:true,route:'offline'});
  assert.equal(f.dom.directions.textContent,'请重新连接电脑后继续。');
  f.emit({type:'connection',connected:true,paired:true,route:'bluetooth'});
  assert.equal(f.dom.directions.textContent,'单指滑动，移动 Mac 上的指针。');
  const lessons=[
    ()=>swipe(f,1,12,0),()=>tap(f),()=>{tap(f);f.tick(78);tap(f)},
    ()=>swipe(f,2,2,20),()=>{tap(f,2);f.tick(275)},()=>{tap(f,2);f.tick(78);tap(f,2)},
    ()=>swipe(f,2,0,0,88),()=>swipe(f,2,0,0,56,pts(2),70,[{identifier:0,clientX:175,clientY:272},{identifier:1,clientX:175,clientY:328}]),
    ()=>swipe(f,2,-68,0),()=>swipe(f,2,133,0,56,pts(2,162),290),
    ()=>swipe(f,3,-30,0),()=>tap(f,3),()=>swipe(f,4,4,-49),()=>swipe(f,4,6,54),
    ()=>swipe(f,4,-54,2),()=>swipe(f,4,0,0,88),()=>swipe(f,4,0,0,32),
    ()=>{
      assert(!f.dom.practiceKey.hidden && !f.dom.tenPoints.hidden && f.dom.hand.hidden);
      tap(f,5,500);assert.equal(f.sent('voice').length,0);
      if(platform==='android')tap(f,10,485,pts(10,0,0,32));else f.click('practiceKey');
      assert(!f.dom.keyHelp.hidden);tap(f,1,60,[{identifier:6,clientX:373,clientY:14}])}
  ];
  assert(!Object.hasOwn(f.dom,'handStill'));
  lessons.forEach((doIt,i)=>{
    assert.equal(f.dom.hand.dataset.pose,String(i),'3D lesson '+i);
    const before=f.render.frames;
    doIt();f.tick(740);
    assert(f.render.frames>before,'model drawn at step '+i)
  });
  assert.equal(f.dom.hand.dataset.pose,'18');f.tick(3041);
  assert(f.shown());f.click();assert.equal(f.sent('completed').length,1);
  f.tick(6000);assert(!f.shown());
}
{
  const f=run('android',false);
  f.tick(1510);f.click('begin');f.tick(10000);f.click('learn');
  assert.equal(f.dom.hand.dataset.pose,'0');
  f.dom.hand.events.webglcontextlost({preventDefault(){}});
  f.dom.hand.events.webglcontextrestored();
  f.foreground();
  swipe(f,1,12,0);f.tick(760);assert.equal(f.dom.hand.dataset.pose,'1');
}
{
  const f=run('android');
  const permissionSheet=()=>{f.active(false);f.tick(250);f.emit({type:'active',active:true,newVisit:false})};
  f.tick(2000);permissionSheet();f.tick(2750);assert(f.shown());
  f.click('continue');permissionSheet();f.tick(6000);assert(!f.shown());
  f.foreground();f.tick(5000);assert(f.shown());
}
{
  const f=run('android');
  const mirror=()=>f.emit({type:'active',active:false,mirroring:true,newVisit:false});
  const resume=()=>f.emit({type:'active',active:true,mirroring:false,newVisit:false});
  f.tick(2000);mirror();f.tick(8000);
  // Returning to the status screen leaves the pad paused until Stop is tapped.
  mirror();f.tick(2000);tap(f);assert(!f.sent('send').some(e=>e.key==='click'));
  resume();assert(!f.shown());tap(f);assert(f.sent('send').some(e=>e.key==='click'));
  f.tick(3000-72-1);assert(!f.shown());f.tick(1);assert(f.shown());
  f.click('continue');mirror();f.tick(6000);resume();f.tick(6000);assert(!f.shown());
}
{
  const f=run('harmony');
  const spaces=()=>f.sent('send').filter(e=>e.key==='spaces');
  swipe(f,4,25,0);assert.equal(spaces().length,0);
  f.emit({type:'device',platform:'harmony',tablet:true,fold:'none',insets:{}});
  swipe(f,4,25,0);swipe(f,4,-24,1);assert.equal(spaces().length,2);
  f.touch('start',pts(4));f.touch('move',pts(4,60));f.touch('cancel',[],pts(4,60));
  swipe(f,4,12,0);swipe(f,4,25,21);
  const uneven=pts(4,29);uneven[2]=pts(4)[2];
  swipe(f,4,0,0,56,pts(4),70,uneven);
  assert.equal(spaces().length,2);
}
for(const platform of ['android','harmony']){
  intro(platform);
  const f=run(platform);
  const guard=()=>f.sent('gestureGuard').at(-1).enabled;
  assert(guard());
  f.emit({type:'connection',connected:false,paired:true,route:'offline'});assert(!guard());
  f.connected();assert(guard());f.active(false);assert(!guard());f.active(true);assert(guard());
  f.tick(4999);assert(!f.shown());f.tick(1);assert(f.shown());assert(!guard());
  tap(f);assert(!f.sent('send').some(e=>e.key==='click'));f.click();assert(!f.shown());assert(guard());
  tap(f);assert(f.sent('send').some(e=>e.key==='click'));f.tick(5900);assert(!f.shown());
  f.foreground();f.tick(4900);f.touch('start',pts(1));f.tick(300);assert(!f.shown());
  f.touch('end',[],pts(1));f.tick(101);assert(f.shown());f.click('continue');
  f.foreground();f.tick(2250);f.active(false);f.tick(11000);f.active(true);f.tick(4999);assert(!f.shown());f.tick(1);assert(f.shown());
  f.click('why');
  assert(!f.dom.cover.hidden&&!f.dom.aboutSupport.hidden&&!f.dom.aboutPad);
  assert.equal(f.dom.sheetTitle.textContent,'为什么会看到这个页面？');
  assert.equal(f.dom.sourceAddress.textContent,'https://github.com/qu-bl/mac-trackpad');
  f.click('sourceAddress');
  assert.equal(f.sent('link').at(-1).url,f.dom.sourceAddress.textContent);
  assert(!f.sent('qianji').length);
  f.emit({type:'back'});assert(f.dom.cover.hidden&&f.shown());
  f.click('why');f.click('done');assert(f.dom.cover.hidden&&f.shown());
  assert(!f.dom.purchase&&!f.dom.restore&&f.dom.qianji);
  f.click('qianji');assert.equal(f.sent('qianji').length,1);assert(!f.shown());
  assert(!f.sent('buy').length&&!f.sent('restore').length);
  f.foreground();f.tick(5100);assert(f.shown());
  f.emit({type:'back'});assert(!f.shown());assert(guard());
}
{
  const f=run('harmony');f.device('flat',{x:0,y:420,width:390,height:4});
  tap(f,10,480,pts(10,0,0,32));assert.equal(f.dom.board.children[0].dataset.mode,'stacked');
  const keys=()=>f.sent('send').filter(x=>x.key==='click');
  tap(f,1,70,[{identifier:4,clientX:60,clientY:60}]);assert.equal(keys().length,0);
  tap(f,1,70,[{identifier:4,clientX:60,clientY:550}]);assert.equal(keys().length,1);
  f.device('closed');assert.equal(f.dom.board.children[0].dataset.mode,'phone')
}
for(const platform of ['android','harmony']){
  const guide=run(platform,false);
  guide.emit({type:'connection',paired:true,connected:true,route:'usb',host:'Linux'});
  guide.tick(1510);guide.click('begin');
  assert(guide.dom.connectionState.textContent.includes('Linux'));
  guide.click('learn');
  assert(!guide.dom.lesson.hidden && !guide.dom.tenPoints.hidden);
  tap(guide,5,500);assert.equal(guide.sent('voice').length,0);

  const f=run(platform);
  f.touch('start',pts(5));f.tick(520);
  f.emit({type:'voice',message:''});
  f.touch('end',[],pts(5));
  assert.deepEqual(f.sent('voice').map(e=>e.phase),['start','finish']);
  f.emit({type:'voice',message:''});
  f.touch('start',pts(5));f.tick(500);f.emit({type:'voice',message:'正在听写',listening:true});
  assert(!f.dom.voiceStatus.hidden);
  f.touch('cancel',[],pts(5));assert(f.dom.voiceStatus.hidden);
  assert.equal(f.sent('voice').at(-1).phase,'cancel');
  f.touch('start',pts(5));f.tick(500);f.active(false);
  assert.equal(f.sent('voice').at(-1).phase,'cancel');
  assert(!f.sent('send').some(m=>m.key==='keyboardVisible'&&m.x===1));
}
{
  const f=run('harmony');
  const layout=(width,height,rotation)=>{
    Object.assign(f.cx,{innerWidth:width,innerHeight:height});
    const d={type:'device',platform:'harmony',tablet:true,fold:'none',insets:{top:24,bottom:16,left:0,right:0},width,height,rotation};
    f.emit(d);return f.cx.PadKeyboard.layout(d);
  };
  const phases=()=>f.sent('voice').map(v=>v.phase);
  const keyboard=()=>f.sent('send').filter(e=>e.key==='keyboardVisible').at(-1)?.x===1;
  const keyEvents=()=>f.sent('send').filter(e=>e.key==='keyboardDown'||e.key==='keyboardUp').map(e=>[e.key,e.x]);
  const key=(r,code)=>{
    const k=require('../shared/keyboard.js').keys.find(k=>k.code===code);
    return {identifier:code+100,clientX:r.x+r.width*(k.x+k.width/2)/1142,clientY:r.y+r.height*(k.y+k.height/2)/477};
  };
  const overPad=r=>pts(5,r.x+r.width/2-175,r.y+r.height/2-300,36);
  let d=layout(1280,800,0);
  const ten=pts(10,405,0,69),five=ten.slice(0,5);
  f.touch('start',five);f.tick(460);assert.deepEqual(phases(),['start']);
  f.touch('start',ten,ten.slice(5));f.tick(460);
  assert.deepEqual(phases(),['start','cancel']);assert(keyboard());
  f.touch('end',[],ten);f.tick(5200);assert(!f.shown());assert(keyboard());
  assert(f.sent('backState').at(-1).enabled);assert.deepEqual(keyEvents(),[]);
  let pad=overPad(d.pad);
  assert(parseFloat(f.dom.voiceStatus.style.top)>d.pad.y);
  assert(f.dom.indicator.hidden);
  tap(f,5,470,pad);assert.deepEqual(phases().slice(-2),['start','finish']);
  f.emit({type:'voice',message:''});
  f.touch('start',pad);f.tick(460);const a=key(d.keyboard,0);
  f.touch('start',[...pad,a],[a]);assert.equal(phases().at(-1),'cancel');
  f.touch('end',[],[...pad,a]);assert.deepEqual(keyEvents(),[]);
  const combo=[key(d.keyboard,0),key(d.keyboard,56)];
  f.touch('start',combo);d=layout(800,1280,1);
  assert.deepEqual(keyEvents(),[['keyboardDown',56],['keyboardDown',0],['keyboardUp',0],['keyboardUp',56]]);
  f.touch('end',[],combo);assert(keyboard());
  pad=overPad(d.pad);f.touch('start',pad);f.tick(460);
  d=layout(800,1280,3);assert.equal(phases().at(-1),'cancel');
  f.emit({type:'voice',message:'正在听写',listening:true});assert(f.dom.voiceStatus.hidden);
  f.touch('end',[],pad);assert(keyboard());
  f.touch('start',pad);f.tick(460);f.touch('end',[],[]);
  assert.deepEqual(phases().slice(-2),['start','cancel']);
  const shift=key(d.keyboard,56);f.touch('start',[shift]);
  f.emit({type:'inputReset'});f.touch('cancel',[],[shift]);
  assert.deepEqual(keyEvents().slice(-2),[['keyboardDown',56],['keyboardUp',56]]);
  assert(f.emit({type:'back'}));assert(!keyboard());assert(!f.sent('backState').at(-1).enabled);
  assert.equal(f.dom.voiceStatus.style.top,'');
  f.tick(110);assert(f.shown());
}
console.log('PASS Android & Harmony onboarding, tablet rotation, cancellation, dictation, keyboard, Duo and reminder');
