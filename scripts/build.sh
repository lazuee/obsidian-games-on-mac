#!/bin/bash
# Stable command and stdout interface used by ObsidianGames.swift. The installer
# actions can also be run directly. Preserve the caller's cwd for relative paths.
# --arm64 (anywhere) selects the experimental ARM64 runtime; without it the Intel engine is used.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd -P)
. "$HERE/runtime.sh"
cmd=status
for arg in "$@"; do
  if [ "$arg" != --arm64 ]; then cmd=$arg; break; fi
done
runtime_select "$cmd" "$@"
set -- ${RUNTIME_ARGS[@]+"${RUNTIME_ARGS[@]}"}
cmd=${1:-status}
[ $# -eq 0 ] || shift
case "$cmd" in
  -*)
    echo "build.sh: unexpected option: $cmd" >&2
    exit 2 ;;
  status)    exec /bin/bash "$HERE/status.sh" $(runtime_flag) "$@" ;;
  engine)    exec /bin/bash "$HERE/install-engine.sh" $(runtime_flag) "$@" ;;
  patches)   exec /bin/bash "$HERE/install-patches.sh" "$@" ;;
  game)      exec /bin/bash "$HERE/install-game.sh" "$@" ;;
  configure) exec /bin/bash "$HERE/configure.sh" "$@" ;;
  uninstall) exec /bin/bash "$HERE/uninstall.sh" $(runtime_flag) "$@" ;;
  find-download)
    . "$HERE/lib.sh"
    require_no_args "$@"
    # Globs are intentional; the directory can contain spaces.
    ls -t "$OG_USER_DOWNLOADS"/$SETUP_ZIP "$OG_USER_DOWNLOADS"/$SETUP_PATTERN 2>/dev/null | head -1 || true ;;
  list-zip|check-zip)
    . "$HERE/lib.sh"
    require_path "build.sh $cmd" "$@"
    if [ "$cmd" = list-zip ]; then
      unzip -Z1 "$1" 2>/dev/null || true
    else
      zip_problem "$1"
    fi ;;
  copy-scripts)
    # Swift sends just the changed flat files, one source path per line.
    . "$HERE/lib.sh"
    require_no_args "$@"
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
