#!/bin/zsh
# Builds Clearway and assembles build/Clearway.app (ad-hoc signed).
# Usage: scripts/bundle.sh [--universal]
set -euo pipefail
cd "$(dirname "$0")/.."

ARCHS=(--arch arm64)
[[ "${1:-}" == "--universal" ]] && ARCHS=(--arch arm64 --arch x86_64)

swift build -c release --product Clearway "${ARCHS[@]}"
BIN=$(swift build -c release --product Clearway "${ARCHS[@]}" --show-bin-path)/Clearway

APP=build/Clearway.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Clearway"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Clearway</string>
  <key>CFBundleDisplayName</key><string>Clearway</string>
  <key>CFBundleIdentifier</key><string>dev.clearway.mac</string>
  <key>CFBundleExecutable</key><string>Clearway</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Clearway asks Finder to move items to the Trash that need your password, and to empty the Trash.</string>
  <key>NSPhotoLibraryUsageDescription</key><string>Clearway does not read your Photos library.</string>
</dict>
</plist>
PLIST

codesign --force --deep -s - "$APP"
echo "Built $APP"
