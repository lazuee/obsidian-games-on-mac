#!/bin/bash
# Run against a freshly built bundle, not an installed app or a real bottle.
set -euo pipefail
[ "$#" -eq 1 ] || { echo 'Usage: test-app.sh <built.app>' >&2; exit 2; }
case "$1" in /Applications/*) echo 'Use a build, not an installed app.' >&2; exit 2 ;; esac
app=$(cd "$1" && pwd -P)
case "$app" in /Applications/*) echo 'Use a build, not an installed app.' >&2; exit 2 ;; esac
unset "${!OG_@}" WINEPREFIX WINELOADER WINESERVER WINEDLLPATH VERSION BUILD_NUMBER
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
T=$(cd "$T" && pwd -P)
export HOME="$T/home" OG_SUPPORT="$T/support space" OG_CACHE="$T/cache" OG_LOGS="$T/logs"
export CFFIXED_USER_HOME="$HOME" OG_ENGINE_WORK="$T/work"
mkdir -p "$HOME"
# shellcheck source=scripts/config.sh
. "$(dirname "$0")/config.sh"

codesign --verify --deep --strict "$app"
installer="$app/Contents/MacOS/$APP_EXECUTABLE"
scripts="$app/Contents/Resources/scripts"
[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = "$APP_ID" ]
lipo "$installer" -verify_arch arm64
"$scripts/build.sh" status >"$T/status"
grep -qxF "engine_name=$ENGINE_NAME" "$T/status"
grep -qx 'ready=no' "$T/status"
[ ! -e "$OG_SUPPORT" ]

# Satisfy Bottle.installed so this also covers the Swift fast path. A regression
# must not start Wine, download an engine or leave a window open on the runner.
mkdir -p "$OG_ENGINE/bin" "$OG_GAME_DIR/Launcher" "$OG_RESOURCES/scripts"
printf 'fixture\n' >"$OG_READY"
printf 'MAX_FPS=42\n' >"$OG_CONFIG"
touch "$OG_GAME_DIR/Launcher/$LAUNCHER_NAME"
for stub in "$OG_ENGINE/bin/wine" "$OG_RESOURCES/scripts/launch.sh"; do
  printf '#!/bin/bash\ntouch %q\nexit 17\n' "$OG_SUPPORT/ran" >"$stub"
  chmod 755 "$stub"
done

reject_runtime() {
  local rc=0
  /usr/bin/perl -e 'alarm 10; exec @ARGV or die $!' "$@" >"$T/out" 2>"$T/err" || rc=$?
  if [ "$rc" != 2 ] || [ -s "$T/out" ] || ! grep -Fq -- '--arm64 is unavailable' "$T/err"; then
    printf 'Unexpected result (%s): %s\n' "$rc" "$*" >&2
    head -n 3 "$T/err" >&2
    exit 1
  fi
}
reject_runtime "$installer" --arm64
reject_runtime "$scripts/build.sh" --arm64 status
reject_runtime "$scripts/launch.sh" --arm64
reject_runtime "$scripts/build.sh" uninstall --arm64
[ ! -e "$OG_SUPPORT/ran" ] && [ ! -e "$OG_LOCK" ] && [ ! -e "$OG_CACHE" ] && [ ! -e "$OG_LOGS" ] || exit 1
[ -x "$OG_ENGINE/bin/wine" ] && [ -f "$OG_GAME_DIR/Launcher/$LAUNCHER_NAME" ] || exit 1
[ "$(<"$OG_CONFIG")" = MAX_FPS=42 ] && [ "$(<"$OG_READY")" = fixture ] || exit 1
echo '  ok   signed app, default engine and no fallback to the installed bottle'
