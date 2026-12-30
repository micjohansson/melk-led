import {spawn,execFile} from 'node:child_process';
import {promisify} from 'node:util';
import fs from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';
import {API,Control,Cancelled,clamp,rgb,sleep,defaultLook} from './control.mjs';
import {keyView,dialView,dialDefinitions,colors,effects} from './view.mjs';

const run=promisify(execFile), support=path.join(os.homedir(),'Library/Application Support/MelkLED');
const contexts=new Map(), cache=new Map(), api=new API();
let library=[], lastRead=0, request=0;
let alertsEnabled=false;
let profiles=[], configuredProfiles=[], saveAllowed=true, saveChain=Promise.resolve(), pollBusy=false;
let manualDesired=null, manualTimer, syncTicks=new Map(), tickTimer;
const log=message=>fs.appendFile(path.join(support,'stream-deck-plugin.log'),`${new Date().toISOString()} ${String(message).slice(0,500)}\n`).catch(()=>{});
await fs.mkdir(support,{recursive:true});
let look;
try { look=JSON.parse(await fs.readFile(path.join(support,'stream-deck-look.json'),'utf8')); }
catch(error) { if(error.code!=='ENOENT'){saveAllowed=false;log('Unreadable look file preserved; using memory-only defaults.');} }
try { const config=JSON.parse(await fs.readFile(path.join(support,'stream-deck-dashboard.json'),'utf8'));alertsEnabled=config.alertsEnabled===true;configuredProfiles=Array.isArray(config.profiles)?config.profiles:[]; } catch {}
const args={};for(let n=2;n<process.argv.length;n+=2)args[process.argv[n]]=process.argv[n+1];
const socket=new WebSocket('ws://127.0.0.1:'+args['-port']);
function send(event,context,payload){if(socket.readyState===WebSocket.OPEN)socket.send(JSON.stringify({event,context,payload}));}
function save(value){
  if(!saveAllowed)return;
  const data=JSON.stringify(value,null,2)+'\n',file=path.join(support,'stream-deck-look.json');
  saveChain=saveChain.then(async()=>{await fs.writeFile(file+'.tmp',data);await fs.rename(file+'.tmp',file);}).catch(e=>log(e.message));
}
async function openHelper(name){await run('/usr/bin/open',[path.join(support,name)]);}
async function ready(){
  await openHelper('Stream Deck/Setup MELK.app');
  const deadline=Date.now()+30000;
  while(Date.now()<deadline){try{if((await api.call('/sync/status')).available)return;}catch{}await sleep(250);}
  throw new Error('Setup is not ready. Check remembered API approval and Screen Recording access in the companion.');
}
async function stopService(){
  await openHelper('Stream Deck/Stop API Safely.app');
  const deadline=Date.now()+25000;
  while(Date.now()<deadline){
    try{await api.call('/health');}
    catch(e){if(e.cause?.code==='ECONNREFUSED')return;}
    await sleep(250);
  }
  throw new Error('API shutdown was not confirmed. Check the companion.');
}
const control=new Control(api,{look,save,setup:ready,change:render,stopService});
function render(){
  for(const [context,item]of contexts){
    const payload=item.dial?dialView(item.kind,control):{image:keyView(item.kind,control,profiles),target:0};
    const encoded=JSON.stringify(payload);if(cache.get(context)===encoded)continue;cache.set(context,encoded);
    send(item.dial?'setFeedback':'setImage',context,payload);
  }
}
async function refreshLibrary(){
  const ticket=++request;
  lastRead=Date.now();
  const all=await api.call('/sync/profiles');
  if(ticket!==request)return;
  library=all.slice().reverse();
  profiles=configuredProfiles.map(p=>all.some(a=>a.id===p.id)?p:null);
  control.library=library;
  control.pages=Math.max(1,Math.ceil(library.length/24));
  control.page=Math.min(control.page||0,control.pages-1);
  render();
}
async function poll(){
  if(pollBusy)return;pollBusy=true;
  try{
    const snapshot=await api.call('/sync/status');control.update(snapshot);
    if(Date.now()-lastRead>3000 && (!lastRead || [...contexts.values()].some(x=>x.kind==='current'||x.kind==='reload')))await refreshLibrary();
  }catch{control.update({available:false,status:{}});}
  finally{pollBusy=false;}
}
function error(context,e){if(e instanceof Cancelled)return;control.problem=e.message;log(e.message);send('showAlert',context,{});render();}
function pulseBusy(){return control.busy;}
async function key(kind,context){
  if(kind==='connect')return control.connect();
  if(kind==='stop')return control.stop();
  if(kind==='off')return control.off();
  if(kind==='power')return control.power();
  if(kind==='status'){
    control.statusDetail=!control.statusDetail;render();return;
  }
  if(kind==='open'){await run('/usr/bin/open',[path.join(os.homedir(),'Applications/Melk Visual Sync.app')]);return;}
  if(kind==='docs'){await run('/usr/bin/open',['http://127.0.0.1:8765/docs']);return;}
  if(kind==='stopapi')return control.run('Stopping API…',async()=>{await control.stopService();});
  if(pulseBusy())throw new Error('Wait for the current action, or use Stop / All Off.');
  if(kind==='reload')return refreshLibrary();
  if(kind==='prev'||kind==='next'){
    control.page=clamp((control.page||0)+(kind==='next'?1:-1),0,(control.pages||1)-1);
    render();return;
  }
  if(kind.startsWith('slot')){
    const id=library[(control.page||0)*24+Number(kind.slice(4))-1]?.id;
    if(id)return control.load(id);
    return;
  }
  if(kind==='save')return control.run('Saving profile',async g=>{
    await control.command('/sync/save-current',{},g);
    control.page=0;control.message='Profile saved';await refreshLibrary();
    control.savedUntil=Date.now()+3000;
  });
  if(/^profile[123]$/.test(kind)){const p=profiles[Number(kind.at(-1))-1];if(!p?.id)throw new Error('This profile is unavailable.');return control.load(p.id);}
  if(kind==='start')return control.start();
  if(['output','dimming','sampling'].includes(kind))return control.toggle(kind);
  if(kind==='refresh')return control.run('Refreshing…',async g=>{await control.command('/sync/refresh-sources',{},g);profiles=[];await poll();});
  if(kind.startsWith('color-')){const p=colors[kind.slice(6)];manualDesired=null;return control.color(p.rgb,p.hue);}
  if(kind==='effect-color'){manualDesired=null;return control.manual({mode:'color',power:true});}
  if(kind.startsWith('effect-')){manualDesired=null;return control.effect(effects[kind.slice(7)].id);}
  if(kind.startsWith('shot-')){manualDesired=null;return control.pulse(kind.slice(5));}
}
function dial(kind,ticks,context){
  if(!Number.isFinite(ticks)||!ticks)return;
  if(!control.snapshot.available)throw new Error('Press Connect first.');
  if(['brightness','saturation','smoothing','crop'].includes(kind)){
    const field=dialDefinitions[kind].field;
    syncTicks.set(field,(syncTicks.get(field)||0)+ticks);
    clearTimeout(tickTimer);tickTimer=setTimeout(flushTicks,40);return;
  }
  manualDesired={...(manualDesired||control.look)};
  const definition=dialDefinitions[kind], field=definition.field;
  const change=Number((manualDesired[field]+ticks*definition.step).toFixed(3));
  manualDesired[field]=kind==='hue'?((change%360)+360)%360:clamp(change,0,definition.max);
  if(kind==='hue'){manualDesired.mode='color';manualDesired.color=rgb(manualDesired.hue);}
  const syncing=control.snapshot.status.running&&control.snapshot.status.send_to_lights;
  if(syncing)manualDesired.power=true;
  control.previewLook=manualDesired;render();
  clearTimeout(manualTimer);
  if(manualDesired.power){manualTimer=setTimeout(()=>{
    const desired=manualDesired;
    control.manual({...desired}).catch(e=>error(context,e)).finally(()=>{if(manualDesired===desired){control.previewLook=null;render();}});
  },70);}
  else {control.look={...manualDesired};control.previewLook=null;save(control.look);render();}
}
async function flushTicks(){
  const turns=syncTicks,g=control.generation;syncTicks=new Map();
  for(const [field,total]of turns){let remaining=clamp(total,-1000,1000);
    while(remaining){const steps=clamp(remaining,-20,20);remaining-=steps;
      if(g!==control.generation)return;
      try{await api.call('/sync/adjust',{field,steps});}catch(e){control.problem=e.message;render();break;}
    }
  }
}
socket.addEventListener('open',()=>{socket.send(JSON.stringify({event:args['-registerEvent'],uuid:args['-pluginUUID']}));log('Plugin connected to Stream Deck.');poll();});
socket.addEventListener('close',()=>process.exit(0));
socket.addEventListener('error',e=>log(e.message||'Stream Deck connection failed'));
socket.addEventListener('message',event=>{
  let message;try{message=JSON.parse(event.data);}catch{return;}
  const {context,payload={}}=message, kind=message.action?.split('.').at(-1);
  if(message.event==='willAppear'){
    if(kind==='reload')lastRead=0;
    contexts.set(context,{kind,dial:payload.controller==='Encoder'});cache.delete(context);render();poll();
  }else if(message.event==='willDisappear'){contexts.delete(context);cache.delete(context);}
  else if(message.event==='keyUp'){
    if(!['status','open','docs'].includes(kind)){clearTimeout(manualTimer);manualDesired=null;control.previewLook=null;syncTicks.clear();}
    Promise.resolve(key(kind,context)).catch(e=>error(context,e));
  }else if(message.event==='dialRotate'){
    try{dial(kind,payload.ticks,context);}catch(e){error(context,e);}
  }else if(message.event==='dialUp'||message.event==='touchTap'){
    key('status',context).catch(e=>error(context,e));
  }
});
setInterval(poll,400).unref();


// Playback cues use the same serial coordinator as physical buttons.
if(alertsEnabled){
  socket.addEventListener('open',()=>{
    const reader=spawn('/usr/bin/python3',[path.join(import.meta.dirname,'obs-follower.py'),'--send','--parent',String(process.pid)],
      {stdio:['ignore','pipe','ignore']});
    reader.on('error',()=>log('OBS reader could not start'));
    reader.on('exit',code=>log('OBS reader exited: '+code));
    reader.stdout.on('data',chunk=>log('OBS: '+chunk.toString().trim()));
  });
  const reactions={
    follow:{color:[150,0,255]},subscription:{color:[255,175,15]},
    gift:{effect:16},cheer:{color:[0,225,255]},tip:{color:[0,255,80]},raid:{effect:32}
  };
  let pollingAlert=false;
  setInterval(async()=>{
    if(pollingAlert||!control.snapshot.available||control.busy)return;
    pollingAlert=true;
    try{
      const result=await control.nextAlert(reactions);
      if(result)log('Alert completed: '+result);
    }
    catch(e){if(!(e instanceof Cancelled)&&control.problem!==e.message){control.problem=e.message;log(e.message);render();}}
    finally{pollingAlert=false;}
  },150).unref();
}
