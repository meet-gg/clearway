import Foundation

/// Result of a Clean Up scan: groups plus optional per-item notes
/// (e.g. "3 uncommitted changes" for a worktree).
public struct CleanupScanResult: Sendable {
    public var groups: [CleanGroup]
    public var notes: [URL: String]
    public init(groups: [CleanGroup] = [], notes: [URL: String] = [:]) {
        self.groups = groups; self.notes = notes
    }
}

/// Resolves `CleanupRules` against the file system. Read-only; never removes anything.
public enum CleanupScanner {
    public static func scan(sessionAgeDays: Int, now: Date = Date()) async -> CleanupScanResult {
        await withTaskGroup(of: (Int, CleanGroup, [URL: String])?.self) { group in
            for (i, rule) in CleanupRules.all.enumerated() {
                group.addTask {
                    let (g, notes) = await scanOne(rule, sessionAgeDays: sessionAgeDays, now: now)
                    return (i, g, notes)
                }
            }
            var collected: [(Int, CleanGroup)] = []
            var notes: [URL: String] = [:]
            for await r in group {
                guard let r else { continue }
                // Hide empty groups unless they carry an explanation (e.g. skipped while running).
                if r.1.isEmpty && r.1.note == nil { continue }
                collected.append((r.0, r.1))
                notes.merge(r.2) { a, _ in a }
            }
            return CleanupScanResult(groups: collected.sorted { $0.0 < $1.0 }.map(\.1), notes: notes)
        }
    }

    static func scanOne(_ rule: CleanupRule, sessionAgeDays: Int, now: Date) async -> (CleanGroup, [URL: String]) {
        var command: ToolCommand?
        let (files, note, notes): ([FoundFile], String?, [URL: String])
        switch rule.id {
        case CleanupRules.homebrewID, CleanupRules.dockerPruneID, CleanupRules.simulatorsID:
            let r = rule.id == CleanupRules.homebrewID ? await ToolCleanups.homebrew()
                : rule.id == CleanupRules.dockerPruneID ? await ToolCleanups.docker() : await ToolCleanups.simulators()
            (files, note, notes, command) = (r.0, r.1, r.2, r.3)
        default:
            (files, note, notes) = await resolve(rule, sessionAgeDays: sessionAgeDays, now: now)
        }
        var g = CleanGroup(id: rule.id, title: rule.title, detail: rule.detail, symbol: rule.symbol,
                           safety: rule.safety, files: files, note: note)
        g.critical = rule.critical
        g.command = files.isEmpty ? nil : command
        return (g, notes)
    }

    /// Seconds each rule takes on its own (for the QA performance budget).
    public static func timings(sessionAgeDays: Int) async -> [(rule: String, seconds: Double)] {
        var out: [(String, Double)] = []
        for rule in CleanupRules.all {
            let t = Date()
            _ = await scanOne(rule, sessionAgeDays: sessionAgeDays, now: Date())
            out.append((rule.title, Date().timeIntervalSince(t)))
        }
        return out
    }

    // MARK: - Rule resolution

