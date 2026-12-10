# Developer tool cleanup and leftovers macOS never removes (0.3.0)

## Problem
People run out of space to things no cleaner explains or handles safely: Homebrew keeps old
package versions, Docker keeps unused images, Xcode keeps simulators for removed iOS versions,
macOS downloads aerial wallpaper videos and never deletes them, and deleted apps leave installers,
duplicate copies, sound libraries and background tasks behind.

## Evidence
- Aerial videos, 30–84 GB, no button to remove them: dev.to/frr149 "Apple installed 84GB of
  jellyfish", developer.apple.com/forums/thread/741807; another cleaner (Mole #1733) declined it.
- Simulators: Apple forums thread 797098; Apple's tool is `xcrun simctl delete unavailable`.
- Docker: `docker system prune` is the documented way; deleting Docker.raw loses everything.
- Homebrew: `brew cleanup` removes old versions and stale downloads (`brew cleanup --dry-run`).
- Stale background items after uninstalling: atpeaz.com guide, Apple forums thread 707482.
- GarageBand/Logic libraries after deleting the apps: makeuseof.com, macmost.com.
- Duplicate apps and leftover installers: seen on our own test Mac (two Clearway copies), and
  the most common "Downloads is full of .dmg files" advice in storage guides.

## Design
- New `ToolCommand` on a group: cleaned by the tool's own command, all-or-nothing, logged in
  Recently removed (no Put Back, the confirm dialog says so).
- Homebrew (Safe), unavailable simulators (Safe), unused Docker data (Review, volumes never
  touched), duplicate app copies (Review, keep /Applications copy or newest), downloaded
  installers (Review, older than a day, says when the app is already installed), aerial videos
  (Safe, only when no aerial wallpaper/screen saver is in use), sound libraries (Review, only when
  GarageBand, Logic and MainStage are all absent), leftover background tasks (Review, only plists
  whose absolute program path is gone; Apple's and external-volume ones skipped).
- Maintenance: Reset Quick Look (`qlmanage -r cache && qlmanage -r`), no password.
- brew/docker results are cached for 10/5 minutes so repeated scans stay fast.

## Tests
- Fixture checks for every parser (brew, docker df, simctl JSON, sizes), duplicate-app choice,
  installer name matching, aerial-in-use detection, launch plist program detection.
- Live probe on a real Mac: Homebrew 176 MB, installers 1.24 GB, aerials correctly withheld
  because the wallpaper is an aerial.
- QA pipeline stages 1–7.

## Out of scope (unsafe)
- Removing app languages or Intel code from apps: breaks code signatures and auto-updaters.
- Deleting aerials while in use, `sfltool resetbtm` (resets every app's background permission).
