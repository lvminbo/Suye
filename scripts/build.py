#!/usr/bin/env python3
"""Build the native arm64 application with pinned CEF and Sparkle binaries."""
import argparse
import atexit
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import platform
import posixpath
import re
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import urllib.parse
import urllib.request
from signing import SigningError, requested_identity, resolve_identity, save_identity, signing_fingerprint
from sparkle import embed_sparkle, prepare_sparkle, sign_sparkle, update_configuration
from cef_dependency import FRAMEWORK, archive_checksum, archive_distribution, is_media_build, validate_lock, verify_framework

APP_NAME = 'SUYE'
APP_DISPLAY_NAME = 'Suye'
APP_BUNDLE_NAME = f'{APP_DISPLAY_NAME}.app'
HELPER_NAME = f'{APP_NAME} Helper'
RELEASE_VERSION = '1.0.11'
VERSION_PATTERN = r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)'

parser = argparse.ArgumentParser(description=__doc__)
mode = parser.add_mutually_exclusive_group()
mode.add_argument('--prepare-only', action='store_true', help='Download the pinned CEF and build its wrapper')
mode.add_argument('--check', action='store_true', help='Compile and link native sources and build icons without making an app bundle')
mode.add_argument('--print-release-tag', action='store_true', help='Print the Git tag for the selected public version and exit')
parser.add_argument('--export-cef-inputs', type=Path, metavar='DIR', help='Export the pinned CEF path and a wrapper copy to an empty test directory')
parser.add_argument('--cef-lock', type=Path, help='Use a candidate CEF lock for local validation')
parser.add_argument('--cef-archive', type=Path, help='Use a local archive matching the candidate CEF lock')
parser.add_argument('--qa', action='store_true')
parser.add_argument('--gesture-qa', action='store_true')
parser.add_argument('--bookmark-qa', action='store_true')
parser.add_argument('--update-qa', action='store_true', help='Build an isolated app for testing Sparkle updates')
parser.add_argument('--zip', action='store_true', help='Package a ZIP, including for releases with --notarize')
parser.add_argument('--notarize', metavar='KEYCHAIN_PROFILE', help='Sign, notarize and verify the release disk image')
parser.add_argument('--release-output', type=Path, help='Directory for the notarized release artifacts')
existing_app = parser.add_mutually_exclusive_group()
existing_app.add_argument('--notarize-app', type=Path, metavar='APP',
                          help='Use an existing Developer ID candidate with --notarize')
existing_app.add_argument('--dmg-app', type=Path, metavar='APP',
                          help='Make a signed DMG for local review from an existing Developer ID candidate')
parser.add_argument('--version', default=RELEASE_VERSION, help='Set the public version (major.minor.patch)')
parser.add_argument('--build-number', type=int, help='Set the integer bundle build number (local default: 4)')
parser.add_argument('--update-feed-url', help='Set the signed Sparkle appcast URL')
parser.add_argument('--update-public-key', help='Set the Sparkle EdDSA public key')
parser.add_argument('--development', action='store_true', help='Use incremental, unoptimized Swift compilation for local iteration')
parser.add_argument('--local-install', action='store_true', help='Sign a local app without contacting the secure timestamp service')
parser.add_argument('--sign-like', type=Path, metavar='APP',
                    help='Prefer the signing identity of an installed app for this build')
parser.add_argument('--reuse-icon-cache', action='store_true')
parser.add_argument('--icloud-profile', type=Path,
                    help='Developer ID distribution provisioning profile for iCloud bookmark sync')
parser.add_argument('--icloud-container',
                    help='iCloud container in the profile (default: iCloud.<bundle identifier>)')
parser.add_argument('--enable-icloud-tab-sync', action='store_true',
                    help='Enable tab sync after the CloudKit tab schema is deployed')
options = parser.parse_args()
if not re.fullmatch(VERSION_PATTERN, options.version):
    parser.error('--version must use major.minor.patch.')
if options.print_release_tag:
    print(f'v{options.version}')
    sys.exit(0)
if not (options.prepare_only or options.check or options.notarize_app or options.dmg_app):
    profile_environment = os.environ.get('SUYE_ICLOUD_PROFILE')
    options.icloud_profile = options.icloud_profile or (Path(profile_environment) if profile_environment else None)
    options.icloud_container = options.icloud_container or os.environ.get('SUYE_ICLOUD_CONTAINER')
if options.icloud_container and not options.icloud_profile:
    parser.error('--icloud-container requires --icloud-profile.')
if options.enable_icloud_tab_sync and not options.icloud_profile:
    parser.error('--enable-icloud-tab-sync requires --icloud-profile.')
if options.icloud_profile and (options.prepare_only or options.check or options.notarize_app or options.dmg_app):
    parser.error('--icloud-profile applies when building a new app bundle.')
if options.sign_like is not None:
    options.sign_like = options.sign_like.expanduser().absolute()
if options.export_cef_inputs and not options.prepare_only:
    parser.error('--export-cef-inputs requires --prepare-only.')
if (options.prepare_only or options.check) and (options.zip or options.qa or options.gesture_qa or options.bookmark_qa or options.update_qa):
    parser.error('Dependency preparation and compilation checks cannot be combined with app packaging options.')
