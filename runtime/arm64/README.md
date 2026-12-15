# ARM64 source checks and Unix helpers

These are developer tools, not an installable Wine engine. The app still uses
CrossOver 26 by default. `--arm64` selects an isolated experimental runtime. It
is never runnable from the helpers alone, and it never falls back to the Intel
installation.

## Runtime selection and status

`--arm64` is read once by `scripts/runtime.sh` before any path, setting, lock,
log or subprocess is resolved. Without it the Intel runtime is used, as before.
It is accepted only by these commands:

| Command | With `--arm64` |
| --- | --- |
| `build.sh status`, `status.sh` | Reports the ARM64 runtime with `runtime=arm64`. Writes nothing. |
| `build.sh engine`, `install-engine.sh` | Verifies the helpers and the Wine tree, stages the engine and publishes it only when complete. Stops before any write if the prefix is not ARM64. |
| `build.sh uninstall`, `uninstall.sh` | Removes only the ARM64 folders. |
| `launch.sh` | Starts Wine only when every check passes. Otherwise it stops and says what is missing. |

Other commands (`patches`, `game`, `configure`, `find-download`, `list-zip`,
`check-zip`, `copy-scripts`, `set-retina-scale`, `mtld3d`, `collect-logs`,
`make-app`) reject `--arm64` with status 2. A repeated `--arm64` is also status 2.

ARM64 folders sit under each Intel root: `Obsidian Games/arm64/` for the engine,
bottle and settings, `Logs/Obsidian Games/arm64/` and `Caches/Obsidian Games/arm64/`.
Nothing there is shared with, migrated from or deleted with the Intel bottle.

`build.sh --arm64 status` prints one line per prerequisite:

- `artifacts=ok|missing|invalid` with `artifact_problem=` lines for the helpers
- `engine=missing|incomplete|complete` with `problem=` lines for the Wine tree
- `bottle=missing|incompatible|ready`
- `launch=ready|blocked`
- `unverified=` lines for what no command checks: the loader and its signing
  authorization, the graphics and audio stack, and protected gameplay

`launch=ready` requires a complete engine, an ARM64 prefix and an installed game.
Helpers alone give `launch=blocked`.

Install the ARM64 engine from a Wine tree with `bin/` and `lib/wine/`, using
`OG_ARM64_ENGINE_SOURCE`, and the helpers from `OG_ARM64_HELPERS` (defaults to
`build/arm64-helpers`). The tree must contain every component listed in
`scripts/lib-arm64.sh`; this repository builds none.

## Blockers

Each unavailable piece, with what was attempted in this checkout:

| Missing | Expected location | Architecture and role | Source | Attempted | Result | Next prerequisite |
| --- | --- | --- | --- | --- | --- | --- |
| Windows ARM64EC translator | `lib/wine/aarch64-windows/xtajit64.dll` | PE, ARM64EC (COFF machine `0xa641`), as the pinned source's `arm64ec` configuration builds it. Runs x86-64 code for ARM64EC. | Pinned Wine `dlls/xtajit64`, but `cpu.c` reports `x64 emulation not implemented`. | No build. A tree without it is refused (`scripts/test-arm64.sh`). | Not built. | A translator that actually runs x86-64 code. The stub is not a working translator. |
| WoW64 core and thunks | `lib/wine/aarch64-windows/wow64.dll`, `wow64win.dll` | PE, ARM64. Hosts 32-bit and 64-bit Windows code. | Pinned Wine `dlls/wow64`, `dlls/wow64win`. | No build. | Not built. | Built Wine ARM64 DLLs, paired with the translator. |
| NTDLL, win32u and macOS driver, Windows side | `lib/wine/aarch64-windows/ntdll.dll`; `lib/wine/aarch64-unix/ntdll.so`, `win32u.so`, `winemac.so` | Mach-O ARM64 Unix side and PE ARM64 Windows side. | Pinned Wine tree. | No build. | Not built. | A complete Wine ARM64 build. |
| Wine loader and server | `bin/wine`, `bin/wineserver` | Mach-O ARM64 executables. | Pinned Wine tree, configured with `--enable-archs=aarch64,x86_64` and built with `make`. | `wineserver` builds and starts. The loader builds, and `wine --version` runs. | Built, but `wine wineboot` is killed (status 137). | Resolve the loader entitlement below. |
| Loader signing authorization | `loader/wine.app`, from `loader/wine_arm64_entitlements.plist` | Carries `com.apple.developer.cross-architecture-support`, a restricted entitlement. | Pinned Wine tree. | Unified log: AMFI rejects the ad-hoc signature ("contains restricted entitlements") and the kernel refuses the binary. | Blocked. | A signing identity whose provisioning profile grants this entitlement. Removing it from this build would bypass the Apple restriction, so that needs an explicit decision. |
| ARM64EC FEX PE side | Not in the pinned tree | Would load `libarm64ecfex.so` from `aarch64-unix`. | Pinned Wine tree has no reference to `libarm64ecfex` or `libwow64fex`. | Search of `build/wine-src`. | Unverified: the loader has no code path for these helpers. | Identify the matching loader hook before the helpers can run. |
| Graphics and audio stack | Not defined | Not defined. | Not established. | Not attempted. | Unverified. | Choose and verify a stack on this Mac. |
| Protected gameplay | Not applicable | Not applicable. | Not applicable. | Not attempted. | Unverified. | A successful, user-clicked session with AlphaGuard active. |

The helpers, `libarm64ecfex.so` and `libwow64fex.so`, go in `lib/wine/aarch64-unix/`.
They are Unix shared libraries, not translator DLLs. The helper build itself
passed in an earlier session (exit 0).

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
