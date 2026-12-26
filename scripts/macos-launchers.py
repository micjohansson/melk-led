#!/usr/bin/env python3
"""Build and run local macOS launcher apps; uses only the Python standard library."""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import plistlib
import shlex
import signal
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
API_URL = "http://127.0.0.1:8765"
APPS = {"start": "Start LED API", "stop": "Stop LED API", "scan": "Scan LED Controllers"}


def api_running() -> bool:
    try:
        with urllib.request.urlopen(f"{API_URL}/openapi.json", timeout=2) as response:
            return json.load(response).get("info", {}).get("title") == "melk-led"
    except (OSError, ValueError, urllib.error.URLError):
        return False


def api_processes() -> list[int]:
    """Find only bundled API processes launched from this checkout."""
    rows = subprocess.check_output(["/bin/ps", "-axo", "pid=,command="], text=True)
    bootstrap = str(ROOT / "scripts/_bundle_bootstrap.py")
    entry = str(ROOT / "scripts/api-server.py")
    result = []
    for row in rows.splitlines():
        parts = row.strip().split(None, 1)
        if len(parts) != 2:
            continue
        pid, command = parts
        if (bootstrap in command and command.endswith(entry)
                and "/Contents/MacOS/Python " in command
                and not command.startswith("/usr/bin/open ")):
            result.append(int(pid))
    return result


def stop() -> None:
    pids = api_processes()
    for pid in pids:
        try:
            os.kill(pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
    print("Sent stop request to LED API." if pids else "No API from this checkout is running.")


def run(action: str, background: bool = False) -> int:
    if action == "stop":
        stop()
        return 0
    if action == "start" and api_running():
        subprocess.run(["/usr/bin/pkill", "-TERM", "-x", "MelkLED"], check=False)
        print(f"LED API is already running at {API_URL}.")
        if not background:
            subprocess.run(["/usr/bin/open", f"{API_URL}/docs"], check=True)
        return 0
    if action == "start":
        listener = subprocess.run(
            ["/usr/sbin/lsof", "-nP", "-iTCP:8765", "-sTCP:LISTEN"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        if listener.returncode == 0:
            raise RuntimeError("Port 8765 is occupied by another service; no server started.")
    elif api_running() or api_processes():
        raise RuntimeError("Stop LED API before scanning: it may hold the lights' connections.")
    if not (ROOT / ".venv/bin/python").is_file():
        raise RuntimeError("Create .venv and install .[api,dev] first; see README.md.")
    subprocess.run(["/usr/bin/pkill", "-TERM", "-x", "MelkLED"], check=False)
    log_dir = Path.home() / "Library/Logs/MelkLED"
    log_dir.mkdir(parents=True, exist_ok=True)
    log = log_dir / f"{action}.log"
    log.write_text("")
    env = dict(os.environ, MELK_LOG=str(log))
    target = str(ROOT / "scripts/api-server.py") if action == "start" else "scan"
    print(f"Log: {log}", flush=True)
    if action == "start":
        print(f"Starting {API_URL}. Use Stop LED API to stop the server.", flush=True)
    if background and action == "start":
        subprocess.run(["/bin/bash", str(ROOT / "scripts/lights-bundle"), target],
                       env=dict(env, MELK_BACKGROUND="1"), stdout=subprocess.DEVNULL, check=True)
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            if api_running():
                print(f"LED API is ready at {API_URL}.")
                return 0
            time.sleep(.25)
        raise RuntimeError(f"API startup was not confirmed. Check {log}; it may still finish starting.")
    tail = subprocess.Popen(["/usr/bin/tail", "-n", "+1", "-F", str(log)])
    try:
        return subprocess.call(
            ["/bin/bash", str(ROOT / "scripts/lights-bundle"), target],
            env=env, stdout=subprocess.DEVNULL,
        )
    finally:
        tail.terminate()
        tail.wait()
        if action == "scan":
            # Also show the complete result if the scanner exited before tail refreshed.
            print(log.read_text())


def build(destination: Path, actions=None, replace=False) -> None:
    python = ROOT / ".venv/bin/python"
    if not python.is_file():
        raise RuntimeError("Create .venv before building launchers; see README.md.")
    destination = destination.expanduser().resolve()
    destination.mkdir(parents=True, exist_ok=True)
    for action in (actions if actions is not None else APPS):
        title = APPS[action]
        app = destination / f"{title}.app"
        if app.exists():
            if not replace:
                raise RuntimeError(f"{app} already exists; use --replace to update matching launchers.")
            info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
            if info.get("CFBundleIdentifier") != f"local.melkled.launcher.{action}":
                raise RuntimeError(f"Refusing to replace an unrelated app: {app}")
        with tempfile.TemporaryDirectory(prefix=".api-launcher-", dir=destination) as temporary:
            stage = Path(temporary) / app.name
            build_app(stage, action, title, python)
            old = Path(temporary) / "Previous.app"
            if app.exists():
                app.rename(old)
            try:
                stage.rename(app)
            except OSError:
                if old.exists():
                    old.rename(app)
                raise
        print(f"Built {app}")


def build_app(app: Path, action: str, title: str, python: Path) -> None:
    # Only scanning needs visible console output. API helpers show errors
    # directly and leave service logs on disk instead of opening Terminal.
    source = ('set launcherPath to (POSIX path of (path to me)) & '
              '"Contents/Resources/launcher.command"\n'
              'do shell script "/usr/bin/open -a Terminal " & quoted form of launcherPath\n')
    if action != "scan":
        source = ('set launcherPath to (POSIX path of (path to me)) & '
                  '"Contents/Resources/launcher.command"\ntry\n'
                  'do shell script "/bin/bash " & quoted form of launcherPath\n'
                  'on error errorText\ndisplay dialog errorText buttons {"OK"} '
                  'default button 1 with title "MELK LED API" with icon caution\nend try\n')
    subprocess.run(["/usr/bin/osacompile", "-o", str(app)], input=source, text=True, check=True)
    resources = app / "Contents/Resources"
    command = resources / "launcher.command"
    command.write_text("#!/bin/bash\nset -e\nexport PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin\nexec " + shlex.join(
        [str(python), str(Path(__file__).resolve()), action] + (["--background"] if action != "scan" else [])) + "\n")
    command.chmod(0o755)
    # Keep the standard AppleScript app icon; no compiled app is required.
    plist = app / "Contents/Info.plist"
    data = plistlib.loads(plist.read_bytes())
    data["CFBundleIdentifier"] = f"local.melkled.launcher.{action}"
    data["CFBundleName"] = title
    plist.write_bytes(plistlib.dumps(data))
    subprocess.run(["/usr/bin/codesign", "--force", "--deep", "--sign", "-", str(app)], check=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], check=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=[*APPS, "build"])
    parser.add_argument("--output", type=Path, default=ROOT / "dist/LED Launchers")
    parser.add_argument("--background", action="store_true", help="Start without Terminal, a live log tail or opening docs")
    parser.add_argument("--api-only", action="store_true", help="Build only Start/Stop API apps")
    parser.add_argument("--replace", action="store_true", help="Replace only apps with matching launcher bundle IDs")
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("These launchers require macOS.")
    try:
        if args.action == "build":
            build(args.output, actions=("start", "stop") if args.api_only else None, replace=args.replace)
            return 0
        return run(args.action, background=args.background)
    except (OSError, RuntimeError, subprocess.SubprocessError) as err:
        print(f"error: {err}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("\nUse Stop LED API to stop the bundled server.")
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
