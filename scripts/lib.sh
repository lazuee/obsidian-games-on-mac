#!/bin/bash
# Shared by the checkout, the app and the installed scripts. Sourcing creates no
# files, takes no locks and never changes the caller's cwd, traps or shell options.
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
. "$HERE/config.sh"

# A runtime request must not become an installer path or a renderer setting.
# Do not use die here: even logging would touch the default installation.
check_runtime_request() {
  local arg
  for arg in "$@"; do
    if [ "$arg" = --arm64 ]; then
      echo "${0##*/}: --arm64 is unavailable. This build has no ARM64 Wine runtime." >&2
      exit 2
    fi
  done
}

require_no_args() {
  [ "$#" -eq 0 ] && return 0
  check_runtime_request "$@"
  echo "${0##*/}: unexpected argument: $1" >&2
  exit 2
}

require_path() { # <command> [arguments...]
  local cmd=$1
  shift
  check_runtime_request "$@"
  [[ $# -eq 1 && -n $1 && $1 != -* ]] || { echo "Usage: $cmd <path>" >&2; exit 2; }
}

sha256() { shasum -a 256 <"$1" | cut -d' ' -f1; }

# The build and the packaging check use the same VERSION source line.
wine_source_line() {
  printf 'sources: %s %s (codeload tar.gz sha256 %s)\n' "$WINE_REPO" "$WINE_COMMIT" "$WINE_SRC_SHA256"
}

# The builders and packaging must agree on the *whole ordered* patch series.
patch_list() {
  local file found=1 LC_ALL=C
  for file in "$OG_PATCHES"/0*-"$1"-*.patch; do
    [ -f "$file" ] || continue
    printf '%s\n' "$file"
    found=0
  done
  return "$found"
}

patch_manifest() {
  local list file sum
  list=$(patch_list "$1") || return 1
  while IFS= read -r file; do
    sum=$(sha256 "$file") || return 1
    printf '  patches/%s sha256 %s\n' "${file##*/}" "$sum"
  done <<<"$list"
}

# Write a sibling, never truncate the live file. Pass a producer command, not a
# pipeline into write_atomic: the producer must succeed before the rename.
write_atomic() (
  local dest=$1 mode=$2 tmp
  shift 2
  [ ! -d "$dest" ] || return 1
  tmp=$(mktemp "$dest.new.XXXXXXXX") || return 1
  trap 'rm -f "$tmp"' EXIT
  "$@" >"$tmp" && chmod "$mode" "$tmp" && mv -f "$tmp" "$dest"
)
copy_atomic() { write_atomic "$2" "$3" cat "$1"; }

# Check a live plist (report mismatches to Sync), or apply the same policy to
# a temporary copy before publication/signing. The final path identifies the app.
plist_metadata() {
  local action=$1 dest=$2 file=${3:-$2} row key type value bad=
  local -a APP_PLIST_KEYS
  app_plist_keys "$dest"
  for row in "${APP_PLIST_KEYS[@]}"; do
    IFS='|' read -r key type value <<<"$row"
    if [ -n "$value" ]; then
      if [ "$action" = set ]; then
        plutil -replace "$key" "-$type" "$value" "$file" || return 1
        continue
      fi
      [ "$(plutil -extract "$key" raw -expect "$type" "$file" 2>/dev/null)" = "$value" ] && continue
    else
      # A purpose string or capability from another bundle must be absent.
      plutil -type "$key" "$file" >/dev/null 2>&1 || continue
      if [ "$action" = set ]; then
        plutil -remove "$key" "$file" || return 1
        continue
      fi
    fi
    bad="${bad:+$bad, }$key"
  done
  [ -n "$bad" ] || return 0
  echo "App metadata: ${dest#"$OG_SUPPORT/"} $bad"
  return 1
}

# macOS lockf on an open descriptor releases the lock even on SIGKILL. Keep the
# inode in place so two contenders can never lock different copies of the file.
# At most three locks: bottle, mutable checkout and resumable download.
# Bash 3.2 lacks automatic fd allocation. Close these fds when spawning Wine.
LOCK_COUNT=0
STAGE_WORK= STAGE_DIR= REPLACING= GAME_WORK= FETCH_PID=
acquire_lock() {
  mkdir -p "$(dirname "$1")" || return 1
  case $LOCK_COUNT in
    0) exec 9>>"$1"; lockf -s -t 0 9 || return 1 ;;
    1) exec 8>>"$1"; lockf -s -t 0 8 || return 1 ;;
    2) exec 7>>"$1"; lockf -s -t 0 7 || return 1 ;;
    *) echo 'Too many concurrent script locks' >&2; return 1 ;;
  esac
  LOCK_COUNT=$((LOCK_COUNT + 1))
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
}

