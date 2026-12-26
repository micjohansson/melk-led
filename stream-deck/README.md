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

The expanded layout keeps the original keys. Setup is row 1 column 4; Stop API
is row 2 column 4, other saved profiles occupy row 1 columns 6 onward, and Refresh
Sources is row 2 column 7. Row 3 holds brightness, dimming and crop; row 4 holds
sampling, saturation and smoothing. Home remains at the bottom right. Labels
and backgrounds are static; settings apply live but are not shown on the keys.

Stop API uses Stop API Safely.app to ask the companion to stop/drain sync before
launching shutdown. It confirms connection refusal, and never falls back to
killing a server while capture could be updating lights.
