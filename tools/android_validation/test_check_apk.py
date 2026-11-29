import copy
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from check_apk import MANIFEST_PATH, compare


class ApkRegressionTests(unittest.TestCase):
    def setUp(self):
        self.previous = dict(status='signature-verified', package='com.neurocompanion.app',
                             permissions=['android.permission.RECORD_AUDIO'], min_sdk=24,
                             target_sdk=36, native_abis=['arm64-v8a'])

    def test_unchanged_static_identity_is_not_device_acceptance(self):
        report = compare(self.previous, copy.deepcopy(self.previous))
        self.assertIn('UNVERIFIED', report['acceptance'])

    def test_added_permissions_or_changed_sdk_abi_or_application_id_fail(self):
        for key, value in [('permissions', ['android.permission.RECORD_AUDIO', 'android.permission.CAMERA']),
                           ('min_sdk', 26), ('target_sdk', 37), ('native_abis', ['x86_64']),
                           ('package', 'other.app')]:
            candidate = dict(self.previous, **{key: value})
            with self.subTest(key=key), self.assertRaises(ValueError):
                compare(self.previous, candidate)

    def test_incomplete_receipt_cannot_pass(self):
        with self.assertRaises(ValueError):
            compare(self.previous, dict(self.previous, status='incomplete'))

    def permission_change(self):
        previous = dict(self.previous, input_sha256={MANIFEST_PATH: 'a' * 64})
        candidate = dict(previous, permissions=sorted(previous['permissions'] +
                         ['android.permission.RECEIVE_BOOT_COMPLETED']),
                         input_sha256={MANIFEST_PATH: 'b' * 64})
        transition = dict(previous_manifest_sha256='a' * 64, candidate_manifest_sha256='b' * 64,
                          added_permissions=['android.permission.RECEIVE_BOOT_COMPLETED'],
                          removed_permissions=[], reason='Restore explicitly scheduled generic reminders')
        return previous, candidate, transition

    def test_exact_reviewed_permission_change_is_reported_without_claiming_device_acceptance(self):
        previous, candidate, transition = self.permission_change()
        report = compare(previous, candidate, transition)
        self.assertEqual(report['permission_transition'], transition)
        self.assertIn('reviewed-permission-transition', report['status'])
        self.assertIn('UNVERIFIED', report['acceptance'])

    def test_permission_change_still_requires_reviewed_transition(self):
        previous, candidate, _ = self.permission_change()
        with self.assertRaises(ValueError):
            compare(previous, candidate)

    def test_changed_or_missing_manifest_hash_cannot_reuse_transition(self):
        previous, candidate, transition = self.permission_change()
        for side in ('previous', 'candidate'):
            for hashes in (None, [], {}, {MANIFEST_PATH: 'c' * 64}):
                before, after = copy.deepcopy(previous), copy.deepcopy(candidate)
                (before if side == 'previous' else after)['input_sha256'] = hashes
                with self.subTest(side=side, hashes=hashes), self.assertRaises(ValueError):
                    compare(before, after, transition)

    def test_extra_permission_or_unreviewed_removal_still_fails(self):
        previous, candidate, transition = self.permission_change()
        for permissions in (candidate['permissions'] + ['android.permission.CAMERA'],
                            ['android.permission.RECEIVE_BOOT_COMPLETED']):
            with self.subTest(permissions=permissions), self.assertRaises(ValueError):
                compare(previous, dict(candidate, permissions=permissions), transition)

    def test_reviewed_permission_change_cannot_allow_platform_or_signature_drift(self):
        previous, candidate, transition = self.permission_change()
        for key, value in [('package', 'other.app'), ('min_sdk', 26), ('target_sdk', 37),
                           ('native_abis', ['x86_64']), ('status', 'incomplete')]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                compare(previous, dict(candidate, **{key: value}), transition)

    def test_malformed_transition_fails(self):
        previous, candidate, transition = self.permission_change()
        for invalid in ([], {}, dict(transition, added_permissions='android.permission.CAMERA'),
                        dict(transition, added_permissions=[None]),
                        dict(transition, previous_manifest_sha256='not-a-hash'),
                        dict(transition, reason=''), dict(transition, removed_permissions=[1]),
                        dict(transition, extra='unreviewed')):
            with self.subTest(transition=invalid), self.assertRaises(ValueError):
                compare(previous, candidate, invalid)

    def test_real_transition_is_bound_to_current_source_and_only_boot_permission(self):
        root = Path(__file__).resolve().parents[2]
        transition = json.loads((root / 'tools/android_validation/everyday_companion_permissions.json').read_text())
        self.assertEqual(transition['candidate_manifest_sha256'],
                         hashlib.sha256((root / MANIFEST_PATH).read_bytes()).hexdigest())
        self.assertEqual(transition['added_permissions'], ['android.permission.RECEIVE_BOOT_COMPLETED'])
        self.assertEqual(transition['removed_permissions'], [])

    def test_cli_records_exact_transition_and_rejects_extra_permission(self):
        previous, candidate, transition = self.permission_change()
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for name, value in [('before', previous), ('after', candidate), ('transition', transition)]:
                (root / (name + '.json')).write_text(json.dumps(value))
            command = [sys.executable, str(Path(__file__).with_name('check_apk.py')),
                       '--output', str(root / 'result.json'), 'compare', '--permission-transition',
                       str(root / 'transition.json'), str(root / 'before.json'), str(root / 'after.json')]
            result = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(json.loads((root / 'result.json').read_text())['permission_transition'], transition)
            candidate['permissions'].append('android.permission.CAMERA')
            (root / 'after.json').write_text(json.dumps(candidate))
            result = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
            self.assertEqual(json.loads((root / 'result.json').read_text())['status'], 'incomplete')


if __name__ == '__main__':
    unittest.main()