    static func resolve(_ rule: CleanupRule, sessionAgeDays: Int, now: Date) async -> ([FoundFile], String?, [URL: String]) {
        switch rule.id {
        case CleanupRules.appCachesID:
            let urls = children(of: FileSizer.url("~/Library/Caches")).filter { CleanupRules.isCleanableCache(name: $0.lastPathComponent) }
            return (await FileSizer.found(urls), nil, [:])
        case CleanupRules.trashID:
            let dir = FileSizer.url("~/.Trash")
            guard Access.mayRead(dir), (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) != nil else {
                return ([], "Clearway needs Full Disk Access to look inside the Trash.", [:])
            }
            return (await FileSizer.found(children(of: dir)), nil, [:])
        case CleanupRules.aiCachesID: return await aiCaches()
        case CleanupRules.claudeBuildsID: return (await claudeBuilds(), nil, [:])
        case CleanupRules.obsoleteExtensionsID: return (await obsoleteExtensions(), nil, [:])
        case CleanupRules.aiSessionsID: return (await sessions(days: sessionAgeDays, now: now), nil, [:])
        case CleanupRules.worktreesID: return await worktrees(now: now)
        case CleanupRules.localModelsID: return await localModels()
        case CleanupRules.iosBackupsID: return await iosBackups()
        case CleanupRules.chatCachesID: return await chatCaches()
        case CleanupRules.aiVMsID:
            let vm = FileSizer.url("~/Library/Application Support/Claude/vm_bundles/claudevm.bundle")
            guard FileSizer.exists(vm) else { return ([], nil, [:]) }
            if Apps.isRunning("com.anthropic.claudefordesktop") { return ([], "Hidden while Claude is open. Quit Claude to include its virtual machine.", [:]) }
            return (await FileSizer.found([vm]), nil, [vm: "Claude agent mode"])
        case CleanupRules.projectDepsID: return await projectDependencies(now: now)
        case CleanupRules.duplicateAppsID: return await ToolCleanups.duplicateApps()
        case CleanupRules.aerialsID: return await SystemLeftovers.aerials()
        case CleanupRules.soundLibrariesID: return await SystemLeftovers.soundLibraries()
        case CleanupRules.brokenLaunchItemsID: return await SystemLeftovers.brokenLaunchItems()
        case CleanupRules.downloadedInstallersID: return await ToolCleanups.downloadedInstallers(now: now)
        case CleanupRules.vmDisksID: return await vmDisks()
        case CleanupRules.androidID:
            let urls = children(of: FileSizer.url("~/.android/avd")).filter { $0.pathExtension == "avd" }
                + children(of: FileSizer.url("~/Library/Android/sdk/system-images"))
            return (await FileSizer.found(urls), Apps.isRunning("com.google.android.studio") ? "Quit Android Studio and any running emulator before removing these." : nil, [:])
        case CleanupRules.installersID:
            let urls = children(of: URL(fileURLWithPath: "/Applications")).filter { CleanupRules.isMacOSInstaller($0.lastPathComponent) }
            return (await FileSizer.found(urls), nil, [:])
        case CleanupRules.iosUpdatesID:
            let urls = children(of: FileSizer.url("~/Library/iTunes")).filter { CleanupRules.isIOSUpdateFolder($0.lastPathComponent) }
            return (await FileSizer.found(urls), nil, [:])
        default:
            var urls: [URL] = []
            for s in rule.sources {
                switch s {
                case .children(let p): urls += children(of: FileSizer.url(p))
                case .paths(let ps): urls += ps.map { FileSizer.url($0) }
                case .custom: break
                }
            }
            return (await FileSizer.found(urls), nil, [:])
        }
    }

