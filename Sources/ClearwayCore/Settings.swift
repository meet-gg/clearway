import Foundation
import Combine

/// User preferences, backed by UserDefaults so non-UI code can read them too.
public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()
    private let d = UserDefaults.standard

    /// Folders that are never scanned, moved or deleted.
    @Published public var excludedFolders: [String] { didSet { d.set(excludedFolders, forKey: "excludedFolders") } }
    /// Individual items the user chose "Never touch this" on.
    @Published public var neverTouch: [String] { didSet { d.set(neverTouch, forKey: "neverTouch") } }
    /// AI chat sessions untouched for this many days are offered for review.
    @Published public var sessionAgeDays: Int { didSet { d.set(sessionAgeDays, forKey: "sessionAgeDays") } }
    /// "off", "weekly", "monthly".
    @Published public var smartCareSchedule: String { didSet { d.set(smartCareSchedule, forKey: "smartCareSchedule") } }
    /// "system", "light", "dark".
    @Published public var theme: String { didSet { d.set(theme, forKey: "theme") } }
    @Published public var showMenuBar: Bool { didSet { d.set(showMenuBar, forKey: "showMenuBar") } }
    @Published public var onboarded: Bool { didSet { d.set(onboarded, forKey: "onboarded") } }

    private init() {
        excludedFolders = d.stringArray(forKey: "excludedFolders") ?? []
        neverTouch = d.stringArray(forKey: "neverTouch") ?? []
        sessionAgeDays = d.object(forKey: "sessionAgeDays") as? Int ?? 90
        smartCareSchedule = d.string(forKey: "smartCareSchedule") ?? "off"
        theme = d.string(forKey: "theme") ?? "dark"
        showMenuBar = d.object(forKey: "showMenuBar") as? Bool ?? true
        onboarded = d.bool(forKey: "onboarded")
    }

    public func addNeverTouch(_ url: URL) {
        if !neverTouch.contains(url.path) { neverTouch.append(url.path) }
    }
}

/// Exclusion checks usable from background scanners.
public enum Exclusions {
    /// Snapshot of excluded folders, "never touch" items and protected system paths.
    public static func current() -> [URL] {
        let d = UserDefaults.standard
        let user = (d.stringArray(forKey: "excludedFolders") ?? []) + (d.stringArray(forKey: "neverTouch") ?? [])
        return user.map { URL(fileURLWithPath: $0) }
    }

    public static func isExcluded(_ url: URL, by list: [URL]) -> Bool {
        let p = url.standardizedFileURL.path
        for e in list {
            let ep = e.standardizedFileURL.path
            if p == ep || p.hasPrefix(ep.hasSuffix("/") ? ep : ep + "/") { return true }
        }
        return false
    }
}

/// Places the app must never remove anything from.
public enum Protected {
    static let roots = ["/System", "/bin", "/sbin", "/usr", "/private/var/db", "/private/var/vm", "/Library/Apple", "/System/Applications", "/cores"]

    public static func isProtected(_ url: URL) -> Bool {
        let p = url.resolvingSymlinksInPath().standardizedFileURL.path
        if p == "/" || p == FileSizer.home.path { return true }
        for r in roots where p == r || p.hasPrefix(r + "/") { return true }
        // Apple's own apps
        if p.hasPrefix("/Applications/"), let b = Bundle(url: URL(fileURLWithPath: p))?.bundleIdentifier, b.hasPrefix("com.apple.") { return true }
        // Top-level home folders themselves (Desktop, Documents…) are never removed, only their contents.
        let homeChildren = ["Desktop", "Documents", "Downloads", "Library", "Pictures", "Movies", "Music", "Applications", "Public"]
        for c in homeChildren where p == FileSizer.home.appendingPathComponent(c).path { return true }
        return false
    }
}
