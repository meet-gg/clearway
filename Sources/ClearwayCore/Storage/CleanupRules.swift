import Foundation

/// Where a cleanup rule looks for things to offer.
public enum CleanupSource: Sendable, Hashable {
    /// Every direct child of this folder becomes one item.
    case children(String)
    /// These exact paths, each as one item.
    case paths([String])
    /// Resolved by custom logic in `CleanupScanner` (keyed by rule id).
    case custom
}

/// One Clean Up group, described as data so it can be inspected and tested.
public struct CleanupRule: Sendable, Identifiable, Hashable {
    public let id: String
    public let title: String
    public let detail: String
    public let symbol: String
    public let safety: Safety
    public let sources: [CleanupSource]
    /// Needs a second confirmation before removal (see `CleanGroup.critical`).
    public let critical: Bool

    public init(id: String, title: String, detail: String, symbol: String, safety: Safety, sources: [CleanupSource], critical: Bool = false) {
        self.id = id; self.title = title; self.detail = detail
        self.symbol = symbol; self.safety = safety; self.sources = sources; self.critical = critical
    }
}

/// An AI editor whose cache folders are only touched while it isn't running.
public struct AIEditor: Sendable, Hashable {
    public let name: String
    public let bundleID: String
    /// Folder name under ~/Library/Application Support.
    public let supportFolder: String
}

public enum CleanupRules {
    // MARK: Rule ids

    public static let trashID = "trash"
    public static let appCachesID = "app-caches"
    public static let logsID = "logs"
    public static let packageCachesID = "package-caches"
    public static let xcodeBuildID = "xcode-build"
    public static let xcodeKeepsID = "xcode-archives"
    public static let aiCachesID = "ai-caches"
    public static let claudeBuildsID = "claude-builds"
    public static let obsoleteExtensionsID = "obsolete-extensions"
    public static let aiSessionsID = "ai-sessions"
    public static let worktreesID = "agent-worktrees"
    public static let localModelsID = "local-models"
    public static let iosBackupsID = "ios-backups"
    public static let iosUpdatesID = "ios-updates"
    public static let homebrewID = "homebrew"
    public static let dockerPruneID = "dockerPrune"
    public static let simulatorsID = "simulators"
    public static let duplicateAppsID = "duplicateApps"
    public static let downloadedInstallersID = "downloadedInstallers"
    public static let aerialsID = "aerials"
    public static let soundLibrariesID = "soundLibraries"
    public static let brokenLaunchItemsID = "brokenLaunchItems"
    public static let chatCachesID = "chat-caches"
    public static let mediaCachesID = "media-caches"
    public static let projectDepsID = "project-deps"
    public static let vmDisksID = "vm-disks"
    public static let androidID = "android"
    public static let installersID = "macos-installers"
    public static let aiVMsID = "ai-vms"

    // MARK: The rule table

