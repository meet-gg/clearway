import Foundation

/// Decides which places Clearway may read without causing macOS privacy pop-ups.
///
/// macOS asks separately for Desktop, Documents, Downloads, iCloud Drive, external disks, and
/// for *each other app* whose data is opened. Clearway asks once for Full Disk Access instead; without it:
/// - other apps' data is never touched (that would mean one pop-up per app);
/// - personal folders are only read by tools the user starts themselves, never by automatic or
///   background scans (`Access.$quiet`).
public enum Access {
    /// Set for automatic work (launch badges, Smart Care, menu bar, Clean Up): never trigger a prompt.
    @TaskLocal public static var quiet = false

    // MARK: Full Disk Access (cached, it's checked often)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: (value: Bool, at: Date)?

    public static var hasFullDiskAccess: Bool {
        lock.lock(); defer { lock.unlock() }
        if let c = cached, Date().timeIntervalSince(c.at) < 5 { return c.value }
        let v = FullDiskAccess.granted
        cached = (v, Date())
        return v
    }

    /// Forget the cached answer (after the user returns from System Settings).
    public static func refresh() {
        lock.lock(); cached = nil; lock.unlock()
    }

    // MARK: Protected places

    static let appDataPaths = [
        "Library/Containers", "Library/Group Containers", "Library/Mail", "Library/Messages", "Library/Safari",
        "Library/Application Support/com.apple.TCC", "Library/Application Support/MobileSync",
        "Library/Application Support/AddressBook", "Library/Calendars", "Library/Reminders", "Library/Cookies",
        "Library/HomeKit", "Library/Suggestions", "Library/Metadata/CoreSpotlight", ".Trash",
        "Pictures/Photos Library.photoslibrary",
    ]
    static let userFolderPaths = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage"]

    private static func matches(_ path: String, _ relative: [String]) -> Bool {
        let home = FileSizer.home.path
        for r in relative {
            let base = home + "/" + r
            if path == base || path.hasPrefix(base + "/") { return true }
        }
        return false
    }

    /// Another app's private data: needs Full Disk Access, or macOS asks per app.
    public static func isAppData(_ path: String) -> Bool {
        if matches(path, appDataPaths) {
            // Clearway's own container is fine.
            return !path.contains("/Library/Containers/dev.clearway.mac")
        }
        return false
    }

    /// Personal folders and removable/network volumes: macOS asks once per folder.
    public static func isUserFolder(_ path: String) -> Bool {
        matches(path, userFolderPaths) || path.hasPrefix("/Volumes/")
    }

    /// Whether reading this path is allowed right now without risking a privacy prompt.
    public static func mayRead(_ path: String) -> Bool {
        if !isAppData(path) && !(quiet && isUserFolder(path)) { return true }
        return hasFullDiskAccess
    }

    public static func mayRead(_ url: URL) -> Bool { mayRead(url.standardizedFileURL.path) }
}
