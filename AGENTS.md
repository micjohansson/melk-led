# melk-led — protocol & development notes

Native local control of **MELK-OA10** BLE LED controllers, replacing the
official mobile app. macOS-first, Bleak-based.

## Device identity

- Advertised name: `MELK-OA10` (family: `MELK-*`, `ELK-BLEDOM`, `LEDBLE`).
- Chipset family: **ELK-BLEDOM / Triones** clone controllers. Dozens of
  rebranded strips share this exact BLE protocol.
- Companion apps: "Magic Lantern" / "DuoCo Strip" / "LotusLantern" style apps.

The protocol below was NOT guessed — it is cross-validated against two
independent community implementations:

- `dave-code-ruiz/elkbledom` (`models.json` entry `MELK-OA10`, `elkbledom.py`)
- `dougppaz/python-bt-led-strip` (`MELKController`)

## BLE topology

| Item | Value |
|---|---|
| Write characteristic | `0000fff3-0000-1000-8000-00805f9b34fb` |
| Read/notify characteristic | `0000fff4-0000-1000-8000-00805f9b34fb` |
| Write mode | write **without** response |
| Notifications | present on `fff4` but unreliable; MELK is treated as write-only |

## Frame format

All commands are **9 bytes**: `7E <cmd...> EF`. Prefix `0x7E`, suffix `0xEF`.
**There is no checksum.** (The login handshake frames are the only 3-byte
exception.)

## Login handshake (mandatory)

MELK firmware silently drops the connection unless this is written
immediately after connecting, before any real command:

```
7E 07 83           # write, wait ~1s
7E 04 04           # write, wait ~1s
```

Implemented in `melk_led/device.py :: MelkDevice._login`.

## Command table (MELK-OA10)

| Function | Bytes | Params |
|---|---|---|
| Power on | `7E 04 04 F0 00 01 FF 00 EF` | — |
| Power off | `7E 04 04 00 00 00 FF 00 EF` | — |
| RGB colour | `7E 00 05 03 RR GG BB 00 EF` | R,G,B = 0–255 |
| Brightness | `7E 04 01 PP 01 FF FF 00 EF` | PP = 0–100 |
| White temp | `7E 06 05 02 WW CC FF 08 EF` | WW warm%, CC cold%, each 0-100 (see note) |
| Effect | `7E 05 03 II 06 FF FF 00 EF` | II = effect id |
| Effect speed | `7E 04 02 VV FF FF FF 00 EF` | VV = 0–100 |
| Query state | `7E 00 01 FA 00 00 00 00 EF` | (notify models only) |

Encoded in `melk_led/protocol.py`; pinned by `tests/test_protocol.py`.

White LEDs (verified on hardware 2026-10-22, all four strips):

| Function | Bytes | Notes |
|---|---|---|
| White LEDs on | `7E 07 05 01 64 FF 02 01 EF` | from elkbledom `models.json` "white" for MELK-OA10 |

- On its own it shows the dedicated white LEDs only (dim).
- A colour frame sent *afterwards* adds RGB on top while the white LEDs
  stay lit. White LEDs + RGB `FF FF FF` at brightness 100 is the strip's
  maximum output, far brighter than RGB white alone.
- The level byte (`64`) is ignored: 5, 30, 100 and 255 look the same.
- The brightness command dims white LEDs + RGB smoothly down to 5%.
- Sending it with level 0 does NOT turn them off. Only power off does, so
  leaving White mode needs an off/on before the next colour.
- The temperature frame (`7E 06 05 02 ...`) does not light the white LEDs,
  and driving both its channels at 100 or 255 is no brighter than RGB
  white. Brightness bytes above 100 (200, 255) are no brighter either.

## Effect / scene ids (`EFFECTS_MELK_Ox`)

`0` AutoPlay, `1` Magic_Back, `16` Rainbow_Cycle, `32` Color_Wave,
`48` Breathing, `64` Strobe, `128` Jump_RGB, `144` Fade_RGB, `207` Blue_Scroll.

