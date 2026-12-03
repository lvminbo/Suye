#!/usr/bin/env python3
"""Exercise the real Chromium bookmark service with disposable SUYE QA data."""
import argparse
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument('--app', required=True, type=Path, help='App built with scripts/build.py --bookmark-qa')
args = parser.parse_args()
app = args.app.resolve()
info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
if not info.get('CFBundleIdentifier', '').endswith('.qa'):
    parser.error('Only an isolated QA bundle is allowed; production apps are rejected.')
profile = Path(tempfile.mkdtemp(prefix='suye-bookmark-integration-'))
legacy = [
    {'id': '11111111-1111-1111-1111-111111111111', 'title': '旧资料', 'url': 'https://example.org/legacy', 'folder': '旧目录/资料'},
    {'id': '22222222-2222-2222-2222-222222222222', 'title': '另一个位置', 'url': 'https://example.org/legacy', 'folder': '另外目录'},
]
(profile / 'Library.json').write_text(json.dumps({'bookmarks': legacy, 'history': []}))
for phase in ('seed', 'verify'):
    with (profile / (phase + '.log')).open('w') as log:
        subprocess.run([str(app / 'Contents/MacOS' / info['CFBundleExecutable']), '--profile=' + str(profile), '--bookmark-runtime-qa=' + phase],
                       stdout=log, stderr=subprocess.STDOUT, timeout=180, check=True)
    report = json.loads((profile / ('BookmarkQA-' + phase + '.json')).read_text())
    if report.get('passed') is not True:
        raise SystemExit(f'FAIL {phase}: {report}; artifacts: {profile}')
    assert report['serviceWindow'] == {'hostCount': 1, 'visible': False, 'everVisible': False, 'everActive': False, 'chromeStyle': False}, report
    assert report['unexpectedVisibleWindows'] == [], report
    print(f'PASS {phase}: {report}', flush=True)
library = json.loads((profile / 'Library.json').read_text())
assert not library['bookmarks'], 'The live library must not duplicate Chromium bookmarks'
stored = json.loads((profile / 'Chromium-Suye/Default/Bookmarks').read_text())
def links(node):
    return int(node.get('type') == 'url') + sum(links(child) for child in node.get('children', []))
assert sum(links(node) for node in stored['roots'].values()) == 7
sessions = profile / 'Chromium-Suye/Default/Sessions'
service_url = b'chrome-extension://oganbhgoofhefgfffdaafdgipghonoke/bridge.html'
assert not any(service_url in session.read_bytes() for session in sessions.glob('*') if session.is_file()), 'The internal service page must stay out of Chromium session restore'
print('PASS: real Chromium file contains seven bookmarks, including Chrome local/account entries and a blank title; SUYE library contains no live copies')
print(f'Test artifacts: {profile}')
