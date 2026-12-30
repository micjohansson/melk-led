"""Watch new OBS alert playback markers. Dry run unless --send is supplied."""
import argparse
import json
import os
from pathlib import Path
import re
import time
from urllib.request import Request, urlopen
from uuid import uuid4

LOGS = Path.home() / "Library/Application Support/obs-studio/logs"
MARKER = re.compile(
    r"^\d\d:\d\d:\d\d\.\d{3}: \[obs-browser: 'Browser'\] Error: MELK_"
    r"(?:FOLLOW_PLAYING_V1(?: [0-9]{13})?|"
    r"(SUBSCRIPTION|GIFT|CHEER|TIP|RAID)_PLAYING_V2 [0-9]{13} ([0-9]{3,5}))"
    r" \(blob:https://"
)


def parse_marker(line):
    match = MARKER.match(line)
    if not match:
        return None
    event, duration = match.groups()
    if event is None:
        return "follow", 10000
    if 300 <= int(duration) <= 15000:
        return event.lower(), int(duration)
    return None


def watch(parent=None):
    previous = {}
    while parent is None or os.getppid() == parent:
        latest = max(LOGS.glob("*.txt"), default=None)
        if latest is None:
            time.sleep(1)
            continue
        with latest.open("rb") as log:
            log.seek(0, 2)  # Never replay history after launch or rotation.
            while parent is None or os.getppid() == parent:
                position = log.tell()
                line = log.readline()
                if not line.endswith(b"\n"):
                    log.seek(position)
                    time.sleep(.1)
                    if latest != max(LOGS.glob("*.txt"), default=None):
                        break
                    continue
                cue = parse_marker(line.decode(errors="replace"))
                if cue:
                    event, duration = cue
                    now = time.monotonic()
                    if event not in previous or now - previous[event] > 1:
                        previous[event] = now
                        yield event, duration


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--send", action="store_true")
    parser.add_argument("--parent", type=int, help="Exit when the owning plugin stops")
    args = parser.parse_args()
    print("Forwarding to MELK" if args.send else "Dry run — waiting for OBS", flush=True)
    for event, duration in watch(args.parent):
        print(f"{event} playback detected ({duration} ms)", flush=True)
        if args.send:
            data = json.dumps(dict(id=str(uuid4()), event=event, duration_ms=duration)).encode()
            request = Request("http://127.0.0.1:8765/alerts/play", data,
                              {"Content-Type": "application/json"})
            try:
                with urlopen(request, timeout=1):
                    pass
            except OSError:
                print("MELK unavailable, skipping cue", flush=True)


if __name__ == "__main__":
    main()