if options.local_install and (options.prepare_only or options.check or options.notarize is not None or options.dmg_app or options.zip):
    parser.error('--local-install requires a local app build without release or archive options.')
if options.notarize is not None and (not options.notarize.strip() or options.prepare_only or options.check or options.qa or options.gesture_qa or options.bookmark_qa or options.update_qa or options.development):
    parser.error('--notarize requires a nonempty notarytool keychain profile and a production build.')
if options.notarize_app is not None and not options.notarize:
    parser.error('--notarize-app requires --notarize.')
if (options.cef_lock and (options.notarize or options.dmg_app)) or (options.cef_archive and not options.cef_lock):
    parser.error('Local CEF overrides require --cef-lock and are for validation builds.')
if options.release_output is not None and not options.notarize:
    parser.error('--release-output requires --notarize.')
if options.notarize and not options.notarize_app and options.build_number is None:
    parser.error('New notarized releases require an explicit, increasing --build-number.')
if options.dmg_app and (options.notarize or options.zip or options.prepare_only or options.check or options.qa
                        or options.gesture_qa or options.bookmark_qa or options.update_qa or options.development):
    parser.error('--dmg-app packages an existing app independently of build and notarization options.')
if options.update_qa and (options.qa or options.gesture_qa or options.bookmark_qa):
    parser.error('--update-qa uses its own app identity and profile.')
try:
    updater_plist = update_configuration(options.update_feed_url, options.update_public_key, qa=options.update_qa)
except ValueError as error:
    parser.error(str(error))
if updater_plist and not (options.update_qa or (options.notarize and not options.notarize_app)):
    parser.error('Update configuration requires a new notarized build or --update-qa.')
if updater_plist and options.build_number is None:
    parser.error('Update builds require an explicit, increasing --build-number.')
if options.build_number is None:
    options.build_number = 4
if options.build_number < 1:
    parser.error('--build-number must be a positive integer.')
if sys.platform != 'darwin' or platform.machine() != 'arm64':
    sys.exit(f'{APP_NAME} currently requires macOS on Apple Silicon, using a native arm64 Python and toolchain.')

ROOT = Path(__file__).resolve().parents[1]
cef_lock = options.cef_lock.resolve() if options.cef_lock else ROOT / 'Resources/CEF.lock.json'
local_cef_archive = options.cef_archive.resolve() if options.cef_archive else None
os.chdir(ROOT)
BUILD = ROOT / '.build'
RELEASE_OUTPUT = options.release_output.expanduser().resolve() if options.release_output else ROOT / 'dist'
if options.notarize and subprocess.call([sys.executable, 'scripts/update-cef.py', '--release-check']):
    sys.exit('Chromium release check failed. No notarization was submitted.')
BUILD.mkdir(exist_ok=True)
NATIVE = Path(tempfile.mkdtemp(prefix='suye-native-'))
atexit.register(shutil.rmtree, NATIVE, ignore_errors=True)
if not (options.prepare_only or options.check or options.notarize_app or options.dmg_app):
    try:
        signing_identity = resolve_identity(BUILD, signed_app=options.sign_like)
    except SigningError as error:
        sys.exit(str(error))
    if options.notarize and not signing_identity['name'].startswith('Developer ID Application: '):
        sys.exit('Notarized release builds require a Developer ID Application signing identity.')
    signer = signing_identity['sha1']
    developer_id = signing_identity['name'].startswith('Developer ID Application: ')
    print(f"Signing with: {signing_identity['name']} ({signer})", flush=True)
try:
    LOCK = json.loads(cef_lock.read_bytes())
    validate_lock(LOCK, allow_local=local_cef_archive is not None)
except (KeyError, OSError, TypeError, ValueError) as error:
    sys.exit(f'Invalid CEF lock: {error}')
VENDOR = ROOT / '.vendor'
DISTRIBUTION = archive_distribution(LOCK['archive'])
CHECKSUM = 'sha256' if is_media_build(LOCK) else 'sha1'
CEF_CACHE = VENDOR / 'cef-media' / LOCK[CHECKSUM] if is_media_build(LOCK) else VENDOR
CEF = CEF_CACHE / DISTRIBUTION
CEF_BUILD = BUILD / 'cef-versions' / (LOCK[CHECKSUM] if is_media_build(LOCK) else DISTRIBUTION)
MIN_MACOS = '14.0'

def run(*args):
    subprocess.run([str(a) for a in args], check=True)

