# melk-led

Native, local, app-free control of **MELK-OA10** BLE LED controllers from macOS
(or any Bleak-supported OS). No cloud, no official app, no REST-key requirement.
Built for direct use, a REST API, and Hermes voice/agent control.

The MELK-OA10 belongs to the **ELK-BLEDOM / Triones** controller family. Its
BLE protocol is fully documented in [AGENTS.md](AGENTS.md).

## Native macOS app (the main way to use this)

The polished, standalone desktop app lives in [`macos-app/`](macos-app/): a
SwiftUI + CoreBluetooth application with groups, custom scenes, and per-device
controls. It declares its own Bluetooth usage string, so it sidesteps all the
Homebrew-Python / py2app / TCC friction the CLI needs on macOS. See
[macos-app/README.md](macos-app/README.md). The Python package below remains
as the reference protocol implementation and CLI. Note that a strip accepts
only one BLE connection at a time, so close the app before driving the same
strip from the CLI (and vice versa).

## Screen/window sync prototype

The native companion in [`visual-sync/`](visual-sync/README.md) samples a
display or window and sends smoothed left/right colours through the local
API at up to 5 Hz. It starts in preview-only mode and shares the API's
existing Bluetooth connections. Build/open it with
`./script/build_and_run.sh`, or the Codex Run action. See its README for
capture permissions, the manual test page, and current limitations.
Saved profiles and sync start/stop/status/settings endpoints are documented
in [Profiles and API control](visual-sync/PROFILES_API.md).
For the installable local beta and its **Turn all lights off** control, see
[Beta installation](visual-sync/BETA.md).
For Stream Deck buttons using the existing local API, see
[Stream Deck controls](stream-deck/README.md).
The local plugin adds named live dial bars, a guided sync workflow, manual
colour/effect controls and temporary effects with coordinated restoration.

## Install

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -e ".[api,dev]"
```

## Quick start

### Optional macOS launcher apps

After installing into `.venv`, build local launcher apps with:

```bash
.venv/bin/python scripts/macos-launchers.py build
open "dist/LED Launchers"
```

Drag the three generated apps to Applications, then find them with Spotlight
or add them to the Dock:

- **Start LED API** quits MelkLED to release Bluetooth connections, starts
  the localhost API in the background without opening Terminal or a browser.
  If a melk-led API is already running, it reuses it without starting another.
  Startup failures show a dialog; detailed logs remain on disk.
- **Stop LED API** requests shutdown of bundled API processes started from
  this checkout. It does not stop servers from another checkout.
- **Scan LED Controllers** quits MelkLED and shows a fresh controller scan.
  Stop the API first, and close any phone app connected to the lights.

These are locally ad-hoc-signed launcher apps, not notarized distributions.
They use the checkout's `.venv` and framework `Python.app`; complete the
[Bluetooth setup](#macos-how-to-run-ble-commands) before controlling hardware.
They do not patch Python or change permissions automatically. Keep the
checkout in place after building; if you move it, rebuild the launchers.
To rebuild matching generated apps safely, add `--replace` to the build command.
Logs are refreshed per run under `~/Library/Logs/MelkLED/`.
Direct `scripts/macos-launchers.py start` retains console output and a live log
tail for troubleshooting; add `--background` to use the same quiet path as the apps.

The same actions can be run directly:

```bash
.venv/bin/python scripts/macos-launchers.py start
.venv/bin/python scripts/macos-launchers.py stop
.venv/bin/python scripts/macos-launchers.py scan
```

When switching from launchers built from another checkout, use that
installation's Stop app first. The original native app is separate: quit
the API before opening MelkLED again. No login service is installed.

### CLI commands

```bash
# 1. Find your controllers (grab the address column):
lights scan

# 2. Save aliases so you can say "office" instead of a MAC:
cp melk-led.example.toml ~/.melk-led.toml && $EDITOR ~/.melk-led.toml

