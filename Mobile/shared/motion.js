// Shared presentation timings for onboarding.
(function(root){
  'use strict';
  const {sin,cos,max,min,exp,abs,PI,floor}=Math;
  const $=id=>document.getElementById(id);
  const clamp=x=>min(1,max(0,x));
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
  function play(){
    stop();const end=3.04,canvas=$('paper'),g=canvas.getContext('2d');
    if(reduce())return;
    canvas.hidden=false;canvas.style.zIndex=3;
    const start=performance.now();
    function draw(now){
      const t=max(0,(now-start)/1000),w=innerWidth,h=innerHeight,d=min(2,devicePixelRatio||1);
      if(t>=end){stop();return}
      if(canvas.width!==Math.round(w*d)||canvas.height!==Math.round(h*d)){canvas.width=Math.round(w*d);canvas.height=Math.round(h*d)}
      g.setTransform(1,0,0,1,0,0);g.clearRect(0,0,canvas.width,canvas.height);
      finale(g,t,w,h,d);frame=requestAnimationFrame(draw)
    }
    draw(start)
  }
  root.PadMotion={cable,play,stop};
})(window);
