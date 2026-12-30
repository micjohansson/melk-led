"""Short-lived playback cues for the local lighting coordinator."""
from collections import deque
from time import monotonic
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

router = APIRouter(prefix="/alerts", tags=["Alert playback"])


class Cue(BaseModel, extra="forbid"):
    id: UUID
    event: Literal["follow", "subscription", "gift", "cheer", "tip", "raid"]
    duration_ms: int = Field(ge=300, le=15000, strict=True)


class AlertQueue:
    def __init__(self, clock=monotonic):
        self.clock = clock
        self.pending = deque(maxlen=1)
        self.seen = {}

    def expire(self):
        now = self.clock()
        self.seen = {key: end for key, end in self.seen.items() if end > now}
        while self.pending and self.pending[0][0] <= now:
            self.pending.popleft()

    def add(self, cue):
        self.expire()
        if cue.id in self.seen:
            return False
        if len(self.seen) >= 120:
            raise HTTPException(429, "Too many playback cues")
        now = self.clock()
        self.seen[cue.id] = now + 60
        self.pending.append((now + cue.duration_ms / 1000, cue))
        return True

    def take(self):
        # A newer animation replaces older queued cues even if it was shorter.
        if not self.pending:
            return None
        end, cue = self.pending[-1]
        self.pending.clear()
        remaining = int((end - self.clock()) * 1000)
        if remaining >= 200:
            return dict(id=cue.id, event=cue.event, remaining_ms=remaining)
        return None


@router.post("/play", status_code=202)
async def play(cue: Cue, request: Request):
    return {"accepted": request.app.state.alerts.add(cue)}


@router.post("/take")
async def take(request: Request):
    return request.app.state.alerts.take()
