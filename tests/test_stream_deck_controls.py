import importlib.util
from pathlib import Path
import pytest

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
