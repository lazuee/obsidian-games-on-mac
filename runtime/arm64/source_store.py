"""Read a single pinned Git snapshot in a fresh, isolated bare repository."""

import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
from urllib.parse import urlsplit


class GitFailure(Exception):
    def __init__(self, project, revision, operation, result):
        super().__init__(f'{project}@{revision}: git {operation} failed ({result.returncode})\n'
                         f'command: {shlex.join(result.args)}')
        self.stderr = result.stderr

    def report(self):
        # Git's diagnostics can contain non-UTF-8 paths.
        print(self, file=sys.stderr, flush=True)
        sys.stderr.buffer.write(self.stderr)


def source_url(source):
    url = urlsplit(source)
    if not url.scheme:
        path = Path(source).resolve()
        if not path.is_dir():
            raise ValueError(f'missing local Git repository: {path}')
        return path.as_uri(), 'file'
    if (url.scheme != 'https' or not url.hostname or url.username is not None
            or url.query or url.fragment or any(c.isspace() for c in source)):
        raise ValueError('expected a local Git repository or a credential-free HTTPS mirror')
    return source, 'https'


class Snapshot:
    def __init__(self, directory, project, source, revision):
        if not re.fullmatch('[0-9a-f]{40}', revision):
            raise ValueError('expected a full commit ID')
        url, protocol = source_url(source)
        self.project, self.revision = project, revision
        self.path = directory / project
        self.path.mkdir()
        self.env = {k: v for k, v in os.environ.items() if not k.startswith('GIT_')}
        self.env.update(GIT_ALLOW_PROTOCOL=protocol, GIT_TERMINAL_PROMPT='0',
                        GIT_CONFIG_NOSYSTEM='1', GIT_CONFIG_GLOBAL=os.devnull)
        self.git('init', '--quiet', '--bare', '--template=')
        self.git('fetch', '--quiet', '--no-tags', '--no-recurse-submodules', '--depth=1', '--', url, revision)
        if self.git('rev-parse', 'FETCH_HEAD^{commit}').decode().strip() != revision:
            raise ValueError('fetched commit differs from pin')
        # A cached FETCH_HEAD alone isn't a GC root.
        self.git('update-ref', 'refs/pins/' + revision, revision)
        self.files, self.links = {}, {}
        for item in self.git('ls-tree', '-rz', revision).split(b'\0'):
            if not item:
                continue
            header, name = item.split(b'\t', 1)
            mode, kind, oid = header.decode().split()
            if kind == 'commit':
                self.links[os.fsdecode(name)] = oid
            elif mode in ('100644', '100755'):
                self.files[os.fsdecode(name)] = oid

    def git(self, *args):
        cmd = ['git', '-c', 'core.hooksPath=/dev/null', '-c', 'http.followRedirects=false',
               '-c', 'fetch.fsckObjects=true', *args]
        result = subprocess.run(cmd, cwd=self.path, env=self.env, stdin=subprocess.DEVNULL, capture_output=True)
        if result.returncode:
            raise GitFailure(self.project, self.revision, args[0], result)
        return result.stdout

    def blob(self, name):
        if name not in self.files:
            raise ValueError(f'missing regular file: {name}')
        data = self.git('cat-file', 'blob', self.files[name])
        if not data.strip():
            raise ValueError(f'empty file: {name}')
        return data
