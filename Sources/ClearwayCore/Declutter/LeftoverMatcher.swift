import Foundation

/// Folders under ~/Library where apps keep their caches, settings and support files.
public enum LibraryLocation: String, CaseIterable, Sendable {
    case applicationSupport = "Application Support"
    case caches = "Caches"
    case preferences = "Preferences"
    case containers = "Containers"
    case groupContainers = "Group Containers"
    case savedState = "Saved Application State"
    case logs = "Logs"
    case httpStorages = "HTTPStorages"
    case webKit = "WebKit"
    case cookies = "Cookies"
    case launchAgents = "LaunchAgents"

    /// Short human description used in detail sheets.
    public var role: String {
        switch self {
        case .applicationSupport: return "Support files"
        case .caches: return "Cache"
        case .preferences: return "Settings"
        case .containers: return "Sandbox container"
        case .groupContainers: return "Shared container"
        case .savedState: return "Window state"
        case .logs: return "Logs"
        case .httpStorages: return "Network storage"
        case .webKit: return "Web data"
        case .cookies: return "Cookies"
        case .launchAgents: return "Background agent"
        }
    }

    /// Locations where a folder named after the app (not only its id) counts as a match.
    var matchesAppName: Bool { self == .applicationSupport || self == .caches || self == .logs }
}

public enum LeftoverMatcher {
    /// Does an item called `name` in `location` belong to the app with `bundleID` / `appName`?
    public static func matches(name: String, location: LibraryLocation, bundleID: String, appName: String?) -> Bool {
        let n = name.lowercased(), id = bundleID.lowercased()
        guard !id.isEmpty else { return false }
        switch location {
        case .preferences:
            guard n.hasSuffix(".plist") else { return false }
            return n == id + ".plist" || n.hasPrefix(id + ".")
        case .savedState:
            return n == id + ".savedstate"
        case .cookies:
            return n == id + ".binarycookies"
        case .groupContainers:
            return n.contains(id)
        case .launchAgents:
            return n.hasSuffix(".plist") && n.contains(id)
        case .containers, .caches, .httpStorages:
            if n == id || n.hasPrefix(id + ".") { return true }
        case .applicationSupport, .logs, .webKit:
            if n == id { return true }
        }
        if location.matchesAppName, let appName, appName.count >= 3, n == appName.lowercased() { return true }
        return false
    }

    /// All items in `library` that belong to the app.
    public static func relatedURLs(bundleID: String, appName: String?, library: URL = FileSizer.home.appendingPathComponent("Library")) -> [(URL, LibraryLocation)] {
        var out: [(URL, LibraryLocation)] = []
        let fm = FileManager.default
        for loc in LibraryLocation.allCases {
            let dir = library.appendingPathComponent(loc.rawValue)
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for n in names where matches(name: n, location: loc, bundleID: bundleID, appName: appName) {
                out.append((dir.appendingPathComponent(n), loc))
            }
        }
        return out
    }

    // MARK: Leftovers (items whose app is gone)

    /// Reads a bundle id out of an item name, e.g. "com.foo.Bar.plist" → "com.foo.Bar". Nil if it doesn't look like one.
    public static func bundleID(fromItem name: String, location: LibraryLocation) -> String? {
        var n = name
        for suffix in [".plist", ".savedState", ".binarycookies"] where n.hasSuffix(suffix) {
            n = String(n.dropLast(suffix.count))
        }
        if location == .groupContainers {
            if n.hasPrefix("group.") { n = String(n.dropFirst(6)) }
            // Team-id prefixed: "ABCDE12345.com.foo.shared"
            let parts = n.split(separator: ".", omittingEmptySubsequences: false)
            if let first = parts.first, first.count == 10, first.allSatisfy({ $0.isUppercase || $0.isNumber }) {
                n = parts.dropFirst().joined(separator: ".")
            }
        }
        return looksLikeBundleID(n) ? n : nil
    }

