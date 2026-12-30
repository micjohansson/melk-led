# Stream Deck dashboard

The local **MELK Lights** plugin supplies live named dial bars and stateful keys.
It talks only to the existing localhost LED API and uses the visual-sync
companion for capture control. It never opens a BLE connection or receives
screen images. Requires Stream Deck 7.1+, its bundled Node 24, macOS 14+, and
companion beta build 9 or later. This is a local development plugin, not a
Marketplace release or a standalone light driver.

## Everyday sync

1. Press **1 Connect**. READY means the API and opted-in companion are connected.
   Setup uses the existing local helper and previously remembered approval.
   Nothing starts capturing merely because you connected.
2. Press **2 Load Profile** and choose a saved profile from the grid. Use **Back Sync** to check output or **3 Start** on the picker to use the saved output. Loading stops/drains the previous run, loads
   that profile and waits for confirmation. NDI needs its OBS source projector
   open. Profile keys highlight the loaded profile.
3. Check **Send colour**: **TO LIGHTS** sends the sampled colours to the saved
   light assignments; **PREVIEW ONLY** leaves lights untouched. Tap to switch.
   Changing output stops a running capture; it does not restart automatically.
4. Press **3 Start**. In Lights mode this powers on the assigned controllers and
   begins sync. Stop leaves the last colour. **All lights Off** cancels updates
   and powers down all configured controllers.

Profile loading restores saved brightness, dimming, sampling, smoothing, crop
and output values. Live edits do not overwrite the saved profile.

## Profiles

The picker shows 24 profiles at a time, most recently saved first. Previous
and Next switch batches. The list refreshes automatically or on Refresh.
**Save As New** copies the companion’s current source, light assignments,
output and settings into a timestamped profile. Rename it in the companion.
Saving leaves the original profile and current run alone. Select the copy
to load it. The green tile indicates the loaded profile.

## Pages

| Page | Purpose |
|---|---|
| Sync | Connect, load a profile, select output, Start/Stop, one Dimming toggle and Sampling toggle |
| Profiles | Browse, load, refresh or save a new copy |
| Lights | Power switch, RGB/static colour swatches, brightness, hue and effect-speed dials |
| Effects | Continuing controller animations and a separate Stop Effect key |
| One-shots | Amber/blue flashes, a soft pulse and a short rainbow burst, then restoration |
| Tools | Refresh sources, open companion, API docs and Stop API |

The obsolete Audio button/page is removed. The standard pinned right-side
Streaming / PC OBS / Lights / Home toolbar remains unchanged. Internal page
navigation is separate from that profile toolbar. The layout is specified in
[`layout.json`](layout.json); it contains no personal profile IDs or paths.

## Dials and toggles

Sync dials, from left to right:

| Dial | Per tick | Range |
|---|---|---|
| Brightness / Max brightness | 5 percentage points | 0–100% |
| Saturation | 10 percentage points | 0–300% |
| Smoothing | 5 percentage points | 0–95% |
| Crop per edge | 1 percentage point | 0–30% |

Names, values and progress bars update from published companion settings.
Dimming is one button showing ON/OFF. When on, brightness is a ceiling and
black requests zero brightness. Native toggles apply atomically and deduplicate
retried acknowledgements. Pressing/tapping a dial toggles details on the Status
key rather than opening an app dialog.

Lights, Effects and One-shots share manual dials: brightness, hue (5 degrees per
tick) and effect speed. Hue has a colour swatch and degree readout. Inactive
speed is a preset for the next effect. Changes while off set the next manual
look without powering lights on. Pending manual changes use a dimmer bar until
requests settle. Selecting a static colour/effect takes over from sync after
stopping/draining it. Controls target all configured lights.

## Effects and one-shots

Continuing effects run in controller firmware until another look or Off. Use
**Stop Effect** to return to the last manual static colour. **Stop Sync/Pulse**
stops host updates; it cannot stop an animation already running in firmware.

One-shots restore the last known manual look, or resume the unchanged sync run
using its current settings. Choose a static look or Power first if no manual
look is known. Temporary effects honour the existing brightness ceiling. During sync, they target
only that profile’s assigned lights; manual effects target all configured lights.
Stop cancels future steps/restoration and leaves the last output; All Off
cancels then powers down. A changed source or unavailable companion cancels
restoration. Other independent API/Bluetooth clients remain outside the
plugin's coordinator and may change lighting independently.

Every manual request waits for the preceding submitted write to settle. Newer
intents supersede queued work; Stop/Off take priority over delayed restoration.
No helper aborts a submitted BLE request and then sends follow-up frames as if
it had completed. Timings are approximate, not optical latency measurements.

