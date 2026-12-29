'use strict';
(function(root) {
function loadHand(canvas) {
  const gl=canvas.getContext('webgl2',{alpha:false,antialias:true,depth:true,powerPreference:'high-performance'});
  if(!gl)throw Error('WebGL 2 初始化失败');
  const bytes=atob(root.PadPoseData),binary=new Uint8Array(bytes.length);
  for(let i=0;i<binary.length;i++)binary[i]=bytes.charCodeAt(i);
  const buf=binary.buffer;
  const [count,ni,nm,nf,clips,fine]=new Uint32Array(buf,0,6);
  const knownMesh=(count===5004 && ni===29952) || (count===5138 && ni===30816);
  if(!knownMesh||nm!==24||nf!==1651||clips!==19||fine!==6)
    throw Error('手势模型数据异常');
  const chunks=new Uint32Array(buf,24,clips*3);
  const stride=28+nm,off=24+clips*12,states=new Float32Array(buf,off,nf*stride);
  const tint=new Float32Array(buf,off+states.byteLength,count);
  const indices=new Uint16Array(buf,tint.byteOffset+tint.byteLength,ni);
  let pos=indices.byteOffset+indices.byteLength;
  const width=128, rows=Math.ceil(count/width), atlas=new Float32Array(width*rows*8*(nm+1));
  for(let i=0;i<=nm;i++){
    const s=new Float32Array(buf,pos,6);pos+=24;
    const q=i<fine?new Int16Array(buf,pos,6*count):new Int8Array(buf,pos,6*count);pos+=q.byteLength;
    for(let j=0;j<2;j++){
      let p=4*rows*width*(i*2+j),src=j*3*count;
      for(let v=0;v<count;v++,p+=4){
        for(let k=0;k<3;k++)atlas[p+k]=q[src++]*s[3*j+k];
        if(!i&&!j)atlas[p+3]=tint[v];
      }
    }
  }
  if(pos!==buf.byteLength)throw Error('几何数据不完整');
  const tex=gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D,tex);
  gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,gl.NEAREST);
  gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MAG_FILTER,gl.NEAREST);
  gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA16F,width,rows*2*(nm+1),0,gl.RGBA,gl.FLOAT,atlas);
  const faces=gl.createBuffer();gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER,faces);
  gl.bufferData(gl.ELEMENT_ARRAY_BUFFER,indices,gl.STATIC_DRAW);
  function program(vertex,fragment){
    const p=gl.createProgram();
    for(const [type,code] of [[gl.VERTEX_SHADER,vertex],[gl.FRAGMENT_SHADER,fragment]]){
      const shader=gl.createShader(type);gl.shaderSource(shader,'#version 300 es\nprecision highp float;\n'+code);
      gl.compileShader(shader);if(!gl.getShaderParameter(shader,gl.COMPILE_STATUS))throw Error(gl.getShaderInfoLog(shader));
      gl.attachShader(p,shader);gl.deleteShader(shader);
    }
    gl.linkProgram(p);if(!gl.getProgramParameter(p,gl.LINK_STATUS))throw Error(gl.getProgramInfoLog(p));
    return p;
  }
  const shared='uniform vec4 view;uniform vec4 dots[5];';
  const clay=program(shared+`
    uniform highp sampler2D surface;
    uniform float weight[${nm}];
    uniform vec4 pose, shift;

    out vec3 normal;
    out vec2 world;
    out float peach;
    vec3 turn(vec3 v){return v+2.*cross(pose.yzw,cross(pose.yzw,v)+pose.x*v);}
    void main(){
      ivec2 p=ivec2(gl_VertexID%128,gl_VertexID/128),stepY=ivec2(0,${rows});
      vec4 base=texelFetch(surface,p,0);
      vec3 point=base.xyz, N=texelFetch(surface,p+stepY,0).xyz;
      peach=base.w;
      for(int i=0;i<${nm};i++){
        p+=stepY*2;
        point+=weight[i]*texelFetch(surface,p,0).xyz;
        N+=weight[i]*texelFetch(surface,p+stepY,0).xyz;
      }
      vec3 pivot=vec3(view.zw,.12);
      vec3 X=shift.xyz+turn(point)*shift.w-pivot;
      normal=turn(normalize(N));world=(X+pivot).xy;
      gl_Position=vec4(X.xy*view.xy,-X.z*.18,1.);
    }`,shared+`
    in vec3 normal;in vec2 world;in float peach;
    out vec4 color;
    float sat(float x){return clamp(x,0.,1.);}
    float p4(float x){x=max(0.,x);x*=x;return x*x;}
    float p8(float x){x=p4(x);return x*x;}
    void main(){
      vec3 N=normalize(normal)*vec3(1.,-1.,1.);
      float a=N.x,b=N.y,c=N.z;
      float key=sat(.48+.515*dot(N,vec3(-.586,-.663,.465)));
      float s=key*(.4+.60*key),rim=p4(.879*a-.443*b-.156*c);
      float edge=pow(sat(1.-c),2.),sheen=p8(-.345*a-.355*b+.87*c);
      float top=p8(-.613*a-.604*b+.509*c);
      float side=p4(.928*a-.175*b+.317*c),fill=p4(-.76*a+.53*b-.07*c);
      float high=p4(-.23*a-.386*b+.893*c);
      float y=.5+(.826-world.y)/2.425;
      float air=smoothstep(.49,1.,y),glow=sat(.24+.65*c-.38*b);
      float tint=sat(peach),tip=tint*.51;
      float light=42.*s+4.*sheen+8.*side+3.*edge+15.*glow+6.*top+14.*rim+6.*fill;
      float r=178.+light+11.*tip+9.*high+7.*top-14.*air;
      float g=101.+light+18.*s+11.*high+17.*top+22.*side+15.*rim+7.*fill-31.*tip-12.*air;
      float bl=84.+light+19.*s+9.*high+16.*top+33.*side+21.*rim+13.*fill-18.*tip-7.*air;
      vec3 rgb=vec3(r,g,bl)+vec3(8,14,11)+tint*vec3(12,-38,-9);
      rgb+=vec3(13,16,17)*p4(.876*a-.27*b+.386*c)+vec3(7,12,12)*p8(-.67*a-.486*b+.563*c);
      rgb-=vec3(5,12,8)*sat(.95+.25*c-.33*b)*smoothstep(.35,.83,y);
      rgb-=vec3(5,9,4)*smoothstep(.081,.89,y);
      float lum=0.;
      for(int i=0;i<5;i++){
        vec2 d=world-dots[i].xy;float fall=sat(1.-dot(d,d)/.027);
        lum+=dots[i].z*fall*fall;
      }
      rgb+=vec3(23,28,30)*lum;
      color=vec4(rgb/255.,1.);
    }`);
  const halos=program(shared+`
    out vec2 uv;out float strength;
    void main(){
      vec4 d=dots[gl_InstanceID];
      uv=(vec2(float(gl_VertexID%2),float(gl_VertexID/2))*2.-1.)*1.6;
      gl_Position=vec4((d.xy+uv*d.w-view.zw)*view.xy,0.,1.);
      strength=d.z;
    }`,`in vec2 uv;in float strength;out vec4 color;
    void main(){
      float r=dot(uv,uv);
      float f=strength*(.73*exp(-6.8*r)+.22*exp(-1.70*r))*(1.-smoothstep(1.7,2.56,r));
      color=vec4(1.,1.,1.,f);
    }`);
  function uniforms(p,ns){return Object.fromEntries(ns.split(' ').map(n=>[n,gl.getUniformLocation(p,n)]))}
  const c=uniforms(clay,'view pose shift dots[0] weight[0]'),h=uniforms(halos,'view dots[0]');
  const out=new Float32Array(stride),from=out.slice(),view=new Float32Array(4);
  const contacts=out.subarray(8,28),weights=out.subarray(28);
  let previous=-1;
  const oldView=new Float32Array(4);
  let change=-1e9;
  gl.clearColor(0,0,0,1);gl.blendFunc(gl.SRC_ALPHA,gl.ONE_MINUS_SRC_ALPHA);
  function draw(i,seconds,now,framing,reduce){
    if(previous!==i){
      from.set(out);oldView.set(view);
      if(previous>=0)change=now;
      previous=i;
    }
    const num=chunks[i*3+2],t=Math.max(0,Math.min(1,seconds*120/chunks[i*3]))*(num-1);
    const fi=Math.min(num-2,Math.floor(t)),fraction=t-fi;
    const a=(chunks[3*i+1]+fi)*stride,b=a+stride;
    let mix=reduce?1:Math.max(0,Math.min(1,(now-change)/330));mix=mix*mix*mix*(10+mix*(-15+6*mix));
    for(let k=0;k<stride;k++)out[k]=states[a+k]+(states[b+k]-states[a+k])*fraction;
    if(mix<1){
      if(from[0]*out[0]+from[1]*out[1]+from[2]*out[2]+from[3]*out[3]<0){
        for(let k=0;k<4;k++)out[k]*=-1;
      }
      for(let k=0;k<stride;k++)out[k]=from[k]+(out[k]-from[k])*mix;
    }
    const len=Math.hypot(out[0],out[1],out[2],out[3]);
    for(let k=0;k<4;k++)out[k]/=len;
    for(let k=0;k<4;k++)view[k]=oldView[k]+(framing[k]-oldView[k])*mix;
    gl.viewport(0,0,canvas.width,canvas.height);gl.clear(gl.COLOR_BUFFER_BIT|gl.DEPTH_BUFFER_BIT);
    gl.disable(gl.DEPTH_TEST);gl.enable(gl.BLEND);gl.useProgram(halos);
    gl.uniform4fv(h.view,view);gl.uniform4fv(h['dots[0]'],contacts);gl.drawArraysInstanced(gl.TRIANGLE_STRIP,0,4,5);
    gl.disable(gl.BLEND);gl.enable(gl.DEPTH_TEST);gl.enable(gl.CULL_FACE);gl.useProgram(clay);
    gl.uniform4fv(c.view,view);gl.uniform4fv(c['dots[0]'],contacts);gl.uniform1fv(c['weight[0]'],weights);
    gl.uniform4f(c.pose,out[0],out[1],out[2],out[3]);gl.uniform4f(c.shift,out[4],out[5],out[6],out[7]);
    gl.drawElements(gl.TRIANGLES,ni,gl.UNSIGNED_SHORT,0);
  }
  if(gl.getError()!==gl.NO_ERROR)throw Error('手势模型上传失败');
  return {
    draw,
    duration:i=>chunks[3*i]/120,
    reset(){previous=-1;change=-1e9;},
    dispose(){
      gl.deleteTexture(tex);gl.deleteBuffer(faces);
      gl.deleteProgram(clay);gl.deleteProgram(halos);
    }
  };
}

