// Shared presentation timings from the iPhone 1.0 artwork and SupportBeat.
(function(root){
  'use strict';
  const {sin,cos,max,min,exp,abs,PI,floor}=Math;
  const $=id=>document.getElementById(id);
  const clamp=x=>min(1,max(0,x));
  const ease=x=>{x=clamp(x);return x*x*(3-2*x)};
  const reduce=()=>matchMedia('(prefers-reduced-motion: reduce)').matches;
  function cable(){
    const g=$('cable').getContext('2d');
    const project=(u,v,z)=>[124+u+.18*v-.66*z,35-.13*u+.90*v+.66*z];
    function profile(z,w,h,r){
      const x=w/2-r,y=h/2-r,all=[];
      [[x,y],[-x,y],[-x,-y],[x,-y]].forEach(([a,b],j)=>{
        for(let i=0;i<6;i++){const t=(5*j+i)*PI/10;all.push(project(a+r*cos(t),b+r*sin(t),z))}
      });return all;
    }
    function hull(a,b){
      const p=a.concat(b).sort((u,v)=>u[0]-v[0]||u[1]-v[1]);
      const side=ps=>{let s=[]; for(let c of ps){while(s.length>1){
        const a=s[s.length-2],b=s[s.length-1];
        if((b[0]-a[0])*(c[1]-a[1])>(b[1]-a[1])*(c[0]-a[0]))break;
        s.pop()
      }s.push(c)}s.pop();return s};
      return side(p).concat(side(p.reverse()));
    }
    function draw(p,color,alpha){
      g.beginPath();p.forEach(([x,y])=>g.lineTo(x,y));g.closePath();g.fillStyle=color;g.fill();
      g.strokeStyle='rgba(255,255,255,'+alpha+')';g.lineWidth=1.45;g.stroke()
    }
    g.setTransform(3,0,0,3,0,0);g.clearRect(0,0,214,116);g.lineCap='round';g.lineJoin='round';
    const face=profile(0,112,24,7),grad=g.createLinearGradient(128,14,128,54);
    grad.addColorStop(0,'#454545');grad.addColorStop(1,'#1f1f1f');
    draw(hull(face,profile(-24,112,24,7)),grad,.42);draw(face,'#242424',.46);
    draw(profile(.3,46,10,5),'black',.72);draw(profile(.34,32,2,1),'#616161',0);
    const nose=31-51*.22,end=nose+43;
    g.beginPath();g.moveTo(...project(0,0,end));g.bezierCurveTo(...project(0,0,end+15),62,108,28,112);
    g.lineWidth=2;g.strokeStyle='#ffffff99';g.stroke();
    const metal=g.createLinearGradient(...project(0,-4,nose),...project(0,5,nose+20));
    metal.addColorStop(0,'#d1d1d1');metal.addColorStop(1,'#7a7a7a');
    draw(hull(profile(nose,41,7.5,3.75),profile(nose+20,41,7.5,3.75)),metal,.75);
    const near=profile(end,52,18,6);
    draw(hull(profile(nose+20,52,18,6),near),'#262626',.9);draw(near,'#191919',.38);
    g.beginPath();g.moveTo(...project(0,0,end));g.lineTo(...project(0,0,end+8));g.lineWidth=3;g.strokeStyle='#fff9';g.stroke();
  }
  const palette=['#ff3d57','#ff961f','#ffd936','#3bde80','#30d1f7','#3d82ff','#b87dff','#ff61b0','#f5f2db'];
  function strip(i){
    const v=k=>{const n=sin((i*37+k*107+19)*12.9898)*43758.5453;return n-floor(n)};
    const jet=i%4<2;
    return {jet,start:i%2?1.02:-.02,target:v(1),delay:(i%5<2?1.72:.33)+(jet?v(2)*.24:.18+v(2)*1.42),
      lift:i%12<2?.19+.47*v(3):.57+.58*v(3),peak:.46+.44*v(4),speed:.37+.30*v(5),phase:6.283*v(6),
      sway:10+29*v(7),spin:(2.2+v(8)*4.3)*(v(12)<.5?-1:1),turn:4.2+6.4*v(9),
      length:6.5+9.5*v(10),width:2.9+4.4*v(11),color:palette[floor(v(13)*palette.length)]};
  }
  const strips=[];
  function shower(g,t,w,h,dpr){
    const n=min(1160,max(345,floor(w*h/550))),u=min(1.22,max(.82,min(w,h)/395)),fade=clamp((6-t)/.55);
    for(let i=0;i<n;i++){
      const p=strips[i]||(strips[i]=strip(i)),age=t-p.delay;
      if(age<=0)continue;
      const down=max(0,age-(p.jet?p.peak:0)),fall=p.speed*(down-.2*(1-exp(-5*down)));
      const y=((p.jet?.94-p.lift*(1-Math.pow(max(0,1-age/p.peak),2.45)):-.035)+fall)*h+8*sin(age*5+p.phase);
      if(y< -20||y>h+20)continue;
      const x=w*(p.target+(p.jet?(p.start-p.target)*exp(-4.6*age):0))+p.sway*u*(sin(age*2.9+p.phase)-sin(p.phase));
      if(x< -20||x>w+20)continue;
      const front=cos(p.phase+p.turn*age),a=u*p.width*(.11+.89*abs(front)),b=u*p.length;
      const dx=(x-w/2)/min(w*.43,190),dy=(y-h*.46)/min(h*.38,175),r=p.phase+age*p.spin+.34*sin(age*4+p.phase);
      const c=dpr*cos(r),s=dpr*sin(r);
      g.setTransform(c,s,-s,c,x*dpr,y*dpr);g.fillStyle=p.color;
      g.globalAlpha=fade*(.24+.76*min(1,dx*dx+dy*dy))*(front>0?1:.72);g.fillRect(-a/2,-b/2,a,b);
    }
  }
  function finale(g,t,w,h,dpr){
    const unit=min(w,h),noise=(i,k)=>{const v=sin((i*53+k*113+17)*12.9898)*43758.5453;return v-floor(v)};
    g.setTransform(dpr,0,0,dpr,0,0);
    for(let burst=0;burst<2;burst++){
      const age=t-(burst?.79:.54);
      if(age<0||age>1.13)continue;
      const alpha=min(1,age/.08)*Math.pow(1-age/1.13,1.5);
      for(let i=0;i<29;i++){
        const a=i*2*PI/29+(noise(i,burst+3)-.5)*.24;
        const r=unit*(.12+noise(i,burst+6)*.19)*(1-exp(-3.15*age)),s=max(0,r-unit*(.013+.022*noise(i,burst+9)));
        const x=w*(burst?.78:.22),y=h*(burst?.37:.44)+unit*.13*age*age;
        g.beginPath();g.moveTo(x+cos(a)*s,y+sin(a)*s);g.lineTo(x+cos(a)*r,y+sin(a)*r);
        g.strokeStyle=palette[(i+burst*2)%7];g.lineWidth=1.15;g.globalAlpha=alpha*.8;g.stroke();
      }
    }
    for(let i=0;i<70;i++){
      const f=k=>noise(i,k),a=t-.66-.34*f(2);if(a<0||a>=2.28)continue;
      const sign=i%2?1:-1,v=unit*(.16+.37*f(4)),d=sign*(.12+.63*f(8))+(f(7)-.5)*.62;
      const x=w*(.5+sign*.26)+v*d*a+sin(a*3.1+f(5)*6.2)*unit*.046*a;
      const y=h*(.5+.09*f(10))-v*(1.11+f(9))*a+unit*.34*a*a;
      const s=(2+3.6*f(14))*(.2+.8*abs(cos(a*(4.5+f(6)*7)+i))),l=3+7*f(12);
      g.save();g.globalAlpha=clamp(a/.1)*clamp((2.28-a)/.48);g.translate(x,y);g.rotate(a*(f(16)*7-3.5)+i);g.fillStyle=palette[(i*3+floor(i/7))%7];g.fillRect(-s/2,-l/2,s,l);g.restore()
    }
  }
  let frame=0;
  function stop(){cancelAnimationFrame(frame);$('paper').hidden=true}
  function seal(t){
    const hit=(c,u)=>exp(-Math.pow((t-c)/u,2));
    const pulse=hit(.52,.105)+.76*hit(.91,.092)+.44*hit(1.1,.09);
    const open=ease((t-1.28)/.58),closed=ease((t-.04)/.42)*(1-open);
    const btn=$('purchase'),bh=btn.clientHeight,bw=btn.clientWidth;
    const h=bh+(74-bh)*closed+pulse*6,w=bw+(h-bw)*closed+6*hit(1.86,.11)-2*hit(2.02,.1);
    Object.assign($('base').style,{width:w+'px',height:h+'px',boxShadow:'0 0 8px rgba(255,255,255,'+.32*closed+')'});
    const k=ease((t-.23)/.26),scale=(17.68+(39-17.68)*closed)/40*k*(1+pulse*.16);
    Object.assign($('heart').style,{opacity:k,transform:'translate('+(-54.74*open)+'px,'+5*(1-k)+'px) rotate('+(-12*(1-k))+'deg) scale('+scale+')'});
    $('halo').style.opacity=closed;$('halo').style.transform='scale('+(.85+pulse*.18)+')';
    ['ringA','ringB'].forEach((id,i)=>{
      const age=t-(i?.89:.4),u=clamp(age/.86),d=58+145*(1-(1-u)*(1-u));
      Object.assign($(id).style,{opacity:age>0?.55*(1-u)*(1-u):0,width:d+'px',height:d+'px',border:(1.6-u)+'px solid #ff2d55'})
    });
    $('buyLabel').style.opacity=1-ease(t/.19);$('thanks').style.opacity=1;
    [...$('thanks').children].forEach((el,i)=>{
      const a=ease((t-1.5-i*.045)/.32);
      Object.assign(el.style,{opacity:a,filter:'blur('+(2.8*(1-a))+'px)',transform:'translateY('+(8*(1-a))+'px)'})
    });
    const sub=$('subline'),v=t<.2?1-ease(t/.18):ease((t-1.75)/.52);
    if(t>=.2&&sub.dataset.thanked!=='1'){sub.textContent='谢谢你，让我能继续打磨这块触摸板。';sub.dataset.thanked='1'}
    sub.style.opacity=v;
  }
  function play(kind){
    stop();const paid=kind==='support',end=paid?6:3.04,canvas=$('paper'),g=canvas.getContext('2d');
    if(reduce()){if(paid)seal(6);return}
    canvas.hidden=false;canvas.style.zIndex=paid?1:3;
    const start=performance.now();
    function draw(now){
      const t=max(0,(now-start)/1000),w=innerWidth,h=innerHeight,d=min(2,devicePixelRatio||1);
      if(paid&&(t<2.5||t>=end))seal(t);
      if(t>=end){stop();return}
      if(canvas.width!==Math.round(w*d)||canvas.height!==Math.round(h*d)){canvas.width=Math.round(w*d);canvas.height=Math.round(h*d)}
      g.setTransform(1,0,0,1,0,0);g.clearRect(0,0,canvas.width,canvas.height);
      (paid?shower:finale)(g,t,w,h,d);frame=requestAnimationFrame(draw)
    }
    draw(start)
  }
  root.PadMotion={cable,play,stop};
})(window);
