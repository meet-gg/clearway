import Foundation

/// One removal, recorded so it can be put back.
public struct RemovalRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var original: String
    public var trashed: String?
    public var size: Int64
    public var date: Date
    public var tool: String
    public var restored: Bool

    public init(original: String, trashed: String?, size: Int64, tool: String) {
        id = UUID(); self.original = original; self.trashed = trashed
        self.size = size; date = Date(); self.tool = tool; restored = false
    }
}

public struct TrashOutcome: Sendable {
    public init() {}
    public var records: [RemovalRecord] = []
    public var failures: [(URL, String)] = []
    public var freed: Int64 { records.reduce(0) { $0 + $1.size } }
}

public enum TrashService {
    /// Moves files to the Trash (never deletes). Protected and excluded items are refused.
    /// Items the user can't move are handed to Finder, which asks for a password.
    public static func trash(_ files: [FoundFile], tool: String) async -> TrashOutcome {
        let excl = Exclusions.current()
        var outcome = TrashOutcome()
        var needFinder: [FoundFile] = []
        for f in files {
            if Protected.isProtected(f.url) { outcome.failures.append((f.url, "Protected by macOS")); continue }
            if Exclusions.isExcluded(f.url, by: excl) { outcome.failures.append((f.url, "Excluded")); continue }
            guard FileManager.default.fileExists(atPath: f.url.path) else { continue }
            do {
                var resulting: NSURL?
                try FileManager.default.trashItem(at: f.url, resultingItemURL: &resulting)
                outcome.records.append(RemovalRecord(original: f.url.path, trashed: (resulting as URL?)?.path, size: f.size, tool: tool))
            } catch {
                let ns = error as NSError
                if ns.code == NSFileWriteNoPermissionError || ns.code == NSFileWriteVolumeReadOnlyError || ns.code == 513 {
                    needFinder.append(f)
                } else {
                    outcome.failures.append((f.url, error.localizedDescription))
                }
            }
        }
        if !needFinder.isEmpty {
            let list = needFinder.map { "POSIX file \"\($0.url.path.replacingOccurrences(of: "\"", with: "\\\""))\"" }.joined(separator: ", ")
            let r = await Shell.runAsync("/usr/bin/osascript", ["-e", "tell application \"Finder\" to delete {\(list)}"], timeout: 300)
            for f in needFinder {
                if r.ok && !FileManager.default.fileExists(atPath: f.url.path) {
                    outcome.records.append(RemovalRecord(original: f.url.path, trashed: nil, size: f.size, tool: tool))
                } else {
                    outcome.failures.append((f.url, r.ok ? "Couldn't move" : "Permission denied"))
                }
            }
        }
        await ActionLog.shared.add(outcome.records)
        return outcome
    }

    /// Moves an item back from the Trash to where it was.
    public static func putBack(_ record: RemovalRecord) async -> Bool {
        guard let trashed = record.trashed, FileManager.default.fileExists(atPath: trashed) else { return false }
        let dest = URL(fileURLWithPath: record.original)
        do {
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: dest.path) { return false }
            try FileManager.default.moveItem(at: URL(fileURLWithPath: trashed), to: dest)
            await ActionLog.shared.markRestored(record.id)
            return true
        } catch { return false }
    }

    /// Empties the user's Trash via Finder (so it handles locked items the usual way).
    public static func emptyTrash() async -> Bool {
        await Shell.runAsync("/usr/bin/osascript", ["-e", "tell application \"Finder\" to empty trash"]).ok
    }
}
