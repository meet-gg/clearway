import Foundation

/// A login item or background item, normalised from BTM or from a launchd plist.
public struct StartupItem: Sendable, Hashable, Identifiable {
    public var id: String { kind.rawValue + ":" + identifier }
    public enum Kind: String, Sendable { case login, background }
    public var kind: Kind
    public var name: String
    public var identifier: String
    public var developer: String?
    /// The app this belongs to, for its icon.
    public var appURL: URL?
    /// The plist or program on disk, when known.
    public var fileURL: URL?
    public var enabled: Bool
}

public enum StartupItems {
    /// Loads login and background items. Uses `sfltool dumpbtm` (works without admin on recent macOS);
    /// falls back to reading LaunchAgents/LaunchDaemons folders if that produces nothing.
    public static func load() -> (login: [StartupItem], background: [StartupItem]) {
        // `sfltool dumpbtm` can take over a minute on some Macs, so allow time and cache the last good dump.
        let cache = ActionLog.supportDir.appendingPathComponent("btm-dump.txt")
        var output: String?
        if let attrs = try? FileManager.default.attributesOfItem(atPath: cache.path),
           let date = attrs[.modificationDate] as? Date, Date().timeIntervalSince(date) < 600,
           let cached = try? String(contentsOf: cache, encoding: .utf8) {
            output = cached
        } else {
            let r = Shell.run("/usr/bin/sfltool", ["dumpbtm"], timeout: 120)
            if r.ok, !r.output.isEmpty {
                output = r.output
                try? r.output.write(to: cache, atomically: true, encoding: .utf8)
            } else if let stale = try? String(contentsOf: cache, encoding: .utf8) {
                output = stale   // better a slightly old list than none
            }
        }
        let records = output.map(BTMParser.parse) ?? []
        let uid = String(getuid())
        if !records.isEmpty {
            let mine = records.filter { $0.uid == uid }
            let byIdentifier = Dictionary(records.map { ($0.identifier, $0) }, uniquingKeysWith: { a, _ in a })

            func appURL(for item: BTMItem) -> URL? {
                if let u = item.url, u.hasPrefix("/") || u.hasPrefix("file://"), u.hasSuffix(".app") || u.hasSuffix(".app/") {
                    return URL(string: u).flatMap { $0.isFileURL ? $0 : nil } ?? URL(fileURLWithPath: u)
                }
                var p = item.parent
                while let pid = p, let parent = byIdentifier[pid] {
                    if let u = parent.url, u.hasSuffix(".app") || u.hasSuffix(".app/") {
                        return URL(string: u).flatMap { $0.isFileURL ? $0 : nil } ?? URL(fileURLWithPath: u)
                    }
                    p = parent.parent
                }
                return nil
            }

            let login = mine.filter { $0.isLoginItem && $0.enabled }.map {
                StartupItem(kind: .login, name: $0.name, identifier: $0.identifier, developer: $0.developer,
                            appURL: appURL(for: $0), fileURL: nil, enabled: true)
            }
            // Background items: agents for this user plus system daemons; skip Apple's own.
            let bg = records.filter { ($0.uid == uid || $0.uid == "0" || $0.uid == "-2") && $0.isBackgroundItem && $0.enabled }
                .filter { !($0.identifier.contains("com.apple.")) }
                .map { b -> StartupItem in
                    let file = b.url.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : URL(string: $0) }
                    return StartupItem(kind: .background, name: b.name, identifier: b.identifier, developer: b.developer,
                                       appURL: appURL(for: b), fileURL: file, enabled: true)
                }
            return (dedupe(login), dedupe(bg))
        }
        return ([], launchdFallback())
    }

    static func dedupe(_ items: [StartupItem]) -> [StartupItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.name.lowercased()).inserted }
    }

    /// Reads launchd plists directly when BTM isn't readable.
    public static func launchdFallback() -> [StartupItem] {
        let dirs = ["~/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"].map(FileSizer.url)
        var out: [StartupItem] = []
        for d in dirs {
            guard let files = try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil) else { continue }
            for f in files where f.pathExtension == "plist" {
                let plist = NSDictionary(contentsOf: f) as? [String: Any] ?? [:]
                let label = plist["Label"] as? String ?? f.deletingPathExtension().lastPathComponent
                if label.hasPrefix("com.apple.") { continue }
                let program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
                var app: URL?
                if let program, let r = program.range(of: ".app/") {
                    app = URL(fileURLWithPath: String(program[..<r.lowerBound]) + ".app")
                }
                out.append(StartupItem(kind: .background, name: label, identifier: label, developer: nil, appURL: app,
                                       fileURL: f, enabled: !((plist["Disabled"] as? Bool) ?? false)))
            }
        }
        return out
    }
}
