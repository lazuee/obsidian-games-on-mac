#!/bin/bash
# Exec Wine in this process, so the launcher owns the app's window.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
. "$HERE/lib-wine.sh"

begin_install launch
export WINE_COMPATDB="$COMPATDB"
WINEMSYNC=$DEFAULT_WINEMSYNC WINEDEBUG=$DEFAULT_WINEDEBUG
MAX_FPS=$DEFAULT_MAX_FPS GAME_HDR=$DEFAULT_GAME_HDR
# Only this entry point loads the user's settings.
[ ! -f "$OG_CONFIG" ] || . "$OG_CONFIG"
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

# Wine's compatdb picks the engine's mtld3d for ROS Origin's Direct3D 9.
# mtld3d reads its settings from an mtld3d.conf beside the exe (its MTLD3D_CONFIG overrides
# are applied only when that file loads), so the file is written here on every start: the game's
# updater may replace the folder. A file without our first line is the user's own and is left alone.
#
# MAX_FPS: the game's frame cap (0 for none). The game turns vsync off. mtld3d >= 0.13.0
# also enforces this cap when a covered window has no Metal drawable to pace it.
#
# GAME_HDR: mtld3d's "HDR boost" (0 = off, the default). On a display with EDR headroom (a
# MacBook Pro's XDR panel on its default P3-1600 nits preset, or an HDR monitor) mtld3d
# inverse-tone-maps the game's SDR frames (BT.2446) up to the screen's peak brightness, on an
# extended-linear layer with wantsExtendedDynamicRangeContent. The game then looked over-bright
# and high-contrast, and macOS, which raises the backlight for EDR content and maps everything
# else down under it, dimmed the rest of the desktop while the game was on screen. Off, the layer
# is plain SDR. color.space is left at mtld3d's default (passthrough): with color.space = accurate
# ros64.exe crashed at startup (a call through a null pointer) on two launches in a row, and
# started again once the line was gone.
MTLD3D_MARK="# written by Obsidian Games on Mac (launch.sh, MAX_FPS and GAME_HDR in config.conf)"
MTLD3D_MARK_OLD="# written by Obsidian Games on Mac (launch.sh, MAX_FPS in config.conf)"
case "$MAX_FPS" in ''|*[!0-9]*) MAX_FPS=0 ;; esac
case "${GAME_HDR:-0}" in 1|y|yes|true|on) hdr=true ;; *) hdr=false ;; esac
render_mtld3d() {
  printf '%s\n' "$MTLD3D_MARK"
  printf 'color.hdr.enable = %s\n' "$hdr"
  if [ "$MAX_FPS" -gt 0 ]; then printf 'present.maxFps = %s\n' "$MAX_FPS"; fi
}
for exe in "$OG_GAME_DIR/$GAME_FOLDER/$GAME_EXE" "$OG_GAME_DIR/$GAME_FOLDER"/*/"$GAME_EXE"; do
  [ -f "$exe" ] || continue
  conf="${exe%/*}/mtld3d.conf"
  if [ -f "$conf" ]; then
    case "$(head -n 1 "$conf")" in "$MTLD3D_MARK"|"$MTLD3D_MARK_OLD") ;; *) continue ;; esac
  fi
  write_atomic "$conf" 644 render_mtld3d
done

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
# The launcher minimizes itself when it starts the game; the Mac driver brings its window back
# when the game (ros64.exe) quits (patches/017)
export WINE_MAC_RESTORE_AFTER="$GAME_EXE"
# Cmd+Q (or the Dock's Quit) quits the app it is pressed in at once, without asking it; the
# other apps (launcher, game, AlphaGuard) stay (patches/019). Every process started from here
# inherits it.
export WINE_MAC_FORCE_QUIT="$FORCE_QUIT"
# ROS Origin asks this each time it is closed; user32 answers OK without showing it (patches/020)
export WINE_MSGBOX_AUTO_OK="$QUIT_PROMPT"

link_launcher_data

# Never split an installation path at a space. Release the setup lock on exec;
# running Wine processes are checked separately before changing the bottle.
location=$(win_path "$(reg_value_in "$UNINSTALL_REG" InstallLocation)")
launcher=$(reg_value_in "$UNINSTALL_REG" DisplayIcon)
[ -d "$location" ] && [ -n "$launcher" ] || die "The launcher installation is missing."
cd "$location"
# Bash 3.2 keeps a duplicate fd if the close is on the exec command itself.
exec 9>&-
exec "$LOADER" "${launcher%,*}" >>"$OG_WINE_LOG" 2>&1
