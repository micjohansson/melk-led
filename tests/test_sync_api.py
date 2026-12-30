"""Profiles and command coordination without capture, sockets or BLE hardware."""
import json
from uuid import uuid4

import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient

from melk_led import api
from melk_led.config import Config
from melk_led.sync_control import ProfileStore, SyncBroker
from melk_led.sync_models import Acknowledge, Poll


@pytest.fixture
def client(tmp_path, monkeypatch):
    monkeypatch.setenv("MELK_SYNC_PROFILES", str(tmp_path / "profiles.json"))
    monkeypatch.setattr(api, "load_config", lambda: Config())
    with TestClient(api.app) as client:
        yield client


@pytest.fixture
def profile():
    return {"name": "Movies", "source": {"kind": "window", "identifier": "window:1", "title": "Film", "application": "test.player"},
            "settings": {"brightness": 20, "follow_brightness": True, "smoothing": .65, "crop_inset": .1},
            "left_targets": [{"kind": "group", "name": "left"}], "right_targets": [], "send_to_lights": True}


def register(client):
    result = client.post("/sync/bridge/register")
    assert result.status_code == 200
    return result.json()["session"]


def test_dial_batching_does_not_reapply_already_delivered_turns(client):
    token = register(client)
    for _ in range(12):
        assert client.post('/sync/adjust', json={'field': 'brightness', 'steps': 1}).status_code == 202
    first = client.post('/sync/bridge/poll', json={'session': token}).json()['command']
    assert first['adjustments'] == [{'field': 'brightness', 'steps': 12}]
    client.post('/sync/adjust', json={'field': 'brightness', 'steps': -1})
    assert client.post('/sync/bridge/poll', json={'session': token}).json()['command'] == first
    client.post('/sync/bridge/ack/' + first['id'], json={'session': token, 'state': 'completed'})
    second = client.post('/sync/bridge/poll', json={'session': token}).json()['command']
    assert second['id'] != first['id']
    assert second['adjustments'] == [{'field': 'brightness', 'steps': -1}]


@pytest.mark.parametrize('action', ['stop', 'lights-off'])
def test_stop_and_off_discard_queued_dials(client, action):
    token = register(client)
    client.post('/sync/adjust', json={'field': 'brightness', 'steps': 1})
    first = client.post('/sync/bridge/poll', json={'session': token}).json()['command']
    client.post('/sync/adjust', json={'field': 'brightness', 'steps': 1})
    stop = client.post('/sync/' + action).json()
    assert client.post('/sync/adjust', json={'field': 'brightness', 'steps': 1}).status_code == 409
    assert client.post('/sync/bridge/ack/' + first['id'], json={'session': token, 'state': 'completed'}).status_code == 409
    client.post('/sync/bridge/ack/' + stop['id'], json={'session': token, 'state': 'completed'})
    assert client.post('/sync/bridge/poll', json={'session': token}).json()['command'] is None


def test_dial_validation_reversal_and_disconnect(client):
    assert client.post('/sync/adjust', json={'field': 'brightness', 'steps': 1}).status_code == 503
    token = register(client)
    assert client.post('/sync/adjust', json={'field': 'unknown', 'steps': 1}).status_code == 422
    assert client.post('/sync/adjust', json={'field': 'brightness', 'steps': 21}).status_code == 422
    for steps in [1, 1, -1]:
        client.post('/sync/adjust', json={'field': 'brightness', 'steps': steps})
    command = client.post('/sync/bridge/poll', json={'session': token}).json()['command']
    assert command['adjustments'] == [{'field': 'brightness', 'steps': 2}, {'field': 'brightness', 'steps': -1}]
    client.post('/sync/bridge/disconnect', json={'session': token})
    token = register(client)
    assert client.post('/sync/bridge/poll', json={'session': token}).json()['command'] is None


def test_load_output_and_current_start_are_separate_controls(client, profile):
    saved=client.post('/sync/profiles',json=profile).json()
    token=register(client)
    for path,action,body in [('load','load',{'profile_id':saved['id']}),('toggle-output','toggle_output',{}),
                             ('toggle-dimming','toggle_dimming',{}),('toggle-sampling','toggle_sampling',{}),
                             ('start-current','start_current',{})]:
        result=client.post('/sync/'+path,json=body)
        assert result.status_code==202
        command=client.post('/sync/bridge/poll',json={'session':token}).json()['command']
        assert command['action']==action
        client.post('/sync/bridge/ack/'+command['id'],json={'session':token,'state':'completed'})
    client.post('/sync/bridge/poll',json={'session':token,'status':{'running':True}})
    assert client.post('/sync/load',json={'profile_id':saved['id']}).status_code==409
    assert client.post('/sync/toggle-output').status_code==409


