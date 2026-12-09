#!/bin/zsh
# Builds a universal Clearway.app and packages it for release:
#   build/Clearway.dmg  drag-to-Applications disk image
#   build/Clearway.zip  used by scripts/install.sh
# Usage: scripts/make-dmg.sh
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/bundle.sh --universal

APP=build/Clearway.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")

# Disk image: the app plus an Applications shortcut to drag it onto.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f build/Clearway.dmg
hdiutil create -quiet -volname "Clearway $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov build/Clearway.dmg

# Zip for the one-line installer.
rm -f build/Clearway.zip
ditto -c -k --keepParent "$APP" build/Clearway.zip

echo "Clearway $VERSION"
lipo -archs "$APP/Contents/MacOS/Clearway"
ls -lh build/Clearway.dmg build/Clearway.zip
