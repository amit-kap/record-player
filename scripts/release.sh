#!/bin/bash
# Builds the friends' build: a Developer ID signed, notarized and stapled DMG.
#
#   scripts/release.sh            archive, export, DMG, notarize, staple, check
#   scripts/release.sh --no-notarize   stop after a signed DMG (for a local try)
#   scripts/release.sh --publish  also publish the DMG as GitHub release v<version>;
#                                 the site's download buttons pick it up on their own
#
# Needs, once per Mac:
#   1. A "Developer ID Application" certificate for team 4QUY29X9NB. The export
#      step creates one if the keychain has none (-allowProvisioningUpdates).
#   2. Notary credentials saved under the profile name "notary":
#      xcrun notarytool store-credentials notary --apple-id <id> --team-id 4QUY29X9NB
#      (asks for an app-specific password from account.apple.com).
#
# Output: build/release/RecordPlayer-<version>.dmg
set -euo pipefail
cd "$(dirname "$0")/.."

TEAM=4QUY29X9NB
PROFILE=${NOTARY_PROFILE:-notary}
NOTARIZE=1
PUBLISH=0
for arg in "$@"; do
  case $arg in
    --no-notarize) NOTARIZE=0 ;;
    --publish) PUBLISH=1 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done
if [[ $PUBLISH == 1 && $NOTARIZE == 0 ]]; then
  echo "--publish needs a notarized DMG; drop --no-notarize." >&2; exit 2
fi

OUT=build/release
ARCHIVE=$OUT/RecordPlayer.xcarchive
EXPORT=$OUT/export
rm -rf "$OUT"
mkdir -p "$OUT"

echo "› Archiving (Release)"
xcodebuild -project RecordPlayer.xcodeproj -scheme RecordPlayer -configuration Release \
  -archivePath "$ARCHIVE" -derivedDataPath build/release-dd -quiet archive

cat > "$OUT/export.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
</dict></plist>
EOF

echo "› Exporting with Developer ID"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" \
  -exportOptionsPlist "$OUT/export.plist" -allowProvisioningUpdates -quiet

APP="$EXPORT/RecordPlayer.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
NAME=$(/usr/libexec/PlistBuddy -c "Print CFBundleDisplayName" "$APP/Contents/Info.plist")
codesign --verify --deep --strict "$APP"
codesign -d --verbose=2 "$APP" 2>&1 | grep -E "Authority=Developer ID|flags=.*runtime" >/dev/null \
  || { echo "App is not Developer ID signed with the hardened runtime." >&2; exit 1; }

echo "› Making the DMG"
STAGE=$OUT/dmg
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/$NAME.app"
ln -s /Applications "$STAGE/Applications"
DMG=$OUT/RecordPlayer-$VERSION.dmg
hdiutil create -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" -quiet
# Xcode's cloud signing keeps the Developer ID key with Apple, so the DMG is
# signed only when a local Developer ID identity exists. Notarizing and
# stapling an unsigned DMG is allowed; the app inside carries the signature.
IDENTITY=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')
[[ -n "$IDENTITY" ]] && codesign --sign "$IDENTITY" --timestamp "$DMG"

if [[ $NOTARIZE == 1 ]]; then
  echo "› Notarizing (a few minutes)"
  xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  echo "› Gatekeeper check of the app inside"
  MOUNT=$(mktemp -d)
  hdiutil attach "$DMG" -mountpoint "$MOUNT" -nobrowse -quiet
  spctl --assess --type execute --verbose=2 "$MOUNT/$NAME.app" || { hdiutil detach "$MOUNT" -quiet; exit 1; }
  hdiutil detach "$MOUNT" -quiet
fi

echo "Done: $DMG"

if [[ $PUBLISH == 1 ]]; then
  TAG=v$VERSION
  echo "› Publishing GitHub release $TAG"
  gh release view "$TAG" >/dev/null 2>&1 && { echo "Release $TAG already exists; bump the version." >&2; exit 1; }
  gh release create "$TAG" "$DMG" --title "$NAME $VERSION" --target "$(git rev-parse HEAD)" \
    --notes "macOS 15 or later. Needs an Apple Music subscription. Download the .dmg below.

Signed with a Developer ID and notarized by Apple, so it opens like any other app."
  echo "Published: https://github.com/amit-kap/record-player/releases/tag/$TAG"
fi