## Project map

### macOS app (production target): `macos-app/`

SwiftUI + CoreBluetooth, macOS 14+, Observation (`@Observable`). No Python
dependency and no network surface. One device allows one BLE connection at a
time, so close the app (or turn off "Connect to lights at launch") before
driving the same strip from the CLI. History note: an HTTP server
(`127.0.0.1:8765`), Hermes NLU port, and a Claude Code "flash on approval"
hook existed briefly and were removed on 2026-07-10. The app was overhauled
into 2.0 on 2026-10-22 (menu bar extra, scenes as looks/sequences, coalescing
transport, auto-connect/reconnect, sleep timer, identify). Same day: White
mode switched to the white LEDs + RGB for maximum brightness (see above).

- `MelkLED/Protocol/MelkProtocol.swift`: Swift port of the wire protocol. Mirrors `melk_led/protocol.py` (including `whiteLEDs`).
- `MelkLED/Models/LightState.swift`: `RGB`, `LightState` (the app's record of what a strip shows), `LightCommand` (high-level command with a coalescing slot, plus `frames(...)`, which tracks a strip's white LEDs), `Outbox` (latest value wins per slot).
- `MelkLED/Models/Scenes.swift`: `LightScene`: a static look or a `ColorSequence` (fade/jump, loop). Starter set written on first launch; all editable. Migrates 1.x step-list scenes.
- `MelkLED/Models/Groups.swift`: `LightGroup` (name + member UUIDs).
- `MelkLED/Models/Persistence.swift`: JSON stores under `~/Library/Application Support/MelkLED/`: `devices.json` (id, name, last state, in sidebar order; reads the 1.x alias map), `groups.json`, `scenes.json`.
- `MelkLED/BLE/MelkDevice.swift`: per-light observable model plus transport state (peripheral, outbox, reconnect bookkeeping).
- `MelkLED/BLE/MelkController.swift`: the single CoreBluetooth owner: scan, connect with timeout, login, exponential-backoff reconnect, paced write pump, light/group/scene registry.
- `MelkLED/BLE/MelkController+Commands.swift`: what views call: target-set commands, identify (blink), sleep timer.
- `MelkLED/BLE/MelkController+Playback.swift`: scene playback; colour sequences run on one host-side task per target set.
- `MelkLED/Views/ControlPanel.swift`: the control panel for any set of lights (power, brightness, Colour/White/Effect, scenes).
- `MelkLED/Views/Controls.swift`: colour wheel, gradient slider, card, swatches.
- `MelkLED/Views/SceneViews.swift`: scene grid/tile and scene editor sheet.
- `MelkLED/Views/GroupEditorView.swift`: group editor sheet.
- `MelkLED/Views/DetailViews.swift`: light / group / all-lights adapters.
- `MelkLED/Views/MenuBarPanel.swift`: menu bar extra.
- `MelkLED/Views/SettingsView.swift`: Settings (`SettingsKey` lives here).
- `MelkLED/ContentView.swift`: root split view, sidebar, `Router` (selection, sheets, alerts), Bluetooth banner.
- `MelkLED/MelkLEDApp.swift`: app entry: window, menu bar extra, Settings, Lights menu.

App conventions:
- Views never loop over devices; they pass a target array to a
  `MelkController` command. Manual changes stop a colour sequence on those
  lights.
- Never write frames directly: go through `send` (updates state) or
  `transmit` (raw, state untouched, used for blinks and sleep fades). The
  outbox coalesces by slot, so don't add throttling in views.
- MELK is write-only; `LightState` is what the app last sent, persisted per
  light. The first lit command after each connect also pushes brightness.
- White mode = white LEDs on + an RGB tint (`RGB.whiteLEDTint`; neutral is
  full RGB white). Leaving it power-cycles the strip first; powering on
  re-sends the mode. Setting `useWhiteLEDs` (default on) switches back to
  the temperature frame.

