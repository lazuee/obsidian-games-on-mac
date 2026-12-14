#!/bin/bash
# Sets the Retina scale of an installed bottle, then starts the launcher again.
#   1 = point-sized screen, 2 = native; the default below is 1.5.
# Needs the winemac.so built with patches/008.
set -euo pipefail
. "$(dirname "$0")/runtime.sh"
runtime_select set-retina-scale "$@"
set -- ${RUNTIME_ARGS[@]+"${RUNTIME_ARGS[@]}"}
. "$(dirname "$0")/lib.sh"
. "$HERE/lib-wine.sh"
. "$HERE/lib-patches.sh"
[ "$#" -le 1 ] || { echo 'Usage: set-retina-scale.sh [scale]' >&2; exit 2; }
S=${1:-$DEFAULT_RETINA_SCALE}
awk -v s="$S" 'BEGIN {exit !(s ~ /^[0-9]+([.][0-9]+)?$/ && s > 0)}' ||
  die "Expected a positive Retina scale."
begin_install set-retina-scale
require_x86_64_prefix
DPI=$(awk -v s="$S" 'BEGIN { printf "%d", 96 * s + 0.5 }')
echo "RetinaScale=$S  LogPixels=$DPI"

wine_reg() { engine_wine reg add "$@" || die "Could not apply the Retina scale. See $OG_LOGFILE."; }
wine_reg 'HKCU\Software\Wine\Mac Driver' /v RetinaMode /t REG_SZ /d y /f
wine_reg 'HKCU\Software\Wine\Mac Driver' /v RetinaScale /t REG_SZ /d "$S" /f
wine_reg 'HKCU\Control Panel\Desktop' /v LogPixels /t REG_DWORD /d "$DPI" /f

flush_registry  # the prefix takes the values on restart
exec 9>&-  # release before launch.sh acquires the bottle lock
exec "$HERE/launch.sh"