    /// Direct children of a folder (hidden included, `.DS_Store` skipped). Empty if unreadable.
    static func children(of url: URL) -> [URL] {
        guard Access.mayRead(url) else { return [] }
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [])) ?? []
        return items.filter { $0.lastPathComponent != ".DS_Store" && $0.lastPathComponent != ".localized" }
    }

    static func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    // MARK: AI caches

    static func aiCaches() async -> ([FoundFile], String?, [URL: String]) {
        var urls: [URL] = CleanupRules.cliCachePaths.map { FileSizer.url($0) }
        var skipped: [String] = []
        for editor in CleanupRules.aiEditors {
            let paths = CleanupRules.editorCachePaths(editor).map { FileSizer.url($0) }
            let present = paths.contains { FileSizer.exists($0) }
            let partitions = children(of: FileSizer.url("~/Library/Application Support/\(editor.supportFolder)/Partitions"))
                .flatMap { p in CleanupRules.partitionCacheSubfolders.map { p.appendingPathComponent($0) } }
                .filter { FileSizer.exists($0) }
            if (present || !partitions.isEmpty), Apps.isRunning(editor.bundleID) {
                skipped.append(editor.name)
            } else {
                urls += paths + partitions
            }
        }
        for b in CleanupRules.agentBrowserProfiles {
            let caches = CleanupRules.partitionCacheSubfolders.map { FileSizer.url(b.profile).appendingPathComponent($0) }.filter { FileSizer.exists($0) }
            guard !caches.isEmpty else { continue }
            if Apps.isRunning(b.bundleID) { if !skipped.contains(b.app) { skipped.append(b.app) } } else { urls += caches }
        }
        let codexTmp = FileSizer.url(CleanupRules.codexTempPath)
        if FileSizer.exists(codexTmp) {
            let codexRunning = Apps.isRunning("com.openai.codex") || Shell.run("/usr/bin/pgrep", ["-x", "codex"], timeout: 3).status == 0
            if codexRunning { skipped.append("Codex") } else { urls.append(codexTmp) }
        }
        urls.removeAll(where: CleanupRules.touchesProtectedAIData)
        let note = skipped.isEmpty ? nil : "Skipped while \(listJoin(skipped)) \(skipped.count == 1 ? "is" : "are") open. Quit to include \(skipped.count == 1 ? "it" : "them")."
        return (await FileSizer.found(urls), note, [:])
    }

    // MARK: Chat apps

    static func chatCaches() async -> ([FoundFile], String?, [URL: String]) {
        var urls: [URL] = []
        var skipped: [String] = []
        for app in CleanupRules.chatApps {
            let paths = app.paths.map { FileSizer.url($0) }.filter { FileSizer.exists($0) }
            guard !paths.isEmpty else { continue }
            if app.bundleIDs.contains(where: Apps.isRunning) { skipped.append(app.name) } else { urls += paths }
        }
        let note = skipped.isEmpty ? nil : "Skipped while \(listJoin(skipped)) \(skipped.count == 1 ? "is" : "are") open. Quit to include \(skipped.count == 1 ? "it" : "them")."
        return (await FileSizer.found(urls), note, [:])
    }

    // MARK: Project dependencies

    static func projectDependencies(now: Date) async -> ([FoundFile], String?, [URL: String]) {
        let fm = FileManager.default
        var found: [URL] = []
        var notes: [URL: String] = [:]
        var skip = CleanupRules.worktreeSkipNames
        skip.subtract(["node_modules", ".venv", "venv"])

        func lastChange(ofProject dir: URL, excluding dep: String) -> Date? {
            let kids = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [])) ?? []
            return kids.filter { $0.lastPathComponent != dep && $0.lastPathComponent != ".DS_Store" }
                .compactMap { modified($0) }.max()
        }

        func walk(_ dir: URL, depth: Int) {
            guard depth <= 5, found.count < 500, Access.mayRead(dir) else { return }
            let kids = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [])) ?? []
            for k in kids {
                let v = try? k.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard v?.isDirectory == true, v?.isSymbolicLink != true else { continue }
                let name = k.lastPathComponent
                if CleanupRules.isDependencyFolder(name, contains: { fm.fileExists(atPath: k.appendingPathComponent($0).path) }) {
                    let changed = lastChange(ofProject: dir, excluding: name)
                    if CleanupRules.isIdleProject(lastChange: changed, now: now) {
                        found.append(k)
                        let months = Int(now.timeIntervalSince(changed!) / (30 * 86400))
                        notes[k] = "\(dir.lastPathComponent) untouched for \(months) months"
                    }
                    continue
                }
                if name.hasPrefix(".") || skip.contains(name) || name.hasSuffix(".app") { continue }
                walk(k, depth: depth + 1)
            }
        }
        for root in CleanupRules.worktreeSearchRoots { walk(FileSizer.url(root), depth: 0) }
        return (await FileSizer.found(found), personalFoldersNote(), notes)
    }

    // MARK: Virtual machine disks

    static func vmDisks() async -> ([FoundFile], String?, [URL: String]) {
        var urls: [URL] = []
        var notes: [URL: String] = [:]
        var running: [String] = []
        var needsAccess: [String] = []
        for vm in CleanupRules.vmDisks {
            let u = FileSizer.url(vm.path)
            if !Access.mayRead(u) {
                // Only the app's own folder is checked (allowed); its contents need Full Disk Access.
                if vm.bundleIDs.contains(where: { Apps.isInstalled($0) }) { needsAccess.append(vm.name) }
                continue
            }
            guard FileSizer.exists(u) else { continue }
            if vm.bundleIDs.contains(where: Apps.isRunning) { running.append(vm.name); continue }
            urls.append(u)
            notes[u] = vm.name
        }
        var note = running.isEmpty ? nil : "\(listJoin(running)) \(running.count == 1 ? "is" : "are") running, so \(running.count == 1 ? "its disk is" : "their disks are") hidden. To trim Docker safely, run 'docker system prune' in Terminal."
        if note == nil, !needsAccess.isEmpty { note = "Clearway needs Full Disk Access to measure \(listJoin(needsAccess))." }
        // Sizes come from allocated blocks, so sparse disks like Docker.raw show their real size, not the 1 TB Finder shows.
        return (await FileSizer.found(urls), note, notes)
    }

    /// Shown when automatic scans skipped Desktop/Documents to avoid macOS permission pop-ups.
    static func personalFoldersNote(forDownloads: Bool) -> String? {
        let dirs = ["~/Downloads", "~/Desktop"].map { FileSizer.url($0) }
        let skipped = dirs.contains { !Access.mayRead($0) && FileManager.default.fileExists(atPath: $0.path) }
        return skipped ? "Downloads and Desktop are included once Clearway has Full Disk Access." : nil
    }

    static func personalFoldersNote() -> String? {
        let skipped = CleanupRules.worktreeSearchRoots.contains { !Access.mayRead(FileSizer.url($0)) && FileManager.default.fileExists(atPath: FileSizer.url($0).path) }
        return skipped ? "Projects in Desktop and Documents are included once Clearway has Full Disk Access." : nil
    }

    static func listJoin(_ items: [String]) -> String {
        if items.count <= 1 { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items.last!
    }

    // MARK: Claude Code builds

    static func claudeBuilds() async -> [FoundFile] {
        let dir = FileSizer.url("~/.local/share/claude/versions")
        let names = children(of: dir).map(\.lastPathComponent)
        var active: String?
        if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: FileSizer.url("~/.local/bin/claude").path) {
            let resolved = URL(fileURLWithPath: target, relativeTo: FileSizer.url("~/.local/bin")).standardizedFileURL
            if resolved.deletingLastPathComponent().standardizedFileURL.path == dir.standardizedFileURL.path {
                active = resolved.lastPathComponent
            }
        }
        // If we can't tell which version runs, keep everything rather than guess.
        guard active != nil || names.count <= 1 else { return [] }
        var urls = CleanupRules.claudeBuildsToRemove(versions: names, active: active).map { dir.appendingPathComponent($0) }
        // Copies of Claude Code bundled with the Claude app: keep the newest of each.
        for sub in ["claude-code", "claude-code-vm"] {
            let d = FileSizer.url("~/Library/Application Support/Claude/\(sub)")
            urls += CleanupRules.oldVersionFolders(children(of: d).map(\.lastPathComponent)).map { d.appendingPathComponent($0) }
        }
        return await FileSizer.found(urls)
    }

    // MARK: Obsolete extensions

    static func obsoleteExtensions() async -> [FoundFile] {
        var urls: [URL] = []
        for folder in CleanupRules.extensionFolders {
            let dir = FileSizer.url(folder)
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(".obsolete")) else { continue }
            urls += CleanupRules.obsoleteExtensionNames(json: data).map { dir.appendingPathComponent($0) }
        }
        // Claude Code plugin versions that no scope or project references any more.
        if let manifest = try? Data(contentsOf: FileSizer.url("~/.claude/plugins/installed_plugins.json")) {
            let inUse = CleanupRules.pluginPathsInUse(json: manifest)
            if !inUse.isEmpty {
                for market in children(of: FileSizer.url("~/.claude/plugins/cache")) {
                    for plugin in children(of: market) {
                        let versions = children(of: plugin).filter { Versions.isComparable($0.lastPathComponent) }
                        guard versions.count > 1 else { continue }
                        urls += versions.filter { !inUse.contains($0.standardizedFileURL.path) }
                    }
                }
            }
        }
        return await FileSizer.found(urls)
    }

    // MARK: Sessions

    static func sessions(days: Int, now: Date) async -> [FoundFile] {
        var candidates: [URL] = []
        for project in children(of: FileSizer.url("~/.claude/projects")) {
            candidates += children(of: project).filter { $0.pathExtension == "jsonl" }
        }
        candidates += allFiles(under: FileSizer.url("~/.codex/sessions"))
        candidates += children(of: FileSizer.url("~/.codex/archived_sessions"))
        candidates += children(of: FileSizer.url("~/.copilot/session-state"))
        candidates += children(of: FileSizer.url("~/.gemini/antigravity/conversations")).filter { $0.pathExtension == "db" || $0.pathExtension == "pb" }
        let stale = candidates.filter { CleanupRules.isStaleSession(modified: modified($0), days: days, now: now) }
        return await FileSizer.found(stale)
    }

    static func allFiles(under url: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        var out: [URL] = []
        for case let u as URL in e where (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            out.append(u)
        }
        return out
    }

    // MARK: Worktrees

    static func worktrees(now: Date) async -> ([FoundFile], String?, [URL: String]) {
        var dirs = children(of: FileSizer.url("~/.codex/worktrees"))
        for root in CleanupRules.worktreeSearchRoots where Access.mayRead(FileSizer.url(root)) {
            for repo in findClaudeWorktreeParents(in: FileSizer.url(root), depth: CleanupRules.worktreeSearchDepth) {
                dirs += children(of: repo)
            }
        }
        let fm = FileManager.default
        dirs = dirs.filter { u in
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: u.path, isDirectory: &isDir) && isDir.boolValue
        }
        // Skip anything used in the last day (newest of the folder and its direct children).
        dirs = dirs.filter { d in
            let dates = [modified(d)] + children(of: d).prefix(200).map { modified($0) }
            let newest = dates.compactMap { $0 }.max()
            return !CleanupRules.isWorktreeRecent(modified: newest, now: now)
        }
        var notes: [URL: String] = [:]
        for d in dirs {
            let r = await Shell.runAsync("/usr/bin/git", ["-C", d.path, "status", "--porcelain"], timeout: 30)
            if r.ok {
                let n = CleanupRules.uncommittedCount(porcelain: r.output)
                notes[d] = n == 0 ? "No uncommitted changes" : "\(n) uncommitted change\(n == 1 ? "" : "s")"
            } else {
                notes[d] = "Not a readable git checkout"
            }
        }
        let files = await FileSizer.found(dirs)
        return (files, nil, notes)
    }

    /// Finds `<repo>/.claude/worktrees` folders under `root`, at most `depth` levels down.
    static func findClaudeWorktreeParents(in root: URL, depth: Int) -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        var queue: [(URL, Int)] = [(root, 0)]
        while let (dir, level) = queue.popLast() {
            let wt = dir.appendingPathComponent(".claude/worktrees")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: wt.path, isDirectory: &isDir), isDir.boolValue { out.append(wt) }
            guard level < depth else { continue }
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey], options: [.skipsHiddenFiles])) ?? []
            for item in items {
                guard let v = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]),
                      v.isDirectory == true, v.isSymbolicLink != true, v.isPackage != true,
                      !CleanupRules.worktreeSkipNames.contains(item.lastPathComponent) else { continue }
                queue.append((item, level + 1))
            }
        }
        return out
    }

    // MARK: Local models

    static func localModels() async -> ([FoundFile], String?, [URL: String]) {
        var notes: [URL: String] = [:]
        let ollama = FileSizer.url(CleanupRules.ollamaModelsPath())
        var urls: [URL] = []
        if FileSizer.exists(ollama) {
            urls.append(ollama)
            notes[ollama] = "All Ollama models. To remove one model, run `ollama rm <name>` in Terminal."
        }
        urls += children(of: FileSizer.url("~/.lmstudio/models"))
        urls += children(of: FileSizer.url(CleanupRules.huggingFaceHubPath())).filter { $0.lastPathComponent.hasPrefix("models--") }
        return (await FileSizer.found(urls), nil, notes)
    }

    // MARK: iOS backups

    static func iosBackups() async -> ([FoundFile], String?, [URL: String]) {
        let dir = FileSizer.url("~/Library/Application Support/MobileSync/Backup")
        guard FileSizer.exists(dir) else { return ([], nil, [:]) }
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return ([], "Clearway needs Full Disk Access to measure device backups.", [:])
        }
        var notes: [URL: String] = [:]
        for item in items {
            if let info = NSDictionary(contentsOf: item.appendingPathComponent("Info.plist")),
               let name = info["Device Name"] as? String ?? info["Display Name"] as? String {
                notes[item] = "Backup of \(name)"
            }
        }
        return (await FileSizer.found(items), nil, notes)
    }
}
