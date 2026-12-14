#!/usr/bin/env python3
"""Verify direct upstream Git pins and collect notices without running source code."""

import argparse
import hashlib
import json
from pathlib import Path
import platform
import re
import subprocess
import tempfile

from source_store import GitFailure, Snapshot


DEFAULT_ROOT = Path(__file__).resolve().parents[2] / 'build' / 'arm64-sources'
PINS = {
    'fex': ('https://github.com/FEX-Emu/FEX.git', '4f9c1f1e36443d22d7655477e34f51b95b685bf1'),
    'wine': ('https://gitlab.winehq.org/wine/wine.git', '6a4bd25bb98dd0a840bef4a5ee8e8f4e07f3a987'),
}
FEX_DIR = 'Source/Windows/UnixLib'
INPUTS = {
    'fex': (f'{FEX_DIR}/FEXUnixLib.cpp', f'{FEX_DIR}/FEXUnixLib.h'),
    'wine': ('loader/main.c', 'loader/wine_arm64_entitlements.plist', 'dlls/xtajit64/cpu.c'),
}
LICENSES = {
    'wine': {'LICENSE': 'LGPL-2.1-or-later', 'COPYING.LIB': 'LGPL-2.1', 'NOTICES.md': 'third-party notices'},
    'fex': {'LICENSE': 'MIT'},
}
MARKERS = {
    'MIT': ('permission is hereby granted, free of charge', 'the above copyright notice', 'the software is provided'),
    'LGPL-2.1-or-later': ('gnu lesser general public license', 'either version 2.1', 'any later version'),
    'LGPL-2.1': ('gnu lesser general public license', 'version 2.1'),
    'third-party notices': ('third-party notices',),
}


def inventory(repo):
    notices = {}
    for name, expected in LICENSES[repo.project].items():
        data = repo.blob(name)
        text = data.decode('utf-8')
        normalized = ' '.join(text.lower().split())
        if not all(phrase in normalized for phrase in MARKERS[expected]):
            raise ValueError(f'{name}: expected {expected} notice not recognized; review manually')
        notices[name] = {'expected': expected, 'sha256': hashlib.sha256(data).hexdigest(), 'text': text}
    blobs = {name: oid for name, oid in repo.files.items() if re.match(
        r'^(?:licen[sc]e|copying|notices?)(?:[._-]|$)', name.rsplit('/', 1)[-1], re.I)}
    hashes = {name: hashlib.sha256(repo.blob(name)).hexdigest() for name in INPUTS[repo.project]}
    return {'commit': repo.revision, 'upstream': PINS[repo.project][0], 'licenses': notices,
            'input_sha256': hashes, 'notice_blobs': blobs, 'submodules_not_fetched': repo.links}


def review(directory, sources):
    repos, reports = {}, {}
    for name, source in sources.items():
        revision = PINS[name][1]
        try:
            repos[name] = Snapshot(directory, name, source, revision)
            reports[name] = inventory(repos[name])
        except (OSError, ValueError) as exc:
            raise ValueError(f'{name}@{revision}: {exc}') from exc
    return repos, {'manual_license_review_required': True, 'sources': reports}


def audit(root, mirrors, fetch=False):
    sources, missing = {}, []
    for name, (url, _) in PINS.items():
        dest = root / name
        if fetch and not dest.exists() and not dest.is_symlink():
            sources[name] = mirrors.get(name, url)
            missing.append(name)
        else:
            if fetch and name in mirrors:
                raise ValueError(f'refusing to replace existing cache: {dest}')
            sources[name] = mirrors.get(name, str(dest))
    if missing:
        root.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='og-source-review-', dir=root if missing else None) as tmp:
        repos, report = review(Path(tmp), sources)
        # Never publish a partial source inventory after a pin or license check fails.
        for name in missing:
            repos[name].path.rename(root / name)
        return report


def check_host():
    """Check for the Apple silicon compiler and SDK, not runtime support or signing."""
    version = platform.mac_ver()[0]
    if not version:
        raise ValueError('building the Unix helpers requires macOS')
    # A translated Python process can report x86_64 even on Apple silicon.
    cpu = subprocess.run(['/usr/sbin/sysctl', '-n', 'hw.optional.arm64'], capture_output=True, text=True)
    if cpu.returncode or cpu.stdout.strip() != '1':
        raise ValueError('could not confirm Apple silicon hardware')
    host = {'macos': version, 'apple_silicon': True}
    for key, args in [('compiler', ['--find', 'clang++']), ('sdk', ['--show-sdk-version'])]:
        result = subprocess.run(['/usr/bin/xcrun', '--sdk', 'macosx', *args], capture_output=True, text=True)
        if result.returncode or not result.stdout.strip():
            raise ValueError(f'missing macOS {key}: {result.stderr.strip()}')
        host[key] = result.stdout.strip()
    return host


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument('--check-host', action='store_true', help='check only the Unix helper build tools')
    parser.add_argument('--fetch', action='store_true', help='populate missing cache entries from pinned upstreams')
    parser.add_argument('--cache', type=Path, help=f'Git cache (default: {DEFAULT_ROOT})')
    for project in PINS:
        parser.add_argument('--' + project, default=argparse.SUPPRESS, metavar='REPO',
                            help=f'local Git repository or HTTPS mirror for {project}')
    repos = vars(parser.parse_args())
    host_only, fetch, root = repos.pop('check_host'), repos.pop('fetch'), repos.pop('cache')
    if host_only and (repos or fetch or root):
        parser.error('--check-host cannot be combined with source options')
    try:
        result = check_host() if host_only else audit(root or DEFAULT_ROOT, repos, fetch)
    except GitFailure as exc:
        exc.report()
        parser.exit(1)
    except (OSError, ValueError) as exc:
        parser.exit(1, f'source audit: {exc}\n')
    print(json.dumps(result, indent=2, sort_keys=True))


if __name__ == '__main__':
    main()
