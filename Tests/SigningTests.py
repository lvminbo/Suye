import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('suye_signing', Path(__file__).resolve().parents[1] / 'scripts/signing.py')
signing = importlib.util.module_from_spec(spec)
spec.loader.exec_module(signing)
update_spec = importlib.util.spec_from_file_location('suye_update', Path(__file__).resolve().parents[1] / 'scripts/verify-update.py')
update = importlib.util.module_from_spec(update_spec)
update_spec.loader.exec_module(update)


class SigningTests(unittest.TestCase):
    first = 'A' * 40
    second = 'B' * 40

    def test_only_valid_certificate_lines_are_accepted(self):
        output = f'  1) {self.first} "Apple Development: Test"\n  2) {self.second} "Expired" (CSSMERR_TP_CERT_EXPIRED)\n  1 valid identities found\n'
        self.assertEqual(signing.parse_identities(output), {self.first: 'Apple Development: Test'})

    def test_saved_identity_survives_listing_reorder_and_new_certificates(self):
        identities = {self.second: 'Other developer', self.first: 'Suye developer'}
        result = signing.select_identity(identities, {'sha1': self.first})
        self.assertEqual(result['sha1'], self.first)

    def test_missing_saved_identity_fails_instead_of_silently_switching(self):
        with self.assertRaises(signing.SigningError):
            signing.select_identity({self.second: 'Other developer'}, {'sha1': self.first})

    def test_missing_or_ambiguous_identity_never_falls_back_to_ad_hoc(self):
        for identities in ({}, {self.first: 'First', self.second: 'Second'}):
            with self.assertRaises(signing.SigningError):
                signing.select_identity(identities)

    def test_explicit_identity_and_ambiguous_names(self):
        identities = {self.first: 'Same name', self.second: 'Same name'}
        self.assertEqual(signing.select_identity(identities, requested=self.second.lower())['sha1'], self.second)
        with self.assertRaises(signing.SigningError):
            signing.select_identity(identities, requested='Same name')
        with self.assertRaises(signing.SigningError):
            signing.select_identity(identities, requested='-')

    def test_saved_choice_can_be_reused_without_environment_override(self):
        with tempfile.TemporaryDirectory() as directory:
            identity = signing.select_identity({self.first: 'Suye developer'})
            signing.save_identity(directory, identity)
            saved = signing.json.loads((Path(directory) / 'signing-identity.json').read_text())
            self.assertEqual(signing.select_identity({self.first: 'Suye developer'}, saved), identity)

    def test_rebuild_prefers_the_installed_signer_when_available(self):
        output = f'1) {self.first} "Local development"\n2) {self.second} "Developer ID"\n'
        with tempfile.TemporaryDirectory() as directory, \
             patch.object(signing.subprocess, 'check_output', return_value=output), \
             patch.object(signing, 'requested_identity', return_value=None) as requested, \
             patch.object(signing, 'signing_fingerprint', return_value=self.first) as installed:
            app = Path(directory) / 'SUYE.app'
            signing.save_identity(directory, {'sha1': self.second, 'name': 'Developer ID'})
            self.assertEqual(signing.resolve_identity(directory, signed_app=app)['sha1'], self.first)
            self.assertEqual(signing.resolve_identity(directory)['sha1'], self.second)
            installed.assert_called_once_with(app)

            installed.return_value = 'C' * 40
            self.assertEqual(signing.resolve_identity(directory, signed_app=app)['sha1'], self.second)

            installed.reset_mock()
            requested.return_value = self.second
            self.assertEqual(signing.resolve_identity(directory, signed_app=app)['sha1'], self.second)
            installed.assert_not_called()

    def test_update_requires_same_team_and_newer_build(self):
        for metadata in [(('SAME', 3), ('OTHER', 4)), (('SAME', 3), ('SAME', 3)), (('SAME', 3), ('SAME', 2))]:
            with patch.object(update, 'inspect_application', side_effect=metadata), patch.object(update.subprocess, 'run') as command:
                with self.assertRaises(ValueError):
                    update.verify_update(Path('Installed.app'), Path('Candidate.app'))
                command.assert_not_called()

    def test_new_same_team_update_checks_ticket_and_gatekeeper(self):
        with patch.object(update, 'inspect_application', side_effect=[('SAME', 3), ('SAME', 4)]), patch.object(update.subprocess, 'run') as command:
            self.assertEqual(update.verify_update(Path('Installed.app'), Path('Candidate.app')), (3, 4))
            self.assertEqual([call.args[0][:2] for call in command.call_args_list], [['xcrun', 'stapler'], ['spctl', '--assess']])


if __name__ == '__main__':
    unittest.main()
