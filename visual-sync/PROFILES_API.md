# Profiles and sync API control

Profiles and sync control use the existing **http://127.0.0.1:8765** LED API.
The capture app does not open another listening port. The Python API stores
profiles and relays commands; ScreenCaptureKit and screen permission remain
in the native companion. Bluetooth remains in the Python API.

## Set up a profile

1. Restart the updated LED API and open the rebuilt Melk Visual Sync app.
2. Refresh sources and connect the API. Select a source and assign lights.
3. Choose brightness/dimming, smoothing, crop, and **Send colours to lights**.
   That Preview/Lights choice is saved in the profile.
4. Enter a profile name and click **Save new**. **Load** applies a selected
   profile without starting it. **Start profile** loads and starts it.
5. Stop before **Update selected** or **Delete**. Updating replaces the
   selected profile with the current setup; it does not apply a profile first.
   Live setting changes are not automatically saved back into profiles.

Profiles are owned by the API and saved atomically in:

```text
~/Library/Application Support/MelkLED/sync-profiles.json
```

An unreadable/corrupt file returns an error and is not overwritten. The file
contains source/window names and light assignments, but no screenshot data.
Keep it local. `MELK_SYNC_PROFILES` can override its path for testing. Names
must be unique ignoring case; at most 100 profiles are supported.

## Enable API control

First refresh sources in the companion and grant Screen Recording access.
Then enable **Allow sync API control for this session**. Keep the companion
open. Approval is session-only by default. Optionally enable **Remember API control
approval** to persist explicit approval on this Mac. Local API clients can
read source/window names and start saved capture profiles, including light
output if saved that way. Like the existing light endpoints, this localhost
API has no user authentication: do not expose it publicly.

The app polls for commands and publishes status every 0.5 seconds. Its session
expires after eight seconds without a heartbeat. Commands expire after 20
seconds without acknowledgement (180 seconds for Lights Off, which waits for
controller writes); no old commands are replayed on reconnect.
Only one capture-app session is supported. The session token prevents stale
instances from acknowledging new commands; it is not an authentication system
against other local processes. Run one API worker/process.

With remembered approval, the companion refreshes sources and enables control on launch,
and reconnects after API outages without starting a profile. The Deck Setup helper
starts the API and opens `melkvisualsync://setup`; that URL only restores previously
remembered approval and cannot grant it or start capture. Turning the remembered setting
off revokes it and disables current control. Without remembered approval, enable API
control again after a restart or disconnection.
Disabling API control cancels pending remote profile loading, but a local sync
run may continue. API control being unavailable does not imply the app or
lights are off. API control never grants screen permission or launches the app.

## Endpoints

| Method | Path | Purpose |
|---|---|---|
| GET | `/sync/profiles` | List complete profiles, including IDs |
| POST | `/sync/profiles` | Create a profile (returns 201) |
| GET | `/sync/profiles/{id}` | Read a profile |
| PUT | `/sync/profiles/{id}` | Replace it; do not include `id` in the body |
| DELETE | `/sync/profiles/{id}` | Delete an inactive profile |
| GET | `/sync/sources` | Last published source list and availability |
| POST | `/sync/refresh-sources` | Ask the idle app to refresh that list |
| GET | `/sync/status` | Availability, app state, and pending command ID |
| POST | `/sync/start` | Start the saved profile; body `{"profile_id":"…"}` |
| POST | `/sync/load` | Load a profile without starting; same body |
| POST | `/sync/start-current` | Start the current loaded setup, preserving live/output values |
| POST | `/sync/toggle-output` | Toggle Lights/Preview while idle |
| POST | `/sync/toggle-dimming` | Atomically toggle brightness following |
| POST | `/sync/toggle-sampling` | Atomically switch Average/Dominant |
| POST | `/sync/stop` | Stop capture/updates; leaves last light state |
| POST | `/sync/lights-off` | Stop/drain sync, then turn all configured lights off |
| PATCH | `/sync/settings` | Change live brightness/dimming/smoothing/crop |
| POST | `/sync/adjust` | Queue relative dial input: `{"field":"brightness","steps":1}` |
| GET | `/sync/commands/{id}` | Check completion/failure of an accepted command |

Interactive API docs are at `/docs`. Profile CRUD works while the companion
is closed. Control endpoints return 503 if no opted-in companion is connected.
Start while the app is busy or submitting a second pending command returns
409. Stop and Lights Off can supersede a pending command. Editing/deleting an active or
pending-start profile returns 409. Invalid fields/ranges return 422.

Control endpoints return **202** with a command `id`, not proof that capture
and hardware are already running. Poll `/sync/commands/{id}` for `completed`,
`failed`, `superseded` or `expired` and inspect `/sync/status`. A completed Start
means the app scheduled its run; connection/capture can still fail afterward.
A completed Stop means cancellation was requested; wait for `running: false`
and `stopping: false`. An expired/unacknowledged command may have begun before
the connection was lost; check status after reconnecting. Command history is
in memory (last 50 commands) and resets with API restart.

Status contains a nested `status` object with `phase` (`idle`, `loading_profile`,
`starting`, `previewing`, `running`, `paused`, `stopping`, `turning_off`, `stopping_api`, `error`), `profile_id`,
`source_id`, message/error, actual live settings and update counters. Availability
and status are heartbeat snapshots, not optical/hardware acknowledgements.

