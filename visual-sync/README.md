# Melk Visual Sync beta

For local beta installation, everyday controls and update notes, see
[`BETA.md`](BETA.md). Build, archive, install in `~/Applications`, and open with:

```bash
.venv/bin/python scripts/package-visual-sync.py --install
```

This is a local beta using the existing checkout's Python API environment.
It is not yet a self-contained, notarized public download. Daily use should
launch the installed app; the development Run action opens the staging app.

A native macOS 14+ companion app that samples a display or window and sends
left/right colours to assigned devices/groups through the existing local LED API. The API owns Bluetooth;
this app never connects directly to the controllers. Keep the original MelkLED
app and phone controller apps closed while using light output.

Saved profiles and opt-in control through the existing API are described in
[`PROFILES_API.md`](PROFILES_API.md). Restart the updated API after upgrading
to this version so the new `/sync/*` endpoints are available.

## Build and open

From the repository root, with Xcode and its command-line tools available:

```bash
./script/build_and_run.sh
```

The Codex **Run** action uses the same script. The app bundle is generated at
`dist/Melk Visual Sync.app`; it is signed using a local certificate. No Python packages
are needed to build the companion app. The existing LED API still needs its
Python environment and Bluetooth setup.

Build without opening with `--build-only`, or use `--verify` to build, open,
and check the process. `--debug` opens the bundled executable in LLDB;
`--logs` streams process logs. The script stops only a previous instance of
MelkVisualSync before replacing its executable, including with `--build-only`;
it does not stop/start the API or the original MelkLED app.

On the first build, the script selects the sole valid **Developer ID Application**
certificate and remembers its SHA-1 in
`~/Library/Application Support/MelkLED/visual-sync-signing-identity`. Subsequent
builds require that same certificate; they never fall back to ad-hoc signing.
If there are multiple certificates or only an Apple Development certificate,
set `MELK_SIGNING_IDENTITY` to the desired certificate SHA-1 from
`security find-identity -v -p codesigning`. A successful build remembers this
explicit choice. Keep the certificate and bundle identifier consistent.
These local builds omit a timestamp and are not notarized distribution builds.

## First use

1. Start LED API. Keep MelkLED closed. Preview alone does not need the API.
2. In Melk Visual Sync, click **Refresh sources**. Grant Screen Recording
   access if macOS asks. If necessary enable Melk Visual Sync in System
   Settings → Privacy & Security → Screen & System Audio Recording, then
   quit/reopen the app and refresh again. The name of this settings pane
   varies by macOS version.
3. Choose a display or a named onscreen window. The companion's own windows
   are excluded from display sampling and the window list.
4. Leave **Send colours to lights** off and click **Start preview**. The two
   swatches show the smoothed averages of the left/right halves of the source.
5. Stop the preview. Click **Connect API** and check the device assignments.
   Each side's menu supports multiple device aliases and groups from `/devices`.
   Nested groups are expanded; repeated physical controllers on one side are
   updated once. A controller cannot appear on both sides. An unused side can
   be cleared, for example to let the whole `wallbars` group follow the left
   half only. Use aliases in group membership; raw-address members and names
   shared by a device and group must be corrected in the API configuration.
6. Enable **Send colours to lights**, keep the initial brightness at 20%,
   then click **Start sync**. Assigned lights are powered on and set to
   the chosen brightness. Colours follow the source at up to 5 updates/sec.
7. **Stop** (Command-period) stops further requests. Lights keep their last
   colour/brightness; no previous state can be read or restored. Closing the
   last window quits the companion. The API remains available for other use.

Brightness (0–100%), dimming mode, crop and smoothing can be adjusted during
preview or sync; each new frame uses the current values. Switching from dimming
to fixed brightness restores the slider's fixed level on every assigned device.
Stop to change the source, assignments, or preview/output mode. Selections and
group membership are resolved again when starting. There is no automatic start
or automatic capture on launch. Sources/settings can be saved explicitly as profiles.

## Controls and behaviour

- **Colour sampling** defaults to Average. **Dominant colour** groups coloured
  pixels into 12 hue buckets and selects the bucket with the strongest combined
  area, saturation and intensity on each side. Near-neutral/dark pixels do not
  vote; a frame with no qualifying colours uses the normal average. This can
  favour coloured highlights and look brighter than the video average. It is
  not a calibrated reconstruction of the video or a per-pixel lighting effect.
- **Saturation** defaults to 100%; 0% removes colour and up to 300% intensifies
  existing colour. It preserves the peak RGB channel, so saturation alone does
  not raise the brightness-following level. Neutral grey/white and black stay
  neutral. Enhancement follows smoothing and does not accumulate across frames.
  Both controls apply live and are saved in profiles. Changing sampling mode
  resets the smoothing history; saturation changes keep that history.
  For NDI projector video, try Dominant colour with 150–180% saturation first,
  then adjust the brightness ceiling and smoothing to taste. Keep the projector
  available for capture; temporary capture loss pauses updates and retries.
- **Inset crop** removes the same fraction from each source edge, then splits
  the remaining area into left/right halves. Use it to reduce window chrome
  or video borders; this is not an arbitrary rectangle selector.
- **Smoothing** is previous-colour retention. At 0% each sampled frame is used
  directly; the initial 65% produces gentler transitions at the cost of lag.
- **Brightness** sets a fixed controller brightness once per start when
  **Dim lights with darker colours** is off (the default).
