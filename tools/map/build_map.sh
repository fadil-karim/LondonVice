#!/usr/bin/env bash
# Rebuild the Soho map from the raw data, in one go:
#   1. fetch the raw data if it is missing (never twice); cut hand-supplied LiDAR tiles to size
#   2. build meshes and data files      -> map_data/built/*.json, map_data/cache/bake/
#   3. bake the Godot scene             -> map_data/built/soho.scn
#   4. run the checks                   -> out/map/*.png, "checks" in map_data/built/report.json
#
# Usage:  tools/map/build_map.sh            (set GODOT=/path/to/godot if it is not on PATH)
#         tools/map/build_map.sh --no-shots (skip the pictures; they need a display or xvfb)
set -euo pipefail
cd "$(dirname "$0")/../.."

GODOT="${GODOT:-}"
if [ -z "$GODOT" ]; then
	for cand in /opt/godot/Godot_v4.8-stable_linux.x86_64 "$(command -v godot || true)" "$(command -v godot4 || true)"; do
		if [ -n "$cand" ] && [ -x "$cand" ]; then GODOT="$cand"; break; fi
	done
fi
if [ -z "$GODOT" ]; then
	echo "Godot 4.8 not found: set GODOT=/path/to/godot" >&2
	exit 1
fi
export GODOT

# The cache is not versioned, so a fresh checkout has none: make it, and keep the editor out of it.
mkdir -p map_data/cache
touch map_data/cache/.gdignore

python3 tools/map/fetch.py --retries 0 --pause 5
python3 tools/map/crop_lidar.py
python3 tools/map/build.py
"$GODOT" --headless --path . --script res://tools/godot/bake_map.gd
python3 tools/map/checks.py "$@"