    public static func looksLikeBundleID(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, !s.contains(" ") else { return false }
        guard let tld = parts.first, (2...10).contains(tld.count), tld.allSatisfy({ $0.isLetter && $0.isLowercase }) else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return parts.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy { allowed.contains($0) } }
    }

    /// Ids belonging to macOS itself or to tooling that isn't an app.
    public static func isSystemish(_ id: String) -> Bool {
        let l = id.lowercased()
        let prefixes = ["com.apple.", "apple.", "group.com.apple.", "systemgroup.", "com.clearway.", "app.clearway.",
                        "homebrew.", "org.cups.", "org.python.", "org.pythonmac.", "org.openssh.", "com.openssh.",
                        "org.macports.", "org.swift.", "org.webkit.", "org.llvm.", "org.nodejs.", "com.amplitude.",
                        "com.google.keystone", "com.github.electron"]
        return prefixes.contains { l.hasPrefix($0) } || l == "com.apple"
    }

    /// True if `candidate` is covered by one of the installed ids (same id, or an id's helper/extension).
    public static func isCovered(_ candidate: String, by installed: Set<String>) -> Bool {
        let c = candidate.lowercased()
        for id in installed {
            let i = id.lowercased()
            if c == i || c.hasPrefix(i + ".") || i.hasPrefix(c + ".") { return true }
        }
        return false
    }

    /// Vendor prefix, e.g. "com.foo" for "com.foo.bar".
    static func vendor(_ id: String) -> String {
        id.lowercased().split(separator: ".").prefix(2).joined(separator: ".")
    }

    /// Finds bundle-id-named items with no installed app, grouped by bundle id.
    /// `isInstalled` is an extra lookup (Launch Services) for ids not in `installed`.
    /// Ids sharing a vendor prefix with an installed app are never reported.
    /// A group is only reported if it has something outside Group Containers / LaunchAgents,
    /// which are too often shared with tools that have no app.
    public static func leftovers(library: URL = FileSizer.home.appendingPathComponent("Library"),
                                 installed: Set<String>,
                                 isInstalled: (String) -> Bool) -> [String: [(URL, LibraryLocation)]] {
        let fm = FileManager.default
        var raw: [(String, URL, LibraryLocation)] = []
        let vendors = Set(installed.map(vendor))
        for loc in LibraryLocation.allCases {
            let dir = library.appendingPathComponent(loc.rawValue)
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for n in names where !n.hasPrefix(".") {
                guard let id = bundleID(fromItem: n, location: loc), !isSystemish(id), !isSystemish(n) else { continue }
                if isCovered(id, by: installed) { continue }
                // Same vendor as an installed app ("com.docker.install" next to "com.docker.docker"):
                // likely a helper or installer of that app, so leave it alone.
                if vendors.contains(vendor(id)) { continue }
                raw.append((id, dir.appendingPathComponent(n), loc))
            }
        }
        // Merge helper ids into their parent id ("com.foo.app.helper" → "com.foo.app").
        let ids = Set(raw.map { $0.0 }).sorted { $0.count < $1.count }
        var key: [String: String] = [:]
        var roots: [String] = []
        for id in ids {
            if let r = roots.first(where: { id.lowercased().hasPrefix($0.lowercased() + ".") }) { key[id] = r } else { key[id] = id; roots.append(id) }
        }
        var lookup: [String: Bool] = [:]
        var out: [String: [(URL, LibraryLocation)]] = [:]
        for (id, url, loc) in raw {
            let k = key[id] ?? id
            let installedNow: Bool
            if let cached = lookup[k] { installedNow = cached } else {
                installedNow = isInstalled(k) || (k != id && isInstalled(id))
                lookup[k] = installedNow
            }
            if installedNow { continue }
            out[k, default: []].append((url, loc))
        }
        return out.filter { _, items in items.contains { $0.1 != .groupContainers && $0.1 != .launchAgents } }
    }

    /// A readable name for a bundle id: "com.example.SuperApp" → "SuperApp".
    public static func displayName(for id: String) -> String {
        let parts = id.split(separator: ".").map(String.init)
        let generic: Set<String> = ["mac", "macos", "osx", "app", "desktop", "client", "helper"]
        let last = parts.reversed().first { !generic.contains($0.lowercased()) } ?? parts.last ?? id
        return last.prefix(1).uppercased() + last.dropFirst()
    }
}
