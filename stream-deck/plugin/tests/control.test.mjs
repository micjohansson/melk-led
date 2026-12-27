import test from 'node:test';
import assert from 'node:assert/strict';
import {Control,Cancelled,rgb,safeLook,profileTargets} from '../bin/control.mjs';
import {dialView,tile} from '../bin/view.mjs';
const tick=()=>new Promise(resolve=>setImmediate(resolve));
function fake(){
  const status={available:true,status:{running:false,stopping:false,loading:false,source_id:'display:1',profile_id:'profile',settings:{brightness:70,saturation:1.5,smoothing:.65,crop_inset:.02}}};
  const calls=[],api={status,calls,async call(path,body){
    calls.push({path,body});
    if(path==='/sync/status')return structuredClone(status);
    if(path.startsWith('/sync/commands/'))return {state:'completed'};
    if(path.startsWith('/sync/profiles/'))return {left_targets:[{kind:'device',name:'left'}],right_targets:[{kind:'device',name:'right'}]};
    if(path==='/devices')return {devices:{left:'A',right:'B',unused:'C'},groups:{}};
    if(path==='/sync/stop'||path==='/sync/lights-off')status.status.running=false;
    if(path==='/sync/start-current')status.status.running=true;
    if(path==='/sync/load')status.status.profile_id=body.profile_id;
    if(path==='/sync/toggle-output')status.status.send_to_lights=!status.status.send_to_lights;
    return {id:'command'};
  }};return api;
}
test('a newer Off waits for a submitted write and prevents follow-up frames',async()=>{
  const api=fake(),base=api.call.bind(api);let release,entered;
  const started=new Promise(r=>entered=r),gate=new Promise(r=>release=r);
  api.call=async(path,body)=>{if(path==='/lights/on'){entered();await gate;}return base(path,body);};
  const c=new Control(api,{wait:async()=>{}});c.update(api.status);
  const manual=c.color([255,0,0],0);await started;
  const off=c.off();await tick();
  assert.equal(api.calls.some(x=>x.path==='/sync/lights-off'),false);
  release();await manual;await off;
  assert.equal(api.calls.some(x=>x.path==='/lights/color'),false);
  assert.equal(c.look.power,false);
});
test('Stop during a pulse cancels restoration and never restarts capture',async()=>{
  const api=fake();let release,entered;
  const waiting=new Promise(r=>entered=r),gate=new Promise(r=>release=r);
  const c=new Control(api,{look:{known:true,power:true,color:[1,2,3]},wait:async()=>{entered();await gate;}});
  c.update(api.status);const pulse=c.pulse('blue');await waiting;
  const before=api.calls.filter(x=>x.path.startsWith('/lights/')).length;
  const stop=c.stop();release();await pulse;await stop;
  assert.equal(api.calls.filter(x=>x.path.startsWith('/lights/')).length,before);
  assert.equal(api.calls.some(x=>x.path==='/sync/start-current'),false);
});
test('a completed one-shot restores the previous manual look',async()=>{
  const api=fake(),look={known:true,power:true,color:[9,20,30],brightness:40,mode:'color'};
  const c=new Control(api,{look,wait:async()=>{}});c.update(api.status);
  await c.pulse('amber');
  assert.deepEqual(c.look.color,look.color);
  assert.equal(c.look.brightness,40);
  assert.deepEqual(api.calls.filter(x=>x.path==='/lights/color').at(-1).body,{target:'all',r:9,g:20,b:30});
});
test('a completed one-shot resumes the unchanged native run without reloading a profile',async()=>{
  const api=fake();api.status.status.running=true;api.status.status.send_to_lights=true;
  const c=new Control(api,{wait:async()=>{}});c.update(api.status);await c.pulse('rainbow');
  assert.equal(api.calls.at(-2).path,'/sync/start-current');
  assert.equal(api.calls.some(x=>x.path==='/sync/start'),false);
  assert.deepEqual([...new Set(api.calls.filter(x=>x.path.startsWith('/lights/')).map(x=>x.body.target))],['left','right']);
});

test('sync pulses only address assigned lights and deduplicate physical devices',()=>{
  const profile={left_targets:[{kind:'group',name:'bars'},{kind:'device',name:'duplicate'}],right_targets:[]};
  const config={devices:{left:'A',right:'B',duplicate:'a',other:'C'},groups:{bars:['left','right']}};
  assert.deepEqual(profileTargets(profile,config),['left','right']);
  assert.throws(()=>profileTargets({left_targets:[{kind:'device',name:'missing'}]},config),/alias/);
});
test('unavailable bridge never falls back to raw light commands',async()=>{
  const api=fake();api.status.available=false;
  const c=new Control(api,{wait:async()=>{}});
  await assert.rejects(c.color([1,2,3],0),/Connect/);
  assert.equal(api.calls.some(x=>x.path.startsWith('/lights/')),false);
});
test('an unknown static look is not falsely restored after a one-shot',async()=>{
  const api=fake(),c=new Control(api,{wait:async()=>{}});c.update(api.status);
  await assert.rejects(c.pulse('blue'),/Choose a static look/);
  assert.equal(api.calls.some(x=>x.path.startsWith('/lights/')),false);
});
test('dial feedback has readable names, percentages and bounded progress',()=>{
  const api=fake(),c=new Control(api);c.update(api.status);
  assert.equal(dialView('brightness',c).value,'70%');
  assert.equal(dialView('saturation',c).value,'150%');
  assert.equal(dialView('saturation',c).indicator.value,50);
  assert.equal(dialView('crop',c).title,'Crop per edge');
  assert.deepEqual(rgb(180),[0,255,255]);assert.deepEqual(rgb(360),rgb(0));
  assert.equal(safeLook(null).brightness,70);
  assert.equal(safeLook({brightness:999}).brightness,100);
  assert.ok(Buffer.from(tile(['<unsafe>']).split(',')[1],'base64').toString().includes('&lt;unsafe&gt;'));
});

test('load and output selection do not start capture; Start is explicit',async()=>{
  const api=fake(),c=new Control(api,{wait:async()=>{}});c.update(api.status);
  await c.load('new-profile');
  assert.equal(c.snapshot.status.profile_id,'new-profile');
  await c.toggle('output');
  assert.equal(api.calls.some(x=>x.path==='/sync/start-current'),false);
  await c.start();
  assert.equal(api.calls.filter(x=>x.path==='/sync/start-current').length,1);
});

test('manual brightness and speed changes preserve an already running effect',async()=>{
  const api=fake(),c=new Control(api,{wait:async()=>{}});c.update(api.status);
  await c.effect(16);api.calls.length=0;
  await c.manual({...c.look,brightness:40,speed:80});
  assert.deepEqual(api.calls.filter(x=>x.path.startsWith('/lights/')).map(x=>x.path),['/lights/brightness','/lights/effect-speed']);
});

test('profile grid follows page, selected ID and removal',async()=>{
  const {keyView}=await import('../bin/view.mjs');
  const c=new Control({});
  c.library=Array.from({length:25},(_,id)=>({id:String(id),name:'Look '+id,source:{kind:'display'}}));
  c.snapshot={available:true,status:{profile_id:'24'}};
  const image=()=>Buffer.from(keyView('slot1',c).split(',')[1],'base64').toString();
  assert.match(image(),/Look 0/);
  c.page=1;
  assert.match(image(),/Look 24.*LOADED/);
  c.library.pop();
  assert.doesNotMatch(image(),/Look 24/);
});