def build_icons(resources, sdk):
    resources.mkdir(exist_ok=True)
    for icon in ('SuyeDusk', 'SuyeMist'):
        source_icon = ROOT / 'Resources/AppIcons' / (icon + '.png')
        packaged_icon = ROOT / 'Resources/AppIcons' / (icon + '.icns')
        output_icon = resources / (icon + '.icns')
        # Preserve the packaged artwork when the original PNG is unavailable.
        if not source_icon.exists() and packaged_icon.exists():
            shutil.copyfile(packaged_icon, output_icon)
            continue
        reuse_icons = options.reuse_icon_cache and not source_icon.exists()
        iconset = (BUILD if reuse_icons else NATIVE) / (icon + '.iconset')
        if reuse_icons:
            print(f'Using existing approved icon cache: {iconset}', flush=True)
        else:
            run('xcrun', 'swift', '-sdk', sdk, '-module-cache-path', NATIVE / 'modules',
                ROOT / 'scripts/make-icon.swift', source_icon, iconset)
        chunks = []
        for tag, name in ((b'icp4', 'icon_16x16.png'), (b'icp5', 'icon_32x32.png'),
                          (b'icp6', 'icon_32x32@2x.png'), (b'ic07', 'icon_128x128.png'),
                          (b'ic08', 'icon_256x256.png'), (b'ic09', 'icon_512x512.png'),
                          (b'ic10', 'icon_512x512@2x.png'), (b'ic11', 'icon_16x16@2x.png'),
                          (b'ic12', 'icon_32x32@2x.png'), (b'ic13', 'icon_128x128@2x.png'),
                          (b'ic14', 'icon_256x256@2x.png')):
            if reuse_icons and tag == b'ic10' and not (iconset / name).exists():
                continue  # Older caches may lack the 1024 px variant.
            image = (iconset / name).read_bytes()
            chunks.append(tag + struct.pack('>I', len(image) + 8) + image)
        payload = b''.join(chunks)
        output_icon.write_bytes(b'icns' + struct.pack('>I', len(payload) + 8) + payload)
    # The selected default icon is the dark blue-violet one.
    shutil.copyfile(resources / 'SuyeDusk.icns', resources / 'AppIcon.icns')

def clean_signing_metadata(path):
    for attribute in ('com.apple.FinderInfo', 'com.apple.ResourceFork'):
        run('xattr', '-dr', attribute, path)

def tool(name, bundled):
    result = os.environ.get(name.upper()) or shutil.which(name)
    if result: return result
    path = Path('/Applications/CLion.app/Contents/bin') / bundled
    if path.exists(): return str(path)
    sys.exit(f'{name} is required. Install it or set {name.upper()} to its path.')

def package_zip(app, archive):
    run('ditto', '-c', '-k', '--sequesterRsrc', '--keepParent', app, archive)

def verify_release_app(app):
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    if (info.get('CFBundleIdentifier') != 'app.pace.browser' or 'LSEnvironment' in info
            or info.get('CFBundleExecutable') != APP_NAME or info.get('SuyeChromiumVersion') != LOCK['chromium']):
        sys.exit(f'Expected a production Suye bundle with Chromium {LOCK["chromium"]}: {app}')
    requirement = ('anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists '
                   'and identifier "app.pace.browser"')
    run('codesign', '--verify', '--deep', '--strict', '-R', '=' + requirement, app)
    verify_framework(app / 'Contents/Frameworks' / FRAMEWORK, LOCK)
    return info

def release_paths(info, suffix):
    version = info.get('CFBundleShortVersionString', '')
    build_number = info.get('CFBundleVersion', '')
    if not re.fullmatch(VERSION_PATTERN, version) or not re.fullmatch(r'[1-9][0-9]*', build_number):
        sys.exit('Expected a release app with a valid version and positive integer build number.')
    archive = RELEASE_OUTPUT / f'{APP_NAME}-{version}-{build_number}-arm64-{suffix}'
    checksum = archive.with_name(archive.name + '.sha256')
    if archive.exists() or checksum.exists():
        sys.exit(f'Release artifacts already exist: {archive.name}. Use a new build number.')
    archive.parent.mkdir(parents=True, exist_ok=True)
    return archive, checksum

def save_release(staged_archive, archive, checksum):
    digest = hashlib.sha256()
    with staged_archive.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    staged_checksum = staged_archive.with_name(checksum.name)
    staged_checksum.write_text(f'{digest.hexdigest()}  {archive.name}\n', encoding='ascii')
    # Hard links publish the files without replacing an existing release.
    os.link(staged_archive, archive)
    try:
        os.link(staged_checksum, checksum)
    except OSError:
        archive.unlink()
        raise

def submit_notarization(submitted, keychain_profile):
    receipt = json.loads(subprocess.check_output(['xcrun', 'notarytool', 'submit', str(submitted),
        '--keychain-profile', keychain_profile, '--wait', '--output-format', 'json'], text=True))
    if receipt.get('status') != 'Accepted':
        sys.exit(f"Notarization {receipt.get('status', 'failed')}. Submission ID: {receipt.get('id', 'unavailable')}")
    print(f"Notarization accepted. Submission ID: {receipt['id']}", flush=True)

def notarized_zip(app, keychain_profile):
    archive, checksum = release_paths(verify_release_app(app), 'notarized.zip')
    submitted = NATIVE / 'submission.zip'
    package_zip(app, submitted)
    submit_notarization(submitted, keychain_profile)
    run('xcrun', 'stapler', 'staple', app)
    run('xcrun', 'stapler', 'validate', app)
    run('codesign', '--verify', '--deep', '--strict', app)
    run('spctl', '--assess', '--type', 'execute', app)
    with tempfile.TemporaryDirectory(prefix='suye-release-', dir=archive.parent) as staged:
        staged_archive = Path(staged) / archive.name
        package_zip(app, staged_archive)
        unpacked = NATIVE / 'verify-zip'
        run('ditto', '-x', '-k', staged_archive, unpacked)
        unpacked_app = unpacked / app.name
        verify_release_app(unpacked_app)
        run('xcrun', 'stapler', 'validate', unpacked_app)
        run('spctl', '--assess', '--type', 'execute', unpacked_app)
        save_release(staged_archive, archive, checksum)
    print(f'Verified notarized release: {archive}\nSHA-256: {checksum}')

