import Foundation

/// How confident we are that something can go.
public enum Safety: String, Codable, Sendable, CaseIterable {
    /// Rebuilt automatically or clearly disposable. Pre-selected.
    case safe
    /// Might matter to the user. Never pre-selected.
    case review
    /// Managed by macOS. Explained, never removed.
    case managed

    public var label: String {
        switch self {
        case .safe: return "Safe"
        case .review: return "Review"
        case .managed: return "Managed by macOS"
        }
    }

    public var preselected: Bool { self == .safe }
}

/// One file or folder found by a scan.
public struct FoundFile: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public var size: Int64
    public var modified: Date?
    public var lastUsed: Date?
    public var isDirectory: Bool

    public init(url: URL, size: Int64, modified: Date? = nil, lastUsed: Date? = nil, isDirectory: Bool = false) {
        self.url = url
        self.size = size
        self.modified = modified
        self.lastUsed = lastUsed
        self.isDirectory = isDirectory
    }

    public var name: String { url.lastPathComponent }
}

/// A named group of findings with an explanation, e.g. "App caches".
public struct CleanGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var detail: String
    public var symbol: String
    public var safety: Safety
    public var files: [FoundFile]
    /// Shown instead of size-based actions, e.g. "Skipped while Cursor is open".
    public var note: String?
    /// Important data that can't simply be rebuilt (chat history, VMs, models, backups):
    /// removing it needs a second, explicit confirmation.
    public var critical: Bool = false
    /// Cleaned by running the tool's own command (brew, docker, simctl) instead of moving files
    /// to the Trash. All-or-nothing: items can't be picked one by one.
    public var command: ToolCommand?

    public init(id: String, title: String, detail: String, symbol: String, safety: Safety, files: [FoundFile], note: String? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.safety = safety
        self.files = files
        self.note = note
    }

    public var size: Int64 { files.reduce(0) { $0 + $1.size } }
    public var isEmpty: Bool { files.isEmpty || size == 0 }
}
