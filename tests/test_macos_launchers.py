"""Launcher safety checks; no macOS services or Bluetooth hardware needed."""

import importlib.util
from pathlib import Path
import subprocess
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/macos-launchers.py"
spec = importlib.util.spec_from_file_location("macos_launchers", SCRIPT)
launchers = importlib.util.module_from_spec(spec)
spec.loader.exec_module(launchers)


def test_stop_selects_only_api_from_this_checkout():
    root = str(launchers.ROOT)
    interpreter = "/opt/python/Python.app/Contents/MacOS/Python"
    bootstrap = f"{root}/scripts/_bundle_bootstrap.py"
    entry = f"{root}/scripts/api-server.py"
    rows = (
        f"123 {interpreter} {bootstrap} site-packages {entry}\n"
        f"124 /usr/bin/open --args {interpreter} {bootstrap} {entry}\n"
        f"125 {interpreter} /other/scripts/_bundle_bootstrap.py /other/scripts/api-server.py\n"
        f"126 {interpreter} {bootstrap} site-packages {entry}.unrelated\n"
        f"127 {interpreter} {bootstrap} site-packages scan\n"
    )
    with patch.object(launchers.subprocess, "check_output", return_value=rows):
        with patch.object(launchers.os, "kill") as kill:
            launchers.stop()
    kill.assert_called_once_with(123, launchers.signal.SIGTERM)


def test_start_rejects_occupied_port_without_quitting_native_app():
    with patch.object(launchers, "api_running", return_value=False):
        with patch.object(launchers.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)) as run:
            try:
                launchers.run("start")
            except RuntimeError as error:
                assert "occupied" in str(error)
            else:
                raise AssertionError("An occupied port must prevent startup")
    assert len(run.call_args_list) == 1
    assert run.call_args.args[0][0] == "/usr/sbin/lsof"


def test_scan_requires_api_to_release_controllers():
    with patch.object(launchers, "api_running", return_value=True):
        with patch.object(launchers.subprocess, "run") as run:
            try:
                launchers.run("scan")
            except RuntimeError as error:
                assert "Stop LED API" in str(error)
            else:
                raise AssertionError("Scan must not compete with an active API")
    run.assert_not_called()


def test_start_reuses_existing_api_without_launching_python():
    with patch.object(launchers, "api_running", return_value=True):
        with patch.object(launchers.subprocess, "run") as run:
            assert launchers.run("start") == 0
    assert [call.args[0][0] for call in run.call_args_list] == ["/usr/bin/pkill", "/usr/bin/open"]
