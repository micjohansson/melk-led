#!/usr/bin/env python3
"""Local Stream Deck controls using the existing POST-based sync API."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import shlex
import socket
import subprocess
import tempfile
import time
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
BASE_URL = "http://127.0.0.1:8765"
APPS = {"start": "Start Sync", "stop": "Stop Sync", "off": "Lights Off", "status": "Sync Status"}
PRESETS = {
    'brightness-25': ('Brightness 25', {'brightness': 25}),
    'brightness-50': ('Brightness 50', {'brightness': 50}),
    'brightness-75': ('Brightness 75', {'brightness': 75}),
    'brightness-100': ('Brightness 100', {'brightness': 100}),
    'dimming-on': ('Dimming On', {'follow_brightness': True}),
    'dimming-off': ('Dimming Off', {'follow_brightness': False}),
    'average': ('Average Colour', {'sampling_mode': 'average'}),
    'dominant': ('Dominant Colour', {'sampling_mode': 'dominant'}),
    'saturation-100': ('Saturation 100', {'saturation': 1}),
    'saturation-150': ('Saturation 150', {'saturation': 1.5}),
    'saturation-200': ('Saturation 200', {'saturation': 2}),
    'saturation-300': ('Saturation 300', {'saturation': 3}),
    'smoothing-low': ('Smoothing Low', {'smoothing': .3}),
    'smoothing-high': ('Smoothing High', {'smoothing': .7}),
    'crop-none': ('Crop None', {'crop_inset': 0}),
    'crop-2': ('Crop 2 Percent', {'crop_inset': .02}),
    'crop-5': ('Crop 5 Percent', {'crop_inset': .05}),
}


class ControlError(RuntimeError):
    pass


class API:
    def request(self, path, body=None, *, method=None):
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(BASE_URL + path, data=data,
            headers={"Content-Type": "application/json"}, method=method or ("POST" if data is not None else "GET"))
        try:
            with urllib.request.urlopen(request, timeout=5) as response:
                return json.load(response)
        except urllib.error.HTTPError as error:
            try:
                detail = json.loads(error.read()).get("detail", str(error))
            except (ValueError, AttributeError):
                detail = str(error)
            raise ControlError(f"LED API: {str(detail)[:400]}") from error
        except (OSError, ValueError) as error:
            raise ControlError("Could not reach the LED API or read its response. Open Melk Visual Sync and start the LED API.") from error


def control(api, action, profile=None, *, preset=None, clock=time.monotonic, sleep=time.sleep):
    if action == "status":
        snapshot = api.request('/sync/status')
        if not snapshot.get('available'):
            return "Sync API control is unavailable. Open Melk Visual Sync, refresh sources and enable API control for this session."
        status = snapshot.get('status', {})
        return f"{status.get('phase', 'unknown')}: {status.get('message', '')}"
    if action == "start":
        profiles = api.request('/sync/profiles')
        matches = [p for p in profiles if p['name'].casefold() == (profile or '').casefold()]
        if len(matches) != 1:
            raise ControlError("Saved profile not found or ambiguous. Check its name in Melk Visual Sync.")
        command = api.request('/sync/start', {'profile_id': matches[0]['id']})
    elif action == 'settings':
        if preset not in PRESETS:
            raise ControlError('Choose a supported settings preset.')
        command = api.request('/sync/settings', PRESETS[preset][1], method='PATCH')
    elif action == 'refresh':
        command = api.request('/sync/refresh-sources', {})
    elif action in ('stop', 'off'):
        command = api.request('/sync/lights-off' if action == 'off' else '/sync/stop', {})
    else:
        raise ControlError('Unknown control action.')
    deadline = clock() + (185 if action == 'off' else 25)
    while clock() < deadline:
        result = api.request('/sync/commands/' + command['id'])
        state = result.get('state')
        if state == 'completed':
            break
        if state == 'superseded':
            return "Command replaced by a newer Stop/Off request."
        if state in ('failed', 'expired'):
            raise ControlError(str(result.get('error') or f"Command {state}; inspect sync status.")[:500])
        sleep(.25)
    else:
        raise ControlError("No completion was confirmed. Check sync status; a submitted command may still finish.")
    if action in ('stop', 'off'):
        deadline = clock() + 75
        while clock() < deadline:
            snapshot = api.request('/sync/status')
            status = snapshot.get('status', {})
            if not snapshot.get('available'):
                raise ControlError("Capture app disconnected before its stopped state could be checked.")
            if not any(status.get(k) for k in ('running', 'stopping', 'loading')):
                return "Off commands completed; sync stopped." if action == 'off' else "Sync stopped; lights keep their last colour."
            sleep(.25)
        raise ControlError("Still waiting for sync to stop. Inspect the companion before starting again.")
    if action == 'settings':
        return 'Live settings updated; saved profiles are unchanged.'
    if action == 'refresh':
        return 'Capture sources refreshed.'
    return "Profile start accepted. Check the companion for capture or controller errors."


def setup():
    subprocess.run([str(ROOT / '.venv/bin/python'), str(ROOT / 'scripts/macos-launchers.py'),
                    'start', '--background'], check=True)
    app = Path.home() / 'Applications/Melk Visual Sync.app'
    if not app.is_dir():
        raise ControlError('Install the local companion beta first.')
    subprocess.run(['/usr/bin/open', '-a', str(app), 'melkvisualsync://setup'], check=True)
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline:
        if API().request('/sync/status').get('available'):
            return 'Setup ready. Choose a profile on Stream Deck to start capture.'
        time.sleep(.5)
    raise ControlError('Setup opened the app and API, but control is not ready. Enable Remember API control approval in the companion and check Screen Recording access.')


def stop_service(*, clock=time.monotonic, sleep=time.sleep):
    app = Path.home() / 'Applications/Melk Visual Sync.app'
    if not app.is_dir():
        raise ControlError('Install the companion first; Stop API must drain sync before shutdown.')
    subprocess.run(['/usr/bin/open', '-a', str(app), 'melkvisualsync://stop-api'], check=True)
    deadline = clock() + 25
    while clock() < deadline:
        try:
            with socket.create_connection(('127.0.0.1', 8765), timeout=1):
                pass
        except ConnectionRefusedError:
            return 'LED API stopped; sync remains stopped.'
        except OSError:
            pass  # Timeouts and other network failures do not prove shutdown.
        sleep(.25)
    raise ControlError('Could not confirm API shutdown. Check the companion; no direct shutdown fallback was used.')


def applescript_string(value):
    return '"' + value.replace('\\', '\\\\').replace('"', '\\"') + '"'


def install(destination, profile, dashboard=False):
    destination = destination.expanduser().resolve()
    destination.mkdir(parents=True, exist_ok=True)
    python = ROOT / '.venv/bin/python'
    if not python.is_file():
        raise ControlError("Set up the checkout's Python environment first.")
    specs = [(action, title, action, ['--profile', profile] if action == 'start' else []) for action, title in APPS.items()]
    if dashboard:
        specs += [('setup', 'Setup MELK', 'setup', []), ('refresh', 'Refresh Sources', 'refresh', []),
                  ('stop-api', 'Stop API Safely', 'stop-api', [])]
        specs += [('settings.' + key, title, 'settings', ['--preset', key]) for key, (title, _) in PRESETS.items()]
        for saved in API().request('/sync/profiles'):
            if saved['name'].casefold() == profile.casefold():
                continue
            digest = hashlib.sha256(saved['name'].casefold().encode()).hexdigest()[:12]
            safe = ''.join(c if c.isalnum() or c in ' -_' else '_' for c in saved['name'])[:60]
            specs.append(('profile.' + digest, f'Sync - {safe} - {digest[:6]}', 'start', ['--profile', saved['name']]))
    manifest = []
    for key, title, action, arguments in specs:
        bundle_id = 'local.melkled.streamdeck.' + key
        target = destination / (title + '.app')
        if target.exists():
            previous = plistlib.loads((target / 'Contents/Info.plist').read_bytes())
            if previous.get('CFBundleIdentifier') != bundle_id:
                raise ControlError(f"Refusing to replace an unrelated app: {target}")
        command = [str(python), str(Path(__file__).resolve()), action, *arguments]
        success = ('display dialog resultText buttons {"OK"} default button 1 with title "MELK Lights"' if action == 'status' else '')
        source = f'''try
set resultText to do shell script {applescript_string(shlex.join(command))}
{success}
on error errorText number errorNumber
display dialog errorText buttons {{"OK"}} default button 1 with title "MELK Lights" with icon caution
end try
'''
        with tempfile.TemporaryDirectory(prefix='.melk-controls-', dir=destination) as temporary:
            stage = Path(temporary) / (title + '.app')
            subprocess.run(['/usr/bin/osacompile', '-o', str(stage)], input=source, text=True, check=True)
            path = stage / 'Contents/Info.plist'
            info = plistlib.loads(path.read_bytes())
            info.update(CFBundleIdentifier=bundle_id, CFBundleName=title)
            path.write_bytes(plistlib.dumps(info))
            subprocess.run(['/usr/bin/codesign', '--force', '--deep', '--sign', '-', str(stage)], check=True)
            subprocess.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(stage)], check=True)
            old = Path(temporary) / 'Previous.app'
            if target.exists():
                target.rename(old)
            try:
                stage.rename(target)
            except OSError:
                if old.exists():
                    old.rename(target)
                raise
        print(f"Installed {target}")
        manifest.append({'key': key, 'app': str(target), 'arguments': arguments})
    (destination / 'controls.json').write_text(json.dumps(manifest, indent=2) + '\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=[*APPS, 'install', 'setup', 'stop-api', 'refresh', 'settings'])
    parser.add_argument('--preset', choices=PRESETS)
    parser.add_argument('--dashboard', action='store_true', help='Install all saved profiles and live settings controls')
    parser.add_argument('--profile', help='Saved sync profile name (required for start/install)')
    parser.add_argument('--output', type=Path, default=Path.home() / 'Library/Application Support/MelkLED/Stream Deck')
    args = parser.parse_args()
    if args.action in ('start', 'install') and not args.profile:
        parser.error('--profile is required for start/install')
    if args.action == 'settings' and not args.preset:
        parser.error('--preset is required for settings')
    try:
        if args.action == 'install':
            install(args.output, args.profile, dashboard=args.dashboard)
        elif args.action == 'setup':
            print(setup())
        elif args.action == 'stop-api':
            print(stop_service())
        else:
            print(control(API(), args.action, args.profile, preset=args.preset))
    except (KeyError, TypeError, AttributeError):
        parser.exit(1, "The LED API returned an unexpected response. Check API and companion versions.\n")
    except (ControlError, OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == '__main__':
    main()
