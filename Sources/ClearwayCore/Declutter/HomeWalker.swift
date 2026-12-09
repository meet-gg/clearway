import Foundation

/// A regular file found by a walk, with both on-disk and logical sizes.
public struct WalkedFile: Hashable, Sendable {
    public let url: URL
    /// Allocated (on-disk) size. Zero for cloud placeholders.
    public let allocated: Int64
    /// Logical length in bytes (what content hashing compares).
    public let length: Int64
    public let modified: Date?
    public let created: Date?
    /// Inode number, used to ignore hard links to the same data.
    public let fileID: UInt64?

    public init(url: URL, allocated: Int64, length: Int64, modified: Date? = nil, created: Date? = nil, fileID: UInt64? = nil) {
        self.url = url; self.allocated = allocated; self.length = length
        self.modified = modified; self.created = created; self.fileID = fileID
    }

    public var found: FoundFile { FoundFile(url: url, size: allocated, modified: modified) }
}

/// Walks user folders for big files, skipping places a person never wants to touch.
public enum HomeWalker {
    /// Folder names that are always skipped (tooling output and package internals).
    public static let skipNames: Set<String> = [
        "node_modules", ".git", "DerivedData", "Pods", ".build", "site-packages", "__pycache__",
        "venv", ".venv", ".Trash",
    ]

    /// Package/library bundles that must never be looked inside or offered.
    public static let skipExtensions: Set<String> = ["photoslibrary", "photolibrary", "aplibrary", "musiclibrary", "tvlibrary", "app"]

    static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey,
        .contentModificationDateKey, .creationDateKey, .fileIdentifierKey,
    ]

    /// Walks `roots`, returning regular files whose allocated size is at least `minSize`.
    /// `skip` lists folders to leave out entirely (e.g. ~/Library). Packages are not entered.
    public static func walk(
        roots: [URL],
        minSize: Int64,
        skip: [URL] = [FileSizer.home.appendingPathComponent("Library")],
        extensions: Set<String>? = nil,
        progress: ((URL, Int) -> Void)? = nil,
        isCancelled: () -> Bool = { false }
    ) -> [WalkedFile] {
        let excl = Exclusions.current() + skip
        let fm = FileManager.default
        var out: [WalkedFile] = []
        var seenIDs = Set<UInt64>()
        var visited = 0
        for root in roots {
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: keys,
                                        options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                        errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in e {
                if isCancelled() { return out }
                visited += 1
                if visited % 500 == 0 { progress?(url, out.count) }
                let name = url.lastPathComponent
                let ext = url.pathExtension.lowercased()
                guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                if v.isSymbolicLink == true { continue }
                if v.isDirectory == true {
                    if skipNames.contains(name) || skipExtensions.contains(ext) || Exclusions.isExcluded(url, by: excl) {
                        e.skipDescendants()
                    }
                    continue
                }
                guard v.isRegularFile == true else { continue }
                if let extensions, !extensions.contains(ext) { continue }
                let alloc = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
                guard alloc >= minSize else { continue }
                if Exclusions.isExcluded(url, by: excl) { continue }
                let fid = v.fileIdentifier
                if let fid {
                    if seenIDs.contains(fid) { continue }
                    seenIDs.insert(fid)
                }
                out.append(WalkedFile(url: url, allocated: alloc, length: Int64(v.fileSize ?? 0),
                                      modified: v.contentModificationDate, created: v.creationDate, fileID: fid))
            }
        }
        return out
    }
}
