#!/bin/bash
# Clearway installer: installs (or updates) Clearway and checks that it opens.
# Usage: curl -fsSL https://raw.githubusercontent.com/meet-gg/clearway/main/scripts/install.sh | bash
set -uo pipefail

REPO="meet-gg/clearway"
URL="${CLEARWAY_ZIP_URL:-https://github.com/$REPO/releases/latest/download/Clearway.zip}"   # override for testing
ISSUES="https://github.com/$REPO/issues"

# ---------- Look & feel ----------
if [[ -t 1 && "${TERM:-dumb}" != "dumb" && -z "${NO_COLOR:-}" ]]; then
  R=$'\033[0m'; B=$'\033[1m'
  TEAL=$'\033[38;5;43m'; MINT=$'\033[38;5;49m'; SKY=$'\033[38;5;45m'; LIME=$'\033[38;5;120m'
  PINK=$'\033[38;5;213m'; GOLD=$'\033[38;5;221m'; RED=$'\033[38;5;203m'; GREY=$'\033[38;5;245m'
  FANCY=1
else
  R=""; B=""; TEAL=""; MINT=""; SKY=""; LIME=""; PINK=""; GOLD=""; RED=""; GREY=""; FANCY=0
fi
GRAD=("$SKY" "$TEAL" "$MINT" "$LIME" "$GOLD" "$PINK")

banner() {
  local lines=(
    "   ____ _                                     "
    "  / ___| | ___  __ _ _ ____      ____ _ _   _ "
    " | |   | |/ _ \\/ _\` | '__\\ \\ /\\ / / _\` | | | |"
    " | |___| |  __/ (_| | |   \\ V  V / (_| | |_| |"
    "  \\____|_|\\___|\\__,_|_|    \\_/\\_/ \\__,_|\\__, |"
    "                                        |___/ "
  )
  echo
  local i=0
  for l in "${lines[@]}"; do
    printf "  %s%s%s%s\n" "$B" "${GRAD[$((i % ${#GRAD[@]}))]}" "$l" "$R"
    i=$((i + 1)); [[ $FANCY == 1 ]] && sleep 0.04
  done
  printf "  %s✨ A free, open-source Mac cleaner that explains everything first%s\n\n" "$GREY" "$R"
}

STEP=0; TOTAL=5
step() {
  STEP=$((STEP + 1))
  printf "%s%s[%d/%d]%s %s %s%s%s\n" "$B" "$TEAL" "$STEP" "$TOTAL" "$R" "$1" "$B" "$2" "$R"
}
ok()   { printf "      %s✔%s %s\n" "$LIME" "$R" "$1"; }
info() { printf "      %s%s%s\n" "$GREY" "$1" "$R"; }
fail() {
  printf "\n  %s%s✖ Install failed:%s %s\n" "$B" "$RED" "$R" "$1" >&2
  printf "  %sPlease copy everything above into an issue: %s%s\n\n" "$GREY" "$ISSUES" "$R" >&2
  exit 1
}

# Spinner while a background job runs: spin <pid> <label>. Returns the job's exit status.
spin() {
  local pid=$1 label=$2 frames=("⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏") i=0
  if [[ $FANCY == 0 ]]; then wait "$pid"; return $?; fi
  while kill -0 "$pid" 2>/dev/null; do
    printf "\r      %s%s%s %s" "$MINT" "${frames[$((i % 10))]}" "$R" "$label"
    i=$((i + 1)); sleep 0.08
  done
  printf "\r\033[K"
  wait "$pid"
}

celebrate() {
  local confetti=("🎉" "✨" "🧹" "💚" "🚀" "🌿" "⭐" "🎊") line="" i
  for i in $(seq 1 22); do line+="${confetti[$((RANDOM % ${#confetti[@]}))]}"; done
  echo
  printf "  %s\n" "$line"
  printf "  %s%s  Clearway %s is installed and open! %s\n" "$B" "$LIME" "$1" "$R"
  printf "  %s\n\n" "$line"
  printf "  %sNext:%s finish the quick setup in the Clearway window (one-time permissions).\n" "$B" "$R"
  printf "  %sUpdates arrive inside the app from now on. Enjoy a lighter Mac!%s\n\n" "$GREY" "$R"
}

banner

# ---------- 1. Check this Mac ----------
step "🔍" "Checking this Mac"
[[ "$(uname)" == "Darwin" ]] || fail "Clearway runs on macOS only."
OS=$(sw_vers -productVersion)
CHIP="Intel"; [[ "$(sysctl -n hw.optional.arm64 2>/dev/null)" == "1" ]] && CHIP="Apple silicon"
info "macOS ${OS} · ${CHIP} · $(sysctl -n hw.model 2>/dev/null)"
(( ${OS%%.*} >= 14 )) || fail "Clearway needs macOS 14 Sonoma or later. This Mac has macOS ${OS}."
ok "Supported"