def release_dmg(app, image_signer, keychain_profile=None):
    info = verify_release_app(app)
    archive, checksum = release_paths(info, 'notarized.dmg' if keychain_profile else 'signed.dmg')
    with tempfile.TemporaryDirectory(prefix='suye-release-', dir=archive.parent) as staged:
        image = Path(staged) / archive.name
        contents = NATIVE / 'install-image'
        contents.mkdir()
        run('ditto', app, contents / APP_BUNDLE_NAME)
        (contents / 'Applications').symlink_to('/Applications', target_is_directory=True)
        # Update the Finder layout's fixed-length UTF-16 app filename in the staged image.
        layout = (ROOT / 'Resources/DmgFinderLayout.dsstore').read_bytes()
        (contents / '.DS_Store').write_bytes(layout.replace(
            f'{APP_NAME}.app'.encode('utf-16-be'), APP_BUNDLE_NAME.encode('utf-16-be')))
        run('hdiutil', 'create', '-srcfolder', contents, '-volname', APP_DISPLAY_NAME,
            '-fs', 'HFS+', '-format', 'UDZO', image)
        run('codesign', '--sign', image_signer, '--timestamp', '--identifier', 'app.pace.browser.disk-image', image)
        if keychain_profile:
            submit_notarization(image, keychain_profile)
            run('xcrun', 'stapler', 'staple', image)
            run('xcrun', 'stapler', 'validate', image)
            run('spctl', '--assess', '--type', 'open', '--context', 'context:primary-signature', image)

        run('codesign', '--verify', '--strict', image)
        run('hdiutil', 'verify', image)
        mounted = NATIVE / 'verify-dmg'
        mounted.mkdir()
        run('hdiutil', 'attach', '-readonly', '-nobrowse', '-noautoopen', '-mountpoint', mounted, image)
        try:
            if not (mounted / 'Applications').is_symlink() or (mounted / 'Applications').readlink() != Path('/Applications'):
                sys.exit('The disk image is missing its Applications drop target.')
            mounted_info = verify_release_app(mounted / APP_BUNDLE_NAME)
            if mounted_info != info:
                sys.exit('The app in the disk image does not match the release candidate.')
        finally:
            run('hdiutil', 'detach', mounted)
        save_release(image, archive, checksum)
    description = 'Verified notarized release' if keychain_profile else 'Verified signed DMG for local review (not notarized)'
    print(f'{description}: {archive}\nSHA-256: {checksum}')

def disk_image_identity(app):
    try:
        identity = resolve_identity(BUILD, signed_app=app)
        if identity['sha1'].upper() != signing_fingerprint(app):
            raise SigningError('The Developer ID identity used to sign the existing app must be available to sign its disk image.')
    except SigningError as error:
        sys.exit(str(error))
    return identity['sha1']

if options.dmg_app:
    source_app = options.dmg_app.resolve()
    release_dmg(source_app, disk_image_identity(source_app))
    sys.exit(0)

if options.notarize_app:
    source_app = options.notarize_app.resolve()
    verify_release_app(source_app)
    run(sys.executable, ROOT / 'scripts/verify-media.py', source_app)
    if options.zip:
        staged_app = NATIVE / APP_BUNDLE_NAME
        run('ditto', source_app, staged_app)
        notarized_zip(staged_app, options.notarize)
    else:
        release_dmg(source_app, disk_image_identity(source_app), options.notarize)
    sys.exit(0)

