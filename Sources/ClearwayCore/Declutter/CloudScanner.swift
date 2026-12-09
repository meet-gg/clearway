import Foundation

/// Files from one cloud service that are stored locally but already safe online.
public struct CloudProviderResult: Identifiable, Hashable, Sendable {
    public var id: String { root.path }
    public let name: String
    public let symbol: String
    public let root: URL
    public var files: [FoundFile]
    public var size: Int64 { files.reduce(0) { $0 + $1.size } }
}

public struct EvictOutcome: Sendable {
    public var freed: Int64 = 0
    public var evicted: [URL] = []
    public var failures: [(URL, String)] = []
}

public enum CloudScanner {
    /// Files smaller than this aren't listed (they free next to nothing).
    public static let minimumSize: Int64 = 256 * 1024

    /// iCloud Drive plus every File Provider domain under ~/Library/CloudStorage.
    public static func providerRoots() -> [(name: String, symbol: String, url: URL)] {
        let lib = FileSizer.home.appendingPathComponent("Library")
        var out: [(String, String, URL)] = []
        let mobile = lib.appendingPathComponent("Mobile Documents")
        if FileSizer.exists(mobile) { out.append(("iCloud Drive", "icloud", mobile)) }
        let cs = lib.appendingPathComponent("CloudStorage")
        let items = (try? FileManager.default.contentsOfDirectory(at: cs, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            let (name, symbol) = describe(folder: item.lastPathComponent)
            out.append((name, symbol, item))
        }
        return out
    }

    /// "GoogleDrive-me@x.com" → ("Google Drive · me@x.com", symbol).
    public static func describe(folder: String) -> (String, String) {
        let parts = folder.split(separator: "-", maxSplits: 1).map(String.init)
        let key = parts.first ?? folder
        let account = parts.count > 1 ? parts[1] : nil
        let names: [String: String] = ["GoogleDrive": "Google Drive", "Dropbox": "Dropbox", "OneDrive": "OneDrive", "Box": "Box", "pCloud": "pCloud", "ProtonDrive": "Proton Drive"]
        let base = names[key] ?? key
        let label = account.map { "\(base) · \($0)" } ?? base
        return (label, key == "Dropbox" ? "shippingbox" : "externaldrive.badge.icloud")
    }

    static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isUbiquitousItemKey,
        .ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsUploadedKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentModificationDateKey,
    ]

    /// True for a file that is synced, fully uploaded and currently has a full local copy.
    public static func isEvictable(_ v: URLResourceValues) -> Bool {
        guard v.isUbiquitousItem == true, v.ubiquitousItemDownloadingStatus == .current else { return false }
        // iCloud reports upload state; File Provider domains may leave it nil.
        if let up = v.ubiquitousItemIsUploaded, up == false { return false }
        return true
    }

    /// Lists local copies that can be made online-only.
    public static func scan(progress: ((String) -> Void)? = nil, isCancelled: () -> Bool = { false }) -> [CloudProviderResult] {
        let excl = Exclusions.current()
        var results: [CloudProviderResult] = []
        for (name, symbol, root) in providerRoots() {
            progress?(name)
            var files: [FoundFile] = []
            guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                         errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in e {
                if isCancelled() { return results }
                guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isSymbolicLink != true else { continue }
                if Exclusions.isExcluded(url, by: excl) { if v.isDirectory == true { e.skipDescendants() }; continue }
                let isPackage = v.isDirectory == true && (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
                if v.isDirectory == true && !isPackage { continue }
                guard isEvictable(v) else { continue }
                let size = isPackage ? FileSizer.size(of: url, excluding: excl) : Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
                guard size >= minimumSize else { continue }
                files.append(FoundFile(url: url, size: size, modified: v.contentModificationDate, isDirectory: isPackage))
            }
            results.append(CloudProviderResult(name: name, symbol: symbol, root: root, files: files.sorted { $0.size > $1.size }))
        }
        return results
    }

    /// Removes local copies, keeping the files in the cloud. Never deletes anything.
    public static func makeOnlineOnly(_ files: [FoundFile]) -> EvictOutcome {
        var out = EvictOutcome()
        let excl = Exclusions.current()
        for f in files {
            if Exclusions.isExcluded(f.url, by: excl) { out.failures.append((f.url, "Excluded")); continue }
            guard let v = try? f.url.resourceValues(forKeys: Set(keys)), isEvictable(v) else {
                out.failures.append((f.url, "Not fully synced")); continue
            }
            do {
                try FileManager.default.evictUbiquitousItem(at: f.url)
                out.evicted.append(f.url)
                out.freed += f.size
            } catch {
                out.failures.append((f.url, error.localizedDescription))
            }
        }
        return out
    }
}
