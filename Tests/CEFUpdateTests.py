from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from pathlib import Path
import json
import runpy
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, 'path', [str(ROOT / 'scripts'), *sys.path]):
    UPDATE = runpy.run_path(str(ROOT / 'scripts/update-cef.py'))
SELECT = UPDATE['stable_candidate']
APPLY = UPDATE['validate_and_apply']
LOCK = UPDATE['LOCK']
CURRENT = json.loads((ROOT / LOCK).read_bytes())


def release(chromium, cef='158.0.1', channel='stable', package='minimal'):
    version = f'{cef}+gabcdef0+chromium-{chromium}'
    suffix = '_minimal' if package == 'minimal' else ''
    return {
        'cef_version': version,
        'chromium_version': chromium,
        'channel': channel,
        'files': [{
            'type': package,
            'name': f'cef_binary_{version}_macosarm64{suffix}.tar.bz2',
            'sha1': 'a' * 40,
        }],
    }


def index(*releases):
    return {'macosarm64': {'versions': list(releases)}}


BASELINE = SELECT(index(release('156.0.8078.80', cef='156.0.15')),
                  {'version': '155.0.1+gabcdef0+chromium-155.0.8077.1', 'chromium': '155.0.8077.1',
                   'platform': 'macosarm64', 'archive': 'cef_binary_155.0.1+gabcdef0+chromium-155.0.8077.1_macosarm64_minimal.tar.bz2',
                   'source': UPDATE['SOURCE'], 'sha1': 'b' * 40})


class CefUpdateTests(unittest.TestCase):
    def test_picks_highest_stable_apple_silicon_minimal_version_numerically(self):
        latest = release('158.0.8127.10', cef='158.0.10')
        del latest['chromium_version']
        builds = index(
            release('158.0.8127.9'),
            release('158.0.8127.10', cef='158.0.9'),
            latest,
            release('158.0.8127.11', package='standard'),
            release('159.0.8128.2', cef='159.0.1', channel='beta'),
        )
        candidate = SELECT(builds, BASELINE)
        self.assertEqual(candidate['chromium'], '158.0.8127.10')
        self.assertEqual(candidate['version'], '158.0.10+gabcdef0+chromium-158.0.8127.10')
        self.assertEqual(candidate['sha1'], 'a' * 40)

    def test_rejects_downgrades(self):
        self.assertIsNone(SELECT(index(release('10.0.1000.0', cef='10.0.1')), CURRENT))

    def test_accepts_official_xz_archive(self):
        compressed = release('158.0.8127.200')
        artifact = compressed['files'][0]
        artifact['name'] = artifact['name'].removesuffix('.tar.bz2') + '.tar.xz'
        candidate = SELECT(index(compressed), CURRENT)
        self.assertEqual(candidate['archive'], artifact['name'])
        self.assertEqual(UPDATE['archive_distribution'](artifact['name']) + '.tar.xz', artifact['name'])
        UPDATE['validate_lock'](candidate)

    def test_release_checks_pinned_media_build_without_upstream_lookup(self):
        main = UPDATE['main']
        with tempfile.TemporaryDirectory() as temporary, \
                patch.object(sys, 'argv', ['update-cef.py', '--release-check']), \
                patch.dict(main.__globals__, {'ROOT': Path(temporary)}), \
                patch.object(UPDATE['urllib'].request, 'urlopen', side_effect=AssertionError('Unexpected version lookup')):
            lock = Path(temporary) / LOCK
            lock.parent.mkdir()
            for pinned, code, message in (
                (CURRENT, 0, 'Using the pinned H.264/AAC CEF build for release.'),
                (BASELINE, 1, 'Releases require a verified H.264/AAC CEF build.'),
                ({**CURRENT, 'sha256': 'invalid'}, 1, 'A media build needs the archive SHA-256 and arm64 framework UUID.'),
            ):
                with self.subTest(lock=pinned), redirect_stdout(StringIO()) as stdout, redirect_stderr(StringIO()) as stderr:
                    lock.write_text(json.dumps(pinned))
                    self.assertEqual(main(), code)
                    self.assertIn(message, stdout.getvalue() + stderr.getvalue())

    def test_rejects_missing_stable_or_invalid_archive_metadata(self):
        with self.assertRaisesRegex(ValueError, 'no stable'):
            SELECT(index(release('158.0.8127.10', channel='beta')), CURRENT)
        bad = release('158.0.8127.10')
        bad['files'][0]['name'] = '../arbitrary.tar.bz2'
        with self.assertRaisesRegex(ValueError, 'Invalid archive metadata'):
            SELECT(index(bad), CURRENT)

    def test_media_lock_is_distinct_from_upstream_and_cannot_be_replaced_by_stock(self):
        upstream = release('158.0.8127.89')
        stock = SELECT(index(upstream), BASELINE)
        custom = {key: value for key, value in stock.items() if key != 'sha1'}
        custom.update(media='h264-aac', source='https://example.org/cef/', sha256='b' * 64,
                      frameworkUUID='00000000-0000-0000-0000-000000000000')
        self.assertIsNone(SELECT(index(upstream), custom))
        self.assertIsNone(SELECT(index(release('158.0.8127.88')), custom))
        newer = SELECT(index(release('158.0.8127.90')), custom)
        self.assertEqual(newer['chromium'], '158.0.8127.90')
        with self.assertRaisesRegex(ValueError, 'would drop H.264/AAC'):
            APPLY(json.dumps(custom).encode(), newer)
        with self.assertRaisesRegex(ValueError, 'separate HTTPS'):
            SELECT(index(upstream), {**custom, 'source': UPDATE['SOURCE']})
        local = {**custom, 'source': None}
        UPDATE['validate_lock'](local, allow_local=True)
        with self.assertRaisesRegex(ValueError, 'cannot be applied or released'):
            APPLY(json.dumps(stock).encode(), local)

    def test_apply_only_replaces_lock_after_successful_validation(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for directory in ('Resources', 'Sources', 'Tests', 'scripts'):
                (root / directory).mkdir()
            (root / 'LICENSE').write_text('Suye test license')
            original = json.dumps(BASELINE).encode()
            (root / LOCK).write_bytes(original)
            candidate = SELECT(index(release('999.0.10000.1', cef='999.0.1')), CURRENT)
            del candidate['sha1']
            candidate.update(media='h264-aac', source='https://example.org/cef/', sha256='b' * 64,
                             frameworkUUID='00000000-0000-0000-0000-000000000000')
            checks = []

            def validate(args, cwd, check, env=None):
                self.assertTrue(check)
                self.assertEqual((root / LOCK).read_bytes(), original)
                self.assertEqual(json.loads((cwd / LOCK).read_bytes()), candidate)
                self.assertEqual((cwd / 'LICENSE').read_text(), 'Suye test license')
                checks.append(args)
                if args[1:2] == ['scripts/verify-media.py'] and len(checks) == 4:
                    raise subprocess.CalledProcessError(1, args)

            with patch.dict(APPLY.__globals__, {'ROOT': root}), patch.object(subprocess, 'run', side_effect=validate):
                with self.assertRaises(subprocess.CalledProcessError):
                    APPLY(original, candidate)
                self.assertEqual((root / LOCK).read_bytes(), original)
                APPLY(original, candidate)
            self.assertEqual(json.loads((root / LOCK).read_bytes()), candidate)
            self.assertEqual(len(checks), 8)


if __name__ == '__main__':
    unittest.main()