# Build and test processes can share the downloads, including during an upgrade.
CEF_CACHE.mkdir(parents=True, exist_ok=True)
with (CEF_CACHE / f'{DISTRIBUTION}.lock').open('a') as dependency_lock:
    fcntl.flock(dependency_lock, fcntl.LOCK_EX)
    if local_cef_archive and (not local_cef_archive.is_file()
                             or archive_checksum(local_cef_archive, CHECKSUM) != LOCK[CHECKSUM]):
        sys.exit('The local CEF archive checksum differs from the candidate lock.')
    if not CEF.exists():
        archive = CEF_CACHE / LOCK['archive']
        offline_archive = CEF_CACHE / ('cef' + LOCK['archive'][len(DISTRIBUTION):])
        if local_cef_archive:
            archive = local_cef_archive
        elif not archive.exists() and offline_archive.is_file() and archive_checksum(offline_archive, CHECKSUM) == LOCK[CHECKSUM]:
            archive = offline_archive
        elif not archive.exists() or archive_checksum(archive, CHECKSUM) != LOCK[CHECKSUM]:
            print('Downloading the pinned CEF distribution…', flush=True)
            download = archive.with_suffix('.part')
            try:
                url = LOCK['source'] + urllib.parse.quote(LOCK['archive'], safe='')
                with urllib.request.urlopen(url, timeout=60) as source, download.open('wb') as output:
                    shutil.copyfileobj(source, output, 1024 * 1024)
                if archive_checksum(download, CHECKSUM) != LOCK[CHECKSUM]:
                    sys.exit(f'CEF archive {CHECKSUM.upper()} does not match Resources/CEF.lock.json.')
                download.replace(archive)
            finally:
                download.unlink(missing_ok=True)
        with tempfile.TemporaryDirectory(prefix='cef-extract-', dir=CEF_CACHE) as staging:
            with tarfile.open(archive) as source:
                for member in source.getmembers():
                    parts = Path(member.name).parts
                    if not parts or parts[0] != DISTRIBUTION or '..' in parts:
                        sys.exit(f'Unexpected CEF archive path: {member.name}')
                    if member.issym():
                        target = posixpath.normpath(posixpath.join(posixpath.dirname(member.name), member.linkname))
                        if not target.startswith(DISTRIBUTION + '/'):
                            sys.exit(f'Unsafe CEF archive symlink: {member.name}')
                    elif not (member.isdir() or member.isfile()):
                        sys.exit(f'Unsupported CEF archive entry: {member.name}')
                source.extractall(staging)
            (Path(staging) / DISTRIBUTION).replace(CEF)

    version_header = CEF / 'include/cef_version.h'
    expected_version = '#define CEF_VERSION "' + LOCK['version'] + '"'
    if not version_header.exists() or expected_version not in version_header.read_text().splitlines():
        sys.exit(f'CEF cache does not match Resources/CEF.lock.json. Recreate the generated directory {CEF}.')

    framework_binary = CEF / 'Release' / FRAMEWORK
    run('xcrun', 'lipo', framework_binary, '-verify_arch', 'arm64')
    verify_framework(framework_binary, LOCK)
    build_info = subprocess.check_output(['xcrun', 'vtool', '-arch', 'arm64', '-show-build', str(framework_binary)], text=True)
    minimum = re.search(r'(?m)^\s*minos\s+(\d+\.\d+(?:\.\d+)?)\s*$', build_info)
    if not minimum or tuple(map(int, minimum[1].split('.'))) > (14, 0, 0):
        sys.exit(f'CEF must support macOS {MIN_MACOS}. Framework build metadata:\n{build_info}')
    if (CEF / 'LICENSE.txt').read_text() != (ROOT / 'Resources/CEF-LICENSE.txt').read_text():
        sys.exit('The upstream CEF license changed. Review and update Resources/CEF-LICENSE.txt.')

    cmake = tool('cmake', 'cmake/mac/aarch64/bin/cmake')
    ninja = tool('ninja', 'ninja/mac/aarch64/ninja')
    run(cmake, '-S', CEF, '-B', CEF_BUILD, '-G', 'Ninja', f'-DCMAKE_MAKE_PROGRAM={ninja}', '-DPROJECT_ARCH=arm64', '-DCMAKE_BUILD_TYPE=Release', '-DUSE_SANDBOX=ON')
    run(cmake, '--build', CEF_BUILD, '--target', 'libcef_dll_wrapper', '-j', '6')
    wrapper = NATIVE / 'libcef_dll_wrapper.a'
    shutil.copyfile(CEF_BUILD / 'libcef_dll_wrapper/libcef_dll_wrapper.a', wrapper)

if options.prepare_only:
    if options.export_cef_inputs:
        (options.export_cef_inputs / 'cef').symlink_to(CEF.resolve(), target_is_directory=True)
        shutil.copyfile(wrapper, options.export_cef_inputs / 'wrapper.a')
    print('Pinned CEF and wrapper are ready.', flush=True)
    sys.exit(0)
sparkle = prepare_sparkle(ROOT)
sdk = subprocess.check_output(['xcrun', '--show-sdk-path'], text=True).strip()
sdk_override = os.environ.get('SUYE_SDK') or os.environ.get('PACE_SDK')
previous_sdk = Path('/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk')
if previous_sdk.exists() and not sdk_override:
    # The 27.2 command-line SDK exposes a SwiftUI macro whose plugin ships only with full Xcode.
    sdk = str(previous_sdk)
sdk = sdk_override or sdk
objects = []
for name in ('SuyeBridge', 'Import'):
    obj = NATIVE / (name + '.o')
    run('xcrun', 'clang++', '-std=c++20', '-fobjc-arc', '-DCEF_USE_SANDBOX', '-I', CEF, '-I', Path(sdk) / 'usr/include/libxml2', '-mmacosx-version-min=14.0', '-c', ROOT / f'Sources/CEFBridge/{name}.mm', '-o', obj)
    objects.append(obj)
run('xcrun', 'clang++', '-std=c++20', '-DCEF_USE_SANDBOX', '-I', CEF, '-mmacosx-version-min=14.0', ROOT / 'Sources/CEFBridge/Helper.cc', wrapper, '-framework', 'Cocoa', '-framework', 'IOSurface', '-o', NATIVE / HELPER_NAME)

gesture_qa = options.gesture_qa
bookmark_qa = options.bookmark_qa
qa = options.qa or gesture_qa or bookmark_qa or options.update_qa
qa_suffix = ' Update QA' if options.update_qa else ' Bookmarks QA' if bookmark_qa else ' Drag QA' if gesture_qa else ' QA' if qa else ''
app_display_name = APP_DISPLAY_NAME + qa_suffix
profile = BUILD / ('qa-update-profile' if options.update_qa else 'qa-bookmarks-profile' if bookmark_qa else 'qa-drag-only-profile' if gesture_qa else 'qa-gestures-profile')
app_override = os.environ.get('SUYE_APP_PATH') or os.environ.get('PACE_APP_PATH')
if options.notarize:
    app = NATIVE / APP_BUNDLE_NAME