### Python package (CLI / reference / automation) — `melk_led/`

- `melk_led/protocol.py` — pure wire protocol (byte builders, effect enum).
- `melk_led/device.py` — `MelkDevice`: Bleak connect/login/retry/write, `scan()`.
- `melk_led/manager.py` — `MelkManager`: multi-device pool, group fan-out.
- `melk_led/scenes.py` — built-in modes (movie/pet/gaming/…) + scene engine.
- `melk_led/config.py` — `~/.melk-led.toml` (aliases, groups, custom scenes).
- `[white_modes]` config maps device aliases to `rgb` (simulated white tint)
  or `temperature` (default). Manager-created devices apply this to all white
  operations, including scenes; preserve the default for untested controllers.
- `melk_led/nlu.py` — deterministic natural-language parser for Hermes.
- `melk_led/cli.py` — `lights ...` command.
- `melk_led/api.py` — FastAPI REST + `/hermes` endpoint.
- `scripts/selftest.py` — visible hardware protocol verification.
- `scripts/benchmark-api.py` — opt-in HTTP/write timing trials; plan-only by
  default, cannot measure visible LED latency. Do not equate timings with
  hardware frame acknowledgements.
- `scripts/interactive-test.py` — human-rated API hardware checks, with
  fresh references, scene-step diagnosis, and local JSON observation reports.
- `tests/` — offline unit tests (no hardware).

## Visual-sync companion: `visual-sync/`

Screen Recording rebuild caveat (user-verified): the earlier ad-hoc signed companion
can retain an enabled macOS permission entry while capture is denied after a
rebuild. The user must remove the existing entry with minus in System Settings,
then reopen the app and request access again via Refresh sources. Do not advise
only enabling/toggling the existing entry, or change permissions automatically.
The build script now pins a local signing certificate (override with
MELK_SIGNING_IDENTITY); never silently fall back to ad-hoc signing. The user
confirmed preview still worked without a permission reset after a changed-code
certificate-signed rebuild on 2026-12-13. Preserve the certificate and bundle ID;
the cleanup above applies to stale grants from the former ad-hoc builds.

SwiftPM macOS 14+ app, separate from the original CoreBluetooth app. Uses
ScreenCaptureKit screenshots and the localhost Python API; never instantiate
a BLE controller here. Preview-only by default; source refresh is explicit
because it may request Screen Recording access. Keep captured pixels in
memory; send colour/brightness commands and automation metadata only to localhost.
Profiles/automation additionally exchange local source metadata, settings and
status (never image data) through the Python `/sync` router. Profile JSON is
owned by the API; use atomic writes and preserve unreadable files. The app's
control bridge is opt-in per session by default, polls commands, and must cancel stale or
superseded profile-loading tasks. No second HTTP listening port or BLE owner.
Remember API control approval is a separate explicit, off-by-default local preference.
It permits source refresh/control registration on launch and reconnect after API
outages, never automatic capture. Revocation disables current control. The exact
melkvisualsync://setup URL only restores already-remembered approval; reject
arguments. The exact melkvisualsync://stop-api route invokes native stop/drain
and the scoped shutdown launcher, never direct shutdown during sync. UI Off and Stop API still disable the current
session and cancel setup/reconnect tasks; deliberate Setup may restore consent.

- `Sources/SyncCore/`: sRGB sampling, smoothing, mapping validation, HTTP API.
- `Sources/MelkVisualSync/`: capture, observable run state, native views/app.
- `Tests/SyncCoreTests/`: synthetic pixel and mock-network checks, no hardware.
- `script/build_and_run.sh`: root build/bundle/launch path; Codex Run action.
- `scripts/package-visual-sync.py`: local beta ZIP/checksum and optional per-user
  install into ~/Applications, preserving the signed bundle. Local API launcher
  paths are generated in Application Support, never embedded in release files.
- `visual-sync/release.env`: companion version/build/beta numbers. Local beta
  still requires the checkout's Python API; do not describe it as standalone or
  notarized. Installer backs up a previous matching app and rejects foreign IDs.

