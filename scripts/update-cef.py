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
import tarfile
import tempfile
import urllib.request

from cef_dependency import (CHROMIUM_VERSION, FRAMEWORK, MEDIA, PLATFORM, SOURCE,
                            archive_checksum, framework_uuid, is_media_build, parse_version, validate_lock)

ROOT = Path(__file__).resolve().parents[1]
LOCK = Path('Resources/CEF.lock.json')
CHROME_STABLE = ('https://versionhistory.googleapis.com/v1/chrome/platforms/mac_arm64/channels/'
                 'stable/versions/all/releases?filter=fraction%3D1%2Cendtime%3Dnone&orderBy=version%20desc&pageSize=1')
def stable_candidate(index, current, *, require_current=False):
    validate_lock(current)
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
            if not is_media_build(current) and version == current['version'] and checksum.lower() != current['sha1'].lower():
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
    if require_current and key <= pinned and not any(item['version'] == current['version'] for _, item in candidates):
        raise ValueError(f"The pinned CEF {current['version']} has no matching official stable macosarm64 version.")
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
        raise ValueError(f"Stable CEF {candidate['chromium']} is available. Verify and lock its H.264/AAC build before releasing.")
    if tuple(map(int, current['chromium'].split('.'))) < tuple(map(int, chrome.split('.'))):
        raise ValueError(f"Chrome Stable {chrome} is ahead of the latest verified macosarm64 CEF ({current['chromium']}).")


def media_lock(archive, source):
    distribution = archive.name.removesuffix('.tar.bz2')
    version = distribution.removeprefix('cef_binary_').removesuffix(f'_{PLATFORM}_minimal')
    chromium, _ = parse_version(version)
    candidate = {'version': version, 'chromium': chromium, 'platform': PLATFORM,
                 'archive': archive.name, 'source': source, 'media': MEDIA,
                 'sha256': archive_checksum(archive, 'sha256')}
    with tarfile.open(archive) as package, tempfile.TemporaryDirectory(prefix='suye-cef-media-') as temp:
        member = package.getmember(str(Path(distribution) / 'Release' / FRAMEWORK))
        if not member.isfile():
            raise ValueError('Expected a macOS minimal archive with a flat Chromium framework.')
        binary = Path(temp) / FRAMEWORK.name
        with package.extractfile(member) as stream, binary.open('wb') as output:
            shutil.copyfileobj(stream, output)
        candidate['frameworkUUID'] = framework_uuid(binary)
    validate_lock(candidate, allow_local=source is None)
    return candidate


def write_lock(path, candidate):
    with tempfile.TemporaryDirectory(prefix='.cef-lock-', dir=path.parent) as temporary:
        staged = Path(temporary) / path.name
        staged.write_text(json.dumps(candidate, indent=2) + '\n', encoding='utf-8')
        staged.replace(path)


def validate_and_apply(original, candidate):
    validate_lock(candidate)
    current = json.loads(original)
    if is_media_build(current) and not is_media_build(candidate):
        raise ValueError('A Spotify CEF package would drop H.264/AAC support.')
    if parse_version(candidate['version'])[1] < parse_version(current['version'])[1]:
        raise ValueError('The candidate would downgrade CEF.')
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
            shutil.copy2(ROOT / 'LICENSE', staging / 'LICENSE')
            (staging / '.vendor').symlink_to(vendor, target_is_directory=True)
            write_lock(staging / LOCK, candidate)
            subprocess.run([sys.executable, 'scripts/build.py', '--check'], cwd=staging, check=True)
            subprocess.run(['scripts/test.sh'], cwd=staging, check=True)
            if is_media_build(candidate):
                app = staging / 'Media QA.app'
                env = dict(os.environ, SUYE_APP_PATH=str(app))
                subprocess.run([sys.executable, 'scripts/build.py', '--qa', '--local-install'],
                               cwd=staging, env=env, check=True)
                subprocess.run([sys.executable, 'scripts/verify-media.py', app], cwd=staging, check=True)
        if (ROOT / LOCK).read_bytes() != original:
            raise ValueError('The lock changed during validation. The candidate was not applied.')
        write_lock(ROOT / LOCK, candidate)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--index', type=Path, help='Use a local copy of the official index')
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--apply', action='store_true', help='Apply after isolated native checks pass')
    mode.add_argument('--apply-media-lock', type=Path, help='Verify and apply a candidate H.264/AAC lock')
    mode.add_argument('--create-media-lock', type=Path, metavar='ARCHIVE', help='Record a custom minimal archive for local validation')
    mode.add_argument('--write-candidate', type=Path, metavar='FILE',
                      help='Write an untested candidate to FILE for CI validation')
    mode.add_argument('--release-check', action='store_true',
                      help='Require current production Chrome and stable CEF patch levels')
    parser.add_argument('--source', help='HTTPS archive directory. Omit for local verification only.')
    parser.add_argument('--output', type=Path, help='New file for the candidate media lock')
    options = parser.parse_args()
    if options.create_media_lock and options.output is None:
        parser.error('--create-media-lock requires --output.')
    if not options.create_media_lock and (options.source or options.output):
        parser.error('--source and --output require --create-media-lock.')
    try:
        original = (ROOT / LOCK).read_bytes()
        current = json.loads(original)
        validate_lock(current)
        if options.create_media_lock:
            candidate = media_lock(options.create_media_lock, options.source)
            with options.output.open('x') as output:
                output.write(json.dumps(candidate, indent=2) + '\n')
            return 0
        if options.apply_media_lock:
            candidate = json.loads(options.apply_media_lock.read_bytes())
            if not is_media_build(candidate):
                raise ValueError('Expected an H.264/AAC media lock.')
            validate_and_apply(original, candidate)
            print(f'Updated {LOCK} after native checks and signed-app playback passed.')
            return 0
        print(f"Locked Chromium {current['chromium']} (CEF {current['version']})", flush=True)
        if options.release_check and not is_media_build(current):
            raise ValueError('Releases require a verified H.264/AAC CEF build. Apply a media lock before releasing.')
        candidate = stable_candidate(read_index(options.index), current, require_current=options.release_check)
        if options.release_check:
            chrome = chrome_stable_version()
            print(f'Chrome Stable for Apple Silicon at full rollout: {chrome}', flush=True)
            verify_release_version(current, candidate, chrome)
        if candidate is None:
            print('No newer stable CEF package for macosarm64.')
            return 0
        print(f"Candidate Chromium {candidate['chromium']} (CEF {candidate['version']})", flush=True)
        if is_media_build(current):
            message = 'Build and verify the H.264/AAC package for this version, then use --apply-media-lock.'
            if options.apply:
                raise ValueError(message)
            print(message)
            return 0
        if options.apply:
            validate_and_apply(original, candidate)
            print(f'Updated {LOCK} after native checks passed.')
        elif options.write_candidate:
            write_lock(options.write_candidate, candidate)
        return 0
    except (KeyError, TypeError, ValueError, OSError, tarfile.TarError, subprocess.CalledProcessError) as error:
        print(f'CEF update failed: {error}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