elif app_override:
    app = Path(app_override).expanduser().resolve()
elif qa:
    app = BUILD / f'{APP_NAME}{qa_suffix}.app'
else:
    app = ROOT / 'dist' / APP_BUNDLE_NAME
# Keep the original production identity for macOS permissions and upgrades.
bundle_id = 'app.suye.browser.update.qa' if options.update_qa else 'app.suye.browser.bookmarks.qa' if bookmark_qa else 'app.suye.browser.drag.qa' if gesture_qa else 'app.suye.browser.qa' if qa else 'app.pace.browser'
icloud_entitlements = {}
icloud_profile = None
icloud_container = None
if options.icloud_profile:
    if not developer_id:
        sys.exit('iCloud bookmark sync requires a Developer ID Application certificate.')
    try:
        icloud_profile = options.icloud_profile.expanduser().read_bytes()
        profile_data = subprocess.check_output(['security', 'cms', '-D', '-i', str(options.icloud_profile.expanduser())])
        profile_object = plistlib.loads(profile_data)
    except (OSError, subprocess.CalledProcessError, plistlib.InvalidFileException) as error:
        sys.exit(f'Unable to read the iCloud provisioning profile: {error}')
    allowed = profile_object.get('Entitlements', {})
    icloud_container = options.icloud_container or f'iCloud.{bundle_id}'
    application_id = allowed.get('com.apple.application-identifier', '')
    team_id = allowed.get('com.apple.developer.team-identifier', '')
    if not team_id or application_id.partition('.')[2] != bundle_id:
        sys.exit(f'The iCloud provisioning profile must authorize the exact app identifier {bundle_id}.')
    if not profile_object.get('ProvisionsAllDevices') or allowed.get('com.apple.security.get-task-allow'):
        sys.exit('Select a Developer ID distribution provisioning profile.')
    expiration = profile_object.get('ExpirationDate')
    if not expiration or expiration.replace(tzinfo=datetime.timezone.utc) <= datetime.datetime.now(datetime.timezone.utc):
        sys.exit('The iCloud provisioning profile has expired.')
    fingerprints = {hashlib.sha1(certificate).hexdigest().upper() for certificate in profile_object.get('DeveloperCertificates', [])}
    if signer.upper() not in fingerprints:
        sys.exit('The iCloud provisioning profile does not authorize the selected Developer ID signing certificate.')
    services = allowed.get('com.apple.developer.icloud-services', [])
    if isinstance(services, str):
        services = [services]
    # Apple can authorize all iCloud services in the profile. Request only CloudKit when signing.
    if (not {'CloudKit', '*'}.intersection(services)
            or icloud_container not in allowed.get('com.apple.developer.icloud-container-identifiers', [])):
        sys.exit(f'The iCloud provisioning profile must authorize CloudKit in {icloud_container}.')
    environments = allowed.get('com.apple.developer.icloud-container-environment', [])
    if isinstance(environments, str):
        environments = [environments]
    if environments and 'Production' not in environments:
        sys.exit('The iCloud provisioning profile must support the Production environment.')
    icloud_entitlements = {
        'com.apple.application-identifier': application_id,
        'com.apple.developer.team-identifier': team_id,
        'com.apple.developer.icloud-container-identifiers': [icloud_container],
        'com.apple.developer.icloud-services': ['CloudKit'],
        'com.apple.developer.icloud-container-environment': 'Production',
    }
contents = app / 'Contents'
if not options.check:
    existing_plist = contents / 'Info.plist'
    if existing_plist.exists() and plistlib.loads(existing_plist.read_bytes()).get('CFBundleExecutable') != APP_NAME:
        sys.exit(f'Choose a clean SUYE_APP_PATH. The existing bundle is from another build: {app}')
    if not (options.notarize or app_override or qa) and app.exists():
        # A case-insensitive volume can resolve the new path to an old build.
        names = os.listdir(app.parent)
        legacy_name = f'{APP_NAME}.app'
        if legacy_name in names and app.name not in names:
            (app.parent / legacy_name).rename(app)
    for path in ('MacOS', 'Resources', 'Frameworks'):
        (contents / path).mkdir(parents=True, exist_ok=True)
executable = (NATIVE if options.check else contents / 'MacOS') / APP_NAME
swift = sorted((ROOT / 'Sources/Suye').glob('*.swift'))
bridge_header = ROOT / 'Sources/CEFBridge/SuyeBridge.h'
swift_driver = ('xcrun', 'swiftc', '-sdk', sdk, '-target', 'arm64-apple-macos14.0')
swift_options = ('-swift-version', '5', '-parse-as-library', '-import-objc-header', bridge_header, '-F', sparkle)
link_options = (*objects, wrapper, '-F', sparkle, '-framework', 'Sparkle', '-Xlinker', '-rpath',
                '-Xlinker', '@executable_path/../Frameworks', '-Xlinker', '-lc++', '-framework', 'Cocoa',
                '-framework', 'SwiftUI', '-framework', 'IOSurface', '-framework', 'UniformTypeIdentifiers', '-lxml2', '-lsqlite3', '-o', executable)
