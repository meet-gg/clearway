# Clearway

A free, open-source Mac cleaner that explains every item before anything is removed.

Clearway shows what's filling your disk (caches, logs, developer and AI-tool leftovers, old apps, large and duplicate files) and checks your Mac's health and security. Scans only read. Everything you remove goes to the Trash and can be put back.

**Requires macOS 14 Sonoma or later** (Apple silicon or Intel).

## Download

1. Get the latest `Clearway-vX.Y.Z.zip` from [Releases](https://github.com/meet-gg/clearway/releases), unzip it, and move **Clearway.app** to Applications.
2. The app isn't notarized by Apple yet, so the first launch is blocked. To allow it, either:
   - open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**, or
   - run `xattr -cr /Applications/Clearway.app` in Terminal.
3. Optional: grant **Full Disk Access** (the welcome screen links to it) so Clearway can measure Safari data, device backups and Mail downloads.

## Features

| Area | Tools |
|---|---|
| Home | Overview, Smart Care (one-pass scan + scheduled reminders), My Activity |
| Storage | Clean Up, System Data breakdown, Storage Map (treemap) |
| Declutter | Uninstaller (with leftovers), Large & Old Files, Duplicates, Similar Photos, Cloud Cleanup |
| Mac health | Performance, Maintenance tasks, App Updates, Extensions |
| Protection | Security checklist, Malware Removal, App Permissions, Privacy traces, Shredder |

Also: a menu bar monitor (⌥⌘S), a command bar (⌘K), excluded folders, "Never touch this", and Recently removed with Put Back.

**Privacy:** no account and no analytics. Nothing about your files leaves your Mac. The Updates tool only sends app identifiers to the App Store, Homebrew's catalogue and each app's own update feed.

## Build from source
```sh
scripts/bundle.sh            # builds build/Clearway.app (add --universal for Intel too)
open build/Clearway.app
open build/Clearway.app --args --tool cleanUp   # open a specific page
swift run ClearwayChecks     # self-checks (no XCTest with Command Line Tools)
```

## Layout
- `Sources/ClearwayCore`: scanners, safety rules, Trash/Put Back, settings (no UI). One folder per area: `Storage/`, `Declutter/`, `Health/`, `Protection/`.
- `Sources/Clearway`: SwiftUI app. `App/` (shell, sidebar, menu bar scene), `Design/` (theme + shared components), `Features/<Area>/`.

## Notes
- Full Disk Access is optional. It unlocks Safari data, device backups, Mail downloads and the permissions list.
- Admin tasks (flush DNS, reindex Spotlight, thin snapshots, purge) use the standard macOS password prompt. There is no privileged helper yet; one needs Xcode and a Developer ID.
- Builds are ad-hoc signed. Pushing a `v*` tag builds a release automatically (`.github/workflows/release.yml`).

## Disclaimer
Clearway moves files to the Trash and runs macOS maintenance commands. Review what's selected before cleaning. Provided as-is under the MIT License.

## License
[MIT](LICENSE)
