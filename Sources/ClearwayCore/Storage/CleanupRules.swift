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

    public init(id: String, title: String, detail: String, symbol: String, safety: Safety, sources: [CleanupSource]) {
        self.id = id; self.title = title; self.detail = detail
        self.symbol = symbol; self.safety = safety; self.sources = sources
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
        CleanupRule(id: xcodeBuildID, title: "Xcode build data",
                    detail: "Intermediate build products and simulator caches. Xcode recreates them on the next build.",
                    symbol: "hammer", safety: .safe,
                    sources: [.children("~/Library/Developer/Xcode/DerivedData"), .paths(["~/Library/Developer/CoreSimulator/Caches"])]),
        CleanupRule(id: xcodeKeepsID, title: "Xcode archives and device support",
                    detail: "Archived app builds (needed to symbolicate old crash reports) and debug symbols for devices you have connected.",
                    symbol: "archivebox", safety: .review,
                    sources: [.children("~/Library/Developer/Xcode/Archives"), .children("~/Library/Developer/Xcode/iOS DeviceSupport")]),
        CleanupRule(id: aiCachesID, title: "AI coding tool caches",
                    detail: "Web caches, GPU shader caches and logs from Cursor, VS Code, Windsurf, Claude, Codex and Copilot. Rebuilt on next launch.",
                    symbol: "sparkles", safety: .safe, sources: [.custom]),
        CleanupRule(id: claudeBuildsID, title: "Old Claude Code builds",
                    detail: "Previous versions kept after auto-updates. The version you run and the newest one are always kept.",
                    symbol: "terminal", safety: .safe, sources: [.custom]),
        CleanupRule(id: obsoleteExtensionsID, title: "Obsolete editor extensions",
                    detail: "Extension folders your editor has already marked as replaced or uninstalled but never removed.",
                    symbol: "puzzlepiece.extension", safety: .safe, sources: [.custom]),
        CleanupRule(id: aiSessionsID, title: "Old AI chat sessions",
                    detail: "Conversation transcripts from Claude Code, Codex and Copilot that haven't changed in a long time. Removing them ends the ability to resume those chats.",
                    symbol: "bubble.left.and.text.bubble.right", safety: .review, sources: [.custom]),
        CleanupRule(id: worktreesID, title: "Agent worktrees",
                    detail: "Extra checkouts coding agents created for parallel work. Check for uncommitted changes before removing.",
                    symbol: "arrow.triangle.branch", safety: .review, sources: [.custom]),
        CleanupRule(id: localModelsID, title: "Local AI models",
                    detail: "Model weights downloaded for Ollama, LM Studio and Hugging Face. Large, but you will have to download them again to use them.",
                    symbol: "cpu", safety: .review, sources: [.custom]),
        CleanupRule(id: iosBackupsID, title: "iPhone and iPad backups",
                    detail: "Local device backups made by Finder. Keep any you might need to restore a device.",
                    symbol: "iphone", safety: .review, sources: [.custom]),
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
    ]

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
    ]

    /// Sub-folders of an Electron editor's support folder that are pure caches or logs.
    public static let editorCacheSubfolders = ["Cache", "Code Cache", "GPUCache", "DawnWebGPUCache", "CachedData", "CachedExtensionVSIXs", "logs"]

    public static func editorCachePaths(_ editor: AIEditor) -> [String] {
        editorCacheSubfolders.map { "~/Library/Application Support/\(editor.supportFolder)/\($0)" }
    }

    /// Caches and logs written by command-line agents.
    public static let cliCachePaths = ["~/.claude/cache", "~/.claude/debug", "~/.codex/cache", "~/.codex/log", "~/.copilot/logs"]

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