    public static let all: [CleanupRule] = [
        CleanupRule(id: trashID, title: "Trash",
                    detail: "Things you already threw away. Emptying the Trash is permanent, so check it first.",
                    symbol: "trash", safety: .review, sources: [.children("~/.Trash")]),
        CleanupRule(id: appCachesID, title: "App caches",
                    detail: "Temporary copies apps keep to load faster. They are rebuilt the next time each app needs them.",
                    symbol: "shippingbox", safety: .safe, sources: [.custom]),
        CleanupRule(id: logsID, title: "Logs and crash reports",
                    detail: "Diagnostic text apps write as they run. Useful only when troubleshooting.",
                    symbol: "doc.text", safety: .safe, sources: [.children("~/Library/Logs")]),
        CleanupRule(id: packageCachesID, title: "Package manager caches",
                    detail: "Downloaded copies of libraries from npm, Yarn, pnpm, Gradle, Cargo, Bun, pip, Go and Homebrew. Fetched again on the next install.",
                    symbol: "cube.box", safety: .safe, sources: [.paths(packageCachePaths)]),
        CleanupRule(id: chatCachesID, title: "Chat and meeting app caches",
                    detail: "Web and GPU caches from Slack, Discord, Teams, Zoom, WhatsApp and Spotify. Your messages and settings stay; the apps rebuild these.",
                    symbol: "bubble.left.and.bubble.right", safety: .safe, sources: [.custom]),
        CleanupRule(id: mediaCachesID, title: "Media and creative app caches",
                    detail: "Adobe's media cache, attachments Mail saved when you opened them, and Steam shader caches. All are recreated when needed.",
                    symbol: "photo.stack", safety: .safe, sources: [.paths(mediaCachePaths)]),
        CleanupRule(id: xcodeBuildID, title: "Xcode build data",
                    detail: "Intermediate build products and simulator caches. Xcode recreates them on the next build.",
                    symbol: "hammer", safety: .safe,
                    sources: [.children("~/Library/Developer/Xcode/DerivedData"), .paths(["~/Library/Developer/CoreSimulator/Caches"])]),
        CleanupRule(id: simulatorsID, title: "Unavailable iOS simulators",
                    detail: "Simulators for iOS versions no longer installed. They can't run anymore. Removed with Apple's own 'xcrun simctl delete unavailable'.",
                    symbol: "ipad.and.iphone", safety: .safe, sources: [.custom]),
        CleanupRule(id: homebrewID, title: "Homebrew leftovers",
                    detail: "Old versions of upgraded packages and downloads Homebrew no longer needs. Cleaned with Homebrew's own 'brew cleanup', so Homebrew stays consistent.",
                    symbol: "mug", safety: .safe, sources: [.custom]),
        CleanupRule(id: dockerPruneID, title: "Unused Docker data",
                    detail: "Stopped containers, images no container uses and build cache, removed with 'docker system prune -a'. Volumes (databases and other saved data) are never touched. Images download again when needed.",
                    symbol: "shippingbox", safety: .review, sources: [.custom]),
        CleanupRule(id: xcodeKeepsID, title: "Xcode archives and device support",
                    detail: "Archived app builds (needed to symbolicate old crash reports) and debug symbols for devices you have connected.",
                    symbol: "archivebox", safety: .review,
                    sources: [.children("~/Library/Developer/Xcode/Archives"), .children("~/Library/Developer/Xcode/iOS DeviceSupport")]),
        CleanupRule(id: aiCachesID, title: "AI coding tool caches",
                    detail: "Web caches, GPU shader caches and logs from Cursor, VS Code, Windsurf, Antigravity, Kiro, Claude, Codex and Copilot. Rebuilt on next launch. Settings, chats, extensions and sign-ins are never touched.",
                    symbol: "sparkles", safety: .safe, sources: [.custom]),
        CleanupRule(id: claudeBuildsID, title: "Old Claude Code builds",
                    detail: "Previous versions kept after auto-updates, including copies bundled with the Claude app. The version you run and the newest one are always kept.",
                    symbol: "terminal", safety: .safe, sources: [.custom]),
        CleanupRule(id: obsoleteExtensionsID, title: "Obsolete extensions and plugins",
                    detail: "Editor extensions already marked as replaced, and Claude Code plugin versions no project uses any more. Versions still in use are never offered.",
                    symbol: "puzzlepiece.extension", safety: .safe, sources: [.custom]),
        CleanupRule(id: aiSessionsID, title: "Old AI chat sessions",
                    detail: "Conversation history from Claude Code, Codex, Copilot and Antigravity that hasn't changed in a long time. Removing it means you can't resume or reread those chats.",
                    symbol: "bubble.left.and.text.bubble.right", safety: .review, sources: [.custom], critical: true),
        CleanupRule(id: worktreesID, title: "Agent worktrees",
                    detail: "Extra checkouts coding agents created for parallel work. Check for uncommitted changes before removing.",
                    symbol: "arrow.triangle.branch", safety: .review, sources: [.custom], critical: true),
        CleanupRule(id: aiVMsID, title: "AI app virtual machines",
                    detail: "The Linux virtual machine Claude uses for agent mode. Removing it frees space, but Claude downloads it again (about 10 GB) and anything saved inside it is lost.",
                    symbol: "server.rack", safety: .review, sources: [.custom], critical: true),
        CleanupRule(id: localModelsID, title: "Local AI models",
                    detail: "Model weights downloaded for Ollama, LM Studio and Hugging Face. Large, but you will have to download them again to use them.",
                    symbol: "cpu", safety: .review, sources: [.custom], critical: true),
        CleanupRule(id: projectDepsID, title: "Old project dependencies",
                    detail: "node_modules and Python virtual environments in projects you haven't touched for 3 months. Reinstall with npm install or pip install when you return.",
                    symbol: "folder.badge.gearshape", safety: .review, sources: [.custom]),
        CleanupRule(id: vmDisksID, title: "Docker and virtual machine disks",
                    detail: "Disk images for Docker, OrbStack, Colima and UTM. Removing one deletes every container, image and volume inside it; prefer 'docker system prune' to trim Docker.",
                    symbol: "shippingbox.circle", safety: .review, sources: [.custom], critical: true),
        CleanupRule(id: androidID, title: "Android emulators and system images",
                    detail: "Emulators (AVDs) and the system images they boot from. Recreate them in Android Studio's Device Manager if needed.",
                    symbol: "smartphone", safety: .review, sources: [.custom]),
        CleanupRule(id: installersID, title: "macOS installers",
                    detail: "'Install macOS' apps left in Applications after an upgrade. Keep one only if you make bootable installers.",
                    symbol: "externaldrive.badge.plus", safety: .review, sources: [.custom]),
        CleanupRule(id: duplicateAppsID, title: "Duplicate app copies",
                    detail: "The same app saved more than once, for example an old copy in Downloads next to the one in Applications. The copy in Applications (or the newest version) is always kept.",
                    symbol: "square.on.square.dashed", safety: .review, sources: [.custom]),
        CleanupRule(id: downloadedInstallersID, title: "Downloaded installers",
                    detail: "Disk images (.dmg) and packages (.pkg) in Downloads. Once an app is installed, its installer is no longer needed.",
                    symbol: "arrow.down.app", safety: .review, sources: [.custom]),
        CleanupRule(id: aerialsID, title: "Aerial wallpaper videos",
                    detail: "Videos macOS downloaded for aerial wallpapers and screen savers. It never removes them on its own. Only offered when no aerial is in use, so they won't download again.",
                    symbol: "mountain.2", safety: .safe, sources: [.custom]),
        CleanupRule(id: soundLibrariesID, title: "GarageBand and Logic sound libraries",
                    detail: "Instruments and loops downloaded for GarageBand, Logic Pro or MainStage, left behind after those apps were deleted. Only offered when none of them is installed. Your own songs are never touched.",
                    symbol: "pianokeys", safety: .review, sources: [.custom]),
        CleanupRule(id: brokenLaunchItemsID, title: "Leftover background tasks",
                    detail: "Launch agents and daemons from apps you've deleted. They try to start a program that no longer exists, which can leave stale entries in Login Items.",
                    symbol: "bolt.slash", safety: .review, sources: [.custom]),
        CleanupRule(id: iosBackupsID, title: "iPhone and iPad backups",
                    detail: "Local device backups made by Finder. Keep any you might need to restore a device.",
                    symbol: "iphone", safety: .review, sources: [.custom], critical: true),
        CleanupRule(id: iosUpdatesID, title: "Old iOS update files",
                    detail: "Firmware Finder downloaded to update an iPhone or iPad. The update is already installed.",
                    symbol: "arrow.down.circle", safety: .safe, sources: [.custom]),
    ]

