#!/usr/bin/env python3
"""Check for a stable CEF upgrade for Apple Silicon, or validate and apply it."""

import argparse
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request


ROOT = Path(__file__).resolve().parents[1]
LOCK = Path('Resources/CEF.lock.json')
SOURCE = 'https://cef-builds.spotifycdn.com/'
CHROME_STABLE = ('https://versionhistory.googleapis.com/v1/chrome/platforms/mac_arm64/channels/'
                 'stable/versions/all/releases?filter=fraction%3D1%2Cendtime%3Dnone&orderBy=version%20desc&pageSize=1')
PLATFORM = 'macosarm64'
CHROMIUM_VERSION = r'\d+\.\d+\.\d+\.\d+'
CEF_VERSION = re.compile(rf'(\d+\.\d+\.\d+)\+g[0-9a-f]+\+chromium-({CHROMIUM_VERSION})')


def parse_version(version, chromium=None):
    match = CEF_VERSION.fullmatch(version)
    if not match or (chromium is not None and match[2] != chromium):
        raise ValueError(f'Inconsistent CEF and Chromium versions: {version}, {chromium}')
    chromium = match[2]
    key = tuple(map(int, chromium.split('.'))), tuple(map(int, match[1].split('.')))
    return chromium, key


def stable_candidate(index, current):
    if current['source'] != SOURCE or current['platform'] != PLATFORM:
        raise ValueError('The existing lock does not use the official macosarm64 distribution.')
    _, pinned = parse_version(current['version'], current['chromium'])
    candidates = []
    for release in index[PLATFORM]['versions']:
        if release.get('channel') != 'stable':
            continue
        for package in release['files']:
            if package['type'] != 'minimal':
                continue
            version = release['cef_version']
            chromium, key = parse_version(version, release.get('chromium_version'))
            name = f'cef_binary_{version}_{PLATFORM}_minimal.tar.bz2'
            checksum = package['sha1']
            if package['name'] != name or not re.fullmatch(r'[a-fA-F0-9]{40}', checksum):
                raise ValueError(f'Invalid archive metadata for CEF {version}.')
            if version == current['version'] and checksum.lower() != current['sha1'].lower():
                raise ValueError(f'The upstream checksum changed for the pinned CEF {version}.')
            candidates.append((key, {
                'version': version,
                'chromium': chromium,
                'platform': PLATFORM,
                'archive': name,
                'sha1': checksum.lower(),
                'source': SOURCE,
            }))
    if not candidates:
        raise ValueError('The official index contains no stable macosarm64 minimal packages.')
    key, candidate = max(candidates, key=lambda entry: entry[0])
    return candidate if key > pinned else None


def read_index(path):
    if path:
        return json.loads(path.read_bytes())
    with urllib.request.urlopen(SOURCE + 'index.json', timeout=30) as response:
        return json.load(response)


def chrome_stable_version():
    with urllib.request.urlopen(CHROME_STABLE, timeout=30) as response:
        releases = json.load(response)['releases']
    if len(releases) != 1:
        raise ValueError('Google VersionHistory did not identify the current Chrome Stable rollout.')
    release = releases[0]
    version = release['version']
    if (release['fraction'] != 1 or release['serving'].get('endTime')
            or not re.fullmatch(CHROMIUM_VERSION, version)):
        raise ValueError('Invalid Chrome Stable release metadata from Google VersionHistory.')
    return version


def verify_release_version(current, candidate, chrome):
    if candidate is not None:
        raise ValueError(f"Stable CEF {candidate['chromium']} is available. Run scripts/update-cef.py --apply before releasing.")
    if tuple(map(int, current['chromium'].split('.'))) < tuple(map(int, chrome.split('.'))):
        raise ValueError(f"Chrome Stable {chrome} is ahead of the latest verified macosarm64 CEF ({current['chromium']}).")


def write_lock(path, candidate):
    with tempfile.TemporaryDirectory(prefix='.cef-lock-', dir=path.parent) as temporary:
        staged = Path(temporary) / path.name
        staged.write_text(json.dumps(candidate, indent=2) + '\n', encoding='utf-8')
        staged.replace(path)


def validate_and_apply(original, candidate):
    build = ROOT / '.build'
    build.mkdir(exist_ok=True)
    with (build / 'cef-update.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if (ROOT / LOCK).read_bytes() != original:
            raise ValueError('The lock changed during the update. Run the check again.')
        vendor = ROOT / '.vendor'
        vendor.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(prefix='suye-cef-update-') as temporary:
            staging = Path(temporary)
            for directory in ('Resources', 'Sources', 'Tests', 'scripts'):
                shutil.copytree(ROOT / directory, staging / directory)
            (staging / '.vendor').symlink_to(vendor, target_is_directory=True)
            write_lock(staging / LOCK, candidate)
            subprocess.run([sys.executable, 'scripts/build.py', '--check'], cwd=staging, check=True)
            subprocess.run(['scripts/test.sh'], cwd=staging, check=True)
        if (ROOT / LOCK).read_bytes() != original:
            raise ValueError('The lock changed during validation. The candidate was not applied.')
        write_lock(ROOT / LOCK, candidate)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--index', type=Path, help='Use a local copy of the official index')
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--apply', action='store_true', help='Apply after isolated native checks pass')
    mode.add_argument('--write-candidate', type=Path, metavar='FILE',
                      help='Write an untested candidate to FILE for CI validation')
    mode.add_argument('--release-check', action='store_true',
                      help='Require current production Chrome and stable CEF patch levels')
    options = parser.parse_args()
    try:
        original = (ROOT / LOCK).read_bytes()
        current = json.loads(original)
        print(f"Locked Chromium {current['chromium']} (CEF {current['version']})", flush=True)
        candidate = stable_candidate(read_index(options.index), current)
        if options.release_check:
            chrome = chrome_stable_version()
            print(f'Chrome Stable for Apple Silicon at full rollout: {chrome}', flush=True)
            verify_release_version(current, candidate, chrome)
        if candidate is None:
            print('No newer stable CEF package for macosarm64.')
            return 0
        print(f"Candidate Chromium {candidate['chromium']} (CEF {candidate['version']})", flush=True)
        if options.apply:
            validate_and_apply(original, candidate)
            print(f'Updated {LOCK} after native checks passed.')
        elif options.write_candidate:
            write_lock(options.write_candidate, candidate)
        return 0
    except (KeyError, TypeError, ValueError, OSError, subprocess.CalledProcessError) as error:
        print(f'CEF update failed: {error}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