The controllers are write-only. Manual state and bars represent the plugin's
requested/last-commanded look, not hardware readback. Choosing a new colour or
effect establishes a known manual look after another client has been used.

## Local installation and development

Install the companion/API first, then:

```sh
.venv/bin/python scripts/install-stream-deck-plugin.py --install
```

This builds and stages `com.melkled.controls.sdPlugin` in the user's Stream Deck
Plugins directory. It checks existing bundle identity and backs up matching
previous versions. Restart Stream Deck to load/update it. Apply `layout.json`
with the Stream Deck MCP, or place the plugin's named actions manually.
Existing profiles are selected in a private local mapping under:

```text
~/Library/Application Support/MelkLED/stream-deck-dashboard.json
```

The initial mapping uses the saved display, OBS and other profile; it is not
embedded in plugin release files. The plugin's manual look and log are also in
Application Support. An unreadable look file is preserved rather than replaced.
Remembered capture approval stays in native app preferences and defaults off.
No URL can grant it or begin a capture without an explicit Start command.

Tests use Node's built-in runner, without npm dependencies or hardware:

```sh
node --test stream-deck/plugin/tests/*.test.mjs
```

The earlier `scripts/stream-deck-controls.py` launcher apps remain available for
compatibility/troubleshooting. Dials and daily keys now use the native plugin;
there is no app launch per dial tick.

## Before merge

- Confirm the Connect → Load → Output → Start flow, including Preview and Lights.
- Turn all sync dials and verify named values/bars and the single Dimming toggle.
- On Lights, test power, static swatches, brightness and hue; confirm sync stops
  before manual takeover.
- Test continuing effects, speed, and Stop Effect.
- Test a one-shot returning to a manual look, and a one-shot returning to sync.
- Stop/Off during a pulse and rapid dial changes; no delayed relighting.
- Check navigation, Tools Stop API, then Connect again. Reopening the companion
  with remembered approval must restore control without starting capture.

## Experimental local alert playback

The Mac runs the broadcast overlay and lighting coordinator. The gameplay PC
only sends NDI. Playback is disabled by default. For local development with
the updated API and plugin installed, set `alertsEnabled` to true in the
private dashboard JSON and restart Stream Deck. Select a manual colour on
the Deck or start a saved Lights profile. With the service on loopback, test
a three-second follow cue using the local API docs or this example.

```sh
curl -X POST http://127.0.0.1:8765/alerts/play -H 'Content-Type: application/json' \
  -d '{"id":"a1307a81-2a45-4be8-857c-71fd622d2e35","event":"follow","duration_ms":3000}'
```

Supply a unique UUID per playback. The API ignores duplicate IDs for 60 seconds.
The plugin polls /alerts/take and uses the remaining time. The latest pending
cue replaces older ones. A running reaction finishes before another begins.
Expired cues are discarded. Follow, subscription, cheer and tip use purple,
gold, cyan and green. Gift uses rainbow and raid uses wave. Manual reactions
target all configured lights. Preview, Off and unknown manual state skip cues.

### StreamElements AlertBox playback via OBS

The Base follower template uses the video playback hook in `follower-probe.js`.
OBS blocked direct loopback fetches. Its browser source logs the fixed marker
at error level, so this particular log entry is expected during playback.
When alertsEnabled is true, Stream Deck starts the installed reader using
/usr/bin/python3 and forwards new markers automatically. Restart Stream Deck
after changing this setting. Avoid running a second forwarding process.
For diagnostics, run `.venv/bin/python scripts/obs-follower.py` without
arguments to observe playback without forwarding from that process. The reader expects a source named Browser, the default macOS
OBS log directory. The original follower cue lasts 10 seconds. It skips old entries at launch and
rotation. Logging can change across OBS releases. A hidden source may still
play video. Skipping an animation does not end the timer early.

In each additional AlertBox alert, enable custom CSS, open the editor and
append [alert-probe.js](alert-probe.js) once at the end of the default JS
that defines videoSrc, videoEl and imgEl. Keep the existing media setup.
Set the event constant to SUBSCRIPTION (including resubs), GIFT (single
and community gift variations), CHEER, TIP or RAID. A variation using the
regular subscription template will also use its gold reaction. Never put
viewer names, amounts or messages in the marker.

The V2 marker uses the widget duration in seconds, capped at 15 seconds.
The reader ignores malformed durations and repeats of the same event within
one second. Emulate each event with OBS offline and check the reader output
for the matching event and duration. Check both the graphic and the lights,
then verify that the previous look or Visual Sync returns.
