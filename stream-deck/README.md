# Stream Deck controls

Uses Stream Deck's built-in **System → Open** action and small local helper
apps. No additional Stream Deck plugin or HTTP listener is required. Buttons
send POST requests to the existing localhost API; Website actions are only
used to open documentation. Icons and labels are static, not live status.

## Prerequisites

- Install the local companion beta and Python API from this checkout.
- Close the original MelkLED app before using these API-controlled lights.
- Save the intended screen/window profile in the companion. For OBS NDI,
  keep its windowed source projector open and use that window in the profile.
- Start the LED API, refresh sources, and explicitly enable **Allow sync API
  control for this session** in the companion. This resets after relaunch unless you explicitly enable Remember API control approval.

## Install helper apps

Run from the checkout, replacing the example name with your saved profile:

```sh
.venv/bin/python scripts/stream-deck-controls.py install --profile 'NDI wallbars' --dashboard
```

This creates apps in `~/Library/Application Support/MelkLED/Stream Deck/`.
They refer to this checkout and its `.venv`; regenerate them after moving the
checkout or changing the profile name. No personal path or profile ID is
embedded in repository files. Existing unrelated apps are never replaced.

## Button layout

The configured **MELK Lights** profile uses these keys (positions count from 1):

| Row, column | Label | Built-in action / target |
|---|---|---|
| 1, 1 | NDI Sync | Open → `Start Sync.app` in the helper folder |
| 1, 2 | Stop Sync | Open → `Stop Sync.app` |
| 1, 3 | Lights Off | Open → `Lights Off.app` |
| 1, 5 | Sync Status | Open → `Sync Status.app` |
| 2, 1 | Open MELK | Open → `~/Applications/Melk Visual Sync.app` |
| 2, 2 | Start API | Open → `~/Library/Application Support/MelkLED/Start LED API.app` |
| 2, 3 | API Docs | Website → `http://127.0.0.1:8765/docs` |
| 4, 9 | Home | Switch Profile → Home, page 1 |

A shortcut to MELK Lights is on Home at row 1, column 5. Other existing keys
were retained. Use the SVG backgrounds in `icons/` for manual recreation.

Start resolves the saved profile by name each time. A completed Start means
the companion accepted the run; later capture or controller errors remain
visible in the companion and Sync Status. Successful Start/Stop/Off helper
apps exit quietly; errors show a dialog. Sync Status always shows a dialog.
Stop waits for updates to stop, leaving the last colour. Lights Off waits for
sync's submitted writes, then sends Off to all configured physical lights.
It reports controller failures and retains the enabled API session so another
deliberate Start is possible. The companion's own Turn all lights off button
continues to disable its API session. Independent API clients can still send
later commands. No helper takes ownership of Bluetooth or screen capture.

## Verify on the device

1. Open MELK, Start API, refresh sources, and enable session API control.
2. Press NDI Sync with the saved OBS projector open; confirm both wallbars
   follow the intended video. Check Sync Status.
3. Press Stop Sync; confirm updates stop and lights retain their colour.
4. Start again, then press Lights Off, including during profile loading.
   Confirm lights remain off; check status is stopped and API control remains
   available. A later deliberate NDI Sync should start normally.
5. Disable API control and try a control key; expect clear unavailable guidance
   without starting capture or bypassing the companion for Off.

Offline tests cover the command relay and helper request/acknowledgement
handling. Physical key presses and visible LED behaviour require this check.

## Expanded dashboard

`--dashboard` also generates helper apps for every currently saved profile and
these live controls: brightness 25/50/75/100%, dimming on/off, Average/Dominant,
saturation 100/150/200/300%, smoothing 30/70%, crop 0/2/5%, and Refresh Sources.
A private `controls.json` manifest records their paths in the helper folder;
regenerate after renaming or adding profiles. Stop before selecting a different
profile or refreshing sources. Live presets do not overwrite saved profiles;
starting a profile restores its saved settings. With dimming enabled, brightness
is a ceiling rather than a constant light level.

**Setup MELK.app** starts the API and opens the installed companion's setup URL.
After a one-time explicit Remember API control approval choice, Setup restores
control without opening the settings UI. It never starts a profile or grants
approval itself. The setting is off by default; disabling it revokes remembered
approval and disconnects current control. OS permissions still require macOS's
normal approval. UI Lights Off and Stop API disable the current session; a later
deliberate Setup restores previously remembered approval.

The right-side toolbar is restored from Toolbar Template: Streaming, PC OBS,
Lights and Home, with Audio beside it. The Audio page retains the template's
audio controls and has a Workspace key back to the MELK page. The MELK page
keeps the startup/profile/service buttons and Dimming On/Off, Average and
Dominant keys; brightness, saturation, smoothing and crop preset keys have
been replaced by four dials.

## Dials

Use four **Action Trigger** encoder actions, from left to right. Each uses
System Open children: rotate_left opens `Dial <name> Down.app`, rotate_right
opens `Dial <name> Up.app`, and press opens `Dial <name> Value.app`.

| Dial | Per clockwise step | Range |
|---|---|---|
| Brightness | +5 percentage points | 0–100% |
| Saturation | +10 percentage points | 0–300% |
| Smoothing | +5 percentage points | 0–95% |
| Crop | +1 percentage point per edge | 0–30% |

Counterclockwise decreases; pressing displays the last published live value.
The built-in adapter shows operation icons rather than a live numeric value. With dimming on,
brightness sets a ceiling. These values apply live and do not change saved
profiles; starting a profile restores its saved values.

Relative steps are queued through POST `/sync/adjust` and applied to actual
native settings, avoiding stale heartbeat read/modify/write races. Fast turns
are batched while preserving direction reversals at limits. Repeated delivery
is deduplicated by command ID. Stop, Off and bridge disconnect discard queued
turns; other profile/settings commands discard unsent dial input. No dial
command starts capture or directly writes to Bluetooth.

Installed dial helpers use system curl/plutil directly, with no runtime access
to the checkout required. Turn helpers briefly stay open to handle repeated launch/reopen events,
then exit. Errors go to `~/Library/Logs/MelkLED/dials.log` to avoid a dialog per
tick; pressing a dial while control is unavailable gives Setup guidance.

Stop API uses Stop API Safely.app to ask the companion to stop/drain sync before
launching shutdown. It confirms connection refusal, and never falls back to
killing a server while capture could be updating lights.
