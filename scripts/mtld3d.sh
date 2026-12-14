#!/bin/bash
# Called on launcher startup and directly by Settings (patches/027). Only write the
# renderer files, never source config.conf or start Wine here.
set -euo pipefail
. "$(dirname "$0")/runtime.sh"
runtime_select mtld3d "$@"
set -- ${RUNTIME_ARGS[@]+"${RUNTIME_ARGS[@]}"}
. "$(dirname "$0")/lib.sh"
[ "$#" -eq 2 ] || { echo 'usage: mtld3d.sh MAX_FPS GAME_HDR' >&2; exit 1; }
MAX_FPS=$1 GAME_HDR=$2

# Wine's compatdb picks the engine's mtld3d for ROS Origin's Direct3D 9.
# mtld3d reads its settings from an mtld3d.conf beside the exe (its MTLD3D_CONFIG overrides
# are applied only when that file loads), so also refresh the file on every launcher start: the game's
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
updated=0 custom=0
for exe in "$OG_GAME_DIR/$GAME_FOLDER/$GAME_EXE" "$OG_GAME_DIR/$GAME_FOLDER"/*/"$GAME_EXE"; do
  [ -f "$exe" ] || continue
  conf="${exe%/*}/mtld3d.conf"
  if [ -L "$conf" ]; then custom=1; continue; fi
  if [ -f "$conf" ]; then
    case "$(head -n 1 "$conf")" in
      "$MTLD3D_MARK"|"$MTLD3D_MARK_OLD") ;;
      *) custom=1; continue ;;
    esac
  fi
  write_atomic "$conf" 644 render_mtld3d
  updated=1
done

# Distinguish a user override from a game that hasn't been installed yet.
[ "$custom" = 0 ] || exit 3
[ "$updated" = 1 ] || exit 4