    public static func rule(_ id: String) -> CleanupRule? { all.first { $0.id == id } }

    // MARK: Package managers

    public static let packageCachePaths: [String] = [
        "~/.npm/_cacache",
        "~/Library/Caches/Yarn",
        "~/Library/pnpm/store",
        "~/.gradle/caches",
        "~/.cargo/registry/cache",
        "~/.bun/install/cache",
        "~/Library/Caches/pip",
        "~/go/pkg/mod/cache",
        "~/Library/Caches/Homebrew",
        "~/.cache/uv",
        "~/Library/Caches/pypoetry",
        "~/.cache/pre-commit",
        "~/Library/Caches/CocoaPods",
        "~/.conda/pkgs",
    ]

    // MARK: Chat, media and creative apps

    public struct AppCache: Sendable, Hashable {
        public let name: String
        public let bundleIDs: [String]
        public let paths: [String]
    }

    static func electronCaches(_ folder: String) -> [String] {
        ["Cache", "Code Cache", "GPUCache", "DawnWebGPUCache", "Service Worker/CacheStorage", "Service Worker/ScriptCache"]
            .map { "~/Library/Application Support/\(folder)/\($0)" }
    }

    public static let chatApps: [AppCache] = [
        AppCache(name: "Slack", bundleIDs: ["com.tinyspeck.slackmacgap"],
                 paths: electronCaches("Slack") + electronCaches("Slack/Partitions")),
        AppCache(name: "Discord", bundleIDs: ["com.hnc.Discord"], paths: electronCaches("discord")),
        AppCache(name: "Teams", bundleIDs: ["com.microsoft.teams2", "com.microsoft.teams"],
                 paths: ["~/Library/Containers/com.microsoft.teams2/Data/Library/Caches"] + electronCaches("Microsoft/Teams")),
        AppCache(name: "Zoom", bundleIDs: ["us.zoom.xos"], paths: ["~/Library/Application Support/zoom.us/AutoUpdater"]),
        AppCache(name: "WhatsApp", bundleIDs: ["net.whatsapp.WhatsApp", "desktop.WhatsApp"],
                 paths: ["~/Library/Containers/net.whatsapp.WhatsApp/Data/Library/Caches"]),
        AppCache(name: "Spotify", bundleIDs: ["com.spotify.client"],
                 paths: ["~/Library/Application Support/Spotify/PersistentCache/Storage"]),
    ]

