// Run the ArkTS store state machine in memory. No IAPKit, Huawei account,
// network access, real orders, certificate verification or billing is involved.
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
const source=readFileSync(new URL('../entry/src/main/ets/store/Store.ets',import.meta.url),'utf8')
  .replace(/^import .*;$/gm,'');
const js=stripTypeScriptTypes(source,{mode:'transform'});
const offer=JSON.parse(readFileSync(new URL('../iap-product.json5',import.meta.url),'utf8'));
assert.equal(offer.productType,'NONCONSUMABLE');
assert.equal(offer.baseCurrency,'USD');
assert.equal(offer.basePrice,'2.99');
const app='local-only',sku=offer.productId;
const cents=Number(offer.basePrice.replace('.',''));
let instance=0;
async function fixture(environment='SANDBOX'){
  const messages=[],calls=[];
  const f={messages,calls,visible:true,amount:'US$'+offer.basePrice,microPrice:cents*10000,owned:[],receipt:{},latest:()=>messages.at(-1)};
  const order=(mod={})=>({applicationId:app,environment,productType:'1',productId:sku,
    purchaseToken:'private-token',purchaseOrderId:'private-id',purchaseTime:Date.now(),
    price:cents,currency:offer.baseCurrency,...mod});
  f.order=order;
  const fake={
    SKU:sku,ENVIRONMENT:environment,APP_ID:environment==='OFF'?'':app,
    util:{generateRandomUUID:()=> 'local-nonce'},
    async verifyReceipt(data){if(data.invalid) throw Error('rejected');return data},
    iap:{
      ProductType:{NONCONSUMABLE:1},PurchaseQueryType:{CURRENT_ENTITLEMENT:'current'},
      async queryProducts(ctx,request){
        calls.push('prices');assert.deepEqual(request.productIds,[sku]);
        return [{id:sku,type:1,localPrice:f.amount,microPrice:f.microPrice}];
      },
      async queryPurchases(ctx,request){
        calls.push('history');assert.equal(request.queryType,'current');
        return f.history?f.history(request):{purchaseDataList:f.owned};
      },
      async createPurchase(ctx,request){
        calls.push('purchase');assert.equal(request.productId,sku);
        if(f.checking) await f.checking();
        if(f.error)throw {code:f.error};
        return {purchaseData:order({developerPayload:request.developerPayload,...f.receipt})};
      },
      async finishPurchase(ctx,value){
        calls.push('finish');assert.equal(value.purchaseToken,'private-token');
        if(f.failFinish)throw Error('offline')
      }
    }
  };
  globalThis.fixture=fake;
  const header='const {SKU,ENVIRONMENT,APP_ID,util,verifyReceipt,iap}=globalThis.fixture;\n';
  const api=await import('data:text/javascript;base64,'+Buffer.from(header+js).toString('base64')+'#'+(++instance));
  delete globalThis.fixture;
  f.store=new api.Store({},m=>messages.push(m),()=>f.visible);
  f.perform=op=>f.store.perform(op);
  f.count=call=>calls.filter(c=>c===call).length;
  return f;
}
{
  const f=await fixture('OFF');
  for(const op of ['refresh','restore','buy']){
    await f.perform(op);assert.equal(f.latest().state,'unavailable');
  }
  assert.deepEqual(f.calls,[]);
}
{
  const f=await fixture();
  await f.perform('refresh');assert.equal(f.latest().state,'free');
  assert.equal(f.latest().price,'US$2.99');
  // Simulate a new storefront quote. Never infer an exchange rate or bill the old quote.
  f.amount='¥20';f.microPrice=20000000;await f.perform('buy');
  assert.equal(f.latest().price,'¥20');assert.equal(f.count('purchase'),0);
  f.error=1001860000;await f.perform('buy');
  assert.equal(f.latest().state,'free');assert.equal(f.count('finish'),0);
  f.error=1001860051;await f.perform('buy');assert.equal(f.latest().state,'pending');
  f.owned=[f.order({currency:'CNY',price:2000})];await f.perform('restore');
  assert.equal(f.latest().state,'unlocked');assert.equal(f.latest().restored,true);
  assert.equal(f.latest().freshPurchase,false);assert.equal(f.count('finish'),1);
  await f.perform('buy');assert.equal(f.count('finish'),1);assert.equal(f.count('purchase'),2);
}
for(const [env,change,animation] of [['SANDBOX',{},false],['NORMAL',{price:0},false],['NORMAL',{},true]]){
  const f=await fixture(env);
  await f.perform('refresh');
  f.receipt=change;
  f.checking=async()=>{f.visible=false};
  await Promise.all([f.perform('buy'),f.perform('buy')]);
  assert.equal(f.count('purchase'),1);assert.equal(f.count('finish'),1);
  assert.equal(f.latest().state,'free');
  f.visible=true;f.store.resume();
  assert.equal(f.latest().state,'unlocked');assert.equal(f.latest().verified,true);
  assert.equal(f.latest().freshPurchase,animation);
  assert.ok(!JSON.stringify(f.messages).includes('private-'));
  f.store.resume();
  assert.equal(f.messages.filter(x=>x.freshPurchase).length,animation?1:0);
}
for(const change of [{invalid:true},{applicationId:'wrong'},{productId:'other'},{environment:'NORMAL'},
  {revocationTime:Date.now()},{purchaseOrderRevocationReasonCode:'refund'},{price:-1},
  {developerPayload:'stale'},{purchaseTime:Date.now()+3600000},{purchaseToken:''}]){
  const f=await fixture();await f.perform('refresh');f.receipt=change;await f.perform('buy');
  assert.equal(f.latest().state,'pending');assert.equal(f.count('finish'),0);
  assert.equal(f.messages.some(x=>x.freshPurchase||x.verified),false);
}
{
  const f=await fixture();
  f.history=req=>req.continuationToken?{purchaseDataList:[f.order()]}:
    {purchaseDataList:[f.order({productId:'other'})],continuationToken:'page2'};
  f.failFinish=true;await f.perform('restore');
  assert.equal(f.latest().state,'unlocked');assert.equal(f.count('history'),2);
  f.failFinish=false;await f.perform('refresh');assert.equal(f.count('finish'),2);
  assert.equal(f.messages.some(x=>x.freshPurchase),false);
}
{
  const f=await fixture();f.history=()=>({purchaseDataList:[],continuationToken:'repeat'});
  await f.perform('refresh');assert.equal(f.latest().state,'unavailable');assert.equal(f.count('history'),2);
}
{
  const f=await fixture();
  f.amount='';f.microPrice=0;
  await f.perform('refresh');await f.perform('buy');
  assert.equal(f.latest().state,'unavailable');assert.equal(f.latest().price,'');
  assert.equal(f.count('purchase'),0);
}
console.log('PASS offline IAP scenarios: OFF, USD base, local prices, missing quote, price changes, cancellation, restore, deduplication, lifecycle, fresh purchase gate, invalid receipts, pagination and retry');