if options.development:
    compiler_version = subprocess.check_output(['xcrun', 'swiftc', '--version'])
    sdk_configuration = Path(sdk) / 'SDKSettings.json'
    cache_key = hashlib.sha256(compiler_version + str(sdk).encode() + LOCK['archive'].encode() + bridge_header.read_bytes())
    # Swift dependencies and precompiled modules embed absolute cache paths.
    cache_key.update(os.fsencode(ROOT))
    cache_key.update(os.fsencode(sparkle))
    if sdk_configuration.is_file():
        cache_key.update(sdk_configuration.read_bytes())
    swift_cache = BUILD / 'swift-development' / cache_key.hexdigest()[:20]
    swift_cache.mkdir(parents=True, exist_ok=True)
    output_map = {'': {'swift-dependencies': str(swift_cache / 'master.swiftdeps')}}
    for source in swift:
        stem = source.stem
        output_map[str(source)] = {
            'object': str(swift_cache / (stem + '.o')),
            'swift-dependencies': str(swift_cache / (stem + '.swiftdeps')),
            'dependencies': str(swift_cache / (stem + '.d')),
        }
    with (swift_cache / 'build.lock').open('a') as swift_lock:
        fcntl.flock(swift_lock, fcntl.LOCK_EX)
        output_path = swift_cache / 'output-file-map.json'
        config = json.dumps(output_map, sort_keys=True, indent=2) + '\n'
        if not output_path.exists() or output_path.read_text() != config:
            output_path.write_text(config)
        run(*swift_driver, *swift_options, '-module-cache-path', swift_cache / 'modules',
            '-module-name', 'Suye', '-Onone', '-incremental', '-enable-batch-mode', '-output-file-map', output_path, '-c', *swift)
        run(*swift_driver, *(output_map[str(source)]['object'] for source in swift), *link_options)
else:
    run(*swift_driver, *swift_options, '-module-cache-path', NATIVE / 'modules', '-O', *swift, *link_options)
build_icons((NATIVE if options.check else contents) / 'Resources', sdk)
if options.check:
    print('Native sources compiled and linked, and app icons prepared successfully.', flush=True)
    sys.exit(0)

def plist(path, values):
    with open(path, 'wb') as file: plistlib.dump(values, file)

bluetooth_usage = {
    'zh-Hans': 'Suye 使用蓝牙识别已配对的设备，例如蓝牙耳机。',
    'en': 'Suye uses Bluetooth to identify paired devices, such as Bluetooth headsets.',
}
plist(contents / 'Info.plist', {
    'CFBundleName': app_display_name, 'CFBundleDisplayName': app_display_name, 'CFBundleExecutable': APP_NAME,
    'CFBundleIdentifier': bundle_id, 'CFBundlePackageType': 'APPL',
    'CFBundleShortVersionString': options.version, 'CFBundleVersion': str(options.build_number),
    'SuyeChromiumVersion': LOCK['chromium'],
    **updater_plist,
    **({'SuyeBookmarkSyncContainer': icloud_container} if icloud_container else {}),
    **({'SuyeTabSyncContainer': icloud_container} if options.enable_icloud_tab_sync else {}),
    **({'LSEnvironment': {'SUYE_PROFILE_DIR': str(profile)}} if qa else {}),
    'CFBundleIconFile': 'AppIcon',
    'CFBundleDevelopmentRegion': 'zh-Hans', 'CFBundleLocalizations': ['zh-Hans', 'en'],
    'LSMinimumSystemVersion': '14.0', 'NSHighResolutionCapable': True,
    'NSPrincipalClass': 'SuyeApplication', 'NSSupportsAutomaticGraphicsSwitching': True,
    'CFBundleURLTypes': [{'CFBundleURLName': 'Web URLs', 'CFBundleURLSchemes': ['http', 'https'], 'CFBundleTypeRole': 'Viewer'}],
    'NSBluetoothAlwaysUsageDescription': bluetooth_usage['en'],
    'NSCameraUsageDescription': 'Websites can request camera access after your permission.',
    'NSMicrophoneUsageDescription': 'Websites can request microphone access after your permission.',
    'NSLocationWhenInUseUsageDescription': 'Websites can request your location after your permission.'
})
catalog_path = ROOT / 'Resources/Localizable.xcstrings'
shutil.copytree(ROOT / 'Resources/BookmarkAdapter', contents / 'Resources/BookmarkAdapter', dirs_exist_ok=True)
catalog = json.loads(catalog_path.read_text()) if catalog_path.exists() else None
localized_name = json.dumps(app_display_name)
for language in ('zh-Hans', 'en'):
    directory = contents / 'Resources' / (language + '.lproj')
    directory.mkdir(exist_ok=True)
    localized_bluetooth = json.dumps(bluetooth_usage[language], ensure_ascii=False)
    (directory / 'InfoPlist.strings').write_text(
        f'CFBundleName = {localized_name};\nCFBundleDisplayName = {localized_name};\n'
        f'NSBluetoothAlwaysUsageDescription = {localized_bluetooth};\n', encoding='utf-8')
    if catalog is not None:
        lines = []
        for key, entry in catalog['strings'].items():
            value = entry.get('localizations', {}).get(language, {}).get('stringUnit', {}).get('value', key)
            lines.append(json.dumps(key, ensure_ascii=False) + ' = ' + json.dumps(value, ensure_ascii=False) + ';')
        (directory / 'Localizable.strings').write_text('\n'.join(lines), encoding='utf-8')
