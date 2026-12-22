// Invoked only by loopback.py. Keep discovery and TLS native to the test machine.
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { createHash } from 'node:crypto';
import { strict as assert } from 'node:assert';
import tls from 'node:tls';
const config=JSON.parse(readFileSync(0,'utf8'));
const info={host:{address:'127.0.0.1'},port:config.port,serviceAttribute:config.fields.map(row=>{
  const i=row.indexOf('=');
  return {key:row.slice(0,i),value:[...Buffer.from(row.slice(i+1))]};
})};
const kit = {
  mdns:{createDiscoveryService(){return {
    on(key,fn){this.found=fn},off(){},startSearchingMDNS(){this.found(info)},stopSearchingMDNS(){}}},
    async resolveLocalService(){return info}},
  cryptoFramework:{createMd(){return {async update(blob){this.input=blob.data},
    async digest(){return {data:createHash('sha256').update(this.input).digest()}}}}},
  util:{Base64Helper:class{decodeSync(x){return new Uint8Array(Buffer.from(x,'base64'))}}},
  socket:{constructTLSSocketInstance(){return {
    on(type,handler){this['handle'+type]=handler}, async bind(){},
    connect(options){
      assert.equal(options.skipRemoteValidation,false);
      assert.equal(options.address.address,'127.0.0.1');
      return new Promise((resolve,reject)=>{
        this.s=tls.connect({host:'127.0.0.1',port:options.address.port,servername:'bolinpad.local',
          rejectUnauthorized:true,ca:options.secureOptions.ca},resolve);
        this.s.on('data',data=>this.handlemessage({message:new Uint8Array(data).buffer}));
        this.s.on('error',error=>{reject(error);this.handleerror(error)});
        this.s.on('close',()=>this.handleclose());
      });
    },
    async getRemoteCertificate(){return {data:new Uint8Array(this.s.getPeerCertificate().raw)}},
    async setExtraOptions(opts){this.s.setNoDelay(opts.TCPNoDelay)},
    send(data){return new Promise((resolve,reject)=>this.s.write(Buffer.from(data),err=>err?reject(err):resolve()))},
    async close(){this.s?.end()}
  }}}
};
globalThis.testKits=kit;
const source=['Wire','Credential','Discovery'].map(file=>readFileSync(
  new URL('../entry/src/main/ets/core/'+file+'.ets',import.meta.url),'utf8').replace(/^import .*;$/gm,'')).join('\n');
const js=stripTypeScriptTypes("const {mdns,socket,util,cryptoFramework}=globalThis.testKits;\n"+source,{mode:'transform'});
const api=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
let pair=api.parseTicket(config.code);
for (const provisional of [true,false]) {
  let conn;
  pair=await new Promise((resolve,reject)=>{
    conn=new api.WiFi({},pair,provisional,resolve,()=>reject(new Error('Local test connection failed')));
    conn.start();
  });
  const f=api.command;
  for (const frame of [f('heartbeat'),f('move',3.5,-1),f('click'),f('keyboardVisible',1),
    f('keyboardDown',55),f('keyboardUp',55),api.contacts([{x:1,y:1}]),f('release')])
    await conn.write(frame);
  conn.close();
}
