export class Cancelled extends Error {}
const clone = value => JSON.parse(JSON.stringify(value));
export const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
export const clamp = (n, low, high) => Math.min(high, Math.max(low, n));
export function rgb(hue) {
  const h = ((hue % 360) + 360) % 360 / 60;
  const x = Math.round(255 * (1 - Math.abs(h % 2 - 1)));
  return [[255,x,0],[x,255,0],[0,255,x],[0,x,255],[x,0,255],[255,0,x]][Math.floor(h)];
}
export class API {
  async call(path, body, method) {
    const response = await fetch('http://127.0.0.1:8765' + path, {
      method: method || (body === undefined ? 'GET' : 'POST'),
      headers: body === undefined ? {} : {'Content-Type':'application/json'},
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(path.startsWith('/lights/') ? 120000 : 7000)
    });
    const result = await response.json();
    if (!response.ok) throw new Error(String(result.detail || `LED API ${response.status}`).slice(0,350));
    return result;
  }
}
export const defaultLook = () => ({known:false,power:null,mode:'color',color:[255,155,65],hue:30,brightness:70,effect:16,speed:60});
export function safeLook(input={}) {
  if(!input||typeof input!=='object')input={};
  const look=defaultLook();
  for(const [key,max]of [['hue',359],['brightness',100],['effect',255],['speed',100]])
    if(Number.isFinite(input[key]))look[key]=Math.round(clamp(input[key],0,max));
  if(Array.isArray(input.color)&&input.color.length===3&&input.color.every(v=>Number.isInteger(v)&&v>=0&&v<=255))look.color=input.color;
  if(typeof input.power==='boolean')look.power=input.power;
  if(input.mode==='effect')look.mode='effect';
  look.known=input.known===true;
  return look;
}
export function profileTargets(profile,config) {
  const result=[],seen=new Set();
  for(const target of [...(profile.left_targets||[]),...(profile.right_targets||[])]) {
    const aliases=target.kind==='group'?config.groups[target.name]:[target.name];
    if(!Array.isArray(aliases))throw new Error('Saved light group is unavailable.');
    for(const alias of aliases){
      const address=config.devices[alias];if(!address)throw new Error('Saved light alias is unavailable.');
      const key=address.toLowerCase();if(!seen.has(key)){seen.add(key);result.push(alias);}
    }
  }
  if(!result.length)throw new Error('This profile has no light assignments.');
  return result;
}

