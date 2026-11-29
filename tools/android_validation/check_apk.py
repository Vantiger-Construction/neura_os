"""Record verified debug APK identity; compare permissions without installing it."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'release'))
from check_android_update import inspect_apk, sdk_output  # noqa: E402


def inspect(apk, build_tools, source):
    identity = inspect_apk(apk, build_tools)
    aapt = build_tools / ('aapt.exe' if sys.platform == 'win32' else 'aapt')
    badging = sdk_output([aapt, 'dump', 'badging', apk])
    permissions = sdk_output([aapt, 'dump', 'permissions', apk])
    granted = sorted(set(re.findall(r"^uses-permission(?:-sdk-\d+)?: name='([^']+)'", permissions, re.MULTILINE)))
    if identity['package'] != 'com.neurocompanion.app' or 'android.permission.RECORD_AUDIO' not in granted:
        raise ValueError('APK identity or required microphone declaration is missing')
    with zipfile.ZipFile(apk) as archive:
        abis = sorted({p.split('/')[1] for p in archive.namelist() if p.startswith('lib/') and p.endswith('.so')})
    if 'arm64-v8a' not in abis:
        raise ValueError('Required Samsung ARM64 native libraries are absent')
    identity.update(permissions=granted, native_abis=abis,
                    min_sdk=int(re.search(r"^sdkVersion:'(\d+)'", badging, re.MULTILINE)[1]),
                    target_sdk=int(re.search(r"^targetSdkVersion:'(\d+)'", badging, re.MULTILINE)[1]),
                    source_commit=sdk_output(['git', '-C', source, 'rev-parse', 'HEAD']).strip(),
                    source_tree=sdk_output(['git', '-C', source, 'rev-parse', 'HEAD^{tree}']).strip(),
                    acceptance='UNVERIFIED: no installation, data-preservation or physical Samsung result')
    identity['input_sha256'] = {
        p: hashlib.sha256((source / p).read_bytes()).hexdigest()
        for p in ('pubspec.lock', 'android/build.gradle.kts', 'android/gradle.properties',
                  'android/settings.gradle.kts', 'android/app/build.gradle.kts',
                  'android/gradle/wrapper/gradle-wrapper.properties', 'android/app/src/main/AndroidManifest.xml')
    }
    return identity


MANIFEST_PATH = 'android/app/src/main/AndroidManifest.xml'


def reviewed_permission_transition(previous, candidate, transition):
    """Accept one exact, source-bound permission change; other drift still fails."""
    expected_keys = {'previous_manifest_sha256', 'candidate_manifest_sha256',
                     'added_permissions', 'removed_permissions', 'reason'}
    if not isinstance(transition, dict) or set(transition) != expected_keys:
        raise ValueError('An exact reviewed permission transition is required')
    for key in ('previous_manifest_sha256', 'candidate_manifest_sha256'):
        if not isinstance(transition[key], str) or not re.fullmatch(r'[0-9a-f]{64}', transition[key]):
            raise ValueError('Reviewed permission transition has an invalid manifest hash')
    for key in ('added_permissions', 'removed_permissions'):
        values = transition[key]
        if (not isinstance(values, list) or
                any(not isinstance(value, str) or not value.startswith('android.permission.') for value in values) or
                values != sorted(set(values))):
            raise ValueError('Reviewed permission transition has an invalid permission list')
    if (not isinstance(transition['reason'], str) or not transition['reason'].strip() or
            not (transition['added_permissions'] or transition['removed_permissions'])):
        raise ValueError('Reviewed permission transition needs a reason and a nonempty delta')
    for report, key in ((previous, 'previous_manifest_sha256'), (candidate, 'candidate_manifest_sha256')):
        hashes = report.get('input_sha256')
        if not isinstance(hashes, dict) or hashes.get(MANIFEST_PATH) != transition[key]:
            raise ValueError('Reviewed permission transition does not match both source manifests')
    added = sorted(set(candidate['permissions']) - set(previous['permissions']))
    removed = sorted(set(previous['permissions']) - set(candidate['permissions']))
    if added != transition['added_permissions'] or removed != transition['removed_permissions']:
        raise ValueError('APK permission delta differs from the exact reviewed transition')
    return dict(status='identity-and-platform-unchanged-reviewed-permission-transition',
                permission_transition=transition,
                acceptance='UNVERIFIED: static artifact comparison only; permission transition requires review')


def compare(previous, candidate, permission_transition=None):
    if any(report.get('status') != 'signature-verified' for report in (previous, candidate)):
        raise ValueError('Both APK receipts must have verified signatures')
    differences = {key: dict(previous=previous[key], candidate=candidate[key])
                   for key in ('package', 'min_sdk', 'target_sdk', 'native_abis')
                   if previous[key] != candidate[key]}
    if differences:
        raise ValueError('APK identity/permission/platform regression: ' + json.dumps(differences))
    if previous['permissions'] != candidate['permissions']:
        return reviewed_permission_transition(previous, candidate, permission_transition)
    return dict(status='identity-and-permissions-unchanged',
                acceptance='UNVERIFIED: static artifact comparison only')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', required=True, type=Path)
    commands = parser.add_subparsers(dest='command', required=True)
    artifact = commands.add_parser('inspect')
    artifact.add_argument('--build-tools', required=True, type=Path)
    artifact.add_argument('--source', required=True, type=Path)
    artifact.add_argument('apk', type=Path)
    comparison = commands.add_parser('compare')
    comparison.add_argument('--permission-transition', type=Path,
                            help='Exact manifest hashes and permission delta requiring explicit code review')
    comparison.add_argument('previous', type=Path)
    comparison.add_argument('candidate', type=Path)
    args = parser.parse_args()
    receipt = dict(status='incomplete')
    code = 2
    try:
        if args.command == 'inspect':
            receipt.update(inspect(args.apk.resolve(), args.build_tools.resolve(), args.source.resolve()))
            receipt['status'] = 'signature-verified'
        else:
            transition = (json.loads(args.permission_transition.read_text())
                          if args.permission_transition is not None else None)
            receipt.update(compare(json.loads(args.previous.read_text()), json.loads(args.candidate.read_text()),
                                   transition))
        code = 0
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError, zipfile.BadZipFile) as error:
        receipt['error'] = str(error)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(receipt, indent=2) + '\n')
    print(json.dumps(receipt, indent=2))
    return code


if __name__ == '__main__':
    sys.exit(main())
