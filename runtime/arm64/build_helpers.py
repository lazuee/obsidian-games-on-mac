#!/usr/bin/env python3
"""Build and smoke-test FEX's standalone Unix helpers from a local pinned snapshot."""

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

from audit_sources import DEFAULT_ROOT, FEX_DIR, check_host, review
from source_store import GitFailure


HERE = Path(__file__).resolve().parent
HELPERS = ('libwow64fex.so', 'libarm64ecfex.so')


def verify_helper(path):
    if subprocess.check_output(['lipo', '-archs', path], text=True).strip() != 'arm64':
        raise ValueError(f'{path}: expected arm64 Mach-O')
    symbols = subprocess.check_output(['nm', '-gjU', path], text=True).splitlines()
    if '___wine_unix_call_funcs' not in symbols:
        raise ValueError(f'{path}: missing Wine Unix call table')
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(cache, output):
    if output.exists() or output.is_symlink():
        raise ValueError(f'refusing to replace existing output: {output}')
    host = check_host()
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='og-helpers-', dir=output.parent) as tmp:
        work = Path(tmp).resolve()
        repos, report = review(work, {'fex': str(cache / 'fex')})
        fex = repos['fex']
        for name in ('FEXUnixLib.h', 'FEXUnixLib.cpp'):
            (work / name).write_bytes(fex.blob(f'{FEX_DIR}/{name}'))

        # Both Windows clients use the same Unix call table under different library names.
        stage = work / 'helpers'
        stage.mkdir()
        # Invoking the CLT compiler by absolute path can omit the SDK's C++ headers.
        compiler = ['/usr/bin/xcrun', '--sdk', 'macosx', 'clang++', '-arch', 'arm64', '-std=c++17', '-O2']
        obj = work / 'helper.o'
        subprocess.run([*compiler, '-I', HERE / 'darwin', '-c', work / 'FEXUnixLib.cpp', '-o', obj], check=True)
        for name in HELPERS:
            subprocess.run([*compiler, '-dynamiclib', obj, '-install_name', '@rpath/' + name,
                            '-o', stage / name], check=True)
        report['helper_sha256'] = {name: verify_helper(stage / name) for name in HELPERS}
        probe = work / 'test-helper'
        subprocess.run([*compiler, '-I', work, HERE / 'test_helper.cpp', '-o', probe], check=True)
        subprocess.run([probe, *(stage / name for name in HELPERS)], check=True)

        report['sdk'] = host['sdk']
        report['compiler'] = subprocess.check_output([host['compiler'], '--version'], text=True).splitlines()[0]
        report['local_sha256'] = {p: hashlib.sha256((HERE / p).read_bytes()).hexdigest()
                                  for p in ('darwin/sys/prctl.h', 'test_helper.cpp', 'build_helpers.py')}
        (stage / 'LICENSE').write_bytes(fex.blob('LICENSE'))
        (stage / 'inventory.json').write_text(json.dumps(report, sort_keys=True, indent=2) + '\n', encoding='utf-8')
        stage.rename(output)
    print(f'Built and tested both arm64 FEX Unix helpers in {output}. No engine was installed.')


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument('--cache', type=Path, default=DEFAULT_ROOT, help='local source cache')
    parser.add_argument('--output', type=Path, required=True, help='new output directory')
    args = parser.parse_args()
    try:
        run(args.cache, args.output)
    except GitFailure as exc:
        exc.report()
        parser.exit(1)
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f'helper build: {exc}\n')


if __name__ == '__main__':
    main()
