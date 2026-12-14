#!/bin/bash
# The experimental ARM64 runtime's readiness: what is installed, what is wrong, and whether launch
# may start Wine. Source lib-arm64.sh first. Reads only, except that launch uses the same checks.
# The helpers alone never make the runtime launchable.

# arm64_check: fills ARM64_ENGINE, ARM64_PREFIX, ARM64_GAME and ARM64_PROBLEMS. Reads only.
arm64_check() {
  local line kernel="$OG_PREFIX/drive_c/windows/system32/kernel32.dll"
  ARM64_PROBLEMS=() ARM64_ENGINE=missing ARM64_PREFIX=missing ARM64_GAME=missing
  if [ -e "$OG_ENGINE" ]; then
    ARM64_ENGINE=complete
    while IFS= read -r line; do
      [ -z "$line" ] || { ARM64_PROBLEMS+=("$line"); ARM64_ENGINE=incomplete; }
    done < <(arm64_engine_problems "$OG_ENGINE")
  else
    ARM64_PROBLEMS+=("no ARM64 engine installed: $OG_ENGINE")
  fi
  if [ -e "$kernel" ]; then
    if arm64_kind_matches "$kernel" pe-arm64; then
      ARM64_PREFIX=ok
    else
      ARM64_PREFIX=incompatible
      ARM64_PROBLEMS+=("the prefix is not ARM64 (kernel32.dll is not an ARM64 DLL): $OG_PREFIX")
    fi
  else
    ARM64_PROBLEMS+=("no ARM64 prefix: $OG_PREFIX")
  fi
  if [ -f "$OG_READY" ] && [ "$ARM64_PREFIX" = ok ] && game_ready; then ARM64_GAME=ok
  else ARM64_PROBLEMS+=("ROS: Origin is not installed in the ARM64 bottle"); fi
}

# arm64_launchable: every check passed. The helpers alone never are.
arm64_launchable() {
  arm64_check
  [ "$ARM64_ENGINE" = complete ] && [ "$ARM64_PREFIX" = ok ] && [ "$ARM64_GAME" = ok ] &&
    [ "${#ARM64_PROBLEMS[@]}" -eq 0 ]
}

# arm64_require_launchable: stops before Wine starts, and says what is missing
arm64_require_launchable() {
  local summary
  if arm64_launchable; then return 0; fi
  summary=$(printf '%s; ' "${ARM64_PROBLEMS[@]}")
  die "The ARM64 runtime is not ready, so nothing was started: ${summary%; }. See build.sh --arm64 status."
}

# arm64_report: the read-only status. Each line names one prerequisite; no line says the Intel
# engine is selected or ready.
arm64_report() {
  local artifacts line
  arm64_check
  echo "runtime=arm64"
  if [ ! -d "$OG_ARM64_HELPERS" ]; then artifacts=missing
  elif [ -n "$(arm64_artifact_problems "$OG_ARM64_HELPERS")" ]; then artifacts=invalid
  else artifacts=ok; fi
  echo "artifacts=$artifacts"
  echo "engine=$ARM64_ENGINE"
  case "$ARM64_PREFIX" in
    ok) [ "$ARM64_GAME" = ok ] && echo "bottle=ready" || echo "bottle=missing" ;;
    incompatible) echo "bottle=incompatible" ;;
    *) echo "bottle=missing" ;;
  esac
  if [ "$artifacts" != ok ]; then
    while IFS= read -r line; do [ -z "$line" ] || echo "artifact_problem=$line"; done \
      < <(arm64_artifact_problems "$OG_ARM64_HELPERS")
  fi
  if [ "${#ARM64_PROBLEMS[@]}" -gt 0 ]; then
    for line in "${ARM64_PROBLEMS[@]}"; do echo "problem=$line"; done
  fi
  if arm64_launchable; then echo "launch=ready"; else echo "launch=blocked"; fi
  # Not checked by any command here; launch stays blocked on them until they are verified.
  echo "unverified=a Wine loader that runs under macOS with signing authorization"
  echo "unverified=the graphics and audio stack"
  echo "unverified=protected gameplay with AlphaGuard"
}
