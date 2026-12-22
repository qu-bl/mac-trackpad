'use strict';
const hand=PadHand.create(document.querySelector('canvas'),()=>{document.title='render-error'});
let state=null;
function apply(){
  if(!state||document.hidden){hand.pause();return}
  const [index,active,reduced,x,y,side,w,h]=state;
  hand.show(index,!!reduced);
  hand.layout({x,y,width:side,height:side},w,h);
  if(active)hand.play();else hand.pause();
}
window.setHand=next=>{state=next;apply()};
document.addEventListener('visibilitychange',apply);
addEventListener('resize',apply);