    public static let mediaCachePaths: [String] = [
        "~/Library/Application Support/Adobe/Common/Media Cache Files",
        "~/Library/Application Support/Adobe/Common/Media Cache",
        "~/Library/Application Support/Adobe/Common/Peak Files",
        "~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads",
        "~/Library/Application Support/Steam/steamapps/shadercache",
        "~/Library/Application Support/Steam/steamapps/temp",
    ]

    // MARK: Project dependencies

    /// Folder names that hold reinstallable dependencies.
    public static func isDependencyFolder(_ name: String, contains: (String) -> Bool) -> Bool {
        if name == "node_modules" { return true }
        if name == ".venv" || name == "venv" || name == "env" { return contains("pyvenv.cfg") }
        return false
    }

    /// A project counts as idle when nothing at its top level changed for `days`.
    public static func isIdleProject(lastChange: Date?, days: Int = 90, now: Date = Date()) -> Bool {
        guard let lastChange else { return false }
        return now.timeIntervalSince(lastChange) > Double(days) * 86400
    }

    // MARK: Virtual machines

    public struct VMDisk: Sendable, Hashable {
        public let name: String
        public let path: String
        public let bundleIDs: [String]
    }

    public static let vmDisks: [VMDisk] = [
        VMDisk(name: "Docker Desktop", path: "~/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", bundleIDs: ["com.docker.docker"]),
        VMDisk(name: "OrbStack", path: "~/.orbstack/data", bundleIDs: ["dev.kdrag0n.MacVirt"]),
        VMDisk(name: "Colima", path: "~/.colima/_lima", bundleIDs: []),
        VMDisk(name: "UTM", path: "~/Library/Containers/com.utmapp.UTM/Data/Documents", bundleIDs: ["com.utmapp.UTM"]),
    ]

    /// "Install macOS Sequoia.app" and friends.
    public static func isMacOSInstaller(_ name: String) -> Bool {
        name.hasPrefix("Install macOS") && name.hasSuffix(".app")
    }

    // MARK: App caches

    /// Cache folders macOS relies on for sync, sign-in and search. Never offered.
    static let criticalCaches: Set<String> = [
        "cloudkit", "com.apple.bird", "com.apple.akd", "com.apple.containermanagerd",
        "com.apple.nsurlsessiond", "com.apple.ap.adprivacyd", "com.apple.appleaccountd",
        "com.apple.amsaccountsd", "com.apple.cache_delete", "com.apple.homekit", "com.apple.homed",
        "familycircle", "familycircled", "com.apple.icloud.fmfd", "com.apple.findmy",
        "com.apple.security", "com.apple.trustd", "com.apple.keychain",
    ]

