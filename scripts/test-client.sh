#!/usr/bin/env bash
# Run the Godot client test suite headless (GUT).
# Usage: GODOT=/path/to/godot scripts/test-client.sh [extra GUT args, e.g. -gselect=test_app_config]
set -euo pipefail
GODOT="${GODOT:-godot}"
cd "$(dirname "$0")/../client"
# Import once so class_name/global script cache and .uid files exist on a fresh clone.
"$GODOT" --headless --path . --import >/dev/null 2>&1 || true
exec "$GODOT" --headless --path . -s addons/gut/gut_cmdln.gd "$@"