During temporary capture loss, `phase` is `paused`, `running` remains true, and
the update rate is zero. Lights hold their last output while the companion
retries the original source once per second until it recovers or Stop is used.
This also applies to capture preflight, before any light setup has been sent.
Settings patches still apply; profile/source/assignment changes require Stop.
Retries never select a different window by title. A closed/reopened window with
a new ID requires Stop and an explicit profile restart. Screen Recording denial,
user-stopped capture, unrecognised capture errors and API/BLE failures stop the run.

The native beta's **Turn all lights off** action disables the bridge session,
cancels profile loading, stops/drains sync's submitted request and sends Off to
each configured physical controller once. The current session stays disabled afterward.
Enable it explicitly, or use Deck Setup if you previously remembered approval. Other
light clients remain independent and may issue later commands.

The API's **POST `/sync/lights-off`** uses the same stop/drain/off operation,
but retains the explicitly enabled bridge session for subsequent deliberate
Stream Deck Starts. It supersedes pending profile work and acknowledges only
after the Off operation finishes, reporting partial controller failures.
An unavailable bridge returns 503; clients must not fall back to raw light
commands while capture could still be running. See [Stream Deck setup](../stream-deck/README.md).

The beta's **Stop LED API** button stops/drains sync and disables this bridge
session before invoking the local checkout-scoped stop launcher. Lights retain
their last state. All API clients lose access while the server is stopped;
restart the API and enable control again when needed, or use Deck Setup with remembered approval. The app checks
that the endpoint is unreachable before reporting shutdown; HTTP errors or
timeouts alone are not treated as a successful stop.

Example commands, after obtaining IDs from the list endpoints:

```bash
curl http://127.0.0.1:8765/sync/profiles
curl http://127.0.0.1:8765/sync/status
curl -X POST http://127.0.0.1:8765/sync/start \
  -H 'Content-Type: application/json' -d '{"profile_id":"PROFILE_UUID"}'
curl -X PATCH http://127.0.0.1:8765/sync/settings \
  -H 'Content-Type: application/json' -d '{"brightness":30,"follow_brightness":true}'
curl -X POST http://127.0.0.1:8765/sync/stop
```

Settings ranges: integer brightness 0–100, smoothing 0–0.95, crop_inset 0–0.3, and
follow_brightness boolean. `sampling_mode` is `average` (default) or `dominant`;
`saturation` is a multiplier from 0 to 3 (default 1, unchanged colour). Both
apply live. For example:

```bash
curl -X PATCH http://127.0.0.1:8765/sync/settings \
  -H 'Content-Type: application/json' \
  -d '{"sampling_mode":"dominant","saturation":1.8}'
```

Older profiles without these fields retain Average mode and 100% saturation.
Patches affect the current app settings, not the
saved profile. Source and assignment changes require stopping and loading
another profile. There is no automatic profile switching or alert arbitration.

## Source matching and profile JSON

Use source references returned by `/sync/sources` rather than guessing them.
Window profiles store application identity, exact title and original window
ID. The app first matches the original ID with the same owner/title; if it
has changed, only one unique owner/title match is accepted. Missing or ambiguous
windows fail without selecting another app. Title changes need rebinding:
select the intended source in the UI and update the profile. Display profiles
require the recorded macOS display ID and description; changes in resolution,
display order or connection may require rebinding. There is no cross-machine
stable source identifier guarantee.

Example create/update body (replace the source with a real returned reference):

```json
{
  "name": "Movie wallbars",
  "source": {
    "kind": "window", "identifier": "window:123", "title": "Movie",
    "application": "com.example.Player"
  },
  "settings": {
    "brightness": 20, "follow_brightness": true,
    "smoothing": 0.65, "crop_inset": 0.05
  },
  "left_targets": [{"kind":"device","name":"wallbar_left"}],
  "right_targets": [{"kind":"device","name":"wallbar_right"}],
  "send_to_lights": false
}
```

## Manual acceptance checks

- Save a preview profile, restart both processes, and load it; values should
  persist while API control remains off until explicitly enabled.
- Save a light-output profile only after verifying its assignments. Start it
  via API and check status/command IDs, live settings patches, then Stop.
- Close/reopen the saved window with the same title; a unique match should
  resolve. Missing/renamed/ambiguous sources should report failure without
  changing lights.
- Start while already running, submit overlapping commands, and stop during
  profile loading; no late start or duplicate run should occur.
- Disable API control or quit the app; control should become unavailable.
  Restart the API and confirm old commands do not reappear.
- Bad profile/settings requests and duplicate names should be rejected. Keep
  a backup if deliberately testing a corrupt real profile file; automated
  storage tests use temporary files and never alter personal profiles.

Dial fields are brightness, saturation, smoothing and crop_inset; each request
accepts -20 to 20 integer steps. Step sizes are 5, 0.1, 0.05 and 0.01 respectively.
Acceptance returns 202/queued, not confirmation of application. The bridge
batches input and deduplicates deliveries. Stop/Off/disconnect discard input;
new profile/settings commands discard unsent turns. Failed/expired batches
discard later queued turns. The native app clamps values and applies reversals
in order. Dial traffic cannot start capture.

The native Stream Deck plugin separates Load, Lights/Preview and Start. Load
and changing output are idle-only API operations; the plugin first requests
Stop and waits for stopped status. Retried native toggles and current-start
commands use applied-command IDs so a lost acknowledgement cannot toggle twice
or restart a stopped run. Manual light controls coordinate through the same
bridge before using the existing light endpoints; no second listener or BLE
owner is introduced. See the Stream Deck guide for effect restoration rules.

Build 9 adds `POST /sync/save-current` to create a timestamped profile from the companion’s live configuration. Check the returned command ID for completion. Saving leaves capture and the loaded profile unchanged.
