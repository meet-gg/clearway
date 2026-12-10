import Foundation
import AppKit

public struct DiskInfo: Sendable {
    public var name: String
    public var total: Int64
    public var free: Int64
    public var used: Int64 { max(0, total - free) }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    /// The startup volume. "free" includes space macOS can purge for important use.
    public static func startup() -> DiskInfo {
        let url = URL(fileURLWithPath: "/")
        let v = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        let free = v?.volumeAvailableCapacityForImportantUsage ?? Int64(v?.volumeAvailableCapacity ?? 0)
        return DiskInfo(name: v?.volumeName ?? "Macintosh HD", total: Int64(v?.volumeTotalCapacity ?? 0), free: free)
    }

    /// Space macOS currently treats as purgeable (important-usage free minus plain free).
    public static func purgeable() -> Int64 {
        let url = URL(fileURLWithPath: "/")
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        let important = v?.volumeAvailableCapacityForImportantUsage ?? 0
        let plain = Int64(v?.volumeAvailableCapacity ?? 0)
        return max(0, important - plain)
    }
}

public enum Apps {
    /// True if Launch Services knows an app with this bundle id.
    public static func isInstalled(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    /// True if an app with this bundle id is running.
    public static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    public static func isAnyRunning(_ ids: [String]) -> String? {
        for id in ids {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
                return app.localizedName ?? id
            }
        }
        return nil
    }

    public static func icon(for url: URL) -> NSImage {
        NSWorkspace.shared.icon(forFile: url.path)
    }

    public static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Opens a System Settings pane, e.g. "com.apple.preference.security?Privacy_AllFiles".
    public static func openSettings(_ anchor: String) {
        if let u = URL(string: "x-apple.systempreferences:\(anchor)") { NSWorkspace.shared.open(u) }
    }

    public static var macName: String { Host.current().localizedName ?? "This Mac" }

    public static var modelName: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }
}

public enum FullDiskAccess {
    /// Heuristic: TCC.db is only readable with Full Disk Access.
    public static var granted: Bool {
        let probe = FileSizer.url("~/Library/Application Support/com.apple.TCC/TCC.db")
        return FileManager.default.isReadableFile(atPath: probe.path) && (try? Data(contentsOf: probe, options: .mappedIfSafe)) != nil
    }

    public static func openSettings() {
        Apps.openSettings("com.apple.preference.security?Privacy_AllFiles")
    }
}
