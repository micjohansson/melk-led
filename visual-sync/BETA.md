# Melk Visual Sync 0.2.0 — Beta 1

This local beta requires macOS 14+, a configured melk-led checkout and its
Python API environment. It is certificate-signed but not notarized or a
self-contained public installer. Keep the checkout and Python environment in
place. Do not launch the original MelkLED Bluetooth app alongside the API.

## Install on the development Mac

From the configured checkout:

    .venv/bin/python scripts/package-visual-sync.py --install

The installer builds and verifies the signed app, creates a versioned ZIP and
checksum manifest under dist, installs the app in ~/Applications, and opens it.
Updates back up the previous installed app under
~/Library/Application Support/MelkLED/Backups. Profiles and controller settings
are preserved. The ZIP contains only the signed companion and this guide;
it does not include Python, personal profiles, signing keys or local paths.

The installer writes a local Start LED API.command file in Application Support
which points to this checkout. Reinstall after moving the checkout. Changing the
certificate or bundle identifier may require granting Screen Recording again.

## Everyday use

1. Open Melk Visual Sync from ~/Applications or Spotlight.
2. Click Start LED API if needed. This opens the existing API launcher in
   Terminal; Bluetooth permission belongs to that launch path. Click Check API
   after the server starts. API control remains an explicit per-session opt-in.
3. Refresh capture sources when ready, grant Screen Recording if requested,
   then load or start a saved profile. Nothing captures automatically at launch.
4. Stop sync leaves the lights at their last colour. Turn all lights off stops
   pending profile loading and sync, disables this session's sync API control
   to discard queued remote starts, waits for a submitted light request to
   settle, then powers off every configured physical controller once. Other
   independent API clients can still issue commands afterward.
5. Keep the API running for other commands; the companion does not own the API
   server's lifetime. Stop LED API with the existing launcher when finished.

For NDI video, keep OBS and its source projector open. Fullscreen/Spaces changes
may pause capture; the same window resumes automatically when available. Stop
prevents resuming. A closed/reopened projector needs an explicit profile start.

## Updates and beta checks

Install updates with the same command. Keep the signing certificate consistent
so Screen Recording permission can persist. Start with a preview after updating,
then check saved profiles, NDI output, fullscreen recovery and Turn all lights off.
If off reports a controller failure, reachable controllers are still attempted;
verify the physical lights and reconnect missing controllers before retrying.

This beta sends commands through localhost and keeps screenshots in memory.
The local API has no user authentication; keep it bound to localhost. There is
no direct NDI reception, alert override/resume, music sync, automatic API/BLE
reconnection, or automatic updater in this release.
