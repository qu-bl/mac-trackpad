// Harmony uses native, verified transactions. Android replaces this entire module at build time.
(function(root){
  'use strict';
  const $=id=>document.getElementById(id);
  function create({post,haptic,finish,closeSheet,cancelVisit,maybeRemind,visible,isActive}){
  let offer={state:'checking',price:''},thanking=false,storeBusy=false,inFlight='',queued=null;
  function canOffer(){return offer.state==='free'&&typeof offer.price==='string'&&!!offer.price.trim()&&!storeBusy}
  function paintOffer(){
    const pending=offer.state==='pending',paid=offer.state==='unlocked';
    $('support').classList.toggle('paid',paid);
    $('support').classList.toggle('missing',!offer.price);
    $('price').textContent=offer.price||'一次性买断';
    $('restore').disabled=storeBusy;$('purchase').disabled=storeBusy||(!paid&&!pending&&!canOffer());
    $('message').textContent=paid?'':offer.message||(pending?'交易正在等待确认，可以先继续使用。':'');
    $('note').textContent=paid?'已永久解锁':'付费后不再弹出此页面';
    $('buyLabel').textContent=pending?'检查购买状态':'立即购买';
    $('purchase').setAttribute('aria-label',paid?'感谢付费支持，继续使用':$('buyLabel').textContent)
  }
  function storeUpdate(ev){
    if(!isActive()&&ev.freshPurchase===true){queued=ev;return}
    const before=offer;
    if(!['checking','free','pending','unlocked','unavailable'].includes(ev.state))return;
    storeBusy=false;
    const buyRequested=inFlight==='buy';
    inFlight='';
    offer={state:ev.state,price:ev.price||(ev.state==='unlocked'?before.price:''),message:ev.message||''};
    if(ev.state==='unlocked'){
      cancelVisit();
      if(visible()&&!thanking){
        // A restore or cached grant can unlock silently. Only the native store can confirm a new payment.
        if(buyRequested&&ev.verified===true&&ev.freshPurchase===true&&ev.paid===true&&ev.restored!==true&&ev.order&&before.state!=='unlocked'){
          let replay=false;
          try{replay=localStorage.getItem('pad.lastThanks')===String(ev.order);localStorage.setItem('pad.lastThanks',String(ev.order))}catch(_){}
          if(!replay){thanking=true;closeSheet();paintOffer();haptic();PadMotion.play('support');return}
        }
        finish()
      }
    }else{
      if(thanking){thanking=false;if(visible())finish()}
      if(visible()){
        if(offer.state==='unavailable'){closeSheet();finish()}
        else paintOffer()
      }
      maybeRemind()
    }
  }
  function action(type){
    if(thanking||offer.state==='unlocked'){finish();return}
    if(storeBusy||type==='buy'&&!canOffer())return;
    inFlight=type;storeBusy=true;paintOffer();post({type})
  }
  function tap(id){
    if(id==='purchase')action(offer.state==='pending'?'restore':'buy');
    if(id==='restore')action('restore')
  }
  function resume(){if(queued){const result=queued;queued=null;storeUpdate(result)}}
  return {available:canOffer,dismissible:()=>!storeBusy,show:paintOffer,update:storeUpdate,tap,resume};
  }
  root.PadSupport={create};
})(window);
