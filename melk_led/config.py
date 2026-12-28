"""Configuration: device aliases, groups, and named scenes.

Config lives at ``~/.melk-led.toml``. Everything is optional; if the file
is absent, only the built-in default scenes are available and devices must
be addressed by MAC.

Example::

    [devices]
    office = "AA:BB:CC:DD:EE:FF"
    desk   = "11:22:33:44:55:66"

    [groups]
    all = ["office", "desk"]

    [scenes.movie]
    steps = [
        { op = "on" },
        { op = "color", r = 255, g = 90, b = 20 },
        { op = "brightness", percent = 25 },
    ]
"""

from __future__ import annotations

import os
import tomllib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .protocol import RGB_ORDERS

CONFIG_PATH = Path(os.path.expanduser("~/.melk-led.toml"))


@dataclass
class Config:
    devices: dict[str, str] = field(default_factory=dict)  # alias -> MAC
    groups: dict[str, list[str]] = field(default_factory=dict)  # group -> aliases
    scenes: dict[str, list[dict[str, Any]]] = field(default_factory=dict)
    white_modes: dict[str, str] = field(default_factory=dict)  # alias -> temperature | rgb
    rgb_orders: dict[str, str] = field(default_factory=dict)  # alias -> wire channel order

    def __post_init__(self) -> None:
        by_address: dict[str, str] = {}
        for alias, mode in self.white_modes.items():
            if alias not in self.devices:
                raise ValueError(f"white_modes: unknown device alias {alias!r}")
            if mode not in ("temperature", "rgb"):
                raise ValueError(f"white_modes.{alias} must be 'temperature' or 'rgb'")
            address = self.devices[alias].lower()
            if address in by_address and by_address[address] != mode:
                raise ValueError(f"conflicting white modes for device {alias!r}")
            by_address[address] = mode

        orders_by_address: dict[str, str] = {}
        for alias, order in self.rgb_orders.items():
            if alias not in self.devices:
                raise ValueError(f"rgb_orders: unknown device alias {alias!r}")
            if order not in RGB_ORDERS:
                raise ValueError(f"rgb_orders.{alias} must be a permutation of RGB")
            address = self.devices[alias].lower()
            if orders_by_address.setdefault(address, order) != order:
                raise ValueError(f"conflicting RGB orders for device {alias!r}")

    def rgb_order(self, address: str) -> str:
        for alias, order in self.rgb_orders.items():
            if self.devices[alias].lower() == address.lower():
                return order
        return "RGB"

    def white_mode(self, address: str) -> str:
        """Choose the configured mode even when addressed through a group/raw UUID."""
        for alias, mode in self.white_modes.items():
            if self.devices[alias].lower() == address.lower():
                return mode
        return "temperature"

    def resolve(self, target: str) -> list[str]:
        """Resolve an alias, group, or raw MAC into a list of MAC addresses."""
        if target in self.groups:
            macs: list[str] = []
            for member in self.groups[target]:
                macs.extend(self.resolve(member))
            return macs
        if target in self.devices:
            return [self.devices[target]]
        # Assume it is already a MAC / UUID address.
        return [target]

    def address_name(self, address: str) -> str:
        for alias, mac in self.devices.items():
            if mac.lower() == address.lower():
                return alias
        return address


def load(path: Path | None = None) -> Config:
    path = path or CONFIG_PATH
    if not path.exists():
        return Config()
    with path.open("rb") as fh:
        raw = tomllib.load(fh)
    scenes: dict[str, list[dict[str, Any]]] = {}
    for name, body in (raw.get("scenes") or {}).items():
        steps = body.get("steps") if isinstance(body, dict) else None
        if isinstance(steps, list):
            scenes[name] = steps
    return Config(
        devices=dict(raw.get("devices") or {}),
        groups={k: list(v) for k, v in (raw.get("groups") or {}).items()},
        scenes=scenes,
        white_modes=dict(raw.get("white_modes") or {}),
        rgb_orders=dict(raw.get("rgb_orders") or {}),
    )
