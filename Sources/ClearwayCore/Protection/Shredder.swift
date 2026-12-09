import Foundation

/// Overwrites files with random data, renames them, then deletes them. Never follows symlinks.
/// On SSDs with APFS the old blocks may survive elsewhere; FileVault is the real protection.
public enum Shredder {
    public struct Outcome: Sendable {
        public var filesShredded = 0
        public var bytes: Int64 = 0
        public var failures: [(URL, String)] = []
    }

    public enum ShredError: LocalizedError {
        case protected, missing, unsupported, posix(String)
        public var errorDescription: String? {
            switch self {
            case .protected: return "Protected by macOS"
            case .missing: return "No longer exists"
            case .unsupported: return "Not a regular file"
            case .posix(let s): return s
            }
        }
    }

    static let chunk = 1 << 20

    /// Why an item must not be shredded (pure check, no side effects), or nil if it may be.
    public static func refusal(for url: URL) -> String? {
        if Protected.isProtected(url) { return ShredError.protected.localizedDescription }
        let p = url.standardizedFileURL.path
        if p == "/Applications" || p == "/Library" || p == "/Users" || p.hasPrefix("/Volumes/") && url.pathComponents.count <= 3 {
            return ShredError.protected.localizedDescription
        }
        return nil
    }

    /// Shreds every item (folders recursively). Blocking.
    public static func shred(_ urls: [URL]) -> Outcome {
        var o = Outcome()
        for u in urls {
            if let why = refusal(for: u) { o.failures.append((u, why)); continue }
            shredItem(u, &o)
        }
        return o
    }

    static func shredItem(_ url: URL, _ o: inout Outcome) {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { o.failures.append((url, ShredError.missing.localizedDescription)); return }
        switch st.st_mode & S_IFMT {
        case S_IFLNK:
            // Remove the link itself, never what it points to.
            if unlink(url.path) == 0 { o.filesShredded += 1 } else { o.failures.append((url, errnoText())) }
        case S_IFDIR:
            let kids = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
            for k in kids { shredItem(url.appendingPathComponent(k), &o) }
            if rmdir(url.path) != 0 { o.failures.append((url, errnoText())) }
        case S_IFREG:
            do {
                try overwriteAndRemove(url, size: Int64(st.st_size))
                o.filesShredded += 1
                o.bytes += Int64(st.st_size)
            } catch { o.failures.append((url, error.localizedDescription)) }
        default:
            o.failures.append((url, ShredError.unsupported.localizedDescription))
        }
    }

    /// One pass of random bytes in 1 MB chunks, flush, truncate, random rename, delete.
    public static func overwriteAndRemove(_ url: URL, size: Int64) throws {
        let fd = open(url.path, O_WRONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw ShredError.posix(errnoText()) }
        let fh = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var remaining = size
        var buf = [UInt8](repeating: 0, count: chunk)
        while remaining > 0 {
            let n = Int(min(remaining, Int64(chunk)))
            buf.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, n) }
            try fh.write(contentsOf: buf[0..<n])
            remaining -= Int64(n)
        }
        try fh.synchronize()
        try fh.truncate(atOffset: 0)
        try fh.synchronize()
        try fh.close()

        let letters = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        let random = String((0..<16).map { _ in letters.randomElement()! })
        let renamed = url.deletingLastPathComponent().appendingPathComponent(random)
        let target = rename(url.path, renamed.path) == 0 ? renamed : url
        try FileManager.default.removeItem(at: target)
    }

    static func errnoText() -> String { String(cString: strerror(errno)) }
}

extension TrashOutcome {
    /// Public empty outcome so the app can merge admin moves with TrashService results.
    /// (Shared-code request: give TrashOutcome a public init.)
    public static func protectionEmpty() -> TrashOutcome { TrashOutcome() }
}