# 3. Control them:
lights --target office on
lights --target office color 255 0 0
lights --target office brightness 40
lights --target all scene movie
lights white          # warm / cool also work
lights scene rainbow
```

### Confirm the protocol on your hardware

```bash
python scripts/selftest.py        # cycles through every command visibly
```

## REST API (Phase 5)

```bash
melk-led-api          # serves http://127.0.0.1:8765
# or: uvicorn melk_led.api:app --port 8765
```

| Method | Path | Body |
|---|---|---|
| POST | `/lights/on` | `{"target":"office"}` |
| POST | `/lights/off` | `{"target":"office"}` |
| POST | `/lights/color` | `{"target":"office","r":255,"g":0,"b":0}` |
| POST | `/lights/brightness` | `{"target":"all","percent":40}` |
| POST | `/lights/scene` | `{"target":"office","name":"movie"}` |
| POST | `/lights/effect` | `{"target":"office","effect":"RAINBOW_CYCLE"}` |
| POST | `/lights/effect-speed` | `{"target":"office","percent":60}` |
| POST | `/lights/white` | `{"target":"office","warm_percent":50}` |
| POST | `/hermes` | `{"command":"office lights on"}` |
| GET | `/scenes`, `/devices`, `/health` | — |
| GET | `/effects` | Software effect catalogue: names, IDs, labels |
| GET | `/scenes/{name}` | Scene steps and whether configuration overrides it |

`target` defaults to `all` if omitted.

For a controller with a different RGB channel order, set its wire order
under `[rgb_orders]` in `~/.melk-led.toml`. For example,
`sign_warning = "GBR"` sends green, blue and red in that order for that
controller. The API still accepts normal RGB values, and `GET /devices`
reports the effective order. Restart the API after changing the setting.

Open `http://127.0.0.1:8765/docs` for interactive API documentation. Restart
the API after updating the checkout; an already-running server keeps its
previous code loaded.

`GET /effects` lists software-defined effects, not capabilities queried from
the connected controllers. The `documented` flag distinguishes named effects
from the unknown `EFFECT_02`–`EFFECT_05` placeholders; it does **not** mean the
effect was verified on your controller. `POST /lights/effect` accepts names
(case-insensitive), numeric strings, or integer IDs from 0 to 255. Unlisted
numeric IDs are accepted but unverified; invalid names/IDs return HTTP 400.

Effect speed accepts `percent` from 0 to 100. White accepts `warm_percent`
from 0 (cool) through 50 (neutral, the default) to 100 (warm). By default white
uses the protocol's temperature frame. For RGB-only controllers such as the
tested OA21 wallbars, configure simulated white in `~/.melk-led.toml`:

```toml
[white_modes]
wallbar_left = "rgb"
wallbar_right = "rgb"
```

Keys must be existing `[devices]` aliases. Valid values are `"rgb"` and
`"temperature"`; unconfigured controllers keep `"temperature"`. Conflicting
explicit settings for aliases of the same device are rejected. Selection
also applies when targeting groups or the controller's raw UUID, and to
CLI/scene/Hermes white commands using the configured manager. Direct
`MelkDevice` users can pass `white_mode="rgb"` explicitly. Restart the API
after configuration changes.

RGB mode interpolates between cool `(160,205,255)`, neutral `(255,255,255)`,
and warm `(255,165,70)`. This is **simulated white temperature**, not calibrated
Kelvin or dedicated-white-LED output. It sends only RGB colour commands;
it does not enable white channels. It matches the native app's tint anchors,
but neither mode here implements its dedicated-white-LED maximum-brightness
path. Native temperature support still varies by controller. These controls do not
implicitly change power or brightness. Out-of-range speed/white requests
return HTTP 422 without sending commands.

`GET /scenes` remains a list of names. `GET /scenes/movie`, for example,
returns the effective steps and `custom: true` if your TOML overrides it.
Missing scenes return HTTP 404. `GET /devices` returns configured aliases,
groups, and each alias's effective `white_modes` (`rgb` or `temperature`),
not a live Bluetooth scan or current power/colour state.

Group commands now return HTTP 502 if **any** controller fails, identifying
failed controllers instead of silently reporting partial success. Other
members may already have changed; commands are not rolled back.

### Interactive visual checks

To verify what the lights actually display, run the guided test against the
updated API. Quit MelkLED/phone control apps; keep the API running. Start
with one configured device alias so observations identify the controller:

```bash
.venv/bin/python scripts/interactive-test.py --target wallbar_left --off-after
```

It describes each expected change and waits before sending commands. For
each case you can mark **works**, **partial**, **failed**, retry, skip, or
quit. Add notes about what you saw; for a group, say which member differed.
HTTP success/errors and visual observations are saved separately after
each result, including interrupted sessions. Reports are JSON files under
`hardware-test-results/` (ignored by Git); `--output` selects another path
and refuses to overwrite an existing report.

Before each full test, a reference sequence powers the selected target
off/on, selects RGB white, and sets brightness to 30%. You confirm whether
that reference appears correctly before the test command. This clears
previous effects/white state and records reference problems separately.
Tests can set brightness up to 100%; scene effects/animations are described
before you choose to run them. Previous light state cannot be restored.
`--off-after` attempts to turn the target off when finished or interrupted;
otherwise the lights remain at their last test state.

Controls cover power, RGB, brightness, white temperature, and effect speed.
The test records configured white modes and labels RGB checks as simulated
white temperature. Restart an older API if it does not report white modes.
Scenes are read from the running API, including your custom overrides.
For a failed/partial scene, choose step-by-step diagnosis: rate a reference,
then each primitive separately, without a reset between scene steps. This
helps distinguish unsupported white/brightness commands from problems
with a scene's command sequence; it does not automatically change scenes.