# Update an existing installation in place (never leave a second copy); otherwise use /Applications.
EXISTING=""
# CLEARWAY_INSTALL_DIR: install somewhere else (used by scripts/qa.sh so tests never touch /Applications).
if [[ -n "${CLEARWAY_INSTALL_DIR:-}" ]]; then
  mkdir -p "$CLEARWAY_INSTALL_DIR"
  [[ -d "$CLEARWAY_INSTALL_DIR/Clearway.app" ]] && EXISTING="$CLEARWAY_INSTALL_DIR/Clearway.app"
fi
[[ -z "${CLEARWAY_INSTALL_DIR:-}" ]] && for d in /Applications "$HOME/Applications"; do
  [[ -d "$d/Clearway.app" ]] && { EXISTING="$d/Clearway.app"; break; }
done
if [[ -z "$EXISTING" && -z "${CLEARWAY_INSTALL_DIR:-}" ]]; then
  EXISTING=$(mdfind "kMDItemCFBundleIdentifier == 'dev.clearway.mac'" 2>/dev/null | grep -E '\.app$' \
    | grep -vE '^/Volumes/|/\.Trash/|AppTranslocation|\.noindex/|/build/' | head -1)
fi
DEST="${EXISTING:+$(dirname "$EXISTING")}"
DEST="${DEST:-${CLEARWAY_INSTALL_DIR:-/Applications}}"
if [[ ! -w "$DEST" ]]; then
  DEST="$HOME/Applications"
  mkdir -p "$DEST" || fail "Can't create ${DEST}."
fi
APP="${DEST}/Clearway.app"
OLD_VERSION=""
[[ -n "$EXISTING" ]] && OLD_VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$EXISTING/Contents/Info.plist" 2>/dev/null)

TMP=$(mktemp -d) || fail "Can't create a temporary folder."
trap 'rm -rf "$TMP"' EXIT

# ---------- 2. Download ----------
step "📦" "Downloading the latest Clearway"
curl -fsSL --retry 3 --connect-timeout 20 "$URL" -o "$TMP/Clearway.zip" &
spin $! "Fetching from GitHub…" || fail "Download failed from ${URL} (check your internet connection)."
ditto -x -k "$TMP/Clearway.zip" "$TMP/x" || fail "The download is corrupted. Run the command again."
[[ -x "$TMP/x/Clearway.app/Contents/MacOS/Clearway" ]] || fail "The download doesn't contain Clearway.app."
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$TMP/x/Clearway.app/Contents/Info.plist" 2>/dev/null)
SIZE=$(du -sh "$TMP/Clearway.zip" | cut -f1 | tr -d ' ')
ok "Clearway ${VERSION} (${SIZE})"

# ---------- 3. Install ----------
if [[ -n "$OLD_VERSION" ]]; then
  step "🔁" "Updating ${OLD_VERSION} → ${VERSION} in place"
else
  step "🚚" "Installing to ${DEST}"
fi
# Quit only the copy being replaced (never another Clearway on this Mac).
pkill -f "$APP/Contents/MacOS/Clearway" 2>/dev/null && sleep 1
rm -rf "$APP" || fail "Can't replace ${APP}. Quit Clearway, or move it to the Bin, and try again."
mv "$TMP/x/Clearway.app" "$DEST/" || fail "Can't move Clearway into ${DEST}."
ok "$APP"

# ---------- 4. Allow it to open ----------
step "🔓" "Allowing Clearway to open"
# Not notarized yet: remove the download quarantine so macOS doesn't show "Not Opened".
# The app keeps its own signature (so permissions survive updates); only a broken one is replaced.
xattr -cr "$APP" 2>/dev/null
if ! codesign --verify --deep --strict "$APP" 2>/dev/null; then
  codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || fail "Couldn't sign the app on this Mac."
fi
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" 2>/dev/null
ok "Ready (no \"Not Opened\" warning)"

# ---------- 5. Launch ----------
step "🚀" "Opening Clearway"
START=$(date +%s)
open ${CLEARWAY_INSTALL_DIR:+-n} "$APP" || fail "macOS refused to open ${APP}."
( for _ in $(seq 1 30); do sleep 0.5; pgrep -f "$APP/Contents/MacOS/Clearway" >/dev/null && exit 0; done; exit 1 ) &
spin $! "Starting up…"
sleep 2
if ! pgrep -f "$APP/Contents/MacOS/Clearway" >/dev/null; then
  REPORT=$(ls -t "$HOME/Library/Logs/DiagnosticReports"/Clearway* 2>/dev/null | head -1)
  if [[ -n "$REPORT" && $(stat -f %m "$REPORT") -ge $START ]]; then
    info "Crash report: ${REPORT}"
    fail "Clearway crashed on launch. Please attach the crash report above to the issue."
  fi
  fail "Clearway didn't start. Try opening it from Applications to see the message macOS shows."
fi
ok "Running"

celebrate "$VERSION"
