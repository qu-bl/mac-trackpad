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
  execFileSync('python3',[root+'/android/support/package.py',packaged]);
}
function run(platform,completed=true,stored=new Map()){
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
  if(dom.thanks)for(let i=0;i<6;i++)dom.thanks.appendChild(new El('span'));
  let cx=vm.createContext({atob,document:doc,innerWidth:390,innerHeight:844,devicePixelRatio:2,performance:{now:()=>now},
    matchMedia:()=>({matches:false}),localStorage:{getItem:k=>stored.get(k),setItem:(k,v)=>stored.set(k,v)},
    PadNative:{post:s=>messages.push(JSON.parse(s))},setTimeout:later,clearTimeout:i=>timers.delete(i),
    setInterval:(fn,t)=>later(fn,t,t),clearInterval:i=>timers.delete(i),
    requestAnimationFrame:fn=>later(()=>fn(now),16),cancelAnimationFrame:i=>timers.delete(i),addEventListener(){}});
  cx.window=cx;
  for(const [,name] of html.matchAll(/<script src="([^"]+)"/g))vm.runInContext(file(folder,name),cx,{filename:name});
  assert.equal(messages.shift().type,'ready');
  const emit=cx.padEvent,active=value=>emit({type:'active',active:value}), device=(fold,division=null)=>
    emit({type:'device',platform,completed,fold,division,tablet:false,insets:{}});
  const store=(state='free',props={})=>emit({type:'store',state,price:'US$2.99',...props});
  const connected=()=>emit({type:'connection',paired:true,connected:true,route:'usb'});
  const click=(id='surface')=>{assert(dom[id],id);doc.events.click({target:dom[id]})};
  const touch=(kind,ps,changes=ps)=>doc.events['touch'+kind]({target:dom.surface,type:'touch'+kind,
    cancelable:true,preventDefault(){},touches:ps,changedTouches:changes});
  device('none');connected();active(true);
  return {dom,render,emit,device,active,store,click,messages,connected,touch,tick,cx,shown:()=>!dom.support.hidden,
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
  f.store();f.click('begin');assert(!f.dom.welcome.hidden);
  f.tick(1500);f.click('privacy');
  assert.equal(f.sent('link').at(-1).url,'https://github.com/qu-bl/mac-trackpad/blob/main/docs/privacy.md');
  assert(!f.dom.welcome.hidden&&f.dom.cover.hidden);
  f.click('copy');
  assert.equal(f.sent('copy').at(-1).text,'https://raw.githubusercontent.com/qu-bl/mac-trackpad/main/downloads/TouchMac-0.1.96-90.zip');
  assert.equal(f.dom.copyTitle.textContent,'已复制，在 Mac 上打开即可下载');
  f.click('begin');assert(!f.dom.connection.hidden);
  f.tick(12000);f.click();assert(!f.dom.connection.hidden);
  f.emit({type:'connection',connected:true,paired:false,route:'wifi'});
  f.tick(12000);f.click('learn');assert(!f.dom.connection.hidden);
  assert.equal(f.dom.connectTitle.textContent,'请先使用数据线连接到电脑');
  f.connected();assert.equal(f.dom.connectionState.textContent,'正在连接电脑');
  f.tick(2400);assert.equal(f.dom.connectionState.textContent,'已建立连接');
  f.tick(1500);assert.equal(f.dom.connectionState.textContent,'已记住该设备');
  f.tick(1600);assert.equal(f.dom.connectTitle.textContent,'现在可以拔出数据线了');
  f.emit({type:'connection',connected:false,paired:true,route:'offline'});
  f.tick(2010);f.click();assert(!f.dom.connection.hidden&&!f.dom.learn.classList.contains('ready'));
  f.connected();f.tick(7499);f.click('learn');assert(!f.dom.connection.hidden);
  f.tick(1);f.click('learn');assert(!f.dom.lesson.hidden);
  f.emit({type:'connection',connected:false,paired:true,route:'offline'});
  assert.equal(f.dom.directions.textContent,'请重新连接 Mac 后继续。');
  f.emit({type:'connection',connected:true,paired:true,route:'bluetooth'});
  assert.equal(f.dom.directions.textContent,'单指滑动，移动 Mac 上的指针。');
  const lessons=[
    ()=>swipe(f,1,12,0),()=>tap(f),()=>{tap(f);f.tick(78);tap(f)},
    ()=>swipe(f,2,2,20),()=>{tap(f,2);f.tick(275)},()=>{tap(f,2);f.tick(78);tap(f,2)},
    ()=>swipe(f,2,0,0,88),()=>swipe(f,2,0,0,56,pts(2),70,[{identifier:0,clientX:175,clientY:272},{identifier:1,clientX:175,clientY:328}]),
    ()=>swipe(f,2,-68,0),()=>swipe(f,2,133,0,56,pts(2,162),290),
    ()=>swipe(f,3,-30,0),()=>tap(f,3),()=>swipe(f,4,4,-49),()=>swipe(f,4,6,54),
    ()=>swipe(f,4,-54,2),()=>swipe(f,4,0,0,88),()=>swipe(f,4,0,0,32),
    ()=>{tap(f,5,485);assert(!f.dom.keyHelp.hidden);tap(f,1,60,[{identifier:6,clientX:373,clientY:14}])}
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
for(const platform of ['android','harmony']){
  intro(platform);
  const f=run(platform);
  f.store(platform==='android'?'unlocked':'free');
  f.tick(4999);assert(!f.shown());f.tick(1);assert(f.shown());
  tap(f);assert(!f.sent('send').some(e=>e.key==='click'));f.click();assert(!f.shown());
  tap(f);assert(f.sent('send').some(e=>e.key==='click'));f.tick(5900);assert(!f.shown());
  f.foreground();f.tick(4900);f.touch('start',pts(1));f.tick(300);assert(!f.shown());
  f.touch('end',[],pts(1));f.tick(101);assert(f.shown());f.click('continue');
  f.foreground();f.tick(2250);f.active(false);f.tick(11000);f.active(true);f.tick(4999);assert(!f.shown());f.tick(1);assert(f.shown());
  f.click('why');
  assert(!f.dom.cover.hidden&&!f.dom.aboutSupport.hidden&&!f.dom.aboutPad);
  assert.equal(f.dom.sheetTitle.textContent,platform==='android'?'为什么会看到这个页面？':'既然已经开源为什么还要收费？');
  assert.equal(f.dom.sourceAddress.textContent,'https://github.com/qu-bl/mac-trackpad');
  f.click('sourceAddress');
  assert.equal(f.sent('link').at(-1).url,f.dom.sourceAddress.textContent);
  assert(!f.sent('buy').length&&!f.sent('restore').length&&!f.sent('qianji').length);
  f.emit({type:'back'});assert(f.dom.cover.hidden&&f.shown());
  f.click('why');f.click('done');assert(f.dom.cover.hidden&&f.shown());
  if(platform==='android'){
    assert(!f.dom.purchase&&!f.dom.restore&&f.dom.qianji);
    f.click('qianji');assert.equal(f.sent('qianji').length,1);assert(!f.shown());
    assert(!f.sent('buy').length&&!f.sent('restore').length);
    f.foreground();f.tick(5001);assert(f.shown());f.emit({type:'back'});assert(!f.shown());
  }else{
    f.click('restore');
    assert.equal(f.sent('restore').length,1);f.store('unlocked',{verified:true,restored:true});
    assert(!f.shown()&&f.dom.paper.hidden);f.foreground();f.tick(9000);assert(!f.shown())
  }
}
{
  const f=run('harmony');f.tick(5200);assert(!f.shown());f.store('unavailable');assert(!f.shown());
  f.store('free',{price:''});assert(!f.shown());f.store();assert(f.shown());
  assert.equal(f.dom.price.textContent,'US$2.99');
  f.store('free',{price:'¥20.00'});assert.equal(f.dom.price.textContent,'¥20.00');
  f.click('purchase');f.click('purchase');
  assert.equal(f.sent('buy').length,1);f.store('pending');f.click('purchase');assert.equal(f.sent('restore').length,1);
  f.store('free');assert(f.dom.paper.hidden);f.click();assert(!f.shown())
}
const good={verified:true,freshPurchase:true,paid:true,order:'unique',restored:false};
for(const invalid of [{verified:false},{freshPurchase:false},{paid:false},{order:''},{restored:true}]){
  const f=run('harmony');f.store();f.tick(5100);f.click('purchase');f.store('unlocked',{...good,...invalid});
  assert(f.dom.paper.hidden)
}
{
  let seen=new Map();
  const f=run('harmony',true,seen);f.store();f.tick(5000);f.click('purchase');f.active(false);
  f.store('unlocked',good);assert(f.dom.paper.hidden);f.active(true);
  assert(f.shown()&&!f.dom.paper.hidden&&f.dom.support.classList.contains('paid'));f.tick(6016);
  assert(f.dom.paper.hidden&&f.dom.subline.dataset.thanked==='1');f.click();f.foreground();f.tick(6100);assert(!f.shown());
  const again=run('harmony',true,seen);again.store();again.tick(5000);again.click('purchase');again.store('unlocked',good);
  assert(again.dom.paper.hidden)
}
{
  const f=run('harmony');f.device('flat',{x:0,y:420,width:390,height:4});
  tap(f,5,480);assert.equal(f.dom.board.children[0].dataset.mode,'stacked');
  const keys=()=>f.sent('send').filter(x=>x.key==='click');
  tap(f,1,70,[{identifier:4,clientX:60,clientY:60}]);assert.equal(keys().length,0);
  tap(f,1,70,[{identifier:4,clientX:60,clientY:550}]);assert.equal(keys().length,1);
  f.device('closed');assert.equal(f.dom.board.children[0].dataset.mode,'phone')
}
console.log('PASS Android & Harmony onboarding with 18 real gesture sequences, replay timing, overlay, keyboard, Duo, paid flow and deduplication');