export class Control {
  constructor(api, {change=()=>{}, save=()=>{}, setup=async()=>{}, stopService=async()=>{}, wait=sleep, look}={}) {
    this.api=api; this.change=change; this.save=save; this.setup=setup; this.stopService=stopService; this.wait=wait;
    this.look=safeLook(look); this.snapshot={available:false,status:{}};
    this.generation=0; this.tail=Promise.resolve(); this.busy=false; this.message='Press 1 Connect'; this.problem='';
    this.manualOwner=false;
  }
  check(g) { if (g!==this.generation) throw new Cancelled(); }
  update(snapshot) {
    if (this.snapshot.available && !snapshot.available) { this.generation++; this.busy=false; }
    this.snapshot=snapshot;
    if(snapshot.status.running&&snapshot.status.send_to_lights)this.manualOwner=false;
    this.change();
  }
  run(label, fn) {
    const g=++this.generation, previous=this.tail;
    this.busy=true; this.problem=''; this.message=label; this.change();
    const operation=(async()=>{
      await previous;
      this.check(g);
      try { const result=await fn(g); this.check(g); return result; }
      catch(error) { if (!(error instanceof Cancelled) && g===this.generation) { this.problem=error.message; throw error; } }
      finally { if (g===this.generation) { this.busy=false; this.change(); } }
    })();
    this.tail=operation.catch(()=>{});
    return operation;
  }
  async command(path, body, g) {
    this.check(g);
    const command=await this.api.call(path,body || {});
    const start=Date.now(), deadline=path.includes('lights-off')?185000:30000;
    while (Date.now()-start<deadline) {
      this.check(g);
      const result=await this.api.call('/sync/commands/'+encodeURIComponent(command.id));
      if (result.state==='completed') return;
      if (result.state==='superseded') throw new Cancelled();
      if (['failed','expired'].includes(result.state)) throw new Error(result.error || 'Command was not confirmed');
      await this.wait(80);
    }
    throw new Error('Command completion is uncertain; inspect status before retrying.');
  }
  async status(g) {
    const snapshot=await this.api.call('/sync/status'); this.check(g);
    if (!snapshot.available) throw new Error('Press 1 Connect to enable sync control.');
    return snapshot;
  }
  async quiet(g) {
    const deadline=Date.now()+90000;
    while(Date.now()<deadline) {
      const s=await this.status(g);
      if (!['running','stopping','loading'].some(k=>s.status[k])) return s;
      await this.wait(100);
    }
    throw new Error('Still stopping; no manual light command was sent.');
  }
  async stopNative(g) {
    await this.status(g);
    await this.command('/sync/stop',{},g);
    return this.quiet(g);
  }
  connect() { return this.run('Connecting…',async g=>{ await this.setup(); this.check(g); this.message='Connected · load a profile'; }); }
  load(profileId) { return this.run('Loading profile…',async g=>{
    await this.stopNative(g);
    await this.command('/sync/load',{profile_id:profileId},g);
    for(let n=0;n<80;n++) {
      const snapshot=await this.status(g);
      if(snapshot.status.profile_id===profileId&&!snapshot.status.loading){this.update(snapshot);this.message='Profile loaded · check Output, then Start';return;}
      await this.wait(100);
    }
    throw new Error('The loaded profile was not confirmed in status.');
  }); }
  start() { return this.run('Starting sync…',async g=>{
    if(!this.snapshot.status.profile_id)throw new Error('Use 2 Load to select a profile before Start.');
    this.manualOwner=false;await this.command('/sync/start-current',{},g); this.message='Sync start accepted';
  }); }
  toggle(kind) { return this.run('Updating…',async g=>{
    if(kind==='output')await this.stopNative(g);
    await this.command('/sync/toggle-'+kind,{},g); this.message='Updated';
  }); }
  stop() { return this.run('Stopping updates…',async g=>{ await this.stopNative(g); this.message='Stopped · lights hold their last colour'; }); }
  off() { return this.run('Turning lights off…',async g=>{
    await this.command('/sync/lights-off',{},g); await this.quiet(g);
    this.manualOwner=false;this.look.power=false; this.look.known=true; this.save(this.look); this.message='Lights off';
  }); }
  async write(path,body,g,targets=['all']) {
    for(const target of targets){
    // Checking before every request also respects Off/Stop in the companion.
    const s=await this.status(g);
    if (s.status.running || s.status.loading || s.status.stopping) throw new Error('Another capture operation took control; manual writes stopped.');
    this.check(g);
    // Never abort an accepted BLE request. A newer intent waits for it to settle.
    await this.api.call('/lights/'+path,{target,...body});
    this.check(g);
    }
  }
  async applyLook(look,g,targets=['all']) {
    if (!look.power) { await this.write('off',{},g,targets); return; }
    await this.write('on',{},g,targets);
    if (look.mode==='effect') {
      await this.write('effect',{effect:look.effect},g,targets);
      await this.write('effect-speed',{percent:look.speed},g,targets);
    } else {
      await this.write('color',{r:look.color[0],g:look.color[1],b:look.color[2]},g,targets);
    }
    await this.write('brightness',{percent:look.brightness},g,targets);
  }
  manual(change) {
    const desired={...this.look,...change,known:true};
    return this.run('Applying light look…',async g=>{
      const state=await this.status(g),owned=this.manualOwner&&this.look.known&&!state.status.running&&!state.status.loading&&!state.status.stopping;
      if(state.status.running||state.status.stopping||state.status.loading||state.pending_command)await this.stopNative(g);
      const previous=clone(this.look);
      this.manualOwner=false;
      this.look.known=false;
      if(owned&&previous.power&&desired.power&&previous.mode===desired.mode&&
         (desired.mode!=='effect'||previous.effect===desired.effect)) {
        if(desired.mode==='color'&&String(previous.color)!==String(desired.color))
          await this.write('color',{r:desired.color[0],g:desired.color[1],b:desired.color[2]},g);
        if(previous.brightness!==desired.brightness)await this.write('brightness',{percent:desired.brightness},g);
        if(desired.mode==='effect'&&previous.speed!==desired.speed)await this.write('effect-speed',{percent:desired.speed},g);
      } else await this.applyLook(desired,g);
      this.manualOwner=true;this.look=desired; this.save(this.look); this.message=desired.power?'Manual lighting':'Lights off';
    });
  }
  power() {
    const syncing=this.snapshot.status.running && this.snapshot.status.send_to_lights;
    return syncing || this.look.power ? this.off() : this.manual({power:true});
  }
  color(color,hue) { return this.manual({power:true,mode:'color',color,hue}); }
  effect(effect) { return this.manual({power:true,mode:'effect',effect}); }
  async delay(ms,g) {
    for(let n=0;n<ms;n+=50) { this.check(g); await this.wait(Math.min(50,ms-n)); }
    this.check(g);
  }
  async nextAlert(reactions) {
    const generation=this.generation;
    const cue=await this.api.call('/alerts/take',{});
    if(!cue || generation!==this.generation || this.busy)return;
    const s=this.snapshot.status;
    if(!this.snapshot.available || s.loading || s.stopping || this.snapshot.pending_command)return;
    if(s.running ? !s.send_to_lights || !s.profile_id : !this.manualOwner || !this.look.power)return;
    const reaction=reactions[cue.event];
    if(!reaction)return;
    return this.pulse('alert',{...reaction,end:Date.now()+cue.remaining_ms});
  }
  pulse(kind,alert) { return this.run('One-shot effect…',async g=>{
    const before=await this.status(g), previous=clone(this.look);
    const resume=Boolean(before.status.running && before.status.send_to_lights);
    if(alert && (before.status.running ? !resume : !this.manualOwner || !previous.power))return;
    if (!resume && !previous.known) throw new Error('Choose a static look or use Power once before one-shot effects.');
    let targets=['all'];
    if(resume){
      if(!before.status.profile_id)throw new Error('Load a saved profile before one-shots during sync.');
      const profile=await this.api.call('/sync/profiles/'+encodeURIComponent(before.status.profile_id));
      const config=await this.api.call('/devices');this.check(g);
      targets=profileTargets(profile,config);
    }
    if(alert && Date.now()>=alert.end)return;
    await this.stopNative(g);
    this.manualOwner=false;
    const cap=resume?before.status.settings.brightness:previous.brightness;
    const temporary={...previous,known:true,power:true,mode:'color',color:kind==='blue'?[30,90,255]:[255,145,30],brightness:Math.min(70,cap)};
    if(kind==='rainbow') { temporary.mode='effect'; temporary.effect=16; }
    this.look.known=false;
    if(alert) {
      if(alert.color)temporary.color=alert.color;
      if(alert.effect!==undefined){temporary.mode='effect';temporary.effect=alert.effect;}
    }
    await this.applyLook(temporary,g,targets); this.look=temporary; this.change();
    if(kind==='pulse') {
      for(const scale of [.35,.7,1,.7,.35]) {
        await this.write('brightness',{percent:Math.round(temporary.brightness*scale)},g,targets);
        await this.delay(200,g);
      }
    } else await this.delay(alert?Math.max(0,alert.end-Date.now()):kind==='rainbow'?2000:700,g);
    const current=await this.status(g);
    if(current.status.source_id!==before.status.source_id || current.status.profile_id!==before.status.profile_id)
      throw new Error('Source changed during the effect; automatic restoration was cancelled.');
    if (resume) {
      await this.command('/sync/start-current',{},g); this.look=previous; this.message='Sync resumed';
    } else {
      await this.applyLook(previous,g); this.look=previous;this.manualOwner=true; this.message='Previous manual look restored';
    }
    this.save(this.look);
    if(alert)return targets.join(', ')+' / '+this.message;
  }); }
}
