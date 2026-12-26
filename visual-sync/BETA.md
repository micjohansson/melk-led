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

The installer writes local Start LED API.app and Stop LED API.app helpers
in Application Support pointing to this checkout, plus legacy .command files
for console troubleshooting. Reinstall after moving it. Changing the
certificate or bundle identifier may require granting Screen Recording again.

## Everyday use

1. Open Melk Visual Sync from ~/Applications or Spotlight.
2. Click Start LED API if needed. This launches the API in the background
   through the existing framework Python.app, without opening Terminal or a
   browser. Logs are in ~/Library/Logs/MelkLED/start.log. Click Check API
   after the server starts. API control defaults to an explicit per-session opt-in.
   API docs opens http://127.0.0.1:8765/docs in your default browser.
3. Refresh capture sources when ready, grant Screen Recording if requested,
   then load or start a saved profile. Nothing captures automatically at launch.
4. Stop sync leaves the lights at their last colour. Turn all lights off stops
   pending profile loading and sync, disables this session's sync API control
   to discard queued remote starts, waits for a submitted light request to
   settle, then powers off every configured physical controller once. Other
   independent API clients can still issue commands afterward.
5. Stop LED API stops sync and disables sync API control, waits for a submitted
   light request, then opens the checkout's background Stop helper. The app
   reports API stopped only after confirming the endpoint is unreachable. It
   leaves the lights at their last state; use Turn all lights off before
   stopping the API if you want them dark. Other API clients lose light control
   while the server is stopped. Start LED API and Check API restore service.
   Quitting the companion alone leaves the API running. The stop launcher only
   targets this checkout's server; it does not kill unrelated port listeners.

For NDI video, keep OBS and its source projector open. Fullscreen/Spaces changes
may pause capture; the same window resumes automatically when available. Stop
prevents resuming. A closed/reopened projector needs an explicit profile start.

## Updates and beta checks

Install updates with the same command. Keep the signing certificate consistent
so Screen Recording permission can persist. Start with a preview after updating,
then check saved profiles, NDI output, fullscreen recovery and Turn all lights off.
If off reports a controller failure, reachable controllers are still attempted;
verify the physical lights and reconnect missing controllers before retrying.

Before merging the beta changes, check:

- Open the installed ~/Applications app. Confirm Beta 1, build 3, your saved
  profiles are present, and capture/sync API control do not start automatically.
- With the API stopped, Check API should report unavailable. Start LED API,
  wait for startup, then Check API should report connected. API docs should
  open the interactive local documentation in your default browser.
- With sync active, click Stop LED API. Sync/API control should stop, API stopped
  should appear, and Check API should report unavailable. Lights should retain
  their last state. Repeat with the API already stopped, then start it again:
  Check API and API docs should work and profiles should still start normally.
- Start preview, then your NDI wallbars profile. Confirm Screen Recording still
  works without resetting its permission entry and both wallbars follow video.
- Switch fullscreen apps. Confirm pause/resume still works. Stop must keep it
  stopped when returning to the projector desktop.
- Start sync again and click Turn all lights off. Both wallbars should turn
  off, sync should stop, and the sync API control switch should be off. Returning
  to the projector or waiting should not relight them. Repeat while capture is
  paused, or while a profile is starting, allowing in-flight commands to finish.
- Quit/reopen the companion. Profiles should persist, nothing should start
  automatically, and a selected profile should still start normally. The API
  can remain running independently. Help → Beta guide should open this guide.

Optional: with one controller unavailable, Off should report the failure while
still attempting other configured lights. Restore the controller afterward.

This beta sends commands through localhost and keeps screenshots in memory.
The local API has no user authentication; keep it bound to localhost. There is
no direct NDI reception, alert override/resume, music sync, automatic API/BLE
reconnection, or automatic updater in this release.

## Stream Deck startup

Optionally enable **Remember API control approval** once in the companion.
Local apps can then start saved capture profiles whenever the companion is running.
Deck **Setup** starts the local API, opens the companion and restores that approval.
It does not start capture. Choose a saved-profile key to begin; press Stop before
choosing another profile. Revoking remembered approval disables the bridge.
Screen Recording permission remains controlled by macOS.

Build 8 adds the explicit Load / Lights-or-Preview / Start controls used by the
local MELK Stream Deck plugin. See stream-deck/README.md in the checkout for
live bars, normal light controls and one-shot acceptance tests.
