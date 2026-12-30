"""Verify that API colour commands use the wire order of each target."""

from unittest.mock import AsyncMock

from fastapi.testclient import TestClient

from melk_led import api, protocol
from melk_led.config import load
from melk_led.manager import MelkManager


def test_api_preserves_wallbar_order_and_corrects_sign(tmp_path, monkeypatch):
    path = tmp_path / "lights.toml"
    path.write_text("""
[devices]
sign_warning = "UUID-S"
wallbar = "UUID-W"
[groups]
all = ["sign_warning", "wallbar"]
[rgb_orders]
sign_warning = "GBR"
[white_modes]
sign_warning = "rgb"
""")
    config = load(path)
    manager = MelkManager(config)
    sign, wallbar = manager.resolve_devices("all")
    sign._send, wallbar._send = AsyncMock(), AsyncMock()
    monkeypatch.setattr(api, "MelkManager", lambda config: manager)
    monkeypatch.setattr(api, "load_config", lambda: config)

    with TestClient(api.app) as client:
        assert client.get("/devices").json()["rgb_orders"] == {
            "sign_warning": "GBR",
            "wallbar": "RGB",
        }
        for r, g, b in [(30, 90, 255), (255, 145, 30)]:
            response = client.post("/lights/color", json={"target": "all", "r": r, "g": g, "b": b})
            assert response.status_code == 200
        response = client.post("/lights/white", json={"target": "sign_warning", "warm_percent": 100})
        assert response.status_code == 200

    assert [call.args[0] for call in sign._send.await_args_list] == [
        protocol.color(90, 255, 30),
        protocol.color(145, 30, 255),
        protocol.color(165, 70, 255),
    ]
    assert [call.args[0] for call in wallbar._send.await_args_list] == [
        protocol.color(30, 90, 255),
        protocol.color(255, 145, 30),
    ]
