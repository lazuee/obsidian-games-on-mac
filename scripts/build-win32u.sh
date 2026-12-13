#!/bin/bash
# Rebuilds the patched x86_64 Unix win32u.so.
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
cd "$HERE/.."
. "$HERE/lib.sh"
. "$HERE/lib-download.sh"
. "$HERE/lib-prebuilt.sh"
build_prebuilt win32u
