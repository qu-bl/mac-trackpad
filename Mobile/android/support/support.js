(function(root){
  'use strict';
  function create({finish,post}){
    function tap(id){
      if(id!=='qianji')return;
      finish();
      post({type:'qianji'})
    }
    // No stored preference or external event can suppress the next visit.
    return {available:()=>true,dismissible:()=>true,tap,show(){},update(){},resume(){}}
  }
  root.PadSupport={create};
})(window);
