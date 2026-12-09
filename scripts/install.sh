#!/bin/bash
# Clearway installer: downloads the latest release into /Applications and opens it.
# Usage: curl -fsSL https://raw.githubusercontent.com/meet-gg/clearway/main/scripts/install.sh | bash
set -euo pipefail

REPO="meet-gg/clearway"
URL="https://github.com/$REPO/releases/latest/download/Clearway.zip"

say() { printf "\033[1;36m==>\033[0m %s\n" "$1"; }
fail() { printf "\033[1;31mError:\033[0m %s\n" "$1" >&2; exit 1; }

[[ "$(uname)" == "Darwin" ]] || fail "Clearway runs on macOS only."
major=$(sw_vers -productVersion | cut -d. -f1)
(( major >= 14 )) || fail "Clearway needs macOS 14 Sonoma or later (you have $(sw_vers -productVersion))."

# Use /Applications if writable, otherwise ~/Applications.
DEST="/Applications"
[[ -w "${DEST}" ]] || { DEST="$HOME/Applications"; mkdir -p "${DEST}"; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

say "Downloading the latest Clearway..."
curl -fL --progress-bar "$URL" -o "$TMP/Clearway.zip" || fail "Download failed. Check $URL"

say "Installing to ${DEST}..."
ditto -x -k "$TMP/Clearway.zip" "$TMP"
[[ -d "$TMP/Clearway.app" ]] || fail "The download didn't contain Clearway.app."
pkill -x Clearway 2>/dev/null || true
rm -rf "${DEST}/Clearway.app"
mv "$TMP/Clearway.app" "${DEST}/"

# The app isn't notarized yet; clear the download quarantine so macOS lets it open.
xattr -cr "${DEST}/Clearway.app"

say "Done. Opening Clearway..."
open "${DEST}/Clearway.app"
