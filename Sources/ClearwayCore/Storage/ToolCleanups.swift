import Foundation
import AppKit

/// A cleanup that runs a tool's own command instead of moving files to the Trash
/// (Homebrew, Docker, Xcode simulators). These tools keep their own bookkeeping, so
/// deleting their files by hand would leave them confused.
public struct ToolCommand: Hashable, Sendable {
    public let program: String
    public let args: [String]
    public init(program: String, args: [String]) { self.program = program; self.args = args }
    /// As shown to the user, e.g. "brew cleanup".
    public var display: String {
        ([URL(fileURLWithPath: program).lastPathComponent] + args.filter { $0 != "-f" }).joined(separator: " ")
    }
}

public enum ToolCleanups {
    static let toolEnv = [
        "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1", "HOMEBREW_NO_ENV_HINTS": "1",
        "HOME": NSHomeDirectory(),
    ]

    static func firstExisting(_ paths: [String]) -> String? {
        paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Runs a tool cleanup command. Returns nil on success, otherwise a short error.
    public static func run(_ c: ToolCommand) async -> String? {
        let r = await Shell.runAsync(c.program, c.args, timeout: 900, environment: toolEnv)
        if r.ok { invalidate(); return nil }
        let msg = (r.error.isEmpty ? r.output : r.error).trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(c.display) failed: \(msg.split(separator: "\n").last.map(String.init) ?? "exit \(r.status)")"
    }

    // MARK: Size parsing

    /// "34.6MB", "1.2GB", "512kB", "12B", "1.1GB (47%)" → bytes. Decimal units, as both tools print.
    public static func parseSize(_ s: String) -> Int64? {
        let t = s.split(separator: "(").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("KB", 1e3), ("kB", 1e3), ("B", 1)]
        for (u, m) in units where t.hasSuffix(u) {
            guard let v = Double(t.dropLast(u.count).trimmingCharacters(in: .whitespaces)) else { return nil }
            return Int64(v * m)
        }
        return Double(t).map { Int64($0) }
    }

    // MARK: Homebrew

