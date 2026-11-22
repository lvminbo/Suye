"""Keep a certificate-backed signing identity stable across local rebuilds.

Only public certificate fingerprints are persisted here. Private keys remain in
the macOS keychain and are used by codesign through the system's normal ACLs.
"""
import json
import os
from pathlib import Path
import re
import subprocess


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


def resolve_identity(build_directory):
    path = Path(build_directory) / 'signing-identity.json'
    try:
        saved = json.loads(path.read_text()) if path.exists() else None
        if saved is not None and not isinstance(saved, dict):
            raise ValueError('Expected an object')
    except (ValueError, OSError) as error:
        raise SigningError(f'Cannot read {path}: {error}') from error
    output = subprocess.check_output(['security', 'find-identity', '-v', '-p', 'codesigning'], text=True)
    requested = os.environ.get('SUYE_SIGN_IDENTITY') or os.environ.get('PACE_SIGN_IDENTITY')
    return select_identity(parse_identities(output), saved, requested)


def save_identity(build_directory, identity):
    path = Path(build_directory) / 'signing-identity.json'
    temporary = path.with_suffix('.tmp')
    temporary.write_text(json.dumps(identity, indent=2) + '\n')
    temporary.replace(path)
