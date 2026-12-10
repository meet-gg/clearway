import Foundation

/// Measures real on-disk (allocated) sizes. Never follows symlinks, honours exclusions.
public enum FileSizer {
    static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
        .contentModificationDateKey, .isPackageKey,
    ]

    public static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// Expands "~/x" to the user's home.
    public static func url(_ path: String) -> URL {
        if path.hasPrefix("~/") { return home.appendingPathComponent(String(path.dropFirst(2))) }
        if path == "~" { return home }
        return URL(fileURLWithPath: path)
    }

    /// True if the item exists and may be read without a privacy prompt (see `Access`).
    public static func exists(_ url: URL) -> Bool {
        Access.mayRead(url) && FileManager.default.fileExists(atPath: url.path)
    }

    /// Allocated size of a single file (not recursive).
    public static func fileSize(_ url: URL) -> Int64 {
        guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return 0 }
        return Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
    }

    /// Recursive allocated size. Returns 0 for missing or unreadable paths.
    public static func size(of url: URL, excluding: [URL] = Exclusions.current()) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard Access.mayRead(url), fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if Exclusions.isExcluded(url, by: excluding) { return 0 }
        if let v = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]), v.isSymbolicLink == true { return 0 }
        if !isDir.boolValue { return fileSize(url) }
        return treeSize(url.path, excluding: excluding.map { $0.standardizedFileURL.path })
    }

    /// Fast recursive walk with fts(3), like `du`: allocated blocks (so sparse files count their real size),
    /// no symlinks followed, no crossing into other volumes. Directories in `excluding` are skipped.
    static func treeSize(_ path: String, excluding: [String]) -> Int64 {
        var total: Int64 = 0
        guard let root = strdup(path) else { return 0 }
        defer { free(root) }
        var argv: [UnsafeMutablePointer<CChar>?] = [root, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return 0 }
        defer { fts_close(fts) }
        while let ent = fts_read(fts) {
            switch Int32(ent.pointee.fts_info) {
            case FTS_D:
                let p = String(cString: ent.pointee.fts_path)
                if !Access.mayRead(p) || (!excluding.isEmpty && excluding.contains(where: { p == $0 || p.hasPrefix($0 + "/") })) {
                    fts_set(fts, ent, FTS_SKIP)
                }
            case FTS_F, FTS_DEFAULT:
                if let st = ent.pointee.fts_statp { total += Int64(st.pointee.st_blocks) * 512 }
            default:
                break
            }
        }
        return total
    }

    /// Sizes the direct children of a folder concurrently.
    public static func childSizes(of url: URL, includeHidden: Bool = true) async -> [FoundFile] {
        let opts: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
        guard Access.mayRead(url),
              let all = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: opts) else { return [] }
        let children = all.filter { Access.mayRead($0) }
        let excl = Exclusions.current()
        return await withTaskGroup(of: FoundFile?.self) { group in
            for child in children {
                group.addTask {
                    if Exclusions.isExcluded(child, by: excl) { return nil }
                    let v = try? child.resourceValues(forKeys: Set(keys))
                    if v?.isSymbolicLink == true { return nil }
                    let isDir = v?.isDirectory ?? false
                    let s = isDir ? size(of: child, excluding: excl) : fileSize(child)
                    return FoundFile(url: child, size: s, modified: v?.contentModificationDate, isDirectory: isDir)
                }
            }
            var out: [FoundFile] = []
            for await f in group { if let f { out.append(f) } }
            return out.sorted { $0.size > $1.size }
        }
    }

    /// Turns a list of paths into FoundFiles, skipping missing ones. Runs concurrently.
    public static func found(_ urls: [URL]) async -> [FoundFile] {
        let excl = Exclusions.current()
        return await withTaskGroup(of: FoundFile?.self) { group in
            for u in urls {
                group.addTask {
                    guard exists(u), !Exclusions.isExcluded(u, by: excl) else { return nil }
                    let v = try? u.resourceValues(forKeys: Set(keys))
                    let isDir = v?.isDirectory ?? false
                    let s = size(of: u, excluding: excl)
                    guard s > 0 else { return nil }
                    return FoundFile(url: u, size: s, modified: v?.contentModificationDate, isDirectory: isDir)
                }
            }
            var out: [FoundFile] = []
            for await f in group { if let f { out.append(f) } }
            return out.sorted { $0.size > $1.size }
        }
    }

    /// Spotlight "last used" date, if indexed.
    public static func lastUsed(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}
