#!/bin/bash
# Read-only report of the ARM64 runtime, one prerequisite per line. Creates nothing and never
# reports the Intel engine. Reached through build.sh --arm64 status, status.sh --arm64 or the app.
set -euo pipefail
OG_RUNTIME=arm64
. "$(dirname "$0")/lib.sh"
require_no_args "$@"
. "$HERE/lib-wine.sh"
. "$HERE/lib-arm64.sh"
. "$HERE/lib-arm64-status.sh"
arm64_report
