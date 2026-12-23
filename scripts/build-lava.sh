#!/bin/bash
# Rebuilds Lava Veins from Models/places/lava_ground.jpg: reads the ground out of the picture, bakes the dusk with
# Blender, lays the liquid out straight with the app's own kernel, and packs it all into the file the app draws. The
# moving lava is the app's own. Takes about a minute.
# Output: RecordPlayer/Resources/lava.bin, or lava.bin in the folder given.
# Python needs numpy, scipy and Pillow: PYTHON=/path/to/python3 scripts/build-lava.sh
set -euo pipefail
cd "$(dirname "$0")/.."

BLENDER="${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}"
PYTHON="${PYTHON:-python3}"
OUT="${1:-RecordPlayer/Resources}"
WORK=build/lava
"$PYTHON" -c 'import numpy, scipy, PIL' || exit 1
mkdir -p "$OUT" "$WORK"
"$PYTHON" Models/places/lava_ground.py "$WORK"
"$BLENDER" --background --factory-startup --python-exit-code 1 --python Models/places/lava_light.py -- "$WORK" \
  > "$WORK/blender.log" 2>&1 || { tail -30 "$WORK/blender.log"; exit 1; }
grep '^lava:' "$WORK/blender.log"
"$PYTHON" Models/places/lava_liquid.py "$WORK" RecordPlayer/Turntable/LavaEnvironment.swift
"$PYTHON" Models/places/lava_pack.py "$WORK" "$OUT/lava.bin"
