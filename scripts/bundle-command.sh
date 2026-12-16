#!/bin/bash
# Compatibility with the updater in winemac patch 028 and older Terminal commands.
set -euo pipefail
bin=$(cd "$(dirname "$0")/../../MacOS" && pwd -P)
if [ -x "$bin/ogctl" ]; then exec "$bin/ogctl" "$@"; fi
exec "$bin/bottle" --cli "$@"
