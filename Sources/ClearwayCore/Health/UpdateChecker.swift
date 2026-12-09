import Foundation

public struct InstalledApp: Sendable, Hashable, Identifiable {
    public var id: String { url.path }
    public var url: URL
    public var name: String
    public var bundleID: String
    public var version: String
    public var build: String
    public var feedURL: URL?
    public var isAppStore: Bool
    public var hasOwnUpdater: Bool
}

public struct UpdateResult: Sendable, Hashable, Identifiable {
    public enum Status: String, Sendable { case available, upToDate, selfUpdating, unknown }
    public enum Source: String, Sendable { case sparkle = "Sparkle", appStore = "App Store", homebrew = "Homebrew", none = "" }

    public var id: String { app.id }
    public var app: InstalledApp
    public var status: Status
    public var source: Source
    public var latest: String?
    public var downloadURL: URL?
    public var storeURL: URL?
}

public enum UpdateChecker {
    /// Apps in /Applications and ~/Applications (one level, plus one level of subfolders like "Utilities").
    public static func installedApps() -> [InstalledApp] {
        let fm = FileManager.default
        var bundles: [URL] = []
        func scan(_ dir: URL, depth: Int) {
            guard let kids = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
            for k in kids {
                if k.pathExtension == "app" { bundles.append(k) }
                else if depth == 0, (try? k.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { scan(k, depth: 1) }
            }
        }
        scan(URL(fileURLWithPath: "/Applications"), depth: 0)
        scan(FileSizer.url("~/Applications"), depth: 0)
        return bundles.compactMap(read)
    }

    static func read(_ url: URL) -> InstalledApp? {
        guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
              let bid = info["CFBundleIdentifier"] as? String else { return nil }
        if bid.hasPrefix("com.apple.") { return nil }    // updated with macOS
        let rawName = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let name = rawName.filter { !$0.unicodeScalars.allSatisfy { $0.properties.generalCategory == .format } }
            .trimmingCharacters(in: .whitespaces)
        let short = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        let feed = (info["SUFeedURL"] as? String).flatMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }
        let mas = FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path)
        let fw = url.appendingPathComponent("Contents/Frameworks")
        let ownUpdater = info["KSProductID"] != nil                                   // Google Keystone
            || info["MSAppCenter"] != nil
            || FileManager.default.fileExists(atPath: fw.appendingPathComponent("Squirrel.framework").path)   // Electron autoUpdater
            || FileManager.default.fileExists(atPath: fw.appendingPathComponent("Sparkle.framework").path)    // Sparkle with a runtime-set feed
            || FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Library/LaunchServices/com.microsoft.autoupdate.helper").path)
        return InstalledApp(url: url, name: name, bundleID: bid, version: short.isEmpty ? build : short, build: build,
                            feedURL: feed, isAppStore: mas, hasOwnUpdater: ownUpdater)
    }

    // MARK: Sources

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.httpCookieStorage = nil
        c.httpAdditionalHeaders = ["User-Agent": "Clearway"]
        return URLSession(configuration: c)
    }()

    static func checkSparkle(_ app: InstalledApp) async -> UpdateResult? {
        guard let feed = app.feedURL, feed.scheme == "https" || feed.scheme == "http" else { return nil }
        guard let (data, resp) = try? await session.data(from: feed), (resp as? HTTPURLResponse)?.statusCode ?? 200 < 400,
              let rel = Appcast.newest(in: data) else { return nil }
        // Compare like with like: marketing to marketing when possible, else build to build.
        let newer: Bool
        if let s = rel.shortVersion, !app.version.isEmpty {
            newer = Versions.isNewer(s, than: app.version)
                || (Versions.compare(s, app.version) == .orderedSame && rel.version.map { Versions.isNewer($0, than: app.build) } == true && rel.version != s)
        } else if let v = rel.version {
            newer = Versions.isNewer(v, than: app.build)
        } else { newer = false }
        return UpdateResult(app: app, status: newer ? .available : .upToDate, source: .sparkle,
                            latest: rel.displayVersion, downloadURL: rel.downloadURL)
    }

    static func checkAppStore(_ app: InstalledApp) async -> UpdateResult? {
        guard app.isAppStore,
              let q = app.bundleID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(q)&entity=macSoftware") else { return nil }
        guard let (data, _) = try? await session.data(from: url),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let r = (j["results"] as? [[String: Any]])?.first, let v = r["version"] as? String else { return nil }
        let id = r["trackId"] as? Int
        let store = id.map { URL(string: "macappstore://apps.apple.com/app/id\($0)")! } ?? URL(string: "macappstore://showUpdatesPage")
        return UpdateResult(app: app, status: Versions.isNewer(v, than: app.version) ? .available : .upToDate,
                            source: .appStore, latest: v, storeURL: store)
    }

    /// Homebrew cask catalogue: app bundle name (lowercased, e.g. "visual studio code.app") → cask version.
    public static func caskIndex(from data: Data) -> [String: String] {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [:] }
        var map: [String: String] = [:]
        for cask in arr {
            guard let version = cask["version"] as? String, let artifacts = cask["artifacts"] as? [Any] else { continue }
            for a in artifacts {
                guard let d = a as? [String: Any], let apps = d["app"] as? [Any] else { continue }
                for entry in apps {
                    if let s = entry as? String { map[(s as NSString).lastPathComponent.lowercased()] = version }
                    else if let t = entry as? [String: Any], let target = t["target"] as? String {
                        map[(target as NSString).lastPathComponent.lowercased()] = version
                    }
                }
            }
        }
        return map
    }

    /// Downloads the cask catalogue at most once a day.
    static func loadCaskIndex() async -> [String: String] {
        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Clearway", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let file = cacheDir.appendingPathComponent("brew-cask.json")
        let mod = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let mod, Date().timeIntervalSince(mod) < 86400, let d = try? Data(contentsOf: file) { return caskIndex(from: d) }
        let req = URLRequest(url: URL(string: "https://formulae.brew.sh/api/cask.json")!, timeoutInterval: 60)
        if let (d, resp) = try? await session.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 {
            try? d.write(to: file, options: .atomic)
            return caskIndex(from: d)
        }
        if let d = try? Data(contentsOf: file) { return caskIndex(from: d) }   // stale is better than nothing
        return [:]
    }

    static func checkCask(_ app: InstalledApp, index: [String: String]) -> UpdateResult? {
        guard let v = index[app.url.lastPathComponent.lowercased()], Versions.isComparable(v) else { return nil }
        let latest = Versions.leadingNumeric(v)
        var installed = Versions.numericParts(app.version)
        guard !installed.isEmpty else { return nil }
        // Some browsers prefix their own version with the Chromium major ("158.1.100.59" for Brave 1.100.59).
        let latestParts = Versions.numericParts(latest)
        if let lf = latestParts.first, installed.count > 1, installed[0] >= 50, installed[0] != lf, installed[1] == lf {
            installed.removeFirst()
        }
        let installedText = installed.map(String.init).joined(separator: ".")
        let newer = Versions.isNewer(latest, than: installedText)
        return UpdateResult(app: app, status: newer ? .available : .upToDate, source: .homebrew, latest: latest)
    }

    /// Checks every app. Only bundle identifiers and app names are sent anywhere; nothing about the user.
    public static func check(_ apps: [InstalledApp], progress: (@Sendable (Int) -> Void)? = nil) async -> [UpdateResult] {
        async let casksTask = loadCaskIndex()
        var results: [UpdateResult] = []
        var pending = apps[...]
        var done = 0
        await withTaskGroup(of: (InstalledApp, UpdateResult?).self) { group in
            func addNext() {
                guard let app = pending.popFirst() else { return }
                group.addTask {
                    if app.isAppStore { return (app, await checkAppStore(app)) }
                    if app.feedURL != nil { return (app, await checkSparkle(app)) }
                    return (app, nil)
                }
            }
            for _ in 0..<8 { addNext() }
            while let (app, r) = await group.next() {
                done += 1
                progress?(done)
                results.append(r ?? UpdateResult(app: app, status: .unknown, source: .none))
                addNext()
            }
        }
        let casks = await casksTask
        return results.map { r in
            guard r.status == .unknown else { return r }
            let cask = checkCask(r.app, index: casks)
            if r.app.hasOwnUpdater {
                // Apps with a built-in updater (Keystone, Squirrel, Microsoft AutoUpdate…) handle it themselves;
                // we still mention a newer version if Homebrew knows of one.
                return UpdateResult(app: r.app, status: .selfUpdating, source: cask == nil ? .none : .homebrew,
                                    latest: cask?.status == .available ? cask?.latest : nil)
            }
            return cask ?? r
        }
        .sorted { $0.app.name.localizedCaseInsensitiveCompare($1.app.name) == .orderedAscending }
    }
}
