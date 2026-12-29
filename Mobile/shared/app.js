(function(root){
  'use strict';
  const $=id=>document.getElementById(id);
  const {lessons,frame}=PadGestures;
  const links={
    source:'https://github.com/qu-bl/mac-trackpad',
    privacy:'https://github.com/qu-bl/mac-trackpad/blob/main/docs/privacy.md'
  };
  const bridge=root.PadNative;
  $('sourceAddress').textContent=links.source;
  const pages=['welcome','connection','lesson','support'];
  let screen='boot',active=false,device=null,deck=null,layoutKey='';
  let route={connected:false,paired:false,route:'offline'};
  let step=0,launchDone=false,shown=false,accepting=false;
  let guideTimer=0,dwellTimer=0,copyTimer=0,toastTimer=0,signalTimer=0,dueTimer=0,due=0;
  let passed=false;
  let firstActivation=true,wasPortrait,blocking=false;
  const fingers=new Map();
  let dictating=false,voiceHeld=false;
  const harmonyTablet=()=>device?.platform==='harmony'&&device.tablet;
  const hand=PadHand.create($('hand'),()=>toast('无法渲染 3D 小手，请按文字提示操作。'));
  const post=data=>{if(bridge)bridge.post(JSON.stringify(data))};
  const haptic=()=>{if(active)post({type:'haptic'})};
  const send=(key,x=0,y=0)=>{
    if(active&&canPractice())post({type:'send',key,x,y});
  };
  const keys=PadKeyboard.create({root:$('board'),hide:()=>toggleKeys(false,true),haptic,
    send:(key,x,y)=>{if(screen==='pad'&&shown){if(key==='keyboardDown')send('keyboardVisible',1,0);send(key,x,y)}}});
  const currentPad=()=>shown ? deck.pad : {x:0,y:0,width:innerWidth,height:innerHeight};
  const gestures=PadGestures.create({
    shortSwipe:harmonyTablet,
    send,haptic,keyboard:()=>toggleKeys(true),progress:passStep,
    voice:phase=>{
      // A delayed status from the previous recognition must never swallow a lift.
      if(phase==='start'){
        if(screen!=='pad'||!inputEnabled())return;
        // When typing, only five contacts entirely in the tablet pad may dictate.
        if(shown&&(!harmonyTablet()||fingers.size!==5||keys.held()))return;
        voiceHeld=dictating=true;
      }else{
        if(!voiceHeld)return;
        voiceHeld=false;
        if(phase==='cancel'){dictating=false;$('voiceStatus').hidden=true}
      }
      post({type:'voice',phase});
    },
    size:()=>({...currentPad(),bounded:shown,corner:shown?deck.corner:0}),
    contacts:(count,points)=>{
      if(active&&canPractice()&&screen==='pad')post({type:'contacts',points});
    }
  });
  function toast(message){
    if(!message)return;
    clearTimeout(toastTimer);$('notice').textContent=message;$('notice').hidden=false;
    toastTimer=setTimeout(()=>{$('notice').hidden=true},2600);
  }
  function canPractice(){return route.connected&&route.paired}
  function inputEnabled(){return active&&canPractice()&&$('cover').hidden&&(screen==='pad'||(screen==='lesson'&&step<lessons.length))}
  // Only send transitions, never a bridge call on each touch.
  let guarded=false,backHandled=false;
  function syncBack(){
    if(device?.platform!=='harmony')return;
    const enabled=active&&(shown||!$('cover').hidden||screen==='support'||screen==='connection');
    if(backHandled===enabled)return;
    backHandled=enabled;
    post({type:'backState',enabled});
  }
  function syncGuard(){
    syncBack();
    const enabled=!!inputEnabled();
    if(enabled===guarded)return;
    guarded=enabled;
    post({type:'gestureGuard',enabled});
  }
  function clearInput(keepPractice=false){
    if(dictating||voiceHeld){post({type:'voice',phase:'cancel'});voiceHeld=dictating=false;$('voiceStatus').hidden=true}
    if(fingers.size)blocking=true;
    fingers.clear();keys.reset();gestures.reset(!keepPractice);
  }
  function placeVoice(){
    const label=$('voiceStatus');
    // Keep the recognition status off the top row of the tablet keyboard.
    const pad=shown&&harmonyTablet()?deck.pad:null;
    label.style.top=pad?(pad.y+Math.min(40,pad.height/2))+'px':'';
    label.style.left=pad?(pad.x+pad.width/2)+'px':'';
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
    syncBack();
    if(on&&harmonyTablet()){clearTimeout(signalTimer);$('indicator').hidden=true}
    placeVoice();
    if(!practice)send('keyboardVisible',on?1:0,0);
    $('surface').classList.toggle('practiceKeys',practice&&on);
    $('practiceKey').hidden=!practice||on||step!==lessons.length-1;
    $('keyHelp').hidden=!(practice&&on);
    if(on){placeHelp();if(practice)hand.pause()}
    else if(practice&&!passed)playHand();
    if(!on&&harmonyTablet()&&due){clearTimeout(dueTimer);dueTimer=setTimeout(maybeRemind,100)}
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
      PadMotion.cable();
      $('learn').classList.remove('ready');
      pairProgress();
    }
    if(next==='lesson'){step=route.host==='Linux'?lessons.length-1:0;showLesson()}
    if(next==='support')accepting=true;
    syncGuard();
  }
  function dwell(id,ms){
    accepting=false;$(id).classList.remove('ready');clearTimeout(dwellTimer);
    dwellTimer=setTimeout(()=>{accepting=true;$(id).classList.add('ready')},ms)
  }
  function pairProgress(){
    if(screen!=='connection')return;
    accepting=canPractice();
    $('learn').classList.toggle('ready',accepting);
    $('connectTitle').parentElement.classList.toggle('good',accepting);
    $('connectTitle').textContent=accepting?'已连接':route.paired?'正在重新连接':'请用数据线连接电脑';
    $('connectionState').textContent=accepting
      ? route.host==='Linux'?'Linux USB 已连接 · 支持文字输入':route.route==='usb'?'拔线后可通过 Wi‑Fi 或蓝牙自动重连。':route.route==='bluetooth'?'正在使用蓝牙。':'正在使用 Wi‑Fi。'
      : route.paired?'请保持两台设备在同一局域网，或插入数据线。':'打开电脑端的极简触控板，连接后会自动记住这台设备。';
  }
  function playHand(){
    if(active&&screen==='lesson'&&!shown)hand.play()
  }
  function placeHand(){
    hand.layout(frame(step,innerWidth,innerHeight),innerWidth,innerHeight)
  }
  function showLesson(){
    syncGuard();
    const finale=step===lessons.length;
    passed=false;gestures.setLesson(finale?-1:step);
    const l=lessons[step];
    $('caption').hidden=finale;$('lessonHeading').textContent=finale?'学习完成':'学习手势';
    $('practiceKey').hidden=step!==lessons.length-1;
    $('hand').hidden=step===lessons.length-1;
    $('tenPoints').hidden=step!==lessons.length-1;
    $('gesture').textContent=finale?'':l.title;$('gesture').classList.remove('pass');
    $('directions').textContent=finale?'':canPractice()?l.detail:'请重新连接电脑后继续。';
    hand.show(step,matchMedia('(prefers-reduced-motion: reduce)').matches);
    placeHand();playHand();
    if(finale){
      PadMotion.play();
      guideTimer=setTimeout(()=>{
        if(PadSupport.available())showPage('support');else finish()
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
    due=0;clearTimeout(dueTimer);showPage('pad')
  }
  function cancelVisit(){due=0;clearTimeout(dueTimer)}
  function maybeRemind(){
    clearTimeout(dueTimer);
    if(!active||!due||screen!=='pad')return;
    const left=due-performance.now();
    if(left>0){dueTimer=setTimeout(maybeRemind,Math.ceil(left));return}
    if(!PadSupport.available())return;
    // Resume the pending reminder once typing ends, not between keystrokes.
    if(shown&&harmonyTablet())return;
    if(dictating||blocking||fingers.size||keys.held()||!$('cover').hidden){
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
    release();$('sheetTitle').textContent=title;
    $('aboutSupport').hidden=false;$('cover').hidden=false;syncGuard();$('sheet').scrollTop=0;
  }
  function closeSheet(){$('cover').hidden=true;syncGuard()}
  function signal(type){
    if(screen!=='pad'||shown)return;
    const paths={
      rotate:'<rect x="9" y="20" width="82" height="60" rx="10"/><path d="M34 69h32"/>',
      usb:'<path d="M39 28V10h22v18M31 29h38v27Q69 64 61 64H39Q31 64 31 56ZM50 64v25"/>',
      wifi:'<path d="M10 34q40-34 80 0M22 48q28-25 56 0M35 62q15-14 30 0"/><circle cx="50" cy="76" r="4"/>',
      bluetooth:'<path d="M28 27L72 70 50 89V11L72 30 28 73"/>',
      offline:'<circle cx="50" cy="50" r="36"/><path d="M37 37l26 26m0-26L37 63"/>'
    };
    const e=$('indicator');e.hidden=false;e.classList.remove('show');
    e.innerHTML='<svg viewBox="0 0 100 100">'+(paths[type]||paths.offline)+'</svg>';
    void e.offsetWidth;e.classList.add('show');clearTimeout(signalTimer);signalTimer=setTimeout(()=>e.hidden=true,5100)
  }
  function resize(){
    if(!device)return;
    const d={...device,width:innerWidth,height:innerHeight};
    const signature=JSON.stringify([d.width,d.height,d.insets,d.fold,d.tablet,d.division,d.rotation,d.windowWidth,d.windowHeight]);
    if(signature===layoutKey)return;
    layoutKey=signature;
    for(const k of ['left','right','top','bottom']){
      const v=Number((d.insets||{})[k])||0;
      document.documentElement.style.setProperty('--'+k,maxInset(v,k)+'px')
    }
    if(deck)clearInput(shown&&screen==='lesson');
    deck=keys.resize(d);placeHelp();placeVoice();
    if(screen==='lesson')placeHand();
    if(wasPortrait!==undefined&&wasPortrait!==(innerWidth<=innerHeight))signal('rotate');
    wasPortrait=innerWidth<=innerHeight;
  }
  function maxInset(v,k){return Math.max(0,Math.min(v,((k==='top'||k==='bottom')?innerHeight:innerWidth)/3))}
  let mirrorPausedAt=null;
  function setActive(value,newVisit=true,mirroring=false){
    // Android can send several inactive events while showing its native mirror status.
    // Pause a pending reminder once and resume it only when the pad is usable again.
    if(mirroring&&due&&mirrorPausedAt===null)mirrorPausedAt=performance.now();
    if(value&&mirrorPausedAt!==null){
      if(due)due+=performance.now()-mirrorPausedAt;
      mirrorPausedAt=null;
    }
    if(active===value)return;
    if(!value){release();clearTimeout(dueTimer);hand.pause();blocking=false}
    active=value;syncGuard();
    if(active){
      if(newVisit)visit();else maybeRemind();
      playHand();pairProgress()
    }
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
        const changed=route.route!==event.route||route.connected!==event.connected||route.paired!==event.paired||route.host!==event.host;
        if(changed){release();if(!event.connected)blocking=false}
        route=event;syncGuard();
        if(changed&&screen==='pad')signal(canPractice()?route.route:'offline');
        if(screen==='connection')pairProgress();
        if(screen==='lesson'&&step<lessons.length){
          $('directions').textContent=canPractice()?lessons[step].detail:'请重新连接电脑后继续。'
        }
        break
      }
      case 'active':setActive(!!event.active&&!document.hidden,event.newVisit!==false,event.mirroring===true);break;
      case 'inputReset':
        clearInput(shown&&screen==='lesson');
        break;
      case 'notice':toast(event.message);break;
      case 'voice':{
        if(device?.platform==='harmony'&&event.message&&(!inputEnabled()||(!dictating&&!voiceHeld)))break;
        dictating=!!event.message;
        const label=$('voiceStatus');
        label.hidden=!dictating;label.textContent=event.message||'';
        if(event.listening)haptic();
        break
      }
      case 'back':
        if(!$('cover').hidden)closeSheet();
        else if(shown)toggleKeys(false,screen==='lesson');
        else if(screen==='support')finish();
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
    if(!inputEnabled())return;
    if(e.type==='touchcancel'){
      clearInput(shown&&screen==='lesson');blocking=all.length>0;return
    }
    if(e.target.closest('button,aside'))return;
    if(e.cancelable)e.preventDefault();
    const live=new Set(all.map(p=>p.identifier));
    if(device?.platform==='harmony'&&fingers.size){
      // A lost contact is not an intentional lift. Never commit a partial gesture.
      const lifted=e.type==='touchend'?new Set(Array.from(e.changedTouches,p=>p.identifier)):null;
      for(const id of fingers.keys())if(!live.has(id)&&!lifted?.has(id)){
        clearInput(shown&&screen==='lesson');blocking=all.length>0;return
      }
    }
    if(e.type==='touchstart')for(const p of e.changedTouches){
      let source=keys.inPad(p.clientX,p.clientY)?'pad':'key';
      if(shown&&screen==='lesson'&&source==='pad')source='ignored';
      fingers.set(p.identifier,source);
    }
    const pads=[],keyPoints=[],ended=[],box=currentPad();
    function local(p){return {id:p.identifier,x:p.clientX-box.x,y:p.clientY-box.y}}
    for(const p of all){
      const owner=fingers.get(p.identifier);
      if(!owner&&device?.platform==='harmony'){
        clearInput(shown&&screen==='lesson');blocking=true;return
      }
      if(owner==='pad')pads.push(local(p));
      if(owner==='key')keyPoints.push({id:p.identifier,x:p.clientX,y:p.clientY});
    }
    if(e.type==='touchend')for(const p of e.changedTouches)if(fingers.get(p.identifier)==='pad')ended.push(local(p));
    for(const id of fingers.keys())if(!live.has(id))fingers.delete(id);
    const t=performance.now();
    if(shown&&harmonyTablet()&&voiceHeld&&keyPoints.length){
      clearInput();return
    }
    if(shown){keys.update(keyPoints,t);if(!shown)return}
    if(pads.length||ended.length)gestures.update(pads,t,ended);
  }
  ['touchstart','touchmove','touchend','touchcancel'].forEach(k=>document.addEventListener(k,dispatchTouches,{passive:false}));
  document.addEventListener('contextmenu',e=>e.preventDefault());
  document.addEventListener('visibilitychange',()=>{if(document.hidden)setActive(false);else if(!bridge)setActive(true);else post({type:'ready'})});
  root.addEventListener('resize',resize);
  root.addEventListener('pagehide',()=>setActive(false));
  root.addEventListener('pageshow',()=>{if(!firstActivation&&bridge)post({type:'ready'});firstActivation=false});
  function next(){if(!accepting)return;if(screen==='welcome')showPage('connection');else if(screen==='connection'&&canPractice())showPage('lesson');else if(screen==='support')finish()}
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
      case 'practiceKey':if(inputEnabled()&&screen==='lesson')gestures.practiceKeyboard();break;
      case 'begin':case 'learn':case 'continue':next();break;
      case 'copy':
        post({type:'copy',text:'https://qu-bl.github.io/mac-trackpad/downloads/TouchMac-1.0-136.dmg'});clearTimeout(copyTimer);
        $('copyTitle').textContent='已复制，在 Mac 上打开即可下载';
        copyTimer=setTimeout(()=>$('copyTitle').textContent='复制 Mac 端下载链接',2600);break;
      case 'why':if(screen==='support'&&$('cover').hidden)openSheet(btn.textContent);break;
      case 'done':closeSheet();break;
      case 'qianji':
        if(screen==='support'&&$('cover').hidden){finish();post({type:'qianji'})}
        break;
    }
  });
  setInterval(()=>{
    if(active&&canPractice()){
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
    $('copy').disabled=true;
  }
})(window);
