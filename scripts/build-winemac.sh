#!/bin/bash
# Rebuilds the Mac driver: winemac.so and both PE winemac.drv files.
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
cd "$HERE/.."
. "$HERE/lib.sh"
. "$HERE/lib-download.sh"
. "$HERE/lib-prebuilt.sh"
build_prebuilt winemac
