#!/usr/bin/env bash
# Rebuild the map from the raw data, in one go:
#   1. fetch the raw data if it is missing (never twice)      -> map_data/cache/
#   2. build the tiles, the road file and the map's own facts -> map_data/built/
# The game's checks then say whether it holds together: see "Tests" in README.md.
#
# Usage:  tools/map/build_map.sh                 the whole map
#         tools/map/build_map.sh --from tiles    any of build.py's own arguments
set -euo pipefail
cd "$(dirname "$0")/../.."

# The cache is not versioned, so a fresh checkout has none: make it, and keep the editor out of it.
mkdir -p map_data/cache
touch map_data/cache/.gdignore

python3 tools/map/fetch.py
python3 tools/map/build.py "$@"
