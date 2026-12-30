import json
from pathlib import Path
import runpy
import sys
from contextlib import nullcontext

import pytest


def test_only_new_obs_follower_is_forwarded(tmp_path, monkeypatch):
    main = runpy.run_path(str(Path(__file__).parents[1] / "scripts/obs-follower.py"))["main"]
    marker = "18:06:34.985: [obs-browser: 'Browser'] Error: MELK_FOLLOW_PLAYING_V1 (blob:https://example.test/test:1)\n"
    log = tmp_path / "obs.txt"
    log.write_text(marker)
    calls = []

    def send(request, timeout):
        calls.append(json.loads(request.data))
        return nullcontext()

    class Clock:
        sleeps = 0

        def sleep(self, seconds):
            if self.sleeps:
                raise KeyboardInterrupt
            self.sleeps += 1
            with log.open("a") as stream:
                stream.write(marker.replace("'Browser'", "'Other'") + marker * 2)
                for event in ("SUBSCRIPTION", "GIFT", "CHEER", "TIP", "RAID"):
                    stream.write(marker.replace("FOLLOW_PLAYING_V1", f"{event}_PLAYING_V2 1798395538937 6500") * 2)

        def monotonic(self):
            return 1

    main.__globals__.update(LOGS=tmp_path, time=Clock(), urlopen=send)
    monkeypatch.setattr(sys, "argv", ["obs-follower.py", "--send"])
    with pytest.raises(KeyboardInterrupt):
        main()
    assert [c["event"] for c in calls] == ["follow", "subscription", "gift", "cheer", "tip", "raid"]
    assert all(c["duration_ms"] == 6500 for c in calls[1:])
    assert calls[0]["event"] == "follow"
    assert calls[0]["duration_ms"] == 10000


@pytest.mark.parametrize("payload", ["299", "15001", "5000 username", "NaN", "-300", ""])
def test_bad_duration(payload):
    parse = runpy.run_path(str(Path(__file__).parents[1] / "scripts/obs-follower.py"))["parse_marker"]
    line = f"18:06:34.985: [obs-browser: 'Browser'] Error: MELK_TIP_PLAYING_V2 1798395538937 {payload} (blob:https://example.test)"
    assert parse(line) is None
