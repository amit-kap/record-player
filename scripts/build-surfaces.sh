#!/bin/bash
# Rebuilds the theme surface maps from Models/surfaces.py with Blender's Python (it has numpy).
# Output: RecordPlayer/Resources/surface-*.png
set -euo pipefail
cd "$(dirname "$0")/.."

PYTHON="${BLENDER_PYTHON:-$(ls /Applications/Blender.app/Contents/Resources/*/python/bin/python3* | head -1)}"
"$PYTHON" Models/surfaces.py -- "$PWD/RecordPlayer/Resources"
ls -la RecordPlayer/Resources/surface-*.png
