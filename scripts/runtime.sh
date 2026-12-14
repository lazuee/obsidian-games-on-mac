#!/bin/bash
# Runtime selection: the only place that reads --arm64. Entry points source this before lib.sh,
# so no path, setting, lock, log or Wine process depends on the choice until it has been made.
# Creates nothing and prints only usage errors. Keep compatible with macOS Bash 3.2.
#
#   runtime_select <command> [arguments...]  sets OG_RUNTIME (intel by default, arm64 for an
#                                            explicit --arm64) and RUNTIME_ARGS (no flag).
#   runtime_flag                             prints --arm64 for an exec'd child, else nothing.

# The commands the ARM64 runtime has. Any other command rejects --arm64 before side effects.
ARM64_COMMANDS="status engine launch uninstall"

runtime_select() {
  local command=$1 arg count=0
  shift
  OG_RUNTIME=intel
  RUNTIME_ARGS=()
  for arg in "$@"; do
    if [ "$arg" = --arm64 ]; then
      count=$((count + 1))
    else
      RUNTIME_ARGS+=("$arg")
    fi
  done
  [ "$count" -le 1 ] || { echo "${0##*/}: --arm64 is given more than once." >&2; exit 2; }
  [ "$count" -eq 0 ] && return 0
  case " $ARM64_COMMANDS " in
    *" $command "*) OG_RUNTIME=arm64 ;;
    *) echo "${0##*/}: --arm64 is not available for $command yet. The ARM64 runtime has: $ARM64_COMMANDS." >&2
       exit 2 ;;
  esac
}

runtime_flag() {
  if [ "$OG_RUNTIME" = arm64 ]; then echo --arm64; fi
}
