#!/bin/zsh
# Builds Clearway and assembles build/Clearway.app (ad-hoc signed).
# Usage: scripts/bundle.sh [--universal]
set -euo pipefail
cd "$(dirname "$0")/.."

# Multi-arch `swift build` needs Xcode's build system, so build each architecture
# separately (works with Command Line Tools only) and merge them with lipo.
ARCH_LIST=(arm64)
[[ "${1:-}" == "--universal" ]] && ARCH_LIST=(arm64 x86_64)

BINS=()
for arch in "${ARCH_LIST[@]}"; do
  swift build -c release --product Clearway --triple "$arch-apple-macosx14.0" --build-path ".build-$arch"
  BINS+=("$(swift build -c release --product Clearway --triple "$arch-apple-macosx14.0" --build-path ".build-$arch" --show-bin-path)/Clearway")
done
BIN=build/Clearway-bin
mkdir -p build
lipo -create "${BINS[@]}" -output "$BIN"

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
  <key>CFBundleShortVersionString</key><string>0.1.1</string>
  <key>CFBundleVersion</key><string>2</string>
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
