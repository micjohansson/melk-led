"""Public sync controls and internal capture-app mailbox on the existing API."""
from uuid import UUID
from fastapi import APIRouter, HTTPException, Request
from .sync_control import ProfileStore, SyncBroker
from .sync_models import ProfileInput, Profile, StartBody, SettingsPatch, SettingsAdjustment, Poll, Acknowledge, BridgeSession

router = APIRouter(prefix="/sync", tags=["Visual sync"])


def services(request: Request) -> tuple[ProfileStore, SyncBroker]:
    return request.app.state.sync_profiles, request.app.state.sync_broker


@router.get("/profiles", response_model=list[Profile])
async def profiles(request: Request):
    return services(request)[0].read()


@router.post("/profiles", response_model=Profile, status_code=201)
async def create_profile(body: ProfileInput, request: Request):
    return services(request)[0].save(body)


@router.get("/profiles/{profile_id}", response_model=Profile)
async def profile(profile_id: UUID, request: Request):
    return services(request)[0].get(profile_id)


def editable(profile_id, broker):
    status = broker.snapshot()["status"]
    if status.get("profile_id") == str(profile_id) and (status.get("running") or status.get("loading")):
        raise HTTPException(409, "Stop this profile before updating or deleting it")
    if broker.pending and broker.pending.get("profile", {}).get("id") == str(profile_id):
        raise HTTPException(409, "This profile has a pending start command")


@router.put("/profiles/{profile_id}", response_model=Profile)
async def update_profile(profile_id: UUID, body: ProfileInput, request: Request):
    store, broker = services(request)
    editable(profile_id, broker)
    return store.save(body, profile_id)


@router.delete("/profiles/{profile_id}")
async def delete_profile(profile_id: UUID, request: Request):
    store, broker = services(request)
    editable(profile_id, broker)
    store.delete(profile_id)
    return {"status": "ok"}


@router.get("/status")
async def status(request: Request):
    return services(request)[1].snapshot()


@router.get("/sources")
async def sources(request: Request):
    broker = services(request)[1]
    broker.snapshot()
    return {"available": broker.session is not None, "sources": broker.sources}


@router.post("/start", status_code=202)
async def start(body: StartBody, request: Request):
    store, broker = services(request)
    return broker.issue("start", profile=store.get(body.profile_id).model_dump(mode="json"))


@router.post("/save-current", status_code=202)
async def save_current(request: Request):
    return services(request)[1].issue("save_current")


@router.post("/load", status_code=202)
async def load_profile(body: StartBody, request: Request):
    store, broker = services(request)
    return broker.issue("load", profile=store.get(body.profile_id).model_dump(mode="json"))


@router.post("/start-current", status_code=202)
async def start_current(request: Request):
    return services(request)[1].issue("start_current")


@router.post("/toggle-output", status_code=202)
async def toggle_output(request: Request):
    return services(request)[1].issue("toggle_output")


@router.post("/toggle-dimming", status_code=202)
async def toggle_dimming(request: Request):
    return services(request)[1].issue("toggle_dimming")


@router.post("/toggle-sampling", status_code=202)
async def toggle_sampling(request: Request):
    return services(request)[1].issue("toggle_sampling")


@router.post("/stop", status_code=202)
async def stop(request: Request):
    return services(request)[1].issue("stop")


@router.post("/lights-off", status_code=202)
async def lights_off(request: Request):
    """Drain native sync and power off, retaining the opted-in control session."""
    return services(request)[1].issue("lights_off")


@router.patch("/settings", status_code=202)
async def settings(body: SettingsPatch, request: Request):
    return services(request)[1].issue("settings", settings=body.model_dump(exclude_none=True))


@router.post("/refresh-sources", status_code=202)
async def refresh_sources(request: Request):
    return services(request)[1].issue("refresh_sources")


@router.post("/adjust", status_code=202)
async def adjust(body: SettingsAdjustment, request: Request):
    """Queue relative dial input; acceptance is not proof it has been applied."""
    return services(request)[1].adjust(body.field, body.steps)


@router.get("/commands/{command_id}")
async def command(command_id: UUID, request: Request):
    broker = services(request)[1]
    broker.snapshot()
    if str(command_id) not in broker.history:
        raise HTTPException(404, "Command not found (history resets with API restart)")
    return broker.history[str(command_id)]


@router.post("/bridge/register", include_in_schema=False)
async def register(request: Request):
    return services(request)[1].register()


@router.post("/bridge/poll", include_in_schema=False)
async def poll(body: Poll, request: Request):
    return services(request)[1].poll(body)


@router.post("/bridge/ack/{command_id}", include_in_schema=False)
async def acknowledge(command_id: UUID, body: Acknowledge, request: Request):
    return services(request)[1].acknowledge(command_id, body)


@router.post("/bridge/disconnect", include_in_schema=False)
async def disconnect(body: BridgeSession, request: Request):
    broker = services(request)[1]
    broker.check(body.session)
    broker.disconnect()
    return {"status": "ok"}
