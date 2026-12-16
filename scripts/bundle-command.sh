#!/bin/bash
# Kept for the winemac updater in v1.0.0 and v1.0.1, which runs Resources/scripts/build.sh
# with /bin/bash, and for older Terminal commands. Its copy in bottle.app runs `bottle --cli`.
set -euo pipefail
bin=$(cd "$(dirname "$0")/../../MacOS" && pwd -P)
if [ -x "$bin/ogctl" ]; then exec "$bin/ogctl" "$@"; fi
exec "$bin/bottle" --cli "$@"
