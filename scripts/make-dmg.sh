#!/bin/zsh
# Builds a universal Clearway.app and packages it for release:
#   build.noindex/Clearway.dmg  drag-to-Applications disk image
#   build.noindex/Clearway.zip  used by scripts/install.sh
# Usage: scripts/make-dmg.sh
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/bundle.sh --universal

APP=build.noindex/Clearway.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")

# Disk image: the app plus an Applications shortcut to drag it onto.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f build.noindex/Clearway.dmg
hdiutil create -quiet -volname "Clearway $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov build.noindex/Clearway.dmg

# Zip for the one-line installer.
rm -f build.noindex/Clearway.zip
ditto -c -k --keepParent "$APP" build.noindex/Clearway.zip

echo "Clearway $VERSION"
lipo -archs "$APP/Contents/MacOS/Clearway"
ls -lh build.noindex/Clearway.dmg build.noindex/Clearway.zip
