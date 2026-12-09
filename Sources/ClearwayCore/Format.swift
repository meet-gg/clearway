import Foundation

public enum Format {
    /// "10.7 GB", "721 KB", "Zero KB".
    public static func bytes(_ value: Int64) -> String {
        if value <= 0 { return "Zero KB" }
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        return f.string(fromByteCount: value)
    }

    /// Splits "10.7 GB" into ("10.7", "GB") for big-number typography.
    public static func bytesParts(_ value: Int64) -> (number: String, unit: String) {
        let s = bytes(value)
        guard let space = s.lastIndex(of: " ") else { return (s, "") }
        return (String(s[..<space]), String(s[s.index(after: space)...]))
    }

    /// "1 month ago", "Never".
    public static func relative(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "Never" }
        if now.timeIntervalSince(date) < 60 { return "Just now" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f.localizedString(for: date, relativeTo: now)
    }

    public static func percent(_ part: Int64, of total: Int64) -> String {
        guard total > 0 else { return "0%" }
        return "\(Int((Double(part) / Double(total) * 100).rounded()))%"
    }

    /// Abbreviates the home folder as "~".
    public static func path(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let p = url.path
        return p.hasPrefix(home) ? "~" + p.dropFirst(home.count) : p
    }
}
