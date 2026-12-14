#!/bin/bash
# Installing the experimental ARM64 engine: checks before any write, then a staged copy that is
# published only when complete. Source lib-arm64.sh first. The Intel runtime is never touched.

# arm64_stage_helpers <artifact directory> <staged engine>: copies the helpers and their notices
arm64_stage_helpers() {
  local dir=$1 stage=$2 row name dest kind
  mkdir -p "$stage/$ARM64_NOTICE_DIR"
  copy_atomic "$dir/LICENSE" "$stage/$ARM64_NOTICE_DIR/LICENSE" 644 || die "Could not stage the license."
  copy_atomic "$dir/inventory.json" "$stage/$ARM64_NOTICE_DIR/inventory.json" 644 ||
    die "Could not stage inventory.json."
  for row in "${ARM64_HELPERS[@]}"; do
    IFS='|' read -r name dest kind <<<"$row"
    mkdir -p "$stage/${dest%/*}"
    copy_atomic "$dir/$name" "$stage/$dest" 755 || die "Could not stage $name."
  done
}

# arm64_preflight: Apple silicon, the supported macOS and space. Runs before any write.
arm64_preflight() {
  local major free
  [ "$(uname -m)" = arm64 ] || die "The ARM64 runtime needs an Apple silicon Mac (this is $(uname -m))."
  major=$(sw_vers -productVersion | cut -d. -f1)
  [ "$major" -ge "${MACOS_MIN%%.*}" ] || die "Needs macOS $MACOS_MIN or newer (this is $(sw_vers -productVersion))."
  mkdir -p "$OG_SUPPORT" "$OG_CACHE"
  free=$(df -k "$OG_SUPPORT" | awk 'NR==2 {print $4}')
  [ "$free" -ge "$ENGINE_SPACE_KB" ] || die "Not enough free disk space for the ARM64 engine."
}

# arm64_require_artifacts <directory>: every helper and its notices, verified before anything is copied
arm64_require_artifacts() {
  local problems
  problems=$(arm64_artifact_problems "$1")
  [ -z "$problems" ] || die "The ARM64 helper artifacts are not usable: ${problems//$'\n'/; }. Build them into a new directory with python3 -B runtime/arm64/build_helpers.py --output DIR, then set OG_ARM64_HELPERS to DIR."
}

# arm64_require_source <Wine tree>: a tree that names every component the runtime needs
arm64_require_source() {
  local problems
  if [ -z "$1" ] || [ ! -d "$1" ]; then
    die "No ARM64 Wine engine to install. Set OG_ARM64_ENGINE_SOURCE to a Wine tree with bin/ and lib/wine/. This repository builds none yet (see runtime/arm64/README.md)."
  fi
  problems=$(arm64_component_problems "$1")
  [ -z "$problems" ] || die "The ARM64 Wine tree is incomplete: ${problems//$'\n'/; }. Nothing was installed."
}

# arm64_install_engine <Wine tree> <artifact directory>: stage, verify, then publish. An existing
# engine is replaced only after the new one is complete; a failed publish keeps it.
arm64_install_engine() {
  local source=$1 artifacts=$2 problems kernel="$OG_PREFIX/drive_c/windows/system32/kernel32.dll"
  if [ -e "$kernel" ] && ! arm64_kind_matches "$kernel" pe-arm64; then
    die "The existing prefix is not an ARM64 prefix. Keep it and use a separate one; nothing was changed."
  fi
  stage_dir "$OG_ENGINE"
  cp -cpR "$source/." "$STAGE_DIR/"
  arm64_stage_helpers "$artifacts" "$STAGE_DIR"
  problems=$(arm64_engine_problems "$STAGE_DIR")
  [ -z "$problems" ] || die "The staged ARM64 engine failed verification: ${problems//$'\n'/; }. Nothing was published."
  publish_dir "$STAGE_DIR" "$OG_ENGINE" || die "Could not replace the ARM64 engine. The previous one is kept."
}