// The movement is sampled relative to the wrist. Rotation and pose interpolation
// stay separate so a large angle change never collapses the hand.
function create(canvas,onFailure) {
  let engine=null,index=-1,clock=0,at=0,last=null,request=0;
  let active=false,lost=false,failed=false,reduce=false;
  const framing=new Float32Array(4);
  const schedule=()=>{
    if(!request&&active&&!lost&&!failed&&index>=0)request=requestAnimationFrame(tick);
  };
  function pause(){
    active=false;last=null;
    if(request)cancelAnimationFrame(request);
    request=0;
  }
  function play(){
    if(index<0)return;
    active=true;schedule();
  }
  function tick(now){
    request=0;
    if(!active||lost||index<0)return;
    try {
      if(!engine)engine=loadHand(canvas);
      const dt=last===null?0:Math.max(0,Math.min(now-last,100));
      last=now;clock+=dt;at+=dt*.001;
      const end=engine.duration(index),finale=index===18;
      if(finale)at=reduce?end:Math.min(at,end);else at%=end;
      engine.draw(index,at,clock,framing,reduce);
      if(!finale||at<end)schedule();
    } catch(e) {
      failed=true;
      if(onFailure)onFailure();
    }
  }
  function layout(r,w,h){
    if(!(w>0&&h>0&&r.width>0))return;
    const d=Math.min(root.devicePixelRatio||1,3,Math.sqrt(2900000/(w*h)));
    const W=Math.max(1,Math.round(w*d)),H=Math.max(1,Math.round(h*d));
    if(canvas.width!==W)canvas.width=W;
    if(canvas.height!==H)canvas.height=H;
    framing[0]=2*r.width/(4.6*w);framing[1]=2*r.width/(4.6*h);
    framing[2]=((w-r.width)*.5-r.x)*4.6/r.width;
    framing[3]=(r.y-(h-r.height)*.5)*4.6/r.height;
    schedule();
  }
  function show(i,lessMotion=false){
    if(i<0||i>=19||!Number.isInteger(i))throw Error('手势序号无效');
    if(i!==index){index=i;at=0;last=null;canvas.dataset.pose=String(i)}
    reduce=lessMotion;
    schedule();
  }
  function stop(){
    pause();index=-1;failed=false;at=clock=0;
    if(engine){engine.dispose();engine=null}
    canvas.width=canvas.height=1;
    delete canvas.dataset.pose;
  }
  canvas.addEventListener('webglcontextlost',e=>{
    e.preventDefault();lost=true;engine=null;last=null;
    if(request)cancelAnimationFrame(request);
    request=0;
  });
  canvas.addEventListener('webglcontextrestored',()=>{
    lost=failed=false;schedule();
  });
  return {play,pause,stop,show,layout};
}
root.PadHand={create};
})(window);