    public static var brewPath: String? { firstExisting(["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]) }

    /// Parses `brew cleanup --dry-run`: "Would remove: /path (12 files, 34.6MB)".
    public static func parseBrewDryRun(_ out: String) -> [(path: String, size: Int64)] {
        out.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("Would remove: ") else { return nil }
            let rest = line.dropFirst("Would remove: ".count)
            guard let open = rest.range(of: " (", options: .backwards), rest.hasSuffix(")") else {
                return (String(rest), 0)
            }
            let path = String(rest[..<open.lowerBound])
            let inside = rest[open.upperBound..<rest.index(before: rest.endIndex)]
            let sizeText = inside.split(separator: ",").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return (path, parseSize(sizeText) ?? 0)
        }
    }

    // MARK: Docker

    public static var dockerPath: String? {
        firstExisting(["/usr/local/bin/docker", "/opt/homebrew/bin/docker",
                       "/Applications/Docker.app/Contents/Resources/bin/docker", NSHomeDirectory() + "/.orbstack/bin/docker"])
    }

    /// Parses `docker system df --format '{{json .}}'` into reclaimable space per type.
    /// Volumes are skipped: the cleanup never touches them (they hold databases and other data).
    public static func parseDockerDF(_ out: String) -> [(type: String, size: Int64)] {
        out.split(separator: "\n").compactMap { line in
            guard let d = line.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let type = o["Type"] as? String, !type.lowercased().contains("volume"),
                  let rec = o["Reclaimable"] as? String, let size = parseSize(rec), size > 0 else { return nil }
            let label: String
            switch type {
            case "Images": label = "Images not used by any container"
            case "Containers": label = "Stopped containers"
            case "Build Cache": label = "Build cache"
            default: label = type
            }
            return (label, size)
        }
    }

    // MARK: Xcode simulators

    /// Parses `xcrun simctl list devices unavailable -j` → (udid, name).
    public static func parseUnavailableSimulators(_ json: String) -> [(udid: String, name: String)] {
        guard let d = json.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let devices = o["devices"] as? [String: [[String: Any]]] else { return [] }
        return devices.values.flatMap { $0 }.compactMap { dev in
            guard (dev["isAvailable"] as? Bool) == false, let u = dev["udid"] as? String else { return nil }
            return (u, dev["name"] as? String ?? u)
        }
    }

    // MARK: Cache (brew/docker take a few seconds; results stay valid for a while)

    nonisolated(unsafe) private static var cache: [String: (Date, ([FoundFile], String?, [URL: String], ToolCommand?))] = [:]
    private static let lock = NSLock()

    nonisolated(unsafe) private static var running: [String: Task<([FoundFile], String?, [URL: String], ToolCommand?), Never>] = [:]

    /// Returns a cached result, or starts the check in the background and waits up to `deadline`.
    /// A slow tool (a big Homebrew install can take 30 s) never holds up the whole scan: it finishes
    /// in the background and the next scan picks it up.
    static func cached(_ key: String, ttl: TimeInterval = 600, deadline: TimeInterval = 8, pending: String,
                       _ make: @escaping @Sendable () async -> ([FoundFile], String?, [URL: String], ToolCommand?)) async -> ([FoundFile], String?, [URL: String], ToolCommand?) {
        let hit = lock.withLock { cache[key] }
        if let hit, Date().timeIntervalSince(hit.0) < ttl { return hit.1 }
        let task: Task<([FoundFile], String?, [URL: String], ToolCommand?), Never> = lock.withLock {
            if let t = running[key] { return t }
            let t = Task.detached {
                let v = await make()
                lock.withLock { cache[key] = (Date(), v); running[key] = nil }
                return v
            }
            running[key] = t
            return t
        }
        // Race the check against the deadline. (A task group would wait for the slow child anyway.)
        typealias R = ([FoundFile], String?, [URL: String], ToolCommand?)
        let settled = NSLock()
        nonisolated(unsafe) var done = false
        func claim() -> Bool { settled.withLock { if done { return false }; done = true; return true } }
        return await withCheckedContinuation { (cont: CheckedContinuation<R, Never>) in
            Task.detached { let v = await task.value; if claim() { cont.resume(returning: v) } }
            Task.detached {
                try? await Task.sleep(for: .seconds(deadline))
                if claim() { cont.resume(returning: ([], pending, [:], nil)) }
            }
        }
    }

    public static func invalidate() { lock.withLock { cache = [:] } }

    // MARK: Scans

    static func homebrew() async -> ([FoundFile], String?, [URL: String], ToolCommand?) {
        guard let brew = brewPath else { return ([], nil, [:], nil) }
        return await cached("brew", pending: "Still checking Homebrew. Scan again in a moment to include it.") {
            let r = await Shell.runAsync(brew, ["cleanup", "--dry-run"], timeout: 300, environment: toolEnv)
            let files = parseBrewDryRun(r.output).map { item in
                let u = URL(fileURLWithPath: item.path)
                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: item.path, isDirectory: &isDir)
                return FoundFile(url: u, size: item.size, isDirectory: isDir.boolValue)
            }
            return (files, nil, [:], ToolCommand(program: brew, args: ["cleanup"]))
        }
    }

    static func docker() async -> ([FoundFile], String?, [URL: String], ToolCommand?) {
        guard let docker = dockerPath else { return ([], nil, [:], nil) }
        return await cached("docker", ttl: 300, pending: "Still checking Docker. Scan again in a moment to include it.") {
            let r = await Shell.runAsync(docker, ["system", "df", "--format", "{{json .}}"], timeout: 20, environment: toolEnv)
            guard r.ok else {
                // Daemon not running: nothing can be measured or pruned.
                let installed = FileManager.default.fileExists(atPath: "/Applications/Docker.app") || FileManager.default.fileExists(atPath: "/Applications/OrbStack.app")
                return ([], installed ? "Start Docker to see unused images and build cache." : nil, [:], nil)
            }
            let files = parseDockerDF(r.output).map {
                FoundFile(url: URL(fileURLWithPath: "/Docker").appendingPathComponent($0.type), size: $0.size)
            }
            return (files, nil, [:], ToolCommand(program: docker, args: ["system", "prune", "-a", "-f"]))
        }
    }

    static func simulators() async -> ([FoundFile], String?, [URL: String], ToolCommand?) {
        let xcrun = "/usr/bin/xcrun"
        guard Shell.run(xcrun, ["--find", "simctl"], timeout: 10).ok else { return ([], nil, [:], nil) }
        return await cached("simulators", ttl: 600, pending: "Still checking Xcode simulators. Scan again in a moment to include them.") {
            await simulatorsNow(xcrun)
        }
    }

    static func simulatorsNow(_ xcrun: String) async -> ([FoundFile], String?, [URL: String], ToolCommand?) {
        let r = await Shell.runAsync(xcrun, ["simctl", "list", "devices", "unavailable", "-j"], timeout: 60)
        let root = FileSizer.url("~/Library/Developer/CoreSimulator/Devices")
        var notes: [URL: String] = [:]
        var urls: [URL] = []
        for d in parseUnavailableSimulators(r.output) {
            let u = root.appendingPathComponent(d.udid)
            urls.append(u); notes[u] = d.name
        }
        return (await FileSizer.found(urls), nil, notes, ToolCommand(program: xcrun, args: ["simctl", "delete", "unavailable"]))
    }

    // MARK: Duplicate app copies

    struct AppCopy { let url: URL; let bundleID: String; let version: String; let modified: Date }

    static func appCopies(in dirs: [URL]) -> [AppCopy] {
        var out: [AppCopy] = []
        func add(_ u: URL) {
            guard u.pathExtension == "app", let b = Bundle(url: u), let id = b.bundleIdentifier else { return }
            let v = b.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
            out.append(AppCopy(url: u, bundleID: id, version: v, modified: CleanupScanner.modified(u) ?? .distantPast))
        }
        for dir in dirs where Access.mayRead(dir) {
            for c in CleanupScanner.children(of: dir) {
                if c.pathExtension == "app" { add(c) }
                else if dir.path == "/Applications", (try? c.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    // One level of folders in /Applications (e.g. "Utilities", vendor folders).
                    CleanupScanner.children(of: c).forEach(add)
                }
            }
        }
        return out
    }

    /// For each bundle id with several copies, keeps the best one and returns stray copies with a note.
    /// Preference: the copy in /Applications, then the highest version, then the newest.
    /// Copies inside /Applications are never offered: side-by-side versions there (several Xcodes,
    /// app betas) are deliberate. Only strays in Downloads, Desktop or ~/Applications are.
    static func extraCopies(_ copies: [AppCopy]) -> [(AppCopy, String)] {
        Dictionary(grouping: copies, by: \.bundleID).values.flatMap { group -> [(AppCopy, String)] in
            guard group.count > 1 else { return [] }
            let keep = group.max { a, b in
                let ai = a.url.path.hasPrefix("/Applications/"), bi = b.url.path.hasPrefix("/Applications/")
                if ai != bi { return !ai }
                let c = Versions.compare(a.version, b.version)
                if c != .orderedSame { return c == .orderedAscending }
                return a.modified < b.modified
            }!
            let place = keep.url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
            return group.filter { $0.url != keep.url && !$0.url.path.hasPrefix("/Applications/") }.map { ($0, "Version \($0.version). Keeping \(keep.version) in \(place)") }
        }
    }

    static func duplicateApps() async -> ([FoundFile], String?, [URL: String]) {
        let dirs = ["/Applications", "~/Applications", "~/Downloads", "~/Desktop"].map { FileSizer.url($0) }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.standardizedFileURL })
        let extras = extraCopies(appCopies(in: dirs)).filter { !running.contains($0.0.url.standardizedFileURL) }
        var notes: [URL: String] = [:]
        for (c, n) in extras { notes[c.url] = n }
        return (await FileSizer.found(extras.map(\.0.url)), CleanupScanner.personalFoldersNote(forDownloads: true), notes)
    }

    // MARK: Downloaded installers

    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg"]

    /// Strips versions and punctuation: "Clearway-0.2.0-arm64.dmg" → "clearway".
    public static func installerAppName(_ file: String) -> String {
        let base = (file as NSString).deletingPathExtension.lowercased()
        let cut = base.split(whereSeparator: { "-_ .(".contains($0) }).prefix { part in
            !(part.first?.isNumber ?? false) && part != "v" && !["arm64", "x64", "intel", "universal", "mac", "macos", "osx", "setup", "installer"].contains(part)
        }
        return cut.joined()
    }

    static func downloadedInstallers(now: Date) async -> ([FoundFile], String?, [URL: String]) {
        let dir = FileSizer.url("~/Downloads")
        guard Access.mayRead(dir) else { return ([], CleanupScanner.personalFoldersNote(forDownloads: true), [:]) }
        let installed = Dictionary(appCopies(in: [URL(fileURLWithPath: "/Applications"), FileSizer.url("~/Applications")])
            .map { ($0.url.deletingPathExtension().lastPathComponent.lowercased().filter { $0.isLetter || $0.isNumber }, $0) },
            uniquingKeysWith: { a, _ in a })
        var notes: [URL: String] = [:]
        let urls = CleanupScanner.children(of: dir).filter { u in
            guard installerExtensions.contains(u.pathExtension.lowercased()) else { return false }
            // Skip anything downloaded in the last day: it may still be in use.
            guard let m = CleanupScanner.modified(u), now.timeIntervalSince(m) > 86400 else { return false }
            let key = installerAppName(u.lastPathComponent)
            if !key.isEmpty, let app = installed[key] {
                notes[u] = "\(app.url.deletingPathExtension().lastPathComponent) \(app.version) is already installed"
            }
            return true
        }
        return (await FileSizer.found(urls), nil, notes)
    }
}