def test_profiles_persist_create_update_delete(client, profile):
    assert client.get("/sync/profiles").json() == []
    saved = client.post("/sync/profiles", json=profile)
    assert saved.status_code == 201
    saved = saved.json()
    path = f"/sync/profiles/{saved['id']}"
    assert client.get(path).json()["settings"]["brightness"] == 20
    disk = json.loads(client.app.state.sync_profiles.path.read_text())
    assert disk["version"] == 1 and disk["profiles"][0]["id"] == saved["id"]
    profile["name"] = "Reading"
    assert client.put(path, json=profile).json()["name"] == "Reading"
    assert client.delete(path).status_code == 200
    assert client.get(path).status_code == 404


def test_duplicate_names_do_not_overwrite(client, profile):
    assert client.post("/sync/profiles", json=profile).status_code == 201
    profile["name"] = "movies"
    assert client.post("/sync/profiles", json=profile).status_code == 409
    assert len(client.get("/sync/profiles").json()) == 1


def test_colour_settings_persist_and_relay_live(client, profile):
    profile['settings'].update(sampling_mode='dominant', saturation=1.8)
    saved = client.post('/sync/profiles', json=profile).json()
    assert client.get(f"/sync/profiles/{saved['id']}").json()['settings']['sampling_mode'] == 'dominant'
    assert client.app.state.sync_profiles.read()[0].settings.saturation == 1.8
    token = register(client)
    patch = {'sampling_mode': 'average', 'saturation': 2.2}
    assert client.patch('/sync/settings', json=patch).status_code == 202
    poll = client.post('/sync/bridge/poll', json={'session': token}).json()
    assert poll['command']['settings'] == patch


def test_old_profile_settings_gain_compatible_defaults(client, profile):
    saved = client.post('/sync/profiles', json=profile).json()
    assert saved['settings']['sampling_mode'] == 'average'
    assert saved['settings']['saturation'] == 1


@pytest.mark.parametrize('patch', [{'sampling_mode': 'unknown'}, {'saturation': -0.1}, {'saturation': 3.1}])
def test_invalid_colour_settings_rejected(client, profile, patch):
    assert client.patch('/sync/settings', json=patch).status_code == 422
    profile['settings'].update(patch)
    assert client.post('/sync/profiles', json=profile).status_code == 422


@pytest.mark.parametrize("change", [
    {"settings": {"brightness": 101}}, {"settings": {"smoothing": -1}},
    {"settings": {"brightness": 20.5}},
    {"settings": {"crop_inset": .5}}, {"settings": {"unexpected": True}},
    {"name": "   "}, {"left_targets": [], "right_targets": []},
    {"source": {"kind": "window", "identifier": "1", "title": "A"}},
])
def test_bad_profiles_rejected(client, profile, change):
    profile.update(change)
    assert client.post("/sync/profiles", json=profile).status_code == 422


def test_missing_companion_never_accepts_start(client, profile):
    saved = client.post("/sync/profiles", json=profile).json()
    assert client.post("/sync/start", json={"profile_id": saved["id"]}).status_code == 503
    assert client.get("/sync/status").json()["available"] is False


def test_start_poll_ack_and_status(client, profile):
    saved = client.post("/sync/profiles", json=profile).json()
    token = register(client)
    command = client.post("/sync/start", json={"profile_id": saved["id"]})
    assert command.status_code == 202
    command = command.json()
    poll = client.post("/sync/bridge/poll", json={"session": token, "status": {"running": False}, "sources": [{"id": "window:1"}]})
    assert poll.json()["command"]["profile"]["id"] == saved["id"]
    assert client.get("/sync/sources").json()["sources"] == [{"id": "window:1"}]
    assert client.post(f"/sync/bridge/ack/{command['id']}", json={"session": token, "state": "completed"}).status_code == 200
    assert client.get(f"/sync/commands/{command['id']}").json()["state"] == "completed"
    assert client.get("/sync/status").json()["pending_command"] is None


def test_stop_preempts_and_stale_ack_is_rejected(client, profile):
    saved = client.post("/sync/profiles", json=profile).json()
    token = register(client)
    start = client.post("/sync/start", json={"profile_id": saved["id"]}).json()
    assert client.patch("/sync/settings", json={"brightness": 30}).status_code == 409
    stop = client.post("/sync/stop").json()
    assert client.get(f"/sync/commands/{start['id']}").json()["state"] == "superseded"
    assert client.post(f"/sync/bridge/ack/{start['id']}", json={"session": token, "state": "completed"}).status_code == 409
    assert client.post("/sync/bridge/poll", json={"session": token}).json()["command"]["id"] == stop["id"]


