import Foundation
import ClearwayCore

// Runs every area's self-checks. Exit code is non-zero if any fail.
var failures: [String] = []
func check(_ name: String, _ results: [String]) {
    print(results.isEmpty ? "✓ \(name)" : "✗ \(name)")
    for r in results { print("    - \(r)") }
    failures += results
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