- Enable **Dim lights with darker colours** to make the slider a maximum
  brightness. Each side's intensity is its brightest RGB channel divided by
  255; for example, a half-intensity colour with an 80% ceiling requests 40%.
  Hue/saturation are preserved by normalising RGB before applying brightness,
  avoiding double dimming. This is sampled intensity, not calibrated luminance.
  Black explicitly requests 0% and bypasses smoothing on the next update;
  other changes follow the smoothing setting. Near-black values may round
  to 0% because brightness is expressed as integer percentages. Swatches show
  sampled colours plus the target brightness for checking output in preview.
  Startup uses 0% until the first frame when this mode is enabled.
- Frames are captured at small resolution with ScreenCaptureKit, converted
  to sRGB, and spatially averaged. Pixels are processed in memory; screenshots
  and video are not saved or sent to the API. Colour/brightness commands go to
  `127.0.0.1:8765`. Profiles and opted-in automation also exchange source
  names, settings and status, never image data.
- Capture and the colour requests run sequentially with a 200 ms minimum
  frame interval. If work is slow, updates slow down; no frame queue or
  catch-up burst is created. Left/right writes are not atomic or guaranteed
  to appear simultaneously. The UI's rate includes capture and API work.
  Brightness following adds a brightness request before each side's colour
  request per device. Fixed brightness changes are sent once per change.
  More devices and extra writes count toward the same frame timing budget;
  achieved rate may fall below 5 Hz rather than accumulating queued frames.
- Source availability is checked about every two seconds. Temporary loss
  (including a window missing during fullscreen/Spaces switching) or a known
  transient capture error pauses updates. Lights hold their last output while
  the app retries the same source once per second until recovery or Stop.
  Recovery resets colour smoothing and rate measurement, with no queued frames
  to catch up. The original window ID, owning app and process must match;
  closing/reopening a window with a new ID requires Stop and a profile restart.
  Screen Recording denial, user-stopped capture, unrecognised capture errors
  and API/light failures stop the run. Black frames remain valid video and dim
  normally; this cannot detect a frozen/black NDI feed inside a valid projector.
  An API request already received by the
  server may finish after Stop; this client cannot revoke a server-side BLE
  command. Previously changed lights are not rolled back after an error.

## Manual smoke test

```bash
open visual-sync/fixtures/colour-test.html
```

Choose that browser window as the source, with 0% smoothing for the first
check. Browser chrome can slightly affect averages; try a small inset crop.

1. Preview: left should be red, right blue. Swap sides on the page and check
   that the swatches swap. The lights should remain unchanged in preview mode.
2. Output: connect the API, verify alias assignments, enable output, then
   repeat. Both bars should match their respective halves.
3. Try Black, then Reset. Test smoothing at 65% and compare transition lag.
   Stop, enable brightness following, and repeat. Black should show target
   brightness 0%; Dim grey should dim both sides. Keyboard B/D hides fixture
   controls/text while selecting black/dim grey; R restores the page. Crop
   out browser chrome to sample a fully black region.
4. Stop and verify updates stop. Restart with a display source, then a window
   source. Move/resize the window and check which content is followed.
5. Minimise the source window or switch fullscreen Spaces; when capture becomes
   unavailable, status should show paused and the lights should hold their last
   output. Restore the same window; updates should resume without Start. Stop
   during a pause and confirm restoring the window does not restart capture.
   Close/reopen the source and use Stop/Start profile to bind its new window ID.
   Stop the API during light output and verify the error stops further updates.

The fixture has no external assets or network calls. It is an aid for visual
checks, not an optical latency measurement.

Fullscreen recovery was checked on the development Mac with the NDI projector
on 2026-12-13: entering the companion's fullscreen Space paused capture at
0 updates/sec; exiting resumed updates automatically at about 4.9/sec. Stop
during a second pause kept capture stopped after returning to the desktop.

## Screen Recording after rebuilding

The build script pins a certificate to give successive builds a consistent
signing identity. On the tested Mac, preview continued working after a
changed-code rebuild without resetting Screen Recording permissions (confirmed
2026-12-13). Keep using the same certificate and bundle identifier.

The earlier ad-hoc signed prototype left its permission entry enabled while
capture was denied after rebuilds. When transitioning from that version, a
one-time cleanup may be needed: quit the companion, select its entry under
Privacy & Security → Screen & System Audio Recording, and remove it with **−**.
Reopen the companion and click **Refresh sources** to request access again,
then grant access and quit/reopen if macOS asks. Merely toggling the stale
entry was insufficient on the tested Mac.

## Automated checks

```bash
swift test --package-path visual-sync --scratch-path build/visual-sync
```

Tests use synthetic sRGB images and a mock HTTP transport. They cover channel
order, left/right regions, inset crop, black/transparent pixels, smoothing,
mapping validation, command payloads, and stopping the remaining writes after
an API failure. Brightness tests check intensity/ceiling mapping, colour
normalisation, independent side levels and exact-black smoothing bypass.
They do not request screen access or change real lights.
Group tests cover nested expansion, physical-address deduplication, cross-side
overlap rejection, cycles, unknown/empty groups, and one unused side.

Profile tests cover source matching, wire formats and the automation client.
To run the native client against an isolated Python API as well:

```bash
.venv/bin/python scripts/test-sync-integration.py
```

This uses temporary profiles and never captures the screen or sends light commands.

## Prototype limits

One visual source feeds two regions, each assigned to one or more controllers.
Entire-screen and onscreen
window capture support local video players and stream-player/OBS projector
windows when macOS allows their content to be captured. Protected video may
be blank. There is no direct stream URL/OBS integration, music/audio capture,
alert priority/override handling, per-pixel strip control,
automatic API/BLE reconnection, or calibrated HDR/colour-temperature processing.
HDR content may look different after sRGB conversion. Long-term reliability,
CPU use, capture permissions and physical visual sync need user testing.

Capture API reference: [Apple ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit).
