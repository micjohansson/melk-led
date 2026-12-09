"""Simulate observations and API errors; never send hardware requests."""

import importlib.util
import json
from pathlib import Path
from unittest.mock import patch

import pytest

spec = importlib.util.spec_from_file_location("interactive_test", Path(__file__).resolve().parents[1] / "scripts/interactive-test.py")
interactive = importlib.util.module_from_spec(spec)
spec.loader.exec_module(interactive)


class API:
    def __init__(self, error=None):
        self.calls = []
        self.error = error

    def request(self, path, body=None):
        self.calls.append((path, body))
        if self.error:
            raise self.error
        return {"status": "ok"}


def session(tmp_path, answers, api=None):
    answers = iter(answers)
    return interactive.Session(api or API(), "left", {"results": []}, tmp_path / "report.json",
                               ask=lambda _: next(answers), show=lambda _: None)


CASE = {"id": "red", "title": "Red", "commands": [interactive.action("color", r=255, g=0, b=0)], "expected": "Red light"}


def test_skip_and_quit_send_no_commands(tmp_path):
    test = session(tmp_path, ["s", "q"])
    assert test.case(CASE) == "skipped"
    with pytest.raises(KeyboardInterrupt):
        test.case(CASE)
    assert not test.api.calls
    assert not test.sent_any


def test_baseline_is_distinct_from_visual_verdict(tmp_path):
    test = session(tmp_path, ["", "", "p", "right bar stayed blue"])
    assert test.case(CASE) == "partial"
    saved = json.loads(test.output.read_text())["results"][0]
    assert saved["outcome"] == "partial"
    assert saved["notes"] == "right bar stayed blue"
    assert [r["phase"] for r in saved["requests"]] == ["baseline"] * 4 + ["test"]
    assert all(r["response"]["status"] == "ok" for r in saved["requests"])
    assert all(body["target"] == "left" for _, body in test.api.calls)


def test_retry_preserves_each_observation(tmp_path):
    test = session(tmp_path, ["", "r", "not sure", "", "y", "red confirmed"])
    assert test.case(CASE, baseline=False) == "pass"
    assert [r["outcome"] for r in test.report["results"]] == ["retry", "pass"]


def test_http_failure_is_not_recorded_as_visual_failure(tmp_path):
    test = session(tmp_path, ["", ""], API(ValueError("HTTP 502: missing device")))
    assert test.case(CASE) == "api_error"
    result = test.report["results"][0]
    assert len(result["requests"]) == 1
    assert result["requests"][0]["phase"] == "baseline"
    assert "502" in result["error"]


def test_reference_mismatch_is_saved_separately(tmp_path):
    test = session(tmp_path, ["", "n", "still blue", "n", "red command did nothing"])
    assert test.case(CASE) == "fail"
    saved = json.loads(test.output.read_text())["results"][0]
    assert saved["reference_matches"] is False
    assert saved["reference_notes"] == "still blue"
    assert saved["notes"] == "red command did nothing"


def test_scene_diagnosis_does_not_reset_between_steps(tmp_path):
    test = session(tmp_path, ["", "y", "", "", "y", "", "", "n", "no warm change"])
    test.diagnose({"name": "warm", "steps": [interactive.action("on"), interactive.action("white", warm_percent=100)]})
    paths = [path for path, _ in test.api.calls]
    assert paths == ["/lights/off", "/lights/on", "/lights/color", "/lights/brightness", "/lights/on", "/lights/white"]
    assert test.report["results"][-1]["outcome"] == "fail"


def test_effect_and_speed_translation_match_api_fields():
    assert interactive.translate({"op": "effect", "effect_id": 16}) == ("/lights/effect", {"effect": 16})
    assert interactive.translate({"op": "effect_speed", "percent": 20}) == ("/lights/effect-speed", {"percent": 20})
    with pytest.raises(ValueError):
        interactive.translate({"op": "unknown"})


def test_simulated_white_is_labelled_in_controls_and_scene_diagnostics():
    modes = {"left": "rgb"}
    assert "Simulated RGB" in interactive.describe({"op": "white", "warm_percent": 100}, modes)
    assert "Simulated RGB" in next(c for c in interactive.controls(modes) if c["id"] == "white-cool")["expected"]
    config = {"devices": {"left": "L", "strip": "S"}, "groups": {"all": ["left", "strip"]},
              "white_modes": {"left": "rgb", "strip": "temperature"}}
    selected = interactive.target_white_modes(config, "all")
    assert selected == {"left": "rgb", "strip": "temperature"}
    assert "per-controller" in interactive.describe({"op": "white", "warm_percent": 50}, selected)


def test_main_interrupt_saves_results_and_attempts_off(tmp_path):
    output = tmp_path / "report.json"
    api = API()

    def request(path, body=None):
        api.calls.append((path, body))
        return {"devices": {"left": "uuid"}, "groups": {}, "white_modes": {"left": "temperature"}} if body is None else {"status": "ok"}

    api.request = request
    # Run the first control's baseline, then interrupt before applying the test.
    answers = iter(["", KeyboardInterrupt()])

    def ask(_):
        value = next(answers)
        if isinstance(value, BaseException):
            raise value
        return value

    # Session's default input was bound at definition time; replace it explicitly.
    original = interactive.Session.__init__

    def initialise(self, *args, **kwargs):
        original(self, *args, **kwargs, ask=ask, show=lambda _: None)

    with patch.object(interactive, "API", return_value=api), patch.object(interactive.Session, "__init__", initialise):
        interactive.main(["--target", "left", "--only", "controls", "--off-after", "--output", str(output)])
    report = json.loads(output.read_text())
    assert report["status"] == "interrupted"
    assert report["results"][0]["outcome"] == "interrupted"
    assert api.calls[-1] == ("/lights/off", {"target": "left"})


def test_notes_interruption_preserves_prior_verdict(tmp_path):
    test = session(tmp_path, ["", "y"])
    with pytest.raises(StopIteration):
        test.case(CASE, baseline=False)
    assert json.loads(test.output.read_text())["results"][0]["outcome"] == "pass"
