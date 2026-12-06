"""Validate and identify the Apple Silicon CEF distribution used by Suye."""

import hashlib
from pathlib import Path
import re
import subprocess
import urllib.parse


SOURCE = 'https://cef-builds.spotifycdn.com/'
PLATFORM = 'macosarm64'
CHROMIUM_VERSION = r'\d+\.\d+\.\d+\.\d+'
CEF_VERSION = re.compile(rf'(\d+\.\d+\.\d+)\+g[0-9a-f]+\+chromium-({CHROMIUM_VERSION})')
FRAMEWORK = Path('Chromium Embedded Framework.framework/Chromium Embedded Framework')
MEDIA = 'h264-aac'
ARCHIVE_SUFFIXES = ('.tar.bz2', '.tar.xz')


def parse_version(version, chromium=None):
    match = CEF_VERSION.fullmatch(version)
    if not match or (chromium is not None and match[2] != chromium):
        raise ValueError(f'Inconsistent CEF and Chromium versions: {version}, {chromium}')
    chromium = match[2]
    key = tuple(map(int, chromium.split('.'))), tuple(map(int, match[1].split('.')))
    return chromium, key


def is_media_build(lock):
    return lock.get('media') == MEDIA


def archive_distribution(name):
    for suffix in ARCHIVE_SUFFIXES:
        if name.endswith(suffix):
            return name.removesuffix(suffix)
    raise ValueError('Expected a CEF tar.bz2 or tar.xz archive.')


def validate_lock(lock, *, allow_local=False):
    version = lock['version']
    parse_version(version, lock['chromium'])
    if lock['platform'] != PLATFORM or archive_distribution(lock['archive']) != f'cef_binary_{version}_{PLATFORM}_minimal':
        raise ValueError('Expected the matching CEF minimal distribution for macosarm64.')
    if not is_media_build(lock):
        if lock.get('media') is not None or lock['source'] != SOURCE or not re.fullmatch(r'[0-9a-f]{40}', lock['sha1']):
            raise ValueError('Expected the pinned official CEF distribution or a verified media build.')
        return
    if not (allow_local and lock['source'] is None):
        if lock['source'] is None:
            raise ValueError('A local media lock requires --cef-archive and cannot be applied or released.')
        source = urllib.parse.urlsplit(lock['source'])
        if (source.scheme != 'https' or not source.hostname or source.username is not None
                or source.query or source.fragment or not source.path.endswith('/') or lock['source'] == SOURCE):
            raise ValueError('A media build needs a separate HTTPS directory serving the pinned CEF archive.')
    if not re.fullmatch(r'[0-9a-f]{64}', lock['sha256']) or not re.fullmatch(
        r'[0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}', lock['frameworkUUID']
    ):
        raise ValueError('A media build needs the archive SHA-256 and arm64 framework UUID.')


def archive_checksum(path, algorithm):
    digest = hashlib.new(algorithm)
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def framework_uuid(binary):
    output = subprocess.check_output(['xcrun', 'dwarfdump', '--uuid', str(binary)], text=True)
    match = re.search(r'^UUID: ([0-9A-F-]+) \(arm64\)', output, re.MULTILINE)
    if not match:
        raise ValueError(f'CEF framework has no arm64 Mach-O UUID: {binary}')
    return match[1]


def verify_framework(binary, lock):
    if is_media_build(lock) and framework_uuid(binary) != lock['frameworkUUID']:
        raise ValueError(f'CEF framework differs from the locked H.264/AAC build: {binary}')
