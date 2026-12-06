#!/usr/bin/env python3
"""Prepare the notarized Suye release and its signed Sparkle appcast locally."""

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import quote
import xml.etree.ElementTree as ET

from sparkle import (RELEASE_FEED, RELEASE_KEY_ACCOUNT, RELEASE_PUBLIC_KEY, RELEASES_URL,
                     appcast_archive_signature, prepare_sparkle)


ROOT = Path(__file__).resolve().parents[1]


def run(*command):
    subprocess.run(command, cwd=ROOT, check=True)


def prepare_release(options):
    build = (sys.executable, 'scripts/build.py')
    tag = subprocess.check_output((*build, '--print-release-tag'), cwd=ROOT, text=True).strip()
    version = tag.removeprefix('v')
    if options.build_tag:
        tag = f'{tag}+{options.build_number}'
    destination = ROOT / 'dist' / tag
    if destination.exists():
        raise ValueError(f'Release artifacts already exist in {destination}.')
    profile = options.icloud_profile.expanduser().resolve(strict=True)
    notes = options.notes.expanduser().read_text(encoding='utf-8') if options.notes else None
    sparkle = prepare_sparkle(ROOT) / 'bin'
    key_arguments = ('--account', RELEASE_KEY_ACCOUNT)
    public_key = subprocess.check_output([sparkle / 'generate_keys', *key_arguments, '-p'], text=True).strip()
    if public_key != RELEASE_PUBLIC_KEY:
        raise ValueError('The Sparkle key in the login Keychain differs from the public release key.')

    destination.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.suye-staged-', dir=destination.parent) as staging:
        staging = Path(staging)
        release = staging / tag
        tab_sync = ('--enable-icloud-tab-sync',) if options.enable_icloud_tab_sync else ()
        run(*build, '--notarize', options.notary_profile, '--build-number', str(options.build_number),
            '--icloud-profile', profile, '--update-feed-url', RELEASE_FEED, '--update-public-key', public_key,
            '--release-output', release, *tab_sync)
        archive = release / f'SUYE-{version}-{options.build_number}-arm64-notarized.zip'
        feed_input = staging / 'appcast-input'
        feed_input.mkdir()
        os.link(archive, feed_input / archive.name)
        if notes is not None:
            (feed_input / archive.with_suffix('.txt').name).write_text(notes, encoding='utf-8')
        download_prefix = f'{RELEASES_URL}/download/{quote(tag, safe="")}/'
        appcast = feed_input / 'appcast.xml'
        run(sparkle / 'generate_appcast', *key_arguments, '--download-url-prefix', download_prefix,
            '--maximum-deltas', '0', '--embed-release-notes', '-o', appcast, feed_input)
        signature = appcast_archive_signature(appcast, archive, version, options.build_number,
                                              download_prefix + archive.name)
        run(sparkle / 'sign_update', *key_arguments, '--verify', appcast)
        run(sparkle / 'sign_update', *key_arguments, '--verify', archive, signature)
        shutil.move(str(appcast), release / appcast.name)
        release.rename(destination)
    print(f'Prepared and verified {tag}: {destination}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-number', type=int, required=True)
    parser.add_argument('--build-tag', action='store_true', help='Append +BUILD to the Git tag for a new build of the same version')
    parser.add_argument('--icloud-profile', type=Path, default=os.environ.get('SUYE_ICLOUD_PROFILE'))
    parser.add_argument('--notary-profile', default='suye-notary')
    parser.add_argument('--enable-icloud-tab-sync', action='store_true', help='Enable tab sync after the CloudKit tab schema is deployed')
    parser.add_argument('--notes', type=Path, help='UTF-8 release notes to embed in the signed appcast')
    options = parser.parse_args()
    if options.build_number < 1:
        parser.error('--build-number must be a positive integer.')
    if options.icloud_profile is None:
        parser.error('Provide the Developer ID CloudKit profile with --icloud-profile or SUYE_ICLOUD_PROFILE.')
    try:
        prepare_release(options)
    except (OSError, ValueError, ET.ParseError, subprocess.CalledProcessError) as error:
        sys.exit(f'Release preparation failed: {error}')


if __name__ == '__main__':
    main()
