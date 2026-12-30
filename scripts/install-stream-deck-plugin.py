#!/usr/bin/env python3
"""Build/install the local MELK Stream Deck plugin; never change OS permissions."""
import argparse
from datetime import datetime
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import urllib.request
import zipfile

ROOT=Path(__file__).resolve().parents[1]
UUID='com.melkled.controls'
KEYS={
 **{'slot'+str(i):'Profile slot '+str(i) for i in range(1,25)},
 'prev':'Previous profiles','next':'Next profiles','reload':'Refresh profiles','save':'Save new profile','current':'Loaded profile',
 'connect':'Connect app and API','profile1':'Load profile 1','profile2':'Load profile 2','profile3':'Load profile 3',
 'output':'Lights / Preview output','start':'Start selected sync','stop':'Stop updates','off':'All lights off',
 'power':'Light power toggle','dimming':'Dimming toggle','sampling':'Sampling mode toggle','status':'Status',
 'refresh':'Refresh sources','open':'Open companion','docs':'API docs','stopapi':'Stop API',
 **{'color-'+k:k.title()+' colour' for k in ['warm','white','red','orange','amber','yellow','green','cyan','blue','purple','pink']},
 **{'effect-'+k:k.title()+' effect' for k in ['rainbow','wave','breathing','fade','jump','scroll','color']},
 **{'shot-'+k:k.title()+' one-shot' for k in ['amber','blue','pulse','rainbow']},
}
DIALS={'brightness':'Sync brightness','saturation':'Sync saturation','smoothing':'Sync smoothing','crop':'Sync crop',
       'lightbrightness':'Light brightness','hue':'Colour hue','speed':'Effect speed'}

def build():
    source=ROOT/'stream-deck/plugin'
    actions=[]
    for key,name in KEYS.items():
        actions.append({'UUID':UUID+'.'+key,'Name':name,'Icon':'imgs/action','Controllers':['Keypad'],
                        'DisableAutomaticStates':True,'States':[{'Image':'imgs/action','ShowTitle':False}]})
    for key,name in DIALS.items():
        actions.append({'UUID':UUID+'.'+key,'Name':name,'Icon':'imgs/action','Controllers':['Encoder'],
                        'Encoder':{'layout':'$B1','TriggerDescription':{'Rotate':'Adjust','Push':'Show status','Touch':'Show status'}},
                        'States':[{'Image':'imgs/action','ShowTitle':True}]})
    manifest={'$schema':'https://schemas.elgato.com/streamdeck/plugins/manifest.json','Name':'MELK Lights',
              'Version':'0.2.0.0','Author':'melk-led contributors','UUID':UUID,
              'Description':'Local MELK light controls and visual sync with live dial feedback.',
              'Category':'MELK Lights','CategoryIcon':'imgs/action','Icon':'imgs/plugin','CodePath':'bin/plugin.js',
              'SDKVersion':3,'Software':{'MinimumVersion':'7.1'},'OS':[{'Platform':'mac','MinimumVersion':'14'}],
              'Nodejs':{'Version':'24'},'Actions':actions}
    (source/'manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
    # PNG is the plugin/category artwork; key artwork and runtime feedback use SVG.
    with tempfile.TemporaryDirectory(prefix='melk-plugin-icon-') as temp:
        subprocess.run(['/usr/bin/qlmanage','-t','-s','256','-o',temp,str(source/'imgs/action.svg')],
                       stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,check=True)
        shutil.copyfile(Path(temp)/'action.svg.png',source/'imgs/plugin.png')
    return source

def configure(support):
    target=support/'stream-deck-dashboard.json'
    if target.exists():
        json.loads(target.read_text()) # Preserve unreadable configuration rather than replacing it.
        return
    with urllib.request.urlopen('http://127.0.0.1:8765/sync/profiles',timeout=5) as response:
        profiles=json.load(response)
    display=next((p for p in profiles if p['source']['kind']=='display'),None)
    ndi=next((p for p in profiles if p['source'].get('application')=='com.obsproject.obs-studio'),None)
    other=next((p for p in profiles if p not in [display,ndi]),None)
    selected=[]
    for profile,label in [(display,'SCREEN'),(ndi,'NDI'),(other,None)]:
        selected.append({'id':profile['id'],'name':profile['name'],'label':label or profile['name'][:12]} if profile else {})
    temporary=target.with_suffix('.tmp');temporary.write_text(json.dumps({'profiles':selected},indent=2)+'\n');temporary.replace(target)

def install(source):
    home=Path.home();support=home/'Library/Application Support/MelkLED';support.mkdir(parents=True,exist_ok=True)
    configure(support)
    plugins=home/'Library/Application Support/com.elgato.StreamDeck/Plugins'
    plugins.mkdir(parents=True,exist_ok=True);target=plugins/(UUID+'.sdPlugin')
    if target.exists():
        info=json.loads((target/'manifest.json').read_text())
        if info.get('UUID')!=UUID:raise RuntimeError('Refusing to replace an unrelated plugin.')
        backups=support/'Backups';backups.mkdir(exist_ok=True)
        shutil.make_archive(str(backups/('Stream-Deck-Plugin-'+datetime.now().strftime('%Y%m%dT%H%M%S%f'))),'zip',target)
    with tempfile.TemporaryDirectory(prefix='.melk-plugin-',dir=plugins) as temp:
        stage=Path(temp)/target.name;shutil.copytree(source,stage,ignore=shutil.ignore_patterns('tests'))
        shutil.copyfile(ROOT/'scripts/obs-follower.py',stage/'bin/obs-follower.py')
        previous=Path(temp)/'Previous.sdPlugin'
        if target.exists():target.rename(previous)
        try:stage.rename(target)
        except OSError:
            if previous.exists():previous.rename(target)
            raise
    print('Installed local plugin:',target)

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--install',action='store_true');args=parser.parse_args()
    try:
        source=build()
        if args.install:install(source)
        else:print('Built plugin:',source)
    except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as error:
        parser.exit(1,str(error)+'\n')
