#!/bin/bash
# Exec Wine in this process, so the launcher owns the app's window.
set -euo pipefail
. "$(dirname "$0")/runtime.sh"
runtime_select launch "$@"
set -- ${RUNTIME_ARGS[@]+"${RUNTIME_ARGS[@]}"}
. "$(dirname "$0")/lib.sh"
require_no_args "$@"
if [ "$OG_RUNTIME" = arm64 ]; then exec /bin/bash "$HERE/arm64-launch.sh"; fi
. "$HERE/lib-wine.sh"
. "$HERE/lib-patches.sh"

begin_install launch
export WINE_COMPATDB="$COMPATDB"
WINEMSYNC=$DEFAULT_WINEMSYNC WINEDEBUG=$DEFAULT_WINEDEBUG
MAX_FPS=$DEFAULT_MAX_FPS GAME_HDR=$DEFAULT_GAME_HDR
# Only this entry point loads the user's settings.
[ ! -f "$OG_CONFIG" ] || . "$OG_CONFIG"
launcher=$(launcher_exe) || die "The launcher installation is missing."
require_x86_64_prefix
export WINEMSYNC WINEDEBUG
# The launcher's renderer (Flutter, through ANGLE) compiles the same ~170 HLSL shaders each time
# it starts, ~31 s of them in Wine's HLSL compiler. d3dcompiler_47 keeps the results in this
# folder and loads them on later starts (patches/026). One folder per engine: the compiler is
# the engine's (wined3d.dll's vkd3d), and the cache's keys do not name it. A config.conf that
# sets WINE_D3DCOMPILER_CACHE (empty: off) is left alone.
if [ -z "${WINE_D3DCOMPILER_CACHE+set}" ] && mkdir -p "$OG_SHADER_CACHE/$ENGINE_NAME" 2>/dev/null; then
  shader_cache="$OG_SHADER_CACHE/$ENGINE_NAME"
  export WINE_D3DCOMPILER_CACHE="Z:${shader_cache//\//\\}"
fi
# mtld3d logs at info by default, into mtld3d-logs beside ros64.exe: in the world the game asks it
# for a 1x1 render target in the NULL format about 1,000 times a second, mtld3d rejects each with
# two warning lines (mtld3d::d3d9), and the log grew ~12 MB a minute (378 MB in a few sessions).
# Errors only, unless the user's config.conf sets RUST_LOG.
export RUST_LOG="${RUST_LOG:-$DEFAULT_RUST_LOG}"

# Settings uses this same writer on Save so the next Play picks up FPS/HDR
# even when the launcher stays open. Keep checking ownership on each write.
export WINE_MAC_MTLD3D_WRITER="$HERE/mtld3d.sh"
unset WINE_MAC_CUSTOM_MTLD3D
"$WINE_MAC_MTLD3D_WRITER" "$MAX_FPS" "$GAME_HDR" || case $? in
  3) export WINE_MAC_CUSTOM_MTLD3D=1 ;;
  4) ;; # The launcher can still install the game.
  *) die "Could not update mtld3d.conf." ;;
esac

export WINEPREFIX="$OG_PREFIX"
export PATH="$OG_ENGINE/bin:$PATH"
export WINEDLLOVERRIDES="$DLL_OVERRIDES"

# The launcher's process, like ros64.exe's, runs from an app of its own. The bottle's
# Obsidian Games.app (make_game_apps) holds a loader named obs_launcher.exe, so macOS names and
# icons the process as that app. ntdll (patches/002) does this for the processes Wine starts; the
# launcher is the first one, so it is started from there here, with what ntdll would set: the
# app menu's title (WINEPRELOADERAPPNAME, else the Wine loader names it after the exe) and the
# bundle winemac takes the Dock icon from (WINE_MAC_APP_BUNDLE, patches/001). Without that app
# (a bottle the app has not synced yet), the plain loader and bottle.app's name and icon.
LOADER="$OG_ENGINE/bin/wine" ICON_APP="$OG_BOTTLE"
if [ -x "$OG_LAUNCHER_APP/Contents/MacOS/$LAUNCHER_NAME" ]; then
  LOADER="$OG_LAUNCHER_APP/Contents/MacOS/$LAUNCHER_NAME" ICON_APP="$OG_LAUNCHER_APP"
fi
icon_name=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$ICON_APP/Contents/Info.plist" 2>/dev/null || true)
export WINEPRELOADERAPPNAME="${icon_name:-$APP_NAME}"
export WINE_MAC_APP_BUNDLE="$ICON_APP"
# Launcher-only menu items (patches/027 and 028). The game inherits these too,
# so winemac also checks the program name. Wine's own version isn't the app's.
export WINE_MAC_LAUNCHER_CONFIG="$OG_CONFIG"
export WINE_MAC_LAUNCHER_VERSION="$APP_VERSION"
# On launcher exit, stop only this Wine prefix (029). RestoreAfter and
# QuitWithLauncher are per-executable Mac Driver settings in config.sh.
export WINE_MAC_QUIT_SERVER="$OG_ENGINE/bin/wineserver"
# Cmd+Q, Dock Quit and the game's launcher-exit handler all use the same
# per-process close request and five-second fallback (019).
export WINE_MAC_FORCE_QUIT="$FORCE_QUIT"
# ROS Origin asks this each time it is closed; user32 answers OK without showing it (patches/020)
export WINE_MSGBOX_AUTO_OK="$QUIT_PROMPT"

link_launcher_data

# Use the validated executable's directory, not another uninstall entry's InstallLocation.
cd "${launcher%/*}"
# Release the setup lock before exec. Bash 3.2 otherwise keeps a duplicate fd.
exec 9>&-
exec "$LOADER" "$launcher" >>"$OG_WINE_LOG" 2>&1
