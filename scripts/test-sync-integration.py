#!/usr/bin/env python3
"""Run the native/Python protocol test against an isolated API (no capture or BLE)."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request

ROOT = Path(__file__).resolve().parents[1]


def main():
    with tempfile.TemporaryDirectory(prefix="melk-sync-integration-") as directory:
        with socket.socket() as reservation:
            reservation.bind(("127.0.0.1", 0))
            port = reservation.getsockname()[1]
        base = f"http://127.0.0.1:{port}"
        env = dict(os.environ, MELK_SYNC_PROFILES=str(Path(directory) / "profiles.json"))
        with (Path(directory) / "server.log").open("w+") as log:
            server = subprocess.Popen([sys.executable, "-m", "uvicorn", "melk_led.api:app", "--host", "127.0.0.1", "--port", str(port)],
                                      cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT)
            try:
                for _ in range(50):
                    if server.poll() is not None:
                        log.seek(0)
                        raise RuntimeError(log.read())
                    try:
                        with urllib.request.urlopen(base + "/sync/profiles", timeout=1) as response:
                            assert json.load(response) == []
                        break
                    except OSError:
                        time.sleep(.1)
                else:
                    raise RuntimeError("Temporary server did not start")
                result = subprocess.run(["/usr/bin/swift", "test", "--package-path", str(ROOT / "visual-sync"),
                    "--scratch-path", str(ROOT / "build/visual-sync"), "--filter", "AutomationIntegrationTests"],
                    cwd=ROOT, env=dict(env, MELK_INTEGRATION_API_URL=base))
                return result.returncode
            finally:
                server.terminate()
                server.wait(timeout=10)
                print("Temporary API stopped; personal profiles and physical lights were untouched.")


if __name__ == "__main__":
    raise SystemExit(main())