    /// Caches covered by another group, so they aren't counted twice.
    static let cachesOwnedElsewhere: Set<String> = ["homebrew", "yarn", "pip"]

    /// True if a child of ~/Library/Caches may be offered in "App caches".
    public static func isCleanableCache(name: String) -> Bool {
        let n = name.lowercased()
        if n.hasPrefix(".") { return false }
        if criticalCaches.contains(n) || cachesOwnedElsewhere.contains(n) { return false }
        if n.contains("spotlight") || n.contains("cloudkit") || n.contains("metadata") { return false }
        if n.hasPrefix("com.apple.") && (n.contains("security") || n.contains("keychain") || n.contains("accounts")) { return false }
        return true
    }

    // MARK: AI tools

    public static let aiEditors: [AIEditor] = [
        AIEditor(name: "Cursor", bundleID: "com.todesktop.230313mzl4w4u92", supportFolder: "Cursor"),
        AIEditor(name: "VS Code", bundleID: "com.microsoft.VSCode", supportFolder: "Code"),
        AIEditor(name: "Windsurf", bundleID: "com.exafunction.windsurf", supportFolder: "Windsurf"),
        AIEditor(name: "Claude", bundleID: "com.anthropic.claudefordesktop", supportFolder: "Claude"),
        AIEditor(name: "Antigravity", bundleID: "com.google.antigravity", supportFolder: "Antigravity"),
        AIEditor(name: "Antigravity IDE", bundleID: "com.google.antigravity-ide", supportFolder: "Antigravity IDE"),
        AIEditor(name: "Kiro", bundleID: "dev.kiro.desktop", supportFolder: "Kiro"),
        AIEditor(name: "Trae", bundleID: "com.trae.app", supportFolder: "Trae"),
    ]

    /// Cache sub-folders inside an Electron web partition (Partitions/<name>/…). Storage, cookies and
    /// IndexedDB stay, so sign-ins and app data are kept.
    public static let partitionCacheSubfolders = ["Cache", "Code Cache", "GPUCache", "DawnWebGPUCache", "DawnGraphiteCache",
                                                  "GraphiteDawnCache", "Service Worker/CacheStorage", "Service Worker/ScriptCache"]

    /// Browser profiles agents drive (caches only), tied to the app that uses them.
    public static let agentBrowserProfiles: [(app: String, bundleID: String, profile: String)] = [
        ("Antigravity", "com.google.antigravity", "~/.gemini/antigravity-browser-profile/Default"),
    ]

    /// Folders in an AI tool's data that must never be offered, whatever they're called
    /// (settings, chats, memory, extensions, sign-ins, web storage).
    public static let aiNeverTouch: [String] = [
        "User", "workspaceStorage", "globalStorage", "WebStorage", "Local Storage", "IndexedDB", "Cookies",
        "brain", "plugin_bin", "bin", "config", "skills", "settings.json", "claude_desktop_config.json",
    ]

    /// Sub-folders of an Electron editor's support folder that are pure caches or logs.
    public static let editorCacheSubfolders = ["Cache", "Code Cache", "GPUCache", "DawnWebGPUCache", "DawnGraphiteCache", "GraphiteDawnCache",
                                               "GPUPersistentCache", "CachedData", "CachedExtensionVSIXs", "logs"]

    public static func editorCachePaths(_ editor: AIEditor) -> [String] {
        editorCacheSubfolders.map { "~/Library/Application Support/\(editor.supportFolder)/\($0)" }
    }

    /// Caches and logs written by command-line agents.
    public static let cliCachePaths = ["~/.claude/cache", "~/.claude/debug", "~/.codex/cache", "~/.codex/log", "~/.copilot/logs",
                                       "~/.gemini/antigravity/cache", "~/.gemini/logs"]
    /// Safety net: true if any of the last few path components is a protected AI-tool folder.
    public static func touchesProtectedAIData(_ url: URL) -> Bool {
        let tail = url.standardizedFileURL.pathComponents.suffix(4)
        return tail.contains { aiNeverTouch.contains($0) }
    }

    /// Codex's scratch folder: only offered while Codex (app or CLI) isn't running.
    public static let codexTempPath = "~/.codex/.tmp"

