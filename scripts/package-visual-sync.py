#!/usr/bin/env python3
"""Build a signed local beta archive, optionally installing it for this user."""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shlex
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BUNDLE_ID = "local.melkled.visualsync"
APP_NAME = "Melk Visual Sync.app"


def run(*args):
    subprocess.run([str(a) for a in args], check=True)


def metadata(app):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != BUNDLE_ID:
        raise RuntimeError("This is not a Melk Visual Sync app bundle; nothing was replaced.")
    return info


def write_local_launcher(support, checkout):
    """Keep checkout paths on this Mac, outside the signed app and release ZIP."""
    support.mkdir(parents=True, exist_ok=True)
    python = checkout / ".venv/bin/python"
    helper = checkout / "scripts/macos-launchers.py"
    if not python.is_file() or not helper.is_file():
        raise RuntimeError("The local checkout needs .venv and its LED API launcher before installation.")
    run(python, helper, "build", "--output", support, "--api-only", "--replace")
    for action, title in [("start", "Start"), ("stop", "Stop")]:
        script = ("#!/bin/bash\nset -e\n"
                  "export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin\nexec "
                  + shlex.join([str(python), str(helper), action]) + "\n")
        descriptor, temporary = tempfile.mkstemp(prefix=".api-launcher-", dir=support)
        try:
            with os.fdopen(descriptor, "w") as handle:
                handle.write(script)
            os.chmod(temporary, 0o700)
            os.replace(temporary, support / f"{title} LED API.command")
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)


def install(app, applications, support):
    metadata(app)
    destination = applications / APP_NAME
    if destination.exists():
        metadata(destination)  # Never replace an unrelated app.
    write_local_launcher(support, ROOT)
    applications.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".melk-install-", dir=applications) as temporary:
        staging = Path(temporary) / APP_NAME
        run("/usr/bin/ditto", app, staging)
        run("/usr/bin/codesign", "--verify", "--deep", "--strict", staging)
        old = Path(temporary) / "Previous.app"
        if destination.exists():
            backups = support / "Backups"
            backups.mkdir(parents=True, exist_ok=True)
            stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
            run("/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent",
                destination, backups / f"Melk-Visual-Sync-{stamp}.zip")
            destination.rename(old)
        try:
            staging.rename(destination)
        except OSError:
            if old.exists():
                old.rename(destination)
            raise
    run("/usr/bin/open", "-n", destination)
    return destination


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--install", action="store_true", help="Install in ~/Applications and open")
    args = parser.parse_args()
    run("/bin/bash", ROOT / "script/build_and_run.sh", "--build-only")
    app = ROOT / "dist" / APP_NAME
    info = metadata(app)
    architecture = subprocess.check_output(
        ["/usr/bin/lipo", "-archs", str(app / "Contents/MacOS/MelkVisualSync")], text=True).strip().replace(" ", "-")
    version = info["CFBundleShortVersionString"] + "-" + info["MelkReleaseLabel"].lower().replace(" ", ".")
    archive = ROOT / "dist" / f"Melk-Visual-Sync-{version}-{architecture}.zip"
    # Stage only the app and public guide; never local configuration or profiles.
    with tempfile.TemporaryDirectory(prefix="melk-beta-") as temporary:
        stage = Path(temporary) / f"Melk Visual Sync {version}"
        stage.mkdir()
        run("/usr/bin/ditto", app, stage / APP_NAME)
        (stage / "Read Me.txt").write_text((ROOT / "visual-sync/BETA.md").read_text())
        run("/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", stage, archive)
    manifest = {"version": version, "build": info["CFBundleVersion"], "architecture": architecture,
                "minimum_macos": info["LSMinimumSystemVersion"], "bundle_id": BUNDLE_ID,
                "sha256": hashlib.sha256(archive.read_bytes()).hexdigest(),
                "distribution": "local beta; requires existing LED API setup; not notarized"}
    archive.with_suffix(".json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"Beta archive: {archive}")
    if args.install:
        home = Path.home()
        destination = install(app, home / "Applications", home / "Library/Application Support/MelkLED")
        print(f"Installed and opened: {destination}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        raise SystemExit(f"Beta packaging failed: {error}")
