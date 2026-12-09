"""Deterministic cadence tests: no network requests, sleep, or light changes."""

import importlib.util
import io
import json
from pathlib import Path
from unittest.mock import patch

import pytest

spec = importlib.util.spec_from_file_location("benchmark", Path(__file__).resolve().parents[1] / "scripts/benchmark-api.py")
benchmark = importlib.util.module_from_spec(spec)
spec.loader.exec_module(benchmark)


class Clock:
    def __init__(self):
        self.now = 0

    def time(self):
        return self.now

    def sleep(self, seconds):
        self.now += seconds


def test_requested_cadence_excludes_connection_setup():
    clock = Clock()
    sent = []

    def post(path, body):
        sent.append(clock.time())
        clock.sleep(.05)

    result = benchmark.measure(post, "left", 2, 2, clock=clock.time, sleep=clock.sleep)
    assert sent == [0, .5, 1, 1.5]
    assert result["median_ms"] == 50
    assert result["p95_ms"] == 50
    assert result["achieved_hz"] == 2
    assert result["over_interval"] == 0


def test_slow_writes_never_build_a_catchup_queue():
    clock = Clock()
    sent = []

    def post(path, body):
        sent.append(clock.time())
        clock.sleep(.75)

    result = benchmark.measure(post, "left", 2, 2, clock=clock.time, sleep=clock.sleep)
    assert sent == [0, .75, 1.5]
    assert result["over_interval"] == 3
    assert result["successful_commands"] == 3


def test_failure_stops_the_trial():
    def post(path, body):
        raise ValueError("device unavailable")

    result = benchmark.measure(post, "left", 2, 2)
    assert result["successful_commands"] == 0
    assert result["error"] == "device unavailable"
    assert result["p95_ms"] is None


def test_default_is_a_plan_with_no_network():
    with patch.object(benchmark.urllib.request, "urlopen") as request:
        assert benchmark.main(["--target", "left"]) == 0
    request.assert_not_called()


def test_run_records_setup_failure_and_attempts_off_cleanup(tmp_path):
    output = tmp_path / "results/report.json"
    with patch.object(benchmark.urllib.request, "urlopen", side_effect=[
        benchmark.urllib.error.URLError("unavailable"), io.BytesIO(b'{"status":"ok"}')
    ]) as request:
        assert benchmark.main(["--target", "left", "--run", "--off-after", "--output", str(output)]) == 1
    assert [call.args[0].full_url.rsplit("/", 1)[-1] for call in request.call_args_list] == ["on", "off"]
    assert all(json.loads(call.args[0].data)["target"] == "left" for call in request.call_args_list)
    report = json.loads(output.read_text())
    assert "unavailable" in report["error"]
    assert report["results"] == []


@pytest.mark.parametrize("argument,value", [("--rates", "nan"), ("--rates", "11"), ("--seconds", "inf")])
def test_invalid_timing_is_rejected(argument, value):
    with pytest.raises(SystemExit) as error:
        benchmark.main(["--target", "left", argument, value])
    assert error.value.code == 2
