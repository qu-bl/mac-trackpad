// Exercise the shipped ArkTS recognizer with deterministic on-device callbacks.
import {strict as assert} from 'node:assert';
import {readFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
const source=name=>readFileSync(new URL('../entry/src/main/ets/core/'+name+'.ets',import.meta.url),'utf8')
  .replace(/^import .*;$/gm,'');
let permitted=true,auth=0,listener,mic,engine,id,available=true;
let captures=0,written=[],events=[],submits=[],notices=[];
const kit={
  canIUse:()=>available,
  abilityAccessCtrl:{GrantStatus:{PERMISSION_GRANTED:0},createAtManager:()=>({
    checkAccessTokenSync:()=>permitted?0:-1,requestPermissionsFromUser:async()=>{auth++;return {authResults:[0]}}
  })},
  util:{TextEncoder:class {encodeInto(text){return Buffer.from(text)}}},
  audio:{AudioSamplingRate:{SAMPLE_RATE_16000:16000},AudioChannel:{CHANNEL_1:1},
    AudioSampleFormat:{SAMPLE_FORMAT_S16LE:1},AudioEncodingType:{ENCODING_TYPE_RAW:0},
    SourceType:{SOURCE_TYPE_VOICE_RECOGNITION:1},
    async createAudioCapturer(){
      return mic={on(_event,cb){this.sample=cb},off(){},async start(){captures++},async release(){this.released=true}}
    }},
  speechRecognizer:{async createEngine(settings){
    assert.deepEqual(settings,{language:'zh-CN',online:1});
    return engine={setListener(value){listener=value},startListening(req){id=req.sessionId;listener.onStart(id)},
      writeAudio(key,bytes){assert.equal(key,id);assert.equal(bytes.length,640);written.push(bytes)},
      finish(key){assert.equal(key,id);this.finished=true},cancel(){this.cancelled=true},shutdown(){this.closed=true}};
  }}
};
globalThis.voiceMock=kit;
const preamble='const {'+Object.keys(kit).join(',')+'}=globalThis.voiceMock;\n';
const src=stripTypeScriptTypes(preamble+source('Wire')+'\n'+source('OfflineVoice'),{mode:'transform'});
const {OfflineVoice}=await import('data:text/javascript;base64,'+Buffer.from(src).toString('base64'));
delete globalThis.voiceMock;
const service=new OfflineVoice(event=>events.push(event),msg=>notices.push(msg),frames=>{submits.push(frames);return true});
const start=async()=>{await service.start({applicationInfo:{accessTokenId:7}});await new Promise(r=>setImmediate(r))};
const end={result:'你好，Mac 和 Linux！🌐',isFinal:true,isLast:true};
available=false;await start();assert.equal(captures,0);
available=true;permitted=false;await start();assert.equal(auth,1);assert.equal(captures,0);
permitted=true;await start();assert(events.at(-1).listening);
mic.sample(new Uint8Array(648).fill(9).buffer);
listener.onResult(id,{...end,isFinal:false});assert.equal(submits.length,0);
service.finish();assert(mic.released && engine.finished);assert.equal(written.length,2);
assert.equal(written[1][7],9);assert.equal(written[1][8],0);
listener.onResult(id,end);listener.onComplete(id);assert.equal(submits.length,1);
assert.equal(Buffer.concat(submits[0].map(f=>f.slice(2))).toString().replace(/\0+$/,''),end.result);
await start();listener.onResult(id,end);assert.equal(submits.length,1);assert(mic.released);
service.finish();service.finish();assert.equal(submits.length,2);
await start();const stale=listener,previous=id;service.cancel();assert(mic.released && engine.cancelled && engine.closed);
await start();stale.onResult(previous,end);service.finish();listener.onError(id,1,'');assert.equal(submits.length,2);
await start();service.finish();service.cancel();listener.onResult(id,end);assert.equal(submits.length,2);
const before=captures;const pending=start();service.cancel();await pending;assert.equal(captures,before);
console.log('PASS Harmony offline-only, permissions, 640-byte PCM, early final, release, cancellation and stale results');
