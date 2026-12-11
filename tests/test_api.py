"""Exercise HTTP contracts and real manager dispatch without Bluetooth."""

from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from fastapi.testclient import TestClient

from melk_led import api, protocol
from melk_led.config import Config
from melk_led.device import MelkError


@pytest.fixture
def setup(monkeypatch):
    cfg = Config(devices={"left": "UUID-L", "right": "UUID-R"}, groups={"all": ["left", "right"]},
                 scenes={"movie": [{"op": "brightness", "percent": 15}]})
    devices = {address: SimpleNamespace(name=address, **{
        method: AsyncMock() for method in ("on", "set_effect", "set_effect_speed", "set_white")
    }) for address in cfg.devices.values()}
    monkeypatch.setattr(api, "load_config", lambda: cfg)
    monkeypatch.setattr(api.MelkManager, "device", lambda self, address: devices[address])
    with TestClient(api.app) as client:
        yield client, devices


def test_catalogue_and_scene_details_do_not_control_lights(setup):
    client, devices = setup
    catalogue = client.get("/effects").json()
    assert catalogue["source"] == "software_catalogue"
    assert {(item["name"], item["id"]) for item in catalogue["effects"]} == {
        (effect.name, int(effect)) for effect in protocol.Effect
    }
    assert next(e for e in catalogue["effects"] if e["id"] == 2)["documented"] is False
    assert "movie" in client.get("/scenes").json()["scenes"]
    assert client.get("/scenes/movie").json() == {
        "name": "movie", "custom": True, "steps": [{"op": "brightness", "percent": 15}]
    }
    assert client.get("/scenes/missing").status_code == 404
    assert client.get("/devices").json()["groups"]["all"] == ["left", "right"]
    for device in devices.values():
        device.set_effect.assert_not_awaited()
        device.on.assert_not_awaited()


@pytest.mark.parametrize("effect", ["RAINBOW_CYCLE", "rainbow_cycle", "16", 16])
def test_effect_accepts_names_and_numeric_ids(setup, effect):
    client, devices = setup
    response = client.post("/lights/effect", json={"target": "left", "effect": effect})
    assert response.status_code == 200
    devices["UUID-L"].set_effect.assert_awaited_once_with(16)
    devices["UUID-R"].set_effect.assert_not_awaited()


@pytest.mark.parametrize("effect", ["missing", "-1", -1, 256])
def test_invalid_effect_is_rejected_before_dispatch(setup, effect):
    client, devices = setup
    assert client.post("/lights/effect", json={"effect": effect}).status_code == 400
    for device in devices.values():
        device.set_effect.assert_not_awaited()


@pytest.mark.parametrize("path,body,method,value", [
    ("/lights/effect-speed", {"percent": 65}, "set_effect_speed", 65),
    ("/lights/effect-speed", {"percent": 0}, "set_effect_speed", 0),
    ("/lights/effect-speed", {"percent": 100}, "set_effect_speed", 100),
    ("/lights/white", {"warm_percent": 0}, "set_white", 0),
    ("/lights/white", {}, "set_white", 50),
    ("/lights/white", {"warm_percent": 100}, "set_white", 100),
])
def test_new_controls_dispatch_to_all_group_members(setup, path, body, method, value):
    client, devices = setup
    assert client.post(path, json=body).status_code == 200
    for device in devices.values():
        getattr(device, method).assert_awaited_once_with(value)


@pytest.mark.parametrize("path,field", [("/lights/effect-speed", "percent"), ("/lights/white", "warm_percent")])
@pytest.mark.parametrize("value", [-1, 101])
def test_ranges_reject_invalid_values_without_writes(setup, path, field, value):
    client, devices = setup
    assert client.post(path, json={field: value}).status_code == 422
    for device in devices.values():
        device.set_white.assert_not_awaited()
        device.set_effect_speed.assert_not_awaited()


def test_partial_group_failure_is_not_reported_as_success(setup):
    client, devices = setup
    devices["UUID-R"].set_effect_speed.side_effect = MelkError("controller unavailable")
    result = client.post("/lights/effect-speed", json={"percent": 50})
    assert result.status_code == 502
    assert "UUID-R" in result.json()["detail"]
    assert "controller unavailable" in result.json()["detail"]
    devices["UUID-L"].set_effect_speed.assert_awaited_once_with(50)


def test_docs_include_new_controls(setup):
    client, _ = setup
    schema = client.get("/openapi.json").json()
    assert {"/effects", "/scenes/{name}", "/lights/effect-speed", "/lights/white"} <= schema["paths"].keys()
