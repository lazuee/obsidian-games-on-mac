#!/bin/bash
# Starts the launcher in the ARM64 runtime. Wine starts only when every component, the prefix and
# the game are in place; otherwise this stops with the reasons and nothing runs.
set -euo pipefail
OG_RUNTIME=arm64
. "$(dirname "$0")/lib.sh"
require_no_args "$@"
. "$HERE/lib-wine.sh"
. "$HERE/lib-arm64.sh"
. "$HERE/lib-arm64-status.sh"

begin_install launch
arm64_require_launchable
launcher=$(launcher_exe)
export WINEPREFIX="$OG_PREFIX" WINEDLLOVERRIDES="$DLL_OVERRIDES" WINEDEBUG="$DEFAULT_WINEDEBUG"
export WINEMSYNC="$DEFAULT_WINEMSYNC" WINE_COMPATDB="$COMPATDB"
cd "${launcher%/*}"
exec 9>&-
exec "$OG_ENGINE/bin/wine" "$launcher" >>"$OG_WINE_LOG" 2>&1
