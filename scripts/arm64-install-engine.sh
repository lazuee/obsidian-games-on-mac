#!/bin/bash
# Installs the experimental ARM64 engine: the verified helpers and the Wine tree named by
# OG_ARM64_ENGINE_SOURCE. Every file is checked before anything is published, and a missing or wrong
# one stops the install before the ARM64 engine changes. The Intel bottle is never touched.
set -euo pipefail
OG_RUNTIME=arm64
. "$(dirname "$0")/lib.sh"
require_no_args "$@"
. "$HERE/lib-wine.sh"
. "$HERE/lib-arm64.sh"
. "$HERE/lib-arm64-install.sh"

begin_install engine
phase "Engine (ARM64)"
step "Checking this Mac"
arm64_preflight
step "Checking the helper artifacts"
arm64_require_artifacts "$OG_ARM64_HELPERS"
step "Checking the Wine tree"
arm64_require_source "$OG_ARM64_ENGINE_SOURCE"
step "Installing the ARM64 engine"
arm64_install_engine "$OG_ARM64_ENGINE_SOURCE" "$OG_ARM64_HELPERS"
say "The ARM64 engine is in place. It is not launch-ready: build.sh --arm64 status lists what is missing."
echo "@done"
