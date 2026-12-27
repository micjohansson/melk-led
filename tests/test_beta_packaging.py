"""Local beta installation invariants, using temporary files and mocked tools."""
import importlib.util
from pathlib import Path
import plistlib
import shlex
import subprocess

import pytest

spec = importlib.util.spec_from_file_location("beta_packaging", Path(__file__).parents[1] / "scripts/package-visual-sync.py")
beta = importlib.util.module_from_spec(spec)
spec.loader.exec_module(beta)


@pytest.mark.parametrize('action,title', [('start', 'Start'), ('stop', 'Stop')])
def test_launcher_quotes_checkout_with_spaces_and_keeps_it_local(tmp_path, action, title, monkeypatch):
    checkout = tmp_path / "checkout with 'quotes' and spaces"
    (checkout / '.venv/bin').mkdir(parents=True)
    (checkout / '.venv/bin/python').touch()
    (checkout / 'scripts').mkdir()
    (checkout / 'scripts/macos-launchers.py').touch()
    support = tmp_path / 'Support'
    calls = []
    monkeypatch.setattr(beta, 'run', lambda *args: calls.append(args))
    beta.write_local_launcher(support, checkout)
    assert calls == [(checkout / '.venv/bin/python', checkout / 'scripts/macos-launchers.py',
                      'build', '--output', support, '--api-only', '--replace')]
    launcher = support / f'{title} LED API.command'
    command = launcher.read_text().split('exec ', 1)[1].strip()
    assert shlex.split(command) == [str(checkout / '.venv/bin/python'), str(checkout / 'scripts/macos-launchers.py'), action]
    assert launcher.stat().st_mode & 0o777 == 0o700


def test_installer_refuses_an_unrelated_existing_app(tmp_path):
    source = tmp_path / 'Source.app'
    destination = tmp_path / 'Applications' / beta.APP_NAME
    for app, bundle in [(source, beta.BUNDLE_ID), (destination, 'another.app')]:
        (app / 'Contents').mkdir(parents=True)
        (app / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': bundle}))
    with pytest.raises(RuntimeError, match='nothing was replaced'):
        beta.install(source, destination.parent, tmp_path / 'Support')
    assert beta.metadata(source)['CFBundleIdentifier'] == beta.BUNDLE_ID
    assert plistlib.loads((destination / 'Contents/Info.plist').read_bytes())['CFBundleIdentifier'] == 'another.app'


def test_signing_failure_leaves_installed_app_untouched(tmp_path, monkeypatch):
    import shutil
    source = tmp_path / 'Source.app'
    applications = tmp_path / 'Applications'
    destination = applications / beta.APP_NAME
    for app in [source, destination]:
        (app / 'Contents').mkdir(parents=True)
        (app / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': beta.BUNDLE_ID}))
    (destination / 'previous-marker').write_text('keep')
    monkeypatch.setattr(beta, 'write_local_launcher', lambda *_: None)
    def run(*args):
        if args[0] == '/usr/bin/ditto':
            shutil.copytree(args[1], args[2])
        else:
            raise subprocess.CalledProcessError(1, args)
    monkeypatch.setattr(beta, 'run', run)
    with pytest.raises(subprocess.CalledProcessError):
        beta.install(source, applications, tmp_path / 'Support')
    assert (destination / 'previous-marker').read_text() == 'keep'
