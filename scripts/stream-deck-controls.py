#!/usr/bin/env python3
"""Local Stream Deck controls using the existing POST-based sync API."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import plistlib
import shlex
import subprocess
import tempfile
import time
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
BASE_URL = "http://127.0.0.1:8765"
APPS = {"start": "Start Sync", "stop": "Stop Sync", "off": "Lights Off", "status": "Sync Status"}


class ControlError(RuntimeError):
    pass


class API:
    def request(self, path, body=None):
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(BASE_URL + path, data=data,
            headers={"Content-Type": "application/json"}, method="POST" if data is not None else "GET")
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


def control(api, action, profile=None, *, clock=time.monotonic, sleep=time.sleep):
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
    else:
        command = api.request('/sync/lights-off' if action == 'off' else '/sync/stop', {})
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
    return "Profile start accepted. Check the companion for capture or controller errors."


def applescript_string(value):
    return '"' + value.replace('\\', '\\\\').replace('"', '\\"') + '"'


def install(destination, profile):
    destination = destination.expanduser().resolve()
    destination.mkdir(parents=True, exist_ok=True)
    python = ROOT / '.venv/bin/python'
    if not python.is_file():
        raise ControlError("Set up the checkout's Python environment first.")
    for action, title in APPS.items():
        bundle_id = 'local.melkled.streamdeck.' + action
        target = destination / (title + '.app')
        if target.exists():
            previous = plistlib.loads((target / 'Contents/Info.plist').read_bytes())
            if previous.get('CFBundleIdentifier') != bundle_id:
                raise ControlError(f"Refusing to replace an unrelated app: {target}")
        command = [str(python), str(Path(__file__).resolve()), action]
        if action == 'start':
            command += ['--profile', profile]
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=[*APPS, 'install'])
    parser.add_argument('--profile', help='Saved sync profile name (required for start/install)')
    parser.add_argument('--output', type=Path, default=Path.home() / 'Library/Application Support/MelkLED/Stream Deck')
    args = parser.parse_args()
    if args.action in ('start', 'install') and not args.profile:
        parser.error('--profile is required for start/install')
    try:
        if args.action == 'install':
            install(args.output, args.profile)
        else:
            print(control(API(), args.action, args.profile))
    except (KeyError, TypeError, AttributeError):
        parser.exit(1, "The LED API returned an unexpected response. Check API and companion versions.\n")
    except (ControlError, OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == '__main__':
    main()
