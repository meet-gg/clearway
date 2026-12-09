import Foundation
import AppKit

/// A file that belongs to an app, with the Library folder it lives in.
public struct RelatedFile: Identifiable, Hashable, Sendable {
    public var id: URL { file.url }
    public var file: FoundFile
    public var location: LibraryLocation
    public init(file: FoundFile, location: LibraryLocation) { self.file = file; self.location = location }
}

/// An installed third-party app and the data it keeps in ~/Library.
public struct UninstallableApp: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let bundleID: String
    public let version: String
    public let isAppStore: Bool
    public let appSize: Int64
    public let lastOpened: Date?
    public var related: [RelatedFile]

    public var dataSize: Int64 { related.reduce(0) { $0 + $1.file.size } }
    public var total: Int64 { appSize + dataSize }
}

/// Bundle-id-named data left behind by an app that's no longer installed.
public struct LeftoverGroup: Identifiable, Hashable, Sendable {
    public var id: String { bundleID }
    public let bundleID: String
    public let name: String
    public var files: [RelatedFile]
    public var size: Int64 { files.reduce(0) { $0 + $1.file.size } }
}

public enum AppScanner {
    public static var appFolders: [URL] {
        [URL(fileURLWithPath: "/Applications"), FileSizer.home.appendingPathComponent("Applications")]
    }

    /// .app bundles at depth 1, plus one level of subfolders (e.g. /Applications/Utilities).
    public static func appBundles(in folders: [URL] = appFolders) -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        for folder in folders {
            guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for item in items {
                if item.pathExtension == "app" { out.append(item); continue }
                guard (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
                let sub = (try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                out.append(contentsOf: sub.filter { $0.pathExtension == "app" })
            }
        }
        return out
    }

    /// Bundle ids of every installed app, Apple's included (used to decide what counts as a leftover).
    public static func allInstalledIDs() -> Set<String> {
        let folders = appFolders + [URL(fileURLWithPath: "/System/Applications"), URL(fileURLWithPath: "/System/Applications/Utilities")]
        return Set(appBundles(in: folders).compactMap { Bundle(url: $0)?.bundleIdentifier })
    }

    static func shouldSkip(_ id: String) -> Bool {
        let own = Bundle.main.bundleIdentifier ?? "app.clearway"
        return id.hasPrefix("com.apple.") || id == own || id.lowercased().contains("clearway")
    }

    /// Scans third-party apps with their sizes and related files. Runs concurrently.
    public static func scanApps(progress: (@Sendable (String) -> Void)? = nil) async -> [UninstallableApp] {
        let bundles = appBundles()
        let excl = Exclusions.current()
        return await withTaskGroup(of: UninstallableApp?.self) { group in
            for url in bundles {
                group.addTask {
                    guard let b = Bundle(url: url), let id = b.bundleIdentifier, !shouldSkip(id) else { return nil }
                    if Exclusions.isExcluded(url, by: excl) { return nil }
                    let info = b.infoDictionary ?? [:]
                    let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent
                    progress?(name)
                    let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String) ?? "–"
                    let mas = FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path)
                    let related = relatedFiles(bundleID: id, appName: url.deletingPathExtension().lastPathComponent, excluding: excl)
                    return UninstallableApp(url: url, name: name, bundleID: id, version: version, isAppStore: mas,
                                        appSize: FileSizer.size(of: url, excluding: excl),
                                        lastOpened: FileSizer.lastUsed(url), related: related)
                }
            }
            var out: [UninstallableApp] = []
            for await a in group { if let a { out.append(a) } }
            return out.sorted { $0.total > $1.total }
        }
    }

    public static func relatedFiles(bundleID: String, appName: String?, excluding excl: [URL] = Exclusions.current()) -> [RelatedFile] {
        LeftoverMatcher.relatedURLs(bundleID: bundleID, appName: appName).compactMap { url, loc in
            guard !Exclusions.isExcluded(url, by: excl) else { return nil }
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .isSymbolicLinkKey])
            if v?.isSymbolicLink == true { return nil }
            let size = FileSizer.size(of: url, excluding: excl)
            return RelatedFile(file: FoundFile(url: url, size: size, modified: v?.contentModificationDate, isDirectory: v?.isDirectory ?? false), location: loc)
        }
        .sorted { $0.file.size > $1.file.size }
    }

    /// Leftover data from apps that are gone.
    public static func scanLeftovers() -> [LeftoverGroup] {
        let installed = allInstalledIDs()
        let excl = Exclusions.current()
        let groups = LeftoverMatcher.leftovers(installed: installed) { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
        }
        return groups.compactMap { id, items -> LeftoverGroup? in
            let files = items.compactMap { url, loc -> RelatedFile? in
                guard !Exclusions.isExcluded(url, by: excl) else { return nil }
                let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
                let size = FileSizer.size(of: url, excluding: excl)
                return RelatedFile(file: FoundFile(url: url, size: size, modified: v?.contentModificationDate, isDirectory: v?.isDirectory ?? false), location: loc)
            }
            guard !files.isEmpty, files.contains(where: { $0.file.size > 0 }) else { return nil }
            return LeftoverGroup(bundleID: id, name: LeftoverMatcher.displayName(for: id), files: files.sorted { $0.file.size > $1.file.size })
        }
        .sorted { $0.size > $1.size }
    }
}
