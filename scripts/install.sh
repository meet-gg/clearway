#!/bin/bash
# Clearway installer: installs the latest release and checks that it opens.
# Usage: curl -fsSL https://raw.githubusercontent.com/meet-gg/clearway/main/scripts/install.sh | bash
set -uo pipefail
export LC_ALL=C

REPO="meet-gg/clearway"
URL="https://github.com/$REPO/releases/latest/download/Clearway.zip"
ISSUES="https://github.com/$REPO/issues"

step() { printf "\033[1;36m==>\033[0m %s\n" "$1"; }
ok()   { printf "    \033[32mOK\033[0m %s\n" "$1"; }
fail() {
  printf "\n\033[1;31mInstall failed:\033[0m %s\n" "$1" >&2
  printf "Please copy everything above and open an issue: %s\n" "$ISSUES" >&2
  exit 1
}

step "Checking this Mac"
[[ "$(uname)" == "Darwin" ]] || fail "Clearway runs on macOS only."
OS=$(sw_vers -productVersion)
ARCH=$(uname -m)
[[ "$(sysctl -n sysctl.proc_translated 2>/dev/null)" == "1" ]] && ARCH="arm64 (Terminal running under Rosetta)"
echo "    macOS $OS, $ARCH"
(( ${OS%%.*} >= 14 )) || fail "Clearway needs macOS 14 Sonoma or later. This Mac has macOS $OS."
ok "supported"

# Update an existing installation in place (never leave a second copy); otherwise use /Applications.
EXISTING=""
for d in /Applications "$HOME/Applications"; do
  [[ -d "$d/Clearway.app" ]] && { EXISTING="$d/Clearway.app"; break; }
done
if [[ -z "$EXISTING" ]]; then
  EXISTING=$(mdfind "kMDItemCFBundleIdentifier == 'dev.clearway.mac'" 2>/dev/null | grep -E '\.app$' | grep -vE '^/Volumes/|/\.Trash/|AppTranslocation|/build/' | head -1)
fi
DEST="${EXISTING:+$(dirname "$EXISTING")}"
DEST="${DEST:-/Applications}"
[[ -n "$EXISTING" ]] && echo "    Found Clearway at $EXISTING, updating it in place"
if [[ ! -w "$DEST" ]]; then
  DEST="$HOME/Applications"
  mkdir -p "$DEST" || fail "Can't create $DEST."
fi
APP="$DEST/Clearway.app"

TMP=$(mktemp -d) || fail "Can't create a temporary folder."
trap 'rm -rf "$TMP"' EXIT

step "Downloading the latest Clearway"
curl -fL --retry 3 --connect-timeout 20 --progress-bar "$URL" -o "$TMP/Clearway.zip" \
  || fail "Download failed from $URL (check your internet connection)."
ditto -x -k "$TMP/Clearway.zip" "$TMP/x" || fail "The download is corrupted. Run the command again."
[[ -x "$TMP/x/Clearway.app/Contents/MacOS/Clearway" ]] || fail "The download doesn't contain Clearway.app."
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$TMP/x/Clearway.app/Contents/Info.plist" 2>/dev/null)
ok "version $VERSION"

step "Installing to $DEST"
pkill -x Clearway 2>/dev/null && sleep 1
rm -rf "$APP" || fail "Can't replace the old $APP. Quit Clearway, or move it to the Bin, and try again."
mv "$TMP/x/Clearway.app" "$DEST/" || fail "Can't move Clearway into $DEST."
ok "$APP"

step "Allowing Clearway to open"
# Not notarized yet: remove the download quarantine so macOS doesn't show "Not Opened".
# The app keeps its own signature (so permissions survive updates); only a broken one is replaced.
xattr -cr "$APP" 2>/dev/null
if ! codesign --verify --deep --strict "$APP" 2>/dev/null; then
  codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || fail "Couldn't sign the app on this Mac."
fi
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" 2>/dev/null
ok "ready"

step "Opening Clearway"
START=$(date +%s)
open "$APP" || fail "macOS refused to open $APP."
for _ in $(seq 1 15); do
  sleep 1
  pgrep -x Clearway >/dev/null && break
done
sleep 3
if ! pgrep -x Clearway >/dev/null; then
  REPORT=$(ls -t "$HOME/Library/Logs/DiagnosticReports"/Clearway* 2>/dev/null | head -1)
  if [[ -n "$REPORT" && $(stat -f %m "$REPORT") -ge $START ]]; then
    echo "    Crash report: $REPORT"
    grep -m3 -E '"exception"|"termination"|"crashed"' "$REPORT" | cut -c1-200
    fail "Clearway crashed on launch. Please attach the crash report file above to the issue."
  fi
  fail "Clearway didn't start. Try opening it from Applications to see the message macOS shows."
fi
ok "running"

printf "\n\033[1;32mDone!\033[0m Clearway %s is installed in %s and open.\n" "$VERSION" "$DEST"
echo "Look for its window (or the icon in the Dock). Run this command again any time to update."
