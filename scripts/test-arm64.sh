#!/bin/bash
# Offline checks for the experimental ARM64 runtime, in disposable folders with a copied checkout.
# They prove selection, isolation, dispatch and verification. Fixtures are not Wine or Windows code:
# a passing check here is not evidence that anything translates x86-64 code or runs the game.
set -euo pipefail
trap 'printf "  FAIL line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR
unset "${!OG_@}" VERSION BUILD_NUMBER WINEPREFIX WINEARCH WINESERVER WINELOADER WINEMSYNC WINEDEBUG
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
T=$(cd "$T" && pwd -P)
export HOME="$T/home space"
mkdir -p "$HOME" "$T/checkout space"
cp -cR "$ROOT/scripts" "$ROOT/patches" "$T/checkout space/"
S="$T/checkout space/scripts"
FIXTURE_DIR="$T/fixtures" FIXTURE_LOG="$T/fixture.log"
mkdir -p "$FIXTURE_DIR"
# The pins and the component table, read the way the runtime reads them.
eval "$(cd "$S" && . ./lib.sh && . ./lib-arm64.sh && declare -p ARM64_FEX_COMMIT ARM64_COMPONENTS ARM64_HELPERS)"
. "$S/test-arm64-fixtures.sh"

ok() { printf '  ok   %s\n' "$*"; }
fail() { printf '  FAIL %s\n' "$*" >&2; exit 1; }
# expect_fail <text> <command...>: the command must fail, and say <text>
expect_fail() {
  local text=$1
  shift
  if ( "$@" ) >"$T/out" 2>&1; then fail "unexpected success: $*"; fi
  grep -Fq -- "$text" "$T/out" || { cat "$T/out" >&2; fail "missing '$text' from: $*"; }
}
# derive <runtime> <variable>: the path scripts/config.sh gives that runtime, in its own process
derive() { (OG_RUNTIME=$1; . "$S/config.sh"; eval "printf '%s\n' \"\$$2\""); }
# run <script> <arguments...>: a clean environment with only the fixture inputs in it
HELPERS="$T/artifacts" SOURCE="$T/tree"
run() {
  local script=$1
  shift
  env -i HOME="$HOME" PATH="$PATH" FIXTURE_LOG="$FIXTURE_LOG" OG_ARM64_HELPERS="$HELPERS" \
    OG_ARM64_ENGINE_SOURCE="$SOURCE" "$S/$script" "$@"
}
og() { run build.sh "$@"; }
# tree_sum <directory>: every file's path and SHA-256, so a changed byte shows
tree_sum() { if [ -d "$1" ]; then (cd "$1" && find . -type f -exec shasum -a 256 {} + | sort); fi; }
ENG=$(derive arm64 OG_ENGINE) PREFIX=$(derive arm64 OG_PREFIX) READY=$(derive arm64 OG_READY)
INTEL_ENG=$(derive intel OG_ENGINE)

cat >"$FIXTURE_DIR/loader.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
/* Records the first argument, the way a Wine loader would receive the launcher's path. */
int main(int argc, char **argv) {
  const char *log = getenv("FIXTURE_LOG");
  FILE *f = log ? fopen(log, "a") : NULL;
  if (f) { fprintf(f, "%s\n", argc > 1 ? argv[1] : ""); fclose(f); }
  return 0;
}
C
fixture_artifacts "$HELPERS"
fixture_wine_tree "$SOURCE"

# 1. Default selection keeps the Intel runtime and its arguments.
(
  . "$S/runtime.sh"
  runtime_select status
  [ "$OG_RUNTIME" = intel ] && [ "${#RUNTIME_ARGS[@]}" = 0 ]
  runtime_select status first "second arg"
  [ "$OG_RUNTIME" = intel ] && [ "${#RUNTIME_ARGS[@]}" = 2 ] && [ "${RUNTIME_ARGS[1]}" = "second arg" ]
) || fail 'default runtime selection'
og status >"$T/intel-status"
grep -qx 'runtime=intel' "$T/intel-status" && grep -qx 'engine_name=cx-26.3.0-8' "$T/intel-status" ||
  fail 'Intel status'
[ "$(derive intel OG_SUPPORT)" = "$HOME/Library/Application Support/Obsidian Games" ] || fail 'Intel roots'
ok 'default Intel selection and status are unchanged'

# 2. An explicit --arm64 resolves to its own folders, under every root.
(
  . "$S/runtime.sh"
  runtime_select status --arm64
  [ "$OG_RUNTIME" = arm64 ] && [ "${#RUNTIME_ARGS[@]}" = 0 ]
) || fail 'explicit ARM64 selection'
[ "$(derive arm64 OG_SUPPORT)" = "$HOME/Library/Application Support/Obsidian Games/arm64" ] || fail 'ARM64 support root'
[ "$(derive arm64 OG_BOTTLE)" = "$(derive arm64 OG_SUPPORT)/bottle.app" ] || fail 'ARM64 bottle'
ok 'explicit --arm64 selects its own context'

