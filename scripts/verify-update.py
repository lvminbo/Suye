#!/usr/bin/env python3
"""Verify an extracted Suye update against an installed Developer ID build."""
import argparse
from pathlib import Path
import plistlib
import re
import subprocess
import sys


BUNDLE_ID = 'app.pace.browser'


def inspect_application(app):
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    match = re.fullmatch(r'[1-9][0-9]*', str(info.get('CFBundleVersion')))
    if info.get('CFBundleIdentifier') != BUNDLE_ID or 'LSEnvironment' in info or not match:
        raise ValueError(f'Expected a production Suye app with a numeric build number: {app}')
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
    details = subprocess.check_output(['codesign', '--display', '--verbose=4', str(app)],
                                      stderr=subprocess.STDOUT, text=True)
    team = re.search(r'^TeamIdentifier=([A-Z0-9]{10})$', details, re.MULTILINE)
    if not team or not re.search(r'^Authority=Developer ID Application: ', details, re.MULTILINE):
        raise ValueError(f'Expected a Developer ID Application signature: {app}')
    return team.group(1), int(match.group())


def verify_update(installed, candidate):
    installed_team, installed_build = inspect_application(installed)
    candidate_team, candidate_build = inspect_application(candidate)
    if installed_team != candidate_team:
        raise ValueError('The candidate uses a different Developer ID team.')
    if candidate_build <= installed_build:
        raise ValueError('The candidate build number must exceed the installed build number.')
    subprocess.run(['xcrun', 'stapler', 'validate', str(candidate)], check=True)
    subprocess.run(['spctl', '--assess', '--type', 'execute', str(candidate)], check=True)
    return installed_build, candidate_build


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('installed', type=Path, help='Path to the installed Developer ID app')
    parser.add_argument('candidate', type=Path, help='Path to the extracted candidate app')
    args = parser.parse_args()
    try:
        old, new = verify_update(args.installed.expanduser(), args.candidate.expanduser())
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f'Update verification failed: {error}')
    print(f'Verified Developer ID update from build {old} to {new}.')
