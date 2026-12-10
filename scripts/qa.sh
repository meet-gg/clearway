#!/bin/bash
# Clearway QA pipeline: everything that must pass before a commit is pushed or a release ships.
#
#   scripts/qa.sh            full pipeline (about 4 minutes)
#   scripts/qa.sh --quick    build + checks only (about 30 seconds)
#
# Stages:
#   1. Build          swift build, no errors, no new Swift 6 warnings in ClearwayCore
#   2. Checks         ClearwayChecks: unit-level checks for every area (parsers, safety rules…)
#   3. Safety         live read-only scan; protected data never offered; scan time budget
#   4. Bundle         universal app + DMG + zip; version, architectures, signature
#   5. UI self-test   every page opened offscreen, must finish loading and render content
#   6. Installer E2E  install.sh with the fresh zip into a temp folder, app must start
#   7. Update E2E     an old copy updates in place to the fresh build (one app, valid signature)
#
# Artifacts (screenshots, logs, report) go to build.noindex/qa/.
set -uo pipefail
cd "$(dirname "$0")/.."

QUICK=0; [[ "${1:-}" == "--quick" ]] && QUICK=1
OUT=build.noindex/qa
rm -rf "$OUT"; mkdir -p "$OUT"
REPORT="$OUT/report.md"
if [[ -t 1 ]]; then G=$'\033[32m'; RD=$'\033[31m'; Y=$'\033[33m'; B=$'\033[1m'; R=$'\033[0m'; else G=""; RD=""; Y=""; B=""; R=""; fi
FAILED=0
START_ALL=$(date +%s)
echo "# Clearway QA $(date '+%Y-%m-%d %H:%M') · $(git rev-parse --short HEAD 2>/dev/null)" > "$REPORT"

stage() {  # stage <name> <command...>
  local name=$1; shift
  local log="$OUT/$(echo "$name" | tr ' A-Z' '-a-z').log" t=$(date +%s)
  printf "%s▶ %s%s\n" "$B" "$name" "$R"
  if "$@" >"$log" 2>&1; then
    printf "  %s✔ passed%s (%ss)\n" "$G" "$R" $(( $(date +%s) - t ))
    echo "- ✅ $name ($(( $(date +%s) - t ))s)" >> "$REPORT"
  else
    printf "  %s✖ failed%s — last lines of %s:\n" "$RD" "$R" "$log"
    tail -15 "$log" | sed 's/^/    /'
    echo "- ❌ $name (see $(basename "$log"))" >> "$REPORT"
    # In GitHub Actions, surface the failure as an annotation (readable from the run page and API).
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
      local msg; msg=$(tail -25 "$log" | sed 's/%/%25/g' | awk 'BEGIN{ORS="%0A"} {print}')
      echo "::error title=QA stage failed: $name::$msg"
    fi
    FAILED=1
  fi
}

build() {
  swift build 2>&1 | tee /dev/stderr | grep -q "error:" && return 1
  # Core logic must stay clean for Swift 6.
  ! swift build 2>&1 | grep "Sources/ClearwayCore" | grep -q "error in the Swift 6 language mode"
}

checks() { .build/debug/ClearwayChecks; }

safety() {
  local out; out=$(.build/debug/ClearwayChecks --cleanup --timing) || return 1
  echo "$out"
  # Never offered, whatever the scan finds (settings, chats in use, sign-ins, keychains).
  if echo "$out" | grep -E "items" | grep -iE "Keychains|Preferences/|Cookies|Messages/chat.db|\.ssh"; then
    echo "Protected data offered"; return 1
  fi
  local secs; secs=$(echo "$out" | sed -n 's/scan took \([0-9.]*\)s/\1/p')
  echo "slowest groups:"; echo "$out" | grep -E "^ +[0-9.]+s " | sort -rn | head -8
  echo "scan: ${secs}s (budget 20s)"
  awk "BEGIN { exit !($secs < 20) }"
}

bundle() {
  scripts/make-dmg.sh || return 1
  local app=build.noindex/Clearway.app
  local v; v=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")
  echo "version $v"; grep -q "<string>$v</string>" scripts/bundle.sh || { echo "version mismatch"; return 1; }
  lipo -archs "$app/Contents/MacOS/Clearway" | grep -q "x86_64" || { echo "not universal"; return 1; }
  lipo -archs "$app/Contents/MacOS/Clearway" | grep -q "arm64" || { echo "not universal"; return 1; }
  codesign --verify --deep --strict "$app" || return 1
  codesign -dr - "$app" 2>&1 | tail -1
  [[ -s build.noindex/Clearway.zip && -s build.noindex/Clearway.dmg ]]
}

uitest() {
  # -onboarded YES applies to this run only (argument domain) and isn't saved.
  build.noindex/Clearway.app/Contents/MacOS/Clearway --selftest "$OUT/screens" -onboarded YES
}

installer() {
  local dir; dir=$(mktemp -d)/Apps
  CLEARWAY_ZIP_URL="file://$PWD/build.noindex/Clearway.zip" CLEARWAY_INSTALL_DIR="$dir" NO_COLOR=1 bash scripts/install.sh
  local rc=$?
  pkill -f "$dir/Clearway.app/Contents/MacOS/Clearway" 2>/dev/null
  [[ $rc == 0 && -d "$dir/Clearway.app" ]] || return 1
  # Running it again must update in place, not add a second copy.
  CLEARWAY_ZIP_URL="file://$PWD/build.noindex/Clearway.zip" CLEARWAY_INSTALL_DIR="$dir" NO_COLOR=1 bash scripts/install.sh
  rc=$?
  pkill -f "$dir/Clearway.app/Contents/MacOS/Clearway" 2>/dev/null
  [[ $rc == 0 && $(ls -d "$dir"/*.app | wc -l | tr -d ' ') == 1 ]]
}

update() {
  # The updater deletes the folder its download came from, so give it a private copy.
  local tmp; tmp=$(mktemp -d)
  cp build.noindex/Clearway.zip "$tmp/Clearway.zip"
  .build/debug/ClearwayChecks --e2e-update "$tmp/Clearway.zip" "$(mktemp -d)/Apps"
}

stage "Build" build
stage "Checks" checks
if [[ $QUICK == 0 ]]; then
  stage "Safety" safety
  stage "Bundle" bundle
  stage "UI self-test" uitest
  stage "Installer E2E" installer
  stage "Update E2E" update
fi

echo "" >> "$REPORT"
[[ -f "$OUT/screens/report.txt" ]] && { echo '```'; cat "$OUT/screens/report.txt"; echo '```'; } >> "$REPORT"
TOTAL=$(( $(date +%s) - START_ALL ))
if [[ $FAILED == 0 ]]; then
  printf "\n%s%s✅ QA passed%s in %ss · report: %s\n" "$B" "$G" "$R" "$TOTAL" "$REPORT"
else
  printf "\n%s%s❌ QA failed%s · report: %s\n" "$B" "$RD" "$R" "$REPORT"
fi
exit $FAILED