# 3. The app takes --arm64 before the Intel fast path, so the Intel launcher never starts.
swift_check=$(grep -n 'Bottle.launchARM64()' "$ROOT/app/ObsidianGames.swift" | head -1 | cut -d: -f1)
fast_path=$(grep -n 'if Bottle.installed' "$ROOT/app/ObsidianGames.swift" | head -1 | cut -d: -f1)
[ -n "$swift_check" ] && [ -n "$fast_path" ] && [ "$swift_check" -lt "$fast_path" ] || fail 'Swift fast path order'
ok 'the app checks --arm64 before the installed-bottle fast path'

# 4. Helpers belong under aarch64-unix, never under x86_64-unix.
[ "${#ARM64_HELPERS[@]}" = 2 ] || fail 'helper inventory size'
for row in "${ARM64_HELPERS[@]}"; do
  IFS='|' read -r name dest kind <<<"$row"
  case "$dest" in lib/wine/aarch64-unix/*) ;; *) fail "helper destination $dest" ;; esac
  [ "$kind" = macho-library ] || fail "helper kind $kind"
done
ok 'helper artifacts map to aarch64-unix destinations'

# 5. A missing helper stops the install before anything is written.
expect_fail 'no helper directory' env -i HOME="$HOME" PATH="$PATH" OG_ARM64_HELPERS="$T/none" \
  OG_ARM64_ENGINE_SOURCE="$SOURCE" "$S/build.sh" --arm64 engine
[ ! -e "$ENG" ] || fail 'missing helper changed the ARM64 engine'
HELPERS="$T/partial" && fixture_artifacts "$HELPERS" && rm "$HELPERS/libwow64fex.so"
expect_fail 'missing' og --arm64 engine
[ ! -e "$ENG" ] || fail 'partial helper set changed the ARM64 engine'
ok 'missing helper artifacts fail precisely and write nothing'

# 6. A helper of the wrong CPU is rejected, whatever its name or hash says.
HELPERS="$T/wrong-arch" && fixture_artifacts "$HELPERS"
fixture_macho "$HELPERS/libarm64ecfex.so" x86_64 library
expect_fail 'not an ARM64 shared library' og --arm64 engine
ok 'Intel Mach-O helper is rejected'

# 7. Corrupt bytes, a mismatched inventory and a foreign FEX commit are all rejected.
HELPERS="$T/corrupt" && fixture_artifacts "$HELPERS" && printf junk >>"$HELPERS/libwow64fex.so"
expect_fail 'says' og --arm64 engine
HELPERS="$T/inventory" && fixture_artifacts "$HELPERS"
python3 -I -c 'import json, sys
path = sys.argv[1] + "/inventory.json"
data = json.load(open(path))
data["helper_sha256"]["libwow64fex.so"] = "0" * 64
json.dump(data, open(path, "w"))' "$HELPERS"
expect_fail 'says' og --arm64 engine
HELPERS="$T/commit" && fixture_artifacts "$HELPERS"
python3 -I -c 'import json, sys
path = sys.argv[1] + "/inventory.json"
data = json.load(open(path))
data["sources"]["fex"]["commit"] = "0" * 40
json.dump(data, open(path, "w"))' "$HELPERS"
expect_fail 'pinned FEX commit' og --arm64 engine
HELPERS="$T/nolicense" && fixture_artifacts "$HELPERS" && rm "$HELPERS/LICENSE"
expect_fail 'no LICENSE' og --arm64 engine
HELPERS="$T/artifacts"
ok 'corrupt, mismatched and unlicensed helper artifacts are rejected'

# 8. A missing Windows translator blocks the install and the launch of an otherwise complete runtime.
mv "$SOURCE/lib/wine/aarch64-windows/xtajit64.dll" "$T/xtajit64.dll"
expect_fail 'xtajit64.dll' og --arm64 engine
[ ! -e "$ENG" ] || fail 'incomplete Wine tree changed the ARM64 engine'
mv "$T/xtajit64.dll" "$SOURCE/lib/wine/aarch64-windows/xtajit64.dll"
og --arm64 engine >"$T/engine.log" 2>&1 || { cat "$T/engine.log" >&2; fail "ARM64 engine install"; }
grep -qx '@done' "$T/engine.log" || fail 'ARM64 engine install'
rm "$ENG/lib/wine/aarch64-windows/xtajit64.dll"
og --arm64 status >"$T/status"
grep -qx 'engine=incomplete' "$T/status" && grep -qx 'launch=blocked' "$T/status" || fail 'missing translator readiness'
grep -q 'xtajit64.dll' "$T/status" || fail 'missing translator not named'
ok 'a missing Windows translator blocks readiness and is named'
cp "$SOURCE/lib/wine/aarch64-windows/xtajit64.dll" "$T/xtajit64.arm64ec"
fixture_pe "$SOURCE/lib/wine/aarch64-windows/xtajit64.dll" aa64
expect_fail 'xtajit64.dll' og --arm64 engine
cp "$T/xtajit64.arm64ec" "$SOURCE/lib/wine/aarch64-windows/xtajit64.dll"
ok 'a translator that is an ARM64 DLL rather than ARM64EC is rejected'

# 9. The helpers alone are not a runtime: nothing launches and Wine never starts.
rm -rf "$ENG"
mkdir -p "$ENG/lib/wine/aarch64-unix" "$ENG/$(sed -n 's/^ARM64_NOTICE_DIR=//p' "$S/lib-arm64.sh")"
cp "$HELPERS/libarm64ecfex.so" "$HELPERS/libwow64fex.so" "$ENG/lib/wine/aarch64-unix/"
cp "$HELPERS/LICENSE" "$HELPERS/inventory.json" "$ENG/share/obsidian-games/arm64-helpers/"
og --arm64 status >"$T/status"
grep -qx 'launch=blocked' "$T/status" && grep -qx 'engine=incomplete' "$T/status" || fail 'helpers alone'
expect_fail 'nothing was started' run launch.sh --arm64
[ ! -e "$FIXTURE_LOG" ] || fail 'helpers alone started a loader'
ok 'helpers alone are not launch-ready and start nothing'

# 10. An incompatible prefix is rejected, and neither the prefix nor the engine changes.
rm -rf "$ENG" && og --arm64 engine >/dev/null
rm -rf "$PREFIX" && fixture_prefix "$PREFIX" 8664
before_engine=$(tree_sum "$ENG") before_prefix=$(tree_sum "$PREFIX")
og --arm64 status >"$T/status"
grep -qx 'bottle=incompatible' "$T/status" && grep -qx 'launch=blocked' "$T/status" || fail 'incompatible prefix report'
expect_fail 'not an ARM64 prefix' og --arm64 engine
[ "$(tree_sum "$ENG")" = "$before_engine" ] && [ "$(tree_sum "$PREFIX")" = "$before_prefix" ] ||
  fail 'incompatible prefix changed files'
ok 'an incompatible prefix is rejected before any file changes'

# 11. A failed installation keeps the previous one, whether the check or the publish fails.
rm -rf "$PREFIX" && rm -rf "$ENG" && og --arm64 engine >/dev/null
before=$(tree_sum "$ENG")
mv "$SOURCE/lib/wine/aarch64-windows/wow64.dll" "$T/wow64.dll"
expect_fail 'wow64.dll' og --arm64 engine
mv "$T/wow64.dll" "$SOURCE/lib/wine/aarch64-windows/wow64.dll"
[ "$(tree_sum "$ENG")" = "$before" ] || fail 'failed check changed the installed engine'
cat >"$T/inject.sh" <<'SH'
set -euo pipefail
OG_RUNTIME=arm64
. "$1/lib.sh"; . "$1/lib-wine.sh"; . "$1/lib-arm64.sh"; . "$1/lib-arm64-install.sh"
begin_install engine
# Fail the second move, the one that puts the new tree in place after the old one is set aside.
mv() { if [ "$1" = "$STAGE_DIR" ]; then return 1; fi; command mv "$@"; }
arm64_install_engine "$2" "$3"
SH
expect_fail 'previous one is kept' env -i HOME="$HOME" PATH="$PATH" /bin/bash "$T/inject.sh" "$S" "$SOURCE" "$HELPERS"
[ "$(tree_sum "$ENG")" = "$before" ] && [ ! -e "$ENG.og-previous" ] || fail 'failed publish lost the installed engine'
ok 'failed checks and failed publishes keep the installed ARM64 engine'

# 12. Uninstalling the experiment removes only its own folder, never the Intel data.
mkdir -p "$(derive intel OG_RESOURCES)" "$INTEL_ENG/bin"
printf 'intel\n' >"$(derive intel OG_READY)"
printf 'MAX_FPS=60\n' >"$(derive intel OG_CONFIG)"
og --arm64 uninstall >"$T/uninstall.log"
grep -qx '@done' "$T/uninstall.log" || fail 'ARM64 uninstall'
[ ! -e "$ENG" ] && [ -f "$(derive intel OG_READY)" ] && [ -f "$(derive intel OG_CONFIG)" ] &&
  [ -d "$INTEL_ENG/bin" ] || fail 'uninstall touched Intel data'
ok 'ARM64 uninstall removes only the ARM64 folder and keeps the Intel files'

# 13. Configuration, logs, caches and locks never coincide with the Intel ones.
for var in OG_SUPPORT OG_LOGS OG_CACHE OG_LOCK OG_LOGFILE OG_CONFIG OG_READY OG_ENGINE OG_PREFIX \
  OG_DOWNLOADS OG_SHADER_CACHE OG_MAC_DATA; do
  intel=$(derive intel "$var") arm=$(derive arm64 "$var")
  [ "$intel" != "$arm" ] || fail "$var is shared"
  case "$arm" in *"/arm64"*|*"/arm64/"*|*arm64.lock) ;; *) fail "$var is not in an ARM64 folder: $arm" ;; esac
done
ok 'ARM64 configuration, logs, caches, locks and engine paths are separate'

# 14. The Intel bottle is never touched: ARM64 commands leave its files alone.
og --arm64 status >/dev/null
expect_fail 'nothing was started' run launch.sh --arm64
[ ! -e "$(derive intel OG_LOGFILE)" ] || fail 'ARM64 request wrote the Intel log'
ok 'ARM64 status and launch write no Intel log'

# 15. No Intel Wine starts while an ARM64 request is refused.
mkdir -p "$INTEL_ENG/bin" "$INTEL_ENG/lib/wine/x86_64-unix"
printf '#!/bin/bash\ntouch "%s/intel-started"\n' "$T" >"$INTEL_ENG/bin/wine"
cp "$INTEL_ENG/bin/wine" "$INTEL_ENG/bin/wineserver"
cp "$INTEL_ENG/bin/wine" "$INTEL_ENG/lib/wine/x86_64-unix/wine"
chmod 755 "$INTEL_ENG/bin/wine" "$INTEL_ENG/bin/wineserver" "$INTEL_ENG/lib/wine/x86_64-unix/wine"
expect_fail 'nothing was started' run launch.sh --arm64
expect_fail 'not available' og --arm64 game
[ ! -e "$T/intel-started" ] || fail 'an ARM64 request started the Intel Wine'
ok 'refused ARM64 requests start no Intel Wine process'

# 16. The packaged scripts keep the runtime they were asked for.
PKG="$T/Obsidian Games.app/Contents/Resources"
mkdir -p "$PKG" && cp -cR "$S" "$PKG/scripts"
env -i HOME="$HOME" PATH="$PATH" "$PKG/scripts/build.sh" --arm64 status >"$T/pkg-status"
grep -qx 'runtime=arm64' "$T/pkg-status" && grep -qx 'artifacts=missing' "$T/pkg-status" || fail 'packaged status'
env -i HOME="$HOME" PATH="$PATH" "$PKG/scripts/status.sh" --arm64 >"$T/pkg-status"
grep -qx 'runtime=arm64' "$T/pkg-status" || fail 'packaged status.sh'
expect_fail 'nothing was started' env -i HOME="$HOME" PATH="$PATH" "$PKG/scripts/launch.sh" --arm64
env -i HOME="$HOME" PATH="$PATH" "$PKG/scripts/build.sh" status >"$T/pkg-status"
grep -qx 'runtime=intel' "$T/pkg-status" || fail 'packaged Intel default'
ok 'packaged scripts keep --arm64 and the Intel default'

# 17. Fixture-only: a complete fixture runtime reports ready and dispatches to its loader.
rm -rf "$ENG" && og --arm64 engine >/dev/null
rm -rf "$PREFIX" && fixture_prefix "$PREFIX" aa64
printf 'fixture\n' >"$READY"
og --arm64 status >"$T/status"
grep -qx 'launch=ready' "$T/status" && grep -qx 'bottle=ready' "$T/status" && grep -qx 'engine=complete' "$T/status" ||
  fail 'complete fixture readiness'
run launch.sh --arm64 >/dev/null
grep -Fq 'obs_launcher.exe' "$FIXTURE_LOG" || fail 'ARM64 launch did not dispatch to its loader'
[ -e "$(derive arm64 OG_WINE_LOG)" ] || fail 'ARM64 launch wrote no ARM64 log'
ok 'fixture: a complete ARM64 runtime reports ready and dispatches to its own loader'

# Real artifacts, if this checkout has a helper build. This verifies the helpers only.
if [ -d "$ROOT/build/arm64-helpers" ]; then
  (. "$S/lib.sh" && . "$S/lib-arm64.sh" && OG_ARM64_HELPERS="$ROOT/build/arm64-helpers" &&
    [ -z "$(arm64_artifact_problems "$ROOT/build/arm64-helpers")" ]) || fail 'the built helper artifacts do not verify'
  ok 'built helper artifacts verify against their inventory (helpers only, no runtime)'
fi
