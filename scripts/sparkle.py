"""Pinned Sparkle distribution and update configuration for Suye builds."""
import base64
import binascii
import fcntl
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
from urllib.parse import urlsplit
from urllib.request import urlopen
import xml.etree.ElementTree as ET


RELEASES_URL = 'https://github.com/lvminbo/Suye/releases'
RELEASE_FEED = RELEASES_URL + '/latest/download/appcast.xml'
RELEASE_KEY_ACCOUNT = 'suye-release'
RELEASE_PUBLIC_KEY = 'w1NFolRbUmYzR4QC0h6xeY9NS2rALAhNpkthQZgBoP8='
APPCAST_NS = {'sparkle': 'http://www.andymatuschak.org/xml-namespaces/sparkle'}


def appcast_archive_signature(appcast, archive, version, build_number, download_url):
    root = ET.parse(appcast).getroot()
    items = root.findall('channel/item')
    if len(items) != 1:
        raise ValueError('Expected one release entry in the staged appcast.')
    item = items[0]
    enclosure = item.find('enclosure')
    if (item.findtext('sparkle:version', namespaces=APPCAST_NS) != str(build_number)
            or item.findtext('sparkle:shortVersionString', namespaces=APPCAST_NS) != version
            or item.findtext('sparkle:hardwareRequirements', namespaces=APPCAST_NS) != 'arm64'
            or enclosure is None or enclosure.get('url') != download_url
            or enclosure.get('length') != str(archive.stat().st_size)):
        raise ValueError('The appcast version, architecture, URL or size does not match the staged update archive.')
    signature = enclosure.get('{' + APPCAST_NS['sparkle'] + '}edSignature')
    if not signature:
        raise ValueError('The staged update archive is missing an EdDSA signature.')
    return signature


def update_configuration(feed_url, public_key, *, qa=False):
    if feed_url is None and public_key is None:
        if qa:
            raise ValueError('Update QA requires a feed URL and EdDSA public key.')
        return {}
    if not feed_url or not public_key:
        raise ValueError('Set both the update feed URL and EdDSA public key.')
    if any(character.isspace() for character in feed_url):
        raise ValueError('The update feed URL must not contain whitespace.')
    url = urlsplit(feed_url)
    _ = url.port  # Validate the port if present.
    loopback = qa and url.scheme == 'http' and url.hostname in ('127.0.0.1', 'localhost', '::1')
    if (not (url.scheme == 'https' or loopback) or not url.hostname or url.username is not None
            or url.password is not None or url.fragment):
        raise ValueError('The update feed must use HTTPS. Update QA also accepts HTTP on loopback.')
    try:
        key = base64.b64decode(public_key, validate=True)
    except (binascii.Error, ValueError) as error:
        raise ValueError('Invalid base64 EdDSA public key.') from error
    if len(key) != 32 or base64.b64encode(key).decode('ascii') != public_key:
        raise ValueError('Expected a 32-byte EdDSA public key in canonical base64.')

    return {
        'SUFeedURL': feed_url,
        'SUPublicEDKey': public_key,
        'SUVerifyUpdateBeforeExtraction': True,
        'SURequireSignedFeed': True,
        'SUSignedFeedFailureExpirationInterval': 0,
        'SUEnableAutomaticChecks': True,
        'SUScheduledCheckInterval': 86400,
        'SUAllowsAutomaticUpdates': True,
        'SUAutomaticallyUpdate': False,
        'SUSendProfileInfo': False,
        **({'NSAppTransportSecurity': {'NSAllowsLocalNetworking': True}} if loopback else {}),
    }


def prepare_sparkle(root):
    lock = json.loads((root / 'Resources/Sparkle.lock.json').read_text())
    vendor = root / '.vendor'
    vendor.mkdir(exist_ok=True)
    distribution = vendor / f"sparkle-{lock['version']}-{lock['sha256'][:12]}"
    with (vendor / 'sparkle.lock').open('a') as cache_lock:
        fcntl.flock(cache_lock, fcntl.LOCK_EX)
        if distribution.is_dir():
            return distribution
        with tempfile.TemporaryDirectory(prefix='sparkle-', dir=vendor) as directory:
            staging = Path(directory)
            archive = staging / lock['archive']
            print(f"Downloading pinned Sparkle {lock['version']}…", flush=True)
            with urlopen(lock['url'], timeout=60) as source, archive.open('wb') as destination:
                shutil.copyfileobj(source, destination)
            if hashlib.sha256(archive.read_bytes()).hexdigest() != lock['sha256']:
                raise ValueError('Sparkle archive checksum mismatch.')
            extracted = staging / 'extracted'
            extracted.mkdir()
            subprocess.run(['/usr/bin/tar', '-xf', archive, '-C', extracted], check=True)
            extracted.rename(distribution)
    return distribution


def embed_sparkle(distribution, contents):
    framework = contents / 'Frameworks/Sparkle.framework'
    if framework.exists():
        shutil.rmtree(framework)
    shutil.copytree(distribution / framework.name, framework, symlinks=True)
    shutil.copyfile(distribution / 'LICENSE', contents / 'Resources/Sparkle-LICENSE.txt')
    # Suye's main application uses Hardened Runtime and CEF retains its own sandbox.
    # Sparkle's optional XPC wrappers are only needed with the macOS App Sandbox.
    services = framework / 'Versions/Current/XPCServices'
    if services.is_dir():
        shutil.rmtree(services)
    service_link = framework / 'XPCServices'
    if service_link.is_symlink():
        service_link.unlink()
    return framework


def sign_sparkle(framework, signer, timestamp):
    version = (framework / 'Versions/Current').resolve()
    for component in (version / 'Autoupdate', version / 'Updater.app', framework):
        subprocess.run(['codesign', '--force', '--sign', signer, '--options', 'runtime',
                        *timestamp, component], check=True)
