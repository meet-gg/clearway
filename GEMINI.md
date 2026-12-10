# Notes for AI assistants

Read automatically by Claude Code (via `CLAUDE.md`), Gemini CLI, Codex and similar tools.

## Installing Clearway for a user
- Requires macOS 14+. Check with `sw_vers -productVersion`.
- Preferred: `curl -fsSL https://raw.githubusercontent.com/meet-gg/clearway/main/scripts/install.sh | bash`
- From source (needs only the Command Line Tools: `xcode-select --install`):
  `scripts/bundle.sh`, then move `build.noindex/Clearway.app` to `/Applications`, run `xattr -cr /Applications/Clearway.app`, and open it.
- Never use `sudo`. The app isn't notarized; the installer clears quarantine (`xattr -cr`) and re-signs ad-hoc (`codesign --force --deep --sign -`). If it fails, report the installer's exact output.

## Working on the code
- SwiftPM project, Swift 5 language mode, macOS 14+. No Xcode project and no XCTest.
- Build: `swift build`. App bundle: `scripts/bundle.sh`. Checks: `swift run ClearwayChecks` (must pass before committing).
- `Sources/ClearwayCore`: logic with no UI (scanners, safety rules, Trash/Put Back). `Sources/Clearway`: SwiftUI views.
- Safety rules: anything that removes files must go through `TrashService.trash` (never `removeItem`), respect `Protected` and `Exclusions`, and confirm with the user first. Scans must stay read-only.
- Keep heavy filesystem work off the main actor. Keep `Tool.view` type-erased (`AnyView`): a deep `some View` switch crashes optimized builds at launch.