Stop LED API disables the bridge, cancels profile work and drains the current
run before invoking the locally generated background Stop app. The companion
and Stream Deck use generated .app helpers, never Terminal .command launchers;
start uses LaunchServices' framework Python.app without a waiting shell or
log tail. Keep console launchers for troubleshooting and logs on disk.
The helper only kills API processes from its configured checkout, never
arbitrary port listeners.
Report stopped only after connection refusal; HTTP error responses and timeouts
do not prove shutdown. Lights retain their last state. Block new starts and Off
while service shutdown is pending; restarting the API never resumes sync itself.

The UI's Turn all lights off cancels profile work and disables this bridge session so
queued remote starts cannot relight devices. Await the stopped run (including
its submitted HTTP write) before sending Off. Preserve the unstructured write
transport's settlement before cancellation completes; never send follow-up
frames after Stop. Off expands all configured aliases, deduplicates addresses,
attempts reachable devices even after a failure, and reports partial failures.
The explicitly opted-in `/sync/lights-off` command uses the same stop/drain/off
operation but retains its session for a later deliberate Stream Deck Start.
It supersedes pending profile work and acknowledges after Off completes;
clients must never fall back to raw Off while sync could still be running.

One selected source, two regions assigned to devices/groups, at most one sequential
frame/pair in progress. Stop/cancellation checks guard every frame/request;
the server may still complete a received BLE command. Stopping leaves last
light state. Do not claim optical latency or exact controller synchronisation.
Optional brightness following uses max-channel intensity, normalised RGB and
per-side brightness ceilings; exact black bypasses smoothing and requests 0%.
Brightness, dimming, crop, smoothing, sampling mode and saturation are read live
per frame. Average/100% saturation remain backward-compatible defaults. Dominant
mode selects a saturation/intensity-weighted hue bucket per side, falling back
to average for neutral frames. Boost saturation after smoothing, keeping an
unboosted smoothing history to avoid cumulative enhancement. Preserve peak
intensity and exact black. Changing sampling mode resets smoothing history.
Known transient capture errors and unavailable sources pause the run and retry
capture once per second until recovery or Stop; no light writes while paused.
Keep window ID, owning app and process fixed while retrying. Never automatically
rebind another window by title; closed/reopened windows require profile restart.
Permission denial, unknown capture errors and light/API errors remain terminal.
Recovery discards smoothing history and resets rate measurement. Stop cancels
retry sleep and discards late capture results. API phase is paused with running
true, so Stop remains available and another Start is rejected.
Source/output mode and assignments stay fixed per run. Expand nested groups, deduplicate by
physical address within each side, and reject cross-side overlaps before any
light command. One side may be empty, but not both. Group members must be aliases.

## macOS Bluetooth (TCC) — the launch story

Getting BLE to run at all on macOS 26 (Tahoe) took real effort; do not
undo any of this:

1. **Usage string required.** A process that touches CoreBluetooth is
   SIGABRT-killed by TCC unless it declares `NSBluetoothAlwaysUsageDescription`.
   A direct `python x.py` reads it from the Mach-O `__TEXT,__info_plist`
   section, which Homebrew's Python lacks -> instant crash.
2. **Bundle launch.** We instead launch the framework `Python.app` via
   LaunchServices (`open`), which reads the key from the bundle
   `Contents/Info.plist`. `scripts/fix_macos_bluetooth.sh` adds the key;
   `scripts/lights-bundle` does the `open` launch and splices the venv's
   site-packages onto `sys.path` via `scripts/_bundle_bootstrap.py`.
3. **`--deep` re-sign is mandatory.** After editing the plist, the bundle
   MUST be re-signed with `codesign --force --deep --sign -`. Without
   `--deep`, only the outer wrapper is re-signed; the inner binary keeps
   its Homebrew signature sealing the OLD plist, and macOS 26 TCC rejects
   the whole chain with `-67030` (errSecCSSignatureFailed) — silently
   denying with no dialog and no TCC.db entry (so `tccutil reset` finds
   nothing). This is the single most confusing failure mode.
