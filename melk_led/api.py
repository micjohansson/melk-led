"""REST API for controlling MELK controllers (Phase 5) plus a natural
language endpoint for Hermes (Phase 6).

Run with::

    uvicorn melk_led.api:app --host 127.0.0.1 --port 8765

Or ``python -m melk_led.api``.
"""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field

from . import load_config, protocol, setup_logging
from .manager import MelkManager
from .nlu import parse_command
from .scenes import all_scenes
from .alerts import AlertQueue, router as alert_router
from .sync_api import router as sync_router
from .sync_control import ProfileStore, SyncBroker

_LOGGER = logging.getLogger(__name__)

_manager: MelkManager | None = None


def manager() -> MelkManager:
    assert _manager is not None, "manager not initialised"
    return _manager


@asynccontextmanager
async def lifespan(app: FastAPI):
    global _manager
    setup_logging()
    _manager = MelkManager(load_config())
    app.state.alerts = AlertQueue()
    app.state.sync_profiles = ProfileStore()
    app.state.sync_broker = SyncBroker()
    _LOGGER.info("melk_led API ready")
    try:
        yield
    finally:
        await _manager.close()
        _manager = None


app = FastAPI(
    title="melk-led", version="0.1.0", lifespan=lifespan,
    description=("Local Bluetooth light control. GET endpoints describe configuration and "
                 "the software catalogue; they do not query hardware capabilities or state. "
                 "Quit MelkLED and other light-control apps before sending commands."),
)
app.include_router(sync_router)
app.include_router(alert_router)


# -- request models --------------------------------------------------------

class TargetBody(BaseModel):
    target: str = Field(default="all", description="Configured alias/group, or device MAC/UUID", examples=["wallbars"])


class ColorBody(TargetBody):
    r: int = Field(ge=0, le=255)
    g: int = Field(ge=0, le=255)
    b: int = Field(ge=0, le=255)


class BrightnessBody(TargetBody):
    percent: int = Field(ge=0, le=100)


class SceneBody(TargetBody):
    name: str


class EffectBody(TargetBody):
    effect: str | int = Field(description="Name from GET /effects, or numeric ID (0–255). Unlisted IDs are unverified.", examples=["RAINBOW_CYCLE", 16])


class EffectSpeedBody(TargetBody):
    percent: int = Field(ge=0, le=100, description="Effect animation speed, not brightness", examples=[60])


class WhiteBody(TargetBody):
    warm_percent: int = Field(default=50, ge=0, le=100, description="0 = cool, 50 = neutral, 100 = warm. Per-device white_modes selects hardware temperature (default) or simulated RGB tint. See GET /devices.", examples=[50])


class HermesBody(BaseModel):
    command: str = Field(description='natural language, e.g. "office lights on"')


def _ok(action: str, target: str) -> dict:
    return {"status": "ok", "action": action, "target": target}


async def _guard(coro):
    try:
        return await coro
    except ValueError as err:
        raise HTTPException(status_code=400, detail=str(err))
    except Exception as err:  # BLE / connection failures
        raise HTTPException(status_code=502, detail=str(err))


# -- endpoints -------------------------------------------------------------

@app.get("/health")
async def health() -> dict:
    return {"status": "ok"}


@app.get("/scenes")
async def list_scenes() -> dict:
    return {"scenes": sorted(all_scenes(manager().config.scenes))}


@app.get("/scenes/{name}")
async def scene_details(name: str) -> dict:
    """Inspect scene steps, including configuration overrides, without changing lights."""
    catalog = all_scenes(manager().config.scenes)
    if name not in catalog:
        raise HTTPException(status_code=404, detail=f"unknown scene {name!r}")
    return {"name": name, "custom": name in manager().config.scenes, "steps": catalog[name]}


@app.get("/effects")
async def list_effects() -> dict:
    """List software-defined effects; individual controller support must be tested."""
    return {
        "source": "software_catalogue",
        "effects": [
            {"id": int(effect), "name": effect.name,
             "label": effect.name.replace("_", " ").title(),
             "documented": not effect.name.startswith("EFFECT_")}
            for effect in protocol.Effect
        ],
    }


@app.get("/devices")
async def list_devices() -> dict:
    cfg = manager().config
    return {"devices": cfg.devices, "groups": cfg.groups,
            "white_modes": {alias: cfg.white_mode(address) for alias, address in cfg.devices.items()},
            "rgb_orders": {alias: cfg.rgb_order(address) for alias, address in cfg.devices.items()}}


@app.post("/lights/on")
async def lights_on(body: TargetBody) -> dict:
    await _guard(manager().on(body.target))
    return _ok("on", body.target)


@app.post("/lights/off")
async def lights_off(body: TargetBody) -> dict:
    await _guard(manager().off(body.target))
    return _ok("off", body.target)


@app.post("/lights/color")
async def lights_color(body: ColorBody) -> dict:
    await _guard(manager().set_color(body.target, body.r, body.g, body.b))
    return _ok(f"color({body.r},{body.g},{body.b})", body.target)


@app.post("/lights/brightness")
async def lights_brightness(body: BrightnessBody) -> dict:
    await _guard(manager().set_brightness(body.target, body.percent))
    return _ok(f"brightness({body.percent})", body.target)


@app.post("/lights/scene")
async def lights_scene(body: SceneBody) -> dict:
    await _guard(manager().scene(body.target, body.name))
    return _ok(f"scene({body.name})", body.target)


@app.post("/lights/effect")
async def lights_effect(body: EffectBody) -> dict:
    try:
        effect_id = int(body.effect)
    except ValueError:
        try:
            effect_id = int(protocol.Effect[body.effect.upper()])
        except KeyError:
            raise HTTPException(status_code=400, detail=f"unknown effect {body.effect!r}")
    if not 0 <= effect_id <= 255:
        raise HTTPException(status_code=400, detail="effect ID must be between 0 and 255")
    await _guard(manager().set_effect(body.target, effect_id))
    return _ok(f"effect({body.effect})", body.target)


@app.post("/lights/effect-speed")
async def lights_effect_speed(body: EffectSpeedBody) -> dict:
    """Adjust the running built-in effect's speed (0–100)."""
    await _guard(manager().set_effect_speed(body.target, body.percent))
    return _ok(f"effect_speed({body.percent})", body.target)


@app.post("/lights/white")
async def lights_white(body: WhiteBody) -> dict:
    """Set hardware or simulated white temperature per device; brightness is unchanged."""
    await _guard(manager().set_white(body.target, body.warm_percent))
    return _ok(f"white({body.warm_percent})", body.target)


@app.post("/hermes")
async def hermes(body: HermesBody) -> dict:
    """Natural-language entry point for Hermes.

    Accepts phrases like "office lights on", "movie mode", "gaming mode",
    "kitchen lights color 255 0 0", "all lights brightness 40".
    """
    intent = parse_command(body.command, manager().config, all_scenes(manager().config.scenes))
    if intent is None:
        raise HTTPException(status_code=422, detail=f"could not understand: {body.command!r}")
    await _guard(intent.execute(manager()))
    return {"status": "ok", "understood": intent.describe(), "command": body.command}


def main() -> None:  # pragma: no cover
    import uvicorn
    setup_logging()
    uvicorn.run(app, host="127.0.0.1", port=8765)


if __name__ == "__main__":  # pragma: no cover
    main()
