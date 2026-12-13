#!/bin/bash
# Stable command and stdout interface used by ObsidianGames.swift. The installer
# actions can also be run directly. Preserve the caller's cwd for relative paths.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd -P)
cmd=${1:-status}
[ $# -eq 0 ] || shift
case "$cmd" in
  status)    exec /bin/bash "$HERE/status.sh" "$@" ;;
  engine)    exec /bin/bash "$HERE/install-engine.sh" "$@" ;;
  patches)   exec /bin/bash "$HERE/install-patches.sh" "$@" ;;
  game)      exec /bin/bash "$HERE/install-game.sh" "$@" ;;
  configure) exec /bin/bash "$HERE/configure.sh" "$@" ;;
  uninstall) exec /bin/bash "$HERE/uninstall.sh" "$@" ;;
  find-download)
    . "$HERE/lib.sh"
    # Globs are intentional; the directory can contain spaces.
    ls -t "$OG_USER_DOWNLOADS"/$SETUP_ZIP "$OG_USER_DOWNLOADS"/$SETUP_PATTERN 2>/dev/null | head -1 || true ;;
  list-zip) unzip -Z1 "$1" 2>/dev/null || true ;;
  check-zip) . "$HERE/lib.sh"; zip_problem "$1" ;;
  copy-scripts)
    # Swift sends just the changed flat files, one source path per line.
    . "$HERE/lib.sh"
    begin_install copy-scripts
    to="$OG_RESOURCES/scripts"
    recover_dir "$to"
    while IFS= read -r script; do
      [ -f "$script" ] || die "Missing script: $script"
      [ "$script" -ef "$to/${script##*/}" ] && continue
      if [ -z "$STAGE_DIR" ]; then
        stage_dir "$to"
        [ ! -d "$to" ] || cp -cpR "$to/." "$STAGE_DIR/"
      fi
      copy_atomic "$script" "$STAGE_DIR/${script##*/}" "$(stat -f %Lp "$script")"
    done
    [ -z "$STAGE_DIR" ] || publish_dir "$STAGE_DIR" "$to" ;;
  *) echo "build.sh: unknown command $cmd (status, engine, patches, configure, game, find-download, list-zip, check-zip, copy-scripts, uninstall)" >&2; exit 1 ;;
esac
