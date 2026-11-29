from pathlib import Path
import json
import runpy
import subprocess
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
UPDATE = runpy.run_path(str(ROOT / 'scripts/update-cef.py'))
SELECT = UPDATE['stable_candidate']
APPLY = UPDATE['validate_and_apply']
LOCK = UPDATE['LOCK']
CURRENT = json.loads((ROOT / LOCK).read_bytes())
BASELINE = {**CURRENT, 'version': '156.0.15+gcf671c0+chromium-156.0.8078.80',
            'chromium': '156.0.8078.80'}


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

    def test_release_check_blocks_stale_cef_and_chrome(self):
        verify = UPDATE['verify_release_version']
        current = {**CURRENT, 'chromium': '158.0.8127.89'}
        verify(current, None, '158.0.8127.89')
        verify(current, None, '158.0.8127.9')
        with self.assertRaisesRegex(ValueError, 'Chrome Stable 158.0.8127.90 is ahead'):
            verify(current, None, '158.0.8127.90')
        with self.assertRaisesRegex(ValueError, 'Stable CEF 158.0.8127.90 is available'):
            verify(current, {'chromium': '158.0.8127.90'}, '158.0.8127.89')

    def test_rejects_missing_stable_or_invalid_archive_metadata(self):
        with self.assertRaisesRegex(ValueError, 'no stable'):
            SELECT(index(release('158.0.8127.10', channel='beta')), CURRENT)
        bad = release('158.0.8127.10')
        bad['files'][0]['name'] = '../arbitrary.tar.bz2'
        with self.assertRaisesRegex(ValueError, 'Invalid archive metadata'):
            SELECT(index(bad), CURRENT)

    def test_apply_only_replaces_lock_after_successful_validation(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for directory in ('Resources', 'Sources', 'Tests', 'scripts'):
                (root / directory).mkdir()
            original = (ROOT / LOCK).read_bytes()
            (root / LOCK).write_bytes(original)
            candidate = SELECT(index(release('999.0.10000.1', cef='999.0.1')), CURRENT)
            checks = []

            def validate(args, cwd, check):
                self.assertTrue(check)
                self.assertEqual((root / LOCK).read_bytes(), original)
                self.assertEqual(json.loads((cwd / LOCK).read_bytes()), candidate)
                checks.append(args)
                if args == ['scripts/test.sh'] and len(checks) == 2:
                    raise subprocess.CalledProcessError(1, args)

            with patch.dict(APPLY.__globals__, {'ROOT': root}), patch.object(subprocess, 'run', side_effect=validate):
                with self.assertRaises(subprocess.CalledProcessError):
                    APPLY(original, candidate)
                self.assertEqual((root / LOCK).read_bytes(), original)
                APPLY(original, candidate)
            self.assertEqual(json.loads((root / LOCK).read_bytes()), candidate)
            self.assertEqual(len(checks), 4)


if __name__ == '__main__':
    unittest.main()
