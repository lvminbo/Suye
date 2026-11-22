"""Keep a certificate-backed signing identity stable across local rebuilds.

Only public certificate fingerprints are persisted here. Private keys remain in
the macOS keychain and are used by codesign through the system's normal ACLs.
"""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile


class SigningError(RuntimeError):
    pass


def parse_identities(output):
    return dict(re.findall(r'^\s*\d+\) ([0-9A-Fa-f]{40}) "([^"]+)"\s*$', output, re.MULTILINE))


def select_identity(identities, saved=None, requested=None):
    if requested:
        matches = [fingerprint for fingerprint, name in identities.items()
                   if requested.upper() == fingerprint.upper() or requested == name]
        if len(matches) != 1:
            raise SigningError('SUYE_SIGN_IDENTITY must match exactly one valid code-signing certificate.')
        fingerprint = matches[0]
    elif saved:
        fingerprint = saved.get('sha1')
        if fingerprint not in identities:
            raise SigningError('The saved signing certificate is unavailable. Restore it or explicitly set '
                               'SUYE_SIGN_IDENTITY; changing certificates may require keychain authorization again.')
    elif len(identities) == 1:
        fingerprint = next(iter(identities))
    else:
        raise SigningError('Set SUYE_SIGN_IDENTITY to a valid certificate name or SHA-1 from '
                           '`security find-identity -v -p codesigning`. The selection will be saved for rebuilds. '
                           'SUYE does not fall back to ad-hoc signing because that loses keychain trust after code changes.')
    return {'sha1': fingerprint, 'name': identities[fingerprint]}


def requested_identity():
    return os.environ.get('SUYE_SIGN_IDENTITY') or os.environ.get('PACE_SIGN_IDENTITY')


def signing_fingerprint(app):
    with tempfile.TemporaryDirectory(prefix='suye-signing-') as directory:
        try:
            subprocess.run(['/usr/bin/codesign', '--display', '--extract-certificates', str(app.resolve())],
                           cwd=directory, capture_output=True, text=True, check=True)
        except subprocess.CalledProcessError as error:
            raise SigningError(f'Cannot read the signing certificate from {app}: {error.stderr.strip()}') from error
        leaf = Path(directory) / 'codesign0'
        return hashlib.sha1(leaf.read_bytes()).hexdigest().upper() if leaf.exists() else None


def resolve_identity(build_directory, signed_app=None):
    output = subprocess.check_output(['security', 'find-identity', '-v', '-p', 'codesigning'], text=True)
    identities = parse_identities(output)
    requested = requested_identity()
    if signed_app is not None and not requested:
        fingerprint = signing_fingerprint(signed_app)
        if fingerprint in identities:
            return select_identity(identities, requested=fingerprint)

    path = Path(build_directory) / 'signing-identity.json'
    try:
        saved = json.loads(path.read_text()) if path.exists() else None
        if saved is not None and not isinstance(saved, dict):
            raise ValueError('Expected an object')
    except (ValueError, OSError) as error:
        raise SigningError(f'Cannot read {path}: {error}') from error
    return select_identity(identities, saved, requested)


def save_identity(build_directory, identity):
    path = Path(build_directory) / 'signing-identity.json'
    temporary = path.with_suffix('.tmp')
    temporary.write_text(json.dumps(identity, indent=2) + '\n')
    temporary.replace(path)
