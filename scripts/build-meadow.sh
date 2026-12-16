#!/bin/bash
# Rebuilds the First Light meadow from Models/meadow.py with Blender: bakes its dawn light into the colours of
# every plant and writes the file the app draws. Takes about a minute.
# Output: RecordPlayer/Resources/meadow.bin
# `scripts/build-meadow.sh --stills [--final]` renders the reference stills of the same scene into build/meadow/.
set -euo pipefail
cd "$(dirname "$0")/.."

BLENDER="${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}"
mkdir -p RecordPlayer/Resources build/meadow
if [ "${1:-}" = "--stills" ]; then
  "$BLENDER" --background --factory-startup --python Models/meadow.py -- "$@" \
    | grep -vE '^(Blender |Read |Fra:|Time:|$)' || true
  exit 0
fi
"$BLENDER" --background --factory-startup --python Models/meadow.py -- \
  --export "$PWD/RecordPlayer/Resources" "$@" \
  | grep -vE '^(Blender |Read |Fra:|Saved:|Time:|$)' || true
ls -la RecordPlayer/Resources/meadow.bin
