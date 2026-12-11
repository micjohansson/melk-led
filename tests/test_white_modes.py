"""Per-controller white selection, including scene dispatch; no BLE hardware."""

from unittest.mock import AsyncMock

import pytest
from fastapi.testclient import TestClient

from melk_led import api, protocol
from melk_led.config import Config, load
from melk_led.device import MelkDevice
from melk_led.manager import MelkManager


@pytest.mark.parametrize("warm,rgb", [(0, (160,205,255)), (25, (208,230,255)),
    (50, (255,255,255)), (75, (255,210,162)), (100, (255,165,70))])
def test_simulated_white_anchors_and_interpolation(warm, rgb):
    assert protocol.simulated_white_rgb(warm) == rgb


async def test_rgb_white_never_sends_temperature_or_white_led_frames():
    dev = MelkDevice("OA21", white_mode="rgb")
    dev._send = AsyncMock()
    await dev.set_white(100)
    dev._send.assert_awaited_once_with(protocol.color(255, 165, 70))


async def test_default_preserves_hardware_temperature():
    dev = MelkDevice("OA10")
    dev._send = AsyncMock()
    await dev.set_white(35)
    dev._send.assert_awaited_once_with(protocol.color_temperature(35))


def test_modes_load_and_resolve_by_case_insensitive_address(tmp_path):
    path = tmp_path / "lights.toml"
    path.write_text('[devices]\nleft="UUID-L"\nstrip="UUID-S"\n[white_modes]\nleft="rgb"\n')
    cfg = load(path)
    assert cfg.white_mode("uuid-l") == "rgb"
    assert cfg.white_mode("UUID-S") == "temperature"
    assert cfg.white_mode("unknown") == "temperature"


@pytest.mark.parametrize("modes", [{"missing": "rgb"}, {"left": "invalid"},
                                  {"left": "rgb", "duplicate": "temperature"}])
def test_invalid_configuration_is_rejected(modes):
    with pytest.raises(ValueError):
        Config(devices={"left": "UUID-L", "duplicate": "uuid-l"}, white_modes=modes)


async def test_mixed_group_scene_uses_each_devices_mode():
    cfg = Config(devices={"bar": "UUID-B", "strip": "UUID-S"},
                 groups={"all": ["bar", "strip"]}, white_modes={"bar": "rgb"})
    manager = MelkManager(cfg)
    bar, strip = manager.device("UUID-B"), manager.device("UUID-S")
    bar._send, strip._send = AsyncMock(), AsyncMock()
    await manager.scene("all", "warm")
    assert [call.args[0] for call in bar._send.await_args_list] == [
        protocol.power(True), protocol.color(255,165,70), protocol.brightness(80)]
    assert [call.args[0] for call in strip._send.await_args_list] == [
        protocol.power(True), protocol.color_temperature(100), protocol.brightness(80)]


def test_api_exposes_modes_and_routes_white_and_scene(monkeypatch):
    cfg = Config(devices={"bar": "UUID-B"}, groups={"all": ["bar"]}, white_modes={"bar": "rgb"})
    manager = MelkManager(cfg)
    bar = manager.device("UUID-B")
    bar._send = AsyncMock()
    monkeypatch.setattr(api, "MelkManager", lambda config: manager)
    monkeypatch.setattr(api, "load_config", lambda: cfg)
    with TestClient(api.app) as client:
        assert client.get("/devices").json()["white_modes"] == {"bar": "rgb"}
        assert client.post("/lights/white", json={"target": "bar", "warm_percent": 0}).status_code == 200
        assert client.post("/lights/scene", json={"name": "white"}).status_code == 200
    assert [call.args[0] for call in bar._send.await_args_list] == [
        protocol.color(160,205,255), protocol.power(True), protocol.color(255,255,255), protocol.brightness(100)]
