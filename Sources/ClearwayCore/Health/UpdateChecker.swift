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
    /// electron-updater config from Contents/Resources/app-update.yml, if any.
    public var electronFeed: URL? = nil
}

public struct UpdateResult: Sendable, Hashable, Identifiable {
    public enum Status: String, Sendable { case available, upToDate, selfUpdating, unknown }
    public enum Source: String, Sendable { case sparkle = "Sparkle", appStore = "App Store", homebrew = "Homebrew", electron = "App feed", none = "" }

    public var id: String { app.id }
    public var app: InstalledApp
    public var status: Status
    public var source: Source
    public var latest: String?
    public var downloadURL: URL?
    public var storeURL: URL?
    /// Homebrew cask token when the app was installed with `brew install --cask` (so `brew upgrade` works).
    public var brewToken: String? = nil
    /// Vendor page to get the update from when there's no direct download.
    public var homepage: URL? = nil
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
        if bid == "dev.clearway.mac" { return nil }      // Clearway updates itself (Settings › Updates)
        let rawName = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let name = rawName.filter { !$0.unicodeScalars.allSatisfy { $0.properties.generalCategory == .format } }
            .trimmingCharacters(in: .whitespaces)
        let short = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        let feed = ((info["SUFeedURL"] as? String) ?? runtimeSparkleFeed(bid)).flatMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }
        let mas = FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path)
        let fw = url.appendingPathComponent("Contents/Frameworks")
        let ownUpdater = info["KSProductID"] != nil                                   // Google Keystone
            || info["MSAppCenter"] != nil
            || FileManager.default.fileExists(atPath: fw.appendingPathComponent("Squirrel.framework").path)   // Electron autoUpdater
            || FileManager.default.fileExists(atPath: fw.appendingPathComponent("Sparkle.framework").path)    // Sparkle with a runtime-set feed
            || FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Library/LaunchServices/com.microsoft.autoupdate.helper").path)
        return InstalledApp(url: url, name: name, bundleID: bid, version: short.isEmpty ? build : short, build: build,
                            feedURL: feed, isAppStore: mas, hasOwnUpdater: ownUpdater,
                            electronFeed: electronFeedURL(url.appendingPathComponent("Contents/Resources/app-update.yml")))
    }

    /// Some Sparkle apps set their feed at runtime and remember it in their preferences.
    static func runtimeSparkleFeed(_ bid: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        for p in ["Library/Preferences/\(bid).plist", "Library/Containers/\(bid)/Data/Library/Preferences/\(bid).plist"] {
            if let d = NSDictionary(contentsOf: home.appendingPathComponent(p)), let f = d["SUFeedURL"] as? String, f.hasPrefix("http") { return f }
        }
        return nil
    }

    /// electron-updater's app-update.yml → URL of its latest-mac.yml.
    public static func electronFeedURL(_ yml: URL) -> URL? {
        guard let text = try? String(contentsOf: yml, encoding: .utf8) else { return nil }
        return electronFeedURL(yaml: text)
    }

    public static func electronFeedURL(yaml text: String) -> URL? {
        var kv: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let c = line.firstIndex(of: ":") else { continue }
            let k = line[..<c].trimmingCharacters(in: .whitespaces)
            var v = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
            if v.count >= 2, (v.first == "'" || v.first == "\""), v.last == v.first { v = String(v.dropFirst().dropLast()) }
            kv[k] = v
        }
        let channel = (kv["channel"].flatMap { $0.isEmpty ? nil : $0 } ?? "latest") + "-mac.yml"
        switch kv["provider"] {
        case "github":
            guard let o = kv["owner"], let r = kv["repo"], !o.isEmpty, !r.isEmpty else { return nil }
            return URL(string: "https://github.com/\(o)/\(r)/releases/latest/download/\(channel)")
        case "generic":
            guard var base = kv["url"], base.hasPrefix("https://") else { return nil }
            if !base.hasSuffix("/") { base += "/" }
            return URL(string: base + channel)
        default:
            return nil
        }
    }

    /// The `version:` line of a latest-mac.yml.
    public static func electronVersion(yaml text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("version:") {
            let v = line.dropFirst("version:".count).trimmingCharacters(in: CharacterSet(charactersIn: " '\""))
            return v.isEmpty ? nil : v
        }
        return nil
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
              let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(q)&entity=macSoftware&country=\(Locale.current.region?.identifier.lowercased() ?? "us")") else { return nil }
        guard let (data, _) = try? await session.data(from: url),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let r = (j["results"] as? [[String: Any]])?.first, let v = r["version"] as? String else {
            return app.bundleID.isEmpty ? nil : await checkAppStoreUS(app)
        }
        let id = r["trackId"] as? Int
        let store = id.map { URL(string: "macappstore://apps.apple.com/app/id\($0)")! } ?? URL(string: "macappstore://showUpdatesPage")
        return UpdateResult(app: app, status: Versions.isNewer(v, than: app.version) ? .available : .upToDate,
                            source: .appStore, latest: v, storeURL: store)
    }

    /// Falls back to the US store for apps not listed in the user's region.
    static func checkAppStoreUS(_ app: InstalledApp) async -> UpdateResult? {
        guard Locale.current.region?.identifier.lowercased() != "us",
              let q = app.bundleID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(q)&entity=macSoftware&country=us"),
              let (data, _) = try? await session.data(from: url),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let r = (j["results"] as? [[String: Any]])?.first, let v = r["version"] as? String else { return nil }
        let store = (r["trackId"] as? Int).map { URL(string: "macappstore://apps.apple.com/app/id\($0)")! }
        return UpdateResult(app: app, status: Versions.isNewer(v, than: app.version) ? .available : .upToDate,
                            source: .appStore, latest: v, storeURL: store)
    }

    static func checkElectron(_ app: InstalledApp) async -> UpdateResult? {
        guard let feed = app.electronFeed,
              let (data, resp) = try? await session.data(from: feed), (resp as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8), let v = electronVersion(yaml: text) else { return nil }
        return UpdateResult(app: app, status: Versions.isNewer(v, than: app.version) ? .available : .upToDate,
                            source: .electron, latest: v)
    }

    public struct Cask: Sendable, Hashable {
        public var token: String
        public var version: String
        public var homepage: URL?
        public var download: URL?
    }

    /// Homebrew cask catalogue keyed by app bundle name (lowercased, "visual studio code.app")
    /// and by any bundle identifier the cask mentions in its uninstall/zap steps ("id:com.microsoft.vscode").
    public static func caskCatalogue(from data: Data) -> [String: Cask] {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [:] }
        var map: [String: Cask] = [:]
        for c in arr {
            guard let token = c["token"] as? String, let version = c["version"] as? String,
                  let artifacts = c["artifacts"] as? [Any] else { continue }
            let cask = Cask(token: token, version: version,
                            homepage: (c["homepage"] as? String).flatMap(URL.init(string:)),
                            download: (c["url"] as? String).flatMap(URL.init(string:)))
            for a in artifacts {
                guard let d = a as? [String: Any] else { continue }
                if let apps = d["app"] as? [Any] {
                    for entry in apps {
                        if let s = entry as? String { map[(s as NSString).lastPathComponent.lowercased()] = cask }
                        else if let t = entry as? [String: Any], let target = t["target"] as? String {
                            map[(target as NSString).lastPathComponent.lowercased()] = cask
                        }
                    }
                }
                for key in ["uninstall", "zap"] {
                    for step in (d[key] as? [Any]) ?? [] {
                        guard let st = step as? [String: Any] else { continue }
                        let quit = (st["quit"] as? [String]) ?? (st["quit"] as? String).map { [$0] } ?? []
                        for id in quit where map["id:\(id.lowercased())"] == nil { map["id:\(id.lowercased())"] = cask }
                    }
                }
            }
        }
        return map
    }

    /// App bundle name → cask version (kept for the self-checks).
    public static func caskIndex(from data: Data) -> [String: String] {
        caskCatalogue(from: data).filter { !$0.key.hasPrefix("id:") }.mapValues(\.version)
    }

    /// Downloads the cask catalogue at most once a day.
    static func loadCasks() async -> [String: Cask] {
        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Clearway", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let file = cacheDir.appendingPathComponent("brew-cask.json")
        let mod = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let mod, Date().timeIntervalSince(mod) < 86400, let d = try? Data(contentsOf: file) { return caskCatalogue(from: d) }
        let req = URLRequest(url: URL(string: "https://formulae.brew.sh/api/cask.json")!, timeoutInterval: 60)
        if let (d, resp) = try? await session.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 {
            try? d.write(to: file, options: .atomic)
            return caskCatalogue(from: d)
        }
        if let d = try? Data(contentsOf: file) { return caskCatalogue(from: d) }   // stale is better than nothing
        return [:]
    }

    /// Casks installed with Homebrew on this Mac (folder names in the Caskroom).
    static func installedCaskTokens() -> Set<String> {
        var tokens = Set<String>()
        for root in ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"] {
            tokens.formUnion((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [])
        }
        return tokens
    }

    static func checkCask(_ app: InstalledApp, casks: [String: Cask], installed: Set<String>) -> UpdateResult? {
        guard let cask = casks[app.url.lastPathComponent.lowercased()] ?? casks["id:\(app.bundleID.lowercased())"],
              Versions.isComparable(cask.version) else { return nil }
        let latest = Versions.leadingNumeric(cask.version)
        var installedParts = Versions.numericParts(app.version)
        guard !installedParts.isEmpty else { return nil }
        // Some browsers prefix their own version with the Chromium major ("158.1.100.59" for Brave 1.100.59).
        let latestParts = Versions.numericParts(latest)
        if let lf = latestParts.first, installedParts.count > 1, installedParts[0] >= 50, installedParts[0] != lf, installedParts[1] == lf {
            installedParts.removeFirst()
        }
        let newer = Versions.isNewer(latest, than: installedParts.map(String.init).joined(separator: "."))
        return UpdateResult(app: app, status: newer ? .available : .upToDate, source: .homebrew, latest: latest,
                            downloadURL: cask.download, brewToken: installed.contains(cask.token) ? cask.token : nil,
                            homepage: cask.homepage)
    }

    /// Checks every app. Only bundle identifiers and app names are sent anywhere; nothing about the user.
    public static func check(_ apps: [InstalledApp], progress: (@Sendable (Int) -> Void)? = nil) async -> [UpdateResult] {
        async let casksTask = loadCasks()
        var results: [UpdateResult] = []
        var pending = apps[...]
        var done = 0
        await withTaskGroup(of: (InstalledApp, UpdateResult?).self) { group in
            func addNext() {
                guard let app = pending.popFirst() else { return }
                group.addTask {
                    if app.isAppStore { return (app, await checkAppStore(app)) }
                    if app.feedURL != nil, let r = await checkSparkle(app) { return (app, r) }
                    if app.electronFeed != nil, let r = await checkElectron(app) { return (app, r) }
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
        let brewInstalled = installedCaskTokens()
        return results.map { r in
            let cask = r.app.isAppStore ? nil : checkCask(r.app, casks: casks, installed: brewInstalled)
            var out = r
            if r.status == .unknown, let cask { out = cask }
            // Keep Homebrew details (brew upgrade, vendor page) even when another source answered.
            if let cask, out.source != .homebrew {
                out.brewToken = cask.brewToken
                out.homepage = cask.homepage
                if out.status == .upToDate, cask.status == .available, out.source == .none { out = cask }
            }
            // Apps with their own updater: a newer version is still "available" (opening the app installs it);
            // only when we can't tell do we say they update themselves.
            if out.status != .available, out.status != .upToDate, r.app.hasOwnUpdater {
                out.status = .selfUpdating
            }
            return out
        }
        .sorted { $0.app.name.localizedCaseInsensitiveCompare($1.app.name) == .orderedAscending }
    }
}
