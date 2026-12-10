import Foundation
import ClearwayCore

// Runs every area's self-checks. Exit code is non-zero if any fail.
var failures: [String] = []
func check(_ name: String, _ results: [String]) {
    print(results.isEmpty ? "✓ \(name)" : "✗ \(name)")
    for r in results { print("    - \(r)") }
    failures += results
}

// `swift run ClearwayChecks --cleanup` prints what Clean Up finds (read-only) and how long it took.
if CommandLine.arguments.contains("--cleanup") {
    let sem = DispatchSemaphore(value: 0)
    Task {
        let t = Date()
        let r = await CleanupScanner.scan(sessionAgeDays: 90)
        for g in r.groups { print(String(format: "%-40@ %-7@ %4d items %10@", g.title as NSString, g.safety.rawValue as NSString, g.files.count, Format.bytes(g.size) as NSString), g.note ?? "") }
        print(String(format: "scan took %.1fs", Date().timeIntervalSince(t)))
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