framework = contents / 'Frameworks/Chromium Embedded Framework.framework'
if framework.exists():
    shutil.rmtree(framework)
# Match the versioned framework layout created by CEF's COPY_MAC_FRAMEWORK.
shutil.copytree(CEF / 'Release' / framework.name, framework / 'Versions/A',
                symlinks=True, copy_function=shutil.copyfile)
(framework / 'Versions/Current').symlink_to('A')
for entry in ('Chromium Embedded Framework', 'Libraries', 'Resources'):
    (framework / entry).symlink_to(Path('Versions/Current') / entry)
sparkle_framework = embed_sparkle(sparkle, contents)
# Finder/iCloud metadata on generated bundle copies invalidates codesign. Keep
# source files and quarantine attributes intact; remove only signing detritus.
clean_signing_metadata(app)
timestamp = ()
if options.local_install:
    timestamp = ('--timestamp=none',)
elif developer_id:
    timestamp = ('--timestamp',)
sign_sparkle(sparkle_framework, signer, timestamp)
for library in sorted((framework / 'Versions/A/Libraries').rglob('*.dylib')):
    if not library.is_symlink():
        run('codesign', '--force', '--sign', signer, *timestamp, library)
run('codesign', '--force', '--sign', signer, *timestamp, framework)
legacy_entitlements = ROOT / 'Resources/entitlements.plist'
for suffix in ('', ' (Renderer)', ' (GPU)', ' (Plugin)', ' (Alerts)'):
    name = HELPER_NAME + suffix
    helper = contents / 'Frameworks' / (name + '.app') / 'Contents'
    (helper / 'MacOS').mkdir(parents=True, exist_ok=True)
    shutil.copyfile(NATIVE / HELPER_NAME, helper / 'MacOS' / name)
    os.chmod(helper / 'MacOS' / name, 0o755)
    plist(helper / 'Info.plist', {'CFBundleName': name, 'CFBundleDisplayName': f'{APP_DISPLAY_NAME} Helper{suffix}', 'CFBundleExecutable': name, 'CFBundleIdentifier': bundle_id + '.helper' + suffix.lower().replace(' (', '.').replace(')', ''), 'CFBundlePackageType': 'APPL', 'LSUIElement': True})
    clean_signing_metadata(helper.parent)
    helper_entitlements = ('--entitlements', legacy_entitlements)
    if developer_id:
        helper_entitlements = ('--entitlements', ROOT / 'Resources/entitlements-cef-jit.plist') if suffix in (' (Renderer)', ' (GPU)') else ()
    run('codesign', '--force', '--sign', signer, '--options', 'runtime', *timestamp, *helper_entitlements, helper.parent)
shutil.copyfile(ROOT / 'LICENSE', contents / 'Resources' / f'{APP_NAME}-LICENSE.txt')
cef_license = contents / 'Resources/CEF-LICENSE.txt'
shutil.copyfile(ROOT / 'Resources/CEF-LICENSE.txt', cef_license)
media_notices = CEF / 'MEDIA-NOTICES.txt'
if is_media_build(LOCK) and media_notices.is_file():
    with cef_license.open('a', encoding='utf-8') as license_file:
        license_file.write('\n\n' + media_notices.read_text(encoding='utf-8'))
shutil.copyfile(CEF / 'CREDITS.html', contents / 'Resources/Chromium-Credits.html')
clean_signing_metadata(app)
app_entitlements = ROOT / 'Resources/entitlements-app.plist' if developer_id else legacy_entitlements
embedded_profile = contents / 'embedded.provisionprofile'
if icloud_profile:
    embedded_profile.write_bytes(icloud_profile)
    merged_entitlements = plistlib.loads(app_entitlements.read_bytes())
    merged_entitlements.update(icloud_entitlements)
    app_entitlements = NATIVE / 'app-icloud.entitlements'
    plist(app_entitlements, merged_entitlements)
elif embedded_profile.exists():
    embedded_profile.unlink()
run('codesign', '--force', '--sign', signer, '--options', 'runtime', *timestamp, '--entitlements', app_entitlements, app)
run('codesign', '--verify', '--deep', '--strict', app)
verify_framework(contents / 'Frameworks' / FRAMEWORK, LOCK)
if options.sign_like is None or requested_identity():
    save_identity(BUILD, signing_identity)
if options.notarize:
    run(sys.executable, ROOT / 'scripts/verify-media.py', app)
    if options.zip or updater_plist:
        notarized_zip(app, options.notarize)
    if not options.zip:
        release_dmg(app, signer, options.notarize)
else:
    print(f'\nBuilt: {app}\nSigned build without notarization.')
if options.zip and not options.notarize:
    archive = ROOT / ('dist' if not options.update_qa else '.build') / (
        f'{APP_NAME}-{options.version}-arm64.zip' if not options.update_qa
        else f'{APP_NAME}-{options.version}-{options.build_number}-update-qa.zip')
    archive.parent.mkdir(parents=True, exist_ok=True)
    package_zip(app, archive)
    print(f'Packaged: {archive}')
