#!/bin/bash
# Rebuilds the Studio's floor from Models/studio_floor.py with Blender: the matte sweep and the deck's soft shadow
# on it. Run it after the deck's outline or feet change. Takes about ten seconds.
# Output: RecordPlayer/Resources/studio-floor.png
set -euo pipefail
cd "$(dirname "$0")/.."

BLENDER="${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}"
"$BLENDER" --background --factory-startup --python Models/studio_floor.py -- \
  "$PWD/RecordPlayer/Resources/Turntable.usdz" "$PWD/RecordPlayer/Resources/studio-floor.png" \
  | grep -vE '^(Blender |Read |Fra:|Saved:|Time:|$)' || true
ls -la RecordPlayer/Resources/studio-floor.png
