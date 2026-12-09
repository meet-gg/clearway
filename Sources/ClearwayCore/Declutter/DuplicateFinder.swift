import Foundation
import CryptoKit

/// A set of files with byte-identical content.
public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    public let id: String          // full SHA-256 of the content
    /// Copies, the one we suggest keeping first.
    public var files: [FoundFile]
    public let length: Int64

    public init(id: String, files: [FoundFile], length: Int64) {
        self.id = id; self.files = files; self.length = length
    }

    public var name: String { files.first?.name ?? "" }
    public var copySize: Int64 { files.map(\.size).max() ?? 0 }
    /// Space taken by every copy except one.
    public var wasted: Int64 { files.dropFirst().reduce(0) { $0 + $1.size } }
    /// The copy kept by default (the most recently modified one).
    public var kept: FoundFile? { files.first }
}

public enum DuplicateFinder {
    public static let minimumSize: Int64 = 1_048_576
    public static let partialBytes = 64 * 1024
    static let chunk = 1 << 20

    /// Step 1: only files with the same logical length can be identical.
    public static func sameSize(_ files: [WalkedFile]) -> [[WalkedFile]] {
        Dictionary(grouping: files.filter { $0.length > 0 }, by: \.length).values.filter { $0.count > 1 }.map { $0 }
    }

    /// SHA-256 of the first `limit` bytes (or the whole file when `limit` is nil), read in chunks.
    public static func sha256(_ url: URL, limit: Int? = nil, isCancelled: () -> Bool = { false }) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        var remaining = limit ?? Int.max
        while remaining > 0 {
            if isCancelled() { return nil }
            let n = min(chunk, remaining)
            let data: Data
            do { data = try h.read(upToCount: n) ?? Data() } catch { return nil }
            if data.isEmpty { break }
            hasher.update(data: data)
            remaining -= data.count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Size → first-64 KB hash → full hash. Returns groups with the kept copy first, biggest waste first.
    public static func find(_ files: [WalkedFile],
                            progress: ((Double) -> Void)? = nil,
                            isCancelled: () -> Bool = { false }) -> [DuplicateGroup] {
        let bySize = sameSize(files)
        let total = max(1, bySize.reduce(0) { $0 + $1.count })
        var done = 0
        var groups: [DuplicateGroup] = []
        for bucket in bySize {
            if isCancelled() { return groups }
            var byPartial: [String: [WalkedFile]] = [:]
            for f in bucket {
                if let p = sha256(f.url, limit: partialBytes, isCancelled: isCancelled) { byPartial[p, default: []].append(f) }
            }
            for (_, partial) in byPartial where partial.count > 1 {
                var byFull: [String: [WalkedFile]] = [:]
                // A file no bigger than the partial window is already fully hashed.
                if partial[0].length <= Int64(partialBytes) {
                    if let p = sha256(partial[0].url, limit: partialBytes) { byFull[p] = partial }
                } else {
                    for f in partial {
                        if let full = sha256(f.url, isCancelled: isCancelled) { byFull[full, default: []].append(f) }
                    }
                }
                for (hash, same) in byFull where same.count > 1 {
                    groups.append(DuplicateGroup(id: hash, files: orderForKeeping(same).map(\.found), length: same[0].length))
                }
            }
            done += bucket.count
            progress?(Double(done) / Double(total))
        }
        return groups.sorted { $0.wasted > $1.wasted }
    }

    /// Newest modification first; ties broken by the shorter (usually more "original") path.
    static func orderForKeeping(_ files: [WalkedFile]) -> [WalkedFile] {
        files.sorted { a, b in
            let da = a.modified ?? .distantPast, db = b.modified ?? .distantPast
            if da != db { return da > db }
            if a.url.path.count != b.url.path.count { return a.url.path.count < b.url.path.count }
            return a.url.path < b.url.path
        }
    }

    // MARK: Selection rules (always keep one copy)

    /// Every copy except the kept one.
    public static func defaultSelection(_ group: DuplicateGroup) -> Set<URL> {
        Set(group.files.dropFirst().map(\.url))
    }

    /// Toggles a copy, refusing any change that would select every copy in the group.
    public static func toggle(_ url: URL, in group: DuplicateGroup, selection: Set<URL>) -> Set<URL> {
        var s = selection
        if s.contains(url) { s.remove(url); return s }
        let members = Set(group.files.map(\.url))
        let selectedHere = s.intersection(members).count
        guard selectedHere + 1 < members.count else { return selection }
        s.insert(url)
        return s
    }

    /// True if the selection leaves at least one copy in each group.
    public static func keepsOne(_ groups: [DuplicateGroup], selection: Set<URL>) -> Bool {
        groups.allSatisfy { g in g.files.contains { !selection.contains($0.url) } }
    }
}
