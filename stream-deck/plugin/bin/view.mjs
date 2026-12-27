import {clamp,rgb} from './control.mjs';
const xml=s=>String(s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&apos;'}[c]));
export const uri=svg=>'data:image/svg+xml;base64,'+Buffer.from(svg).toString('base64');
export function tile(lines,color='#334155',badge='') {
  const channels=color.match(/[a-f0-9]{2}/gi)?.map(x=>parseInt(x,16))||[0,0,0];
  const ink=channels[0]*.299+channels[1]*.587+channels[2]*.114>160?'#091522':'white';
  return uri(`<svg xmlns="http://www.w3.org/2000/svg" width="144" height="144"><rect x="3" y="3" width="138" height="138" rx="18" fill="${color}"/><path d="M20 30h104" stroke="${ink}" stroke-opacity=".2" stroke-width="3"/>${lines.map((line,i)=>`<text x="72" y="${59+i*26}" text-anchor="middle" fill="${ink}" font-family="Arial" font-size="${line.length>=11?16:20}" font-weight="bold">${xml(line)}</text>`).join('')}<text x="72" y="130" text-anchor="middle" fill="${ink}" font-family="Arial" font-size="${badge.length>16?9:11}">${xml(badge)}</text></svg>`);
}
export const colors={
  warm:{label:'WARM WHITE',rgb:[255,170,85],hue:30},white:{label:'RGB WHITE',rgb:[255,255,255],hue:0},
  red:{label:'RED',rgb:[255,0,0],hue:0},orange:{label:'ORANGE',rgb:[255,85,0],hue:20},
  amber:{label:'AMBER',rgb:[255,160,20],hue:36},yellow:{label:'YELLOW',rgb:[255,255,0],hue:60},
  green:{label:'GREEN',rgb:[0,255,0],hue:120},cyan:{label:'CYAN',rgb:[0,255,255],hue:180},
  blue:{label:'BLUE',rgb:[0,65,255],hue:225},purple:{label:'PURPLE',rgb:[145,0,255],hue:274},pink:{label:'PINK',rgb:[255,0,155],hue:324}
};
export const effects={rainbow:{label:'RAINBOW',id:16},wave:{label:'WAVE',id:32},breathing:{label:'BREATHING',id:48},fade:{label:'RGB FADE',id:144},jump:{label:'RGB JUMP',id:128},scroll:{label:'BLUE SCROLL',id:207}};
export const dialDefinitions={
  brightness:{title:'Sync brightness',field:'brightness',max:100,step:5,unit:'%'},
  saturation:{title:'Saturation',field:'saturation',max:3,step:.1,unit:'%'},
  smoothing:{title:'Smoothing',field:'smoothing',max:.95,step:.05,unit:'%'},
  crop:{title:'Crop per edge',field:'crop_inset',max:.3,step:.01,unit:'%'},
  lightbrightness:{title:'Light brightness',field:'brightness',max:100,step:5,unit:'%'},
  hue:{title:'Colour hue',field:'hue',max:360,step:5,unit:'°'},
  speed:{title:'Effect speed',field:'speed',max:100,step:5,unit:'%'}
};
export function dialView(kind,control) {
  const d=dialDefinitions[kind], manual=['lightbrightness','hue','speed'].includes(kind);
  const live=manual?(control.previewLook||control.look):control.snapshot.status.settings;
  const value=live?.[d.field], ready=control.snapshot.available && Number.isFinite(value);
  const shown=kind==='saturation'||kind==='smoothing'||kind==='crop'?Math.round(value*100):Math.round(value);
  const pending=manual&&control.previewLook?.[d.field]!==undefined;
  const title=kind==='brightness'&&control.snapshot.status.settings?.follow_brightness?'Max brightness':kind==='speed'&&live?.mode!=='effect'?'Speed preset':d.title;
  const hueColor='#'+rgb(live?.hue||0).map(v=>v.toString(16).padStart(2,'0')).join('');
  const glyph=kind==='hue'?`<circle cx="24" cy="24" r="20" fill="${hueColor}" stroke="white" stroke-width="2"/>`:
    kind==='crop'?'<path d="M4 17V4h13M31 4h13v13M44 31v13H31M17 44H4V31" fill="none" stroke="white" stroke-width="4"/>':
    kind==='smoothing'?'<path d="M2 24C10 0 14 0 24 24s14 24 22 0" fill="none" stroke="white" stroke-width="4"/>':
    '<circle cx="24" cy="24" r="16" fill="none" stroke="white" stroke-width="4"/>';
  return {title,icon:uri(`<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48">${glyph}</svg>`),value:ready?`${shown}${d.unit}`:'Connect',indicator:{value:ready?clamp(value/d.max*100,0,100):0,opacity:ready?(pending?0.6:1):0.25}};
}
export function keyView(kind,c,profiles=[]) {
  const s=c.snapshot.status||{},ready=c.snapshot.available,gray='#334155';
  const page=c.page||0,pages=c.pages||1;
  if(kind==='save')return tile(['SAVE',Date.now()<c.savedUntil?'SAVED ✓':'AS NEW'],ready?'#047857':gray,'CURRENT SETUP');
  if(kind==='reload')return tile(['REFRESH',String(c.library?.length||0)+' SAVED'],'#0369a1');
  if(kind==='prev'||kind==='next')return tile([kind==='prev'?'‹ PREVIOUS':'NEXT ›',String(page+1)+' / '+pages],(kind==='prev'?page>0:page+1<pages)?'#075985':gray);
  if(kind==='current'||kind.startsWith('slot')){
    const current=kind==='current';
    const p=current?c.library?.find(x=>x.id===s.profile_id):c.library?.[page*24+Number(kind.slice(4))-1];
    if(!p)return current?tile(['NO','PROFILE'],gray):tile([],'#101722');
    const lines=p.name.startsWith('Deck ')?p.name.split(' ').slice(1):p.name.match(/.{1,10}/gu)?.slice(0,3)||[];
    return tile(lines,p.id===s.profile_id?'#047857':'#075985',p.id===s.profile_id?'LOADED':p.source.kind.toUpperCase());
  }
  if(kind==='connect')return tile(['1 CONNECT',ready?'READY':'APP + API'],ready?'#047857':gray);
  if(/^profile[123]$/.test(kind)){
    const p=profiles[Number(kind.at(-1))-1];
    return tile(['2 LOAD',p?.label||p?.name?.slice(0,12)||'NO PROFILE'],p&&s.profile_id===p.id?'#047857':'#075985');
  }
  if(kind==='output')return tile(['SEND COLOUR',s.send_to_lights?'TO LIGHTS':'PREVIEW ONLY'],ready?(s.send_to_lights?'#0369a1':'#a16207'):gray,s.running?'STOPS SYNC':'TAP TO SWITCH');
  if(kind==='start')return tile(['3 START',!s.profile_id?'LOAD PROFILE':s.send_to_lights?'SYNC LIGHTS':'PREVIEW'],ready&&s.profile_id&&!s.running?'#15803d':gray);
  if(kind==='stop')return tile(['STOP','SYNC / PULSE'],'#b45309','HOLD LAST COLOUR');
  if(kind==='off')return tile(['ALL LIGHTS','OFF'],'#b91c1c');
  if(kind==='power')return tile(['POWER',!ready?'CONNECT':s.running&&s.send_to_lights||c.look.power?'ON':c.look.power===null?'TURN ON':'OFF'],ready?'#0f766e':gray,'TAP TO SWITCH');
  if(kind==='dimming')return tile(['DIMMING',ready?(s.settings?.follow_brightness?'ON':'OFF'):'CONNECT'],ready&&s.settings?.follow_brightness?'#0369a1':gray,'DARK COLOURS');
  if(kind==='sampling')return tile(['SAMPLING',s.settings?.sampling_mode==='dominant'?'DOMINANT':'AVERAGE'],'#6d28d9','TAP TO SWITCH');
  if(kind==='status'){const problem=c.problem||s.error,detail=problem||(['starting','running','previewing','paused','error'].includes(s.phase)?s.message:c.message);return tile(c.statusDetail?detail.match(/.{1,15}/g)?.slice(0,3)||['STATUS']:[problem?'CHECK STATUS':'STATUS',c.busy?'WORKING':s.phase?.toUpperCase()||'OFFLINE'],problem?'#b91c1c':gray,'TAP FOR DETAILS');}
  if(kind.startsWith('color-')){const color=colors[kind.slice(6)];return tile([color.label],'#'+color.rgb.map(v=>v.toString(16).padStart(2,'0')).join(''),'STATIC COLOUR');}
  if(kind==='effect-color')return tile(['STOP','EFFECT'],'#075985','STATIC COLOUR');
  if(kind.startsWith('effect-'))return tile([effects[kind.slice(7)].label],'#6d28d9','CONTINUING EFFECT');
  if(kind.startsWith('shot-')){const known=c.look.known||(s.running&&s.send_to_lights);return tile([{'shot-amber':'AMBER FLASH','shot-blue':'BLUE FLASH','shot-pulse':'SOFT PULSE','shot-rainbow':'RAINBOW BURST'}[kind]],known?'#0f766e':gray,known?'RETURNS TO LOOK':'SET A LOOK FIRST');}
  return tile([{'refresh':'REFRESH','open':'OPEN APP','docs':'API DOCS','stopapi':'STOP API'}[kind]||kind.toUpperCase()],gray);
}
