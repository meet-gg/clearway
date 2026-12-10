<div align="center">

<img src="docs/assets/logo.png" width="128" height="128" alt="Clearway logo">

# Clearway

**A free, open-source Mac cleaner that explains every item before anything is removed.**

[![Latest release](https://img.shields.io/github/v/release/meet-gg/clearway?color=3ebda8&label=download)](https://github.com/meet-gg/clearway/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111?logo=apple)
![Swift](https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[Install](#-install) · [Features](#-features) · [Safety](#-safety--privacy) · [Build from source](#-build-from-source) · [FAQ](#-faq)

<img src="docs/assets/clean-up.png" width="860" alt="Clearway Clean Up screen">

</div>

---

## ⚡ Install

> **Requirements:** macOS 14 Sonoma or later, on Apple silicon or Intel.
>
> **Heads-up:** Clearway is free and open source, but it isn't notarized by Apple yet (that needs a paid developer account). So if you install by **downloading the DMG in a browser**, macOS shows a one-time *"Clearway" Not Opened* warning, and you need about 30 seconds to allow it ([steps below](#-download-the-dmg)). The **Terminal install** avoids that warning completely.

### ✅ Option 1: Terminal (recommended, no warning)

1. Open **Terminal** (press **⌘ Space**, type `Terminal`, press **Return**).
2. Paste this line and press **Return**:

   ```sh
   curl -fsSL https://raw.githubusercontent.com/meet-gg/clearway/main/scripts/install.sh | bash
   ```

3. Wait about 20 seconds. You'll see a colourful banner, five numbered steps with ✔ ticks, and a confetti finish:

   ```text
   [1/5] 🔍 Checking this Mac
         macOS 15.2 · Apple silicon · Mac14,2
         ✔ Supported
   [2/5] 📦 Downloading the latest Clearway
         ✔ Clearway 0.2.0 (5.1M)
   [3/5] 🚚 Installing to /Applications
         ✔ /Applications/Clearway.app
   [4/5] 🔓 Allowing Clearway to open
         ✔ Ready (no "Not Opened" warning)
   [5/5] 🚀 Opening Clearway
         ✔ Running

     🎉✨🧹💚🚀🌿⭐🎊🎉✨🧹💚🚀🌿⭐🎊
       Clearway 0.2.0 is installed and open!
     🎉✨🧹💚🚀🌿⭐🎊🎉✨🧹💚🚀🌿⭐🎊
   ```

That's it: Clearway is in **Applications** and opens without any warning. A short setup screen asks for permissions once.

**Updating:** from 0.2.0 on, Clearway updates itself: when a new version is out, it shows an *Update available* window and **Update Now** replaces the app in place. Coming from **0.1.x**? Run the line above once more; it replaces your old copy (it never installs a second one).

**If a step fails**, the installer stops and prints the exact reason (wrong macOS version, no internet, crash on launch…). Copy that output into a [new issue](https://github.com/meet-gg/clearway/issues/new) and we'll fix it.

<details>
<summary>What does the script do?</summary>

[`scripts/install.sh`](scripts/install.sh) checks your macOS version, downloads `Clearway.zip` from the latest GitHub release, replaces an existing Clearway where it is (otherwise installs to `/Applications`, or `~/Applications` if you can't write there), removes the download quarantine flag (`xattr -cr`), keeps the app's own signature (it only re-signs for your Mac if that signature is broken), opens it, and checks that it's running. If it crashes, it shows the crash report. No `sudo`, nothing else is changed.
</details>

### 💿 Option 2: Download the DMG

1. Download **[Clearway.dmg](https://github.com/meet-gg/clearway/releases/latest/download/Clearway.dmg)** and open it.
2. **Drag Clearway onto the Applications folder** in that window. Don't open it from the DMG window.
3. Eject the **Clearway** disk (the ⏏ button next to it in Finder's sidebar).
4. Open **Clearway** from your Applications folder. macOS shows:

   > **"Clearway" Not Opened**: Apple could not verify "Clearway" is free of malware…

   Click **Done** (**not** "Move to Bin"), then allow it **once**:

   1. Open **System Settings › Privacy & Security**.
   2. Scroll down to **Security**. You'll see *"Clearway" was blocked to protect your Mac.*
   3. Click **Open Anyway**, enter your Mac password, then click **Open Anyway** again.

   **Or** skip those clicks: open Terminal and run:

   ```sh
   xattr -cr /Applications/Clearway.app && open /Applications/Clearway.app
   ```

From then on, Clearway opens normally like any other app.

After that, updates arrive inside the app; you won't need the DMG again.

Prefer a zip? **[Clearway.zip](https://github.com/meet-gg/clearway/releases/latest/download/Clearway.zip)** contains the same app; the same one-time step applies. All versions are on the [Releases page](https://github.com/meet-gg/clearway/releases).

### 🤖 Option 3: Ask an AI assistant (Claude Code, Gemini CLI, Codex…)

Paste this into an AI coding assistant that can run Terminal commands:

```text
Install the Mac app "Clearway" (open source: https://github.com/meet-gg/clearway) on this Mac.

1. Check this is macOS 14 or later (`sw_vers -productVersion`). If it's older, stop and tell me.
2. Run the official installer and show me its output:
   curl -fsSL https://raw.githubusercontent.com/meet-gg/clearway/main/scripts/install.sh | bash
3. If that fails, build from source instead:
   - make sure the Command Line Tools are installed (`xcode-select -p`, otherwise ask me to run `xcode-select --install`)
   - git clone https://github.com/meet-gg/clearway.git /tmp/clearway && cd /tmp/clearway
   - scripts/bundle.sh
   - move build.noindex/Clearway.app to /Applications, run `xattr -cr /Applications/Clearway.app`, then open it
4. Confirm Clearway is in /Applications and running.

Don't use sudo and don't change anything else on my Mac.
```

> Chat-only assistants (the Claude or Gemini websites) can't run commands. Paste the prompt anyway and they'll walk you through the steps.

### 🛟 Troubleshooting

| You see | Fix |
|---|---|
| **"Clearway" Not Opened** / *Apple could not verify…* | Expected for a non-notarized app. Click **Done**, then **System Settings › Privacy & Security › Open Anyway**, or run `xattr -cr /Applications/Clearway.app`. |
| No **Open Anyway** button | It only appears after you try to open the app once, and for about an hour after. Open Clearway again, then go back to Privacy & Security. Or use the `xattr` command. |
| *"Clearway" is damaged and can't be opened* | Same cause, same fix: `xattr -cr /Applications/Clearway.app`. The app isn't actually damaged. |
| I clicked **Move to Bin** | Take it out of the Bin, or download it again, then follow the steps above. |
| It opened from the DMG and behaves oddly | Quit it, drag it into **Applications**, eject the DMG and open it from Applications. |
| *"You can't use this version… requires macOS 14"* | Clearway needs macOS 14 Sonoma or later. Check under **Apple menu › About This Mac**. |
| Two Clearway apps in Launchpad or Spotlight | Keep the one in **Applications** and move the other to the Bin. Running the Terminal install again also cleans this up by updating the existing copy. |
| macOS asks for permissions again after an update | Only happens once when coming from 0.1.x. From 0.2.0 on, releases keep the same signature, so permissions stay. Check **Settings › Permissions** in Clearway. |
| `curl: (22) … 404` in Terminal | The release is missing files. Please [open an issue](https://github.com/meet-gg/clearway/issues). |
| Anything else | Use the [Terminal install](#-option-1-terminal-recommended-no-warning). It fixes the common problems itself and prints the exact error if something still fails. |

### After installing

- **Setup screen (first launch):** Clearway asks for each permission **once**, step by step. Each block turns green when it's done:

  | Permission | Why | |
  |---|---|---|
  | Full Disk Access | One grant instead of a macOS pop-up for every folder and app | Recommended |
  | Notifications | Update ready, low disk space, Smart Care results | Optional |
  | Finder control | Move protected items to the Trash so Put Back works | Optional |
  | Open at login | Keep the menu bar monitor running | Optional |

  Without Full Disk Access, Clearway never opens other apps' data and automatic scans skip Desktop and Documents, so you don't get surprise prompts. Change any of these later in **Settings › Permissions**.
- **Updates:** Clearway checks for new versions by itself. When one is out, an *Update available* window shows what's new. **Update Now** replaces the app where it is and reopens it, keeping your settings and permissions. You can also use **Clearway › Check for Updates…** or **Settings › Updates**.
- **Menu bar:** press **⌥⌘S** from anywhere to open the menu bar panel.
- **Command bar:** press **⌘K** inside the app to jump to any tool.
- **Uninstall:** quit Clearway and drag it from Applications to the Bin. Optionally also delete `~/Library/Application Support/Clearway`.

---

## ✨ Features

| | Tool | What it does |
|---|---|---|
| 🏠 | **Overview** | Disk at a glance, where your space goes, shortcuts to every tool |
| ✨ | **Smart Care** | One pass over everything, one short plan. Optional weekly/monthly reminders |
| 📈 | **My Activity** | Space freed, free-space trend, recently removed items |
| 🗑️ | **Clean Up** | App caches, logs, package-manager caches (npm, Yarn, pnpm, Gradle, Cargo, Bun, pip, uv, Poetry, CocoaPods, conda, Homebrew), Xcode data, chat and meeting app caches (Slack, Discord, Teams, Zoom, WhatsApp, Spotify), Adobe, Mail and Steam caches, old `node_modules` and Python venvs, Docker and VM disks, Android emulators, leftover macOS installers, downloaded `.dmg`/`.pkg` installers, duplicate app copies, aerial wallpaper videos, GarageBand/Logic libraries of deleted apps, leftover background tasks, **Homebrew, Docker and iOS simulator cleanup using each tool's own command**, and **AI coding tool leftovers** (Cursor, VS Code, Windsurf, Antigravity, Kiro, Claude, Codex, Copilot: caches, old builds, unused plugin versions, stale chats, agent worktrees, local models, Claude's VM) |
| 🗂️ | **System Data** | What's really inside the grey "System Data" bar: Library folders, snapshots, purgeable space, swap |
| 🟩 | **Storage Map** | Treemap of your home folder, with "grew since last scan" and "unused for a year" |
| 📦 | **Uninstaller** | Remove apps **with** their leftover files, and find leftovers from apps you already deleted |
| 📄 | **Large & Old Files** | Big, forgotten files, filtered by size, type and age |
| 👯 | **Duplicates** | Byte-identical files (SHA-256). One copy is always kept |
| 🖼️ | **Similar Photos** | Near-identical shots and old screenshots (Vision). Never touches your Photos library |
| ☁️ | **Cloud Cleanup** | Make iCloud Drive, Dropbox and Google Drive files online-only to free local space |
| ⚡ | **Performance** | Live memory, CPU, temperature and uptime; login and background items; heaviest apps |
| 🛠️ | **Maintenance** | Flush DNS, reindex Spotlight, reset Quick Look, thin snapshots, free purgeable space and more, each explained first |
| ⬇️ | **Updates** | Finds newer versions using each app's update feed, the App Store and Homebrew |
| 🧩 | **Extensions** | Browser extensions (Safari, Chrome, Brave, Edge, Arc, Firefox) and system plug-ins |
| 🛡️ | **Security** | Gatekeeper, XProtect, SIP, FileVault and Firewall status, plus what starts automatically |
| 🐞 | **Malware Removal** | Known adware, suspicious startup items, unsigned downloads, configuration profiles |
| ✋ | **App Permissions** | Which apps can use camera, mic, screen, files, accessibility and more |
| 🔒 | **Privacy** | Browser history, cookies and caches, recent items, saved Wi-Fi networks |
| ✂️ | **Shredder** | Find sensitive files (statements, IDs, keys) and overwrite them before deleting |

<div align="center">
<img src="docs/assets/performance.png" width="420" alt="Performance">&nbsp;
<img src="docs/assets/malware.png" width="420" alt="Malware Removal">
</div>

---

## 🔐 Safety & privacy

- **Scanning changes nothing.** You review every item first; only items marked *Safe* are pre-ticked.
- **Needed files are never offered.** For AI tools that means settings, chats you still use, memory, extensions, sign-ins and the plugin versions your projects use. **Important data** (chat history, agent worktrees, local models, VMs, device backups, Docker disks) is labelled and needs a **second confirmation**.
- **Everything goes to the Trash.** An undo banner appears after each action, and **Settings › Recently removed** keeps a 30-day history with **Put Back**. (Shredder is the one exception, and it warns you.)
- **Protected locations are refused:** `/System`, Apple's apps, your top-level home folders, and anything you add under **Settings › Safety › Excluded folders** or mark **Never touch this**.
- **Stays on your Mac.** No account, no analytics. The Updates tool only sends app identifiers to the App Store, Homebrew's catalogue and each app's own update feed.
- **Admin tasks** use the standard macOS password prompt. Nothing runs as root in the background.

---

## 🧑‍💻 Build from source

You need macOS 14+ and the Xcode **Command Line Tools** (`xcode-select --install`). Full Xcode isn't required.

```sh
git clone https://github.com/meet-gg/clearway.git
cd clearway
scripts/bundle.sh             # builds build.noindex/Clearway.app (add --universal for Intel too)
open build.noindex/Clearway.app
```

Useful extras:

```sh
scripts/qa.sh                                     # full QA pipeline (scripts/qa.sh --quick: build + checks)
swift run ClearwayChecks                          # self-checks for every area
open build.noindex/Clearway.app --args --tool cleanUp     # open straight to a page
```

### Project layout

```
Sources/
  ClearwayCore/        scanners, safety rules, Trash & Put Back, settings (no UI)
    Storage/ Declutter/ Health/ Protection/
  Clearway/            SwiftUI app
    App/               app entry, sidebar, menu bar scene
    Design/            theme and shared components
    Features/<Area>/   one file per tool
  ClearwayChecks/      self-check runner
scripts/
  bundle.sh            build the .app (--universal for Apple silicon + Intel)
  make-dmg.sh          universal build + Clearway.dmg and Clearway.zip for releases
  install.sh           one-line installer
```

### Releasing

Bump the version in `scripts/bundle.sh` and add release notes in `docs/releases/vX.Y.Z.md`, then either:

- **Build locally:** run `scripts/make-dmg.sh`, create a release on GitHub and attach `build.noindex/Clearway.dmg` and `build.noindex/Clearway.zip` (keep these exact names; the download links and installer use them), or
- **Let CI do it:** `git tag v0.2.0 && git push origin v0.2.0`, and GitHub Actions builds, signs and publishes the release. The installed apps then offer the update by themselves.

Signing: releases use one stable self-signed identity (repository secrets `CLEARWAY_P12` and `CLEARWAY_P12_PASSWORD`), so macOS keeps Clearway's permissions across updates. Without the secrets, CI falls back to ad-hoc signing.

---

## ❓ FAQ

**Is it safe to delete caches?**
Yes. Apps rebuild them automatically; the only cost is a slightly slower first launch. Anything less certain is marked *Review* and left unticked.

**I removed something by mistake.**
Open the Trash and use **Put Back**, or go to **Settings › Recently removed**. Nothing is gone until you empty the Trash.

**How do I update?**
Clearway checks by itself and shows an *Update available* window. You can also use **Clearway › Check for Updates…**. The update replaces the app in place and keeps your settings and permissions.

**Why does macOS say it can't verify the app?**
Clearway isn't notarized by Apple yet (that needs a paid developer account). Use the [Terminal install](#-option-1-terminal-recommended-no-warning) or the one-time steps in [Download the DMG](#-option-2-download-the-dmg).

**Why do some developer tools show up as "Suspicious" in Malware Removal?**
The scan flags real warning signs, such as scripts running from hidden folders or unsigned programs. Legitimate tools sometimes do this too, so review before removing.

---

## 🤝 Contributing

Issues and pull requests are welcome. Please run `scripts/qa.sh` before opening a PR: it builds the app, runs every check, opens every page and tests the installer and in-place updates. [docs/PIPELINE.md](docs/PIPELINE.md) describes how features are researched, planned, tested and shipped.

## 📄 License

[MIT](LICENSE) © meet-gg. Clearway is provided as-is; review what's selected before cleaning.
