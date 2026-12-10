import Foundation
import CoreGraphics

/// Self-checks for the Storage group. Returns failure messages; empty means everything passed.
public enum StorageChecks {
    public static func run() -> [String] {
        var f: [String] = []
        f += treemapChecks()
        f += ruleChecks()
        f += parserChecks()
        f += accessChecks()
        return f
    }

    static func accessChecks() -> [String] {
        var f: [String] = []
        func expect(_ ok: Bool, _ name: String) { if !ok { f.append(name) } }
        // AI tools: never offer what's needed
        expect(CleanupRules.oldVersionFolders(["2.1.334"]).isEmpty, "single version kept")
        expect(CleanupRules.oldVersionFolders(["2.1.300", "2.1.334", "2.1.99"]) == ["2.1.300", "2.1.99"], "old versions offered, newest kept")
        expect(CleanupRules.oldVersionFolders(["1.0", "2.0"], keep: ["1.0"]).isEmpty, "kept version not offered")
        let manifest = #"{"version":2,"plugins":{"kit@m":[{"scope":"project","installPath":"/p/cache/m/kit/3.1.0"},{"scope":"user","installPath":"/p/cache/m/kit/3.6.0"}]}}"#
        let inUse = CleanupRules.pluginPathsInUse(json: Data(manifest.utf8))
        expect(inUse.contains("/p/cache/m/kit/3.1.0") && inUse.contains("/p/cache/m/kit/3.6.0"), "plugin versions in use, incl. project scope")
        let home = FileSizer.home
        expect(CleanupRules.touchesProtectedAIData(home.appendingPathComponent("Library/Application Support/Code/User/globalStorage")), "VS Code user data protected")
        expect(CleanupRules.touchesProtectedAIData(home.appendingPathComponent(".gemini/antigravity/brain")), "agent memory protected")
        expect(!CleanupRules.touchesProtectedAIData(home.appendingPathComponent("Library/Application Support/Antigravity/Partitions/hub/Cache")), "partition cache allowed")
        expect(CleanupRules.rule(CleanupRules.aiSessionsID)?.critical == true && CleanupRules.rule(CleanupRules.aiVMsID)?.critical == true
               && CleanupRules.rule(CleanupRules.aiCachesID)?.critical == false, "critical flags")
        // Access gate: other apps' data needs Full Disk Access; personal folders only in quiet mode
        let h = FileSizer.home.path
        expect(Access.isAppData(h + "/Library/Containers/com.docker.docker/Data"), "containers are app data")
        expect(!Access.isAppData(h + "/Library/Containers/dev.clearway.mac/Data"), "own container allowed")
        expect(!Access.isAppData(h + "/Library/Caches/com.foo"), "caches aren't app data")
        expect(Access.isUserFolder(h + "/Documents/x") && Access.isUserFolder("/Volumes/USB/x") && !Access.isUserFolder(h + "/Developer/x"), "user folders")
        if !Access.hasFullDiskAccess {
            expect(Access.mayRead(h + "/Documents/x"), "user-started tools may read Documents")
            expect(!Access.$quiet.withValue(true) { Access.mayRead(h + "/Documents/x") }, "automatic scans skip Documents")
            expect(!Access.mayRead(h + "/Library/Containers/com.docker.docker"), "no app data without Full Disk Access")
        }
        // Tool cleanups: parsers for brew / docker / simctl output.
        expect(ToolCleanups.parseSize("34.6MB") == 34_600_000 && ToolCleanups.parseSize("1.1GB (47%)") == 1_100_000_000
               && ToolCleanups.parseSize("512kB") == 512_000 && ToolCleanups.parseSize("0B") == 0, "tool size parsing")
        let brewOut = "Would remove: /opt/homebrew/Cellar/node/22.1.0 (2,345 files, 81.2MB)\nWould remove: /Users/x/Library/Caches/Homebrew/wget--1.24.bottle.tar.gz (1.5MB)\n==> This operation would free approximately 82.7MB of disk space."
        let brew = ToolCleanups.parseBrewDryRun(brewOut)
        expect(brew.count == 2 && brew[0].path == "/opt/homebrew/Cellar/node/22.1.0" && brew[0].size == 81_200_000 && brew[1].size == 1_500_000, "brew dry-run parsing")
        let df = """
        {"Active":"2","Reclaimable":"1.2GB (52%)","Size":"2.3GB","TotalCount":"5","Type":"Images"}
        {"Active":"0","Reclaimable":"10MB (100%)","Size":"10MB","TotalCount":"3","Type":"Containers"}
        {"Active":"1","Reclaimable":"500MB (90%)","Size":"550MB","TotalCount":"2","Type":"Local Volumes"}
        {"Active":"0","Reclaimable":"0B","Size":"0B","TotalCount":"0","Type":"Build Cache"}
        """
        let dock = ToolCleanups.parseDockerDF(df)
        expect(dock.count == 2 && !dock.contains { $0.type.lowercased().contains("volume") } && dock[0].size == 1_200_000_000, "docker df parsing never offers volumes")
        let sims = ToolCleanups.parseUnavailableSimulators(#"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-16-0":[{"udid":"AAA","name":"iPhone 14","isAvailable":false}],"iOS-18":[{"udid":"BBB","name":"iPhone 16","isAvailable":true}]}}"#)
        expect(sims.count == 1 && sims[0].udid == "AAA", "unavailable simulators parsing")
        expect(ToolCommand(program: "/usr/local/bin/docker", args: ["system", "prune", "-a", "-f"]).display == "docker system prune -a", "tool command display")
        expect(ToolCleanups.installerAppName("Clearway-0.2.0-arm64.dmg") == "clearway" && ToolCleanups.installerAppName("Visual Studio Code.dmg") == "visualstudiocode"
               && ToolCleanups.installerAppName("googlechrome.dmg") == "googlechrome", "installer name matching")
        let now = Date()
        let copies = [
            ToolCleanups.AppCopy(url: URL(fileURLWithPath: "/Applications/Foo.app"), bundleID: "a.foo", version: "1.0", modified: now),
            ToolCleanups.AppCopy(url: URL(fileURLWithPath: "/Users/x/Downloads/Foo.app"), bundleID: "a.foo", version: "2.0", modified: now),
            ToolCleanups.AppCopy(url: URL(fileURLWithPath: "/Users/x/Downloads/Bar.app"), bundleID: "a.bar", version: "1.0", modified: now),
            ToolCleanups.AppCopy(url: URL(fileURLWithPath: "/Users/x/Desktop/Baz 1.app"), bundleID: "a.baz", version: "1.0", modified: now),
            ToolCleanups.AppCopy(url: URL(fileURLWithPath: "/Users/x/Downloads/Baz.app"), bundleID: "a.baz", version: "1.5", modified: now),
        ]
        let xcodes = [
            ToolCleanups.AppCopy(url: URL(fileURLWithPath: "/Applications/Xcode_16.1.app"), bundleID: "com.apple.dt.Xcode", version: "16.1", modified: now),
            ToolCleanups.AppCopy(url: URL(fileURLWithPath: "/Applications/Xcode_16.2.app"), bundleID: "com.apple.dt.Xcode", version: "16.2", modified: now),
        ]
        // A slow tool check doesn't hold up the scan: it reports "pending", then the next scan has the result.
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var first = "", second = 0, firstTook = 0.0
        Task.detached {
            let slow: @Sendable () async -> ([FoundFile], String?, [URL: String], ToolCommand?) = {
                try? await Task.sleep(for: .milliseconds(600))
                return ([FoundFile(url: URL(fileURLWithPath: "/tmp/x"), size: 1)], nil, [:], nil)
            }
            let t0 = Date()
            let a = await ToolCleanups.cached("qa-slow", deadline: 0.1, pending: "pending", slow)
            firstTook = Date().timeIntervalSince(t0)
            try? await Task.sleep(for: .milliseconds(900))
            let b = await ToolCleanups.cached("qa-slow", deadline: 0.1, pending: "pending", slow)
            first = a.1 ?? ""; second = b.0.count
            sem.signal()
        }
        sem.wait()
        ToolCleanups.invalidate()
        expect(first == "pending" && firstTook < 0.4 && second == 1, "slow tool checks finish in the background (first answer after \(String(format: "%.2f", firstTook))s)")
        expect(ToolCleanups.extraCopies(xcodes).isEmpty, "side-by-side versions in /Applications are never offered")
        let extra = ToolCleanups.extraCopies(copies).map(\.0.url.path).sorted()
        expect(extra == ["/Users/x/Desktop/Baz 1.app", "/Users/x/Downloads/Foo.app"], "duplicate apps keep the /Applications copy, else the newest version")
        expect(CleanupRules.all.contains { $0.id == CleanupRules.dockerPruneID && $0.safety == .review }, "docker prune needs review")
        expect(SystemLeftovers.aerialsInUse(indexPlist: #"{ Provider = "com.apple.wallpaper.choice.aerials" }"#)
               && !SystemLeftovers.aerialsInUse(indexPlist: #"{ Provider = "com.apple.wallpaper.choice.image" }"#), "aerial wallpaper in use detection")
        expect(SystemLeftovers.launchProgram(["ProgramArguments": ["/Applications/Gone.app/Contents/MacOS/helper", "--x"]]) == "/Applications/Gone.app/Contents/MacOS/helper"
               && SystemLeftovers.launchProgram(["BundleProgram": "Contents/MacOS/x"]) == nil
               && SystemLeftovers.launchProgram(["ProgramArguments": ["sh", "-c", "x"]]) == nil, "launch item program detection")
        expect(CleanupRules.isMacOSInstaller("Install macOS Sequoia.app") && !CleanupRules.isMacOSInstaller("Installer.app"), "macOS installer names")
        expect(CleanupRules.isDependencyFolder("node_modules", contains: { _ in false }) && CleanupRules.isDependencyFolder(".venv", contains: { $0 == "pyvenv.cfg" })
               && !CleanupRules.isDependencyFolder("env", contains: { _ in false }), "dependency folders")
        expect(CleanupRules.isIdleProject(lastChange: Date().addingTimeInterval(-100 * 86400)) && !CleanupRules.isIdleProject(lastChange: Date()), "idle projects")
        return f
    }

    static func treemapChecks() -> [String] {
        var f: [String] = []
        let cases: [([Double], CGRect)] = [
            ([6, 6, 4, 3, 2, 2, 1], CGRect(x: 0, y: 0, width: 600, height: 400)),
            ([100], CGRect(x: 10, y: 20, width: 300, height: 50)),
            ([1, 1, 1, 1], CGRect(x: 0, y: 0, width: 100, height: 100)),
            ([500, 1, 0.5, 30, 0, 12, 7, 7, 7, 900, 2], CGRect(x: 5, y: 5, width: 1000, height: 300)),
            ((1...60).map { Double($0 * $0) }, CGRect(x: 0, y: 0, width: 400, height: 900)),
        ]
        for (n, (sizes, bounds)) in cases.enumerated() {
            let rects = Treemap.squarify(sizes: sizes, in: bounds)
            if rects.count != sizes.count { f.append("treemap \(n): \(rects.count) rects for \(sizes.count) sizes"); continue }
            let total = sizes.reduce(0) { $0 + max(0, $1) }
            let boundsArea = Double(bounds.width * bounds.height)
            var sumArea = 0.0
            for (i, r) in rects.enumerated() {
                let eps: CGFloat = 0.01
                if r.minX < bounds.minX - eps || r.minY < bounds.minY - eps || r.maxX > bounds.maxX + eps || r.maxY > bounds.maxY + eps {
                    f.append("treemap \(n): rect \(i) \(r) outside \(bounds)")
                }
                let expected = max(0, sizes[i]) / total * boundsArea
                let area = Double(r.width * r.height)
                sumArea += area
                if abs(area - expected) > max(0.5, expected * 0.001) {
                    f.append("treemap \(n): rect \(i) area \(area) expected \(expected)")
                }
            }
            if abs(sumArea - boundsArea) > 1 { f.append("treemap \(n): areas sum \(sumArea) != \(boundsArea)") }
            // No overlaps between non-empty rects.
            for i in rects.indices { for j in rects.indices where j > i {
                let inter = rects[i].intersection(rects[j])
                if !inter.isNull, inter.width > 0.01, inter.height > 0.01 { f.append("treemap \(n): rects \(i) and \(j) overlap") }
            } }
        }
        if Treemap.squarify(sizes: [], in: CGRect(x: 0, y: 0, width: 10, height: 10)).count != 0 { f.append("treemap: empty input") }
        if Treemap.squarify(sizes: [0, 0], in: CGRect(x: 0, y: 0, width: 10, height: 10)).contains(where: { $0.width * $0.height > 0 }) {
            f.append("treemap: zero sizes should give empty rects")
        }
        // Squarified aspect ratios should stay reasonable for equal sizes.
        let sq = Treemap.squarify(sizes: [1, 1, 1, 1], in: CGRect(x: 0, y: 0, width: 100, height: 100))
        if sq.contains(where: { max($0.width / $0.height, $0.height / $0.width) > 1.01 }) { f.append("treemap: four equal items should be squares") }
        return f
    }

    static func ruleChecks() -> [String] {
        var f: [String] = []
        // Claude builds: keep active + newest, numeric ordering (2.1.10 > 2.1.9).
        let v = ["2.1.9", "2.1.10", "2.1.335", "2.1.340", "2.1.336"]
        let r1 = Set(CleanupRules.claudeBuildsToRemove(versions: v, active: "2.1.336"))
        if r1 != ["2.1.9", "2.1.10", "2.1.335"] { f.append("claude builds keep-rule: got \(r1.sorted())") }
        let r2 = Set(CleanupRules.claudeBuildsToRemove(versions: v, active: "2.1.340"))
        if r2.contains("2.1.340") || r2.count != 4 { f.append("claude builds active==newest: got \(r2.sorted())") }
        if !CleanupRules.claudeBuildsToRemove(versions: ["2.1.1"], active: nil).isEmpty { f.append("claude builds: single version must be kept") }
        let r3 = CleanupRules.claudeBuildsToRemove(versions: ["1.0.2", "1.0.10"], active: nil)
        if r3 != ["1.0.2"] { f.append("claude builds numeric order: got \(r3)") }

        // Obsolete extensions JSON.
        let json = Data(#"{"anthropic.claude-code-2.1.336-darwin-arm64":true,"ms-python.python-1.0":false,"../evil":true}"#.utf8)
        let names = CleanupRules.obsoleteExtensionNames(json: json)
        if names != ["anthropic.claude-code-2.1.336-darwin-arm64"] { f.append("obsolete extensions: got \(names)") }
        if !CleanupRules.obsoleteExtensionNames(json: Data("nope".utf8)).isEmpty { f.append("obsolete extensions: bad JSON should give nothing") }

        // Caches.
        for bad in ["CloudKit", "com.apple.bird", "com.apple.Spotlight", "Homebrew", "Yarn", "pip", "com.apple.akd"] where CleanupRules.isCleanableCache(name: bad) {
            f.append("cache \(bad) should be skipped")
        }
        for ok in ["com.google.Chrome", "com.microsoft.VSCode.ShipIt", "ms-playwright"] where !CleanupRules.isCleanableCache(name: ok) {
            f.append("cache \(ok) should be offered")
        }

        // Sessions / worktrees.
        let now = Date()
        if !CleanupRules.isStaleSession(modified: now.addingTimeInterval(-91 * 86400), days: 90, now: now) { f.append("session 91 days should be stale") }
        if CleanupRules.isStaleSession(modified: now.addingTimeInterval(-10 * 86400), days: 90, now: now) { f.append("session 10 days should be kept") }
        if !CleanupRules.isWorktreeRecent(modified: now.addingTimeInterval(-3600), now: now) { f.append("worktree 1h old should be recent") }
        if CleanupRules.isWorktreeRecent(modified: now.addingTimeInterval(-2 * 86400), now: now) { f.append("worktree 2 days old should not be recent") }
        if CleanupRules.uncommittedCount(porcelain: " M a.swift\n?? b.txt\n\n") != 2 { f.append("porcelain count") }

        // Misc.
        if !CleanupRules.isIOSUpdateFolder("iPhone Software Updates") || CleanupRules.isIOSUpdateFolder("Music") { f.append("iOS update folder match") }
        if CleanupRules.ollamaModelsPath(env: ["OLLAMA_MODELS": "/Volumes/X/models"]) != "/Volumes/X/models" { f.append("OLLAMA_MODELS not honoured") }
        if CleanupRules.huggingFaceHubPath(env: ["HF_HOME": "/hf"]) != "/hf/hub" { f.append("HF_HOME not honoured") }
        if Set(CleanupRules.all.map(\.id)).count != CleanupRules.all.count { f.append("duplicate rule ids") }
        if CleanupRules.rule(CleanupRules.trashID)?.safety != .review { f.append("Trash must be Review") }
        return f
    }

    static func parserChecks() -> [String] {
        var f: [String] = []
        let swap = "vm.swapusage: total = 2048.00M  used = 1024.50M  free = 1023.50M  (encrypted)"
        if LibraryClassifier.swapUsed(sysctlOutput: swap) != Int64(1024.5 * 1024 * 1024) { f.append("swap used parse") }
        if LibraryClassifier.swapTotal(sysctlOutput: swap) != 2048 * 1024 * 1024 { f.append("swap total parse") }
        let tm = "Snapshots for disk /:\ncom.apple.TimeMachine.2026-12-01-101010.local\ncom.apple.TimeMachine.2026-12-02-101010.local\n"
        if LibraryClassifier.snapshotCount(tmutilOutput: tm) != 2 { f.append("tmutil snapshot count") }
        if LibraryClassifier.kind(forTopLevel: "Caches") != .safe { f.append("Caches should be safe") }
        if LibraryClassifier.kind(forTopLevel: "Mail") != .personal { f.append("Mail should be personal") }
        if LibraryClassifier.kind(forTopLevel: "Application Support") != .appData { f.append("Application Support should be app data") }
        if LibraryClassifier.kind(forTopLevel: "Biome") != .managed { f.append("Biome should be managed") }
        let g = StorageSnapshot.growth(previous: ["/a": 100, "/b": 500], current: ["/a": 300, "/b": 400, "/c": 9])
        if g.count != 1 || g.first?.path != "/a" || g.first?.delta != 200 { f.append("snapshot growth") }
        let old = MapEntry(url: URL(fileURLWithPath: "/x"), size: 1, newest: Date().addingTimeInterval(-400 * 86400), isDirectory: true)
        if !old.isUnused() { f.append("400-day-old folder should be unused") }
        return f
    }
}