cleanup() {
  if [ -n "$FETCH_PID" ]; then kill "$FETCH_PID" 2>/dev/null || true; fi
  [ -z "$REPLACING" ] || recover_dir "$REPLACING"
  [ -z "$STAGE_WORK" ] || rm -rf "$STAGE_WORK"
  [ -z "$GAME_WORK" ] || rm -rf "$GAME_WORK"
}

# A plain mv into a nonempty directory would nest the new tree inside it.
# Hold the writer lock, stage on the destination volume and keep the old tree
# until the new one is in place. A killed writer is recoverable on the next run.
recover_dir() {
  local dest=$1 old="$1.og-previous"
  if [ -d "$old" ] && [ ! -e "$dest" ]; then mv "$old" "$dest"; fi
}

stage_dir() {
  local dest=$1
  [ -n "$dest" ] && [ "$dest" != / ] && [ -z "$STAGE_WORK" ] || return 1
  mkdir -p "$(dirname "$dest")" || return 1
  recover_dir "$dest" || return 1
  STAGE_WORK=$(mktemp -d "$dest.stage.XXXXXXXX") || return 1
  STAGE_DIR="$STAGE_WORK/${dest##*/}"
  mkdir "$STAGE_DIR"
}

publish_dir() {
  local src=$1 dest=$2 old="$2.og-previous"
  [ "$src" = "$STAGE_DIR" ] && [ -d "$src" ] && [ ! -L "$dest" ] || return 1
  chmod 755 "$src" || return 1
  if [ -e "$dest" ]; then
    [ -d "$dest" ] || return 1
    rm -rf "$old" || return 1
    REPLACING=$dest
    mv "$dest" "$old" || return 1
  fi
  if ! mv "$src" "$dest"; then
    recover_dir "$dest"
    return 1
  fi
  REPLACING=
  rm -rf "$old" "$STAGE_WORK"
  STAGE_WORK= STAGE_DIR=
}

# The installer's stdout is a protocol consumed by ObsidianGames.swift.
log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >>"$OG_LOGFILE"; }
say() { echo "$*"; log "== $*"; }
step() { echo "@step $*"; log "== $*"; }
phase() { echo "@phase $1"; }
warn() { echo "@warn $*"; log "WARNING: $*"; }
# zip_problem <zip>: why the zip is not the installer with the full client (nothing if it is)
zip_problem() {
  local bytes
  bytes=$(stat -f %z "$1" 2>/dev/null) || { echo "Not the installer: the zip cannot be read."; return; }
  [ "$bytes" -gt "$SETUP_ZIP_MIN_BYTES" ] && return
  awk -v b="$bytes" -v m="$SETUP_ZIP_MIN_BYTES" 'BEGIN { printf "Not the full installer: this zip is %.1f GB. Download the one with the full client (over %d GB), or the launcher downloads the client again inside Wine, which is slower.\n", b / 1e9, m / 1e9 }'
}

die() { echo "@error $*"; [ ! -d "$OG_LOGS" ] || log "ERROR: $*"; exit 1; }
run() {
  { printf '+'; printf ' %q' "$@"; printf '\n'; } >>"$OG_LOGFILE"
  "$@"
}

begin_install() {
  mkdir -p "$OG_LOGS"
  acquire_lock "$OG_LOCK" || die "The bottle is busy or cannot be locked. Try again when the other operation finishes."
  log "== build.sh $1 (version $APP_VERSION)"
}