4. **Responsible process.** TCC attributes the Bluetooth request to the
   terminal app that launched it (e.g. Warp), so that app must be enabled
   under System Settings > Privacy & Security > Bluetooth. `DENIED_BY_USER`
   means it is listed there with the box unchecked.
5. The bootstrap sets `NSApplicationActivationPolicyRegular` so the
   permission dialog comes to the foreground on first grant.
6. Re-run `fix_macos_bluetooth.sh` after `brew upgrade python@3.14`.

Durable production path: ship a signed `.app` (py2app) with the key in its
own Info.plist, so it owns its TCC identity independent of the terminal.

## Development notes

- Keep `protocol.py` free of BLE imports so it stays unit-testable offline.
- All inputs are clamped in `protocol.py`; callers pass human units
  (percent 0–100, RGB 0–255).
- Reconnect+retry lives in `MelkDevice._send`; don't reconnect per command
  elsewhere — reuse the pooled connection via `MelkManager`.
- Never surface raw tracebacks from the CLI/API; return friendly messages.

## Optional: capture your own traffic to extend the protocol

The protocol above is complete for on/off/RGB/brightness/white/effects/speed.
If you later want to map something not covered (e.g. music-reactive mic mode,
timers, or a model-specific scene), capture the official app's writes:

1. **iOS PacketLogger (best on Mac):** install *Additional Tools for Xcode*,
   run **PacketLogger**, start capture, drive the official app, stop, then
   filter for `ATT Send Write Command` to `0xfff3`. Each 9-byte `7E..EF`
   payload is a command.
2. **nRF Connect (iOS/Android):** connect to the device, expand service
   `fff0`, enable logging, tap through the app on a second phone, read the
   written bytes on characteristic `fff3`.
3. **LightBlue (iOS/Mac):** connect, open the `fff3` characteristic, and you
   can both observe and manually write hex to test hypotheses live.
4. **Android HCI snoop + Wireshark:** enable *Bluetooth HCI snoop log* in
   Developer Options, reproduce actions, pull `btsnoop_hci.log`, open in
   Wireshark, filter `btatt.opcode == 0x52` (Write Command).

Send any new `7E..EF` frames here and they can be decoded and added to
`protocol.py`.

## Stream Deck relative dials

POST /sync/adjust accepts field/steps and queues bounded batches; it does not
read stale heartbeat settings to compute absolute values. Preserve direction
reversals at range limits. Once delivered, a batch is immutable and deduplicated
by command ID; later turns wait for the next batch. Stop/Off/disconnect and
failed/expired commands discard queued input. Native settings clamp every
relative change and never start capture. Turn helpers handle reopen events
and briefly stay open; value helpers are read-only. Keep the standard right
toolbar and Audio page when editing MELK controls.

## Native Stream Deck plugin

`stream-deck/plugin` is a local Node 24 plugin using the Stream Deck WebSocket
connection and existing localhost API only. It receives metadata/settings, never
pixels, and has no BLE owner or new HTTP listener. The main flow is Connect,
Load, Lights/Preview, then explicit Start. Native non-idempotent toggles and
current-start retain applied IDs across acknowledgement failures.

Manual controls and one-shots share one plugin coordinator. Stop native sync
and wait for idle before manual writes. Never abort an accepted write to skip
ahead to Off; newer intents wait for settlement, cancel future steps and block
restoration. One-shots restore the last plugin manual look or explicitly resume
an unchanged source/run. Stop/Off, source changes and unavailable control block
restoration. Firmware effects need Stop Effect/colour/Off; stopping host updates
alone does not stop a firmware animation. Manual state is requested/last-sent,
not hardware telemetry. Keep profiles and manual preferences in local support
files, outside the release bundle, and preserve unreadable state files.
