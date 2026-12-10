import Foundation
import ClearwayCore

// Runs every area's self-checks. Exit code is non-zero if any fail.
var failures: [String] = []
func check(_ name: String, _ results: [String]) {
    print(results.isEmpty ? "✓ \(name)" : "✗ \(name)")
    for r in results { print("    - \(r)") }
    failures += results
}

// `ClearwayChecks --e2e-update <Clearway.zip> <empty dir>`: end-to-end test of updating in place.
// Installs an "old" copy (version 0.0.1) in <dir>, then runs the real update path on it
// (prepare + installer script) and checks exactly one, newer, validly signed app remains.
if let i = CommandLine.arguments.firstIndex(of: "--e2e-update"), i + 2 < CommandLine.arguments.count {
    let zip = URL(fileURLWithPath: CommandLine.arguments[i + 1])
    let dir = URL(fileURLWithPath: CommandLine.arguments[i + 2])
    func fail(_ m: String) -> Never { print("FAIL e2e-update: \(m)"); exit(1) }
    let fm = FileManager.default
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let target = dir.appendingPathComponent("Clearway.app")
    // 1. An old installed copy.
    let seed = dir.appendingPathComponent(".seed")
    guard Shell.run("/usr/bin/ditto", ["-x", "-k", zip.path, seed.path]).ok else { fail("can't unzip") }
    try? fm.removeItem(at: target)
    do { try fm.moveItem(at: seed.appendingPathComponent("Clearway.app"), to: target) } catch { fail("seed: \(error)") }
    try? fm.removeItem(at: seed)
    let plist = target.appendingPathComponent("Contents/Info.plist").path
    Shell.run("/usr/libexec/PlistBuddy", ["-c", "Set :CFBundleShortVersionString 0.0.1", plist])
    Shell.run("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", target.path])
    // 2. The real update path.
    let newApp: URL
    do { newApp = try SelfUpdate.prepare(zip: zip, expectedNewerThan: "0.0.1") } catch { fail("prepare: \(error)") }
    // Stands in for an app that doesn't quit (seen for real: a sheet blocked terminate()).
    // The installer must end it before swapping.
    let waiter = Process(); waiter.executableURL = URL(fileURLWithPath: "/bin/sleep"); waiter.arguments = ["120"]
    try? waiter.run()
    // Same script the app runs, minus relaunching the app.
    let script = SelfUpdate.installScript(pid: waiter.processIdentifier, newApp: newApp, target: target)
        .replacingOccurrences(of: "open \"$TARGET\"", with: "true")
    let r = Shell.run("/bin/bash", ["-c", script], timeout: 60)
    guard r.ok else { fail("installer exit \(r.status): \(r.error)") }
    guard !waiter.isRunning else { fail("the old app process was left running") }
    // 3. Checks.
    let version = Shell.run("/usr/libexec/PlistBuddy", ["-c", "Print CFBundleShortVersionString", plist]).output.trimmingCharacters(in: .whitespacesAndNewlines)
    guard version != "0.0.1", !version.isEmpty else { fail("version still \(version)") }
    let apps = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".app") || $0.contains("clearway-old") }
    guard apps == ["Clearway.app"] else { fail("expected exactly one app, found \(apps)") }
    guard Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", target.path]).ok else { fail("signature invalid after update") }
    print("PASS e2e-update: 0.0.1 -> \(version) in place, one app, signature valid")
    exit(0)
}

// `swift run ClearwayChecks --cleanup` prints what Clean Up finds (read-only) and how long it took.
if CommandLine.arguments.contains("--cleanup") {
    let sem = DispatchSemaphore(value: 0)
    Task {
        let t = Date()
        let r = await CleanupScanner.scan(sessionAgeDays: 90)
        for g in r.groups { print(String(format: "%-40@ %-7@ %4d items %10@", g.title as NSString, g.safety.rawValue as NSString, g.files.count, Format.bytes(g.size) as NSString), g.note ?? "") }
        print(String(format: "scan took %.1fs", Date().timeIntervalSince(t)))
        if CommandLine.arguments.contains("--timing") {
            for (rule, sec) in await CleanupScanner.timings(sessionAgeDays: 90) where sec > 0.2 { print(String(format: "  %5.2fs  %@", sec, rule as NSString)) }
        }
        sem.signal()
    }
    sem.wait()
    exit(0)
}

// `swift run ClearwayChecks --updates` prints a live report of what the Updates tool finds on this Mac.
if CommandLine.arguments.contains("--updates") {
    let sem = DispatchSemaphore(value: 0)
    Task {
        let apps = UpdateChecker.installedApps()
        let r = await UpdateChecker.check(apps)
        var bySource: [String: Int] = [:]
        for x in r { bySource["\(x.status.rawValue) / \(x.source.rawValue.isEmpty ? "-" : x.source.rawValue)", default: 0] += 1 }
        print("\(r.count) apps")
        for (k, v) in bySource.sorted(by: { $0.key < $1.key }) { print("  \(k): \(v)") }
        print("Available:")
        for x in r where x.status == .available { print("  \(x.app.name) \(x.app.version) -> \(x.latest ?? "?") [\(x.source.rawValue)]") }
        print("Self-updating:")
        for x in r where x.status == .selfUpdating { print("  \(x.app.name) \(x.app.version) latest=\(x.latest ?? "-")") }
        print("Can't check:")
        for x in r where x.status == .unknown { print("  \(x.app.name) (\(x.app.bundleID))") }
        sem.signal()
    }
    sem.wait()
    exit(0)
}

check("Format", {
    var f: [String] = []
    if Format.bytes(0) != "Zero KB" { f.append("bytes(0) = \(Format.bytes(0))") }
    if Format.bytesParts(10_700_000_000).unit != "GB" { f.append("bytesParts unit") }
    if !Format.path(FileSizer.home.appendingPathComponent("Downloads")).hasPrefix("~/") { f.append("path ~ abbreviation") }
    return f
}())
check("Protected paths", {
    var f: [String] = []
    for p in ["/System/Library", "/usr/bin/ls", FileSizer.home.path, FileSizer.home.appendingPathComponent("Documents").path] where !Protected.isProtected(URL(fileURLWithPath: p)) { f.append("\(p) not protected") }
    if Protected.isProtected(FileSizer.url("~/Library/Caches/com.example.x")) { f.append("cache wrongly protected") }
    if !Exclusions.isExcluded(URL(fileURLWithPath: "/a/b/c"), by: [URL(fileURLWithPath: "/a/b")]) { f.append("exclusion prefix") }
    if Exclusions.isExcluded(URL(fileURLWithPath: "/a/bc"), by: [URL(fileURLWithPath: "/a/b")]) { f.append("exclusion false positive") }
    return f
}())
check("Storage", StorageChecks.run())
check("Declutter", DeclutterChecks.run())
check("Health", HealthChecks.run())
check("Protection", ProtectionChecks.run())

print(failures.isEmpty ? "\nAll checks passed." : "\n\(failures.count) failure(s).")
exit(failures.isEmpty ? 0 : 1)