def test_lights_off_preempts_start_and_retains_control_session(client, profile):
    saved = client.post('/sync/profiles', json=profile).json()
    token = register(client)
    start = client.post('/sync/start', json={'profile_id': saved['id']}).json()
    off = client.post('/sync/lights-off')
    assert off.status_code == 202
    assert client.get('/sync/commands/' + start['id']).json()['state'] == 'superseded'
    assert client.post('/sync/bridge/poll', json={'session': token}).json()['command']['action'] == 'lights_off'
    command_id = off.json()['id']
    assert client.post('/sync/bridge/ack/' + command_id, json={'session': token, 'state': 'completed'}).status_code == 200
    assert client.get('/sync/status').json()['available'] is True
    assert client.post('/sync/start', json={'profile_id': saved['id']}).status_code == 202


def test_lights_off_requires_companion_and_allows_slow_ble_completion():
    clock = [0.0]
    broker = SyncBroker(clock=lambda: clock[0])
    with pytest.raises(HTTPException) as error:
        broker.issue('lights_off')
    assert error.value.status_code == 503
    token = broker.register()['session']
    command = broker.issue('lights_off')
    for value in range(5, 180, 5):
        clock[0] = value
        broker.poll(Poll(session=token))
    assert broker.pending['id'] == command['id']
    clock[0] = 181
    broker.poll(Poll(session=token))
    assert broker.history[command['id']]['state'] == 'expired'


@pytest.mark.parametrize("body", [{}, {"brightness": None}, {"source": "other"}, {"brightness": -1}, {"brightness": 20.5}])
def test_live_patch_rejects_empty_or_unsupported_fields(client, body):
    assert client.patch("/sync/settings", json=body).status_code == 422


def test_active_profile_cannot_be_deleted_or_updated(client, profile):
    saved = client.post("/sync/profiles", json=profile).json()
    token = register(client)
    client.post("/sync/bridge/poll", json={"session": token, "status": {"profile_id": saved["id"], "running": True}})
    assert client.delete(f"/sync/profiles/{saved['id']}").status_code == 409
    assert client.put(f"/sync/profiles/{saved['id']}", json=profile).status_code == 409
    assert client.post("/sync/start", json={"profile_id": saved["id"]}).status_code == 409


def test_lease_and_command_expiry_discard_old_work():
    clock = [0.0]
    broker = SyncBroker(clock=lambda: clock[0])
    token = broker.register()["session"]
    first = broker.issue("settings", settings={"brightness": 20})
    clock[0] = 9
    assert broker.snapshot()["available"] is False
    assert broker.history[first["id"]]["state"] == "expired"
    with pytest.raises(HTTPException):
        broker.poll(Poll(session=token))
    token = broker.register()["session"]
    second = broker.issue("refresh_sources")
    for value in [15, 21, 27, 30]:
        clock[0] = value
        broker.poll(Poll(session=token))
    assert broker.history[second["id"]]["state"] == "expired"
    assert broker.pending is None


def test_corrupt_storage_is_not_overwritten(tmp_path, profile):
    path = tmp_path / "profiles.json"
    path.write_text('{broken')
    store = ProfileStore(path)
    with pytest.raises(HTTPException):
        store.read()
    assert path.read_text() == '{broken'
    path.write_text('[]')
    with pytest.raises(HTTPException):
        store.read()
    assert path.read_text() == '[]'


def test_duplicate_companion_registration_and_wrong_session_are_rejected(client):
    register(client)
    assert client.post("/sync/bridge/register").status_code == 409
    assert client.post("/sync/bridge/poll", json={"session": str(uuid4())}).status_code == 409


def test_alert_playback_uses_latest_animation_and_expires(client):
    queue = api.app.state.alerts
    now = 10
    queue.clock = lambda: now
    cue = {"event": "follow", "id": str(uuid4()), "duration_ms": 3000}
    assert client.post("/alerts/play", json=cue).json()["accepted"]
    assert not client.post("/alerts/play", json=cue).json()["accepted"]
    now += 1
    assert client.post("/alerts/take").json()["remaining_ms"] == 2000
    assert client.post("/alerts/take").json() is None
    for duration in (10000, 500):
        client.post("/alerts/play", json=dict(cue, id=str(uuid4()), duration_ms=duration))
    now += 1
    assert client.post("/alerts/take").json() is None
    assert client.post("/alerts/play", json=dict(cue, event="start")).status_code == 422
