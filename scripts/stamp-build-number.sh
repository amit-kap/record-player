#!/bin/bash
# Writes the build number into a built app's Info.plist: the commit count on main, computed at build time and
# never stored in any file (_process/develop.md, Version). Run by the Xcode target's "Stamp build number" phase and
# by scripts/dev-build.sh.
# Usage: scripts/stamp-build-number.sh <path to Info.plist>
set -euo pipefail
PLIST=$1
cd "$(dirname "$0")/.."
BUILD=$(git rev-list --count main 2>/dev/null || git rev-list --count HEAD 2>/dev/null || echo 0)
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$PLIST" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $BUILD" "$PLIST"
echo "build $BUILD"
