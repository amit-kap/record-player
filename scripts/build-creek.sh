#!/bin/bash
# Rebuilds Shallow Creek: Models/places/creek.py bakes the slab, the grass and the light with Blender, creek_stone.py gives
# the stone its grain, and creek_pack.py packs them into the file the app draws. The water and the swaying leaf light are
# the app's own. Takes about two minutes.
# Output: RecordPlayer/Resources/creek.bin, or creek.bin in the folder given.
# Python needs numpy, scipy and Pillow: PYTHON=/path/to/python3 scripts/build-creek.sh
set -euo pipefail
cd "$(dirname "$0")/.."

BLENDER="${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}"
PYTHON="${PYTHON:-python3}"
OUT="${1:-RecordPlayer/Resources}"
WORK=build/creek
"$PYTHON" -c 'import numpy, scipy, PIL' || exit 1
mkdir -p "$OUT" "$WORK"
"$BLENDER" --background --factory-startup --python-exit-code 1 --python Models/places/creek.py -- "$WORK" \
  > "$WORK/blender.log" 2>&1 || { tail -30 "$WORK/blender.log"; exit 1; }
grep '^creek:' "$WORK/blender.log"
"$PYTHON" Models/places/creek_pack.py "$WORK" "$OUT/creek.bin"
