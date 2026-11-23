from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import reinstall


def fake_app(app, label, identifier=reinstall.BUNDLE_ID):
    (app / 'Contents').mkdir(parents=True)
    (app / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': identifier}))
    (app / 'label').write_text(label)


@unittest.skipUnless(sys.platform == 'darwin', 'macOS installation semantics')
class ReinstallTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.home = Path(directory.name).resolve()
        self.target = self.home / 'Applications/SUYE.app'
        self.system = self.home / 'SystemApplications'
        self.profile = self.home / 'Library/Application Support/Suye/Preferences.json'
        self.profile.parent.mkdir(parents=True)
        self.profile.write_text('original profile')

    def test_pick_legacy_path_and_reject_ambiguous_or_foreign_targets(self):
        legacy = self.system / 'Pace.app'
        fake_app(legacy, 'legacy')
        self.assertEqual(reinstall.install_path(None, self.home, self.system), legacy)
        fake_app(self.target, 'new')
        with self.assertRaisesRegex(ValueError, '多个'):
            reinstall.install_path(None, self.home, self.system)
        foreign = self.system / 'Other.app'
        fake_app(foreign, 'other', identifier='other.browser')
        with self.assertRaisesRegex(ValueError, '其他应用'):
            reinstall.installed_bundle(foreign)
        alias = self.system / 'Alias.app'
        alias.symlink_to(legacy, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, '符号链接'):
            reinstall.installed_bundle(reinstall.install_path(alias, self.home))

    def test_uppercase_path_and_legacy_case_alias_do_not_count_as_two_installs(self):
        self.assertEqual(reinstall.install_path(None, self.home, self.system), self.target)
        old_casing = self.target.with_name('Suye.app')
        fake_app(old_casing, 'existing')
        chosen = reinstall.install_path(None, self.home, self.system)
        self.assertEqual(chosen, old_casing)

    def test_first_install_cannot_overwrite_unexpected_target(self):
        staged = self.home / 'Staged.app'
        fake_app(staged, 'built')
        fake_app(self.target, 'existing')
        with self.assertRaises(FileExistsError):
            reinstall.atomic_install(staged, self.target, replacing=False)
        self.assertEqual((self.target / 'label').read_text(), 'existing')
        self.assertEqual((staged / 'label').read_text(), 'built')

    def test_failing_build_never_verifies_quits_or_replaces(self):
        fake_app(self.target, 'existing')
        with patch.object(reinstall, 'verify_candidate') as verify, \
             patch.object(reinstall, 'stop_app') as stop, patch.object(reinstall.subprocess, 'run', side_effect=subprocess.CalledProcessError(1, 'build')):
            with self.assertRaises(subprocess.CalledProcessError):
                reinstall.reinstall(self.target, optimized=False, launch=True)
            verify.assert_not_called()
            stop.assert_not_called()
        self.assertEqual((self.target / 'label').read_text(), 'existing')
        self.assertEqual(self.profile.read_text(), 'original profile')

    def test_quit_timeout_preserves_installed_copy(self):
        fake_app(self.target, 'existing')

        def run(command, **options):
            if command[0] == '/usr/bin/osascript':
                return subprocess.CompletedProcess(command, 0, stdout='等待 Suye 退出超时。\n')
            self.assertEqual(command[2:], ['--local-install', '--sign-like', str(self.target)])
            fake_app(Path(options['env']['SUYE_APP_PATH']), 'built')

        with patch.object(reinstall, 'verify_candidate'), patch.object(reinstall, 'bundled_processes') as processes, \
             patch.object(reinstall.subprocess, 'run', side_effect=run):
            with self.assertRaisesRegex(ValueError, '等待 Suye 退出超时'):
                reinstall.reinstall(self.target, optimized=True, launch=True)
            processes.assert_not_called()
        self.assertEqual((self.target / 'label').read_text(), 'existing')
        self.assertEqual(self.profile.read_text(), 'original profile')

    def test_replace_only_after_quit_and_restore_if_launch_request_fails(self):
        fake_app(self.target, 'existing')
        events = []

        def run(command, **options):
            if command[0] == '/usr/bin/open':
                self.assertEqual((self.target / 'label').read_text(), 'built')
                events.append('launch')
                raise subprocess.CalledProcessError(1, command)
            self.assertEqual(command[2:], ['--local-install', '--sign-like', str(self.target), '--development'])
            fake_app(Path(options['env']['SUYE_APP_PATH']), 'built')
            self.assertEqual((self.target / 'label').read_text(), 'existing')
            events.append('build')

        def stop(app, launch):
            self.assertEqual(app, self.target)
            self.assertEqual((app / 'label').read_text(), 'existing' if launch else 'built')
            events.append('quit old' if launch else 'quit new')

        with patch.object(reinstall, 'verify_candidate'), \
             patch.object(reinstall, 'stop_app', side_effect=stop), patch.object(reinstall.subprocess, 'run', side_effect=run):
            with self.assertRaisesRegex(ValueError, '已恢复旧版'):
                reinstall.reinstall(self.target, optimized=False, launch=True)
        self.assertEqual(events, ['build', 'quit old', 'launch', 'quit new'])
        self.assertEqual((self.target / 'label').read_text(), 'existing')
        self.assertEqual(self.profile.read_text(), 'original profile')


if __name__ == '__main__':
    unittest.main()
