#!/bin/zsh
# Builds Clearway and assembles build.noindex/Clearway.app (ad-hoc signed).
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
BIN=build.noindex/Clearway-bin
mkdir -p build.noindex
lipo -create "${BINS[@]}" -output "$BIN"

APP=build.noindex/Clearway.app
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
  <key>CFBundleShortVersionString</key><string>0.3.0</string>
  <key>CFBundleVersion</key><string>4</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Clearway asks Finder to move items to the Trash that need your password, and to empty the Trash.</string>
  <key>NSPhotoLibraryUsageDescription</key><string>Clearway does not read your Photos library.</string>
</dict>
</plist>
PLIST

# Sign with Clearway's stable self-signed identity when available, so macOS keeps the app's
# permissions (Full Disk Access, automation) across updates. Falls back to ad-hoc signing.
#   Local: .signing/clearway.keychain-db + .signing/password.txt (git-ignored)
#   CI:    CLEARWAY_KEYCHAIN + CLEARWAY_KEYCHAIN_PASSWORD (set up from repository secrets)
KC="${CLEARWAY_KEYCHAIN:-$PWD/.signing/clearway.keychain-db}"
KC_PASS="${CLEARWAY_KEYCHAIN_PASSWORD:-$(cat .signing/password.txt 2>/dev/null || true)}"
ID=""
if [[ -f "$KC" ]]; then
  security unlock-keychain -p "$KC_PASS" "$KC" 2>/dev/null || true
  ID=$(security find-certificate -a -Z -c "Clearway Self-Signed" "$KC" 2>/dev/null | awk '/SHA-1/{print $3; exit}')
fi
if [[ -n "$ID" ]]; then
  codesign --force --deep --keychain "$KC" -s "$ID" "$APP"
  echo "Signed with the Clearway identity"
else
  codesign --force --deep -s - "$APP"
  echo "Signed ad-hoc (no Clearway identity found; permissions reset on each update)"
fi
echo "Built $APP"
