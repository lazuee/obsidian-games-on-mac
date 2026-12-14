# ARM64 source checks and Unix helpers

These are developer tools, not an installable Wine engine. The app still uses
CrossOver 26 by default. `--arm64` currently exits 2 before touching the default
bottle, even after a successful helper build.

## Verify the sources

From the checkout root:

```bash
python3 -B runtime/arm64/audit_sources.py --fetch
python3 -B runtime/arm64/audit_sources.py
```

The first command fills missing bare Git repositories in the ignored
`build/arm64-sources/` cache. The second checks that cache offline. Both use
the same direct upstream pins:

| Source | Commit | Notices |
| --- | --- | --- |
| [FEX](https://github.com/FEX-Emu/FEX.git) | `4f9c1f1e36443d22d7655477e34f51b95b685bf1` | MIT, `LICENSE` |
| [Wine](https://gitlab.winehq.org/wine/wine.git) | `6a4bd25bb98dd0a840bef4a5ee8e8f4e07f3a987` | LGPL 2.1 or later, `LICENSE`, `COPYING.LIB`, `NOTICES.md` |

Use `--cache DIR` for a separate cache. `--fex REPO` and `--wine REPO` accept
local repositories or credential-free HTTPS mirrors without changing the pins.
The audit never executes upstream scripts, substitutes a branch tip or updates
an existing checkout. A failed Git command prints its arguments, exit status
and stderr. There is no partial JSON on failure.

The JSON report includes license texts, input hashes, notice blob IDs and
unfetched submodule commits. Review submodule and third-party licenses before
distribution. Checks for license text alone do not establish compliance.

## Build and test the standalone helpers

On Apple silicon with Xcode or the Command Line Tools:

```bash
python3 -B runtime/arm64/audit_sources.py --check-host
python3 -B runtime/arm64/build_helpers.py --output build/arm64-helpers
```

The build reads only the pinned FEX repository. It compiles the upstream
`Source/Windows/UnixLib` sources with Apple Clang. The local Darwin header
reports Linux-only `prctl` requests as unsupported. No system headers change.
The output directory must be new. It receives `libwow64fex.so`,
`libarm64ecfex.so`, the FEX license and `inventory.json` only after the checks
pass. The checks verify the ARM64 architecture, load both libraries and call
through the Unix function table to check the process ID and CPU feature probes.

Both helpers built and passed those checks on macOS 26.7.3 with SDK 26.5.
These are **not** the Windows translator DLLs. The pinned Wine source also
contains a stub in `dlls/xtajit64/cpu.c`. This build does not produce a Wine
loader, authorize restricted entitlements, install anything in the app or
verify protected gameplay. No helper goes into `prebuilt/`.

Run the offline fixtures with `python3 -B -m unittest discover -s runtime/arm64`
or as part of `scripts/test.sh`. They do not need the source cache.
