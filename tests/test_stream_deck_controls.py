import importlib.util
from pathlib import Path
import pytest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('deck_controls', Path(__file__).parents[1] / 'scripts/stream-deck-controls.py')
deck = importlib.util.module_from_spec(spec)
spec.loader.exec_module(deck)


class Clock:
    now = 0
    def sleep(self, duration): self.now += duration
    def __call__(self): return self.now


def test_start_resolves_profile_name_each_time_and_uses_post_body():
    calls = []
    class API:
        def request(self, path, body=None):
            calls.append((path, body))
            if path == '/sync/profiles': return [{'name': 'Movie', 'id': 'fresh-id'}]
            if path == '/sync/start': return {'id': 'command'}
            return {'state': 'completed'}
    assert 'accepted' in deck.control(API(), 'start', 'movie')
    assert calls[1] == ('/sync/start', {'profile_id': 'fresh-id'})


def test_off_never_uses_uncoordinated_light_endpoint_and_waits_for_idle():
    calls = []
    clock = Clock()
    class API:
        reads = 0
        def request(self, path, body=None):
            calls.append(path)
            if path == '/sync/lights-off': return {'id': 'command'}
            if path.startswith('/sync/commands/'): return {'state': 'completed'}
            self.reads += 1
            return {'available': True, 'status': {'loading': self.reads < 3}}
    assert 'Off commands completed' in deck.control(API(), 'off', clock=clock, sleep=clock.sleep)
    assert '/lights/off' not in calls
    assert calls.count('/sync/status') == 3


def test_no_companion_never_falls_back_to_direct_off():
    class API:
        def request(self, path, body=None):
            assert path == '/sync/lights-off'
            raise deck.ControlError('Enable API control')
    with pytest.raises(deck.ControlError, match='Enable API control'):
        deck.control(API(), 'off')


@pytest.mark.parametrize('state', ['failed', 'expired'])
def test_failed_commands_are_not_reported_as_success(state):
    class API:
        def request(self, path, body=None):
            return {'id': 'command'} if path == '/sync/stop' else {'state': state, 'error': 'Not confirmed'}
    with pytest.raises(deck.ControlError, match='Not confirmed'):
        deck.control(API(), 'stop')


def test_pending_command_timeout_is_explicitly_uncertain():
    clock = Clock()
    class API:
        def request(self, path, body=None):
            return {'id': 'command'} if path == '/sync/stop' else {'state': 'pending'}
    with pytest.raises(deck.ControlError, match='may still finish'):
        deck.control(API(), 'stop', clock=clock, sleep=clock.sleep)


def test_superseded_start_is_a_quiet_cancellation():
    class API:
        def request(self, path, body=None):
            if path == '/sync/profiles': return [{'name': 'Movie', 'id': 'id'}]
            if path == '/sync/start': return {'id': 'command'}
            return {'state': 'superseded'}
    assert 'replaced' in deck.control(API(), 'start', 'Movie')


def test_live_preset_uses_patch_without_modifying_saved_profile():
    calls = []
    class API:
        def request(self, path, body=None, **kwargs):
            calls.append((path, body, kwargs))
            if path == '/sync/settings': return {'id': 'command'}
            return {'state': 'completed'}
    assert 'saved profiles are unchanged' in deck.control(API(), 'settings', preset='dimming-on')
    assert calls == [('/sync/settings', {'follow_brightness': True}, {'method': 'PATCH'}),
                     ('/sync/commands/command', None, {})]


def test_refresh_only_uses_coordinated_source_endpoint():
    calls = []
    class API:
        def request(self, path, body=None):
            calls.append(path)
            return {'id': 'command'} if path == '/sync/refresh-sources' else {'state': 'completed'}
    assert 'refreshed' in deck.control(API(), 'refresh')
    assert calls == ['/sync/refresh-sources', '/sync/commands/command']


def test_unknown_preset_is_rejected_before_any_request():
    class API:
        def request(self, *args, **kwargs):
            pytest.fail('Invalid preset must not send anything')
    with pytest.raises(deck.ControlError, match='supported'):
        deck.control(API(), 'settings', preset='invalid')


def test_stop_api_requests_native_drain_and_requires_connection_refusal():
    clock = Clock()
    with patch.object(deck.Path, 'is_dir', return_value=True), patch.object(deck.subprocess, 'run') as run, \
         patch.object(deck.socket, 'create_connection', side_effect=[TimeoutError(), ConnectionRefusedError()]):
        assert 'stopped' in deck.stop_service(clock=clock, sleep=clock.sleep)
    assert run.call_args.args[0][-1] == 'melkvisualsync://stop-api'
    assert clock.now > 0  # The timeout alone did not report stopped.


def test_stop_api_does_not_kill_a_server_after_confirmation_timeout():
    clock = Clock()
    with patch.object(deck.Path, 'is_dir', return_value=True), patch.object(deck.subprocess, 'run') as run, \
         patch.object(deck.socket, 'create_connection', side_effect=TimeoutError()):
        with pytest.raises(deck.ControlError, match='no direct shutdown fallback'):
            deck.stop_service(clock=clock, sleep=clock.sleep)
    assert run.call_count == 1


def test_dial_queues_relative_input_without_reading_stale_status_or_starting():
    calls = []
    class API:
        def request(self, path, body=None):
            calls.append((path, body))
            return {'status': 'queued'}
    assert 'queued' in deck.dial(API(), 'adjust', 'brightness', -1)
    assert calls == [('/sync/adjust', {'field': 'brightness', 'steps': -1})]


def test_dial_press_reads_a_value_without_changing_settings():
    class API:
        def request(self, path, body=None):
            assert path == '/sync/status' and body is None
            return {'available': True, 'status': {'settings': {'saturation': 1.5}}}
    assert deck.dial(API(), 'value', 'saturation') == 'Saturation: 150%'
