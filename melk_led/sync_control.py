"""Atomic profile storage and a single-companion, expiring command mailbox.

No capture or Bluetooth operations occur in this module. Run one API worker.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import tempfile
import threading
import time
from uuid import uuid4

from fastapi import HTTPException
from pydantic import ValidationError
from .sync_models import Profile, ProfileInput


class ProfileStore:
    def __init__(self, path: Path | None = None):
        self.path = path or Path(os.environ.get("MELK_SYNC_PROFILES", str(
            Path.home() / "Library/Application Support/MelkLED/sync-profiles.json")))
        self.lock = threading.RLock()

    def read(self) -> list[Profile]:
        with self.lock:
            if not self.path.exists():
                return []
            try:
                body = json.loads(self.path.read_text())
                if not isinstance(body, dict) or body.get("version") != 1:
                    raise ValueError("Unsupported profile file version")
                profiles = [Profile.model_validate(p) for p in body["profiles"]]
                if len({p.id for p in profiles}) != len(profiles):
                    raise ValueError("Duplicate profile IDs")
                return profiles
            except (OSError, ValueError, KeyError, TypeError, ValidationError) as exc:
                raise HTTPException(503, f"Profile file could not be read; it was left unchanged: {exc}") from exc

    def get(self, profile_id) -> Profile:
        return next((p for p in self.read() if str(p.id) == str(profile_id)), None) or self._missing()

    @staticmethod
    def _missing():
        raise HTTPException(404, "Profile not found")

    def write(self, profiles):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        descriptor, temporary = tempfile.mkstemp(prefix=".sync-profiles-", dir=self.path.parent)
        try:
            with os.fdopen(descriptor, "w") as handle:
                json.dump({"version": 1, "profiles": [p.model_dump(mode="json") for p in profiles]}, handle, indent=2)
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(temporary, self.path)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)

    def save(self, body: ProfileInput, profile_id=None):
        with self.lock:
            profiles = self.read()
            if profile_id is not None:
                self.get(profile_id)
            if any(p.name.casefold() == body.name.casefold() and str(p.id) != str(profile_id) for p in profiles):
                raise HTTPException(409, "A profile with that name already exists")
            if profile_id is None and len(profiles) >= 100:
                raise HTTPException(409, "Maximum of 100 profiles reached")
            profile = Profile(id=profile_id or uuid4(), **body.model_dump())
            self.persist([p for p in profiles if p.id != profile.id] + [profile])
            return profile

    def delete(self, profile_id):
        with self.lock:
            self.get(profile_id)
            self.persist([p for p in self.read() if str(p.id) != str(profile_id)])

    def persist(self, profiles):
        try:
            self.write(profiles)
        except OSError as exc:
            raise HTTPException(503, f"Profile storage failed: {exc}") from exc


class SyncBroker:
    def __init__(self, clock=time.monotonic):
        self.clock = clock
        self.session = None
        self.seen = 0.0
        self.status = {}
        self.sources = []
        self.pending = None
        self.history = {}
        self.adjustments = []

    def expire(self):
        if self.session and self.clock() - self.seen > 8:
            self.disconnect()
        if self.pending:
            timeout = 180 if self.pending["action"] == "lights_off" else 20
            if self.clock() - self.pending["created"] > timeout:
                self.finish_pending("expired", f"Command was not acknowledged within {timeout} seconds")

    def finish_pending(self, state, error=None):
        if state != "completed":
            self.adjustments.clear()
        if self.pending:
            self.pending.update(state=state, error=error)
            self.pending = None

    def disconnect(self):
        self.finish_pending("expired", "Capture app disconnected")
        self.session = None
        self.status = {}
        self.sources = []
        self.adjustments.clear()

    def register(self):
        self.expire()
        if self.session:
            raise HTTPException(409, "Another capture-app session is already connected")
        self.session, self.seen = str(uuid4()), self.clock()
        return {"session": self.session}

    def check(self, session):
        self.expire()
        if not self.session or session != self.session:
            raise HTTPException(409, "Capture-app session expired; enable API control again")

    def poll(self, body):
        self.check(body.session)
        self.seen = self.clock()
        self.status, self.sources = body.status, body.sources
        self.expire()
        if not self.pending and self.adjustments:
            batch, self.adjustments = self.adjustments, []
            self.issue("adjust_settings", adjustments=batch)
        if self.pending:
            return {"command": {k: v for k, v in self.pending.items() if k in ("id", "action", "profile", "settings", "adjustments")}}
        return {"command": None}

    def issue(self, action, **payload):
        self.expire()
        if not self.session:
            raise HTTPException(503, "Open Melk Visual Sync, refresh sources, and enable API control")
        if self.pending:
            if action not in ("stop", "lights_off"):
                raise HTTPException(409, "Another sync command is still pending")
            self.finish_pending("superseded", "Replaced by " + ("Lights Off" if action == "lights_off" else "Stop"))
        if action in ("start", "load", "start_current", "toggle_output") and any(self.status.get(key) for key in ("running", "stopping", "loading")):
            raise HTTPException(409, "Stop the current run before starting a profile")
        if action not in ("adjust_settings", "save_current"):
            self.adjustments.clear()
        command = {"id": str(uuid4()), "action": action, "state": "pending", "created": self.clock(), **payload}
        self.pending = command
        self.history[command["id"]] = command
        while len(self.history) > 50:
            del self.history[next(iter(self.history))]
        return command

    def adjust(self, field, steps):
        self.expire()
        if not self.session:
            raise HTTPException(503, "Use Deck Setup to connect the capture app")
        if self.status.get("stopping") or self.status.get("loading") or (self.pending and self.pending["action"] != "adjust_settings"):
            raise HTTPException(409, "Wait for the current operation before adjusting dials")
        if not steps:
            return {"status": "queued"}
        if self.adjustments and self.adjustments[-1]["field"] == field and self.adjustments[-1]["steps"] * steps > 0:
            previous = self.adjustments[-1]
            previous["steps"] = max(-1000, min(1000, previous["steps"] + steps))
        elif len(self.adjustments) < 128:
            self.adjustments.append({"field": field, "steps": steps})
        else:
            raise HTTPException(429, "Too many queued dial changes; wait a moment")
        return {"status": "queued"}

    def acknowledge(self, command_id, body):
        self.check(body.session)
        if not self.pending or self.pending["id"] != str(command_id):
            raise HTTPException(409, "Command is no longer current")
        self.finish_pending(body.state, body.error)
        return {"status": "ok"}

    def snapshot(self):
        self.expire()
        return {"available": self.session is not None, "status": self.status,
                "pending_command": self.pending and self.pending["id"]}
