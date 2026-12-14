"""Exercise the fetch and notice checks using disposable Git repositories only."""

import hashlib
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import audit_sources as audit
from source_store import Snapshot, source_url


MIT = ('Permission is hereby granted, free of charge ...\n'
       'The above copyright notice ... The software is provided ...')
LGPL = 'GNU Lesser General Public License ... either version 2.1 ... any later version'
COPYING = 'GNU Lesser General Public License\nVersion 2.1'


def git(repo, *args):
    env = {k: v for k, v in os.environ.items() if not k.startswith('GIT_')}
    env.update(GIT_CONFIG_NOSYSTEM='1', GIT_CONFIG_GLOBAL=os.devnull, GIT_ALLOW_PROTOCOL='file')
    return subprocess.check_output([
        'git', '-c', 'user.name=Fixture', '-c', 'user.email=test@example.invalid',
        '-c', 'core.hooksPath=/dev/null', *args
    ], cwd=repo, env=env, text=True).strip()


def commit(repo, files):
    if not repo.exists():
        repo.mkdir()
        git(repo, 'init', '--quiet', '--template=')
    for name, text in files.items():
        file = repo / name
        file.parent.mkdir(exist_ok=True, parents=True)
        file.write_text(text, encoding='utf-8')
    git(repo, 'add', '--', *files)
    git(repo, 'commit', '-qm', 'test: pin fixture notices')
    return git(repo, 'rev-parse', 'HEAD')


class SourceAudit(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='source review ')
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.cache = self.root / 'local cache'
        self.sources = {name: str(self.root / name) for name in audit.PINS}

    def run_cli(self, *args):
        cmd = [sys.executable, '-B', audit.__file__, '--cache', self.cache, *args]
        return subprocess.run(cmd, capture_output=True, text=True)

    def fixtures(self):
        fex = self.root / 'fex'
        commit(fex, {'LICENSE': MIT, **dict.fromkeys(audit.INPUTS['fex'], 'fixture')})
        git(fex, 'update-index', '--add', '--cacheinfo', '160000,' + 'a' * 40 + ',third-party')
        fex_rev = commit(fex, {'vendor/NOTICE': 'Fixture attribution'})
        wine_rev = commit(self.root / 'wine', {'COPYING.LIB': COPYING, 'LICENSE': LGPL,
                                               'NOTICES.md': '# Third-party notices',
                                               **dict.fromkeys(audit.INPUTS['wine'], 'fixture')})
        return {'fex': (self.sources['fex'], fex_rev), 'wine': (self.sources['wine'], wine_rev)}

    def test_fetch_then_identical_offline_review(self):
        pins = self.fixtures()
        with patch.dict(audit.PINS, pins, clear=True):
            commit(self.root / 'fex', {'LICENSE': 'Changed license at HEAD'})
            report = audit.audit(self.cache, {}, fetch=True)
            self.assertEqual(report, audit.audit(self.cache, {}))
            with self.assertRaisesRegex(ValueError, 'refusing to replace'):
                audit.audit(self.cache, self.sources, fetch=True)
        self.assertTrue(report['manual_license_review_required'])
        result = report['sources']
        self.assertEqual(set(result), {'fex', 'wine'})
        self.assertEqual(result['fex']['licenses']['LICENSE']['text'], MIT)
        self.assertEqual(result['fex']['commit'], pins['fex'][1])
        self.assertIn('vendor/NOTICE', result['fex']['notice_blobs'])
        self.assertIn('NOTICES.md', result['wine']['notice_blobs'])
        self.assertEqual(result['fex']['submodules_not_fetched'], {'third-party': 'a' * 40})
        self.assertEqual(result['wine']['input_sha256']['loader/main.c'], hashlib.sha256(b'fixture').hexdigest())

    def test_failed_review_publishes_no_cache_entries(self):
        pins = self.fixtures()
        self.sources['wine'] = str(self.root / 'missing')
        with patch.dict(audit.PINS, pins, clear=True), self.assertRaisesRegex(ValueError, 'wine@'):
            audit.audit(self.cache, self.sources, fetch=True)
        self.assertEqual(list(self.cache.iterdir()), [])

    def test_missing_cache_does_not_fetch_or_emit_partial_json(self):
        result = self.run_cli()
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, '')
        self.assertIn(audit.PINS['fex'][1], result.stderr)
        self.assertIn('missing local Git repository', result.stderr)
        self.assertFalse(self.cache.exists())

    def test_missing_pin_reports_exact_fetch_instead_of_using_head(self):
        repo = self.root / 'fex'
        commit(repo, {'LICENSE': 'Default branch, not the pinned revision'})
        result = self.run_cli('--fex', repo)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, '')
        summary, command, stderr = result.stderr.split('\n', 2)
        revision = audit.PINS['fex'][1]
        self.assertIn('fex@' + revision, summary)
        self.assertRegex(summary, r'git fetch failed \([1-9]\d*\)$')
        self.assertTrue(command.startswith('command: '))
        argv = shlex.split(command[len('command: '):])
        self.assertEqual(argv[0], 'git')
        self.assertEqual(argv[argv.index('fetch'):], [
            'fetch', '--quiet', '--no-tags', '--no-recurse-submodules', '--depth=1',
            '--', repo.resolve().as_uri(), revision,
        ])
        self.assertTrue(stderr.strip())

    def test_unrecognized_notice_and_symlink_are_rejected(self):
        repo = self.root / 'fex mirror'
        rev = commit(repo, {'LICENSE': 'All rights reserved.'})
        with self.assertRaisesRegex(ValueError, 'MIT notice not recognized'):
            audit.inventory(Snapshot(self.root, 'fex', str(repo), rev))
        (repo / 'LICENSE').unlink()
        (repo / 'LICENSE').symlink_to('other')
        git(repo, 'add', '--', 'LICENSE')
        rev = commit(repo, {'other': 'not a license'})
        self.cache.mkdir()
        with self.assertRaisesRegex(ValueError, 'missing regular file: LICENSE'):
            audit.inventory(Snapshot(self.cache, 'fex', str(repo), rev))

    def test_missing_loader_input_stops_review(self):
        pins = self.fixtures()
        repo = self.root / 'wine'
        git(repo, 'rm', 'loader/main.c')
        git(repo, 'commit', '-qm', 'test: drop loader')
        pins['wine'] = (str(repo), git(repo, 'rev-parse', 'HEAD'))
        with patch.dict(audit.PINS, pins), self.assertRaisesRegex(ValueError, 'missing regular file: loader/main.c'):
            audit.audit(self.cache, self.sources)

    def test_only_full_commit_ids_are_accepted(self):
        for revision in ('main', 'a' * 12, 'a' * 40 + '^', 'HEAD'):
            with self.subTest(revision=revision), self.assertRaisesRegex(ValueError, 'full commit ID'):
                Snapshot(self.root, 'fex', str(self.root), revision)

    def test_non_https_and_inline_credentials_are_rejected(self):
        for url in ('http://example.invalid/repo', 'ssh://example.invalid/src',
                    'https://token@example.invalid/repo', 'https://example.invalid/repo?key=abc'):
            with self.subTest(url=url), self.assertRaises(ValueError):
                source_url(url)


if __name__ == '__main__':
    unittest.main()
