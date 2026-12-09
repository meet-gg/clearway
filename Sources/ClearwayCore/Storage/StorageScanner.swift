import Foundation

/// A folder or file measured for the Storage Map, with the newest modification inside it.
public struct MapEntry: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public var size: Int64
    public var newest: Date?
    public var isDirectory: Bool
    public var name: String { url.lastPathComponent }

    public init(url: URL, size: Int64, newest: Date?, isDirectory: Bool) {
        self.url = url; self.size = size; self.newest = newest; self.isDirectory = isDirectory
    }

    /// Nothing inside has changed for a year or more.
    public func isUnused(now: Date = Date(), days: Int = 365) -> Bool {
        guard isDirectory, let newest else { return false }
        return now.timeIntervalSince(newest) >= Double(days) * 86400
    }
}

public enum StorageScanner {
    static let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentModificationDateKey]

    /// Size plus newest content modification date, in one walk. No symlinks, honours exclusions.
    public static func measure(_ url: URL, excluding: [URL]) -> (size: Int64, newest: Date?) {
        guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return (0, nil) }
        if v.isSymbolicLink == true || Exclusions.isExcluded(url, by: excluding) { return (0, nil) }
        if v.isDirectory != true {
            return (Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0), v.contentModificationDate)
        }
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return (0, nil) }
        var total: Int64 = 0
        var newest: Date?
        for case let child as URL in e {
            if !excluding.isEmpty, Exclusions.isExcluded(child, by: excluding) { e.skipDescendants(); continue }
            guard let cv = try? child.resourceValues(forKeys: Set(keys)), cv.isSymbolicLink != true, cv.isDirectory != true else { continue }
            total += Int64(cv.totalFileAllocatedSize ?? cv.fileAllocatedSize ?? 0)
            if let d = cv.contentModificationDate, newest == nil || d > newest! { newest = d }
        }
        return (total, newest)
    }

    /// Measures the direct children of a folder concurrently, largest first.
    public static func children(of url: URL) async -> [MapEntry] {
        guard let items = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: []) else { return [] }
        let excl = Exclusions.current()
        return await withTaskGroup(of: MapEntry?.self) { group in
            for item in items where item.lastPathComponent != ".DS_Store" {
                group.addTask {
                    guard let v = try? item.resourceValues(forKeys: Set(keys)), v.isSymbolicLink != true else { return nil }
                    if Exclusions.isExcluded(item, by: excl) { return nil }
                    let m = measure(item, excluding: excl)
                    guard m.size > 0 else { return nil }
                    return MapEntry(url: item, size: m.size, newest: m.newest, isDirectory: v.isDirectory == true)
                }
            }
            var out: [MapEntry] = []
            for await e in group { if let e { out.append(e) } }
            return out.sorted { $0.size > $1.size }
        }
    }
}

// MARK: - Size snapshot ("Grew since last scan")

public struct StorageSnapshot: Codable, Sendable {
    public var date: Date
    public var sizes: [String: Int64]

    public init(date: Date = Date(), sizes: [String: Int64] = [:]) {
        self.date = date; self.sizes = sizes
    }

    /// Same folder as `ActionLog.supportDir` (that property is main-actor isolated, so it's recomputed here).
    public static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Clearway", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("storage-snapshot.json")
    }

    public static func load(from url: URL = fileURL) -> StorageSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return try? d.decode(StorageSnapshot.self, from: data)
    }

    public func save(to url: URL = fileURL) {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        if let data = try? e.encode(self) { try? data.write(to: url, options: .atomic) }
    }

    /// Paths whose size grew by at least `minimum` bytes compared with `previous`, biggest growth first.
    public static func growth(previous: [String: Int64], current: [String: Int64], minimum: Int64 = 1) -> [(path: String, delta: Int64)] {
        current.compactMap { path, size in
            guard let old = previous[path] else { return nil }
            let d = size - old
            return d >= minimum ? (path, d) : nil
        }.sorted { $0.delta > $1.delta }
    }
}

// MARK: - System Data helpers

/// How a top-level folder in ~/Library is described in System Data.
public enum LibraryKind: String, Sendable, CaseIterable {
    case appData, safe, managed, personal

    public var label: String {
        switch self {
        case .appData: return "App data"
        case .safe: return "Safe to clean"
        case .managed: return "Managed by macOS"
        case .personal: return "Personal"
        }
    }
}

public enum LibraryClassifier {
    static let safe: Set<String> = ["Caches", "Logs"]
    static let personal: Set<String> = ["Mail", "Messages", "Mobile Documents", "CloudStorage", "Calendars", "Safari",
                                        "Photos", "Notes", "Reminders", "Autosave Information", "Contacts", "Accounts",
                                        "Mail Downloads", "Voice Memos", "Passes"]
    static let managed: Set<String> = ["Metadata", "Biome", "Daemon Containers", "Trial", "Assistant", "Keychains",
                                       "IntelligencePlatform", "DuetExpertCenter", "Suggestions", "Spelling", "Sharing",
                                       "LanguageModeling", "Staging", "Weather", "PersonalizationPortrait", "Translation",
                                       "homeenergyd", "Accessibility", "Shortcuts",
                                       "ContainerManager", "Frameworks", "Keyboard", "KeyboardServices", "FrontBoard",
                                       "CoreFollowUp", "Finance", "News", "Sounds", "Fonts", "Input Methods", "Favorites",
                                       "StatusKit", "UnifiedAssetFramework", "com.apple.aiml.instrumentation",
                                       "PrivateCloudCompute", "Printers", "ColorPickers",
                                       "Compositions", "Audio", "Screen Savers", "ColorSync"]

    /// Kind of a direct child of ~/Library.
    public static func kind(forTopLevel name: String) -> LibraryKind {
        if safe.contains(name) { return .safe }
        if personal.contains(name) { return .personal }
        if managed.contains(name) || name.hasPrefix("com.apple.") { return .managed }
        return .appData
    }

    /// Kind of a deeper item: inherits its parent's kind, except Apple's own folders inside app-data areas.
    public static func kind(forChild name: String, parent: LibraryKind) -> LibraryKind {
        if parent == .appData, name.hasPrefix("com.apple.") || name.hasPrefix("group.com.apple.") { return .managed }
        return parent
    }

    /// Parses `sysctl vm.swapusage` ("total = 2048.00M  used = 1024.50M ...") into bytes used.
    public static func swapUsed(sysctlOutput s: String) -> Int64? {
        value(after: "used =", in: s)
    }

    public static func swapTotal(sysctlOutput s: String) -> Int64? {
        value(after: "total =", in: s)
    }

    static func value(after key: String, in s: String) -> Int64? {
        guard let r = s.range(of: key) else { return nil }
        let rest = s[r.upperBound...].trimmingCharacters(in: .whitespaces)
        let token = rest.split(separator: " ").first.map(String.init) ?? ""
        guard let unit = token.last, let n = Double(token.dropLast()) else { return nil }
        let mult: Double
        switch unit {
        case "K": mult = 1024
        case "M": mult = 1024 * 1024
        case "G": mult = 1024 * 1024 * 1024
        default: return Double(token).map { Int64($0) }
        }
        return Int64(n * mult)
    }

    /// Counts snapshot lines in `tmutil listlocalsnapshots /` output.
    public static func snapshotCount(tmutilOutput s: String) -> Int {
        s.split(separator: "\n").filter { $0.hasPrefix("com.apple.") }.count
    }
}
