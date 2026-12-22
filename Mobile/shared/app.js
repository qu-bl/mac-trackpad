(function(root){
  'use strict';
  const $=id=>document.getElementById(id);
  const {lessons,frame}=PadGestures;
  const links={
    source:'https://github.com/qu-bl/mac-trackpad',
    privacy:'https://github.com/qu-bl/mac-trackpad/blob/main/docs/privacy.md',
    issues:'https://github.com/qu-bl/mac-trackpad/issues'
  };
  const bridge=root.PadNative;
  $('sourceAddress').textContent=links.source;
  const pages=['welcome','connection','lesson','support'];
  let screen='boot',active=false,device=null,deck=null,layoutKey='';
  let route={connected:false,paired:false,route:'offline'};
  let step=0,launchDone=false,shown=false,replaying=false,accepting=false;
  let guideTimer=0,dwellTimer=0,copyTimer=0,toastTimer=0,signalTimer=0,dueTimer=0,due=0;
  let pairPhase=0,phaseDue=0,passed=false;
  let firstActivation=true,wasPortrait,blocking=false;
  const fingers=new Map();
  const hand=PadHand.create($('hand'),()=>toast('无法渲染 3D 小手，请按文字提示操作。'));
  const post=data=>{if(bridge)bridge.post(JSON.stringify(data))};
  const haptic=()=>{if(active)post({type:'haptic'})};
  const support=PadSupport.create({
    post,haptic,finish,closeSheet,cancelVisit,maybeRemind,
    visible:()=>screen==='support',isActive:()=>active
  });
  const send=(key,x=0,y=0)=>{
    if(active&&route.connected)post({type:'send',key,x,y});
  };
  const keys=PadKeyboard.create({root:$('board'),hide:()=>toggleKeys(false,true),haptic,
    send:(key,x,y)=>{if(screen==='pad'&&shown){if(key==='keyboardDown')send('keyboardVisible',1,0);send(key,x,y)}}});
  const currentPad=()=>shown ? deck.pad : {x:0,y:0,width:innerWidth,height:innerHeight};
  const gestures=PadGestures.create({
    send,haptic,keyboard:()=>toggleKeys(true),progress:passStep,
    size:()=>({...currentPad(),bounded:shown,corner:shown?deck.corner:0}),
    contacts:(count,points)=>{
      if(active&&route.connected&&screen==='pad')post({type:'contacts',points});
    }
  });
  function toast(message){
    if(!message)return;
    clearTimeout(toastTimer);$('notice').textContent=message;$('notice').hidden=false;
    toastTimer=setTimeout(()=>{$('notice').hidden=true},2600);
  }
  // A local lesson recognizes touches without claiming a Mac connection.
  function localGuide(){return device?.platform==='harmony'}
  function canPractice(){return route.connected||localGuide()}
  function inputEnabled(){return active&&(route.connected||screen==='lesson'&&localGuide())&&$('cover').hidden&&(screen==='pad'||(screen==='lesson'&&step<lessons.length))}
  function help(){
    $('offlinePair').hidden=screen!=='pad'||route.connected||!localGuide();
    $('help').hidden=!(screen==='welcome'||screen==='connection'||(screen==='pad'&&!route.connected));
  }
  function clearInput(keepPractice=false){
    if(fingers.size)blocking=true;
    fingers.clear();keys.reset();gestures.reset(!keepPractice);
  }
  function placeHelp(){
    if(!shown||screen!=='lesson')return;
    const p=deck.pad;
    Object.assign($('keyHelp').style,{left:(p.x+p.width*.5)+'px',top:(p.y+p.height*.5)+'px',maxWidth:Math.max(80,p.width-24)+'px'});
  }
  function toggleKeys(on,confirmed=false){
    if(on===shown)return;
    const practice=screen==='lesson';
    if(on&&(!inputEnabled()||practice&&step!==lessons.length-1))return;
    if(practice&&confirmed)gestures.dismissKeyboard();
    clearInput(practice&&on);
    shown=on;keys.setPractice(practice);keys.setVisible(on);
    if(!practice)send('keyboardVisible',on?1:0,0);
    $('surface').classList.toggle('practiceKeys',practice&&on);
    $('keyHelp').hidden=!(practice&&on);
    if(on){placeHelp();if(practice)hand.pause()}
    else if(practice&&!passed)playHand()
  }
  function release(){
    const wasShown=shown;
    if(wasShown)toggleKeys(false);else clearInput();
    if(screen==='pad'||screen==='lesson')send('release');
  }
  function showPage(next){
    release();clearTimeout(guideTimer);clearTimeout(dwellTimer);clearTimeout(signalTimer);
    $('indicator').hidden=true;
    if(screen==='lesson'){hand.stop();gestures.setLesson(-1)}
    PadMotion.stop();screen=next;accepting=false;
    pages.forEach(name=>{$(name).hidden=name!==next});
    $('surface').classList.toggle('input',next==='pad'||next==='lesson');
    if(next==='welcome'){dwell('begin',1500);PadMotion.cable()}
    if(next==='connection'){
      PadMotion.cable();pairPhase=0;phaseDue=performance.now()+2400;
      $('learn').classList.remove('ready');
      if(localGuide())dwell('learn',650);
      pairProgress();
    }
    if(next==='lesson'){step=0;showLesson()}
    if(next==='support'){accepting=true;support.show()}
    help()
  }
  function dwell(id,ms){
    accepting=false;$(id).classList.remove('ready');clearTimeout(dwellTimer);
    dwellTimer=setTimeout(()=>{accepting=true;$(id).classList.add('ready')},ms)
  }
  function pairProgress(){
    if(screen!=='connection')return;
    clearTimeout(guideTimer);
    const linked=route.paired&&route.connected;
    if(!linked&&pairPhase>0){
      pairPhase=0;phaseDue=performance.now();
      if(!localGuide()){accepting=false;$('learn').classList.remove('ready')}
    }
    const now=performance.now();
    if(now>=phaseDue&&linked&&pairPhase<4){
      ++pairPhase;phaseDue=now+[0,2400,1500,1600,2000][pairPhase];
      if(pairPhase===4&&!localGuide())dwell('learn',2000)
    }
    const ready=pairPhase===4;
    $('learn').classList.toggle('local',localGuide()&&!ready);
    $('learn').textContent=localGuide()&&!ready?'先体验手势':'点击任意位置继续';
    $('connectTitle').textContent=ready?(route.route==='usb'?'现在可以拔出数据线了':'已连接到 Mac'):localGuide()?'连接 Mac':'请先使用数据线连接到电脑';
    $('connectTitle').parentElement.classList.toggle('good',ready);
    $('connectionState').textContent=ready?(route.route==='usb'?'可通过同一 Wi-Fi 继续使用，也可以保留有线连接。':'下次在同一 Wi-Fi 下会自动重连。'):
      [(route.paired?'正在查找已登记的 Mac':localGuide()?'打开 Mac 配套端，用数据线连接或在同一 Wi-Fi 下扫码。':''),'正在连接电脑','已建立连接','已记住该设备'][pairPhase];
    $('pair').hidden=linked;
    if(linked&&!ready)guideTimer=setTimeout(pairProgress,Math.max(10,Math.ceil(phaseDue-now)))
  }
  function playHand(){
    if(active&&screen==='lesson'&&!shown)hand.play()
  }
  function placeHand(){
    hand.layout(frame(step,innerWidth,innerHeight),innerWidth,innerHeight)
  }
  function showLesson(){
    const finale=step===lessons.length;
    passed=false;gestures.setLesson(finale?-1:step);
    const l=lessons[step];
    $('caption').hidden=finale;$('lessonHeading').textContent=finale?'学习完成':'学习手势';
    $('gesture').textContent=finale?'':l.title;$('gesture').classList.remove('pass');
    $('directions').textContent=finale?'':canPractice()?l.detail:'请重新连接 Mac 后继续。';
    hand.show(step,matchMedia('(prefers-reduced-motion: reduce)').matches);
    placeHand();playHand();
    if(finale){
      PadMotion.play('lesson');
      guideTimer=setTimeout(()=>{
        if(!replaying && canOffer())showPage('support');else finish()
      },3040)
    }
  }
  function passStep(i){
    if(screen!=='lesson'||i!==step||passed)return;
    passed=true;$('gesture').classList.add('pass');
    const advance=()=>{
      if(screen!=='lesson'||i!==step)return;
      if(!active||!canPractice()||fingers.size||blocking||shown||!$('cover').hidden){guideTimer=setTimeout(advance,90);return}
      ++step;showLesson()
    };
    guideTimer=setTimeout(advance,600)
  }
  function finish(){
    if(!launchDone){launchDone=true;post({type:'completed'})}
    due=0;clearTimeout(dueTimer);replaying=false;showPage('pad')
  }
  function canOffer(){return support.available()}
  function cancelVisit(){due=0;clearTimeout(dueTimer)}
  function maybeRemind(){
    clearTimeout(dueTimer);
    if(!active||!due||screen!=='pad')return;
    const left=due-performance.now();
    if(left>0){dueTimer=setTimeout(maybeRemind,Math.ceil(left));return}
    if(!canOffer())return;
    if(blocking||fingers.size||keys.held()||!$('cover').hidden){
      dueTimer=setTimeout(maybeRemind,100);return
    }
    cancelVisit();showPage('support')
  }
  function visit(){
    cancelVisit();if(screen==='pad'&&launchDone){
      due=performance.now()+5000;maybeRemind()
    }
  }
  function openSheet(title){
    release();$('sheetTitle').textContent=title||'使用帮助';
    $('aboutSupport').hidden=!title;
    $('aboutPad').hidden=!!title;$('replay').hidden=!launchDone||!canPractice();
    $('scanHelp').hidden=route.connected;$('cover').hidden=false;$('sheet').scrollTop=0;
  }
  function closeSheet(){$('cover').hidden=true}
  function signal(type){
    if(screen!=='pad'||shown||!$('offlinePair').hidden)return;
    const paths={
      rotate:'<rect x="9" y="20" width="82" height="60" rx="10"/><path d="M34 69h32"/>',
      usb:'<path d="M39 28V10h22v18M31 29h38v27Q69 64 61 64H39Q31 64 31 56ZM50 64v25"/>',
      wifi:'<path d="M10 34q40-34 80 0M22 48q28-25 56 0M35 62q15-14 30 0"/><circle cx="50" cy="76" r="4"/>',
      offline:'<circle cx="50" cy="50" r="36"/><path d="M37 37l26 26m0-26L37 63"/>'
    };
    const e=$('indicator');e.hidden=false;e.classList.remove('show');
    e.innerHTML='<svg viewBox="0 0 100 100">'+(paths[type]||paths.offline)+'</svg>';
    void e.offsetWidth;e.classList.add('show');clearTimeout(signalTimer);signalTimer=setTimeout(()=>e.hidden=true,5100)
  }
  function resize(){
    if(!device)return;
    const d={...device,width:innerWidth,height:innerHeight};
    const signature=JSON.stringify([d.width,d.height,d.insets,d.fold,d.tablet,d.division]);
    if(signature===layoutKey)return;
    layoutKey=signature;
    for(const k of ['left','right','top','bottom']){
      const v=Number((d.insets||{})[k])||0;
      document.documentElement.style.setProperty('--'+k,maxInset(v,k)+'px')
    }
    if(deck)clearInput(shown&&screen==='lesson');
    deck=keys.resize(d);placeHelp();
    if(screen==='lesson')placeHand();
    if(wasPortrait!==undefined&&wasPortrait!==(innerWidth<=innerHeight))signal('rotate');
    wasPortrait=innerWidth<=innerHeight;
  }
  function maxInset(v,k){return Math.max(0,Math.min(v,((k==='top'||k==='bottom')?innerHeight:innerWidth)/3))}
  function setActive(value){
    if(active===value)return;
    if(!value){release();cancelVisit();hand.pause();blocking=false}
    active=value;
    if(active){visit();playHand();pairProgress();support.resume()}
  }
  function receive(event){
    if(!event||typeof event!=='object')return;
    switch(event.type){
      case 'device':
        device=event;resize();
        if(screen==='boot'){
          launchDone=event.completed===true;showPage(launchDone?'pad':'welcome');
          if(active)visit()
        }
        break;
      case 'connection':{
        const changed=route.route!==event.route||route.connected!==event.connected||route.host!==event.host;
        if(changed){release();if(!event.connected)blocking=false}
        route=event;help();
        if(changed&&screen==='pad'){
          if(!route.connected&&localGuide())$('indicator').hidden=true;
          else signal(route.connected?route.route:'offline')
        }
        if(screen==='connection')pairProgress();
        if(screen==='lesson'&&step<lessons.length){
          $('directions').textContent=canPractice()?lessons[step].detail:'请重新连接 Mac 后继续。'
        }
        break
      }
      case 'active':setActive(!!event.active&&!document.hidden);break;
      case 'store':support.update(event);break;
      case 'notice':toast(event.message);break;
      case 'back':
        if(!$('cover').hidden)closeSheet();
        else if(shown)toggleKeys(false,screen==='lesson');
        else if(screen==='support'){if(support.dismissible())finish()}
        else if(screen==='lesson'&&replaying)finish();
        else if(screen==='connection')showPage('welcome');
        else return false;
        return true
    }
  }
  function dispatchTouches(e){
    const all=Array.from(e.touches);
    if(blocking&&e.type==='touchstart'&&e.changedTouches.length===all.length)blocking=false;
    if(blocking){
      if(!all.length)blocking=false;
      if(e.cancelable)e.preventDefault();return
    }
    if(!inputEnabled()||e.target.closest('button,aside'))return;
    if(e.cancelable)e.preventDefault();
    if(e.type==='touchcancel'){clearInput(shown&&screen==='lesson');blocking=all.length>0;return}
    const live=new Set(all.map(p=>p.identifier));
    if(e.type==='touchstart')for(const p of e.changedTouches){
      let source=keys.inPad(p.clientX,p.clientY)?'pad':'key';
      if(shown&&screen==='lesson'&&source==='pad')source='ignored';
      fingers.set(p.identifier,source);
    }
    const pads=[],keyPoints=[],ended=[],box=currentPad();
    function local(p){return {id:p.identifier,x:p.clientX-box.x,y:p.clientY-box.y}}
    for(const p of all){
      const owner=fingers.get(p.identifier);
      if(owner==='pad')pads.push(local(p));
      if(owner==='key')keyPoints.push({id:p.identifier,x:p.clientX,y:p.clientY});
    }
    if(e.type==='touchend')for(const p of e.changedTouches)if(fingers.get(p.identifier)==='pad')ended.push(local(p));
    for(const id of fingers.keys())if(!live.has(id))fingers.delete(id);
    const t=performance.now();
    if(shown){keys.update(keyPoints,t);if(!shown)return}
    if(pads.length||ended.length)gestures.update(pads,t,ended);
  }
  ['touchstart','touchmove','touchend','touchcancel'].forEach(k=>document.addEventListener(k,dispatchTouches,{passive:false}));
  document.addEventListener('contextmenu',e=>e.preventDefault());
  document.addEventListener('visibilitychange',()=>{if(document.hidden)setActive(false);else if(!bridge)setActive(true);else post({type:'ready'})});
  root.addEventListener('resize',resize);
  root.addEventListener('pagehide',()=>setActive(false));
  root.addEventListener('pageshow',()=>{if(!firstActivation&&bridge)post({type:'ready'});firstActivation=false});
  function next(){if(!accepting)return;if(screen==='welcome')showPage('connection');else if(screen==='connection'&&(localGuide()||route.connected&&pairPhase===4))showPage('lesson');else if(screen==='support'&&support.dismissible())finish()}
  document.addEventListener('click',e=>{
    if(!active)return;
    const btn=e.target.closest('button');
    if(!btn){
      if(e.target===$('cover'))closeSheet();
      else if($('cover').hidden)next();
      return
    }
    if(btn.disabled)return;
    if(btn.dataset.link){const url=links[btn.dataset.link];if(url)post({type:'link',url});return}
    switch(btn.id){
      case 'begin':case 'learn':case 'continue':next();break;
      case 'copy':
        post({type:'copy',text:'https://raw.githubusercontent.com/qu-bl/mac-trackpad/main/downloads/TouchMac-0.1.94-88.zip'});clearTimeout(copyTimer);
        $('copyTitle').textContent='已复制，请在 Mac 上打开';
        copyTimer=setTimeout(()=>$('copyTitle').textContent='复制 Mac 端下载链接',2600);break;
      case 'help':openSheet(false);break;
      case 'why':if(screen==='support'&&$('cover').hidden)openSheet(btn.textContent);break;
      case 'done':closeSheet();break;
      case 'pair':case 'offlinePair':case 'scanHelp':closeSheet();post({type:'pair'});break;
      default:if(screen==='support'&&$('cover').hidden)support.tap(btn.id);break;
      case 'replay':closeSheet();cancelVisit();replaying=true;showPage('lesson');break
    }
  });
  setInterval(()=>{
    if(active&&route.connected){
      send('heartbeat');
      if(screen==='pad'&&shown)send('keyboardVisible',1,keys.held()?0:1)
    }
  },400);
  root.padEvent=receive;
  if(bridge)post({type:'ready'});
  else {
    // A static file can present the introduction, but cannot pair, send input or open external apps.
    receive({type:'device',platform:'web',insets:{},fold:'none',completed:false});
    receive({type:'active',active:true});
    $('pair').disabled=true;$('copy').disabled=true;
  }
})(window);
