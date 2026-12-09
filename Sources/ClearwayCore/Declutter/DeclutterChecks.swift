import Foundation

/// Self-checks for the Declutter tools, run on temp-dir fixtures. Returns failure messages.
public enum DeclutterChecks {
    public static func run() -> [String] {
        var failures: [String] = []
        func check(_ ok: Bool, _ msg: String) { if !ok { failures.append("Declutter: " + msg) } }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("clearway-declutter-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        do { try fm.createDirectory(at: root, withIntermediateDirectories: true) } catch {
            return ["Declutter: couldn't create fixture folder"]
        }

        // MARK: Duplicates
        func write(_ name: String, _ data: Data) -> URL {
            let u = root.appendingPathComponent(name)
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: u.path, contents: data)
            return u
        }
        var base = Data(count: 2 * 1024 * 1024)
        base.withUnsafeMutableBytes { p in for i in 0..<p.count { p[i] = UInt8(truncatingIfNeeded: i &* 31 &+ 7) } }
        var tailDiff = base; tailDiff[tailDiff.count - 1] ^= 0xFF          // same size + same first 64 KB
        let a = write("a/photo.raw", base)
        _ = write("b/photo copy.raw", base)
        _ = write("c/photo-edit.raw", tailDiff)
        _ = write("d/other.bin", base.prefix(1_500_000))
        _ = write("e/small.txt", Data(repeating: 1, count: 1000))
        try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-86_400)], ofItemAtPath: a.path)

        let walked = HomeWalker.walk(roots: [root], minSize: DuplicateFinder.minimumSize, skip: [])
        check(walked.count == 4, "walker found \(walked.count) files ≥1 MB, expected 4")
        let groups = DuplicateFinder.find(walked)
        check(groups.count == 1, "expected 1 duplicate group, got \(groups.count)")
        if let g = groups.first {
            check(g.files.count == 2, "group should have 2 copies, has \(g.files.count)")
            check(g.kept?.url.lastPathComponent == "photo copy.raw", "newest copy should be kept, got \(g.kept?.name ?? "nil")")
            var sel = DuplicateFinder.defaultSelection(g)
            check(sel.count == 1 && !sel.contains(g.files[0].url), "default selection should be every copy but the kept one")
            sel = DuplicateFinder.toggle(g.files[0].url, in: g, selection: sel)
            check(sel.count == 1, "toggle must refuse to select every copy")
            check(DuplicateFinder.keepsOne([g], selection: sel), "selection must keep one copy")
            sel = DuplicateFinder.toggle(g.files[1].url, in: g, selection: sel)
            sel = DuplicateFinder.toggle(g.files[0].url, in: g, selection: sel)
            check(sel == [g.files[0].url], "after deselecting, the kept copy can be selected instead")
        }

        // MARK: Leftovers
        let lib = root.appendingPathComponent("Library")
        for p in ["Application Support/org.departed.tool", "Caches/com.example.kept", "Caches/org.departed.tool.ShipIt",
                  "Containers/com.example.kept.Share", "Application Support/KeptApp", "Saved Application State/org.departed.tool.savedState",
                  "Group Containers/ABCDE12345.com.lonely.shared"] {
            try? fm.createDirectory(at: lib.appendingPathComponent(p), withIntermediateDirectories: true)
        }
        for p in ["Preferences/org.departed.tool.plist", "Preferences/com.example.kept.plist", "Preferences/com.example.kept.helper.plist",
                  "Preferences/com.example.keptother.plist", "Preferences/com.apple.finder.plist", "Preferences/.GlobalPreferences.plist",
                  "Cookies/com.example.kept.binarycookies", "LaunchAgents/com.example.kept.agent.plist", "LaunchAgents/com.solo.updater.plist"] {
            _ = write("Library/" + p, Data([0]))
        }
        let related = Set(LeftoverMatcher.relatedURLs(bundleID: "com.example.kept", appName: "KeptApp", library: lib).map { $0.0.lastPathComponent })
        let wantRelated: Set<String> = ["com.example.kept", "com.example.kept.Share", "KeptApp", "com.example.kept.plist",
                                        "com.example.kept.helper.plist", "com.example.kept.binarycookies", "com.example.kept.agent.plist"]
        check(related == wantRelated, "related files mismatch: \(related.sorted())")
        check(!related.contains("com.example.keptother.plist"), "a different id sharing a prefix must not match")

        let left = LeftoverMatcher.leftovers(library: lib, installed: ["com.example.kept", "com.apple.finder"], isInstalled: { _ in false })
        check(Set(left.keys) == ["org.departed.tool"], "leftover ids: \(left.keys.sorted())")
        check(left["com.example.keptother"] == nil, "ids from an installed app's vendor must not be leftovers")
        check(left["org.departed.tool"]?.count == 4, "org.departed.tool should group 4 items (incl. ShipIt cache), has \(left["org.departed.tool"]?.count ?? 0)")
        check(left.keys.allSatisfy { !$0.hasPrefix("com.apple.") }, "Apple ids must be ignored")
        check(left["com.solo.updater"] == nil && left["com.lonely.shared"] == nil, "agent/group-container-only ids must not be reported")
        let viaLS = LeftoverMatcher.leftovers(library: lib, installed: ["com.example.kept"], isInstalled: { $0 == "org.departed.tool" })
        check(viaLS["org.departed.tool"] == nil, "ids Launch Services knows must not be leftovers")
        check(LeftoverMatcher.bundleID(fromItem: "group.com.foo.bar", location: .groupContainers) == "com.foo.bar", "group. prefix stripping")
        check(LeftoverMatcher.bundleID(fromItem: "Google", location: .applicationSupport) == nil, "plain names aren't bundle ids")
        check(LeftoverMatcher.displayName(for: "com.example.SuperApp.mac") == "SuperApp", "display name")

        // MARK: Kinds
        let kinds: [(String, FileKind)] = [("Installer.dmg", .diskImage), ("backup.tar.gz", .archive), ("clip.MOV", .video),
                                           ("song.flac", .audio), ("IMG_1.HEIC", .image), ("report.pdf", .document),
                                           ("Setup.pkg", .installer), ("blob", .other), ("thing.xyz", .other)]
        for (n, k) in kinds { check(FileKind.classify(name: n) == k, "\(n) classified as \(FileKind.classify(name: n)), expected \(k)") }

        // MARK: Photo clustering (pure)
        let pts: [Float] = [0, 0.1, 0.2, 5, 5.1, 9]
        let clusters = PhotoScanner.cluster(count: pts.count, threshold: 0.35) { abs(pts[$0] - pts[$1]) }
        check(clusters == [[0, 1, 2], [3, 4]], "photo clusters: \(clusters)")
        let ranked = PhotoScanner.ranked([PhotoItem(url: URL(fileURLWithPath: "/a"), size: 10, date: nil, pixels: 100),
                                          PhotoItem(url: URL(fileURLWithPath: "/b"), size: 5, date: nil, pixels: 400)])
        check(ranked.first?.url.path == "/b", "largest resolution photo should be kept")

        // MARK: Cloud naming
        check(CloudScanner.describe(folder: "GoogleDrive-me@example.com").0 == "Google Drive · me@example.com", "cloud provider label")
        return failures
    }
}
