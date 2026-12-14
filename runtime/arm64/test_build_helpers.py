"""Offline host and artifact checks; no compiler, signing account or real bottle."""

import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import audit_sources as audit
import build_helpers as build


class BuildChecks(unittest.TestCase):
    def test_host_check_uses_the_local_sdk_not_an_os_version_allowlist(self):
        with patch.object(audit.platform, 'mac_ver', return_value=('26.7.3', (), '')), \
                patch.object(audit.subprocess, 'run') as run:
            run.side_effect = [subprocess.CompletedProcess([], 0, stdout=value + '\n')
                               for value in ('1', '/fixture/clang++', '26.5')]
            self.assertEqual(audit.check_host(), {'macos': '26.7.3', 'apple_silicon': True,
                                                  'compiler': '/fixture/clang++', 'sdk': '26.5'})

    def test_intel_or_missing_toolchain_stops_build(self):
        with patch.object(audit.platform, 'mac_ver', return_value=('26.7.3', (), '')), \
                patch.object(audit.subprocess, 'run') as run:
            run.return_value = subprocess.CompletedProcess([], 0, stdout='0\n')
            with self.assertRaisesRegex(ValueError, 'Apple silicon'):
                audit.check_host()
            run.side_effect = [subprocess.CompletedProcess([], 0, stdout='1\n'),
                               subprocess.CompletedProcess([], 1, stderr='no compiler')]
            with self.assertRaisesRegex(ValueError, 'missing macOS compiler: no compiler'):
                audit.check_host()

    def test_host_check_rejects_source_options(self):
        for args in [('--fex', '/not/a/repo'), ('--fetch',)]:
            cmd = [sys.executable, '-B', audit.__file__, '--check-host', *args]
            result = subprocess.run(cmd, capture_output=True, text=True)
            self.assertEqual(result.returncode, 2)
            self.assertIn('--check-host cannot be combined', result.stderr)
            self.assertEqual(result.stdout, '')

    def test_wrong_architecture_or_missing_helper_export_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'fixture.so'
            path.write_bytes(b'fixture')
            with patch.object(build.subprocess, 'check_output', return_value='x86_64\n'):
                with self.assertRaisesRegex(ValueError, 'expected arm64'):
                    build.verify_helper(path)
            with patch.object(build.subprocess, 'check_output', side_effect=['arm64\n', 'other\n']):
                with self.assertRaisesRegex(ValueError, 'missing Wine Unix call table'):
                    build.verify_helper(path)
            with patch.object(build.subprocess, 'check_output', side_effect=['arm64\n', '___wine_unix_call_funcs\n']):
                self.assertEqual(build.verify_helper(path), hashlib.sha256(b'fixture').hexdigest())

    def test_no_existing_directory_is_replaced(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            sentinel = path / 'fixture'
            sentinel.write_bytes(b'preserve')
            with self.assertRaisesRegex(ValueError, 'refusing to replace'):
                build.run(path / 'missing', path)
            self.assertEqual(sentinel.read_bytes(), b'preserve')


if __name__ == '__main__':
    unittest.main()
