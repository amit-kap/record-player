#!/bin/bash
# Builds a debug app with the Swift compiler alone, for machines where xcodebuild is not set up.
# Output: build/dev/RecordPlayer.app
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=${OUT:-build/dev}
APP=$OUT/RecordPlayer.app
TARGET=arm64-apple-macos15.0
mkdir -p "$APP/Contents/MacOS"

swiftc -parse-as-library -swift-version 6 -target $TARGET \
  -emit-module -emit-library -static -module-name TurntableCore \
  Packages/TurntableCore/Sources/TurntableCore/*.swift \
  -o $OUT/libTurntableCore.a -emit-module-path $OUT/TurntableCore.swiftmodule

find RecordPlayer -name '*.swift' -print0 | xargs -0 swiftc -parse-as-library -swift-version 6 \
  -target $TARGET -Onone -D DEBUG -I $OUT -L $OUT -lTurntableCore \
  -o "$APP/Contents/MacOS/RecordPlayer"

if [ -d RecordPlayer/Resources ]; then
  mkdir -p "$APP/Contents/Resources"
  find RecordPlayer/Resources -maxdepth 1 -type f -exec cp {} "$APP/Contents/Resources/" \;
fi

# The app icon, from the same PNGs the Xcode asset catalog uses.
ICONSET=$OUT/AppIcon.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET" "$APP/Contents/Resources"
cp RecordPlayer/Assets.xcassets/AppIcon.appiconset/icon_*.png "$ICONSET/"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Debug builds carry the test record, so the turntable plays music before Apple Music is wired in.
if ls ref/royality-free-music/*.mp3 >/dev/null 2>&1; then
  mkdir -p "$APP/Contents/Resources/TestRecord"
  cp ref/royality-free-music/*.mp3 "$APP/Contents/Resources/TestRecord/"
fi

# The version comes from the Xcode project; the build number is stamped below, as in the Xcode build.
VERSION=$(grep -m1 'MARKETING_VERSION' RecordPlayer.xcodeproj/project.pbxproj | sed 's/.*= *\(.*\);/\1/')
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>RecordPlayer</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>com.amitka.recordplayer.dev</string>
<key>CFBundleName</key><string>Record Player</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>NSAppleMusicUsageDescription</key><string>Record Player plays albums and playlists from your Apple Music library.</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
EOF
scripts/stamp-build-number.sh "$APP/Contents/Info.plist" >/dev/null
echo "$APP"
