"""Shared JSON contracts for profiles and the local capture-app bridge."""
from __future__ import annotations

from typing import Literal
from uuid import UUID
from pydantic import BaseModel, ConfigDict, Field, model_validator


class Model(BaseModel):
    model_config = ConfigDict(extra="forbid")


class SourceReference(Model):
    kind: Literal["display", "window"]
    identifier: str = Field(min_length=1, max_length=150)
    title: str = Field(min_length=1, max_length=1000)
    application: str | None = Field(default=None, max_length=300)

    @model_validator(mode="after")
    def window_owner(self):
        if self.kind == "window" and not self.application:
            raise ValueError("Window profiles require an application identifier")
        return self


class Target(Model):
    kind: Literal["device", "group"]
    name: str = Field(min_length=1, max_length=150)


class Settings(Model):
    sampling_mode: Literal["average", "dominant"] = "average"
    saturation: float = Field(default=1, ge=0, le=3)
    brightness: int = Field(default=20, ge=0, le=100)
    follow_brightness: bool = False
    smoothing: float = Field(default=.65, ge=0, le=.95)
    crop_inset: float = Field(default=0, ge=0, le=.3)


class SettingsPatch(Model):
    sampling_mode: Literal["average", "dominant"] | None = None
    saturation: float | None = Field(default=None, ge=0, le=3)
    brightness: int | None = Field(default=None, ge=0, le=100)
    follow_brightness: bool | None = None
    smoothing: float | None = Field(default=None, ge=0, le=.95)
    crop_inset: float | None = Field(default=None, ge=0, le=.3)

    @model_validator(mode="after")
    def not_empty(self):
        if not self.model_dump(exclude_none=True):
            raise ValueError("Provide at least one live setting")
        return self


class ProfileInput(Model):
    name: str = Field(min_length=1, max_length=80)
    source: SourceReference
    settings: Settings = Field(default_factory=Settings)
    left_targets: list[Target] = Field(default_factory=list, max_length=100)
    right_targets: list[Target] = Field(default_factory=list, max_length=100)
    send_to_lights: bool = False

    @model_validator(mode="after")
    def output_targets(self):
        self.name = self.name.strip()
        if not self.name:
            raise ValueError("Profile name must not be blank")
        if self.send_to_lights and not (self.left_targets or self.right_targets):
            raise ValueError("Light-output profiles require targets")
        return self


class Profile(ProfileInput):
    id: UUID


class StartBody(Model):
    profile_id: UUID


class SettingsAdjustment(Model):
    field: Literal["brightness", "saturation", "smoothing", "crop_inset"]
    steps: int = Field(ge=-20, le=20)


class BridgeSession(Model):
    session: str


class Poll(BridgeSession):
    status: dict = Field(default_factory=dict)
    sources: list[dict] = Field(default_factory=list, max_length=1000)


class Acknowledge(BridgeSession):
    state: Literal["completed", "failed"]
    error: str | None = Field(default=None, max_length=2000)