// MARK: - Leftovers macOS never cleans up (from user research)

public enum SystemLeftovers {
    // Aerial wallpapers and screen savers: macOS downloads the videos and never removes them.
    static let aerialFolders = ["~/Library/Application Support/com.apple.wallpaper/aerials/videos",
                                "/Library/Application Support/com.apple.idleassetsd/Customer"]
    static let wallpaperIndex = "~/Library/Application Support/com.apple.wallpaper/Store/Index.plist"

    /// True if the wallpaper or screen saver configuration mentions an aerial (then macOS would download them again).
    public static func aerialsInUse(indexPlist: String) -> Bool {
        indexPlist.contains("com.apple.wallpaper.choice.aerials") || indexPlist.contains("aerial")
    }

    static func plistText(_ path: String) -> String {
        let url = FileSizer.url(path)
        guard let d = try? Data(contentsOf: url),
              let o = try? PropertyListSerialization.propertyList(from: d, format: nil) else { return "" }
        return String(describing: o)
    }

    static func aerials() async -> ([FoundFile], String?, [URL: String]) {
        var videos: [URL] = []
        for f in aerialFolders {
            let dir = FileSizer.url(f)
            let all = (FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
            videos += all.filter { $0.pathExtension.lowercased() == "mov" }
        }
        guard !videos.isEmpty else { return ([], nil, [:]) }
        // The screen saver setting lives in a separate domain on older macOS.
        let ss = Shell.run("/usr/bin/defaults", ["-currentHost", "read", "com.apple.screensaver", "moduleDict"], timeout: 5).output
        if aerialsInUse(indexPlist: plistText(wallpaperIndex)) || ss.lowercased().contains("aerial") {
            return ([], "Your wallpaper or screen saver uses an aerial, so macOS would download these again. Pick a different one in System Settings › Wallpaper to free this space.", [:])
        }
        return (await FileSizer.found(videos), nil, [:])
    }

    // GarageBand / Logic / MainStage sound libraries, left behind after the apps are deleted.
    static let soundLibraryApps = ["com.apple.garageband10", "com.apple.logic10", "com.apple.mainstage3"]
    static let soundLibraryPaths = ["/Library/Application Support/GarageBand", "/Library/Application Support/Logic",
                                    "/Library/Audio/Apple Loops"]

    static func soundLibraries() async -> ([FoundFile], String?, [URL: String]) {
        let existing = soundLibraryPaths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return ([], nil, [:]) }
        // Never offer them while any app that uses them is installed.
        if soundLibraryApps.contains(where: Apps.isInstalled) { return ([], nil, [:]) }
        return (await FileSizer.found(existing), nil, [:])
    }

