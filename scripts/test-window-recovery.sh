#!/bin/bash
# Strands the test fixture's window off-screen and checks that Miri's own recovery brings it back.
# It moves only the fixture window. Without an Accessibility grant it reports a skip, never a pass.
set -euo pipefail
caller_pwd="$PWD"
cd "$(dirname "$0")/.."
CALLER_PWD="$caller_pwd" exec python3 - "$@" <<'PY'
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

def resolve_input_path(raw: str) -> Path:
    path = Path(raw)
    if path.is_absolute():
        return path
    return Path(os.environ.get('CALLER_PWD', str(Path.cwd()))) / path

parser = argparse.ArgumentParser(
    prog='scripts/test-window-recovery.sh',
    description='Run the window-recovery selftest against a built Miri bundle.',
)
parser.add_argument(
    '--release',
    action='store_true',
    help='Verify the stable Miri.app bundle instead of Miri Developer.app.',
)
parser.add_argument('--app', type=resolve_input_path, default=None, help='Path to the .app bundle to verify.')
parser.add_argument('--fixture', type=resolve_input_path, default=None, help='Path to the AXFixture binary.')
args = parser.parse_args()

root = Path.cwd()
if args.release:
    app = args.app or (root / '.build/app/Miri.app')
    app_label = 'Miri'
    default_fixture = root / '.build/release/AXFixture'
    build_hint = 'Run scripts/build-app.sh --release first'
else:
    app = args.app or (root / '.build/app/Miri Developer.app')
    app_label = 'Miri Developer'
    default_fixture = root / '.build/debug/AXFixture'
    build_hint = 'Run scripts/build-app.sh first'

if args.fixture is not None:
    fixture = args.fixture
elif default_fixture.is_file():
    fixture = default_fixture
else:
    cfg = ['swift', 'build', '-c', 'release', '--show-bin-path'] if args.release else ['swift', 'build', '--show-bin-path']
    fixture = Path(subprocess.check_output(cfg, text=True, timeout=20).strip()) / 'AXFixture'

assert app.is_dir() and fixture.is_file(), build_hint
evidence = Path(tempfile.mkdtemp(prefix='miri-recovery-', dir='/tmp'))
ready = evidence / 'fixture.pid'
report = evidence / 'recovery.json'
fixture_process = subprocess.Popen([str(fixture), '--ready-file', str(ready)],
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    end = time.monotonic() + 10
    while not ready.exists():
        assert fixture_process.poll() is None and time.monotonic() < end, 'The fixture did not start'
        time.sleep(.02)
    target = int(ready.read_text())
    launch = subprocess.run(['open', '-n', '-W', str(app), '--args', '--recovery-selftest', str(report),
                             '--target-pid', str(target)], capture_output=True, text=True, timeout=30)
    # `open -W` fails this way when the app exits before LaunchServices starts
    # waiting for it. The app has finished, so its report decides the result.
    exited_early = 'kevent() failed: No such process' in launch.stderr
    assert launch.returncode == 0 or exited_early, (
        f'LaunchServices failed with exit code {launch.returncode}: {launch.stderr.strip()}')
    end = time.monotonic() + 10
    while not report.exists() and time.monotonic() < end:
        time.sleep(.05)
    result = json.loads(report.read_text())
    assert result['schemaVersion'] == 1
    if not result['trusted']:
        print(f'skipped-ungranted. Window recovery needs the {app_label} Accessibility grant.')
    else:
        assert 'failure' not in result, result.get('failure')
        assert result['strandedNeededRecovery'] is True, f'The fixture was not stranded: {result}'
        assert result['recoveredIsReachable'] is True, f'The fixture stayed stranded: {result}'
        assert result['summary'] == {'checked': 1, 'moved': 1}, result['summary']
        print(f"recovered. Stranded at {result['stranded']}, recovered to {result['recovered']}.")
    print(f'Evidence {evidence}')
finally:
    fixture_process.terminate()
    try:
        fixture_process.wait(timeout=3)
    except subprocess.TimeoutExpired:
        fixture_process.kill()
PY