    /// Version folders to remove: everything except the newest (by version order) and any in `keep`.
    public static func oldVersionFolders(_ names: [String], keep: Set<String> = []) -> [String] {
        let versions = names.filter { Versions.isComparable($0) }
        guard versions.count > 1 else { return [] }
        let newest = versions.max { Versions.compare($0, $1) == .orderedAscending }
        return versions.filter { $0 != newest && !keep.contains($0) }
    }

    /// Install paths Claude Code plugins currently use (from installed_plugins.json, all scopes and projects).
    public static func pluginPathsInUse(json: Data) -> Set<String> {
        guard let j = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let plugins = j["plugins"] as? [String: Any] else { return [] }
        var paths = Set<String>()
        for (_, v) in plugins {
            for entry in (v as? [[String: Any]]) ?? [] {
                if let p = entry["installPath"] as? String { paths.insert(URL(fileURLWithPath: p).standardizedFileURL.path) }
            }
        }
        return paths
    }

    public static let extensionFolders = ["~/.vscode/extensions", "~/.cursor/extensions", "~/.windsurf/extensions"]

    /// Folders searched (to depth 4) for `<repo>/.claude/worktrees`.
    public static let worktreeSearchRoots = ["~/Desktop", "~/Documents", "~/Developer", "~/Projects", "~/code"]
    public static let worktreeSearchDepth = 4
    /// Folders never descended into while looking for worktrees.
    public static let worktreeSkipNames: Set<String> = ["node_modules", ".git", ".build", ".venv", "venv", "Pods", "DerivedData", "build", "dist", "target", ".next", "Library"]

    // MARK: Pure decisions (tested by StorageChecks)

    /// Given the names in ~/.local/share/claude/versions and the version the `claude`
    /// launcher points to, returns the names that may be removed. Keeps the active
    /// version and the newest one (by numeric version order).
    public static func claudeBuildsToRemove(versions: [String], active: String?) -> [String] {
        guard versions.count > 1 else { return [] }
        let sorted = versions.sorted { $0.compare($1, options: .numeric) == .orderedAscending }
        var keep: Set<String> = []
        if let newest = sorted.last { keep.insert(newest) }
        if let active { keep.insert(active) }
        return sorted.filter { !keep.contains($0) }
    }

    /// Parses an editor's `extensions/.obsolete` JSON (`{"folder-name": true}`) and returns
    /// the folder names marked obsolete.
    public static func obsoleteExtensionNames(json: Data) -> [String] {
        guard let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return [] }
        return obj.compactMap { key, value in
            let marked = (value as? Bool) ?? ((value as? NSNumber)?.boolValue ?? false)
            guard marked, !key.isEmpty, !key.contains("/"), key != "..", key != "." else { return nil }
            return key
        }.sorted()
    }

    /// A chat session counts as old when it hasn't been modified for `days` days.
    public static func isStaleSession(modified: Date?, days: Int, now: Date = Date()) -> Bool {
        guard let modified else { return false }
        return now.timeIntervalSince(modified) >= Double(max(1, days)) * 86400
    }

    /// Worktrees touched in the last day are probably still in use.
    public static func isWorktreeRecent(modified: Date?, now: Date = Date()) -> Bool {
        guard let modified else { return true }
        return now.timeIntervalSince(modified) < 86400
    }

    /// Counts the changed entries in `git status --porcelain` output.
    public static func uncommittedCount(porcelain: String) -> Int {
        porcelain.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    /// True for "iPhone Software Updates", "iPad Software Updates", "iPod Software Updates".
    public static func isIOSUpdateFolder(_ name: String) -> Bool {
        name.hasPrefix("iP") && name.hasSuffix("Software Updates")
    }

    /// Ollama's model folder, honouring `OLLAMA_MODELS`.
    public static func ollamaModelsPath(env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let v = env["OLLAMA_MODELS"], !v.isEmpty { return v }
        return "~/.ollama/models"
    }

    /// Hugging Face hub folder, honouring `HF_HOME`.
    public static func huggingFaceHubPath(env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let v = env["HF_HOME"], !v.isEmpty { return (v as NSString).appendingPathComponent("hub") }
        return "~/.cache/huggingface/hub"
    }
}