    // Launch agents and daemons whose program no longer exists (the app was deleted).
    static let launchFolders = ["~/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"]

    /// The program a launchd plist runs, or nil when it uses BundleProgram / isn't an absolute path.
    public static func launchProgram(_ plist: [String: Any]) -> String? {
        if plist["BundleProgram"] != nil || plist["AssociatedBundleIdentifiers"] != nil && plist["Program"] == nil && plist["ProgramArguments"] == nil { return nil }
        let p = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
        guard let p, p.hasPrefix("/") else { return nil }
        return p
    }

    static func brokenLaunchItems() async -> ([FoundFile], String?, [URL: String]) {
        var urls: [URL] = []
        var notes: [URL: String] = [:]
        for folder in launchFolders {
            let dir = FileSizer.url(folder)
            for f in CleanupScanner.children(of: dir) where f.pathExtension == "plist" && !f.lastPathComponent.hasPrefix("com.apple.") {
                guard let d = try? Data(contentsOf: f),
                      let o = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any],
                      let prog = launchProgram(o), !prog.hasPrefix("/Volumes/"),
                      !FileManager.default.fileExists(atPath: prog) else { continue }
                urls.append(f)
                notes[f] = "Runs \(prog.replacingOccurrences(of: NSHomeDirectory(), with: "~")), which no longer exists"
            }
        }
        return (await FileSizer.found(urls), nil, notes)
    }
}