To focus on scenes, or only a few names:

```bash
.venv/bin/python scripts/interactive-test.py --target wallbar_left \
  --only scenes --scenes warm cool movie --off-after
```

Use `--only controls` for primitive checks. After individual controllers,
repeat with `--target wallbars` to compare group behaviour. The report
contains controller aliases/UUIDs and your observations; review it before
sharing publicly.

### Measure colour-update responsiveness

Before implementing visual/music sync, measure repeated commands through
the API. This measures HTTP round-trip and Bluetooth write completion; the
controllers do not acknowledge visible frame delivery, so it cannot measure
optical latency or prove that every colour was displayed.

With the API running and MelkLED/phone control apps closed, preview a test:

```bash
.venv/bin/python scripts/benchmark-api.py --target wallbar_left
```

Without `--run` this only prints the plan and sends **no requests**. To run:

```bash
.venv/bin/python scripts/benchmark-api.py --target wallbar_left \
  --rates 1 2 5 --seconds 5 --run --off-after \
  --output benchmark-results/left.json
```

Use an alias/group from your own configuration. The test powers the target
on, sets brightness to 20% by default (`--brightness` changes it), and sends
slowly changing colours at each requested update rate. Without `--off-after`
it leaves the target powered on at the last colour; previous state cannot
be read/restored. `--off-after` also attempts to turn it off on failure or
interruption. Connection/initial setup is reported separately from trials.

The report includes completed commands per second, median/p95 round-trip
times, and writes taking longer than the requested interval. Commands run
sequentially: slow writes reduce the rate rather than queuing catch-up
bursts. A failed command stops further trials. Timing accepts up to 10 Hz
and 60 seconds per trial; these are test-tool limits, not hardware ratings.
Results under `benchmark-results/` are ignored by Git.

Test one light first, then the group, and visually check smoothness and
whether the bars track together. Group timings include the slowest member;
they cannot measure inter-controller visual skew. Screen/window/audio
capture and automatic sync are not implemented yet.

## Hermes integration (Phase 6)

Point Hermes at the single natural-language endpoint. It understands device
aliases, groups, colours, brightness, white temperature, and named modes:

```bash
curl -sX POST localhost:8765/hermes -H 'content-type: application/json' \
     -d '{"command":"office lights on"}'
curl -sX POST localhost:8765/hermes -d '{"command":"movie mode"}'
curl -sX POST localhost:8765/hermes -d '{"command":"gaming mode"}'
curl -sX POST localhost:8765/hermes -d '{"command":"all lights brightness 30"}'
curl -sX POST localhost:8765/hermes -d '{"command":"make the desk lights blue"}'
```

Add or rename modes in `~/.melk-led.toml` under `[scenes.*]` — they are exposed
to Hermes automatically. Built-in modes: `office`, `movie`, `pet`, `gaming`,
`rainbow`, `white`, `warm`, `cool`.

## Python library

```python
import asyncio
from melk_led import MelkDevice

async def main():
    async with MelkDevice("AA:BB:CC:DD:EE:FF") as dev:
        await dev.on()
        await dev.set_color(255, 0, 0)

asyncio.run(main())
```

## Testing

```bash
pytest          # offline; no hardware needed
```

## macOS: how to run BLE commands

Modern macOS (14+/26) **hard-crashes** any process that touches Bluetooth
unless the running binary declares a Bluetooth usage string. Homebrew's
Python does not, and a direct `python script.py` reads the usage string
from the Mach-O `__info_plist` section (which Homebrew omits) — so it
aborts with a TCC "privacy violation" before doing anything.

The fix is two steps, done once:

```bash
# 1. Add the usage string to Python.app's Info.plist and re-sign it.
bash scripts/fix_macos_bluetooth.sh "$(command -v python)"
```

Then run BLE commands through the **bundle launcher**, which starts the
interpreter via LaunchServices so macOS reads that Info.plist:

```bash
./scripts/lights-bundle scan
./scripts/lights-bundle scripts/selftest.py
./scripts/lights-bundle --target office on
```

The **first** BLE command shows a one-time Bluetooth permission prompt
(our usage string). Click Allow. After that everything works; re-run
`fix_macos_bluetooth.sh` only after a `brew upgrade python@3.14`.

Directly-run `lights ...` / `pytest` still work for everything that does
not open Bluetooth (scenes listing, config, the whole test suite).

On macOS, Bleak reports a CoreBluetooth **UUID** rather than a MAC address.
Use whatever `scan` prints as the device address in `~/.melk-led.toml`.

> The durable production alternative (survives brew upgrades) is to ship
> this as a signed `.app` via py2app with the Bluetooth key baked into its
> own Info.plist — planned Phase 6 hardening.
